//! Bulk culler for static instance fields (asteroid belts and rings).
//!
//! This is the per-frame work that used to be a serial Lua loop in
//! `AsteroidBeltRenderer` (see `doc/engine/parallel-recording.md`, D1).
//! The field is partitioned into angular chunks at generation time. Per
//! frame each chunk is culled by its centroid (render distance, view cone),
//! then each asteroid is LOD-selected by projected screen size (sub-pixel
//! asteroids are dropped) and its index appended to a per-LOD list. The
//! lists are drawn with `DrawInstancedIndices` (texture-fetch instancing).
//!
//! Precision: positions are kept in `f64`, and each instance goes to the GPU
//! with its position relative to the eye, subtracted here in `f64`
//! (`InstanceItem`). A belt round a star sits ~1e7 game units out, where an
//! `f32` steps by a whole unit: composed on the GPU (belt origin minus eye,
//! plus the rock's place in the belt, both ~1e7), the rocks near the camera
//! jumped by those steps as it moved.
//!
//! All distance and LOD comparisons are done in `f64`, over the same
//! expressions in the same order as the Lua loop, so the LOD choices are
//! bit-identical to it.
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

/// One instance of a draw: its index into the static data texture and its
/// position relative to the eye (attribute locations 10 and 11).
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct InstanceItem {
    pub index: u32,
    pub rel: [f32; 3],
}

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
    render_dist_sq: f64,
    lod_count: usize,
    /// Squared-size factor of the LOD cross-fade band (1: none).
    lod_blend: f64,
    /// Bit `l`: levels `l` and `l + 1` have different meshes.
    blend_mask: u32,
}

/// One chunk's survivors, in iteration order: asteroid index, its position
/// relative to the eye and its LOD.
#[derive(Default)]
struct ChunkOut {
    index: Vec<u32>,
    rel: Vec<[f32; 3]>,
    lod: Vec<u8>,
}

/// The immutable, shared part of the field.
struct FieldData {
    pos: Vec<[f64; 3]>,
    scales: Vec<f32>,
    /// `chunks + 1` prefix offsets into `chunk_indices`.
    chunk_offsets: Vec<u32>,
    /// Asteroid indices (0-based), grouped by chunk.
    chunk_indices: Vec<u32>,
    chunk_centroids: Vec<[f64; 3]>,
    /// Per chunk: how far its farthest rock reaches from the centroid (the
    /// rock's scale included): the chunk's bounding sphere.
    chunk_radius: Vec<f64>,
}

impl FieldData {
    fn chunk_count(&self) -> usize {
        self.chunk_centroids.len()
    }

    /// Whether any of chunk `c` can be seen, and if so how near its bounding
    /// sphere comes to the eye (the key the draw budget is spent in).
    ///
    /// A chunk is an angular sector of a ring or belt, far larger than the
    /// view of it from inside: tested by its centroid alone, a chunk whose
    /// centre fell behind the camera vanished with the rocks right in front
    /// of it. Only a chunk wholly behind the eye, or wholly beyond the
    /// render distance, is skipped.
    fn chunk_near(&self, c: usize, p: &CullParams) -> Option<f64> {
        if self.chunk_offsets[c] == self.chunk_offsets[c + 1] {
            return None;
        }
        let cen = self.chunk_centroids[c];
        let r = self.chunk_radius[c];
        let rcx = p.origin[0] + cen[0] - p.eye[0];
        let rcy = p.origin[1] + cen[1] - p.eye[1];
        let rcz = p.origin[2] + cen[2] - p.eye[2];
        let dist = (rcx * rcx + rcy * rcy + rcz * rcz).sqrt();
        let near = (dist - r).max(0.0);
        if near * near > p.render_dist_sq {
            return None;
        }
        if p.fwd_len_sq > 1e-9 {
            let ahead = (rcx * p.fwd[0] + rcy * p.fwd[1] + rcz * p.fwd[2]) / p.fwd_len_sq.sqrt();
            if ahead < -r {
                return None;
            }
        }
        Some(near)
    }

    /// The chunks in view, nearest first (ties by index): the order the
    /// draw budget is spent in, so a cap drops the farthest rocks, never
    /// near ones that happen to sit in a high-numbered chunk.
    fn chunk_order(&self, p: &CullParams, order: &mut Vec<usize>) {
        let mut keyed: Vec<(f64, usize)> = (0..self.chunk_count())
            .filter_map(|c| self.chunk_near(c, p).map(|k| (k, c)))
            .collect();
        keyed.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        order.clear();
        order.extend(keyed.into_iter().map(|(_, c)| c));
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
        out.rel.clear();
        out.lod.clear();
        let begin = self.chunk_offsets[c] as usize;
        let end = self.chunk_offsets[c + 1] as usize;
        if begin == end || limit == 0 || self.chunk_near(c, p).is_none() {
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
            let rx = p.origin[0] + q[0] - p.eye[0];
            let ry = p.origin[1] + q[1] - p.eye[1];
            let rz = p.origin[2] + q[2] - p.eye[2];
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
                let rel = [rx as f32, ry as f32, rz as f32];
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
                    out.rel.push(rel);
                    out.lod.push(li as u8);
                    out.index.push(i | (128 + code) << FADE_SHIFT);
                    out.rel.push(rel);
                    out.lod.push((li + 1) as u8);
                } else {
                    out.index.push(i);
                    out.rel.push(rel);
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
    if let Some((n, p)) = slot.as_ref()
        && *n == workers
    {
        return Some(p.clone());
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
    /// The chunks in view this cull, nearest first.
    order: Vec<usize>,
    spawned: Vec<u8>,
    /// Spawned indices for the next FFI `Cull`, set by `SetSpawned`.
    pending_spawned: Vec<u32>,
    /// Merged, capped result: the instances per LOD.
    lists: [Vec<InstanceItem>; LOD_COUNT],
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
        pos: &[f64],
        scales: &[f32],
        chunk_offsets: &[u32],
        chunk_indices: &[u32],
        chunk_centroids: &[f64],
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
        let pos: Vec<[f64; 3]> = pos[..n * 3]
            .as_chunks::<3>()
            .0
            .iter()
            .map(|v| [v[0], v[1], v[2]])
            .collect();
        let chunk_centroids: Vec<[f64; 3]> = chunk_centroids[..chunks * 3]
            .as_chunks::<3>()
            .0
            .iter()
            .map(|v| [v[0], v[1], v[2]])
            .collect();
        let chunk_radius = (0..chunks)
            .map(|c| {
                let cen = chunk_centroids[c];
                let (b, e) = (chunk_offsets[c] as usize, chunk_offsets[c + 1] as usize);
                chunk_indices[b..e].iter().fold(0.0f64, |r, &i| {
                    let q = pos[i as usize];
                    let d = ((q[0] - cen[0]).powi(2)
                        + (q[1] - cen[1]).powi(2)
                        + (q[2] - cen[2]).powi(2))
                    .sqrt();
                    r.max(d + f64::from(scales[i as usize]))
                })
            })
            .collect();
        Self {
            data: FieldData {
                pos,
                scales: scales.to_vec(),
                chunk_offsets: chunk_offsets.to_vec(),
                chunk_indices: chunk_indices.to_vec(),
                chunk_centroids,
                chunk_radius,
            },
            outs: (0..chunks).map(|_| ChunkOut::default()).collect(),
            order: Vec::with_capacity(chunks),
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
            render_dist_sq,
            lod_count: self.lod_count,
            lod_blend: self.lod_blend,
            blend_mask: self.blend_mask,
        };
        for &s in spawned {
            if let Some(f) = self.spawned.get_mut(s as usize) {
                *f = 1;
            }
        }

        self.data.chunk_order(&p, &mut self.order);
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
                for out in &mut self.outs {
                    out.index.clear();
                    out.rel.clear();
                    out.lod.clear();
                }
                let mut drawn = 0usize;
                for &c in &self.order {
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

        // Join: nearest chunk first, first `max_drawn` survivors.
        for l in &mut self.lists {
            l.clear();
        }
        self.lod_order.clear();
        let mut remaining = max_drawn;
        for &c in &self.order {
            let out = &self.outs[c];
            let take = out.index.len().min(remaining);
            for k in 0..take {
                let lod = out.lod[k] as usize;
                if self.lists[lod].is_empty() {
                    self.lod_order.push(lod as u8);
                }
                self.lists[lod].push(InstanceItem {
                    index: out.index[k],
                    rel: out.rel[k],
                });
            }
            remaining -= take;
            if remaining == 0 {
                break;
            }
        }
        max_drawn - remaining
    }

    /// The instances of LOD `lod` after the last cull.
    pub fn items(&self, lod: usize) -> &[InstanceItem] {
        self.lists.get(lod).map_or(&[], |l| l.as_slice())
    }

    /// The asteroid indices of LOD `lod` after the last cull.
    #[cfg(test)]
    fn indices(&self, lod: usize) -> Vec<u32> {
        self.items(lod).iter().map(|it| it.index).collect()
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl InstanceField {
    /// `pos` is `x, y, z` per asteroid, `chunk_offsets` the `chunks + 1`
    /// prefix offsets into `chunk_indices` (0-based asteroid indices),
    /// `chunk_centroids` is `x, y, z` per chunk. Copied.
    #[bind(name = "Create")]
    pub fn create(
        pos: &[f64],
        scales: &[f32],
        chunk_offsets: &[u32],
        chunk_indices: &[u32],
        chunk_centroids: &[f64],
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
    /// threshold in pixels (1 or less: none), for levels whose bit is set in `mask`.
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
        self.items(lod as usize).len() as u32
    }

    /// Number of LODs that had instances in the last cull.
    pub fn get_lod_order_len(&self) -> u32 {
        self.lod_order.len() as u32
    }

    /// The `k`th LOD (0-based) by first appearance in the last cull.
    pub fn get_lod_order(&self, k: u32) -> u32 {
        self.lod_order.get(k as usize).copied().unwrap_or(0) as u32
    }

    /// Record the instanced draw of LOD `lod` with `mesh`. The instances
    /// are copied into the vertex ring on the calling thread.
    pub fn draw(&self, pass: &RenderPass, r: &mut Renderer, lod: u32, mesh: &mut Mesh) {
        let list = self.items(lod as usize);
        if !list.is_empty() {
            pass.draw_instanced_items(r, mesh, list);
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
    /// angle (positions as the generator makes them, in f64).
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
        let flat: Vec<f64> = pos.iter().flat_map(|p| p.map(f64::from)).collect();
        let cent: Vec<f64> = cent.iter().map(|&c| f64::from(c)).collect();
        let f = InstanceField::new(&flat, &scales, &offsets, &indices, &cent);
        (f, pos, scales)
    }

    /// The Lua loop, written the plain way (chunk order = field order).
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
        // Chunks whose bounding sphere is in reach and not wholly behind
        // the eye, nearest surface first
        let mut chunks = Vec::new();
        for c in 0..d.chunk_count() {
            let (b, e) = (d.chunk_offsets[c] as usize, d.chunk_offsets[c + 1] as usize);
            if b == e {
                continue;
            }
            let ce = d.chunk_centroids[c];
            let rad = d.chunk_radius[c];
            let r = [
                origin[0] + ce[0] - eye[0],
                origin[1] + ce[1] - eye[1],
                origin[2] + ce[2] - eye[2],
            ];
            let near = ((r[0] * r[0] + r[1] * r[1] + r[2] * r[2]).sqrt() - rad).max(0.0);
            if near * near > dist_sq {
                continue;
            }
            if fl > 1e-9 && (r[0] * fwd[0] + r[1] * fwd[1] + r[2] * fwd[2]) / fl.sqrt() < -rad {
                continue;
            }
            chunks.push((near, c));
        }
        chunks.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        'chunks: for (_, c) in chunks {
            let (b, e) = (d.chunk_offsets[c] as usize, d.chunk_offsets[c + 1] as usize);
            for &i in &d.chunk_indices[b..e] {
                if out.len() >= max {
                    break 'chunks;
                }
                if spawned.contains(&i) {
                    continue;
                }
                let q = d.pos[i as usize];
                let rx = origin[0] + q[0] - eye[0];
                let ry = origin[1] + q[1] - eye[1];
                let rz = origin[2] + q[2] - eye[2];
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

    /// Far out (a belt ~1e7 units from the system's centre, as round a
    /// star), each instance's place relative to the eye is exact to well
    /// under a metre (1e-4 units), and moves smoothly as the eye does.
    #[test]
    fn relative_positions_are_exact_far_out() {
        let origin = [1.5e7, -2.0e5, 3.0e6];
        let pos = [2.0e5f64, 1234.5678, -9.0e4];
        let mut f = InstanceField::new(&pos, &[50.0], &[0, 1], &[0], &pos);
        for step in 0..50 {
            let t = step as f64 * 0.0137;
            let eye = [
                origin[0] + pos[0] - 300.0 + t,
                origin[1] + pos[1] + 40.0,
                origin[2] + pos[2] - 5.0 - t,
            ];
            let n = f.cull_field(eye, [0.0; 3], origin, ppu(), 1.0e14, 10, &[]);
            assert_eq!(n, 1);
            let it = (0..LOD_COUNT)
                .flat_map(|l| f.items(l).to_vec())
                .next()
                .unwrap();
            let want = [300.0 - t, -40.0, 5.0 + t];
            for k in 0..3 {
                assert!(
                    (f64::from(it.rel[k]) - want[k]).abs() < 1e-4,
                    "{k}: {:?}",
                    it.rel
                );
            }
        }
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

#[cfg(test)]
mod chunk_view_tests {
    use super::*;

    /// A long chunk seen from inside, centroid behind the eye: its rocks in
    /// front are still drawn (the old centroid test dropped the lot).
    #[test]
    fn chunk_with_centroid_behind_still_draws_rocks_ahead() {
        // Rocks strung along -z..+z; eye near the +z end looking +z
        let pos: Vec<f64> = (0..21)
            .flat_map(|k| [0.0, 0.0, (k as f64 - 10.0) * 100.0])
            .collect();
        let scales = vec![20.0f32; 21];
        let idx: Vec<u32> = (0..21).collect();
        let mut f = InstanceField::new(&pos, &scales, &[0, 21], &idx, &[0.0, 0.0, 0.0]);
        let n = f.cull_field(
            [0.0, 0.0, 800.0],
            [0.0, 0.0, 1.0],
            [0.0; 3],
            1.0e6,
            1.0e12,
            100,
            &[],
        );
        assert!(n >= 2, "rocks ahead of the eye drawn, got {n}");
    }

    /// With a cap, the nearest chunk's rocks win over a farther chunk's,
    /// whatever their chunk numbers.
    #[test]
    fn cap_keeps_the_nearest_chunk() {
        // Chunk 0 far away, chunk 1 near the eye
        let pos = [0.0, 0.0, -5000.0, 0.0, 0.0, -100.0];
        let mut f = InstanceField::new(&pos, &[50.0, 50.0], &[0, 1, 2], &[0, 1], &pos);
        let n = f.cull_field([0.0; 3], [0.0, 0.0, -1.0], [0.0; 3], 1.0e6, 1.0e12, 1, &[]);
        assert_eq!(n, 1);
        let drawn: Vec<u32> = (0..LOD_COUNT).flat_map(|l| f.indices(l).to_vec()).collect();
        assert_eq!(drawn, vec![1]);
    }
}
