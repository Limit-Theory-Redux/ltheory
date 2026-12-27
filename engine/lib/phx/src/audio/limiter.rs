//! The last step before the output: keeps the sum of all sounds below full scale.

use kira::Frame;
use kira::effect::Effect;
use kira::info::Info;

/// The highest the output gets: 1 dB below full scale.
const CEILING: f32 = 0.891;
/// Samples the sound is held back by, so that the gain is down when a peak comes.
const AHEAD: usize = 96;
/// Seconds the gain takes to come back up by two thirds.
const RELEASE: f64 = 0.12;

/// Turns the sum down around peaks that would clip, and leaves everything quieter as it is.
pub(crate) struct Limiter {
    held: [Frame; AHEAD],
    at: usize,
    /// The loudest of the samples held back, falling slowly after it has left.
    loudest: f32,
    /// Samples until `loudest` may fall.
    stays: usize,
    gain: f32,
}

impl Limiter {
    pub fn new() -> Self {
        Self {
            held: [Frame::ZERO; AHEAD],
            at: 0,
            loudest: 0.0,
            stays: 0,
            gain: 1.0,
        }
    }
}

impl Effect for Limiter {
    fn process(&mut self, input: &mut [Frame], dt: f64, _info: &Info) {
        let fall = (-dt / RELEASE).exp() as f32;
        // Down to within a thousandth over the time it is held back.
        let down = 1.0 - (-7.0 / AHEAD as f32).exp();
        for frame in input {
            let peak = frame.left.abs().max(frame.right.abs());
            if peak >= self.loudest {
                self.loudest = peak;
                self.stays = AHEAD;
            } else if self.stays > 0 {
                self.stays -= 1;
            } else {
                self.loudest = (self.loudest * fall).max(peak);
            }
            let needed = if self.loudest > CEILING {
                CEILING / self.loudest
            } else {
                1.0
            };
            if needed < self.gain {
                self.gain += (needed - self.gain) * down;
            } else {
                self.gain = needed;
            }

            let out = std::mem::replace(&mut self.held[self.at], *frame);
            self.at = (self.at + 1) % AHEAD;
            *frame = Frame::new(
                (out.left * self.gain).clamp(-1.0, 1.0),
                (out.right * self.gain).clamp(-1.0, 1.0),
            );
        }
    }
}
