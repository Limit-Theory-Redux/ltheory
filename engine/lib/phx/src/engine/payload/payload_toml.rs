use toml::Value;
use tracing::error;

use super::payload_toml_writer::write_table;
use super::{Payload, PayloadArray, PayloadTable};

/// TOML text read into a payload table, or why it couldn't be read. Writes
/// payload tables as TOML text too (`format`), for files players read, edit
/// and share. Nothing in a file runs: it is only read.
///
/// Reading takes TOML 1.0 (<https://toml.io>) without dates and times: a file
/// with one is refused. Integers and floats both become `F64` payloads, like
/// Lua's numbers (exact up to 2^53). A table becomes a `PayloadTable`; an array
/// of booleans, numbers or strings becomes a typed array payload, and any other
/// array (of tables, of arrays, of mixed values, or empty) a `PayloadArray`.
pub struct Toml {
    result: Result<Payload, String>,
}

#[luajit_ffi_gen::luajit_ffi]
impl Toml {
    /// Reads TOML `text` into a payload table. Check `error` before `payload`.
    pub fn parse(text: &str) -> Self {
        Self {
            result: parse_text(text),
        }
    }

    /// The payload table read, or `None`/`nil` when the text isn't TOML.
    pub fn payload(&self) -> Option<&Payload> {
        self.result.as_ref().ok()
    }

    /// Why the text isn't TOML, starting with its line and column, or
    /// `None`/`nil` when it is.
    pub fn error(&self) -> Option<&str> {
        self.result.as_ref().err().map(String::as_str)
    }

    /// `value`, a payload table, as TOML text ending with a newline, or
    /// `None`/`nil` (with an error logged) when it isn't a table or holds a
    /// `Lua` payload.
    ///
    /// Keys named in `key_order` come first in every table, in that order; the
    /// rest follow, sorted. A table's tables are written as `[name]` sections
    /// and its arrays of tables as `[[name]]` ones, except under a key named in
    /// `inline_keys`, whose tables are written one inline table to a line.
    /// Whole numbers (below 2^53) are written as integers, others with up to 14
    /// significant digits. An empty table is written as an empty array (`[]`):
    /// Lua can't tell the two apart.
    pub fn format(value: &Payload, key_order: &[&str], inline_keys: &[&str]) -> Option<String> {
        let Payload::Table(table) = value else {
            error!(
                "Cannot write TOML: a file holds a table, not {:?}",
                value.get_type()
            );
            return None;
        };
        match write_table(table, key_order, inline_keys) {
            Ok(text) => Some(text),
            Err(err) => {
                error!("Cannot write TOML: {err}");
                None
            }
        }
    }
}

fn parse_text(text: &str) -> Result<Payload, String> {
    let table: toml::Table = text.parse().map_err(|err| describe(text, &err))?;
    table_payload(&table, "").map(Payload::from_table)
}

/// A parse error on one line, as "line L, column C: message".
fn describe(text: &str, err: &toml::de::Error) -> String {
    let message = err.message().trim_end().replace('\n', "; ");
    let Some(before) = err.span().and_then(|span| text.get(..span.start)) else {
        return message;
    };
    let line = before.matches('\n').count() + 1;
    let column = before.rsplit('\n').next().map_or(0, |l| l.chars().count()) + 1;
    format!("line {line}, column {column}: {message}")
}

fn table_payload(table: &toml::Table, path: &str) -> Result<PayloadTable, String> {
    let mut result = PayloadTable::new();
    for (key, value) in table {
        let key_path = if path.is_empty() {
            key.clone()
        } else {
            format!("{path}.{key}")
        };
        result.add(key, value_payload(value, &key_path)?);
    }
    Ok(result)
}

fn value_payload(value: &Value, path: &str) -> Result<Payload, String> {
    Ok(match value {
        Value::String(s) => Payload::String(s.clone()),
        Value::Integer(i) => Payload::F64(*i as f64),
        Value::Float(f) => Payload::F64(*f),
        Value::Boolean(b) => Payload::Bool(*b),
        Value::Datetime(_) => {
            return Err(format!("{path}: dates and times are not supported"));
        }
        Value::Array(items) => array_payload(items, path)?,
        Value::Table(table) => Payload::from_table(table_payload(table, path)?),
    })
}

fn array_payload(items: &[Value], path: &str) -> Result<Payload, String> {
    if !items.is_empty() {
        if items.iter().all(Value::is_bool) {
            return Ok(Payload::BoolArray(
                items.iter().filter_map(Value::as_bool).collect(),
            ));
        }
        if items.iter().all(|v| v.is_integer() || v.is_float()) {
            let numbers = items
                .iter()
                .filter_map(|v| v.as_float().or(v.as_integer().map(|i| i as f64)));
            return Ok(Payload::F64Array(numbers.collect()));
        }
        if items.iter().all(Value::is_str) {
            let strings = items.iter().filter_map(Value::as_str).map(str::to_string);
            return Ok(Payload::StringArray(strings.collect()));
        }
    }
    let mut result = Vec::with_capacity(items.len());
    for (i, item) in items.iter().enumerate() {
        result.push(value_payload(item, &format!("{path}[{}]", i + 1))?);
    }
    Ok(Payload::from_array(PayloadArray::from(result)))
}
