//! Strings, brass and low voices: groups of players who are never quite in tune or together.

use std::f32::consts::{LOG2_E, TAU};

use super::lanes::{LANES, Lanes, Noise, Saw, exp2, lanes, sine, tangent, tanh, wrap};
use super::mix::{BLOCK, Mix};
use crate::rng::Rng;

/// Where a throat or a body lets a sound through: how high in Hz, how much, and how narrow.
type Resonance = (f32, f32, f32);

/// How an instrument sounds.
#[derive(Clone, Copy)]
pub(crate) struct Players {
    pub count: usize,
    /// Seconds it takes to speak and to fall silent.
    pub rise: f32,
    pub release: f32,
    /// How dark it is when soft and how bright when loud, in Hz, and the seconds a stroke keeps its brightness (0: as
    /// long as it is played).
    pub low: f32,
    pub high: f32,
    pub bright: f32,
    /// How much of the string or the lips is heard beside the formants.
    pub direct: f32,
    pub formants: &'static [Resonance],
    /// How far a tone wavers.
    pub vibrato: f32,
    /// How far they are out of tune, in hundredths of a half step.
    pub spread: f32,
    /// How far from below a tone starts.
    pub scoop: f32,
    /// By how many seconds somebody may come late.
    pub late: f32,
    /// How much breath or bow there is.
    pub air: f32,
    pub wide: f32,
    /// How much goes into the hall.
    pub send: f32,
    pub drive: f32,
    /// Whether a tone grows and fades.
    pub swell: bool,
    pub gain: f32,
}

/// Low strings, digging in.
pub(crate) const DIGGING: Players = Players {
    count: 8,
    rise: 0.012,
    release: 0.09,
    low: 300.0,
    high: 6500.0,
    bright: 0.20,
    direct: 1.0,
    formants: &[],
    vibrato: 0.0,
    spread: 9.0,
    scoop: 0.004,
    late: 0.012,
    air: 0.07,
    wide: 0.6,
    send: 0.3,
    drive: 1.6,
    swell: false,
    gain: 0.6,
};
/// Low strings, long tones.
pub(crate) const DARK: Players = Players {
    count: 8,
    rise: 0.35,
    release: 0.40,
    low: 240.0,
    high: 3000.0,
    bright: 0.0,
    direct: 1.0,
    formants: &[],
    vibrato: 0.0035,
    spread: 11.0,
    scoop: 0.0,
    late: 0.08,
    air: 0.03,
    wide: 0.9,
    send: 0.55,
    drive: 1.2,
    swell: true,
    gain: 0.5,
};
pub(crate) const TROMBONES: Players = Players {
    count: 7,
    rise: 0.06,
    release: 0.14,
    low: 190.0,
    high: 5200.0,
    bright: 0.0,
    direct: 1.0,
    formants: &[],
    vibrato: 0.0012,
    spread: 8.0,
    scoop: 0.018,
    late: 0.018,
    air: 0.015,
    wide: 0.7,
    send: 0.5,
    drive: 2.6,
    swell: false,
    gain: 0.55,
};
/// A growl under the bass.
pub(crate) const GROWL: Players = Players {
    count: 4,
    rise: 0.02,
    release: 0.12,
    low: 100.0,
    high: 2600.0,
    bright: 0.5,
    direct: 1.0,
    formants: &[],
    vibrato: 0.0,
    spread: 13.0,
    scoop: 0.0,
    late: 0.0,
    air: 0.0,
    wide: 0.5,
    send: 0.12,
    drive: 4.0,
    swell: false,
    gain: 0.4,
};
/// Low voices of men.
pub(crate) const MONKS: Players = Players {
    count: 16,
    rise: 0.25,
    release: 0.45,
    low: 700.0,
    high: 2600.0,
    bright: 0.0,
    direct: 0.12,
    formants: &[(330.0, 1.2, 0.22), (620.0, 1.0, 0.18), (2300.0, 0.22, 0.12)],
    vibrato: 0.005,
    spread: 16.0,
    scoop: 0.01,
    late: 0.09,
    air: 0.03,
    wide: 1.0,
    send: 0.9,
    drive: 1.3,
    swell: true,
    gain: 0.7,
};

/// A filter that follows its cutoff at once, in every lane.
#[derive(Clone, Copy)]
struct Filter(Lanes, Lanes);

impl Filter {
    const STILL: Self = Self(Lanes::ZERO, Lanes::ZERO);

    /// What lies around the cutoff, and what lies below it. `g` is the cutoff, `a` is what follows from it and the
    /// width.
    #[inline(always)]
    fn run(&mut self, x: Lanes, g: Lanes, a: Lanes) -> (Lanes, Lanes) {
        let v1 = (g * (x - self.1) + self.0) * a;
        let v2 = g.mul_add(v1, self.1);
        self.0 = v1 * 2.0 - self.0;
        self.1 = v2 * 2.0 - self.1;
        (v1, v2)
    }
}

/// The filter's second number for a cutoff and a width.
#[inline(always)]
fn damping(g: Lanes, width: f32) -> Lanes {
    Lanes::all(1.0) / (g * (g + width) + 1.0)
}

/// What is left after `t` seconds of something that falls to about a third in `1 / speed` seconds.
#[inline(always)]
fn falls(t: Lanes, speed: f32) -> Lanes {
    exp2(t * (-speed * LOG2_E))
}

impl Players {
    /// All play a tone of `hz`, from the time `at` on for `len` seconds.
    pub fn play(&self, mix: &mut Mix, rng: &mut Rng, hz: f32, at: f64, len: f64, force: f64) {
        let start = mix.sample(at);
        for first in (0..self.count).step_by(LANES) {
            self.play_group(mix, rng, first, hz, start, len as f32, force as f32);
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn play_group(
        &self,
        mix: &mut Mix,
        rng: &mut Rng,
        first: usize,
        hz: f32,
        start: usize,
        len: f32,
        force: f32,
    ) {
        let rate = mix.rate;
        let there = (self.count - first).min(LANES);
        // From left to right, those beside each other out of tune in opposite ways.
        let side = lanes(|i| {
            if i < there && self.count > 1 {
                (first + i) as f32 / (self.count as f32 - 1.0) * 2.0 - 1.0
            } else {
                0.0
            }
        });
        let sides = side.to_array();
        let pan = side * self.wide;
        let late = lanes(|_| rng.unit32() * self.late);
        let tune = lanes(|i| {
            let way = if (first + i).is_multiple_of(2) {
                0.7
            } else {
                -0.7
            };
            ((sides[i] * way + 0.3 * rng.signed()) * self.spread / 1200.0).exp2() * hz / rate
        });
        let wave_step = lanes(|_| (5.0 + rng.unit32() * 1.4) * BLOCK as f32 / rate);
        let wave_from = lanes(|_| 0.15 + 0.2 * rng.unit32());
        let mut wave = lanes(|_| rng.unit32());
        let mut phase = lanes(|_| rng.unit32());
        let share = self.gain * force / (self.count as f32).sqrt();
        let gain = lanes(|i| {
            let own = 0.88 + 0.24 * rng.unit32();
            if i < there { share * own } else { 0.0 }
        });
        let mut noise = Noise::new(std::array::from_fn(|_| rng.noise()));
        let formants: Vec<(Lanes, Lanes, f32)> = self
            .formants
            .iter()
            .map(|(hz, amount, width)| {
                let g = tangent(lanes(|_| hz * (1.0 + 0.06 * rng.signed()) / rate));
                (g, damping(g, *width), width * amount)
            })
            .collect();

        let mut tone = Filter::STILL;
        let mut breath = Filter::STILL;
        let mut throat = [Filter::STILL; 3];
        let mut offset = Lanes::ZERO;
        let mut level = Lanes::ZERO;
        let breath_g = tangent(Lanes::all(3400.0 / rate));
        let breath_a = damping(breath_g, 1.0);
        // White noise is as loud at every rate, though half of it lies higher at twice the rate.
        let air = self.air * (rate / 48000.0).sqrt();
        let range = (self.high / self.low).log2();
        let darkest = self.low * (0.7 + hz / 700.0) / rate;
        let settle = 0.002 * 48000.0 / rate;

        let seconds = len + self.release * 6.0 + self.late;
        for block in 0..((seconds * rate) as usize).div_ceil(BLOCK) {
            let now = Lanes::all((block * BLOCK) as f32 / rate) - late;
            let t = now.max(0.0);
            let mut z = Lanes::all(1.0) - falls(t, 1.0 / self.rise);
            if self.swell {
                let x = (t / len).min(1.0);
                z = z * (sine(x * (x * 0.22 + 0.78) * 0.5) * 0.45 + 0.55);
            } else {
                z = z * (falls(t, 1.0 / 0.18) * 0.22 + 0.78);
            }
            z = z * falls((now - len).max(0.0), 1.0 / self.release);
            let shine = if self.bright > 0.0 {
                falls(t, 1.0 / self.bright) * 0.65 + 0.35
            } else {
                Lanes::all(1.0)
            };
            let open = (z * shine * force).min(1.1);
            let g = tangent((exp2(open * range) * darkest).min(0.4));
            let a = damping(g, 1.25);
            wave = wrap(wave + wave_step);
            let waver = ((now - wave_from) / 0.3).max(0.0).min(1.0) * sine(wave) * self.vibrato;
            let saw = Saw::new(tune * (waver - falls(t, 25.0) * self.scoop + 1.0));
            let breathes = (falls(t, 1.0 / 0.03) * 1.8 + 0.35) * air;
            let grows = (z - level) * (1.0 / BLOCK as f32);

            let (mut all, mut lean) = ([0.0; BLOCK], [0.0; BLOCK]);
            for i in 0..BLOCK {
                let (_, mut x) = tone.run(saw.next(&mut phase), g, a);
                if air > 0.0 {
                    x += breath.run(noise.next(), breath_g, breath_a).0 * breathes;
                }
                let mut y = x * self.direct;
                for (filter, (g, a, amount)) in throat.iter_mut().zip(&formants) {
                    y += filter.run(x, *g, *a).0 * *amount;
                }
                if self.drive > 1.0 {
                    y = tanh(y * self.drive) * (1.0 / self.drive.sqrt());
                }
                offset += (y - offset) * settle;
                level += grows;
                let y = (y - offset) * level * gain;
                all[i] = y.sum();
                lean[i] = (y * pan).sum();
            }
            mix.add_group(
                start + block * BLOCK,
                &all,
                &lean,
                [0.7, self.send],
                [1.0, 0.6],
            );
        }
    }
}

/// The lowest octave: a plain wave that a speaker can push, with a little edge so that small ones hint at it.
pub(crate) fn sub(mix: &mut Mix, hz: f32, at: f64, len: f64, force: f64) {
    let rate = mix.rate;
    let seconds = len as f32 + 0.06;
    let mut start = mix.sample(at);
    let mut phase = 0.0f32;
    for block in 0..((seconds * rate) as usize).div_ceil(BLOCK) {
        let mut all = [0.0; BLOCK];
        for (i, y) in all.iter_mut().enumerate() {
            let t = (block * BLOCK + i) as f32 / rate;
            phase = (phase + hz / rate).fract();
            let ends = ((seconds - t) / 0.06).clamp(0.0, 1.0);
            let level = (t / 0.006).min(1.0) * ends * (0.8 + 0.2 * (-t / 0.1).exp());
            *y = ((TAU * phase).sin() * 1.7).tanh() * level;
        }
        mix.add_group(
            start,
            &all,
            &[0.0; BLOCK],
            [force as f32 * 0.5, 0.0],
            [0.0, 0.0],
        );
        start += BLOCK;
    }
}
