//! Collision shapes of bodies. A shape built from a mesh is kept by that mesh, so every body made
//! from the mesh shares it, and it is freed once the mesh and those bodies are gone.

use std::collections::HashMap;
use std::sync::{Arc, Weak};

use rapier3d_f64::prelude as rp;
use rapier3d_f64::prelude::nalgebra as na;
use tracing::warn;

use crate::engine::catch_expected;
// A glob, for the vector conversion traits as well.
use crate::physics::*;
use crate::render::{Mesh, Vertex};

/// The scale of a shape at its authored size.
const UNSCALED: f32 = 1.0;

/// Which collision shape is built from a mesh.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub(crate) enum MeshShapeKind {
    ConvexHull,
    ConvexDecomposition,
    Trimesh,
}

/// The shapes built from one version of a mesh. The shape at the authored size is kept, since
/// every other size is made from it. A shape at another size is only shared while a body holds
/// it: a mesh that outlives its bodies would otherwise keep one shape per size ever asked for.
#[derive(Default)]
pub(crate) struct ShapeCache {
    version: u64,
    shapes: HashMap<(MeshShapeKind, u32), rp::SharedShape>,
    scaled_shapes: HashMap<(MeshShapeKind, u32), Weak<dyn rp::Shape>>,
}

impl ShapeCache {
    /// The shape of `kind` at `scale` for the mesh data at `version`, built on first use. A new
    /// version drops the shapes of the old one; bodies that use them keep their own reference.
    pub(crate) fn get(
        &mut self,
        version: u64,
        kind: MeshShapeKind,
        scale: f32,
        vertices: &[Vertex],
        indices: &[i32],
    ) -> rp::SharedShape {
        if self.version != version {
            self.shapes.clear();
            self.scaled_shapes.clear();
            self.version = version;
        }

        let key = (kind, scale.to_bits());
        if let Some(shape) = self.shapes.get(&key) {
            return shape.clone();
        }
        if let Some(shape) = self.scaled_shapes.get(&key).and_then(Weak::upgrade) {
            return rp::SharedShape(shape);
        }

        let shape = match kind {
            // A shape of another size is a scaled copy of the unscaled one, which is cheaper than
            // building it from the mesh again. For a decomposition that matters most: it is made
            // once at the authored size and every other scale scales its pieces, because a
            // decomposition takes hundreds of milliseconds for a station's hull where scaling one
            // takes microseconds, and ships and stations are made at many scales.
            _ if scale != UNSCALED => {
                let unscaled = self.get(version, kind, UNSCALED, vertices, indices);
                scaled(&unscaled, scale).unwrap_or_else(|| match kind {
                    // A decomposition's stand-in that no scaling is known for: decompose the
                    // scaled mesh.
                    MeshShapeKind::ConvexDecomposition => convex_decomposition_or_hull(
                        &convert_vertices(scale, vertices),
                        &convert_indices(indices),
                    ),
                    _ => panic!("Scaling a {kind:?} by {scale} failed"),
                })
            }
            MeshShapeKind::ConvexDecomposition => convex_decomposition_or_hull(
                &convert_vertices(UNSCALED, vertices),
                &convert_indices(indices),
            ),
            MeshShapeKind::ConvexHull => {
                rp::SharedShape::convex_hull(&convert_vertices(UNSCALED, vertices))
                    .expect("Convex hull computation failed")
            }
            MeshShapeKind::Trimesh => rp::SharedShape::trimesh(
                convert_vertices(UNSCALED, vertices),
                convert_indices(indices),
            ),
        };
        if scale == UNSCALED {
            self.shapes.insert(key, shape.clone());
        } else {
            self.scaled_shapes.retain(|_, held| held.strong_count() > 0);
            self.scaled_shapes.insert(key, Arc::downgrade(&shape.0));
        }
        shape
    }
}

impl ShapeCache {
    /// Whether the shape of `kind` at `scale` for the mesh data at `version` is built.
    pub(crate) fn has(&self, version: u64, kind: MeshShapeKind, scale: f32) -> bool {
        self.version == version && self.shapes.contains_key(&(kind, scale.to_bits()))
    }

    /// Keeps `shape`, built elsewhere (`CollisionShapeJob`), as the unscaled shape of `kind` for the
    /// mesh data at `version`, the mesh's current version.
    pub(crate) fn keep(&mut self, version: u64, kind: MeshShapeKind, shape: rp::SharedShape) {
        if self.version != version {
            self.shapes.clear();
            self.version = version;
        }
        self.shapes.insert((kind, UNSCALED.to_bits()), shape);
    }
}

/// The unscaled convex decomposition of a mesh's `vertices` and `indices`, as `ShapeCache::get`
/// builds it: for a build on another thread.
pub(crate) fn decomposition_of(
    vertices: &[Vertex],
    indices: &[i32],
) -> impl FnOnce() -> rp::SharedShape + Send + 'static {
    let (vertices, indices) = (
        convert_vertices(UNSCALED, vertices),
        convert_indices(indices),
    );
    move || convex_decomposition_or_hull(&vertices, &indices)
}

impl CollisionShapeType {
    /// The shape at `scale` times its authored size.
    pub(crate) fn shape(&self, scale: f32) -> rp::SharedShape {
        let from_mesh = |mesh: &Mesh, kind| mesh.collision_shape(kind, scale);
        match self {
            Self::Box { half_extents } => rp::SharedShape::cuboid(
                (half_extents.x * scale) as rp::Real,
                (half_extents.y * scale) as rp::Real,
                (half_extents.z * scale) as rp::Real,
            ),
            Self::Sphere { radius } => rp::SharedShape::ball((radius * scale) as rp::Real),
            Self::ConvexHull { mesh } => from_mesh(mesh, MeshShapeKind::ConvexHull),
            Self::ConvexDecomposition { mesh } => {
                from_mesh(mesh, MeshShapeKind::ConvexDecomposition)
            }
            Self::Trimesh { mesh } => from_mesh(mesh, MeshShapeKind::Trimesh),
        }
    }
}

/// A uniformly scaled copy of a shape built from a mesh: a convex hull, a trimesh, or a
/// decomposition's compound of pieces (or the hull or ball that stood in for one). `None` for a
/// shape no scaling is known for, so the caller can build it from the mesh instead.
fn scaled(shape: &rp::SharedShape, scale: f32) -> Option<rp::SharedShape> {
    let real = scale as rp::Real;
    let factor = rp::Vector::repeat(real);
    if let Some(hull) = shape.as_convex_polyhedron() {
        return Some(rp::SharedShape::new(hull.clone().scaled(&factor)?));
    }
    if let Some(trimesh) = shape.as_trimesh() {
        return Some(rp::SharedShape::new(trimesh.clone().scaled(&factor)));
    }
    if let Some(compound) = shape.as_compound() {
        // Each piece scales, and so does where it sits.
        let parts = compound
            .shapes()
            .iter()
            .map(|(iso, part)| {
                let mut iso = *iso;
                iso.translation.vector *= real;
                Some((iso, scaled(part, scale)?))
            })
            .collect::<Option<Vec<_>>>()?;
        return Some(rp::SharedShape::compound(parts));
    }
    shape
        .as_ball()
        .map(|ball| rp::SharedShape::ball(ball.radius * real))
}

/// The convex decomposition of a mesh. The decomposition panics on some degenerate pieces (a
/// flat or collapsed part of a generated hull); then the mesh's convex hull stands in, or a
/// ball round its vertices if even that fails, so a bad mesh costs collision detail, not the
/// game. Those panics are caught quietly (`catch_expected`): the engine's panic hook, which
/// reports to Lua as fatal, stays quiet for this thread only.
fn convex_decomposition_or_hull(
    vertices: &[rp::Point<rp::Real>],
    indices: &[[u32; 3]],
) -> rp::SharedShape {
    if let Ok(shape) = catch_expected(|| rp::SharedShape::convex_decomposition(vertices, indices)) {
        return shape;
    }
    warn!(
        "Convex decomposition failed on a mesh of {} vertices; using its convex hull",
        vertices.len()
    );
    catch_expected(|| rp::SharedShape::convex_hull(vertices))
        .ok()
        .flatten()
        .unwrap_or_else(|| {
            let radius = vertices
                .iter()
                .map(|p| p.coords.norm())
                .fold(0.0, rp::Real::max);
            rp::SharedShape::ball(radius.max(1e-6))
        })
}

fn convert_vertices(scale: f32, vertices: &[Vertex]) -> Vec<na::Point3<rp::Real>> {
    vertices
        .iter()
        .map(|v| (v.p * scale).to_na_point())
        .collect()
}

/// The whole triangles of an index list.
fn convert_indices(indices: &[i32]) -> Vec<[u32; 3]> {
    indices
        .chunks_exact(3)
        .map(|t| [t[0] as u32, t[1] as u32, t[2] as u32])
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::Vec3;

    const KINDS: [MeshShapeKind; 3] = [
        MeshShapeKind::ConvexHull,
        MeshShapeKind::ConvexDecomposition,
        MeshShapeKind::Trimesh,
    ];

    fn tetrahedron() -> Mesh {
        let mut mesh = Mesh::new();
        for p in [
            Vec3::new(1.0, 1.0, 1.0),
            Vec3::new(-1.0, -1.0, 1.0),
            Vec3::new(-1.0, 1.0, -1.0),
            Vec3::new(1.0, -1.0, -1.0),
        ] {
            mesh.add_vertex(p.x, p.y, p.z, p.x, p.y, p.z, 0.0, 0.0);
        }
        for [a, b, c] in [[0, 1, 2], [0, 3, 1], [0, 2, 3], [1, 3, 2]] {
            mesh.add_tri(a, b, c);
        }
        mesh
    }

    fn watch(shape: &rp::SharedShape) -> Weak<dyn rp::Shape> {
        Arc::downgrade(&shape.0)
    }

    #[test]
    fn test_shapes_are_shared_by_kind_and_scale() {
        let mesh = tetrahedron();
        for kind in KINDS {
            for scale in [UNSCALED, 2.0] {
                let first = mesh.collision_shape(kind, scale);
                let again = mesh.clone().collision_shape(kind, scale);
                assert!(Arc::ptr_eq(&first.0, &again.0), "{kind:?} at {scale}");
            }
            let unscaled = mesh.collision_shape(kind, UNSCALED);
            let doubled = mesh.collision_shape(kind, 2.0);
            let width = |s: &rp::SharedShape| s.compute_local_aabb().extents().x;
            assert!(
                (width(&doubled) - 2.0 * width(&unscaled)).abs() < 1e-6,
                "{kind:?}"
            );
        }
    }

    #[test]
    fn test_shapes_are_freed_with_the_mesh_and_its_bodies() {
        let mut mesh = tetrahedron();
        let hull_body = RigidBody::new_convex_hull_from_mesh(&mut mesh);
        let parts_body = RigidBody::new_convex_decomposition_from_mesh(&mut mesh);
        let trimesh_body = RigidBody::new_trimesh_from_mesh(&mut mesh);
        let shapes = KINDS.map(|kind| watch(&mesh.collision_shape(kind, UNSCALED)));

        drop(mesh);
        assert!(shapes.iter().all(|shape| shape.upgrade().is_some()));

        drop((hull_body, parts_body, trimesh_body));
        assert!(shapes.iter().all(|shape| shape.upgrade().is_none()));
    }

    /// Waits for a mesh's decomposition job, as a task polls it a frame at a time.
    fn wait_for(job: &mut crate::render::CollisionShapeJob) {
        let started = std::time::Instant::now();
        while !job.poll() {
            assert!(
                started.elapsed().as_secs() < 30,
                "the decomposition never came"
            );
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
    }

    /// A decomposition built on its thread is the one the mesh's bodies get, and a mesh that has
    /// one has nothing to wait for; one built for data the mesh no longer has is dropped.
    #[test]
    fn test_a_decomposition_built_on_a_thread_is_kept_by_its_mesh() {
        let mesh = Mesh::new_box_sphere(4);
        let kind = MeshShapeKind::ConvexDecomposition;
        let mut job = mesh.collision_job();
        wait_for(&mut job);
        let built = mesh.collision_shape(kind, UNSCALED);
        assert!(mesh.collision_shapes_have(kind));
        assert!(
            mesh.collision_job().poll(),
            "a mesh with its decomposition has nothing to wait for"
        );
        assert!(Arc::ptr_eq(
            &built.0,
            &mesh.collision_shape(kind, UNSCALED).0
        ));

        let mut changed = Mesh::new_box_sphere(4);
        let mut stale = changed.collision_job();
        changed.add_vertex(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        wait_for(&mut stale);
        assert!(
            !changed.collision_shapes_have(kind),
            "kept for data the mesh no longer has"
        );
    }

    /// A decomposition at another scale is the unscaled one's pieces scaled, not the scaled mesh
    /// decomposed again (a decomposition takes hundreds of milliseconds, scaling one microseconds):
    /// asking only for the scaled one builds the unscaled one on the way, which stays cached. And
    /// the scaled one covers the scaled mesh.
    #[test]
    fn test_a_decomposition_at_a_scale_is_the_unscaled_one_scaled() {
        let mesh = Mesh::new_box_sphere(6);
        let kind = MeshShapeKind::ConvexDecomposition;
        let (vertices, indices) = (mesh.get_vertex_data(), mesh.get_index_data());
        let mut cache = ShapeCache::default();
        let scaled_shape = cache.get(1, kind, 3.0, &vertices, &indices);

        assert!(
            cache.shapes.contains_key(&(kind, UNSCALED.to_bits())),
            "a scaled decomposition comes from the unscaled one, which stays cached"
        );
        assert!(
            scaled_shape.as_compound().is_some(),
            "it stays a compound of pieces"
        );

        let unscaled_aabb = cache
            .get(1, kind, UNSCALED, &vertices, &indices)
            .compute_local_aabb();
        let scaled_aabb = scaled_shape.compute_local_aabb();
        for axis in 0..3 {
            assert!((scaled_aabb.mins[axis] - 3.0 * unscaled_aabb.mins[axis]).abs() < 1e-6);
            assert!((scaled_aabb.maxs[axis] - 3.0 * unscaled_aabb.maxs[axis]).abs() < 1e-6);
        }
    }

    /// A mesh that lives on does not keep the shapes of sizes nobody uses any more.
    #[test]
    fn test_a_shape_of_another_size_is_freed_with_its_last_body() {
        let mesh = tetrahedron();
        for kind in KINDS {
            let held = mesh.collision_shape(kind, 2.0);
            let again = mesh.collision_shape(kind, 2.0);
            assert!(
                Arc::ptr_eq(&held.0, &again.0),
                "{kind:?}: shared while held"
            );

            let gone = watch(&held);
            drop((held, again));
            assert!(gone.upgrade().is_none(), "{kind:?}: freed with its holders");

            let rebuilt = mesh.collision_shape(kind, 2.0);
            assert!(
                (rebuilt.compute_local_aabb().extents().x
                    - 2.0
                        * mesh
                            .collision_shape(kind, UNSCALED)
                            .compute_local_aabb()
                            .extents()
                            .x)
                    .abs()
                    < 1e-6,
                "{kind:?}: asked for again, it is rebuilt"
            );
        }
    }

    #[test]
    fn test_changing_the_mesh_replaces_its_shapes() {
        let mut mesh = tetrahedron();
        let old = mesh.collision_shape(MeshShapeKind::ConvexHull, UNSCALED);
        let old_watch = watch(&old);
        let old_width = old.compute_local_aabb().extents().x;
        drop(old);
        assert!(old_watch.upgrade().is_some());

        mesh.scale_uniform(3.0);
        let new = mesh.collision_shape(MeshShapeKind::ConvexHull, UNSCALED);

        assert!(old_watch.upgrade().is_none());
        assert!((new.compute_local_aabb().extents().x - 3.0 * old_width).abs() < 1e-6);
    }
}
