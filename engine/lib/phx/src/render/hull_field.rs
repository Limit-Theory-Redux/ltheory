use glam::Vec3;

use super::Mesh;

/// A hull's distance field: a coarse 3D grid round a mesh, each cell the
/// signed distance from it to the hull (negative inside), in the hull's
/// radius, and the hull's outward normal there (the field's gradient).
///
/// Built in three passes over the grid, never point against triangle: the
/// hull's surface is marked by sampling each triangle at a little under a
/// cell's spacing; the outside is flooded from the grid's faces, so what it
/// doesn't reach is inside; then two chamfer sweeps (forward and back, 26
/// neighbours) spread the distance from the surface cells. Mesh space
/// throughout.
///
/// The grid has `cells_across` cells across the hull's widest side and keeps
/// its cells square along the hull, up to `max_along`; round the hull's box it
/// leaves `margin_side` of the hull's radius beside it, `margin_front` ahead of
/// its nose (-z) and `margin_back` behind it (+z).
pub struct HullField {
    nx: i32,
    ny: i32,
    nz: i32,
    lo: Vec3,
    hi: Vec3,
    radius: f32,
    middle: f32,
    length: f32,
    center_x: f32,
    center_y: f32,
    /// 4 bytes a cell, x fastest: the normal (rgb, 0..255 for -1..1) and the
    /// distance (a, `low` .. `low + span` radii).
    cells: Vec<u8>,
}

#[luajit_ffi_gen::luajit_ffi]
impl HullField {
    /// The field of `mesh`, its distances held from `low` to `low + span`
    /// radii; none for a mesh with nothing in it.
    #[allow(clippy::too_many_arguments)]
    pub fn bake(
        mesh: &Mesh,
        cells_across: i32,
        max_along: i32,
        margin_side: f32,
        margin_front: f32,
        margin_back: f32,
        low: f32,
        span: f32,
    ) -> Option<HullField> {
        let vertices = mesh.get_vertex_data();
        let indices = mesh.get_index_data();
        Self::build(
            &vertices.iter().map(|v| v.p).collect::<Vec<_>>(),
            &indices,
            cells_across,
            max_along,
            [margin_side, margin_front, margin_back],
            low,
            span,
        )
    }

    pub fn nx(&self) -> i32 {
        self.nx
    }

    pub fn ny(&self) -> i32 {
        self.ny
    }

    pub fn nz(&self) -> i32 {
        self.nz
    }

    /// The grid's near corner, mesh space.
    pub fn lo(&self) -> Vec3 {
        self.lo
    }

    /// The grid's far corner, whole cells from its near one.
    pub fn hi(&self) -> Vec3 {
        self.hi
    }

    /// Half the hull's widest side.
    pub fn radius(&self) -> f32 {
        self.radius
    }

    /// The hull's middle along z.
    pub fn middle(&self) -> f32 {
        self.middle
    }

    /// Half the hull's length along z.
    pub fn length(&self) -> f32 {
        self.length
    }

    /// The hull's middle along x.
    pub fn center_x(&self) -> f32 {
        self.center_x
    }

    /// The hull's middle along y.
    pub fn center_y(&self) -> f32 {
        self.center_y
    }

    /// Copies the cells into a slot of a larger RGBA8 grid `dst` (`width` by
    /// `height` cells a layer, x fastest) whose corner is cell (`x`, `y`, 0)
    /// and which is `sx` by `sy` by `sz` cells; the slot's cells beyond the
    /// field read as far from any hull.
    #[allow(clippy::too_many_arguments)]
    pub fn write_slot(
        &self,
        dst: &mut [u8],
        width: i32,
        height: i32,
        x: i32,
        y: i32,
        sx: i32,
        sy: i32,
        sz: i32,
    ) {
        let (w, h) = (width as usize, height as usize);
        for k in 0..sz.max(0) as usize {
            for j in 0..sy.max(0) as usize {
                let row = ((k * h) + y as usize + j) * w + x as usize;
                for i in 0..sx.max(0) as usize {
                    let d = (row + i) * 4;
                    if d + 4 > dst.len() {
                        return;
                    }
                    let inside =
                        (i as i32) < self.nx && (j as i32) < self.ny && (k as i32) < self.nz;
                    if inside {
                        let c = ((k * self.ny as usize + j) * self.nx as usize + i) * 4;
                        dst[d..d + 4].copy_from_slice(&self.cells[c..c + 4]);
                    } else {
                        dst[d..d + 4].copy_from_slice(&[128, 128, 128, 255]);
                    }
                }
            }
        }
    }
}

impl HullField {
    fn build(
        positions: &[Vec3],
        indices: &[i32],
        cells_across: i32,
        max_along: i32,
        margins: [f32; 3],
        low: f32,
        span: f32,
    ) -> Option<HullField> {
        if positions.is_empty() {
            return None;
        }
        let (mut lo, mut hi) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
        for p in positions {
            lo = lo.min(*p);
            hi = hi.max(*p);
        }
        let radius = (hi.x - lo.x).max(hi.y - lo.y) * 0.5;
        if radius <= 0.0 {
            return None;
        }
        let middle = (lo.z + hi.z) * 0.5;
        let length = (hi.z - lo.z) * 0.5;
        let center_x = (lo.x + hi.x) * 0.5;
        let center_y = (lo.y + hi.y) * 0.5;
        let [side, front, back] = margins;
        lo -= Vec3::new(side * radius, side * radius, front * radius);
        hi += Vec3::new(side * radius, side * radius, back * radius);
        let cell = (hi.x - lo.x).max(hi.y - lo.y) / cells_across.max(1) as f32;
        let nx = (((hi.x - lo.x) / cell).ceil() as i32).max(2);
        let ny = (((hi.y - lo.y) / cell).ceil() as i32).max(2);
        let nz = (((hi.z - lo.z) / cell).ceil() as i32).min(max_along).max(2);
        let cz = (hi.z - lo.z) / nz as f32;
        let (ux, uy, uz) = (nx as usize, ny as usize, nz as usize);
        let n = ux * uy * uz;
        let at = |i: usize, j: usize, k: usize| i + ux * (j + uy * k);

        // 1: the surface. 0 unknown, 1 surface, 2 outside.
        let mut state = vec![0u8; n];
        let step = 0.7 * cell.min(cz);
        let mut mark = |p: Vec3| {
            let i = ((p.x - lo.x) / cell).floor();
            let j = ((p.y - lo.y) / cell).floor();
            let k = ((p.z - lo.z) / cz).floor();
            if i >= 0.0
                && j >= 0.0
                && k >= 0.0
                && (i as i32) < nx
                && (j as i32) < ny
                && (k as i32) < nz
            {
                state[at(i as usize, j as usize, k as usize)] = 1;
            }
        };
        let vertex = |i: i32| positions.get(i as usize).copied();
        for tri in indices.chunks_exact(3) {
            let (Some(a), Some(b), Some(c)) = (vertex(tri[0]), vertex(tri[1]), vertex(tri[2]))
            else {
                continue;
            };
            let (u, v) = (b - a, c - a);
            let m = (u.length().max(v.length()) / step).ceil().max(1.0) as i32;
            for p in 0..=m {
                for q in 0..=(m - p) {
                    mark(a + u * (p as f32 / m as f32) + v * (q as f32 / m as f32));
                }
            }
        }

        // 2: the outside, flooded from the grid's faces.
        let mut queue: Vec<usize> = Vec::with_capacity(n);
        let seed = |state: &mut [u8], queue: &mut Vec<usize>, id: usize| {
            if state[id] == 0 {
                state[id] = 2;
                queue.push(id);
            }
        };
        for i in 0..ux {
            for j in 0..uy {
                seed(&mut state, &mut queue, at(i, j, 0));
                seed(&mut state, &mut queue, at(i, j, uz - 1));
            }
            for k in 0..uz {
                seed(&mut state, &mut queue, at(i, 0, k));
                seed(&mut state, &mut queue, at(i, uy - 1, k));
            }
        }
        for j in 0..uy {
            for k in 0..uz {
                seed(&mut state, &mut queue, at(0, j, k));
                seed(&mut state, &mut queue, at(ux - 1, j, k));
            }
        }
        let mut head = 0;
        while head < queue.len() {
            let id = queue[head];
            head += 1;
            let (i, j, k) = (id % ux, (id / ux) % uy, id / (ux * uy));
            if i > 0 {
                seed(&mut state, &mut queue, id - 1);
            }
            if i + 1 < ux {
                seed(&mut state, &mut queue, id + 1);
            }
            if j > 0 {
                seed(&mut state, &mut queue, id - ux);
            }
            if j + 1 < uy {
                seed(&mut state, &mut queue, id + ux);
            }
            if k > 0 {
                seed(&mut state, &mut queue, id - ux * uy);
            }
            if k + 1 < uz {
                seed(&mut state, &mut queue, id + ux * uy);
            }
        }

        // 3: the distance from the surface, two chamfer sweeps over the 26
        // neighbours: forward, each cell from the 13 before it (lower z, then
        // lower y, then lower x); back, from the 13 after it.
        let mut dist: Vec<f32> = state
            .iter()
            .map(|&s| if s == 1 { 0.0 } else { 1e9 })
            .collect();
        let mut offsets = Vec::with_capacity(13);
        for dk in -1i32..=1 {
            for dj in -1i32..=1 {
                for di in -1i32..=1 {
                    if dk < 0 || (dk == 0 && (dj < 0 || (dj == 0 && di < 0))) {
                        let w = ((di as f32 * cell).powi(2)
                            + (dj as f32 * cell).powi(2)
                            + (dk as f32 * cz).powi(2))
                        .sqrt();
                        offsets.push((di, dj, dk, w));
                    }
                }
            }
        }
        for sign in [1i32, -1] {
            let range = |count: i32| -> Vec<i32> {
                if sign > 0 {
                    (0..count).collect()
                } else {
                    (0..count).rev().collect()
                }
            };
            for k in range(nz) {
                for j in range(ny) {
                    for i in range(nx) {
                        let id = at(i as usize, j as usize, k as usize);
                        let mut best = dist[id];
                        for &(di, dj, dk, w) in &offsets {
                            let (ii, jj, kk) = (i + sign * di, j + sign * dj, k + sign * dk);
                            if ii >= 0 && ii < nx && jj >= 0 && jj < ny && kk >= 0 && kk < nz {
                                let d = dist[at(ii as usize, jj as usize, kk as usize)] + w;
                                if d < best {
                                    best = d;
                                }
                            }
                        }
                        dist[id] = best;
                    }
                }
            }
        }

        // Signed, in the hull's radius; the inside is what the flood never
        // reached.
        for (d, &s) in dist.iter_mut().zip(&state) {
            *d /= radius;
            if s == 0 {
                *d = -*d;
            }
        }
        // Into cells: the normal (the gradient, by central differences, a
        // cell's size apart) and the distance.
        let byte = |v: f32| (v * 255.0 + 0.5).floor().clamp(0.0, 255.0) as u8;
        let mut cells = vec![0u8; n * 4];
        for k in 0..uz {
            for j in 0..uy {
                for i in 0..ux {
                    let id = at(i, j, k);
                    let g = Vec3::new(
                        (dist[at((i + 1).min(ux - 1), j, k)] - dist[at(i.saturating_sub(1), j, k)])
                            / cell,
                        (dist[at(i, (j + 1).min(uy - 1), k)] - dist[at(i, j.saturating_sub(1), k)])
                            / cell,
                        (dist[at(i, j, (k + 1).min(uz - 1))] - dist[at(i, j, k.saturating_sub(1))])
                            / cz,
                    );
                    let g = if g.length() > 1e-9 { g.normalize() } else { g };
                    let c = id * 4;
                    cells[c] = byte(g.x * 0.5 + 0.5);
                    cells[c + 1] = byte(g.y * 0.5 + 0.5);
                    cells[c + 2] = byte(g.z * 0.5 + 0.5);
                    cells[c + 3] = byte((dist[id] - low) / span);
                }
            }
        }

        Some(HullField {
            nx,
            ny,
            nz,
            lo,
            hi: Vec3::new(lo.x + nx as f32 * cell, lo.y + ny as f32 * cell, hi.z),
            radius,
            middle,
            length,
            center_x,
            center_y,
            cells,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A unit cube's field: negative at its middle, positive at the grid's
    /// edge, and the normal beside a face points out of it.
    #[test]
    fn cube_field_is_signed_and_points_out() {
        let p = |x: f32, y: f32, z: f32| Vec3::new(x, y, z);
        let positions = vec![
            p(-1., -1., -1.),
            p(1., -1., -1.),
            p(1., 1., -1.),
            p(-1., 1., -1.),
            p(-1., -1., 1.),
            p(1., -1., 1.),
            p(1., 1., 1.),
            p(-1., 1., 1.),
        ];
        let quads = [
            [0, 1, 2, 3],
            [4, 5, 6, 7],
            [0, 1, 5, 4],
            [3, 2, 6, 7],
            [0, 3, 7, 4],
            [1, 2, 6, 5],
        ];
        let indices: Vec<i32> = quads
            .iter()
            .flat_map(|q| [q[0], q[1], q[2], q[0], q[2], q[3]])
            .collect();
        let f = HullField::build(&positions, &indices, 16, 56, [1.6, 1.2, 2.4], -1.0, 5.0).unwrap();
        let cell = |i: i32, j: i32, k: i32| {
            let c = (((k * f.ny + j) * f.nx + i) * 4) as usize;
            [f.cells[c], f.cells[c + 1], f.cells[c + 2], f.cells[c + 3]]
        };
        let to_cell = |v: Vec3| {
            ((v - f.lo) / (f.hi - f.lo) * Vec3::new(f.nx as f32, f.ny as f32, f.nz as f32))
                .as_ivec3()
        };
        let mid = to_cell(Vec3::ZERO);
        assert!(-1.0 + cell(mid.x, mid.y, mid.z)[3] as f32 / 255.0 * 5.0 < 0.0);
        assert!(-1.0 + cell(0, 0, 0)[3] as f32 / 255.0 * 5.0 > 1.0);
        let beside = to_cell(Vec3::new(1.6, 0.0, 0.0));
        assert!(cell(beside.x, beside.y, beside.z)[0] > 200);
    }
}
