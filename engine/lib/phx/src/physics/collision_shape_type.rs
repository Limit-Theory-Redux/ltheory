use rapier3d_f64::prelude as rp;

use crate::math::Vec3;
use crate::physics::MeshShapeKind;
use crate::render::Mesh;

pub enum CollisionShapeType {
    Box { half_extents: Vec3 },
    Sphere { radius: f32 },
    ConvexHull { mesh: Mesh },
    ConvexDecomposition { mesh: Mesh },
    Trimesh { mesh: Mesh },
}

impl CollisionShapeType {
    pub fn get_shape(&self, scale: f32) -> rp::SharedShape {
        match self {
            CollisionShapeType::Box { half_extents } => rp::SharedShape::cuboid(
                (half_extents.x * scale) as rp::Real,
                (half_extents.y * scale) as rp::Real,
                (half_extents.z * scale) as rp::Real,
            ),
            CollisionShapeType::Sphere { radius } => {
                rp::SharedShape::ball((radius * scale) as rp::Real)
            }
            CollisionShapeType::ConvexHull { mesh } => {
                mesh.get_collision_shape(MeshShapeKind::ConvexHull, scale)
            }
            CollisionShapeType::ConvexDecomposition { mesh } => {
                mesh.get_collision_shape(MeshShapeKind::ConvexDecomposition, scale)
            }
            CollisionShapeType::Trimesh { mesh } => {
                mesh.get_collision_shape(MeshShapeKind::Trimesh, scale)
            }
        }
    }
}
