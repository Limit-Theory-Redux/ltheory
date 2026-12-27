use std::time::{Duration, Instant};

/// Holds the main loop to at most so many frames a second, when a script asks for it (`Engine::set_max_fps`).
#[derive(Default)]
pub(crate) struct FrameCap {
    /// The least time from one frame's start to the next; `None` without a cap.
    interval: Option<Duration>,
    /// When the next frame may start.
    next: Option<Instant>,
}

impl FrameCap {
    /// At most `fps` frames a second; 0 or less lifts the cap.
    pub fn set(&mut self, fps: f64) {
        let interval = (fps > 0.0 && fps.is_finite()).then(|| Duration::from_secs_f64(1.0 / fps));
        if interval != self.interval {
            self.interval = interval;
            self.next = None;
        }
    }

    /// Asks for a frame at `now`. `None`: it starts, and the next one is an interval later. Otherwise the time to
    /// wait for. A frame that starts late moves only the ones after it, so none are made up for in a burst.
    pub fn wait_until(&mut self, now: Instant) -> Option<Instant> {
        let interval = self.interval?;
        let due = self.next.unwrap_or(now);
        if now < due {
            return Some(due);
        }
        // On time (within an interval) the rhythm is kept: waking a little late doesn't lower the rate.
        let next = due + interval;
        self.next = Some(if next > now { next } else { now + interval });
        None
    }
}

/// The lowest rate of at least `least` frames a second that a screen of `refresh` Hz shows evenly, each frame for
/// the same number of refreshes: 72 of 144 Hz for 60. The screen's own rate when that is lower, `least` when it is
/// not known (0).
pub(crate) fn even_fps(refresh: f64, least: f64) -> f64 {
    if refresh <= 0.0 || least <= 0.0 {
        return least;
    }
    // A little slack: a screen of 119.88 Hz shows 59.94 frames a second as evenly as one of 120 Hz shows 60.
    refresh / (refresh / least + 0.02).floor().max(1.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The frames that start within a second when a frame is asked for every `step`.
    fn frames_in_a_second(fps: f64, step: Duration) -> usize {
        let start = Instant::now();
        let mut cap = FrameCap::default();
        cap.set(fps);
        let mut now = start;
        let mut frames = 0;
        while now < start + Duration::from_secs(1) {
            if cap.wait_until(now).is_none() {
                frames += 1;
            }
            now += step;
        }
        frames
    }

    #[test]
    fn a_cap_holds_the_rate() {
        assert_eq!(frames_in_a_second(60.0, Duration::from_micros(100)), 60);
        assert_eq!(frames_in_a_second(30.0, Duration::from_micros(700)), 30);
    }

    #[test]
    fn an_even_rate_divides_the_screens() {
        for (refresh, fps) in [
            (60.0, 60.0),
            (75.0, 75.0),
            (119.88, 59.94),
            (120.0, 60.0),
            (144.0, 72.0),
            (165.0, 82.5),
            (240.0, 60.0),
            (50.0, 50.0),
            (0.0, 60.0),
        ] {
            assert!((even_fps(refresh, 60.0) - fps).abs() < 1e-9, "{refresh} Hz");
        }
    }

    #[test]
    fn no_cap_never_waits() {
        assert_eq!(frames_in_a_second(0.0, Duration::from_millis(1)), 1000);
        assert_eq!(frames_in_a_second(f64::NAN, Duration::from_millis(1)), 1000);
    }

    #[test]
    fn slower_frames_than_the_cap_are_not_held() {
        assert_eq!(frames_in_a_second(60.0, Duration::from_millis(40)), 25);
    }

    #[test]
    fn a_late_frame_is_not_made_up_for() {
        let start = Instant::now();
        let mut cap = FrameCap::default();
        cap.set(50.0);
        assert!(cap.wait_until(start).is_none());
        let late = start + Duration::from_millis(500);
        assert!(cap.wait_until(late).is_none());
        assert_eq!(cap.wait_until(late), Some(late + Duration::from_millis(20)));
    }

    #[test]
    fn lifting_the_cap_starts_the_next_frame_at_once() {
        let start = Instant::now();
        let mut cap = FrameCap::default();
        cap.set(10.0);
        assert!(cap.wait_until(start).is_none());
        assert!(cap.wait_until(start).is_some());
        cap.set(0.0);
        assert!(cap.wait_until(start).is_none());
    }
}
