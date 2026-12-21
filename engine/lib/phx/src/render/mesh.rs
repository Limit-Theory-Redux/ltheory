use std::cell::{Ref, RefMut};
use std::collections::VecDeque;
use std::io::BufReader;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};

use glam::{Vec2, Vec3, Vec4};
use rapier3d_f64::prelude as rp;
use tobj::LoadError;

use super::{
    Color, DataFormat, ImmDebugState, LoadOp, PassCmd, PipelineDesc, PipelineId, PixelFormat,
    ReadSource, ReadbackTicket, RenderPassDesc, Samplers, Tex2D, Tex3D, TexFormat, TexView,
    VertexLayout, bytes_to_vec, view_region,
};
use crate::error::Error;
use crate::math::{Box3, Matrix, Triangle, validate_vec2, validate_vec3};
use crate::physics::{MeshShapeKind, ShapeCache};
use crate::render::{Renderer, ResourceHandle, ResourceId, Shader, VertexFormat};
use crate::rf::Rf;
use crate::system::*;

/// Number of SDF samples taken per vertex in `fragment/compute/occlusion_sdf.glsl`.
const OCCLUSION_SDF_SAMPLES: u64 = 1024;
/// Upper bound on shader loop iterations in one GPU submit so large bakes do not
/// trigger driver TDR resets.
const BAKE_STEPS_PER_SUBMIT: u64 = 1 << 28;
/// Maximum number of scissored row bands kept in flight on the GPU at once.
const BAKE_BANDS_IN_FLIGHT: usize = 2;
/// Minimum shader loop iterations required for a bake to be timed for calibration.
const BAKE_CALIBRATION_STEPS: u64 = 1 << 25;
/// Lower bound on a plausible GPU throughput measurement (steps / second).
/// Measurements below this usually reflect shader compilation or OS preemption.
const BAKE_PLAUSIBLE_RATE: f64 = 1e8;
/// Maximum number of calibration measurements attempted if rates look implausible.
const BAKE_CALIBRATIONS: u32 = 3;

/// Estimated GPU throughput in shader loop iterations per second (`f64::to_bits`).
static BAKE_RATE: AtomicU64 = AtomicU64::new(0);
/// Number of calibration timing attempts completed so far.
static BAKE_CALIBRATION_TRIES: AtomicU32 = AtomicU32::new(0);

fn bake_rate() -> f64 {
    f64::from_bits(BAKE_RATE.load(Ordering::Relaxed))
}

/// Monotonically raise the estimated bake rate when `measured` is finite and
/// higher than `current`.
fn raised_rate(current: f64, measured: f64) -> f64 {
    if measured.is_finite() && measured > current {
        measured
    } else {
        current
    }
}

/// Record a measured bake rate (steps / second), retaining the highest finite
/// value observed across calibrations.
fn raise_bake_rate(measured: f64) {
    if !measured.is_finite() || measured <= 0.0 {
        return;
    }
    let mut cur = BAKE_RATE.load(Ordering::Relaxed);
    loop {
        let next = raised_rate(f64::from_bits(cur), measured).to_bits();
        if next == cur {
            break;
        }
        match BAKE_RATE.compare_exchange_weak(cur, next, Ordering::Relaxed, Ordering::Relaxed) {
            Ok(_) => break,
            Err(actual) => cur = actual,
        }
    }
}

/// Whether the bake-rate estimator still needs a calibration pass: true while
/// fewer than `BAKE_CALIBRATIONS` tries have run and the current rate is
/// uncalibrated, non-finite, or below `BAKE_PLAUSIBLE_RATE`.
fn needs_calibration(rate: f64, tries: u32) -> bool {
    tries < BAKE_CALIBRATIONS && (!rate.is_finite() || rate < BAKE_PLAUSIBLE_RATE)
}

/// Copy baked scalar occlusion values into `vertices[i].uv.x`, replacing
/// non-finite values (NaN / Inf) and any missing tail from a short readback
/// with `1.0` (unoccluded).
fn store_bake(vertices: &mut [Vertex], values: &[f32]) {
    for (i, v) in vertices.iter_mut().enumerate() {
        let val = values.get(i).copied().unwrap_or(1.0);
        v.uv.x = if val.is_finite() { val } else { 1.0 };
    }
}

/// Slices a fullscreen mesh compute-bake pass into scissor-bounded row bands
/// capped by `BAKE_STEPS_PER_SUBMIT`, tracking up to `BAKE_BANDS_IN_FLIGHT`
/// bands on the GPU via non-blocking `ReadbackTicket` sentinels.
struct BakeBands {
    pipeline: PipelineId,
    output: Tex2D,
    inputs: Vec<TexView>,
    params: Vec<u8>,
    block_size: u32,
    dim: i32,
    steps_per_row: u64,
    next_row: i32,
    rows_per_submit: i32,
    in_flight: VecDeque<ReadbackTicket>,
}

impl BakeBands {
    fn new(
        r: &mut Renderer,
        shader: &Shader,
        output: Tex2D,
        inputs: &[TexView],
        params: Vec<u8>,
        dim: i32,
        steps_per_row: u64,
    ) -> Self {
        let mut desc = PipelineDesc::for_shader(shader);
        desc.vertex = VertexLayout::Fullscreen;
        let pipeline = r.get_pipeline(&desc);

        let block_size = shader.block_size("Params");
        if block_size > 0 {
            assert!(
                params.len() <= block_size as usize,
                "mesh compute shader: {} bytes of params for a {block_size}-byte `Params` block",
                params.len()
            );
        }

        let rows_per_submit =
            (BAKE_STEPS_PER_SUBMIT / steps_per_row.max(1)).clamp(1, dim.max(1) as u64) as i32;

        Self {
            pipeline,
            output,
            inputs: inputs.to_vec(),
            params,
            block_size,
            dim,
            steps_per_row: steps_per_row.max(1),
            next_row: 0,
            rows_per_submit,
            in_flight: VecDeque::with_capacity(BAKE_BANDS_IN_FLIGHT),
        }
    }

    fn draw_band(&self, r: &mut Renderer, y: i32, rows: i32) {
        let saved_clip = std::mem::take(&mut r.data.clip_rect);

        let load = if y == 0 { LoadOp::Clear } else { LoadOp::Load };
        let pass_desc =
            RenderPassDesc::with_color("Mesh.compute", self.output.view(), load, [0.0; 4]);
        r.begin_pass_intern(&pass_desc);
        r.pass_set_scissor(Some([0, y, self.dim, rows]));
        r.pass_record("setPipeline", PassCmd::SetPipeline(self.pipeline));
        for (slot, view) in self.inputs.iter().enumerate() {
            r.data
                .encoder
                .set_input(slot, Some((*view, Samplers::Point.id())));
        }

        if self.block_size > 0 {
            let ptr = r.pass_alloc(self.block_size);
            #[allow(unsafe_code)]
            // SAFETY: `pass_alloc` returns `block_size` writable bytes of ring staging,
            // and `self.params.len() <= self.block_size as usize` was checked at construction.
            unsafe {
                std::ptr::copy_nonoverlapping(self.params.as_ptr(), ptr, self.params.len());
            }
        }
        r.pass_draw(PassCmd::DrawFullscreen);
        r.end_pass_intern();

        r.data.clip_rect = saved_clip;
    }

    /// Time a sufficiently large calibration band after a 1-row warm-up pass
    /// (excluding shader compilation) so future `step_timed` calls know how
    /// many rows fit inside a frame budget. Returns `true` if a calibration
    /// pass ran.
    fn calibrate(&mut self, r: &mut Renderer) -> bool {
        let remaining = self.dim - self.next_row;
        if remaining < 2 {
            return false;
        }
        let remaining_after_warmup = (remaining - 1) as u64;
        if remaining_after_warmup.saturating_mul(self.steps_per_row) < BAKE_CALIBRATION_STEPS {
            return false;
        }

        // 1-row warm-up pass to exclude first-use shader/pipeline compilation.
        self.draw_band(r, self.next_row, 1);
        self.next_row += 1;
        if !r.wait_for_gpu() {
            return true;
        }

        let cal_rows = BAKE_CALIBRATION_STEPS
            .div_ceil(self.steps_per_row)
            .clamp(1, (self.dim - self.next_row) as u64)
            .min(self.rows_per_submit as u64) as i32;

        let started = TimeStamp::now();
        self.draw_band(r, self.next_row, cal_rows);
        let ok = r.wait_for_gpu();
        self.next_row += cal_rows;

        if ok {
            let elapsed = started.get_elapsed();
            if elapsed > 0.0 {
                let steps = cal_rows as f64 * self.steps_per_row as f64;
                raise_bake_rate(steps / elapsed);
            }
            BAKE_CALIBRATION_TRIES.fetch_add(1, Ordering::Relaxed);
        }
        true
    }

    /// Submit at most one band sized to `budget` seconds of estimated GPU work
    /// without blocking on GPU completion. Returns `true` once every row has
    /// been submitted.
    fn step_timed(&mut self, r: &mut Renderer, budget: f64) -> bool {
        if self.next_row >= self.dim {
            return true;
        }

        while self.in_flight.front().is_some_and(|t| t.ready()) {
            self.in_flight.pop_front();
        }
        if self.in_flight.len() >= BAKE_BANDS_IN_FLIGHT {
            return false;
        }

        if needs_calibration(bake_rate(), BAKE_CALIBRATION_TRIES.load(Ordering::Relaxed))
            && self.calibrate(r)
        {
            return self.next_row >= self.dim;
        }

        let remaining = (self.dim - self.next_row) as u64;
        let rate = bake_rate();
        let target_rows = if rate > 0.0 {
            let budget_steps = (budget.max(0.0) * rate) as u64;
            let capped_steps = budget_steps.min(BAKE_STEPS_PER_SUBMIT);
            (capped_steps / self.steps_per_row).max(1)
        } else {
            self.rows_per_submit as u64
        };
        let rows = target_rows
            .min(self.rows_per_submit as u64)
            .min(remaining)
            .max(1) as i32;

        let y = self.next_row;
        self.draw_band(r, y, rows);

        // Enqueue a 1x1 sentinel readback so we can poll band completion without
        // blocking the main thread.
        let sentinel_region = view_region(&self.output.view(), 0, y, 1, 1);
        let ticket = r.read_texture_async(
            ReadSource::Texture(self.output.resource_id()),
            sentinel_region,
            TexFormat::R32F,
        );
        self.in_flight.push_back(ticket);
        self.next_row += rows;

        self.next_row >= self.dim
    }

    /// Submit any remaining bands synchronously (bounded by `rows_per_submit`
    /// per GPU flush to avoid TDR timeouts) and read back the full `R32F`
    /// output texture.
    fn finish(mut self, r: &mut Renderer) -> Vec<f32> {
        while self.next_row < self.dim {
            let rows = self.rows_per_submit.min(self.dim - self.next_row);
            self.draw_band(r, self.next_row, rows);
            self.next_row += rows;
            if self.next_row < self.dim {
                r.wait_for_gpu();
            }
        }
        self.output.get_data(r, PixelFormat::Red, DataFormat::Float)
    }

    fn progress(&self) -> f32 {
        if self.dim <= 0 {
            1.0
        } else {
            (self.next_row as f32 / self.dim as f32).clamp(0.0, 1.0)
        }
    }
}

enum BakeJobState {
    Banding {
        bands: BakeBands,
        _inputs_2d: Vec<Tex2D>,
        _input_3d: Option<Tex3D>,
    },
    Reading {
        bands: BakeBands,
        _inputs_2d: Vec<Tex2D>,
        _input_3d: Option<Tex3D>,
        ticket: ReadbackTicket,
    },
    Done,
}

/// A non-blocking GPU mesh occlusion/AO bake job stepped across frames within
/// a per-frame time budget (`Mesh:aoJob`, `Mesh:occlusionJob`).
pub struct MeshBakeJob {
    mesh: Mesh,
    state: BakeJobState,
}

impl MeshBakeJob {
    fn done(mesh: Mesh) -> Self {
        Self {
            mesh,
            state: BakeJobState::Done,
        }
    }

    fn new(mesh: Mesh, bands: BakeBands, inputs_2d: Vec<Tex2D>, input_3d: Option<Tex3D>) -> Self {
        Self {
            mesh,
            state: BakeJobState::Banding {
                bands,
                _inputs_2d: inputs_2d,
                _input_3d: input_3d,
            },
        }
    }

    fn store_values(&self, values: &[f32]) {
        self.mesh.apply_bake_values(values);
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl MeshBakeJob {
    /// Advance the bake by up to `budget` seconds of estimated GPU work
    /// without blocking on GPU completion. Returns `true` once the baked
    /// occlusion values have been written into the mesh.
    #[bind(meta = false)]
    pub fn step(&mut self, r: &mut Renderer, budget: f64) -> bool {
        let state = std::mem::replace(&mut self.state, BakeJobState::Done);
        match state {
            BakeJobState::Done => true,
            BakeJobState::Banding {
                mut bands,
                _inputs_2d,
                _input_3d,
            } => {
                if bands.step_timed(r, budget) {
                    let view = bands.output.view();
                    let region = view_region(&view, 0, 0, bands.dim, bands.dim);
                    let ticket = r.read_texture_async(
                        ReadSource::Texture(bands.output.resource_id()),
                        region,
                        TexFormat::R32F,
                    );
                    self.state = BakeJobState::Reading {
                        bands,
                        _inputs_2d,
                        _input_3d,
                        ticket,
                    };
                    // Check immediately in case a synchronous/null executor already completed it.
                    self.poll_reading(r)
                } else {
                    self.state = BakeJobState::Banding {
                        bands,
                        _inputs_2d,
                        _input_3d,
                    };
                    false
                }
            }
            BakeJobState::Reading {
                bands,
                _inputs_2d,
                _input_3d,
                ticket,
            } => {
                self.state = BakeJobState::Reading {
                    bands,
                    _inputs_2d,
                    _input_3d,
                    ticket,
                };
                self.poll_reading(r)
            }
        }
    }

    /// Complete any remaining bands synchronously and store the result.
    #[bind(meta = false)]
    pub fn finish(&mut self, r: &mut Renderer) {
        let state = std::mem::replace(&mut self.state, BakeJobState::Done);
        match state {
            BakeJobState::Done => {}
            BakeJobState::Banding {
                bands,
                _inputs_2d,
                _input_3d,
            } => {
                let values = bands.finish(r);
                self.store_values(&values);
            }
            BakeJobState::Reading {
                bands,
                _inputs_2d,
                _input_3d,
                mut ticket,
            } => {
                ticket.release();
                let values = bands.finish(r);
                self.store_values(&values);
            }
        }
    }

    /// Fraction of bake work completed, in `[0.0, 1.0]`.
    pub fn progress(&self) -> f32 {
        match &self.state {
            BakeJobState::Banding { bands, .. } => (bands.progress() * 0.99).clamp(0.0, 0.99),
            BakeJobState::Reading { .. } => 0.99,
            BakeJobState::Done => 1.0,
        }
    }
}

impl MeshBakeJob {
    fn poll_reading(&mut self, r: &mut Renderer) -> bool {
        let ready_and_failed = match &self.state {
            BakeJobState::Reading { ticket, .. } => {
                if !ticket.ready() {
                    return false;
                }
                ticket.failed()
            }
            BakeJobState::Done => return true,
            BakeJobState::Banding { .. } => return false,
        };

        if ready_and_failed {
            self.finish(r);
            return true;
        }

        let state = std::mem::replace(&mut self.state, BakeJobState::Done);
        if let BakeJobState::Reading {
            bands,
            _inputs_2d,
            _input_3d,
            ticket,
        } = state
        {
            let bytes = ticket.data();
            let count = (bands.dim as usize).saturating_mul(bands.dim as usize);
            let values: Vec<f32> = bytes_to_vec(bytes.as_slice(), count);
            self.store_values(&values);
        }
        true
    }
}

#[derive(Clone)]
pub struct Mesh {
    shared: Rf<MeshShared>,
}

struct MeshShared {
    /// Executor-owned GPU resource, created lazily on first `draw_bind` and
    /// recreated whenever `version` moves past `version_buffers` (mirrors
    /// the old lazy VAO/VBO/IBO cache-on-first-draw behavior). `new()` has no
    /// `Renderer` to mint a handle from, so this starts `None` and is only
    /// populated the first time `draw_bind` runs.
    handle: Option<ResourceHandle>,
    version: u64,
    version_buffers: u64,
    version_info: u64,
    info: Computed,
    index: Vec<i32>,
    vertex: Vec<Vertex>,
    collision_shapes: ShapeCache,
}

#[derive(Copy, Clone, Default)]
#[repr(C)]
pub struct Vertex {
    pub p: Vec3,
    pub n: Vec3,
    pub uv: Vec2,
}

pub struct Computed {
    pub bound: Box3,
    pub radius: f32,
}

impl MeshShared {
    fn update_info(&mut self) {
        if self.version_info == self.version {
            return;
        }

        self.info.bound.lower = Vec3::new(f32::MAX, f32::MAX, f32::MAX);
        self.info.bound.upper = Vec3::new(f32::MIN, f32::MIN, f32::MIN);
        for v in self.vertex.iter() {
            self.info.bound.add(v.p);
        }

        let center = self.info.bound.center();
        let mut r2 = 0.0f64;
        for v in self.vertex.iter() {
            let dx = (v.p.x - center.x) as f64;
            let dy = (v.p.y - center.y) as f64;
            let dz = (v.p.z - center.z) as f64;
            r2 = f64::max(r2, dx * dx + dy * dy + dz * dz);
        }
        self.info.radius = f64::sqrt(r2) as f32;
        self.version_info = self.version;
    }
}

impl Mesh {
    pub(crate) fn get_collision_shape(&self, kind: MeshShapeKind, scale: f32) -> rp::SharedShape {
        let mut shared = self.shared.as_mut();
        let shared = &mut *shared;
        shared
            .collision_shapes
            .get(shared.version, &shared.vertex, &shared.index, kind, scale)
    }

    pub(crate) fn request_convex_decomposition(&self) {
        let mut shared = self.shared.as_mut();
        let shared = &mut *shared;
        shared.collision_shapes.request_convex_decomposition(
            shared.version,
            &shared.vertex,
            &shared.index,
        );
    }

    pub(crate) fn convex_decomposition_ready(&self) -> bool {
        let mut shared = self.shared.as_mut();
        let shared = &mut *shared;
        shared
            .collision_shapes
            .convex_decomposition_ready(shared.version)
    }

    #[cfg(test)]
    pub(crate) fn scaled_collision_shape_count(&self) -> usize {
        self.shared.as_ref().collision_shapes.scaled_count()
    }

    pub fn get_vertex_data(&self) -> Ref<'_, [Vertex]> {
        Ref::map(self.shared.as_ref(), |shared| shared.vertex.as_slice())
    }

    pub fn get_vertex_data_mut(&mut self) -> RefMut<'_, [Vertex]> {
        RefMut::map(self.shared.as_mut(), |shared| shared.vertex.as_mut_slice())
    }

    pub fn get_index_data(&self) -> Ref<'_, [i32]> {
        Ref::map(self.shared.as_ref(), |shared| shared.index.as_slice())
    }

    pub fn get_index_data_mut(&mut self) -> RefMut<'_, [i32]> {
        RefMut::map(self.shared.as_mut(), |shared| shared.index.as_mut_slice())
    }

    pub fn get_resource_id(&mut self, r: &mut Renderer) -> ResourceId {
        self.ensure_resource(r)
    }

    fn add_plane(&mut self, origin: Vec3, du: Vec3, dv: Vec3, res_u: i32, res_v: i32) {
        let n = Vec3::cross(du, dv).normalize();
        for iu in 0..res_u {
            let u = iu as f32 / (res_u - 1) as f32;
            for iv in 0..res_v {
                let v = iv as f32 / (res_v - 1) as f32;
                let p = origin + du * u + dv * v;
                if iu != 0 && iv != 0 {
                    let vc = self.get_vertex_count();
                    self.add_quad(vc, vc - res_v, vc - res_v - 1, vc - 1);
                }
                self.add_vertex(p.x, p.y, p.z, n.x, n.y, n.z, u, v);
            }
        }
    }

    /// Lazily create (or recreate, if the mesh changed since it was last
    /// built) the executor-owned GPU resource, and return its id. Shared by
    /// `draw_bind` (which only cares that the resource exists) and
    /// `resource_id` (which also needs the id itself, e.g. for the batch API).
    // needless_pass_by_ref_mut is wrong here: create_resource and create_mesh take &mut
    #[allow(clippy::needless_pass_by_ref_mut)]
    fn ensure_resource(&mut self, r: &mut Renderer) -> ResourceId {
        let this = &mut *self.shared.as_mut();

        /* Release the cached GPU resource if the mesh has changed since we built
         * it. Dropping the handle enqueues the destroy; it lands at frame end
         * rather than right now, which is harmless - the replacement below gets
         * a fresh id, and command order is preserved either way. */
        if this.handle.is_some() && this.version != this.version_buffers {
            this.handle = None;
        }

        /* Create the cached GPU resource for fast drawing. */
        if this.handle.is_none() {
            let handle = r.create_resource();

            #[allow(unsafe_code)] // TODO: refactor
            let vertex_bytes = unsafe {
                std::slice::from_raw_parts(
                    this.vertex.as_ptr().cast::<u8>(),
                    std::mem::size_of_val(this.vertex.as_slice()),
                )
            }
            .to_vec();
            let indices: Vec<u32> = this.index.iter().map(|&i| i as u32).collect();

            r.create_mesh(handle.id(), vertex_bytes, indices, VertexFormat::default());

            this.handle = Some(handle);
            this.version_buffers = this.version;
        }

        this.handle.as_ref().expect("just ensured above").id()
    }
}

impl Mesh {
    /// The mesh's GPU resource (created or rebuilt if the mesh changed) and
    /// its index count, for `pass:drawMesh`.
    pub fn resource_and_index_count(&mut self, r: &mut Renderer) -> (ResourceId, u32) {
        let id = self.ensure_resource(r);
        (id, self.shared.as_ref().index.len() as u32)
    }

    fn apply_bake_values(&self, values: &[f32]) {
        let this = &mut *self.shared.as_mut();
        store_bake(&mut this.vertex, values);
        // Drop any cached GPU vertex buffer so the next draw uploads the new
        // `uv.x` values without bumping `version` (which would invalidate
        // cached collision shapes in `ShapeCache`).
        if this.handle.is_some() {
            this.handle = None;
        }
    }

    fn build_ao_bake(&self, r: &mut Renderer, radius: f32) -> Option<(BakeBands, Vec<Tex2D>)> {
        let this = self.shared.as_ref();
        if this.vertex.is_empty() || this.index.len() < 3 {
            return None;
        }

        let s_dim = f64::ceil(f64::sqrt((this.index.len() / 3) as f64)) as usize;
        let v_dim = f64::ceil(f64::sqrt(this.vertex.len() as f64)) as usize;
        let surfels = s_dim * s_dim;
        let vertices = v_dim * v_dim;
        let buf_size = usize::max(surfels, vertices);

        let mut point_buffer = vec![Vec4::ZERO; buf_size];
        let mut normal_buffer = vec![Vec4::ZERO; buf_size];

        for i in (0..this.index.len()).step_by(3) {
            let v1 = &this.vertex[this.index[i] as usize];
            let v2 = &this.vertex[this.index[i + 1] as usize];
            let v3 = &this.vertex[this.index[i + 2] as usize];
            let mut normal = Vec3::cross(v3.p - v1.p, v2.p - v1.p);
            let length = normal.length();
            let area = 0.5f32 * length / std::f32::consts::PI;
            if f64::abs(length as f64) > 1e-6f64 {
                normal /= length;
            } else {
                normal = Vec3::X;
            }
            let center = (v1.p + v2.p + v3.p) / 3.0f32;
            point_buffer[i / 3] = Vec4::new(center.x, center.y, center.z, area);
            normal_buffer[i / 3] = Vec4::new(normal.x, normal.y, normal.z, 0.0f32);
        }

        let mut tex_spoints = Tex2D::new(r, s_dim as i32, s_dim as i32, TexFormat::RGBA32F);
        let mut tex_snormals = Tex2D::new(r, s_dim as i32, s_dim as i32, TexFormat::RGBA32F);
        tex_spoints.set_data(r, &point_buffer, PixelFormat::RGBA, DataFormat::Float);
        tex_snormals.set_data(r, &normal_buffer, PixelFormat::RGBA, DataFormat::Float);

        point_buffer.clear();
        point_buffer.resize(buf_size, Vec4::ZERO);
        normal_buffer.clear();
        normal_buffer.resize(buf_size, Vec4::ZERO);
        for (i, v) in this.vertex.iter().enumerate() {
            point_buffer[i] = Vec4::new(v.p.x, v.p.y, v.p.z, 0.0);
            normal_buffer[i] = Vec4::new(v.n.x, v.n.y, v.n.z, 0.0);
        }

        let mut tex_vpoints = Tex2D::new(r, v_dim as i32, v_dim as i32, TexFormat::RGBA32F);
        let mut tex_vnormals = Tex2D::new(r, v_dim as i32, v_dim as i32, TexFormat::RGBA32F);
        tex_vpoints.set_data(r, &point_buffer, PixelFormat::RGBA, DataFormat::Float);
        tex_vnormals.set_data(r, &normal_buffer, PixelFormat::RGBA, DataFormat::Float);

        let tex_output = Tex2D::new(r, v_dim as i32, v_dim as i32, TexFormat::R32F);

        let shader = r.data.ao_shader.take().unwrap_or_else(|| {
            Shader::load(r, "vertex/fullscreen_ndc", "fragment/compute/occlusion")
        });

        // Params { int sDim; float radius; }
        let mut params = Vec::with_capacity(8);
        params.extend_from_slice(&(s_dim as i32).to_ne_bytes());
        params.extend_from_slice(&radius.to_ne_bytes());
        let steps_per_row = (v_dim as u64).saturating_mul(surfels as u64);
        let bands = BakeBands::new(
            r,
            &shader,
            tex_output,
            &[
                tex_spoints.view(),
                tex_snormals.view(),
                tex_vpoints.view(),
                tex_vnormals.view(),
            ],
            params,
            v_dim as i32,
            steps_per_row,
        );

        r.data.ao_shader = Some(shader);
        Some((
            bands,
            vec![tex_spoints, tex_snormals, tex_vpoints, tex_vnormals],
        ))
    }

    fn build_occlusion_bake(
        &self,
        r: &mut Renderer,
        sdf: &Tex3D,
        radius: f32,
    ) -> Option<(BakeBands, Vec<Tex2D>)> {
        let this = self.shared.as_ref();
        if this.vertex.is_empty() {
            return None;
        }

        let v_dim = f64::ceil(f64::sqrt(this.vertex.len() as f64)) as i32;
        let mut tex_points = Tex2D::new(r, v_dim, v_dim, TexFormat::RGBA32F);
        let tex_output = Tex2D::new(r, v_dim, v_dim, TexFormat::R32F);

        let mut point_buffer = vec![Vec3::ZERO; (v_dim * v_dim) as usize];
        for (i, point) in point_buffer.iter_mut().enumerate().take(this.vertex.len()) {
            *point = this.vertex[i].p;
        }

        tex_points.set_data(r, &point_buffer, PixelFormat::RGB, DataFormat::Float);

        let shader = r.data.occlusion_shader.take().unwrap_or_else(|| {
            Shader::load(r, "vertex/fullscreen_ndc", "fragment/compute/occlusion_sdf")
        });

        // Params { float radius; }
        let steps_per_row = (v_dim as u64).saturating_mul(OCCLUSION_SDF_SAMPLES);
        let bands = BakeBands::new(
            r,
            &shader,
            tex_output,
            &[tex_points.view(), sdf.view()],
            radius.to_ne_bytes().to_vec(),
            v_dim,
            steps_per_row,
        );

        r.data.occlusion_shader = Some(shader);
        Some((bands, vec![tex_points]))
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Mesh {
    #[bind(name = "Create")]
    pub fn new() -> Mesh {
        Mesh {
            shared: Rf::new(MeshShared {
                handle: None,
                version: 1,
                version_buffers: 0,
                version_info: 0,
                info: Computed {
                    bound: Box3::default(),
                    radius: 0.0,
                },
                vertex: Vec::new(),
                index: Vec::new(),
                collision_shapes: ShapeCache::new(),
            }),
        }
    }

    // This simply forwards calls from Lua to the Clone trait.
    #[bind(name = "Clone")]
    fn clone_impl(&self) -> Mesh {
        self.clone()
    }

    pub fn load(name: &str) -> Mesh {
        Self::from_bytes(&mut Resource::load_bytes(ResourceType::Mesh, name))
    }

    pub fn save(&self, path: &str) {
        let bytes = self.to_bytes();
        std::fs::write(path, bytes.as_slice())
            .unwrap_or_else(|e| panic!("Failed to save mesh to '{}': {}", path, e));
    }

    pub fn to_bytes(&self) -> Bytes {
        let this = self.shared.as_ref();

        let vertex_count = this.vertex.len();
        let index_count = this.index.len();

        let size = 2 * std::mem::size_of::<i32>()
            + (vertex_count * std::mem::size_of::<Vertex>())
            + (index_count * std::mem::size_of::<i32>());

        let mut bytes = Bytes::new_with_capacity(size);
        bytes.write_i32(vertex_count as i32);
        bytes.write_i32(index_count as i32);
        bytes.write(this.vertex.as_slice());
        bytes.write(this.index.as_slice());
        bytes
    }

    pub fn from_bytes(buf: &mut Bytes) -> Mesh {
        let mut mesh = Mesh::new();

        let vertex_count = buf.read_i32();
        let index_count = buf.read_i32();

        mesh.reserve_vertex_data(vertex_count);
        mesh.reserve_index_data(index_count);

        {
            let this = &mut *mesh.shared.as_mut();

            this.vertex.resize(vertex_count as usize, Vertex::default());
            this.index.resize(index_count as usize, 0);

            buf.read(this.vertex.as_mut_slice());
            buf.read(this.index.as_mut_slice());
        }

        mesh
    }

    pub fn from_obj(bytes: &str) -> Mesh {
        let (models, _) = tobj::load_obj_buf(
            &mut BufReader::new(bytes.as_bytes()),
            &tobj::GPU_LOAD_OPTIONS,
            |_| Err(LoadError::OpenFileFailed),
        )
        .expect("Failed to OBJ load file");

        let mut mesh = Mesh::new();

        // All models in the OBJ file are flattened into a single Mesh.
        let mut start_index = 0;
        for m in &models {
            let model_mesh = &m.mesh;

            // Load vertex data.
            let num_vertices = model_mesh.positions.len() / 3;
            for v in 0..num_vertices {
                let mut vertex: Vertex = Vertex {
                    p: Vec3::new(
                        model_mesh.positions[3 * v],
                        model_mesh.positions[3 * v + 1],
                        model_mesh.positions[3 * v + 2],
                    ),
                    n: Vec3::ZERO,
                    uv: Vec2::ZERO,
                };

                if !model_mesh.normals.is_empty() {
                    vertex.n.x = model_mesh.normals[3 * v];
                    vertex.n.y = model_mesh.normals[3 * v + 1];
                    vertex.n.z = model_mesh.normals[3 * v + 2];
                }

                if !model_mesh.texcoords.is_empty() {
                    vertex.uv.x = model_mesh.texcoords[2 * v];
                    vertex.uv.y = model_mesh.texcoords[2 * v + 1];
                }

                mesh.add_vertex_raw(&vertex);
            }

            // Load index data.
            for i in &model_mesh.indices {
                mesh.add_index(start_index + *i as i32);
            }
            start_index += num_vertices as i32;
        }

        mesh
    }

    #[bind(name = "Box")]
    pub fn new_box(res: i32) -> Mesh {
        let origin = [
            Vec3::new(-1.0f32, -1.0f32, 1.0f32),
            Vec3::new(-1.0f32, -1.0f32, -1.0f32),
            Vec3::new(1.0f32, -1.0f32, -1.0f32),
            Vec3::new(-1.0f32, -1.0f32, -1.0f32),
            Vec3::new(-1.0f32, 1.0f32, -1.0f32),
            Vec3::new(-1.0f32, -1.0f32, -1.0f32),
        ];
        let du = [
            Vec3::new(2.0f32, 0.0f32, 0.0f32),
            Vec3::new(0.0f32, 2.0f32, 0.0f32),
            Vec3::new(0.0f32, 2.0f32, 0.0f32),
            Vec3::new(0.0f32, 0.0f32, 2.0f32),
            Vec3::new(0.0f32, 0.0f32, 2.0f32),
            Vec3::new(2.0f32, 0.0f32, 0.0f32),
        ];
        let dv = [
            Vec3::new(0.0f32, 2.0f32, 0.0f32),
            Vec3::new(2.0f32, 0.0f32, 0.0f32),
            Vec3::new(0.0f32, 0.0f32, 2.0f32),
            Vec3::new(0.0f32, 2.0f32, 0.0f32),
            Vec3::new(2.0f32, 0.0f32, 0.0f32),
            Vec3::new(0.0f32, 0.0f32, 2.0f32),
        ];

        let mut this = Self::new();
        for i in 0..6 {
            this.add_plane(origin[i as usize], du[i as usize], dv[i as usize], res, res);
        }
        this
    }

    #[bind(name = "BoxSphere")]
    pub fn new_box_sphere(res: i32) -> Mesh {
        let mut this = Mesh::new_box(res);

        // Normalize all points.
        {
            let mut vertex_data = this.get_vertex_data_mut();
            for v in vertex_data.iter_mut() {
                v.p = v.p.normalize();
            }
        }

        this
    }

    #[bind(name = "Plane")]
    pub fn new_plane(origin: Vec3, du: Vec3, dv: Vec3, res_u: i32, res_v: i32) -> Mesh {
        let mut this = Mesh::new();
        this.add_plane(origin, du, dv, res_u, res_v);
        this
    }

    pub fn add_index(&mut self, new_index: i32) {
        self.shared.as_mut().index.push(new_index);
        self.shared.as_mut().version += 1;
    }

    pub fn add_mesh(&mut self, other: &Mesh) {
        let index_offset = self.shared.as_ref().vertex.len() as i32;
        for i in 0..other.shared.as_ref().vertex.len() {
            self.add_vertex_raw(&other.shared.as_ref().vertex[i]);
        }
        for i in 0..other.shared.as_ref().index.len() {
            self.add_index(other.shared.as_ref().index[i] + index_offset);
        }
    }

    pub fn add_quad(&mut self, i1: i32, i2: i32, i3: i32, i4: i32) {
        self.add_tri(i1, i2, i3);
        self.add_tri(i1, i3, i4);
    }

    pub fn add_tri(&mut self, i1: i32, i2: i32, i3: i32) {
        self.add_index(i1);
        self.add_index(i2);
        self.add_index(i3);
    }

    pub fn add_vertex(
        &mut self,
        px: f32,
        py: f32,
        pz: f32,
        nx: f32,
        ny: f32,
        nz: f32,
        u: f32,
        v: f32,
    ) {
        self.shared.as_mut().vertex.push(Vertex {
            p: Vec3::new(px, py, pz),
            n: Vec3::new(nx, ny, nz),
            uv: Vec2::new(u, v),
        });
        self.shared.as_mut().version += 1;
    }

    pub fn add_vertex_raw(&mut self, vertex: &Vertex) {
        self.shared.as_mut().vertex.push(*vertex);
        self.shared.as_mut().version += 1;
    }

    /// The mesh's GPU resource id (as a plain scalar: `ResourceId` itself is
    /// not an FFI type), lazily creating (or recreating, if the mesh changed)
    /// the executor-owned resource just like `draw_bind` does - without also
    /// drawing. For code that needs to reference the mesh instead of drawing
    /// it itself.
    #[bind(meta = false)]
    pub fn resource_id(&mut self, r: &mut Renderer) -> u64 {
        self.ensure_resource(r).0
    }

    #[bind(meta = false)]
    pub fn draw_normals(&self, r: &mut Renderer, scale: f32) {
        for v in &self.shared.as_ref().vertex {
            r.imm_debug_line3(
                ImmDebugState::default(),
                v.p,
                v.p + scale * v.n,
                &Color::WHITE,
                1.0,
            );
        }
    }

    // TODO: convert out to return
    #[bind(meta = false)]
    pub fn get_bound(&mut self, out: &mut Box3) {
        self.shared.as_mut().update_info();
        *out = self.shared.as_ref().info.bound;
    }

    #[bind(meta = false)]
    pub fn get_center(&mut self, out: &mut Vec3) {
        self.shared.as_mut().update_info();
        *out = self.shared.as_ref().info.bound.center();
    }

    pub fn get_index_count(&self) -> i32 {
        self.shared.as_ref().index.len() as i32
    }

    #[bind(name = "LockIndexData")]
    pub fn lock_index_data_mut(&mut self, f: impl FnOnce(&mut [i32])) {
        f(self.shared.as_mut().index.as_mut_slice());
    }

    pub fn get_radius(&mut self) -> f32 {
        self.shared.as_mut().update_info();
        self.shared.as_ref().info.radius
    }

    pub fn get_version(&self) -> u64 {
        self.shared.as_ref().version
    }

    pub fn inc_version(&mut self) {
        self.shared.as_mut().version += 1;
    }

    // TODO: Make `Error` an enum.
    pub fn validate(&self) -> u32 {
        let this = self.shared.as_ref();

        let index_len = this.index.len();
        if !index_len.is_multiple_of(3) {
            // return Error_Index | Error_BadCount;
            return (0x100000 | 0x80) as Error;
        }

        for i in (0..index_len).step_by(3) {
            let i0 = this.index[i] as usize;
            let i1 = this.index[i + 1] as usize;
            let i2 = this.index[i + 2] as usize;
            let triangle = Triangle {
                vertices: [this.vertex[i0].p, this.vertex[i1].p, this.vertex[i2].p],
            };
            let e = triangle.validate();
            if e != 0 {
                return 0x400000 | e;
            }
        }

        for v in this.vertex.iter() {
            let e = validate_vec3(v.p);
            if e != 0 {
                return 0x400000 | e;
            }
            let e = validate_vec3(v.n);
            if e != 0 {
                return 0x800000 | e;
            }
            let e = validate_vec2(v.uv);
            if e != 0 {
                return 0x1000000 | e;
            }
        }

        0 as Error
    }

    pub fn get_vertex(&mut self, index: i32) -> &mut Vertex {
        // A negative index would wrap to a huge one: say what was asked for
        let count = self.shared.as_ref().vertex.len();
        assert!(
            index >= 0 && (index as usize) < count,
            "Mesh:getVertex: index {index} is out of range (the mesh has {count} vertices)"
        );
        let ptr = &raw mut self.shared.as_mut().vertex[index as usize];
        #[allow(unsafe_code)] // TODO: remove
        unsafe {
            &mut *ptr
        }
    }

    pub fn get_vertex_count(&self) -> i32 {
        self.shared.as_ref().vertex.len() as i32
    }

    #[bind(name = "LockVertexData")]
    pub fn lock_vertex_data_mut(&mut self, f: impl FnOnce(&mut [Vertex])) {
        f(self.shared.as_mut().vertex.as_mut_slice());
    }

    pub fn reserve_index_data(&mut self, capacity: i32) {
        self.shared.as_mut().index.reserve(capacity as usize);
    }

    pub fn reserve_vertex_data(&mut self, capacity: i32) {
        self.shared.as_mut().vertex.reserve(capacity as usize)
    }

    pub fn center(&mut self) -> &mut Mesh {
        let mut c = Vec3::ZERO;
        self.get_center(&mut c);
        self.translate(-c.x, -c.y, -c.z);
        self
    }

    pub fn invert(&mut self) -> &mut Mesh {
        {
            let this = &mut *self.shared.as_mut();
            for i in (0..this.index.len()).step_by(3) {
                this.index.swap(i + 1, i + 2);
            }
            this.version += 1;
        }

        self
    }

    pub fn rotate_x(&mut self, rads: f32) -> &mut Mesh {
        let matrix = Matrix::rotation_x(rads);
        self.transform(&matrix);
        self
    }

    pub fn rotate_y(&mut self, rads: f32) -> &mut Mesh {
        let matrix = Matrix::rotation_y(rads);
        self.transform(&matrix);
        self
    }

    pub fn rotate_z(&mut self, rads: f32) -> &mut Mesh {
        let matrix = Matrix::rotation_z(rads);
        self.transform(&matrix);
        self
    }

    #[bind(name = "RotateYPR")]
    pub fn rotate_ypr(&mut self, yaw: f32, pitch: f32, roll: f32) -> &mut Mesh {
        let matrix = Matrix::yaw_pitch_roll(yaw, pitch, roll);
        self.transform(&matrix);
        self
    }

    pub fn scale(&mut self, x: f32, y: f32, z: f32) -> &mut Mesh {
        {
            let mut this = self.shared.as_mut();

            for v in &mut this.vertex {
                v.p.x *= x;
                v.p.y *= y;
                v.p.z *= z;
            }
            this.version += 1;
        }

        self
    }

    pub fn scale_uniform(&mut self, s: f32) -> &mut Mesh {
        self.scale(s, s, s)
    }

    pub fn translate(&mut self, x: f32, y: f32, z: f32) -> &mut Mesh {
        {
            let mut this = self.shared.as_mut();

            for v in &mut this.vertex {
                v.p.x += x;
                v.p.y += y;
                v.p.z += z;
            }
            this.version += 1;
        }

        self
    }

    pub fn transform(&mut self, matrix: &Matrix) {
        let mut this = self.shared.as_mut();

        for v in &mut this.vertex {
            v.p = matrix.transform_point3(v.p);
        }
        this.version += 1;
    }

    pub fn compute_normals(&mut self) {
        let this = &mut *self.shared.as_mut();

        for v in &mut this.vertex {
            v.n = Vec3::ZERO;
        }

        for i in (0..this.index.len()).step_by(3) {
            let v1 = this.vertex[this.index[i] as usize].p;
            let v2 = this.vertex[this.index[i + 1] as usize].p;
            let v3 = this.vertex[this.index[i + 2] as usize].p;
            let e1 = v2 - v1;
            let e2 = v3 - v2;
            let en = Vec3::cross(e1, e2);

            this.vertex[this.index[i] as usize].n += en;
            this.vertex[this.index[i + 1] as usize].n += en;
            this.vertex[this.index[i + 2] as usize].n += en;
        }

        for v in &mut this.vertex {
            v.n = v.n.normalize();
        }

        this.version += 1;
    }

    pub fn split_normals(&mut self, min_dot: f32) {
        let this = &mut *self.shared.as_mut();

        for v in &mut this.vertex {
            v.n = Vec3::ZERO;
        }

        for i in (0..this.index.len()).step_by(3) {
            let index_range: &mut [i32] = &mut this.index[i..=i + 2];
            let face = Vec3::cross(
                this.vertex[index_range[1] as usize].p - this.vertex[index_range[0] as usize].p,
                this.vertex[index_range[2] as usize].p - this.vertex[index_range[0] as usize].p,
            );

            for index in index_range {
                let cn = &mut this.vertex[*index as usize].n;
                if cn.length_squared() > 0.0 {
                    let c_dot = Vec3::dot(face.normalize(), cn.normalize());
                    if c_dot < min_dot {
                        let mut nv = this.vertex[*index as usize];
                        nv.n = face;
                        this.vertex.push(nv);
                        *index = this.vertex.len() as i32 - 1;
                    } else {
                        *cn += face;
                    }
                } else {
                    *cn += face;
                }
            }
        }

        for v in &mut this.vertex {
            v.n = v.n.normalize();
        }

        this.version += 1;
    }

    #[bind(name = "ComputeAO", meta = false)]
    pub fn compute_ao(&mut self, r: &mut Renderer, radius: f32) {
        let Some((bands, _inputs)) = self.build_ao_bake(r, radius) else {
            self.apply_bake_values(&[]);
            return;
        };
        let values = bands.finish(r);
        self.apply_bake_values(&values);
    }

    #[bind(name = "AOJob", meta = false)]
    pub fn ao_job(&mut self, r: &mut Renderer, radius: f32) -> MeshBakeJob {
        let Some((bands, inputs)) = self.build_ao_bake(r, radius) else {
            self.apply_bake_values(&[]);
            return MeshBakeJob::done(self.clone());
        };
        MeshBakeJob::new(self.clone(), bands, inputs, None)
    }

    #[bind(meta = false)]
    pub fn compute_occlusion(&mut self, r: &mut Renderer, sdf: &mut Tex3D, radius: f32) {
        let Some((bands, _inputs)) = self.build_occlusion_bake(r, sdf, radius) else {
            self.apply_bake_values(&[]);
            return;
        };
        let values = bands.finish(r);
        self.apply_bake_values(&values);
    }

    #[bind(name = "OcclusionJob", meta = false)]
    pub fn occlusion_job(&mut self, r: &mut Renderer, sdf: &mut Tex3D, radius: f32) -> MeshBakeJob {
        let Some((bands, inputs)) = self.build_occlusion_bake(r, sdf, radius) else {
            self.apply_bake_values(&[]);
            return MeshBakeJob::done(self.clone());
        };
        MeshBakeJob::new(self.clone(), bands, inputs, Some(sdf.clone()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_vertices(count: usize) -> Vec<Vertex> {
        (0..count)
            .map(|i| Vertex {
                p: Vec3::new(i as f32, 0.0, 0.0),
                n: Vec3::Y,
                uv: Vec2::new(-1.0, 0.25),
            })
            .collect()
    }

    #[test]
    fn store_bake_sanitizes_nan_inf_and_short_reads() {
        let mut verts = test_vertices(6);
        let values = [0.25, f32::NAN, f32::INFINITY, f32::NEG_INFINITY];
        store_bake(&mut verts, &values);

        assert_eq!(verts[0].uv.x, 0.25);
        assert_eq!(verts[1].uv.x, 1.0);
        assert_eq!(verts[2].uv.x, 1.0);
        assert_eq!(verts[3].uv.x, 1.0);
        // Short read tail defaults to 1.0 while leaving uv.y untouched.
        assert_eq!(verts[4].uv.x, 1.0);
        assert_eq!(verts[5].uv.x, 1.0);
        for v in &verts {
            assert_eq!(v.uv.y, 0.25);
        }
    }

    #[test]
    fn store_bake_ignores_excess_values_and_handles_empty() {
        let mut verts = test_vertices(2);
        store_bake(&mut verts, &[0.4, 0.8, 0.1, 0.2]);
        assert_eq!(verts[0].uv.x, 0.4);
        assert_eq!(verts[1].uv.x, 0.8);

        store_bake(&mut verts, &[]);
        assert_eq!(verts[0].uv.x, 1.0);
        assert_eq!(verts[1].uv.x, 1.0);
    }

    #[test]
    fn raised_rate_is_monotonic_and_rejects_non_finite() {
        assert_eq!(raised_rate(0.0, 2e8), 2e8);
        assert_eq!(raised_rate(2e8, 5e8), 5e8);
        // Never lowers an existing rate.
        assert_eq!(raised_rate(5e8, 1e8), 5e8);
        assert_eq!(raised_rate(5e8, 0.0), 5e8);
        assert_eq!(raised_rate(5e8, -1e9), 5e8);
        // Rejects NaN and +/-Inf.
        assert_eq!(raised_rate(5e8, f64::NAN), 5e8);
        assert_eq!(raised_rate(5e8, f64::INFINITY), 5e8);
        assert_eq!(raised_rate(5e8, f64::NEG_INFINITY), 5e8);
        assert_eq!(raised_rate(0.0, f64::NAN), 0.0);
    }

    #[test]
    fn needs_calibration_handles_implausible_rates_and_retry_limit() {
        // Uncalibrated
        assert!(needs_calibration(0.0, 0));
        // Implausible rate (< 1e8) retries up to BAKE_CALIBRATIONS (3) times
        assert!(needs_calibration(BAKE_PLAUSIBLE_RATE * 0.5, 0));
        assert!(needs_calibration(BAKE_PLAUSIBLE_RATE * 0.5, 1));
        assert!(needs_calibration(BAKE_PLAUSIBLE_RATE * 0.5, 2));
        assert!(!needs_calibration(
            BAKE_PLAUSIBLE_RATE * 0.5,
            BAKE_CALIBRATIONS
        ));
        // Plausible rate stops calibration immediately
        assert!(!needs_calibration(BAKE_PLAUSIBLE_RATE, 0));
        assert!(!needs_calibration(BAKE_PLAUSIBLE_RATE * 10.0, 1));
        // Non-finite rate needs calibration until retries are exhausted
        assert!(needs_calibration(f64::NAN, 0));
        assert!(!needs_calibration(f64::NAN, BAKE_CALIBRATIONS));
    }

    #[test]
    fn empty_mesh_bake_jobs_complete_immediately() {
        let mut r = Renderer::without_gpu();
        let mut mesh = Mesh::new();
        let mut job = mesh.ao_job(&mut r, 1.0);
        assert_eq!(job.progress(), 1.0);
        assert!(job.step(&mut r, 0.004));

        let mut sdf = Tex3D::new(&mut r, 4, 4, 4, TexFormat::R32F);
        let mut occ_job = mesh.occlusion_job(&mut r, &mut sdf, 0.1);
        assert_eq!(occ_job.progress(), 1.0);
        assert!(occ_job.step(&mut r, 0.004));
    }

    #[test]
    fn bake_bands_preserve_clip_rect_and_respect_in_flight_limit() {
        use glam::IVec2;

        use crate::render::{ClipRect, ReadbackSlot, ScissorUpdate, TexRegion};

        let mut r = Renderer::without_gpu();
        let vp = IVec2::new(800, 600);
        ClipRect::push(&mut r, 10.0, 20.0, 100.0, 200.0);
        let before = r.data.clip_rect.desired(vp);
        assert_eq!(
            before,
            ScissorUpdate::Set {
                x: 10,
                y: 380,
                width: 100,
                height: 200,
            }
        );

        let output = Tex2D::new(&mut r, 4, 4, TexFormat::R32F);
        let mut bands = BakeBands {
            pipeline: crate::render::PipelineId(1),
            output,
            inputs: Vec::new(),
            params: Vec::new(),
            block_size: 0,
            dim: 4,
            // Small enough to skip calibration so we test direct band submission.
            steps_per_row: 1024,
            next_row: 0,
            rows_per_submit: 1,
            in_flight: VecDeque::with_capacity(BAKE_BANDS_IN_FLIGHT),
        };

        // Pre-fill in-flight queue with BAKE_BANDS_IN_FLIGHT pending tickets;
        // step_timed must not submit another band or block.
        let slot1 = ReadbackSlot::new();
        let slot2 = ReadbackSlot::new();
        let region = TexRegion::rect(0, 0, 1, 1);
        bands
            .in_flight
            .push_back(ReadbackTicket::new(slot1.clone(), &region));
        bands
            .in_flight
            .push_back(ReadbackTicket::new(slot2.clone(), &region));
        assert!(!bands.step_timed(&mut r, 0.004));
        assert_eq!(bands.next_row, 0);

        // Complete one sentinel ticket; now step_timed submits 1 row band and
        // preserves r.data.clip_rect.
        slot1.complete(vec![0, 0, 0, 0]);
        assert!(!bands.step_timed(&mut r, 0.004));
        assert_eq!(bands.next_row, 1);
        assert_eq!(r.data.clip_rect.desired(vp), before);

        // Finish remaining bands synchronously; clip_rect remains untouched.
        let _ = bands.finish(&mut r);
        assert_eq!(r.data.clip_rect.desired(vp), before);
    }

    #[test]
    fn failed_readback_ticket_falls_back_to_finish() {
        use crate::render::{ReadbackSlot, TexRegion};

        let mut r = Renderer::without_gpu();
        let mut mesh = Mesh::new();
        mesh.add_vertex(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_vertex(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_vertex(0.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_tri(0, 1, 2);
        assert_eq!(mesh.get_vertex_count(), 3);

        let output = Tex2D::new(&mut r, 8, 8, TexFormat::R32F);
        let bands = BakeBands {
            pipeline: crate::render::PipelineId(1),
            output,
            inputs: Vec::new(),
            params: Vec::new(),
            block_size: 0,
            dim: 8,
            steps_per_row: 1,
            next_row: 8,
            rows_per_submit: 8,
            in_flight: VecDeque::new(),
        };
        let failed_slot = ReadbackSlot::new();
        failed_slot.fail();
        let ticket = ReadbackTicket::new(failed_slot, &TexRegion::rect(0, 0, 8, 8));

        let mut job = MeshBakeJob {
            mesh: mesh.clone(),
            state: BakeJobState::Reading {
                bands,
                _inputs_2d: Vec::new(),
                _input_3d: None,
                ticket,
            },
        };
        assert_eq!(job.progress(), 0.99);
        assert!(job.step(&mut r, 0.004));
        assert_eq!(job.progress(), 1.0);
        // Without a GPU, fallback finish() reads zeros -> finite 0.0 values stored cleanly.
        for v in mesh.get_vertex_data().iter() {
            assert!(v.uv.x.is_finite());
        }
    }
}
