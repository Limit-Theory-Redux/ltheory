use crossbeam::channel::{Receiver, Sender};

use crate::render::{
    CameraState, ClipManager, Environment, ImmBatcher, MaterialArenas, PassEncoder, PassState,
    PipelineCache, Release, ResourceId, ReturnedBuffer, RingOffset, SamplerCache, ScissorUpdate,
    Shader, ShaderErrorQueue, ShaderWatcherInner, TexturePins, UniformRing, VertexRing, ViewBlock,
};

pub struct RendererData {
    /// Counter for generating unique ResourceIds. Only ever touched through
    /// `&mut self`, so a plain integer is enough - no atomic needed.
    pub next_resource_id: u64,
    /// Producer end of the destroy queue, cloned into every `ResourceHandle`
    /// so a resource's `Drop` can enqueue its id without a `&mut Renderer`.
    pub destroy_tx: Sender<ResourceId>,
    /// Consumer end, owned solely by this `Renderer` and drained once per
    /// frame in `end_frame_triple_buffered`.
    pub destroy_rx: Receiver<ResourceId>,
    /// Textures referenced by live bind groups: their destruction waits.
    pub tex_pins: TexturePins,
    /// The open render pass (one at a time) and the size of the last target.
    pub pass: PassState,
    /// Records the open pass's commands until they are flushed.
    pub encoder: PassEncoder,
    /// Uniform staging for per-pass and per-draw blocks.
    pub ring: UniformRing,
    /// Staging for instance data and instanced index lists.
    pub vertex_ring: VertexRing,
    /// Frames ended so far; selects the ring slot.
    pub frame_index: u64,
    /// Pipeline hash cache.
    pub pipelines: PipelineCache,
    /// Sampler hash cache (presets pre-registered).
    pub samplers: SamplerCache,
    /// Next `BindGroupId`.
    pub next_bind_group: u32,
    /// Material parameter arenas.
    pub arenas: MaterialArenas,
    /// Dropped materials send their arena slice and bind group back here
    /// (`Drop` has no renderer); drained once per frame.
    pub release_tx: Sender<Release>,
    pub release_rx: Receiver<Release>,
    /// The `ViewBlock` uploaded last, where, and in which frame, so passes
    /// with an identical block reuse the upload.
    pub last_view: Option<(ViewBlock, RingOffset, u64)>,
    /// Pass flushes so far, and the count when the last `RenderPass:alloc`
    /// handed out its pointer (`None` once a draw used it): a flush in
    /// between sends the block before the caller's writes are done.
    pub pass_flushes: u64,
    pub draw_alloc_flush: Option<u64>,
    /// Whether that late write was reported (once per run).
    pub late_alloc_warned: bool,
    /// Camera of the next passes (`Renderer:setCamera`).
    pub camera: CameraState,
    /// Group-0 environment maps (`Renderer:setEnvironment`).
    pub environment: Environment,
    /// Clip-rect stack (was `thread_local! CLIP_MANAGER` in clip_rect.rs)
    pub clip_rect: ClipManager,
    /// The scissor update last recorded in the open pass (`None` at its
    /// start), so a draw records `SetScissor` only when it changes.
    pub clip_emitted: Option<ScissorUpdate>,
    /// The immediate batcher (`Imm`): the current run of UI/debug vertices.
    pub imm_batch: ImmBatcher,
    /// Shader compile/reload error queue, for the hot-reload error overlay
    pub shader_errors: ShaderErrorQueue,
    /// File-watcher state for shader hot-reload; `None` until `ShaderWatcher::Init` runs
    pub shader_watcher: Option<ShaderWatcherInner>,
    /// Lazily-created shader for `Mesh::compute_ao` (was `static mut SHADER`)
    pub ao_shader: Option<Shader>,
    /// Lazily-created shader for `Mesh::compute_occlusion` (was `static mut SHADER`)
    pub occlusion_shader: Option<Shader>,
    /// Lazily-created shader for `TexCube::gen_ir_map` (was `static mut SHADER`)
    pub irmap_shader: Option<Shader>,
}

impl RendererData {
    /// Ring memory and pass command batches the executor finished with: back
    /// into their pools.
    pub fn recycle_chunk(&mut self, item: ReturnedBuffer) {
        match item {
            ReturnedBuffer::Chunk(chunk) => {
                if chunk.vertex {
                    self.vertex_ring.recycle(chunk.bytes);
                } else {
                    self.ring.recycle(chunk.bytes);
                }
            }
            ReturnedBuffer::PassCommands(batch) => {
                self.encoder.recycle(batch);
            }
        }
    }

    pub fn new(destroy_tx: Sender<ResourceId>, destroy_rx: Receiver<ResourceId>) -> Self {
        // Unbounded: `Material::drop` must never block or fail.
        let (release_tx, release_rx) = crossbeam::channel::unbounded();
        Self {
            next_resource_id: 1,
            destroy_tx,
            destroy_rx,
            tex_pins: TexturePins::default(),
            pass: PassState::default(),
            encoder: PassEncoder::new(),
            ring: UniformRing::new(),
            vertex_ring: VertexRing::new(),
            frame_index: 0,
            pipelines: PipelineCache::new(),
            samplers: SamplerCache::new(),
            next_bind_group: 0,
            arenas: MaterialArenas::new(),
            release_tx,
            release_rx,
            last_view: None,
            pass_flushes: 0,
            draw_alloc_flush: None,
            late_alloc_warned: false,
            camera: CameraState::default(),
            environment: Environment::default(),
            clip_rect: ClipManager::new(),
            clip_emitted: None,
            imm_batch: ImmBatcher::new(),
            shader_errors: ShaderErrorQueue::new(),
            shader_watcher: None,
            ao_shader: None,
            occlusion_shader: None,
            irmap_shader: None,
        }
    }
}
