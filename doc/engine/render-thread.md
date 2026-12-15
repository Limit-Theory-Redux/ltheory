# Render Thread

All GPU work happens through `Renderer`/`RenderCommand`
(`render/thread/`): every GPU-touching type (`Mesh`, `Shader`, `Tex2D`, `Imm`,
`Font`, ...) takes an explicit `&mut Renderer` parameter and encodes
its work as a `RenderCommand`. `Engine` owns a single `Renderer`
(`engine.renderer: Renderer`) created at startup and reachable from Lua via
`Engine:renderer()`.

## One Backend

The renderer runs on wgpu (Vulkan, Metal or DX12, the platform's native API;
`WGPU_BACKEND` overrides it for diagnostics). `Renderer`
(`renderer_threaded.rs`) spawns a dedicated `"RenderThread"` OS thread, moves
the wgpu surface bundle into it and communicates over bounded `crossbeam`
channels.

The render thread drives one `WgpuCommandExecutor`
(`command_executor_wgpu.rs` and `command_executor_wgpu/`), which owns every
GPU object: textures, meshes, shader modules, pipelines, bind groups, the
uniform and vertex ring buffers, the backbuffer and the surface.
`RenderThread` (`render_thread.rs`) is only the plumbing around it - it pulls
`RenderCommand`s off a channel, hands them to the executor, and forwards
whatever the executor replies (`CommandReply`) back over the matching
channel. While the channel is idle it polls the device, so map and
submission-done callbacks run even when the main thread is blocked on one.

```
Main thread (game + Lua)                      Render thread (owns the device)
────────────────────────                      ───────────────────────────────
Renderer (renderer_threaded.rs)
  submit(RenderCommand) ──► bounded crossbeam channel ──► RenderThread.run()
  fence_rx ◄──────────────  Fence replies             ◄──  execute(cmd) → wgpu
  pacing_fence_rx ◄────────  PacingFence replies       ◄── (WgpuCommandExecutor)
  stats_rx ◄───────────────  per-frame RenderStats snapshot
  chunk_return_rx ◄────────  ring memory after upload
```

A headless `Renderer` (`Renderer::new_headless`, unit tests only) has no
device: the render thread answers fences and reply channels and returns ring
memory, and draws nothing.

## RenderCommand

`render_command.rs` defines the command enum sent across the channel: texture
updates (whole image, or a rectangle for the glyph atlas), render passes
(`BeginRenderPass`/`EndRenderPass`, with the draws recorded in between sent as `PassCommands`, which
also carry the uniform and vertex ring uploads), frame slots (`BeginFrame`), material parameter buffers
(`CreateBuffer`/`WriteBuffer`) and bind groups, draws (mesh, instanced, scene and immediate-batch
draws are `PassCmd`s inside `PassCommands`), resource lifecycle
(`CreateShader`/`CreateTexture`/`CreateMesh`/`DestroyResources`), readbacks,
`Resize`, `SetPresentMode`, `SwapBuffers`, `Flush`, `Fence`, `PacingFence`,
`Shutdown`.

`ResourceId(u64)` identifies a render-thread-managed resource (see below).

## Resources: `ResourceId` / `ResourceHandle`

`Renderer::create_resource()` is the *only* way to mint a `ResourceId` — it
returns a `ResourceHandle` (`resource_handle.rs`) pairing the id with a
sender into the renderer's destroy queue. `ResourceHandle` is deliberately
not `Clone`: exactly one handle exists per id, and its `Drop` impl enqueues
a destroy. Types that need a resource to outlive a single call (`Mesh`,
`Shader`, `Tex2D`, ...) hold the handle inside their shared `Rf<...Shared>`
cell so it drops exactly once, when the last clone does.

A destructor can't reach `&mut Renderer` to submit `DestroyResources`
directly, so drops only enqueue; `Renderer::end_frame_triple_buffered()`
drains the queue once per frame and submits one `DestroyResources { ids }`
batch.

## Frame Pacing & Fences

Two independent fence channels prevent cross-talk between blocking sync and
per-frame pacing:

- `fence_rx` — used only by `sync_intern()` (`Renderer::sync()`): submits
  `RenderCommand::Fence { fence_id }`, blocks until that exact id comes back,
  discards any other id it happens to receive. A `Fence` means the render
  thread has *executed* everything before it, not that the GPU has finished
  it; `Renderer:gpuFinish()` (`Flush`) is the GPU wait.
- `pacing_fence_rx` — used only by `end_frame_triple_buffered()`: submits
  `SwapBuffers` + `PacingFence`, tracks `frames_in_flight`, and blocks only
  when `frames_in_flight >= MAX_FRAMES_IN_FLIGHT` (currently `3`). The
  executor answers a `PacingFence` from `queue.on_submitted_work_done`, so
  pacing follows the GPU.

`Renderer::submit()` is non-blocking (`try_send`) on the fast path and only
falls back to a blocking `send` when the channel is full, timing the stall
into `send_blocked_us`; `channel_high_water` tracks peak channel occupancy
per frame. `try_submit()` is the non-blocking-only variant that drops the
command if the channel is full instead of stalling.

## Startup & Shutdown

`Engine::new` creates the window with winit, builds the wgpu surface bundle
from it (`WinitWindow::create_wgpu_surface`, `window/wgpu_render.rs`) and
calls `Renderer::start(bundle)` once. Frame end is driven by
`Renderer::end_frame_triple_buffered()`, called from `MainLoop::about_to_wait`.

The surface lives on the render thread, so anything that reconfigures it
goes through a `RenderCommand`: window resizes (`Resize`) and runtime vsync
changes (`Window:setPresentMode` → `SetPresentMode`). `NoVsync` maps to
`AutoNoVsync`, which falls back to the modes the surface supports.

The swapchain is made at the first present (`SwapBuffers`), not at startup;
until then those commands only change its configuration. A run that ends
before its first frame, such as a test app that quits in `onInit`, so never
has a swapchain: NVIDIA's Vulkan driver on Windows crashes destroying a device
whose swapchain never presented (exception 0x87D), and the run would end with
that code instead of the one it asked for.

At the end of a run, `Engine::shutdown` drops the renderer explicitly, before
the window handle.

The surface holds an `Arc` of the winit window, so the window lives as long
as the surface does, whatever the drop order. Dropping `Renderer` sends
`Shutdown` and joins the render thread; the commands sent before it still
execute, in order. The render thread clears the `running` flag when it ends,
whether by `Shutdown`, a closed channel or a panic: from then on the main
thread stops sending, and its waits (`sync`, frame pacing, shader and
readback replies) return instead of blocking, because their channels close.

## Stats

`Renderer` publishes a `RenderStats` snapshot once per frame over `stats_rx`
(`renderer_stats.rs`); `Renderer::get_stats()`/related getters expose it to
Lua. With the `stats-server` cargo feature, a live HTTP dashboard is also
available (on by default at port 8777, `--stats-server <port>` to
override) — see `doc/STAT_SERVER.md`.

## Quick Reference

| Concern | File |
|---|---|
| Main-thread handle: submit, fences, frame pacing, shutdown | `render/thread/renderer_threaded.rs` |
| Lua-facing FFI (`Renderer` class) | `render/thread/renderer_ffi.rs` |
| Command enum | `render/thread/render_command.rs` |
| Render-thread loop, headless answers | `render/thread/render_thread.rs` |
| Command execution + GPU objects | `render/thread/command_executor_wgpu.rs`, `command_executor_wgpu/` |
| Surface, device and queue creation | `window/wgpu_render.rs` |
| Resource id/handle | `render/thread/resource_handle.rs` |
| Renderer configuration (channel sizes) | `render/thread/config.rs` |
| Per-frame stats | `render/thread/renderer_stats.rs` |
| Stats HTTP dashboard (`stats-server` feature) | `render/thread/stats_server.rs`, `stats_snapshot.rs` |
| Batch rendering + GPU instancing (built on this layer) | `doc/engine/batch-rendering.md` |
| Shader compilation, hot-reload, UBOs | `doc/engine/shader-system.md` |
