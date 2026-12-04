use super::{PayloadArray, PayloadTable, PayloadType};

/// Payload value.
#[derive(Debug, Clone, PartialEq)]
pub enum Payload {
    /// Lua object pointer/index to communicate inside scripts only
    Lua(u64),

    Bool(bool),
    I8(i8),
    U8(u8),
    I16(i16),
    U16(u16),
    I32(i32),
    U32(u32),
    I64(i64),
    U64(u64),
    F32(f32),
    F64(f64),
    String(String),

    BoolArray(Vec<bool>),
    I8Array(Vec<i8>),
    U8Array(Vec<u8>),
    I16Array(Vec<i16>),
    U16Array(Vec<u16>),
    I32Array(Vec<i32>),
    U32Array(Vec<u32>),
    I64Array(Vec<i64>),
    U64Array(Vec<u64>),
    F32Array(Vec<f32>),
    F64Array(Vec<f64>),
    StringArray(Vec<String>),

    Table(Box<PayloadTable>),
    /// List of payloads of any types: tables, arrays or a mix of values.
    Array(Box<PayloadArray>),
}

/// Payload value.
#[luajit_ffi_gen::luajit_ffi]
impl Payload {
    pub fn from_lua(value: u64) -> Self {
        Self::Lua(value)
    }

    pub fn get_lua(&self) -> u64 {
        let Self::Lua(value) = self else {
            self.type_panic("Lua");
        };
        *value
    }

    pub fn from_bool(value: bool) -> Self {
        Self::Bool(value)
    }

    pub fn get_bool(&self) -> bool {
        let Self::Bool(value) = self else {
            self.type_panic("Bool");
        };
        *value
    }

    pub fn from_i8(value: i8) -> Self {
        Self::I8(value)
    }

    pub fn get_i8(&self) -> i8 {
        let Self::I8(value) = self else {
            self.type_panic("I8");
        };
        *value
    }

    pub fn from_u8(value: u8) -> Self {
        Self::U8(value)
    }

    pub fn get_u8(&self) -> u8 {
        let Self::U8(value) = self else {
            self.type_panic("U8");
        };
        *value
    }

    pub fn from_i16(value: i16) -> Self {
        Self::I16(value)
    }

    pub fn get_i16(&self) -> i16 {
        let Self::I16(value) = self else {
            self.type_panic("I16");
        };
        *value
    }

    pub fn from_u16(value: u16) -> Self {
        Self::U16(value)
    }

    pub fn get_u16(&self) -> u16 {
        let Self::U16(value) = self else {
            self.type_panic("U16");
        };
        *value
    }

    pub fn from_i32(value: i32) -> Self {
        Self::I32(value)
    }

    pub fn get_i32(&self) -> i32 {
        let Self::I32(value) = self else {
            self.type_panic("I32");
        };
        *value
    }

    pub fn from_u32(value: u32) -> Self {
        Self::U32(value)
    }

    pub fn get_u32(&self) -> u32 {
        let Self::U32(value) = self else {
            self.type_panic("U32");
        };
        *value
    }

    pub fn from_i64(value: i64) -> Self {
        Self::I64(value)
    }

    pub fn get_i64(&self) -> i64 {
        let Self::I64(value) = self else {
            self.type_panic("I64");
        };
        *value
    }

    pub fn from_u64(value: u64) -> Self {
        Self::U64(value)
    }

    pub fn get_u64(&self) -> u64 {
        let Self::U64(value) = self else {
            self.type_panic("U64");
        };
        *value
    }

    pub fn from_f32(value: f32) -> Self {
        Self::F32(value)
    }

    pub fn get_f32(&self) -> f32 {
        let Self::F32(value) = self else {
            self.type_panic("F32");
        };
        *value
    }

    pub fn from_f64(value: f64) -> Self {
        Self::F64(value)
    }

    pub fn get_f64(&self) -> f64 {
        let Self::F64(value) = self else {
            self.type_panic("F64");
        };
        *value
    }

    pub fn from_string(value: &str) -> Self {
        Self::String(value.into())
    }

    pub fn get_string(&self) -> &str {
        let Self::String(value) = self else {
            self.type_panic("String");
        };
        value.as_str()
    }

    pub fn from_bool_array(value: &[bool]) -> Self {
        Self::BoolArray(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_bool_array_addr(&self) -> usize {
        let Self::BoolArray(value) = self else {
            self.type_panic("BoolArray");
        };

        value.as_ptr() as usize
    }

    pub fn from_i8_array(value: &[i8]) -> Self {
        Self::I8Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_i8_array_addr(&self) -> usize {
        let Self::I8Array(value) = self else {
            self.type_panic("I8Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_u8_array(value: &[u8]) -> Self {
        Self::U8Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_u8_array_addr(&self) -> usize {
        let Self::U8Array(value) = self else {
            self.type_panic("U8Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_i16_array(value: &[i16]) -> Self {
        Self::I16Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_i16_array_addr(&self) -> usize {
        let Self::I16Array(value) = self else {
            self.type_panic("I16Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_u16_array(value: &[u16]) -> Self {
        Self::U16Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_u16_array_addr(&self) -> usize {
        let Self::U16Array(value) = self else {
            self.type_panic("U16Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_i32_array(value: &[i32]) -> Self {
        Self::I32Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_i32_array_addr(&self) -> usize {
        let Self::I32Array(value) = self else {
            self.type_panic("I32Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_u32_array(value: &[u32]) -> Self {
        Self::U32Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_u32_array_addr(&self) -> usize {
        let Self::U32Array(value) = self else {
            self.type_panic("U32Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_i64_array(value: &[i64]) -> Self {
        Self::I64Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_i64_array_addr(&self) -> usize {
        let Self::I64Array(value) = self else {
            self.type_panic("I64Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_u64_array(value: &[u64]) -> Self {
        Self::U64Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_u64_array_addr(&self) -> usize {
        let Self::U64Array(value) = self else {
            self.type_panic("U64Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_f32_array(value: &[f32]) -> Self {
        Self::F32Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_f32_array_addr(&self) -> usize {
        let Self::F32Array(value) = self else {
            self.type_panic("F32Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_f64_array(value: &[f64]) -> Self {
        Self::F64Array(value.into())
    }

    /// Address of the first element of the array (cast with ffi.cast) (valid for `array_len` elements while the payload lives).
    pub fn get_f64_array_addr(&self) -> usize {
        let Self::F64Array(value) = self else {
            self.type_panic("F64Array");
        };

        value.as_ptr() as usize
    }

    pub fn from_string_array(value: &[&str]) -> Self {
        Self::StringArray(value.iter().map(|v| v.to_string()).collect())
    }

    /// Returns the string at `index` of a string array. Panics if out of range.
    pub fn get_string_array_item(&self, index: usize) -> &str {
        let Self::StringArray(value) = self else {
            self.type_panic("StringArray");
        };

        value[index].as_str()
    }

    /// Number of elements of any array payload type. Zero for non-array payloads.
    pub fn array_len(&self) -> usize {
        match self {
            Self::BoolArray(v) => v.len(),
            Self::I8Array(v) => v.len(),
            Self::U8Array(v) => v.len(),
            Self::I16Array(v) => v.len(),
            Self::U16Array(v) => v.len(),
            Self::I32Array(v) => v.len(),
            Self::U32Array(v) => v.len(),
            Self::I64Array(v) => v.len(),
            Self::U64Array(v) => v.len(),
            Self::F32Array(v) => v.len(),
            Self::F64Array(v) => v.len(),
            Self::StringArray(v) => v.len(),
            Self::Array(v) => v.len(),
            _ => 0,
        }
    }

    pub fn from_table(value: PayloadTable) -> Self {
        Self::Table(Box::new(value))
    }

    pub fn get_table(&self) -> &PayloadTable {
        let Self::Table(value) = self else {
            self.type_panic("Table");
        };
        value.as_ref()
    }

    pub fn from_array(value: PayloadArray) -> Self {
        Self::Array(Box::new(value))
    }

    pub fn get_array(&self) -> &PayloadArray {
        let Self::Array(value) = self else {
            self.type_panic("Array");
        };
        value.as_ref()
    }

    pub fn get_type(&self) -> PayloadType {
        match self {
            Self::Lua(_) => PayloadType::Lua,
            Self::Bool(_) => PayloadType::Bool,
            Self::I8(_) => PayloadType::I8,
            Self::U8(_) => PayloadType::U8,
            Self::I16(_) => PayloadType::I16,
            Self::U16(_) => PayloadType::U16,
            Self::I32(_) => PayloadType::I32,
            Self::U32(_) => PayloadType::U32,
            Self::I64(_) => PayloadType::I64,
            Self::U64(_) => PayloadType::U64,
            Self::F32(_) => PayloadType::F32,
            Self::F64(_) => PayloadType::F64,
            Self::String(_) => PayloadType::String,
            Self::BoolArray(_) => PayloadType::BoolArray,
            Self::I8Array(_) => PayloadType::I8Array,
            Self::U8Array(_) => PayloadType::U8Array,
            Self::I16Array(_) => PayloadType::I16Array,
            Self::U16Array(_) => PayloadType::U16Array,
            Self::I32Array(_) => PayloadType::I32Array,
            Self::U32Array(_) => PayloadType::U32Array,
            Self::I64Array(_) => PayloadType::I64Array,
            Self::U64Array(_) => PayloadType::U64Array,
            Self::F32Array(_) => PayloadType::F32Array,
            Self::F64Array(_) => PayloadType::F64Array,
            Self::StringArray(_) => PayloadType::StringArray,
            Self::Table(_) => PayloadType::Table,
            Self::Array(_) => PayloadType::Array,
        }
    }
}

impl Payload {
    #[inline]
    fn type_panic(&self, expected: &str) -> ! {
        panic!(
            "Cannot get {expected} type from payload of type {:?}",
            self.get_type()
        );
    }
}
