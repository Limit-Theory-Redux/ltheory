//! Rotating and tilting a widget (`HmGui::set_rotation`, `HmGui::set_tilt`):
//! the widget and everything in it is drawn turned round a point and tilted
//! away in perspective, like CSS `perspective() rotateY() rotateX() rotate()`.
//! Layout doesn't see it: the widget keeps its place and size, and only its
//! drawing and the mouse test follow the transform.
//!
//! Window pixels are y down with z towards you, as in CSS. Since everything a
//! widget draws lies flat on the screen (z = 0), the transform is a
//! homography of (x, y, 1): a 3x3 matrix whose third row is the perspective's
//! w. Nested transforms multiply.

use glam::{Mat3, Mat4, Vec2, Vec3, Vec4};

/// How far the eye is from the screen for a tilt by default, in design pixels
/// (scaled with the widget): the CSS `perspective` of the transform. The HUD's
/// Lua copy of the transform (`HudTurn.PERSPECTIVE`) must stay equal to it.
pub const TILT_PERSPECTIVE: f32 = 1100.0;

/// The most a widget tilts back or turns, in degrees (`HmGui::set_tilt`):
/// short of edge-on, where its transform would have no inverse.
pub const MAX_TILT: f32 = 85.0;

/// A widget's rotation and tilt, in degrees, the point it turns round and how
/// far the eye is.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HmGuiTransform {
    /// Clockwise on screen.
    pub rotation: f32,
    /// Round the horizontal axis: positive tips the top away from you.
    pub tilt_back: f32,
    /// Round the vertical axis: positive turns the right side away from you.
    pub turn: f32,
    /// The point it turns round, from the widget's top left corner (in design
    /// pixels until `apply_scale`); `None`: the widget's centre.
    pub origin: Option<Vec2>,
    /// How far the eye is from the screen for a tilt (design pixels until
    /// `apply_scale`).
    pub perspective: f32,
}

impl Default for HmGuiTransform {
    fn default() -> Self {
        Self {
            rotation: 0.0,
            tilt_back: 0.0,
            turn: 0.0,
            origin: None,
            perspective: TILT_PERSPECTIVE,
        }
    }
}

impl HmGuiTransform {
    pub fn is_identity(&self) -> bool {
        self.rotation == 0.0 && self.tilt_back == 0.0 && self.turn == 0.0
    }

    /// Where the transform puts the window pixels it is given: rotated, then
    /// tilted back, then turned, round `pivot` (window pixels), seen from its
    /// `perspective`.
    pub fn matrix(&self, pivot: Vec2) -> Mat3 {
        let perspective = self.perspective;
        let r = Mat3::from_rotation_y(self.turn.to_radians())
            * Mat3::from_rotation_x(self.tilt_back.to_radians())
            * Mat3::from_rotation_z(self.rotation.to_radians());
        // A point (x, y, 0) round the pivot goes to r * (x, y, 0), seen with
        // w = 1 - z / perspective: what comes closer gets bigger.
        let flat = Mat3::from_cols(
            Vec3::new(r.x_axis.x, r.x_axis.y, -r.x_axis.z / perspective),
            Vec3::new(r.y_axis.x, r.y_axis.y, -r.y_axis.z / perspective),
            Vec3::Z,
        );
        Mat3::from_translation(pivot) * flat * Mat3::from_translation(-pivot)
    }
}

/// `h` as the 4x4 UI transform the vertex shader takes (`mWorldViewUI`): it
/// leaves z at 0, so the UI's projection never clips it.
pub fn homography_mat4(h: Mat3) -> Mat4 {
    let (x, y, w) = (h.x_axis, h.y_axis, h.z_axis);
    Mat4::from_cols(
        Vec4::new(x.x, x.y, 0.0, x.z),
        Vec4::new(y.x, y.y, 0.0, y.z),
        Vec4::ZERO,
        Vec4::new(w.x, w.y, 0.0, w.z),
    )
}

/// Where `h` puts `p`, or `None` when `p` ends up at or behind the eye.
pub fn project(h: Mat3, p: Vec2) -> Option<Vec2> {
    let v = h * p.extend(1.0);
    (v.z > f32::EPSILON).then(|| Vec2::new(v.x, v.y) / v.z)
}

/// The point `h` puts at `p` (the mouse back through a transform), or `None`
/// when no point in front of the eye goes there.
pub fn unproject(h: Mat3, p: Vec2) -> Option<Vec2> {
    let v = h.inverse() * p.extend(1.0);
    if v.z.abs() <= f32::EPSILON {
        return None;
    }
    let local = Vec2::new(v.x, v.y) / v.z;
    // The inverse also finds points behind the eye, which nothing shows.
    project(h, local).map(|_| local)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: Vec2, b: Vec2) -> bool {
        (a - b).length() < 1e-3
    }

    fn transform(rotation: f32, tilt_back: f32, turn: f32, perspective: f32) -> HmGuiTransform {
        HmGuiTransform {
            rotation,
            tilt_back,
            turn,
            origin: None,
            perspective,
        }
    }

    #[test]
    fn a_rotation_turns_clockwise_round_the_pivot() {
        let h = transform(90.0, 0.0, 0.0, TILT_PERSPECTIVE).matrix(Vec2::new(100.0, 100.0));
        // y is down: the point right of the pivot goes below it
        let p = project(h, Vec2::new(110.0, 100.0)).unwrap();
        assert!(close(p, Vec2::new(100.0, 110.0)), "{p}");
        assert!(close(
            project(h, Vec2::splat(100.0)).unwrap(),
            Vec2::splat(100.0)
        ));
    }

    #[test]
    fn a_tilt_back_shrinks_the_top_and_grows_the_bottom() {
        let h = transform(0.0, 30.0, 0.0, 1000.0).matrix(Vec2::ZERO);
        let top = project(h, Vec2::new(100.0, -100.0)).unwrap();
        let bottom = project(h, Vec2::new(100.0, 100.0)).unwrap();
        assert!(top.x < 100.0 && bottom.x > 100.0, "{top} {bottom}");
        assert!(top.y > -100.0 && bottom.y < 100.0, "{top} {bottom}");
    }

    #[test]
    fn a_turn_takes_the_right_side_away() {
        let h = transform(0.0, 0.0, 30.0, 1000.0).matrix(Vec2::ZERO);
        let right = project(h, Vec2::new(100.0, 100.0)).unwrap();
        let left = project(h, Vec2::new(-100.0, 100.0)).unwrap();
        assert!(right.y < 100.0 && left.y > 100.0, "{right} {left}");
    }

    #[test]
    fn unproject_undoes_project() {
        let h = transform(25.0, -40.0, 35.0, TILT_PERSPECTIVE).matrix(Vec2::new(300.0, 200.0));
        for p in [Vec2::new(250.0, 150.0), Vec2::new(390.0, 260.0), Vec2::ZERO] {
            let seen = project(h, p).unwrap();
            assert!(close(unproject(h, seen).unwrap(), p), "{p}");
        }
    }

    #[test]
    fn nothing_behind_the_eye_is_found() {
        // The top tipped towards you so far that it passes the eye
        let h = transform(0.0, -80.0, 0.0, 100.0).matrix(Vec2::ZERO);
        assert_eq!(project(h, Vec2::new(0.0, -200.0)), None);
        assert!(project(h, Vec2::new(0.0, 200.0)).is_some());
    }

    #[test]
    fn the_shader_matrix_draws_where_project_says() {
        let h = transform(10.0, 20.0, -30.0, TILT_PERSPECTIVE).matrix(Vec2::new(50.0, 60.0));
        let m = homography_mat4(h);
        let p = Vec2::new(80.0, 20.0);
        let v = m * Vec4::new(p.x, p.y, 0.0, 1.0);
        assert_eq!(v.z, 0.0);
        assert!(close(Vec2::new(v.x, v.y) / v.w, project(h, p).unwrap()));
    }
}
