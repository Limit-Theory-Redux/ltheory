//! How far ahead a course that stops at its goal is judged against what lies behind the goal.

use glam::DVec3;

use super::{Scene, Sphere};
use crate::agent::Goal;
use crate::obstacle::ObstacleKey;

/// The least cosine between a course and the line to the goal for the course to end at the goal.
const ON_COURSE_COS: f64 = 0.999;

/// Marks the bodies that lie behind `goal` as seen from `position`. Agents are never marked: they
/// move and give way, so they keep the whole horizon.
pub(super) fn mark_behind_goal(spheres: &mut [Sphere], position: DVec3, goal: &Goal) {
    let to = goal.target - position;
    for sphere in spheres {
        sphere.behind_goal = !matches!(sphere.key, ObstacleKey::Agent(_))
            && (-sphere.offset).dot(to) > to.length_squared();
    }
}

impl Scene<'_> {
    /// The time within which flying `velocity` into `sphere` is a threat, in seconds. For a body
    /// behind the goal it ends when a course straight at the goal gets there: the agent stops
    /// before it would reach the body.
    pub(super) fn horizon_s(&self, sphere: &Sphere, velocity: DVec3) -> f64 {
        let horizon_s = self.tuning.horizon_s;
        let Some(goal) = self.goal.filter(|_| sphere.behind_goal) else {
            return horizon_s;
        };
        let to = goal.target - self.body.position;
        let closing = velocity - goal.velocity;
        let speed = closing.length();
        if speed > 0.0 && closing.dot(to) > ON_COURSE_COS * speed * to.length() {
            horizon_s.min(to.length() / speed)
        } else {
            horizon_s
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::*;
    use crate::agent::Frame;
    use crate::controller::VELOCITY_GAIN;

    const SPEED: f64 = 50.0;
    const GOAL_AT: f64 = 100.0;
    const ROCK_RADIUS: f64 = 10.0;

    /// The course steered for an agent flying at its goal, with a rock `rock_at` along the way.
    fn steered(rock_at: f64, stops: bool) -> (Wanted, Wanted) {
        let body = Body {
            position: DVec3::ZERO,
            velocity: DVec3::ZERO,
            angular_velocity: DVec3::ZERO,
            frame: Frame {
                forward: DVec3::NEG_Z,
                right: DVec3::X,
                up: DVec3::Y,
            },
            radius: 1.0,
        };
        let wanted = Wanted {
            velocity: DVec3::NEG_Z * SPEED,
            direction: DVec3::NEG_Z,
            stops,
        };
        let rock = Obstacle {
            key: ObstacleKey::Body(0),
            position: DVec3::NEG_Z * rock_at,
            velocity: DVec3::ZERO,
            radius: ROCK_RADIUS,
        };
        let course = avoid(
            &body,
            &Profile::TEST,
            wanted,
            &[rock],
            &AvoidanceTuning::default(),
            Some(Goal::fixed(DVec3::NEG_Z * GOAL_AT, 0.0)),
            Peers::alone(),
            VELOCITY_GAIN,
            &mut None,
            &mut Vec::new(),
        );
        (wanted, course)
    }

    #[test]
    fn a_body_behind_the_goal_does_not_turn_a_course_that_stops() {
        let (wanted, course) = steered(GOAL_AT + 15.0, true);
        assert_eq!(course.direction, wanted.direction);
    }

    #[test]
    fn a_body_behind_the_goal_turns_a_course_that_flies_through() {
        let (wanted, course) = steered(GOAL_AT + 15.0, false);
        assert_ne!(course.direction, wanted.direction);
    }

    #[test]
    fn a_body_before_the_goal_turns_a_course_that_stops() {
        let (wanted, course) = steered(GOAL_AT / 2.0, true);
        assert_ne!(course.direction, wanted.direction);
    }
}
