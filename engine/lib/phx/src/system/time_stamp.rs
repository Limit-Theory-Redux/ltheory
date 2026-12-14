use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// Wrapper around Rust [`SystemTime`].
/// For documentation see: https://doc.rust-lang.org/std/time/struct.SystemTime.html
#[derive(Copy, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct TimeStamp {
    pub value: SystemTime,
}

impl std::fmt::Debug for TimeStamp {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let sec = self.to_seconds();
        let ms = self.to_subsec_millis();
        f.write_str(&format!("{sec}s {ms}ms"))
    }
}

impl Default for TimeStamp {
    fn default() -> Self {
        Self::zero()
    }
}

impl TimeStamp {
    pub const fn zero() -> Self {
        Self { value: UNIX_EPOCH }
    }

    /// Time since this timestamp, or zero while the system clock is behind it.
    fn elapsed(&self) -> Duration {
        self.value.elapsed().unwrap_or(Duration::ZERO)
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl TimeStamp {
    /// Get current timestamp.
    pub fn now() -> Self {
        Self {
            value: SystemTime::now(),
        }
    }

    /// Get timestamp `seconds` in a future from now.
    pub fn get_future(seconds: f64) -> Self {
        let d = Duration::from_secs_f64(seconds);

        Self {
            value: SystemTime::now()
                .checked_add(d)
                .expect("Cannot get future timestamp"),
        }
    }

    /// Get difference between 2 timestamps in double seconds.
    pub fn get_difference(&self, end_time: &TimeStamp) -> f64 {
        match end_time.value.duration_since(self.value) {
            Ok(difference) => difference.as_secs_f64(),
            Err(_e) => {
                let difference = self
                    .value
                    .duration_since(end_time.value)
                    .expect("Time overflow");
                -difference.as_secs_f64()
            }
        }
    }

    /// Number of seconds elapsed since this timestamp: 0 while it is still ahead of the clock, as it
    /// is when the system clock is set back (a time sync can step it back a few milliseconds).
    pub fn get_elapsed(&self) -> f64 {
        self.elapsed().as_secs_f64()
    }

    /// Number of milliseconds elapsed since this timestamp (0 while it is still ahead of the clock).
    pub fn get_elapsed_ms(&self) -> f64 {
        self.elapsed().as_secs_f64() * 1000.0
    }

    /// Get timestamp `seconds` in a future relative to current one.
    pub fn get_relative(&self, seconds: f64) -> Self {
        let d = Duration::from_secs_f64(seconds);

        Self {
            value: self
                .value
                .checked_add(d)
                .expect("Cannot get relative timestamp"),
        }
    }

    /// Get duration since Unix epoch in double seconds.
    pub fn to_double(&self) -> f64 {
        let difference = self
            .value
            .duration_since(UNIX_EPOCH)
            .expect("Cannot convert timestamp to double");

        difference.as_secs_f64()
    }

    /// Get duration since Unix epoch in unsigned seconds.
    pub fn to_seconds(&self) -> u64 {
        let difference = self
            .value
            .duration_since(UNIX_EPOCH)
            .expect("Cannot convert timestamp to seconds");

        difference.as_secs()
    }

    /// Returns the fractional part in whole milliseconds.
    pub fn to_subsec_millis(&self) -> u32 {
        let difference = self
            .value
            .duration_since(UNIX_EPOCH)
            .expect("Cannot convert timestamp to seconds");

        difference.subsec_millis()
    }
}

impl From<SystemTime> for TimeStamp {
    fn from(value: SystemTime) -> Self {
        Self { value }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn elapsed_is_zero_for_a_timestamp_ahead_of_the_clock() {
        // As after the system clock steps back: the timestamp was taken "later" than now.
        let ahead = TimeStamp::get_future(1.0);
        assert_eq!(ahead.get_elapsed(), 0.0);
        assert_eq!(ahead.get_elapsed_ms(), 0.0);
    }

    #[test]
    fn elapsed_counts_up_from_a_past_timestamp() {
        let past = TimeStamp::from(SystemTime::now() - Duration::from_millis(500));
        assert!(past.get_elapsed() >= 0.5);
        assert!(past.get_elapsed_ms() >= 500.0);
    }
}
