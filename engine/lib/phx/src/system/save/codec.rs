//! The value encoding inside a save's sections: a compact, tagged, self-describing
//! binary form of plain data (nil, booleans, numbers, strings, arrays and maps).
//!
//! Every value starts with a one-byte tag. Integers are zigzag LEB128 varints, other
//! numbers 8-byte little-endian `f64`s. A string's first occurrence is written in full
//! and numbered; later occurrences of the same string are written as that number
//! (`STR_REF`), so repeated field names, item ids and faction names cost a few bytes.
//! Map keys are written in one fixed order (numbers ascending, then strings bytewise,
//! then `false`, `true`), so equal data always encodes to equal bytes whatever order
//! the producer iterated its keys in.
//!
//! The layout is specified in `doc/script/savegame.md`; a change to it is a change of
//! the container's format version (`container::FORMAT_VERSION`).

use std::cmp::Ordering;
use std::collections::HashMap;

pub const TAG_NIL: u8 = 0x00;
pub const TAG_FALSE: u8 = 0x01;
pub const TAG_TRUE: u8 = 0x02;
pub const TAG_INT: u8 = 0x03;
pub const TAG_F64: u8 = 0x04;
pub const TAG_STR: u8 = 0x05;
pub const TAG_STR_REF: u8 = 0x06;
pub const TAG_ARRAY: u8 = 0x07;
pub const TAG_MAP: u8 = 0x08;

/// Nesting deeper than this is refused on both sides: it guards the decoder's
/// recursion against crafted or corrupted input, and the encoder against data that
/// is not plain (a structure this deep is a bug in what is being saved).
pub const MAX_DEPTH: usize = 128;

/// Strings longer than this are written in full every time: interning pays off for
/// names and ids, not for text blobs.
const MAX_INTERNED_LEN: usize = 128;

/// The largest integer written as a varint: every integer up to 2^53 is exact in an
/// `f64` (which is what a Lua number is).
const MAX_EXACT_INT: f64 = 9_007_199_254_740_992.0;

#[derive(Debug, thiserror::Error, PartialEq)]
pub enum CodecError {
    #[error("unexpected end of data at byte {0}")]
    Truncated(usize),
    #[error("unknown tag 0x{tag:02x} at byte {at}")]
    BadTag { tag: u8, at: usize },
    #[error("string reference {index} at byte {at} names no earlier string")]
    BadStringRef { index: u64, at: usize },
    #[error("varint too long at byte {0}")]
    BadVarint(usize),
    #[error("nesting deeper than {MAX_DEPTH} levels at byte {0}")]
    TooDeep(usize),
    #[error("{count} elements announced at byte {at}, more than the data can hold")]
    BadCount { count: u64, at: usize },
    #[error("a nil or NaN map key at byte {0}")]
    BadKey(usize),
    #[error("{0} trailing bytes after the value")]
    Trailing(usize),
    #[error("cannot save {what} at {path}")]
    Unsupported { what: String, path: String },
}

/// A decoded value, for the tests. Lua values are encoded and decoded directly
/// (`lua.rs`) without going through this type.
#[cfg(test)]
#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Nil,
    Bool(bool),
    Int(i64),
    Num(f64),
    Str(Vec<u8>),
    Array(Vec<Value>),
    /// Key-value pairs in the canonical key order.
    Map(Vec<(Value, Value)>),
}

#[cfg(test)]
impl Value {
    pub fn str(s: &str) -> Value {
        Value::Str(s.as_bytes().to_vec())
    }

    /// The value of `key` in a map with string keys.
    pub fn get(&self, key: &str) -> Option<&Value> {
        match self {
            Value::Map(entries) => entries
                .iter()
                .find(|(k, _)| matches!(k, Value::Str(s) if s == key.as_bytes()))
                .map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn as_f64(&self) -> Option<f64> {
        match self {
            Value::Int(i) => Some(*i as f64),
            Value::Num(n) => Some(*n),
            _ => None,
        }
    }

    pub fn as_str(&self) -> Option<&str> {
        match self {
            Value::Str(s) => std::str::from_utf8(s).ok(),
            _ => None,
        }
    }
}

/// The canonical order of map keys: numbers ascending, then strings bytewise, then
/// booleans (`false` first). Keys of other kinds are refused before sorting.
#[derive(Debug, Clone)]
pub enum KeyOrd<'a> {
    Num(f64),
    Str(&'a [u8]),
    Bool(bool),
}

impl KeyOrd<'_> {
    fn rank(&self) -> u8 {
        match self {
            KeyOrd::Num(_) => 0,
            KeyOrd::Str(_) => 1,
            KeyOrd::Bool(_) => 2,
        }
    }

    pub fn order(&self, other: &Self) -> Ordering {
        match (self, other) {
            (KeyOrd::Num(a), KeyOrd::Num(b)) => a.total_cmp(b),
            (KeyOrd::Str(a), KeyOrd::Str(b)) => a.cmp(b),
            (KeyOrd::Bool(a), KeyOrd::Bool(b)) => a.cmp(b),
            _ => self.rank().cmp(&other.rank()),
        }
    }
}

/// Writes values into a byte buffer, interning repeated strings.
#[derive(Default)]
pub struct Writer {
    pub buf: Vec<u8>,
    strings: HashMap<Vec<u8>, u64>,
}

impl Writer {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn into_bytes(self) -> Vec<u8> {
        self.buf
    }

    pub fn put_varint(&mut self, mut v: u64) {
        while v >= 0x80 {
            self.buf.push((v as u8) | 0x80);
            v >>= 7;
        }
        self.buf.push(v as u8);
    }

    pub fn put_nil(&mut self) {
        self.buf.push(TAG_NIL);
    }

    pub fn put_bool(&mut self, b: bool) {
        self.buf.push(if b { TAG_TRUE } else { TAG_FALSE });
    }

    pub fn put_int(&mut self, i: i64) {
        self.buf.push(TAG_INT);
        self.put_varint(((i << 1) ^ (i >> 63)) as u64);
    }

    /// A number: a varint when it is an integer an `f64` holds exactly (not `-0.0`),
    /// else the full `f64`.
    pub fn put_number(&mut self, n: f64) {
        if n.fract() == 0.0 && n.abs() <= MAX_EXACT_INT && !(n == 0.0 && n.is_sign_negative()) {
            self.put_int(n as i64);
        } else {
            self.buf.push(TAG_F64);
            self.buf.extend_from_slice(&n.to_le_bytes());
        }
    }

    pub fn put_str(&mut self, s: &[u8]) {
        if s.len() <= MAX_INTERNED_LEN {
            if let Some(&index) = self.strings.get(s) {
                self.buf.push(TAG_STR_REF);
                self.put_varint(index);
                return;
            }
            let index = self.strings.len() as u64;
            self.strings.insert(s.to_vec(), index);
        }
        self.buf.push(TAG_STR);
        self.put_varint(s.len() as u64);
        self.buf.extend_from_slice(s);
    }

    pub fn begin_array(&mut self, len: usize) {
        self.buf.push(TAG_ARRAY);
        self.put_varint(len as u64);
    }

    pub fn begin_map(&mut self, len: usize) {
        self.buf.push(TAG_MAP);
        self.put_varint(len as u64);
    }

    #[cfg(test)]
    pub fn put_value(&mut self, v: &Value) {
        match v {
            Value::Nil => self.put_nil(),
            Value::Bool(b) => self.put_bool(*b),
            Value::Int(i) => self.put_int(*i),
            Value::Num(n) => self.put_number(*n),
            Value::Str(s) => self.put_str(s),
            Value::Array(items) => {
                self.begin_array(items.len());
                for item in items {
                    self.put_value(item);
                }
            }
            Value::Map(entries) => {
                self.begin_map(entries.len());
                for (k, v) in entries {
                    self.put_value(k);
                    self.put_value(v);
                }
            }
        }
    }
}

/// Encodes one value (a whole section's data).
#[cfg(test)]
pub fn encode(v: &Value) -> Vec<u8> {
    let mut w = Writer::new();
    w.put_value(v);
    w.into_bytes()
}

/// One token of encoded data, as `Reader::token` reads it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Token<'a> {
    Nil,
    Bool(bool),
    Int(i64),
    Num(f64),
    /// A string (a back-reference is resolved to the string it names).
    Str(&'a [u8]),
    Array(usize),
    Map(usize),
}

/// Reads tokens from encoded data, resolving string references.
pub struct Reader<'a> {
    data: &'a [u8],
    pub pos: usize,
    strings: Vec<&'a [u8]>,
}

impl<'a> Reader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self {
            data,
            pos: 0,
            strings: Vec::new(),
        }
    }

    pub fn remaining(&self) -> usize {
        self.data.len() - self.pos
    }

    fn byte(&mut self) -> Result<u8, CodecError> {
        let b = *self
            .data
            .get(self.pos)
            .ok_or(CodecError::Truncated(self.pos))?;
        self.pos += 1;
        Ok(b)
    }

    fn take(&mut self, n: usize) -> Result<&'a [u8], CodecError> {
        if self.remaining() < n {
            return Err(CodecError::Truncated(self.data.len()));
        }
        let s = &self.data[self.pos..self.pos + n];
        self.pos += n;
        Ok(s)
    }

    pub fn varint(&mut self) -> Result<u64, CodecError> {
        let start = self.pos;
        let mut v: u64 = 0;
        for shift in (0..64).step_by(7) {
            let b = self.byte()?;
            v |= u64::from(b & 0x7f) << shift;
            if b & 0x80 == 0 {
                return Ok(v);
            }
        }
        Err(CodecError::BadVarint(start))
    }

    /// A count of elements that follow: each element takes at least one byte, so a
    /// count larger than what is left is corruption (and must not size an allocation).
    fn count(&mut self, per_element: usize) -> Result<usize, CodecError> {
        let at = self.pos;
        let count = self.varint()?;
        if count > (self.remaining() / per_element) as u64 {
            return Err(CodecError::BadCount { count, at });
        }
        Ok(count as usize)
    }

    pub fn token(&mut self) -> Result<Token<'a>, CodecError> {
        let at = self.pos;
        let tag = self.byte()?;
        Ok(match tag {
            TAG_NIL => Token::Nil,
            TAG_FALSE => Token::Bool(false),
            TAG_TRUE => Token::Bool(true),
            TAG_INT => {
                let z = self.varint()?;
                Token::Int(((z >> 1) as i64) ^ -((z & 1) as i64))
            }
            TAG_F64 => {
                let bytes = self.take(8)?;
                Token::Num(f64::from_le_bytes(bytes.try_into().unwrap()))
            }
            TAG_STR => {
                let len = self.count(1)?;
                let s = self.take(len)?;
                if len <= MAX_INTERNED_LEN {
                    self.strings.push(s);
                }
                Token::Str(s)
            }
            TAG_STR_REF => {
                let index = self.varint()?;
                let s = *self
                    .strings
                    .get(index as usize)
                    .ok_or(CodecError::BadStringRef { index, at })?;
                Token::Str(s)
            }
            TAG_ARRAY => Token::Array(self.count(1)?),
            TAG_MAP => Token::Map(self.count(2)?),
            tag => return Err(CodecError::BadTag { tag, at }),
        })
    }

    #[cfg(test)]
    pub fn value(&mut self, depth: usize) -> Result<Value, CodecError> {
        if depth > MAX_DEPTH {
            return Err(CodecError::TooDeep(self.pos));
        }
        Ok(match self.token()? {
            Token::Nil => Value::Nil,
            Token::Bool(b) => Value::Bool(b),
            Token::Int(i) => Value::Int(i),
            Token::Num(n) => Value::Num(n),
            Token::Str(s) => Value::Str(s.to_vec()),
            Token::Array(n) => {
                let mut items = Vec::with_capacity(n);
                for _ in 0..n {
                    items.push(self.value(depth + 1)?);
                }
                Value::Array(items)
            }
            Token::Map(n) => {
                let mut entries = Vec::with_capacity(n);
                for _ in 0..n {
                    let k = self.value(depth + 1)?;
                    let v = self.value(depth + 1)?;
                    entries.push((k, v));
                }
                Value::Map(entries)
            }
        })
    }

    /// Fails unless every byte was read.
    pub fn finish(&self) -> Result<(), CodecError> {
        match self.remaining() {
            0 => Ok(()),
            n => Err(CodecError::Trailing(n)),
        }
    }
}

/// Decodes one value that must span all of `data`.
#[cfg(test)]
pub fn decode(data: &[u8]) -> Result<Value, CodecError> {
    let mut r = Reader::new(data);
    let v = r.value(0)?;
    r.finish()?;
    Ok(v)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map(entries: Vec<(&str, Value)>) -> Value {
        Value::Map(
            entries
                .into_iter()
                .map(|(k, v)| (Value::str(k), v))
                .collect(),
        )
    }

    #[test]
    fn round_trips_every_kind() {
        let v = map(vec![
            ("a", Value::Nil),
            ("b", Value::Bool(true)),
            ("c", Value::Bool(false)),
            ("d", Value::Int(-123_456_789_012)),
            ("e", Value::Num(0.1)),
            ("f", Value::Num(f64::INFINITY)),
            ("g", Value::str("hello")),
            (
                "h",
                Value::Array(vec![
                    Value::str("hello"),
                    Value::Int(1),
                    Value::Array(vec![]),
                ]),
            ),
        ]);
        assert_eq!(decode(&encode(&v)).unwrap(), v);
    }

    #[test]
    fn integral_numbers_are_varints_and_negative_zero_is_not() {
        let mut w = Writer::new();
        w.put_number(3.0);
        assert_eq!(w.buf, vec![TAG_INT, 6]);
        let mut w = Writer::new();
        w.put_number(-0.0);
        assert_eq!(w.buf[0], TAG_F64);
        let back = decode(&w.buf).unwrap();
        assert!(matches!(back, Value::Num(n) if n == 0.0 && n.is_sign_negative()));
        let mut w = Writer::new();
        w.put_number(MAX_EXACT_INT * 2.0);
        assert_eq!(w.buf[0], TAG_F64);
    }

    #[test]
    fn repeated_strings_are_references() {
        let v = Value::Array(vec![Value::str("TransformComponent"); 3]);
        let bytes = encode(&v);
        // array tag + count, one full string, two 2-byte references
        assert_eq!(bytes.len(), 2 + 2 + 18 + 2 * 2);
        assert_eq!(decode(&bytes).unwrap(), v);
    }

    #[test]
    fn corrupt_data_is_an_error_not_a_panic() {
        let v = map(vec![
            ("name", Value::str("x")),
            ("list", Value::Array(vec![Value::Int(7); 50])),
        ]);
        let bytes = encode(&v);
        for cut in 0..bytes.len() {
            assert!(decode(&bytes[..cut]).is_err(), "cut at {cut}");
        }
        for i in 0..bytes.len() {
            for flip in [0x01u8, 0x80, 0xff] {
                let mut bad = bytes.clone();
                bad[i] ^= flip;
                let _ = decode(&bad); // must not panic or allocate wildly
            }
        }
        assert_eq!(
            decode(&[TAG_ARRAY, 0xff, 0xff, 0xff, 0x7f]),
            Err(CodecError::BadCount {
                count: 0x0fff_ffff,
                at: 1
            })
        );
        assert_eq!(
            decode(&[TAG_STR_REF, 0]),
            Err(CodecError::BadStringRef { index: 0, at: 0 })
        );
        assert_eq!(
            decode(&[0x42]),
            Err(CodecError::BadTag { tag: 0x42, at: 0 })
        );
        assert_eq!(decode(&[TAG_NIL, TAG_NIL]), Err(CodecError::Trailing(1)));
    }

    #[test]
    fn deep_nesting_is_refused() {
        let mut bytes = [TAG_ARRAY, 1].repeat(MAX_DEPTH + 2);
        bytes.push(TAG_NIL);
        assert!(matches!(decode(&bytes), Err(CodecError::TooDeep(_))));
    }

    #[test]
    fn key_order_is_numbers_strings_booleans() {
        let mut keys = [
            KeyOrd::Bool(true),
            KeyOrd::Str(b"b"),
            KeyOrd::Num(10.0),
            KeyOrd::Str(b"a"),
            KeyOrd::Num(-1.0),
            KeyOrd::Bool(false),
        ];
        keys.sort_by(|a, b| a.order(b));
        let order: Vec<String> = keys.iter().map(|k| format!("{k:?}")).collect();
        assert_eq!(
            order,
            vec![
                "Num(-1.0)",
                "Num(10.0)",
                "Str([97])",
                "Str([98])",
                "Bool(false)",
                "Bool(true)"
            ]
        );
    }
}
