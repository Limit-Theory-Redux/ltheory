//! Points fixed on a hull (its lamps, its engine nozzles), put into the world
//! together.
//!
//! The points are listed once for a hull (`clear`, `add` for each, in the
//! hull's own space: x along its right, y its up, z its forward, before its
//! scale). Each frame `place(pos, rot, scale)` puts every one of them into
//! the world, as `RigidBodyComponent:toWorldScaled` does one; read them back
//! with `get_x`, `get_y`, `get_z` (0-based, in the order added).

use glam::DVec3;

use crate::math::{Position, Quat};

#[derive(Default)]
pub struct ShipPoints {
    local: Vec<DVec3>,
    world: Vec<DVec3>,
}

#[luajit_ffi_gen::luajit_ffi]
impl ShipPoints {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets every point.
    pub fn clear(&mut self) {
        self.local.clear();
        self.world.clear();
    }

    /// The next point, in the hull's own space.
    pub fn add(&mut self, x: f64, y: f64, z: f64) {
        self.local.push(DVec3::new(x, y, z));
    }

    /// Points added.
    pub fn get_count(&self) -> u32 {
        self.local.len() as u32
    }

    /// Puts every point into the world, for the hull at `pos` turned by
    /// `rot` and scaled by `scale`. Returns how many.
    pub fn place(&mut self, pos: &Position, rot: &Quat, scale: f64) -> u32 {
        let right = rot.get_right().as_dvec3() * scale;
        let up = rot.get_up().as_dvec3() * scale;
        let forward = rot.get_forward().as_dvec3() * scale;
        self.world.clear();
        self.world.extend(
            self.local
                .iter()
                .map(|p| pos.v + right * p.x + up * p.y + forward * p.z),
        );
        self.world.len() as u32
    }

    /// Where the `i`th point went, the last `place`.
    pub fn get_x(&self, i: u32) -> f64 {
        self.world.get(i as usize).map_or(0.0, |p| p.x)
    }

    pub fn get_y(&self, i: u32) -> f64 {
        self.world.get(i as usize).map_or(0.0, |p| p.y)
    }

    pub fn get_z(&self, i: u32) -> f64 {
        self.world.get(i as usize).map_or(0.0, |p| p.z)
    }
}

#[cfg(test)]
mod tests {
    use glam::Quat as GlamQuat;

    use super::*;

    #[test]
    fn placed_like_to_world_scaled() {
        let mut points = ShipPoints::new();
        points.add(1.0, 0.0, 0.0);
        points.add(0.0, 0.0, 2.0);
        let rot = Quat(GlamQuat::IDENTITY);
        let pos = Position::new(10.0, 20.0, 30.0);
        assert_eq!(points.place(&pos, &rot, 2.0), 2);
        let right = rot.get_right().as_dvec3();
        let forward = rot.get_forward().as_dvec3();
        let a = pos.v + right * 2.0;
        let b = pos.v + forward * 4.0;
        assert!((points.get_x(0) - a.x).abs() < 1e-9 && (points.get_z(0) - a.z).abs() < 1e-9);
        assert!((points.get_x(1) - b.x).abs() < 1e-9 && (points.get_z(1) - b.z).abs() < 1e-9);
        assert_eq!(points.get_x(5), 0.0);
    }
}
