//! crash-relay: takes the game's crash reports over HTTP and files them as
//! GitHub issues in a private crash repository, one issue per kind of crash
//! (its signature), with every later report of it as a comment.
//!
//! It sits behind a Cloudflare tunnel with Cloudflare's bot and WAF checks
//! skipped for its path (the game cannot pass a challenge), so it guards
//! itself: the key is checked before the body is read, an address that keeps
//! sending wrong keys is shut out, reports are limited per install, per
//! address and overall, new crashes (new issues) are limited per hour, and
//! what goes into an issue outside the report's code block cannot mention or
//! format anything.
//!
//! Configuration is all environment variables (see README.md):
//! `UPLOAD_KEY`, `GITHUB_TOKEN`, `CRASH_REPO`, and optionally `BIND`,
//! `DATA_DIR`, `RATE_PER_HOUR`, `GLOBAL_PER_HOUR`, `NEW_CRASHES_PER_HOUR`.

mod github;
mod report;
mod state;

use std::collections::HashMap;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::{DefaultBodyLimit, Request, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use github::GitHub;
use serde::Deserialize;
use serde_json::json;
use state::{Crash, Store};
use tokio::sync::Mutex;
use tower::limit::ConcurrencyLimitLayer;
use tower_http::timeout::TimeoutLayer;
use tracing::{error, info, warn};

/// The largest report taken (a report with its log tail is ~20 KB).
const MAX_BODY: usize = 256 * 1024;
/// GitHub refuses bodies past 65 536 characters; leave room for the header.
const MAX_REPORT_IN_ISSUE: usize = 60_000;
/// Reports of one crash posted as comments in full; after that a short
/// note every `NOTE_EVERY` reports, so a common crash does not flood it.
const FULL_COMMENTS: u64 = 20;
const NOTE_EVERY: u64 = 10;
/// Wrong keys one address may send an hour before it is shut out.
const BAD_KEYS_PER_HOUR: usize = 10;
/// Reports of one crash kept on disk; later ones are only counted.
const KEPT_PER_CRASH: usize = 50;
/// The most addresses and installs the rate limiter remembers at once.
const MAX_TRACKED: usize = 20_000;
/// Requests handled at once, and how long one may take (GitHub calls
/// included: each has its own 20 s timeout).
const CONCURRENCY: usize = 32;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
const HOUR: Duration = Duration::from_secs(3600);

struct App {
    upload_key: String,
    github: GitHub,
    data_dir: PathBuf,
    store: Mutex<Store>,
    limits: Mutex<Limiter>,
    /// Reports one install, and one address, may send an hour.
    rate_per_hour: usize,
    /// Reports all senders together may send an hour.
    global_per_hour: usize,
    /// New crashes (new issues) an hour.
    new_crashes_per_hour: usize,
}

#[derive(Deserialize)]
struct Upload {
    /// A random id the game keeps per install: links one machine's reports.
    install: String,
    report: String,
}

/// Sliding one-hour windows of hits, by key ("ip:...", "install:...").
#[derive(Default)]
struct Limiter {
    hits: HashMap<String, Vec<Instant>>,
}

impl Limiter {
    /// Whether `key` has room for one more hit under `max` an hour. A key
    /// not yet tracked is refused while the limiter is full of live keys.
    fn room(&mut self, key: &str, max: usize, now: Instant) -> bool {
        if let Some(hits) = self.hits.get_mut(key) {
            hits.retain(|t| now.duration_since(*t) < HOUR);
            return hits.len() < max;
        }
        if self.hits.len() >= MAX_TRACKED {
            self.hits.retain(|_, hits| {
                hits.retain(|t| now.duration_since(*t) < HOUR);
                !hits.is_empty()
            });
        }
        max > 0 && self.hits.len() < MAX_TRACKED
    }

    fn record(&mut self, key: &str, now: Instant) {
        self.hits.entry(key.to_string()).or_default().push(now);
    }
}

/// Whether every one of `keys` has room under its limit; if so, counts a
/// hit on each (all or none).
async fn admit(app: &App, keys: &[(String, usize)]) -> bool {
    let mut limits = app.limits.lock().await;
    let now = Instant::now();
    if !keys.iter().all(|(k, max)| limits.room(k, *max, now)) {
        return false;
    }
    for (k, _) in keys {
        limits.record(k, now);
    }
    true
}

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_else(|_| panic!("{name} must be set"))
}

fn env_or(name: &str, default: usize) -> usize {
    std::env::var(name)
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

fn router(app: Arc<App>) -> Router {
    Router::new()
        .route("/healthz", get(|| async { "ok" }))
        .route("/v1/crash", post(upload))
        .layer(DefaultBodyLimit::max(MAX_BODY))
        .layer(TimeoutLayer::with_status_code(
            StatusCode::REQUEST_TIMEOUT,
            REQUEST_TIMEOUT,
        ))
        .layer(ConcurrencyLimitLayer::new(CONCURRENCY))
        .with_state(app)
}

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()),
        )
        .init();

    let data_dir = PathBuf::from(std::env::var("DATA_DIR").unwrap_or_else(|_| "/data".into()));
    std::fs::create_dir_all(data_dir.join("reports")).expect("a writable DATA_DIR");
    let upload_key = env("UPLOAD_KEY");
    assert!(
        upload_key.len() >= 32,
        "UPLOAD_KEY must be at least 32 characters (openssl rand -hex 32)"
    );
    let app = Arc::new(App {
        upload_key,
        github: GitHub::new(env("GITHUB_TOKEN"), env("CRASH_REPO")),
        store: Mutex::new(Store::open(&data_dir)),
        data_dir,
        limits: Mutex::new(Limiter::default()),
        rate_per_hour: env_or("RATE_PER_HOUR", 30),
        global_per_hour: env_or("GLOBAL_PER_HOUR", 300),
        new_crashes_per_hour: env_or("NEW_CRASHES_PER_HOUR", 20),
    });

    let bind: SocketAddr = std::env::var("BIND")
        .unwrap_or_else(|_| "0.0.0.0:8787".into())
        .parse()
        .expect("BIND as host:port");
    info!("crash-relay listening on {bind}");
    let listener = tokio::net::TcpListener::bind(bind).await.expect("the port");
    axum::serve(listener, router(app))
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await
        .expect("the server");
}

/// Constant-time comparison, so the key cannot be guessed byte by byte.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len()
        && a.bytes()
            .zip(b.bytes())
            .fold(0u8, |acc, (x, y)| acc | (x ^ y))
            == 0
}

/// A short answer: the status and a fixed word or two, nothing about the
/// relay's insides.
fn answer(status: StatusCode, error: &str) -> Response {
    (status, Json(json!({ "error": error }))).into_response()
}

/// The sender's address: the header Cloudflare sets (behind the tunnel
/// every connection comes from cloudflared), else "direct" (only the host
/// and the shared network can reach the relay without the tunnel).
fn client_ip(headers: &HeaderMap) -> String {
    headers
        .get("cf-connecting-ip")
        .and_then(|v| v.to_str().ok())
        .map(|v| v.trim().chars().take(64).collect())
        .filter(|v: &String| !v.is_empty())
        .unwrap_or_else(|| "direct".to_string())
}

/// Why a report was not filed.
enum NotFiled {
    /// Too many new crashes this hour: try again later.
    Limited,
    GitHub(String),
}

impl From<String> for NotFiled {
    fn from(e: String) -> Self {
        Self::GitHub(e)
    }
}

async fn upload(State(app): State<Arc<App>>, req: Request) -> Response {
    let (parts, body) = req.into_parts();
    let ip = client_ip(&parts.headers);

    // An address that keeps sending wrong keys is shut out first, and the
    // key is checked before the body is read
    let bad = format!("bad:{ip}");
    if !app
        .limits
        .lock()
        .await
        .room(&bad, BAD_KEYS_PER_HOUR, Instant::now())
    {
        return answer(StatusCode::TOO_MANY_REQUESTS, "too many requests");
    }
    let key = parts
        .headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .unwrap_or("");
    if !same(key, &app.upload_key) {
        app.limits.lock().await.record(&bad, Instant::now());
        warn!("wrong key from {ip}");
        return answer(StatusCode::UNAUTHORIZED, "unauthorized");
    }

    let json = parts
        .headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    if !json {
        return answer(StatusCode::UNSUPPORTED_MEDIA_TYPE, "json expected");
    }
    let Ok(bytes) = axum::body::to_bytes(body, MAX_BODY).await else {
        return answer(StatusCode::PAYLOAD_TOO_LARGE, "too large");
    };
    let Ok(up) = serde_json::from_slice::<Upload>(&bytes) else {
        return answer(StatusCode::BAD_REQUEST, "bad request");
    };
    let install: String = up
        .install
        .chars()
        .filter(char::is_ascii_hexdigit)
        .take(32)
        .collect();
    // A report the game wrote has its Build line
    if install.len() < 8 || !up.report.lines().any(|l| l.starts_with("Build: ")) {
        return answer(StatusCode::BAD_REQUEST, "bad request");
    }

    let limits = [
        (format!("install:{install}"), app.rate_per_hour),
        (format!("ip:{ip}"), app.rate_per_hour),
        ("all".to_string(), app.global_per_hour),
    ];
    if !admit(&app, &limits).await {
        return answer(StatusCode::TOO_MANY_REQUESTS, "too many requests");
    }

    match file(&app, &install, &up.report).await {
        Ok((issue, signature)) => (
            StatusCode::ACCEPTED,
            Json(json!({ "issue": issue, "signature": signature })),
        )
            .into_response(),
        Err(NotFiled::Limited) => {
            warn!("new crash refused: the hour's limit of new crashes is reached");
            answer(StatusCode::TOO_MANY_REQUESTS, "too many requests")
        }
        Err(NotFiled::GitHub(e)) => {
            error!("{e}");
            answer(StatusCode::BAD_GATEWAY, "could not file the report")
        }
    }
}

/// Text from the report for an issue's title or header, outside the code
/// block: one line, no backticks (which would end inline code), no
/// mentions (an `@name` would notify someone), at most `max` characters.
fn inline(text: &str, max: usize) -> String {
    let line: String = text
        .chars()
        .filter(|c| !c.is_control())
        .map(|c| if c == '`' { '\'' } else { c })
        .take(max)
        .collect();
    line.replace('@', "@\u{200B}")
}

/// The report's `Build:` value, safe for an inline code span (never empty).
fn inline_build(report: &str) -> String {
    let build = inline(&report::build_line(report), 120);
    let build = build.trim();
    if build.is_empty() {
        "?".to_string()
    } else {
        build.to_string()
    }
}

/// The report in a fenced block, cut to what an issue can hold.
fn fenced(report: &str) -> String {
    let mut text: String = report.chars().take(MAX_REPORT_IN_ISSUE).collect();
    if text.len() < report.len() {
        text.push_str("\n… (cut: the full report is kept on the relay)");
    }
    format!("```text\n{}\n```", text.replace("```", "'''"))
}

fn non_empty_build(build: &str) -> &str {
    let trimmed = build.trim();
    if trimmed.is_empty() { "?" } else { trimmed }
}

fn format_issue_body(
    signature: &str,
    build: &str,
    install: &str,
    repro: Option<&str>,
    report: &str,
) -> String {
    let build = non_empty_build(build);
    let mut body = format!(
        "**Signature:** `{signature}`  \n**Build:** `{build}`  \n**Install:** `{install}`  \n",
    );
    if let Some(repro) = repro {
        body.push_str(&format!("**Repro:** `{}`\n", inline(repro, 300)));
    }
    body.push_str(&format!("\n{}\n", fenced(report)));
    body
}

fn format_reopen_comment(count: u64, build: &str, report: &str) -> String {
    let build = non_empty_build(build);
    format!(
        "Seen again after being closed (report {count}), build `{build}`.\n\n{}",
        fenced(report)
    )
}

fn format_full_comment(count: u64, build: &str, install: &str, report: &str) -> String {
    let build = non_empty_build(build);
    format!(
        "Report {count}, build `{build}`, install `{install}`.\n\n{}",
        fenced(report)
    )
}

fn format_summary_comment(count: u64, build: &str) -> String {
    let build = non_empty_build(build);
    format!("{count} reports so far; latest build `{build}`. Full reports are kept on the relay.")
}

/// Keep the report on disk, then file it: a new issue for a new crash, a
/// comment on its issue (opened again if it was closed) for a known one.
async fn file(app: &App, install: &str, report: &str) -> Result<(u64, String), NotFiled> {
    let report = report::scrub(report);
    let signature = report::signature(&report);
    let build = inline_build(&report);
    let stamp = chrono::Utc::now().format("%Y%m%d-%H%M%S");

    // The first reports of each crash are kept whole on disk; later ones
    // only counted, so one crash cannot fill the volume
    let dir = app.data_dir.join("reports").join(&signature);
    let kept = std::fs::read_dir(&dir).map_or(0, |d| d.count());
    if kept < KEPT_PER_CRASH {
        let saved = std::fs::create_dir_all(&dir).and_then(|_| {
            std::fs::write(dir.join(format!("{stamp}-{}.txt", &install[..8])), &report)
        });
        if let Err(e) = saved {
            warn!("could not keep the report on disk: {e}");
        }
    }

    // One report at a time: two of a new crash must not open two issues
    let mut store = app.store.lock().await;
    let known = match store.state.crashes.get(&signature) {
        Some(c) => Some(c.issue),
        None => app.github.find_by_signature(&signature).await?,
    };

    let issue = match known {
        None => {
            if !admit(app, &[("new".to_string(), app.new_crashes_per_hour)]).await {
                return Err(NotFiled::Limited);
            }
            let title = format!(
                "Crash: {} [{signature}]",
                inline(&report::headline(&report), 120)
            );
            let repro = report::repro_line(&report);
            let body =
                format_issue_body(&signature, &build, &install[..8], repro.as_deref(), &report);
            let n = app.github.create_issue(&title, &body, &["crash"]).await?;
            info!("new crash {signature}: issue #{n}");
            store.state.crashes.insert(
                signature.clone(),
                Crash {
                    issue: n,
                    count: 1,
                    last_build: build,
                },
            );
            n
        }
        Some(n) => {
            let entry = store
                .state
                .crashes
                .entry(signature.clone())
                .or_insert(Crash {
                    issue: n,
                    count: 1,
                    last_build: String::new(),
                });
            entry.count += 1;
            entry.last_build = build.clone();
            let count = entry.count;
            if app.github.state_of(n).await? == "closed" {
                app.github.reopen(n).await?;
                app.github
                    .comment(n, &format_reopen_comment(count, &build, &report))
                    .await?;
                info!("crash {signature} came back: issue #{n} reopened");
            } else if count <= FULL_COMMENTS {
                app.github
                    .comment(
                        n,
                        &format_full_comment(count, &build, &install[..8], &report),
                    )
                    .await?;
            } else if count % NOTE_EVERY == 0 {
                app.github
                    .comment(n, &format_summary_comment(count, &build))
                    .await?;
            }
            n
        }
    };
    if let Err(e) = store.save() {
        warn!("could not save the relay's state: {e}");
    }
    Ok((issue, signature))
}

#[cfg(test)]
mod tests {
    use axum::body::Body;
    use tower::ServiceExt;

    use super::*;

    const KEY: &str = "0123456789abcdef0123456789abcdef";

    fn app() -> Arc<App> {
        let dir = std::env::temp_dir().join(format!("crash-relay-test-{}", std::process::id()));
        Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::new("unused".into(), "owner/unused".into()),
            store: Mutex::new(Store::open(&dir)),
            data_dir: dir,
            limits: Mutex::new(Limiter::default()),
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 20,
        })
    }

    async fn post(app: &Arc<App>, key: &str, content_type: &str, body: &str) -> StatusCode {
        let req = Request::post("/v1/crash")
            .header(header::AUTHORIZATION, format!("Bearer {key}"))
            .header(header::CONTENT_TYPE, content_type)
            .header("cf-connecting-ip", "203.0.113.7")
            .body(Body::from(body.to_string()))
            .unwrap();
        router(app.clone()).oneshot(req).await.unwrap().status()
    }

    #[tokio::test]
    async fn a_wrong_key_is_refused_before_the_body_is_read() {
        let app = app();
        // Not JSON, wrong type: still only "unauthorized", nothing about the body
        assert_eq!(
            post(&app, "wrong", "text/plain", "junk").await,
            StatusCode::UNAUTHORIZED
        );
        assert_eq!(
            post(&app, "", "application/json", "{}").await,
            StatusCode::UNAUTHORIZED
        );
    }

    #[tokio::test]
    async fn an_address_sending_wrong_keys_is_shut_out() {
        let app = app();
        for _ in 0..BAD_KEYS_PER_HOUR {
            assert_eq!(
                post(&app, "wrong", "application/json", "{}").await,
                StatusCode::UNAUTHORIZED
            );
        }
        assert_eq!(
            post(&app, "wrong", "application/json", "{}").await,
            StatusCode::TOO_MANY_REQUESTS
        );
        // Even with the right key, until the hour is up
        assert_eq!(
            post(&app, KEY, "application/json", "{}").await,
            StatusCode::TOO_MANY_REQUESTS
        );
    }

    #[tokio::test]
    async fn with_the_key_bad_bodies_get_short_answers() {
        let app = app();
        assert_eq!(
            post(&app, KEY, "text/plain", "{}").await,
            StatusCode::UNSUPPORTED_MEDIA_TYPE
        );
        assert_eq!(
            post(&app, KEY, "application/json", "{}").await,
            StatusCode::BAD_REQUEST
        );
        // Not a report the game wrote: no Build line
        let fake = r#"{"install":"0123456789abcdef","report":"hello @someone"}"#;
        assert_eq!(
            post(&app, KEY, "application/json", fake).await,
            StatusCode::BAD_REQUEST
        );
    }

    #[test]
    fn inline_text_cannot_mention_or_break_out() {
        let t = inline("boom @alice `x`\nnext", 100);
        assert!(!t.contains("@a"));
        assert!(!t.contains('`'));
        assert!(!t.contains('\n'));
        assert_eq!(inline(&"y".repeat(500), 120).chars().count(), 120);
    }

    #[test]
    fn the_limiter_counts_per_key_and_stays_bounded() {
        let mut l = Limiter::default();
        let now = Instant::now();
        for _ in 0..3 {
            assert!(l.room("ip:a", 3, now));
            l.record("ip:a", now);
        }
        assert!(!l.room("ip:a", 3, now));
        assert!(l.room("ip:b", 3, now));
    }

    #[test]
    fn build_values_are_wrapped_in_inline_code_spans() {
        let payload = "[marker](https://example.invalid) ![pixel](https://example.invalid/t.png) <b>bold</b> #1";
        let report = format!("Build: {payload}\nError: boom\n");
        let build = inline_build(&report);
        let wrapped = format!("`{build}`");

        let issue = format_issue_body("deadbeef1234", &build, "01234567", None, &report);
        let reopen = format_reopen_comment(2, &build, &report);
        let full = format_full_comment(3, &build, "01234567", &report);
        let summary = format_summary_comment(30, &build);

        assert!(issue.contains(&format!("**Build:** {wrapped}  \n")));
        assert!(reopen.starts_with(&format!(
            "Seen again after being closed (report 2), build {wrapped}.\n\n"
        )));
        assert!(full.starts_with(&format!(
            "Report 3, build {wrapped}, install `01234567`.\n\n"
        )));
        assert_eq!(
            summary,
            format!(
                "30 reports so far; latest build {wrapped}. Full reports are kept on the relay."
            )
        );

        // Outside the fenced report block and inline code spans, none of the injected
        // Markdown/HTML payload may appear.
        for formatted in [&issue, &reopen, &full, &summary] {
            let header = formatted.split("```text").next().unwrap();
            let outside_code_spans = header.replace(&wrapped, "");
            assert!(!outside_code_spans.contains("[marker]"));
            assert!(!outside_code_spans.contains("![pixel]"));
            assert!(!outside_code_spans.contains("<b>"));
            assert!(!outside_code_spans.contains("#1"));
        }
    }

    #[test]
    fn empty_or_whitespace_build_falls_back_to_question_mark() {
        for report in [
            "Build: \nError: boom\n",
            "Build:    \t \nError: boom\n",
            "Build: \x07\x08\nError: boom\n",
            "Error: boom\n",
        ] {
            assert_eq!(inline_build(report), "?");
        }

        let issue = format_issue_body("deadbeef1234", "   ", "01234567", None, "Error: boom\n");
        let reopen = format_reopen_comment(2, "", "Error: boom\n");
        let full = format_full_comment(3, " ", "01234567", "Error: boom\n");
        let summary = format_summary_comment(30, "");

        for formatted in [&issue, &reopen, &full, &summary] {
            let header = formatted.split("```text").next().unwrap();
            assert!(!header.contains("``"));
            assert!(header.contains("`?`"));
        }
    }

    #[test]
    fn multibyte_build_truncates_by_char_count_inside_code_span() {
        let report = format!("Build: {}\nError: boom\n", "é".repeat(150));
        let build = inline_build(&report);
        assert_eq!(build.chars().count(), 120);
        let summary = format_summary_comment(10, &build);
        assert!(summary.contains(&format!("latest build `{build}`.")));
    }
}
