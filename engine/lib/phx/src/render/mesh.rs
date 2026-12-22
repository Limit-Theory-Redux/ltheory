use std::cell::{Ref, RefMut};
use std::io::BufReader;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, TryRecvError};

use glam::{Vec2, Vec3, Vec4};
use rapier3d_f64::prelude::SharedShape;
use tobj::LoadError;

use super::{
    Color, DataFormat, ImmDebugState, LoadOp, PassCmd, PipelineDesc, PipelineId, PixelFormat,
    ReadSource, ReadbackTicket, RenderPassDesc, Samplers, Tex2D, Tex3D, TexFormat, TexView,
    VertexLayout, view_region,
};
use crate::error::Error;
use crate::math::{Box3, Matrix, Triangle, validate_vec2, validate_vec3};
use crate::physics::{MeshShapeKind, ShapeCache, decomposition_of};
use crate::render::{Renderer, ResourceHandle, ResourceId, Shader, VertexFormat};
use crate::rf::Rf;
use crate::system::*;

/// Samples per texel of `fragment/compute/occlusion_sdf` (its `kSamples`).
const OCCLUSION_SDF_SAMPLES: u64 = 1024;

/// Shader steps (output texels times the work of each) one GPU submission of a
/// mesh bake may hold, so other work gets its turn between them.
const BAKE_STEPS_PER_SUBMIT: u64 = 1 << 25;

/// About the most shader steps one texel of the occlusion bake may take. The GPU
/// can't stop inside a texel to let other work in: one that runs too long counts
/// as a hang, however few texels are drawn with it. The GPU is then restarted,
/// the texels in hand keep whatever the memory held before, and after a few of
/// them macOS ignores all else the game draws, without an error. A vertex that
/// costs more is summed over several texels (`parts_of`).
const BAKE_STEPS_PER_TEXEL: usize = 2048;

/// The largest side of a bake's output.
const BAKE_OUTPUT_SIDE: usize = 8192;

/// The triangles in a cluster of a mesh's occluders (`occluders`), and how many
/// times its reach a cluster must be away to count as one (`kMembers` and
/// `kNear` in `fragment/compute/occlusion`).
const CLUSTER_MEMBERS: usize = 32;
const CLUSTER_NEAR: f32 = 3.0;

/// The vertices the occlusion bake's cost is measured at (`cost_of`).
const COST_SAMPLES: usize = 256;

/// A triangle as the ambient occlusion bake sees it: a disc of its area (over
/// pi) at its middle.
#[derive(Clone, Copy)]
struct Surfel {
    p: Vec3,
    area: f32,
    n: Vec3,
}

impl Surfel {
    const NONE: Surfel = Surfel {
        p: Vec3::ZERO,
        area: 0.0,
        n: Vec3::X,
    };
}

/// A run of `CLUSTER_MEMBERS` surfels: their middle, average area and mean
/// normal, and how far they reach from the middle.
#[derive(Clone, Copy)]
struct Cluster {
    p: Vec3,
    area: f32,
    n: Vec3,
    reach: f32,
}

/// Orders `surfels` so each run of `CLUSTER_MEMBERS` lies close together, by
/// halving them across their longest side.
fn gather(surfels: &mut [Surfel]) {
    if surfels.len() <= CLUSTER_MEMBERS {
        return;
    }
    let (lo, hi) = surfels.iter().fold((Vec3::MAX, Vec3::MIN), |(lo, hi), s| {
        (lo.min(s.p), hi.max(s.p))
    });
    let size = hi - lo;
    let axis = if size.x >= size.y && size.x >= size.z {
        0
    } else if size.y >= size.z {
        1
    } else {
        2
    };
    // Half of them, in whole clusters.
    let half = surfels.len().div_ceil(CLUSTER_MEMBERS).div_ceil(2) * CLUSTER_MEMBERS;
    let half = half.min(surfels.len() - 1);
    surfels.select_nth_unstable_by(half, |a, b| a.p[axis].total_cmp(&b.p[axis]));
    let (left, right) = surfels.split_at_mut(half);
    gather(left);
    gather(right);
}

/// A mesh's triangles in clusters that lie close together and face alike (so
/// the two sides of a wall don't cancel out), each filled up to
/// `CLUSTER_MEMBERS` with surfels of no area.
fn occluders(surfels: Vec<Surfel>) -> (Vec<Cluster>, Vec<Surfel>) {
    let mut facing: [Vec<Surfel>; 6] = Default::default();
    for s in surfels.into_iter().filter(|s| s.area > 0.0) {
        let a = s.n.abs();
        let axis = if a.x >= a.y && a.x >= a.z {
            0
        } else if a.y >= a.z {
            1
        } else {
            2
        };
        facing[axis * 2 + usize::from(s.n[axis] < 0.0)].push(s);
    }
    let mut members = Vec::new();
    for side in &mut facing {
        gather(side);
        members.append(side);
        members.resize(
            members.len().next_multiple_of(CLUSTER_MEMBERS),
            Surfel::NONE,
        );
    }
    let clusters = members
        .chunks_exact(CLUSTER_MEMBERS)
        .map(|run| {
            let area: f32 = run.iter().map(|s| s.area).sum();
            let p = run.iter().map(|s| s.p * s.area).sum::<Vec3>() / area;
            let n = run.iter().map(|s| s.n * s.area).sum::<Vec3>() / area;
            let reach = run
                .iter()
                .filter(|s| s.area > 0.0)
                .map(|s| s.p.distance(p) + s.area.sqrt())
                .fold(0.0, f32::max);
            Cluster {
                p,
                area: area / CLUSTER_MEMBERS as f32,
                n,
                reach,
            }
        })
        .collect();
    (clusters, members)
}

/// The shader steps a vertex of the occlusion bake costs: on average, and the
/// most, over `COST_SAMPLES` of `vertices`. One for each cluster, and one more for
/// each member of those near it.
fn cost_of(vertices: &[Vertex], clusters: &[Cluster]) -> (usize, usize) {
    let (mut sum, mut most, mut count) = (0, 0, 0);
    for v in vertices
        .iter()
        .step_by((vertices.len() / COST_SAMPLES).max(1))
    {
        let near = clusters
            .iter()
            .filter(|c| c.p.distance_squared(v.p) <= (CLUSTER_NEAR * c.reach).powi(2))
            .count();
        let steps = clusters.len() + near * CLUSTER_MEMBERS;
        sum += steps;
        most = most.max(steps);
        count += 1;
    }
    (sum / count.max(1), most)
}

/// Over how many texels a vertex that costs up to `most` steps is summed, so
/// that none takes more than about `BAKE_STEPS_PER_TEXEL`, in an output `side`
/// texels wide with a square of them for each part.
fn parts_of(most: usize, side: usize) -> usize {
    most.div_ceil(BAKE_STEPS_PER_TEXEL)
        .clamp(1, (BAKE_OUTPUT_SIDE / side).max(1))
}

/// The occlusion baked at each vertex from the `parts` squares of `side` by
/// `side` texels in `result`, each holding its share of the vertex's sum `t` as
/// 1 / (1 + t) (`fragment/compute/occlusion`). Not a number where a share is none:
/// 0 or a stray value, which a texel that was never drawn holds.
fn summed(result: &[f32], side: usize, parts: usize) -> Vec<f32> {
    let texels = side * side;
    (0..texels)
        .map(|i| {
            let total: f32 = (0..parts)
                .map(|part| match result.get(part * texels + i) {
                    Some(&share) if share > 0.0 && share <= 1.0 => 1.0 / share - 1.0,
                    _ => f32::NAN,
                })
                .sum();
            (-2.0 * total.sqrt()).exp()
        })
        .collect()
}

/// The side of the smallest square texture of `count` texels.
fn square_side(count: usize) -> usize {
    ((count as f64).sqrt().ceil() as usize).max(1)
}

/// A square RGBA32F texture of `values`, and its side.
fn data_texture(r: &mut Renderer, mut values: Vec<Vec4>) -> (Tex2D, usize) {
    let dim = square_side(values.len());
    values.resize(dim * dim, Vec4::ZERO);
    let mut tex = Tex2D::new(r, dim as i32, dim as i32, TexFormat::RGBA32F);
    tex.set_data(r, &values, PixelFormat::RGBA, DataFormat::Float);
    (tex, dim)
}

/// The steps of the band a bake measures the GPU's rate with (`measure_rate`):
/// enough that the fixed cost of handing a band over and waiting for it (a
/// fraction of a millisecond) is small beside the GPU's work on it, and few
/// enough that a slow GPU doesn't stall a frame long on it. A bake with fewer
/// steps left doesn't measure.
const BAKE_CALIBRATION_STEPS: u64 = 1 << 25;

/// A bake rate below this many shader steps a second is no GPU's: the band
/// that measured it waited on something else. `bake_rate` measures again, up to
/// `BAKE_CALIBRATIONS` times in a run.
const BAKE_PLAUSIBLE_RATE: f64 = 1e8;

/// The most timed calibration bands a run draws (`bake_rate`).
const BAKE_CALIBRATIONS: u32 = 3;

/// Timed calibration bands drawn so far in this run.
static BAKE_CALIBRATED: AtomicU32 = AtomicU32::new(0);

/// The share of a timed step's time one band is sized to take on the GPU, at
/// its measured rate (`bake_rate`).
const BAKE_BAND_SHARE: f64 = 0.5;

/// The bands of a timed bake the GPU may have in hand at once: more wait for
/// one of them to finish.
const BAKE_BANDS_IN_FLIGHT: usize = 2;

/// Shader steps a second the GPU draws a bake at (`f64` bits; 0 until a bake
/// measured it): measured by the first bake big enough to time
/// (`measure_rate`), then raised by every band of a blocking bake (`finish`)
/// that measures a higher one (`raise_bake_rate`). A band's time is read on
/// the CPU and holds waits besides the GPU's work, so a sample is never above
/// the GPU's true rate, and the largest one seen is the best estimate.
static BAKE_RATE: AtomicU64 = AtomicU64::new(0);

/// Raises `BAKE_RATE` to `sample` steps a second when it is higher, and returns
/// the rate kept.
fn raise_bake_rate(sample: f64) -> f64 {
    let mut current = BAKE_RATE.load(Ordering::Relaxed);
    loop {
        let rate = f64::from_bits(current);
        let raised = raised_rate(rate, sample);
        if raised == rate {
            return rate;
        }
        match BAKE_RATE.compare_exchange_weak(
            current,
            raised.to_bits(),
            Ordering::Relaxed,
            Ordering::Relaxed,
        ) {
            Ok(_) => return raised,
            Err(seen) => current = seen,
        }
    }
}

/// `BAKE_RATE`, once a bake has measured it.
fn known_bake_rate() -> Option<f64> {
    let rate = f64::from_bits(BAKE_RATE.load(Ordering::Relaxed));
    (rate > 0.0).then_some(rate)
}

/// The rate kept when `sample` steps a second is measured over `rate`: the
/// higher of the two (a sample that is not a positive number leaves `rate`).
fn raised_rate(rate: f64, sample: f64) -> f64 {
    if sample.is_finite() && sample > rate {
        sample
    } else {
        rate
    }
}

/// A bake measures the GPU's rate first: no rate is known yet, or the one known
/// is below `BAKE_PLAUSIBLE_RATE` and fewer than `BAKE_CALIBRATIONS` bands were
/// timed.
fn needs_calibration(rate: Option<f64>, calibrated: u32) -> bool {
    rate.is_none_or(|rate| rate < BAKE_PLAUSIBLE_RATE) && calibrated < BAKE_CALIBRATIONS
}

/// The compute-style mesh baking shaders, as fullscreen passes: `inputs` are
/// sampled with nearest filtering (they hold data, not images), `params` fill
/// the shader's `Params` block, the result is written to `output`. Each texel
/// costs about `steps_per_texel` shader steps, and the output is drawn in bands
/// of rows that each go to the GPU, and finish, on their own (see
/// `BAKE_STEPS_PER_SUBMIT`). The `ClipRect` stack of whatever UI is being drawn
/// does not apply.
fn compute_pass(
    r: &mut Renderer,
    shader: &Shader,
    output: &Tex2D,
    inputs: &[TexView],
    params: &[u8],
    steps_per_texel: u64,
) {
    let mut bands = BakeBands::new(r, shader, output, inputs, params, steps_per_texel);
    bands.finish(r, output);
}

/// A mesh bake's pass (`compute_pass`) drawn band by band, a step at a time:
/// each step draws bands until its time is spent, so the bake can be spread
/// over frames. The first band clears the output; later ones keep the bands
/// drawn before (`LoadOp::Load`), whatever passes ran in between.
struct BakeBands {
    pipeline: PipelineId,
    block_size: usize,
    params: Vec<u8>,
    inputs: Vec<TexView>,
    width: i32,
    height: i32,
    /// The most rows a band may hold (`BAKE_STEPS_PER_SUBMIT`).
    rows_per_band: i32,
    /// Shader steps a row costs.
    steps_per_row: u64,
    /// The next row to draw.
    y: i32,
    /// A one-texel read after each band of a timed bake still on the GPU: it
    /// is ready once its band is drawn.
    in_flight: Vec<ReadbackTicket>,
}

impl BakeBands {
    fn new(
        r: &mut Renderer,
        shader: &Shader,
        output: &Tex2D,
        inputs: &[TexView],
        params: &[u8],
        steps_per_texel: u64,
    ) -> Self {
        let size = output.get_size();
        let (width, height) = (size.x.max(1), size.y.max(1));
        let steps_per_row = width as u64 * steps_per_texel.max(1);
        let rows_per_band = (BAKE_STEPS_PER_SUBMIT / steps_per_row).clamp(1, height as u64) as i32;
        let mut pipeline = PipelineDesc::for_shader(shader);
        pipeline.vertex = VertexLayout::Fullscreen;
        let pipeline = r.get_pipeline(&pipeline);
        let block_size = shader.block_size("Params") as usize;
        assert!(
            params.len() <= block_size,
            "mesh compute shader: {} bytes of params for a {block_size}-byte `Params` block",
            params.len()
        );
        Self {
            pipeline,
            block_size,
            params: params.to_vec(),
            inputs: inputs.to_vec(),
            width,
            height,
            rows_per_band,
            steps_per_row,
            y: 0,
            in_flight: Vec::new(),
        }
    }

    /// Draws `rows` rows from the next one, the first band clearing the output.
    fn draw_band(&mut self, r: &mut Renderer, output: &Tex2D, rows: i32) {
        let rows = rows.clamp(1, (self.height - self.y).max(1));
        let clip = std::mem::take(&mut r.data.clip_rect);
        let load = if self.y == 0 {
            LoadOp::Clear
        } else {
            LoadOp::Load
        };
        let pass_desc = RenderPassDesc::with_color("Mesh.compute", output.view(), load, [0.0; 4]);
        r.begin_pass_intern(&pass_desc);
        r.pass_set_scissor(Some([0, self.y, self.width, rows]));
        r.pass_record("setPipeline", PassCmd::SetPipeline(self.pipeline));
        for (slot, view) in self.inputs.iter().enumerate() {
            r.data
                .encoder
                .set_input(slot, Some((*view, Samplers::Point.id())));
        }
        let ptr = r.pass_alloc(self.block_size as u32);
        #[allow(unsafe_code)]
        // SAFETY: `pass_alloc` returns `block_size` writable bytes of ring staging.
        unsafe {
            std::ptr::copy_nonoverlapping(self.params.as_ptr(), ptr, self.params.len());
        }
        r.pass_draw(PassCmd::DrawFullscreen);
        r.end_pass_intern();
        r.data.clip_rect = clip;
        self.y += rows;
    }

    /// Draws all the bands left, each finished on the GPU before the next. A
    /// run's first bake measures the GPU's rate here (`BAKE_RATE`), at no cost
    /// to a bake that waits anyway.
    fn finish(&mut self, r: &mut Renderer, output: &Tex2D) {
        if needs_calibration(known_bake_rate(), BAKE_CALIBRATED.load(Ordering::Relaxed))
            && self.can_calibrate()
        {
            self.measure_rate(r, output, self.rows_per_band);
        }
        while self.y < self.height {
            let started = TimeStamp::now();
            let rows = self.rows_per_band.min(self.height - self.y);
            self.draw_band(r, output, rows);
            if self.y < self.height {
                r.wait_for_gpu();
                let steps = rows as u64 * self.steps_per_row;
                if steps >= BAKE_CALIBRATION_STEPS {
                    raise_bake_rate(steps as f64 / started.get_elapsed().max(1e-4));
                }
            }
        }
        self.in_flight.clear();
    }

    /// Draws a band of `rows` rows alone on the GPU (the frames before it
    /// finished first), and keeps the rate it was drawn at (`BAKE_RATE`).
    /// The render thread makes a bake's pipeline when its first band is drawn
    /// (shader compilation, which can take a second), so a first row is drawn and
    /// waited for before the timed band.
    /// Only for a bake that `can_calibrate`: the timed band holds at least
    /// `BAKE_CALIBRATION_STEPS`.
    fn measure_rate(&mut self, r: &mut Renderer, output: &Tex2D, rows: i32) -> f64 {
        BAKE_CALIBRATED.fetch_add(1, Ordering::Relaxed);
        self.draw_band(r, output, 1);
        r.wait_for_gpu();
        let started = TimeStamp::now();
        let rows = (rows as u64)
            .max(BAKE_CALIBRATION_STEPS.div_ceil(self.steps_per_row))
            .clamp(1, (self.height - self.y).max(1) as u64) as i32;
        self.draw_band(r, output, rows);
        r.wait_for_gpu();
        let rate = raise_bake_rate(
            (rows as u64 * self.steps_per_row) as f64 / started.get_elapsed().max(1e-4),
        );
        tracing::debug!("mesh bakes: the GPU draws {rate:.3e} shader steps a second");
        rate
    }

    /// The rows left after the first one hold `BAKE_CALIBRATION_STEPS`: enough
    /// to time (`measure_rate`).
    fn can_calibrate(&self) -> bool {
        ((self.height - self.y - 1).max(0) as u64) * self.steps_per_row >= BAKE_CALIBRATION_STEPS
    }

    /// The GPU's bake rate (`BAKE_RATE`), measured first when no rate is known
    /// or the one known is below `BAKE_PLAUSIBLE_RATE` (`needs_calibration`) and
    /// this bake is big enough to time (`can_calibrate`): that band stalls the
    /// frame it is in, so a run's blocking bakes (`finish`) measure it when they
    /// can. None while no bake has measured a rate.
    fn bake_rate(&mut self, r: &mut Renderer, output: &Tex2D) -> Option<f64> {
        let known = known_bake_rate();
        if needs_calibration(known, BAKE_CALIBRATED.load(Ordering::Relaxed)) && self.can_calibrate()
        {
            let rows = BAKE_CALIBRATION_STEPS
                .div_ceil(self.steps_per_row)
                .clamp(1, self.rows_per_band as u64) as i32;
            return Some(self.measure_rate(r, output, rows));
        }
        known
    }

    /// Draws the next band of a bake spread over frames, without waiting for
    /// the GPU: a band sized to take `BAKE_BAND_SHARE` of `seconds` on it, while
    /// fewer than `BAKE_BANDS_IN_FLIGHT` are still drawn. True once every band
    /// is drawn and finished.
    fn step_timed(&mut self, r: &mut Renderer, output: &Tex2D, seconds: f64) -> bool {
        self.in_flight.retain(|fence| !fence.ready());
        if self.y >= self.height {
            return self.in_flight.is_empty();
        }
        if self.in_flight.len() >= BAKE_BANDS_IN_FLIGHT {
            return false;
        }
        let rate = self.bake_rate(r, output);
        if self.y >= self.height {
            return true;
        }
        // What is left of a bake too small to time (fewer than
        // `BAKE_CALIBRATION_STEPS`) is drawn in one band: no rate is needed for
        // it, and none may be known yet.
        let left = (self.height - self.y) as u64;
        let rows = match rate {
            Some(rate) if left * self.steps_per_row >= BAKE_CALIBRATION_STEPS => {
                (rate * seconds * BAKE_BAND_SHARE) as u64 / self.steps_per_row
            }
            _ => left,
        }
        .clamp(1, self.rows_per_band as u64) as i32;
        let last = (self.y + rows).min(self.height) - 1;
        self.draw_band(r, output, rows);
        let view = output.view();
        let fence = r.read_texture_async(
            ReadSource::Texture(view.tex),
            view_region(&view, 0, last, 1, 1),
            TexFormat::R32F,
        );
        self.in_flight.push(fence);
        false
    }

    fn progress(&self) -> f64 {
        self.y as f64 / self.height.max(1) as f64
    }
}

/// A mesh's ambient occlusion bake (`Mesh:aoJob`) spread over steps
/// (`step`), so a big hull's bake doesn't stall a frame: each step hands the
/// GPU a band of the pass without waiting for it, and the result is read back
/// into the mesh once the GPU has drawn them all.
pub struct MeshBakeJob {
    mesh: Mesh,
    bands: BakeBands,
    output: Tex2D,
    /// The side of a part of the output, and how many there are (`summed`).
    side: usize,
    parts: usize,
    /// The textures the pass samples, alive while it runs.
    _inputs: Vec<Tex2D>,
    /// The read of the result, once every band is drawn.
    result: Option<ReadbackTicket>,
    done: bool,
}

impl MeshBakeJob {
    /// Stores `result` in the mesh: the job is done.
    fn store(&mut self, result: &[f32]) {
        store_bake(
            &mut self.mesh.shared.as_mut().vertex,
            &summed(result, self.side, self.parts),
            "ambient occlusion",
        );
        self.done = true;
    }

    /// Finishes the bake now, waiting for the GPU.
    fn finish(&mut self, r: &mut Renderer) {
        self.bands.finish(r, &self.output);
        let result: Vec<f32> = self.output.get_data(r, PixelFormat::Red, DataFormat::Float);
        self.store(&result);
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl MeshBakeJob {
    /// Hands the GPU the next part of the bake, sized to take about `seconds`
    /// on it, and returns without waiting: true once the mesh has its result.
    /// Call it again on a later frame until then. The first bake of a run
    /// measures the GPU first, which stalls that one frame briefly.
    pub fn step(&mut self, r: &mut Renderer, seconds: f64) -> bool {
        if self.done {
            return true;
        }
        if let Some(ticket) = &self.result {
            if !ticket.ready() {
                return false;
            }
            if ticket.failed() {
                // The read failed: read again, waiting for it.
                self.result = None;
                self.finish(r);
                return true;
            }
            let data = ticket.data();
            let result: Vec<f32> = data
                .as_slice()
                .chunks_exact(4)
                .map(|b| f32::from_ne_bytes([b[0], b[1], b[2], b[3]]))
                .collect();
            self.result = None;
            self.store(&result);
            return true;
        }
        if self.bands.step_timed(r, &self.output, seconds.max(0.001)) {
            let view = self.output.view();
            let size = self.output.get_size();
            self.result = Some(r.read_texture_async(
                ReadSource::Texture(view.tex),
                view_region(&view, 0, 0, size.x, size.y),
                TexFormat::R32F,
            ));
        }
        false
    }

    /// How much is done, 0..1.
    pub fn progress(&self) -> f64 {
        if self.done {
            1.0
        } else {
            self.bands.progress()
        }
    }
}

/// A mesh's convex decomposition built on a thread of its own (`Mesh:collisionJob`): the mesh
/// keeps it once built, so a body made from it then (`RigidBody.CreateConvexDecompositionFromMesh`)
/// doesn't build it on the frame.
pub struct CollisionShapeJob {
    mesh: Mesh,
    version: u64,
    /// The shape, once its thread has built it; none when there is nothing to wait for.
    shape: Option<Receiver<SharedShape>>,
}

#[luajit_ffi_gen::luajit_ffi]
impl CollisionShapeJob {
    /// True once the mesh keeps the decomposition (or its thread failed, and a body made from the
    /// mesh builds it itself). Never blocks: poll it once a frame.
    pub fn poll(&mut self) -> bool {
        let Some(shape) = &self.shape else {
            return true;
        };
        match shape.try_recv() {
            Ok(shape) => {
                self.mesh.keep_collision_shape(
                    self.version,
                    MeshShapeKind::ConvexDecomposition,
                    shape,
                );
                self.shape = None;
                true
            }
            Err(TryRecvError::Empty) => false,
            Err(TryRecvError::Disconnected) => {
                self.shape = None;
                true
            }
        }
    }
}

/// Write a bake's result to the first texture coordinate of `vertices`. A bake
/// gives values in [0, 1]; anything else (a texel the GPU did not draw) counts
/// as unoccluded, so no stray bits reach the mesh, where Lua would read a NaN
/// with a payload as a value of another type.
fn store_bake(vertices: &mut [Vertex], result: &[f32], what: &str) {
    let mut bad = 0usize;
    for (vertex, &value) in vertices.iter_mut().zip(result) {
        vertex.uv.x = if (0.0..=1.0).contains(&value) {
            value
        } else {
            bad += 1;
            1.0
        };
    }
    let read = result.len().min(vertices.len());
    let missing = vertices.len() - read;
    for vertex in &mut vertices[read..] {
        vertex.uv.x = 1.0;
    }
    if bad + missing > 0 {
        tracing::warn!(
            "Mesh {what}: {} of {} vertices got no valid value from the GPU and are left unoccluded",
            bad + missing,
            vertices.len()
        );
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
    /// Owned by the mesh so they are freed with it; they hold no mesh, so there is no cycle.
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
    /// The mesh's collision shape of `kind` at `scale`, shared by everything that asks for it
    /// until the mesh changes.
    /// Keeps `shape` as the mesh's unscaled shape of `kind`, built for its data at `version`:
    /// dropped if the mesh changed since.
    fn keep_collision_shape(&self, version: u64, kind: MeshShapeKind, shape: SharedShape) {
        let shared = &mut *self.shared.as_mut();
        if shared.version == version {
            shared.collision_shapes.keep(version, kind, shape);
        }
    }

    /// Whether the mesh has its unscaled shape of `kind` built.
    #[cfg(test)]
    pub(crate) fn collision_shapes_have(&self, kind: MeshShapeKind) -> bool {
        let shared = &*self.shared.as_ref();
        shared.collision_shapes.has(shared.version, kind, 1.0)
    }

    pub(crate) fn collision_shape(&self, kind: MeshShapeKind, scale: f32) -> SharedShape {
        let shared = &mut *self.shared.as_mut();
        shared
            .collision_shapes
            .get(shared.version, kind, scale, &shared.vertex, &shared.index)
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
                    this.vertex.as_ptr() as *const u8,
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
                collision_shapes: ShapeCache::default(),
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
            start_index += model_mesh.indices.len() as i32;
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
    pub fn resource_id(&mut self, r: &mut Renderer) -> u64 {
        self.ensure_resource(r).0
    }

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
    pub fn get_bound(&mut self, out: &mut Box3) {
        self.shared.as_mut().update_info();
        *out = self.shared.as_ref().info.bound;
    }

    pub fn get_center(&mut self, out: &mut Vec3) {
        self.shared.as_mut().update_info();
        *out = self.shared.as_ref().info.bound.center();
    }

    pub fn get_index_count(&self) -> i32 {
        self.shared.as_ref().index.len() as i32
    }

    /// The index at `index` (0-based; 0 past the end). Lets Lua read the index data without a
    /// callback (`LockIndexData`), which LuaJIT can't always run safely from compiled code.
    pub fn get_index(&self, index: i32) -> i32 {
        self.shared
            .as_ref()
            .index
            .get(index as usize)
            .copied()
            .unwrap_or(0)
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
        if index_len % 3 != 0 {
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
        let ptr = &mut self.shared.as_mut().vertex[index as usize] as *mut _;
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
    }

    /// Builds the mesh's convex decomposition on a thread of its own, unless it
    /// is built: poll the job (`CollisionShapeJob:poll`) until it is done, then
    /// make the body. A body made before then builds the shape itself.
    pub fn collision_job(&self) -> CollisionShapeJob {
        let shared = &*self.shared.as_ref();
        let version = shared.version;
        let kind = MeshShapeKind::ConvexDecomposition;
        let shape = (!shared.collision_shapes.has(version, kind, 1.0))
            .then(|| {
                let build = decomposition_of(&shared.vertex, &shared.index);
                let (tx, rx) = std::sync::mpsc::channel();
                std::thread::Builder::new()
                    .name("convex-decomposition".into())
                    .spawn(move || {
                        let _ = tx.send(build());
                    })
                    .ok()
                    .map(|_| rx)
            })
            .flatten();
        CollisionShapeJob {
            mesh: self.clone(),
            version,
            shape,
        }
    }

    #[bind(name = "ComputeAO")]
    pub fn compute_ao(&mut self, r: &mut Renderer, radius: f32) {
        self.ao_job(r, radius).finish(r);
    }

    /// The ambient occlusion bake of `compute_ao`, to be run a step at a time
    /// (`MeshBakeJob:step`).
    pub fn ao_job(&mut self, r: &mut Renderer, radius: f32) -> MeshBakeJob {
        let mesh = self.clone();
        let this = &mut *self.shared.as_mut();

        let surfels = this
            .index
            .chunks_exact(3)
            .map(|t| {
                let [a, b, c] = [t[0], t[1], t[2]].map(|i| this.vertex[i as usize].p);
                let normal = Vec3::cross(c - a, b - a);
                let length = normal.length();
                Surfel {
                    p: (a + b + c) / 3.0,
                    area: 0.5 * length / std::f32::consts::PI,
                    n: if length > 1e-6 {
                        normal / length
                    } else {
                        Vec3::X
                    },
                }
            })
            .collect();
        let (clusters, members) = occluders(surfels);
        let (cost, most) = cost_of(&this.vertex, &clusters);

        let points = clusters.iter().map(|c| c.p.extend(c.area)).collect();
        let normals = clusters.iter().map(|c| c.n.extend(c.reach)).collect();
        let (tex_cpoints, c_dim) = data_texture(r, points);
        let (tex_cnormals, _) = data_texture(r, normals);
        let points = members.iter().map(|s| s.p.extend(s.area)).collect();
        let normals = members.iter().map(|s| s.n.extend(0.0)).collect();
        let (tex_spoints, s_dim) = data_texture(r, points);
        let (tex_snormals, _) = data_texture(r, normals);
        let points = this.vertex.iter().map(|v| v.p.extend(0.0)).collect();
        let normals = this.vertex.iter().map(|v| v.n.extend(0.0)).collect();
        let (tex_vpoints, v_dim) = data_texture(r, points);
        let (tex_vnormals, _) = data_texture(r, normals);

        let parts = parts_of(most, v_dim);
        let tex_output = Tex2D::new(r, v_dim as i32, (v_dim * parts) as i32, TexFormat::R32F);

        let shader = r.data.ao_shader.take().unwrap_or_else(|| {
            Shader::load(r, "vertex/fullscreen_ndc", "fragment/compute/occlusion")
        });

        // Params { int cDim; int sDim; int parts; float radius; }
        let mut params = Vec::with_capacity(16);
        params.extend_from_slice(&(c_dim as i32).to_ne_bytes());
        params.extend_from_slice(&(s_dim as i32).to_ne_bytes());
        params.extend_from_slice(&(parts as i32).to_ne_bytes());
        params.extend_from_slice(&radius.to_ne_bytes());
        let inputs = [
            tex_cpoints.view(),
            tex_cnormals.view(),
            tex_spoints.view(),
            tex_snormals.view(),
            tex_vpoints.view(),
            tex_vnormals.view(),
        ];
        let steps_per_texel = cost.div_ceil(parts) as u64;
        let bands = BakeBands::new(r, &shader, &tex_output, &inputs, &params, steps_per_texel);

        r.data.ao_shader = Some(shader);
        MeshBakeJob {
            mesh,
            bands,
            output: tex_output,
            side: v_dim,
            parts,
            _inputs: vec![
                tex_cpoints,
                tex_cnormals,
                tex_spoints,
                tex_snormals,
                tex_vpoints,
                tex_vnormals,
            ],
            result: None,
            done: false,
        }
    }

    pub fn compute_occlusion(&mut self, r: &mut Renderer, sdf: &mut Tex3D, radius: f32) {
        let this = &mut *self.shared.as_mut();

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
        compute_pass(
            r,
            &shader,
            &tex_output,
            &[tex_points.view(), sdf.view()],
            &radius.to_ne_bytes(),
            OCCLUSION_SDF_SAMPLES,
        );

        r.data.occlusion_shader = Some(shader);

        let result: Vec<f32> = tex_output.get_data(r, PixelFormat::Red, DataFormat::Float);
        store_bake(&mut this.vertex, &result, "occlusion");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vertex() -> Vertex {
        Vertex {
            p: Vec3::ZERO,
            n: Vec3::Z,
            uv: Vec2::new(0.5, 0.25),
        }
    }

    /// What one disc adds at `p` facing `n`, and the value a sum of them bakes
    /// to: `occluded` and the end of `fragment/compute/occlusion`.
    fn occluded(p: Vec3, n: Vec3, s: &Surfel, radius: f32) -> f32 {
        let r = s.p - p;
        let d = r.length_squared() + 1e-16;
        let r = r / d.sqrt();
        let d = d / radius;
        (1.0 - 1.0 / (s.area / (d * d) + 1.0).sqrt())
            * (-r.dot(s.n)).clamp(0.0, 1.0)
            * (4.0 * r.dot(n)).clamp(0.0, 1.0)
    }

    /// A wavy ground of `n` by `n` quads with a wall across it.
    fn valley(n: usize) -> Vec<Surfel> {
        let step = 2.0 / n as f32;
        let mut surfels = Vec::new();
        for i in 0..n {
            for j in 0..n {
                let (x, y) = (i as f32 * step - 1.0, j as f32 * step - 1.0);
                let n = Vec3::new(-0.9 * (6.0 * x).cos(), 0.0, 1.0).normalize();
                let z = 0.15 * (6.0 * x).sin();
                let area = step * step / std::f32::consts::PI;
                surfels.push(Surfel {
                    p: Vec3::new(x, y, z),
                    area,
                    n,
                });
                let p = Vec3::new(0.4, x, 0.5 * (y + 1.0));
                surfels.push(Surfel {
                    p,
                    area: area * 0.5,
                    n: Vec3::NEG_X,
                });
                surfels.push(Surfel {
                    p,
                    area: area * 0.5,
                    n: Vec3::X,
                });
            }
        }
        surfels
    }

    #[test]
    fn clusters_keep_every_occluder_and_its_facing() {
        let surfels = valley(40);
        let area: f32 = surfels.iter().map(|s| s.area).sum();
        let count = surfels.len();
        let (clusters, members) = occluders(surfels);
        assert_eq!(members.len(), clusters.len() * CLUSTER_MEMBERS);
        assert_eq!(members.iter().filter(|s| s.area > 0.0).count(), count);
        let kept: f32 = clusters
            .iter()
            .map(|c| c.area * CLUSTER_MEMBERS as f32)
            .sum();
        assert!((kept - area).abs() < 1e-3 * area, "{kept} of {area}");
        assert!(clusters.iter().all(|c| c.n.length() > 0.8));
        let mean = clusters.iter().map(|c| c.reach).sum::<f32>() / clusters.len() as f32;
        assert!(mean < 0.25, "clusters reach {mean}");
    }

    #[test]
    fn clusters_bake_what_their_triangles_do() {
        let surfels = valley(48);
        let (clusters, members) = occluders(surfels.clone());
        for radius in [0.05, 0.5] {
            let (mut worst, mut read) = (0.0f32, 0);
            for at in surfels.iter().step_by(37) {
                let exact: f32 = surfels
                    .iter()
                    .map(|s| occluded(at.p, at.n, s, radius))
                    .sum();
                let mut sum = 0.0;
                for (c, run) in clusters.iter().zip(members.chunks_exact(CLUSTER_MEMBERS)) {
                    read += 1;
                    if c.p.distance(at.p) > CLUSTER_NEAR * c.reach {
                        let one = Surfel {
                            p: c.p,
                            area: c.area,
                            n: c.n,
                        };
                        sum += CLUSTER_MEMBERS as f32 * occluded(at.p, at.n, &one, radius);
                    } else {
                        read += run.len();
                        sum += run
                            .iter()
                            .map(|s| occluded(at.p, at.n, s, radius))
                            .sum::<f32>();
                    }
                }
                let bake = |total: f32| (-2.0 * total.sqrt()).exp();
                worst = worst.max((bake(sum) - bake(exact)).abs());
            }
            let all = surfels.iter().step_by(37).len() * surfels.len();
            assert!(worst < 0.03, "off by {worst} at radius {radius}");
            assert!(read * 3 < all, "{read} steps of {all}");
        }
    }

    #[test]
    fn a_costly_vertex_is_summed_over_short_texels() {
        let (clusters, _) = occluders(valley(96));
        let vertices: Vec<Vertex> = valley(12)
            .iter()
            .map(|s| Vertex { p: s.p, ..vertex() })
            .collect();
        let (mean, most) = cost_of(&vertices, &clusters);
        assert!(clusters.len() < mean && mean <= most, "{mean} of {most}");
        let parts = parts_of(most, 400);
        assert!(most / parts <= BAKE_STEPS_PER_TEXEL, "{most} in {parts}");
        assert_eq!(parts_of(1, 400), 1);
        // No taller than a texture may be.
        assert_eq!(parts_of(usize::MAX, 400), 20);
    }

    #[test]
    fn a_vertex_s_shares_add_up_and_a_lost_one_is_seen() {
        let share = |t: f32| 1.0 / (1.0 + t);
        // Two parts of a square of 4: whole, unoccluded, a share never drawn, a stray one.
        let result = [
            share(0.25),
            1.0,
            share(0.5),
            share(0.1),
            share(0.75),
            1.0,
            0.0,
            f32::from_bits(0xfffe_060f),
        ];
        let baked = summed(&result, 2, 2);
        assert!((baked[0] - (-2.0f32).exp()).abs() < 1e-6);
        assert_eq!(baked[1], 1.0);
        assert!(baked[2].is_nan() && baked[3].is_nan());
        assert!(summed(&result[..5], 2, 2)[1].is_nan());
    }

    #[test]
    fn a_bake_keeps_valid_values_and_drops_stray_bits() {
        let mut vertices = vec![vertex(); 6];
        let result = [
            0.0,
            0.75,
            1.0,
            f32::from_bits(0xfffe_060f),
            f32::INFINITY,
            -0.5,
        ];
        store_bake(&mut vertices, &result, "test");
        let uvx: Vec<f32> = vertices.iter().map(|v| v.uv.x).collect();
        assert_eq!(uvx, [0.0, 0.75, 1.0, 1.0, 1.0, 1.0]);
        assert!(vertices.iter().all(|v| v.uv.y == 0.25));
    }

    #[test]
    fn a_short_bake_leaves_the_rest_unoccluded() {
        let mut vertices = vec![vertex(); 3];
        store_bake(&mut vertices, &[0.5], "test");
        let uvx: Vec<f32> = vertices.iter().map(|v| v.uv.x).collect();
        assert_eq!(uvx, [0.5, 1.0, 1.0]);
    }

    #[test]
    fn the_bake_rate_keeps_its_highest_sample() {
        assert_eq!(raised_rate(0.0, 4.6e6), 4.6e6);
        assert_eq!(raised_rate(4.6e6, 1.05e10), 1.05e10);
        assert_eq!(raised_rate(1.05e10, 2e8), 1.05e10);
        assert_eq!(raised_rate(1e9, f64::NAN), 1e9);
        assert_eq!(raised_rate(1e9, f64::INFINITY), 1e9);
        assert_eq!(raised_rate(1e9, -1.0), 1e9);
    }

    #[test]
    fn an_implausible_bake_rate_is_measured_again_a_few_times() {
        assert!(needs_calibration(None, 0));
        assert!(needs_calibration(Some(4.6e6), 1));
        assert!(!needs_calibration(Some(1.05e10), 1));
        assert!(!needs_calibration(Some(4.6e6), BAKE_CALIBRATIONS));
    }
}
