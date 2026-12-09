//! The save file container: a fixed header, an info block, a section table and the
//! sections' data. Each section is compressed on its own (raw deflate) and carries
//! CRC-32 checksums of its stored and its raw bytes, so a damaged section is found and
//! reported on its own while the others still load; the header, the info block and
//! the table have checksums of their own.
//!
//! Layout (all integers little-endian; specified in `doc/script/savegame.md`):
//!
//! ```text
//! header   64 bytes   magic, format version, seed, creation time, sizes and CRCs
//! info     info_size  codec-encoded map (game version, build, name, ...), uncompressed
//! table    table_size one entry per section: id, schema version, flags, offset, sizes, CRCs
//! data     ...        the sections' stored bytes, at the offsets the table gives
//! ```
//!
//! A reader that only lists saves reads the header and the info block and stops; one
//! that loads reads the table and then each section independently.
//!
//! Room to change: the header names the oldest reader that can read the file (a later
//! format that only adds what older readers can pass over keeps the older readers), and
//! each section names its own compression and value encoding, so either can change for
//! new sections while old ones keep theirs. A section the writer marks required makes a
//! reader that can't read it refuse the save; any other is skipped.

use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use flate2::Compression;
use flate2::read::DeflateDecoder;
use flate2::write::DeflateEncoder;
use rayon::prelude::*;

pub const MAGIC: [u8; 8] = *b"LTRSAVE\x1a";
/// The container's layout version this code writes and reads up to (header, table,
/// section flags). The data's own versions are per section and per component, inside
/// the sections; the value codec's is per section (`ENCODING_*`).
pub const FORMAT_VERSION: u16 = 1;
pub const HEADER_SIZE: usize = 64;

/// Section flags, bits 0..4: how the stored bytes are compressed.
pub const COMPRESSION_MASK: u32 = 0x0f;
pub const COMPRESSION_NONE: u32 = 0;
/// Raw deflate.
pub const FLAG_DEFLATE: u32 = 1;
/// Bits 4..8: how the raw bytes encode their value. 0 is the tagged codec (`codec.rs`).
pub const ENCODING_MASK: u32 = 0xf0;
pub const ENCODING_SHIFT: u32 = 4;
pub const ENCODING_CODEC: u32 = 0;
/// Bit 8: a reader that can't read this section must not load the save.
pub const FLAG_REQUIRED: u32 = 0x100;

/// No section inflates to more than this, and no save to more than `MAX_RAW_TOTAL`:
/// larger sizes are corruption (or a crafted file), refused before anything inflates.
const MAX_RAW_SECTION: u64 = 1 << 31;
const MAX_RAW_TOTAL: u64 = 1 << 32;
/// Deflate inflates at most about 1032:1; a table entry claiming more is corrupt.
const MAX_DEFLATE_RATIO: u64 = 1100;
/// What a section's buffer reserves up front; it grows past this only as data comes.
const MAX_RESERVE: u64 = 64 << 20;

#[derive(Debug, thiserror::Error)]
pub enum SaveError {
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
    #[error("not a save file (bad magic)")]
    BadMagic,
    #[error("the file is shorter than its {0}")]
    Truncated(&'static str),
    #[error("{0} checksum mismatch")]
    Checksum(&'static str),
    #[error("made by a newer game (format {found}, this game reads up to {FORMAT_VERSION})")]
    NewerFormat { found: u16 },
    #[error("bad {0}")]
    Malformed(&'static str),
    #[error("decompression failed: {0}")]
    Inflate(String),
    #[error("{0} this game does not know (made by a newer game)")]
    Unsupported(String),
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Header {
    pub format_version: u16,
    /// The oldest format a reader may know and still read the file; 0 in files written
    /// before the field existed, which means `format_version`.
    pub min_reader: u16,
    pub flags: u32,
    pub seed: u64,
    pub created_unix_ms: i64,
    pub info_size: u32,
    pub info_crc: u32,
    pub section_count: u32,
    pub table_size: u32,
    pub table_crc: u32,
}

impl Header {
    fn to_bytes(&self) -> [u8; HEADER_SIZE] {
        let mut b = [0u8; HEADER_SIZE];
        b[0..8].copy_from_slice(&MAGIC);
        b[8..10].copy_from_slice(&self.format_version.to_le_bytes());
        b[10..12].copy_from_slice(&(HEADER_SIZE as u16).to_le_bytes());
        b[12..16].copy_from_slice(&self.flags.to_le_bytes());
        b[16..24].copy_from_slice(&self.seed.to_le_bytes());
        b[24..32].copy_from_slice(&self.created_unix_ms.to_le_bytes());
        b[32..36].copy_from_slice(&self.info_size.to_le_bytes());
        b[36..40].copy_from_slice(&self.info_crc.to_le_bytes());
        b[40..44].copy_from_slice(&self.section_count.to_le_bytes());
        b[44..48].copy_from_slice(&self.table_size.to_le_bytes());
        b[48..52].copy_from_slice(&self.table_crc.to_le_bytes());
        b[52..54].copy_from_slice(&self.min_reader.to_le_bytes());
        let crc = crc32fast::hash(&b[0..60]);
        b[60..64].copy_from_slice(&crc.to_le_bytes());
        b
    }

    /// Parses and checks the header at the start of `b`.
    pub fn parse(b: &[u8]) -> Result<Header, SaveError> {
        if b.len() < 8 || b[0..8] != MAGIC {
            return Err(if b.len() < 8 {
                SaveError::Truncated("header")
            } else {
                SaveError::BadMagic
            });
        }
        if b.len() < HEADER_SIZE {
            return Err(SaveError::Truncated("header"));
        }
        let u16_at = |o: usize| u16::from_le_bytes(b[o..o + 2].try_into().unwrap());
        let u32_at = |o: usize| u32::from_le_bytes(b[o..o + 4].try_into().unwrap());
        let u64_at = |o: usize| u64::from_le_bytes(b[o..o + 8].try_into().unwrap());
        if crc32fast::hash(&b[0..60]) != u32_at(60) {
            return Err(SaveError::Checksum("header"));
        }
        let format_version = u16_at(8);
        let min_reader = u16_at(52);
        let needed = if min_reader == 0 {
            format_version
        } else {
            min_reader
        };
        if needed > FORMAT_VERSION {
            return Err(SaveError::NewerFormat { found: needed });
        }
        if format_version == 0 || usize::from(u16_at(10)) != HEADER_SIZE {
            return Err(SaveError::Malformed("header"));
        }
        Ok(Header {
            format_version,
            min_reader,
            flags: u32_at(12),
            seed: u64_at(16),
            created_unix_ms: u64_at(24) as i64,
            info_size: u32_at(32),
            info_crc: u32_at(36),
            section_count: u32_at(40),
            table_size: u32_at(44),
            table_crc: u32_at(48),
        })
    }
}

/// A section to write: its id, its schema version and its encoded data.
#[derive(Debug, Clone)]
pub struct SectionIn {
    pub id: String,
    pub version: u32,
    pub data: Vec<u8>,
    pub compress: bool,
    /// A reader that can't read it must refuse the save (`FLAG_REQUIRED`).
    pub required: bool,
}

/// A section's entry in the table.
#[derive(Debug, Clone, PartialEq)]
pub struct SectionEntry {
    pub id: String,
    pub version: u32,
    pub flags: u32,
    pub offset: u64,
    pub stored_size: u64,
    pub raw_size: u64,
    pub stored_crc: u32,
    pub raw_crc: u32,
}

impl SectionEntry {
    pub fn compression(&self) -> u32 {
        self.flags & COMPRESSION_MASK
    }

    pub fn encoding(&self) -> u32 {
        (self.flags & ENCODING_MASK) >> ENCODING_SHIFT
    }

    pub fn required(&self) -> bool {
        self.flags & FLAG_REQUIRED != 0
    }
}

/// What a write produced.
#[derive(Debug, Clone, Default)]
pub struct WriteStats {
    pub file_bytes: u64,
    pub raw_bytes: u64,
    pub compress_ms: f64,
    pub write_ms: f64,
}

/// A section as read: its entry and its raw data, or why it could not be read.
#[derive(Debug)]
pub struct SectionOut {
    pub entry: SectionEntry,
    pub data: Result<Vec<u8>, SaveError>,
}

#[derive(Debug)]
pub struct SaveData {
    pub header: Header,
    pub info: Vec<u8>,
    pub sections: Vec<SectionOut>,
}

fn compress(data: &[u8], level: u32) -> Vec<u8> {
    let mut enc = DeflateEncoder::new(
        Vec::with_capacity(data.len() / 3 + 64),
        Compression::new(level),
    );
    // Writing into a Vec cannot fail.
    enc.write_all(data).expect("deflate into memory");
    enc.finish().expect("deflate into memory")
}

/// Assembles a whole save file in memory: compresses the sections (in parallel),
/// checksums everything and lays it out.
pub fn build(
    seed: u64,
    created_unix_ms: i64,
    info: &[u8],
    sections: &[SectionIn],
    level: u32,
    stats: &mut WriteStats,
) -> Vec<u8> {
    let start = std::time::Instant::now();
    let stored: Vec<(Vec<u8>, u32)> = sections
        .par_iter()
        .map(|s| {
            let required = if s.required { FLAG_REQUIRED } else { 0 };
            let encoding = ENCODING_CODEC << ENCODING_SHIFT;
            if s.compress {
                (compress(&s.data, level), FLAG_DEFLATE | encoding | required)
            } else {
                (s.data.clone(), COMPRESSION_NONE | encoding | required)
            }
        })
        .collect();
    stats.compress_ms = start.elapsed().as_secs_f64() * 1000.0;

    let table_size: usize = sections
        .iter()
        .map(|s| 2 + s.id.len().min(u16::MAX as usize) + 4 + 4 + 8 * 3 + 4 * 2)
        .sum();
    let mut offset = (HEADER_SIZE + info.len() + table_size) as u64;
    let mut table = Vec::with_capacity(table_size);
    for (s, (bytes, flags)) in sections.iter().zip(&stored) {
        let id = s.id.as_bytes();
        let id_len = id.len().min(u16::MAX as usize);
        table.extend_from_slice(&(id_len as u16).to_le_bytes());
        table.extend_from_slice(&id[..id_len]);
        table.extend_from_slice(&s.version.to_le_bytes());
        table.extend_from_slice(&flags.to_le_bytes());
        table.extend_from_slice(&offset.to_le_bytes());
        table.extend_from_slice(&(bytes.len() as u64).to_le_bytes());
        table.extend_from_slice(&(s.data.len() as u64).to_le_bytes());
        table.extend_from_slice(&crc32fast::hash(bytes).to_le_bytes());
        table.extend_from_slice(&crc32fast::hash(&s.data).to_le_bytes());
        offset += bytes.len() as u64;
    }

    let header = Header {
        format_version: FORMAT_VERSION,
        min_reader: FORMAT_VERSION,
        flags: 0,
        seed,
        created_unix_ms,
        info_size: info.len() as u32,
        info_crc: crc32fast::hash(info),
        section_count: sections.len() as u32,
        table_size: table.len() as u32,
        table_crc: crc32fast::hash(&table),
    };
    let mut out = Vec::with_capacity(offset as usize);
    out.extend_from_slice(&header.to_bytes());
    out.extend_from_slice(info);
    out.extend_from_slice(&table);
    for (bytes, _) in &stored {
        out.extend_from_slice(bytes);
    }
    stats.raw_bytes = sections.iter().map(|s| s.data.len() as u64).sum::<u64>() + info.len() as u64;
    stats.file_bytes = out.len() as u64;
    out
}

/// Writes `bytes` to `path` so that a crash or a full disk never leaves a half-written
/// save under that name: into `<path>.tmp`, flushed to disk, then renamed over `path`.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), SaveError> {
    if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
        fs::create_dir_all(dir)?;
    }
    let mut tmp = PathBuf::from(path);
    tmp.as_mut_os_string().push(".tmp");
    let result = (|| {
        let mut file = fs::File::create(&tmp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&tmp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    Ok(result?)
}

/// Builds and writes a save file.
pub fn write_file(
    path: &Path,
    seed: u64,
    created_unix_ms: i64,
    info: &[u8],
    sections: &[SectionIn],
    level: u32,
) -> Result<WriteStats, SaveError> {
    let mut stats = WriteStats::default();
    let bytes = build(seed, created_unix_ms, info, sections, level, &mut stats);
    let start = std::time::Instant::now();
    write_atomic(path, &bytes)?;
    stats.write_ms = start.elapsed().as_secs_f64() * 1000.0;
    Ok(stats)
}

fn parse_table(b: &[u8], count: u32) -> Result<Vec<SectionEntry>, SaveError> {
    let mut entries = Vec::with_capacity((count as usize).min(b.len() / 40 + 1));
    let mut p = 0usize;
    let mut take = |n: usize| -> Result<&[u8], SaveError> {
        let s = b
            .get(p..p + n)
            .ok_or(SaveError::Malformed("section table"))?;
        p += n;
        Ok(s)
    };
    for _ in 0..count {
        let id_len = u16::from_le_bytes(take(2)?.try_into().unwrap()) as usize;
        let id = String::from_utf8(take(id_len)?.to_vec())
            .map_err(|_| SaveError::Malformed("section id"))?;
        let u32v = |s: &[u8]| u32::from_le_bytes(s.try_into().unwrap());
        let u64v = |s: &[u8]| u64::from_le_bytes(s.try_into().unwrap());
        entries.push(SectionEntry {
            id,
            version: u32v(take(4)?),
            flags: u32v(take(4)?),
            offset: u64v(take(8)?),
            stored_size: u64v(take(8)?),
            raw_size: u64v(take(8)?),
            stored_crc: u32v(take(4)?),
            raw_crc: u32v(take(4)?),
        });
    }
    Ok(entries)
}

/// One section's raw data out of the whole file's bytes, checked.
fn read_section(file: &[u8], e: &SectionEntry) -> Result<Vec<u8>, SaveError> {
    let end = e
        .offset
        .checked_add(e.stored_size)
        .ok_or(SaveError::Malformed("section offset"))?;
    let stored = file
        .get(e.offset as usize..end as usize)
        .ok_or(SaveError::Truncated("section data"))?;
    if crc32fast::hash(stored) != e.stored_crc {
        return Err(SaveError::Checksum("section"));
    }
    if e.raw_size > MAX_RAW_SECTION {
        return Err(SaveError::Malformed("section size"));
    }
    let raw = if e.compression() == FLAG_DEFLATE {
        if e.raw_size > e.stored_size.saturating_mul(MAX_DEFLATE_RATIO).max(1024) {
            return Err(SaveError::Malformed("section size"));
        }
        let mut raw = Vec::with_capacity(e.raw_size.min(MAX_RESERVE) as usize);
        DeflateDecoder::new(stored)
            .take(e.raw_size + 1)
            .read_to_end(&mut raw)
            .map_err(|err| SaveError::Inflate(err.to_string()))?;
        raw
    } else if e.compression() == COMPRESSION_NONE {
        stored.to_vec()
    } else {
        return Err(SaveError::Unsupported(format!(
            "compression {}",
            e.compression()
        )));
    };
    if raw.len() as u64 != e.raw_size {
        return Err(SaveError::Malformed("section size"));
    }
    if crc32fast::hash(&raw) != e.raw_crc {
        return Err(SaveError::Checksum("section raw data"));
    }
    Ok(raw)
}

/// The header and the info block from the start of a file's bytes.
fn parse_head(b: &[u8]) -> Result<(Header, Vec<u8>), SaveError> {
    let header = Header::parse(b)?;
    let info = b
        .get(HEADER_SIZE..HEADER_SIZE + header.info_size as usize)
        .ok_or(SaveError::Truncated("info block"))?;
    if crc32fast::hash(info) != header.info_crc {
        return Err(SaveError::Checksum("info block"));
    }
    Ok((header, info.to_vec()))
}

/// Parses a whole save file from its bytes. A broken header, info block or table fails
/// the whole file; a broken section fails only that section (`SectionOut::data`).
pub fn parse(file: &[u8]) -> Result<SaveData, SaveError> {
    let (header, info) = parse_head(file)?;
    let table_start = HEADER_SIZE + header.info_size as usize;
    let table = file
        .get(table_start..table_start + header.table_size as usize)
        .ok_or(SaveError::Truncated("section table"))?;
    if crc32fast::hash(table) != header.table_crc {
        return Err(SaveError::Checksum("section table"));
    }
    let entries = parse_table(table, header.section_count)?;
    let total = entries
        .iter()
        .fold(0u64, |sum, e| sum.saturating_add(e.raw_size));
    if total > MAX_RAW_TOTAL {
        return Err(SaveError::Malformed("section sizes"));
    }
    let sections = entries
        .into_par_iter()
        .map(|entry| {
            let data = read_section(file, &entry);
            SectionOut { entry, data }
        })
        .collect();
    Ok(SaveData {
        header,
        info,
        sections,
    })
}

pub fn read_file(path: &Path) -> Result<SaveData, SaveError> {
    parse(&fs::read(path)?)
}

/// Only the header and the info block, reading no more of the file than they take.
pub fn read_head(path: &Path) -> Result<(Header, Vec<u8>), SaveError> {
    let mut file = fs::File::open(path)?;
    let mut head = vec![0u8; HEADER_SIZE];
    file.read_exact(&mut head)
        .map_err(|_| SaveError::Truncated("header"))?;
    let header = Header::parse(&head)?;
    // The size is the file's claim: allocate for it only when the file is that long.
    if (header.info_size as u64).saturating_add(HEADER_SIZE as u64) > file.metadata()?.len() {
        return Err(SaveError::Truncated("info block"));
    }
    let mut info = vec![0u8; header.info_size as usize];
    file.read_exact(&mut info)
        .map_err(|_| SaveError::Truncated("info block"))?;
    head.extend_from_slice(&info);
    parse_head(&head)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sections() -> Vec<SectionIn> {
        vec![
            SectionIn {
                id: "meta".into(),
                version: 1,
                data: b"hello hello hello hello".to_vec(),
                compress: true,
                required: true,
            },
            SectionIn {
                id: "ecs.TransformComponent".into(),
                version: 3,
                data: (0..10_000u32)
                    .flat_map(|i| (i % 251).to_le_bytes())
                    .collect(),
                compress: true,
                required: false,
            },
            SectionIn {
                id: "raw".into(),
                version: 2,
                data: vec![1, 2, 3],
                compress: false,
                required: false,
            },
        ]
    }

    fn file() -> Vec<u8> {
        build(
            42,
            1_700_000_000_000,
            b"info!",
            &sections(),
            6,
            &mut WriteStats::default(),
        )
    }

    #[test]
    fn round_trip() {
        let f = file();
        let save = parse(&f).unwrap();
        assert_eq!(save.header.seed, 42);
        assert_eq!(save.header.created_unix_ms, 1_700_000_000_000);
        assert_eq!(save.info, b"info!");
        for (out, input) in save.sections.iter().zip(sections()) {
            assert_eq!(out.entry.id, input.id);
            assert_eq!(out.entry.version, input.version);
            assert_eq!(out.data.as_ref().unwrap(), &input.data);
        }
        assert!(save.sections[1].entry.stored_size < save.sections[1].entry.raw_size);
    }

    #[test]
    fn a_damaged_section_fails_alone() {
        let mut f = file();
        let save = parse(&f).unwrap();
        let e = &save.sections[1].entry;
        f[e.offset as usize + 5] ^= 0x55;
        let save = parse(&f).unwrap();
        assert!(save.sections[0].data.is_ok());
        assert!(matches!(
            save.sections[1].data,
            Err(SaveError::Checksum("section"))
        ));
        assert!(save.sections[2].data.is_ok());
    }

    #[test]
    fn truncation_at_every_length_is_reported() {
        let f = file();
        let last = parse(&f).unwrap().sections.last().unwrap().entry.offset as usize;
        for cut in 0..f.len() {
            match parse(&f[..cut]) {
                Err(_) => {}
                Ok(save) => {
                    // Only a cut inside the data leaves the table readable; the cut
                    // sections then fail on their own.
                    assert!(cut >= HEADER_SIZE);
                    assert!(
                        save.sections.iter().any(|s| s.data.is_err()),
                        "cut at {cut} (last section at {last})"
                    );
                }
            }
        }
    }

    #[test]
    fn header_damage_fails_the_file() {
        let f = file();
        for i in 0..HEADER_SIZE {
            let mut bad = f.clone();
            bad[i] ^= 0x01;
            assert!(parse(&bad).is_err(), "flip at {i}");
        }
        let mut bad = f.clone();
        bad[HEADER_SIZE + 1] ^= 0x01;
        assert!(matches!(
            parse(&bad),
            Err(SaveError::Checksum("info block"))
        ));
        assert!(matches!(
            parse(b"not a save file at all, really not"),
            Err(SaveError::BadMagic)
        ));
    }

    #[test]
    fn a_newer_format_is_refused() {
        let mut header = Header::parse(&file()).unwrap();
        header.format_version = FORMAT_VERSION + 1;
        header.min_reader = FORMAT_VERSION + 1;
        let bytes = header.to_bytes();
        assert!(matches!(
            Header::parse(&bytes),
            Err(SaveError::NewerFormat { .. })
        ));
    }

    #[test]
    fn a_lying_raw_size_is_caught() {
        let mut f = file();
        let save = parse(&f).unwrap();
        // Rewrite the table entry's raw size of section 1 and fix the table's CRC, as a
        // writer bug would: the inflated length then disagrees.
        let table_start = HEADER_SIZE + save.header.info_size as usize;
        let entry0 = 2 + 4 + 4 + 4 + 24 + 8;
        let raw_at = table_start + entry0 + 2 + "ecs.TransformComponent".len() + 4 + 4 + 8 + 8;
        f[raw_at..raw_at + 8].copy_from_slice(&5u64.to_le_bytes());
        let table = &f[table_start..table_start + save.header.table_size as usize];
        let mut header = save.header.clone();
        header.table_crc = crc32fast::hash(table);
        f[..HEADER_SIZE].copy_from_slice(&header.to_bytes());
        let save = parse(&f).unwrap();
        assert!(matches!(
            save.sections[1].data,
            Err(SaveError::Malformed("section size"))
        ));
    }

    /// Rewrites a table entry's flags (section `i`) and fixes the table's CRC.
    fn set_flags(f: &mut [u8], i: usize, flags: u32) {
        let save = parse(f).unwrap();
        let table_start = HEADER_SIZE + save.header.info_size as usize;
        let mut at = table_start;
        for s in &save.sections[..i] {
            at += 2 + s.entry.id.len() + 40;
        }
        at += 2 + save.sections[i].entry.id.len() + 4;
        f[at..at + 4].copy_from_slice(&flags.to_le_bytes());
        let mut header = save.header.clone();
        header.table_crc =
            crc32fast::hash(&f[table_start..table_start + save.header.table_size as usize]);
        f[..HEADER_SIZE].copy_from_slice(&header.to_bytes());
    }

    #[test]
    fn sections_carry_their_compression_encoding_and_requirement() {
        let save = parse(&file()).unwrap();
        let e: Vec<_> = save.sections.iter().map(|s| &s.entry).collect();
        assert_eq!(
            (e[0].compression(), e[0].encoding(), e[0].required()),
            (FLAG_DEFLATE, ENCODING_CODEC, true)
        );
        assert_eq!(
            (e[2].compression(), e[2].required()),
            (COMPRESSION_NONE, false)
        );
    }

    #[test]
    fn an_unknown_compression_fails_only_its_section() {
        let mut f = file();
        set_flags(&mut f, 1, 7);
        let save = parse(&f).unwrap();
        assert!(matches!(
            save.sections[1].data,
            Err(SaveError::Unsupported(_))
        ));
        assert!(save.sections[0].data.is_ok() && save.sections[2].data.is_ok());
    }

    #[test]
    fn the_header_names_the_oldest_reader() {
        let f = file();
        let mut header = Header::parse(&f).unwrap();
        assert_eq!(header.min_reader, FORMAT_VERSION);
        // A later format that this reader may still read (it only adds what this one passes over).
        header.format_version = FORMAT_VERSION + 1;
        header.min_reader = FORMAT_VERSION;
        assert!(Header::parse(&header.to_bytes()).is_ok());
        // A later format this reader must not read.
        header.min_reader = FORMAT_VERSION + 1;
        assert!(matches!(
            Header::parse(&header.to_bytes()),
            Err(SaveError::NewerFormat { .. })
        ));
        // Files from before the field: 0 means the format version itself.
        header.format_version = FORMAT_VERSION;
        header.min_reader = 0;
        assert!(Header::parse(&header.to_bytes()).is_ok());
    }

    /// Every save kept in the repository (`res/test/save`, one or more per format and schema
    /// generation) still reads, and every section still decodes, with today's reader.
    #[test]
    fn every_fixture_save_still_reads() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../res/test/save");
        let mut count = 0;
        for entry in fs::read_dir(&dir).expect("res/test/save") {
            let path = entry.unwrap().path();
            if path.extension().and_then(|e| e.to_str()) != Some("ltrsave") {
                continue;
            }
            count += 1;
            let save = read_file(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
            super::super::codec::decode(&save.info)
                .unwrap_or_else(|e| panic!("{} info: {e}", path.display()));
            for s in &save.sections {
                let raw = s
                    .data
                    .as_ref()
                    .unwrap_or_else(|e| panic!("{} {}: {e}", path.display(), s.entry.id));
                assert_eq!(s.entry.encoding(), ENCODING_CODEC);
                super::super::codec::decode(raw)
                    .unwrap_or_else(|e| panic!("{} {}: {e}", path.display(), s.entry.id));
            }
        }
        assert!(count >= 2, "no fixture saves found in {}", dir.display());
    }

    #[test]
    fn claimed_sizes_are_bounded_before_inflating() {
        let mut f = file();
        let save = parse(&f).unwrap();
        let table_start = HEADER_SIZE + save.header.info_size as usize;
        // Section 0 ("meta", deflated): claim a raw size far beyond what its bytes can inflate to.
        let raw_at = table_start + 2 + 4 + 4 + 4 + 8 + 8;
        f[raw_at..raw_at + 8].copy_from_slice(&(1u64 << 30).to_le_bytes());
        let mut header = save.header.clone();
        header.table_crc =
            crc32fast::hash(&f[table_start..table_start + save.header.table_size as usize]);
        f[..HEADER_SIZE].copy_from_slice(&header.to_bytes());
        let save = parse(&f).unwrap();
        assert!(matches!(
            save.sections[0].data,
            Err(SaveError::Malformed("section size"))
        ));
        // Every section claiming the most a section may hold: more than a whole save may.
        let mut f = file();
        for (i, e) in parse(&f).unwrap().sections.iter().enumerate() {
            let at = table_start + [0, 46, 46 + 64][i] + 2 + e.entry.id.len() + 4 + 4 + 8 + 8;
            f[at..at + 8].copy_from_slice(&MAX_RAW_SECTION.to_le_bytes());
        }
        header.table_crc =
            crc32fast::hash(&f[table_start..table_start + save.header.table_size as usize]);
        f[..HEADER_SIZE].copy_from_slice(&header.to_bytes());
        assert!(matches!(
            parse(&f),
            Err(SaveError::Malformed("section sizes"))
        ));
    }

    #[test]
    fn write_and_read_head_from_disk() {
        let dir = std::env::temp_dir().join(format!("ltr-save-test-{}", std::process::id()));
        let path = dir.join("slot.ltrsave");
        write_file(&path, 7, 1, b"head-only", &sections(), 3).unwrap();
        let (header, info) = read_head(&path).unwrap();
        assert_eq!(header.seed, 7);
        assert_eq!(info, b"head-only");
        assert!(!path.with_extension("ltrsave.tmp").exists());
        let save = read_file(&path).unwrap();
        assert_eq!(save.sections.len(), 3);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_head_claiming_more_info_than_the_file_has_is_refused() {
        let dir = std::env::temp_dir().join(format!("ltr-save-head-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("lying.ltrsave");
        let mut header = Header::parse(&file()).unwrap();
        header.info_size = u32::MAX;
        fs::write(&path, header.to_bytes()).unwrap();
        assert!(matches!(
            read_head(&path),
            Err(SaveError::Truncated("info block"))
        ));
        fs::remove_dir_all(dir).unwrap();
    }
}
