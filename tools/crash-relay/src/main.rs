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
//! `DATA_DIR`, `RATE_PER_HOUR`, `GLOBAL_PER_HOUR`, `NEW_CRASHES_PER_HOUR`,
//! `TRUSTED_PROXIES`.

mod github;
mod report;
mod state;

use std::collections::{HashMap, VecDeque};
use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::{ConnectInfo, DefaultBodyLimit, Request, State};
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
/// Global cap on distinct crash signature directories under `<DATA_DIR>/reports`.
const DEFAULT_MAX_REPORT_DIRS: usize = 2_000;
/// Global cap on total raw report bytes under `<DATA_DIR>/reports`, leaving
/// headroom on the data volume for `state.json`.
const DEFAULT_MAX_REPORT_BYTES: u64 = 512 * 1024 * 1024;
/// Unknown-signature GitHub Search API lookups per minute (GitHub's Search
/// API allows 30 req/min authenticated).
const SEARCHES_PER_MINUTE: usize = 20;
/// The most addresses and installs the rate limiter remembers at once.
const MAX_TRACKED: usize = 20_000;
/// Requests handled at once, and how long one may take (GitHub calls
/// included: each has its own 20 s timeout).
const CONCURRENCY: usize = 32;
/// Concurrent uploads handled at once from a single client address.
const MAX_IN_FLIGHT_PER_IP: usize = 4;
/// How long reading an upload body (at most 256 KB) may take.
const BODY_READ_TIMEOUT: Duration = Duration::from_secs(10);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
const MINUTE: Duration = Duration::from_secs(60);
const HOUR: Duration = Duration::from_secs(3600);

struct App {
    upload_key: String,
    github: GitHub,
    reports: Mutex<ReportStorage>,
    store: Mutex<Store>,
    limits: Mutex<Limiter>,
    bad_limits: Mutex<BadKeyLimiter>,
    trusted_proxies: Vec<IpCidr>,
    in_flight: std::sync::Mutex<HashMap<String, usize>>,
    body_read_timeout: Duration,
    /// Reports one install, and one address, may send an hour.
    rate_per_hour: usize,
    /// Reports all senders together may send an hour.
    global_per_hour: usize,
    /// New crashes (new issues) an hour.
    new_crashes_per_hour: usize,
}

/// Bounded on-disk storage for raw crash reports under `<DATA_DIR>/reports`.
struct ReportStorage {
    reports_dir: PathBuf,
    max_dirs: usize,
    max_bytes: u64,
    total_dirs: usize,
    total_bytes: u64,
}

impl ReportStorage {
    /// Initializes storage accounting by scanning existing signature
    /// directories and report file sizes under `reports_dir`.
    fn open(reports_dir: PathBuf, max_dirs: usize, max_bytes: u64) -> Self {
        let mut total_dirs = 0usize;
        let mut total_bytes = 0u64;
        if let Ok(entries) = std::fs::read_dir(&reports_dir) {
            for entry in entries.flatten() {
                let Ok(ft) = entry.file_type() else {
                    continue;
                };
                if ft.is_dir() {
                    total_dirs = total_dirs.saturating_add(1);
                    if let Ok(files) = std::fs::read_dir(entry.path()) {
                        for file in files.flatten() {
                            if let Ok(meta) = file.metadata()
                                && meta.is_file()
                            {
                                total_bytes = total_bytes.saturating_add(meta.len());
                            }
                        }
                    }
                } else if ft.is_file()
                    && let Ok(meta) = entry.metadata()
                {
                    total_bytes = total_bytes.saturating_add(meta.len());
                }
            }
        }
        Self {
            reports_dir,
            max_dirs,
            max_bytes,
            total_dirs,
            total_bytes,
        }
    }

    /// Saves a raw report under `<reports_dir>/<signature>/` if per-crash and
    /// global directory/byte caps allow it. Skips with a warning when a global
    /// cap is reached so `state.json` always has space.
    fn save(&mut self, signature: &str, stamp: &str, install_prefix: &str, report: &str) {
        let dir = self.reports_dir.join(signature);
        let dir_exists = dir.is_dir();
        let kept = if dir_exists {
            std::fs::read_dir(&dir).map_or(0, Iterator::count)
        } else {
            0
        };
        if kept >= KEPT_PER_CRASH {
            return;
        }
        if !dir_exists && self.total_dirs >= self.max_dirs {
            warn!(
                "skipping report persistence for {signature}: global report directory cap ({}) reached",
                self.max_dirs
            );
            return;
        }
        let file_path = dir.join(format!("{stamp}-{install_prefix}.txt"));
        let prev_len = std::fs::metadata(&file_path).map_or(0, |m| m.len());
        let report_bytes = u64::try_from(report.len()).unwrap_or(u64::MAX);
        let projected_bytes = self
            .total_bytes
            .saturating_sub(prev_len)
            .saturating_add(report_bytes);
        if projected_bytes > self.max_bytes {
            warn!(
                "skipping report persistence for {signature}: global report byte cap ({}) reached",
                self.max_bytes
            );
            return;
        }
        if !dir_exists {
            if let Err(e) = std::fs::create_dir_all(&dir) {
                warn!("could not keep the report on disk: {e}");
                return;
            }
            self.total_dirs = self.total_dirs.saturating_add(1);
        }
        match std::fs::write(&file_path, report) {
            Ok(()) => {
                self.total_bytes = projected_bytes;
            }
            Err(e) => {
                warn!("could not keep the report on disk: {e}");
            }
        }
    }
}

/// Releases a per-IP in-flight upload slot when dropped (including on
/// cancelled futures, client disconnects, or timeouts).
struct InFlightGuard {
    app: Arc<App>,
    ip: String,
}

impl Drop for InFlightGuard {
    fn drop(&mut self) {
        let mut map = self.app.in_flight.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(count) = map.get_mut(&self.ip) {
            *count = count.saturating_sub(1);
            if *count == 0 {
                map.remove(&self.ip);
            }
        }
    }
}

fn acquire_in_flight(app: &Arc<App>, ip: &str) -> Option<InFlightGuard> {
    let mut map = app.in_flight.lock().unwrap_or_else(|e| e.into_inner());
    let current = map.get(ip).copied().unwrap_or(0);
    if current >= MAX_IN_FLIGHT_PER_IP {
        return None;
    }
    map.insert(ip.to_string(), current + 1);
    Some(InFlightGuard {
        app: Arc::clone(app),
        ip: ip.to_string(),
    })
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum IpCidr {
    V4 { network: u32, prefix: u8 },
    V6 { network: u128, prefix: u8 },
}

impl IpCidr {
    fn parse(raw: &str) -> Result<Self, String> {
        let s = raw.trim();
        if let Some((addr_str, prefix_str)) = s.split_once('/') {
            let addr: IpAddr = addr_str
                .trim()
                .parse()
                .map_err(|_| format!("invalid IP address in TRUSTED_PROXIES: '{s}'"))?;
            let prefix: u8 = prefix_str
                .trim()
                .parse()
                .map_err(|_| format!("invalid CIDR prefix in TRUSTED_PROXIES: '{s}'"))?;
            match addr {
                IpAddr::V4(v4) => {
                    if prefix > 32 {
                        return Err(format!("IPv4 CIDR prefix out of range (0..=32): '{s}'"));
                    }
                    let mask = if prefix == 0 {
                        0
                    } else {
                        !0u32 << (32 - prefix)
                    };
                    Ok(Self::V4 {
                        network: u32::from(v4) & mask,
                        prefix,
                    })
                }
                IpAddr::V6(v6) => {
                    if prefix > 128 {
                        return Err(format!("IPv6 CIDR prefix out of range (0..=128): '{s}'"));
                    }
                    let mask = if prefix == 0 {
                        0
                    } else {
                        !0u128 << (128 - prefix)
                    };
                    Ok(Self::V6 {
                        network: u128::from(v6) & mask,
                        prefix,
                    })
                }
            }
        } else {
            let addr: IpAddr = s
                .parse()
                .map_err(|_| format!("invalid IP address in TRUSTED_PROXIES: '{s}'"))?;
            match canonical_ip(addr) {
                IpAddr::V4(v4) => Ok(Self::V4 {
                    network: u32::from(v4),
                    prefix: 32,
                }),
                IpAddr::V6(v6) => Ok(Self::V6 {
                    network: u128::from(v6),
                    prefix: 128,
                }),
            }
        }
    }

    fn contains(self, ip: IpAddr) -> bool {
        match (self, canonical_ip(ip)) {
            (Self::V4 { network, prefix }, IpAddr::V4(v4)) => {
                let mask = if prefix == 0 {
                    0
                } else {
                    !0u32 << (32 - prefix)
                };
                (u32::from(v4) & mask) == network
            }
            (Self::V6 { network, prefix }, IpAddr::V6(v6)) => {
                let mask = if prefix == 0 {
                    0
                } else {
                    !0u128 << (128 - prefix)
                };
                (u128::from(v6) & mask) == network
            }
            _ => false,
        }
    }
}

fn canonical_ip(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map_or(IpAddr::V6(v6), IpAddr::V4),
        IpAddr::V4(v4) => IpAddr::V4(v4),
    }
}

fn parse_trusted_proxies(raw: &str) -> Result<Vec<IpCidr>, String> {
    raw.split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(IpCidr::parse)
        .collect()
}

fn is_trusted_proxy(peer: IpAddr, trusted_proxies: &[IpCidr]) -> bool {
    trusted_proxies.iter().any(|cidr| cidr.contains(peer))
}
#[derive(Deserialize)]
struct Upload {
    /// A random id the game keeps per install: links one machine's reports.
    install: String,
    report: String,
}

fn is_global_key(key: &str) -> bool {
    matches!(key, "all" | "new" | "search")
}

/// Sliding one-hour windows of hits, by key ("ip:...", "install:...", "all", "new").
#[derive(Default)]
struct Limiter {
    hits: HashMap<String, Vec<Instant>>,
}

impl Limiter {
    /// Whether `key` has room for one more hit under `max` an hour. Global
    /// keys ("all", "new") are always tracked; other keys not yet tracked are
    /// refused while the limiter is full of live keys.
    fn room(&mut self, key: &str, max: usize, now: Instant) -> bool {
        self.room_within(key, max, HOUR, now)
    }

    /// Whether `key` has room for one more hit under `max` within `window`.
    fn room_within(&mut self, key: &str, max: usize, window: Duration, now: Instant) -> bool {
        if let Some(hits) = self.hits.get_mut(key) {
            hits.retain(|t| now.duration_since(*t) < window);
            return hits.len() < max;
        }
        if is_global_key(key) {
            return max > 0;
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

/// Bounded sliding-window tracker for unauthenticated wrong-key attempts.
/// Isolated from authenticated `Limiter` buckets so wrong-key floods cannot
/// starve valid clients or trigger a global lockout.
struct BadKeyLimiter {
    max_tracked: usize,
    hits: HashMap<String, Vec<Instant>>,
    order: VecDeque<String>,
}

impl Default for BadKeyLimiter {
    fn default() -> Self {
        Self::with_capacity(MAX_TRACKED)
    }
}

impl BadKeyLimiter {
    fn with_capacity(max_tracked: usize) -> Self {
        Self {
            max_tracked,
            hits: HashMap::new(),
            order: VecDeque::new(),
        }
    }

    /// Whether `ip` is currently locked out for exceeding `BAD_KEYS_PER_HOUR`.
    /// Untracked IPs are never locked out even when the map is at capacity.
    fn is_locked_out(&mut self, ip: &str, now: Instant) -> bool {
        let Some(hits) = self.hits.get_mut(ip) else {
            return false;
        };
        hits.retain(|t| now.duration_since(*t) < HOUR);
        if hits.is_empty() {
            self.hits.remove(ip);
            return false;
        }
        hits.len() >= BAD_KEYS_PER_HOUR
    }

    /// Records a wrong-key attempt for `ip`, evicting the oldest tracked entry
    /// when at capacity.
    fn record(&mut self, ip: &str, now: Instant) {
        if self.max_tracked == 0 {
            return;
        }
        if let Some(hits) = self.hits.get_mut(ip) {
            hits.retain(|t| now.duration_since(*t) < HOUR);
            hits.push(now);
            return;
        }
        while self.hits.len() >= self.max_tracked {
            let Some(oldest) = self.order.pop_front() else {
                break;
            };
            self.hits.remove(&oldest);
        }
        if self.order.len() > self.max_tracked.saturating_mul(2) {
            self.order.retain(|k| self.hits.contains_key(k));
        }
        self.hits.insert(ip.to_string(), vec![now]);
        self.order.push_back(ip.to_string());
    }
}

/// Whether every one of `keys` currently has room under its limit, without
/// recording a hit yet.
async fn has_room(app: &App, keys: &[(&str, usize)]) -> bool {
    let mut limits = app.limits.lock().await;
    let now = Instant::now();
    keys.iter().all(|(k, max)| limits.room(k, *max, now))
}

/// Records a single rate-limit hit for `key`.
async fn record_hit(app: &App, key: &str) {
    app.limits.lock().await.record(key, Instant::now());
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

/// Whether an unknown signature may trigger a GitHub Search API lookup:
/// requires room in the hourly `new` budget (without consuming it yet, so
/// recovering a previously filed crash after a restart does not spend
/// new-issue quota) and consumes a per-minute search slot to stay under
/// GitHub's 30 req/min Search API limit.
async fn admit_unknown_search(app: &App) -> bool {
    let mut limits = app.limits.lock().await;
    let now = Instant::now();
    if !limits.room("new", app.new_crashes_per_hour, now) {
        return false;
    }
    if !limits.room_within("search", SEARCHES_PER_MINUTE, MINUTE, now) {
        return false;
    }
    limits.record("search", now);
    true
}

fn env(name: &str) -> String {
    std::env::var(name).unwrap_or_else(|_| panic!("{name} must be set"))
}

fn env_or<T: std::str::FromStr>(name: &str, default: T) -> T {
    std::env::var(name)
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

fn router(app: Arc<App>) -> Router {
    let crash = Router::new()
        .route("/v1/crash", post(upload))
        .layer(DefaultBodyLimit::max(MAX_BODY))
        .layer(TimeoutLayer::with_status_code(
            StatusCode::REQUEST_TIMEOUT,
            REQUEST_TIMEOUT,
        ))
        .layer(ConcurrencyLimitLayer::new(CONCURRENCY))
        .with_state(app);

    Router::new()
        .route("/healthz", get(|| async { "ok" }))
        .merge(crash)
}

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()),
        )
        .init();

    let data_dir = PathBuf::from(std::env::var("DATA_DIR").unwrap_or_else(|_| "/data".into()));
    let reports_dir = data_dir.join("reports");
    std::fs::create_dir_all(&reports_dir).expect("a writable DATA_DIR");
    let upload_key = env("UPLOAD_KEY");
    assert!(
        upload_key.len() >= 32,
        "UPLOAD_KEY must be at least 32 characters (openssl rand -hex 32)"
    );
    let max_report_dirs = env_or("MAX_REPORT_DIRS", DEFAULT_MAX_REPORT_DIRS);
    let max_report_bytes = env_or("MAX_REPORT_BYTES", DEFAULT_MAX_REPORT_BYTES);
    let trusted_proxies = match std::env::var("TRUSTED_PROXIES") {
        Ok(raw) => parse_trusted_proxies(&raw).unwrap_or_else(|e| panic!("{e}")),
        Err(_) => Vec::new(),
    };
    let app = Arc::new(App {
        upload_key,
        github: GitHub::new(env("GITHUB_TOKEN"), env("CRASH_REPO")),
        reports: Mutex::new(ReportStorage::open(
            reports_dir,
            max_report_dirs,
            max_report_bytes,
        )),
        store: Mutex::new(Store::open(&data_dir)),
        limits: Mutex::new(Limiter::default()),
        bad_limits: Mutex::new(BadKeyLimiter::default()),
        trusted_proxies,
        in_flight: std::sync::Mutex::new(HashMap::new()),
        body_read_timeout: BODY_READ_TIMEOUT,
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
    axum::serve(
        listener,
        router(app).into_make_service_with_connect_info::<SocketAddr>(),
    )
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

/// The sender's address: `cf-connecting-ip` (parsed as an `IpAddr`) when the
/// TCP peer matches `TRUSTED_PROXIES`, else the canonical peer socket IP.
fn client_ip(headers: &HeaderMap, peer: IpAddr, trusted_proxies: &[IpCidr]) -> String {
    let peer = canonical_ip(peer);
    if is_trusted_proxy(peer, trusted_proxies)
        && let Some(forwarded) = headers
            .get("cf-connecting-ip")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.trim().parse::<IpAddr>().ok())
    {
        return canonical_ip(forwarded).to_string();
    }
    peer.to_string()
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

async fn upload(
    State(app): State<Arc<App>>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    req: Request,
) -> Response {
    let (parts, body) = req.into_parts();
    let ip = client_ip(&parts.headers, peer.ip(), &app.trusted_proxies);

    // An address that keeps sending wrong keys is shut out first, and the
    // key is checked before the body is read
    if app
        .bad_limits
        .lock()
        .await
        .is_locked_out(&ip, Instant::now())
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
        app.bad_limits.lock().await.record(&ip, Instant::now());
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

    let ip_key = format!("ip:{ip}");
    if !has_room(
        &app,
        &[(&ip_key, app.rate_per_hour), ("all", app.global_per_hour)],
    )
    .await
    {
        return answer(StatusCode::TOO_MANY_REQUESTS, "too many requests");
    }
    let Some(_in_flight) = acquire_in_flight(&app, &ip) else {
        return answer(StatusCode::TOO_MANY_REQUESTS, "too many requests");
    };

    let bytes =
        match tokio::time::timeout(app.body_read_timeout, axum::body::to_bytes(body, MAX_BODY))
            .await
        {
            Ok(Ok(bytes)) => bytes,
            Ok(Err(_)) => {
                record_hit(&app, &ip_key).await;
                return answer(StatusCode::PAYLOAD_TOO_LARGE, "too large");
            }
            Err(_) => {
                record_hit(&app, &ip_key).await;
                warn!("body read timed out from {ip}");
                return answer(StatusCode::REQUEST_TIMEOUT, "request timeout");
            }
        };
    let Ok(up) = serde_json::from_slice::<Upload>(&bytes) else {
        record_hit(&app, &ip_key).await;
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
        record_hit(&app, &ip_key).await;
        return answer(StatusCode::BAD_REQUEST, "bad request");
    }

    let limits = [
        (format!("install:{install}"), app.rate_per_hour),
        (ip_key, app.rate_per_hour),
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

/// File the report: a new issue for a new crash, a comment on its issue
/// (opened again if it was closed) for a known one, then keep the raw report
/// on disk if storage caps allow it.
async fn file(app: &App, install: &str, report: &str) -> Result<(u64, String), NotFiled> {
    let report = report::scrub(report);
    let signature = report::signature(&report);
    let build = inline_build(&report);
    let stamp = chrono::Utc::now().format("%Y%m%d-%H%M%S").to_string();

    // One report at a time: two of a new crash must not open two issues
    let mut store = app.store.lock().await;
    let known = match store.state.crashes.get(&signature) {
        Some(c) => Some(c.issue),
        None => {
            if !admit_unknown_search(app).await {
                return Err(NotFiled::Limited);
            }
            app.github.find_by_signature(&signature).await?
        }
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
    drop(store);

    // Keep the first reports of each crash whole on disk, subject to both
    // per-crash and global storage caps so reports cannot starve state.json
    app.reports
        .lock()
        .await
        .save(&signature, &stamp, &install[..8], &report);

    Ok((issue, signature))
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};

    use axum::body::Body;
    use tower::ServiceExt;

    use super::*;

    const KEY: &str = "0123456789abcdef0123456789abcdef";

    fn temp_data_dir() -> PathBuf {
        static NEXT_ID: AtomicU64 = AtomicU64::new(0);
        let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
        let dir =
            std::env::temp_dir().join(format!("crash-relay-test-{}-{id}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("reports")).unwrap();
        dir
    }

    fn app() -> Arc<App> {
        app_with_proxies(Vec::new())
    }

    fn app_with_proxies(trusted_proxies: Vec<IpCidr>) -> Arc<App> {
        app_with(trusted_proxies, 30, BODY_READ_TIMEOUT)
    }

    fn app_with(
        trusted_proxies: Vec<IpCidr>,
        rate_per_hour: usize,
        body_read_timeout: Duration,
    ) -> Arc<App> {
        let dir = temp_data_dir();
        Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::new("unused".into(), "owner/unused".into()),
            reports: Mutex::new(ReportStorage::open(
                dir.join("reports"),
                DEFAULT_MAX_REPORT_DIRS,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(Store::open(&dir)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies,
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout,
            rate_per_hour,
            global_per_hour: 300,
            new_crashes_per_hour: 20,
        })
    }

    struct MockGitHub {
        base_url: String,
        search_calls: Arc<AtomicUsize>,
        create_calls: Arc<AtomicUsize>,
        comment_calls: Arc<AtomicUsize>,
    }

    impl MockGitHub {
        async fn start(existing_issue: Option<u64>) -> Self {
            let search_calls = Arc::new(AtomicUsize::new(0));
            let create_calls = Arc::new(AtomicUsize::new(0));
            let comment_calls = Arc::new(AtomicUsize::new(0));
            let next_issue = Arc::new(AtomicU64::new(100));

            let sc = search_calls.clone();
            let cc = create_calls.clone();
            let cm = comment_calls.clone();
            let ni = next_issue.clone();

            let router = Router::new()
                .route(
                    "/search/issues",
                    get(move || {
                        let sc = sc.clone();
                        async move {
                            sc.fetch_add(1, Ordering::SeqCst);
                            let items = match existing_issue {
                                Some(number) => vec![json!({ "number": number, "state": "open" })],
                                None => vec![],
                            };
                            Json(json!({ "items": items }))
                        }
                    }),
                )
                .route(
                    "/repos/{owner}/{repo}/issues",
                    axum::routing::post(move || {
                        let cc = cc.clone();
                        let ni = ni.clone();
                        async move {
                            cc.fetch_add(1, Ordering::SeqCst);
                            let number = ni.fetch_add(1, Ordering::SeqCst);
                            Json(json!({ "number": number, "state": "open" }))
                        }
                    }),
                )
                .route(
                    "/repos/{owner}/{repo}/issues/{number}",
                    get(
                        |axum::extract::Path((_, _, number)): axum::extract::Path<(
                            String,
                            String,
                            u64,
                        )>| async move {
                            Json(json!({ "number": number, "state": "open" }))
                        },
                    ),
                )
                .route(
                    "/repos/{owner}/{repo}/issues/{number}/comments",
                    axum::routing::post(move || {
                        let cm = cm.clone();
                        async move {
                            cm.fetch_add(1, Ordering::SeqCst);
                            Json(json!({ "id": 1 }))
                        }
                    }),
                );

            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
            let addr = listener.local_addr().unwrap();
            tokio::spawn(async move {
                let _ = axum::serve(listener, router).await;
            });
            Self {
                base_url: format!("http://{addr}"),
                search_calls,
                create_calls,
                comment_calls,
            }
        }
    }

    fn count_report_files(reports_dir: &std::path::Path) -> (usize, usize, u64) {
        let mut dirs = 0usize;
        let mut files = 0usize;
        let mut bytes = 0u64;
        if let Ok(entries) = std::fs::read_dir(reports_dir) {
            for entry in entries.flatten() {
                if entry.file_type().is_ok_and(|ft| ft.is_dir()) {
                    dirs += 1;
                    if let Ok(inner) = std::fs::read_dir(entry.path()) {
                        for f in inner.flatten() {
                            if let Ok(meta) = f.metadata()
                                && meta.is_file()
                            {
                                files += 1;
                                bytes += meta.len();
                            }
                        }
                    }
                }
            }
        }
        (dirs, files, bytes)
    }

    fn report_body(tag: &str) -> String {
        json!({
            "install": "0123456789abcdef0123456789abcdef",
            "report": format!("Build: synthetic-test\nError: synthetic_sig_{tag}\n")
        })
        .to_string()
    }

    async fn post_from(
        app: &Arc<App>,
        peer: SocketAddr,
        cf_ip: Option<&str>,
        key: &str,
        content_type: &str,
        body: &str,
    ) -> StatusCode {
        let mut builder = Request::post("/v1/crash")
            .header(header::AUTHORIZATION, format!("Bearer {key}"))
            .header(header::CONTENT_TYPE, content_type)
            .extension(ConnectInfo(peer));
        if let Some(ip) = cf_ip {
            builder = builder.header("cf-connecting-ip", ip);
        }
        let req = builder.body(Body::from(body.to_string())).unwrap();
        router(app.clone()).oneshot(req).await.unwrap().status()
    }

    async fn post(app: &Arc<App>, key: &str, content_type: &str, body: &str) -> StatusCode {
        post_from(
            app,
            SocketAddr::from(([127, 0, 0, 1], 40000)),
            Some("203.0.113.7"),
            key,
            content_type,
            body,
        )
        .await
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

    #[tokio::test]
    async fn unknown_signatures_return_429_without_disk_writes_or_search_when_new_limit_is_zero() {
        let dir = temp_data_dir();
        let reports_dir = dir.join("reports");
        let mock = MockGitHub::start(None).await;
        let app = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(
                reports_dir.clone(),
                DEFAULT_MAX_REPORT_DIRS,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(Store::open(&dir)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 0,
        });

        for i in 0..10 {
            let status = post(
                &app,
                KEY,
                "application/json",
                &report_body(&format!("u{i}")),
            )
            .await;
            assert_eq!(status, StatusCode::TOO_MANY_REQUESTS);
        }
        assert_eq!(mock.search_calls.load(Ordering::SeqCst), 0);
        assert_eq!(mock.create_calls.load(Ordering::SeqCst), 0);
        assert_eq!(count_report_files(&reports_dir), (0, 0, 0));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn known_crash_still_files_when_new_limit_is_zero() {
        let dir = temp_data_dir();
        let reports_dir = dir.join("reports");
        let mock = MockGitHub::start(None).await;
        let raw = "Build: synthetic-test\nError: known_crash_sig\n";
        let sig = report::signature(&report::scrub(raw));
        let mut store = Store::open(&dir);
        store.state.crashes.insert(
            sig,
            Crash {
                issue: 42,
                count: 1,
                last_build: "synthetic-test".into(),
            },
        );
        let app = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(
                reports_dir.clone(),
                DEFAULT_MAX_REPORT_DIRS,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(store),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 0,
        });

        let body = json!({
            "install": "0123456789abcdef0123456789abcdef",
            "report": raw
        })
        .to_string();
        assert_eq!(
            post(&app, KEY, "application/json", &body).await,
            StatusCode::ACCEPTED
        );
        assert_eq!(mock.search_calls.load(Ordering::SeqCst), 0);
        assert_eq!(mock.comment_calls.load(Ordering::SeqCst), 1);
        let (dirs, files, _) = count_report_files(&reports_dir);
        assert_eq!((dirs, files), (1, 1));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn restart_recovery_does_not_consume_new_crash_quota() {
        let dir = temp_data_dir();
        let reports_dir = dir.join("reports");
        // First mock returns an existing issue #77 on search (simulating recovery after empty state.json)
        let mock = MockGitHub::start(Some(77)).await;
        let app = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(
                reports_dir.clone(),
                DEFAULT_MAX_REPORT_DIRS,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(Store::open(&dir)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 1,
        });

        // Recover two previously filed crashes while new_crashes_per_hour == 1:
        // neither should consume the "new" quota.
        for tag in ["recovered_a", "recovered_b"] {
            assert_eq!(
                post(&app, KEY, "application/json", &report_body(tag)).await,
                StatusCode::ACCEPTED
            );
        }
        assert_eq!(mock.search_calls.load(Ordering::SeqCst), 2);
        assert_eq!(mock.comment_calls.load(Ordering::SeqCst), 2);
        assert_eq!(mock.create_calls.load(Ordering::SeqCst), 0);
        assert!(
            app.limits
                .lock()
                .await
                .room("new", app.new_crashes_per_hour, Instant::now())
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn persisted_report_redacts_windows_and_macos_usernames() {
        let dir = temp_data_dir();
        let reports_root = dir.join("reports");
        let mock = MockGitHub::start(None).await;
        let app = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(
                reports_root.clone(),
                DEFAULT_MAX_REPORT_DIRS,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(Store::open(&dir)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 20,
        });
        let report_body = "\
Crash report, 2026-12-21 10:00:00 UTC
Build: meridian 0.7.0 (git v0.7.0, built 2026-12-21)
OS: windows x86_64

Error: test failure

Last 6 log lines:
C:\\Users\\Alpha Beta\\AppData\\Local\\meridian\\user.ini
/Users/Gamma Delta/Library/Application Support/meridian/user.ini
C:\\\\Users\\\\EpsilonUser\\\\AppData\\\\meridian\\\\user.ini
c:/users/ZetaUser/AppData/meridian/user.ini
/home/ControlLinux/.local/share/meridian/user.ini
C:\\Users\\ControlWin\\AppData\\meridian\\user.ini
";
        let payload = json!({
            "install": "0123456789abcdef",
            "report": report_body,
        })
        .to_string();

        assert_eq!(
            post(&app, KEY, "application/json", &payload).await,
            StatusCode::ACCEPTED
        );

        let mut saved_files = Vec::new();
        for sig_entry in std::fs::read_dir(&reports_root).unwrap() {
            let sig_dir = sig_entry.unwrap().path();
            for file_entry in std::fs::read_dir(&sig_dir).unwrap() {
                saved_files.push(file_entry.unwrap().path());
            }
        }
        assert_eq!(saved_files.len(), 1);
        let saved = std::fs::read_to_string(&saved_files[0]).unwrap();
        for leaked in [
            "Alpha",
            "Beta",
            "Gamma",
            "Delta",
            "EpsilonUser",
            "ZetaUser",
            "ControlLinux",
            "ControlWin",
        ] {
            assert!(!saved.contains(leaked), "{leaked} leaked in:\n{saved}");
        }
        assert!(saved.contains("~\\AppData\\Local\\meridian\\user.ini"));
        assert!(saved.contains("~/Library/Application Support/meridian/user.ini"));
        assert!(saved.contains("~\\\\AppData\\\\meridian\\\\user.ini"));
        assert!(saved.contains("~/AppData/meridian/user.ini"));
        assert!(saved.contains("~/.local/share/meridian/user.ini"));
        assert!(saved.contains("~\\AppData\\meridian\\user.ini"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn global_storage_caps_skip_writes_without_breaking_issue_filing() {
        // 1. Directory cap: allow at most 1 signature directory
        let dir = temp_data_dir();
        let reports_dir = dir.join("reports");
        let mock = MockGitHub::start(None).await;
        let app = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(
                reports_dir.clone(),
                1,
                DEFAULT_MAX_REPORT_BYTES,
            )),
            store: Mutex::new(Store::open(&dir)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 20,
        });

        assert_eq!(
            post(&app, KEY, "application/json", &report_body("dir_one")).await,
            StatusCode::ACCEPTED
        );
        assert_eq!(
            post(&app, KEY, "application/json", &report_body("dir_two")).await,
            StatusCode::ACCEPTED
        );
        assert_eq!(mock.create_calls.load(Ordering::SeqCst), 2);
        let (dirs, files, bytes) = count_report_files(&reports_dir);
        assert_eq!((dirs, files), (1, 1));
        assert!(bytes > 0);

        // Re-opening ReportStorage on startup must observe the existing dir & bytes
        let reopened = ReportStorage::open(reports_dir.clone(), 1, bytes);
        assert_eq!(reopened.total_dirs, 1);
        assert_eq!(reopened.total_bytes, bytes);

        let _ = std::fs::remove_dir_all(&dir);

        // 2. Byte cap: allow only enough bytes for a single report
        let dir2 = temp_data_dir();
        let reports_dir2 = dir2.join("reports");
        let sample = "Build: synthetic-test\nError: synthetic_sig_byte_a\n";
        let cap = u64::try_from(sample.len() + 10).unwrap();
        let mock2 = MockGitHub::start(None).await;
        let app2 = Arc::new(App {
            upload_key: KEY.to_string(),
            github: GitHub::with_base_url(
                mock2.base_url.clone(),
                "token".into(),
                "owner/repo".into(),
            ),
            reports: Mutex::new(ReportStorage::open(reports_dir2.clone(), 10, cap)),
            store: Mutex::new(Store::open(&dir2)),
            limits: Mutex::new(Limiter::default()),
            bad_limits: Mutex::new(BadKeyLimiter::default()),
            trusted_proxies: Vec::new(),
            in_flight: std::sync::Mutex::new(HashMap::new()),
            body_read_timeout: BODY_READ_TIMEOUT,
            rate_per_hour: 30,
            global_per_hour: 300,
            new_crashes_per_hour: 20,
        });

        assert_eq!(
            post(&app2, KEY, "application/json", &report_body("byte_a")).await,
            StatusCode::ACCEPTED
        );
        assert_eq!(
            post(&app2, KEY, "application/json", &report_body("byte_b")).await,
            StatusCode::ACCEPTED
        );
        assert_eq!(mock2.create_calls.load(Ordering::SeqCst), 2);
        let (dirs2, files2, bytes2) = count_report_files(&reports_dir2);
        assert_eq!((dirs2, files2), (1, 1));
        assert!(bytes2 <= cap);

        let _ = std::fs::remove_dir_all(&dir2);
    }

    async fn spawn_test_server(app: Arc<App>) -> SocketAddr {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let _ = axum::serve(
                listener,
                router(app).into_make_service_with_connect_info::<SocketAddr>(),
            )
            .await;
        });
        addr
    }

    async fn read_status_line(stream: &mut tokio::net::TcpStream) -> String {
        use tokio::io::AsyncReadExt;

        let mut buf = [0u8; 512];
        let n = tokio::time::timeout(Duration::from_secs(2), stream.read(&mut buf))
            .await
            .expect("response timed out")
            .expect("read failed");
        let text = String::from_utf8_lossy(&buf[..n]);
        text.lines().next().unwrap_or("").to_string()
    }

    async fn send_partial_upload(addr: SocketAddr, ip: &str) -> tokio::net::TcpStream {
        use tokio::io::AsyncWriteExt;

        let mut stream = tokio::net::TcpStream::connect(addr).await.unwrap();
        let req = format!(
            "POST /v1/crash HTTP/1.1\r\nHost: {addr}\r\nAuthorization: Bearer {KEY}\r\nContent-Type: application/json\r\ncf-connecting-ip: {ip}\r\nContent-Length: 64\r\n\r\n{{\"install\":\""
        );
        stream.write_all(req.as_bytes()).await.unwrap();
        stream.flush().await.unwrap();
        stream
    }

    #[tokio::test]
    async fn per_ip_concurrency_cap_returns_429_and_allows_other_ips() {
        use tokio::io::AsyncWriteExt;

        let app = app_with(
            parse_trusted_proxies("127.0.0.1").unwrap(),
            30,
            Duration::from_secs(5),
        );
        let addr = spawn_test_server(app.clone()).await;

        let mut stalled = Vec::new();
        for _ in 0..MAX_IN_FLIGHT_PER_IP {
            stalled.push(send_partial_upload(addr, "203.0.113.10").await);
        }

        // Wait until all stalled connections have acquired their per-IP slots.
        tokio::time::timeout(Duration::from_secs(2), async {
            loop {
                let count = app
                    .in_flight
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .get("203.0.113.10")
                    .copied()
                    .unwrap_or(0);
                if count == MAX_IN_FLIGHT_PER_IP {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("stalled uploads did not enter handler");

        // Excess concurrent upload from the same IP is rejected immediately with 429.
        let mut excess = send_partial_upload(addr, "203.0.113.10").await;
        assert!(read_status_line(&mut excess).await.contains("429"));

        // A request from another IP still gets handled immediately without blocking.
        let mut other = tokio::net::TcpStream::connect(addr).await.unwrap();
        let body = r#"{"install":"0123456789abcdef","report":"no build line"}"#;
        let req = format!(
            "POST /v1/crash HTTP/1.1\r\nHost: {addr}\r\nAuthorization: Bearer {KEY}\r\nContent-Type: application/json\r\ncf-connecting-ip: 198.51.100.42\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        );
        other.write_all(req.as_bytes()).await.unwrap();
        assert!(read_status_line(&mut other).await.contains("400"));

        // /healthz remains responsive and isolated.
        let mut health = tokio::net::TcpStream::connect(addr).await.unwrap();
        health
            .write_all(format!("GET /healthz HTTP/1.1\r\nHost: {addr}\r\n\r\n").as_bytes())
            .await
            .unwrap();
        assert!(read_status_line(&mut health).await.contains("200"));

        // Dropping stalled sockets releases all per-IP slots.
        drop(stalled);
        tokio::time::timeout(Duration::from_secs(2), async {
            loop {
                let empty = app
                    .in_flight
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .is_empty();
                if empty {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("in-flight slots were not released after disconnect");
    }

    #[tokio::test]
    async fn slow_body_times_out_and_records_ip_rate_limit_hit() {
        let app = app_with(
            parse_trusted_proxies("127.0.0.1").unwrap(),
            2,
            Duration::from_millis(100),
        );
        let addr = spawn_test_server(app).await;

        for _ in 0..2 {
            let mut stream = send_partial_upload(addr, "203.0.113.20").await;
            assert!(read_status_line(&mut stream).await.contains("408"));
        }

        // After two timed-out bodies, the IP has exhausted its hourly budget and is
        // rejected with 429 before reading the body.
        let mut third = send_partial_upload(addr, "203.0.113.20").await;
        assert!(read_status_line(&mut third).await.contains("429"));
    }

    #[tokio::test]
    async fn malformed_json_records_ip_rate_limit_hit() {
        let app = app_with(Vec::new(), 2, BODY_READ_TIMEOUT);
        assert_eq!(
            post(&app, KEY, "application/json", "{not json").await,
            StatusCode::BAD_REQUEST
        );
        assert_eq!(
            post(&app, KEY, "application/json", "{still bad").await,
            StatusCode::BAD_REQUEST
        );
        assert_eq!(
            post(&app, KEY, "application/json", "{}").await,
            StatusCode::TOO_MANY_REQUESTS
        );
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

    #[test]
    fn global_keys_are_never_blocked_by_max_tracked() {
        let mut l = Limiter::default();
        let now = Instant::now();
        for i in 0..MAX_TRACKED {
            l.record(&format!("ip:198.51.100.{i}"), now);
        }
        // Per-IP new keys are refused while full, but "all", "new", and "search" stay open
        assert!(!l.room("ip:fresh", 30, now));
        assert!(l.room("all", 300, now));
        assert!(l.room("new", 20, now));
        assert!(l.room_within("search", SEARCHES_PER_MINUTE, MINUTE, now));
        assert!(!l.room("all", 0, now));
        assert!(!l.room("new", 0, now));
        assert!(!l.room_within("search", 0, MINUTE, now));
    }

    #[test]
    fn trusted_proxies_parse_and_match_ips_and_cidrs() {
        let proxies =
            parse_trusted_proxies("127.0.0.1, 172.18.0.0/16, ::1, fd00::/8").expect("valid cidrs");
        assert!(is_trusted_proxy("127.0.0.1".parse().unwrap(), &proxies));
        assert!(is_trusted_proxy(
            "::ffff:127.0.0.1".parse().unwrap(),
            &proxies
        ));
        assert!(is_trusted_proxy("172.18.0.42".parse().unwrap(), &proxies));
        assert!(!is_trusted_proxy("172.19.0.1".parse().unwrap(), &proxies));
        assert!(is_trusted_proxy("::1".parse().unwrap(), &proxies));
        assert!(is_trusted_proxy("fd12::34".parse().unwrap(), &proxies));
        assert!(!is_trusted_proxy("203.0.113.7".parse().unwrap(), &proxies));

        assert!(parse_trusted_proxies("").unwrap().is_empty());
        assert!(parse_trusted_proxies("not-an-ip").is_err());
        assert!(parse_trusted_proxies("127.0.0.1/33").is_err());
        assert!(parse_trusted_proxies("::1/129").is_err());
    }

    #[test]
    fn client_ip_validates_header_and_falls_back_to_peer_ip() {
        let trusted = parse_trusted_proxies("172.18.0.0/16").unwrap();
        let proxy_peer: IpAddr = "172.18.0.5".parse().unwrap();
        let direct_peer: IpAddr = "198.51.100.20".parse().unwrap();

        let mut headers = HeaderMap::new();
        headers.insert("cf-connecting-ip", "203.0.113.7".parse().unwrap());

        // Untrusted peer cannot spoof cf-connecting-ip
        assert_eq!(client_ip(&headers, direct_peer, &trusted), "198.51.100.20");
        // Trusted proxy uses validated cf-connecting-ip
        assert_eq!(client_ip(&headers, proxy_peer, &trusted), "203.0.113.7");

        // Malformed header from trusted proxy falls back to peer IP, not "direct"
        let mut bad_headers = HeaderMap::new();
        bad_headers.insert("cf-connecting-ip", "not-an-ip".parse().unwrap());
        assert_eq!(client_ip(&bad_headers, proxy_peer, &trusted), "172.18.0.5");

        // Missing header falls back to peer IP, not "direct"
        let empty = HeaderMap::new();
        assert_eq!(client_ip(&empty, direct_peer, &trusted), "198.51.100.20");
    }

    #[tokio::test]
    async fn untrusted_peer_cannot_spoof_cf_connecting_ip_to_bypass_lockout() {
        let app = app();
        let peer = SocketAddr::from(([198, 51, 100, 50], 50000));
        for i in 1..=BAD_KEYS_PER_HOUR {
            let spoofed = format!("203.0.113.{i}");
            assert_eq!(
                post_from(
                    &app,
                    peer,
                    Some(&spoofed),
                    "wrong",
                    "application/json",
                    "{}"
                )
                .await,
                StatusCode::UNAUTHORIZED
            );
        }
        // Request 11 from the same untrusted peer with yet another spoofed IP must be 429
        assert_eq!(
            post_from(
                &app,
                peer,
                Some("203.0.113.99"),
                "wrong",
                "application/json",
                "{}"
            )
            .await,
            StatusCode::TOO_MANY_REQUESTS
        );
    }

    #[tokio::test]
    async fn direct_peers_are_tracked_by_socket_ip_not_shared_direct() {
        let app = app();
        let peer_a = SocketAddr::from(([198, 51, 100, 1], 50001));
        let peer_b = SocketAddr::from(([198, 51, 100, 2], 50002));
        for _ in 0..BAD_KEYS_PER_HOUR {
            assert_eq!(
                post_from(&app, peer_a, None, "wrong", "application/json", "{}").await,
                StatusCode::UNAUTHORIZED
            );
        }
        assert_eq!(
            post_from(&app, peer_a, None, "wrong", "application/json", "{}").await,
            StatusCode::TOO_MANY_REQUESTS
        );
        // A different direct peer must not be locked out
        assert_eq!(
            post_from(&app, peer_b, None, KEY, "application/json", "{}").await,
            StatusCode::BAD_REQUEST
        );
    }

    #[tokio::test]
    async fn trusted_proxy_isolates_clients_by_cf_connecting_ip() {
        let app = app_with_proxies(parse_trusted_proxies("172.18.0.0/16").unwrap());
        let proxy = SocketAddr::from(([172, 18, 0, 2], 50003));
        for _ in 0..BAD_KEYS_PER_HOUR {
            assert_eq!(
                post_from(
                    &app,
                    proxy,
                    Some("198.51.100.10"),
                    "wrong",
                    "application/json",
                    "{}"
                )
                .await,
                StatusCode::UNAUTHORIZED
            );
        }
        assert_eq!(
            post_from(
                &app,
                proxy,
                Some("198.51.100.10"),
                "wrong",
                "application/json",
                "{}"
            )
            .await,
            StatusCode::TOO_MANY_REQUESTS
        );
        // Different client behind the same trusted proxy is unaffected
        assert_eq!(
            post_from(
                &app,
                proxy,
                Some("198.51.100.11"),
                KEY,
                "application/json",
                "{}"
            )
            .await,
            StatusCode::BAD_REQUEST
        );
    }

    #[tokio::test]
    async fn filling_bad_limits_does_not_lock_out_fresh_valid_key_client() {
        let app = app_with_proxies(parse_trusted_proxies("127.0.0.1").unwrap());
        let proxy = SocketAddr::from(([127, 0, 0, 1], 50004));
        {
            let mut bad = app.bad_limits.lock().await;
            let now = Instant::now();
            for i in 0..MAX_TRACKED + 50 {
                bad.record(
                    &format!("10.{}.{}.{}", (i >> 16) & 0xff, (i >> 8) & 0xff, i & 0xff),
                    now,
                );
            }
            assert_eq!(bad.hits.len(), MAX_TRACKED);
        }
        // Fresh valid-key client must reach JSON validation (400), not 429
        assert_eq!(
            post_from(
                &app,
                proxy,
                Some("203.0.113.99"),
                KEY,
                "application/json",
                "{}"
            )
            .await,
            StatusCode::BAD_REQUEST
        );
    }
}
