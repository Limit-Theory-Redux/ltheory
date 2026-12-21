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
static UNIX_HOME: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r#"(?i:/(?:home|Users)/)(?:[^\s\\/\r\n"':](?:[^\\/\r\n"':]*[^\s\\/\r\n"':])?(?P<sep>[\\/"'])|[^\s\\/\r\n"':]+)|/root\b"#,
    )
    .unwrap()
});
static WINDOWS_HOME: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r#"(?i)[a-z]:(?:\\{1,2}|/)Users(?:\\{1,2}|/)(?:[^\s\\/\r\n"':](?:[^\\/\r\n"':]*[^\s\\/\r\n"':])?(?P<sep>[\\/"'])|[^\s\\/\r\n"':]+)"#,
    )
    .unwrap()
});
/// The first line of a Rust panic: "panicked at <file>:<line>:<col>:"; the
/// message is on the next line.
static PANIC_AT: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"panicked at (\S+?):\d+:\d+:$").unwrap());
/// What the entry point adds in front of a Lua error it panics with.
const ENTRY_POINT_PREFIX: &str = "Error executing the entry point script: runtime error: ";
static LUA_FRAME: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^\s*(\S+?\.lua):\d+: in (?:function|method|upvalue|field|local) '?<?([^'>]*)'?>?")
        .unwrap()
});
static RUST_FRAME: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\s*\d+: (\S+)").unwrap());

/// A report with home folders (and so user names) replaced by `~`, and
/// without colour codes.
pub fn scrub(text: &str) -> String {
    let text = ANSI.replace_all(text, "");
    let text = WINDOWS_HOME.replace_all(&text, "~$sep");
    UNIX_HOME.replace_all(&text, "~$sep").into_owned()
}

/// A path as Linux writes it: Windows reports name the same scripts with
/// `\`, and a crash must group (and read) the same on both.
fn forward_slashes(text: &str) -> String {
    text.replace('\\', "/")
}

/// The file a path names, without its folders.
fn file_name(path: &str) -> &str {
    path.rsplit(['/', '\\']).next().unwrap_or(path)
}

/// What the crash says: the report's `Error:` line without colour codes or
/// the logger's prefix. A panic's first line only says where it happened, so
/// for one it is the message (the next line), then the file it panicked in.
pub fn error_line(report: &str) -> String {
    let mut lines = report.lines().skip_while(|l| !l.starts_with("Error: "));
    let line = lines
        .next()
        .and_then(|l| l.strip_prefix("Error: "))
        .unwrap_or("(no error line)");
    let line = forward_slashes(&ANSI.replace_all(line, ""));
    let line = line.trim();
    let text = match PANIC_AT.captures(line) {
        Some(c) => {
            let message = lines.find(|l| !l.trim().is_empty()).unwrap_or("").trim();
            let message = forward_slashes(message.trim_start_matches(ENTRY_POINT_PREFIX));
            format!("{message} (panic in {})", file_name(&c[1]))
        }
        None => LOG_LEVEL_PREFIX.replace(line, "").into_owned(),
    };
    SPACES.replace_all(text.trim(), " ").into_owned()
}

/// The `Build:` line: the game's version, as the report gives it.
pub fn build_line(report: &str) -> String {
    report
        .lines()
        .find_map(|l| l.strip_prefix("Build: "))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("?")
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
                let file = forward_slashes(&c[1]);
                let file = file.trim_start_matches("./").trim_start_matches("...");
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
        assert!(s.contains("~\\AppData\\meridian\\user.ini"));
        assert_eq!(scrub("/root/.local/x"), "~/.local/x");
        assert_eq!(scrub("/rootkit/x"), "/rootkit/x");
    }

    #[test]
    fn scrub_hides_spaces_escaped_and_mixed_case_paths() {
        let report = "\
C:\\Users\\Alpha Beta\\AppData\\Local\\meridian\\user.ini
/Users/Gamma Delta/Library/Application Support/meridian/user.ini
C:\\\\Users\\\\EpsilonUser\\\\AppData\\\\meridian\\\\user.ini
C:\\\\Users\\\\Alpha Beta\\\\AppData\\\\meridian\\\\user.ini
c:/users/ZetaUser/AppData/meridian/user.ini
/users/Eta Theta/Library/meridian/user.ini
/HOME/IotaUser/.config/meridian/user.ini
";
        let s = scrub(report);
        for leaked in [
            "Alpha",
            "Beta",
            "Gamma",
            "Delta",
            "EpsilonUser",
            "ZetaUser",
            "Eta",
            "Theta",
            "IotaUser",
        ] {
            assert!(
                !s.contains(leaked),
                "username token {leaked:?} leaked in:\n{s}"
            );
        }
        assert!(s.contains("~\\AppData\\Local\\meridian\\user.ini"));
        assert!(s.contains("~/Library/Application Support/meridian/user.ini"));
        assert!(s.contains("~\\\\AppData\\\\meridian\\\\user.ini"));
        assert!(s.contains("~/AppData/meridian/user.ini"));
        assert!(s.contains("~/Library/meridian/user.ini"));
        assert!(s.contains("~/.config/meridian/user.ini"));
    }

    #[test]
    fn scrub_does_not_overconsume_lines_or_prose() {
        assert_eq!(scrub("Error in /Users/Alice"), "Error in ~");
        assert_eq!(
            scrub("Error in /Users/Alice\nNext line"),
            "Error in ~\nNext line"
        );
        assert_eq!(
            scrub("Error in /Users/Alice failed to open"),
            "Error in ~ failed to open"
        );
        assert_eq!(
            scrub("Error in /Users/Alice: permission denied"),
            "Error in ~: permission denied"
        );
        assert_eq!(
            scrub("Error in /Users/Alice and /tmp/file.log"),
            "Error in ~ and /tmp/file.log"
        );
        assert_eq!(
            scrub("Path is \"/Users/Gamma Delta\" and \"C:\\Users\\Alpha Beta\""),
            "Path is \"~\" and \"~\""
        );
    }

    /// The same crash as `REPORT`, from Windows: `\\` in the script paths.
    fn windows_report() -> String {
        REPORT
            .replace("./script/Core/Util/", "./script/Core\\Util\\")
            .replace(
                "./script/Modules/Exploration/Managers/",
                "./script/Modules\\Exploration\\Managers\\",
            )
            .replace("./script/Shared/Tools/", "./script/Shared\\Tools\\")
            .replace("./script/States/App/", "./script/States\\App\\")
    }

    #[test]
    fn windows_paths_read_and_group_as_linux_ones() {
        let windows = windows_report();
        assert!(windows.contains("Core\\Util\\Log.lua"));
        assert_eq!(error_line(&windows), error_line(REPORT));
        assert_eq!(own_frames(&windows), own_frames(REPORT));
        assert_eq!(signature(&windows), signature(REPORT));
    }

    const PANIC: &str = "Crash report, 2026-12-17 10:13:50 UTC
Build: meridian 0.7.0 (git v0.6.1-94-g30c3f767d, built 2026-12-16 / 10:35:30 UTC)
OS: windows x86_64

Error: panic on thread 'unnamed': panicked at ~\\.cargo\\registry\\src\\kira-0.12.6\\src\\stream_manager.rs:256:13:
Trying to stop the stream when it's not running

Engine panic: panicked at ~\\.cargo\\registry\\src\\kira-0.12.6\\src\\stream_manager.rs:256:13:
Trying to stop the stream when it's not running
";

    #[test]
    fn a_panic_reads_as_its_message() {
        assert_eq!(
            error_line(PANIC),
            "Trying to stop the stream when it's not running (panic in stream_manager.rs)"
        );
        let entry = "Error: panic on thread 'unnamed': panicked at engine\\lib\\phx\\src\\engine\\main_loop.rs:307:25:
Error executing the entry point script: runtime error: ./engine/lib/phx/script/ffi_gen\\Audio.lua:82: cannot resolve symbol 'A'
";
        assert_eq!(
            error_line(entry),
            "./engine/lib/phx/script/ffi_gen/Audio.lua:82: cannot resolve symbol 'A' (panic in main_loop.rs)"
        );
    }

    #[test]
    fn panics_in_one_place_with_other_messages_are_other_crashes() {
        let other = PANIC.replace(
            "Trying to stop the stream when it's not running\n\nEngine",
            "Device lost\n\nEngine",
        );
        assert_ne!(signature(PANIC), signature(&other));
        let moved = PANIC.replace("256:13", "260:9");
        assert_eq!(signature(PANIC), signature(&moved));
    }

    #[test]
    fn scrub_drops_colour_codes() {
        assert!(!scrub(REPORT).contains('\x1b'));
        assert!(scrub(REPORT).contains("Error: Attempt to access"));
    }

    #[test]
    fn header_lines() {
        assert!(build_line(REPORT).starts_with("meridian 0.6.0"));
        assert!(repro_line(REPORT).unwrap().contains("LTR_SEED=42"));
    }
}
