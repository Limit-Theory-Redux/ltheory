use std::cmp::Ordering;
use std::collections::BinaryHeap;

use glam::{DVec3, Vec2, Vec3};
use rustc_hash::FxHashMap;

use super::{Mesh, Vertex};

/// Symmetric 4x4 error quadric matrix stored as 10 upper-triangular `f64` values.
#[derive(Copy, Clone, Default)]
struct Quadric {
    a00: f64,
    a01: f64,
    a02: f64,
    a03: f64,
    a11: f64,
    a12: f64,
    a13: f64,
    a22: f64,
    a23: f64,
    a33: f64,
}

impl Quadric {
    fn from_plane(n: DVec3, d: f64, weight: f64) -> Self {
        Self {
            a00: weight * n.x * n.x,
            a01: weight * n.x * n.y,
            a02: weight * n.x * n.z,
            a03: weight * n.x * d,
            a11: weight * n.y * n.y,
            a12: weight * n.y * n.z,
            a13: weight * n.y * d,
            a22: weight * n.z * n.z,
            a23: weight * n.z * d,
            a33: weight * d * d,
        }
    }

    fn add(self, o: Self) -> Self {
        Self {
            a00: self.a00 + o.a00,
            a01: self.a01 + o.a01,
            a02: self.a02 + o.a02,
            a03: self.a03 + o.a03,
            a11: self.a11 + o.a11,
            a12: self.a12 + o.a12,
            a13: self.a13 + o.a13,
            a22: self.a22 + o.a22,
            a23: self.a23 + o.a23,
            a33: self.a33 + o.a33,
        }
    }

    fn evaluate(&self, p: DVec3) -> f64 {
        let x = p.x;
        let y = p.y;
        let z = p.z;
        let val = self.a00 * x * x
            + 2.0 * self.a01 * x * y
            + 2.0 * self.a02 * x * z
            + 2.0 * self.a03 * x
            + self.a11 * y * y
            + 2.0 * self.a12 * y * z
            + 2.0 * self.a13 * y
            + self.a22 * z * z
            + 2.0 * self.a23 * z
            + self.a33;
        if val.is_finite() {
            val.max(0.0)
        } else {
            f64::MAX
        }
    }

    /// Solve for the position minimizing `p^T Q p`, falling back to the best of
    /// `{p0, p1, midpoint}` if the 3x3 system is singular or produces an outlier.
    fn optimal_position(&self, p0: DVec3, p1: DVec3) -> (DVec3, f64) {
        let mid = (p0 + p1) * 0.5;
        let edge_len = (p1 - p0).length();

        let mut best_p = p0;
        let mut best_cost = self.evaluate(p0);

        let c1 = self.evaluate(p1);
        if c1 < best_cost {
            best_cost = c1;
            best_p = p1;
        }
        let cm = self.evaluate(mid);
        if cm < best_cost {
            best_cost = cm;
            best_p = mid;
        }

        // Attempt 3x3 solve: A * x = -b
        let c00 = self.a11 * self.a22 - self.a12 * self.a12;
        let c01 = self.a02 * self.a12 - self.a01 * self.a22;
        let c02 = self.a01 * self.a12 - self.a02 * self.a11;
        let det = self.a00 * c00 + self.a01 * c01 + self.a02 * c02;

        if det.abs() > 1e-10 {
            let c11 = self.a00 * self.a22 - self.a02 * self.a02;
            let c12 = self.a01 * self.a02 - self.a00 * self.a12;
            let c22 = self.a00 * self.a11 - self.a01 * self.a01;

            let inv_det = -1.0 / det;
            let sx = (c00 * self.a03 + c01 * self.a13 + c02 * self.a23) * inv_det;
            let sy = (c01 * self.a03 + c11 * self.a13 + c12 * self.a23) * inv_det;
            let sz = (c02 * self.a03 + c12 * self.a13 + c22 * self.a23) * inv_det;
            let solved = DVec3::new(sx, sy, sz);

            if solved.is_finite() && (solved - mid).length() <= edge_len.max(1e-4) * 2.0 {
                let cs = self.evaluate(solved);
                if cs < best_cost {
                    best_cost = cs;
                    best_p = solved;
                }
            }
        }

        (best_p, best_cost)
    }
}

/// Classify `uv.y` into shader material regimes (matching `metal.glsl` ship
/// surface codes and keeping distinct regimes separated during decimation).
fn uv_y_regime(uv_y: f32) -> i32 {
    if !uv_y.is_finite() {
        0
    } else if uv_y < -2.5 {
        -2
    } else if uv_y < -0.5 {
        -1
    } else if uv_y >= 2.0 {
        2
    } else {
        0
    }
}

#[derive(Copy, Clone)]
struct CornerAttr {
    n: Vec3,
    uv: Vec2,
    is_smooth: bool,
}

struct TopoVert {
    pos: DVec3,
    quadric: Quadric,
    version: u32,
    alive: bool,
    incident_tris: Vec<usize>,
    uv_regime: i32,
}

struct TopoTri {
    verts: [usize; 3],
    corners: [CornerAttr; 3],
    normal: DVec3,
    alive: bool,
}

#[derive(Copy, Clone)]
struct EdgeCandidate {
    u: usize,
    v: usize,
    ver_u: u32,
    ver_v: u32,
    cost: f64,
    target: DVec3,
}

impl PartialEq for EdgeCandidate {
    fn eq(&self, other: &Self) -> bool {
        self.cost == other.cost && self.u == other.u && self.v == other.v
    }
}

impl Eq for EdgeCandidate {}

impl PartialOrd for EdgeCandidate {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for EdgeCandidate {
    fn cmp(&self, other: &Self) -> Ordering {
        // Reversed for min-heap behavior in BinaryHeap.
        other
            .cost
            .total_cmp(&self.cost)
            .then_with(|| other.u.cmp(&self.u))
            .then_with(|| other.v.cmp(&self.v))
    }
}

fn evaluate_edge(verts: &[TopoVert], u: usize, v: usize) -> EdgeCandidate {
    let q = verts[u].quadric.add(verts[v].quadric);
    let (target, mut cost) = q.optimal_position(verts[u].pos, verts[v].pos);

    // Penalize collapses that cross `uv.y` shader/material regimes.
    if verts[u].uv_regime != verts[v].uv_regime {
        let edge_len2 = (verts[v].pos - verts[u].pos).length_squared().max(1e-6);
        cost = cost * 8.0 + edge_len2 * 2.0;
    }

    EdgeCandidate {
        u,
        v,
        ver_u: verts[u].version,
        ver_v: verts[v].version,
        cost,
        target,
    }
}

/// Check that collapsing `u` and `v` to `target` does not invert any surviving
/// incident triangle's normal or collapse it to zero area.
fn collapse_flips_normal(
    verts: &[TopoVert],
    tris: &[TopoTri],
    u: usize,
    v: usize,
    target: DVec3,
) -> bool {
    for &start in &[u, v] {
        for &ti in &verts[start].incident_tris {
            let tri = &tris[ti];
            if !tri.alive {
                continue;
            }
            let has_u = tri.verts.contains(&u);
            let has_v = tri.verts.contains(&v);
            if has_u && has_v {
                // This triangle will be removed by the collapse.
                continue;
            }

            let p0 = if tri.verts[0] == u || tri.verts[0] == v {
                target
            } else {
                verts[tri.verts[0]].pos
            };
            let p1 = if tri.verts[1] == u || tri.verts[1] == v {
                target
            } else {
                verts[tri.verts[1]].pos
            };
            let p2 = if tri.verts[2] == u || tri.verts[2] == v {
                target
            } else {
                verts[tri.verts[2]].pos
            };

            let cross = (p1 - p0).cross(p2 - p0);
            let len = cross.length();
            if len <= 1e-12 {
                return true;
            }
            let new_n = cross / len;
            if new_n.dot(tri.normal) < 0.2 {
                return true;
            }
        }
    }
    false
}

/// Build a deep copy of `mesh` (independent vertex/index buffers).
fn copy_mesh(mesh: &Mesh) -> Mesh {
    let src_v = mesh.get_vertex_data();
    let src_i = mesh.get_index_data();
    let mut out = Mesh::new();
    out.reserve_vertex_data(src_v.len() as i32);
    out.reserve_index_data(src_i.len() as i32);
    for v in src_v.iter() {
        out.add_vertex(v.p.x, v.p.y, v.p.z, v.n.x, v.n.y, v.n.z, v.uv.x, v.uv.y);
    }
    for &idx in src_i.iter() {
        out.add_index(idx);
    }
    out
}

/// Simplify `mesh` using area-weighted Quadric Error Metrics (QEM) edge
/// collapse down to approximately `target_ratio` of its original triangle count.
///
/// Welds coincident positions into topological clusters so hard-surface creases
/// collapse without cracks or holes while preserving `uv.x` ambient occlusion,
/// `uv.y` material/beacon regimes, and smooth vs. flat shading normals.
pub fn simplify_mesh(mesh: &Mesh, target_ratio: f32) -> Mesh {
    let src_verts = mesh.get_vertex_data();
    let src_indices = mesh.get_index_data();

    let src_tri_count = src_indices.len() / 3;
    if src_verts.is_empty()
        || src_tri_count < 8
        || !target_ratio.is_finite()
        || target_ratio >= 0.99
    {
        return copy_mesh(mesh);
    }

    let ratio = target_ratio.clamp(0.05, 0.99);

    // 1. Compute bounding box to scale position welding epsilon.
    let mut bmin = DVec3::splat(f64::MAX);
    let mut bmax = DVec3::splat(f64::MIN);
    for v in src_verts.iter() {
        let p = v.p.as_dvec3();
        if p.is_finite() {
            bmin = bmin.min(p);
            bmax = bmax.max(p);
        }
    }
    let diag = (bmax - bmin).length();
    if !diag.is_finite() || diag <= 1e-7 {
        return copy_mesh(mesh);
    }
    let weld_eps = (diag * 1e-4).max(1e-6);
    let inv_eps = 1.0 / weld_eps;

    // 2. Weld vertices by quantized position into topological clusters.
    let mut pos_map: FxHashMap<(i64, i64, i64), usize> =
        FxHashMap::with_capacity_and_hasher(src_verts.len(), Default::default());
    let mut vert_to_topo: Vec<usize> = Vec::with_capacity(src_verts.len());
    let mut topo_pos_sum: Vec<DVec3> = Vec::new();
    let mut topo_pos_count: Vec<u32> = Vec::new();
    let mut topo_regime: Vec<i32> = Vec::new();

    for v in src_verts.iter() {
        let p = v.p.as_dvec3();
        let key = (
            (p.x * inv_eps).round() as i64,
            (p.y * inv_eps).round() as i64,
            (p.z * inv_eps).round() as i64,
        );
        let tid = match pos_map.get(&key) {
            Some(&id) => {
                topo_pos_sum[id] += p;
                topo_pos_count[id] += 1;
                id
            }
            None => {
                let id = topo_pos_sum.len();
                pos_map.insert(key, id);
                topo_pos_sum.push(p);
                topo_pos_count.push(1);
                topo_regime.push(uv_y_regime(v.uv.y));
                id
            }
        };
        vert_to_topo.push(tid);
    }

    let mut verts: Vec<TopoVert> = Vec::with_capacity(topo_pos_sum.len());
    for i in 0..topo_pos_sum.len() {
        verts.push(TopoVert {
            pos: topo_pos_sum[i] / f64::from(topo_pos_count[i]),
            quadric: Quadric::default(),
            version: 0,
            alive: true,
            incident_tris: Vec::new(),
            uv_regime: topo_regime[i],
        });
    }

    // 3. Build topological triangles and accumulate area-weighted face quadrics.
    let mut tris: Vec<TopoTri> = Vec::with_capacity(src_tri_count);
    let mut edge_tri_counts: FxHashMap<(usize, usize), u32> =
        FxHashMap::with_capacity_and_hasher(src_tri_count * 2, Default::default());
    let mut unique_edges: Vec<(usize, usize)> = Vec::with_capacity(src_tri_count * 2);

    for t in 0..src_tri_count {
        let i0 = src_indices[t * 3] as usize;
        let i1 = src_indices[t * 3 + 1] as usize;
        let i2 = src_indices[t * 3 + 2] as usize;
        if i0 >= src_verts.len() || i1 >= src_verts.len() || i2 >= src_verts.len() {
            continue;
        }

        let v0 = vert_to_topo[i0];
        let v1 = vert_to_topo[i1];
        let v2 = vert_to_topo[i2];
        if v0 == v1 || v1 == v2 || v2 == v0 {
            continue;
        }

        let p0 = verts[v0].pos;
        let p1 = verts[v1].pos;
        let p2 = verts[v2].pos;
        let cross = (p1 - p0).cross(p2 - p0);
        let double_area = cross.length();
        if double_area <= 1e-12 {
            continue;
        }
        let n = cross / double_area;
        let area = 0.5 * double_area;
        let d = -n.dot(p0);
        let q = Quadric::from_plane(n, d, area);

        verts[v0].quadric = verts[v0].quadric.add(q);
        verts[v1].quadric = verts[v1].quadric.add(q);
        verts[v2].quadric = verts[v2].quadric.add(q);

        let fn_f32 = n.as_vec3();
        let make_corner = |sv: &Vertex| -> CornerAttr {
            let vn = sv.n.normalize_or_zero();
            // A corner whose vertex normal diverges from the triangle's flat face
            // normal came from a smooth surface (e.g. smooth addPrism / addTorus).
            let is_smooth = vn.length_squared() > 0.25 && vn.dot(fn_f32) < 0.998;
            CornerAttr {
                n: if vn.length_squared() > 0.25 {
                    vn
                } else {
                    fn_f32
                },
                uv: Vec2::new(
                    if sv.uv.x.is_finite() { sv.uv.x } else { 0.85 },
                    if sv.uv.y.is_finite() { sv.uv.y } else { 0.0 },
                ),
                is_smooth,
            }
        };

        let ti = tris.len();
        tris.push(TopoTri {
            verts: [v0, v1, v2],
            corners: [
                make_corner(&src_verts[i0]),
                make_corner(&src_verts[i1]),
                make_corner(&src_verts[i2]),
            ],
            normal: n,
            alive: true,
        });

        verts[v0].incident_tris.push(ti);
        verts[v1].incident_tris.push(ti);
        verts[v2].incident_tris.push(ti);

        for &(a, b) in &[(v0, v1), (v1, v2), (v2, v0)] {
            let edge = if a < b { (a, b) } else { (b, a) };
            let count = edge_tri_counts.entry(edge).or_insert_with(|| {
                unique_edges.push(edge);
                0
            });
            *count += 1;
        }
    }

    let mut active_tris = tris.len();
    let target_tris = ((active_tris as f32) * ratio).round().max(4.0) as usize;
    if active_tris <= target_tris {
        return copy_mesh(mesh);
    }

    // 4. Add perpendicular boundary constraint planes on open mesh borders so
    //    silhouettes and open shells do not shrink or tear.
    for tri in &tris {
        for &(a, b) in &[
            (tri.verts[0], tri.verts[1]),
            (tri.verts[1], tri.verts[2]),
            (tri.verts[2], tri.verts[0]),
        ] {
            let edge = if a < b { (a, b) } else { (b, a) };
            if edge_tri_counts.get(&edge).copied().unwrap_or(0) == 1 {
                let edge_vec = verts[b].pos - verts[a].pos;
                let edge_len = edge_vec.length();
                let bn = edge_vec.cross(tri.normal);
                let bn_len = bn.length();
                if bn_len > 1e-12 {
                    let bn_unit = bn / bn_len;
                    let bd = -bn_unit.dot(verts[a].pos);
                    let bq = Quadric::from_plane(bn_unit, bd, 10.0 * edge_len * edge_len);
                    verts[a].quadric = verts[a].quadric.add(bq);
                    verts[b].quadric = verts[b].quadric.add(bq);
                }
            }
        }
    }

    // 5. Seed min-heap with all unique edges in deterministic order.
    let mut heap: BinaryHeap<EdgeCandidate> = BinaryHeap::with_capacity(unique_edges.len());
    for &(u, v) in &unique_edges {
        heap.push(evaluate_edge(&verts, u, v));
    }

    // Scratch buffer for deduplicating neighbor vertices after each collapse.
    let mut neighbors: Vec<usize> = Vec::new();

    // 6. Iteratively collapse lowest-cost edges until target triangle count is reached.
    while active_tris > target_tris {
        let Some(cand) = heap.pop() else {
            break;
        };

        let u = cand.u;
        let v = cand.v;
        if !verts[u].alive
            || !verts[v].alive
            || cand.ver_u != verts[u].version
            || cand.ver_v != verts[v].version
        {
            continue;
        }

        if collapse_flips_normal(&verts, &tris, u, v, cand.target) {
            continue;
        }

        let old_u = verts[u].pos;
        let old_v = verts[v].pos;
        let edge_vec = old_v - old_u;
        let edge_len2 = edge_vec.length_squared();
        let t_interp = if edge_len2 > 1e-12 {
            ((cand.target - old_u).dot(edge_vec) / edge_len2).clamp(0.0, 1.0) as f32
        } else {
            0.5
        };

        // Compute average corner attributes from removed shared triangles for
        // smooth AO interpolation along the collapsed edge.
        let mut ao_u_sum = 0.0f32;
        let mut ao_u_cnt = 0u32;
        let mut ao_v_sum = 0.0f32;
        let mut ao_v_cnt = 0u32;
        for &ti in &verts[u].incident_tris {
            let tri = &tris[ti];
            if !tri.alive {
                continue;
            }
            for k in 0..3 {
                if tri.verts[k] == u {
                    ao_u_sum += tri.corners[k].uv.x;
                    ao_u_cnt += 1;
                }
            }
        }
        for &ti in &verts[v].incident_tris {
            let tri = &tris[ti];
            if !tri.alive {
                continue;
            }
            for k in 0..3 {
                if tri.verts[k] == v {
                    ao_v_sum += tri.corners[k].uv.x;
                    ao_v_cnt += 1;
                }
            }
        }
        let ao_u = if ao_u_cnt > 0 {
            ao_u_sum / ao_u_cnt as f32
        } else {
            0.85
        };
        let ao_v = if ao_v_cnt > 0 {
            ao_v_sum / ao_v_cnt as f32
        } else {
            ao_u
        };
        let blended_ao =
            (ao_u * (1.0 - t_interp) + ao_v * t_interp).clamp(ao_u.min(ao_v), ao_u.max(ao_v));

        // Perform collapse: merge `v` into `u`.
        verts[u].pos = cand.target;
        verts[u].quadric = verts[u].quadric.add(verts[v].quadric);
        verts[u].version += 1;
        verts[v].alive = false;

        let v_tris = std::mem::take(&mut verts[v].incident_tris);
        for ti in v_tris {
            let tri = &mut tris[ti];
            if !tri.alive {
                continue;
            }
            if tri.verts.contains(&u) {
                tri.alive = false;
                active_tris = active_tris.saturating_sub(1);
                continue;
            }
            for k in 0..3 {
                if tri.verts[k] == v {
                    tri.verts[k] = u;
                    // Blend AO smoothly without letting it drop below the darker endpoint.
                    tri.corners[k].uv.x =
                        (tri.corners[k].uv.x * 0.5 + blended_ao * 0.5).clamp(0.0, 1.0);
                }
            }
            verts[u].incident_tris.push(ti);
        }

        // Recompute normals for surviving triangles incident to `u`, prune dead
        // triangles, and gather unique neighbor vertices for re-evaluation.
        neighbors.clear();
        let mut kept_tris = Vec::with_capacity(verts[u].incident_tris.len());
        for &ti in &verts[u].incident_tris {
            let tri = &mut tris[ti];
            if !tri.alive {
                continue;
            }
            let p0 = verts[tri.verts[0]].pos;
            let p1 = verts[tri.verts[1]].pos;
            let p2 = verts[tri.verts[2]].pos;
            let cross = (p1 - p0).cross(p2 - p0);
            let len = cross.length();
            if len <= 1e-12 {
                tri.alive = false;
                active_tris = active_tris.saturating_sub(1);
                continue;
            }
            tri.normal = cross / len;
            kept_tris.push(ti);
            for &w in &tri.verts {
                if w != u && verts[w].alive {
                    neighbors.push(w);
                }
            }
        }
        verts[u].incident_tris = kept_tris;

        neighbors.sort_unstable();
        neighbors.dedup();
        for &w in &neighbors {
            let (a, b) = if u < w { (u, w) } else { (w, u) };
            heap.push(evaluate_edge(&verts, a, b));
        }
    }

    // 7. Reconstruct a clean indexed `Mesh` from surviving triangles.
    let mut out = Mesh::new();
    out.reserve_index_data((active_tris * 3) as i32);

    // Deduplicate emitted vertices by (topo_id, quantized_normal, quantized_uv).
    type OutVertKey = (usize, i32, i32, i32, i32, i32);
    let mut out_map: FxHashMap<OutVertKey, i32> =
        FxHashMap::with_capacity_and_hasher(active_tris * 2, Default::default());

    for tri in &tris {
        if !tri.alive {
            continue;
        }
        let fn_f32 = tri.normal.as_vec3();
        let mut tri_idx = [0i32; 3];

        for k in 0..3 {
            let vid = tri.verts[k];
            let pos = verts[vid].pos.as_vec3();
            let corner = tri.corners[k];
            let n = if corner.is_smooth {
                let cn = corner.n.normalize_or_zero();
                if cn.length_squared() > 0.25 {
                    cn
                } else {
                    fn_f32
                }
            } else {
                fn_f32
            };
            let uv = corner.uv;
            let key: OutVertKey = (
                vid,
                (n.x * 1000.0).round() as i32,
                (n.y * 1000.0).round() as i32,
                (n.z * 1000.0).round() as i32,
                (uv.x * 1000.0).round() as i32,
                (uv.y * 1000.0).round() as i32,
            );
            let idx = match out_map.get(&key) {
                Some(&existing) => existing,
                None => {
                    let next = out.get_vertex_count();
                    out.add_vertex(pos.x, pos.y, pos.z, n.x, n.y, n.z, uv.x, uv.y);
                    out_map.insert(key, next);
                    next
                }
            };
            tri_idx[k] = idx;
        }

        if tri_idx[0] != tri_idx[1] && tri_idx[1] != tri_idx[2] && tri_idx[2] != tri_idx[0] {
            out.add_tri(tri_idx[0], tri_idx[1], tri_idx[2]);
        }
    }

    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::LodMesh;

    /// Build a smooth indexed UV torus for testing decimation quality.
    fn make_torus(ring_segs: usize, tube_segs: usize, major_r: f32, minor_r: f32) -> Mesh {
        let mut mesh = Mesh::new();
        for i in 0..ring_segs {
            let u = (i as f32 / ring_segs as f32) * std::f32::consts::TAU;
            let (cu, su) = (u.cos(), u.sin());
            for j in 0..tube_segs {
                let v = (j as f32 / tube_segs as f32) * std::f32::consts::TAU;
                let (cv, sv) = (v.cos(), v.sin());
                let px = (major_r + minor_r * cv) * cu;
                let py = minor_r * sv;
                let pz = (major_r + minor_r * cv) * su;
                let n = Vec3::new(cv * cu, sv, cv * su).normalize();
                let ao = (0.85 * (0.90 + 0.14 * n.y)).clamp(0.18, 1.0);
                mesh.add_vertex(px, py, pz, n.x, n.y, n.z, ao, 0.25);
            }
        }
        for i in 0..ring_segs {
            let inext = (i + 1) % ring_segs;
            for j in 0..tube_segs {
                let jnext = (j + 1) % tube_segs;
                let a = (i * tube_segs + j) as i32;
                let b = (i * tube_segs + jnext) as i32;
                let c = (inext * tube_segs + jnext) as i32;
                let d = (inext * tube_segs + j) as i32;
                mesh.add_tri(a, b, c);
                mesh.add_tri(a, c, d);
            }
        }
        mesh
    }

    #[test]
    fn simplifies_torus_and_preserves_ao_and_validity() {
        let torus = make_torus(32, 12, 8.0, 1.0);
        let orig_tris = torus.get_index_count() / 3;
        assert_eq!(orig_tris, 32 * 12 * 2);

        let lod1 = simplify_mesh(&torus, 0.45);
        let lod1_tris = lod1.get_index_count() / 3;
        assert!(
            lod1_tris < orig_tris && lod1_tris <= (orig_tris as f32 * 0.55) as i32,
            "expected LOD1 to reduce triangles significantly: orig={orig_tris}, lod1={lod1_tris}"
        );
        assert!(lod1_tris >= 12);

        // Verify all indices are in bounds, vertices are finite, and uv.x AO did not darken.
        let verts = lod1.get_vertex_data();
        let indices = lod1.get_index_data();
        assert_eq!(indices.len() % 3, 0);
        for &idx in indices.iter() {
            assert!(idx >= 0 && (idx as usize) < verts.len());
        }
        for v in verts.iter() {
            assert!(v.p.is_finite());
            assert!(v.n.is_finite());
            assert!(v.uv.x >= 0.5 && v.uv.x <= 1.0, "unexpected AO: {}", v.uv.x);
        }
    }

    #[test]
    fn simplifies_box_sphere_without_cracks() {
        let sphere = Mesh::new_box_sphere(6);
        let orig_tris = sphere.get_index_count() / 3;
        let simplified = simplify_mesh(&sphere, 0.30);
        let simp_tris = simplified.get_index_count() / 3;

        assert!(simp_tris < orig_tris);
        assert!(simp_tris >= 12);

        // On a closed manifold sphere, every welded edge should have >= 2 incident triangles
        // (no cracks / open boundary holes introduced).
        let verts = simplified.get_vertex_data();
        let indices = simplified.get_index_data();
        let mut edge_counts: FxHashMap<(i64, i64, i64, i64, i64, i64), u32> = FxHashMap::default();
        let quant = |p: Vec3| -> (i64, i64, i64) {
            (
                (p.x * 1e4).round() as i64,
                (p.y * 1e4).round() as i64,
                (p.z * 1e4).round() as i64,
            )
        };
        for tri in indices.as_chunks::<3>().0 {
            let q = [
                quant(verts[tri[0] as usize].p),
                quant(verts[tri[1] as usize].p),
                quant(verts[tri[2] as usize].p),
            ];
            for &(a, b) in &[(q[0], q[1]), (q[1], q[2]), (q[2], q[0])] {
                let key = if a < b {
                    (a.0, a.1, a.2, b.0, b.1, b.2)
                } else {
                    (b.0, b.1, b.2, a.0, a.1, a.2)
                };
                *edge_counts.entry(key).or_insert(0) += 1;
            }
        }
        let open_edges = edge_counts.values().filter(|&&c| c == 1).count();
        assert_eq!(
            open_edges, 0,
            "simplified closed mesh has {open_edges} open crack edges"
        );
    }

    #[test]
    fn lod_mesh_from_mesh_builds_tiers_and_leaves_source_intact() {
        let torus = make_torus(24, 8, 5.0, 0.8);
        let orig_tris = torus.get_index_count() / 3;

        let mut lod = LodMesh::from_mesh(&torus, 15.0, 0.45, 50.0, 0.18);
        assert_eq!(lod.level_count(), 3);

        // Source mesh must remain completely unmodified for physics shapes.
        assert_eq!(torus.get_index_count() / 3, orig_tris);

        let m0 = lod.get(10.0 * 10.0).expect("LOD0");
        let m1 = lod.get(25.0 * 25.0).expect("LOD1");
        let m2 = lod.get(80.0 * 80.0).expect("LOD2");

        let t0 = m0.get_index_count() / 3;
        let t1 = m1.get_index_count() / 3;
        let t2 = m2.get_index_count() / 3;
        assert_eq!(t0, orig_tris);
        assert!(t1 < t0, "expected t1 ({t1}) < t0 ({t0})");
        assert!(t2 < t1, "expected t2 ({t2}) < t1 ({t1})");
    }

    #[test]
    fn tiny_mesh_stays_single_tier() {
        let mut tiny = Mesh::new();
        tiny.add_vertex(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.9, 0.0);
        tiny.add_vertex(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.9, 0.0);
        tiny.add_vertex(0.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.9, 0.0);
        tiny.add_tri(0, 1, 2);

        let mut lod = LodMesh::from_mesh(&tiny, 15.0, 0.45, 50.0, 0.18);
        assert_eq!(lod.level_count(), 1);
        assert!(lod.get(1000.0 * 1000.0).is_some());
    }
}
