use glam::Vec2;
use tracing::warn;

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

#[derive(Default)]
pub struct MouseState {
    control_state: ControlState,
    button_state: ButtonState<{ MouseControl::SIZE }>,
    axis_state: AxisState<{ MouseControl::SIZE }>,

    position: Vec2,
    in_window: bool,
    /// Raw motion events (`update_raw_delta`) have arrived: they are the
    /// mouse's movement from then on, and cursor moves no longer count.
    has_raw_motion: bool,
    /// The raw motion stream carries absolute coordinates rather than
    /// movement, so it is ignored and the cursor's own movement is used
    /// instead. See [`MouseState::update_raw_delta`].
    raw_motion_is_absolute: bool,
    /// Oversized raw packets in a row: a fast flick sends one or two, an
    /// absolute stream nothing else (see `RAW_ABSOLUTE_STREAK`).
    oversized_streak: u8,
    /// A position has been reported, so there is something to measure
    /// movement against.
    has_position: bool,
    /// The next position is a jump, not movement: the cursor entered the
    /// window, the window regained focus, or something warped it.
    skip_next_delta: bool,
    /// The window is not the focused one (alt-tabbed away): nothing the
    /// mouse does is movement in the game.
    unfocused: bool,
    /// The cursor has left the window (onto another window or monitor).
    /// Raw motion goes on arriving while the window keeps focus, and none of
    /// it is meant for the game.
    cursor_outside: bool,
    /// Number of frames after regaining focus / re-entering the window during
    /// which mouse motion deltas are discarded (flushes OS-queued WM_INPUT
    /// packets and cursor-grab warps from multi-monitor transitions).
    discard_delta_frames: u8,
    /// Sub-line logical points left over from `update_scroll_pixel` so smooth
    /// trackpad gestures accumulate across frames into whole `ScrollX`/`ScrollY` lines.
    scroll_remainder: Vec2,
}

/// No mouse reports moving this far in a single packet (they arrive at up to
/// the polling rate, often 1000 Hz, so even a fast flick is a few hundred
/// pixels at most). A "delta" this large is an absolute coordinate.
const RAW_MOTION_SANITY_LIMIT: f32 = 2000.0;

/// So many oversized packets in a row and the stream is taken to be
/// absolute. One alone is a flick (a 16000 DPI mouse polled at 125 Hz moves
/// thousands of counts a packet when flung); an absolute stream is oversized
/// packet after packet.
const RAW_ABSOLUTE_STREAK: u8 = 3;

/// Logical points of pixel-delta scrolling that equal one mouse-wheel line.
const POINTS_PER_LINE: f32 = 32.0;

/// A cursor reported this much further along than the last report did not
/// travel: it was put there (see [`MouseState::update_position`]). Generous,
/// so that a fast flick between two coalesced reports still counts as
/// movement.
const CURSOR_JUMP_LIMIT: f32 = 900.0;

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
        self.discard_delta_frames = self.discard_delta_frames.saturating_sub(1);
    }

    pub fn update_button(&mut self, control: MouseControl, pressed: bool) -> bool {
        self.button_state.update(control as _, pressed)
            && self
                .axis_state
                .update(control as _, if pressed { 1.0 } else { 0.0 })
            && self.control_state.update()
    }

    // Scroll and movement are per-frame totals (zeroed in `reset`): a frame
    // can get several events, and setting the value would keep only the last.

    pub fn update_scroll_pixel(&mut self, x: f32, y: f32) -> bool {
        self.scroll_remainder += Vec2::new(x, y);
        let lines = (self.scroll_remainder / POINTS_PER_LINE).trunc();
        self.scroll_remainder -= lines * POINTS_PER_LINE;

        self.axis_state.add(MouseControl::ScrollPixelX as _, x)
            && self.axis_state.add(MouseControl::ScrollPixelY as _, y)
            && self.axis_state.add(MouseControl::ScrollX as _, lines.x)
            && self.axis_state.add(MouseControl::ScrollY as _, lines.y)
            && self.control_state.update()
    }

    pub fn update_scroll_line(&mut self, x: f32, y: f32) -> bool {
        self.axis_state.add(MouseControl::ScrollX as _, x)
            && self.axis_state.add(MouseControl::ScrollY as _, y)
            && self.control_state.update()
    }

    pub fn update_position(&mut self, x: f32, y: f32) -> bool {
        let prev_pos = self.position;
        let had_position = self.has_position;

        self.position = Vec2::new(x, y);
        self.has_position = true;

        // Only where no raw motion arrives: a cursor held in the window (the
        // camera's grab) stops at its edge while the mouse keeps moving.
        // Away from the window, the cursor's moves are not the game's either.
        if self.unfocused || self.cursor_outside || self.discard_delta_frames > 0 {
            self.skip_next_delta = true;
        } else if !self.has_raw_motion {
            let (dx, dy) = (x - prev_pos.x, y - prev_pos.y);
            // A cursor does not travel this far between two reports: it was
            // put there. The first position after entering the window or
            // after a session reconnects, a warp, a resolution change, a
            // remote desktop pointer re-syncing -- each is a jump, and
            // reading it as movement swings the camera right round.
            let jumped = !had_position
                || self.skip_next_delta
                || dx.abs() > CURSOR_JUMP_LIMIT
                || dy.abs() > CURSOR_JUMP_LIMIT;
            self.skip_next_delta = false;
            if !jumped {
                self.axis_state.add(MouseControl::DeltaX as _, dx);
                self.axis_state.add(MouseControl::DeltaY as _, dy);
            }
        }
        self.control_state.update()
    }

    pub fn update_in_window(&mut self, in_window: bool) -> bool {
        self.in_window = in_window;
        self.cursor_outside = !in_window;
        // Wherever the cursor comes back, it did not travel there
        self.skip_next_delta = true;
        self.discard_delta_frames = self.discard_delta_frames.max(2);
        self.axis_state.zero(MouseControl::DeltaX as _);
        self.axis_state.zero(MouseControl::DeltaY as _);

        self.control_state.update()
    }

    /// The window lost or regained focus. While it is away, the mouse's
    /// movement is not the game's (alt-tab, then moving over another window
    /// or monitor used to swing the camera right round), and whatever this
    /// frame had gathered is dropped. Coming back, the cursor is somewhere
    /// else: a jump, not movement.
    pub fn set_focused(&mut self, focused: bool) {
        self.unfocused = !focused;
        // Whether the raw stream is absolute is judged afresh: a remote
        // session that ended, a mouse plugged in meanwhile
        if focused {
            self.raw_motion_is_absolute = false;
            self.oversized_streak = 0;
        }
        self.skip_next_delta = true;
        // Discard OS-queued WM_INPUT / cursor-grab deltas across the focus transition
        self.discard_delta_frames = 3;
        self.axis_state.zero(MouseControl::DeltaX as _);
        self.axis_state.zero(MouseControl::DeltaY as _);
    }

    /// The device's own movement, independent of the cursor. Windows sends
    /// one event per mouse report (up to the mouse's polling rate, often
    /// 1000 Hz), so many arrive per frame: they add up.
    ///
    /// Not every mouse reports movement. A remote desktop session, a virtual
    /// machine's pointer, a graphics tablet and some KVM switches report
    /// *absolute* position instead, flagged `MOUSE_MOVE_ABSOLUTE` and scaled
    /// to 0..65535 across the virtual desktop. winit 0.30 tests that flag
    /// with `has_flag(usFlags, MOUSE_MOVE_RELATIVE)`, and `MOUSE_MOVE_RELATIVE`
    /// is zero, so `usFlags & 0 == 0` holds for every packet: absolute
    /// coordinates arrive as `DeviceEvent::MouseMotion` deltas. The smallest
    /// movement then reads as tens of thousands of pixels, which sends
    /// anything steering by mouse movement -- the first-person and orbit
    /// cameras, first-person flight -- spinning.
    ///
    /// Packets beyond any real mouse's reach, several in a row, say the
    /// stream is absolute (one alone is a hard flick: it is dropped). Judged
    /// afresh each time the window regains focus.
    /// From then on it is ignored and the cursor's own movement
    /// ([`MouseState::update_position`]) is the mouse's movement, which the
    /// window system reports correctly in those sessions.
    pub fn update_raw_delta(&mut self, dx: f32, dy: f32) -> bool {
        if self.raw_motion_is_absolute {
            return false;
        }
        if dx.abs() > RAW_MOTION_SANITY_LIMIT || dy.abs() > RAW_MOTION_SANITY_LIMIT {
            // Not movement this frame either way; absolute only if it goes on
            self.oversized_streak = self.oversized_streak.saturating_add(1);
            if self.oversized_streak < RAW_ABSOLUTE_STREAK {
                return false;
            }
            warn!(
                "Raw mouse motion of ({dx}, {dy}) is an absolute position, not movement \
                 (a remote desktop session or a virtual pointer): using the cursor's \
                 movement from here on."
            );
            self.raw_motion_is_absolute = true;
            self.has_raw_motion = false;
            // Whatever this frame accumulated before the stream was found out
            self.axis_state.zero(MouseControl::DeltaX as _);
            self.axis_state.zero(MouseControl::DeltaY as _);
            return false;
        }
        self.oversized_streak = 0;
        self.has_raw_motion = true;
        // The device moves whether or not the game has it: only movement
        // while the window has focus, the cursor is in it, and the focus
        // transition has settled counts.
        if self.unfocused || self.cursor_outside || self.discard_delta_frames > 0 {
            return false;
        }
        self.axis_state.add(MouseControl::DeltaX as _, dx)
            && self.axis_state.add(MouseControl::DeltaY as _, dy)
            && self.control_state.update()
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl MouseState {
    pub fn value(&self, control: MouseControl) -> f32 {
        // TODO: should MouseControl be splitted to MouseButton and MouseAxis? This will require changes in Lua scripts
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
    fn wheel_line_deltas_sum_within_a_frame_and_reset() {
        let mut mouse = MouseState::default();
        mouse.update_scroll_line(1.0, -2.0);
        mouse.update_scroll_line(0.5, 3.0);

        assert_eq!(mouse.scroll(), Vec2::new(1.5, 1.0));
        assert_eq!(mouse.value(MouseControl::ScrollX), 1.5);
        assert_eq!(mouse.value(MouseControl::ScrollY), 1.0);

        mouse.reset();
        assert_eq!(mouse.scroll(), Vec2::ZERO);
    }

    #[test]
    fn trackpad_pixel_deltas_accumulate_remainders_into_scroll_lines() {
        let mut mouse = MouseState::default();

        // Sub-line gesture: pixel axis updates immediately, line axis waits.
        mouse.update_scroll_pixel(10.0, 20.0);
        assert_eq!(mouse.scroll_pixel(), Vec2::new(10.0, 20.0));
        assert_eq!(mouse.scroll(), Vec2::ZERO);

        // Next frame: per-frame axes reset, remainder persists and crosses 32pt.
        mouse.reset();
        mouse.update_scroll_pixel(25.0, 44.0);
        assert_eq!(mouse.scroll_pixel(), Vec2::new(25.0, 44.0));
        assert_eq!(mouse.scroll(), Vec2::new(1.0, 2.0));
        assert_eq!(mouse.scroll_remainder, Vec2::new(3.0, 0.0));

        // Negative deltas truncate toward zero and carry negative remainders.
        mouse.reset();
        mouse.update_scroll_pixel(-35.0, -40.0);
        assert_eq!(mouse.scroll(), Vec2::new(-1.0, -1.0));
        assert_eq!(mouse.scroll_remainder, Vec2::new(0.0, -8.0));

        // Reversing direction cancels out the carried remainder cleanly.
        mouse.reset();
        mouse.update_scroll_pixel(0.0, 8.0);
        assert_eq!(mouse.scroll(), Vec2::ZERO);
        assert_eq!(mouse.scroll_remainder, Vec2::ZERO);
    }
}
