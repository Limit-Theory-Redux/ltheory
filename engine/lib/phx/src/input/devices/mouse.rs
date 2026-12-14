use glam::Vec2;

use crate::input::*;

#[luajit_ffi_gen::luajit_ffi]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MouseControl {
    Left,
    Middle,
    Right,
    Forward,
    Back,
    X1,
    X2,
    DeltaX,
    DeltaY,
    ScrollX,
    ScrollY,
    ScrollPixelX,
    ScrollPixelY,
}

impl MouseControl {
    pub fn is_button(&self) -> bool {
        matches!(
            self,
            Self::Left
                | Self::Middle
                | Self::Right
                | Self::Forward
                | Self::Back
                | Self::X1
                | Self::X2
        )
    }

    pub fn is_axis(&self) -> bool {
        matches!(
            self,
            Self::DeltaX
                | Self::DeltaY
                | Self::ScrollX
                | Self::ScrollY
                | Self::ScrollPixelX
                | Self::ScrollPixelY
        )
    }
}

/// Logical points of pixel scrolling (a trackpad's) that make one wheel line on `ScrollX`/`ScrollY`.
const POINTS_PER_LINE: f32 = 32.0;

#[derive(Default)]
pub struct MouseState {
    control_state: ControlState,
    button_state: ButtonState<{ MouseControl::SIZE }>,
    axis_state: AxisState<{ MouseControl::SIZE }>,

    position: Vec2,
    in_window: bool,
    /// Pixel scrolling not yet a whole wheel line, in lines: kept from frame to frame.
    scroll_remainder: Vec2,
}

impl MouseState {
    pub fn control_state(&self) -> &ControlState {
        &self.control_state
    }

    pub fn control_state_mut(&mut self) -> &mut ControlState {
        &mut self.control_state
    }

    pub fn reset(&mut self) {
        self.button_state.reset();
        self.axis_state.reset();

        // Zero per-frame delta axes so they don't persist into the next frame
        self.axis_state.zero(MouseControl::DeltaX as _);
        self.axis_state.zero(MouseControl::DeltaY as _);
        self.axis_state.zero(MouseControl::ScrollX as _);
        self.axis_state.zero(MouseControl::ScrollY as _);
        self.axis_state.zero(MouseControl::ScrollPixelX as _);
        self.axis_state.zero(MouseControl::ScrollPixelY as _);
    }

    pub fn update_button(&mut self, control: MouseControl, pressed: bool) -> bool {
        self.button_state.update(control as _, pressed)
            && self
                .axis_state
                .update(control as _, if pressed { 1.0 } else { 0.0 })
            && self.control_state.update()
    }

    /// Adds to a pair of scroll axes: a frame can have many scroll events (a trackpad sends one per
    /// small move), and the axes hold their sum (they are zeroed each frame, in `reset`).
    fn add_scroll(&mut self, axis_x: MouseControl, axis_y: MouseControl, x: f32, y: f32) -> bool {
        let sum_x = self.axis_state.value(axis_x as _) + x;
        let sum_y = self.axis_state.value(axis_y as _) + y;
        self.axis_state.update(axis_x as _, sum_x) && self.axis_state.update(axis_y as _, sum_y)
    }

    /// Scrolling by pixels (a trackpad's, or a smooth wheel's), in logical points: on the pixel axes as
    /// it is, and on the wheel axes in whole lines of `POINTS_PER_LINE`, the rest carried to the next
    /// event, so whatever reads the wheel moves the same with a trackpad as with a mouse wheel.
    pub fn update_scroll_pixel(&mut self, x: f32, y: f32) -> bool {
        let pixels = self.add_scroll(MouseControl::ScrollPixelX, MouseControl::ScrollPixelY, x, y);
        let lines = self.scroll_remainder + Vec2::new(x, y) / POINTS_PER_LINE;
        let whole = lines.trunc();
        self.scroll_remainder = lines - whole;
        let wheel = self.add_scroll(
            MouseControl::ScrollX,
            MouseControl::ScrollY,
            whole.x,
            whole.y,
        );
        pixels && wheel && self.control_state.update()
    }

    /// Scrolling by wheel lines (a mouse wheel's notches).
    pub fn update_scroll_line(&mut self, x: f32, y: f32) -> bool {
        self.add_scroll(MouseControl::ScrollX, MouseControl::ScrollY, x, y)
            && self.control_state.update()
    }

    pub fn update_position(&mut self, x: f32, y: f32) -> bool {
        self.position = Vec2::new(x, y);

        // The delta axes are the raw motion's (`update_raw_delta`): cursor moves come with raw
        // motion too, and counting both would count each move twice.
        self.control_state.update()
    }

    /// Adds motion to the delta axes: a frame can have many motion events, and the axes hold their
    /// sum (they are zeroed each frame, in `reset`).
    fn add_delta(&mut self, dx: f32, dy: f32) -> bool {
        let x = self.axis_state.value(MouseControl::DeltaX as _) + dx;
        let y = self.axis_state.value(MouseControl::DeltaY as _) + dy;
        self.axis_state.update(MouseControl::DeltaX as _, x)
            && self.axis_state.update(MouseControl::DeltaY as _, y)
            && self.control_state.update()
    }

    pub fn update_in_window(&mut self, in_window: bool) -> bool {
        self.in_window = in_window;

        self.control_state.update()
    }

    pub fn update_raw_delta(&mut self, dx: f32, dy: f32) -> bool {
        self.add_delta(dx, dy)
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl MouseState {
    pub fn value(&self, control: MouseControl) -> f32 {
        // TODO: should MouseControl be split to MouseButton and MouseAxis? This will require changes in Lua scripts
        if control.is_axis() {
            self.axis_state.value(control as _)
        } else if self.button_state.is_down(control as _) {
            1.0
        } else {
            0.0
        }
    }

    pub fn is_pressed(&self, control: MouseControl) -> bool {
        self.button_state.is_pressed(control as _)
    }

    pub fn is_down(&self, control: MouseControl) -> bool {
        self.button_state.is_down(control as _)
    }

    pub fn is_released(&self, control: MouseControl) -> bool {
        self.button_state.is_released(control as _)
    }

    pub fn delta(&self) -> Vec2 {
        let x = self.axis_state.value(MouseControl::DeltaX as _);
        let y = self.axis_state.value(MouseControl::DeltaY as _);

        Vec2::new(x, y)
    }

    pub fn scroll(&self) -> Vec2 {
        let x = self.axis_state.value(MouseControl::ScrollX as _);
        let y = self.axis_state.value(MouseControl::ScrollY as _);

        Vec2::new(x, y)
    }

    pub fn scroll_pixel(&self) -> Vec2 {
        let x = self.axis_state.value(MouseControl::ScrollPixelX as _);
        let y = self.axis_state.value(MouseControl::ScrollPixelY as _);

        Vec2::new(x, y)
    }

    pub fn position(&self) -> Vec2 {
        self.position
    }

    pub fn in_window(&self) -> bool {
        self.in_window
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_delta_axes_sum_a_frames_motion_and_reset_to_zero() {
        let mut mouse = MouseState::default();
        mouse.update_raw_delta(3.0, -1.0);
        mouse.update_raw_delta(2.0, 4.0);
        // A cursor move comes with raw motion too, and adds nothing of its own.
        mouse.update_position(100.0, 50.0);
        assert_eq!(mouse.value(MouseControl::DeltaX), 5.0);
        assert_eq!(mouse.value(MouseControl::DeltaY), 3.0);
        mouse.reset();
        assert_eq!(mouse.value(MouseControl::DeltaX), 0.0);
        assert_eq!(mouse.value(MouseControl::DeltaY), 0.0);
    }

    #[test]
    fn wheel_lines_sum_a_frames_notches_and_reset_to_zero() {
        let mut mouse = MouseState::default();
        mouse.update_scroll_line(0.0, 1.0);
        mouse.update_scroll_line(0.0, 1.0);
        assert_eq!(mouse.scroll(), Vec2::new(0.0, 2.0));
        mouse.reset();
        assert_eq!(mouse.scroll(), Vec2::ZERO);
    }

    #[test]
    fn trackpad_scrolling_moves_the_wheel_by_whole_lines() {
        let mut mouse = MouseState::default();
        // Small moves, as a trackpad sends them: the pixel axes have them all, the wheel the whole
        // lines they make, the rest kept for the next frame.
        for _ in 0..5 {
            mouse.update_scroll_pixel(0.0, 10.0);
        }
        assert_eq!(mouse.scroll_pixel(), Vec2::new(0.0, 50.0));
        assert_eq!(mouse.scroll(), Vec2::new(0.0, 1.0));
        mouse.reset();
        mouse.update_scroll_pixel(0.0, 14.0);
        // 18 points left over and 14 more make 32: a line.
        assert_eq!(mouse.scroll(), Vec2::new(0.0, 1.0));
        // Back the other way: the same, downward.
        mouse.reset();
        mouse.update_scroll_pixel(-40.0, -70.0);
        assert_eq!(mouse.scroll(), Vec2::new(-1.0, -2.0));
    }
}
