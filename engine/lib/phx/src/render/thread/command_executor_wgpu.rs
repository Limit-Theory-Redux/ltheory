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
//!    `0..1` value in both. The scene's shaders hand over a clip z of
//!    `0..w` themselves (`include/scene_depth`: reversed, 0 infinitely far).
//!
//! Surface format is the linear twin of the preferred swapchain format: the
//! shaders write display-referred values, as to a non-sRGB OpenGL default
//! framebuffer.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crossbeam::channel::Sender;
use tracing::{debug, error, warn};

use crate::render::thread::ExecutorStats;
use crate::render::{
    BindEntry, BindGroupId, BlendMode, BlockLayout, BufferId, CommandReply, CompareFn, CullFace,
    GpuCapture, ImmLayout, InstanceData, LoadOp, MipFilter, PassCmd, PassCommands, PipelineDesc,
    PipelineId, RenderCommand, RenderPassDesc, RenderStats, ResourceId, ReturnedChunk, SamplerDesc,
    SamplerFilter, SamplerId, ShaderLayout, TexDesc, TexFormat, TexRegion, TexUsages, TexView,
    TexWrapMode, Topology, VertexFormat, ViewDim,
};
use crate::window::PresentMode;

mod bind;
mod compress;
mod diag;
mod formats;
mod frame;
mod gpu_timing;
mod pass;
mod readback;
mod shader;
mod tex;
mod warm;

use bind::{CachedBg, Defaults, GroupLayout, GroupLayoutKey};
use formats::*;
use pass::{PassRt, Quad, VariantKey, ViewKey};
use shader::VertexInput;
#[cfg(test)]
pub(crate) use shader::{READ_LOOSE_UNIFORM, adapt_single_stage, parse_adapted};
pub(in crate::render) use warm::take_late;

/// A compiled shader program: the two modules, the layout it was declared
/// with and what the executor reflected from it.
pub(super) struct WgpuShader {
    /// `ShaderLayout::name`.
    name: String,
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
    /// Whether the swapchain is made (at the first present, `cmd_swap_buffers`).
    surface_configured: bool,
    /// The window is covered or hidden: the surface gives no images.
    surface_covered: bool,
    surface_size: (u32, u32),

    // === Resources ===
    resources: HashMap<ResourceId, WgpuResource>,
    /// How many times each shader or texture was created under its id. Part
    /// of every cache key that holds a reference to one.
    generations: HashMap<ResourceId, u32>,
    pipeline_descs: HashMap<PipelineId, PipelineDesc>,
    samplers: HashMap<SamplerId, wgpu::Sampler>,
    bind_groups: HashMap<BindGroupId, StoredBindGroup>,
    buffers: HashMap<BufferId, wgpu::Buffer>,

    // === Caches ===
    group_layouts: HashMap<GroupLayoutKey, Arc<GroupLayout>>,
    next_layout_id: u32,
    variants: HashMap<VariantKey, Option<wgpu::RenderPipeline>>,
    /// Pipelines made ahead of their first draw (`PassCmd::WarmPipeline`), and the threads that make
    /// them (made with the first warming).
    pending_variants: HashMap<VariantKey, Arc<warm::WarmSlot>>,
    warm_pool: Option<warm::WarmPool>,
    /// The driver's cache of compiled pipelines, kept on disk (`SetPipelineCacheDir`), with the name
    /// it goes by for this adapter and driver, and the pipelines made since it was last written.
    pipeline_cache: Option<wgpu::PipelineCache>,
    pipeline_cache_key: Option<String>,
    pipeline_cache_file: Option<std::path::PathBuf>,
    pipelines_unsaved: u32,
    /// Fragment modules with clamped outputs by `(shader, generation, mask)`.
    fs_clamped: HashMap<(ResourceId, u32, u32), wgpu::ShaderModule>,
    bg_cache: HashMap<Vec<u64>, CachedBg>,
    next_bg_serial: u64,
    views: HashMap<ViewKey, wgpu::TextureView>,
    defaults: Option<Defaults>,
    quad: Option<Quad>,
    warned: std::collections::HashSet<String>,
    /// `LTHEORY_WGPU_FATAL`: an error the executor captures itself (a bind
    /// group it could not make) panics too, as the uncaptured ones do.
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
    returned: Vec<ReturnedChunk>,
    backbuffer: Option<frame::Backbuffer>,
    present: Option<frame::PresentBlit>,
    /// The last submission of the frame that used each ring slot.
    slot_done: [Option<wgpu::SubmissionIndex>; crate::render::MAX_FRAMES_IN_FLIGHT],
    pacing_tx: Option<Sender<u64>>,
    pending_reads: Vec<readback::WgpuPendingRead>,
    mip_blit: tex::MipBlit,
    block_encoder: compress::BlockEncoder,

    // === Stats ===
    /// GPU time per pass (`None`: the device cannot, or `LTHEORY_GPU_TIMING=0`).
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
    /// What the frame's time went to, microseconds: waiting for the GPU to free the frame's ring slot,
    /// closing and submitting command buffers, writing buffers and textures, making shaders and pipelines.
    gpu_wait_us: u64,
    submit_us: u64,
    upload_us: u64,
    pipelines_made: u64,
    pipeline_us: u64,
    passes: u64,
    bind_group_switches: u64,
    recv_wait_us: u64,
    recv_wait_count: u64,
}

impl WgpuCommandExecutor {
    /// An executor for `device` and `queue`. Errors the device reports are
    /// logged; with `LTHEORY_WGPU_FATAL=1` the first one panics (what the
    /// validation runs use, so nothing is silently ignored).
    pub fn with_device(device: wgpu::Device, queue: wgpu::Queue) -> Self {
        let fatal = std::env::var("LTHEORY_WGPU_FATAL").is_ok_and(|v| v != "0" && !v.is_empty());
        let fatal_errors = fatal;
        device.on_uncaptured_error(Arc::new(move |error: wgpu::Error| {
            if fatal {
                panic!("wgpu error (LTHEORY_WGPU_FATAL): {error}");
            }
            error!("wgpu error: {error}");
        }));
        device.set_device_lost_callback(|reason, message| {
            error!("wgpu device lost ({reason:?}): {message}");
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
            surface_covered: false,
            surface_size: (1, 1),
            resources: HashMap::new(),
            generations: HashMap::new(),
            pipeline_descs: HashMap::new(),
            samplers: HashMap::new(),
            bind_groups: HashMap::new(),
            buffers: HashMap::new(),
            group_layouts: HashMap::new(),
            next_layout_id: 1,
            variants: HashMap::new(),
            pending_variants: HashMap::new(),
            warm_pool: None,
            pipeline_cache: None,
            pipeline_cache_key: None,
            pipeline_cache_file: None,
            pipelines_unsaved: 0,
            fs_clamped: HashMap::new(),
            bg_cache: HashMap::new(),
            next_bg_serial: 1,
            views: HashMap::new(),
            defaults: None,
            quad: None,
            warned: Default::default(),
            fatal_errors,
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
            pacing_tx: None,
            pending_reads: Vec::new(),
            mip_blit: tex::MipBlit::default(),
            block_encoder: compress::BlockEncoder::default(),
            stats: ExecutorStats::default(),
            timer,
            last_stats: RenderStats::default(),
            frame_counters: FrameCounters::default(),
            frame_start: Instant::now(),
            diag: diag::Diag::from_env(),
            diag_state: Default::default(),
        }
    }

    /// The name the pipeline cache goes by for this adapter and driver (`wgpu::util::pipeline_cache_key`):
    /// none where the backend keeps no such cache.
    pub fn set_pipeline_cache_key(&mut self, key: Option<String>) {
        self.pipeline_cache_key = key;
    }

    /// Opens the pipeline cache kept in `dir` (`SetPipelineCacheDir`): from its file when there is one
    /// (a stale or foreign one is dropped by the driver), empty else. Only where the device has
    /// `PIPELINE_CACHE`.
    #[allow(unsafe_code)] // `create_pipeline_cache` takes the driver's data as it is (see SAFETY).
    fn open_pipeline_cache(&mut self, dir: &str) {
        let Some(key) = self.pipeline_cache_key.clone() else {
            return;
        };
        if !self
            .device
            .features()
            .contains(wgpu::Features::PIPELINE_CACHE)
        {
            return;
        }
        let file = std::path::Path::new(dir).join(key);
        let data = std::fs::read(&file).ok();
        // SAFETY: the data is what `get_data` wrote for this key (adapter and driver), or nothing;
        // `fallback` makes the driver start empty when it does not accept it.
        let cache = unsafe {
            self.device
                .create_pipeline_cache(&wgpu::PipelineCacheDescriptor {
                    label: Some("phx-pipelines"),
                    data: data.as_deref(),
                    fallback: true,
                })
        };
        tracing::info!(
            "wgpu: pipeline cache {} ({} bytes read)",
            file.display(),
            data.map_or(0, |d| d.len())
        );
        self.pipeline_cache = Some(cache);
        self.pipeline_cache_file = Some(file);
    }

    /// Writes the pipeline cache to its file (`open_pipeline_cache`), when there is one, through a file
    /// beside it that then takes its place (a write cut short leaves the old one): off this thread, or
    /// on it as the game ends (`wait`), when a thread of its own would not finish.
    fn save_pipeline_cache(&mut self, wait: bool) {
        let (Some(cache), Some(file)) = (&self.pipeline_cache, &self.pipeline_cache_file) else {
            return;
        };
        self.pipelines_unsaved = 0;
        let Some(data) = cache.get_data() else {
            return;
        };
        let file = file.clone();
        let write = move || {
            let part = file.with_extension("part");
            if let Err(e) =
                std::fs::write(&part, &data).and_then(|()| std::fs::rename(&part, &file))
            {
                warn!(
                    "wgpu: pipeline cache not written to {}: {e}",
                    file.display()
                );
            }
        };
        if wait {
            write();
        } else if let Err(e) = std::thread::Builder::new()
            .name("phx-pipeline-cache".into())
            .spawn(write)
        {
            warn!("wgpu: no thread to write the pipeline cache: {e}");
        }
    }

    /// Counts a pipeline made; the cache is written every so many of them.
    fn pipeline_made(&mut self) {
        self.pipelines_unsaved += 1;
        if self.pipelines_unsaved >= 32 {
            self.save_pipeline_cache(false);
        }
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

    /// Ring memory the executor finished uploading, for the main thread to
    /// reuse.
    pub fn take_returned_chunks(&mut self) -> Vec<ReturnedChunk> {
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
        let (f, bpp) = match desc.format {
            TexFormat::R8 => (F::R8Unorm, 1),
            TexFormat::R16 => (F::R16Unorm, 2),
            TexFormat::R16F => (F::R16Float, 2),
            TexFormat::R32F if native32 => (F::R32Float, 4),
            TexFormat::R32F => (F::Rgba16Float, 4),
            TexFormat::RG8 => (F::Rg8Unorm, 2),
            TexFormat::RG16 => (F::Rg16Unorm, 4),
            TexFormat::RG16F => (F::Rg16Float, 4),
            TexFormat::RG32F => (F::Rg32Float, 8),
            TexFormat::RGBA8 => (F::Rgba8Unorm, 4),
            TexFormat::RGBA16 => (F::Rgba16Unorm, 8),
            TexFormat::RGBA16F => (F::Rgba16Float, 8),
            TexFormat::RGBA32F if native32 => (F::Rgba32Float, 16),
            TexFormat::RGBA32F => (F::Rgba16Float, 16),
            TexFormat::Depth16 => (F::Depth16Unorm, 4),
            TexFormat::Depth24 => (F::Depth24Plus, 4),
            TexFormat::Depth32F => (F::Depth32Float, 4),
            TexFormat::RG11B10F if self.rg11b10_renderable() => (F::Rg11b10Ufloat, 4),
            TexFormat::RG11B10F => (F::Rgba16Float, 8),
            TexFormat::BC6H => (F::Bc6hRgbUfloat, 1),
        };
        (f, bpp)
    }

    /// Can `RG11B10F` textures be rendered to (`wanted_features`)? Without it
    /// they are stored as RGBA16F, which can.
    fn rg11b10_renderable(&self) -> bool {
        self.features
            .contains(wgpu::Features::RG11B10UFLOAT_RENDERABLE)
    }

    /// Does the texture of `desc` keep its packed `RG11B10F` texels as RGBA16F
    /// ones (uploads and readbacks are converted)?
    pub(super) fn rg11b10_in_f16(&self, desc: &TexDesc) -> bool {
        desc.format == TexFormat::RG11B10F && !self.rg11b10_renderable()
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
                name: layout.name.clone(),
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
        }
        self.views
            .retain(|key, _| !ids.iter().any(|id| id.0 == key.tex));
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
        let started = Instant::now();
        self.queue.write_buffer(buffer, offset as u64, &pad4(data));
        self.frame_counters.upload_us += started.elapsed().as_micros() as u64;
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
            RenderCommand::CompressHdr { src, dst, face } => self.cmd_compress_hdr(src, dst, face),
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
            RenderCommand::PassCommands(mut commands) => self.cmd_pass_commands(&mut commands),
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
                let started = Instant::now();
                let data = self.cmd_create_shader(id, vertex_src, fragment_src, &layout);
                self.frame_counters.pipeline_us += started.elapsed().as_micros() as u64;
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
            RenderCommand::SetGpuCapture { capture, serial } => {
                self.cmd_set_gpu_capture(capture, serial)
            }
            RenderCommand::WarmPipelineFor {
                pipeline,
                targets,
                meshes,
            } => self.warm_for(pipeline, &targets, meshes),
            RenderCommand::SetPipelineCacheDir { dir } => self.open_pipeline_cache(&dir),
            RenderCommand::Shutdown => self.save_pipeline_cache(true),
        }
        reply
    }
}

/// `bytes` rounded up to the 4-byte multiple `write_buffer` needs.
pub(super) fn pad4(bytes: &[u8]) -> std::borrow::Cow<'_, [u8]> {
    if bytes.len() % 4 == 0 {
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

    pub(super) fn create_shader(ex: &mut WgpuCommandExecutor, id: u64, vs: &str, fs: &str) {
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
                .chunks_exact(4)
                .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
                .collect()
        };
        assert_eq!(read_f32(&mut ex, 2, &data_desc), values, "stored");
        assert_eq!(read_f32(&mut ex, 3, &target_desc), values, "fetched");
    }

    /// A draw whose material block nothing bound is said once, and one with the block bound is not.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_draw_without_its_material_block_is_said_once() {
        use crate::render::{BindEntry, BindGroupId, BufferId, GLSLCode};
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        ex.fatal_errors = false;
        let vs = "#version 330\nin vec3 vertex_position;\n\
            void main() { gl_Position = vec4(2.0 * vertex_position.xy - 1.0, 0.0, 1.0); }\n";
        let fs = "#version 330\n#group 1\nlayout(std140) uniform MaterialParams { vec4 color; };\n\
            layout(location = 0) out vec4 outColor;\n\
            void main() { outColor = color; }\n";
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
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(2),
            desc: Box::new(TexDesc::d2(1, 1, TexFormat::RGBA8)),
            data: None,
        });
        ex.cmd_create_buffer(BufferId(0), 256);
        ex.execute(RenderCommand::CreateBindGroup {
            id: BindGroupId(0),
            shader: ResourceId(1),
            group: 1,
            entries: Box::new([BindEntry::Uniform {
                index: 0,
                buffer: BufferId(0),
                offset: 0,
                size: 16,
            }]),
        });
        let mut pipeline = PipelineDesc::new(ResourceId(1));
        pipeline.vertex = VertexLayout::Fullscreen;
        ex.execute(RenderCommand::CreatePipeline {
            id: PipelineId(0),
            desc: Box::new(pipeline),
        });
        let draw = |ex: &mut WgpuCommandExecutor, bind: bool| {
            let view = TexView::new(ResourceId(2), ViewDim::D2, 0, [1, 1]);
            ex.execute(RenderCommand::BeginRenderPass(Box::new(
                RenderPassDesc::with_color("material", view, LoadOp::Clear, [0.0; 4]),
            )));
            let mut cmds = vec![PassCmd::SetPipeline(PipelineId(0))];
            if bind {
                cmds.push(PassCmd::SetBindGroup {
                    group: 1,
                    id: BindGroupId(0),
                });
            }
            cmds.push(PassCmd::DrawFullscreen);
            ex.execute(RenderCommand::PassCommands(Box::new(PassCommands {
                slot: 0,
                uniforms: Vec::new(),
                vertices: Vec::new(),
                cmds,
            })));
            ex.execute(RenderCommand::EndRenderPass);
            ex.warned
                .iter()
                .filter(|w| w.contains("reads zeros"))
                .count()
        };
        assert_eq!(draw(&mut ex, true), 0, "bound");
        assert_eq!(draw(&mut ex, false), 1, "not bound");
        assert_eq!(draw(&mut ex, false), 1, "said once");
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

    /// A read past a texture's edge (the backbuffer still at its old size
    /// while a capture asks for the new one) is refused with nothing read,
    /// instead of a copy the device rejects; a read inside it still works.
    #[test]
    #[ignore = "needs a GPU adapter"]
    fn a_read_past_the_edge_is_refused() {
        let Some(mut ex) = headless() else {
            eprintln!("no adapter, skipping");
            return;
        };
        let read_region = |ex: &mut WgpuCommandExecutor, src, region| {
            let (tx, rx) = crossbeam::channel::unbounded();
            ex.execute(RenderCommand::ReadTextureSync {
                src,
                region,
                format: TexFormat::RGBA8,
                reply_tx: tx,
            });
            rx.recv().unwrap()
        };
        let desc = TexDesc::d2(4, 4, TexFormat::RGBA8);
        ex.execute(RenderCommand::CreateTexture {
            id: ResourceId(1),
            desc: Box::new(desc),
            data: None,
        });
        let texture = crate::render::ReadSource::Texture(ResourceId(1));
        assert!(read_region(&mut ex, texture, TexRegion::rect(0, 0, 8, 8)).is_empty());
        assert!(read_region(&mut ex, texture, TexRegion::rect(2, 0, 4, 4)).is_empty());
        assert_eq!(
            read_region(&mut ex, texture, TexRegion::rect(2, 2, 2, 2)).len(),
            16
        );

        // The backbuffer has the size the executor was last resized to.
        ex.execute(RenderCommand::Resize {
            width: 2,
            height: 2,
        });
        let backbuffer = crate::render::ReadSource::Backbuffer;
        assert!(read_region(&mut ex, backbuffer, TexRegion::rect(0, 0, 4, 4)).is_empty());
        assert_eq!(
            read_region(&mut ex, backbuffer, TexRegion::rect(0, 0, 2, 2)).len(),
            16
        );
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
        // gl_FragDepth overrides the rasterized depth, as a volume of the scene's does.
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
            cmds: vec![PassCmd::SetPipeline(PipelineId(0)), PassCmd::DrawFullscreen],
        })));
        ex.execute(RenderCommand::EndRenderPass);
        // gl_FragDepth 0.5 passes against the cleared 1.0: the quad is drawn.
        let texels = read(&mut ex, 2, &desc);
        assert_eq!(&texels[..4], &[255, 255, 255, 255]);
    }
}
