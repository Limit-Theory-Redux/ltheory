//! Bulk culler for static instance fields (asteroid belts and rings).
//!
//! This is the per-frame work that used to be a serial Lua loop in
//! `AsteroidBeltRenderer` (see `doc/engine/parallel-recording.md`, D1).
//! The field is partitioned into angular chunks at generation time. Per
//! frame each chunk is culled by its bounding sphere (render distance, view
//! cone), then each asteroid is LOD-selected by projected screen size (sub-pixel
//! asteroids are dropped) and its index appended to a per-LOD list. The
//! lists are drawn with `DrawInstancedIndices` (texture-fetch instancing).
//!
//! A chunk is far larger than the distance to a near rock, so its middle can be
//! behind the camera while one of its rocks fills the view: only a chunk whose
//! whole sphere is out of the cone is skipped.
//!
//! All distance and LOD comparisons are done in `f64`, over the same
//! expressions in the same order as the Lua loop, so the LOD choices are
//! bit-identical to it.
//!
//! LOD switches cross-fade (`setLodBlend`): an asteroid just above a level's
//! threshold, within the blend band, is listed in that level and in the next
//! coarser one, each with a fade code in its index's top 8 bits (`FADE_SHIFT`;
//! the index keeps the low 24). The shader (`wvp_instanced_asteroid`) keeps
//! complementary shares of the pixels by a still dither, so each pixel comes
//! from one of the two meshes and the switch is a soft one, without state.
//!
//! Threading: the chunks may be split over a small rayon pool. Workers only
//! fill their own per-chunk lists; the calling thread joins them and merges
//! in chunk order, applying the draw cap in that order, so the output is
//! identical for any worker count. The vertex ring is only touched by the
//! caller (`draw`).

use std::sync::{Arc, Mutex};

use rayon::prelude::*;

use crate::render::{Mesh, RenderPass, Renderer};

/// Number of LOD levels.
pub const LOD_COUNT: usize = 8;

/// Squared screen-size thresholds (pixels) per LOD, 0 = most detailed.
/// Bands halve each level (32, 16, 8, 4, 2, 1, 0.5, 0.25 px). An asteroid
/// below the last one is sub-pixel and culled entirely.
const LOD_PX_MIN_SQ: [f64; LOD_COUNT] = [1024.0, 256.0, 64.0, 16.0, 4.0, 1.0, 0.25, 0.0625];

/// A view cone cutoff: chunks that lie wholly more than ~107 degrees off the
/// view direction are skipped.
const CONE_COS_MIN: f64 = -0.3;

/// Bit position of the fade code in a listed index (`setLodBlend`): codes 1..127
/// keep the pixels whose dither is under code / 128 (the finer level coming
/// in), 129..255 those at or over (code - 128) / 128 (the coarser going out).
pub const FADE_SHIFT: u32 = 24;
/// The asteroid index bits of a listed index.
pub const INDEX_MASK: u32 = (1 << FADE_SHIFT) - 1;

/// Default minimum field size to split over workers.
const DEFAULT_PARALLEL_MIN: usize = 20_000;

/// Per-frame inputs of the culler.
#[derive(Clone, Copy)]
struct CullParams {
    eye: [f64; 3],
    origin: [f64; 3],
    fwd: [f64; 3],
    fwd_len_sq: f64,
    px_per_unit_sq: f64,
    render_dist: f64,
    lod_count: usize,
    /// Squared-size factor of the LOD cross-fade band (1: none).
    lod_blend: f64,
    /// Bit `l`: levels `l` and `l + 1` have different meshes (only then is a
    /// switch between them cross-faded).
    blend_mask: u32,
}

/// One chunk's survivors, in iteration order: asteroid index and LOD.
#[derive(Default)]
struct ChunkOut {
    index: Vec<u32>,
    lod: Vec<u8>,
}

/// The immutable, shared part of the field.
struct FieldData {
    pos: Vec<[f32; 3]>,
    scales: Vec<f32>,
    /// `chunks + 1` prefix offsets into `chunk_indices`.
    chunk_offsets: Vec<u32>,
    /// Asteroid indices (0-based), grouped by chunk.
    chunk_indices: Vec<u32>,
    chunk_centroids: Vec<[f32; 3]>,
    /// How far each chunk's rocks reach from its centroid, their own size included.
    chunk_radii: Vec<f64>,
}

impl FieldData {
    fn chunk_count(&self) -> usize {
        self.chunk_centroids.len()
    }

    /// Whether no rock of chunk `c` can be in view: its bounding sphere lies
    /// wholly beyond the render distance or out of the view cone.
    fn chunk_out_of_view(&self, c: usize, p: &CullParams) -> bool {
        // Centroid relative to the eye (world coords = origin + centroid).
        let cen = self.chunk_centroids[c];
        let x = p.origin[0] + cen[0] as f64 - p.eye[0];
        let y = p.origin[1] + cen[1] as f64 - p.eye[1];
        let z = p.origin[2] + cen[2] as f64 - p.eye[2];
        let dist_sq = x * x + y * y + z * z;
        let radius = self.chunk_radii[c];
        let reach = p.render_dist + radius;
        if dist_sq > reach * reach {
            return true;
        }
        // From inside the sphere its rocks may be in any direction.
        if p.fwd_len_sq <= 1e-9 || dist_sq <= 1e-9 || dist_sq <= radius * radius {
            return false;
        }
        // The sphere spans the angle `a` round its centre's direction, sin(a) = radius / dist. It is out
        // when the centre is off the view by more than the cone's angle and `a` together, which is never
        // once those reach 180 degrees. Everything times `dist`:
        let cone_sin = (1.0 - CONE_COS_MIN * CONE_COS_MIN).sqrt();
        if radius >= cone_sin * dist_sq.sqrt() {
            return false;
        }
        let along = (x * p.fwd[0] + y * p.fwd[1] + z * p.fwd[2]) / p.fwd_len_sq.sqrt();
        along < CONE_COS_MIN * (dist_sq - radius * radius).sqrt() - cone_sin * radius
    }

    /// Cull one chunk into `out`, stopping at `limit` survivors.
    fn cull_chunk(
        &self,
        c: usize,
        p: &CullParams,
        limit: usize,
        spawned: &[u8],
        out: &mut ChunkOut,
    ) {
        out.index.clear();
        out.lod.clear();
        let begin = self.chunk_offsets[c] as usize;
        let end = self.chunk_offsets[c + 1] as usize;
        if begin == end || limit == 0 || self.chunk_out_of_view(c, p) {
            return;
        }

        for &i in &self.chunk_indices[begin..end] {
            if out.index.len() >= limit {
                break;
            }
            let iu = i as usize;
            if spawned[iu] != 0 {
                continue;
            }
            let q = self.pos[iu];
            let rx = p.origin[0] + q[0] as f64 - p.eye[0];
            let ry = p.origin[1] + q[1] as f64 - p.eye[1];
            let rz = p.origin[2] + q[2] as f64 - p.eye[2];
            let dist_sq = rx * rx + ry * ry + rz * rz;

            // Projected pixel height ~ scale / dist * pxPerUnit, compared
            // squared and by multiplication (no sqrt, no division).
            let s = self.scales[iu] as f64;
            let s2ppu = s * s * p.px_per_unit_sq;
            let mut li = 0;
            while li < LOD_COUNT - 1 && dist_sq * LOD_PX_MIN_SQ[li] > s2ppu {
                li += 1;
            }
            if dist_sq * LOD_PX_MIN_SQ[li] <= s2ppu && li < p.lod_count {
                // Just above its level's threshold: both levels, cross-faded.
                let edge = dist_sq * LOD_PX_MIN_SQ[li];
                if p.lod_blend > 1.0
                    && li + 1 < p.lod_count
                    && p.blend_mask >> li & 1 != 0
                    && s2ppu < edge * p.lod_blend
                    && out.index.len() + 1 < limit
                {
                    let share = (s2ppu / edge - 1.0) / (p.lod_blend - 1.0);
                    let code = ((share * 128.0) as u32).clamp(1, 127);
                    out.index.push(i | code << FADE_SHIFT);
                    out.lod.push(li as u8);
                    out.index.push(i | (128 + code) << FADE_SHIFT);
                    out.lod.push((li + 1) as u8);
                } else {
                    out.index.push(i);
                    out.lod.push(li as u8);
                }
            }
        }
    }
}

/// The pool for `workers` threads, shared by all fields (created lazily,
/// replaced when the requested size changes).
fn pool(workers: usize) -> Option<Arc<rayon::ThreadPool>> {
    static POOL: Mutex<Option<(usize, Arc<rayon::ThreadPool>)>> = Mutex::new(None);
    let mut slot = POOL.lock().ok()?;
    if let Some((n, p)) = slot.as_ref() {
        if *n == workers {
            return Some(p.clone());
        }
    }
    let p = rayon::ThreadPoolBuilder::new()
        .num_threads(workers)
        .thread_name(|i| format!("phx-cull-{i}"))
        .build()
        .ok()?;
    let p = Arc::new(p);
    *slot = Some((workers, p.clone()));
    Some(p)
}

pub struct InstanceField {
    data: FieldData,
    outs: Vec<ChunkOut>,
    spawned: Vec<u8>,
    /// Spawned indices for the next FFI `Cull`, set by `SetSpawned`.
    pending_spawned: Vec<u32>,
    /// Merged, capped result: asteroid indices per LOD.
    lists: [Vec<u32>; LOD_COUNT],
    /// LODs in order of first appearance in the merged stream.
    lod_order: Vec<u8>,
    lod_count: usize,
    lod_blend: f64,
    blend_mask: u32,
    workers: usize,
    parallel_min: usize,
}

impl InstanceField {
    pub fn new(
        pos: &[f32],
        scales: &[f32],
        chunk_offsets: &[u32],
        chunk_indices: &[u32],
        chunk_centroids: &[f32],
    ) -> Self {
        let n = scales.len();
        assert!(pos.len() >= n * 3, "InstanceField: pos too short");
        assert!(
            n <= INDEX_MASK as usize + 1,
            "InstanceField: too many instances for the fade code"
        );
        assert!(!chunk_offsets.is_empty(), "InstanceField: no chunk offsets");
        let chunks = chunk_offsets.len() - 1;
        assert!(
            chunk_centroids.len() >= chunks * 3,
            "InstanceField: centroids too short"
        );
        assert!(
            chunk_offsets[chunks] as usize <= chunk_indices.len(),
            "InstanceField: chunk offsets exceed indices"
        );
        assert!(
            chunk_indices
                .iter()
                .take(chunk_offsets[chunks] as usize)
                .all(|&i| (i as usize) < n),
            "InstanceField: chunk index out of range"
        );
        let chunk_radii = (0..chunks)
            .map(|c| {
                let cen = &chunk_centroids[c * 3..c * 3 + 3];
                let rocks = chunk_offsets[c] as usize..chunk_offsets[c + 1] as usize;
                chunk_indices[rocks].iter().fold(0.0, |reach: f64, &i| {
                    let i = i as usize;
                    let d = |k: usize| pos[i * 3 + k] as f64 - cen[k] as f64;
                    let dist = (d(0) * d(0) + d(1) * d(1) + d(2) * d(2)).sqrt();
                    reach.max(dist + scales[i] as f64)
                })
            })
            .collect();
        Self {
            data: FieldData {
                pos: pos[..n * 3]
                    .chunks_exact(3)
                    .map(|v| [v[0], v[1], v[2]])
                    .collect(),
                scales: scales.to_vec(),
                chunk_offsets: chunk_offsets.to_vec(),
                chunk_indices: chunk_indices.to_vec(),
                chunk_centroids: chunk_centroids[..chunks * 3]
                    .chunks_exact(3)
                    .map(|v| [v[0], v[1], v[2]])
                    .collect(),
                chunk_radii,
            },
            outs: (0..chunks).map(|_| ChunkOut::default()).collect(),
            spawned: vec![0; n],
            pending_spawned: Vec::new(),
            lists: Default::default(),
            lod_order: Vec::new(),
            lod_count: LOD_COUNT,
            lod_blend: 1.0,
            blend_mask: 0,
            workers: 0,
            parallel_min: DEFAULT_PARALLEL_MIN,
        }
    }

    pub fn set_parallel_min_count(&mut self, n: usize) {
        self.parallel_min = n;
    }

    /// Cull the field. `spawned` are 0-based indices of asteroids that are
    /// real entities (not drawn here). Returns the number of instances.
    #[allow(clippy::too_many_arguments)]
    pub fn cull_field(
        &mut self,
        eye: [f64; 3],
        fwd: [f64; 3],
        origin: [f64; 3],
        px_per_unit_sq: f64,
        render_dist_sq: f64,
        max_drawn: usize,
        spawned: &[u32],
    ) -> usize {
        let p = CullParams {
            eye,
            origin,
            fwd,
            fwd_len_sq: fwd[0] * fwd[0] + fwd[1] * fwd[1] + fwd[2] * fwd[2],
            px_per_unit_sq,
            render_dist: render_dist_sq.sqrt(),
            lod_count: self.lod_count,
            lod_blend: self.lod_blend,
            blend_mask: self.blend_mask,
        };
        for &s in spawned {
            if let Some(f) = self.spawned.get_mut(s as usize) {
                *f = 1;
            }
        }

        let chunks = self.data.chunk_count();
        let parallel = self.workers >= 2 && self.data.scales.len() >= self.parallel_min;
        let pool = if parallel { pool(self.workers) } else { None };
        match pool {
            Some(pool) => {
                let data = &self.data;
                let mask = &self.spawned[..];
                let outs = &mut self.outs;
                pool.install(|| {
                    outs.par_iter_mut().enumerate().for_each(|(c, out)| {
                        data.cull_chunk(c, &p, max_drawn, mask, out);
                    });
                });
            }
            None => {
                // Inline: each chunk only needs the budget that is left.
                let mut drawn = 0usize;
                for c in 0..chunks {
                    let limit = max_drawn.saturating_sub(drawn);
                    self.data
                        .cull_chunk(c, &p, limit, &self.spawned, &mut self.outs[c]);
                    drawn += self.outs[c].index.len();
                }
            }
        }

        for &s in spawned {
            if let Some(f) = self.spawned.get_mut(s as usize) {
                *f = 0;
            }
        }

        // Join: chunk order, first `max_drawn` survivors.
        for l in &mut self.lists {
            l.clear();
        }
        self.lod_order.clear();
        let mut remaining = max_drawn;
        for out in &self.outs {
            let take = out.index.len().min(remaining);
            for k in 0..take {
                let lod = out.lod[k] as usize;
                if self.lists[lod].is_empty() {
                    self.lod_order.push(lod as u8);
                }
                self.lists[lod].push(out.index[k]);
            }
            remaining -= take;
            if remaining == 0 {
                break;
            }
        }
        max_drawn - remaining
    }

    /// The indices of LOD `lod` after the last cull.
    pub fn indices(&self, lod: usize) -> &[u32] {
        self.lists.get(lod).map_or(&[], |l| l.as_slice())
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl InstanceField {
    /// `pos` is `x, y, z` per asteroid, `chunk_offsets` the `chunks + 1`
    /// prefix offsets into `chunk_indices` (0-based asteroid indices),
    /// `chunk_centroids` is `x, y, z` per chunk. Copied.
    #[bind(name = "Create")]
    pub fn create(
        pos: &[f32],
        scales: &[f32],
        chunk_offsets: &[u32],
        chunk_indices: &[u32],
        chunk_centroids: &[f32],
    ) -> InstanceField {
        InstanceField::new(pos, scales, chunk_offsets, chunk_indices, chunk_centroids)
    }

    /// Worker threads for the cull. 0 and 1 mean single-threaded.
    pub fn set_workers(&mut self, workers: u32) {
        self.workers = workers as usize;
    }

    /// Number of LOD levels that have a mesh; asteroids that select a
    /// higher level are skipped.
    pub fn set_lod_count(&mut self, count: u32) {
        self.lod_count = (count as usize).min(LOD_COUNT);
    }

    /// LOD switches cross-fade over a band of `px_factor` times the level's
    /// threshold in pixels (1 or less: none; see the module docs), those whose
    /// bit is set in `mask` (bit `l`: levels `l` and `l + 1` have different
    /// meshes).
    pub fn set_lod_blend(&mut self, px_factor: f32, mask: u32) {
        let f = px_factor.max(1.0) as f64;
        self.lod_blend = f * f;
        self.blend_mask = mask;
    }

    /// 0-based indices of asteroids that are real entities and are not drawn
    /// by the next `Cull` (none for an empty set). Copied.
    #[bind(name = "SetSpawned")]
    pub fn set_spawned(&mut self, spawned: &[u32]) {
        self.pending_spawned.clear();
        self.pending_spawned.extend_from_slice(spawned);
    }

    /// Cull the field (see the module docs), skipping the asteroids given to
    /// `SetSpawned`. Returns the number of instances to draw.
    #[bind(name = "Cull")]
    #[allow(clippy::too_many_arguments)]
    pub fn cull(
        &mut self,
        eye_x: f64,
        eye_y: f64,
        eye_z: f64,
        fwd_x: f64,
        fwd_y: f64,
        fwd_z: f64,
        origin_x: f64,
        origin_y: f64,
        origin_z: f64,
        px_per_unit_sq: f64,
        render_dist_sq: f64,
        max_drawn: u32,
    ) -> u32 {
        let spawned = std::mem::take(&mut self.pending_spawned);
        let n = self.cull_field(
            [eye_x, eye_y, eye_z],
            [fwd_x, fwd_y, fwd_z],
            [origin_x, origin_y, origin_z],
            px_per_unit_sq,
            render_dist_sq,
            max_drawn as usize,
            &spawned,
        ) as u32;
        self.pending_spawned = spawned;
        n
    }

    /// Instances of LOD `lod` (0-based) after the last cull.
    pub fn get_count(&self, lod: u32) -> u32 {
        self.indices(lod as usize).len() as u32
    }

    /// Number of LODs that had instances in the last cull.
    pub fn get_lod_order_len(&self) -> u32 {
        self.lod_order.len() as u32
    }

    /// The `k`th LOD (0-based) by first appearance in the last cull.
    pub fn get_lod_order(&self, k: u32) -> u32 {
        self.lod_order.get(k as usize).copied().unwrap_or(0) as u32
    }

    /// Record the instanced draw of LOD `lod` with `mesh`. The indices are
    /// copied into the vertex ring on the calling thread.
    pub fn draw(&self, pass: &RenderPass, r: &mut Renderer, lod: u32, mesh: &mut Mesh) {
        let list = self.indices(lod as usize);
        if !list.is_empty() {
            pass.draw_instanced_indices(r, mesh, list);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Lcg(u64);
    impl Lcg {
        fn next(&mut self) -> f64 {
            self.0 = self
                .0
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
        }
    }

    const CHUNKS: usize = 32;

    /// A belt like the generator makes: ring around the origin, chunked by
    /// angle, centroids rounded to f32.
    fn make_belt(n: usize, seed: u64) -> (InstanceField, Vec<[f32; 3]>, Vec<f32>) {
        let mut rng = Lcg(seed);
        let mut pos = Vec::new();
        let mut scales = Vec::new();
        let mut chunk_of = Vec::new();
        for _ in 0..n {
            let a = rng.next() * std::f64::consts::TAU;
            let r = 2.0e5 + (rng.next() - 0.5) * 4.0e4;
            let p = [
                (a.cos() * r) as f32,
                ((rng.next() - 0.5) * 3000.0) as f32,
                (a.sin() * r) as f32,
            ];
            pos.push(p);
            scales.push((10.0 + 190.0 * rng.next() * rng.next()) as f32);
            let ang = (p[2] as f64).atan2(p[0] as f64);
            let sz = std::f64::consts::TAU / CHUNKS as f64;
            let c = (((ang + std::f64::consts::PI) / sz).floor() as usize).min(CHUNKS - 1);
            chunk_of.push(c);
        }
        let mut offsets = vec![0u32; CHUNKS + 1];
        let mut indices = Vec::new();
        let mut cent = vec![0f32; CHUNKS * 3];
        for c in 0..CHUNKS {
            let mut sum = [0f64; 3];
            let mut cnt = 0;
            for i in 0..n {
                if chunk_of[i] == c {
                    indices.push(i as u32);
                    for k in 0..3 {
                        sum[k] += pos[i][k] as f64;
                    }
                    cnt += 1;
                }
            }
            offsets[c + 1] = indices.len() as u32;
            if cnt > 0 {
                for k in 0..3 {
                    cent[c * 3 + k] = (sum[k] / cnt as f64) as f32;
                }
            }
        }
        let flat: Vec<f32> = pos.iter().flat_map(|p| *p).collect();
        let f = InstanceField::new(&flat, &scales, &offsets, &indices, &cent);
        (f, pos, scales)
    }

    /// The cull written the plain way (chunk order = field order), the chunks' spheres and cone in angles.
    fn reference(
        f: &InstanceField,
        eye: [f64; 3],
        fwd: [f64; 3],
        origin: [f64; 3],
        ppu: f64,
        dist_sq: f64,
        max: usize,
        spawned: &[u32],
    ) -> Vec<(u32, u8)> {
        let d = &f.data;
        let mut out = Vec::new();
        let fl = fwd[0] * fwd[0] + fwd[1] * fwd[1] + fwd[2] * fwd[2];
        'chunks: for c in 0..d.chunk_count() {
            let (b, e) = (d.chunk_offsets[c] as usize, d.chunk_offsets[c + 1] as usize);
            if b == e {
                continue;
            }
            let ce = d.chunk_centroids[c];
            let r = [
                origin[0] + ce[0] as f64 - eye[0],
                origin[1] + ce[1] as f64 - eye[1],
                origin[2] + ce[2] as f64 - eye[2],
            ];
            let cd = (r[0] * r[0] + r[1] * r[1] + r[2] * r[2]).sqrt();
            let mut radius = 0.0f64;
            for &i in &d.chunk_indices[b..e] {
                let q = d.pos[i as usize];
                let to = (0..3).map(|k| (q[k] as f64 - ce[k] as f64).powi(2));
                radius = radius.max(to.sum::<f64>().sqrt() + d.scales[i as usize] as f64);
            }
            if cd - radius > dist_sq.sqrt() {
                continue;
            }
            if fl > 1e-9 && cd > radius {
                let dot = (r[0] * fwd[0] + r[1] * fwd[1] + r[2] * fwd[2]) / (cd * fl.sqrt());
                if dot.acos() - (radius / cd).asin() > (-0.3f64).acos() {
                    continue;
                }
            }
            for &i in &d.chunk_indices[b..e] {
                if out.len() >= max {
                    break 'chunks;
                }
                if spawned.contains(&i) {
                    continue;
                }
                let q = d.pos[i as usize];
                let rx = origin[0] + q[0] as f64 - eye[0];
                let ry = origin[1] + q[1] as f64 - eye[1];
                let rz = origin[2] + q[2] as f64 - eye[2];
                let ds = rx * rx + ry * ry + rz * rz;
                let s = d.scales[i as usize] as f64;
                let s2 = s * s * ppu;
                let mut li = 1usize;
                while li < 8 && ds * LOD_PX_MIN_SQ[li - 1] > s2 {
                    li += 1;
                }
                if ds * LOD_PX_MIN_SQ[li - 1] <= s2 {
                    out.push((i, (li - 1) as u8));
                }
            }
        }
        out
    }

    fn flatten(f: &InstanceField) -> Vec<Vec<u32>> {
        (0..LOD_COUNT).map(|l| f.indices(l).to_vec()).collect()
    }

    fn by_lod(stream: &[(u32, u8)]) -> Vec<Vec<u32>> {
        let mut v = vec![Vec::new(); LOD_COUNT];
        for &(i, l) in stream {
            v[l as usize].push(i);
        }
        v
    }

    fn ppu() -> f64 {
        let fov = 70.0f64 * 0.5 * (std::f64::consts::PI / 180.0);
        (720.0 / (2.0 * fov.tan())).powi(2)
    }

    #[test]
    fn matches_scalar_reference_with_caps_and_spawned() {
        let (mut f, _, _) = make_belt(30_000, 7);
        let ppu = ppu();
        let spawned: Vec<u32> = (0..30_000).step_by(97).collect();
        let cams = [
            ([0.0, 0.0, 0.0], [0.0, 0.0, -1.0]),
            ([5.0e5, 2.0e4, 1.0e5], [-0.8, -0.1, -0.5]),
            ([1.0e5, 900.0, 1.9e5], [0.3, 0.0, 0.9]),
            ([0.0, 3.0e4, 0.0], [0.0, 0.0, 0.0]),
        ];
        for (eye, fwd) in cams {
            for max in [0usize, 1, 100, 5000, 1_000_000] {
                let want = reference(&f, eye, fwd, [10.0, 0.0, -5.0], ppu, 4.0e12, max, &spawned);
                let n = f.cull_field(eye, fwd, [10.0, 0.0, -5.0], ppu, 4.0e12, max, &spawned);
                assert_eq!(n as usize, want.len());
                assert_eq!(flatten(&f), by_lod(&want), "max {max}");
                // first-appearance LOD order
                let mut order = Vec::new();
                for &(_, l) in &want {
                    if !order.contains(&l) {
                        order.push(l);
                    }
                }
                assert_eq!(f.lod_order, order);
            }
        }
    }

    /// Rocks close to the camera and in front of it are drawn, wherever the middle of their chunk is.
    #[test]
    fn a_rock_in_front_is_drawn_with_its_chunks_middle_behind() {
        let (mut f, pos, scales) = make_belt(5_000, 11);
        let mut behind = 0;
        for i in (0..pos.len()).step_by(50) {
            for dir in 0..8 {
                let a = (dir as f64 + 0.5) * std::f64::consts::TAU / 8.0;
                let fwd = [-a.cos(), 0.0, -a.sin()];
                let off = 2.6 * scales[i] as f64;
                let p = pos[i].map(f64::from);
                let eye = [p[0] - fwd[0] * off, p[1], p[2] - fwd[2] * off];
                f.cull_field(eye, fwd, [0.0; 3], ppu(), 4.0e12, 1_000_000, &[]);
                assert!(f.indices(0).contains(&(i as u32)), "rock {i} from {dir}");

                let c = (0..CHUNKS)
                    .find(|&c| {
                        let (b, e) = (f.data.chunk_offsets[c], f.data.chunk_offsets[c + 1]);
                        f.data.chunk_indices[b as usize..e as usize].contains(&(i as u32))
                    })
                    .unwrap();
                let to = |k: usize| f.data.chunk_centroids[c][k] as f64 - eye[k];
                let dist = (to(0).powi(2) + to(1).powi(2) + to(2).powi(2)).sqrt();
                behind += (to(0) * fwd[0] + to(2) * fwd[2] < CONE_COS_MIN * dist) as u32;
            }
        }
        assert!(
            behind > 100,
            "the test looks away from the middles: {behind}"
        );
    }

    #[test]
    fn a_chunk_is_skipped_only_when_all_of_it_is_out() {
        // One chunk of two rocks at x = -10 and 10: its sphere is 11 across to each side.
        let make = || {
            let pos = [-10.0, 0.0, 0.0, 10.0, 0.0, 0.0];
            InstanceField::new(&pos, &[1.0, 1.0], &[0, 2], &[0, 1], &[0.0; 3])
        };
        let mut f = make();
        let mut drawn = |x: f64, fwd: f64, reach: f64| {
            f.cull_field(
                [x, 0.0, 0.0],
                [fwd, 0.0, 0.0],
                [0.0; 3],
                1.0e9,
                reach * reach,
                9,
                &[],
            )
        };
        // Straight behind: skipped from outside the sphere, not from inside.
        assert_eq!(drawn(12.0, 1.0, 1.0e3), 0);
        assert_eq!(drawn(9.0, 1.0, 1.0e3), 2);
        assert_eq!(drawn(12.0, -1.0, 1.0e3), 2);
        // The render distance counts to its near side.
        assert_eq!(drawn(50.0, -1.0, 40.0), 2);
        assert_eq!(drawn(50.0, -1.0, 38.0), 0);
    }

    #[test]
    fn identical_output_for_1_2_and_4_workers() {
        let (mut f, _, _) = make_belt(40_000, 99);
        let ppu = ppu();
        f.set_parallel_min_count(0);
        for (eye, fwd) in [
            ([0.0, 0.0, 0.0], [0.0, 0.0, -1.0]),
            ([2.2e5, 100.0, 3.0e4], [-1.0, 0.0, 0.2]),
        ] {
            for max in [50usize, 5000, 1_000_000] {
                let mut results = Vec::new();
                for workers in [0u32, 1, 2, 4] {
                    f.set_workers(workers);
                    let n = f.cull_field(eye, fwd, [0.0; 3], ppu, 4.0e12, max, &[3, 4, 5]);
                    results.push((n, flatten(&f), f.lod_order.clone()));
                }
                assert!(results[0].0 > 0);
                for r in &results[1..] {
                    assert_eq!(r, &results[0], "max {max}");
                }
            }
        }
    }

    #[test]
    fn lod_switches_cross_fade_with_complementary_codes() {
        let (mut f, _, _) = make_belt(4000, 9);
        f.set_lod_blend(1.25, u32::MAX);
        let eye = [2.0e5, 0.0, 0.0];
        let fwd = [0.0, 0.0, 1.0];
        let n = f.cull_field(eye, fwd, [0.0; 3], ppu(), 1.0e14, 1_000_000, &[]);
        assert!(n > 0);
        // Every faded entry has its partner one level coarser, the two shares adding to one.
        let mut faded = 0;
        for l in 0..LOD_COUNT - 1 {
            for &v in f.indices(l) {
                // The finer level's entry, coming in (an entry over 128 is a partner going out).
                let code = v >> FADE_SHIFT;
                if code == 0 || code >= 128 {
                    continue;
                }
                faded += 1;
                let partner = (v & INDEX_MASK) | (128 + code) << FADE_SHIFT;
                assert!(f.indices(l + 1).contains(&partner));
            }
        }
        assert!(faded > 0);
        // Without the band the same rocks are listed once each.
        let mut listed = f.indices(0).len();
        for l in 1..LOD_COUNT {
            listed += f.indices(l).len();
        }
        f.set_lod_blend(1.0, u32::MAX);
        let m = f.cull_field(eye, fwd, [0.0; 3], ppu(), 1.0e14, 1_000_000, &[]);
        assert_eq!(m + faded, listed);
        assert!((0..LOD_COUNT).all(|l| f.indices(l).iter().all(|&v| v >> FADE_SHIFT == 0)));
    }

    #[test]
    fn lod_count_skips_missing_levels() {
        let (mut f, _, _) = make_belt(5_000, 3);
        f.lod_count = 3;
        f.cull_field(
            [0.0; 3],
            [0.0, 0.0, -1.0],
            [0.0; 3],
            ppu(),
            4.0e12,
            100_000,
            &[],
        );
        for l in 3..LOD_COUNT {
            assert!(f.indices(l).is_empty());
        }
    }
}
