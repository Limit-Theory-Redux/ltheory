//! The `SaveFile` Lua module: encodes Lua data into a save's sections and back, and
//! writes and reads save files.
//!
//! This module is registered through mlua (`package.loaded.SaveFile`), not generated
//! by `luajit-ffi-gen`: a save is built from Lua tables, and walking them through the
//! Lua C API here costs a fraction of what building the bytes value by value through
//! FFI calls costs (the game runs LuaJIT with the JIT off on some platforms).
//!
//! ```lua
//! local SaveFile = require("SaveFile")
//! local bytes = SaveFile.encode({ a = 1 })        -- a section's data, as a string
//! local value = SaveFile.decode(bytes)
//! local stats = SaveFile.write(path, { seed = "123", info = {...}, sections = {
//!     { id = "rng", version = 1, data = {...} }, ... } })
//! local job = SaveFile.write(path, { ..., async = true }) -- compress and write off-thread
//! local result = SaveFile.poll(job)               -- nil while it runs
//! local save, err = SaveFile.read(path)           -- header, info, sections (decoded)
//! local job = SaveFile.readAsync(path)            -- read and inflate off-thread; `poll` gives
//!                                                 -- the save with each section still encoded
//! local head, err = SaveFile.readHead(path)       -- header and info only
//! ```
//!
//! A section entry may say `required = true`: a reader that can't read it must refuse
//! the save. `read` gives each section's `required` back.
//!
//! Only plain data is saved: nil, booleans, numbers, strings and tables of them,
//! without cycles. Map keys are numbers, strings or booleans. Anything else (a
//! function, a cdata, a userdata, a cycle) fails the encode with the path to it.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::thread::JoinHandle;
use std::time::Instant;

use mlua::{Lua, Table, Value};

use super::container::{self, SaveError, SectionIn, WriteStats};
use super::raw;

/// Encodes a Lua value; `root` names it in error messages.
pub fn encode_lua(lua: &Lua, v: Value, root: &str) -> mlua::Result<Vec<u8>> {
    raw::encode(lua, v, root)
}

/// Decodes data that must hold exactly one value.
pub fn decode_lua(lua: &Lua, data: &[u8]) -> mlua::Result<Value> {
    raw::decode(lua, data)
}

/// A seed given as a number or as a decimal string (`tostring` of a uint64 cdata,
/// "123ULL", included).
fn seed_of(v: Value) -> mlua::Result<u64> {
    match v {
        Value::Nil => Ok(0),
        Value::Integer(i) => Ok(i as u64),
        Value::Number(n) => Ok(n as u64),
        Value::String(s) => {
            let s = s.to_str()?;
            let digits = s.trim().trim_end_matches(['U', 'L', 'u', 'l']);
            digits
                .parse::<u64>()
                .map_err(|_| mlua::Error::runtime(format!("SaveFile: bad seed '{s}'")))
        }
        other => Err(mlua::Error::runtime(format!(
            "SaveFile: bad seed of type {}",
            other.type_name()
        ))),
    }
}

fn now_unix_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn stats_table(lua: &Lua, stats: &WriteStats, encode_ms: f64) -> mlua::Result<Table> {
    let t = lua.create_table()?;
    t.set("ok", true)?;
    t.set("fileBytes", stats.file_bytes)?;
    t.set("rawBytes", stats.raw_bytes)?;
    t.set("encodeMs", encode_ms)?;
    t.set("compressMs", stats.compress_ms)?;
    t.set("writeMs", stats.write_ms)?;
    Ok(t)
}

/// A file operation running on a background thread, polled from Lua (`SaveFile.poll`).
enum Job {
    /// A write, and the milliseconds its encoding took on the main thread.
    Write(JoinHandle<Result<WriteStats, SaveError>>, f64),
    /// A read (checksums and inflating included), and when it started.
    Read(JoinHandle<Result<container::SaveData, SaveError>>, Instant),
}

impl Job {
    fn is_finished(&self) -> bool {
        match self {
            Job::Write(h, _) => h.is_finished(),
            Job::Read(h, _) => h.is_finished(),
        }
    }
}

struct Jobs {
    next: AtomicU64,
    running: Mutex<HashMap<u64, Job>>,
}

fn start_job(job: Job) -> Value {
    let id = jobs().next.fetch_add(1, Ordering::Relaxed);
    jobs().running.lock().unwrap().insert(id, job);
    Value::Number(id as f64)
}

fn failure(lua: &Lua, error: &str) -> mlua::Result<Table> {
    let t = lua.create_table()?;
    t.set("ok", false)?;
    t.set("error", error)?;
    Ok(t)
}

fn jobs() -> &'static Jobs {
    static JOBS: OnceLock<Jobs> = OnceLock::new();
    JOBS.get_or_init(|| Jobs {
        next: AtomicU64::new(1),
        running: Mutex::new(HashMap::new()),
    })
}

fn write(lua: &Lua, (path, opts): (String, Table)) -> mlua::Result<Value> {
    let start = Instant::now();
    let seed = seed_of(opts.get("seed")?)?;
    let created = opts
        .get::<Option<f64>>("created")?
        .map_or_else(now_unix_ms, |ms| ms as i64);
    let level = opts.get::<Option<u32>>("level")?.unwrap_or(3).min(9);
    let info = encode_lua(lua, opts.get::<Value>("info")?, "info")?;
    let mut sections = Vec::new();
    let list: Table = opts.get("sections")?;
    for entry in list.sequence_values::<Table>() {
        let entry = entry?;
        let id: String = entry.get("id")?;
        let version: u32 = entry.get("version")?;
        let compress = entry.get::<Option<bool>>("compress")?.unwrap_or(true);
        let required = entry.get::<Option<bool>>("required")?.unwrap_or(false);
        // `bytes`: data already encoded (`SaveFile.encode`), e.g. by a worker.
        let data = match entry.get::<Option<mlua::LuaString>>("bytes")? {
            Some(bytes) => bytes.as_bytes().to_vec(),
            None => encode_lua(lua, entry.get::<Value>("data")?, &id)?,
        };
        sections.push(SectionIn {
            id,
            version,
            data,
            compress,
            required,
        });
    }
    let encode_ms = start.elapsed().as_secs_f64() * 1000.0;
    let path = PathBuf::from(path);

    if opts.get::<Option<bool>>("async")?.unwrap_or(false) {
        let handle = std::thread::Builder::new()
            .name("save-writer".into())
            .spawn(move || container::write_file(&path, seed, created, &info, &sections, level))
            .map_err(mlua::Error::external)?;
        return Ok(start_job(Job::Write(handle, encode_ms)));
    }
    match container::write_file(&path, seed, created, &info, &sections, level) {
        Ok(stats) => Ok(Value::Table(stats_table(lua, &stats, encode_ms)?)),
        Err(err) => Err(mlua::Error::runtime(format!(
            "SaveFile.write '{}': {err}",
            path.display()
        ))),
    }
}

/// The result of an async write or read: nil while it runs, then a table with `ok` and
/// either the result (a write's stats; a read's save, as `read` with `lazy` gives it) or
/// `error`. A finished job's result is returned once.
fn poll(lua: &Lua, id: u64) -> mlua::Result<Value> {
    let job = {
        let mut running = jobs().running.lock().unwrap();
        match running.get(&id) {
            None => return Err(mlua::Error::runtime(format!("SaveFile.poll: no job {id}"))),
            Some(job) if !job.is_finished() => return Ok(Value::Nil),
            Some(_) => running.remove(&id).unwrap(),
        }
    };
    let t = match job {
        Job::Write(handle, encode_ms) => match handle.join() {
            Ok(Ok(stats)) => stats_table(lua, &stats, encode_ms)?,
            Ok(Err(err)) => failure(lua, &err.to_string())?,
            Err(_) => failure(lua, "the save writer panicked")?,
        },
        Job::Read(handle, started) => match handle.join() {
            Ok(Ok(save)) => {
                let read_ms = started.elapsed().as_secs_f64() * 1000.0;
                let t = save_table(lua, save, true, read_ms)?;
                t.set("ok", true)?;
                t
            }
            Ok(Err(err)) => failure(lua, &err.to_string())?,
            Err(_) => failure(lua, "the save reader panicked")?,
        },
    };
    Ok(Value::Table(t))
}

/// Reads a save on a background thread (the file, its checksums, inflating every
/// section); returns a job for `poll`, whose result is the save as `read` with `lazy`
/// gives it: each section's data as its encoded string, decoded with `decode` when it is
/// needed, so a large save never decodes in one piece on the main thread.
fn read_async(_: &Lua, path: String) -> mlua::Result<Value> {
    let started = Instant::now();
    let handle = std::thread::Builder::new()
        .name("save-reader".into())
        .spawn(move || container::read_file(&PathBuf::from(path)))
        .map_err(mlua::Error::external)?;
    Ok(start_job(Job::Read(handle, started)))
}

fn head_table(lua: &Lua, header: &container::Header, info: &[u8]) -> mlua::Result<Table> {
    let t = lua.create_table()?;
    t.set("formatVersion", header.format_version)?;
    t.set("minReader", header.min_reader)?;
    t.set("seed", header.seed.to_string())?;
    t.set("created", header.created_unix_ms as f64)?;
    t.set("sectionCount", header.section_count)?;
    match decode_lua(lua, info) {
        Ok(v) => t.set("info", v)?,
        Err(err) => t.set("infoError", err.to_string())?,
    }
    Ok(t)
}

fn read_head(lua: &Lua, path: String) -> mlua::Result<(Value, Option<String>)> {
    match container::read_head(&PathBuf::from(&path)) {
        Ok((header, info)) => Ok((Value::Table(head_table(lua, &header, &info)?), None)),
        Err(err) => Ok((Value::Nil, Some(err.to_string()))),
    }
}

/// Reads a whole save. Each section has `id`, `version`, `rawBytes`, `storedBytes`, and
/// either `data` (decoded; with `opts.lazy`, the encoded string for `SaveFile.decode`)
/// or `error`. A file whose header, info or table is broken returns nil and the error.
fn read(lua: &Lua, (path, opts): (String, Option<Table>)) -> mlua::Result<(Value, Option<String>)> {
    let lazy = match &opts {
        Some(o) => o.get::<Option<bool>>("lazy")?.unwrap_or(false),
        None => false,
    };
    let start = Instant::now();
    let save = match container::read_file(&PathBuf::from(&path)) {
        Ok(save) => save,
        Err(err) => return Ok((Value::Nil, Some(err.to_string()))),
    };
    let read_ms = start.elapsed().as_secs_f64() * 1000.0;
    Ok((Value::Table(save_table(lua, save, lazy, read_ms)?), None))
}

/// A read save as Lua sees it: the header, the info, and each section's `id`, `version`,
/// `rawBytes`, `storedBytes`, `required`, and either `data` (decoded; with `lazy`, the
/// encoded string) or `error`.
fn save_table(
    lua: &Lua,
    save: container::SaveData,
    lazy: bool,
    read_ms: f64,
) -> mlua::Result<Table> {
    let start = Instant::now();
    let t = head_table(lua, &save.header, &save.info)?;
    let list = lua.create_table_with_capacity(save.sections.len(), 0)?;
    for (i, s) in save.sections.into_iter().enumerate() {
        let st = lua.create_table()?;
        st.set("id", s.entry.id.as_str())?;
        st.set("version", s.entry.version)?;
        st.set("rawBytes", s.entry.raw_size as f64)?;
        st.set("storedBytes", s.entry.stored_size as f64)?;
        st.set("required", s.entry.required())?;
        let encoding = s.entry.encoding();
        match s.data {
            Ok(_) if encoding != container::ENCODING_CODEC => st.set(
                "error",
                format!("encoding {encoding} this game does not know (made by a newer game)"),
            )?,
            Ok(bytes) if lazy => st.set("data", lua.create_string(&bytes)?)?,
            Ok(bytes) => match decode_lua(lua, &bytes) {
                Ok(v) => st.set("data", v)?,
                Err(err) => st.set("error", format!("undecodable: {err}"))?,
            },
            Err(err) => st.set("error", err.to_string())?,
        }
        list.raw_set(i + 1, st)?;
    }
    t.set("sections", list)?;
    t.set("readMs", read_ms)?;
    t.set("decodeMs", start.elapsed().as_secs_f64() * 1000.0)?;
    Ok(t)
}

/// Builds the `SaveFile` module table.
pub fn module(lua: &Lua) -> mlua::Result<Table> {
    let m = lua.create_table()?;
    m.set("formatVersion", container::FORMAT_VERSION)?;
    m.set(
        "encode",
        lua.create_function(|lua, v: Value| lua.create_string(encode_lua(lua, v, "value")?))?,
    )?;
    m.set(
        "decode",
        lua.create_function(|lua, s: mlua::LuaString| decode_lua(lua, &s.as_bytes()))?,
    )?;
    m.set("write", lua.create_function(write)?)?;
    m.set("poll", lua.create_function(poll)?)?;
    m.set("read", lua.create_function(read)?)?;
    m.set("readAsync", lua.create_function(read_async)?)?;
    m.set("readHead", lua.create_function(read_head)?)?;
    Ok(m)
}

/// Makes `require("SaveFile")` return the module.
pub fn register(lua: &Lua) -> mlua::Result<()> {
    let loaded: Table = lua.globals().get::<Table>("package")?.get("loaded")?;
    loaded.set("SaveFile", module(lua)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lua() -> Lua {
        let lua = Lua::new();
        register(&lua).unwrap();
        lua
    }

    #[test]
    fn lua_round_trip_is_equal_and_deterministic() {
        let lua = lua();
        lua.load(
            r#"
            local SaveFile = require("SaveFile")
            local function eq(a, b)
                if type(a) ~= type(b) then return false end
                if type(a) ~= "table" then return a == b end
                for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
                for k in pairs(b) do if a[k] == nil then return false end end
                return true
            end
            local v = { 1, 2.5, "three", true, { x = -0.125, y = 1e300, [7] = "seven", [false] = 1 },
                big = 2^53, neg = -42, name = "TransformComponent", list = {}, nested = { { { "deep" } } } }
            local s = SaveFile.encode(v)
            assert(eq(SaveFile.decode(s), v), "round trip")
            -- Same data built in another key order encodes to the same bytes.
            local w = { nested = { { { "deep" } } }, list = {}, name = "TransformComponent", neg = -42, big = 2^53 }
            w[5] = { [false] = 1, [7] = "seven", y = 1e300, x = -0.125 }
            w[4] = true; w[3] = "three"; w[2] = 2.5; w[1] = 1
            assert(SaveFile.encode(w) == s, "deterministic")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn large_tables_round_trip() {
        let lua = lua();
        lua.load(
            r#"
            local SaveFile = require("SaveFile")
            local list, map = {}, {}
            for i = 1, 50000 do
                list[i] = { name = "ship " .. i, pos = { i, i * 2, i * 3 } }
                map["k" .. i] = { i }
            end
            local back = SaveFile.decode(SaveFile.encode({ list = list, map = map }))
            assert(#back.list == 50000 and back.list[50000].pos[3] == 150000 and back.list[7].name == "ship 7")
            assert(back.map.k49999[1] == 49999)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn unsavable_values_name_their_path() {
        let lua = lua();
        let err = lua
            .load(r#"return require("SaveFile").encode({ ships = { { orders = { onDone = print } } } })"#)
            .exec()
            .unwrap_err()
            .to_string();
        assert!(err.contains("value.ships[1].orders.onDone"), "{err}");
        let err = lua
            .load(r#"local t = {}; t.self = t; return require("SaveFile").encode(t)"#)
            .exec()
            .unwrap_err()
            .to_string();
        assert!(err.contains("contains itself"), "{err}");
    }

    #[test]
    fn write_read_poll_from_lua() {
        let lua = lua();
        let dir = std::env::temp_dir().join(format!("ltr-save-lua-{}", std::process::id()));
        lua.globals()
            .set("DIR", dir.to_string_lossy().to_string())
            .unwrap();
        lua.load(
            r#"
            local SaveFile = require("SaveFile")
            local path = DIR .. "/a.ltrsave"
            local stats = SaveFile.write(path, { seed = "18446744073709551615ULL", info = { name = "test" },
                sections = { { id = "rng", version = 2, data = { a = "x" } }, { id = "blob", version = 1, bytes = SaveFile.encode({ 1, 2, 3 }), compress = false } } })
            assert(stats.ok and stats.fileBytes > 64)
            local head = assert(SaveFile.readHead(path))
            assert(head.seed == "18446744073709551615" and head.info.name == "test" and head.sectionCount == 2)
            local save = assert(SaveFile.read(path))
            assert(save.sections[1].id == "rng" and save.sections[1].version == 2 and save.sections[1].data.a == "x")
            assert(save.sections[2].data[3] == 3)
            local lazy = assert(SaveFile.read(path, { lazy = true }))
            assert(type(lazy.sections[1].data) == "string" and SaveFile.decode(lazy.sections[1].data).a == "x")
            local job = SaveFile.write(DIR .. "/b.ltrsave", { seed = 1, info = {}, sections = {}, async = true })
            local result
            for _ = 1, 2000 do result = SaveFile.poll(job); if result then break end; os.execute("sleep 0.01") end
            assert(result and result.ok, "async write")
            local job = SaveFile.readAsync(path)
            local read
            for _ = 1, 2000 do read = SaveFile.poll(job); if read then break end; os.execute("sleep 0.01") end
            assert(read and read.ok and read.sections[1].id == "rng" and type(read.sections[1].data) == "string")
            assert(SaveFile.decode(read.sections[1].data).a == "x", "async read")
            local bad = SaveFile.readAsync(DIR .. "/missing.ltrsave")
            for _ = 1, 2000 do read = SaveFile.poll(bad); if read then break end; os.execute("sleep 0.01") end
            assert(read and read.ok == false and read.error)
            local missing, err = SaveFile.read(DIR .. "/missing.ltrsave")
            assert(missing == nil and err)
            "#,
        )
        .exec()
        .unwrap();
        std::fs::remove_dir_all(dir).unwrap();
    }
}
