use std::sync::Arc;

use glam::{IVec2, Vec3};
use tracing::warn;

use super::{BindGroup, PASS_FLUSH_LIMIT, PassCmd, PipelineId, SamplerId, TexView, ViewBlock};
use crate::math::Matrix;
use crate::render::{InstanceData, InstanceItem, Mesh, Renderer, ScissorUpdate};
use crate::system::Profiler;

pub const MAX_COLOR_ATTACHMENTS: usize = 4;

/// What a pass does with an attachment's previous contents at begin.
#[luajit_ffi_gen::luajit_ffi(repr = "u32")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LoadOp {
    /// Keep the existing contents.
    Load,
    /// Clear to the attachment's clear value.
    Clear,
    /// Contents are undefined; the pass overwrites every pixel it reads back.
    DontCare,
}

#[derive(Debug, Clone, Copy)]
pub struct ColorAttachment {
    pub view: TexView,
    pub load: LoadOp,
    pub clear: [f32; 4],
}

#[derive(Debug, Clone, Copy)]
pub struct DepthAttachment {
    pub view: TexView,
    pub load: LoadOp,
    pub clear: f32,
}

/// Everything a render pass needs to begin. Sent to the executor by value in
/// `RenderCommand::BeginRenderPass`.
#[derive(Debug, Clone)]
pub struct RenderPassDesc {
    pub label: Arc<str>,
    /// Contiguous from index 0.
    pub color: [Option<ColorAttachment>; MAX_COLOR_ATTACHMENTS],
    pub depth: Option<DepthAttachment>,
    /// Draw to the window's default framebuffer instead of attachments.
    pub backbuffer: bool,
    pub back_color: (LoadOp, [f32; 4]),
    pub back_depth: (LoadOp, f32),
    /// Width and height the pass renders at; the viewport is set from it.
    pub extent: [u32; 2],
}

impl RenderPassDesc {
    pub fn new(label: &str) -> Self {
        Self {
            label: Arc::from(label),
            color: [None; MAX_COLOR_ATTACHMENTS],
            depth: None,
            backbuffer: false,
            back_color: (LoadOp::Load, [0.0; 4]),
            back_depth: (LoadOp::Load, 1.0),
            extent: [0, 0],
        }
    }

    /// Backbuffer pass of the given size that keeps its contents.
    pub fn new_backbuffer(label: &str, width: i32, height: i32) -> Self {
        let mut desc = Self::new(label);
        desc.backbuffer = true;
        desc.extent = [width.max(1) as u32, height.max(1) as u32];
        desc
    }

    /// Single color attachment, for the engine's own offscreen passes.
    pub fn with_color(label: &str, view: TexView, load: LoadOp, clear: [f32; 4]) -> Self {
        let mut desc = Self::new(label);
        desc.set_color(0, view, load, clear);
        desc
    }

    pub fn set_color(&mut self, index: usize, view: TexView, load: LoadOp, clear: [f32; 4]) {
        assert!(
            index < MAX_COLOR_ATTACHMENTS,
            "RenderPassDesc '{}': color index {index} out of range (max {MAX_COLOR_ATTACHMENTS})",
            self.label
        );
        self.color[index] = Some(ColorAttachment { view, load, clear });
        self.extent = view.extent;
    }

    pub fn set_depth(&mut self, view: TexView, load: LoadOp, clear: f32) {
        self.depth = Some(DepthAttachment { view, load, clear });
        self.extent = view.extent;
    }

    pub fn color_count(&self) -> usize {
        self.color.iter().take_while(|c| c.is_some()).count()
    }

    fn validate(&self) {
        let label = &self.label;
        let count = self.color_count();
        assert!(
            self.color[count..].iter().all(|c| c.is_none()),
            "RenderPassDesc '{label}': color attachments must be contiguous from index 0"
        );
        if self.backbuffer {
            assert!(
                count == 0 && self.depth.is_none(),
                "RenderPassDesc '{label}': a backbuffer pass cannot have texture attachments"
            );
        } else {
            assert!(
                count > 0 || self.depth.is_some(),
                "RenderPassDesc '{label}': no attachments (use backbuffer() for the window)"
            );
            for view in self
                .color
                .iter()
                .flatten()
                .map(|c| c.view)
                .chain(self.depth.iter().map(|d| d.view))
            {
                assert!(
                    view.extent == self.extent,
                    "RenderPassDesc '{label}': attachment extents differ ({:?} vs {:?})",
                    view.extent,
                    self.extent
                );
            }
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl RenderPassDesc {
    #[bind(name = "Create")]
    pub fn create(label: &str) -> RenderPassDesc {
        Self::new(label)
    }

    /// Set color attachment `index` (0-3, contiguous). `r,g,b,a` is the clear
    /// value, used only with `LoadOp.Clear`.
    #[allow(clippy::too_many_arguments)]
    pub fn color(
        &mut self,
        index: i32,
        view: &TexView,
        load: LoadOp,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) {
        self.set_color(index as usize, *view, load, [r, g, b, a]);
    }

    /// Set the depth attachment. `d` is the clear value, used only with
    /// `LoadOp.Clear`.
    pub fn depth(&mut self, view: &TexView, load: LoadOp, d: f32) {
        self.set_depth(*view, load, d);
    }

    /// Target the window's backbuffer (`width` x `height` pixels) instead of
    /// texture attachments.
    #[allow(clippy::too_many_arguments)]
    pub fn backbuffer(
        &mut self,
        width: i32,
        height: i32,
        load: LoadOp,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) {
        self.backbuffer = true;
        self.extent = [width.max(1) as u32, height.max(1) as u32];
        self.back_color = (load, [r, g, b, a]);
    }

    /// Load op for the backbuffer's depth buffer.
    pub fn backbuffer_depth(&mut self, load: LoadOp, d: f32) {
        self.back_depth = (load, d);
    }
}

/// Handle of one render pass. `finish` ends it; the other methods record
/// pass commands (see `PassEncoder`). Every method checks that the handle's
/// pass is the open one, so a handle kept past `finish` cannot record into a
/// later pass.
pub struct RenderPass {
    label: Arc<str>,
    /// `PassState::serial` of the pass this handle belongs to.
    serial: u64,
    /// Whether this handle may finish the pass (`beginPass`), or only records
    /// into it (`currentPass`).
    owner: bool,
}

impl RenderPass {
    /// See `RenderPass_Alloc`.
    pub fn alloc(&self, r: &mut Renderer, size: u32) -> *mut u8 {
        self.check(r, "alloc");
        r.pass_alloc(size)
    }

    /// Texture-fetch instancing with each instance's position relative to
    /// the eye (`InstanceItem`: the index at location 10, the position at
    /// location 11, 16 bytes), subtracted on the CPU in `f64` so the shader
    /// never adds two large floats (see `instance_field.rs`).
    pub fn draw_instanced_items(&self, r: &mut Renderer, mesh: &mut Mesh, items: &[InstanceItem]) {
        self.check(r, "drawInstancedItems");
        r.pass_require_open("drawInstancedItems");
        if items.is_empty() {
            return;
        }
        let (mesh, index_count) = mesh.resource_and_index_count(r);
        #[allow(unsafe_code)]
        // SAFETY: `InstanceItem` is repr(C), a u32 and three f32s, no padding.
        let bytes = unsafe {
            std::slice::from_raw_parts(items.as_ptr().cast::<u8>(), std::mem::size_of_val(items))
        };
        let at = r.data.vertex_ring.alloc_copy(bytes);
        r.pass_draw(PassCmd::DrawInstancedIndices {
            mesh,
            index_count,
            indices: at,
            count: items.len() as u32,
            rel: true,
        });
    }

    fn check(&self, r: &Renderer, what: &str) {
        let pass = &r.data.pass;
        if pass.serial != self.serial || pass.open.is_none() {
            let now = match &pass.open {
                Some(open) => format!("the open pass is '{open}'"),
                None => "no pass is open".to_string(),
            };
            panic!(
                "RenderPass '{}':{what}: this pass has ended ({now}); a handle is valid only until its pass finishes",
                self.label
            );
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl RenderPass {
    #[bind(meta = false)]
    pub fn finish(&mut self, r: &mut Renderer) {
        if !self.owner {
            panic!(
                "RenderPass '{}':finish: a handle from currentPass() only borrows the pass; the code that began it finishes it",
                self.label
            );
        }
        self.check(r, "finish");
        r.end_pass_intern();
    }

    /// Bind a pipeline (shader and fixed-function state) for the draws that
    /// follow.
    #[bind(meta = false)]
    pub fn set_pipeline(&self, r: &mut Renderer, pipeline: u32) {
        self.check(r, "setPipeline");
        r.pass_record("setPipeline", PassCmd::SetPipeline(PipelineId(pipeline)));
    }

    /// Stage pass input `slot` (0..3, group 3: texture units 12..15). All
    /// staged inputs are bound together before the next draw.
    #[bind(meta = false)]
    pub fn set_input(&self, r: &mut Renderer, slot: i32, view: &TexView, sampler: u32) {
        self.check(r, "setInput");
        r.pass_require_open("setInput");
        r.imm_flush();
        r.data
            .encoder
            .set_input(slot as usize, Some((*view, SamplerId(sampler as u16))));
    }

    /// Unbind pass input `slot`.
    #[bind(meta = false)]
    pub fn clear_input(&self, r: &mut Renderer, slot: i32) {
        self.check(r, "clearInput");
        r.pass_require_open("clearInput");
        r.imm_flush();
        r.data.encoder.set_input(slot as usize, None);
    }

    /// Bind a bind group created with `Renderer:createBindGroup` to its
    /// group's units.
    #[bind(meta = false)]
    pub fn set_bind_group(&self, r: &mut Renderer, group: i32, bind_group: &BindGroup) {
        self.check(r, "setBindGroup");
        r.pass_record(
            "setBindGroup",
            PassCmd::SetBindGroup {
                group: group as u8,
                id: bind_group.group_id(),
            },
        );
    }

    /// Draw `mesh` with the current pipeline.
    #[bind(meta = false)]
    pub fn draw_mesh(&self, r: &mut Renderer, mesh: &mut Mesh) {
        self.check(r, "drawMesh");
        r.pass_require_open("drawMesh");
        let (mesh, index_count) = mesh.resource_and_index_count(r);
        r.pass_draw(PassCmd::DrawMesh {
            mesh,
            first_index: 0,
            index_count,
        });
    }

    /// Instanced draw of `mesh`: one instance per `InstanceData` (model matrix,
    /// color, scale, as vertex attributes 4..9). The data
    /// is copied into the vertex ring, so the Lua array can be reused at once.
    #[bind(meta = false)]
    pub fn draw_mesh_instanced(
        &self,
        r: &mut Renderer,
        mesh: &mut Mesh,
        instances: &[InstanceData],
    ) {
        self.check(r, "drawMeshInstanced");
        r.pass_require_open("drawMeshInstanced");
        if instances.is_empty() {
            return;
        }
        let (mesh, index_count) = mesh.resource_and_index_count(r);
        #[allow(unsafe_code)]
        // SAFETY: `InstanceData` is repr(C) plain floats without padding.
        let bytes = unsafe {
            std::slice::from_raw_parts(
                instances.as_ptr().cast::<u8>(),
                std::mem::size_of_val(instances),
            )
        };
        let at = r.data.vertex_ring.alloc_copy(bytes);
        r.pass_draw(PassCmd::DrawMeshInstanced {
            mesh,
            index_count,
            instances: at,
            count: instances.len() as u32,
        });
    }

    /// Texture-fetch instancing: one instance per index, a `uint` attribute
    /// (location 10) that the vertex shader uses to `texelFetch` the instance
    /// transform from a static data texture (see `wvp_instanced_tex.glsl`).
    /// The indices are copied into the vertex ring (4 bytes per instance).
    #[bind(meta = false)]
    pub fn draw_instanced_indices(&self, r: &mut Renderer, mesh: &mut Mesh, indices: &[u32]) {
        self.check(r, "drawInstancedIndices");
        r.pass_require_open("drawInstancedIndices");
        if indices.is_empty() {
            return;
        }
        let (mesh, index_count) = mesh.resource_and_index_count(r);
        #[allow(unsafe_code)]
        // SAFETY: plain `u32`s viewed as bytes.
        let bytes = unsafe {
            std::slice::from_raw_parts(
                indices.as_ptr().cast::<u8>(),
                std::mem::size_of_val(indices),
            )
        };
        let at = r.data.vertex_ring.alloc_copy(bytes);
        r.pass_draw(PassCmd::DrawInstancedIndices {
            mesh,
            index_count,
            indices: at,
            count: indices.len() as u32,
            rel: false,
        });
    }

    /// Draw the built-in unit quad (pipeline vertex layout `Fullscreen`),
    /// scaled to the viewport by the vertex shader.
    #[bind(meta = false)]
    pub fn draw_fullscreen(&self, r: &mut Renderer) {
        self.check(r, "drawFullscreen");
        r.pass_draw(PassCmd::DrawFullscreen);
    }

    /// Restrict drawing to a sub-rectangle of the target. The UI projection
    /// follows the new size, like the viewport stack of old did.
    #[bind(meta = false)]
    pub fn set_viewport(&self, r: &mut Renderer, x: i32, y: i32, width: i32, height: i32) {
        self.check(r, "setViewport");
        r.pass_set_viewport([x, y, width, height]);
    }

    /// Restrict the draws that follow to `[x, y, width, height]`, until
    /// `clearScissor` or the end of the pass. A `ClipRect` pushed inside
    /// clips further: draws get the overlap of both.
    #[bind(meta = false)]
    pub fn set_scissor(&self, r: &mut Renderer, x: i32, y: i32, width: i32, height: i32) {
        self.check(r, "setScissor");
        r.pass_set_scissor(Some([x, y, width.max(0), height.max(0)]));
    }

    /// Drop the pass's own scissor; the `ClipRect` stack still applies.
    #[bind(meta = false)]
    pub fn clear_scissor(&self, r: &mut Renderer) {
        self.check(r, "clearScissor");
        r.pass_set_scissor(None);
    }

    /// Replace the model-view part of the UI transform (`mWorldViewUI`) for
    /// the draws that follow.
    #[bind(meta = false)]
    pub fn set_ui_transform(&self, r: &mut Renderer, transform: &Matrix) {
        self.check(r, "setUiTransform");
        r.pass_set_ui_transform(transform.to_cols_array());
    }
}

/// `pass:alloc(T)` backend: `size` zeroed bytes of uniform ring staging that
/// become the group-2 block of the next draw. The pointer is valid until the
/// next draw is recorded (the pass auto-flushes only at an `alloc` entry or
/// after a draw), so write the fields, then draw. Hand-written because the
/// FFI generator cannot return raw pointers; the Lua side casts the result
/// to `T*` (see `ffi_ext/RenderPass.lua`).
///
/// Like a generated wrapper, it takes pointers and checks them (nil from Lua
/// is an engine error, not a null reference), and a panic in here (a pass
/// that has ended, a block larger than a ring chunk) is caught and reported
/// with the Lua traceback instead of aborting at the `extern` boundary.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C-unwind" fn RenderPass_Alloc(
    pass: *const RenderPass,
    r: *mut Renderer,
    size: u32,
) -> *mut u8 {
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        // SAFETY: Lua passes a pointer to its live pass handle, or nil.
        let Some(pass) = (unsafe { pass.as_ref() }) else {
            panic!("RenderPass_Alloc: 'self' is nil");
        };
        // SAFETY: Lua passes a pointer to the engine's renderer, or nil.
        let Some(r) = (unsafe { r.as_mut() }) else {
            panic!("RenderPass_Alloc: 'r' is nil");
        };
        pass.alloc(r, size)
    }));
    match result {
        Ok(ptr) => ptr,
        Err(err) => internal::ffi_panicked("RenderPass_Alloc", &*err),
    }
}

impl Renderer {
    /// Begin a render pass: bind the attachments, size the viewport, apply
    /// the load ops, and set up the pass's group-0 state (view block and
    /// environment). Only one pass may be open at a time.
    pub fn begin_pass_intern(&mut self, desc: &RenderPassDesc) -> RenderPass {
        Profiler::begin("RenderPass_Begin");
        if let Some(open) = &self.data.pass.open {
            panic!(
                "beginPass('{}'): pass '{open}' is still open (passes cannot nest; call finish() first)",
                desc.label
            );
        }
        desc.validate();

        self.begin_render_pass(Box::new(desc.clone()));

        let viewport = [0, 0, desc.extent[0] as i32, desc.extent[1] as i32];
        let camera = self.data.camera;
        let pass = &mut self.data.pass;
        pass.open = Some(desc.label.clone());
        pass.serial += 1;
        pass.extent = desc.extent;
        pass.is_window = desc.backbuffer;
        pass.viewport = viewport;
        pass.user_pipeline = None;
        pass.bound_pipeline = None;
        pass.scissor = None;
        pass.draw_block = None;
        pass.view = ViewBlock::new(&camera, viewport, desc.backbuffer);
        // Every wgpu pass starts without a scissor; the first draw sends the
        // one it needs.
        self.data.clip_emitted = None;
        // Group-3 inputs belong to one pass. Staged inputs used to outlive it,
        // so a later pass re-sent every slot ever set, including views of
        // textures destroyed since (`bind view: texture ... not found`).
        self.data.encoder.inputs = Default::default();
        self.data.encoder.inputs_dirty = false;

        self.pass_emit_view();
        self.pass_emit_environment();
        Profiler::end();

        RenderPass {
            label: desc.label.clone(),
            serial: self.data.pass.serial,
            owner: true,
        }
    }

    pub fn end_pass_intern(&mut self) {
        Profiler::begin("RenderPass_End");
        if self.data.pass.open.take().is_none() {
            panic!("RenderPass finish(): no pass is open");
        }
        self.data.draw_alloc_flush = None;
        // Hand the recorded commands over before the pass ends.
        self.flush_pass_encoder();
        self.end_render_pass();
        Profiler::end();
    }

    /// A handle on the open pass for code that records into it without owning
    /// it (it cannot `finish` it).
    pub fn current_pass_intern(&self) -> RenderPass {
        let label = self
            .data
            .pass
            .open
            .clone()
            .unwrap_or_else(|| panic!("currentPass(): no render pass is open"));
        RenderPass {
            label,
            serial: self.data.pass.serial,
            owner: false,
        }
    }

    /// Size of the open pass's viewport, or of the last pass's target when
    /// none is open (what `ClipRect` and screen capture measure against).
    pub fn target_size(&self) -> IVec2 {
        let pass = &self.data.pass;
        if pass.open.is_some() {
            IVec2::new(pass.viewport[2], pass.viewport[3])
        } else {
            IVec2::new(pass.extent[0] as i32, pass.extent[1] as i32)
        }
    }

    pub(crate) fn pass_require_open(&self, what: &str) {
        if self.data.pass.open.is_none() {
            panic!("RenderPass:{what}: the pass is not open (it was finished, or never began)");
        }
    }

    /// Record `cmd` into the open pass.
    pub(crate) fn pass_record(&mut self, what: &str, cmd: PassCmd) {
        self.pass_require_open(what);
        self.imm_flush();
        if let PassCmd::SetPipeline(id) = &cmd {
            self.data.pass.user_pipeline = Some(*id);
            self.data.pass.bound_pipeline = Some(*id);
        }
        self.data.encoder.push(cmd);
    }

    /// Record a draw: pending inputs go out first, and a full buffer flushes.
    pub(crate) fn pass_draw(&mut self, cmd: PassCmd) {
        self.pass_require_open("draw");
        self.check_late_alloc();
        self.imm_flush();
        // The batcher binds its own pipelines in between: the caller's comes
        // back before their draw.
        if let Some(user) = self.data.pass.user_pipeline
            && self.data.pass.bound_pipeline != Some(user)
        {
            self.data.pass.bound_pipeline = Some(user);
            self.data.encoder.push(PassCmd::SetPipeline(user));
        }
        let want = self.imm_scissor();
        self.pass_apply_scissor(want);
        let encoder = &mut self.data.encoder;
        if encoder.inputs_dirty {
            encoder.inputs_dirty = false;
            let inputs = encoder.inputs;
            encoder.push_inputs(inputs);
        }
        encoder.push(cmd);
        if encoder.len() >= PASS_FLUSH_LIMIT {
            self.flush_pass_encoder();
        }
    }

    pub(crate) fn pass_alloc(&mut self, size: u32) -> *mut u8 {
        self.pass_require_open("alloc");
        self.imm_flush();
        if self.data.encoder.len() >= PASS_FLUSH_LIMIT {
            self.flush_pass_encoder();
        }
        let (at, ptr) = self.data.ring.alloc(size);
        self.data.encoder.push(PassCmd::SetDraw { at, size });
        self.data.pass.draw_block = Some((at, size));
        self.data.draw_alloc_flush = Some(self.data.pass_flushes);
        ptr
    }

    /// The block of the last `RenderPass:alloc` was flushed before this draw:
    /// whatever the caller wrote into it after that flush never reaches the
    /// GPU. Reported once, in debug builds.
    fn check_late_alloc(&mut self) {
        let Some(at) = self.data.draw_alloc_flush.take() else {
            return;
        };
        if cfg!(debug_assertions) && at != self.data.pass_flushes && !self.data.late_alloc_warned {
            self.data.late_alloc_warned = true;
            let pass = self.data.pass.open.as_deref().unwrap_or("?");
            warn!(
                "RenderPass '{pass}': the block from alloc() was flushed before its draw; \
                 write it right after alloc(), before other render calls"
            );
        }
    }

    /// Send everything recorded so far, plus the uniform bytes it
    /// references, to the executor.
    pub(crate) fn flush_pass_encoder(&mut self) {
        self.imm_flush();
        if self.data.encoder.is_empty()
            && !self.data.ring.has_pending()
            && !self.data.vertex_ring.has_pending()
        {
            return;
        }
        // Ring memory and pass command batches the executor finished with come
        // back before the next chunk or batch is needed.
        self.reclaim_chunks();
        let uniforms = self.data.ring.take_pending();
        let vertices = self.data.vertex_ring.take_pending();
        let slot = self.data.ring.slot();
        let batch = self.data.encoder.take_batch(slot, uniforms, vertices);
        self.data.pass_flushes += 1;
        self.send_pass_commands(batch);
    }

    /// Upload the pass's current `ViewBlock` and bind it. Passes of a frame
    /// that share a camera, size and UI transform share one upload.
    fn pass_emit_view(&mut self) {
        let view = self.data.pass.view;
        let frame = self.data.frame_index;
        let at = match self.data.last_view {
            Some((last, at, last_frame))
                if last_frame == frame && last.as_bytes() == view.as_bytes() =>
            {
                at
            }
            _ => {
                let at = self.data.ring.alloc_copy(view.as_bytes());
                self.data.last_view = Some((view, at, frame));
                at
            }
        };
        self.data.encoder.push(PassCmd::SetView {
            block: at,
            size: ViewBlock::SIZE,
        });
    }

    /// Every pass binds the environment: cheap on the executor (its unit
    /// cache skips unchanged binds) and robust against anything else that
    /// touches the group-0 units.
    fn pass_emit_environment(&mut self) {
        let env = &self.data.environment;
        let cmd = PassCmd::SetEnvironment {
            env_map: env.env_map.as_ref().map(|t| t.resource_id()),
            ir_map: env.ir_map.as_ref().map(|t| t.resource_id()),
        };
        self.data.encoder.push(cmd);
    }

    fn pass_set_viewport(&mut self, viewport: [i32; 4]) {
        self.pass_require_open("setViewport");
        self.imm_flush();
        let is_window = self.data.pass.is_window;
        self.data.pass.viewport = viewport;
        self.data.pass.view.set_viewport(viewport, is_window);
        self.data.encoder.push(PassCmd::SetViewport(viewport));
        self.pass_emit_view();
    }

    fn pass_set_ui_transform(&mut self, m: [f32; 16]) {
        self.pass_require_open("setUiTransform");
        self.imm_flush();
        self.data.pass.view.m_world_view_ui = m;
        self.pass_emit_view();
    }

    /// Set the camera every pass that begins from now on (and the open pass)
    /// renders with: view and projection matrices and the direction and color
    /// of the primary light. Rendering is camera-relative, so the eye stays at
    /// the origin.
    pub fn set_camera_intern(
        &mut self,
        view: &Matrix,
        proj: &Matrix,
        star_dir: Vec3,
        star_color: Vec3,
    ) {
        let camera = &mut self.data.camera;
        camera.view = glam::Mat4::from_cols_array(&view.to_cols_array());
        camera.proj = glam::Mat4::from_cols_array(&proj.to_cols_array());
        camera.star_dir = star_dir;
        camera.star_color = star_color;
        if self.data.pass.open.is_some() {
            self.imm_flush();
            let pass = &mut self.data.pass;
            let rebuilt = ViewBlock::new(&self.data.camera, pass.viewport, pass.is_window);
            let ui = pass.view.m_world_view_ui;
            pass.view = ViewBlock {
                m_world_view_ui: ui,
                ..rebuilt
            };
            self.pass_emit_view();
        }
    }

    /// Set the simulated shader time (seconds, wrapped periodically) exposed as
    /// `shaderTime` (`ubo_time.x`) in `ViewBlock`.
    pub fn set_shader_time_intern(&mut self, seconds: f32) {
        self.data.camera.shader_time = seconds;
    }

    /// Set the environment cube maps (`envMap`, `irMap`; group 0) for the
    /// passes that begin from now on and the open pass.
    pub fn set_environment_intern(
        &mut self,
        env_map: &crate::render::TexCube,
        ir_map: &crate::render::TexCube,
    ) {
        self.data.environment.env_map = Some(env_map.clone());
        self.data.environment.ir_map = Some(ir_map.clone());
        if self.data.pass.open.is_some() {
            self.imm_flush();
            self.pass_emit_environment();
        }
    }

    /// Set the open pass's own scissor (see `RenderPass::set_scissor`).
    pub(crate) fn pass_set_scissor(&mut self, rect: Option<[i32; 4]>) {
        self.pass_require_open("setScissor");
        self.data.pass.scissor = rect;
    }

    /// Send `want` (see `imm_scissor`) to the open pass if the pass does not
    /// have it yet. This is the only place that records `SetScissor`.
    pub(crate) fn pass_apply_scissor(&mut self, want: ScissorUpdate) {
        if self.data.clip_emitted == Some(want) {
            return;
        }
        self.data.clip_emitted = Some(want);
        let rect = match want {
            ScissorUpdate::Disable => None,
            ScissorUpdate::Set {
                x,
                y,
                width,
                height,
            } => Some([x, y, width, height]),
        };
        self.data.encoder.push(PassCmd::SetScissor(rect));
    }

    /// Frame boundary: the uniform ring moves on to the next slot.
    pub(crate) fn pass_end_frame(&mut self) {
        if let Some(open) = &self.data.pass.open {
            panic!("end of frame with render pass '{open}' still open");
        }
        self.flush_pass_encoder();
        self.data.frame_index += 1;
        let frame = self.data.frame_index;
        self.data.ring.begin_frame(frame);
        self.data.vertex_ring.begin_frame(frame);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::{CHUNK_SIZE, ClipRect};

    /// The executor hands ring memory back after uploading it: a chunk that
    /// filled up comes back whole and is reused.
    #[test]
    fn ring_chunks_come_back_from_the_executor() {
        let mut r = Renderer::without_gpu();
        r.data.ring.alloc(CHUNK_SIZE as u32 - 256);
        r.data.ring.alloc(1024); // fills chunk 0, opens chunk 1
        r.data.vertex_ring.alloc_copy(&[1u8; 64]);
        r.flush_pass_encoder();

        // A blocking round trip: the executor has processed the commands.
        assert!(r.sync());
        r.reclaim_chunks();
        assert_eq!(r.data.ring.spare_chunks(), 1, "the full uniform chunk");
        assert_eq!(
            r.data.vertex_ring.spare_chunks(),
            0,
            "a small run is not a chunk"
        );

        // The next chunk that fills up reuses the returned memory.
        r.data.ring.alloc(CHUNK_SIZE as u32 - 256);
        r.data.ring.alloc(1024);
        assert_eq!(r.data.ring.spare_chunks(), 0);
    }

    fn recorded_scissors(r: &Renderer) -> Vec<Option<[i32; 4]>> {
        r.data
            .encoder
            .cmds
            .iter()
            .filter_map(|cmd| match cmd {
                PassCmd::SetScissor(rect) => Some(*rect),
                _ => None,
            })
            .collect()
    }

    /// The pass scissor holds from the first draw on (the first draw of a
    /// pass used to replace it with the empty clip stack's "no scissor"),
    /// and a `ClipRect` inside it clips to the overlap of both.
    #[test]
    fn pass_scissor_applies_from_the_first_draw_and_meets_the_clip_stack() {
        let mut r = Renderer::without_gpu();
        let mut desc = RenderPassDesc::new("scissor");
        desc.backbuffer(64, 64, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);
        let mut pass = r.begin_pass_intern(&desc);

        pass.set_scissor(&mut r, 8, 8, 32, 32);
        pass.draw_fullscreen(&mut r);
        pass.draw_fullscreen(&mut r);
        assert_eq!(recorded_scissors(&r), [Some([8, 8, 32, 32])]);

        // Rows 0..16 from the top of a 64-high target are y 48..64.
        ClipRect::push(&mut r, 0.0, 0.0, 64.0, 16.0);
        pass.draw_fullscreen(&mut r);
        ClipRect::pop(&mut r);
        pass.clear_scissor(&mut r);
        pass.draw_fullscreen(&mut r);
        assert_eq!(
            recorded_scissors(&r),
            [Some([8, 8, 32, 32]), Some([8, 48, 32, 0]), None]
        );
        pass.finish(&mut r);
    }

    fn window_pass(r: &mut Renderer, label: &str) -> RenderPass {
        let mut desc = RenderPassDesc::new(label);
        desc.backbuffer(16, 16, LoadOp::Load, 0.0, 0.0, 0.0, 0.0);
        r.begin_pass_intern(&desc)
    }

    #[test]
    #[should_panic(
        expected = "RenderPass 'first':drawFullscreen: this pass has ended (the open pass is 'second')"
    )]
    fn a_finished_pass_handle_cannot_draw_into_the_next_pass() {
        let mut r = Renderer::without_gpu();
        let mut first = window_pass(&mut r, "first");
        first.finish(&mut r);
        let _second = window_pass(&mut r, "second");
        first.draw_fullscreen(&mut r);
    }

    #[test]
    #[should_panic(expected = "RenderPass 'first':alloc: this pass has ended (no pass is open)")]
    fn a_finished_pass_handle_cannot_alloc() {
        let mut r = Renderer::without_gpu();
        let mut first = window_pass(&mut r, "first");
        first.finish(&mut r);
        first.alloc(&mut r, 16);
    }

    #[test]
    #[should_panic(expected = "only borrows the pass")]
    fn a_borrowed_handle_cannot_finish() {
        let mut r = Renderer::without_gpu();
        let _owner = window_pass(&mut r, "owned");
        let mut borrowed = r.current_pass_intern();
        borrowed.draw_fullscreen(&mut r); // recording through it is fine
        borrowed.finish(&mut r);
    }

    /// Finished `PassCommands` batches return from the executor and are reused
    /// on subsequent flushes without allocating fresh command buffers.
    #[test]
    fn pass_command_batches_come_back_from_the_executor_and_are_reused() {
        let mut r = Renderer::without_gpu();
        let mut pass = window_pass(&mut r, "recycle");

        // Flush 1: pool is empty, so `take_batch` allocates a fresh batch.
        pass.draw_fullscreen(&mut r);
        r.flush_pass_encoder();
        assert!(r.sync());
        r.reclaim_chunks();
        assert_eq!(r.data.encoder.spare_batches(), 1);

        // Remember the two command buffer pointers now owned by `encoder.cmds`
        // and the single pooled batch; subsequent flushes should only swap them.
        let ptr_a = r.data.encoder.cmds.as_ptr();
        pass.draw_fullscreen(&mut r);
        r.flush_pass_encoder();
        // The pooled batch was popped and swapped into `encoder.cmds`.
        assert_eq!(r.data.encoder.spare_batches(), 0);
        let ptr_b = r.data.encoder.cmds.as_ptr();
        assert_ne!(ptr_a, ptr_b);

        assert!(r.sync());
        r.reclaim_chunks();
        assert_eq!(r.data.encoder.spare_batches(), 1);

        // Flush 3 swaps back to `ptr_a` without allocating a third buffer.
        pass.draw_fullscreen(&mut r);
        r.flush_pass_encoder();
        assert_eq!(r.data.encoder.spare_batches(), 0);
        assert_eq!(r.data.encoder.cmds.as_ptr(), ptr_a);

        pass.finish(&mut r);
        assert!(r.sync());
        r.reclaim_chunks();
        assert_eq!(r.data.encoder.spare_batches(), 1);
    }

    /// Both `pass_draw` (dirty staged inputs) and `imm_flush` (textured
    /// immediate-mode draws) record `PassCmd::SetInputs(index)` entries backed
    /// by `PassEncoder::recorded_inputs`.
    #[test]
    fn side_array_inputs_record_for_imm_flush_and_pass_draw() {
        use crate::render::{Imm2DVertex, ResourceId, Samplers, ViewDim};

        let mut r = Renderer::without_gpu();
        let mut pass = window_pass(&mut r, "inputs");
        let view_a = TexView::full(ResourceId(10), ViewDim::D2, [16, 16]);
        let view_b = TexView::full(ResourceId(20), ViewDim::D2, [16, 16]);
        let sampler = Samplers::LinearClamp.id();

        // 1. Dirty pass input emitted by `pass_draw`.
        pass.set_input(&mut r, 1, &view_b, u32::from(sampler.0));
        pass.draw_fullscreen(&mut r);

        // 2. Textured immediate-mode draw flushed before the next `pass_draw`,
        //    which emits slot 0 = `view_a` and marks `inputs_dirty` so the
        //    subsequent `pass_draw` restores slot 1 = `view_b`.
        let vert = Imm2DVertex {
            pos: [0.0, 0.0],
            uv: [0.0, 0.0],
            color: [1.0; 4],
            p: [0.0; 4],
            q: [0.0; 4],
            r: [0.0; 4],
        };
        r.imm_push2d(PipelineId(0), Some((view_a, sampler)), &[vert, vert, vert]);
        pass.draw_fullscreen(&mut r);

        let set_input_indices: Vec<u32> = r
            .data
            .encoder
            .cmds
            .iter()
            .filter_map(|cmd| match cmd {
                PassCmd::SetInputs(idx) => Some(*idx),
                _ => None,
            })
            .collect();
        assert_eq!(set_input_indices, vec![0, 1, 2]);
        assert_eq!(r.data.encoder.recorded_inputs.len(), 3);
        assert_eq!(
            r.data.encoder.recorded_inputs[0],
            [None, Some((view_b, sampler)), None, None]
        );
        assert_eq!(
            r.data.encoder.recorded_inputs[1],
            [Some((view_a, sampler)), None, None, None]
        );
        assert_eq!(
            r.data.encoder.recorded_inputs[2],
            [None, Some((view_b, sampler)), None, None]
        );

        pass.finish(&mut r);
    }

    /// Returning more batches than `PASS_BATCH_POOL_LIMIT` drops the excess so
    /// bursty frames cannot retain unbounded memory.
    #[test]
    fn pass_command_batch_pool_is_capped() {
        use crate::render::{PASS_BATCH_POOL_LIMIT, PassCommands, PassEncoder};

        let mut encoder = PassEncoder::new();
        for _ in 0..PASS_BATCH_POOL_LIMIT + 8 {
            encoder.recycle(Box::new(PassCommands {
                slot: 0,
                uniforms: Vec::new(),
                vertices: Vec::new(),
                inputs: Vec::new(),
                cmds: Vec::new(),
            }));
        }
        assert_eq!(encoder.spare_batches(), PASS_BATCH_POOL_LIMIT);

        let _batch = encoder.take_batch(0, Vec::new(), Vec::new());
        assert_eq!(encoder.spare_batches(), PASS_BATCH_POOL_LIMIT - 1);
    }
}
