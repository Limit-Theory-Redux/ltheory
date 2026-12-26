use std::sync::LazyLock;

use crate::system::TimeStamp;

static FIXED_DT: LazyLock<bool> = LazyLock::new(|| std::env::var_os("LTHEORY_CAPTURE").is_some());

/// The most time a frame is told has passed since the last frame, in seconds: a frame that took longer (a
/// world loading, the window held by the system) slows the simulation down instead of making one huge step
/// of it.
const MAX_DELTA_S: f64 = 0.25;

/// Measures a frame's length once, where the frame starts: every stage of the frame moves things by that one
/// time. Each stage's own time since it last ran would differ by what the stages before it took, and things
/// moved in different stages would drift against each other from frame to frame.
pub struct FrameTimer {
    last_frame: TimeStamp,
}

impl FrameTimer {
    pub fn new() -> Self {
        FrameTimer {
            last_frame: TimeStamp::now(),
        }
    }

    /// Starts a frame and returns the time since the one before started, in seconds.
    pub fn start_frame(&mut self) -> f64 {
        // Deterministic mode for render validation captures (LTHEORY_CAPTURE):
        // every frame has a fixed 60 Hz delta regardless of wall-clock time.
        if *FIXED_DT {
            return 1.0 / 60.0;
        }
        let now = TimeStamp::now();
        // The system clock can be set back: no frame runs backwards.
        let delta = self.last_frame.get_difference(&now).max(0.0);
        self.last_frame = now;
        delta.min(MAX_DELTA_S)
    }
}

#[cfg(test)]
mod tests {
    use std::thread::sleep;
    use std::time::Duration;

    use super::*;

    #[test]
    fn a_long_frame_is_one_short_step() {
        let mut timer = FrameTimer::new();
        sleep(Duration::from_millis(300));
        assert_eq!(timer.start_frame(), MAX_DELTA_S);

        // The time cut off is gone: the next frame counts from this one.
        sleep(Duration::from_millis(10));
        let delta = timer.start_frame();
        assert!((0.01..MAX_DELTA_S).contains(&delta));
    }
}
