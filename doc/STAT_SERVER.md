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
cargo run -p meridian --features stats-server
```

The build scripts do the same with an optimized (`release-fast`) build:
`./build.sh --profile-server` or `.\build.ps1 --profile-server`.

Use `--stats-server <port>` to serve on a different port instead:

```bash
cargo run -p meridian --features stats-server -- --stats-server 9000
```

There is no way to build with the feature and have the server stay off
for a given run — the feature gate is the on/off switch; the flag only
picks the port. `EngineSettings::stats_port` (cfg-gated on `stats-server`)
carries the port from the `meridian` CLI (`engine/bin/meridian/src/main.rs`)
into `EngineSettings`; `Engine::new` reads it at startup and spawns the
server on it (see `engine/lib/phx/src/engine/engine.rs`). The server is
`start_stats_server(port)` in `engine/lib/phx/src/render/thread/stats_server.rs`
— it returns the shared snapshot sink (`Arc<Mutex<StatsSnapshot>>`) that
the render thread publishes into each frame end.

**Building without the feature** (release builds):

```bash
cargo build -p meridian --release
```

## Endpoints

| Endpoint          | Method | Description                                                      |
|-------------------|--------|------------------------------------------------------------------|
| `/`               | GET    | The dashboard HTML (`stats_dashboard.html`, embedded via `include_str!`) |
| `/stats.json`     | GET    | Latest `StatsSnapshot` (render-thread counters) as JSON          |
| `/memory.json`    | GET    | Live Lua object census (`frame`, process RSS/peak, category rows) as JSON |
| `/profile.json`   | GET    | Lua producer profiler scopes (with nesting parent, call counts, scalar values) as JSON |
| `/export.json`    | GET    | Combined `stats`, `profile`, and `memory` JSON bundle (`Content-Disposition: attachment; filename="meridian_perf_report.json"`) |
| `/profile/toggle` | POST   | Enable/disable the producer profiler (picked up on the main thread's next safe point) |

Every endpoint requires a single `Host` header matching the bound localhost
address (`127.0.0.1:<port>`, `localhost:<port>`, or `[::1]:<port>`,
case-insensitive) to block DNS rebinding. Missing, duplicate, or non-matching
`Host` headers return `403`. Non-`POST` requests to `/profile/toggle` return
`405` with `Allow: POST`; any other route returns `404`.

### `/profile/toggle`

The producer profiler is a global scope-stack recorder. Toggling is
**deferred**: the request handler only sets a flag and returns `{"ok":true}`;
the actual enable/disable happens on the main thread's next safe point
(`Application:onPreRender`). Never toggle from the request thread —
disabling mid-scope could panic the stack unwinder.

To prevent cross-origin CSRF from browser tabs, `POST /profile/toggle`
validates headers in addition to the localhost `Host` check:

- **Required** (must send one, non-duplicated): `Content-Type: application/json`
  (media-type parameters such as `; charset=utf-8` are accepted) or
  `X-Requested-With: stats-dashboard`.
- **Validated when present** (must not be duplicated):
  - `Origin` must match `http://127.0.0.1:<port>`, `http://localhost:<port>`, or
    `http://[::1]:<port>` (case-insensitive).
  - `Sec-Fetch-Site` must be `same-origin` (case-insensitive).

Requests that fail these checks return `403` without toggling the profiler;
non-`POST` methods return `405` with `Allow: POST`.

To toggle the profiler from a shell:

```bash
curl -X POST -H "Content-Type: application/json" http://127.0.0.1:8777/profile/toggle
# or:
curl -X POST -H "X-Requested-With: stats-dashboard" http://127.0.0.1:8777/profile/toggle
```

## `/stats.json` — render-thread counters

All times are microseconds (`*_us`). "Last frame" means the frame the
render thread most recently finished executing. The JSON nests the
render-thread counters under a `"render"` object (the wgpu executor's
`RenderStats`, filled in `command_executor_wgpu/frame.rs`); main-thread
producer fields and `server_time_us` sit at the top level. The bundled
dashboard merges the two back into a flat view after fetching. Keys:

| Key | Meaning |
|-----|---------|
| `render.last_frame_time_us` | Render-thread recv + execute time for the last frame. **Excludes** the blocking present - that's `present_wait_us`, reported separately; the true frame period is the sum of the two |
| `render.present_wait_us` | Time blocked presenting the frame (vsync/vblank wait) |
| `render.recv_wait_us` / `render.recv_wait_count` | Producer starvation: render thread blocked waiting for commands |
| `main_thread_wait_us` | Time the producer blocked at the frame end (frames-in-flight throttling) |
| `send_blocked_us` / `send_block_count` | Producer blocked pushing commands onto the channel |
| `channel_high_water` | Peak command-queue depth this frame (buffering health) |
| `frames_in_flight` | Current frames-in-flight occupancy (0–3) |
| `process_memory_bytes` / `process_peak_memory_bytes` / `process_virtual_bytes` | The whole process's current resident memory (the working set on Windows, as Task Manager shows it), peak resident memory, and virtual size, read when `/stats.json` is requested (0 where the platform can't say). The dashboard graphs the resident size over the last 30 minutes and shows its growth per minute, to spot a leak outside the Lua heap |
| `render.frame_count` | Cumulative number of rendered frames since launch |
| `render.commands_processed` / `render.draw_calls_cumulative` / `render.state_changes_cumulative` | Cumulative totals since launch |
| `render.commands` / `render.draw_calls` / `render.state_changes` | Per-frame values |
| `render.draw_mesh_calls` | Scene mesh draws (`SceneList` items) |
| `render.draw_immediate_calls` | Immediate draws (batched UI/overlay/debug vertices) and fullscreen quads |
| `render.draw_instanced_calls` | Instanced draws (asteroid groups) |
| `render.immediate_vertices` / `render.vertices_drawn` | Vertices submitted immediately / drawn in all |
| `render.instanced_data_items` | Per-instance entries submitted |
| `render.shader_bind_commands` | Pipeline sets, including redundant ones |
| `render.shader_redundant_binds` | Pipeline sets where it was already set |
| `render.shader_distinct_programs` | Pipeline switches this frame |
| `render.gpu` | GPU time per render pass (see below) |
| `render.categories` | Per-`CommandCategory` objects with `{ "count", "time_us" }`. `count` is the per-frame command count; `time_us` stays `0` on wgpu because `RenderStats::category_time_us` is currently unpopulated (see `TODO.md`) |
| `render.texture_bind_calls`, `render.texture_binds_skipped*`, `render.texture_cache_invalidations`, `render.uniform_cache_*` | Left from the OpenGL executor: the wgpu executor binds whole bind groups, so these stay 0 |
| `server_time_us` | Publication timestamp (µs since the UNIX epoch), used by the dashboard for wall-clock FPS averaging |

### `render.gpu` — GPU time per pass

The executor writes a GPU timestamp at the start and end of every render
pass (wgpu `Features::TIMESTAMP_QUERY`; most desktop GPUs have it) and
reads them back a few frames later without waiting
(`command_executor_wgpu/gpu_timing.rs`, `render/thread/gpu_timing.rs`;
details in `doc/engine/render-api-v2.md`, "GPU timing per pass").

```json
"gpu": { "available": true, "total_us": 9120, "total_smooth_us": 9045, "busy_us": 8710,
         "passes": [ { "label": "Alpha.PlanetRing", "us": 3310, "smooth_us": 3260 }, ... ] }
```

| Field | Meaning |
|-------|---------|
| `available` | The adapter can time passes and timing is on (`MERIDIAN_GPU_TIMING=0` turns it off). When false the rest is 0 |
| `total_us` / `total_smooth_us` | First pass start to last pass end (includes gaps between passes), and its exponential average |
| `busy_us` | Sum of the pass times (without the gaps: copies, uploads, mip generation) |
| `passes` | Up to 32 pass labels, heaviest first: `us` (last measured frame) and `smooth_us` (exponential average, 8% per frame) |

A pass is reported under the label of its `RenderPassDesc`: the scene
passes as `Opaque`, `Additive`, `Alpha` and `UI`, the post effects as
`Post.<effect>`, the deferred lighting as `Lighting` and
`Lighting.composite`. The dashboard's GPU table lists them, and the game
overlay (Ctrl+Shift+F3) shows the five heaviest. The numbers describe a
frame two or three frames older than the rest of the snapshot.

## Profiling a shader

The GPU table times whole passes, and a scene pass holds every material
of its bucket: the planet rings share `Alpha` with the atmospheres and
every other blended draw. To see what one heavy material costs, turn on
**timed passes**:

```bash
MERIDIAN_TIMED_PASSES=1 ./meridian        # or Config.render.debug.timedPasses = true
```

The draws of every material type that names a `timedPass`
(`MaterialType { ..., timedPass = "PlanetRing" }` in
`script/Shared/Definitions/MaterialDefs.lua`) then go in a scene pass of
their own, right after their bucket's pass, labelled
`<bucket pass>.<timedPass>`. Tagged today:

| Label | Material type |
|-------|---------------|
| `Opaque.Planet` | `PlanetSurface` |
| `Alpha.Atmosphere` | `PlanetAtmosphere` |
| `Alpha.PlanetRing` | `PlanetRing` |
| `Alpha.StarCorona` | `StarCorona` |

Their time leaves the bucket's own row, so `Alpha` then shows only the
rest of the blended draws. This works on any adapter that times passes
(no in-pass timestamps needed) and costs an extra pass per tagged type
while on, nothing while off. It draws the tagged materials after the
rest of their bucket, which changes the order of blended draws, so keep
it for profiling. To time another material, add `timedPass` to its type.

Per-pixel cost inside a pass (which part of the ring, how many raymarch
steps) is not measured: compare a shader change by its timed pass, with
the camera held still (`LTR_PROBE` scripts hold a view and read
`Renderer:statsGpuSummary(n)`), and expect a software rasteriser such as
lavapipe to rank shaders differently from a real GPU.

**Reading the frame-time budget:** the true frame period is
`last_frame_time_us + present_wait_us` - the first is `recv_wait + execute`,
the second is the separate, blocking present. If `recv_wait` dominates, the
producer (Lua) is the bottleneck — look at `/profile.json`. If
`present_wait` is large, the frame end blocks in the buffer swap (usually
vsync). If `main_thread_wait` is large, the producer is being throttled by
the triple-buffer fence, which is the healthy state.

## `/profile.json` — producer (Lua) scopes

The Lua side wraps systems in `Profiler.Begin('Name')` / `Profiler.End()`
calls. Two families cover gameplay Lua without any extra setup:

- `Lua.<Subscriber>.<Event>`: every event handler, named after the
  subscriber's class and the event (`ffi_ext/EventBus.lua`), e.g.
  `Lua.CameraSystem.PreRender`.
- `Sim.*`: each step of the sim loop (`Meridian:onStateSim`), e.g.
  `Sim.NPCs`, `Sim.Physics`, `Sim.Weapons.Update`.

The server returns:

```json
{
  "enabled": true,
  "frozen": false,
  "elapsed_ms": 12450.3,
  "frame_count": 742,
  "values": { "gcmem": 18432 },
  "scopes": [
    { "name": "DrawScene.ECS", "parent": "Opaque.DrawScene",
      "scope_pct": 38.2, "cumul_pct": 90.0,
      "total_ms": 41230.00, "min_ms": 3.100, "max_ms": 15.320, "mean_ms": 4.570,
      "calls_per_frame": 1.00, "total_calls": 742 }
  ]
}
```

| Field | Meaning |
|-------|---------|
| `enabled` | Whether the producer profiler is currently recording |
| `frozen` | `true` when serving the frozen snapshot from the most recent completed run after stopping |
| `elapsed_ms` | Wall-clock duration of the current (or frozen) recording window in milliseconds |
| `frame_count` | Number of frames (`loop_marker` ticks) recorded in the window |
| `values` | Map of latest scalar telemetry pushed via `Profiler.SetValue` (e.g. Lua GC metrics such as `gcmem`); updated even when `enabled` is `false` |
| `scopes[].name` | Scope name (matches `Profiler.Begin` argument) |
| `scopes[].parent` | Scope that was active when this one began (`""` = top-level). Drives flame-graph rendering |
| `scopes[].scope_pct` | Percent of the recording window spent in this scope |
| `scopes[].cumul_pct` | Percent of *all* recorded time (recording window) |
| `scopes[].total_ms` | Total time in scope across the recording |
| `scopes[].min_ms` / `scopes[].max_ms` | Min/max per-frame time |
| `scopes[].mean_ms` | Mean per-frame time — the number to compare against other scopes |
| `scopes[].calls_per_frame` | Mean number of times this scope was entered per frame |
| `scopes[].total_calls` | Total number of times this scope was entered across the recording |

**The frame-time flame graph** (dashboard "Frame time explanation"
section) combines `/stats.json` (frame total, starve, present) with
`/profile.json` (producer scopes) into one budget view: each scope is a
bar whose width = `mean_ms` relative to the widest scope, nested under
its `parent`, color-hashed per name. This is the fastest way to see
*which system contains which* (e.g. `Physics Update` inside
`App.onPreRender`, the three render passes inside `Canvas.Draw`, `GC.Step`
inside `App.onPostRender`).

### Recording a profile

1. Open `http://127.0.0.1:8777/` in a browser (or use `curl` from the shell).
2. Click the profiler toggle in the dashboard, or send an authenticated `POST`:
   ```bash
   curl -X POST -H "Content-Type: application/json" http://127.0.0.1:8777/profile/toggle
   ```
   (Omitting `Content-Type: application/json` and `X-Requested-With: stats-dashboard`,
   or sending a non-localhost `Host` or cross-origin `Origin`/`Sec-Fetch-Site`,
   returns `403`; non-`POST` methods return `405` with `Allow: POST`.)
3. Let it record 10+ seconds (the scopes are rolling means; single-frame
   reads are noise).
4. Read `/profile.json` while it's still recording — the snapshot is
   cumulative from the toggle.
5. Toggle again to stop. The last completed run remains available as a
   `frozen: true` snapshot until the next enable resets it.

## `/memory.json` & `/export.json` — memory census and report export

### `/memory.json`

Returns the latest Lua-side object census pushed by the `MemoryReporter` module
(`engine/lib/phx/src/system/memory_report.rs`), alongside process-level RSS
totals:

```json
{
  "frame": 42,
  "process_memory_bytes": 524288000,
  "process_peak_memory_bytes": 550000000,
  "entries": [
    { "category": "Entities.Ship", "count": 120, "bytes": 98304 }
  ]
}
```

| Field | Meaning |
|-------|---------|
| `frame` | Monotonic census sequence number (incremented on each Lua sampling round, not every render frame) |
| `process_memory_bytes` | Current process resident memory in bytes (0 where unavailable) |
| `process_peak_memory_bytes` | Peak process resident memory in bytes (0 where unavailable) |
| `entries` | Array of `{ "category", "count", "bytes" }` rows pushed by Lua; a rising category indicates a leak |

### `/export.json`

Returns a single diagnostic JSON bundle combining all three live snapshots:

```json
{ "stats": { ... }, "profile": { ... }, "memory": { ... } }
```

The response sets `Content-Type: application/json` and
`Content-Disposition: attachment; filename="meridian_perf_report.json"` so
browsers download it directly for offline analysis.

## Dashboard

`GET /` serves the self-contained dashboard. It polls `/stats.json` every
500ms (`POLL_MS` in the HTML), `/profile.json` every 1000ms, and
`/memory.json` every 2000ms, and renders:

- live frame time + starve/present rows
- per-frame counters (commands, draws, shader/texture binds)
- **Frame time** and **Commands / frame** history graphs, each ~120s
  (`HISTORY` samples at the poll cadence) with a title, Y-axis min/max
  labels, X-axis tick marks at a "nice" interval that adapts to the
  canvas width (`niceInterval` in the HTML), and the current value
  tracking the line's rightmost point. Graphs redraw on window resize.
- category breakdown table and Lua memory census table (`/memory.json`)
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
| `engine/lib/phx/src/render/thread/renderer_stats.rs` | `RenderStats`, the render-thread counters |
| `engine/lib/phx/src/render/thread/command_executor_wgpu/frame.rs` | Fills `RenderStats` at each frame end |
| `engine/lib/phx/src/render/thread/command_executor_wgpu/gpu_timing.rs` | Pass timestamps: query sets, resolve, readback |
| `engine/lib/phx/src/render/thread/gpu_timing.rs` | Sums them per pass label, smooths, publishes `GpuTimings` |
| `engine/lib/phx/src/render/thread/renderer_threaded.rs` | Frame end, frames-in-flight throttling, `main_thread_wait_us` |
| `engine/lib/phx/src/system/profiler.rs` | Scope stack, parent tracking, snapshot |
| `engine/lib/phx/src/system/memory_report.rs` | Lua object census store served by `/memory.json` |
| `script/States/Application.lua` | Lua `Profiler.Begin/End` for frame systems (onPreRender/onRender/onPostRender) |
| `script/Modules/Rendering/Systems/RenderCoreSystem.lua` | Scene passes and their labels, `Render.*` scopes, timed passes |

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
