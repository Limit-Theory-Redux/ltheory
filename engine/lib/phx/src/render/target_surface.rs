//! Aim points on a ship's hull: the triangles of a generated mesh, sampled
//! by area, for the weapons to aim at (`WeaponSystem:sampleTargetPoint`).
//!
//! This is the per-mount, per-frame work that used to be a Lua loop over
//! every triangle of the target's mesh, building a candidate table and
//! summing areas on each call (see `doc/engine/lua-workers.md`, A). The
//! triangles and their cumulative areas are computed once here, at build
//! time; a sample is then a facing pass plus a binary search, with no
//! allocation and no Lua RNG object.
//!
//! Sampling is deterministic in the seed given (a SplitMix64 stream), so a
//! mount's aim point is reproducible, as it was in Lua.

use std::sync::atomic::{AtomicU64, Ordering};

use glam::Vec3;

use crate::render::Mesh;

/// Degenerate triangles (zero area) are dropped at build time.
const AREA_EPSILON: f32 = 1e-9;
/// Maximum area-weighted CDF draws before falling back to the whole surface.
const PICK_DRAWS: usize = 16;

static NEXT_SURFACE_ID: AtomicU64 = AtomicU64::new(1);

/// One triangle of the hull, in the mesh's local coordinates.
struct Triangle {
    p0: Vec3,
    p1: Vec3,
    p2: Vec3,
    normal: Vec3,
}

/// A cached pick on a `TargetSurface`: the chosen triangle and its base
/// barycentric coordinates and wobble phase. Can be evaluated at any `time`
/// without re-sampling.
#[derive(Clone, Copy)]
pub struct SurfacePick {
    pub index: usize,
    pub w1: f32,
    pub w2: f32,
    pub phase: f32,
}

/// The sampleable surface of one mesh.
pub struct TargetSurface {
    id: u64,
    tris: Vec<Triangle>,
    /// Cumulative area over `tris`; the last entry is the total.
    cdf: Vec<f32>,
}

/// SplitMix64: a seed in, a stream of uniforms out. Small and allocation
/// free, so a sample costs nothing but arithmetic.
struct Rng(u64);

impl Rng {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    fn uniform(&mut self) -> f32 {
        ((self.next_u64() >> 40) as f32) * (1.0 / 16777216.0)
    }
}

fn clamp(v: f32, lo: f32, hi: f32) -> f32 {
    v.max(lo).min(hi)
}

impl TargetSurface {
    /// The triangles of `mesh`, with their normals and cumulative areas.
    pub fn from_mesh(mesh: &Mesh) -> Self {
        let vertices = mesh.get_vertex_data();
        let indices = mesh.get_index_data();
        let mut tris = Vec::with_capacity(indices.len() / 3);
        let mut cdf = Vec::with_capacity(indices.len() / 3);
        let mut total = 0.0f32;

        for tri in indices.as_chunks::<3>().0 {
            let (i0, i1, i2) = (tri[0], tri[1], tri[2]);
            if i0 < 0 || i1 < 0 || i2 < 0 {
                continue;
            }
            let (i0, i1, i2) = (i0 as usize, i1 as usize, i2 as usize);
            if i0 >= vertices.len() || i1 >= vertices.len() || i2 >= vertices.len() {
                continue;
            }
            let (p0, p1, p2) = (vertices[i0].p, vertices[i1].p, vertices[i2].p);
            let cross = (p1 - p0).cross(p2 - p0);
            let double_area = cross.length();
            if double_area <= AREA_EPSILON {
                continue;
            }
            let area = double_area * 0.5;
            total += area;
            tris.push(Triangle {
                p0,
                p1,
                p2,
                normal: cross / double_area,
            });
            cdf.push(total);
        }

        Self {
            id: NEXT_SURFACE_ID.fetch_add(1, Ordering::Relaxed),
            tris,
            cdf,
        }
    }

    /// Monotonic identifier unique to this `TargetSurface` instance.
    pub fn id(&self) -> u64 {
        self.id
    }

    pub fn len(&self) -> usize {
        self.tris.len()
    }

    pub fn is_empty(&self) -> bool {
        self.tris.is_empty()
    }

    /// The total area of the surface.
    pub fn total_area(&self) -> f32 {
        self.cdf.last().copied().unwrap_or(0.0)
    }

    /// The first triangle whose cumulative area passes `pick`.
    fn search_cdf(&self, pick: f32) -> usize {
        let mut lo = 0usize;
        let mut hi = self.cdf.len() - 1;
        while lo < hi {
            let mid = (lo + hi) / 2;
            if self.cdf[mid] < pick {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        lo
    }

    /// Pick a triangle facing `view` (a unit vector from the target toward
    /// the shooter), by area, using O(log N) rejection sampling over the
    /// precomputed area CDF (`PICK_DRAWS` attempts) before falling back to
    /// the whole surface.
    fn pick_triangle(&self, rng: &mut Rng, view: Vec3, min_facing_dot: f32) -> usize {
        let total = self.total_area();
        if view.length_squared() > 0.0 {
            for _ in 0..PICK_DRAWS {
                let index = self.search_cdf(rng.uniform() * total);
                if self.tris[index].normal.dot(view) >= min_facing_dot {
                    return index;
                }
            }
        }
        // Whole surface: the precomputed cumulative areas.
        self.search_cdf(rng.uniform() * total)
    }

    /// Deterministic surface pick (triangle index, base barycentric weights,
    /// and wobble phase) that can be cached across frames and evaluated at any
    /// `time` via [`TargetSurface::evaluate_pick`].
    pub fn pick(&self, seed: u64, view: Vec3, min_facing_dot: f32) -> Option<SurfacePick> {
        if self.tris.is_empty() {
            return None;
        }
        let mut rng = Rng(seed);
        let index = self.pick_triangle(&mut rng, view, min_facing_dot);
        let root = rng.uniform().sqrt();
        let second = rng.uniform();
        let w1 = root * (1.0 - second);
        let w2 = root * second;
        let phase = rng.uniform() * std::f32::consts::TAU;
        Some(SurfacePick {
            index,
            w1,
            w2,
            phase,
        })
    }

    /// Returns whether a cached pick's triangle still faces `view` by at least
    /// `min_facing_dot` (always true when `view` is zero-length).
    pub fn pick_faces(&self, pick: SurfacePick, view: Vec3, min_facing_dot: f32) -> bool {
        pick.index < self.tris.len()
            && (view.length_squared() <= 0.0
                || self.tris[pick.index].normal.dot(view) >= min_facing_dot)
    }

    /// Evaluates a cached [`SurfacePick`] at `time` with slow barycentric
    /// wobble, returning `(local_position, triangle_normal)`.
    pub fn evaluate_pick(
        &self,
        pick: SurfacePick,
        time: f32,
        motion_amplitude: f32,
        motion_frequency: f32,
    ) -> (Vec3, Vec3) {
        let t = &self.tris[pick.index];
        let amplitude = clamp(motion_amplitude, 0.0, 0.25);
        let mut w1 = clamp(
            pick.w1
                + amplitude * (time * motion_frequency * std::f32::consts::TAU + pick.phase).sin(),
            0.02,
            0.94,
        );
        let mut w2 = clamp(
            pick.w2
                + amplitude
                    * (time * motion_frequency * std::f32::consts::PI * 1.82 + pick.phase * 1.37)
                        .cos(),
            0.02,
            0.94,
        );
        if w1 + w2 > 0.96 {
            let s = 0.96 / (w1 + w2);
            w1 *= s;
            w2 *= s;
        }
        let w0 = 1.0 - w1 - w2;
        let position = t.p0 * w0 + t.p1 * w1 + t.p2 * w2;
        (position, t.normal)
    }

    /// Sample a point on the hull. `out` takes the point's local position
    /// (0..2), its triangle's normal (3..5) and the triangle's 1-based index
    /// (6), the index as Lua had it.
    #[allow(clippy::too_many_arguments)]
    pub fn sample_into(
        &self,
        seed: u64,
        time: f32,
        view: Vec3,
        min_facing_dot: f32,
        motion_amplitude: f32,
        motion_frequency: f32,
        out: &mut [f32; 7],
    ) {
        let Some(pick) = self.pick(seed, view, min_facing_dot) else {
            *out = [0.0; 7];
            return;
        };
        let (position, normal) = self.evaluate_pick(pick, time, motion_amplitude, motion_frequency);

        out[0] = position.x;
        out[1] = position.y;
        out[2] = position.z;
        out[3] = normal.x;
        out[4] = normal.y;
        out[5] = normal.z;
        out[6] = (pick.index + 1) as f32;
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TargetSurface {
    /// The sampleable triangles of `mesh` (copied: the mesh may change or go).
    #[bind(name = "Create")]
    pub fn create(mesh: &Mesh) -> TargetSurface {
        TargetSurface::from_mesh(mesh)
    }

    /// Number of triangles the surface can be sampled on.
    #[bind(name = "GetTriangleCount")]
    pub fn triangle_count(&self) -> u32 {
        self.len() as u32
    }

    #[bind(name = "GetTotalArea")]
    pub fn get_total_area(&self) -> f32 {
        self.total_area()
    }

    /// Sample an aim point, deterministic in `seed`. `viewX/Y/Z` point from
    /// the target toward the shooter (zero to aim anywhere on the hull);
    /// triangles whose normal faces the shooter by at least `minFacingDot`
    /// are preferred. `out` takes the local position (0..2), the triangle's
    /// normal (3..5) and its 1-based index (6).
    #[bind(name = "Sample")]
    #[allow(clippy::too_many_arguments)]
    pub fn sample(
        &self,
        seed: u64,
        time: f32,
        view_x: f32,
        view_y: f32,
        view_z: f32,
        min_facing_dot: f32,
        motion_amplitude: f32,
        motion_frequency: f32,
        out: &mut [f32; 7],
    ) {
        self.sample_into(
            seed,
            time,
            Vec3::new(view_x, view_y, view_z),
            min_facing_dot,
            motion_amplitude,
            motion_frequency,
            out,
        );
    }
}
