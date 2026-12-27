//! Offscreen generation (doc/engine/render-api-v2.md, section 3e): fullscreen
//! shaders that fill cube maps and volumes, built on render passes.
//!
//! The generating fragment shader declares its group-2 `Params` block with the
//! face (cube) or slice (volume) data as the first three members:
//!
//! | `TexGen.Cube`            | `TexGen.Volume`          |
//! |--------------------------|--------------------------|
//! | `vec4 genLook`  (look)   | `vec4 genOrigin` (slice) |
//! | `vec4 genUp`    (up)     | `vec4 genDu`             |
//! | `vec4 genSize`  (x=size) | `vec4 genDv`             |
//!
//! followed by its own parameters, which `GenDesc:params` fills from the
//! `shader:blockType('Params')` cdata (the face members stay zero there). Its
//! samplers are pass inputs (group 3, up to seven, `GenDesc:input`).

use std::sync::Arc;

use glam::Vec3;

use super::{
    BlockLayout, MAX_INPUTS, PassCmd, PipelineDesc, PipelineId, RenderPassDesc, SamplerId, TexView,
    VertexLayout,
};
use crate::render::{
    ClipRect, K_FACES, LoadOp, Renderer, ResourceId, Shader, Tex2D, Tex3D, TexCube, TexFormat,
};
use crate::system::TimeStamp;

const PARAMS_BLOCK: &str = "Params";

/// What a generation pass draws: the shader, its `Params` bytes and its
/// sampler inputs.
#[derive(Clone)]
pub struct GenDesc {
    label: String,
    shader: ResourceId,
    blocks: Arc<Vec<BlockLayout>>,
    params: Vec<u8>,
    inputs: [Option<(TexView, SamplerId)>; MAX_INPUTS],
}

#[luajit_ffi_gen::luajit_ffi]
impl GenDesc {
    /// Generation with `shader` (a `fullscreen_ndc` vertex shader and a
    /// generating fragment shader).
    #[bind(name = "Create")]
    pub fn create(shader: &Shader) -> GenDesc {
        GenDesc {
            label: "TexGen".to_string(),
            shader: shader.resource(),
            blocks: shader.blocks(),
            params: Vec::new(),
            inputs: Default::default(),
        }
    }

    /// Profiler and pass label.
    pub fn label(&mut self, label: &str) {
        self.label = label.to_string();
    }

    /// The bytes of the shader's `Params` block (a `blockType('Params')`
    /// cdata). Copied; the face or slice members are overwritten per draw.
    pub fn params(&mut self, bytes: &[u8]) {
        self.params = bytes.to_vec();
    }

    /// Sampler input `slot` (0..5, group 3).
    pub fn input(&mut self, slot: i32, view: &TexView, sampler: u32) {
        assert!(
            (0..MAX_INPUTS as i32).contains(&slot),
            "GenDesc '{}': input slot {slot} out of range (max {MAX_INPUTS})",
            self.label
        );
        self.inputs[slot as usize] = Some((*view, SamplerId(sampler as u16)));
    }
}

impl GenDesc {
    /// Size of the `Params` block, after checking that its leading members
    /// are the three `gen*` vec4s at offsets 0, 16 and 32.
    fn block_size(&self, members: [&str; 3]) -> u32 {
        let Some(block) = self.blocks.iter().find(|b| b.name == PARAMS_BLOCK) else {
            panic!(
                "TexGen '{}': the shader has no `{PARAMS_BLOCK}` block (declare one in group 2 with {members:?} as its first members)",
                self.label
            );
        };
        for (i, name) in members.iter().enumerate() {
            match block.member(name) {
                Some(m) if m.offset == i as u32 * 16 => {}
                other => panic!(
                    "TexGen '{}': `{PARAMS_BLOCK}` member '{name}' must be at offset {} (found {:?})",
                    self.label,
                    i * 16,
                    other.map(|m| m.offset)
                ),
            }
        }
        assert!(
            self.params.len() as u32 <= block.size,
            "TexGen '{}': {} bytes of params for a {}-byte `{PARAMS_BLOCK}` block",
            self.label,
            self.params.len(),
            block.size
        );
        block.size
    }
}

fn write_vec4(block: &mut [u8], index: usize, v: [f32; 4]) {
    for (i, f) in v.iter().enumerate() {
        let at = index * 16 + i * 4;
        block[at..at + 4].copy_from_slice(&f.to_ne_bytes());
    }
}

fn vec4(v: Vec3, w: f32) -> [f32; 4] {
    [v.x, v.y, v.z, w]
}

impl Renderer {
    /// Open a generation pass and bind its pipeline and inputs.
    fn gen_begin(&mut self, desc: &GenDesc, pass_desc: &RenderPassDesc, pipeline: PipelineId) {
        self.begin_pass_intern(pass_desc);
        self.pass_record("setPipeline", PassCmd::SetPipeline(pipeline));
        for (slot, input) in desc.inputs.iter().enumerate() {
            self.data.encoder.set_input(slot, *input);
        }
    }

    /// Write `block` (the `Params` bytes with the face or slice data filled
    /// in) as the group-2 block of the draws that follow.
    fn gen_block(&mut self, block: &[u8]) {
        let ptr = self.pass_alloc(block.len() as u32);
        #[allow(unsafe_code)]
        // SAFETY: `pass_alloc` returns `len` writable bytes of ring staging.
        unsafe {
            std::ptr::copy_nonoverlapping(block.as_ptr(), ptr, block.len());
        }
    }

    fn gen_pipeline(&mut self, desc: &GenDesc) -> PipelineId {
        let mut pipeline = PipelineDesc::new(desc.shader);
        pipeline.vertex = VertexLayout::Fullscreen;
        self.get_pipeline(&pipeline)
    }

    /// Fill all six faces of `cube` with `desc`'s shader, at once (`TexGenJob` spreads the same
    /// work over frames).
    pub fn generate_cube(&mut self, desc: &GenDesc, cube: &TexCube) {
        let mut job = TexGenJob::new(self, desc.clone(), cube.clone());
        while !job.step(self, SLICE_SECONDS) {}
    }

    /// Fill every z-slice of `volume` (a cube spanning [-1,1]^3) with `desc`'s
    /// shader, one pass per slice.
    pub fn generate_volume(&mut self, desc: &GenDesc, volume: &Tex3D, depth: i32) {
        TexGenVolumeJob::new(desc.clone(), volume.clone(), depth).draw_slices(self, depth);
    }
}

/// A volume filled with a generating shader some z-slices at a time (`draw_slices`), so its
/// generation can be spread over frames: the slices are the ones `TexGen.Volume` draws at once.
pub struct TexGenVolumeJob {
    desc: GenDesc,
    volume: Tex3D,
    depth: i32,
    /// The slice drawn next (`depth`: done).
    slice: i32,
    pipeline: Option<PipelineId>,
    block: Vec<u8>,
}

impl TexGenVolumeJob {
    fn new(desc: GenDesc, volume: Tex3D, depth: i32) -> TexGenVolumeJob {
        let block_size = desc.block_size(["genOrigin", "genDu", "genDv"]) as usize;
        let mut block = vec![0u8; block_size];
        block[..desc.params.len()].copy_from_slice(&desc.params);
        write_vec4(&mut block, 1, [2.0, 0.0, 0.0, 0.0]);
        write_vec4(&mut block, 2, [0.0, 2.0, 0.0, 0.0]);
        TexGenVolumeJob {
            desc,
            volume,
            depth,
            slice: 0,
            pipeline: None,
            block,
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TexGenVolumeJob {
    /// Draws the next `slices` slices with the frame's other work, without waiting for the GPU. True once
    /// every slice is drawn: call it again, on a later frame, until then.
    pub fn draw_slices(&mut self, r: &mut Renderer, slices: i32) -> bool {
        let pipeline = *self
            .pipeline
            .get_or_insert_with(|| r.gen_pipeline(&self.desc));
        let end = self.slice.saturating_add(slices.max(1)).min(self.depth);
        while self.slice < end {
            let z = 2.0 * (self.slice as f32 / (self.depth - 1).max(1) as f32) - 1.0;
            // The shader writes every texel, so no load is needed.
            let pass_desc = RenderPassDesc::with_color(
                &self.desc.label,
                self.volume.layer_view(self.slice),
                LoadOp::DontCare,
                [0.0; 4],
            );
            r.gen_begin(&self.desc, &pass_desc, pipeline);
            write_vec4(&mut self.block, 0, [-1.0, -1.0, z, 0.0]);
            r.gen_block(&self.block);
            r.pass_draw(PassCmd::DrawFullscreen);
            r.end_pass_intern();
            self.slice += 1;
        }
        self.slice >= self.depth
    }

    /// The volume (filled once `draw_slices` has returned true).
    pub fn volume(&self) -> Tex3D {
        self.volume.clone()
    }
}

/// The longest a generation slice may keep the GPU busy: a driver resets the GPU after a few
/// seconds of work in one submission (TDR).
const SLICE_SECONDS: f64 = 0.25;

/// A cube map filled with a generating shader a step at a time (`step`), so its generation can be
/// spread over frames instead of stalling one (a star system's planet and moon surfaces take
/// hundreds of milliseconds of GPU time each).
///
/// Each face is drawn as scissored row slices, each submitted and waited for on its own; the slice
/// height adapts to the GPU time of the last one, aiming at a share of the step's time and never more
/// than `SLICE_SECONDS`. A step first waits for the GPU to finish what came before it (the frames
/// drawn between steps), so their cost is never counted as the slices'. A step draws slices until its time is spent and closes its pass; the next
/// step opens another on the same face, keeping the rows drawn so far (`LoadOp::Load`), so other
/// passes (a frame's) can run between steps.
///
/// A `BC6H` cube can't be drawn to: each face is drawn into `scratch`, gets its
/// mip chain there and is packed into the cube, all levels at once. Only one
/// face is ever held uncompressed.
pub struct TexGenJob {
    desc: GenDesc,
    cube: TexCube,
    scratch: Option<Tex2D>,
    pipeline: Option<PipelineId>,
    block: Vec<u8>,
    /// The face drawn next (6: done).
    face: usize,
    /// The next row of that face, 1-based.
    row: i32,
    /// Rows the next slice draws.
    slice: i32,
    size: i32,
    /// What `step` has waited for: rows and the GPU's seconds for them.
    timed: (i32, f64),
}

impl TexGenJob {
    fn new(r: &mut Renderer, desc: GenDesc, cube: TexCube) -> TexGenJob {
        let size = cube.get_size();
        let scratch = (cube.get_format() == TexFormat::BC6H)
            .then(|| Tex2D::new_desc(r, size, size, TexFormat::RGBA16F, 0, 0));
        let block_size = desc.block_size(["genLook", "genUp", "genSize"]) as usize;
        let mut block = vec![0u8; block_size];
        block[..desc.params.len()].copy_from_slice(&desc.params);
        TexGenJob {
            desc,
            cube,
            scratch,
            pipeline: None,
            block,
            face: 0,
            row: 1,
            slice: 1,
            size,
            timed: (0, 0.0),
        }
    }

    /// Opens a pass on the running face, keeping the rows drawn so far. The caller ends it.
    fn begin_face(&mut self, r: &mut Renderer) {
        let pipeline = *self
            .pipeline
            .get_or_insert_with(|| r.gen_pipeline(&self.desc));
        let face = K_FACES[self.face];
        // A face's first rows clear it; a later step's keep what earlier ones drew.
        let load = if self.row == 1 {
            LoadOp::Clear
        } else {
            LoadOp::Load
        };
        let target = match &self.scratch {
            Some(scratch) => scratch.mip_view(0),
            None => self.cube.face_view(face.face),
        };
        let pass_desc =
            RenderPassDesc::with_color(&self.desc.label, target, load, [0.0, 0.0, 0.0, 1.0]);
        r.gen_begin(&self.desc, &pass_desc, pipeline);
        write_vec4(&mut self.block, 0, vec4(face.look, 0.0));
        write_vec4(&mut self.block, 1, vec4(face.up, 0.0));
        write_vec4(&mut self.block, 2, [self.size as f32, 0.0, 0.0, 0.0]);
        r.gen_block(&self.block);
    }

    /// Draws up to `rows` more rows of the running face into its open pass.
    fn draw_slice(&mut self, r: &mut Renderer, rows: i32) -> i32 {
        let rows = rows.min(self.size - self.row + 1);
        ClipRect::push(
            r,
            0.0f32,
            (self.row - 1) as f32,
            self.size as f32,
            rows as f32,
        );
        r.pass_draw(PassCmd::DrawFullscreen);
        ClipRect::pop(r);
        self.row += rows;
        rows
    }

    /// Goes on to the next face once the running one is full.
    fn next_face(&mut self, r: &mut Renderer) {
        if self.row > self.size {
            if let Some(scratch) = &mut self.scratch {
                scratch.gen_mipmap(r);
                r.compress_hdr(
                    scratch.resource_id(),
                    self.cube.resource_id(),
                    K_FACES[self.face].face,
                );
            }
            self.face += 1;
            self.row = 1;
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TexGenJob {
    /// Generates for about `seconds` (at least one slice), then returns: true once every face is
    /// done. Call it again (on a later frame) until then.
    pub fn step(&mut self, r: &mut Renderer, seconds: f64) -> bool {
        if self.face >= K_FACES.len() {
            return true;
        }
        let target = seconds.clamp(0.001, SLICE_SECONDS);
        // The GPU finishes what came before (a frame drawn meanwhile) first: the step's time and its
        // slices' are the generation's own, or the frame's cost shrinks every slice to a row.
        r.wait_for_gpu();
        let started = TimeStamp::now();
        while self.face < K_FACES.len() {
            self.begin_face(r);
            let mut spent = started.get_elapsed() >= seconds;
            while self.row <= self.size && !spent {
                let time = TimeStamp::now();
                let rows = self.draw_slice(r, self.slice);
                // Recording takes microseconds; the slice's cost is the GPU's.
                r.wait_for_gpu();
                let elapsed = time.get_elapsed().max(1e-6);
                self.timed.0 += rows;
                self.timed.1 += elapsed;
                self.slice = ((target * rows as f64 / elapsed + 0.5).floor() as i32).max(1);
                spent = started.get_elapsed() >= seconds;
            }
            r.end_pass_intern();
            self.next_face(r);
            if spent {
                break;
            }
        }
        self.face >= K_FACES.len()
    }

    /// Generates the next `rows` rows with the frame's other work, without waiting for the GPU as
    /// `step` does: the caller knows what a row costs. True once every face is done.
    pub fn draw_rows(&mut self, r: &mut Renderer, rows: i32) -> bool {
        let mut left = rows.max(1);
        while left > 0 && self.face < K_FACES.len() {
            self.begin_face(r);
            left -= self.draw_slice(r, left);
            r.end_pass_intern();
            self.next_face(r);
        }
        self.face >= K_FACES.len()
    }

    /// The GPU's seconds a row took in the steps so far (0 before the first).
    pub fn row_seconds(&self) -> f64 {
        self.timed.1 / self.timed.0.max(1) as f64
    }

    /// How much is done, 0..1.
    pub fn progress(&self) -> f64 {
        if self.face >= K_FACES.len() {
            return 1.0;
        }
        (self.face as f64 + (self.row - 1) as f64 / self.size.max(1) as f64) / K_FACES.len() as f64
    }

    /// The cube map (filled once `step` has returned true).
    pub fn cube(&self) -> TexCube {
        self.cube.clone()
    }
}

/// A cube to generate: in `RG11B10F` where `BC6H` is asked for and the adapter lacks it.
fn new_cube(r: &mut Renderer, size: i32, format: TexFormat, mips: i32) -> TexCube {
    let format = match format {
        TexFormat::BC6H if !r.has_compressed_hdr() => TexFormat::RG11B10F,
        format => format,
    };
    TexCube::new_desc(r, size, format, mips, 0)
}

/// Namespace for `TexGen.Cube` and `TexGen.Volume`. (Not named `Gen`: that is
/// the global of the Legacy generator namespace.)
pub struct TexGen;

#[luajit_ffi_gen::luajit_ffi]
impl TexGen {
    /// A new cube map of `size` and `format` with `mips` levels (0 = the full
    /// chain, the caller then generates it), generated with `desc`.
    pub fn cube(
        r: &mut Renderer,
        desc: &GenDesc,
        size: i32,
        format: TexFormat,
        mips: i32,
    ) -> TexCube {
        let cube = new_cube(r, size, format, mips);
        r.generate_cube(desc, &cube);
        cube
    }

    /// A new cube map of `size` and `format` with `mips` levels, to be generated with `desc` a step
    /// at a time (`TexGenJob:step`).
    pub fn cube_job(
        r: &mut Renderer,
        desc: &GenDesc,
        size: i32,
        format: TexFormat,
        mips: i32,
    ) -> TexGenJob {
        let cube = new_cube(r, size, format, mips);
        TexGenJob::new(r, desc.clone(), cube)
    }

    /// Regenerate an existing cube map (ping-pong generation).
    pub fn cube_into(r: &mut Renderer, desc: &GenDesc, cube: &TexCube) {
        r.generate_cube(desc, cube);
    }

    /// A new `size`^3 volume of `format`, generated with `desc`.
    pub fn volume(r: &mut Renderer, desc: &GenDesc, size: i32, format: TexFormat) -> Tex3D {
        let volume = Tex3D::new(r, size, size, size, format);
        r.generate_volume(desc, &volume, size);
        volume
    }

    /// A new `size`^3 volume of `format`, to be generated with `desc` some slices at a time
    /// (`TexGenVolumeJob:drawSlices`).
    pub fn volume_job(
        r: &mut Renderer,
        desc: &GenDesc,
        size: i32,
        format: TexFormat,
    ) -> TexGenVolumeJob {
        let volume = Tex3D::new(r, size, size, size, format);
        TexGenVolumeJob::new(desc.clone(), volume, size)
    }
}
