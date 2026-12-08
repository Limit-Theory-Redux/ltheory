use std::collections::HashMap;

use rapier3d_f64::prelude as rp;
use rapier3d_f64::prelude::nalgebra as na;
use tracing::warn;

use crate::engine::catch_expected;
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
    trimesh_unscaled_cache: HashMap<MeshCacheKey, rp::SharedShape>,

    convex_hull_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
    convex_decomposition_unscaled_cache: HashMap<MeshCacheKey, rp::SharedShape>,
    convex_decomposition_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
    trimesh_cache: HashMap<ShapeCacheKey, rp::SharedShape>,
}

impl ShapeCache {
    pub fn new() -> ShapeCache {
        ShapeCache {
            convex_hull_unscaled_cache: HashMap::new(),
            trimesh_unscaled_cache: HashMap::new(),
            convex_hull_cache: HashMap::new(),
            convex_decomposition_unscaled_cache: HashMap::new(),
            convex_decomposition_cache: HashMap::new(),
            trimesh_cache: HashMap::new(),
        }
    }

    // This function retrieves a new rp::SharedShape, either cloned from the existing cache, or
    // created from the underlying mesh data.
    /// The convex decomposition of a mesh. The decomposition panics on some degenerate pieces (a
    /// flat or collapsed part of a generated hull); then the mesh's convex hull stands in, or a
    /// ball round its vertices if even that fails, so a bad mesh costs collision detail, not the
    /// game. Those panics are caught quietly (`catch_expected`): the engine's panic hook, which
    /// reports to Lua as fatal, stays quiet for this thread only.
    fn convex_decomposition_or_hull(
        vertices: &[rp::Point<rp::Real>],
        indices: &[[u32; 3]],
    ) -> rp::SharedShape {
        if let Ok(shape) =
            catch_expected(|| rp::SharedShape::convex_decomposition(vertices, indices))
        {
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
                if let Some(shape) = self
                    .convex_decomposition_cache
                    .get(&ShapeCacheKey::new(mesh_key, scale))
                {
                    return shape.clone();
                }
                // The decomposition is made once, unscaled, and each scale scales its pieces
                // (a decomposition takes hundreds of milliseconds; scaling one, microseconds).
                let unscaled = self
                    .convex_decomposition_unscaled_cache
                    .entry(mesh_key)
                    .or_insert_with(|| {
                        let vertices = Self::convert_vertices(1.0, mesh);
                        let indices = Self::convert_indices(mesh);
                        Self::convex_decomposition_or_hull(&vertices, &indices)
                    })
                    .clone();
                let shape = if scale == 1.0 {
                    unscaled
                } else {
                    Self::scaled(&unscaled, scale as rp::Real).unwrap_or_else(|| {
                        let vertices = Self::convert_vertices(scale, mesh);
                        let indices = Self::convert_indices(mesh);
                        Self::convex_decomposition_or_hull(&vertices, &indices)
                    })
                };
                self.convex_decomposition_cache
                    .insert(ShapeCacheKey::new(mesh_key, scale), shape.clone());
                shape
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

    /// A decomposition's shape (a compound of convex pieces, or the hull or ball standing in for
    /// one) scaled uniformly by `scale`; None for a shape of another kind.
    fn scaled(shape: &rp::SharedShape, scale: rp::Real) -> Option<rp::SharedShape> {
        let factor = rp::Vector::new(scale, scale, scale);
        if let Some(compound) = shape.as_compound() {
            let parts = compound
                .shapes()
                .iter()
                .map(|(iso, part)| {
                    let mut iso = *iso;
                    iso.translation.vector *= scale;
                    Some((iso, Self::scaled(part, scale)?))
                })
                .collect::<Option<Vec<_>>>()?;
            return Some(rp::SharedShape::compound(parts));
        }
        if let Some(hull) = shape.as_convex_polyhedron() {
            return Some(rp::SharedShape::new(hull.clone().scaled(&factor)?));
        }
        shape
            .as_ball()
            .map(|ball| rp::SharedShape::ball(ball.radius * scale))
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
        self.convex_decomposition_unscaled_cache
            .remove(&mesh_cache_key);
        self.trimesh_unscaled_cache.remove(&mesh_cache_key);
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

#[cfg(test)]
mod tests {
    use super::*;

    /// A decomposition at a scale is the unscaled one scaled: it covers the scaled mesh.
    #[test]
    fn a_decomposition_at_a_scale_covers_the_scaled_mesh() {
        let mesh = Mesh::new_box_sphere(6);
        let shape_type = CollisionShapeType::ConvexDecomposition { mesh: mesh.clone() };
        let mut cache = ShapeCache::new();
        let unscaled = cache.get(1.0, &shape_type).compute_local_aabb();
        let scaled = cache.get(3.0, &shape_type).compute_local_aabb();
        for axis in 0..3 {
            assert!((scaled.mins[axis] - 3.0 * unscaled.mins[axis]).abs() < 1e-6);
            assert!((scaled.maxs[axis] - 3.0 * unscaled.maxs[axis]).abs() < 1e-6);
        }
        // The scaled one is made from the unscaled one, not decomposed again: asking for it again
        // gives the same shape.
        let again = cache.get(3.0, &shape_type);
        assert!(std::sync::Arc::ptr_eq(
            &again.0,
            &cache.get(3.0, &shape_type).0
        ));
    }
}
