//! Where the players of a part come together.

use super::space::Stereo;

/// Samples that are worked out at once.
pub(crate) const BLOCK: usize = 16;

/// A part as it is played: what is heard straight, and what goes into the hall. It goes round and round, so what is
/// played past its end is heard at its start.
pub(crate) struct Mix {
    /// Samples in a second.
    pub rate: f32,
    pub dry: Vec<Stereo>,
    pub wet: Vec<Stereo>,
}

/// How a sound is spread over the ears, straight and into the hall.
#[derive(Clone, Copy)]
pub(crate) struct Place {
    pub dry: Stereo,
    pub wet: Stereo,
}

impl Mix {
    pub fn new(rate: f32, len: usize) -> Self {
        Self {
            rate,
            dry: vec![[0.0; 2]; len],
            wet: vec![[0.0; 2]; len],
        }
    }

    /// The sample of a time, which may lie before the start or past the end.
    pub fn sample(&self, seconds: f64) -> usize {
        let at = (seconds * self.rate as f64) as i64;
        at.rem_euclid(self.dry.len() as i64) as usize
    }

    /// Adds a sound in one place, from the sample `at` on.
    pub fn add(&mut self, mut at: usize, mut sound: &[f32], place: Place) {
        while !sound.is_empty() {
            at %= self.dry.len();
            let count = sound.len().min(self.dry.len() - at);
            let (now, later) = sound.split_at(count);
            let to = self.dry[at..at + count]
                .iter_mut()
                .zip(&mut self.wet[at..at + count]);
            for ((dry, wet), x) in to.zip(now) {
                dry[0] += x * place.dry[0];
                dry[1] += x * place.dry[1];
                wet[0] += x * place.wet[0];
                wet[1] += x * place.wet[1];
            }
            sound = later;
            at += count;
        }
    }

    /// Adds a group of players: their sum, and how far it leans to the right. `width` is how much of that is heard
    /// straight and in the hall.
    #[inline(always)]
    pub fn add_group(
        &mut self,
        at: usize,
        sum: &[f32; BLOCK],
        lean: &[f32; BLOCK],
        gain: [f32; 2],
        width: [f32; 2],
    ) {
        let len = self.dry.len();
        let at = at % len;
        let mut put = |i: usize, sum: f32, lean: f32| {
            let (m, s) = (sum * gain[0], lean * gain[0] * width[0]);
            self.dry[i][0] += m - s;
            self.dry[i][1] += m + s;
            let (m, s) = (sum * gain[1], lean * gain[1] * width[1]);
            self.wet[i][0] += m - s;
            self.wet[i][1] += m + s;
        };
        if at + BLOCK <= len {
            for i in 0..BLOCK {
                put(at + i, sum[i], lean[i]);
            }
        } else {
            for i in 0..BLOCK {
                put((at + i) % len, sum[i], lean[i]);
            }
        }
    }
}
