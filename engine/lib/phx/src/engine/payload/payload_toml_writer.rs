//! Payload tables as TOML text, laid out for people to read (see `Toml::format`).

use std::cmp::Ordering;
use std::collections::{HashMap, HashSet};
use std::fmt::Write;

use super::{Payload, PayloadTable};

/// Where keys go: `rank`, the keys written first, by place; `inline`, the keys
/// whose arrays of tables are written one inline table to a line.
struct Layout<'a> {
    rank: HashMap<&'a str, usize>,
    inline: HashSet<&'a str>,
}

/// `table` as TOML text ending with a newline (empty for an empty table).
pub(super) fn write_table(
    table: &PayloadTable,
    key_order: &[&str],
    inline_keys: &[&str],
) -> Result<String, String> {
    let layout = Layout {
        rank: key_order.iter().enumerate().map(|(i, k)| (*k, i)).collect(),
        inline: inline_keys.iter().copied().collect(),
    };
    let mut lines = Vec::new();
    write_section(table, "", &layout, &mut lines)?;
    if lines.first().is_some_and(String::is_empty) {
        lines.remove(0);
    }
    if lines.is_empty() {
        return Ok(String::new());
    }
    let mut text = lines.join("\n");
    text.push('\n');
    Ok(text)
}

/// Whether `value` is written as a `[name]` section: a table with something in it.
fn is_section(value: &Payload) -> bool {
    matches!(value, Payload::Table(table) if !table.is_empty())
}

/// Whether `value` is a filled array of filled tables, written as `[[name]]` sections.
fn is_table_array(value: &Payload) -> bool {
    match value {
        Payload::Array(items) => !items.is_empty() && items.iter().all(is_section),
        _ => false,
    }
}

/// `table`'s entries: those the layout ranks first, in its order, then the rest sorted.
fn sorted<'t>(table: &'t PayloadTable, layout: &Layout) -> Vec<(&'t str, &'t Payload)> {
    let mut entries: Vec<_> = table.iter().collect();
    entries.sort_by(
        |(a, _), (b, _)| match (layout.rank.get(a), layout.rank.get(b)) {
            (Some(ra), Some(rb)) => ra.cmp(rb),
            (Some(_), None) => Ordering::Less,
            (None, Some(_)) => Ordering::Greater,
            (None, None) => a.cmp(b),
        },
    );
    entries
}

/// Whether `table` has a value written as `key = value` in its own section.
fn has_own_values(table: &PayloadTable, layout: &Layout) -> bool {
    table.iter().any(|(key, value)| {
        !is_section(value) && !(!layout.inline.contains(key) && is_table_array(value))
    })
}

/// Writes `table`'s lines: its own values, then its tables as `[path.key]`
/// sections and its arrays of tables as `[[path.key]]` ones, in key order.
fn write_section(
    table: &PayloadTable,
    path: &str,
    layout: &Layout,
    lines: &mut Vec<String>,
) -> Result<(), String> {
    let entries = sorted(table, layout);
    for (key, value) in &entries {
        let inline = layout.inline.contains(key);
        if !is_section(value) && (inline || !is_table_array(value)) {
            let line = format!("{} = {}", key_text(key), value_text(value, layout, inline)?);
            lines.push(line);
        }
    }
    for (key, value) in &entries {
        let name = if path.is_empty() {
            key_text(key)
        } else {
            format!("{path}.{}", key_text(key))
        };
        match value {
            Payload::Table(sub) if is_section(value) => {
                // A table of tables needs no header of its own.
                if has_own_values(sub, layout) {
                    lines.push(String::new());
                    lines.push(format!("[{name}]"));
                }
                write_section(sub, &name, layout, lines)?;
            }
            Payload::Array(items) if !layout.inline.contains(key) && is_table_array(value) => {
                for item in items.iter() {
                    let Payload::Table(item) = item else {
                        unreachable!("is_table_array checked the items");
                    };
                    lines.push(String::new());
                    lines.push(format!("[[{name}]]"));
                    write_section(item, &name, layout, lines)?;
                }
            }
            _ => {}
        }
    }
    Ok(())
}

/// `value` on one line; or, for an array under a key the layout lists as
/// inline (`one_per_line`), one item to a line.
fn value_text(value: &Payload, layout: &Layout, one_per_line: bool) -> Result<String, String> {
    let items: Vec<String> = match value {
        Payload::Lua(_) => return Err("a Lua payload can't be written".into()),
        Payload::Bool(v) => return Ok(v.to_string()),
        Payload::I8(v) => return Ok(v.to_string()),
        Payload::U8(v) => return Ok(v.to_string()),
        Payload::I16(v) => return Ok(v.to_string()),
        Payload::U16(v) => return Ok(v.to_string()),
        Payload::I32(v) => return Ok(v.to_string()),
        Payload::U32(v) => return Ok(v.to_string()),
        Payload::I64(v) => return Ok(v.to_string()),
        Payload::U64(v) => return Ok(v.to_string()),
        Payload::F32(v) => return Ok(number_text(*v as f64)),
        Payload::F64(v) => return Ok(number_text(*v)),
        Payload::String(v) => return Ok(string_text(v)),
        Payload::Table(table) if !table.is_empty() => {
            let mut parts = Vec::with_capacity(table.len());
            for (key, item) in sorted(table, layout) {
                parts.push(format!(
                    "{} = {}",
                    key_text(key),
                    value_text(item, layout, false)?
                ));
            }
            return Ok(format!("{{ {} }}", parts.join(", ")));
        }
        Payload::Table(_) => Vec::new(),
        Payload::BoolArray(v) => v.iter().map(bool::to_string).collect(),
        Payload::I8Array(v) => v.iter().map(i8::to_string).collect(),
        Payload::U8Array(v) => v.iter().map(u8::to_string).collect(),
        Payload::I16Array(v) => v.iter().map(i16::to_string).collect(),
        Payload::U16Array(v) => v.iter().map(u16::to_string).collect(),
        Payload::I32Array(v) => v.iter().map(i32::to_string).collect(),
        Payload::U32Array(v) => v.iter().map(u32::to_string).collect(),
        Payload::I64Array(v) => v.iter().map(i64::to_string).collect(),
        Payload::U64Array(v) => v.iter().map(u64::to_string).collect(),
        Payload::F32Array(v) => v.iter().map(|n| number_text(*n as f64)).collect(),
        Payload::F64Array(v) => v.iter().map(|n| number_text(*n)).collect(),
        Payload::StringArray(v) => v.iter().map(|s| string_text(s)).collect(),
        Payload::Array(v) => {
            let mut parts = Vec::with_capacity(v.len());
            for item in v.iter() {
                parts.push(value_text(item, layout, false)?);
            }
            parts
        }
    };
    Ok(if items.is_empty() {
        "[]".into()
    } else if one_per_line {
        format!("[\n  {},\n]", items.join(",\n  "))
    } else {
        format!("[{}]", items.join(", "))
    })
}

/// A key as written: bare when it's only ASCII letters, digits, `_` and `-`.
fn key_text(key: &str) -> String {
    let bare = !key.is_empty()
        && key
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-');
    if bare {
        key.to_string()
    } else {
        string_text(key)
    }
}

/// A basic string, with quotes, backslashes and control characters escaped.
fn string_text(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c < ' ' || c == '\u{7f}' => {
                let _ = write!(out, "\\u{:04X}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// A number: whole ones (below 2^53) as integers, others with up to 14
/// significant digits (always with a `.` or an exponent).
pub(super) fn number_text(v: f64) -> String {
    if v.is_nan() {
        return "nan".into();
    }
    if v.is_infinite() {
        return if v > 0.0 { "inf" } else { "-inf" }.into();
    }
    if v.fract() == 0.0 && v.abs() < 9_007_199_254_740_992.0 {
        return format!("{v:.0}");
    }
    let s = significant_digits(v, 14);
    if s.contains(['.', 'e']) { s } else { s + ".0" }
}

/// `v` like C's `%.{digits}g`: fixed or with an exponent, whichever is
/// shorter for its size, without trailing zeros.
fn significant_digits(v: f64, digits: usize) -> String {
    let scientific = format!("{:.*e}", digits - 1, v);
    let (mantissa, exponent) = scientific
        .split_once('e')
        .expect("the e format has an exponent");
    let exponent: i32 = exponent.parse().expect("the exponent is a number");
    let trim = |s: &str| {
        if s.contains('.') {
            s.trim_end_matches('0').trim_end_matches('.').to_string()
        } else {
            s.to_string()
        }
    };
    if exponent < -4 || exponent >= digits as i32 {
        let sign = if exponent < 0 { '-' } else { '+' };
        format!("{}e{sign}{:02}", trim(mantissa), exponent.abs())
    } else {
        let decimals = (digits as i32 - 1 - exponent).max(0) as usize;
        trim(&format!("{v:.decimals$}"))
    }
}

#[cfg(test)]
mod tests {
    use super::super::{PayloadArray, Toml};
    use super::*;

    #[test]
    fn numbers_read_like_c_g14() {
        let cases = [
            (1920.0, "1920"),
            (-3.0, "-3"),
            (0.1, "0.1"),
            (2.5, "2.5"),
            (1.0 / 3.0, "0.33333333333333"),
            (123456.789, "123456.789"),
            (1e20, "1e+20"),
            (1e-7, "1e-07"),
            (0.0001, "0.0001"),
            (f64::NAN, "nan"),
            (f64::NEG_INFINITY, "-inf"),
        ];
        for (value, text) in cases {
            assert_eq!(number_text(value), text, "{value}");
        }
    }

    #[test]
    fn tables_and_arrays_of_tables_are_laid_out() {
        let mut item = PayloadTable::new();
        item.add("x", Payload::F64(960.0));
        item.add("element", Payload::String("speed-tape".into()));
        let mut mode = PayloadTable::new();
        mode.add(
            "items",
            Payload::from_array(PayloadArray::from(vec![Payload::from_table(item)])),
        );
        mode.add("name", Payload::String("Roaming".into()));
        let mut modes = PayloadTable::new();
        modes.add("roaming", Payload::from_table(mode));
        let mut root = PayloadTable::new();
        root.add("modes", Payload::from_table(modes));
        root.add("version", Payload::F64(1.0));
        let text = Toml::format(
            &Payload::from_table(root),
            &["version", "name", "element"],
            &["items"],
        );
        assert_eq!(
            text.as_deref(),
            Some(
                "version = 1\n\n[modes.roaming]\nname = \"Roaming\"\nitems = [\n  { element = \"speed-tape\", x = 960 },\n]\n"
            )
        );
    }

    #[test]
    fn what_is_written_reads_back() {
        let text = "a = [1, \"b\", true]\nlist = [[1, 2], [3]]\n\n[[rows]]\nname = \"one\"\n";
        let parsed = Toml::parse(text);
        let payload = parsed.payload().expect("valid TOML");
        assert_eq!(Toml::format(payload, &[], &[]).as_deref(), Some(text));
    }

    #[test]
    fn mistakes_name_their_line() {
        let parsed = Toml::parse("a = 1\nb = \n");
        let err = parsed.error().expect("broken TOML");
        assert!(err.starts_with("line 2, column "), "{err}");
        let inline = Toml::parse("p = { x = 1,\n y = 2 }\n");
        assert!(
            inline.error().is_some_and(|e| !e.contains('\n')),
            "one line"
        );
        assert!(
            Toml::parse("when = 1979-05-27")
                .error()
                .is_some_and(|e| e.contains("date"))
        );
    }
}
