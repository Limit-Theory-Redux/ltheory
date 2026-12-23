//! Crash reports: when the game dies, one file in `crash/` that says what
//! it was doing and how to make it happen again.
//!
//! What goes in:
//!  * the error, and the Lua traceback and/or the engine's backtrace
//!    (trimmed to the engine's and the game's own frames);
//!  * the build (version, git, build time);
//!  * facts the game set (`Engine.SetCrashFact`: scenario, seed, system ...)
//!    and the repro command made from them;
//!  * the breadcrumbs: what was in progress (`Engine.PushContext` /
//!    `PopContext`, e.g. "generating station Vega II Outpost");
//!  * the last lines of the log.
//!
//! A panic in engine code is recorded by the panic hook (`record_panic`);
//! the report is written once, at the FFI boundary or by the Lua error
//! handler, with everything known by then (`write_report`).

use std::collections::{BTreeMap, VecDeque};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

/// Lines of log kept for the report.
const TAIL_LINES: usize = 300;
/// Breadcrumbs kept (a runaway push without pops never grows past this).
const MAX_BREADCRUMBS: usize = 64;

static TAIL: Mutex<VecDeque<String>> = Mutex::new(VecDeque::new());
/// The breadcrumbs, and the pushes past MAX_BREADCRUMBS (not kept, but
/// their pops still come).
static BREADCRUMBS: Mutex<(Vec<String>, usize)> = Mutex::new((Vec::new(), 0));
static FACTS: Mutex<BTreeMap<String, String>> = Mutex::new(BTreeMap::new());
static BUILD: Mutex<String> = Mutex::new(String::new());
static PANIC: Mutex<Option<String>> = Mutex::new(None);
static WRITTEN: Mutex<Option<PathBuf>> = Mutex::new(None);

/// The build, for the report's header (the launcher's version line).
pub fn set_build(build: &str) {
    if let Ok(mut b) = BUILD.lock() {
        *b = build.to_string();
    }
}

/// Something in progress: on the report until `pop_context`.
pub fn push_context(text: &str) {
    if let Ok(mut b) = BREADCRUMBS.lock() {
        let (crumbs, overflow) = &mut *b;
        if crumbs.len() < MAX_BREADCRUMBS {
            crumbs.push(text.to_string());
        } else {
            *overflow += 1;
        }
    }
}

/// The last `push_context` is done.
pub fn pop_context() {
    if let Ok(mut b) = BREADCRUMBS.lock() {
        let (crumbs, overflow) = &mut *b;
        if *overflow > 0 {
            *overflow -= 1;
        } else {
            crumbs.pop();
        }
    }
}

/// A fact about the run for the report (`scenario`, `seed`, `system` ...);
/// an empty value removes it.
pub fn set_fact(key: &str, value: &str) {
    if let Ok(mut f) = FACTS.lock() {
        if value.is_empty() {
            f.remove(key);
        } else {
            f.insert(key.to_string(), value.to_string());
        }
    }
}

/// A panic in engine code (the panic hook): kept for the report.
pub fn record_panic(message: &str, backtrace: &str) {
    if let Ok(mut p) = PANIC.lock()
        && p.is_none()
    {
        let frames = trim_backtrace(backtrace);
        *p = Some(if names_engine_code(&frames) {
            format!("{message}\n\nEngine backtrace:\n{frames}")
        } else {
            message.to_string()
        });
    }
}

/// Whether a trimmed backtrace names any of the engine's own functions. A
/// release build has no symbols, so its frames take the names of whatever
/// exported function lies nearest (`TaskQueue_WaitTaskResult` ...): noise.
fn names_engine_code(frames: &str) -> bool {
    frames.lines().any(|l| {
        let name = l.trim_start().split_once(": ").map_or("", |(_, n)| n);
        name.starts_with("phx::") || name.starts_with("<phx::")
    })
}

/// The frames of a Rust backtrace that are the engine's or the game's own,
/// and the libraries it calls into (std, core and the panic machinery go).
pub fn trim_backtrace(backtrace: &str) -> String {
    const SKIP: [&str; 9] = [
        "std::",
        "core::",
        "alloc::",
        "__rust",
        "rust_begin_unwind",
        "<alloc::",
        "<core::",
        "<std::",
        "__libc_start",
    ];
    let mut out = String::new();
    let mut keep_location = false;
    for line in backtrace.lines() {
        let t = line.trim_start();
        if t.starts_with("at ") {
            if keep_location {
                out.push_str(line);
                out.push('\n');
            }
            continue;
        }
        // "  12: name" -> name
        let name = t.split_once(": ").map_or(t, |(_, n)| n);
        keep_location = !SKIP.iter().any(|s| name.starts_with(s)) && !name.is_empty();
        if keep_location {
            out.push_str(line);
            out.push('\n');
        }
    }
    out
}

/// A line of log for the report's tail (ANSI colour already removed).
fn push_tail(line: &str) {
    if let Ok(mut t) = TAIL.lock() {
        if t.len() >= TAIL_LINES {
            t.pop_front();
        }
        t.push_back(line.to_string());
    }
}

/// The command that starts the same game again, from the facts.
fn repro_command(facts: &BTreeMap<String, String>) -> Option<String> {
    let seed = facts.get("seed")?;
    // A launch state (a testbed: its scenario is not one the game knows)
    // starts its own scenario; the game's own are picked by LTR_SCENARIO.
    let app = facts.get("app");
    let mut cmd = match app {
        Some(_) => format!("LTR_SEED={seed}"),
        None => format!("LTR_AUTOSTART=1 LTR_SEED={seed}"),
    };
    if let (None, Some(scenario)) = (app, facts.get("scenario")) {
        cmd.push_str(&format!(" LTR_SCENARIO={scenario}"));
    }
    // The binary this run is, as started from the working directory
    let exe = std::env::current_exe().ok();
    let cwd = std::env::current_dir().ok();
    let program = match (&exe, &cwd) {
        (Some(exe), Some(cwd)) => match exe.strip_prefix(cwd) {
            Ok(relative) => format!("./{}", relative.display()),
            Err(_) => exe.display().to_string(),
        },
        _ => "./meridian".to_string(),
    };
    cmd.push_str(&format!(" {program}"));
    if let Some(app) = app {
        cmd.push_str(&format!(" {app}"));
    }
    Some(cmd)
}

/// Whether this executable is the one inside a macOS app
/// (`Meridian.app/Contents/MacOS/meridian`).
fn in_app_bundle(exe: &Path) -> bool {
    exe.parent()
        .is_some_and(|dir| dir.ends_with("Contents/MacOS"))
}

/// The folder `log/` and `crash/` go in: the working directory (""), except
/// for a macOS app, which must not write inside itself (it breaks the app's
/// signature, and a freshly downloaded app runs from a read-only copy). There
/// it is the folder that holds the settings and saves.
pub(crate) fn output_dir() -> PathBuf {
    let bundled = std::env::current_exe().is_ok_and(|exe| in_app_bundle(&exe));
    bundled
        .then(crate::crash_upload::pref_dir)
        .flatten()
        .unwrap_or_default()
}

/// Where crash reports are written.
pub(crate) fn crash_dir() -> PathBuf {
    output_dir().join("crash")
}

/// Write the crash report (once a run: later calls return the same path).
/// `lua_trace` is the Lua traceback, "" when there is none.
pub fn write_report(message: &str, lua_trace: &str) -> Option<PathBuf> {
    if let Ok(w) = WRITTEN.lock()
        && let Some(path) = w.as_ref()
    {
        return Some(path.clone());
    }
    // UTC, like the log lines and the build time
    let now = chrono::Utc::now();
    let mut text = String::new();
    text.push_str(&format!(
        "Crash report, {}\n",
        now.format("%Y-%m-%d %H:%M:%S UTC")
    ));
    if let Ok(b) = BUILD.lock() {
        text.push_str(&format!("Build: {}\n", if b.is_empty() { "?" } else { &b }));
    }
    text.push_str(&format!(
        "OS: {} {}\n\n",
        std::env::consts::OS,
        std::env::consts::ARCH
    ));
    // Log.Error colours its text for the console
    text.push_str(&format!("Error: {}\n", strip_ansi(message)));

    let facts = FACTS.lock().map(|f| f.clone()).unwrap_or_default();
    if let Some(cmd) = repro_command(&facts) {
        text.push_str(&format!("\nRepro: {cmd}\n"));
    }
    if !facts.is_empty() {
        text.push_str("\nFacts:\n");
        for (k, v) in &facts {
            text.push_str(&format!("  {k}: {v}\n"));
        }
    }
    if let Ok(b) = BREADCRUMBS.lock()
        && !b.0.is_empty()
    {
        text.push_str("\nIn progress (outermost first):\n");
        for crumb in b.0.iter() {
            text.push_str(&format!("  > {crumb}\n"));
        }
    }
    let lua_trace = lua_trace.trim();
    if !lua_trace.is_empty() {
        text.push_str(&format!("\nLua traceback:\n{lua_trace}\n"));
    }
    if let Ok(p) = PANIC.lock()
        && let Some(panic) = p.as_ref()
    {
        text.push_str(&format!("\nEngine panic: {panic}\n"));
    }
    if let Ok(t) = TAIL.lock() {
        text.push_str(&format!("\nLast {} log lines:\n", t.len()));
        for line in t.iter() {
            text.push_str(line);
            if !line.ends_with('\n') {
                text.push('\n');
            }
        }
    }

    let dir = crash_dir();
    let path = dir.join(format!("crash-{}.txt", now.format("%Y%m%d-%H%M%S")));
    let written = std::fs::create_dir_all(&dir)
        .and_then(|_| std::fs::File::create(&path))
        .and_then(|mut f| f.write_all(text.as_bytes()));
    match written {
        Ok(()) => {
            eprintln!("Crash report written to {}", path.display());
            crate::crash_upload::prune(&dir, crate::crash_upload::KEPT_PER_FOLDER);
            if let Ok(mut w) = WRITTEN.lock() {
                *w = Some(path.clone());
            }
            Some(path)
        }
        Err(e) => {
            eprintln!(
                "Could not write the crash report {}: {e}\n{text}",
                path.display()
            );
            None
        }
    }
}

/// The log writer that keeps the report's tail.
#[derive(Clone, Copy, Default)]
pub struct TailWriter;

/// The text without ANSI colour codes (ESC [ ... m).
fn strip_ansi(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' && chars.peek() == Some(&'[') {
            for d in chars.by_ref() {
                if d.is_ascii_alphabetic() {
                    break;
                }
            }
        } else {
            out.push(c);
        }
    }
    out
}

impl Write for TailWriter {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        let text = strip_ansi(&String::from_utf8_lossy(buf));
        for line in text.lines() {
            push_tail(line.trim_end());
        }
        Ok(buf.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

impl<'a> tracing_subscriber::fmt::MakeWriter<'a> for TailWriter {
    type Writer = TailWriter;

    fn make_writer(&'a self) -> Self::Writer {
        TailWriter
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_macos_app_writes_outside_the_working_directory() {
        assert!(in_app_bundle(Path::new(
            "/Applications/Meridian.app/Contents/MacOS/meridian"
        )));
        assert!(!in_app_bundle(Path::new("/home/me/meridian/bin/meridian")));
        assert_eq!(crash_dir(), PathBuf::from("crash"));
    }

    #[test]
    fn trims_std_frames_and_keeps_engine_ones() {
        let bt = "   0: std::panicking::begin_panic\n             at /rustc/x/std.rs:1:1\n   \
                  1: phx::physics::shape_cache::ShapeCache::get\n             at src/physics/shape_cache.rs:99:5\n   \
                  2: core::result::unwrap_failed\n";
        let t = trim_backtrace(bt);
        assert!(t.contains("phx::physics::shape_cache"));
        assert!(t.contains("shape_cache.rs:99"));
        assert!(!t.contains("std::panicking"));
        assert!(!t.contains("unwrap_failed"));
    }

    #[test]
    fn a_backtrace_without_engine_names_is_noise() {
        assert!(names_engine_code(
            "   1: phx::physics::shape_cache::ShapeCache::get\n"
        ));
        assert!(names_engine_code(
            "   3: <phx::audio::Audio as Drop>::drop\n"
        ));
        assert!(!names_engine_code(
            "   0: TaskQueue_WaitTaskResult\n   1: WorkerId_ToString\n  13: <unknown>\n"
        ));
    }

    #[test]
    fn strips_colour_codes() {
        assert_eq!(
            strip_ansi("\u{1b}[41m \u{1b}[0m \u{1b}[31;1;40mERROR\u{1b}[0m"),
            "  ERROR"
        );
    }

    #[test]
    fn repro_needs_a_seed() {
        let mut f = BTreeMap::new();
        assert!(repro_command(&f).is_none());
        f.insert("seed".to_string(), "9115519868236009547".to_string());
        f.insert("scenario".to_string(), "sandbox".to_string());
        let cmd = repro_command(&f).expect("a command");
        assert!(cmd.contains("LTR_SEED=9115519868236009547"));
        assert!(cmd.contains("LTR_SCENARIO=sandbox"));
    }

    #[test]
    fn repro_of_a_launch_state_runs_it() {
        let mut f = BTreeMap::new();
        f.insert("seed".to_string(), "1".to_string());
        f.insert("scenario".to_string(), "WeaponTestbed".to_string());
        f.insert("app".to_string(), "Testbeds/WeaponSystem".to_string());
        let cmd = repro_command(&f).expect("a command");
        assert!(!cmd.contains("LTR_SCENARIO"));
        assert!(!cmd.contains("LTR_AUTOSTART"));
        assert!(cmd.ends_with(" Testbeds/WeaponSystem"));
    }
}
