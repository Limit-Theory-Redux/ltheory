# Performance Stats Server & Dashboard

The engine ships a built-in HTTP stats server that exposes the render
pipeline's per-frame counters and the Lua producer's profiler scopes in
real time. It is a **diagnostics tool only** — it adds a small per-frame
overhead (one mutex-guarded snapshot copy per frame end) and should be
used for profiling sessions, not shipped builds.

## Enabling

The feature is compiled in with the `stats-server` cargo feature. Once
built with the feature, the dashboard starts **automatically** on port
`8777`:

```bash
cargo run -p ltr --features stats-server
```

Use `--stats-server <port>` to serve on a different port instead:

```bash
cargo run -p ltr --features stats-server -- --stats-server 9000
```

There is no way to build with the feature and have the server stay off
for a given run — the feature gate is the on/off switch; the flag only
picks the port. `EngineSettings::stats_port` (cfg-gated on `stats-server`)
carries the port from the `ltr` CLI into `EngineSettings`, which the
launcher builds once and passes to `Engine_Entry`; `Engine::new` reads
it at startup and spawns the server on it (see
`engine/lib/phx/src/engine/engine.rs`). The
server is `start_stats_server(port)` in
`engine/lib/phx/src/render/thread/stats_server.rs` — it returns the
shared snapshot sink (`Arc<Mutex<StatsSnapshot>>`) that the render
thread publishes into each frame end.

**Building without the feature** (release builds):

```bash
cargo build -p ltr --release
```

## Endpoints

| Endpoint          | Method | Description                                                      |
|-------------------|--------|------------------------------------------------------------------|
| `/`               | GET    | The dashboard HTML (`stats_dashboard.html`, embedded via include_str!) |
| `/stats.json`     | GET    | Latest `StatsSnapshot` (render-thread counters) as JSON          |
| `/profile.json`   | GET    | Lua producer profiler scopes (with nesting parent) as JSON       |
| `/profile/toggle` | GET    | Enable/disable the producer profiler (picked up on the main thread's next safe point) |

Anything else returns `404`.

### `/profile/toggle`

The producer profiler is a global scope-stack recorder. Toggling is
**deferred**: the request handler only sets a flag; the actual
enable/disable happens on the main thread's next safe point
(`Application:onPreRender`). Never toggle from the request thread —
disabling mid-scope could panic the stack unwinder.

## `/stats.json` — render-thread counters

All times are microseconds (`*_us`). "Last frame" means the frame the
render thread most recently finished executing. The JSON nests the
render-thread counters under a `"render"` object (the executor's
`RenderStats` verbatim); main-thread producer fields and
`server_time_us` sit at the top level. The bundled dashboard merges
the two back into a flat view after fetching. Keys:

| Key | Meaning |
|-----|---------|
| `render.last_frame_time_us` | Render-thread recv + execute time for the last frame. **Excludes** the blocking buffer swap - that's `present_wait_us`, reported separately; the true frame period is the sum of the two |
| `render.present_wait_us` | Time spent presenting at `SwapBuffers`: acquiring the swapchain image, the blit and the present (vsync/vblank wait) |
| `render.recv_wait_us` / `render.recv_wait_count` | Producer starvation: render thread blocked waiting for commands |
| `render.gpu_wait_us` | Part of the frame time the render thread waited for the GPU to free the frame's ring memory: the GPU is behind, not the render thread |
| `render.submits` / `render.submit_us` | Command buffers submitted, and the time closing and submitting them took (the driver's work) |
| `render.upload_us` | Time spent writing buffers and textures |
| `render.pipelines_made` / `render.pipeline_us` | Pipelines and shaders the frame waited for, and how long: a stall the first time something is drawn (see "Pipelines made ahead" in engine/renderer.md) |
| `main_thread_wait_us` | Time the producer blocked in `end_frame_triple_buffered` (fence throttling) |
| `send_blocked_us` / `send_block_count` | Producer blocked pushing commands onto the channel |
| `channel_high_water` | Peak command-queue depth this frame (buffering health) |
| `frames_in_flight` | Current triple-buffer slot occupancy (0–3) |
| `render.commands_processed` / `render.draw_calls_cumulative` / `render.state_changes_cumulative` | Cumulative totals since launch |
| `render.commands` / `render.draw_calls` / `render.state_changes` | Per-frame values |
| `render.draw_mesh_calls` | `DrawMesh` pass commands (mesh entities) |
| `render.draw_immediate_calls` | `DrawImm` calls (batched UI/overlay/debug vertices) and fullscreen quads |
| `render.draw_instanced_calls` | `DrawMeshInstanced` and `DrawInstancedIndices` pass commands (asteroid belts and rings) |
| `render.immediate_vertices` | Vertices submitted via `DrawImm` |
| `render.instanced_data_items` | Instances drawn by those commands |
| `render.texture_bind_calls` / `render.texture_binds_skipped` / `render.texture_binds_skipped_cumulative` / `render.texture_cache_invalidations` / `render.texture_invalidations_on_shader_bind` / `render.texture_invalidations_on_shader_unbind` / `render.uniform_cache_hits` / `render.uniform_cache_misses` | Always `0`: the wgpu executor does not count them |
| `render.shader_bind_commands` | Pipeline binds in the last frame, redundant ones included |
| `render.shader_redundant_binds` | Pipeline binds skipped because that pipeline was already bound |
| `render.shader_distinct_programs` | Pipeline binds that changed the pipeline |
| `render.gpu` | GPU time per pass: `available`, `total_us`, `total_smooth_us`, `busy_us` and `passes` (`label`, `us`, `smooth_us`, heaviest first). It describes a frame a few frames older than the rest (`render/thread/gpu_timing.rs`) |
| `render.categories` | `count` and `time_us` per command category (`CommandCategory`). Always `0`: the wgpu executor fills no categories |
| `server_time_us` | Publication timestamp (µs since the UNIX epoch), used by the dashboard for wall-clock FPS averaging |

**Reading the frame-time budget:** the true frame period is
`last_frame_time_us + present_wait_us` - the first is `recv_wait + execute`,
the second is the separate, blocking present. If `recv_wait` dominates, the
producer (Lua) is the bottleneck — look at `/profile.json`. If
`present_wait` is large, the frame end blocks in the buffer swap (usually
vsync). If `main_thread_wait` is large, the producer is being throttled by
the triple-buffer fence, which is the healthy state.

## `/profile.json` — producer (Lua) scopes

The Lua side wraps systems in `Profiler.Begin('Name')` / `Profiler.End()`
calls. The server returns:

```json
{
  "enabled": true,
  "scopes": [
    { "name": "Render.Scene", "parent": "Render.Opaque",
      "scope_pct": 38.2, "cumul_pct": 90.0,
      "total_ms": 41230, "min_ms": 3.10, "max_ms": 15.32, "mean_ms": 4.57 }
  ]
}
```

| Field | Meaning |
|-------|---------|
| `name` | Scope name (matches `Profiler.Begin` argument) |
| `parent` | Scope that was active when this one began (`""` = top-level). Drives flame-graph rendering |
| `scope_pct` | Percent of the recording window spent in this scope |
| `cumul_pct` | Percent of *all* recorded time (recording window) |
| `total_ms` | Total time in scope across the recording |
| `min_ms` / `max_ms` | Min/max per-frame time |
| `mean_ms` | Mean per-frame time — the number to compare against other scopes |

**The frame-time flame graph** (dashboard "Frame time explanation"
section) combines `/stats.json` (frame total, starve, present) with
`/profile.json` (producer scopes) into one budget view: each scope is a
bar whose width = `mean_ms` relative to the widest scope, nested under
its `parent`, color-hashed per name. This is the fastest way to see
*which system contains which* (e.g. the scene passes `Render.Opaque`,
`Render.Additive` and `Render.Alpha` inside `RenderCore.render`, `GC.Step`
inside `App.onPostRender`).

### Recording a profile

1. Open `http://127.0.0.1:8777/` in a browser.
2. Hit `/profile/toggle`.
3. Let it record 10+ seconds (the scopes are rolling means; single-frame
   reads are noise).
4. Read `/profile.json` while it's still recording — the snapshot is
   cumulative from the toggle.
5. Toggle again to stop. The counters keep their last values until the
   next enable resets them.

## Dashboard

`GET /` serves the self-contained dashboard. It polls `/stats.json` and
`/profile.json` every 500ms (`POLL_MS` in the HTML) and renders:

- live frame time + starve/present rows
- per-frame counters (commands, draws, shader/texture binds)
- **Frame time** and **Commands / frame** history graphs, each ~120s
  (`HISTORY` samples at the poll cadence) with a title, Y-axis min/max
  labels, X-axis tick marks at a "nice" interval that adapts to the
  canvas width (`niceInterval` in the HTML), and the current value
  tracking the line's rightmost point. Graphs redraw on window resize.
- category breakdown table (empty: the wgpu executor fills no categories)
- **Frame time explanation**: flame graph of the producer scopes overlaid
  with the render-thread frame budget (the "where does the ms go" view)

No external JS/CSS — it's a single embedded HTML file
(`engine/lib/phx/src/render/thread/stats_dashboard.html`). Because it's
`include_str!`'d, **edits require rebuilding the binary**; a Lua-only
change won't reach the served page.

## Source map

| File | Role |
|------|------|
| `engine/lib/phx/src/render/thread/stats_server.rs` | tiny_http server: endpoints, JSON serialization |
| `engine/lib/phx/src/render/thread/stats_snapshot.rs` | `StatsSnapshot` struct + sink attachment (`attach_stats_sink`/`publish_stats_snapshot`) |
| `engine/lib/phx/src/render/thread/stats_dashboard.html` | Embedded dashboard + flame graph |
| `engine/lib/phx/src/render/thread/command_executor_wgpu.rs` | `FrameCounters`: the per-frame counters the executor's commands count into (`command_executor_wgpu/pass.rs`) |
| `engine/lib/phx/src/render/thread/command_executor_wgpu/frame.rs` | `cmd_swap_buffers`: times the present and builds `RenderStats` from the counters |
| `engine/lib/phx/src/render/thread/gpu_timing.rs` | GPU time per pass (`render.gpu`); the executor half is `command_executor_wgpu/gpu_timing.rs` |
| `engine/lib/phx/src/render/thread/renderer_threaded.rs` | The `Renderer`: `end_frame_triple_buffered`, fence throttling, `main_thread_wait_us` |
| `engine/lib/phx/src/system/profiler.rs` | Scope stack, parent tracking, snapshot |
| `script/States/Application.lua` | Lua `Profiler.Begin/End` for frame systems (onPreRender/onRender/onPostRender) |
| `script/Modules/Rendering/Systems/RenderCoreSystem.lua` | `RenderCore.render` and the `Render.*` scopes inside it (passes, `Render.Scene`, `Render.Fns`, `Render.Post.*`) |

## Adding a new scope

1. In Lua: `Profiler.Begin('My.System')` ... `Profiler.End()` — the name
   shows up in `/profile.json` and the flame graph automatically.
2. Keep scope names hierarchical (dot-separated) so the flame graph's
   parent/child rendering is meaningful.
3. Nested Begin/End pairs are fine (stack-based), but the pairs must
   balance — an unbalanced `End` panics the scope stack.
4. Avoid adding scopes inside per-mesh/per-entity hot loops for
   long-term profiling; each Begin/End is a mutex + hash lookup. Use them
   around whole passes, not individual draws (temporary micro-scopes are
   fine for a diagnosis run, remove them after).
