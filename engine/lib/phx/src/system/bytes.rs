use std::io::{Cursor, Read, Write};

use byteorder::{LittleEndian, ReadBytesExt, WriteBytesExt};
use flate2::Compression;
use flate2::read::ZlibDecoder;
use flate2::write::ZlibEncoder;

use super::File;

pub const DEFAULT_MAX_DECOMPRESS_BYTES: u32 = 64 * 1024 * 1024;

fn decompress_with_limit(input: &[u8], max_bytes: u32) -> Result<Vec<u8>, String> {
    let limit = max_bytes as usize;
    let mut limited = ZlibDecoder::new(input).take(u64::from(max_bytes) + 1);
    let mut out = Vec::with_capacity(input.len().min(limit));
    let mut buf = [0u8; 4096];

    loop {
        let n = limited
            .read(&mut buf)
            .map_err(|e| format!("Decoding failed: {e}"))?;
        if n == 0 {
            break;
        }
        if out.len().saturating_add(n) > limit {
            return Err(format!(
                "Decompressed size exceeds limit of {max_bytes} bytes"
            ));
        }
        out.extend_from_slice(&buf[..n]);
    }

    Ok(out)
}

pub struct Bytes {
    cursor: Cursor<Vec<u8>>,
}

impl Bytes {
    pub fn from_vec(data: Vec<u8>) -> Bytes {
        Bytes {
            cursor: Cursor::new(data),
        }
    }

    /// WARNING: This only works if T is plain-old-data i.e. has no pointers!
    pub fn read<T>(&mut self, data: &mut [T]) {
        let byte_len = std::mem::size_of_val(data);
        let ptr = data.as_mut_ptr().cast::<u8>();
        // SAFETY: T is POD (no pointers), so interpreting the buffer as bytes
        // for the full byte length is valid.
        #[allow(unsafe_code)]
        self.read_bytes(unsafe { std::slice::from_raw_parts_mut(ptr, byte_len) });
    }

    /// WARNING: This only works if T is plain-old-data i.e. has no pointers!
    pub fn write<T>(&mut self, data: &[T]) {
        let byte_len = std::mem::size_of_val(data);
        let ptr = data.as_ptr().cast::<u8>();
        // SAFETY: T is POD (no pointers), so interpreting the buffer as bytes
        // for the full byte length is valid.
        #[allow(unsafe_code)]
        self.write_bytes(unsafe { std::slice::from_raw_parts(ptr, byte_len) });
    }

    pub fn as_mut_ptr(&mut self) -> *mut u8 {
        self.cursor.get_mut().as_mut_ptr()
    }

    pub fn as_ptr(&self) -> *const u8 {
        self.cursor.get_ref().as_ptr()
    }

    pub fn as_mut_slice(&mut self) -> &mut [u8] {
        self.cursor.get_mut().as_mut_slice()
    }

    pub fn as_slice(&self) -> &[u8] {
        self.cursor.get_ref().as_slice()
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Bytes {
    #[bind(name = "Create")]
    pub fn new(size: u32) -> Bytes {
        Bytes {
            cursor: Cursor::new(vec![0; size as usize]),
        }
    }

    #[bind(name = "CreateWithCapacity")]
    pub fn new_with_capacity(capacity: usize) -> Bytes {
        Bytes {
            cursor: Cursor::new(Vec::with_capacity(capacity)),
        }
    }

    pub fn from_data(data: &[u8]) -> Bytes {
        Self::from_vec(data.to_vec())
    }

    pub fn load(path: &str) -> Bytes {
        File::read_bytes(path)
            .unwrap_or_else(|| panic!("Bytes::load: Failed to read file '{path}'"))
    }

    #[bind(name = "GetSize")]
    pub fn len(&self) -> u32 {
        self.cursor.get_ref().len() as u32
    }

    pub fn is_empty(&self) -> bool {
        self.cursor.get_ref().is_empty()
    }

    // TODO: Use Result<T>
    pub fn compress(&self) -> Bytes {
        let mut encoder = ZlibEncoder::new(
            Vec::with_capacity(self.len() as usize),
            Compression::default(),
        );
        if let Err(e) = encoder.write_all(self.cursor.get_ref().as_slice()) {
            tracing::error!("Bytes::compress: Encoding failed: {e}");
            return Bytes::new(0);
        }
        match encoder.finish() {
            Ok(data) => Bytes::from_vec(data),
            Err(e) => {
                tracing::error!("Bytes::compress: Finish failed: {e}");
                Bytes::new(0)
            }
        }
    }

    // TODO: Use Result<T>
    pub fn decompress(&self) -> Bytes {
        self.decompress_bounded(DEFAULT_MAX_DECOMPRESS_BYTES)
            .unwrap_or_else(|| Bytes::new(0))
    }

    pub fn decompress_bounded(&self, max_bytes: u32) -> Option<Bytes> {
        match decompress_with_limit(self.cursor.get_ref().as_slice(), max_bytes) {
            Ok(data) => Some(Bytes::from_vec(data)),
            Err(e) => {
                tracing::error!("Bytes::decompress_bounded: {e}");
                None
            }
        }
    }

    pub fn save(&self, path: &str) {
        let mut file = File::new(path)
            .unwrap_or_else(|| panic!("Bytes_Save: Failed to open file '{path}' for writing"));
        // A failed write used to go unnoticed
        if let Err(e) = file.file.write_all(self.cursor.get_ref().as_slice()) {
            tracing::error!("Bytes_Save: Failed to write '{path}': {e}");
        }
    }

    pub fn get_cursor(&self) -> u32 {
        self.cursor.position() as u32
    }

    pub fn rewind(&mut self) {
        self.cursor.set_position(0);
    }

    pub fn set_cursor(&mut self, cursor: u32) {
        self.cursor.set_position(cursor as u64);
    }

    #[bind(name = "Read")]
    pub fn read_bytes(&mut self, data: &mut [u8]) {
        // Reading past the end used to leave `data` as it was, silently;
        // now it reads as zeros (like the read_* numbers' defaults), logged
        if let Err(e) = self.cursor.read_exact(data) {
            tracing::warn!("Bytes_Read: {} bytes past the end: {e}", data.len());
            data.fill(0);
        }
    }

    pub fn read_u8(&mut self) -> u8 {
        self.cursor.read_u8().unwrap_or_default()
    }

    pub fn read_u16(&mut self) -> u16 {
        self.cursor.read_u16::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_u32(&mut self) -> u32 {
        self.cursor.read_u32::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_u64(&mut self) -> u64 {
        self.cursor.read_u64::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_i8(&mut self) -> i8 {
        self.cursor.read_i8().unwrap_or_default()
    }

    pub fn read_i16(&mut self) -> i16 {
        self.cursor.read_i16::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_i32(&mut self) -> i32 {
        self.cursor.read_i32::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_i64(&mut self) -> i64 {
        self.cursor.read_i64::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_f32(&mut self) -> f32 {
        self.cursor.read_f32::<LittleEndian>().unwrap_or_default()
    }

    pub fn read_f64(&mut self) -> f64 {
        self.cursor.read_f64::<LittleEndian>().unwrap_or_default()
    }

    #[bind(name = "Write")]
    pub fn write_bytes(&mut self, data: &[u8]) {
        let _ = self.cursor.write_all(data);
    }

    pub fn write_str(&mut self, data: &str) {
        self.write(data.as_bytes());
    }

    pub fn write_u8(&mut self, value: u8) {
        let _ = self.cursor.write_u8(value);
    }

    pub fn write_u16(&mut self, value: u16) {
        let _ = self.cursor.write_u16::<LittleEndian>(value);
    }

    pub fn write_u32(&mut self, value: u32) {
        let _ = self.cursor.write_u32::<LittleEndian>(value);
    }

    pub fn write_u64(&mut self, value: u64) {
        let _ = self.cursor.write_u64::<LittleEndian>(value);
    }

    pub fn write_i8(&mut self, value: i8) {
        let _ = self.cursor.write_i8(value);
    }

    pub fn write_i16(&mut self, value: i16) {
        let _ = self.cursor.write_i16::<LittleEndian>(value);
    }

    pub fn write_i32(&mut self, value: i32) {
        let _ = self.cursor.write_i32::<LittleEndian>(value);
    }

    pub fn write_i64(&mut self, value: i64) {
        let _ = self.cursor.write_i64::<LittleEndian>(value);
    }

    pub fn write_f32(&mut self, value: f32) {
        let _ = self.cursor.write_f32::<LittleEndian>(value);
    }

    pub fn write_f64(&mut self, value: f64) {
        let _ = self.cursor.write_f64::<LittleEndian>(value);
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    use super::*;

    #[test]
    fn compress_decompress_round_trip() {
        let payload = b"limit theory redux save payload round-trip test".repeat(16);
        let original = Bytes::from_data(&payload);
        let compressed = original.compress();
        assert!(!compressed.is_empty());

        let decompressed = compressed.decompress();
        assert_eq!(decompressed.as_slice(), payload.as_slice());

        let bounded = compressed
            .decompress_bounded(payload.len() as u32 + 10)
            .expect("bounded decompression within limit should succeed");
        assert_eq!(bounded.as_slice(), payload.as_slice());
    }

    #[test]
    fn decompress_bounded_exact_limit_succeeds() {
        let payload = b"exact-boundary-bytes-0123456789";
        let compressed = Bytes::from_data(payload).compress();

        let decompressed = compressed
            .decompress_bounded(payload.len() as u32)
            .expect("decompression at exact max_bytes boundary should succeed");
        assert_eq!(decompressed.as_slice(), payload.as_slice());
    }

    #[test]
    fn decompress_bounded_rejects_output_exceeding_limit() {
        let payload = b"exact-boundary-bytes-0123456789";
        let compressed = Bytes::from_data(payload).compress();

        assert!(
            compressed
                .decompress_bounded(payload.len() as u32 - 1)
                .is_none(),
            "output exceeding max_bytes by 1 byte must be rejected"
        );
    }

    #[test]
    fn decompress_bounded_rejects_zlib_bomb_immediately() {
        // 1 MiB of zeros compresses to ~1 KiB.
        let bomb_raw = vec![0u8; 1024 * 1024];
        let bomb_compressed = Bytes::from_data(&bomb_raw).compress();
        assert!(bomb_compressed.len() < 4096);

        assert!(
            bomb_compressed.decompress_bounded(1024).is_none(),
            "zlib bomb expanding past max_bytes must be rejected"
        );
    }

    #[test]
    fn decompress_bounded_handles_empty_payload_distinct_from_overflow() {
        let empty_compressed = Bytes::from_data(&[]).compress();
        let decompressed = empty_compressed
            .decompress_bounded(0)
            .expect("valid empty zlib stream must succeed with max_bytes == 0");
        assert!(decompressed.is_empty());

        let non_empty_compressed = Bytes::from_data(b"x").compress();
        assert!(
            non_empty_compressed.decompress_bounded(0).is_none(),
            "non-empty zlib stream must be rejected when max_bytes == 0"
        );
    }

    #[test]
    fn decompress_rejects_corrupt_stream() {
        let corrupt = Bytes::from_data(b"not valid zlib data");
        assert!(corrupt.decompress_bounded(1024).is_none());
        assert!(corrupt.decompress().is_empty());
    }

    #[test]
    fn save_file_lua_enforces_bounds_with_real_bytes() {
        // Not canonicalized: on Windows that gives a `\\?\` path, and Lua reads every `?`
        // in `package.path` as the place for the module name.
        let script_dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../script");

        // SAFETY: Test-only LuaJIT VM loading local repo scripts that require LuaJIT's built-in `ffi`.
        #[allow(unsafe_code)]
        let lua = unsafe { mlua::Lua::unsafe_new() };

        // Expose real Rust Bytes::compress and Bytes::decompress_bounded to Lua.
        let rust_compress = lua
            .create_function(|lua, data: mlua::LuaString| {
                let compressed = Bytes::from_data(&data.as_bytes()).compress();
                lua.create_string(compressed.as_slice())
            })
            .unwrap();
        let rust_decompress_bounded = lua
            .create_function(|lua, (data, max_bytes): (mlua::LuaString, u32)| {
                match Bytes::from_data(&data.as_bytes()).decompress_bounded(max_bytes) {
                    Some(decompressed) => Ok(Some(lua.create_string(decompressed.as_slice())?)),
                    None => Ok(None),
                }
            })
            .unwrap();

        let globals = lua.globals();
        globals.set("RUST_COMPRESS", rust_compress).unwrap();
        globals
            .set("RUST_DECOMPRESS_BOUNDED", rust_decompress_bounded)
            .unwrap();
        globals
            .set("SCRIPT_DIR", script_dir.to_string_lossy().to_string())
            .unwrap();

        lua.load(
            r#"
            package.path = SCRIPT_DIR .. "/?.lua;" .. package.path
            local SaveFile = require("Shared.Save.SaveFile")
            local SaveCodec = require("Shared.Save.SaveCodec")

            -- Wire SaveFile through real Rust Bytes compression/bounded decompression.
            SaveFile.compress = function(data)
                return RUST_COMPRESS(data)
            end
            SaveFile.decompress = function(data, maxBytes)
                return RUST_DECOMPRESS_BOUNDED(data, maxBytes or SaveFile.MAX_RAW_LENGTH)
            end

            local function u16(n)
                return string.char(n % 256, math.floor(n / 256) % 256)
            end
            local function u32(n)
                return string.char(
                    n % 256,
                    math.floor(n / 256) % 256,
                    math.floor(n / 65536) % 256,
                    math.floor(n / 16777216) % 256
                )
            end

            -- 1. Valid compressed round-trip succeeds.
            local meta = { pilot = "Test", credits = 1000 }
            local state = { padding = string.rep("A", 4096), ok = true }
            local packed = SaveFile.pack(meta, state)
            local gotMeta, gotState = SaveFile.unpack(packed)
            assert(gotMeta and gotMeta.pilot == "Test", "valid save meta failed")
            assert(gotState and gotState.ok == true and #gotState.padding == 4096, "valid save state failed")

            -- 2. Header with rawLength > MAX_RAW_LENGTH is rejected before decompression.
            local metaBytes = SaveCodec.encode(meta)
            local bombPayload = RUST_COMPRESS(string.rep("\0", 1024 * 1024))
            local oversizedRaw = table.concat({
                SaveFile.MAGIC,
                u16(SaveFile.FORMAT_VERSION),
                u16(1),
                u32(#metaBytes),
                u32(#bombPayload),
                u32(SaveFile.MAX_RAW_LENGTH + 1),
                u32(SaveFile.crc32(metaBytes)),
                u32(SaveFile.crc32(bombPayload)),
                metaBytes,
                bombPayload,
            })
            local m1, err1 = SaveFile.unpack(oversizedRaw)
            assert(m1 == nil, "oversized rawLength must be rejected")
            assert(tostring(err1):find("exceeds limit", 1, true), "unexpected error: " .. tostring(err1))

            -- 3. Compressed bomb with small forged h.rawLength is aborted by decompress_bounded.
            local forgedBomb = table.concat({
                SaveFile.MAGIC,
                u16(SaveFile.FORMAT_VERSION),
                u16(1),
                u32(#metaBytes),
                u32(#bombPayload),
                u32(64),
                u32(SaveFile.crc32(metaBytes)),
                u32(SaveFile.crc32(bombPayload)),
                metaBytes,
                bombPayload,
            })
            local m2, err2 = SaveFile.unpack(forgedBomb)
            assert(m2 == nil, "bomb expanding past h.rawLength must be rejected")
            assert(err2 == "could not be decompressed", "unexpected error: " .. tostring(err2))

            -- 4. Compressed non-empty payload with forged h.rawLength == 0 is rejected as decompression failure.
            local forgedZero = table.concat({
                SaveFile.MAGIC,
                u16(SaveFile.FORMAT_VERSION),
                u16(1),
                u32(#metaBytes),
                u32(#bombPayload),
                u32(0),
                u32(SaveFile.crc32(metaBytes)),
                u32(SaveFile.crc32(bombPayload)),
                metaBytes,
                bombPayload,
            })
            local m3, err3 = SaveFile.unpack(forgedZero)
            assert(m3 == nil, "non-empty compressed payload with rawLength == 0 must be rejected")
            assert(err3 == "could not be decompressed", "unexpected error: " .. tostring(err3))
            "#,
        )
        .exec()
        .expect("Lua SaveFile bounded decompression test failed");
    }
}
