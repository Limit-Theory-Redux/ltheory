//! HTTP dashboard for the render stats (`stats-server` feature).
//!
//! - `GET /`            — the self-contained HTML dashboard page
//! - `GET /stats.json`  — the latest [`StatsSnapshot`] as JSON
//! - `GET /memory.json` — live Lua object census
//! - `GET /profile.json`, `POST /profile/toggle` — producer profiler
//! - `GET /export.json` — full diagnostic bundle (stats + profiler + memory)
//!
//! The sink holds the most recent [`StatsSnapshot`]; the renderer publishes
//! one per frame when attached (see `stats_snapshot.rs`). The snapshot's
//! `render` field is the executor's plain [`RenderStats`] verbatim.

use std::sync::Arc;
use std::time::Duration;

use tracing::{error, info, warn};

use super::{CommandCategory, StatsSink, StatsSnapshot};
use crate::render::RenderStats;

/// Serialize the render-thread half of a snapshot to JSON.
///
/// Field set is small and stable, so this stays hand-rolled to keep the
/// feature's dependency footprint at just tiny_http.
fn render_stats_to_json(r: &RenderStats) -> String {
    let cats: Vec<String> = CommandCategory::ALL
        .iter()
        .map(|c| {
            format!(
                "\"{}\": {{\"count\": {}, \"time_us\": {}}}",
                c.name(),
                r.category_counts[c.index()],
                r.category_time_us[c.index()]
            )
        })
        .collect();

    format!(
        "{{\n\
         \x20 \"commands_processed\": {},\n\
         \x20 \"draw_calls_cumulative\": {},\n\
         \x20 \"state_changes_cumulative\": {},\n\
         \x20 \"frame_count\": {},\n\
         \x20 \"last_frame_time_us\": {},\n\
         \x20 \"commands\": {},\n\
         \x20 \"draw_calls\": {},\n\
         \x20 \"state_changes\": {},\n\
         \x20 \"present_wait_us\": {},\n\
         \x20 \"texture_bind_calls\": {},\n\
         \x20 \"texture_binds_skipped\": {},\n\
         \x20 \"texture_cache_invalidations\": {},\n\
         \x20 \"texture_invalidations_on_shader_bind\": {},\n\
         \x20 \"texture_invalidations_on_shader_unbind\": {},\n\
         \x20 \"draw_mesh_calls\": {},\n\
         \x20 \"draw_immediate_calls\": {},\n\
         \x20 \"draw_instanced_calls\": {},\n\
         \x20 \"immediate_vertices\": {},\n\
         \x20 \"instanced_data_items\": {},\n\
         \x20 \"vertices_drawn\": {},\n\
         \x20 \"uniform_cache_hits\": {},\n\
         \x20 \"uniform_cache_misses\": {},\n\
         \x20 \"texture_binds_skipped_cumulative\": {},\n\
         \x20 \"recv_wait_us\": {},\n\
         \x20 \"recv_wait_count\": {},\n\
         \x20 \"shader_bind_commands\": {},\n\
         \x20 \"shader_redundant_binds\": {},\n\
         \x20 \"shader_distinct_programs\": {},\n\
         \x20 \"gpu\": {},\n\
         \x20 \"categories\": {{\n{}\x20 }}\n\
         }}",
        r.commands_processed,
        r.draw_calls_cumulative,
        r.state_changes_cumulative,
        r.frame_count,
        r.last_frame_time_us,
        r.commands,
        r.draw_calls,
        r.state_changes,
        r.present_wait_us,
        r.texture_bind_calls,
        r.texture_binds_skipped,
        r.texture_cache_invalidations,
        r.texture_invalidations_on_shader_bind,
        r.texture_invalidations_on_shader_unbind,
        r.draw_mesh_calls,
        r.draw_immediate_calls,
        r.draw_instanced_calls,
        r.immediate_vertices,
        r.instanced_data_items,
        r.vertices_drawn,
        r.uniform_cache_hits,
        r.uniform_cache_misses,
        r.texture_binds_skipped_cumulative,
        r.recv_wait_us,
        r.recv_wait_count,
        r.shader_bind_commands,
        r.shader_redundant_binds,
        r.shader_distinct_programs,
        gpu_to_json(&r.gpu),
        cats.join(",\n\x20\x20"),
    )
}

/// GPU timings as a JSON object (`available: false` when n/a), times in
/// microseconds, passes heaviest first.
fn gpu_to_json(g: &super::GpuTimings) -> String {
    let passes: Vec<String> = (0..g.count as usize)
        .map(|i| {
            format!(
                "{{\"label\": \"{}\", \"us\": {}, \"smooth_us\": {}}}",
                super::gpu_label(g.label[i]).replace(['\\', '"'], "_"),
                g.us[i],
                g.smooth_us[i]
            )
        })
        .collect();
    format!(
        "{{\"available\": {}, \"total_us\": {}, \"total_smooth_us\": {}, \"busy_us\": {}, \"passes\": [{}]}}",
        g.available,
        g.total_us,
        g.total_smooth_us,
        g.busy_us,
        passes.join(", ")
    )
}

/// Serialize a full snapshot to JSON. Render-thread fields nest under
/// "render"; main-thread producer fields stay at the top level.
fn snapshot_to_json(s: &StatsSnapshot) -> String {
    // The whole process (engine, GPU driver, Lua): read when the dashboard
    // asks, so frames pay nothing for it. Resident is the OS resident set
    // (working set on Windows); 0 where the platform can't say.
    let memory = memory_stats::memory_stats();
    let resident_bytes = crate::system::ProcessMemory::resident_bytes();
    let peak_bytes = crate::system::ProcessMemory::peak_resident_bytes();
    let process_memory_bytes = if resident_bytes > 0 {
        resident_bytes
    } else {
        memory.map_or(0, |m| m.physical_mem as u64)
    };
    let mut json = format!(
        "{{\n\
         \x20 \"server_time_us\": {},\n\
         \x20 \"main_thread_wait_us\": {},\n\
         \x20 \"send_blocked_us\": {},\n\
         \x20 \"send_block_count\": {},\n\
         \x20 \"channel_high_water\": {},\n\
         \x20 \"frames_in_flight\": {},\n\
         \x20 \"process_memory_bytes\": {},\n\
         \x20 \"process_peak_memory_bytes\": {},\n\
         \x20 \"process_virtual_bytes\": {},\n",
        s.server_time_us,
        s.main_thread_wait_us,
        s.send_blocked_us,
        s.send_block_count,
        s.channel_high_water,
        s.frames_in_flight,
        process_memory_bytes,
        peak_bytes,
        memory.map_or(0, |m| m.virtual_mem),
    );
    // Embed the render-thread stats as a nested object, minus the trailing
    // newline so the closing brace of the outer object lines up.
    let render_json = render_stats_to_json(&s.render);
    let trimmed = render_json.trim_end_matches('\n');
    json.push_str("  \"render\": ");
    json.push_str(trimmed);
    json.push_str("\n}\n");
    json
}

fn json_escape(s: &str) -> String {
    s.replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('\n', "\\n")
        .replace('\r', "\\r")
        .replace('\t', "\\t")
}

fn memory_to_json() -> String {
    let (frame, entries) = crate::system::memory_report::snapshot();
    let resident_bytes = crate::system::ProcessMemory::resident_bytes();
    let peak_bytes = crate::system::ProcessMemory::peak_resident_bytes();
    let mut body = format!(
        "{{\"frame\":{frame},\"process_memory_bytes\":{resident_bytes},\"process_peak_memory_bytes\":{peak_bytes},\"entries\":["
    );
    for (i, e) in entries.iter().enumerate() {
        if i > 0 {
            body.push(',');
        }
        body.push_str(&format!(
            "{{\"category\":\"{}\",\"count\":{},\"bytes\":{}}}",
            json_escape(&e.category),
            e.count,
            e.bytes
        ));
    }
    body.push_str("]}");
    body
}

fn profile_to_json() -> String {
    let report = crate::system::Profiler::snapshot_report();
    let values = crate::system::Profiler::values_snapshot();
    let mut body = format!(
        "{{\"enabled\":{},\"frozen\":{},\"elapsed_ms\":{:.1},\"frame_count\":{},\"values\":{{",
        report.enabled, report.frozen, report.elapsed_ms, report.frame_count
    );
    for (i, (k, v)) in values.iter().enumerate() {
        if i > 0 {
            body.push(',');
        }
        body.push_str(&format!("\"{}\":{}", json_escape(k), v));
    }
    body.push_str("},\"scopes\":[");
    for (i, s) in report.scopes.iter().enumerate() {
        if i > 0 {
            body.push(',');
        }
        body.push_str(&format!(
            "{{\"name\":\"{}\",\"parent\":\"{}\",\"scope_pct\":{:.2},\"cumul_pct\":{:.1},\"total_ms\":{:.2},\"min_ms\":{:.3},\"max_ms\":{:.3},\"mean_ms\":{:.3},\"calls_per_frame\":{:.2},\"total_calls\":{}}}",
            json_escape(&s.name),
            json_escape(&s.parent),
            s.scope_pct,
            s.cumul_pct,
            s.total_ms,
            s.min_ms,
            s.max_ms,
            s.mean_ms,
            s.calls_per_frame,
            s.total_calls,
        ));
    }
    body.push_str("]}");
    body
}

/// Validate that the request carries a single `Host` header matching the bound
/// localhost address (`127.0.0.1:<port>`, `localhost:<port>`, or `[::1]:<port>`).
/// Rejects missing, duplicate, or non-matching `Host` headers to block DNS rebinding.
fn is_allowed_host(headers: &[tiny_http::Header], port: u16) -> bool {
    let mut hosts = headers
        .iter()
        .filter(|h| h.field.equiv("Host"))
        .map(|h| h.value.as_str().trim());
    let Some(host) = hosts.next() else {
        return false;
    };
    if hosts.next().is_some() {
        return false;
    }

    let allowed = [
        format!("127.0.0.1:{port}"),
        format!("localhost:{port}"),
        format!("[::1]:{port}"),
    ];
    allowed.iter().any(|a| host.eq_ignore_ascii_case(a))
}

/// Validate that an `Origin` header matches the bound localhost HTTP origin.
fn is_allowed_origin(origin: &str, port: u16) -> bool {
    let origin = origin.trim();
    let allowed = [
        format!("http://127.0.0.1:{port}"),
        format!("http://localhost:{port}"),
        format!("http://[::1]:{port}"),
    ];
    allowed.iter().any(|a| origin.eq_ignore_ascii_case(a))
}

/// Validate same-origin and non-simple-request headers for `POST /profile/toggle`.
///
/// Rejects requests if:
/// - `Sec-Fetch-Site` is present (or duplicated) and not `same-origin`
/// - `Origin` is present (or duplicated) and does not match the bound localhost origin
/// - Neither `X-Requested-With: stats-dashboard` nor `Content-Type: application/json`
///   is present (preventing simple cross-origin browser `POST` without CORS preflight)
fn is_allowed_profile_toggle_request(headers: &[tiny_http::Header], port: u16) -> bool {
    let mut fetch_sites = headers
        .iter()
        .filter(|h| h.field.equiv("Sec-Fetch-Site"))
        .map(|h| h.value.as_str().trim());
    if let Some(site) = fetch_sites.next()
        && (fetch_sites.next().is_some() || !site.eq_ignore_ascii_case("same-origin"))
    {
        return false;
    }

    let mut origins = headers
        .iter()
        .filter(|h| h.field.equiv("Origin"))
        .map(|h| h.value.as_str().trim());
    if let Some(origin) = origins.next()
        && (origins.next().is_some() || !is_allowed_origin(origin, port))
    {
        return false;
    }

    let mut requested_with = headers
        .iter()
        .filter(|h| h.field.equiv("X-Requested-With"))
        .map(|h| h.value.as_str().trim());
    let has_requested_with = match (requested_with.next(), requested_with.next()) {
        (Some(val), None) => val.eq_ignore_ascii_case("stats-dashboard"),
        _ => false,
    };

    let mut content_types = headers
        .iter()
        .filter(|h| h.field.equiv("Content-Type"))
        .map(|h| h.value.as_str());
    let has_json_content_type = match (content_types.next(), content_types.next()) {
        (Some(val), None) => val
            .split(';')
            .next()
            .is_some_and(|media_type| media_type.trim().eq_ignore_ascii_case("application/json")),
        _ => false,
    };

    has_requested_with || has_json_content_type
}

fn handle_request(
    method: &tiny_http::Method,
    url: &str,
    headers: &[tiny_http::Header],
    port: u16,
    sink: &StatsSink,
) -> tiny_http::Response<std::io::Cursor<Vec<u8>>> {
    if !is_allowed_host(headers, port) {
        return tiny_http::Response::from_data(b"forbidden".to_vec()).with_status_code(403);
    }

    match (method, url) {
        (tiny_http::Method::Get, "/") => {
            let body = include_str!("stats_dashboard.html");
            tiny_http::Response::from_data(body.as_bytes().to_vec()).with_header(
                tiny_http::Header::from_bytes(
                    &b"Content-Type"[..],
                    &b"text/html; charset=utf-8"[..],
                )
                .unwrap(),
            )
        }
        (tiny_http::Method::Get, "/stats.json") => {
            let snapshot = sink.lock().unwrap_or_else(|p| p.into_inner()).clone();
            let body = snapshot_to_json(&snapshot);
            tiny_http::Response::from_data(body.into_bytes()).with_header(
                tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..])
                    .unwrap(),
            )
        }
        // Live memory report (Lua object census). Rows are
        // (category, count, bytes) pushed by the Lua
        // MemoryReporter module; a rising category is a leak.
        (tiny_http::Method::Get, "/memory.json") => {
            let body = memory_to_json();
            tiny_http::Response::from_data(body.into_bytes()).with_header(
                tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..])
                    .unwrap(),
            )
        }
        // Live producer-scope table (Lua-side profiler). Preserves
        // the full parent/child tree + call counts + scalar values.
        (tiny_http::Method::Get, "/profile.json") => {
            let body = profile_to_json();
            tiny_http::Response::from_data(body.into_bytes()).with_header(
                tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..])
                    .unwrap(),
            )
        }
        // Full diagnostic export (stats + profiler + memory) for
        // offline / AI performance analysis.
        (tiny_http::Method::Get, "/export.json") => {
            let snapshot = sink.lock().unwrap_or_else(|p| p.into_inner()).clone();
            let stats_json = snapshot_to_json(&snapshot);
            let prof_json = profile_to_json();
            let mem_json = memory_to_json();
            let body = format!(
                "{{\"stats\":{},\"profile\":{},\"memory\":{}}}\n",
                stats_json.trim_end(),
                prof_json,
                mem_json
            );
            tiny_http::Response::from_data(body.into_bytes())
                .with_header(
                    tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..])
                        .unwrap(),
                )
                .with_header(
                    tiny_http::Header::from_bytes(
                        &b"Content-Disposition"[..],
                        &b"attachment; filename=\"meridian_perf_report.json\""[..],
                    )
                    .unwrap(),
                )
        }
        // Dashboard toggle for the producer profiler. The request
        // is picked up on the main thread's next safe point
        // (Application:onPreRender, same as F10) - never toggled
        // here, where disable() could panic mid-scope.
        (tiny_http::Method::Post, "/profile/toggle") => {
            if !is_allowed_profile_toggle_request(headers, port) {
                return tiny_http::Response::from_data(b"forbidden".to_vec()).with_status_code(403);
            }
            crate::system::Profiler::request_toggle();
            tiny_http::Response::from_data(b"{\"ok\":true}".to_vec()).with_header(
                tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"application/json"[..])
                    .unwrap(),
            )
        }
        (_, "/profile/toggle") => tiny_http::Response::from_data(b"method not allowed".to_vec())
            .with_status_code(405)
            .with_header(tiny_http::Header::from_bytes(&b"Allow"[..], &b"POST"[..]).unwrap()),
        _ => tiny_http::Response::from_data(b"not found".to_vec()).with_status_code(404),
    }
}

/// Run the dashboard server until the process exits.
pub fn run_stats_server(port: u16, sink: StatsSink) {
    let addr = format!("127.0.0.1:{port}");
    let server = match tiny_http::Server::http(&addr) {
        Ok(s) => s,
        Err(e) => {
            error!("Stats dashboard: cannot bind {addr}: {e}");
            return;
        }
    };
    let bound_port = server.server_addr().to_ip().map_or(port, |a| a.port());
    info!("Stats dashboard listening on http://127.0.0.1:{bound_port}");

    // Polling-friendly: requests are rare (browser polls at 2 Hz), so a short
    // non-blocking loop keeps the thread responsive without busy-spinning.
    // It runs for the life of the process (the thread is detached).
    #[allow(clippy::infinite_loop)]
    loop {
        match server.recv_timeout(Duration::from_millis(200)) {
            Ok(Some(request)) => {
                let response = handle_request(
                    request.method(),
                    request.url(),
                    request.headers(),
                    bound_port,
                    &sink,
                );
                if let Err(e) = request.respond(response) {
                    warn!("Stats dashboard: failed to respond: {e}");
                }
            }
            Ok(None) => {}
            Err(_) => {}
        }
    }
}

/// Spawn the dashboard server on a dedicated thread. Returns immediately.
pub fn spawn_stats_server(port: u16, sink: StatsSink) {
    std::thread::Builder::new()
        .name("StatsDashboard".into())
        .spawn(move || run_stats_server(port, sink))
        .expect("Failed to spawn stats dashboard server");
}

/// Convenience: shared sink + spawned server in one call (used by the engine).
pub fn start_stats_server(port: u16) -> Arc<std::sync::Mutex<StatsSnapshot>> {
    let sink: StatsSink = Arc::new(std::sync::Mutex::new(StatsSnapshot::default()));
    spawn_stats_server(port, sink.clone());
    sink
}

#[cfg(test)]
mod tests {
    use std::io::{Read, Write};
    use std::net::TcpStream;
    use std::sync::{Arc, Mutex};

    use super::*;

    static PROFILER_TEST_LOCK: Mutex<()> = Mutex::new(());

    fn hdr(name: &str, value: &str) -> tiny_http::Header {
        tiny_http::Header::from_bytes(name.as_bytes(), value.as_bytes()).unwrap()
    }

    fn test_sink() -> StatsSink {
        Arc::new(Mutex::new(StatsSnapshot::default()))
    }

    #[test]
    fn host_allowlist_accepts_valid_localhost_variants() {
        assert!(is_allowed_host(&[hdr("Host", "127.0.0.1:8777")], 8777));
        assert!(is_allowed_host(&[hdr("host", "localhost:8777")], 8777));
        assert!(is_allowed_host(&[hdr("HOST", "LOCALHOST:8777")], 8777));
        assert!(is_allowed_host(&[hdr("Host", "[::1]:8777")], 8777));
    }

    #[test]
    fn host_allowlist_rejects_missing_duplicate_and_non_localhost() {
        assert!(!is_allowed_host(&[], 8777));
        assert!(!is_allowed_host(&[hdr("Host", "evil.example:8777")], 8777));
        assert!(!is_allowed_host(&[hdr("Host", "127.0.0.1:9999")], 8777));
        assert!(!is_allowed_host(&[hdr("Host", "localhost")], 8777));
        assert!(!is_allowed_host(
            &[hdr("Host", "127.0.0.1:8777"), hdr("Host", "127.0.0.1:8777")],
            8777,
        ));
        assert!(!is_allowed_host(
            &[
                hdr("Host", "127.0.0.1:8777"),
                hdr("Host", "evil.example:8777")
            ],
            8777,
        ));
    }

    #[test]
    fn profile_toggle_header_checks() {
        // Valid: Content-Type: application/json (with or without charset)
        assert!(is_allowed_profile_toggle_request(
            &[hdr("Content-Type", "application/json")],
            8777,
        ));
        assert!(is_allowed_profile_toggle_request(
            &[hdr("content-type", "application/json; charset=utf-8")],
            8777,
        ));
        // Valid: X-Requested-With: stats-dashboard
        assert!(is_allowed_profile_toggle_request(
            &[hdr("X-Requested-With", "stats-dashboard")],
            8777,
        ));
        // Valid: same-origin Origin and Sec-Fetch-Site
        assert!(is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "http://127.0.0.1:8777"),
                hdr("Sec-Fetch-Site", "same-origin"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "http://LOCALHOST:8777"),
                hdr("Sec-Fetch-Site", "same-origin"),
                hdr("X-Requested-With", "stats-dashboard"),
            ],
            8777,
        ));
        assert!(is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "http://[::1]:8777"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));

        // Rejected: missing both Content-Type: application/json and X-Requested-With
        assert!(!is_allowed_profile_toggle_request(&[], 8777));
        assert!(!is_allowed_profile_toggle_request(
            &[hdr("Content-Type", "text/plain")],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[hdr("Content-Type", "application/x-www-form-urlencoded")],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[hdr("X-Requested-With", "XMLHttpRequest")],
            8777,
        ));

        // Rejected: cross-site Sec-Fetch-Site or duplicate Sec-Fetch-Site
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Sec-Fetch-Site", "cross-site"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Sec-Fetch-Site", "same-site"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Sec-Fetch-Site", "same-origin"),
                hdr("Sec-Fetch-Site", "cross-site"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));

        // Rejected: cross-origin Origin or duplicate Origin
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "http://evil.example"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "https://127.0.0.1:8777"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "null"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
        assert!(!is_allowed_profile_toggle_request(
            &[
                hdr("Origin", "http://127.0.0.1:8777"),
                hdr("Origin", "http://evil.example"),
                hdr("Content-Type", "application/json"),
            ],
            8777,
        ));
    }

    #[test]
    fn routes_enforce_host_method_and_same_origin_checks() {
        let _guard = PROFILER_TEST_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let sink = test_sink();
        let port = 8777;

        // Clear any prior toggle state.
        let _ = crate::system::Profiler::pending_toggle();

        // Valid localhost GET /stats.json succeeds.
        let resp = handle_request(
            &tiny_http::Method::Get,
            "/stats.json",
            &[hdr("Host", "127.0.0.1:8777")],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 200);

        // Arbitrary Host rejected on GET /stats.json.
        let resp = handle_request(
            &tiny_http::Method::Get,
            "/stats.json",
            &[hdr("Host", "rebind.attacker.example:8777")],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 403);

        // GET /profile/toggle returns 405 with Allow: POST and does not toggle profiler.
        let resp = handle_request(
            &tiny_http::Method::Get,
            "/profile/toggle",
            &[hdr("Host", "127.0.0.1:8777")],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 405);
        assert!(
            resp.headers()
                .iter()
                .any(|h| h.field.equiv("Allow") && h.value.as_str() == "POST")
        );
        assert!(!crate::system::Profiler::pending_toggle());

        // POST /profile/toggle with arbitrary Host returns 403 and does not toggle profiler.
        let resp = handle_request(
            &tiny_http::Method::Post,
            "/profile/toggle",
            &[
                hdr("Host", "evil.example:8777"),
                hdr("Content-Type", "application/json"),
            ],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 403);
        assert!(!crate::system::Profiler::pending_toggle());

        // POST /profile/toggle with cross-origin Origin returns 403.
        let resp = handle_request(
            &tiny_http::Method::Post,
            "/profile/toggle",
            &[
                hdr("Host", "127.0.0.1:8777"),
                hdr("Origin", "http://evil.example"),
                hdr("Content-Type", "application/json"),
            ],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 403);
        assert!(!crate::system::Profiler::pending_toggle());

        // POST /profile/toggle with Sec-Fetch-Site: cross-site returns 403.
        let resp = handle_request(
            &tiny_http::Method::Post,
            "/profile/toggle",
            &[
                hdr("Host", "127.0.0.1:8777"),
                hdr("Sec-Fetch-Site", "cross-site"),
                hdr("Content-Type", "application/json"),
            ],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 403);
        assert!(!crate::system::Profiler::pending_toggle());

        // Valid POST /profile/toggle succeeds and sets pending toggle.
        let resp = handle_request(
            &tiny_http::Method::Post,
            "/profile/toggle",
            &[
                hdr("Host", "localhost:8777"),
                hdr("Origin", "http://localhost:8777"),
                hdr("Sec-Fetch-Site", "same-origin"),
                hdr("Content-Type", "application/json"),
            ],
            port,
            &sink,
        );
        assert_eq!(resp.status_code().0, 200);
        assert!(crate::system::Profiler::pending_toggle());
    }

    #[test]
    fn http_server_end_to_end_rejects_dns_rebinding_and_csrf() {
        let _guard = PROFILER_TEST_LOCK.lock().unwrap_or_else(|p| p.into_inner());
        let server = tiny_http::Server::http("127.0.0.1:0").expect("bind ephemeral port");
        let port = server.server_addr().to_ip().unwrap().port();
        let sink = test_sink();

        let cases: Vec<(String, &str)> = vec![
            (
                format!(
                    "GET /stats.json HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 200",
            ),
            (
                format!(
                    "GET /stats.json HTTP/1.1\r\nHost: evil.example:{port}\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 403",
            ),
            (
                format!(
                    "GET /profile/toggle HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 405",
            ),
            (
                format!(
                    "POST /profile/toggle HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://evil.example\r\nContent-Type: application/json\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 403",
            ),
            (
                format!(
                    "POST /profile/toggle HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nSec-Fetch-Site: cross-site\r\nContent-Type: application/json\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 403",
            ),
            (
                format!(
                    "POST /profile/toggle HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nOrigin: http://127.0.0.1:{port}\r\nSec-Fetch-Site: same-origin\r\nContent-Type: application/json\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                ),
                "HTTP/1.1 200",
            ),
        ];

        let expected_count = cases.len();
        let server_thread = std::thread::spawn(move || {
            for _ in 0..expected_count {
                let req = server
                    .recv_timeout(Duration::from_secs(5))
                    .expect("recv")
                    .expect("request");
                let resp = handle_request(req.method(), req.url(), req.headers(), port, &sink);
                req.respond(resp).expect("respond");
            }
        });

        for (raw_request, expected_status) in cases {
            let mut stream = TcpStream::connect(("127.0.0.1", port)).expect("connect");
            stream
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            stream.write_all(raw_request.as_bytes()).expect("write");
            let mut buf = String::new();
            stream.read_to_string(&mut buf).expect("read");
            assert!(
                buf.starts_with(expected_status),
                "expected response starting with {expected_status:?}, got: {buf:?}"
            );
        }

        server_thread.join().expect("server thread");
        let _ = crate::system::Profiler::pending_toggle();
    }

    #[test]
    fn stats_and_memory_json_include_process_memory_fields() {
        let sink = test_sink();
        let headers = [hdr("Host", "127.0.0.1:8777")];

        let stats_resp = handle_request(
            &tiny_http::Method::Get,
            "/stats.json",
            &headers,
            8777,
            &sink,
        );
        assert_eq!(stats_resp.status_code().0, 200);
        let mut stats_body = String::new();
        stats_resp
            .into_reader()
            .read_to_string(&mut stats_body)
            .expect("read stats body");
        let stats_json: serde_json::Value =
            serde_json::from_str(&stats_body).expect("valid /stats.json");
        let stats_rss = stats_json["process_memory_bytes"]
            .as_u64()
            .expect("process_memory_bytes in /stats.json");
        let stats_peak = stats_json["process_peak_memory_bytes"]
            .as_u64()
            .expect("process_peak_memory_bytes in /stats.json");
        assert!(stats_json["process_virtual_bytes"].is_u64());
        assert!(stats_json["render"].is_object());

        let mem_resp = handle_request(
            &tiny_http::Method::Get,
            "/memory.json",
            &headers,
            8777,
            &sink,
        );
        assert_eq!(mem_resp.status_code().0, 200);
        let mut mem_body = String::new();
        mem_resp
            .into_reader()
            .read_to_string(&mut mem_body)
            .expect("read memory body");
        let mem_json: serde_json::Value =
            serde_json::from_str(&mem_body).expect("valid /memory.json");
        let mem_rss = mem_json["process_memory_bytes"]
            .as_u64()
            .expect("process_memory_bytes in /memory.json");
        let mem_peak = mem_json["process_peak_memory_bytes"]
            .as_u64()
            .expect("process_peak_memory_bytes in /memory.json");
        assert!(mem_json["frame"].is_u64());
        assert!(mem_json["entries"].is_array());

        #[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
        {
            assert!(stats_rss > 0, "expected non-zero /stats.json RSS");
            assert!(
                stats_peak >= stats_rss,
                "expected /stats.json peak ({stats_peak}) >= RSS ({stats_rss})"
            );
            assert!(mem_rss > 0, "expected non-zero /memory.json RSS");
            assert!(
                mem_peak >= mem_rss,
                "expected /memory.json peak ({mem_peak}) >= RSS ({mem_rss})"
            );
        }
    }
}
