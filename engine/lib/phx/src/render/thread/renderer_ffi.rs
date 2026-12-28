use glam::Vec3;

use crate::math::Matrix;
use crate::render::{
    BindGroup, BindGroupDesc, GpuCapture, ReadSource, ReadbackTicket, RenderPass, RenderPassDesc,
    Renderer, Tex2D, TexCube, TexFormat, TexView, view_region,
};
use crate::system::{Bytes, Metric};

// =============================================================================
// FFI-exposed Renderer API
//
// These are thin Lua-facing wrappers: they convert Lua-friendly primitives
// (ints, separate floats, ...) into the native types the per-command methods
// on `Renderer` (defined in `renderer_threaded.rs`)
// expect, then call those directly. The per-command methods carry an
// `_intern` suffix so these wrappers can keep the plain, Lua-facing name
// without clashing with them by name.
// =============================================================================

#[luajit_ffi_gen::luajit_ffi]
impl Renderer {
    // === Frame Management ===

    /// Synchronize with the render thread (wait for all commands to complete)
    pub fn sync(&mut self) -> bool {
        self.sync_intern()
    }

    /// Block until the GPU has finished everything recorded so far, e.g. to
    /// time a piece of GPU work. `sync` only waits for the render thread.
    pub fn gpu_finish(&mut self) {
        Metric::Flush.inc();
        self.wait_for_gpu();
    }

    /// Whether cubes can be generated in `TexFormat.BC6H` here: every desktop
    /// adapter can, some mobile ones can't. Without it `TexGen` makes them
    /// `RG11B10F`, at four times the memory.
    pub fn has_compressed_hdr(&self) -> bool {
        self.data.compressed_hdr
    }

    // === Frame stats (last completed frame; used by LTHEORY_CAPTURE) ===

    /// Draw calls of the last frame (mesh + immediate + instanced).
    pub fn stats_draw_calls(&mut self) -> u64 {
        let s = self.get_stats();
        s.draw_mesh_calls + s.draw_immediate_calls + s.draw_instanced_calls
    }

    /// Render-thread execute time of the last frame, in microseconds.
    pub fn stats_frame_time_us(&mut self) -> u64 {
        self.get_stats().last_frame_time_us
    }

    /// Time the render thread sat blocked waiting for commands in the last
    /// frame (producer starvation), microseconds.
    pub fn stats_recv_wait_us(&mut self) -> u64 {
        self.get_stats().recv_wait_us
    }

    /// Time the render thread spent blocked in the buffer swap (vsync/GPU
    /// back-pressure) in the last frame, microseconds.
    pub fn stats_present_wait_us(&mut self) -> u64 {
        self.get_stats().present_wait_us
    }

    /// Time the render thread waited in the last frame for the GPU to be done with an earlier one,
    /// microseconds: part of `stats_frame_time_us`.
    pub fn stats_gpu_wait_us(&mut self) -> u64 {
        self.get_stats().gpu_wait_us
    }

    /// Command buffers the last frame submitted.
    pub fn stats_submits(&mut self) -> u64 {
        self.get_stats().submits
    }

    /// Time the last frame took to close and submit its command buffers, microseconds.
    pub fn stats_submit_us(&mut self) -> u64 {
        self.get_stats().submit_us
    }

    /// Time the last frame took to write buffers and textures, microseconds.
    pub fn stats_upload_us(&mut self) -> u64 {
        self.get_stats().upload_us
    }

    /// Time the last frame took to make shaders and pipelines, microseconds.
    pub fn stats_pipeline_us(&mut self) -> u64 {
        self.get_stats().pipeline_us
    }

    /// Frames the render thread has completed (to de-duplicate stats samples).
    pub fn stats_frame_count(&mut self) -> u64 {
        self.get_stats().frame_count
    }

    /// Commands the render thread processed in the last frame.
    pub fn stats_commands(&mut self) -> u64 {
        self.get_stats().commands
    }

    /// Time the main thread spent blocked in the last frame end, microseconds.
    pub fn stats_main_wait_us(&self) -> u64 {
        self.get_main_thread_wait_us()
    }

    pub fn stats_vertices(&mut self) -> u64 {
        self.get_stats().vertices_drawn
    }

    /// Render passes begun in the last frame.
    pub fn stats_passes(&mut self) -> u64 {
        self.get_stats().passes
    }

    /// Pipeline (program) switches in the last frame: binds that changed the program.
    pub fn stats_pipeline_switches(&mut self) -> u64 {
        let s = self.get_stats();
        s.shader_bind_commands
            .saturating_sub(s.shader_redundant_binds)
    }

    /// Bind groups bound in the last frame.
    pub fn stats_bind_group_switches(&mut self) -> u64 {
        self.get_stats().bind_group_switches
    }

    /// Immediate-mode (UI) vertices in the last frame.
    pub fn stats_imm_vertices(&mut self) -> u64 {
        self.get_stats().immediate_vertices
    }

    /// Resource census: pipelines, samplers, bind groups, textures, meshes
    /// (`u64::MAX` = n/a on this backend).
    pub fn stats_pipelines(&mut self) -> u64 {
        self.get_stats().pipelines_cached
    }
    pub fn stats_samplers(&mut self) -> u64 {
        self.get_stats().samplers
    }
    pub fn stats_bind_groups(&mut self) -> u64 {
        self.get_stats().bind_groups
    }
    pub fn stats_textures(&mut self) -> u64 {
        self.get_stats().textures
    }
    pub fn stats_meshes(&mut self) -> u64 {
        self.get_stats().meshes
    }

    /// Approximate GPU memory of all live textures, bytes (`u64::MAX` = n/a).
    pub fn stats_texture_bytes(&mut self) -> u64 {
        self.get_stats().texture_bytes
    }

    // === GPU time (timestamp queries; results are a few frames old) ===

    /// The backend times render passes (and `LTHEORY_GPU_TIMING` is not 0).
    pub fn stats_gpu_available(&mut self) -> bool {
        self.get_stats().gpu.available
    }

    /// Frames of GPU timing measured so far (changes when a new one arrives).
    pub fn stats_gpu_frames(&mut self) -> u64 {
        self.get_stats().gpu.measured_frames
    }

    /// GPU time of the last measured frame, first pass start to last pass
    /// end, microseconds.
    pub fn stats_gpu_total_us(&mut self) -> u32 {
        self.get_stats().gpu.total_us
    }

    /// Exponential average of `stats_gpu_total_us`.
    pub fn stats_gpu_total_smooth_us(&mut self) -> u32 {
        self.get_stats().gpu.total_smooth_us
    }

    /// Sum of the GPU time of all passes of the last measured frame (no gaps).
    pub fn stats_gpu_busy_us(&mut self) -> u32 {
        self.get_stats().gpu.busy_us
    }

    /// Number of passes in the per-pass list, heaviest first (at most 32).
    pub fn stats_gpu_pass_count(&mut self) -> u32 {
        self.get_stats().gpu.count
    }

    /// Label of the `i`-th heaviest pass (0-based), empty if out of range.
    pub fn stats_gpu_pass_label(&mut self, i: u32) -> String {
        let g = &self.get_stats().gpu;
        if i < g.count {
            crate::render::gpu_label(g.label[i as usize])
        } else {
            String::new()
        }
    }

    /// GPU time of the `i`-th heaviest pass in the last measured frame, microseconds.
    pub fn stats_gpu_pass_us(&mut self, i: u32) -> u32 {
        let g = &self.get_stats().gpu;
        if i < g.count { g.us[i as usize] } else { 0 }
    }

    /// Exponential average of the GPU time of the `i`-th heaviest pass, microseconds.
    pub fn stats_gpu_pass_smooth_us(&mut self, i: u32) -> u32 {
        let g = &self.get_stats().gpu;
        if i < g.count {
            g.smooth_us[i as usize]
        } else {
            0
        }
    }

    /// The `n` heaviest passes (smoothed ms) as `label=ms` pairs separated by `,`
    /// (for logs and capture output); empty when n/a.
    pub fn stats_gpu_summary(&mut self, n: u32) -> String {
        let g = &self.get_stats().gpu;
        let mut out = String::new();
        for i in 0..(g.count.min(n) as usize) {
            if i > 0 {
                out.push(',');
            }
            out.push_str(&format!(
                "{}={:.2}",
                crate::render::gpu_label(g.label[i]).replace([' ', ',', '='], "_"),
                g.smooth_us[i] as f64 / 1000.0
            ));
        }
        out
    }

    /// Times each GPU pass on its own from the next frame on: 1 whole passes, 2 the materials within them
    /// as well, 0 stops it. The frames take longer meanwhile, and the ordinary GPU times stand still. The
    /// figures add up from the start of a capture (`gpuCaptureReport`).
    pub fn gpu_capture(&mut self, mode: u32) {
        self.set_gpu_capture(match mode {
            0 => GpuCapture::Off,
            1 => GpuCapture::Passes,
            _ => GpuCapture::Materials,
        });
    }

    /// Frames measured so far by the running or the last `gpuCapture`.
    pub fn gpu_capture_frames(&self) -> u32 {
        crate::render::gpu_capture_frames()
    }

    /// What the running or the last `gpuCapture` measured, a line a pass (or material), the costliest
    /// first: its microseconds a frame, how many wgpu passes a frame it was and its label, separated by
    /// tabs. A last line labelled `(untimed)` counts the passes a frame that found no timer left.
    pub fn gpu_capture_report(&self) -> String {
        crate::render::gpu_capture_report()
    }

    /// The textures alive in the running or the last `gpuCapture`, a line a kind (dimension, size,
    /// format and mip levels), the largest first: its bytes in all, how many there are and the kind,
    /// separated by tabs.
    pub fn gpu_capture_textures(&self) -> String {
        crate::render::gpu_capture_textures()
    }

    /// Uniform ring bytes allocated in the last completed frame.
    pub fn stats_uniform_bytes(&self) -> u64 {
        self.data.ring.last_frame_bytes()
    }

    /// Vertex ring bytes allocated in the last completed frame.
    pub fn stats_vertex_bytes(&self) -> u64 {
        self.data.vertex_ring.last_frame_bytes()
    }

    /// Startup backend description as `key=value` lines: `backend=wgpu`, then
    /// the wgpu adapter info, surface format and present mode.
    /// Empty until the render thread is up; query once and cache.
    pub fn backend_info(&self) -> String {
        self.backend_info_intern()
    }

    // === Readback ===

    /// Read the `w` x `h` texels at `x`, `y` of `view` (its mip level, face or
    /// layer) as `fmt` and wait for them: rows from the first up, tightly
    /// packed, in the layout of `fmt` (the texture is converted if it is
    /// stored differently). **Stalls until the GPU has produced the data**:
    /// for screenshots, tests and tools only, never in a frame. Empty `Bytes`
    /// if the read failed.
    pub fn read_sync(
        &mut self,
        view: &TexView,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        fmt: TexFormat,
    ) -> Bytes {
        let region = view_region(view, x, y, w, h);
        Bytes::from_vec(self.read_texture_sync(ReadSource::Texture(view.tex), region, fmt))
    }

    /// Start reading the `w` x `h` texels at `x`, `y` of `view` as `fmt`
    /// without waiting. Poll the ticket (`:ready()`) once per frame; the data
    /// arrives two or three frames later. See `ReadbackTicket`.
    pub fn read_async(
        &mut self,
        view: &TexView,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        fmt: TexFormat,
    ) -> ReadbackTicket {
        let region = view_region(view, x, y, w, h);
        self.read_texture_async(ReadSource::Texture(view.tex), region, fmt)
    }

    // === Render Passes ===

    /// Begin a render pass on `desc`'s attachments. Only one pass may be open
    /// at a time; end it with `RenderPass:finish()`.
    pub fn begin_pass(&mut self, desc: &RenderPassDesc) -> RenderPass {
        self.begin_pass_intern(desc)
    }

    /// The open pass, for code that records into it without owning it (for
    /// example UI widgets calling `pass:setUiTransform`). It cannot `finish`
    /// the pass. Errors if no pass is open.
    pub fn current_pass(&self) -> RenderPass {
        self.current_pass_intern()
    }

    // === Window Operations ===

    /// Signal resize
    pub fn resize(&mut self, width: u32, height: u32) {
        self.resize_intern(width, height);
    }

    /// Signal swap buffers (frame end)
    pub fn swap_buffers(&mut self) {
        self.swap_buffers_intern();
    }

    // === Frame group (group 0) ===

    /// Set the camera of the passes that begin from now on (and of the open
    /// pass): view and projection matrices and the direction towards the
    /// primary light. Rendering is camera-relative, so the eye is the origin.
    /// Replaces the old shader-variable stack and the camera UBO update.
    pub fn set_camera(&mut self, view: &Matrix, proj: &Matrix, star_dir: &Vec3) {
        self.set_camera_intern(view, proj, *star_dir);
    }

    /// Set the strength of the space haze (the fog, its glow and the veil over
    /// the backdrop; `res/shader/include/space_fog.glsl`) of the passes that
    /// begin from now on (and of the open pass): 1 is the shaders' own, 0 none.
    pub fn set_space_haze(&mut self, strength: f32) {
        self.set_space_haze_intern(strength.max(0.0));
    }

    /// Set what the light of the environment maps (`setEnvironment`) is times,
    /// linear, wherever the shaders read it: the sky itself, the haze, the
    /// ambient light and the reflections (`skyBrightness`,
    /// `res/shader/include/view_block.glsl`). For the passes that begin from now
    /// on (and the open pass); 1 is the maps as they are.
    pub fn set_sky_brightness(&mut self, brightness: f32) {
        self.set_sky_brightness_intern(brightness.max(0.0));
    }

    /// Keep the driver's compiled pipelines in `dir` (the user's files), read back at the next start:
    /// where the backend has such a cache (Vulkan's); nothing on the others (Metal keeps its own).
    pub fn set_pipeline_cache_dir(&mut self, dir: &str) {
        self.set_pipeline_cache_dir_intern(dir);
    }

    /// A pipeline a frame had to wait for, each once: its shader's resource id, what it draws to (for
    /// `warm_pipeline_for`) and its state (`PipelineDesc::encode_state`), tab after tab; empty when there
    /// is none.
    pub fn take_late_pipeline(&mut self) -> String {
        match super::command_executor_wgpu::take_late() {
            Some((id, targets)) => match self.data.pipelines.desc_of(id) {
                Some(desc) => format!("{}\t{targets}\t{}", desc.shader.0, desc.encode_state()),
                None => String::new(),
            },
            None => String::new(),
        }
    }

    /// Have a pipeline made ahead of its first draw, off the render thread, for passes to `targets` (as
    /// `take_late_pipeline` gives them, in this run or an earlier one); nothing for targets it doesn't
    /// know. With `meshes`, for the mesh draw its shader is made for.
    pub fn warm_pipeline_for(&mut self, pipeline: u32, targets: &str, meshes: bool) {
        self.warm_pipeline_for_intern(pipeline, targets, meshes);
    }

    /// Set the star's light colour the shaders read (the haze's glow on what
    /// is drawn after the lighting composite: rings, atmospheres) for the
    /// passes that begin from now on (and the open pass).
    pub fn set_star_light(&mut self, color: &Vec3) {
        self.set_star_light_intern(*color);
    }

    /// Set the time, in seconds, the shaders animate by (`shaderTime`: a
    /// station's blinking lights) for the passes that begin from now on (and
    /// the open pass). Simulated time, kept short (wrapped) for precision.
    pub fn set_shader_time(&mut self, seconds: f32) {
        self.set_shader_time_intern(seconds);
    }

    /// Set the environment cube maps (`envMap` and `irMap` of group 0) of the
    /// passes that begin from now on (and of the open pass). Replaces
    /// the old per-shader `envMap`/`irMap` variables.
    pub fn set_environment(&mut self, env_map: &TexCube, ir_map: &TexCube) {
        self.set_environment_intern(env_map, ir_map);
    }

    /// Set the space fog's froxel grid (`fogGrid` of group 0,
    /// `res/shader/include/fog_grid.glsl`) of the passes that begin from now
    /// on (and of the open pass). Without one, shaders read the default white
    /// texture: no-fog frames bind a grid that holds no fog instead.
    pub fn set_fog_grid(&mut self, grid: &Tex2D) {
        self.set_fog_grid_intern(Some(grid));
    }

    // === Binding model objects ===

    /// Create a bind group from `desc`; bind it in a pass with
    /// `pass:setBindGroup(group, bindGroup)`. It is released when the returned
    /// object is collected.
    pub fn create_bind_group(&mut self, desc: &BindGroupDesc) -> BindGroup {
        self.create_bind_group_from_desc(desc)
    }
}
