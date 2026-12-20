//! Reading a crash report: what it is about (the signature that groups
//! reports of the same crash), its headline, and a copy with personal
//! details taken out.
//!
//! The report is the text `engine/lib/phx/src/crash.rs` writes: a header
//! (`Build:`, `OS:`), `Error: ...`, then sections such as `Lua traceback:`,
//! `Engine panic:` and `Last N log lines:`.

use std::sync::LazyLock;

use regex::Regex;
use sha2::{Digest, Sha256};

/// Frames that only pass the error on: never what a crash is about.
const PASSING_FRAMES: &[&str] = &[
    "Core/Util/Log.lua",
    "Core/Util/GlobalRestrict.lua",
    "Core/Util/ErrorHandler.lua",
    "ffi_ext/EventBus.lua",
    "script/Init.lua",
    "script/Main.lua",
];

/// How many of the report's own frames go into the signature.
const SIGNATURE_FRAMES: usize = 3;

static ANSI: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\x1b\[[0-9;]*[A-Za-z]").unwrap());
static HEX: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"0x[0-9a-fA-F]+").unwrap());
static NUMBER: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\d+").unwrap());
static SPACES: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s+").unwrap());
static LOG_LEVEL_PREFIX: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^\./script/Core/Util/Log\.lua:\d+:\s*(Error:\s*)?").unwrap());
static UNIX_HOME: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(/home|/Users)/[^/\s:]+|/root\b").unwrap());
static WINDOWS_HOME: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)[a-z]:\\Users\\[^\\\s:]+").unwrap());
static LUA_FRAME: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^\s*(\S+?\.lua):\d+: in (?:function|method|upvalue|field|local) '?<?([^'>]*)'?>?")
        .unwrap()
});
static RUST_FRAME: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\s*\d+: (\S+)").unwrap());

/// A report with home folders (and so user names) replaced by `~`.
pub fn scrub(text: &str) -> String {
    let text = WINDOWS_HOME.replace_all(text, "~");
    UNIX_HOME.replace_all(&text, "~").into_owned()
}

/// The report's `Error:` line without colour codes: what the crash says.
pub fn error_line(report: &str) -> String {
    let line = report
        .lines()
        .find_map(|l| l.strip_prefix("Error: "))
        .unwrap_or("(no error line)");
    let line = ANSI.replace_all(line, "");
    let line = LOG_LEVEL_PREFIX.replace(line.trim(), "");
    SPACES.replace_all(line.trim(), " ").into_owned()
}

/// The `Build:` line: the game's version, as the report gives it.
pub fn build_line(report: &str) -> String {
    report
        .lines()
        .find_map(|l| l.strip_prefix("Build: "))
        .unwrap_or("?")
        .trim()
        .to_string()
}

/// The `Repro:` line, if the report has one.
pub fn repro_line(report: &str) -> Option<String> {
    report
        .lines()
        .find_map(|l| l.strip_prefix("Repro: "))
        .map(|l| l.trim().to_string())
}

/// The first of the report's own frames (Lua first, then the engine's):
/// "file:function", without line numbers, which move with every edit.
fn own_frames(report: &str) -> Vec<String> {
    let mut frames = Vec::new();
    let mut section = "";
    for line in report.lines() {
        // A section's heading ("Lua traceback:"), not Lua's own first line
        // inside it ("stack traceback:")
        if !line.starts_with(char::is_whitespace)
            && line.ends_with(':')
            && line != "stack traceback:"
        {
            section = line;
            continue;
        }
        if frames.len() >= SIGNATURE_FRAMES {
            break;
        }
        if section.starts_with("Lua traceback") {
            if let Some(c) = LUA_FRAME.captures(line) {
                let file = c[1].trim_start_matches("./").trim_start_matches("...");
                if PASSING_FRAMES.iter().any(|p| file.ends_with(p)) {
                    continue;
                }
                // Only the game's and the engine's own scripts
                if !(file.starts_with("script/") || file.starts_with("engine/")) {
                    continue;
                }
                frames.push(format!("{file}:{}", &c[2]));
            }
        } else if (section.starts_with("Engine backtrace") || section.starts_with("Backtrace"))
            && let Some(c) = RUST_FRAME.captures(line)
        {
            let name = &c[1];
            if name.starts_with("phx::") || name.starts_with("internal::") {
                frames.push(name.to_string());
            }
        }
    }
    frames
}

/// The error line with what changes between two runs of the same crash
/// (addresses, numbers, spacing) taken out.
fn normalized_error(report: &str) -> String {
    let e = error_line(report);
    let e = HEX.replace_all(&e, "ADDR");
    let e = NUMBER.replace_all(&e, "N");
    e.to_lowercase()
}

/// What groups reports of the same crash: 12 hex characters from the
/// normalized error and the first few of the game's own frames.
pub fn signature(report: &str) -> String {
    let mut h = Sha256::new();
    h.update(normalized_error(report).as_bytes());
    for f in own_frames(report) {
        h.update(b"\n");
        h.update(f.as_bytes());
    }
    let digest = h.finalize();
    digest.iter().take(6).map(|b| format!("{b:02x}")).collect()
}

/// A short title for the crash's issue.
pub fn headline(report: &str) -> String {
    let e = error_line(report);
    if e.chars().count() <= 90 {
        e
    } else {
        format!("{}…", e.chars().take(89).collect::<String>())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REPORT: &str = "Crash report, 2026-12-15 10:58:20
Build: meridian 0.6.0 (git v0.6.0-2-g132ae02M, built 2026-12-13)
OS: linux x86_64

Error: ./script/Core/Util/Log.lua:45: \x1b[43m \x1b[0m \x1b[33;1mError: Attempt to access undefined global variable 'CoreComponents'\x1b[0m

Repro: LTR_AUTOSTART=1 LTR_SEED=42 LTR_SCENARIO=Sandbox ./target/release-fast/meridian

Lua traceback:
stack traceback:
\t[C]: in function 'error'
\t./script/Core/Util/Log.lua:45: in function 'Error'
\t./script/Core/Util/GlobalRestrict.lua:10: in function '__index'
\t./script/Modules/Exploration/Managers/SalvageSites.lua:322: in function 'walk'
\t./script/Shared/Tools/Repro.lua:90: in function 'probe'
\t./script/States/App/Meridian.lua:931: in function 'callback'
\t./script/Main.lua:157: in function <./script/Main.lua:156>

Last 2 log lines:
2026-12-15T10:54:26.466889Z  WARN [lua] Cannot open config file: /home/alice/.local/share/meridian/user.ini
2026-12-15T10:54:26.466889Z  WARN [lua] C:\\Users\\Bob\\AppData\\meridian\\user.ini
";

    #[test]
    fn error_line_drops_colours_and_log_prefix() {
        assert_eq!(
            error_line(REPORT),
            "Attempt to access undefined global variable 'CoreComponents'"
        );
    }

    #[test]
    fn frames_skip_passing_frames_and_line_numbers() {
        assert_eq!(
            own_frames(REPORT),
            vec![
                "script/Modules/Exploration/Managers/SalvageSites.lua:walk",
                "script/Shared/Tools/Repro.lua:probe",
                "script/States/App/Meridian.lua:callback",
            ]
        );
    }

    #[test]
    fn signature_ignores_line_numbers_and_numbers_in_the_message() {
        let moved = REPORT.replace("SalvageSites.lua:322", "SalvageSites.lua:340");
        assert_eq!(signature(REPORT), signature(&moved));
        let other = REPORT.replace("'CoreComponents'", "'Units'");
        assert_ne!(signature(REPORT), signature(&other));
        assert_eq!(signature(REPORT).len(), 12);
    }

    #[test]
    fn scrub_hides_home_folders() {
        let s = scrub(REPORT);
        assert!(!s.contains("alice"));
        assert!(!s.contains("Bob"));
        assert!(s.contains("~/.local/share/meridian/user.ini"));
        assert_eq!(scrub("/root/.local/x"), "~/.local/x");
    }

    #[test]
    fn header_lines() {
        assert!(build_line(REPORT).starts_with("meridian 0.6.0"));
        assert!(repro_line(REPORT).unwrap().contains("LTR_SEED=42"));
    }
}
