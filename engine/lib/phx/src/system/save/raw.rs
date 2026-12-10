//! Encoding Lua values into the save codec and decoding them back, on the Lua stack
//! through the raw C API.
//!
//! mlua's `Value`s each hold a slot of a fixed-size reference stack; a save's tables
//! hold far more values than it has slots, so walking them as `Value`s fails on any
//! real save. Here a table is walked with `lua_next` and `lua_rawgeti` and every value
//! is only on the Lua stack while it is written, so the cost is bounded by the nesting
//! depth (`MAX_DEPTH`), not by the data's size.
//!
//! Both directions run inside `Lua::exec_raw`, which calls them as a protected C
//! function: they never raise a Lua error themselves (an out-of-memory error from Lua
//! is the only one), and report their own errors through their return value.

#![allow(unsafe_code)] // The Lua C API, called on the stack `Lua::exec_raw` hands over.

use std::ffi::{CStr, c_int, c_void};

use mlua::{Lua, Value, ffi};

use super::codec::{CodecError, KeyOrd, MAX_DEPTH, Reader, Token, Writer};

/// Why an encode failed, with the path to the value: segments are pushed innermost
/// first, while the recursion unwinds.
pub struct EncodeError {
    pub what: String,
    pub path: Vec<String>,
}

impl EncodeError {
    fn new(what: impl Into<String>) -> Self {
        Self {
            what: what.into(),
            path: Vec::new(),
        }
    }

    pub fn into_lua(mut self, root: &str) -> mlua::Error {
        self.path.push(root.to_string());
        self.path.reverse();
        mlua::Error::runtime(CodecError::Unsupported {
            what: self.what,
            path: self.path.join(""),
        })
    }
}

/// A map key, kept while a table's keys are sorted. A string key's bytes belong to
/// the table being written, which holds the string for as long as the walk runs.
enum Key {
    Num(f64),
    Str(*const u8, usize),
    Bool(bool),
}

impl Key {
    /// # Safety
    /// A `Str` key's table must still hold the key.
    unsafe fn ord(&self) -> KeyOrd<'_> {
        match self {
            Key::Num(n) => KeyOrd::Num(*n),
            Key::Str(p, len) => KeyOrd::Str(unsafe { std::slice::from_raw_parts(*p, *len) }),
            Key::Bool(b) => KeyOrd::Bool(*b),
        }
    }

    fn segment(&self) -> String {
        match self {
            Key::Num(n) => format!("[{n}]"),
            // SAFETY: only called while the key's table is on the stack.
            Key::Str(p, len) => format!(
                ".{}",
                String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(*p, *len) })
            ),
            Key::Bool(b) => format!("[{b}]"),
        }
    }
}

unsafe fn type_name(l: *mut ffi::lua_State, idx: c_int) -> String {
    unsafe {
        let name = ffi::lua_typename(l, ffi::lua_type(l, idx));
        CStr::from_ptr(name).to_string_lossy().into_owned()
    }
}

struct Encoder {
    w: Writer,
    open: Vec<*const c_void>,
}

impl Encoder {
    /// Writes the value at absolute stack index `idx`.
    unsafe fn value(&mut self, l: *mut ffi::lua_State, idx: c_int) -> Result<(), EncodeError> {
        unsafe {
            match ffi::lua_type(l, idx) {
                ffi::LUA_TNIL => self.w.put_nil(),
                ffi::LUA_TBOOLEAN => self.w.put_bool(ffi::lua_toboolean(l, idx) != 0),
                ffi::LUA_TNUMBER => self.w.put_number(ffi::lua_tonumber(l, idx)),
                ffi::LUA_TSTRING => {
                    let mut len = 0usize;
                    let p = ffi::lua_tolstring(l, idx, &mut len) as *const u8;
                    self.w.put_str(std::slice::from_raw_parts(p, len));
                }
                ffi::LUA_TTABLE => self.table(l, idx)?,
                10 => return Err(EncodeError::new("a cdata (convert it to plain data first)")),
                _ => return Err(EncodeError::new(format!("a {}", type_name(l, idx)))),
            }
        }
        Ok(())
    }

    unsafe fn table(&mut self, l: *mut ffi::lua_State, t: c_int) -> Result<(), EncodeError> {
        unsafe {
            let ptr = ffi::lua_topointer(l, t);
            if self.open.contains(&ptr) {
                return Err(EncodeError::new("a table that contains itself"));
            }
            if self.open.len() >= MAX_DEPTH {
                return Err(EncodeError::new(format!(
                    "data nested deeper than {MAX_DEPTH} levels"
                )));
            }
            if ffi::lua_checkstack(l, 4) == 0 {
                return Err(EncodeError::new("data nested too deep for the Lua stack"));
            }
            self.open.push(ptr);
            let result = self.table_body(l, t);
            self.open.pop();
            result
        }
    }

    unsafe fn table_body(&mut self, l: *mut ffi::lua_State, t: c_int) -> Result<(), EncodeError> {
        unsafe {
            // Count the entries, and see whether the keys are exactly 1..n.
            let mut n = 0usize;
            let mut max = 0.0f64;
            let mut is_array = true;
            ffi::lua_pushnil(l);
            while ffi::lua_next(l, t) != 0 {
                n += 1;
                if is_array {
                    if ffi::lua_type(l, -2) == ffi::LUA_TNUMBER {
                        let k = ffi::lua_tonumber(l, -2);
                        if k < 1.0 || k.fract() != 0.0 {
                            is_array = false;
                        } else if k > max {
                            max = k;
                        }
                    } else {
                        is_array = false;
                    }
                }
                ffi::lua_pop(l, 1);
            }
            if is_array && max as usize == n {
                self.w.begin_array(n);
                for i in 1..=n {
                    ffi::lua_rawgeti(l, t, i as ffi::lua_Integer);
                    let top = ffi::lua_gettop(l);
                    let r = self.value(l, top);
                    ffi::lua_pop(l, 1);
                    r.map_err(|mut e| {
                        e.path.push(format!("[{i}]"));
                        e
                    })?;
                }
                return Ok(());
            }

            let mut keys = Vec::with_capacity(n);
            ffi::lua_pushnil(l);
            while ffi::lua_next(l, t) != 0 {
                let key = match ffi::lua_type(l, -2) {
                    ffi::LUA_TNUMBER => Key::Num(ffi::lua_tonumber(l, -2)),
                    ffi::LUA_TBOOLEAN => Key::Bool(ffi::lua_toboolean(l, -2) != 0),
                    ffi::LUA_TSTRING => {
                        // lua_tolstring on a string key does not change it, so lua_next
                        // can go on from it.
                        let mut len = 0usize;
                        let p = ffi::lua_tolstring(l, -2, &mut len) as *const u8;
                        Key::Str(p, len)
                    }
                    _ => {
                        let what = format!("a table with a {} key", type_name(l, -2));
                        ffi::lua_pop(l, 2);
                        return Err(EncodeError::new(what));
                    }
                };
                keys.push(key);
                ffi::lua_pop(l, 1);
            }
            keys.sort_by(|a, b| a.ord().order(&b.ord()));
            self.w.begin_map(keys.len());
            for key in &keys {
                match key {
                    Key::Num(k) => {
                        self.w.put_number(*k);
                        ffi::lua_pushnumber(l, *k);
                    }
                    Key::Bool(b) => {
                        self.w.put_bool(*b);
                        ffi::lua_pushboolean(l, *b as c_int);
                    }
                    Key::Str(p, len) => {
                        self.w.put_str(std::slice::from_raw_parts(*p, *len));
                        ffi::lua_pushlstring(l, *p as *const _, *len);
                    }
                }
                ffi::lua_rawget(l, t);
                let top = ffi::lua_gettop(l);
                let r = self.value(l, top);
                ffi::lua_pop(l, 1);
                r.map_err(|mut e| {
                    e.path.push(key.segment());
                    e
                })?;
            }
            Ok(())
        }
    }
}

/// Encodes a Lua value; `root` names it in error messages.
pub fn encode(lua: &Lua, v: Value, root: &str) -> mlua::Result<Vec<u8>> {
    let mut out: Option<Result<Vec<u8>, EncodeError>> = None;
    // SAFETY: `exec_raw` pushes `v` as the only argument of a protected C function and
    // hands over its stack; the walk leaves the stack as it found it.
    unsafe {
        lua.exec_raw::<()>(v, |l| {
            let mut enc = Encoder {
                w: Writer::new(),
                open: Vec::new(),
            };
            let r = enc.value(l, 1);
            out = Some(r.map(|_| enc.w.into_bytes()));
            ffi::lua_settop(l, 0);
        })?;
    }
    out.expect("the encoder ran").map_err(|e| e.into_lua(root))
}

/// Pushes the decoded value onto the stack (nil after an error).
unsafe fn push_value(
    l: *mut ffi::lua_State,
    r: &mut Reader<'_>,
    depth: usize,
) -> Result<(), CodecError> {
    unsafe {
        if depth > MAX_DEPTH || ffi::lua_checkstack(l, 3) == 0 {
            return Err(CodecError::TooDeep(r.pos));
        }
        match r.token()? {
            Token::Nil => ffi::lua_pushnil(l),
            Token::Bool(b) => ffi::lua_pushboolean(l, b as c_int),
            Token::Int(i) => ffi::lua_pushnumber(l, i as f64),
            Token::Num(n) => ffi::lua_pushnumber(l, n),
            Token::Str(s) => {
                ffi::lua_pushlstring(l, s.as_ptr() as *const _, s.len());
            }
            Token::Array(n) => {
                ffi::lua_createtable(l, n.min(1 << 24) as c_int, 0);
                let t = ffi::lua_gettop(l);
                for i in 1..=n {
                    push_value(l, r, depth + 1)?;
                    ffi::lua_rawseti(l, t, i as ffi::lua_Integer);
                }
            }
            Token::Map(n) => {
                ffi::lua_createtable(l, 0, n.min(1 << 24) as c_int);
                let t = ffi::lua_gettop(l);
                for _ in 0..n {
                    let at = r.pos;
                    push_value(l, r, depth + 1)?;
                    let bad_key = match ffi::lua_type(l, -1) {
                        ffi::LUA_TNIL => true,
                        ffi::LUA_TNUMBER => ffi::lua_tonumber(l, -1).is_nan(),
                        _ => false,
                    };
                    if bad_key {
                        return Err(CodecError::BadKey(at));
                    }
                    push_value(l, r, depth + 1)?;
                    ffi::lua_rawset(l, t);
                }
            }
        }
        Ok(())
    }
}

/// Decodes data that must hold exactly one value.
pub fn decode(lua: &Lua, data: &[u8]) -> mlua::Result<Value> {
    let mut error: Option<CodecError> = None;
    // SAFETY: `exec_raw` hands over the (empty) stack of a protected C function;
    // exactly one value is left on it, the result: the decoded value (every table
    // built on the way was set into its parent), or nil after an error.
    let v = unsafe {
        lua.exec_raw::<Value>((), |l| {
            let mut r = Reader::new(data);
            let result = push_value(l, &mut r, 0).and_then(|_| r.finish());
            if let Err(e) = result {
                error = Some(e);
                ffi::lua_settop(l, 0);
                ffi::lua_pushnil(l);
            }
        })?
    };
    match error {
        Some(e) => Err(mlua::Error::runtime(format!("bad save data: {e}"))),
        None => Ok(v),
    }
}
