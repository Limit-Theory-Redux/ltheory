use std::collections::HashMap;
use std::sync::{Arc, Weak, mpsc};

use rapier3d_f64::prelude as rp;
use rapier3d_f64::prelude::nalgebra as na;

use crate::physics::NalgebraVecInterop;
use crate::render::Vertex;

#[derive(PartialEq, Eq, Hash, Debug, Copy, Clone)]
pub enum MeshShapeKind {
    ConvexHull,
    ConvexDecomposition,
    Trimesh,
}

#[derive(PartialEq, Eq, Hash, Debug, Copy, Clone)]
struct ScaledShapeKey {
    kind: MeshShapeKind,
    scale: u32,
}

impl ScaledShapeKey {
    fn new(kind: MeshShapeKind, scale: f32) -> Self {
        Self {
            kind,
            scale: scale.to_bits(),
        }
    }
}

pub struct ShapeCache {
    version: u64,
    unscaled_shapes: HashMap<MeshShapeKind, rp::SharedShape>,
    scaled_shapes: HashMap<ScaledShapeKey, Weak<dyn rp::Shape>>,
    /// Decomposition being worked out on the thread pool (`request_convex_decomposition`).
    convex_decomposition_pending: Option<mpsc::Receiver<rp::SharedShape>>,
}

impl Default for ShapeCache {
    fn default() -> Self {
        Self::new()
    }
}

impl ShapeCache {
    pub fn new() -> ShapeCache {
        ShapeCache {
            version: 0,
            unscaled_shapes: HashMap::new(),
            scaled_shapes: HashMap::new(),
            convex_decomposition_pending: None,
        }
    }

    fn sync_version(&mut self, version: u64) {
        if self.version != version {
            self.unscaled_shapes.clear();
            self.scaled_shapes.clear();
            self.convex_decomposition_pending = None;
            self.version = version;
        }
    }

    /// Scales a shape uniformly (convex polyhedron, trimesh, compound, or ball).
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
            let parts = compound
                .shapes()
                .iter()
                .map(|(iso, part)| {
                    let mut iso = *iso;
                    iso.translation.vector *= real;
                    Some((iso, Self::scaled(part, scale)?))
                })
                .collect::<Option<Vec<_>>>()?;
            return Some(rp::SharedShape::compound(parts));
        }
        shape
            .as_ball()
            .map(|ball| rp::SharedShape::ball(ball.radius * real))
    }

    /// The mesh as convex pieces. Parry's decomposition panics on some
    /// degenerate generated geometry (its convex hull's "unfinished work"):
    /// then one convex hull of all the points, and failing that a ball
    /// round them, so a bad mesh never takes the game down.
    fn convex_decomposition_or_fallback(
        vertices: &[rp::Point<rp::Real>],
        indices: &[[u32; 3]],
    ) -> rp::SharedShape {
        let decomposed = crate::engine::catch_panic_quietly(|| {
            rp::SharedShape::convex_decomposition(vertices, indices)
        });
        if let Ok(shape) = decomposed {
            return shape;
        }
        tracing::warn!(
            "Convex decomposition failed ({} vertices, {} triangles): using its convex hull",
            vertices.len(),
            indices.len()
        );
        let hull = crate::engine::catch_panic_quietly(|| rp::SharedShape::convex_hull(vertices));
        if let Ok(Some(shape)) = hull {
            return shape;
        }
        let radius = vertices
            .iter()
            .map(|p| p.coords.norm())
            .fold(0.0 as rp::Real, rp::Real::max)
            .max(1e-3);
        tracing::warn!("Convex hull failed too: using a ball of radius {radius}");
        rp::SharedShape::ball(radius)
    }

    fn get_or_create_unscaled(
        &mut self,
        vertices: &[Vertex],
        indices: &[i32],
        kind: MeshShapeKind,
    ) -> rp::SharedShape {
        if let Some(shape) = self.unscaled_shapes.get(&kind) {
            return shape.clone();
        }

        let shape = match kind {
            MeshShapeKind::ConvexHull => {
                let converted_vertices = Self::convert_vertices(1.0, vertices);
                rp::SharedShape::convex_hull(&converted_vertices)
                    .expect("Convex hull computation failed")
            }
            MeshShapeKind::ConvexDecomposition => {
                // Being worked out on the pool already: wait for it rather than work it out twice.
                if let Some(pending) = self.convex_decomposition_pending.take() {
                    if let Ok(shape) = pending.recv() {
                        self.unscaled_shapes.insert(kind, shape.clone());
                        return shape;
                    }
                }
                let converted_vertices = Self::convert_vertices(1.0, vertices);
                let converted_indices = Self::convert_indices(indices);
                Self::convex_decomposition_or_fallback(&converted_vertices, &converted_indices)
            }
            MeshShapeKind::Trimesh => {
                let converted_vertices = Self::convert_vertices(1.0, vertices);
                let converted_indices = Self::convert_indices(indices);
                rp::SharedShape::trimesh(converted_vertices, converted_indices)
            }
        };

        self.unscaled_shapes.insert(kind, shape.clone());
        shape
    }

    fn scale_shape(
        unscaled: &rp::SharedShape,
        vertices: &[Vertex],
        indices: &[i32],
        kind: MeshShapeKind,
        scale: f32,
    ) -> rp::SharedShape {
        match kind {
            MeshShapeKind::ConvexHull => {
                Self::scaled(unscaled, scale).expect("Failed to scale convex hull")
            }
            MeshShapeKind::ConvexDecomposition => {
                Self::scaled(unscaled, scale).unwrap_or_else(|| {
                    let converted_vertices = Self::convert_vertices(scale, vertices);
                    let converted_indices = Self::convert_indices(indices);
                    Self::convex_decomposition_or_fallback(&converted_vertices, &converted_indices)
                })
            }
            MeshShapeKind::Trimesh => {
                Self::scaled(unscaled, scale).expect("Failed to scale trimesh")
            }
        }
    }

    /// Retrieves a cached `rp::SharedShape` for the mesh at the given version and scale,
    /// creating and caching it if needed.
    pub fn get(
        &mut self,
        version: u64,
        vertices: &[Vertex],
        indices: &[i32],
        kind: MeshShapeKind,
        scale: f32,
    ) -> rp::SharedShape {
        self.sync_version(version);

        if scale == 1.0 {
            return self.get_or_create_unscaled(vertices, indices, kind);
        }

        let key = ScaledShapeKey::new(kind, scale);
        if let Some(shape) = self
            .scaled_shapes
            .get(&key)
            .and_then(|weak| weak.upgrade())
            .map(rp::SharedShape)
        {
            return shape;
        }

        let unscaled = self.get_or_create_unscaled(vertices, indices, kind);
        let scaled = Self::scale_shape(&unscaled, vertices, indices, kind, scale);
        self.scaled_shapes.retain(|_, weak| weak.strong_count() > 0);
        self.scaled_shapes.insert(key, Arc::downgrade(&scaled.0));
        scaled
    }

    /// Start working out the mesh's convex decomposition on the thread pool,
    /// unless it is known or under way. It can take a few hundred
    /// milliseconds for a ship hull: off the main thread it costs no frame.
    pub fn request_convex_decomposition(
        &mut self,
        version: u64,
        vertices: &[Vertex],
        indices: &[i32],
    ) {
        self.sync_version(version);
        if self
            .unscaled_shapes
            .contains_key(&MeshShapeKind::ConvexDecomposition)
            || self.convex_decomposition_pending.is_some()
        {
            return;
        }
        let converted_vertices = Self::convert_vertices(1.0, vertices);
        let converted_indices = Self::convert_indices(indices);
        let (sender, receiver) = mpsc::channel();
        rayon::spawn(move || {
            // The receiver may be gone (the cache dropped it): nothing to do.
            let _ = sender.send(Self::convex_decomposition_or_fallback(
                &converted_vertices,
                &converted_indices,
            ));
        });
        self.convex_decomposition_pending = Some(receiver);
    }

    /// Whether the mesh's convex decomposition is known, so a body made from
    /// it now costs nothing. A finished request is taken into the cache here.
    pub fn convex_decomposition_ready(&mut self, version: u64) -> bool {
        self.sync_version(version);
        if self
            .unscaled_shapes
            .contains_key(&MeshShapeKind::ConvexDecomposition)
        {
            return true;
        }
        let Some(pending) = &self.convex_decomposition_pending else {
            return false;
        };
        match pending.try_recv() {
            Ok(shape) => {
                self.convex_decomposition_pending = None;
                self.unscaled_shapes
                    .insert(MeshShapeKind::ConvexDecomposition, shape);
                true
            }
            Err(mpsc::TryRecvError::Empty) => false,
            Err(mpsc::TryRecvError::Disconnected) => {
                // The worker died: the next request starts again.
                self.convex_decomposition_pending = None;
                false
            }
        }
    }

    fn convert_vertices(scale: f32, vertices: &[Vertex]) -> Vec<na::Point3<rp::Real>> {
        vertices
            .iter()
            .map(|v| (v.p * scale).to_na_point())
            .collect()
    }

    fn convert_indices(indices: &[i32]) -> Vec<[u32; 3]> {
        let indices = &indices[..indices.len() - (indices.len() % 3)];
        let mut out: Vec<[u32; 3]> = Vec::with_capacity(indices.len() / 3);

        for i in 0..indices.len() / 3 {
            out.push([
                indices[i * 3] as u32,
                indices[i * 3 + 1] as u32,
                indices[i * 3 + 2] as u32,
            ]);
        }
        out
    }

    #[cfg(test)]
    pub(crate) fn scaled_count(&self) -> usize {
        self.scaled_shapes.len()
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::time::{Duration, Instant};

    use super::*;
    use crate::physics::RigidBody;
    use crate::render::Mesh;

    fn unit_cube_mesh() -> Mesh {
        let mut mesh = Mesh::new();
        let corners = [
            [-1.0, -1.0, -1.0],
            [1.0, -1.0, -1.0],
            [1.0, 1.0, -1.0],
            [-1.0, 1.0, -1.0],
            [-1.0, -1.0, 1.0],
            [1.0, -1.0, 1.0],
            [1.0, 1.0, 1.0],
            [-1.0, 1.0, 1.0],
        ];
        for [x, y, z] in corners {
            mesh.add_vertex(x, y, z, 0.0, 1.0, 0.0, 0.0, 0.0);
        }
        let tris = [
            (0, 1, 2),
            (0, 2, 3),
            (4, 6, 5),
            (4, 7, 6),
            (0, 4, 5),
            (0, 5, 1),
            (2, 6, 7),
            (2, 7, 3),
            (0, 3, 7),
            (0, 7, 4),
            (1, 5, 6),
            (1, 6, 2),
        ];
        for (a, b, c) in tris {
            mesh.add_tri(a, b, c);
        }
        mesh
    }

    fn degenerate_mesh() -> Mesh {
        let mut mesh = Mesh::new();
        // Coplanar/collinear degenerate points that force convex decomposition fallback.
        mesh.add_vertex(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_vertex(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_vertex(2.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0);
        mesh.add_tri(0, 1, 2);
        mesh
    }

    #[test]
    fn shares_shapes_by_kind_and_scale() {
        let mesh = unit_cube_mesh();

        let hull_1a = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 1.0);
        let hull_1b = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 1.0);
        assert!(Arc::ptr_eq(&hull_1a.0, &hull_1b.0));

        let hull_2a = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 2.0);
        let hull_2b = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 2.0);
        assert!(Arc::ptr_eq(&hull_2a.0, &hull_2b.0));
        assert!(!Arc::ptr_eq(&hull_1a.0, &hull_2a.0));

        let trimesh_1 = mesh.get_collision_shape(MeshShapeKind::Trimesh, 1.0);
        assert!(!Arc::ptr_eq(&hull_1a.0, &trimesh_1.0));
    }

    #[test]
    fn frees_shapes_when_mesh_and_rigid_body_drop() {
        let mut mesh = unit_cube_mesh();
        let rb = RigidBody::new_convex_hull_from_mesh(&mut mesh);
        let weak_unscaled = Arc::downgrade(&rb.get_collider_ref().shared_shape().0);
        assert!(weak_unscaled.strong_count() >= 2); // RigidBody + MeshShared cache

        drop(rb);
        assert_eq!(weak_unscaled.strong_count(), 1); // Only MeshShared cache remains

        drop(mesh);
        assert_eq!(weak_unscaled.strong_count(), 0);
    }

    #[test]
    fn frees_scaled_shapes_when_last_holder_drops_and_prunes_dead_entries() {
        let mut mesh = unit_cube_mesh();

        let mut rb_a = RigidBody::new_convex_hull_from_mesh(&mut mesh);
        rb_a.set_scale(2.5);
        let mut rb_b = RigidBody::new_convex_hull_from_mesh(&mut mesh);
        rb_b.set_scale(2.5);

        let weak_scaled = Arc::downgrade(&rb_a.get_collider_ref().shared_shape().0);
        assert!(Arc::ptr_eq(
            &rb_a.get_collider_ref().shared_shape().0,
            &rb_b.get_collider_ref().shared_shape().0
        ));
        // Only the two RigidBodies hold strong refs; cache holds a Weak.
        assert_eq!(weak_scaled.strong_count(), 2);

        drop(rb_a);
        assert_eq!(weak_scaled.strong_count(), 1);

        drop(rb_b);
        // Scaled shape freed even though `mesh` is still alive.
        assert_eq!(weak_scaled.strong_count(), 0);

        // Inserting another scaled shape prunes the dead entry.
        let _scaled_other = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 3.0);
        let scaled_count = mesh.scaled_collision_shape_count();
        assert_eq!(scaled_count, 1);
    }

    #[test]
    fn replaces_shapes_on_mesh_mutation() {
        let mut mesh = unit_cube_mesh();

        let unscaled_v1 = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 1.0);
        let scaled_v1 = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 2.0);
        let weak_unscaled_v1 = Arc::downgrade(&unscaled_v1.0);
        let weak_scaled_v1 = Arc::downgrade(&scaled_v1.0);
        drop(unscaled_v1);
        drop(scaled_v1);

        // Unscaled v1 is still kept strongly in cache; scaled v1 is already freed.
        assert_eq!(weak_unscaled_v1.strong_count(), 1);
        assert_eq!(weak_scaled_v1.strong_count(), 0);

        // Mutate the mesh so its version increments.
        mesh.inc_version();

        let unscaled_v2 = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 1.0);
        assert_eq!(weak_unscaled_v1.strong_count(), 0);
        let scaled_v2 = mesh.get_collision_shape(MeshShapeKind::ConvexHull, 2.0);
        assert!(!Arc::ptr_eq(&unscaled_v2.0, &scaled_v2.0));
    }

    #[test]
    fn deferred_convex_decomposition_completes_and_updates_rigid_body() {
        let mut mesh = unit_cube_mesh();
        let mut rb = RigidBody::new_convex_decomposition_deferred(&mut mesh);
        rb.set_scale(1.5);

        let deadline = Instant::now() + Duration::from_secs(5);
        while !rb.update_deferred_shape() {
            assert!(
                Instant::now() < deadline,
                "deferred convex decomposition timed out"
            );
            std::thread::sleep(Duration::from_millis(5));
        }

        // Subsequent calls are no-ops returning true, and the scaled shape matches the cache.
        assert!(rb.update_deferred_shape());
        let cached = mesh.get_collision_shape(MeshShapeKind::ConvexDecomposition, 1.5);
        assert!(Arc::ptr_eq(
            &rb.get_collider_ref().shared_shape().0,
            &cached.0
        ));
    }

    #[test]
    fn deferred_convex_decomposition_falls_back_on_degenerate_mesh() {
        let mut mesh = degenerate_mesh();
        RigidBody::request_convex_decomposition(&mut mesh);

        let deadline = Instant::now() + Duration::from_secs(5);
        while !mesh.convex_decomposition_ready() {
            assert!(
                Instant::now() < deadline,
                "degenerate convex decomposition timed out"
            );
            std::thread::sleep(Duration::from_millis(5));
        }

        // Should succeed without panicking and produce a usable scaled fallback shape.
        let unscaled = mesh.get_collision_shape(MeshShapeKind::ConvexDecomposition, 1.0);
        let scaled = mesh.get_collision_shape(MeshShapeKind::ConvexDecomposition, 2.0);
        assert!(unscaled.compute_local_bounding_sphere().radius() > 0.0);
        assert!(scaled.compute_local_bounding_sphere().radius() > 0.0);
    }
}
