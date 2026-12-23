//! Sending crash reports to the crash relay (`tools/crash-relay`).
//!
//! A report is written in `crash/` when the game dies; the next launch sends
//! what is there, on a background thread started before any script runs (a
//! game that dies while starting up must not keep its reports from ever
//! going out), and moves each file it sent to
//! `crash/sent/`. A file the relay refuses (bad key, too large, malformed)
//! goes to `crash/rejected/`; anything else (offline, relay down, rate
//! limited) leaves it for the launch after. Each of the three folders keeps
//! its newest `KEPT_PER_FOLDER` reports; older ones are deleted at launch
//! and when a new report is written, so the cap holds with uploads off.
//!
//! The relay's address and key come from `MERIDIAN_CRASH_URL` and `MERIDIAN_CRASH_KEY`
//! at run time, else from the same names at build time (the release build
//! bakes them in). With neither, nothing is sent.

use std::hash::{BuildHasher, Hasher};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use regex::{NoExpand, RegexBuilder};
use tracing::{debug, info, warn};

/// Where the game keeps its settings and this install's id: the folder Lua
/// knows as `Directory.GetPrefPath(Config.org, Config.app)` (see
/// `script/Config/App.lua`).
const PREF_ORG: &str = "Meridian";
const PREF_APP: &str = "Meridian";

/// The settings folder (made if it isn't there).
pub(crate) fn pref_dir() -> Option<PathBuf> {
    crate::system::Directory::get_pref_path(PREF_ORG, PREF_APP).map(PathBuf::from)
}

/// The upload thread, while it may still be going.
static UPLOAD: Mutex<Option<JoinHandle<()>>> = Mutex::new(None);
/// How long the game waits at exit for an upload still going: a game that
/// dies while starting up would otherwise end it before anything is sent.
const WAIT_AT_EXIT: Duration = Duration::from_secs(10);

/// At most this many reports a launch; the rest wait for the next.
const MAX_PER_LAUNCH: usize = 10;
/// Reports kept in each of `crash/`, `crash/sent/` and `crash/rejected/`.
pub(crate) const KEPT_PER_FOLDER: usize = 50;
/// A report larger than this is cut (the relay takes 256 KB a request).
const MAX_REPORT_BYTES: usize = 200 * 1024;

fn endpoint() -> Option<(String, String)> {
    // The run-time variable, else the one the build saw; "" counts as unset.
    let pick = |run: Option<String>, built: Option<&str>| {
        run.filter(|v| !v.trim().is_empty())
            .or_else(|| built.filter(|v| !v.trim().is_empty()).map(str::to_owned))
            .map(|v| v.trim().to_owned())
    };
    let url = pick(
        std::env::var("MERIDIAN_CRASH_URL").ok(),
        option_env!("MERIDIAN_CRASH_URL"),
    )?;
    let key = pick(
        std::env::var("MERIDIAN_CRASH_KEY").ok(),
        option_env!("MERIDIAN_CRASH_KEY"),
    )?;
    Some((format!("{}/v1/crash", url.trim_end_matches('/')), key))
}

/// At launch, before any script runs: send the reports in `crash/` on a
/// background thread, unless the player turned crash reports off.
pub fn upload_at_launch() {
    // Whether or not anything is sent, old reports must not fill the drive
    let dir = crate::crash::crash_dir();
    for folder in [dir.clone(), dir.join("sent"), dir.join("rejected")] {
        prune(&folder, KEPT_PER_FOLDER);
    }
    let Some((url, key)) = endpoint() else {
        info!("Crash upload: no relay configured, nothing sent");
        return;
    };
    let Some(pref_dir) = pref_dir() else {
        warn!("Crash upload: no settings folder, nothing sent");
        return;
    };
    let settings = std::fs::read_to_string(pref_dir.join("user.ini")).unwrap_or_default();
    if !reports_allowed(&settings) {
        info!("Crash upload: turned off in settings, nothing sent");
        return;
    }
    let pending = pending_reports(&dir);
    if pending.is_empty() {
        info!("Crash upload: no reports waiting");
        return;
    }
    // The install id: a random name for this install that lets the relay
    // tell "one player, ten crashes" from "ten players"
    let install = install_id(&pref_dir);
    info!(
        "Crash upload: sending {} report(s) in the background",
        pending.len()
    );
    let spawned = std::thread::Builder::new()
        .name("crash-upload".into())
        .spawn(move || send_all(&url, &key, &install, pending));
    match spawned {
        Ok(handle) => {
            if let Ok(mut u) = UPLOAD.lock() {
                *u = Some(handle);
            }
        }
        Err(e) => warn!("Crash upload: could not start the thread: {e}"),
    }
}

/// Before the process ends: give an upload still going up to `WAIT_AT_EXIT`
/// to finish. What it has not sent by then goes on the next launch.
pub fn finish() {
    let Some(handle) = UPLOAD.lock().ok().and_then(|mut u| u.take()) else {
        return;
    };
    // The upload thread itself panicking: it cannot wait for itself
    if handle.thread().id() == std::thread::current().id() {
        return;
    }
    let deadline = Instant::now() + WAIT_AT_EXIT;
    while !handle.is_finished() && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(50));
    }
    if handle.is_finished() {
        let _ = handle.join();
    } else {
        info!("Crash upload: still sending at exit; the rest go on the next launch");
    }
}

/// The reports waiting in `dir`, oldest first.
fn pending_reports(dir: &Path) -> Vec<PathBuf> {
    let mut files = reports_in(dir);
    files.truncate(MAX_PER_LAUNCH);
    files
}

/// Delete all but the newest `keep` reports in `dir`.
pub(crate) fn prune(dir: &Path, keep: usize) {
    let files = reports_in(dir);
    let extra = files.len().saturating_sub(keep);
    for path in &files[..extra] {
        if let Err(e) = std::fs::remove_file(path) {
            warn!("Crash reports: could not delete {}: {e}", path.display());
        }
    }
}

/// The crash reports in `dir` (`crash-*.txt`), oldest first.
fn reports_in(dir: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut files: Vec<PathBuf> = entries
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| {
            p.is_file()
                && p.extension().is_some_and(|e| e == "txt")
                && p.file_name()
                    .and_then(|n| n.to_str())
                    .is_some_and(|n| n.starts_with("crash-"))
        })
        .collect();
    // The names carry the time, so by name is by age.
    files.sort();
    files
}

/// Whether user.ini lets crash reports go out: `sendCrashReports` in its
/// `[privacy]` section (as `script/Core/Util/InitFiles.lua` writes it). On
/// unless it says otherwise, as in the game's defaults.
fn reports_allowed(user_ini: &str) -> bool {
    let mut in_privacy = false;
    for line in user_ini.lines() {
        let line = line.trim();
        if let Some(section) = line.strip_prefix('[').and_then(|l| l.strip_suffix(']')) {
            in_privacy = section.trim().eq_ignore_ascii_case("privacy");
        } else if in_privacy
            && let Some((key, value)) = line.split_once('=')
            && key.trim().eq_ignore_ascii_case("sendCrashReports")
        {
            let value = value.trim().to_ascii_lowercase();
            return !matches!(value.as_str(), "false" | "0" | "no" | "off");
        }
    }
    true
}

fn install_id(pref_dir: &Path) -> String {
    let path = pref_dir.join("install-id");
    if let Ok(id) = std::fs::read_to_string(&path) {
        let id = id.trim();
        if id.len() == 32 && id.chars().all(|c| c.is_ascii_hexdigit()) {
            return id.to_owned();
        }
    }
    let id = random_hex32();
    if let Err(e) = std::fs::create_dir_all(pref_dir).and_then(|_| std::fs::write(&path, &id)) {
        warn!("Crash upload: could not save {}: {e}", path.display());
    }
    id
}

/// 128 random bits as hex: the std hasher's keys are random a process.
fn random_hex32() -> String {
    let mut out = String::with_capacity(32);
    for salt in 0..2u64 {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u64(salt);
        h.write_u128(
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or_default(),
        );
        h.write_u32(std::process::id());
        out.push_str(&format!("{:016x}", h.finish()));
    }
    out
}

/// `text` without the player's home directory and user name.
fn scrub(text: &str) -> String {
    let home = directories::BaseDirs::new().map(|dirs| dirs.home_dir().display().to_string());
    let env_names: Vec<String> = ["USER", "USERNAME"]
        .into_iter()
        .filter_map(|var| std::env::var(var).ok())
        .collect();
    let usernames: Vec<&str> = env_names.iter().map(String::as_str).collect();
    scrub_with(text, home.as_deref(), &usernames)
}

fn scrub_with(text: &str, home: Option<&str>, usernames: &[&str]) -> String {
    let mut text = text.to_owned();
    if let Some(home) = home {
        text = replace_home_dir(&text, home);
    }
    for name in usernames {
        if name.len() >= 3 {
            text = replace_case_insensitive(&text, name, "<user>");
        }
    }
    text
}

/// Replace `home` case-insensitively across single backslashes, double
/// backslashes, and forward slashes.
fn replace_home_dir(text: &str, home: &str) -> String {
    let trimmed = home.trim_end_matches(['/', '\\']);
    if trimmed.len() <= 1 || (trimmed.len() == 2 && trimmed.ends_with(':')) {
        return text.to_owned();
    }
    let mut pattern = String::with_capacity(trimmed.len() * 2);
    for (i, part) in trimmed.split(['/', '\\']).enumerate() {
        if i > 0 {
            pattern.push_str(r"(?:\\{1,2}|/)");
        }
        pattern.push_str(&regex::escape(part));
    }
    match RegexBuilder::new(&pattern).case_insensitive(true).build() {
        Ok(re) => re.replace_all(text, NoExpand("~")).into_owned(),
        Err(_) => text.to_owned(),
    }
}

fn replace_case_insensitive(text: &str, needle: &str, replacement: &str) -> String {
    match RegexBuilder::new(&regex::escape(needle))
        .case_insensitive(true)
        .build()
    {
        Ok(re) => re.replace_all(text, NoExpand(replacement)).into_owned(),
        Err(_) => text.to_owned(),
    }
}

enum Outcome {
    Sent,
    Rejected(u16),
    Later(String),
}

fn send_all(url: &str, key: &str, install: &str, reports: Vec<PathBuf>) {
    let waiting = reports.len();
    let (sent, refused) = send_each(url, key, install, reports);
    let left = waiting - sent - refused;
    info!("Crash upload: {sent} sent, {refused} refused, {left} left for the next launch");
}

/// Send the reports in order; how many were sent and how many refused. The
/// first that cannot go now (offline, relay down) stops the rest.
fn send_each(url: &str, key: &str, install: &str, reports: Vec<PathBuf>) -> (usize, usize) {
    let (mut sent, mut refused) = (0, 0);
    let config = ureq::Agent::config_builder()
        .timeout_global(Some(Duration::from_secs(20)))
        .http_status_as_error(false)
        .build();
    let agent: ureq::Agent = config.into();
    for path in reports {
        let Ok(text) = std::fs::read_to_string(&path) else {
            continue;
        };
        let mut report = scrub(&text);
        if report.len() > MAX_REPORT_BYTES {
            let mut cut = MAX_REPORT_BYTES;
            while !report.is_char_boundary(cut) {
                cut -= 1;
            }
            report.truncate(cut);
            report.push_str("\n[cut]\n");
        }
        let body = serde_json::json!({ "install": install, "report": report }).to_string();
        let outcome = match agent
            .post(url)
            .header("Authorization", &format!("Bearer {key}"))
            .header("Content-Type", "application/json")
            .send(body.as_str())
        {
            Ok(resp) => match resp.status().as_u16() {
                200..=299 => Outcome::Sent,
                code @ (400 | 401 | 413) => Outcome::Rejected(code),
                code => Outcome::Later(format!("status {code}")),
            },
            Err(e) => Outcome::Later(e.to_string()),
        };
        match outcome {
            Outcome::Sent => {
                debug!("Crash report sent: {}", path.display());
                move_into(&path, "sent");
                sent += 1;
            }
            Outcome::Rejected(code) => {
                warn!("Crash report refused ({code}): {}", path.display());
                move_into(&path, "rejected");
                refused += 1;
            }
            Outcome::Later(why) => {
                // The relay is down or out of reach: the rest would fail too.
                info!("Crash upload: relay not reached ({why})");
                break;
            }
        }
    }
    (sent, refused)
}

fn move_into(path: &Path, sub: &str) {
    let (Some(dir), Some(name)) = (path.parent(), path.file_name()) else {
        return;
    };
    let dest = dir.join(sub);
    let moved = std::fs::create_dir_all(&dest).and_then(|_| std::fs::rename(path, dest.join(name)));
    if let Err(e) = moved {
        warn!("Crash upload: could not move {}: {e}", path.display());
        // Never send the same report twice.
        let _ = std::fs::remove_file(path);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn install_ids_are_hex_and_differ() {
        let a = random_hex32();
        let b = random_hex32();
        assert_eq!(a.len(), 32);
        assert!(a.chars().all(|c| c.is_ascii_hexdigit()));
        assert_ne!(a, b);
    }

    #[test]
    fn only_crash_files_are_pending() {
        let dir = std::env::temp_dir().join(format!("meridian-crash-test-{}", random_hex32()));
        std::fs::create_dir_all(dir.join("sent")).unwrap();
        for name in [
            "crash-20260102-000000.txt",
            "crash-20260101-000000.txt",
            "notes.txt",
        ] {
            std::fs::write(dir.join(name), "x").unwrap();
        }
        std::fs::write(dir.join("sent").join("crash-20250101-000000.txt"), "x").unwrap();
        let names: Vec<String> = pending_reports(&dir)
            .iter()
            .map(|p| p.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(
            names,
            ["crash-20260101-000000.txt", "crash-20260102-000000.txt"]
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn user_ini_can_turn_reports_off() {
        assert!(reports_allowed(""));
        assert!(reports_allowed("[privacy]\nsendCrashReports=true\n"));
        assert!(!reports_allowed(
            "[ui]\nx=1\n\n[privacy]\nsendCrashReports=false\n"
        ));
        assert!(!reports_allowed("[Privacy]\n  SendCrashReports = 0\n"));
        // The same key in another section is not the setting
        assert!(reports_allowed("[ui]\nsendCrashReports=false\n"));
    }

    #[test]
    fn prune_keeps_the_newest_reports() {
        let dir = std::env::temp_dir().join(format!("meridian-crash-test-{}", random_hex32()));
        std::fs::create_dir_all(&dir).unwrap();
        for day in 1..=5 {
            std::fs::write(dir.join(format!("crash-2026010{day}-000000.txt")), "x").unwrap();
        }
        std::fs::write(dir.join("notes.txt"), "x").unwrap();
        prune(&dir, 2);
        let mut left: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(
            left,
            [
                "crash-20260104-000000.txt",
                "crash-20260105-000000.txt",
                "notes.txt"
            ]
        );
        prune(&dir.join("missing"), 2);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn scrub_redacts_windows_spaces_escaped_and_mixed_case_paths() {
        let input = "\
C:\\Users\\Alpha Beta\\AppData\\Local\\meridian\\user.ini
c:\\users\\alpha beta\\AppData\\Local\\meridian\\user.ini
C:\\\\Users\\\\Alpha Beta\\\\AppData\\\\meridian\\\\user.ini
c:/users/Alpha Beta/AppData/meridian/user.ini
Logged in as alpha beta
";
        let out = scrub_with(input, Some(r"C:\Users\Alpha Beta"), &["Alpha Beta"]);
        assert!(!out.contains("Alpha"));
        assert!(!out.contains("Beta"));
        assert!(!out.contains("alpha"));
        assert!(!out.contains("beta"));
        assert!(out.contains("~\\AppData\\Local\\meridian\\user.ini"));
        assert!(out.contains("~\\\\AppData\\\\meridian\\\\user.ini"));
        assert!(out.contains("~/AppData/meridian/user.ini"));
        assert!(out.contains("Logged in as <user>"));
    }

    #[test]
    fn scrub_redacts_double_escaped_and_lowercase_windows_paths() {
        let eps = scrub_with(
            r"C:\\Users\\EpsilonUser\\AppData\\meridian\\user.ini",
            Some(r"C:\Users\EpsilonUser"),
            &["EpsilonUser"],
        );
        assert_eq!(eps, r"~\\AppData\\meridian\\user.ini");

        let zeta = scrub_with(
            "c:/users/ZetaUser/AppData/meridian/user.ini",
            Some(r"C:\Users\ZetaUser"),
            &["ZetaUser"],
        );
        assert_eq!(zeta, "~/AppData/meridian/user.ini");
    }

    #[test]
    fn scrub_redacts_macos_spaces_and_respects_short_username_guard() {
        let mac = scrub_with(
            "/Users/Gamma Delta/Library/Application Support/meridian/user.ini\n/users/gamma delta/foo",
            Some("/Users/Gamma Delta"),
            &["Gamma Delta"],
        );
        assert_eq!(
            mac,
            "~/Library/Application Support/meridian/user.ini\n~/foo"
        );

        // Short usernames (< 3 bytes) must not corrupt unrelated log tokens.
        let short = scrub_with(
            "Error in /home/al/save.dat: already loaded",
            Some("/home/al"),
            &["al"],
        );
        assert_eq!(short, "Error in ~/save.dat: already loaded");
    }
}
