//! Every drawn body of a frame into the scene list in one call.
//!
//! Lua keeps one `SceneLook` for each render component (what it draws, changed
//! only when that changes) and writes one `SceneBody` a frame for each body to
//! draw, in the order they draw. `SceneList_AddBodies` then does for all of
//! them what one call for each body, mesh and shadow caster did: the
//! transform, the far dot and fade (`SceneList_AddBody`), the level of detail
//! by the size on screen, one item a mesh (`SceneList::add_item`), and whether
//! the body can show in the star's shadow map. The result is the same, item by
//! item, as adding them one by one in that order.
//!
//! Pointers are read during the call only; nothing here keeps one. The caller
//! owns what they point to for as long as the call lasts.

use glam::Vec3;

use super::{BindGroupId, Material, PipelineId, SceneList, SceneList_AddBody};
use crate::math::{Matrix, Position};
use crate::physics::RigidBody;
use crate::render::{BlendMode, Mesh, Renderer, ResourceId};

/// One mesh of a body and its material.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct ScenePart {
    pub mesh: *mut Mesh,
    pub material: *mut Material,
    /// Not 0: only detail, left out while the hull draws its coarsest level.
    pub detail: u32,
    /// Not 0: Lua fills the values of each draw (`SceneList_Due`).
    pub per_draw: u32,
}

/// What a render component draws. Lua keeps it from frame to frame.
#[repr(C)]
#[derive(Debug)]
pub struct SceneLook {
    pub parts: *const ScenePart,
    /// Coarser meshes of the first part, finest first.
    pub lods: *const *mut Mesh,
    /// The radius on screen (pixels) below which each is drawn; null: the
    /// frame's (`SceneFrame::lod_px`).
    pub lod_px: *const f64,
    /// How far its meshes reach from the body's origin (mesh units).
    pub reach: f64,
    pub part_count: u32,
    pub lod_count: u32,
    pub lod_px_count: u32,
    /// The level drawn last: 0 its own mesh, else the place in `lods` from 1.
    pub lod_at: u32,
}

/// One body to draw this frame.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SceneBody {
    /// Null: drawn at the eye's origin and never culled (a sky).
    pub body: *const RigidBody,
    pub look: *mut SceneLook,
    /// Not 0: shown at once, without fading in (`SceneList::show_now`).
    pub show_now: u32,
    pub _pad: u32,
}

/// What all bodies of a frame share.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct SceneFrame {
    pub eye: [f64; 3],
    /// Pixels per unit of size over distance on the screen; 0: no levels of
    /// detail.
    pub px_per_unit: f64,
    pub lod_px: *const f64,
    /// The share of a threshold a size must pass it by before the level
    /// changes.
    pub hysteresis: f64,
    /// The star's shadow map as it was last drawn: across the light and up it,
    /// and each cascade's half width and texel (world units).
    pub right: [f64; 3],
    pub up: [f64; 3],
    pub half: [f64; 3],
    pub texel: [f64; 3],
    /// No body reaching farther than this casts into it.
    pub caster_max_radius: f64,
    /// The eye's forward direction.
    pub forward: [f32; 3],
    pub lod_px_count: u32,
    /// Not 0: say which bodies cast a shadow.
    pub casters: u32,
    /// How many cascades; 0: none drawn yet, so every body may show in it.
    pub cascades: u32,
}

/// A body that can show in the star's shadow map.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SceneCaster {
    pub world: [f32; 16],
    pub cx: f64,
    pub cy: f64,
    pub cz: f64,
    pub radius: f64,
    /// Its place in the frame's bodies, from 0.
    pub body: u32,
    pub _pad: u32,
}

/// An item whose draw values Lua fills.
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SceneDue {
    pub item: u32,
    /// The body's place in the frame's bodies and the part's in its look, from 0.
    pub body: u32,
    pub part: u32,
    pub bucket: u32,
}

// The script declares the same structs (ffi_ext/SceneList.lua).
const _: () = {
    assert!(size_of::<ScenePart>() == 24 && size_of::<SceneLook>() == 48);
    assert!(size_of::<SceneBody>() == 24 && size_of::<SceneFrame>() == 176);
    assert!(size_of::<SceneCaster>() == 104 && size_of::<SceneDue>() == 16);
};

/// What an item draws, read from its mesh and material.
#[derive(Debug, Clone, Copy)]
pub(super) struct PartDraw {
    pub bucket: BlendMode,
    pub mesh: ResourceId,
    pub index_count: u32,
    pub vertex_count: u32,
    pub pipeline: PipelineId,
    pub bind_group: BindGroupId,
    pub material: u32,
    pub local_radius: f32,
}

impl PartDraw {
    pub(super) fn of(r: &mut Renderer, mesh: &mut Mesh, material: &mut Material) -> Self {
        let bind_group = material.ensure_ready(r);
        let pipeline = material.pipeline(r);
        let (id, index_count) = mesh.resource_and_index_count(r);
        // Sphere around the mesh's local origin that contains the mesh: its
        // own radius plus the distance of its centre from the origin. Exact
        // for origin-centred meshes, conservative otherwise.
        let mut center = Vec3::ZERO;
        mesh.get_center(&mut center);
        PartDraw {
            bucket: material.blend_mode(),
            mesh: id,
            index_count,
            vertex_count: mesh.get_vertex_count().max(0) as u32,
            pipeline,
            bind_group,
            material: material.uid(),
            local_radius: center.length() + mesh.get_radius(),
        }
    }
}

/// `count` values at `at`, or none at null.
///
/// # Safety
/// `at` is null or points to `count` values that outlive the slice.
#[allow(unsafe_code)]
unsafe fn slice_at<'a, T>(at: *const T, count: u32) -> &'a [T] {
    if at.is_null() || count == 0 {
        &[]
    } else {
        unsafe { std::slice::from_raw_parts(at, count as usize) }
    }
}

/// The level of detail a hull `radius` in size (world units) draws at `rel`
/// from the eye: its own mesh (0) while it covers the first threshold's pixels
/// or more, else the coarsest level whose threshold it still covers. A level
/// is kept until the size passes its threshold by the hysteresis share either
/// way, so a hull at the threshold doesn't flicker between them.
fn level_of(at: u32, levels: u32, px: &[f64], hysteresis: f64, size: f64) -> u32 {
    let count = levels.min(px.len() as u32);
    let mut want = 0;
    for k in 1..=count {
        if size < px[k as usize - 1] {
            want = k;
        }
    }
    if want == at {
        return at;
    }
    let Some(&edge) = px.get(want.max(at) as usize - 1) else {
        return want;
    };
    // Moving finer needs the size above the threshold by the share; coarser,
    // below it by the share.
    if (want < at && size > edge * (1.0 + hysteresis))
        || (want > at && size < edge * (1.0 - hysteresis))
    {
        want
    } else {
        at
    }
}

impl SceneFrame {
    /// Whether a body reaching `radius` round `c` (from the eye) can show in
    /// the shadow map: across the light, within the largest cascade it covers
    /// more than a texel of, with a texel's slack.
    fn may_cast(&self, radius: f64, c: [f64; 3]) -> bool {
        if radius > self.caster_max_radius {
            return false;
        }
        let count = self.cascades.min(3) as usize;
        if count == 0 {
            return true;
        }
        let Some(k) = (0..count).rev().find(|&k| radius > self.texel[k]) else {
            return false;
        };
        let limit = self.half[k] + radius + 2.0 * self.texel[k];
        let along = |a: &[f64; 3]| (c[0] * a[0] + c[1] * a[1] + c[2] * a[2]).abs();
        along(&self.right) <= limit && along(&self.up) <= limit
    }
}

impl SceneList {
    /// Adds `bodies` in their order; `draw_of` reads what a mesh with a
    /// material draws.
    ///
    /// # Safety
    /// Every pointer in `bodies`, their looks and `frame` is null or valid,
    /// and no two threads use them, for the length of the call.
    #[allow(unsafe_code)]
    pub(super) unsafe fn add_bodies_with(
        &mut self,
        bodies: &[SceneBody],
        frame: &SceneFrame,
        mut draw_of: impl FnMut(&ScenePart, *mut Mesh) -> PartDraw,
    ) {
        let eye = Position::new(frame.eye[0], frame.eye[1], frame.eye[2]);
        let [fx, fy, fz] = frame.forward;
        let frame_px = unsafe { slice_at(frame.lod_px, frame.lod_px_count) };
        for (k, b) in bodies.iter().enumerate() {
            let look = unsafe { &mut *b.look };
            let body = unsafe { b.body.as_ref() };
            let (transform, scale, rel) = if let Some(body) = body {
                if b.show_now != 0 {
                    self.show_now(body);
                }
                let t = SceneList_AddBody(self, body, &eye, fx, fy, fz, look.reach as f32);
                let t = unsafe { t.as_ref() }.copied();
                if frame.casters != 0 {
                    // A body behind the eye still shadows what is in front of it.
                    let scale = t.map_or_else(|| body.get_scale(), |t| t.scale);
                    let radius = look.reach * scale as f64;
                    let c = t.map_or_else(
                        || {
                            let v = body.get_position().v - eye.v;
                            [v.x, v.y, v.z]
                        },
                        |t| [t.cx as f64, t.cy as f64, t.cz as f64],
                    );
                    if frame.may_cast(radius, c) {
                        let world = t.map_or_else(
                            || {
                                let mut world = Matrix::identity();
                                body.get_to_world_matrix_into(&eye, &mut world);
                                world.to_cols_array()
                            },
                            |t| t.world,
                        );
                        self.casters.push(SceneCaster {
                            world,
                            cx: c[0],
                            cy: c[1],
                            cz: c[2],
                            radius,
                            body: k as u32,
                            _pad: 0,
                        });
                    }
                }
                let Some(t) = t else { continue };
                (t.index, t.scale, [t.cx as f64, t.cy as f64, t.cz as f64])
            } else {
                let t = self.push_transform();
                t.scale = -1.0;
                t.world = glam::Mat4::IDENTITY.to_cols_array();
                (t.index, -1.0, [0.0; 3])
            };

            let parts = unsafe { slice_at(look.parts, look.part_count) };
            let lods = unsafe { slice_at(look.lods, look.lod_count) };
            let Some(first) = parts.first() else { continue };
            let mut hull = first.mesh;
            if scale > 0.0 && !lods.is_empty() && frame.px_per_unit > 0.0 {
                let px = if look.lod_px.is_null() {
                    frame_px
                } else {
                    unsafe { slice_at(look.lod_px, look.lod_px_count) }
                };
                let d = (rel[0] * rel[0] + rel[1] * rel[1] + rel[2] * rel[2]).sqrt();
                let size = if d > 0.0 {
                    let radius = unsafe { &mut *hull }.get_radius() as f64;
                    radius * scale as f64 / d * frame.px_per_unit
                } else {
                    f64::INFINITY
                };
                look.lod_at = level_of(look.lod_at, look.lod_count, px, frame.hysteresis, size);
                if let Some(&mesh) = lods.get((look.lod_at as usize).wrapping_sub(1)) {
                    hull = mesh;
                }
            }
            let coarse = scale > 0.0 && lods.last().is_some_and(|&last| last == hull);
            for (p, part) in parts.iter().enumerate() {
                if coarse && part.detail != 0 {
                    continue;
                }
                let draw = draw_of(part, if p == 0 { hull } else { part.mesh });
                let item = self.push_item(transform, &draw);
                if part.per_draw != 0 {
                    self.due.push(SceneDue {
                        item,
                        body: k as u32,
                        part: p as u32,
                        bucket: draw.bucket as u32,
                    });
                }
            }
        }
    }
}

/// `list:addBodies(...)` backend: `count` bodies at `bodies`, in the order they
/// draw. Commits the materials that changed, so not inside an open pass.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn SceneList_AddBodies(
    list: &mut SceneList,
    r: &mut Renderer,
    bodies: *const SceneBody,
    count: u32,
    frame: &SceneFrame,
) {
    // SAFETY: Lua fills the array for this call and holds what it points to.
    unsafe {
        let bodies = slice_at(bodies, count);
        list.add_bodies_with(bodies, frame, |part, mesh| {
            PartDraw::of(r, &mut *mesh, &mut *part.material)
        });
    }
}

/// The bodies of the last `SceneList_AddBodies` that can show in the star's
/// shadow map, `count` of them. Valid until the next `addBodies` or `reset`.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_Casters(list: &SceneList, count: &mut u32) -> *const SceneCaster {
    *count = list.casters.len() as u32;
    list.casters.as_ptr()
}

/// The items of the bucket last prepared that survived and whose draw values
/// Lua fills, in the order they were added. Valid until the next `prepare` or
/// `reset`.
#[allow(unsafe_code, non_snake_case, improper_ctypes_definitions)]
#[unsafe(no_mangle)]
pub extern "C" fn SceneList_Due(list: &SceneList, count: &mut u32) -> *const SceneDue {
    *count = list.due_now.len() as u32;
    list.due_now.as_ptr()
}

#[cfg(test)]
mod tests {
    use glam::Mat4;

    use super::*;
    use crate::math::{Matrix, Quat};
    use crate::render::CameraRenderData;

    /// Numbers from 0 to 1, the same each run.
    struct Dice(u64);
    impl Dice {
        fn roll(&mut self) -> f64 {
            self.0 ^= self.0 << 13;
            self.0 ^= self.0 >> 7;
            self.0 ^= self.0 << 17;
            (self.0 >> 11) as f64 / (1u64 << 53) as f64
        }
        fn within(&mut self, reach: f64) -> f64 {
            (self.roll() * 2.0 - 1.0) * reach
        }
    }

    /// A mesh's draw without a GPU: known by its address.
    fn draw_of(part: &ScenePart, mesh: *mut Mesh) -> PartDraw {
        let material = part.material as usize as u32;
        let blend = [BlendMode::Disabled, BlendMode::Additive, BlendMode::Alpha];
        PartDraw {
            bucket: blend[material as usize % 3],
            mesh: ResourceId(mesh as usize as u64),
            index_count: 36,
            vertex_count: 24,
            pipeline: PipelineId(material % 2),
            bind_group: BindGroupId(material),
            material,
            local_radius: 1.5,
        }
    }

    /// One body after the other, as the script did it.
    #[allow(unsafe_code)]
    fn one_by_one(list: &mut SceneList, bodies: &[SceneBody], f: &SceneFrame) -> Vec<SceneCaster> {
        let eye = Position::new(f.eye[0], f.eye[1], f.eye[2]);
        let mut casters = Vec::new();
        for (k, b) in bodies.iter().enumerate() {
            let look = unsafe { &mut *b.look };
            let Some(body) = (unsafe { b.body.as_ref() }) else {
                let t = list.push_transform();
                t.scale = -1.0;
                t.world = Mat4::IDENTITY.to_cols_array();
                let index = t.index;
                let parts = unsafe { slice_at(look.parts, look.part_count) };
                for p in parts {
                    list.push_item(index, &draw_of(p, p.mesh));
                }
                continue;
            };
            if b.show_now != 0 {
                list.show_now(body);
            }
            let [fx, fy, fz] = f.forward;
            let t = SceneList_AddBody(list, body, &eye, fx, fy, fz, look.reach as f32);
            let t = unsafe { t.as_ref() }.copied();
            let v = body.get_position().v - eye.v;
            let radius = look.reach * body.get_scale() as f64;
            let c = match t {
                Some(t) => [t.cx as f64, t.cy as f64, t.cz as f64],
                None => [v.x, v.y, v.z],
            };
            if f.casters != 0 && f.may_cast(radius, c) {
                let mut world = Matrix::identity();
                body.get_to_world_matrix_into(&eye, &mut world);
                casters.push(SceneCaster {
                    world: world.to_cols_array(),
                    cx: c[0],
                    cy: c[1],
                    cz: c[2],
                    radius,
                    body: k as u32,
                    _pad: 0,
                });
            }
            let Some(t) = t else { continue };
            let parts = unsafe { slice_at(look.parts, look.part_count) };
            let lods = unsafe { slice_at(look.lods, look.lod_count) };
            let mut hull = parts[0].mesh;
            if !lods.is_empty() {
                let px = unsafe { slice_at(f.lod_px, f.lod_px_count) };
                let d = (c[0] * c[0] + c[1] * c[1] + c[2] * c[2]).sqrt();
                let size = unsafe { &mut *hull }.get_radius() as f64 * t.scale as f64 / d;
                let size = size * f.px_per_unit;
                look.lod_at = level_of(look.lod_at, look.lod_count, px, f.hysteresis, size);
                if look.lod_at > 0 {
                    hull = lods[look.lod_at as usize - 1];
                }
            }
            let coarse = !lods.is_empty() && look.lod_at == look.lod_count;
            for (p, part) in parts.iter().enumerate() {
                if !(coarse && part.detail != 0) {
                    list.push_item(
                        t.index,
                        &draw_of(part, if p == 0 { hull } else { part.mesh }),
                    );
                }
            }
        }
        casters
    }

    #[test]
    #[allow(unsafe_code)]
    fn all_at_once_is_the_same_as_one_by_one() {
        let mut dice = Dice(0x9e37_79b9_7f4a_7c15);
        let mut meshes: Vec<Box<Mesh>> = (1..=6).map(|n| Box::new(Mesh::new_box(n))).collect();
        let at: Vec<*mut Mesh> = meshes.iter_mut().map(|m| &mut **m as *mut Mesh).collect();
        let lods = [at[4], at[5]];
        let mut hulls: Vec<Box<RigidBody>> = Vec::new();
        let mut parts: Vec<Vec<ScenePart>> = Vec::new();
        for _ in 0..200 {
            let mut body = RigidBody::new_sphere();
            body.set_scale((0.2 + dice.roll() * 30.0) as f32);
            hulls.push(body);
            let n = 1 + (dice.roll() * 3.0) as usize;
            parts.push(
                (0..n)
                    .map(|p| ScenePart {
                        mesh: at[(dice.roll() * 4.0) as usize],
                        material: (1 + (dice.roll() * 9.0) as usize) as *mut Material,
                        detail: (p > 0 && dice.roll() < 0.5) as u32,
                        per_draw: (dice.roll() < 0.6) as u32,
                    })
                    .collect(),
            );
        }
        let look = |k: usize| SceneLook {
            parts: parts[k].as_ptr(),
            lods: if k % 2 == 0 {
                lods.as_ptr()
            } else {
                std::ptr::null()
            },
            lod_px: std::ptr::null(),
            reach: 1.75,
            part_count: parts[k].len() as u32,
            lod_count: if k % 2 == 0 { 2 } else { 0 },
            lod_px_count: 0,
            lod_at: 0,
        };
        let mut looks_a: Vec<SceneLook> = (0..hulls.len()).map(look).collect();
        let mut looks_b: Vec<SceneLook> = (0..hulls.len()).map(look).collect();
        let (mut a, mut b) = (SceneList::new(), SceneList::new());
        for list in [&mut a, &mut b] {
            list.set_dots(700.0, 3.0, 4.0, 0.5);
            list.set_fade(0.016, 0.1);
        }
        let (px, mut casting, mut coarse) = ([60.0, 20.0], 0, 0);
        for step in 0..60 {
            for body in &mut hulls {
                if step == 0 || dice.roll() < 0.2 {
                    let p = [dice.within(900.0), dice.within(900.0), dice.within(900.0)];
                    body.set_position(&Position::new(1e7 + p[0], p[1], p[2]));
                    let turn = Vec3::new(dice.roll() as f32, 1.0, dice.roll() as f32).normalize();
                    body.set_rotation(&mut Quat::from_axis_angle(&turn, dice.roll() as f32 * 6.0));
                }
            }
            let f = SceneFrame {
                eye: [
                    1e7 + dice.within(50.0),
                    dice.within(50.0),
                    dice.within(50.0),
                ],
                px_per_unit: 700.0,
                lod_px: px.as_ptr(),
                hysteresis: 0.15,
                right: [1.0, 0.0, 0.0],
                up: [0.0, 1.0, 0.0],
                half: [40.0, 160.0, 640.0],
                texel: [0.04, 0.16, 0.64],
                caster_max_radius: 45.0,
                forward: [0.0, 0.0, -1.0],
                lod_px_count: 2,
                casters: (step % 7 != 0) as u32,
                cascades: if step < 3 { 0 } else { 3 },
            };
            let drawn: Vec<(usize, u32)> = (0..hulls.len())
                .filter_map(|k| {
                    let (drawn, now) = (dice.roll() < 0.9, dice.roll() < 0.05);
                    drawn.then_some((k, now as u32))
                })
                .collect();
            let bodies = |looks: &mut [SceneLook]| -> Vec<SceneBody> {
                let looks = looks.as_mut_ptr();
                drawn
                    .iter()
                    .map(|&(k, show_now)| SceneBody {
                        body: if k == 5 { std::ptr::null() } else { &*hulls[k] },
                        look: unsafe { looks.add(k) },
                        show_now,
                        _pad: 0,
                    })
                    .collect()
            };
            let (in_a, in_b) = (bodies(&mut looks_a), bodies(&mut looks_b));
            a.reset();
            b.reset();
            let casters = one_by_one(&mut a, &in_a, &f);
            unsafe { b.add_bodies_with(&in_b, &f, draw_of) };
            assert_eq!(a.transforms, b.transforms);
            assert_eq!(a.items, b.items);
            assert_eq!(casters, b.casters);
            assert_eq!(a.get_dot_count(), b.get_dot_count());
            assert_eq!(a.get_dotted_count(), b.get_dotted_count());
            for (x, y) in looks_a.iter().zip(&looks_b) {
                assert_eq!(x.lod_at, y.lod_at);
                coarse += (x.lod_at == 2) as u32;
            }
            casting += casters.len();

            // What Lua fills: the surviving items that ask for it, in the order they were added.
            let view = Matrix::look_at(&Vec3::ZERO, &Vec3::new(0.0, 0.0, -1.0), &Vec3::Y);
            let proj = Matrix::perspective(70.0, 1.0, 0.1, 5000.0);
            let camera = CameraRenderData::new(
                Mat4::from_cols_array(&view.to_cols_array()),
                Mat4::from_cols_array(&proj.to_cols_array()),
                Vec3::ZERO,
            );
            for bucket in [BlendMode::Disabled, BlendMode::Additive, BlendMode::Alpha] {
                b.prepare(bucket, true, &camera);
                let want: Vec<SceneDue> = b
                    .due
                    .iter()
                    .copied()
                    .filter(|d| d.bucket == bucket as u32 && b.visible()[d.item as usize] == 1)
                    .collect();
                assert_eq!(b.due_now, want);
                for d in &b.due_now {
                    let k = drawn[d.body as usize].0;
                    assert_ne!(parts[k][d.part as usize].per_draw, 0);
                }
            }
        }
        // The rolls reached what they are there for.
        assert!(casting > 1000 && coarse > 1000);
    }
}
