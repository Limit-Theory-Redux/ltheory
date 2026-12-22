//! The scene list (doc/engine/render-api-v2.md, section 3b): everything a scene
//! pass draws, collected once per frame, then culled, sorted and emitted per
//! pass.
//!
//! Lua adds one `SceneTransform` per entity (written in place through a
//! pointer) and one item per mesh. `submit` for a bucket then frustum-culls
//! the bucket's items (a negative scale is the "never cull" sentinel), sorts
//! the survivors by `(pipeline, material, mesh)` (the alpha bucket keeps
//! insertion order, so blended draws do not change which one wins at equal
//! depth), lets the Lua side fill the per-draw values of the survivors that
//! need them, and emits `SetPipeline`/`SetBindGroup`/`SetDraw`/`DrawMesh`
//! with one `DrawBlock` per drawn mesh written straight into the uniform
//! ring. `mWorldIT` is computed once per transform, for survivors only.
//!
//! The split of `submit` into `prepare` and `emit` exists only so the
//! per-draw callbacks (Lua) run between them without a C-to-Lua call:
//! `ffi_ext/SceneList.lua` provides `list:submit(pass, blend, cull)`.

use std::collections::{HashMap, HashSet};

use glam::{Mat4, Vec3};

use super::{
    BindGroupId, DRAW_USER_FLOATS, DrawBlock, ImmDebugState, Material, PassCmd, PipelineId,
};
use crate::math::Position;
use crate::physics::RigidBody;
use crate::render::{BlendMode, CameraRenderData, Color, Mesh, Renderer, ResourceId};

/// One entity's transform. `repr(C)`: Lua writes it through a pointer
/// (`ffi_ext/SceneList.lua` declares the same struct).
#[repr(C)]
#[derive(Debug, Clone, Copy, Default)]
pub struct SceneTransform {
    /// Local to camera-relative world, column-major.
    pub world: [f32; 16],
    /// Cull sphere centre, camera-relative (the body's position).
    pub cx: f32,
    pub cy: f32,
    pub cz: f32,
    /// The body's uniform scale; negative means "no bounds, never cull".
    pub scale: f32,
    /// Index of this transform in the list (set by `add_transform`).
    pub index: u32,
    /// Dither fade amount (0 = opaque, 1 = gone).
    pub fade: f32,
    pub _pad: [u32; 2],
}

#[derive(Debug, Clone, Copy)]
struct SceneItem {
    transform: u32,
    mesh: ResourceId,
    index_count: u32,
    pipeline: PipelineId,
    bind_group: BindGroupId,
    material: u32,
    /// Radius of the sphere around the mesh's local origin that contains it,
    /// before the transform's scale.
    local_radius: f32,
}

/// Number of buckets (`BlendMode` discriminants).
const BUCKETS: usize = 4;

/// What `submit` found (since the last `reset`).
#[derive(Debug, Clone, Copy, Default)]
pub struct SceneStats {
    pub submitted: u32,
    pub visible: u32,
    pub culled: u32,
}

/// Screen-space pixel thresholds for replacing distant bodies with dots.
/// `below_px <= 0.0` disables dot substitution.
#[derive(Debug, Clone, Copy, Default)]
struct DotRule {
    /// Projected radius below this (in pixels) turns a body into a dot.
    below_px: f32,
    /// A body that was a dot last frame stays a dot until its projected radius
    /// exceeds this (hysteresis; clamped to at least `below_px`).
    above_px: f32,
    /// Projected radius below this skips drawing even the dot.
    cull_px: f32,
    /// Pixels per radian: `viewport_height / (2 * tan(fov_y / 2))`.
    px_per_rad: f32,
}

#[derive(Debug, Clone, Copy)]
struct FarDot {
    pos: Vec3,
    px: f32,
    opacity: f32,
}

/// Per-body fade-in and mesh-to-dot cross-fade state across frames.
#[derive(Debug, Clone, Copy)]
struct Presence {
    /// Overall presence (0 = invisible, 1 = fully present).
    shown: f32,
    /// Mesh weight (0 = mesh hidden, 1 = mesh fully shown).
    mesh: f32,
    /// Dot weight (0 = dot hidden, 1 = dot fully shown).
    dot: f32,
    /// Last `SceneList::frame` in which this body was seen.
    frame: u64,
}

pub struct SceneList {
    transforms: Vec<SceneTransform>,
    items: Vec<SceneItem>,
    /// Per-draw values of each item (`drawUser`), zeroed when the item is
    /// added; Lua fills those of the survivors that have a callback.
    users: Vec<[f32; DRAW_USER_FLOATS]>,
    /// Item indices per bucket, in insertion order.
    buckets: [Vec<u32>; BUCKETS],
    /// 1 if the item survived the last `prepare` of its bucket.
    visible: Vec<u8>,
    /// Survivors of the last `prepare`, in draw order.
    order: Vec<u32>,
    /// `mWorldIT` per transform for the current `emit`, computed on first use.
    world_it: Vec<[f32; 16]>,
    world_it_ready: Vec<bool>,
    stats: SceneStats,
    /// Screen-space dot substitution rule for far bodies.
    dot_rule: DotRule,
    /// Dots queued to draw this frame (those with `px >= cull_px`).
    dots: Vec<FarDot>,
    /// Entity IDs turned into dots this frame (including tiny ones skipped by `cull_px`).
    dotted: HashSet<u64>,
    /// Entity IDs turned into dots last frame, for hysteresis.
    dotted_last: HashSet<u64>,
    /// Per-body fade-in and mesh-to-dot cross-fade state, keyed by entity ID.
    presence: HashMap<u64, Presence>,
    /// Monotonic frame counter while fading is active (0 when fade is disabled).
    frame: u64,
    /// Per-frame fade step (`dt / seconds`), or 0.0 when fading is disabled.
    fade_step: f32,
}

impl SceneList {
    pub fn new() -> Self {
        Self {
            transforms: Vec::with_capacity(256),
            items: Vec::with_capacity(512),
            users: Vec::with_capacity(512),
            buckets: Default::default(),
            visible: Vec::new(),
            order: Vec::new(),
            world_it: Vec::new(),
            world_it_ready: Vec::new(),
            stats: SceneStats::default(),
            dot_rule: DotRule::default(),
            dots: Vec::new(),
            dotted: HashSet::new(),
            dotted_last: HashSet::new(),
            presence: HashMap::new(),
            frame: 0,
            fade_step: 0.0,
        }
    }

    pub fn reset(&mut self) {
        self.transforms.clear();
        self.items.clear();
        self.users.clear();
        for bucket in &mut self.buckets {
            bucket.clear();
        }
        self.visible.clear();
        self.order.clear();
        self.stats = SceneStats::default();
        std::mem::swap(&mut self.dotted, &mut self.dotted_last);
        self.dotted.clear();
        self.dots.clear();
        if self.fade_step > 0.0 {
            let prev = self.frame;
            self.presence.retain(|_, p| p.frame == prev);
            self.frame += 1;
        }
    }

    /// Classify a body at camera-relative `pos` with world-space bounding
    /// `radius` for far-body dot substitution. Returns `(is_dot, px)`, where
    /// `px` is the projected screen-space radius in pixels (0 when dots are
    /// disabled or the camera is inside the bounding sphere).
    pub fn far_dot(&mut self, id: u64, pos: Vec3, radius: f32) -> (bool, f32) {
        if self.dot_rule.below_px <= 0.0 || radius <= 0.0 {
            return (false, 0.0);
        }
        let dist = pos.length();
        // Never convert a body into a dot when the camera is inside its bounding sphere.
        if dist <= radius {
            return (false, 0.0);
        }
        let px = (radius / dist) * self.dot_rule.px_per_rad;
        let threshold = if self.dotted_last.contains(&id) {
            self.dot_rule.above_px
        } else {
            self.dot_rule.below_px
        };
        let is_dot = px < threshold;
        if is_dot {
            self.dotted.insert(id);
        }
        (is_dot, px)
    }

    /// Advance per-body presence and mesh-to-dot cross-fade for `id`, returning
    /// `(mesh_fade, dot_opacity)`.
    /// `mesh_fade` is `1.0 - shown * mesh` (0 = opaque mesh, 1 = mesh hidden);
    /// `dot_opacity` is `shown * dot` (0 = no dot, 1 = full dot).
    pub fn body_fade(&mut self, id: u64, is_dot: bool) -> (f32, f32) {
        if self.fade_step <= 0.0 {
            return if is_dot { (1.0, 1.0) } else { (0.0, 0.0) };
        }
        let first_frame = self.frame <= 1;
        let p = self.presence.entry(id).or_insert_with(|| Presence {
            shown: if first_frame { 1.0 } else { 0.0 },
            mesh: if is_dot { 0.0 } else { 1.0 },
            dot: if is_dot { 1.0 } else { 0.0 },
            frame: self.frame,
        });
        p.frame = self.frame;
        p.shown = (p.shown + self.fade_step).min(1.0);
        if is_dot {
            p.mesh = (p.mesh - self.fade_step).max(0.0);
            p.dot = (p.dot + self.fade_step).min(1.0);
        } else {
            p.mesh = (p.mesh + self.fade_step).min(1.0);
            p.dot = (p.dot - self.fade_step).max(0.0);
        }
        (1.0 - p.shown * p.mesh, p.shown * p.dot)
    }

    /// Add a rigid body's transform to the list unless its bounding sphere is
    /// behind the camera or fully faded out (e.g. replaced by a far-body dot).
    pub fn add_body(
        &mut self,
        r: &Renderer,
        rb: &RigidBody,
        scale: f32,
        eye: &Position,
        local_radius: f32,
        id: u64,
    ) -> Option<&mut SceneTransform> {
        let p = rb.get_position();
        let pos = Vec3::new(
            (p.v.x - eye.v.x) as f32,
            (p.v.y - eye.v.y) as f32,
            (p.v.z - eye.v.z) as f32,
        );
        let world_radius = if scale >= 0.0 && local_radius > 0.0 {
            local_radius * scale
        } else {
            0.0
        };
        let (is_dot, px) = if world_radius > 0.0 {
            self.far_dot(id, pos, world_radius)
        } else {
            (false, 0.0)
        };
        let (mesh_fade, dot_opacity) = self.body_fade(id, is_dot);

        if world_radius > 0.0 {
            let view_z = r.data.camera.view.transform_point3(pos).z;
            if view_z > world_radius {
                return None;
            }
        }
        if dot_opacity > 0.0 && px >= self.dot_rule.cull_px && px > 0.0 {
            self.dots.push(FarDot {
                pos,
                px,
                opacity: dot_opacity,
            });
        }
        if mesh_fade >= 1.0 {
            return None;
        }
        let world = rb.get_to_world_matrix(eye).to_cols_array();
        let t = self.push_transform();
        t.world = world;
        t.cx = pos.x;
        t.cy = pos.y;
        t.cz = pos.z;
        t.scale = scale;
        t.fade = mesh_fade;
        Some(t)
    }

    pub fn push_transform(&mut self) -> &mut SceneTransform {
        let index = self.transforms.len() as u32;
        self.transforms.push(SceneTransform {
            index,
            ..Default::default()
        });
        self.transforms.last_mut().expect("just pushed")
    }

    #[allow(clippy::too_many_arguments)]
    fn push_item(
        &mut self,
        bucket: BlendMode,
        transform: u32,
        mesh: ResourceId,
        index_count: u32,
        pipeline: PipelineId,
        bind_group: BindGroupId,
        material: u32,
        local_radius: f32,
    ) -> u32 {
        assert!(
            (transform as usize) < self.transforms.len(),
            "SceneList:addItem: transform {transform} was not added"
        );
        let index = self.items.len() as u32;
        self.items.push(SceneItem {
            transform,
            mesh,
            index_count,
            pipeline,
            bind_group,
            material,
            local_radius,
        });
        self.users.push([0.0; DRAW_USER_FLOATS]);
        self.buckets[bucket as usize].push(index);
        index
    }

    /// Cull and sort the items of `bucket`. Returns the number of survivors;
    /// `visible()` says which items they are and `order()` their draw order.
    /// With `cull` false every item survives, in insertion order.
    pub fn prepare(&mut self, bucket: BlendMode, cull: bool, camera: &CameraRenderData) -> u32 {
        let indices = &self.buckets[bucket as usize];
        self.visible.clear();
        self.visible.resize(self.items.len(), 0);
        self.order.clear();

        let total = indices.len() as u32;
        if cull {
            for &i in indices {
                let item = &self.items[i as usize];
                let t = &self.transforms[item.transform as usize];
                // Negative scale: no bounds source, never cull.
                let keep = t.scale < 0.0
                    || camera.sphere_in_frustum(
                        Vec3::new(t.cx, t.cy, t.cz),
                        item.local_radius * t.scale,
                    );
                if keep {
                    self.visible[i as usize] = 1;
                    self.order.push(i);
                }
            }
            // Alpha keeps insertion order: sorting blended draws would change
            // which one wins at equal depth, i.e. change pixels.
            if bucket != BlendMode::Alpha {
                let items = &self.items;
                // Stable: equal keys keep their insertion order.
                self.order.sort_by_key(|&i| {
                    let item = &items[i as usize];
                    (item.pipeline.0, item.material, item.mesh.0)
                });
            }
        } else {
            for &i in indices {
                self.visible[i as usize] = 1;
                self.order.push(i);
            }
        }

        let visible = self.order.len() as u32;
        self.stats.submitted += total;
        self.stats.visible += visible;
        self.stats.culled += total - visible;
        visible
    }

    /// Per-item survivor flags of the last `prepare`.
    pub fn visible(&self) -> &[u8] {
        &self.visible
    }

    pub fn order(&self) -> &[u32] {
        &self.order
    }

    pub fn stats(&self) -> SceneStats {
        self.stats
    }

    pub fn item_count(&self) -> usize {
        self.items.len()
    }

    pub fn transform_count(&self) -> usize {
        self.transforms.len()
    }

    /// The per-draw values of all items, `DRAW_USER_FLOATS` floats each.
    pub fn users_ptr(&mut self) -> *mut f32 {
        self.users.as_mut_ptr().cast::<f32>()
    }

    /// Emit the draws of the last `prepare`.
    pub fn emit(&mut self, r: &mut Renderer) {
        r.pass_require_open("submit");
        r.imm_flush();
        self.world_it_ready.clear();
        self.world_it_ready.resize(self.transforms.len(), false);
        self.world_it.resize(self.transforms.len(), [0.0; 16]);

        let mut pipeline = None;
        let mut bind_group = None;
        for k in 0..self.order.len() {
            let i = self.order[k] as usize;
            let item = self.items[i];
            if pipeline != Some(item.pipeline) {
                pipeline = Some(item.pipeline);
                // The pipeline resets nothing else; the material's bind group
                // is set for every material change below.
                r.data.pass.user_pipeline = Some(item.pipeline);
                r.data.pass.bound_pipeline = Some(item.pipeline);
                r.data.encoder.push(PassCmd::SetPipeline(item.pipeline));
            }
            if bind_group != Some(item.bind_group) {
                bind_group = Some(item.bind_group);
                r.data.encoder.push(PassCmd::SetBindGroup {
                    group: super::GROUP_MATERIAL,
                    id: item.bind_group,
                });
            }

            let t = item.transform as usize;
            if !self.world_it_ready[t] {
                let world = Mat4::from_cols_array(&self.transforms[t].world);
                self.world_it[t] = world.inverse().transpose().to_cols_array();
                self.world_it_ready[t] = true;
            }
            let scale = self.transforms[t].scale;
            let block = DrawBlock::new(
                &self.transforms[t].world,
                &self.world_it[t],
                if scale < 0.0 { 1.0 } else { scale },
                self.transforms[t].fade,
                &self.users[i],
            );
            let at = r.data.ring.alloc_copy(block.as_bytes());
            r.data.encoder.push(PassCmd::SetDraw {
                at,
                size: DrawBlock::SIZE,
            });
            r.pass_draw(PassCmd::DrawMesh {
                mesh: item.mesh,
                first_index: 0,
                index_count: item.index_count,
            });
        }
    }
}

impl Default for SceneList {
    fn default() -> Self {
        Self::new()
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl SceneList {
    #[bind(name = "Create")]
    pub fn create() -> SceneList {
        SceneList::new()
    }

    /// Forget last frame's transforms and items (capacity is kept).
    #[bind(name = "Reset")]
    pub fn reset_list(&mut self) {
        self.reset();
    }

    /// Add one mesh of the entity whose transform is `transform` (an index
    /// from `addTransform`). Returns the item index. Commits the material if
    /// it has changed since it was last committed, so this must not run
    /// inside an open pass. The bucket is the material's blend mode.
    pub fn add_item(
        &mut self,
        r: &mut Renderer,
        transform: u32,
        mesh: &mut Mesh,
        material: &mut Material,
    ) -> u32 {
        let bind_group = material.ensure_ready(r);
        let pipeline = material.pipeline(r);
        let (mesh_id, index_count) = mesh.resource_and_index_count(r);
        // Sphere around the mesh's local origin that contains the mesh: its
        // own radius plus the distance of its centre from the origin. Exact
        // for origin-centred meshes, conservative otherwise.
        let mut center = glam::Vec3::ZERO;
        mesh.get_center(&mut center);
        let local_radius = center.length() + mesh.get_radius();
        self.push_item(
            material.blend_mode(),
            transform,
            mesh_id,
            index_count,
            pipeline,
            bind_group,
            material.uid(),
            local_radius,
        )
    }

    /// Cull and sort the items of the bucket `blend`; returns how many
    /// survive. Lua then fills the per-draw values of the survivors that
    /// have a callback and calls `emit`.
    #[bind(name = "Prepare")]
    pub fn prepare_bucket(&mut self, r: &mut Renderer, blend: BlendMode, cull: bool) -> u32 {
        let camera = &r.data.camera;
        let data = CameraRenderData::new(camera.view, camera.proj, Vec3::ZERO);
        self.prepare(blend, cull, &data)
    }

    /// Emit the draws of the last `prepare` into the open pass.
    #[bind(name = "Emit")]
    pub fn emit_bucket(&mut self, r: &mut Renderer) {
        self.emit(r);
    }

    pub fn get_item_count(&self) -> u32 {
        self.items.len() as u32
    }

    pub fn get_transform_count(&self) -> u32 {
        self.transforms.len() as u32
    }

    /// Items submitted since the last reset (all buckets).
    pub fn get_submitted(&self) -> u32 {
        self.stats.submitted
    }

    /// Items that survived culling since the last reset.
    pub fn get_visible(&self) -> u32 {
        self.stats.visible
    }

    /// Items culled since the last reset.
    pub fn get_culled(&self) -> u32 {
        self.stats.culled
    }

    /// Configure per-body fade-in and mesh-to-dot cross-fade timing.
    /// Call before `reset()` each frame. `dt <= 0` or `seconds <= 0` disables
    /// fading and clears tracked presence state.
    pub fn set_fade(&mut self, dt: f32, seconds: f32) {
        if dt > 0.0 && seconds > 0.0 {
            self.fade_step = dt / seconds;
        } else {
            self.fade_step = 0.0;
            self.presence.clear();
            self.frame = 0;
        }
    }

    /// Mark body `id` as immediately present so it appears without fading in.
    pub fn show_now(&mut self, id: u64) {
        self.presence
            .entry(id)
            .and_modify(|p| {
                p.shown = 1.0;
                p.frame = self.frame;
            })
            .or_insert(Presence {
                shown: 1.0,
                mesh: 1.0,
                dot: 0.0,
                frame: self.frame,
            });
    }

    /// Configure screen-space far-body dot substitution.
    /// `below_px <= 0` or `px_per_rad <= 0` disables dot substitution.
    pub fn set_dots(&mut self, below_px: f32, above_px: f32, cull_px: f32, px_per_rad: f32) {
        if below_px <= 0.0 || px_per_rad <= 0.0 {
            self.dot_rule = DotRule::default();
        } else {
            self.dot_rule = DotRule {
                below_px,
                above_px: above_px.max(below_px),
                cull_px: cull_px.max(0.0),
                px_per_rad,
            };
        }
    }

    /// Bodies turned into far dots since the last reset (including tiny ones skipped by `cull_px`).
    pub fn get_dotted_count(&self) -> u32 {
        self.dotted.len() as u32
    }

    /// Far dots queued to draw since the last reset.
    pub fn get_dot_count(&self) -> u32 {
        self.dots.len() as u32
    }

    /// Draw queued far dots into the open pass as camera-facing squares.
    #[allow(clippy::too_many_arguments)]
    pub fn draw_dots(
        &self,
        r: &mut Renderer,
        cr: f32,
        cg: f32,
        cb: f32,
        min_px: f32,
        footprint: f32,
    ) {
        if self.dots.is_empty() {
            return;
        }
        let state = ImmDebugState {
            blend: BlendMode::Alpha,
            depth_test: true,
            wireframe: false,
        };
        let min_px = min_px.max(0.0);
        let scale = 2.0 * footprint.max(0.0);
        for dot in &self.dots {
            let raw = dot.px * scale;
            let size = raw.max(min_px);
            let alpha = if size > 0.0 && raw < size {
                let ratio = raw / size;
                ratio * ratio
            } else {
                1.0
            } * dot.opacity;
            let color = Color {
                r: cr,
                g: cg,
                b: cb,
                a: alpha,
            };
            r.imm_debug_point3(state, dot.pos, &color, size);
        }
    }
}

/// `list:addTransform()` backend: a zeroed transform with its `index` set.
/// The pointer is valid until the next `addTransform` or `reset`. Hand-written
/// because the FFI generator cannot return raw pointers.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_AddTransform(list: &mut SceneList) -> *mut SceneTransform {
    list.push_transform() as *mut SceneTransform
}

/// `list:addBody(...)` backend: rejects behind-camera and far-dot bodies
/// (returning null), otherwise pushes and fills a `SceneTransform`.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_AddBody(
    list: &mut SceneList,
    r: &Renderer,
    rb: &RigidBody,
    scale: f32,
    eye: &Position,
    local_radius: f32,
    id: u64,
) -> *mut SceneTransform {
    match list.add_body(r, rb, scale, eye, local_radius, id) {
        Some(t) => t as *mut SceneTransform,
        None => std::ptr::null_mut(),
    }
}

/// Survivor flags (one byte per item) of the last `prepareBucket`.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_Visible(list: &SceneList) -> *const u8 {
    list.visible.as_ptr()
}

/// The per-draw values of all items: 28 floats (7 `vec4`) per item.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_Users(list: &mut SceneList) -> *mut f32 {
    list.users_ptr()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::Matrix;

    fn camera() -> CameraRenderData {
        let view = Matrix::look_at(&Vec3::ZERO, &Vec3::new(0.0, 0.0, -1.0), &Vec3::Y);
        let proj = Matrix::perspective(90.0, 1.0, 0.1, 1000.0);
        CameraRenderData::new(
            Mat4::from_cols_array(&view.to_cols_array()),
            Mat4::from_cols_array(&proj.to_cols_array()),
            Vec3::ZERO,
        )
    }

    /// Add an entity at `z` (camera looks down -z) with one item.
    fn add(
        list: &mut SceneList,
        bucket: BlendMode,
        z: f32,
        scale: f32,
        pipeline: u32,
        material: u32,
        mesh: u64,
    ) -> u32 {
        let t = list.push_transform();
        t.cz = z;
        t.scale = scale;
        let index = t.index;
        list.push_item(
            bucket,
            index,
            ResourceId(mesh),
            36,
            PipelineId(pipeline),
            BindGroupId(material),
            material,
            1.0,
        )
    }

    fn ordered(list: &SceneList) -> Vec<u32> {
        list.order().to_vec()
    }

    #[test]
    fn survivors_sort_by_pipeline_material_mesh_stably() {
        let mut list = SceneList::new();
        let op = BlendMode::Disabled;
        // (pipeline, material, mesh): item index = insertion order.
        let a = add(&mut list, op, -10.0, 1.0, 2, 5, 1); // 0
        let b = add(&mut list, op, -10.0, 1.0, 1, 7, 1); // 1
        let c = add(&mut list, op, -10.0, 1.0, 2, 5, 1); // 2 (ties with a)
        let d = add(&mut list, op, -10.0, 1.0, 1, 7, 0); // 3 (mesh 0 first)
        let e = add(&mut list, op, -10.0, 1.0, 1, 6, 9); // 4 (material 6 before 7)
        assert_eq!((a, b, c, d, e), (0, 1, 2, 3, 4));
        assert_eq!(list.prepare(op, true, &camera()), 5);
        assert_eq!(ordered(&list), vec![4, 3, 1, 0, 2]);
    }

    #[test]
    fn alpha_keeps_insertion_order() {
        let mut list = SceneList::new();
        let al = BlendMode::Alpha;
        add(&mut list, al, -10.0, 1.0, 9, 1, 1);
        add(&mut list, al, -10.0, 1.0, 1, 1, 1);
        add(&mut list, al, -10.0, 1.0, 5, 1, 1);
        list.prepare(al, true, &camera());
        assert_eq!(ordered(&list), vec![0, 1, 2]);
    }

    #[test]
    fn items_outside_the_frustum_are_culled() {
        let mut list = SceneList::new();
        let op = BlendMode::Disabled;
        add(&mut list, op, -10.0, 1.0, 0, 0, 0); // in front: visible
        add(&mut list, op, 10.0, 1.0, 0, 0, 0); // behind: culled
        assert_eq!(list.prepare(op, true, &camera()), 1);
        assert_eq!(list.visible(), &[1, 0]);
        let s = list.stats();
        assert_eq!((s.submitted, s.visible, s.culled), (2, 1, 1));
    }

    #[test]
    fn negative_scale_is_never_culled() {
        let mut list = SceneList::new();
        let op = BlendMode::Disabled;
        add(&mut list, op, 1_000_000.0, -1.0, 0, 0, 0);
        assert_eq!(list.prepare(op, true, &camera()), 1);
        assert_eq!(list.stats().culled, 0);
    }

    #[test]
    fn the_radius_scales_with_the_transform() {
        let mut list = SceneList::new();
        let op = BlendMode::Disabled;
        // Centre just behind the camera: a unit sphere is culled, a large
        // one reaches into the frustum.
        add(&mut list, op, 3.0, 1.0, 0, 0, 0);
        add(&mut list, op, 3.0, 100.0, 0, 0, 0);
        list.prepare(op, true, &camera());
        assert_eq!(list.visible(), &[0, 1]);
    }

    #[test]
    fn buckets_are_separate_and_unculled_keeps_insertion_order() {
        let mut list = SceneList::new();
        add(&mut list, BlendMode::Disabled, 10.0, 1.0, 3, 0, 0); // behind, but unculled
        add(&mut list, BlendMode::Additive, -10.0, 1.0, 1, 0, 0);
        add(&mut list, BlendMode::Disabled, -10.0, 1.0, 2, 0, 0);
        assert_eq!(list.prepare(BlendMode::Disabled, false, &camera()), 2);
        assert_eq!(ordered(&list), vec![0, 2]);
        assert_eq!(list.prepare(BlendMode::Additive, true, &camera()), 1);
        assert_eq!(ordered(&list), vec![1]);
    }

    #[test]
    fn reset_keeps_nothing() {
        let mut list = SceneList::new();
        add(&mut list, BlendMode::Disabled, -10.0, 1.0, 0, 0, 0);
        list.reset();
        assert_eq!((list.item_count(), list.transform_count()), (0, 0));
        assert_eq!(list.prepare(BlendMode::Disabled, true, &camera()), 0);
    }

    #[test]
    fn far_bodies_become_dots_with_hysteresis() {
        let mut list = SceneList::new();
        // px_per_rad = 100.0 => at radius 1.0, px = 100.0 / dist.
        list.set_dots(1.5, 2.25, 0.15, 100.0);

        // Frame 1: dist = 100 => px = 1.0 < below_px (1.5) -> becomes dot.
        let (is_dot, px) = list.far_dot(1, Vec3::new(0.0, 0.0, -100.0), 1.0);
        assert!(is_dot && (px - 1.0).abs() < 1e-5);
        // Inside bounding sphere (dist <= radius) must never become a dot.
        assert_eq!(
            list.far_dot(2, Vec3::new(0.0, 0.0, -0.5), 1.0),
            (false, 0.0)
        );
        assert_eq!(
            list.far_dot(3, Vec3::new(0.0, 0.0, -1.0), 1.0),
            (false, 0.0)
        );
        assert_eq!(list.get_dotted_count(), 1);

        // Frame 2: reset swaps dotted into dotted_last.
        list.reset();
        // dist = 50 => px = 2.0, between below_px (1.5) and above_px (2.25):
        // id 1 was dotted last frame so it stays a dot; id 4 was not so it stays a mesh.
        assert!(list.far_dot(1, Vec3::new(0.0, 0.0, -50.0), 1.0).0);
        let (is_dot4, px4) = list.far_dot(4, Vec3::new(0.0, 0.0, -50.0), 1.0);
        assert!(!is_dot4 && (px4 - 2.0).abs() < 1e-5);
        assert_eq!(list.get_dotted_count(), 1);

        // Frame 3: id 1 moves closer (dist = 40 => px = 2.5 >= above_px) -> becomes mesh.
        list.reset();
        let (is_dot1, px1) = list.far_dot(1, Vec3::new(0.0, 0.0, -40.0), 1.0);
        assert!(!is_dot1 && (px1 - 2.5).abs() < 1e-5);
        assert_eq!(list.get_dotted_count(), 0);

        // Frame 4: id 1 moves back into hysteresis band (px = 2.0) -> stays mesh.
        list.reset();
        assert!(!list.far_dot(1, Vec3::new(0.0, 0.0, -50.0), 1.0).0);

        // Clamping: above_px < below_px is clamped to below_px.
        list.set_dots(2.0, 1.0, 0.15, 100.0);
        assert!(list.far_dot(9, Vec3::new(0.0, 0.0, -100.0), 1.0).0); // px = 1.0 < 2.0
        list.reset();
        assert!(list.far_dot(9, Vec3::new(0.0, 0.0, -60.0), 1.0).0); // px = 1.67 < clamped 2.0
        list.reset();
        assert!(!list.far_dot(9, Vec3::new(0.0, 0.0, -40.0), 1.0).0); // px = 2.5 >= clamped 2.0
    }

    #[test]
    fn tiny_dots_are_not_drawn_and_dots_are_off_by_default() {
        let mut list = SceneList::new();
        // Off by default: even very far bodies stay meshes, and fade is disabled.
        assert_eq!(
            list.far_dot(1, Vec3::new(0.0, 0.0, -10_000.0), 1.0),
            (false, 0.0)
        );
        assert_eq!(list.body_fade(1, false), (0.0, 0.0));
        assert_eq!(list.body_fade(1, true), (1.0, 1.0));
        assert_eq!((list.get_dotted_count(), list.get_dot_count()), (0, 0));

        // Enable with cull_px = 0.15, px_per_rad = 100.0.
        list.set_dots(1.5, 2.25, 0.15, 100.0);
        let (is_dot1, px1) = list.far_dot(1, Vec3::new(0.0, 0.0, -1000.0), 1.0);
        assert!(is_dot1 && px1 < 0.15);
        let (is_dot2, px2) = list.far_dot(2, Vec3::new(0.0, 0.0, -100.0), 1.0);
        assert!(is_dot2 && px2 >= 0.15);
        assert_eq!(list.get_dotted_count(), 2);

        // Presence fade-in, show_now, mesh-to-dot cross-fade, and pruning.
        list.set_fade(0.05, 0.25); // step = 0.2
        list.reset(); // frame 1: initially visible bodies are immediately solid.
        assert_eq!(list.body_fade(10, false), (0.0, 0.0));
        assert_eq!(list.body_fade(11, true), (1.0, 1.0));

        list.set_fade(0.05, 0.25);
        list.reset(); // frame 2
        // New body fades in from shown=0 -> 0.2 (mesh_fade=0.8).
        let (mf, dop) = list.body_fade(12, false);
        assert!((mf - 0.8).abs() < 1e-5 && dop == 0.0);
        // show_now skips fade-in for a newly appearing body.
        list.show_now(13);
        assert_eq!(list.body_fade(13, false), (0.0, 0.0));
        // Mesh-to-dot cross-fade on id 10 emits complementary fade and dot opacity.
        let (mf10, dop10) = list.body_fade(10, true);
        assert!((mf10 - 0.2).abs() < 1e-5 && (dop10 - 0.2).abs() < 1e-5);
        // Dot-to-mesh cross-fade on id 11 emits complementary fade and dot opacity.
        let (mf11, dop11) = list.body_fade(11, false);
        assert!((mf11 - 0.8).abs() < 1e-5 && (dop11 - 0.8).abs() < 1e-5);

        // Frame 3: id 10 stays seen (e.g. behind camera) while id 12 is unseen -> id 12 pruned.
        list.set_fade(0.05, 0.25);
        list.reset();
        let (mf10_b, dop10_b) = list.body_fade(10, false); // back to mesh
        assert!((mf10_b - 0.0).abs() < 1e-5 && dop10_b == 0.0);

        list.set_fade(0.05, 0.25);
        list.reset(); // frame 4: id 12 was absent on frame 3 so it must fade in again.
        let (mf12_again, _) = list.body_fade(12, false);
        assert!((mf12_again - 0.8).abs() < 1e-5);

        // Disabling fade and dots resets presence and dot substitution.
        list.set_fade(0.0, 0.25);
        list.reset();
        list.set_dots(0.0, 0.0, 0.0, 0.0);
        assert_eq!(
            list.far_dot(1, Vec3::new(0.0, 0.0, -10_000.0), 1.0),
            (false, 0.0)
        );
        assert_eq!(list.body_fade(99, false), (0.0, 0.0));
    }
}
