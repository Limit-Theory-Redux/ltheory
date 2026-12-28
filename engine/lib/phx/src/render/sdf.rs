use std::sync::mpsc::{Receiver, TryRecvError, channel};

use glam::{IVec3, Vec2, Vec3};

use super::{
    DataFormat, Mesh, PixelFormat, ReadbackTicket, Renderer, Tex3D, TexFormat, Vertex,
    bytes_to_vec, occlusion,
};
use crate::math::saturate;

#[derive(Clone)]
pub struct Sdf {
    size: IVec3,
    data: Vec<Cell>,
}

#[derive(Clone, Default)]
struct Cell {
    pub value: f32,
    pub normal: Vec3,
}

#[luajit_ffi_gen::luajit_ffi(name = "SDF")]
impl Sdf {
    #[bind(name = "Create")]
    pub fn new(sx: i32, sy: i32, sz: i32) -> Self {
        Self {
            size: IVec3::new(sx, sy, sz),
            data: vec![
                Cell {
                    value: 0.0,
                    normal: Vec3::ZERO,
                };
                (sx * sy * sz) as usize
            ],
        }
    }

    #[bind(name = "FromTex3D")]
    pub fn from_tex3d(r: &mut Renderer, tex: &mut Tex3D) -> Self {
        Self {
            size: tex.get_size(),
            data: tex.get_data(r, PixelFormat::RGBA, DataFormat::Float),
        }
    }

    /// The mesh of the surface of the volume `tex` (its first channel), made while the frames go on: the
    /// one `from_tex3d`, `drop_loose(loose)`, `compute_normals` and `to_mesh` make at once.
    pub fn mesh_job(r: &mut Renderer, tex: &Tex3D, loose: f32) -> SdfMeshJob {
        SdfMeshJob {
            size: tex.get_size(),
            loose,
            step: MeshStep::Reading(tex.read_async(r, TexFormat::R32F)),
        }
    }

    pub fn to_mesh(&self) -> Mesh {
        let (vertices, indices) = self.surface();
        Mesh::from_parts(vertices, indices)
    }

    pub fn clear(&mut self, value: f32) {
        for cell in &mut self.data {
            cell.value = value;
        }
    }

    /// Turns each piece of the inside (values up to 0; NaN is outside) that hangs on nothing into open space, when it is
    /// smaller than `share` of the largest piece. Cells that share a face are of one piece. Returns how many
    /// pieces went.
    pub fn drop_loose(&mut self, share: f32) -> i32 {
        let (sx, sy, sz) = (
            self.size.x as usize,
            self.size.y as usize,
            self.size.z as usize,
        );
        // The inside as runs of cells along x (first, one past the last), and where each row's runs begin.
        let solid = |cell: &Cell| cell.value <= 0.0;
        let mut runs: Vec<(usize, usize)> = Vec::new();
        let mut rows = Vec::with_capacity(sy * sz + 1);
        for row in self.data.chunks_exact(sx) {
            rows.push(runs.len());
            let mut x = 0;
            while x < sx {
                if !solid(&row[x]) {
                    x += 1;
                    continue;
                }
                let first = x;
                while x < sx && solid(&row[x]) {
                    x += 1;
                }
                runs.push((first, x));
            }
        }
        rows.push(runs.len());

        // Runs that touch in neighbouring rows are of one piece, named by its first run.
        fn piece_of(of: &mut [usize], mut run: usize) -> usize {
            while of[run] != run {
                of[run] = of[of[run]];
                run = of[run];
            }
            run
        }
        let mut of: Vec<usize> = (0..runs.len()).collect();
        for z in 0..sz {
            for y in 0..sy {
                let row = z * sy + y;
                let before = [(y > 0).then(|| row - 1), (z > 0).then(|| row - sy)];
                for other in before.into_iter().flatten() {
                    let (mut a, mut b) = (rows[row], rows[other]);
                    while a < rows[row + 1] && b < rows[other + 1] {
                        if runs[a].0 < runs[b].1 && runs[b].0 < runs[a].1 {
                            let (pa, pb) = (piece_of(&mut of, a), piece_of(&mut of, b));
                            of[pa.max(pb)] = pa.min(pb);
                        }
                        if runs[a].1 < runs[b].1 {
                            a += 1;
                        } else {
                            b += 1;
                        }
                    }
                }
            }
        }

        let mut cells = vec![0usize; runs.len()];
        for (i, run) in runs.iter().enumerate() {
            cells[piece_of(&mut of, i)] += run.1 - run.0;
        }
        let least = cells.iter().copied().max().unwrap_or(0) as f32 * share;
        let mut dropped = 0;
        for row in 0..sy * sz {
            let here = runs.iter().enumerate();
            for (i, run) in here.take(rows[row + 1]).skip(rows[row]) {
                let piece = piece_of(&mut of, i);
                if cells[piece] as f32 >= least {
                    continue;
                }
                if piece == i {
                    dropped += 1;
                }
                for cell in &mut self.data[row * sx + run.0..row * sx + run.1] {
                    cell.value = (-cell.value).max(f32::MIN_POSITIVE);
                }
            }
        }
        dropped
    }

    pub fn compute_normals(&mut self) {
        let stride = IVec3 {
            x: 1,
            y: self.size.x,
            z: self.size.x * self.size.y,
        };
        for z in 1..self.size.z - 1 {
            for y in 1..self.size.y - 1 {
                for x in 1..self.size.x - 1 {
                    let cell_idx = ((x * stride.x) + (y * stride.y) + (z * stride.z)) as usize;
                    let x0 = &self.data[cell_idx - stride.x as usize];
                    let x1 = &self.data[cell_idx + stride.x as usize];
                    let y0 = &self.data[cell_idx - stride.y as usize];
                    let y1 = &self.data[cell_idx + stride.y as usize];
                    let z0 = &self.data[cell_idx - stride.z as usize];
                    let z1 = &self.data[cell_idx + stride.z as usize];

                    self.data[cell_idx].normal = Vec3::new(
                        x1.value - x0.value,
                        y1.value - y0.value,
                        z1.value - z0.value,
                    )
                    .normalize();
                }
            }
        }
    }

    pub fn set(&mut self, x: i32, y: i32, z: i32, value: f32) {
        self.data[(x + self.size.x * (y + self.size.y * z)) as usize].value = value;
    }

    pub fn set_normal(&mut self, x: i32, y: i32, z: i32, normal: &Vec3) {
        self.data[(x + self.size.x * (y + self.size.y * z)) as usize].normal = *normal;
    }
}

impl Sdf {
    /// The field of `values`, one of a cell, x first. Its cells' normals are along z until
    /// `compute_normals`, and stay so at its border.
    fn from_values(size: IVec3, values: &[f32]) -> Self {
        Self {
            size,
            data: values
                .iter()
                .map(|&value| Cell {
                    value,
                    normal: Vec3::Z,
                })
                .collect(),
        }
    }

    /// The vertices and the triangles' indices of the surface where the field is 0.
    fn surface(&self) -> (Vec<Vertex>, Vec<i32>) {
        let mut vertices: Vec<Vertex> = Vec::new();
        let mut triangles: Vec<i32> = Vec::new();
        let cells = self.size - 1;
        let cells_f = Vec3::new(cells.x as f32, cells.y as f32, cells.z as f32);
        let stride = IVec3 {
            x: 1,
            y: self.size.x,
            z: self.size.x * self.size.y,
        };
        let cell_stride = IVec3 {
            x: 1,
            y: cells.x,
            z: cells.x * cells.y,
        };
        let mut indices = vec![0; (cells.x * cells.y * cells.z) as usize];

        const VP: [Vec3; 8] = [
            Vec3::new(0.0, 0.0, 0.0),
            Vec3::new(1.0, 0.0, 0.0),
            Vec3::new(0.0, 1.0, 0.0),
            Vec3::new(1.0, 1.0, 0.0),
            Vec3::new(0.0, 0.0, 1.0),
            Vec3::new(1.0, 0.0, 1.0),
            Vec3::new(0.0, 1.0, 1.0),
            Vec3::new(1.0, 1.0, 1.0),
        ];
        const EDGE_TABLE: [[usize; 2]; 12] = [
            [0, 1],
            [2, 3],
            [4, 5],
            [6, 7],
            [0, 2],
            [1, 3],
            [4, 6],
            [5, 7],
            [0, 4],
            [1, 5],
            [2, 6],
            [3, 7],
        ];

        for z in 0..cells.z {
            let z0 = z as f32 / cells_f.z;
            for y in 0..cells.y {
                let y0 = y as f32 / cells_f.y;
                for x in 0..cells.x {
                    let x0 = x as f32 / cells_f.x;
                    let cell = IVec3 { x, y, z };
                    let cell_index = IVec3::dot(cell_stride, IVec3::new(x, y, z)) as usize;

                    let base_idx = IVec3::dot(stride, IVec3::new(x, y, z)) as usize;
                    let v = [
                        &self.data[base_idx],
                        &self.data[base_idx + stride.x as usize],
                        &self.data[base_idx + stride.y as usize],
                        &self.data[base_idx + (stride.x + stride.y) as usize],
                        &self.data[base_idx + stride.z as usize],
                        &self.data[base_idx + (stride.z + stride.x) as usize],
                        &self.data[base_idx + (stride.z + stride.y) as usize],
                        &self.data[base_idx + (stride.z + stride.y + stride.x) as usize],
                    ];

                    let mut mask = 0;
                    mask |= if v[0].value > 0.0 { 0x1 } else { 0 };
                    mask |= if v[1].value > 0.0 { 0x2 } else { 0 };
                    mask |= if v[2].value > 0.0 { 0x4 } else { 0 };
                    mask |= if v[3].value > 0.0 { 0x8 } else { 0 };
                    mask |= if v[4].value > 0.0 { 0x10 } else { 0 };
                    mask |= if v[5].value > 0.0 { 0x20 } else { 0 };
                    mask |= if v[6].value > 0.0 { 0x40 } else { 0 };
                    mask |= if v[7].value > 0.0 { 0x80 } else { 0 };

                    if mask == 0 || mask == 0xff {
                        indices[cell_index] = -1;
                    } else {
                        let mut tw = 0.0;
                        let mut offset = Vec3::ZERO;
                        let mut n = Vec3::ZERO;
                        for edge in EDGE_TABLE {
                            let i0 = edge[0];
                            let i1 = edge[1];
                            let v0 = &v[i0];
                            let v1 = &v[i1];
                            if (v0.value > 0.0) != (v1.value > 0.0) {
                                let t = saturate((v0.value / (v0.value - v1.value)) as f64) as f32;
                                offset += VP[i0].lerp(VP[i1], t);
                                n += v0.normal.lerp(v1.normal, t);
                                tw += 1.0;
                            }
                        }
                        offset /= tw;
                        n = n.normalize();

                        let mut p = Vec3::new(x0, y0, z0) + (offset / cells_f);
                        p = p * 2.0 - 1.0;
                        indices[cell_index] = vertices.len() as i32;
                        let uv = Vec2::new(1.0, 0.0);
                        vertices.push(Vertex { p, n, uv });

                        let i0_0 = indices[cell_index];
                        for i_0 in 0..3 {
                            let j = (i_0 + 1) % 3;
                            let k = (i_0 + 2) % 3;
                            if !(cell[j] == 0 || cell[k] == 0) {
                                let du = cell_stride[j] as usize;
                                let dv = cell_stride[k] as usize;
                                let i1_0 = indices[cell_index - du];
                                let i2 = indices[cell_index - du - dv];
                                let i3 = indices[cell_index - dv];
                                if !(i1_0 < 0 || i2 < 0 || i3 < 0) {
                                    if v[0].value > 0.0 {
                                        triangles.extend([i0_0, i3, i2, i0_0, i2, i1_0]);
                                    } else {
                                        triangles.extend([i0_0, i1_0, i2, i0_0, i2, i3]);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        (vertices, triangles)
    }
}

/// How far a mesh of a volume (`SdfMeshJob`) is.
enum MeshStep {
    /// The volume is on its way from the GPU.
    Reading(ReadbackTicket),
    /// A thread makes the mesh's vertices and indices.
    Meshing(Receiver<(Vec<Vertex>, Vec<i32>)>),
    Made(Vec<Vertex>, Vec<i32>),
}

/// The mesh of a volume's surface made while the frames go on (`SDF.MeshJob`): the volume is read back without
/// waiting for the GPU, and a thread makes the mesh of it.
pub struct SdfMeshJob {
    size: IVec3,
    loose: f32,
    step: MeshStep,
}

#[luajit_ffi_gen::luajit_ffi]
impl SdfMeshJob {
    /// True once the mesh is made. Never blocks: poll it once a frame.
    pub fn poll(&mut self) -> bool {
        match &self.step {
            MeshStep::Reading(ticket) if ticket.ready() => self.start_mesh(),
            MeshStep::Meshing(made) => match made.try_recv() {
                Ok((vertices, indices)) => self.step = MeshStep::Made(vertices, indices),
                Err(TryRecvError::Empty) => {}
                Err(TryRecvError::Disconnected) => self.fail(),
            },
            _ => {}
        }
        matches!(self.step, MeshStep::Made(..))
    }

    /// Waits until the mesh is made.
    pub fn wait(&mut self, r: &mut Renderer) {
        if let MeshStep::Reading(ticket) = &self.step {
            ticket.wait(r);
            self.start_mesh();
        }
        if let MeshStep::Meshing(made) = &self.step {
            match made.recv() {
                Ok((vertices, indices)) => self.step = MeshStep::Made(vertices, indices),
                Err(_) => self.fail(),
            }
        }
    }

    /// The mesh, once it is made: it is handed over, the job has none after.
    pub fn take_mesh(&mut self) -> Mesh {
        match &mut self.step {
            MeshStep::Made(vertices, indices) => {
                Mesh::from_parts(std::mem::take(vertices), std::mem::take(indices))
            }
            _ => Mesh::new(),
        }
    }
}

impl SdfMeshJob {
    /// Hands the volume that was read to a thread, which makes the mesh of it. One that could not be read
    /// counts as all 0, as a read that is waited for gives it.
    fn start_mesh(&mut self) {
        let (tx, rx) = channel();
        let read = std::mem::replace(&mut self.step, MeshStep::Meshing(rx));
        let MeshStep::Reading(ticket) = read else {
            self.step = read;
            return;
        };
        let (size, loose) = (self.size, self.loose);
        occlusion::on_threads(move || {
            let count = (size.x * size.y * size.z) as usize;
            let values: Vec<f32> = bytes_to_vec(&ticket.into_bytes(), count);
            let mut sdf = Sdf::from_values(size, &values);
            sdf.drop_loose(loose);
            sdf.compute_normals();
            // Nobody may wait for it any more.
            let _ = tx.send(sdf.surface());
        });
    }

    fn fail(&mut self) {
        tracing::warn!("SDF.MeshJob: the mesh could not be made; it is empty");
        self.step = MeshStep::Made(Vec::new(), Vec::new());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A 12^3 field, open but for the boxes (first cells, one past the last ones).
    fn boxes(boxes: &[([i32; 3], [i32; 3])]) -> Sdf {
        let mut sdf = Sdf::new(12, 12, 12);
        sdf.clear(1.0);
        for (lo, hi) in boxes {
            for z in lo[2]..hi[2] {
                for y in lo[1]..hi[1] {
                    for x in lo[0]..hi[0] {
                        sdf.set(x, y, z, -1.0);
                    }
                }
            }
        }
        sdf
    }

    #[test]
    fn a_box_has_a_closed_surface() {
        let mut sdf = boxes(&[([3, 3, 3], [8, 8, 8])]);
        sdf.compute_normals();
        let (vertices, indices) = sdf.surface();
        // A vertex for each of the 6^3 - 4^3 cells the surface runs through, two triangles for each of the
        // 6 * 5 * 5 faces between them.
        assert_eq!(vertices.len(), 152);
        assert_eq!(indices.len(), 150 * 6);
        assert!(indices.iter().all(|&i| (i as usize) < vertices.len()));
    }

    fn inside(sdf: &Sdf) -> usize {
        sdf.data.iter().filter(|c| c.value <= 0.0).count()
    }

    #[test]
    fn loose_crumbs_go_and_the_body_stays() {
        let mut sdf = boxes(&[([1, 1, 1], [7, 7, 7]), ([9, 9, 9], [10, 11, 10])]);
        assert_eq!(sdf.drop_loose(0.05), 1);
        assert_eq!(inside(&sdf), 216);
        assert_eq!(sdf.drop_loose(0.05), 0);
    }

    #[test]
    fn a_large_second_piece_stays() {
        let mut sdf = boxes(&[([1, 1, 1], [7, 7, 7]), ([8, 1, 1], [11, 7, 7])]);
        assert_eq!(sdf.drop_loose(0.05), 0);
        assert_eq!(inside(&sdf), 216 + 108);
    }

    #[test]
    fn a_piece_joined_far_away_is_one() {
        // Two arms that meet only in their last slice.
        let mut sdf = boxes(&[
            ([1, 1, 1], [3, 3, 11]),
            ([6, 1, 1], [7, 2, 11]),
            ([1, 1, 10], [7, 2, 11]),
        ]);
        let cells = inside(&sdf);
        assert_eq!(sdf.drop_loose(0.9), 0);
        assert_eq!(inside(&sdf), cells);
    }

    #[test]
    fn a_value_that_is_no_number_is_outside() {
        let mut sdf = boxes(&[([1, 1, 1], [7, 7, 7]), ([9, 9, 9], [10, 11, 10])]);
        sdf.data[0].value = f32::NAN;
        let last = sdf.data.len() - 1;
        sdf.data[last].value = f32::NAN;
        assert_eq!(sdf.drop_loose(0.05), 1);
        assert_eq!(inside(&sdf), 216);
        assert!(sdf.data[0].value.is_nan());
    }

    #[test]
    fn an_empty_field_has_none() {
        let mut sdf = boxes(&[]);
        assert_eq!(sdf.drop_loose(0.5), 0);
    }
}
