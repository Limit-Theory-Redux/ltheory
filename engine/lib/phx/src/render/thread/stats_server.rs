//! HTTP dashboard for the render stats (`stats-server` feature).
//!
//! - `GET /`            — the self-contained HTML dashboard page
//! - `GET /stats.json`  — the latest [`StatsSnapshot`] as JSON
//! - `GET /memory.json` — live Lua object census
//! - `GET /profile.json`, `GET /profile/toggle` — producer profiler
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
    // asks, so frames pay nothing for it. Physical is the resident set (the
    // working set on Windows); 0 where the platform can't say.
    let memory = memory_stats::memory_stats();
    let mut json = format!(
        "{{\n\
         \x20 \"server_time_us\": {},\n\
         \x20 \"main_thread_wait_us\": {},\n\
         \x20 \"send_blocked_us\": {},\n\
         \x20 \"send_block_count\": {},\n\
         \x20 \"channel_high_water\": {},\n\
         \x20 \"frames_in_flight\": {},\n\
         \x20 \"process_memory_bytes\": {},\n\
         \x20 \"process_virtual_bytes\": {},\n",
        s.server_time_us,
        s.main_thread_wait_us,
        s.send_blocked_us,
        s.send_block_count,
        s.channel_high_water,
        s.frames_in_flight,
        memory.map_or(0, |m| m.physical_mem),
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
    let mut body = String::from("{\"frame\":");
    body.push_str(&frame.to_string());
    body.push_str(",\"entries\":[");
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
    info!("Stats dashboard listening on http://{addr}");

    // Polling-friendly: requests are rare (browser polls at 2 Hz), so a short
    // non-blocking loop keeps the thread responsive without busy-spinning.
    // It runs for the life of the process (the thread is detached).
    #[allow(clippy::infinite_loop)]
    loop {
        match server.recv_timeout(Duration::from_millis(200)) {
            Ok(Some(request)) => {
                let url = request.url().to_string();
                let method = request.method().clone();
                let response: tiny_http::Response<std::io::Cursor<Vec<u8>>> =
                    match (method, url.as_str()) {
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
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/json"[..],
                                )
                                .unwrap(),
                            )
                        }
                        // Live memory report (Lua object census). Rows are
                        // (category, count, bytes) pushed by the Lua
                        // MemoryReporter module; a rising category is a leak.
                        (tiny_http::Method::Get, "/memory.json") => {
                            let body = memory_to_json();
                            tiny_http::Response::from_data(body.into_bytes()).with_header(
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/json"[..],
                                )
                                .unwrap(),
                            )
                        }
                        // Live producer-scope table (Lua-side profiler). Preserves
                        // the full parent/child tree + call counts + scalar values.
                        (tiny_http::Method::Get, "/profile.json") => {
                            let body = profile_to_json();
                            tiny_http::Response::from_data(body.into_bytes()).with_header(
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/json"[..],
                                )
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
                                    tiny_http::Header::from_bytes(
                                        &b"Content-Type"[..],
                                        &b"application/json"[..],
                                    )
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
                        (tiny_http::Method::Get, "/profile/toggle") => {
                            crate::system::Profiler::request_toggle();
                            tiny_http::Response::from_data(b"{\"ok\":true}".to_vec()).with_header(
                                tiny_http::Header::from_bytes(
                                    &b"Content-Type"[..],
                                    &b"application/json"[..],
                                )
                                .unwrap(),
                            )
                        }
                        _ => tiny_http::Response::from_data(b"not found".to_vec())
                            .with_status_code(404),
                    };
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
