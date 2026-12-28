//! `Renderer` is the single context every GPU-touching type submits
//! [`RenderCommand`]s through - see `doc/engine/render-thread.md`. Its body
//! lives in `renderer_threaded.rs`; the `#[luajit_ffi_gen::luajit_ffi] impl
//! Renderer` in `renderer_ffi.rs` only calls its public methods. This file
//! holds [`RenderStats`], the executor's per-frame counters.

/// A snapshot of the executor's counters, taken once per frame at
/// `SwapBuffers`. It travels over a channel and is cached until the next one
/// arrives (see `renderer_threaded.rs`).
#[derive(Debug, Clone, Default)]
pub struct RenderStats {
    pub commands_processed: u64,
    pub draw_calls_cumulative: u64,
    pub state_changes_cumulative: u64,
    pub frame_count: u64,
    /// Last frame render time in microseconds: render-thread receive +
    /// execute only. Deliberately excludes the blocking buffer swap
    /// (vsync/vblank wait), which is reported separately as
    /// `present_wait_us` - the true frame period is the sum of the two.
    pub last_frame_time_us: u64,
    /// Commands processed in the last frame
    pub commands: u64,
    /// Draw calls in the last frame
    pub draw_calls: u64,
    /// State changes in the last frame (per-frame equivalent of the
    /// cumulative counter)
    pub state_changes: u64,
    /// Time blocked inside `swap_buffers` (vsync wait) in the last frame
    pub present_wait_us: u64,
    /// Texture binds actually issued in the last frame (cache misses)
    pub texture_bind_calls: u64,
    /// Texture binds skipped due to caching in the last frame
    pub texture_binds_skipped: u64,
    /// Texture cache invalidations in the last frame
    pub texture_cache_invalidations: u64,
    /// Texture cache invalidations in the last frame, by source
    pub texture_invalidations_on_shader_bind: u64,
    pub texture_invalidations_on_shader_unbind: u64,
    /// Draw calls in the last frame, split by kind
    pub draw_mesh_calls: u64,
    pub draw_immediate_calls: u64,
    pub draw_instanced_calls: u64,
    /// Vertices submitted via `DrawImm` in the last frame
    pub immediate_vertices: u64,
    /// Instance-data items submitted in the last frame
    pub instanced_data_items: u64,
    /// Total vertices submitted to the GPU in the last frame (index_count
    /// for plain draws, index_count * instance_count for instanced draws).
    /// The true GPU vertex load - items * per-mesh vertex count - is what
    /// sync/frame time actually reflects for dense instanced scenes.
    pub vertices_drawn: u64,
    /// Uniform-location cache hits vs driver round-trips in the last frame
    pub uniform_cache_hits: u64,
    pub uniform_cache_misses: u64,
    /// Command counts per category in the last frame (CommandCategory order)
    pub category_counts: [u64; 12],
    /// Executor time per category in the last frame, microseconds
    /// (all zero when the dashboard isn't active; timing is opt-in)
    pub category_time_us: [u64; 12],
    /// Time the render thread was blocked waiting for commands (producer
    /// starvation), last frame, microseconds + number of starvation waits
    pub recv_wait_us: u64,
    pub recv_wait_count: u64,
    /// Shader churn: pipeline binds last frame, how many hit an already
    /// bound program (redundant), and how many distinct programs were bound.
    pub shader_bind_commands: u64,
    pub shader_redundant_binds: u64,
    pub shader_distinct_programs: u64,
    /// Texture binds skipped due to caching (cumulative)
    pub texture_binds_skipped_cumulative: u64,
    /// Render passes begun in the last frame
    pub passes: u64,
    /// Command buffers submitted in the last frame.
    pub submits: u64,
    /// Parts of `last_frame_time_us`, microseconds: waiting until the GPU was done with the frame that
    /// last used this one's ring slot, closing and submitting command buffers, writing buffers and
    /// textures, and making shaders and pipelines (`pipelines_made` of these). The rest is recording the passes.
    pub gpu_wait_us: u64,
    pub submit_us: u64,
    pub upload_us: u64,
    pub pipelines_made: u64,
    pub pipeline_us: u64,
    /// `SetBindGroup` commands executed in the last frame
    pub bind_group_switches: u64,
    /// Resource census at the last frame end. [`STAT_NA`] when the backend
    /// cannot provide it.
    pub pipelines_cached: u64,
    pub samplers: u64,
    pub bind_groups: u64,
    pub textures: u64,
    pub meshes: u64,
    /// Approximate GPU memory of all live textures (from their descriptors)
    pub texture_bytes: u64,
    /// GPU time per render pass of a completed frame a few frames back
    /// (timestamp queries). `gpu.available` is false when the backend cannot
    /// provide it or `LTHEORY_GPU_TIMING=0`.
    pub gpu: super::GpuTimings,
}

/// Value of a [`RenderStats`] field the backend cannot provide.
pub const STAT_NA: u64 = u64::MAX;
