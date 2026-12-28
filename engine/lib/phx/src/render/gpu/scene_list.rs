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
//!
//! Far bodies are dots (`setDots`): a body whose bounding sphere covers fewer
//! pixels than a threshold gets no transform and no items (its meshes would
//! be a few pixels of sub-pixel triangles); it is kept as a dot instead, and
//! `drawDots` draws the frame's dots as camera-facing squares of the body's
//! size. The threshold is lower to become a dot than to stop being one, so a
//! body at the threshold doesn't flicker between the two.
//!
//! `addBodies` (`scene_bodies.rs`) adds all bodies of a frame at once, with
//! their items and levels of detail, and says which cast a shadow.
//!
//! Bodies fade (`setFade`) rather than pop: each body (by its rigid body) keeps
//! a presence from frame to frame. A body that appears (a new or woken ship)
//! fades in, and a switch between its mesh and its dot cross-fades the two:
//! the mesh's fade goes to the shaders (`drawScale.y`, a dither), the dot's to
//! its alpha. A body behind the eye keeps its presence, so turning round shows
//! it as it was. Without `setFade` (or with no fade time) every change is at
//! once.

use std::collections::HashMap;

use glam::{Mat4, Vec3};

use super::scene_bodies::PartDraw;
use super::{
    BindGroupId, DRAW_USER_FLOATS, DrawBlock, Material, PassCmd, PipelineId, SceneCaster, SceneDue,
};
use crate::physics::RigidBody;
use crate::render::{
    BlendMode, CameraRenderData, Color, ImmDebugState, Mesh, Renderer, ResourceId,
};
use crate::system::Metric;

/// One entity's transform. `repr(C)`: Lua writes it through a pointer
/// (`ffi_ext/SceneList.lua` declares the same struct).
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq)]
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
    /// How far its meshes have faded out: 0 drawn fully, 1 gone (`setFade`).
    pub fade: f32,
    pub _pad: [u32; 2],
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub(super) struct SceneItem {
    transform: u32,
    mesh: ResourceId,
    index_count: u32,
    vertex_count: u32,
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

/// When a far body is a dot (`setDots`); all in pixels of the scene pass.
#[derive(Debug, Clone, Copy, Default)]
struct DotRule {
    /// Pixels per world unit at distance 1 (0: no dots).
    px_per_unit: f32,
    /// A body below this radius becomes a dot...
    below_px: f32,
    /// ...and stays one until it is above this.
    above_px: f32,
    /// A dot below this radius isn't drawn at all.
    cull_px: f32,
}

/// How a body shows, kept from frame to frame (`setFade`).
#[derive(Debug, Clone, Copy)]
struct Presence {
    /// 0 to 1: fades in from 0 when the body first appears.
    shown: f32,
    /// 0 to 1: its mesh's share against its dot's.
    mesh: f32,
    /// Whether it was a dot (the hysteresis).
    dot: bool,
    /// The frame it was last seen.
    frame: u64,
}
pub struct SceneList {
    pub(super) transforms: Vec<SceneTransform>,
    pub(super) items: Vec<SceneItem>,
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
    dot_rule: DotRule,
    /// This frame's dots: camera-relative centre, radius in pixels and opacity.
    dots: Vec<[f32; 5]>,
    /// The bodies that are dots this frame.
    dotted: u32,
    /// Each body's presence, by its key.
    presence: HashMap<usize, Presence>,
    /// Frames since the list was made (`reset` counts them).
    frame: u64,
    /// How much a presence moves a frame (`setFade`): 1 is at once.
    fade_step: f32,
    /// What `SceneList_AddBodies` says of the star's shadow map this frame.
    pub(super) casters: Vec<SceneCaster>,
    /// The items whose draw values Lua fills, as they were added...
    pub(super) due: Vec<SceneDue>,
    /// ...and those of them that survived the last `prepare`.
    pub(super) due_now: Vec<SceneDue>,
}

/// A body this many times `DotRule::above_px` shows as its mesh alone, however
/// its cross-fade stands.
const DOT_FADE_REACH: f32 = 3.0;

/// The least share of a body's mesh against its dot's at `px` pixels: 0 up to
/// `above_px`, 1 from `DOT_FADE_REACH` times that. A dot has the body's size, so
/// one still fading when the body is suddenly near (a jump, a teleport, the
/// travel drive) would cover it as a large flat square.
fn least_mesh_share(px: f32, above_px: f32) -> f32 {
    if px <= above_px {
        return 0.0;
    }
    ((px / above_px - 1.0) / (DOT_FADE_REACH - 1.0)).min(1.0)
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
            dotted: 0,
            presence: HashMap::new(),
            frame: 0,
            fade_step: 1.0,
            casters: Vec::new(),
            due: Vec::new(),
            due_now: Vec::new(),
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
        self.dotted = 0;
        self.dots.clear();
        self.casters.clear();
        self.due.clear();
        self.due_now.clear();
        // A body not seen last frame is gone: if it comes back, it fades in.
        let frame = self.frame;
        self.presence.retain(|_, p| p.frame >= frame);
        self.frame += 1;
    }

    /// The body `key` this frame (camera-relative centre `rel`, bounding
    /// radius `radius` in world units, `behind`: wholly behind the eye): how
    /// far its meshes have faded out, 0 to 1, 1 when only its dot (or nothing)
    /// shows. Its dot, if it has one big enough to see and in front of the
    /// eye, is kept for `drawDots` at its share.
    pub fn body_fade(&mut self, key: usize, rel: [f32; 3], radius: f32, behind: bool) -> f32 {
        let rule = self.dot_rule;
        let px = if rule.px_per_unit > 0.0 && radius > 0.0 {
            let dist = (rel[0] * rel[0] + rel[1] * rel[1] + rel[2] * rel[2]).sqrt();
            if dist > radius {
                radius * rule.px_per_unit / dist
            } else {
                f32::INFINITY
            }
        } else {
            f32::INFINITY
        };
        let (frame, step) = (self.frame, self.fade_step);
        let p = self.presence.entry(key).or_insert(Presence {
            shown: if step >= 1.0 { 1.0 } else { 0.0 },
            mesh: 1.0,
            dot: false,
            frame: frame.wrapping_sub(2),
        });
        if p.frame != frame {
            let is_new = p.frame.wrapping_add(1) != frame;
            p.dot = px < if p.dot { rule.above_px } else { rule.below_px };
            let target = if p.dot { 0.0 } else { 1.0 };
            if is_new {
                // A new body shows as what it is, fading in from nothing.
                p.mesh = target;
            } else {
                p.shown = (p.shown + step).min(1.0);
                p.mesh = if p.mesh < target {
                    (p.mesh + step).min(target)
                } else {
                    (p.mesh - step).max(target)
                };
                p.mesh = p.mesh.max(least_mesh_share(px, rule.above_px));
            }
            p.frame = frame;
        }
        let p = *p;
        if p.dot {
            self.dotted += 1;
        }
        let dot_alpha = p.shown * (1.0 - p.mesh);
        if !behind && dot_alpha > 0.0 && px >= rule.cull_px && px.is_finite() {
            self.dots.push([rel[0], rel[1], rel[2], px, dot_alpha]);
        }
        1.0 - p.shown * p.mesh
    }

    /// `show_now` by key: shown fully as a mesh, as if it had been last frame.
    pub fn show_key_now(&mut self, key: usize) {
        self.presence.insert(
            key,
            Presence {
                shown: 1.0,
                mesh: 1.0,
                dot: false,
                frame: self.frame,
            },
        );
    }

    /// Whether the body `key` is only a dot this frame (`body_fade`, in front
    /// of the eye): its meshes have faded out wholly.
    pub fn far_dot(&mut self, key: usize, rel: [f32; 3], radius: f32) -> bool {
        self.body_fade(key, rel, radius, false) >= 1.0
    }

    /// The body `key`'s presence, 0 (gone) to 1 (shown fully, as a mesh or a
    /// dot); 0 for a body not seen.
    pub fn presence_of(&self, key: usize) -> f32 {
        self.presence.get(&key).map_or(0.0, |p| p.shown)
    }

    pub fn push_transform(&mut self) -> &mut SceneTransform {
        let index = self.transforms.len() as u32;
        self.transforms.push(SceneTransform {
            index,
            ..Default::default()
        });
        self.transforms.last_mut().expect("just pushed")
    }

    pub(super) fn push_item(&mut self, transform: u32, draw: &PartDraw) -> u32 {
        assert!(
            (transform as usize) < self.transforms.len(),
            "SceneList:addItem: transform {transform} was not added"
        );
        let index = self.items.len() as u32;
        self.items.push(SceneItem {
            transform,
            mesh: draw.mesh,
            index_count: draw.index_count,
            vertex_count: draw.vertex_count,
            pipeline: draw.pipeline,
            bind_group: draw.bind_group,
            material: draw.material,
            local_radius: draw.local_radius,
        });
        self.users.push([0.0; DRAW_USER_FLOATS]);
        self.buckets[draw.bucket as usize].push(index);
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

        let (due, visible) = (&self.due, &self.visible);
        self.due_now.clear();
        self.due_now.extend(
            due.iter()
                .filter(|d| d.bucket == bucket as u32 && visible[d.item as usize] != 0),
        );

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
        self.users.as_mut_ptr() as *mut f32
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
        let (mut draws, mut polys, mut verts) = (0u64, 0u64, 0u64);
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

            draws += 1;
            polys += item.index_count as u64 / 3;
            verts += item.vertex_count as u64;
        }
        if draws > 0 {
            Metric::add_draws(draws, polys, polys, verts);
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
        let draw = PartDraw::of(r, mesh, material);
        self.push_item(transform, &draw)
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

    /// Far bodies as dots from the next `addBody` on (see the module docs):
    /// `px_per_unit` is the scene pass's pixels per world unit at distance 1
    /// (0 turns dots off); a body whose bounding radius covers fewer than
    /// `below_px` pixels becomes a dot and stays one until it covers
    /// `above_px`; a dot under `cull_px` isn't drawn.
    pub fn set_dots(&mut self, px_per_unit: f32, below_px: f32, above_px: f32, cull_px: f32) {
        self.dot_rule = DotRule {
            px_per_unit,
            below_px,
            above_px: above_px.max(below_px),
            cull_px,
        };
    }

    /// The body shows at once from the next frame on, without fading in: it
    /// takes the place of something already drawn (a field's rock turned into
    /// a body, a ship's wreck).
    pub fn show_now(&mut self, body: &RigidBody) {
        self.show_key_now(body as *const _ as usize);
    }

    /// Bodies that are dots this frame (drawn or too small to draw).
    pub fn get_dotted_count(&self) -> u32 {
        self.dotted
    }

    /// Bodies fade from the next `reset` on (see the module docs): a body
    /// appearing, or switching between its mesh and its dot, takes `seconds`;
    /// `dt` is this frame's time. `seconds` 0 makes every change at once.
    pub fn set_fade(&mut self, dt: f32, seconds: f32) {
        self.fade_step = if seconds > 0.0 {
            (dt / seconds).clamp(0.0, 1.0)
        } else {
            1.0
        };
    }

    /// Dots this frame big enough to draw.
    pub fn get_dot_count(&self) -> u32 {
        self.dots.len() as u32
    }

    /// The frame's dots into the open pass: camera-facing squares `scale`
    /// times as wide as the body's bounding sphere (a hull covers less than its
    /// sphere), at least `min_px`, in `r, g, b`; a dot narrower than `min_px`
    /// is fainter by the share of the square it would cover, and a dot fading
    /// (`setFade`) by its share. Depth tested, alpha blended.
    #[allow(clippy::too_many_arguments)]
    pub fn draw_dots(
        &self,
        r: &mut Renderer,
        red: f32,
        green: f32,
        blue: f32,
        alpha: f32,
        scale: f32,
        min_px: f32,
    ) {
        let state = ImmDebugState::default();
        for d in &self.dots {
            let width = 2.0 * d[3] * scale;
            let size = width.max(min_px);
            let cover = (width / size).powi(2);
            // Colours are 0..1 here (a star's light can be brighter).
            let color = Color::new(
                red.clamp(0.0, 1.0),
                green.clamp(0.0, 1.0),
                blue.clamp(0.0, 1.0),
                (alpha * cover * d[4]).clamp(0.0, 1.0),
            );
            r.imm_debug_point3(state, Vec3::new(d[0], d[1], d[2]), &color, size);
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

/// One body's transform in a single call: its cull centre and scale and its
/// camera-relative to-world matrix, written into a new transform (what
/// `SceneList_AddTransform` and three rigid body calls did from Lua). A body
/// whose bounding sphere (`bound` times its scale, about its position) lies
/// wholly behind the eye along `forward` gets none: null is returned; so does
/// a body only a dot this frame (`setDots`) or not yet faded in (`setFade`).
/// The transform's `fade` is how far its meshes have faded out.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_AddBody(
    list: &mut SceneList,
    body: &crate::physics::RigidBody,
    eye: &crate::math::Position,
    fx: f32,
    fy: f32,
    fz: f32,
    bound: f32,
) -> *mut SceneTransform {
    let rel = body.get_position().v - eye.v;
    let (cx, cy, cz) = (rel.x as f32, rel.y as f32, rel.z as f32);
    let scale = body.get_scale();
    let behind = cx * fx + cy * fy + cz * fz < -bound * scale;
    // A body a few pixels across is a dot (its meshes fading out as its dot fades in).
    let fade = list.body_fade(
        body as *const _ as usize,
        [cx, cy, cz],
        bound * scale,
        behind,
    );
    if behind || fade >= 1.0 {
        return std::ptr::null_mut();
    }
    let mut world = crate::math::Matrix::identity();
    body.get_to_world_matrix_into(eye, &mut world);
    let t = list.push_transform();
    t.cx = cx;
    t.cy = cy;
    t.cz = cz;
    t.scale = scale;
    t.world = world.to_cols_array();
    t.fade = fade;
    t as *mut SceneTransform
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
            index,
            &PartDraw {
                bucket,
                mesh: ResourceId(mesh),
                index_count: 36,
                vertex_count: 24,
                pipeline: PipelineId(pipeline),
                bind_group: BindGroupId(material),
                material,
                local_radius: 1.0,
            },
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
        // 1000 px per unit at distance 1: radius 1 at distance 1000 is 1 px.
        list.set_dots(1000.0, 2.0, 3.0, 0.25);
        let at = |d: f32| [0.0, 0.0, -d];
        // 2.5 px: not a dot yet.
        assert!(!list.far_dot(1, at(400.0), 1.0));
        // 1.5 px: a dot, drawn.
        list.reset();
        assert!(list.far_dot(1, at(1000.0 / 1.5), 1.0));
        assert_eq!(list.get_dot_count(), 1);
        // Back at 2.5 px it stays a dot (below 3 px)...
        list.reset();
        assert!(list.far_dot(1, at(400.0), 1.0));
        // ...until it covers 3 px.
        list.reset();
        assert!(!list.far_dot(1, at(1000.0 / 3.5), 1.0));
        // A new body at 2.5 px is a mesh.
        list.reset();
        assert!(!list.far_dot(2, at(400.0), 1.0));
    }

    #[test]
    fn tiny_dots_are_not_drawn_and_dots_are_off_by_default() {
        let mut list = SceneList::new();
        assert!(!list.far_dot(1, [0.0, 0.0, -1.0e6], 1.0));
        list.set_dots(1000.0, 2.0, 3.0, 0.25);
        list.reset();
        assert!(list.far_dot(1, [0.0, 0.0, -1.0e5], 1.0));
        assert_eq!(list.get_dot_count(), 0);
        assert_eq!(list.get_dotted_count(), 1);
        // Inside its own bound a body is never a dot.
        assert!(!list.far_dot(3, [0.0, 0.0, -0.5], 1.0));
    }

    #[test]
    fn a_new_body_fades_in_and_a_gone_one_starts_over() {
        let mut list = SceneList::new();
        // A quarter of the way a frame.
        list.set_fade(0.1, 0.4);
        let fades: Vec<f32> = (0..6)
            .map(|_| {
                list.reset();
                list.body_fade(1, [0.0, 0.0, -10.0], 1.0, false)
            })
            .collect();
        assert_eq!(fades, vec![1.0, 0.75, 0.5, 0.25, 0.0, 0.0]);
        assert_eq!(list.presence_of(1), 1.0);
        // Not seen for a frame: gone, and fading in again when it comes back.
        list.reset();
        list.reset();
        assert_eq!(list.presence_of(1), 0.0);
        assert_eq!(list.body_fade(1, [0.0, 0.0, -10.0], 1.0, false), 1.0);
    }

    #[test]
    fn a_body_behind_the_eye_keeps_its_presence() {
        let mut list = SceneList::new();
        list.set_fade(0.1, 0.4);
        for _ in 0..5 {
            list.reset();
            list.body_fade(1, [0.0, 0.0, 10.0], 1.0, true);
        }
        list.reset();
        assert_eq!(list.body_fade(1, [0.0, 0.0, -10.0], 1.0, false), 0.0);
    }

    #[test]
    fn a_mesh_and_its_dot_cross_fade() {
        let mut list = SceneList::new();
        list.set_dots(1000.0, 2.0, 3.0, 0.25);
        list.set_fade(0.1, 0.2);
        let at = |d: f32| [0.0, 0.0, -d];
        // Shown fully as a mesh.
        for _ in 0..3 {
            list.reset();
            list.body_fade(1, at(100.0), 1.0, false);
        }
        assert_eq!(list.get_dot_count(), 0);
        // Far: the mesh fades out over two frames while the dot fades in.
        list.reset();
        assert_eq!(list.body_fade(1, at(1000.0), 1.0, false), 0.5);
        assert_eq!(list.get_dot_count(), 1);
        assert_eq!(list.dots[0][4], 0.5);
        list.reset();
        assert_eq!(list.body_fade(1, at(1000.0), 1.0, false), 1.0);
        assert_eq!(list.dots[0][4], 1.0);
        // A new body already far is a dot, fading in.
        list.reset();
        assert_eq!(list.body_fade(2, at(1000.0), 1.0, false), 1.0);
        assert!(list.dots.iter().all(|d| d[4] == 1.0));
        list.reset();
        list.body_fade(2, at(1000.0), 1.0, false);
        assert_eq!(list.dots[0][4], 0.5);
    }

    #[test]
    fn a_dot_suddenly_near_is_its_mesh_at_once() {
        let mut list = SceneList::new();
        list.set_dots(1000.0, 2.0, 3.0, 0.25);
        list.set_fade(0.1, 1.0);
        let at = |d: f32| [0.0, 0.0, -d];
        // One pixel wide, for as long as its dot takes to fade in.
        let far = |list: &mut SceneList, key: usize| {
            for _ in 0..12 {
                list.reset();
                assert_eq!(list.body_fade(key, at(1000.0), 1.0, false), 1.0);
            }
        };
        // Near the next frame: no dot of the body's size over it.
        far(&mut list, 1);
        list.reset();
        assert_eq!(list.body_fade(1, at(10.0), 1.0, false), 0.0);
        assert_eq!(list.get_dot_count(), 0);
        // Inside its bound too.
        far(&mut list, 2);
        list.reset();
        assert_eq!(list.body_fade(2, at(0.5), 1.0, false), 0.0);
        assert_eq!(list.get_dot_count(), 0);
        // Just over the size it is a dot below, the two still cross-fade.
        far(&mut list, 3);
        list.reset();
        let faded = list.body_fade(3, at(1000.0 / 3.1), 1.0, false);
        assert!((0.8..1.0).contains(&faded), "{faded}");
        assert_eq!(list.get_dot_count(), 1);
    }

    #[test]
    fn a_body_shown_now_does_not_fade_in() {
        let mut list = SceneList::new();
        list.set_fade(0.1, 0.4);
        list.reset();
        list.show_key_now(7);
        list.reset();
        assert_eq!(list.body_fade(7, [0.0, 0.0, -10.0], 1.0, false), 0.0);
    }
}
