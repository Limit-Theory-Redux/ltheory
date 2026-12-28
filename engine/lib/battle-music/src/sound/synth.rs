//! Dark synthesizers: saws and a hollow wave below them, driven into a filter that slowly opens.

use std::f32::consts::{LOG2_E, TAU};

use super::lanes::{Lanes, Saw, exp2, lanes, sine, tanh, wrap};
use super::mix::{BLOCK, Mix};
use crate::rng::Rng;

#[derive(Clone, Copy)]
pub(crate) struct Synth {
    pub saws: usize,
    /// How far they are out of tune, in hundredths of a half step.
    pub spread: f32,
    /// How much there is of the hollow wave an octave below.
    pub hollow: f32,
    /// Where the filter starts and how far it opens, in Hz; the seconds it takes to open and to close again.
    pub from: f32,
    pub to: f32,
    pub opens: f32,
    pub closes: f32,
    pub resonance: f32,
    pub drive: f32,
    /// Seconds it takes to speak and to fall silent.
    pub rise: f32,
    pub release: f32,
    pub sway: Sway,
    pub wide: f32,
    /// How much goes into the hall.
    pub send: f32,
    pub gain: f32,
}

/// How the filter opens and closes while a tone lasts, and how far.
#[derive(Clone, Copy)]
pub(crate) enum Sway {
    Still,
    /// Twice in a tone, from its start.
    WithTone(f32),
    /// So many times a second, each tone from somewhere else.
    Slowly(f32, f32),
}

/// The bass that drives on.
pub(crate) const PULSE: Synth = Synth {
    saws: 3,
    spread: 9.0,
    hollow: 0.7,
    from: 110.0,
    to: 1500.0,
    opens: 0.002,
    closes: 0.11,
    resonance: 0.42,
    drive: 2.8,
    rise: 0.002,
    release: 0.05,
    sway: Sway::Still,
    wide: 0.25,
    send: 0.08,
    gain: 0.55,
};
/// A growl that never ends.
pub(crate) const DRONE: Synth = Synth {
    saws: 5,
    spread: 14.0,
    hollow: 0.6,
    from: 130.0,
    to: 420.0,
    opens: 0.4,
    closes: 60.0,
    resonance: 0.35,
    drive: 3.2,
    rise: 0.15,
    release: 0.25,
    sway: Sway::WithTone(0.75),
    wide: 0.6,
    send: 0.2,
    gain: 0.4,
};
/// Short and nervous.
pub(crate) const TICK: Synth = Synth {
    saws: 3,
    spread: 10.0,
    hollow: 0.3,
    from: 220.0,
    to: 2600.0,
    opens: 0.002,
    closes: 0.07,
    resonance: 0.55,
    drive: 2.0,
    rise: 0.002,
    release: 0.05,
    sway: Sway::Still,
    wide: 0.8,
    send: 0.35,
    gain: 0.45,
};
/// Chords like a fog.
pub(crate) const HAZE: Synth = Synth {
    saws: 7,
    spread: 19.0,
    hollow: 0.0,
    from: 240.0,
    to: 1000.0,
    opens: 1.2,
    closes: 40.0,
    resonance: 0.25,
    drive: 1.6,
    rise: 0.5,
    release: 0.5,
    sway: Sway::Slowly(0.21, 0.4),
    wide: 1.0,
    send: 0.6,
    gain: 0.4,
};
/// What sings the tune.
pub(crate) const VOICE: Synth = Synth {
    saws: 5,
    spread: 13.0,
    hollow: 0.35,
    from: 260.0,
    to: 1900.0,
    opens: 0.05,
    closes: 1.4,
    resonance: 0.3,
    drive: 2.4,
    rise: 0.02,
    release: 0.16,
    sway: Sway::Slowly(0.33, 0.2),
    wide: 0.7,
    send: 0.5,
    gain: 0.42,
};
/// Heavy blasts.
pub(crate) const BLAST: Synth = Synth {
    saws: 8,
    spread: 21.0,
    hollow: 0.5,
    from: 120.0,
    to: 2600.0,
    opens: 0.10,
    closes: 1.1,
    resonance: 0.3,
    drive: 4.5,
    rise: 0.012,
    release: 0.4,
    sway: Sway::Still,
    wide: 0.9,
    send: 0.6,
    gain: 0.45,
};

/// Tones that are worked out at once. Two of their saws share the lanes: the first saw of every tone, then the second.
const TONES: usize = 4;
/// The most pairs of saws.
const PAIRS: usize = 4;
/// Samples between two looks at where the filter stands.
const STEP: usize = BLOCK / 2;

/// A tone for a synthesizer.
#[derive(Clone, Copy)]
pub(crate) struct Played {
    pub hz: f32,
    /// When it starts and how long it is, in seconds.
    pub at: f64,
    pub len: f64,
    pub force: f64,
    /// How far the filter may open, as a share.
    pub open: f64,
}

/// What is left after `t` seconds of something that falls to about a third in so many seconds.
#[inline(always)]
fn falls(t: Lanes, seconds: f32) -> Lanes {
    exp2(t * (-LOG2_E / seconds))
}

impl Synth {
    pub fn play(&self, mix: &mut Mix, rng: &mut Rng, tones: &[Played]) {
        for tones in tones.chunks(TONES) {
            self.play_some(mix, rng, tones);
        }
    }

    fn play_some(&self, mix: &mut Mix, rng: &mut Rng, tones: &[Played]) {
        let rate = mix.rate;
        // The same for both saws of a tone, and for both ears.
        let of = |f: &dyn Fn(&Played) -> f64| {
            lanes(|i| tones.get(i % TONES).map_or(0.0, |tone| f(tone) as f32))
        };
        let hz = of(&|tone| tone.hz as f64).max(1.0);
        let len = of(&|tone| tone.len);
        let force = of(&|tone| tone.force);
        let open = of(&|tone| tone.open);
        let starts: Vec<usize> = tones.iter().map(|tone| mix.sample(tone.at)).collect();

        let pairs = self.saws.div_ceil(2);
        let which = |pair: usize, i: usize| pair * 2 + i / TONES;
        let place = |saw: usize| saw as f32 / (self.saws as f32 - 1.0) * 2.0 - 1.0;
        let share = self.drive / (self.saws as f32).sqrt();
        let mut own = [Pair::default(); PAIRS];
        for (p, pair) in own.iter_mut().enumerate().take(pairs) {
            pair.gain = lanes(|i| if which(p, i) < self.saws { share } else { 0.0 });
            pair.cents = lanes(|i| place(which(p, i)) * self.spread);
            pair.pan = lanes(|i| {
                let saw = which(p, i);
                let way = if saw.is_multiple_of(2) { 1.0 } else { -1.0 };
                place(saw) * self.wide * way
            });
            // Every saw drifts a little, each in its own time.
            pair.drift_step = lanes(|_| (0.13 + 0.5 * rng.unit32()) * STEP as f32 / rate);
            pair.drift = lanes(|_| rng.unit32());
            pair.phase = lanes(|_| rng.unit32());
        }
        // The hollow wave is two saws half a turn apart.
        let below: [f32; TONES] = std::array::from_fn(|_| rng.unit32());
        let mut below = lanes(|i| below[i % TONES]);
        let below_saw = Saw::new(hz * (0.5 / rate));
        // (Its lanes hold every tone twice.)
        let hollow = 0.25 * self.hollow * self.drive;
        let (sway_rate, sway_from, sway) = match self.sway {
            Sway::Still => (Lanes::ZERO, Lanes::ZERO, 0.0),
            Sway::WithTone(far) => (Lanes::all(2.0) / len.max(0.1), Lanes::ZERO, far),
            Sway::Slowly(rate, far) => {
                let from: [f32; TONES] = std::array::from_fn(|_| rng.unit32());
                (Lanes::all(rate), lanes(|i| from[i % TONES]), far)
            }
        };

        // Four soft filters in a row, the last fed back into the first.
        let mut ladder = [Lanes::ZERO; 4];
        let back = 3.6 * self.resonance;
        let loud = (1.0 + 1.6 * self.resonance) * 1.5;
        let range = (open * (self.to / self.from)).max(1.0).log2();
        let lowest = (hz / 160.0 + 0.6).min(1.8) * self.from;
        // At half the rate the filters go two steps a sample, so that they sound the same.
        let steps = (48000.0 / rate).round() as usize;
        let gain = force * self.gain;
        let mut level = Lanes::ZERO;

        let longest = tones.iter().map(|tone| tone.len as f32).fold(0.0, f32::max);
        let seconds = longest + self.release * 5.0;
        for block in 0..((seconds * rate) as usize).div_ceil(BLOCK) {
            let mut out = [Lanes::ZERO; BLOCK];
            for part in 0..BLOCK / STEP {
                let t = Lanes::all((block * BLOCK + part * STEP) as f32 / rate);
                let saws = own.map(|pair| {
                    let cents = pair.cents + sine(pair.drift) * 3.5;
                    Saw::new(exp2(cents * (1.0 / 1200.0)) * hz * (1.0 / rate))
                });
                for pair in &mut own[..pairs] {
                    pair.drift = wrap(pair.drift + pair.drift_step);
                }
                let closing = (t - 3.0 * self.opens).max(0.0);
                let env = (Lanes::all(1.0) - falls(t, self.opens))
                    * falls(closing, self.closes)
                    * (force * 0.45 + 0.55);
                let turn = (sway_rate * t + sway_from + 0.25).fraction();
                let cut =
                    lowest * exp2(range * env) * (sine(turn) * -0.5 * sway + 0.5 * sway + 1.0);
                let cut = cut.min(12000.0);
                let g = Lanes::all(1.0) - exp2(cut * (-TAU * LOG2_E / 48000.0));
                let over = (t - len).max(0.0);
                let to = (Lanes::all(1.0) - falls(t, self.rise)) * falls(over, self.release);
                let grows = (to - level) * (1.0 / STEP as f32);

                for out in &mut out[part * STEP..(part + 1) * STEP] {
                    let (mut all, mut lean) = (Lanes::ZERO, Lanes::ZERO);
                    for (pair, saw) in own[..pairs].iter_mut().zip(&saws) {
                        let y = saw.next(&mut pair.phase) * pair.gain;
                        all += y;
                        lean = y.mul_add(pair.pan, lean);
                    }
                    if self.hollow > 0.0 {
                        let wave = below_saw.next(&mut below);
                        let half = below_saw.at(wrap(below + 0.5));
                        all += (wave - half) * hollow;
                    }
                    let (all, lean) = (all.halves(), lean.halves());
                    let x = Lanes::join(all - lean, all + lean) * 0.8;
                    for _ in 0..steps {
                        let mut w = tanh(x - ladder[3] * (back * 0.8));
                        for stage in &mut ladder {
                            *stage = g.mul_add(w - *stage, *stage);
                            w = *stage;
                        }
                    }
                    level += grows;
                    *out = tanh(ladder[3] * loud) * level * gain;
                }
            }
            let out = out.map(Lanes::to_array);
            for (i, start) in starts.iter().enumerate() {
                let all = out.map(|x| (x[i] + x[i + TONES]) * 0.5);
                let lean = out.map(|x| (x[i + TONES] - x[i]) * 0.5);
                mix.add_group(
                    start + block * BLOCK,
                    &all,
                    &lean,
                    [1.0, self.send],
                    [1.0, 1.0],
                );
            }
        }
    }
}

/// Two saws of every tone.
#[derive(Clone, Copy, Default)]
struct Pair {
    phase: Lanes,
    drift: Lanes,
    drift_step: Lanes,
    cents: Lanes,
    pan: Lanes,
    gain: Lanes,
}
