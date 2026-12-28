//! What the drums, the instruments and a hall of stone answer to a sound.

use std::f32::consts::TAU;

use super::fft::{Fft, Spectrum};
use crate::rng::Rng;

/// Left and right.
pub(crate) type Stereo = [f32; 2];

/// Something that answers a sound, for each ear in its own way.
pub(crate) struct Space {
    fft: Fft,
    /// The answer of the left and of the right ear, as the transform sees it.
    ears: [Spectrum; 2],
    /// Samples of sound that fit into one turn.
    hop: usize,
}

impl Space {
    fn new(answer: &[Stereo]) -> Self {
        // Long enough that most of a turn is sound rather than its echo.
        let len = (answer.len() * 5 / 2).next_power_of_two();
        let fft = Fft::new(len);
        let mut spare = Spectrum::zero(len);
        let ears = [0, 1].map(|ear| {
            let mut x = Spectrum::zero(len);
            for (to, from) in x.re.iter_mut().zip(answer) {
                *to = from[ear] / len as f32;
            }
            fft.run(&mut x, &mut spare);
            x
        });
        Self {
            hop: len - answer.len() + 1,
            fft,
            ears,
        }
    }

    /// The answer to a sound that goes round and round: what rings on past its end comes in at its start.
    pub fn answer(&self, sound: &[Stereo]) -> Vec<Stereo> {
        let len = self.fft.len();
        let mut out = vec![[0.0; 2]; sound.len()];
        let (mut x, mut spare) = (Spectrum::zero(len), Spectrum::zero(len));
        for (block, part) in sound.chunks(self.hop).enumerate() {
            // Both ears go through one transform, as its real and its imaginary part.
            for (i, frame) in part.iter().enumerate() {
                (x.re[i], x.im[i]) = (frame[0], frame[1]);
            }
            x.re[part.len()..].fill(0.0);
            x.im[part.len()..].fill(0.0);
            self.fft.run(&mut x, &mut spare);
            self.apply(&x, &mut spare);
            std::mem::swap(&mut x, &mut spare);
            self.fft.back(&mut x, &mut spare);

            let mut at = block * self.hop;
            let mut done = 0;
            while done < len {
                let count = (len - done).min(sound.len() - at);
                let from = x.re[done..done + count]
                    .iter()
                    .zip(&x.im[done..done + count]);
                for (to, (left, right)) in out[at..at + count].iter_mut().zip(from) {
                    to[0] += left;
                    to[1] += right;
                }
                done += count;
                at = 0;
            }
        }
        out
    }

    /// Takes the ears apart, lets each have its answer, and puts them together again.
    fn apply(&self, x: &Spectrum, y: &mut Spectrum) {
        let len = x.re.len();
        let [left, right] = &self.ears;
        for k in 0..=len / 2 {
            let m = (len - k) % len;
            let (a, b, c, d) = (x.re[k], x.im[k], x.re[m], x.im[m]);
            let (lr, li) = ((a + c) * 0.5, (b - d) * 0.5);
            let (rr, ri) = ((b + d) * 0.5, (c - a) * 0.5);
            let (hr, hi) = (left.re[k], left.im[k]);
            let (lr, li) = (lr * hr - li * hi, lr * hi + li * hr);
            let (hr, hi) = (right.re[k], right.im[k]);
            let (rr, ri) = (rr * hr - ri * hi, rr * hi + ri * hr);
            (y.re[k], y.im[k]) = (lr - ri, li + rr);
            (y.re[m], y.im[m]) = (lr + ri, rr - li);
        }
    }

    /// A large hall of stone: single echoes from the walls, then a dense tail whose top dies first. `seconds` until it
    /// has fallen silent.
    pub fn hall(seconds: f32, rate: f32) -> Self {
        let mut rng = Rng::new(4711);
        let mut answer = vec![[0.0; 2]; (seconds * 1.05 * rate) as usize];
        for ear in 0..2 {
            let (mut first, mut second, mut slow) = (0.0, 0.0, 0.0);
            let below = 1.0 - (-0.006 * 48000.0 / rate).exp();
            for (i, frame) in answer.iter_mut().enumerate() {
                let t = i as f32 / rate;
                let cut = 260.0 + 6500.0 * (-t / (0.16 * seconds)).exp();
                let k = 1.0 - (-TAU * cut / rate).exp();
                first += k * (rng.signed() - first);
                second += k * (first - second);
                slow += below * (second - slow);
                let comes = ((t - 0.012) / 0.07).clamp(0.0, 1.0);
                frame[ear] = (second - slow) * comes * (-6.9 * t / seconds).exp() / k.sqrt() * 0.05;
            }
            for _ in 0..16 {
                let t = 0.011 + 0.085 * rng.unit32();
                let sign = if rng.chance(0.5) { 1.0 } else { -1.0 };
                let gain = 0.35 * (1.0 - t * 7.0) * sign * 0.14;
                let at = (t * rate) as usize;
                for j in 0..(0.0008 * rate) as usize {
                    answer[at + j][ear] += gain * (-(j as f32) / rate / 0.000_19).exp();
                }
            }
        }
        // As loud as the sound itself, whatever the rate.
        let power: f32 = answer.iter().map(|frame| frame[0] * frame[0]).sum();
        let gain = (48000.0 / rate / power).sqrt();
        for frame in &mut answer {
            *frame = frame.map(|x| x * gain);
        }
        Self::new(&answer)
    }

    /// What wood, brass or a shell adds: some fifty uneven resonances of its own, a little different for each ear.
    pub fn body(body: &Body, rate: f32) -> Self {
        const TONES: usize = 52;
        let mut rng = Rng::new(body.seed);
        let mut answer = vec![[0.0; 2]; (0.16 * rate) as usize];
        answer[0] = [body.direct; 2];
        for i in 0..TONES {
            let hz =
                body.low * (body.high / body.low).powf((i as f32 + rng.unit32()) / TONES as f32);
            let far = (hz / body.peak).log2();
            let strong = (0.35 + 0.9 * rng.unit32() * rng.unit32()) * (-far * far / 5.0).exp();
            let gain = if rng.chance(0.5) { strong } else { -strong };
            let ring = body.ring * (200.0 / hz).powf(0.55) * (0.6 + 0.8 * rng.unit32());
            let turn = TAU * hz / rate;
            for ear in 0..2 {
                let phase = rng.unit32() * 0.4;
                let gain = gain * (0.7 + 0.6 * rng.unit32()) * turn * 0.9;
                for (j, frame) in answer.iter_mut().enumerate() {
                    let level = (-(j as f32) / rate / ring).exp();
                    if level < 0.001 {
                        break;
                    }
                    frame[ear] += (turn * j as f32 + phase).sin() * level * gain;
                }
            }
        }
        // It ends softly where it is cut off.
        let fade = (0.01 * rate) as usize;
        let len = answer.len();
        for (i, frame) in answer[len - fade..].iter_mut().enumerate() {
            *frame = frame.map(|x| x * (1.0 - i as f32 / fade as f32));
        }
        Self::new(&answer)
    }
}

/// What rings along with an instrument.
pub(crate) struct Body {
    pub seed: u64,
    /// Where its resonances begin and end, and where they are strongest, in Hz.
    pub low: f32,
    pub high: f32,
    pub peak: f32,
    /// How long one of 200 Hz rings, in seconds.
    pub ring: f32,
    /// How much of the sound comes straight through.
    pub direct: f32,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_rings_past_the_end_comes_in_at_the_start() {
        let mut answer = vec![[0.0; 2]; 40];
        (answer[3], answer[39]) = ([1.0, 0.0], [0.5, 2.0]);
        let space = Space::new(&answer);
        let mut sound = vec![[0.0; 2]; 300];
        (sound[0], sound[290]) = ([1.0, 0.0], [2.0, 3.0]);
        let mut expected = vec![[0.0; 2]; 300];
        for (i, x) in sound.iter().enumerate() {
            for (j, h) in answer.iter().enumerate() {
                let to = &mut expected[(i + j) % 300];
                *to = [to[0] + x[0] * h[0], to[1] + x[1] * h[1]];
            }
        }
        for (i, (x, y)) in space.answer(&sound).iter().zip(&expected).enumerate() {
            assert!(
                (x[0] - y[0]).abs() < 1e-4 && (x[1] - y[1]).abs() < 1e-4,
                "{i}: {x:?} {y:?}"
            );
        }
    }
}
