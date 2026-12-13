//! NPC flight: steering, pathing round obstacles and straight-line glides, moved in one call a ship.
//!
//! The caller lists what ships path round once a step (`clearObstacles`, `addObstacle`: planets,
//! moons, the star and stations, each with a clearance radius and its surface), then moves each
//! ship with `steer` (sublight: accelerate toward the goal, brake to stop at it) or `glide` (a set
//! distance along the way, as at warp or in a convoy). Both set the body's position and turn it
//! toward the way it goes; the velocity is read back with `getVelX/Y/Z`.
//!
//! Pathing round (`waypoint`): when the straight line to the goal passes within an obstacle's
//! clearance, fly instead at a point beside the first such obstacle, on the side the line already
//! passes, far enough out that the course there clears it. Re-planned every step, so the ship
//! curves round and makes for the goal once the line is clear. The side chosen is kept (as the
//! axis of the turn) per ship while the same obstacle is in the way, so a ship does not dither
//! over the top of one; `forget` drops a ship's. A goal right against an obstacle (a docking point
//! above a station, a gate in a planet's orbit) only has the surface in the way.

use std::collections::HashMap;

use glam::{DVec3, Vec3};

use crate::math::{Position, Quat};
use crate::physics::RigidBody;

#[derive(Clone, Copy)]
struct Obstacle {
    key: u64,
    center: DVec3,
    /// Clearance radius
    r: f64,
    /// The body's own radius
    surface: f64,
}

#[derive(Default)]
pub struct NpcFlight {
    obstacles: Vec<Obstacle>,
    /// Per ship: the obstacle it is going round and the axis of the turn
    sides: HashMap<u64, (u64, DVec3)>,
    way: DVec3,
    vel: DVec3,
}

impl NpcFlight {
    /// The point to fly at to get from `from` to `goal` round the first obstacle in the way, or
    /// None when the way is clear.
    fn way_round(&mut self, ship: u64, from: DVec3, goal: DVec3) -> Option<DVec3> {
        let t = goal - from;
        let len = t.length();
        if len < 1e-6 || self.obstacles.is_empty() {
            return None;
        }
        let u = t / len;

        let mut best: Option<(Obstacle, f64, f64)> = None;
        for o in &self.obstacles {
            let c = o.center - from;
            let mut hard = o.r;
            // A goal right by it: only the surface is in the way
            if (goal - o.center).length_squared() < hard * hard {
                hard = o.surface * 1.05;
            }
            // Setting off from inside the clearance: only a path into it counts
            if c.length_squared() < hard * hard {
                hard = o.surface * 1.02;
            }
            let along = c.dot(u);
            if along > 0.0 && along < len + o.surface {
                let p = c - u * along;
                let nearer = best.is_none_or(|(_, b, _)| along < b);
                if p.length_squared() < hard * hard && nearer {
                    best = Some((*o, along, hard));
                }
            }
        }
        let Some((best, best_along, best_hard)) = best else {
            self.sides.remove(&ship);
            return None;
        };

        let w = best_hard * 1.15;
        let to_obstacle = best.center - from;
        let d = to_obstacle.length();
        if d < 1e-9 {
            return None;
        }
        let e = to_obstacle / d; // ship -> obstacle
        let kept = self
            .sides
            .get(&ship)
            .filter(|(key, _)| *key == best.key)
            .map(|(_, axis)| *axis);
        let axis = match kept {
            Some(axis) => axis,
            None => {
                // The side the line already passes on
                let mut p = u * best_along - to_obstacle;
                let mut pl = p.length();
                if pl < best.surface * 1e-3 {
                    // Straight through the middle: over the top
                    let q = if u.y.abs() > 0.9 { DVec3::X } else { DVec3::Y };
                    p = q - u * q.dot(u);
                    pl = p.length();
                }
                let side = p / pl;
                // axis = (obstacle -> ship) x side
                let a = (-e).cross(side);
                let al = a.length();
                if al.is_nan() || al < 1e-9 {
                    return None;
                }
                let axis = a / al;
                self.sides.insert(ship, (best.key, axis));
                axis
            }
        };
        // The way round from here: axis x (obstacle -> ship)
        let f = axis.cross(-e);
        let fl = f.length();
        if fl < 1e-9 {
            return None;
        }
        let f = f / fl;
        let offset = if d > w {
            // The tangent point: back toward the ship, turned toward the side
            let cos_a = w / d;
            let sin_a = (1.0 - cos_a * cos_a).max(0.0).sqrt();
            (-e * cos_a + f * sin_a) * w
        } else {
            // On (or in) the clearance: a short step on round, not a chord through the middle
            let step: f64 = 0.35;
            (-e * step.cos() + f * step.sin()) * w
        };
        Some(best.center + offset)
    }

    /// Sets the body at `pos` and turns it toward `dir` (a unit vector) at `turn_rate`.
    fn place(body: &mut RigidBody, pos: DVec3, dir: DVec3, turn_rate: f64, dt: f64) {
        body.set_position(&Position::from_dvec(pos));
        let look = dir.as_vec3();
        let up = if look.y.abs() > 0.99 {
            Vec3::X
        } else {
            Vec3::Y
        };
        let target = Quat::from_look_up(&look, &up);
        let f = 1.0 - (-turn_rate * dt).exp();
        let mut rot = body.get_rotation().slerp(&target, f as f32);
        body.set_rotation(&mut rot);
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl NpcFlight {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets the obstacles listed last step.
    pub fn clear_obstacles(&mut self) {
        self.obstacles.clear();
    }

    /// Adds something to path round: its key (an entity id), where it is, its clearance radius
    /// and its own radius.
    pub fn add_obstacle(&mut self, key: u64, x: f64, y: f64, z: f64, r: f64, surface: f64) {
        if r > 0.0 && surface > 0.0 && r.is_finite() {
            self.obstacles.push(Obstacle {
                key,
                center: DVec3::new(x, y, z),
                r,
                surface,
            });
        }
    }

    pub fn get_obstacle_count(&self) -> u32 {
        self.obstacles.len() as u32
    }

    /// Drops what is kept for a ship (the side it goes round).
    pub fn forget(&mut self, ship: u64) {
        self.sides.remove(&ship);
    }

    /// Whether the way from `from` to `goal` is blocked; true sets the point to fly at instead
    /// (`getWaypoint`).
    #[allow(clippy::too_many_arguments)]
    pub fn waypoint(
        &mut self,
        ship: u64,
        fx: f64,
        fy: f64,
        fz: f64,
        gx: f64,
        gy: f64,
        gz: f64,
    ) -> bool {
        match self.way_round(ship, DVec3::new(fx, fy, fz), DVec3::new(gx, gy, gz)) {
            Some(way) => {
                self.way = way;
                true
            }
            None => false,
        }
    }

    #[bind(out_param = true)]
    pub fn get_waypoint(&self) -> Position {
        Position::from_dvec(self.way)
    }

    /// One sublight step: accelerates the velocity `vx, vy, vz` (at most `accel·dt`) toward
    /// `top` along the way to the goal, slowing so as to stop `range` short of it (no goal, or
    /// there already: toward a stop), moves the body by it and turns it the way it flies.
    #[allow(clippy::too_many_arguments)]
    pub fn steer(
        &mut self,
        ship: u64,
        body: &mut RigidBody,
        has_goal: bool,
        gx: f64,
        gy: f64,
        gz: f64,
        range: f64,
        top: f64,
        accel: f64,
        turn_rate: f64,
        vx: f64,
        vy: f64,
        vz: f64,
        dt: f64,
    ) {
        let pos = body.get_position().v;
        let mut wanted = DVec3::ZERO;
        if has_goal {
            let goal = DVec3::new(gx, gy, gz);
            let mut d = goal - pos;
            let dist = d.length();
            if dist > range && dist > 1e-9 {
                // Slow down so as to stop at the goal: v² = 2·a·d (the goal, not the way round,
                // so it does not brake at the turn)
                let speed = top.min((2.0 * accel * (dist - range)).sqrt());
                let mut len = dist;
                if let Some(way) = self.way_round(ship, pos, goal) {
                    let wd = (way - pos).length();
                    if wd > 1e-9 {
                        d = way - pos;
                        len = wd;
                    }
                }
                wanted = d / len * speed;
            }
        }
        // Change velocity toward the wanted one, at most accel·dt
        let v = DVec3::new(vx, vy, vz);
        let mut change = wanted - v;
        let max_change = accel * dt;
        let cl = change.length();
        if cl > max_change && cl > 0.0 {
            change *= max_change / cl;
        }
        let v = v + change;
        self.vel = v;
        let new_pos = pos + v * dt;
        let speed = v.length();
        if speed > 0.01 {
            Self::place(body, new_pos, v / speed, turn_rate, dt);
        } else {
            body.set_position(&Position::from_dvec(new_pos));
        }
    }

    /// One step of `step` toward the goal (round what is in the way, never past the turn) at
    /// `speed`, turning the body the way it goes: a ship at warp, or in a convoy.
    #[allow(clippy::too_many_arguments)]
    pub fn glide(
        &mut self,
        ship: u64,
        body: &mut RigidBody,
        gx: f64,
        gy: f64,
        gz: f64,
        speed: f64,
        step: f64,
        turn_rate: f64,
        dt: f64,
    ) {
        let pos = body.get_position().v;
        let goal = DVec3::new(gx, gy, gz);
        let mut d = goal - pos;
        let mut dist = d.length();
        let mut step = step;
        if let Some(way) = self.way_round(ship, pos, goal) {
            let wd = (way - pos).length();
            if wd > 1e-9 {
                d = way - pos;
                dist = wd;
                step = step.min(wd);
            }
        }
        if dist < 1e-9 {
            self.vel = DVec3::ZERO;
            return;
        }
        let u = d / dist;
        self.vel = u * speed;
        Self::place(body, pos + u * step, u, turn_rate, dt);
    }

    pub fn get_vel_x(&self) -> f64 {
        self.vel.x
    }

    pub fn get_vel_y(&self) -> f64 {
        self.vel.y
    }

    pub fn get_vel_z(&self) -> f64 {
        self.vel.z
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flight_with_planet() -> NpcFlight {
        let mut flight = NpcFlight::new();
        flight.add_obstacle(7, 100.0, 0.0, 0.0, 20.0, 10.0);
        flight
    }

    #[test]
    fn a_clear_way_has_no_waypoint() {
        let mut flight = flight_with_planet();
        assert!(!flight.waypoint(1, 0.0, 100.0, 0.0, 200.0, 100.0, 0.0));
    }

    #[test]
    fn a_blocked_way_goes_round_the_side_it_passes_and_keeps_it() {
        let mut flight = flight_with_planet();
        // Passing a little above the centre: round over the top
        assert!(flight.waypoint(1, 0.0, 1.0, 0.0, 200.0, 1.0, 0.0));
        let way = flight.get_waypoint().v;
        assert!(way.y > 20.0, "{way:?}");
        assert!((way - DVec3::new(100.0, 0.0, 0.0)).length() > 20.0);
        // Now passing a little below, the same side is kept
        assert!(flight.waypoint(1, 0.0, -1.0, 0.0, 200.0, -1.0, 0.0));
        assert!(flight.get_waypoint().v.y > 0.0);
        // Another ship picks its own
        assert!(flight.waypoint(2, 0.0, -1.0, 0.0, 200.0, -1.0, 0.0));
        assert!(flight.get_waypoint().v.y < 0.0);
    }

    #[test]
    fn a_goal_by_the_obstacle_only_has_the_surface_in_the_way() {
        let mut flight = flight_with_planet();
        // Goal inside the clearance, line passing outside the surface
        assert!(!flight.waypoint(1, 0.0, 12.0, 0.0, 100.0, 12.0, 0.0));
    }
}
