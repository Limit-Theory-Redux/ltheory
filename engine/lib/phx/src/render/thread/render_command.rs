//! Render commands for the multithreaded rendering system.
//!
//! All GPU operations are encoded as commands and sent to the render thread,
//! which owns the wgpu device, queue and surface. This allows the main thread
//! and worker threads to submit rendering work without touching them directly.

use std::sync::Arc;

use crossbeam::channel::Sender;

use super::command_category::CommandCategory;
use crate::render::{
    BindEntry, BindGroupId, BlockLayout, BufferId, CubeFace, GpuCapture, PassCommands,
    PipelineDesc, PipelineId, ReadSource, ReadbackSlot, RenderPassDesc, SamplerDesc, SamplerId,
    ShaderLayout, TexDesc, TexFormat, TexRegion, TexView, VertexFormat,
};
use crate::window::PresentMode;

/// Unique identifier for resources being created
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct ResourceId(pub u64);

/// Primitive type for drawing operations (command buffer version)
#[luajit_ffi_gen::luajit_ffi]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CmdPrimitiveType {
    Points,
    Lines,
    LineStrip,
    Triangles,
    TriangleStrip,
    TriangleFan,
    Quads,
}

/// Vertex data for immediate mode drawing
#[derive(Debug, Clone, Copy)]
#[repr(C)]
pub struct ImmVertex {
    pub pos: [f32; 3],
    pub normal: [f32; 3],
    pub uv: [f32; 2],
    pub color: [f32; 4],
}

/// A render command that can be executed on the render thread.
///
/// Commands are designed to be:
/// 1. Self-contained - all data needed is in the command
/// 2. Thread-safe to send between threads
/// 3. Efficiently batchable
#[derive(Debug, Clone)]
pub enum RenderCommand {
    /// Write `data`, tightly packed texels in the texture's own `TexFormat`
    /// layout (see `convert_texels`), to `region` of a texture. The texture's
    /// kind decides the target (1D, 2D, 3D, or a cube face by `origin[2]`).
    UpdateTexture {
        id: ResourceId,
        region: TexRegion,
        data: Vec<u8>,
    },

    /// Set a single texel of a 1D texture by resource ID
    SetTexel1DByResource {
        id: ResourceId,
        x: i32,
        color: [f32; 4],
    },

    /// Set a single texel of a 2D texture by resource ID
    SetTexel2DByResource {
        id: ResourceId,
        x: i32,
        y: i32,
        color: [f32; 4],
    },

    /// Fill every mip level below 0 from level 0 with a chain of blit
    /// passes, one per level (and face or slice).
    GenerateMips { id: ResourceId },

    /// Pack every level of `src` (a 2D texture) into `face` of `dst`, a
    /// `BC6H` cube of the same size.
    CompressHdr {
        src: ResourceId,
        dst: ResourceId,
        face: CubeFace,
    },

    /// Copy a `size[0]` x `size[1]` rectangle (one layer; `size[2]` is not
    /// used) from the origin of `src` to the origin of `dst`. Both views are
    /// one level of a 2D texture or one face of a cube, with the same format;
    /// other views are a no-op with a warning.
    CopyTexture {
        src: TexView,
        dst: TexView,
        size: [u32; 3],
    },

    /// Blocking readback of `region` of `src` in `format` (tightly packed
    /// rows, row 0 first; the executor converts if the texture is stored
    /// differently). The reply is sent directly on `reply_tx` by the executor:
    /// the caller submits the command, then blocks on `reply_tx`'s paired
    /// receiver. An empty reply means the read failed.
    ReadTextureSync {
        src: ReadSource,
        region: TexRegion,
        format: TexFormat,
        reply_tx: Sender<Vec<u8>>,
    },

    /// Start a readback of `region` of `src` in `format` into a mappable
    /// buffer without waiting. The executor polls it at `BeginFrame` and
    /// fills `slot` when the GPU is done (see `ReadbackTicket`).
    ReadbackAsync {
        src: ReadSource,
        region: TexRegion,
        format: TexFormat,
        slot: Arc<ReadbackSlot>,
    },

    // === Render Passes ===
    /// Begin a render pass: bind the attachments (or the backbuffer), set the
    /// viewport to the attachment size, apply the load ops.
    BeginRenderPass(Box<RenderPassDesc>),

    /// End the open render pass and return to the default framebuffer.
    EndRenderPass,

    /// A new frame starts in uniform-ring slot `slot`: wait until the GPU has
    /// finished the frame that last used the slot, so its ring buffers can be
    /// overwritten, and poll the pending async readbacks.
    BeginFrame { slot: u8 },

    /// The commands recorded in the open pass since the last flush, with the
    /// uniform ring bytes they reference (see `PassEncoder`).
    PassCommands(Box<PassCommands>),

    // === Binding model objects ===
    /// Create a pipeline (shader + fixed-function state).
    CreatePipeline {
        id: PipelineId,
        desc: Box<PipelineDesc>,
    },

    /// Create a sampler object.
    CreateSampler { id: SamplerId, desc: SamplerDesc },

    /// Create a bind group: uniform ranges and textures with samplers for one
    /// group of `shader`.
    CreateBindGroup {
        id: BindGroupId,
        shader: ResourceId,
        group: u8,
        entries: Box<[BindEntry]>,
    },

    /// Destroy bind groups (their material was dropped or changed).
    DestroyBindGroups { ids: Vec<BindGroupId> },

    /// Create a uniform buffer of `size` bytes (material parameter arenas).
    CreateBuffer { id: BufferId, size: u32 },

    /// Write `data` at byte `offset` of buffer `id`. Not allowed inside an
    /// open pass: `queue.write_buffer` is ordered before the whole submission,
    /// so the executor first submits what was recorded so far.
    WriteBuffer {
        id: BufferId,
        offset: u32,
        data: Vec<u8>,
    },

    // === Resource Creation (deferred to the render thread) ===
    /// Create a shader program from source and apply its `#group` layout
    /// (block bindings, sampler units). `reply_tx` receives the reflected
    /// uniform blocks on success, the error on a compile/link failure - the
    /// caller decides whether that's fatal (`Shader::new`/`load` panic) or
    /// recoverable (`Shader::reload` returns `false`).
    CreateShader {
        id: ResourceId,
        vertex_src: String,
        fragment_src: String,
        layout: Arc<ShaderLayout>,
        reply_tx: Sender<Result<Vec<BlockLayout>, String>>,
    },

    /// Create a texture. `data` (optional, 1D/2D/3D only) is level 0 in the
    /// texture's own `TexFormat` layout; the other levels are allocated
    /// (`desc.mips`) but not filled, see `GenerateMips`.
    CreateTexture {
        id: ResourceId,
        desc: Box<TexDesc>,
        data: Option<Vec<u8>>,
    },

    /// Create a mesh from vertex/index data
    CreateMesh {
        id: ResourceId,
        vertices: Vec<u8>,
        indices: Vec<u32>,
        vertex_format: VertexFormat,
    },

    /// Destroy multiple resources
    DestroyResources { ids: Vec<ResourceId> },

    // === Window Operations ===
    /// Resize the window surface (reconfigures the swapchain)
    Resize { width: u32, height: u32 },

    /// Change the present mode (vsync on/off). Must go through the render
    /// thread because it reconfigures the surface, which lives there - see
    /// `Engine::changed_window`.
    SetPresentMode { mode: PresentMode },

    /// Time each pass on its own from the next frame on, or stop doing so (`GpuCapture`).
    /// Its frames add to the totals `serial` (`capture_start`).
    SetGpuCapture { capture: GpuCapture, serial: u32 },

    /// Keep the pipeline cache in `dir` (the driver's compiled pipelines, read back at the next start;
    /// where the backend has one, Vulkan's), under a name for the adapter and its driver.
    SetPipelineCacheDir { dir: String },

    /// Have a pipeline made ahead of its first draw for passes to `targets` (`Targets::encode`'s text,
    /// as `Renderer::take_late_pipeline` gives it), outside any pass.
    WarmPipelineFor {
        pipeline: PipelineId,
        targets: String,
        meshes: bool,
    },

    /// Swap buffers (present frame)
    SwapBuffers,

    // === Synchronization ===
    /// Wait until the GPU has finished all submitted work
    Flush,

    /// Fence for synchronization - render thread sends fence_id back when reached.
    /// Used by blocking round-trips (readbacks, shader reload/compile, etc.)
    /// via `Renderer::sync_intern`.
    Fence { fence_id: u64 },

    /// Same as `Fence`, but replied on its own channel (see
    /// `CommandReply::PacingFence`) so it can never be consumed by a
    /// `sync_intern` call that happens to be waiting concurrently, or vice
    /// versa - the two used to share one channel, which let one steal the
    /// other's fence and corrupt `end_frame_triple_buffered`'s in-flight
    /// count (or make `sync_intern` hang waiting for a fence that was
    /// already consumed elsewhere).
    PacingFence { fence_id: u64 },

    /// Shutdown render thread
    Shutdown,
}

impl RenderCommand {
    /// Coarse cost category used by the stats dashboard. Commands in the same
    /// category have similar per-command GPU/driver cost, so summing counts
    /// and execution time per category shows *where* the render thread's
    /// frame time actually goes (pass commands vs texture data vs resources
    /// vs ...).
    pub fn category(&self) -> CommandCategory {
        use RenderCommand::*;
        match self {
            // === Texture State / Data ===
            UpdateTexture { .. }
            | SetTexel1DByResource { .. }
            | SetTexel2DByResource { .. }
            | GenerateMips { .. }
            | CompressHdr { .. }
            | CopyTexture { .. } => CommandCategory::TextureData,

            // === Blocking Readbacks ===
            ReadTextureSync { .. } | ReadbackAsync { .. } => CommandCategory::Readback,

            // === Render Passes ===
            BeginRenderPass(_) | EndRenderPass => CommandCategory::Framebuffer,
            BeginFrame { .. } => CommandCategory::Sync,
            PassCommands(_) => CommandCategory::Draw,

            // === Resource Creation / Destruction ===
            CreateShader { .. }
            | CreatePipeline { .. }
            | WarmPipelineFor { .. }
            | CreateSampler { .. }
            | CreateBindGroup { .. }
            | DestroyBindGroups { .. }
            | CreateBuffer { .. }
            | WriteBuffer { .. }
            | CreateTexture { .. }
            | CreateMesh { .. }
            | DestroyResources { .. } => CommandCategory::Resource,

            // === Window / Synchronization ===
            Resize { .. }
            | SetPresentMode { .. }
            | SetPipelineCacheDir { .. }
            | SetGpuCapture { .. }
            | SwapBuffers
            | Flush
            | Fence { .. }
            | PacingFence { .. }
            | Shutdown => CommandCategory::Sync,
        }
    }

    /// Returns true if this command requires synchronization
    pub fn requires_sync(&self) -> bool {
        matches!(
            self,
            RenderCommand::SwapBuffers
                | RenderCommand::Fence { .. }
                | RenderCommand::PacingFence { .. }
                | RenderCommand::Shutdown
                | RenderCommand::CreateShader { .. }
                | RenderCommand::CreateTexture { .. }
                | RenderCommand::CreateMesh { .. }
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_command_categories() {
        assert_eq!(RenderCommand::SwapBuffers.category(), CommandCategory::Sync);
        assert_eq!(
            RenderCommand::EndRenderPass.category(),
            CommandCategory::Framebuffer
        );
    }
}
