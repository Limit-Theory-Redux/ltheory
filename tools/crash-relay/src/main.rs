//! crash-relay: takes the game's crash reports over HTTP and files them as
//! GitHub issues in a private crash repository, one issue per kind of crash
//! (its signature), with every later report of it as a comment.
//!
//! Configuration is all environment variables (see README.md):
//! `UPLOAD_KEY`, `GITHUB_TOKEN`, `CRASH_REPO`, and optionally `BIND`,
//! `DATA_DIR`, `RATE_PER_HOUR`.

mod github;
mod report;
mod state;

use std::collections::HashMap;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::{DefaultBodyLimit, State};
use axum::http::{HeaderMap, StatusCode};
use axum::routing::{get, post};
use axum::{Json, Router};
use github::GitHub;
use serde::Deserialize;
use serde_json::json;
use state::{Crash, Store};
use tokio::sync::Mutex;
use tracing::{error, info, warn};

/// The largest report taken (a report with its log tail is ~20 KB).
const MAX_BODY: usize = 256 * 1024;
/// GitHub refuses bodies past 65 536 characters; leave room for the header.
const MAX_REPORT_IN_ISSUE: usize = 60_000;
/// Reports of one crash posted as comments in full; after that a short
/// note every `NOTE_EVERY` reports, so a common crash does not flood it.
const FULL_COMMENTS: u64 = 20;
const NOTE_EVERY: u64 = 10;

struct App {
    upload_key: String,
    github: GitHub,
    data_dir: PathBuf,
    store: Mutex<Store>,
    limits: Mutex<HashMap<String, Vec<Instant>>>,
    rate_per_hour: usize,
}

#[derive(Deserialize)]
struct Upload {
    /// A random id the game keeps per install: links one machine's reports.
    install: String,
    report: String,
}

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_else(|_| panic!("{name} must be set"))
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
    let app = Arc::new(App {
        upload_key: env("UPLOAD_KEY"),
        github: GitHub::new(env("GITHUB_TOKEN"), env("CRASH_REPO")),
        store: Mutex::new(Store::open(&data_dir)),
        data_dir,
        limits: Mutex::new(HashMap::new()),
        rate_per_hour: std::env::var("RATE_PER_HOUR")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(30),
    });

    let router = Router::new()
        .route("/healthz", get(|| async { "ok" }))
        .route("/v1/crash", post(upload))
        .layer(DefaultBodyLimit::max(MAX_BODY))
        .with_state(app);

    let bind: SocketAddr = std::env::var("BIND")
        .unwrap_or_else(|_| "0.0.0.0:8787".into())
        .parse()
        .expect("BIND as host:port");
    info!("crash-relay listening on {bind}");
    let listener = tokio::net::TcpListener::bind(bind).await.expect("the port");
    axum::serve(listener, router)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await
        .expect("the server");
}

/// Whether `key` may send one more report this hour (sliding window).
async fn allow(app: &App, key: String) -> bool {
    let mut limits = app.limits.lock().await;
    let now = Instant::now();
    let hits = limits.entry(key).or_default();
    hits.retain(|t| now.duration_since(*t) < Duration::from_secs(3600));
    if hits.len() >= app.rate_per_hour {
        return false;
    }
    hits.push(now);
    true
}

/// Constant-time comparison, so the key cannot be guessed byte by byte.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len()
        && a.bytes()
            .zip(b.bytes())
            .fold(0u8, |acc, (x, y)| acc | (x ^ y))
            == 0
}

async fn upload(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Json(up): Json<Upload>,
) -> (StatusCode, Json<serde_json::Value>) {
    let key = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .unwrap_or("");
    if !same(key, &app.upload_key) {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "bad key" })),
        );
    }
    let install: String = up
        .install
        .chars()
        .filter(char::is_ascii_hexdigit)
        .take(32)
        .collect();
    if install.len() < 8 || up.report.trim().is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "install id and report needed" })),
        );
    }
    // Behind the Cloudflare tunnel every request comes from cloudflared:
    // the caller's address is the header Cloudflare sets
    let ip = headers
        .get("cf-connecting-ip")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("direct")
        .to_string();
    if !allow(&app, format!("install:{install}")).await || !allow(&app, format!("ip:{ip}")).await {
        return (
            StatusCode::TOO_MANY_REQUESTS,
            Json(json!({ "error": "too many reports" })),
        );
    }

    match file(&app, &install, &up.report).await {
        Ok((issue, signature)) => (
            StatusCode::ACCEPTED,
            Json(json!({ "issue": issue, "signature": signature })),
        ),
        Err(e) => {
            error!("{e}");
            (
                StatusCode::BAD_GATEWAY,
                Json(json!({ "error": "could not file the report" })),
            )
        }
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

/// Keep the report on disk, then file it: a new issue for a new crash, a
/// comment on its issue (opened again if it was closed) for a known one.
async fn file(app: &App, install: &str, report: &str) -> Result<(u64, String), String> {
    let report = report::scrub(report);
    let signature = report::signature(&report);
    let build = report::build_line(&report);
    let stamp = chrono::Utc::now().format("%Y%m%d-%H%M%S");

    let dir = app.data_dir.join("reports").join(&signature);
    let saved = std::fs::create_dir_all(&dir)
        .and_then(|_| std::fs::write(dir.join(format!("{stamp}-{}.txt", &install[..8])), &report));
    if let Err(e) = saved {
        warn!("could not keep the report on disk: {e}");
    }

    // One report at a time: two of a new crash must not open two issues
    let mut store = app.store.lock().await;
    let known = match store.state.crashes.get(&signature) {
        Some(c) => Some(c.issue),
        None => app.github.find_by_signature(&signature).await?,
    };

    let issue = match known {
        None => {
            let title = format!("Crash: {} [{signature}]", report::headline(&report));
            let mut body = format!(
                "**Signature:** `{signature}`  \n**Build:** {build}  \n**Install:** `{}`\n",
                &install[..8]
            );
            if let Some(repro) = report::repro_line(&report) {
                body.push_str(&format!("**Repro:** `{repro}`\n"));
            }
            body.push_str(&format!("\n{}\n", fenced(&report)));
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
                    .comment(
                        n,
                        &format!(
                            "Seen again after being closed (report {count}), build {build}.\n\n{}",
                            fenced(&report)
                        ),
                    )
                    .await?;
                info!("crash {signature} came back: issue #{n} reopened");
            } else if count <= FULL_COMMENTS {
                app.github
                    .comment(
                        n,
                        &format!(
                            "Report {count}, build {build}, install `{}`.\n\n{}",
                            &install[..8],
                            fenced(&report)
                        ),
                    )
                    .await?;
            } else if count % NOTE_EVERY == 0 {
                app.github
                    .comment(n, &format!("{count} reports so far; latest build {build}. Full reports are kept on the relay."))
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
