use std::cell::{Ref, RefMut};
use std::io::BufReader;
use std::sync::mpsc::{Receiver, TryRecvError};

use glam::{Vec2, Vec3};
use rapier3d_f64::prelude::SharedShape;
use tobj::LoadError;

use super::{
    Color, DataFormat, ImmDebugState, LoadOp, PassCmd, PipelineDesc, PipelineId, PixelFormat,
    ReadSource, ReadbackTicket, RenderPassDesc, Samplers, Tex2D, Tex3D, TexFormat, TexRegion,
    TexView, VertexLayout, bytes_to_vec, occlusion,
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

/// The same of a bake drawn a band a frame (`MeshOcclusionJob`), which shares its GPU with the frames.
const BAKE_STEPS_PER_FRAME: u64 = 1 << 23;

/// A compute-style mesh baking shader, as fullscreen passes: `inputs` are
/// sampled with nearest filtering (they hold data, not images), `params` fill
/// the shader's `Params` block, the result is written to `output`. Each texel
/// costs about `steps_per_texel` shader steps, and the output is drawn in bands
/// of rows (`draw_band`), so a caller can let each finish, or a frame go by,
/// before the next.
struct ComputePass {
    pipeline: PipelineId,
    output: TexView,
    size: [i32; 2],
    inputs: Vec<TexView>,
    /// The bytes of the shader's `Params` block.
    params: Vec<u8>,
    steps_per_texel: u64,
    /// The row drawn next (the output's height: done).
    y: i32,
}

impl ComputePass {
    fn new(
        r: &mut Renderer,
        shader: &Shader,
        output: &Tex2D,
        inputs: &[TexView],
        params: &[u8],
        steps_per_texel: u64,
    ) -> Self {
        let mut pipeline = PipelineDesc::for_shader(shader);
        pipeline.vertex = VertexLayout::Fullscreen;
        let block_size = shader.block_size("Params") as usize;
        assert!(
            params.len() <= block_size,
            "mesh compute shader: {} bytes of params for a {block_size}-byte `Params` block",
            params.len()
        );
        let mut block = vec![0u8; block_size];
        block[..params.len()].copy_from_slice(params);
        let size = output.get_size();
        Self {
            pipeline: r.get_pipeline(&pipeline),
            output: output.view(),
            size: [size.x.max(1), size.y.max(1)],
            inputs: inputs.to_vec(),
            params: block,
            steps_per_texel: steps_per_texel.max(1),
            y: 0,
        }
    }

    /// Draws the next rows, of about `steps` shader steps in all (a row at least). True once the output is
    /// whole. The `ClipRect` stack of whatever UI is being drawn does not apply.
    fn draw_band(&mut self, r: &mut Renderer, steps: u64) -> bool {
        let [width, height] = self.size;
        if self.y >= height {
            return true;
        }
        let rows = (steps / (width as u64 * self.steps_per_texel)).clamp(1, height as u64) as i32;
        let rows = rows.min(height - self.y);
        let clip = std::mem::take(&mut r.data.clip_rect);
        // The first band clears the output, and later ones keep those before.
        let load = if self.y == 0 {
            LoadOp::Clear
        } else {
            LoadOp::Load
        };
        let pass_desc = RenderPassDesc::with_color("Mesh.compute", self.output, load, [0.0; 4]);
        r.begin_pass_intern(&pass_desc);
        r.pass_set_scissor(Some([0, self.y, width, rows]));
        r.pass_record("setPipeline", PassCmd::SetPipeline(self.pipeline));
        for (slot, view) in self.inputs.iter().enumerate() {
            r.data
                .encoder
                .set_input(slot, Some((*view, Samplers::Point.id())));
        }
        let ptr = r.pass_alloc(self.params.len() as u32);
        #[allow(unsafe_code)]
        // SAFETY: `pass_alloc` returns as many writable bytes of ring staging as asked for.
        unsafe {
            std::ptr::copy_nonoverlapping(self.params.as_ptr(), ptr, self.params.len());
        }
        r.pass_draw(PassCmd::DrawFullscreen);
        r.end_pass_intern();
        r.data.clip_rect = clip;
        self.y += rows;
        self.y >= height
    }
}

/// A mesh's occlusion by a distance field baked a band a frame (`Mesh:occlusionJob`), and read back without
/// waiting for the GPU.
pub struct MeshOcclusionJob {
    mesh: Mesh,
    pass: ComputePass,
    output: Tex2D,
    /// What the pass samples, kept until it is drawn.
    _inputs: (Tex2D, Tex3D),
    /// The occlusion on its way back, once it is all drawn.
    read: Option<ReadbackTicket>,
    done: bool,
}

#[luajit_ffi_gen::luajit_ffi]
impl MeshOcclusionJob {
    /// Bakes the next band; true once the mesh has its occlusion. Never blocks: poll it once a frame. The
    /// mesh keeps its vertices until then.
    pub fn poll(&mut self, r: &mut Renderer) -> bool {
        if self.done {
            return true;
        }
        match &self.read {
            None => {
                if self.pass.draw_band(r, BAKE_STEPS_PER_FRAME) {
                    self.start_read(r);
                }
            }
            Some(ticket) if ticket.ready() => self.store(),
            Some(_) => {}
        }
        self.done
    }

    /// Bakes what is left, and waits for it.
    pub fn wait(&mut self, r: &mut Renderer) {
        if self.done {
            return;
        }
        if self.read.is_none() {
            while !self.pass.draw_band(r, BAKE_STEPS_PER_SUBMIT) {
                r.wait_for_gpu();
            }
            self.start_read(r);
        }
        if let Some(ticket) = &self.read {
            ticket.wait(r);
        }
        self.store();
    }
}

impl MeshOcclusionJob {
    fn start_read(&mut self, r: &mut Renderer) {
        let size = self.output.get_size();
        let region = TexRegion::rect(0, 0, size.x as u32, size.y as u32);
        let source = ReadSource::Texture(self.output.view().tex);
        self.read = Some(r.read_texture_async(source, region, TexFormat::R32F));
    }

    fn store(&mut self) {
        let bytes = self.read.take().map(ReadbackTicket::into_bytes);
        let bytes = bytes.unwrap_or_default();
        let result: Vec<f32> = bytes_to_vec(&bytes, bytes.len() / std::mem::size_of::<f32>());
        store_bake(&mut self.mesh.shared.as_mut().vertex, &result, "occlusion");
        self.done = true;
    }
}

/// A mesh's ambient occlusion baked on threads of its own (`Mesh:aoJob`), so a
/// big hull's bake doesn't hold up a frame.
pub struct MeshBakeJob {
    mesh: Mesh,
    /// The occlusion at each vertex, once it is baked; none when the mesh has it.
    result: Option<Receiver<Vec<f32>>>,
}

impl MeshBakeJob {
    /// Stores the result `received` in the mesh, or leaves it unoccluded when the bake
    /// failed: the job is done.
    fn store(&mut self, received: Option<Vec<f32>>) {
        store_bake(
            &mut self.mesh.shared.as_mut().vertex,
            &received.unwrap_or_default(),
            "ambient occlusion",
        );
        self.result = None;
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl MeshBakeJob {
    /// True once the mesh has its occlusion. Never blocks: poll it once a frame.
    pub fn poll(&mut self) -> bool {
        let Some(result) = &self.result else {
            return true;
        };
        match result.try_recv() {
            Ok(baked) => self.store(Some(baked)),
            Err(TryRecvError::Empty) => return false,
            Err(TryRecvError::Disconnected) => self.store(None),
        }
        true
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
/// gives values in [0, 1]; anything else (a texel the GPU did not draw, a vertex
/// whose normal is no number) counts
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
            "Mesh {what}: {} of {} vertices got no valid value and are left unoccluded",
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
    /// The mesh of `vertex` and `index`.
    pub(super) fn from_parts(vertex: Vec<Vertex>, index: Vec<i32>) -> Mesh {
        let mesh = Mesh::new();
        let mut shared = mesh.shared.as_mut();
        shared.vertex = vertex;
        shared.index = index;
        drop(shared);
        mesh
    }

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

    /// Copies the first indices into `out`, as many as fit and there are: `get_index` for all of
    /// them in one call.
    pub fn copy_indices(&self, out: &mut [i32]) {
        let shared = self.shared.as_ref();
        for (to, from) in out.iter_mut().zip(shared.index.iter()) {
            *to = *from;
        }
    }

    /// Scales every vertex's first texture coordinate, a hull's occlusion and albedo, by `factor`.
    pub fn scale_shade(&mut self, factor: f64) {
        for vertex in self.shared.as_mut().vertex.iter_mut() {
            vertex.uv.x = (vertex.uv.x as f64 * factor) as f32;
        }
    }

    /// The mean of the first texture coordinate over the surface, each face weighing by its area and
    /// by its own shade (so one that others cover, which is dark, hardly counts). 1 without any.
    pub fn mean_shade(&self) -> f64 {
        let shared = self.shared.as_ref();
        let (mut sum, mut seen) = (0.0f64, 0.0f64);
        for face in shared.index.chunks_exact(3) {
            let [a, b, c] = [face[0], face[1], face[2]].map(|i| &shared.vertex[i as usize]);
            let normal = (b.p.as_dvec3() - a.p.as_dvec3()).cross(c.p.as_dvec3() - a.p.as_dvec3());
            let shade = (a.uv.x as f64 + b.uv.x as f64 + c.uv.x as f64) / 3.0;
            let weight = normal.length() * shade;
            sum += weight * shade;
            seen += weight;
        }
        if seen > 0.0 { sum / seen } else { 1.0 }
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

    /// Bakes the mesh's ambient occlusion into its vertices (`uv.x`), and waits for it.
    #[bind(name = "ComputeAO")]
    pub fn compute_ao(&mut self, radius: f32) {
        let mut job = self.ao_job(radius);
        if let Some(result) = job.result.take() {
            job.store(result.recv().ok());
        }
    }

    /// The ambient occlusion bake of `compute_ao` on threads of its own: poll the job
    /// (`MeshBakeJob:poll`) until it is done.
    pub fn ao_job(&self, radius: f32) -> MeshBakeJob {
        let shared = &*self.shared.as_ref();
        MeshBakeJob {
            mesh: self.clone(),
            result: Some(occlusion::start(
                shared.vertex.clone(),
                shared.index.clone(),
                radius,
            )),
        }
    }

    /// Bakes how much of the space round each vertex, up to `radius`, is inside the distance field `sdf` into
    /// the vertices (`uv.x`), and waits for it.
    pub fn compute_occlusion(&mut self, r: &mut Renderer, sdf: &mut Tex3D, radius: f32) {
        self.occlusion_job(r, sdf, radius).wait(r);
    }

    /// The bake of `compute_occlusion` a band a frame: poll the job (`MeshOcclusionJob:poll`) until it is done.
    pub fn occlusion_job(&self, r: &mut Renderer, sdf: &Tex3D, radius: f32) -> MeshOcclusionJob {
        let this = &*self.shared.as_ref();

        let v_dim = f64::ceil(f64::sqrt(this.vertex.len() as f64)) as i32;
        let mut tex_points = Tex2D::new(r, v_dim, v_dim, TexFormat::RGBA32F);
        let tex_output = Tex2D::new(r, v_dim, v_dim, TexFormat::R32F);

        let mut point_buffer = vec![Vec3::ZERO; (v_dim * v_dim) as usize];
        for (point, vertex) in point_buffer.iter_mut().zip(&this.vertex) {
            *point = vertex.p;
        }

        tex_points.set_data(r, &point_buffer, PixelFormat::RGB, DataFormat::Float);

        let shader = r.data.occlusion_shader.take().unwrap_or_else(|| {
            Shader::load(r, "vertex/fullscreen_ndc", "fragment/compute/occlusion_sdf")
        });

        // Params { float radius; }
        let pass = ComputePass::new(
            r,
            &shader,
            &tex_output,
            &[tex_points.view(), sdf.view()],
            &radius.to_ne_bytes(),
            OCCLUSION_SDF_SAMPLES,
        );

        r.data.occlusion_shader = Some(shader);

        MeshOcclusionJob {
            mesh: self.clone(),
            pass,
            output: tex_output,
            _inputs: (tex_points, sdf.clone()),
            read: None,
            done: false,
        }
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

    #[test]
    fn shades_scale_and_average_by_area_and_openness() {
        let mut mesh = Mesh::new();
        assert_eq!(mesh.mean_shade(), 1.0);
        // A face of area 1/2 as open as can be, and one four times as large, half as open.
        for (size, shade) in [(1.0f32, 1.0f32), (2.0, 0.5)] {
            let first = mesh.get_vertex_count();
            for p in [Vec3::ZERO, Vec3::X * size, Vec3::Y * size] {
                mesh.add_vertex_raw(&Vertex {
                    p,
                    n: Vec3::Z,
                    uv: Vec2::new(shade, 0.25),
                });
            }
            mesh.add_tri(first, first + 1, first + 2);
        }
        // Weights 1 * 1 and 4 * 0.5.
        assert!((mesh.mean_shade() - 2.0 / 3.0).abs() < 1e-12);
        mesh.scale_shade(0.5);
        assert!((mesh.mean_shade() - 1.0 / 3.0).abs() < 1e-12);
        assert_eq!(mesh.get_vertex(3).uv, Vec2::new(0.25, 0.25));

        // A whole mesh gives the numbers a walk over its corners gives, one at a time.
        let mut mesh = Mesh::new_box_sphere(6);
        for i in 0..mesh.get_vertex_count() {
            mesh.get_vertex(i).uv.x = 0.05 + 0.9 * ((i * 37 % 101) as f32 / 101.0);
        }
        let mut walked: Vec<f32> = Vec::new();
        for i in 0..mesh.get_vertex_count() {
            walked.push((mesh.get_vertex(i).uv.x as f64 * 0.37) as f32);
        }
        let (mut sum, mut seen) = (0.0f64, 0.0f64);
        for i in (0..mesh.get_index_count()).step_by(3) {
            let [a, b, c] = [0, 1, 2].map(|k| {
                let index = mesh.get_index(i + k);
                let v = mesh.get_vertex(index);
                (v.p.as_dvec3(), v.uv.x as f64)
            });
            let (u, w) = (b.0 - a.0, c.0 - a.0);
            let nx = u.y * w.z - u.z * w.y;
            let ny = u.z * w.x - u.x * w.z;
            let nz = u.x * w.y - u.y * w.x;
            let area = (nx * nx + ny * ny + nz * nz).sqrt();
            let shade = (a.1 + b.1 + c.1) / 3.0;
            sum += area * shade * shade;
            seen += area * shade;
        }
        assert!((mesh.mean_shade() - sum / seen).abs() < 1e-14);
        mesh.scale_shade(0.37);
        let scaled: Vec<f32> = mesh.get_vertex_data().iter().map(|v| v.uv.x).collect();
        assert_eq!(scaled, walked);

        let mut mesh = Mesh::new();
        for i in 0..6 {
            mesh.add_index(i);
        }
        let mut indices = [-1; 8];
        mesh.copy_indices(&mut indices);
        assert_eq!(indices, [0, 1, 2, 3, 4, 5, -1, -1]);
        mesh.copy_indices(&mut indices[..2]);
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
}
