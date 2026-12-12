use std::collections::HashMap;
use std::sync::mpsc;

use rapier3d_f64::prelude as rp;
use rapier3d_f64::prelude::nalgebra as na;

use crate::physics::*;
use crate::render::*;

#[derive(PartialEq, Eq, Hash, Debug)]
struct ShapeCacheKey {
    mesh: MeshCacheKey,
    scale: u32,
}

impl ShapeCacheKey {
    fn new(mesh: MeshCacheKey, scale: f32) -> ShapeCacheKey {
        ShapeCacheKey {
            mesh,
            scale: scale.to_bits(),
        }
    }
}

pub struct ShapeCache {
    convex_hull_unscaled_cache: HashMap<MeshCacheKey, rp::SharedShape>,
    convex_decomposition_unscaled_cache: HashMap<MeshCacheKey, rp::SharedShape>,
    trimesh_unscaled_cache: HashMap<MeshCacheKey, rp::SharedShape>,

    convex_hull_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
    convex_decomposition_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
    /// Decompositions being worked out on the thread pool (`request_convex_decomposition`).
    convex_decomposition_pending: HashMap<MeshCacheKey, mpsc::Receiver<rp::SharedShape>>,
    trimesh_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
}

impl ShapeCache {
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

    pub fn new() -> ShapeCache {
        ShapeCache {
            convex_hull_unscaled_cache: HashMap::new(),
            convex_decomposition_unscaled_cache: HashMap::new(),
            trimesh_unscaled_cache: HashMap::new(),
            convex_hull_cache: HashMap::new(),
            convex_decomposition_cache: HashMap::new(),
            convex_decomposition_pending: HashMap::new(),
            trimesh_cache: HashMap::new(),
        }
    }

    // This function retrieves a new rp::SharedShape, either cloned from the existing cache, or
    // created from the underlying mesh data.
    pub fn get(&mut self, scale: f32, shape_type: &CollisionShapeType) -> rp::SharedShape {
        match shape_type {
            CollisionShapeType::Box { half_extents } => rp::SharedShape::cuboid(
                (half_extents.x * scale) as rp::Real,
                (half_extents.y * scale) as rp::Real,
                (half_extents.z * scale) as rp::Real,
            ),
            CollisionShapeType::Sphere { radius } => {
                rp::SharedShape::ball((radius * scale) as rp::Real)
            }
            CollisionShapeType::ConvexHull { mesh } => {
                let mesh_key = mesh.get_cache_key();
                self.convex_hull_cache
                    .entry(ShapeCacheKey::new(mesh_key, scale))
                    .or_insert_with(|| {
                        // Get the unscaled shape (and generate it if needed).
                        let unscaled_shape = self
                            .convex_hull_unscaled_cache
                            .entry(mesh_key)
                            .or_insert_with(|| {
                                let vertices = Self::convert_vertices(1.0, mesh);
                                rp::SharedShape::convex_hull(&vertices)
                                    .expect("Convex hull computation failed")
                            });

                        // Scale the unscaled shape.
                        if scale != 1.0 {
                            let scale_factor = rp::Vector::new(
                                scale as rp::Real,
                                scale as rp::Real,
                                scale as rp::Real,
                            );
                            rp::SharedShape::new(
                                unscaled_shape
                                    .as_convex_polyhedron()
                                    .unwrap()
                                    .clone()
                                    .scaled(&scale_factor)
                                    .unwrap(),
                            )
                        } else {
                            unscaled_shape.clone()
                        }
                    })
                    .clone()
            }
            CollisionShapeType::ConvexDecomposition { mesh } => {
                let mesh_key = mesh.get_cache_key();
                self.convex_decomposition_cache
                    .entry(ShapeCacheKey::new(mesh_key, scale))
                    .or_insert_with(|| {
                        // Being worked out on the pool already: wait for it
                        // rather than work it out twice
                        if let Some(pending) = self.convex_decomposition_pending.remove(&mesh_key) {
                            if let Ok(shape) = pending.recv() {
                                self.convex_decomposition_unscaled_cache
                                    .insert(mesh_key, shape);
                            }
                        }
                        let unscaled_shape = self
                            .convex_decomposition_unscaled_cache
                            .entry(mesh_key)
                            .or_insert_with(|| {
                                let vertices = Self::convert_vertices(1.0, mesh);
                                let indices = Self::convert_indices(mesh);
                                Self::convex_decomposition_or_fallback(&vertices, &indices)
                            });

                        if scale != 1.0 {
                            Self::scaled(unscaled_shape, scale).unwrap_or_else(|| {
                                let vertices = Self::convert_vertices(scale, mesh);
                                let indices = Self::convert_indices(mesh);
                                Self::convex_decomposition_or_fallback(&vertices, &indices)
                            })
                        } else {
                            unscaled_shape.clone()
                        }
                    })
                    .clone()
            }
            CollisionShapeType::Trimesh { mesh } => {
                let mesh_key = mesh.get_cache_key();
                self.trimesh_cache
                    .entry(ShapeCacheKey::new(mesh_key, scale))
                    .or_insert_with(|| {
                        // Get the unscaled shape (and generate it if needed).
                        let unscaled_shape = self
                            .trimesh_unscaled_cache
                            .entry(mesh_key)
                            .or_insert_with(|| {
                                let vertices = Self::convert_vertices(1.0, mesh);
                                let indices = Self::convert_indices(mesh);
                                rp::SharedShape::trimesh(vertices, indices)
                            });

                        // Scale the unscaled shape.
                        if scale != 1.0 {
                            let scale_factor = rp::Vector::new(
                                scale as rp::Real,
                                scale as rp::Real,
                                scale as rp::Real,
                            );
                            rp::SharedShape::new(
                                unscaled_shape
                                    .as_trimesh()
                                    .unwrap()
                                    .clone()
                                    .scaled(&scale_factor),
                            )
                        } else {
                            unscaled_shape.clone()
                        }
                    })
                    .clone()
            }
        }
    }

    pub fn evict(&mut self, scale: f32, mesh: &Mesh) {
        let key = ShapeCacheKey::new(mesh.get_cache_key(), scale);
        self.convex_hull_cache.remove(&key);
        self.convex_decomposition_cache.remove(&key);
        self.trimesh_cache.remove(&key);
    }

    pub fn evict_all(&mut self, mesh: &Mesh) {
        let mesh_cache_key = mesh.get_cache_key();
        self.convex_hull_unscaled_cache.remove(&mesh_cache_key);
        self.trimesh_unscaled_cache.remove(&mesh_cache_key);
    }

    /// Start working out the mesh's convex decomposition on the thread pool,
    /// unless it is known or under way. It can take a few hundred
    /// milliseconds for a ship hull: off the main thread it costs no frame.
    pub fn request_convex_decomposition(&mut self, mesh: &Mesh) {
        let mesh_key = mesh.get_cache_key();
        if self
            .convex_decomposition_unscaled_cache
            .contains_key(&mesh_key)
            || self.convex_decomposition_pending.contains_key(&mesh_key)
        {
            return;
        }
        let vertices = Self::convert_vertices(1.0, mesh);
        let indices = Self::convert_indices(mesh);
        let (sender, receiver) = mpsc::channel();
        rayon::spawn(move || {
            // The receiver may be gone (the cache dropped it): nothing to do
            let _ = sender.send(Self::convex_decomposition_or_fallback(&vertices, &indices));
        });
        self.convex_decomposition_pending.insert(mesh_key, receiver);
    }

    /// Whether the mesh's convex decomposition is known, so a body made from
    /// it now costs nothing. A finished request is taken into the cache here.
    pub fn convex_decomposition_ready(&mut self, mesh: &Mesh) -> bool {
        let mesh_key = mesh.get_cache_key();
        if self
            .convex_decomposition_unscaled_cache
            .contains_key(&mesh_key)
        {
            return true;
        }
        let Some(pending) = self.convex_decomposition_pending.get(&mesh_key) else {
            return false;
        };
        match pending.try_recv() {
            Ok(shape) => {
                self.convex_decomposition_pending.remove(&mesh_key);
                self.convex_decomposition_unscaled_cache
                    .insert(mesh_key, shape);
                true
            }
            Err(mpsc::TryRecvError::Empty) => false,
            Err(mpsc::TryRecvError::Disconnected) => {
                // The worker died: the next request starts again
                self.convex_decomposition_pending.remove(&mesh_key);
                false
            }
        }
    }

    fn convert_vertices(scale: f32, mesh: &Mesh) -> Vec<na::Point3<rp::Real>> {
        mesh.get_vertex_data()
            .iter()
            .map(|v| (v.p * scale).to_na_point())
            .collect()
    }

    fn convert_indices(mesh: &Mesh) -> Vec<[u32; 3]> {
        let mesh_indices = mesh.get_index_data();
        let mesh_indices = &mesh_indices[..mesh_indices.len() - (mesh_indices.len() % 3)];
        let mut indices: Vec<[u32; 3]> = Vec::with_capacity(mesh_indices.len() / 3);

        for i in 0..mesh_indices.len() / 3 {
            indices.push([
                mesh_indices[i * 3] as u32,
                mesh_indices[i * 3 + 1] as u32,
                mesh_indices[i * 3 + 2] as u32,
            ])
        }
        indices
    }
}
