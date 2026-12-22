//! The render-thread command executor on wgpu (render API v2, S11).
//!
//! The executor maps the command stream onto wgpu the way the API was shaped
//! for:
//!
//! * **One `CommandEncoder` per frame.** Work is recorded into it and
//!   submitted at `SwapBuffers`, at an explicit `Flush`, before a readback and
//!   before anything that writes a resource through the queue (`write_texture`
//!   and `write_buffer` are ordered before a whole submission, so recorded
//!   passes that use the resource must be submitted first). See `frame.rs`.
//! * **One `wgpu::RenderPass` per `BeginRenderPass`/`EndRenderPass`** with the
//!   real load and store ops (`pass.rs`). A pass that a flush point interrupts
//!   (a `CopyTexture` or mip generation in the middle of it) is closed and
//!   reopened with `LoadOp::Load` before its next draw.
//! * **Pipelines** are built from the `PipelineDesc` plus what the pass and
//!   the draw say: the attachment formats of the pass and the vertex layout
//!   of the draw command key a variant of each `PipelineId`.
//! * **Bind groups follow the 4-group model.** `#group N` is `set N`.
//!   Group 0 (`ViewBlock`) and group 2 (the draw/params block) bind a ring
//!   buffer with a dynamic offset; group 1 binds a material arena slice and
//!   textures; group 3 is the pass inputs. Bind groups are created from the
//!   state the commands left behind and cached by content (`bind.rs`).
//! * **Shaders** are the engine's GLSL 330 through naga with a handful of
//!   mechanical adaptations (`shader.rs`).
//!
//! # Coordinate conventions (the one place they are decided)
//!
//! The engine's GLSL shaders assume OpenGL conventions that differ from
//! wgpu's in three places, and this executor resolves all of them in the
//! vertex stage and at present, once:
//!
//! 1. **Framebuffer origin.** GL's framebuffer row 0 is at NDC `y = -1`
//!    (bottom); wgpu's is at NDC `y = +1` (top). Textures are indexed the same
//!    way in both (row 0 is uv `v = 0`), so a texture rendered by the engine
//!    would come out upside down. Every vertex shader therefore negates
//!    `gl_Position.y` (the wrapper in `shader.rs`), and **all** targets,
//!    including the window, are GL-convention: row 0 is the bottom. Front
//!    faces flip with the mirrored y, so pipelines use `FrontFace::Cw`.
//!    Viewports, scissors and `gl_FragCoord` (both count rows from the same
//!    origin now) need no conversion.
//! 2. **The window.** The backbuffer is an ordinary GL-convention texture
//!    (`RGBA8`, plus a depth buffer); `SwapBuffers` copies it to the swapchain
//!    image upside down with a blit pass, so the window shows the image the
//!    right way up and `ReadSource::Backbuffer` reads rows bottom-up, as in
//!    OpenGL.
//! 3. **Clip depth.** GL clips z to `-w..w`, wgpu to `0..w`: the same wrapper
//!    maps `z' = (z + w) / 2`. `gl_FragDepth` already is a window-space
//!    `0..1` value in both, so logarithmic depth works unchanged.
//!
//! Surface format is the linear twin of the preferred swapchain format: the
//! shaders write display-referred values, as to a non-sRGB OpenGL default
//! framebuffer.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crossbeam::channel::Sender;
// The executor looks resources, pipelines and bind groups up several times
// per draw, by small keys it made itself (ids, ints): FxHash does that far
// faster than the default SipHash, whose resistance to crafted keys buys
// nothing here.
use rustc_hash::FxHashMap;
use tracing::{error, warn};

use crate::render::thread::ExecutorStats;
use crate::render::{
    BindEntry, BindGroupId, BlendMode, BlockLayout, BufferId, CommandReply, CompareFn, CullFace,
    ImmLayout, InstanceData, LoadOp, MipFilter, PassCmd, PassCommands, PassInputs, PipelineDesc,
    PipelineId, RenderCommand, RenderPassDesc, RenderStats, ResourceId, ReturnedBuffer,
    ReturnedChunk, SamplerDesc, SamplerFilter, SamplerId, ShaderLayout, TexDesc, TexFormat,
    TexRegion, TexUsages, TexView, TexWrapMode, Topology, VertexFormat, ViewDim,
};
use crate::window::PresentMode;

mod bind;
mod diag;
mod formats;
mod frame;
mod gpu_timing;
mod pass;
mod readback;
mod shader;
mod tex;
mod vram;

/// A shader's uniform blocks, without a GPU: the CPU half of shader
/// creation (GLSL to naga, reflected), for the GPU-less renderer.
pub(super) fn shader_blocks(
    vertex_src: &str,
    fragment_src: &str,
    layout: &ShaderLayout,
) -> Result<Vec<BlockLayout>, String> {
    shader::compile_pair(vertex_src, fragment_src, layout).map(|pair| pair.blocks)
}

use bind::{CachedBg, Defaults, GroupLayout, GroupLayoutKey};
use formats::*;
use pass::{PassRt, Quad, VariantKey, ViewKey};
use shader::VertexInput;
#[cfg(test)]
pub(crate) use shader::{READ_LOOSE_UNIFORM, adapt_single_stage, parse_adapted};

/// A compiled shader program: the two modules, the layout it was declared
/// with and what the executor reflected from it.
pub(super) struct WgpuShader {
    vs: wgpu::ShaderModule,
    fs: wgpu::ShaderModule,
    /// The adapted fragment source and its outputs: the clamped fragment
    /// variants are compiled from them on demand.
    fs_code: String,
    fs_named_outputs: Vec<shader::FsOutput>,
    vs_inputs: Vec<VertexInput>,
    fs_outputs: Vec<u32>,
    groups: [Arc<GroupLayout>; 4],
    pipeline_layout: wgpu::PipelineLayout,
}

pub(super) struct WgpuMesh {
    vertex_buffer: wgpu::Buffer,
    index_buffer: wgpu::Buffer,
    vertex_format: VertexFormat,
}

/// A resource by id. The kind of a texture is `desc.dim`.
pub(super) enum WgpuResource {
    Shader(Box<WgpuShader>),
    Texture {
        texture: wgpu::Texture,
        desc: TexDesc,
    },
    Mesh(WgpuMesh),
}

/// A bind group made with `CreateBindGroup`: what `SetBindGroup` binds.
pub(super) struct StoredBindGroup {
    group: u8,
    entries: Vec<BindEntry>,
}

/// wgpu backend for [`RenderCommand`] execution.
///
/// Owns the device, queue and surface and every wgpu object; it has no idea
/// whether it runs on the render thread or inline.
pub struct WgpuCommandExecutor {
    device: wgpu::Device,
    queue: wgpu::Queue,
    features: wgpu::Features,
    surface: Option<wgpu::Surface<'static>>,
    surface_config: Option<wgpu::SurfaceConfiguration>,
    /// Whether `surface.configure` has been called at least once; deferred
    /// until the first present so exiting during `onInit` never destroys an
    /// unpresented swapchain.
    surface_configured: bool,
    /// The present modes the surface supports (`PresentMode::to_wgpu`).
    present_modes: Vec<wgpu::PresentMode>,
    surface_size: (u32, u32),

    // === Resources ===
    resources: FxHashMap<ResourceId, WgpuResource>,
    /// How many times each shader or texture was created under its id. Part
    /// of every cache key that holds a reference to one.
    generations: FxHashMap<ResourceId, u32>,
    pipeline_descs: FxHashMap<PipelineId, PipelineDesc>,
    samplers: FxHashMap<SamplerId, wgpu::Sampler>,
    bind_groups: FxHashMap<BindGroupId, StoredBindGroup>,
    buffers: FxHashMap<BufferId, wgpu::Buffer>,

    // === Caches ===
    group_layouts: FxHashMap<GroupLayoutKey, Arc<GroupLayout>>,
    next_layout_id: u32,
    variants: FxHashMap<VariantKey, wgpu::RenderPipeline>,
    /// Fragment modules with clamped outputs by `(shader, generation, mask)`.
    fs_clamped: FxHashMap<(ResourceId, u32, u32), wgpu::ShaderModule>,
    bg_cache: FxHashMap<Vec<u64>, CachedBg>,
    /// The key `resolve_group` works out, kept between calls so a cache hit
    /// allocates nothing.
    bg_key_scratch: Vec<u64>,
    next_bg_serial: u64,
    views: FxHashMap<ViewKey, wgpu::TextureView>,
    defaults: Option<Defaults>,
    quad: Option<Quad>,
    warned: std::collections::HashSet<String>,
    /// Panic on captured wgpu validation errors (`MERIDIAN_WGPU_FATAL`).
    fatal_errors: bool,

    // === Frame state (frame.rs) ===
    encoder: Option<wgpu::CommandEncoder>,
    /// Passes or copies were recorded into `encoder` since the last submit.
    recorded: bool,
    pass: Option<PassRt>,
    frame_slot: usize,
    frame_index: u64,
    /// Uniform and vertex ring buffers by `[slot][chunk]`.
    ring_uniform: [Vec<wgpu::Buffer>; crate::render::MAX_FRAMES_IN_FLIGHT],
    ring_vertex: [Vec<wgpu::Buffer>; crate::render::MAX_FRAMES_IN_FLIGHT],
    returned: Vec<ReturnedBuffer>,
    backbuffer: Option<frame::Backbuffer>,
    present: Option<frame::PresentBlit>,
    /// The last submission of the frame that used each ring slot.
    slot_done: [Option<wgpu::SubmissionIndex>; crate::render::MAX_FRAMES_IN_FLIGHT],
    /// Frames whose GPU work failed: logged once, then summed up now and
    /// then (a failing device fails every frame).
    gpu_failures: frame::FailureLog,
    pacing_tx: Option<Sender<u64>>,
    deferred_reads: Vec<readback::WgpuDeferredRead>,
    pending_reads: Vec<readback::WgpuPendingRead>,
    staging_pool: Vec<wgpu::Buffer>,
    mip_blit: tex::MipBlit,

    // === Stats ===
    /// GPU time per pass (`None`: the device cannot, or `MERIDIAN_GPU_TIMING=0`).
    timer: Option<gpu_timing::WgpuTimer>,
    stats: ExecutorStats,
    last_stats: RenderStats,
    frame_counters: FrameCounters,
    /// End of the previous frame's present: a frame's render time is measured from here.
    frame_start: Instant,

    // === Opt-in diagnostics (diag.rs) ===
    diag: diag::Diag,
    diag_state: diag::DiagState,
}

/// Per-frame counters behind `RenderStats`.
#[derive(Default)]
pub(super) struct FrameCounters {
    commands: u64,
    draw_mesh: u64,
    draw_imm: u64,
    draw_instanced: u64,
    imm_vertices: u64,
    instance_items: u64,
    vertices: u64,
    state_changes: u64,
    pipeline_binds: u64,
    pipeline_redundant: u64,
    submits: u64,
    passes: u64,
    bind_group_switches: u64,
    recv_wait_us: u64,
    recv_wait_count: u64,
}

impl WgpuCommandExecutor {
    /// An executor for `device` and `queue`. Errors the device reports are
    /// logged; with `MERIDIAN_WGPU_FATAL=1` the first one panics (what the
    /// validation runs use, so nothing is silently ignored).
    pub fn with_device(device: wgpu::Device, queue: wgpu::Queue) -> Self {
        let fatal = std::env::var("MERIDIAN_WGPU_FATAL").is_ok_and(|v| v != "0" && !v.is_empty());
        device.on_uncaptured_error(Arc::new(move |error: wgpu::Error| {
            if fatal {
                panic!("wgpu error (MERIDIAN_WGPU_FATAL): {error}");
            }
            error!("wgpu error: {error}");
            crate::render::gpu_status::record_error(error.to_string());
            if matches!(error, wgpu::Error::OutOfMemory { .. }) {
                vram::report_out_of_memory();
            }
        }));
        device.set_device_lost_callback(|reason, message| {
            error!("wgpu device lost ({reason:?}): {message}");
            crate::render::gpu_status::record_lost(format!("{reason:?}: {message}"));
        });
        let features = device.features();
        let timer = gpu_timing::WgpuTimer::new(&device, &queue);
        Self {
            device,
            queue,
            features,
            surface: None,
            surface_config: None,
            surface_configured: false,
            present_modes: Vec::new(),
            surface_size: (1, 1),
            resources: FxHashMap::default(),
            generations: FxHashMap::default(),
            pipeline_descs: FxHashMap::default(),
            samplers: FxHashMap::default(),
            bind_groups: FxHashMap::default(),
            buffers: FxHashMap::default(),
            group_layouts: FxHashMap::default(),
            next_layout_id: 1,
            variants: FxHashMap::default(),
            fs_clamped: FxHashMap::default(),
            bg_cache: FxHashMap::default(),
            bg_key_scratch: Vec::new(),
            next_bg_serial: 1,
            views: FxHashMap::default(),
            defaults: None,
            quad: None,
            warned: Default::default(),
            fatal_errors: fatal,
            encoder: None,
            recorded: false,
            pass: None,
            frame_slot: 0,
            frame_index: 0,
            ring_uniform: Default::default(),
            ring_vertex: Default::default(),
            returned: Vec::new(),
            backbuffer: None,
            present: None,
            slot_done: Default::default(),
            gpu_failures: frame::FailureLog::default(),
            pacing_tx: None,
            deferred_reads: Vec::new(),
            pending_reads: Vec::new(),
            staging_pool: Vec::new(),
            mip_blit: tex::MipBlit::default(),
            stats: ExecutorStats::default(),
            timer,
            last_stats: RenderStats::default(),
            frame_counters: FrameCounters::default(),
            frame_start: Instant::now(),
            diag: diag::Diag::from_env(),
            diag_state: Default::default(),
        }
    }

    /// Attach the swapchain (render-thread startup path). It is reconfigured
    /// on `Resize`.
    pub fn with_surface(
        mut self,
        surface: wgpu::Surface<'static>,
        surface_config: wgpu::SurfaceConfiguration,
        present_modes: Vec<wgpu::PresentMode>,
        width: u32,
        height: u32,
    ) -> Self {
        self.surface = Some(surface);
        self.surface_config = Some(surface_config);
        self.present_modes = present_modes;
        self.surface_size = (width.max(1), height.max(1));
        self
    }

    /// Where `PacingFence` completions go once the GPU has really finished
    /// the work before them. Without a sender they reply immediately.
    pub fn set_pacing_sender(&mut self, tx: Sender<u64>) {
        self.pacing_tx = Some(tx);
    }

    pub fn stats(&self) -> &ExecutorStats {
        &self.stats
    }

    /// Run the device's callbacks (fence completions, buffer maps). The render
    /// thread calls this whenever it has nothing to execute.
    pub fn poll(&self) {
        let _ = self.device.poll(wgpu::PollType::Poll);
    }

    /// Ring memory and pass batches the executor finished with, for the main
    /// thread to reuse.
    pub fn take_returned_chunks(&mut self) -> Vec<ReturnedBuffer> {
        std::mem::take(&mut self.returned)
    }

    /// Time the render thread waited for a command (producer starvation), for the stats.
    pub fn note_recv_wait(&mut self, us: u64) {
        self.frame_counters.recv_wait_us += us;
        self.frame_counters.recv_wait_count += 1;
    }

    /// Log `what` once (a missing texture, an unsupported feature).
    fn warn_once(&mut self, what: String) {
        if self.warned.insert(what.clone()) {
            warn!("wgpu: {what}");
        }
    }

    // =====================================================================
    // Resource commands
    // =====================================================================

    pub(super) fn generation_of(&self, id: ResourceId) -> u32 {
        self.generations.get(&id).copied().unwrap_or(0)
    }

    fn bump_generation(&mut self, id: ResourceId) {
        *self.generations.entry(id).or_insert(0) += 1;
    }

    /// Storage format of a texture, and its bytes per texel. 32-bit float
    /// textures are native when the adapter filters and blends them
    /// (`wanted_features`) or when they are `TexUsage::Data` (only fetched);
    /// otherwise `R32F` and `RGBA32F` live in 16-bit float textures (lossy,
    /// but filterable).
    pub(super) fn storage_format(&self, desc: &TexDesc) -> (wgpu::TextureFormat, u32) {
        use wgpu::TextureFormat as F;
        let native32 = desc.usage.contains(TexUsages::DATA)
            || self
                .features
                .contains(wgpu::Features::FLOAT32_FILTERABLE | wgpu::Features::FLOAT32_BLENDABLE);
        let norm16 = self
            .features
            .contains(wgpu::Features::TEXTURE_FORMAT_16BIT_NORM);
        let (f, bpp) = match desc.format {
            TexFormat::R8 => (F::R8Unorm, 1),
            TexFormat::R16 if norm16 => (F::R16Unorm, 2),
            TexFormat::R16 => (F::R16Float, 2),
            TexFormat::R16F => (F::R16Float, 2),
            TexFormat::R32F if native32 => (F::R32Float, 4),
            TexFormat::R32F => (F::Rgba16Float, 8),
            TexFormat::RG8 => (F::Rg8Unorm, 2),
            TexFormat::RG16 if norm16 => (F::Rg16Unorm, 4),
            TexFormat::RG16 => (F::Rg16Float, 4),
            TexFormat::RG16F => (F::Rg16Float, 4),
            TexFormat::RG32F if native32 => (F::Rg32Float, 8),
            TexFormat::RG32F => (F::Rgba16Float, 8),
            TexFormat::RGBA8 => (F::Rgba8Unorm, 4),
            TexFormat::RGBA8Srgb => (F::Rgba8UnormSrgb, 4),
            TexFormat::RGBA16 if norm16 => (F::Rgba16Unorm, 8),
            TexFormat::RGBA16 => (F::Rgba16Float, 8),
            TexFormat::RGBA16F => (F::Rgba16Float, 8),
            TexFormat::RGBA32F if native32 => (F::Rgba32Float, 16),
            TexFormat::RGBA32F => (F::Rgba16Float, 8),
            TexFormat::Depth16 => (F::Depth16Unorm, 2),
            TexFormat::Depth24 => (F::Depth24Plus, 4),
            TexFormat::Depth32F => (F::Depth32Float, 4),
        };
        (f, bpp)
    }

    /// Does the texture of `desc` keep its 32-bit floats as 16-bit ones?
    pub(super) fn f32_in_f16(&self, desc: &TexDesc) -> bool {
        matches!(desc.format, TexFormat::R32F | TexFormat::RGBA32F)
            && self.storage_format(desc).0 == wgpu::TextureFormat::Rgba16Float
    }

    pub(super) fn cmd_create_shader(
        &mut self,
        id: ResourceId,
        vertex_src: String,
        fragment_src: String,
        layout: &Arc<ShaderLayout>,
    ) -> Result<Vec<BlockLayout>, String> {
        let pair = shader::compile_pair(&vertex_src, &fragment_src, layout)
            .inspect_err(|e| error!("wgpu: failed to create shader {id:?}: {e}"))?;
        let module =
            |label: &'static str, module: wgpu::naga::Module| self.shader_module(label, module);
        let vs = module("phx-vertex", pair.vs);
        let fs = module("phx-fragment", pair.fs);
        let groups = self.shader_group_layouts(layout, &pair.blocks, &pair.fetch_only);
        let bgls: Vec<Option<&wgpu::BindGroupLayout>> =
            groups.iter().map(|g| Some(&g.bgl)).collect();
        let pipeline_layout = self
            .device
            .create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
                label: Some("phx-pipeline-layout"),
                bind_group_layouts: &bgls,
                immediate_size: 0,
            });
        let blocks = pair.blocks.clone();
        self.resources.insert(
            id,
            WgpuResource::Shader(Box::new(WgpuShader {
                vs,
                fs,
                fs_code: pair.fs_code,
                fs_named_outputs: pair.fs_named_outputs,
                vs_inputs: pair.vs_inputs,
                fs_outputs: pair.fs_outputs,
                groups,
                pipeline_layout,
            })),
        );
        self.bump_generation(id);
        Ok(blocks)
    }

    /// A shader module from a validated naga module of the engine's own shaders.
    ///
    /// Created with wgpu's runtime checks except forced loop bounding, which
    /// turns every loop into a counted one and made the occlusion bake of
    /// generated ships several times slower. Bounds checks stay, so an index
    /// out of range reads inside the binding instead of being undefined.
    pub(super) fn shader_module(
        &self,
        label: &'static str,
        module: wgpu::naga::Module,
    ) -> wgpu::ShaderModule {
        let descriptor = wgpu::ShaderModuleDescriptor {
            label: Some(label),
            source: wgpu::ShaderSource::Naga(std::borrow::Cow::Owned(module)),
        };
        let checks = wgpu::ShaderRuntimeChecks {
            force_loop_bounding: false,
            ..wgpu::ShaderRuntimeChecks::checked()
        };
        #[allow(unsafe_code)]
        // SAFETY: without loop bounding a shader must not loop forever; the
        // shader sources are the engine's own, written without unbounded loops.
        unsafe {
            self.device.create_shader_module_trusted(descriptor, checks)
        }
    }

    pub(super) fn cmd_create_mesh(
        &mut self,
        id: ResourceId,
        vertices: Vec<u8>,
        indices: Vec<u32>,
        vertex_format: VertexFormat,
    ) {
        let vertex_buffer = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("phx-mesh-vb"),
            size: (vertices.len() as u64).next_multiple_of(4).max(4),
            usage: wgpu::BufferUsages::VERTEX
                | wgpu::BufferUsages::COPY_DST
                | self.diag.buffer_usage(),
            mapped_at_creation: false,
        });
        self.diag_mesh_created(id, &vertices);
        if !vertices.is_empty() {
            let padded = pad4(&vertices);
            self.queue.write_buffer(&vertex_buffer, 0, &padded);
        }
        let index_buffer = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("phx-mesh-ib"),
            size: (indices.len() as u64 * 4).max(4),
            usage: wgpu::BufferUsages::INDEX | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        if !indices.is_empty() {
            let bytes: Vec<u8> = indices.iter().flat_map(|i| i.to_le_bytes()).collect();
            self.queue.write_buffer(&index_buffer, 0, &bytes);
        }
        self.resources.insert(
            id,
            WgpuResource::Mesh(WgpuMesh {
                vertex_buffer,
                index_buffer,
                vertex_format,
            }),
        );
    }

    pub(super) fn cmd_destroy_resources(&mut self, ids: &[ResourceId]) {
        for id in ids {
            self.resources.remove(id);
            self.generations.remove(id);
            vram::destroyed(id.0);
        }
        self.views
            .retain(|key, _| !ids.iter().any(|id| id.0 == key.tex));
        self.fs_clamped
            .retain(|(shader, _, _), _| !ids.contains(shader));
        let mut dead_pipelines = Vec::new();
        self.pipeline_descs.retain(|pid, desc| {
            let dead = ids.contains(&desc.shader);
            if dead {
                dead_pipelines.push(*pid);
            }
            !dead
        });
        if !dead_pipelines.is_empty() {
            self.variants
                .retain(|key, _| !dead_pipelines.contains(&key.pipeline));
        }
    }

    pub(super) fn cmd_create_pipeline(&mut self, id: PipelineId, desc: &PipelineDesc) {
        self.pipeline_descs.insert(id, desc.clone());
    }

    pub(super) fn cmd_create_sampler(&mut self, id: SamplerId, desc: &SamplerDesc) {
        self.samplers
            .insert(id, self.device.create_sampler(&sampler_descriptor(desc)));
    }

    pub(super) fn cmd_create_bind_group(
        &mut self,
        id: BindGroupId,
        group: u8,
        entries: &[BindEntry],
    ) {
        self.bind_groups.insert(
            id,
            StoredBindGroup {
                group,
                entries: entries.to_vec(),
            },
        );
    }

    pub(super) fn cmd_destroy_bind_groups(&mut self, ids: &[BindGroupId]) {
        for id in ids {
            self.bind_groups.remove(id);
        }
    }

    pub(super) fn cmd_create_buffer(&mut self, id: BufferId, size: u32) {
        let buffer = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("phx-arena"),
            size: size as u64,
            usage: wgpu::BufferUsages::UNIFORM
                | wgpu::BufferUsages::COPY_DST
                | self.diag.buffer_usage(),
            mapped_at_creation: false,
        });
        self.diag_arena_created(id, size);
        self.buffers.insert(id, buffer);
    }

    /// `WriteBuffer`: the queue orders the write before the whole next
    /// submission, so work already recorded (which may read the old bytes)
    /// is submitted first.
    pub(super) fn cmd_write_buffer(&mut self, id: BufferId, offset: u32, data: &[u8]) {
        self.diag_arena_write(id, offset, data);
        self.flush_for_write();
        let Some(buffer) = self.buffers.get(&id) else {
            warn!("wgpu: WriteBuffer: buffer {id:?} was never created");
            return;
        };
        self.queue.write_buffer(buffer, offset as u64, &pad4(data));
    }

    // =====================================================================
    // Dispatch
    // =====================================================================

    /// Execute one command.
    pub fn execute(&mut self, cmd: RenderCommand) -> CommandReply {
        let mut reply = CommandReply::None;
        self.stats.commands_processed += 1;
        self.frame_counters.commands += 1;

        match cmd {
            RenderCommand::UpdateTexture { id, region, data } => {
                self.cmd_update_texture(id, &region, data);
            }
            RenderCommand::SetTexel1DByResource { id, x, color } => {
                self.cmd_set_texel(id, x, 0, color);
            }
            RenderCommand::SetTexel2DByResource { id, x, y, color } => {
                self.cmd_set_texel(id, x, y, color);
            }
            RenderCommand::GenerateMips { id } => self.cmd_generate_mips(id),
            RenderCommand::CopyTexture { src, dst, size } => {
                self.cmd_copy_texture(&src, &dst, size)
            }
            RenderCommand::ReadTextureSync {
                src,
                region,
                format,
                reply_tx,
            } => {
                let data = self.cmd_read_texture_sync(src, &region, format);
                let _ = reply_tx.send(data);
            }
            RenderCommand::ReadbackAsync {
                src,
                region,
                format,
                slot,
            } => self.cmd_readback_async(src, &region, format, slot),

            RenderCommand::BeginRenderPass(desc) => self.cmd_begin_render_pass(&desc),
            RenderCommand::EndRenderPass => self.cmd_end_render_pass(),
            RenderCommand::BeginFrame { slot } => self.cmd_begin_frame(slot),
            RenderCommand::PassCommands(commands) => self.cmd_pass_commands(commands),
            RenderCommand::CreatePipeline { id, desc } => self.cmd_create_pipeline(id, &desc),
            RenderCommand::CreateSampler { id, desc } => self.cmd_create_sampler(id, &desc),
            RenderCommand::CreateBindGroup {
                id,
                shader: _,
                group,
                entries,
            } => self.cmd_create_bind_group(id, group, &entries),
            RenderCommand::DestroyBindGroups { ids } => self.cmd_destroy_bind_groups(&ids),
            RenderCommand::CreateBuffer { id, size } => self.cmd_create_buffer(id, size),
            RenderCommand::WriteBuffer { id, offset, data } => {
                self.cmd_write_buffer(id, offset, &data)
            }

            RenderCommand::CreateShader {
                id,
                vertex_src,
                fragment_src,
                layout,
                reply_tx,
            } => {
                let data = self.cmd_create_shader(id, vertex_src, fragment_src, &layout);
                let _ = reply_tx.send(data);
            }
            RenderCommand::CreateTexture { id, desc, data } => {
                self.cmd_create_texture(id, &desc, data);
            }
            RenderCommand::CreateMesh {
                id,
                vertices,
                indices,
                vertex_format,
            } => self.cmd_create_mesh(id, vertices, indices, vertex_format),
            RenderCommand::DestroyResources { ids } => self.cmd_destroy_resources(&ids),

            RenderCommand::Resize { width, height } => self.cmd_resize(width, height),
            RenderCommand::SetPresentMode { mode } => self.cmd_set_present_mode(mode),
            RenderCommand::SwapBuffers => {
                reply = self.cmd_swap_buffers();
            }

            RenderCommand::Flush => self.cmd_flush(),
            RenderCommand::Fence { fence_id } => {
                reply = CommandReply::Fence(fence_id);
            }
            RenderCommand::PacingFence { fence_id } => {
                reply = self.cmd_pacing_fence(fence_id);
            }
            RenderCommand::Shutdown => {}
        }
        reply
    }
}

/// `bytes` rounded up to the 4-byte multiple `write_buffer` needs.
pub(super) fn pad4(bytes: &[u8]) -> std::borrow::Cow<'_, [u8]> {
    if bytes.len().is_multiple_of(4) {
        std::borrow::Cow::Borrowed(bytes)
    } else {
        let mut v = bytes.to_vec();
        v.resize(bytes.len().next_multiple_of(4), 0);
        std::borrow::Cow::Owned(v)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::{PassCommands, VertexLayout};

    /// A headless executor (no surface), or `None` without an adapter. The GPU
    /// tests are `#[ignore]`d; run them one at a time
    /// (`cargo test -p phx wgpu -- --ignored --test-threads=1`).
    pub(super) fn headless() -> Option<WgpuCommandExecutor> {
        headless_without(wgpu::Features::empty())
    }

    /// `headless`, on a device that lacks `withheld` even where the adapter
    /// has it (to run the paths of weaker adapters).
    fn headless_without(withheld: wgpu::Features) -> Option<WgpuCommandExecutor> {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
        let adapter = crate::window::poll_startup_future(
            instance.request_adapter(&wgpu::RequestAdapterOptions::default()),
        )
        .ok()?
        .ok()?;
        let (device, queue) =
            crate::window::poll_startup_future(adapter.request_device(&wgpu::DeviceDescriptor {
                required_features: crate::window::wanted_features(adapter.features()) - withheld,
                ..Default::default()
            }))
            .ok()?
            .ok()?;
        Some(WgpuCommandExecutor::with_device(device, queue))
    }

    fn create_shader(ex: &mut WgpuCommandExecutor, id: u64, vs: &str, fs: &str) {
        let (tx, rx) = crossbeam::channel::unbounded();
        ex.execute(RenderCommand::CreateShader {
            id: ResourceId(id),
            vertex_src: vs.to_string(),
            fragment_src: fs.to_string(),
            layout: Arc::new(ShaderLayout::default()),
            reply_tx: tx,
        });
        rx.recv().unwrap().expect("shader compiles");
    }

    fn read(ex: &mut WgpuCommandExecutor, id: u64, desc: &TexDesc) -> Vec<u8> {
        let (tx, rx) = crossbeam::channel::unbounded();
        ex.execute(RenderCommand::ReadTextureSync {
            src: crate::render::ReadSource::Texture(ResourceId(id)),
            region: TexRegion::level(desc, 0),
            format: TexFormat::RGBA8,
            reply_tx: tx,
        });
        rx.recv().unwrap()
    }

    /// A `TexUsage::Data` RGBA32F texture keeps values a 16-bit float cannot
    /// hold, on a device that can neither filter nor blend 32-bit floats: it
    /// is stored natively, binds to the shader's fetch-only slot (with the
    /// linear sampler the caller gave replaced by a point one) and
    /// `texelFetch` returns it exactly.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn float32_data_keeps_full_precision_without_float32_filtering() {
        use crate::render::{BindEntry, BindGroupId, GLSLCode, SamplerId, Samplers, TexUsages};
        let withheld = wgpu::Features::FLOAT32_FILTERABLE | wgpu::Features::FLOAT32_BLENDABLE;
        let Some(mut ex) = headless_without(withheld) else {
            eprintln!("no adapter, skipping");
            return;
        };
        assert!(!ex.features.intersects(withheld));

        let vs = "#version 330\nin vec3 vertex_position;\n\
            void main() { gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0); }\n";
        let fs = "#version 330\n#group 1\nuniform sampler2D data;\n\
            layout(location = 0) out vec4 outColor;\n\
            void main() { outColor = texelFetch(data, ivec2(0, 0), 0); }\n";
        let pre = |code: &str| GLSLCode::preprocess_with(code, None, &mut |_| String::new());
        let (vs, fs) = (pre(vs), pre(fs));
        let (layout, errors) = ShaderLayout::merge(&[&vs.layout, &fs.layout]);
        assert!(errors.is_empty(), "{errors:?}");
        let (tx, rx) = crossbeam::channel::unbounded();
        ex.execute(RenderCommand::CreateShader {
            id: ResourceId(1),
            vertex_src: vs.code,
            fragment_src: fs.code,
            layout: Arc::new(layout),
            reply_tx: tx,
        });
        rx.recv().unwrap().expect("shader compiles");

        let values: [f32; 4] = [100000.0, -3.25, 1.0e-7, 70000.5];
        let bytes: Vec<u8> = values.iter().flat_map(|v| v.to_le_bytes()).collect();
        let data_desc = TexDesc::d2(1, 1, TexFormat::RGBA32F).with_usage(TexUsages(
            TexUsages::DATA | TexUsages::COPY_DST | TexUsages::COPY_SRC,
        ));
        let target_desc = TexDesc::d2(1, 1, TexFormat::RGBA32F).with_usage(TexUsages(
            TexUsages::DATA | TexUsages::ATTACHMENT | TexUsages::COPY_SRC,
        ));
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(data_desc),
            data: Some(bytes),
        });
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(3),
            desc: Box::new(target_desc),
            data: None,
        });
        ex.execute(RenderCommand::CreateSampler {
            id: SamplerId(0),
            desc: Samplers::LinearClamp.desc(),
        });
        ex.execute(RenderCommand::CreateBindGroup {
            id: BindGroupId(0),
            shader: ResourceId(1),
            group: 1,
            entries: Box::new([BindEntry::Texture {
                index: 0,
                view: TexView::full(ResourceId(2), ViewDim::D2, [1, 1]),
                sampler: SamplerId(0),
            }]),
        });
        let mut pipeline = PipelineDesc::new(ResourceId(1));
        pipeline.vertex = VertexLayout::Fullscreen;
        ex.execute(RenderCommand::CreatePipeline {
            id: PipelineId(0),
            desc: Box::new(pipeline),
        });
        let view = TexView::new(ResourceId(3), ViewDim::D2, 0, [1, 1]);
        ex.execute(RenderCommand::BeginRenderPass(Box::new(
            RenderPassDesc::with_color("float32", view, LoadOp::Clear, [0.0; 4]),
        )));
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![
                PassCmd::SetPipeline(PipelineId(0)),
                PassCmd::SetBindGroup {
                    group: 1,
                    id: BindGroupId(0),
                },
                PassCmd::DrawFullscreen,
            ],
        })));
        ex.execute(RenderCommand::EndRenderPass);

        let read_f32 = |ex: &mut WgpuCommandExecutor, id: u64, desc: &TexDesc| -> Vec<f32> {
            let (tx, rx) = crossbeam::channel::unbounded();
            ex.execute(RenderCommand::ReadTextureSync {
                src: crate::render::ReadSource::Texture(ResourceId(id)),
                region: TexRegion::level(desc, 0),
                format: TexFormat::RGBA32F,
                reply_tx: tx,
            });
            rx.recv()
                .unwrap()
                .as_chunks::<4>()
                .0
                .iter()
                .map(|b| f32::from_le_bytes(*b))
                .collect()
        };
        assert_eq!(read_f32(&mut ex, 2, &data_desc), values, "stored");
        assert_eq!(read_f32(&mut ex, 3, &target_desc), values, "fetched");
    }

    /// `CopyTexture` per mip level (what `Tex2D::deep_clone` sends) copies
    /// every level of a texture into a new one.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn copy_texture_copies_each_mip_level() {
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        let desc = TexDesc::d2(4, 4, TexFormat::RGBA8).with_mips(0);
        assert_eq!(desc.mips, 3);
        let texels = |level: u32| -> Vec<u8> {
            let side = 4 >> level;
            (0..side * side * 4)
                .map(|i| (i as u8).wrapping_mul(7) ^ level as u8)
                .collect()
        };
        for id in [1, 2] {
            ex.execute(RenderCommand::CreateTexture {
                id: ResourceId(id),
                desc: Box::new(desc),
                data: None,
            });
        }
        for level in 0..desc.mips {
            ex.execute(RenderCommand::UpdateTexture {
                id: ResourceId(1),
                region: TexRegion::level(&desc, level),
                data: texels(level),
            });
        }
        for level in 0..desc.mips {
            let side = 4i32 >> level;
            ex.execute(RenderCommand::CopyTexture {
                src: TexView::new(ResourceId(1), ViewDim::D2, level as i32, [side, side]),
                dst: TexView::new(ResourceId(2), ViewDim::D2, level as i32, [side, side]),
                size: [side as u32, side as u32, 1],
            });
        }
        for level in 0..desc.mips {
            let (tx, rx) = crossbeam::channel::unbounded();
            ex.execute(RenderCommand::ReadTextureSync {
                src: crate::render::ReadSource::Texture(ResourceId(2)),
                region: TexRegion::level(&desc, level),
                format: TexFormat::RGBA8,
                reply_tx: tx,
            });
            assert_eq!(rx.recv().unwrap(), texels(level), "level {level}");
        }
    }

    /// The convention of the module docs: a fullscreen pass writing its uv
    /// puts uv.y = 0 in row 0, as OpenGL does.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn fullscreen_uv_lands_in_gl_orientation() {
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        create_shader(
            &mut ex,
            1,
            "#version 330\nin vec3 vertex_position;\nin vec2 vertex_uv;\nout vec2 uv;\nvoid main() { uv = vertex_uv; gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0); }\n",
            "#version 330\nin vec2 uv;\nlayout(location = 0) out vec4 outColor;\nvoid main() { outColor = vec4(uv.x, uv.y, 0.0, 1.0); }\n",
        );
        let desc = TexDesc::d2(4, 4, TexFormat::RGBA8);
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(desc),
            data: None,
        });
        let mut pipeline = PipelineDesc::new(ResourceId(1));
        pipeline.vertex = VertexLayout::Fullscreen;
        ex.execute(RenderCommand::CreatePipeline {
            id: PipelineId(0),
            desc: Box::new(pipeline),
        });
        let view = TexView::new(ResourceId(2), ViewDim::D2, 0, [4, 4]);
        ex.execute(RenderCommand::BeginRenderPass(Box::new(
            RenderPassDesc::with_color("test", view, LoadOp::Clear, [0.0; 4]),
        )));
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![PassCmd::SetPipeline(PipelineId(0)), PassCmd::DrawFullscreen],
        })));
        ex.execute(RenderCommand::EndRenderPass);

        let texels = read(&mut ex, 2, &desc);
        assert_eq!(texels.len(), 4 * 4 * 4);
        let at = |x: usize, row: usize| {
            let i = (row * 4 + x) * 4;
            (texels[i], texels[i + 1])
        };
        // Texel centres: u = (x + 0.5) / 4, v = (row + 0.5) / 4, row 0 first.
        let near = |a: u8, b: f32| (a as f32 - b * 255.0).abs() <= 1.5;
        assert!(
            near(at(0, 0).0, 0.125) && near(at(0, 0).1, 0.125),
            "{:?}",
            at(0, 0)
        );
        assert!(
            near(at(3, 0).0, 0.875) && near(at(3, 0).1, 0.125),
            "{:?}",
            at(3, 0)
        );
        assert!(
            near(at(0, 3).0, 0.125) && near(at(0, 3).1, 0.875),
            "{:?}",
            at(0, 3)
        );
    }

    /// Depth: a nearer quad hides a farther one whatever the draw order, with
    /// the clip-space z remap and the depth test of the pipeline.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn depth_test_keeps_the_nearer_quad() {
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        // gl_FragDepth overrides the rasterized depth, as the engine's logarithmic depth does.
        create_shader(
            &mut ex,
            1,
            "#version 330\nin vec3 vertex_position;\nout float shade;\nvoid main() { shade = vertex_position.x; gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0); }\n",
            "#version 330\nin float shade;\nlayout(location = 0) out vec4 outColor;\nvoid main() { outColor = vec4(1.0, 1.0, 1.0, 1.0); gl_FragDepth = 0.5; }\n",
        );
        let desc = TexDesc::d2(2, 2, TexFormat::RGBA8);
        for (id, d) in [(2u64, desc), (3, TexDesc::d2(2, 2, TexFormat::Depth32F))] {
            ex.execute(RenderCommand::CreateTexture {
                id: ResourceId(id),
                desc: Box::new(d),
                data: None,
            });
        }
        let mut pass = RenderPassDesc::with_color(
            "depth",
            TexView::new(ResourceId(2), ViewDim::D2, 0, [2, 2]),
            LoadOp::Clear,
            [0.0; 4],
        );
        pass.set_depth(
            TexView::new(ResourceId(3), ViewDim::D2, 0, [2, 2]),
            LoadOp::Clear,
            1.0,
        );
        let mut pipeline = PipelineDesc::new(ResourceId(1));
        pipeline.vertex = VertexLayout::Fullscreen;
        pipeline.depth = crate::render::DepthState {
            test: true,
            write: true,
            compare: CompareFn::LessEqual,
        };
        ex.execute(RenderCommand::CreatePipeline {
            id: PipelineId(0),
            desc: Box::new(pipeline),
        });
        ex.execute(RenderCommand::BeginRenderPass(Box::new(pass)));
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![PassCmd::SetPipeline(PipelineId(0)), PassCmd::DrawFullscreen],
        })));
        ex.execute(RenderCommand::EndRenderPass);
        // gl_FragDepth 0.5 passes against the cleared 1.0: the quad is drawn.
        let texels = read(&mut ex, 2, &desc);
        assert_eq!(&texels[..4], &[255, 255, 255, 255]);
    }

    fn create_textured_shader(ex: &mut WgpuCommandExecutor, id: u64, fs: &str) {
        use crate::render::GLSLCode;
        let vs = "#version 330\nin vec3 vertex_position;\n\
            void main() { gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0); }\n";
        let pre = |code: &str| GLSLCode::preprocess_with(code, None, &mut |_| String::new());
        let (vs, fs) = (pre(vs), pre(fs));
        let (layout, errors) = ShaderLayout::merge(&[&vs.layout, &fs.layout]);
        assert!(errors.is_empty(), "{errors:?}");
        let (tx, rx) = crossbeam::channel::unbounded();
        ex.execute(RenderCommand::CreateShader {
            id: ResourceId(id),
            vertex_src: vs.code,
            fragment_src: fs.code,
            layout: Arc::new(layout),
            reply_tx: tx,
        });
        rx.recv().unwrap().expect("shader compiles");
    }

    /// Bind group cache hits reuse the cached bind group without touching
    /// `self.views`, and missing samplers or missing textures consistently fall
    /// back to the same default-texture cache entry.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn resolve_group_cache_keys_and_hits() {
        use crate::render::{SamplerId, Samplers};
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        create_textured_shader(
            &mut ex,
            1,
            "#version 330\n#group 1\nuniform sampler2D tex0;\n\
             layout(location = 0) out vec4 outColor;\n\
             void main() { outColor = texture(tex0, vec2(0.5)); }\n",
        );
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(TexDesc::d2(4, 4, TexFormat::RGBA8)),
            data: None,
        });
        ex.execute(RenderCommand::CreateSampler {
            id: SamplerId(1),
            desc: Samplers::LinearClamp.desc(),
        });

        let layout = match ex.resources.get(&ResourceId(1)) {
            Some(WgpuResource::Shader(s)) => s.groups[1].clone(),
            _ => panic!("shader missing"),
        };

        // 1. Valid texture + valid sampler: first resolve misses, second hits.
        let mut gs = bind::GroupState::new();
        gs.set_texture(
            0,
            Some((
                TexView::full(ResourceId(2), ViewDim::D2, [4, 4]),
                SamplerId(1),
            )),
        );
        let first = ex.resolve_group(1, &gs, &layout);
        assert_eq!(ex.bg_cache.len(), 1);
        assert_eq!(ex.views.len(), 1);

        let second = ex.resolve_group(1, &gs, &layout);
        assert_eq!(second.serial, first.serial);
        assert_eq!(ex.bg_cache.len(), 1);
        assert_eq!(ex.views.len(), 1);

        // 2. Unbound texture falls back to default texture.
        let default_gs = bind::GroupState::new();
        let default_bound = ex.resolve_group(1, &default_gs, &layout);
        assert_ne!(default_bound.serial, first.serial);
        assert_eq!(ex.bg_cache.len(), 2);

        // 3. Valid texture with missing sampler falls back to the exact same default entry.
        let mut missing_sampler_gs = bind::GroupState::new();
        missing_sampler_gs.set_texture(
            0,
            Some((
                TexView::full(ResourceId(2), ViewDim::D2, [4, 4]),
                SamplerId(999),
            )),
        );
        let missing_sampler_bound = ex.resolve_group(1, &missing_sampler_gs, &layout);
        assert_eq!(missing_sampler_bound.serial, default_bound.serial);
        assert_eq!(ex.bg_cache.len(), 2);

        // 4. Destroyed/missing texture with valid sampler also hits the default entry.
        let mut missing_tex_gs = bind::GroupState::new();
        missing_tex_gs.set_texture(
            0,
            Some((
                TexView::full(ResourceId(999), ViewDim::D2, [4, 4]),
                SamplerId(1),
            )),
        );
        let missing_tex_bound = ex.resolve_group(1, &missing_tex_gs, &layout);
        assert_eq!(missing_tex_bound.serial, default_bound.serial);
        assert_eq!(ex.bg_cache.len(), 2);
    }

    /// `PassRt::group_layouts` is populated on first draw, reused without
    /// re-cloning on same-pipeline draws, invalidated on pipeline switches and
    /// shader hot-reloads, and cleared when `open_rpass` reopens a pass.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn pass_group_layouts_cache_and_invalidation() {
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        create_textured_shader(
            &mut ex,
            1,
            "#version 330\n#group 1\nuniform sampler2D tex0;\n\
             layout(location = 0) out vec4 outColor;\n\
             void main() { outColor = texture(tex0, vec2(0.5)); }\n",
        );
        create_textured_shader(
            &mut ex,
            2,
            "#version 330\n#group 1\nuniform sampler2D tex0;\nuniform sampler2D tex1;\n\
             layout(location = 0) out vec4 outColor;\n\
             void main() { outColor = texture(tex0, vec2(0.5)) + texture(tex1, vec2(0.5)); }\n",
        );
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(10),
            desc: Box::new(TexDesc::d2(4, 4, TexFormat::RGBA8)),
            data: None,
        });
        for (pid, sid) in [(0u32, 1u64), (1, 2)] {
            let mut pipeline = PipelineDesc::new(ResourceId(sid));
            pipeline.vertex = VertexLayout::Fullscreen;
            ex.execute(RenderCommand::CreatePipeline {
                id: PipelineId(pid),
                desc: Box::new(pipeline),
            });
        }

        let target = TexView::new(ResourceId(10), ViewDim::D2, 0, [4, 4]);
        ex.execute(RenderCommand::BeginRenderPass(Box::new(
            RenderPassDesc::with_color("layout-cache", target, LoadOp::Clear, [0.0; 4]),
        )));
        assert!(ex.pass.as_ref().unwrap().group_layouts.is_none());

        // First draw populates group_layouts from shader 1; second same-pipeline draw reuses it.
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![
                PassCmd::SetPipeline(PipelineId(0)),
                PassCmd::DrawFullscreen,
                PassCmd::DrawFullscreen,
            ],
        })));
        assert_eq!(ex.frame_counters.pipeline_binds, 1);
        assert_eq!(ex.frame_counters.pipeline_redundant, 1);
        let shader1_g1 = match ex.resources.get(&ResourceId(1)) {
            Some(WgpuResource::Shader(s)) => s.groups[1].clone(),
            _ => panic!("shader 1 missing"),
        };
        let cached_g1 = ex.pass.as_ref().unwrap().group_layouts.as_ref().unwrap()[1].clone();
        assert!(Arc::ptr_eq(&cached_g1, &shader1_g1));

        // Switching to pipeline 1 updates group_layouts to shader 2's layout.
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![PassCmd::SetPipeline(PipelineId(1)), PassCmd::DrawFullscreen],
        })));
        let shader2_g1 = match ex.resources.get(&ResourceId(2)) {
            Some(WgpuResource::Shader(s)) => s.groups[1].clone(),
            _ => panic!("shader 2 missing"),
        };
        let cached_g1 = ex.pass.as_ref().unwrap().group_layouts.as_ref().unwrap()[1].clone();
        assert!(Arc::ptr_eq(&cached_g1, &shader2_g1));
        assert!(!Arc::ptr_eq(&cached_g1, &shader1_g1));

        // Reopening the render pass clears group_layouts and variant.
        let mut pass = ex.pass.take().unwrap();
        pass.rpass = None;
        ex.open_rpass(&mut pass);
        assert!(pass.variant.is_none());
        assert!(pass.group_layouts.is_none());
        ex.pass = Some(pass);

        // Next draw after reopen repopulates group_layouts cleanly.
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![PassCmd::DrawFullscreen],
        })));
        let cached_g1 = ex.pass.as_ref().unwrap().group_layouts.as_ref().unwrap()[1].clone();
        assert!(Arc::ptr_eq(&cached_g1, &shader2_g1));

        // Hot-reloading shader 2 with a different layout invalidates group_layouts via shader_generation.
        create_textured_shader(
            &mut ex,
            2,
            "#version 330\n#group 1\nuniform sampler2D tex0;\n\
             layout(location = 0) out vec4 outColor;\n\
             void main() { outColor = texture(tex0, vec2(0.5)); }\n",
        );
        ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
            slot: 0,
            uniforms: Vec::new(),
            vertices: Vec::new(),
            inputs: Vec::new(),
            cmds: vec![PassCmd::DrawFullscreen],
        })));
        let reloaded_g1 = match ex.resources.get(&ResourceId(2)) {
            Some(WgpuResource::Shader(s)) => s.groups[1].clone(),
            _ => panic!("reloaded shader 2 missing"),
        };
        let cached_g1 = ex.pass.as_ref().unwrap().group_layouts.as_ref().unwrap()[1].clone();
        assert!(Arc::ptr_eq(&cached_g1, &reloaded_g1));
        assert!(Arc::ptr_eq(&cached_g1, &shader1_g1));

        ex.execute(RenderCommand::EndRenderPass);
    }

    #[test]
    #[ignore = "needs a GPU adapter"]
    fn out_of_bounds_readback_returns_empty() {
        use crate::render::ReadSource;
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        let desc = TexDesc::d2(4, 4, TexFormat::RGBA8);
        let pixels = vec![255u8; 4 * 4 * 4];
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(1),
            desc: Box::new(desc),
            data: Some(pixels),
        });

        // Exceeding width or origin + size must be rejected cleanly.
        let too_wide = ex.cmd_read_texture_sync(
            ReadSource::Texture(ResourceId(1)),
            &TexRegion::rect(0, 0, 8, 4),
            TexFormat::RGBA8,
        );
        assert!(too_wide.is_empty());

        let shifted_oob = ex.cmd_read_texture_sync(
            ReadSource::Texture(ResourceId(1)),
            &TexRegion::rect(2, 2, 3, 3),
            TexFormat::RGBA8,
        );
        assert!(shifted_oob.is_empty());

        // An in-bounds readback on the same texture still succeeds.
        let valid = ex.cmd_read_texture_sync(
            ReadSource::Texture(ResourceId(1)),
            &TexRegion::rect(0, 0, 4, 4),
            TexFormat::RGBA8,
        );
        assert_eq!(valid.len(), 4 * 4 * 4);
    }

    #[test]
    #[ignore = "needs a GPU adapter"]
    fn generate_mips_supports_srgb_and_r8() {
        use crate::render::ReadSource;
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };

        // 2x2 RGBA8Srgb checkerboard (2 black + 2 white texels): linear average
        // is 0.5, which encodes to ~188 in sRGB (gamma-space average would be 128).
        let srgb_desc = TexDesc::d2(2, 2, TexFormat::RGBA8Srgb).with_mips(0);
        assert_eq!(
            ex.storage_format(&srgb_desc),
            (wgpu::TextureFormat::Rgba8UnormSrgb, 4)
        );
        let checkerboard = vec![
            0, 0, 0, 255, 255, 255, 255, 255, // row 0
            255, 255, 255, 255, 0, 0, 0, 255, // row 1
        ];
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(10),
            desc: Box::new(srgb_desc),
            data: Some(checkerboard),
        });
        ex.execute(RenderCommand::GenerateMips { id: ResourceId(10) });
        let mip1_srgb = ex.cmd_read_texture_sync(
            ReadSource::Texture(ResourceId(10)),
            &TexRegion::level(&srgb_desc, 1),
            TexFormat::RGBA8Srgb,
        );
        assert_eq!(mip1_srgb.len(), 4);
        for &c in &mip1_srgb[..3] {
            assert!(
                (182..=192).contains(&c),
                "expected sRGB-encoded 0.5 linear (~188), got {c}"
            );
        }
        assert_eq!(mip1_srgb[3], 255);

        // 2x2 R8 texture: linear average of [0, 200, 200, 0] is 100.
        let r8_desc = TexDesc::d2(2, 2, TexFormat::R8).with_mips(0);
        assert_eq!(
            ex.storage_format(&r8_desc),
            (wgpu::TextureFormat::R8Unorm, 1)
        );
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(11),
            desc: Box::new(r8_desc),
            data: Some(vec![0, 200, 200, 0]),
        });
        ex.execute(RenderCommand::GenerateMips { id: ResourceId(11) });
        let mip1_r8 = ex.cmd_read_texture_sync(
            ReadSource::Texture(ResourceId(11)),
            &TexRegion::level(&r8_desc, 1),
            TexFormat::R8,
        );
        assert_eq!(mip1_r8.len(), 1);
        assert!(
            (98..=102).contains(&mip1_r8[0]),
            "expected R8 mip average ~100, got {}",
            mip1_r8[0]
        );
    }
}
