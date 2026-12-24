use std::collections::HashMap;
use std::sync::LazyLock;

use strum::IntoEnumIterator;

use super::FrameStage;
use crate::system::TimeStamp;

static FIXED_DT: LazyLock<bool> = LazyLock::new(|| std::env::var_os("LTHEORY_CAPTURE").is_some());

/// The most time a stage is told has passed since the last frame, in seconds: a frame that took longer (a
/// world loading, the window held by the system) slows the simulation down instead of making one huge step
/// of it.
const MAX_DELTA_S: f64 = 0.25;

pub struct FrameTimer {
    last_update: HashMap<FrameStage, TimeStamp>,
}

impl FrameTimer {
    pub fn new() -> Self {
        let now = TimeStamp::now();
        let last_update = FrameStage::iter().map(|stage| (stage, now)).collect();
        FrameTimer { last_update }
    }

    pub fn update(&mut self, stage: FrameStage) -> f64 {
        // Deterministic mode for render validation captures (LTHEORY_CAPTURE):
        // every stage sees a fixed 60 Hz delta regardless of wall-clock time.
        if *FIXED_DT {
            return 1.0 / 60.0;
        }
        let now = TimeStamp::now();
        let last_time = self.last_update.get(&stage).cloned().unwrap_or(now);
        let delta = last_time.get_elapsed();
        self.last_update.insert(stage, now);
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
        let stage = FrameStage::first();
        let mut timer = FrameTimer::new();
        sleep(Duration::from_millis(300));
        assert_eq!(timer.update(stage), MAX_DELTA_S);

        // The time cut off is gone: the next frame counts from this one.
        sleep(Duration::from_millis(10));
        let delta = timer.update(stage);
        assert!((0.01..MAX_DELTA_S).contains(&delta));
    }
}
