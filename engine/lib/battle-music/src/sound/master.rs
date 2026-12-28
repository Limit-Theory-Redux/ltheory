//! What makes a part finished: its colour, its loudness, and nothing over full scale. All of it goes round and round
//! with the part, so that nothing is heard where the end meets the start.

use std::f64::consts::PI;

use super::space::Stereo;

/// A filter over a part.
#[derive(Clone, Copy)]
pub(crate) enum Tone {
    /// Takes away what lies below.
    Above(f64),
    /// Lifts or lowers what lies around a frequency: how wide (less is wider), and by how many dB.
    Around(f64, f64, f64),
    /// Lifts or lowers what lies above, by so many dB.
    Top(f64, f64),
}

/// Keeps loud strokes from standing out too much, and lifts all in return.
#[derive(Clone, Copy)]
pub(crate) struct Squeeze {
    /// From how loud on, as a share of full scale, and to which part of what is over it.
    pub over: f64,
    pub ratio: f64,
    /// Seconds it takes to act and to let go.
    pub attack: f64,
    pub release: f64,
    pub lift: f64,
}

/// The highest a part gets, as a share of full scale.
const CEILING: f32 = 0.9;

struct Section {
    b: [f64; 3],
    a: [f64; 2],
    held: [[f64; 2]; 2],
}

impl Section {
    fn new(b: [f64; 3], a: [f64; 3]) -> Self {
        Self {
            b: b.map(|x| x / a[0]),
            a: [a[1] / a[0], a[2] / a[0]],
            held: [[0.0; 2]; 2],
        }
    }

    fn of(tone: Tone, rate: f64) -> Self {
        let turn = |hz: f64| (2.0 * PI * hz / rate).sin_cos();
        match tone {
            Tone::Above(hz) => {
                let (sin, cos) = turn(hz);
                let alpha = sin / (2.0 * 0.707);
                Self::new(
                    [(1.0 + cos) / 2.0, -1.0 - cos, (1.0 + cos) / 2.0],
                    [1.0 + alpha, -2.0 * cos, 1.0 - alpha],
                )
            }
            Tone::Around(hz, q, db) => {
                let (sin, cos) = turn(hz);
                let (alpha, a) = (sin / (2.0 * q), 10f64.powf(db / 40.0));
                Self::new(
                    [1.0 + alpha * a, -2.0 * cos, 1.0 - alpha * a],
                    [1.0 + alpha / a, -2.0 * cos, 1.0 - alpha / a],
                )
            }
            Tone::Top(hz, db) => {
                let (sin, cos) = turn(hz);
                let a = 10f64.powf(db / 40.0);
                let slope = 2.0 * a.sqrt() * sin;
                let (up, down) = (a + 1.0, a - 1.0);
                Self::new(
                    [
                        a * (up + down * cos + slope),
                        -2.0 * a * (down + up * cos),
                        a * (up + down * cos - slope),
                    ],
                    [
                        up - down * cos + slope,
                        2.0 * (down - up * cos),
                        up - down * cos - slope,
                    ],
                )
            }
        }
    }

    #[inline(always)]
    fn run(&mut self, x: [f64; 2]) -> [f64; 2] {
        let mut out = [0.0; 2];
        for ear in 0..2 {
            let y = x[ear] * self.b[0] + self.held[0][ear];
            self.held[0][ear] = x[ear] * self.b[1] - y * self.a[0] + self.held[1][ear];
            self.held[1][ear] = x[ear] * self.b[2] - y * self.a[1];
            out[ear] = y;
        }
        out
    }
}

fn run_all(sections: &mut [Section], frame: &Stereo) -> [f64; 2] {
    let mut x = [frame[0] as f64, frame[1] as f64];
    for section in sections {
        x = section.run(x);
    }
    x
}

/// Colours a part. Filters have forgotten how they began by the time the part starts.
pub(crate) fn colour(sound: &mut [Stereo], rate: f32, tones: &[Tone]) {
    let mut sections: Vec<Section> = tones
        .iter()
        .map(|tone| Section::of(*tone, rate as f64))
        .collect();
    let before = sound.len().saturating_sub((rate * 0.3) as usize);
    for frame in &sound[before..] {
        run_all(&mut sections, frame);
    }
    for frame in sound {
        *frame = run_all(&mut sections, frame).map(|x| x as f32);
    }
}

/// Turns loud strokes down, softly from 3 dB below where it starts to 3 dB above.
pub(crate) fn squeeze(sound: &mut [Stereo], rate: f32, how: &Squeeze) {
    /// Samples between two looks at the gain.
    const STEP: usize = 16;
    let speed = |seconds: f64| (4.0 / (seconds * rate as f64)).min(1.0) as f32;
    let (attack, release) = (speed(how.attack), speed(how.release));
    let over = how.over.ln() as f32;
    let knee = 2.828_43f32.ln() / 2.0;
    let slope = (1.0 / how.ratio) as f32 - 1.0;
    let mut power = 0.0f32;
    let mut follow = |part: &[Stereo]| {
        for [left, right] in part {
            let now = (left.abs() + right.abs()) * 0.5;
            let now = now * now;
            power += (now - power) * if now > power { attack } else { release };
        }
        let above = power.max(1e-12).ln() * 0.5 - over;
        let turned = if above <= -knee {
            0.0
        } else if above >= knee {
            above * slope
        } else {
            (above + knee).powi(2) / (4.0 * knee) * slope
        };
        turned.exp() * how.lift as f32
    };
    let before = sound.len().saturating_sub(rate as usize) / STEP * STEP;
    let mut gain = how.lift as f32;
    for part in sound[before..].chunks(STEP) {
        gain = follow(part);
    }
    for part in sound.chunks_mut(STEP) {
        let next = follow(part);
        let step = (next - gain) / STEP as f32;
        for frame in part {
            gain += step;
            *frame = frame.map(|x| x * gain);
        }
    }
}

/// How loud a part is as heard over its whole length, silence left out, in dB below full scale (ITU-R BS.1770).
pub(crate) fn loudness(sound: &[Stereo], rate: f32) -> f32 {
    let rate = rate as f64;
    let q = 0.707_175_236_955_419_6;
    let k = (PI * 1_681.974_450_955_533 / rate).tan();
    let high = 10f64.powf(3.999_843_853_973_347 / 20.0);
    let band = high.powf(0.499_666_774_154_541_6);
    let head = Section::new(
        [
            high + band * k / q + k * k,
            2.0 * (k * k - high),
            high - band * k / q + k * k,
        ],
        [
            1.0 + k / q + k * k,
            2.0 * (k * k - 1.0),
            1.0 - k / q + k * k,
        ],
    );
    let q = 0.500_327_037_323_877_3;
    let k = (PI * 38.135_470_876_024_44 / rate).tan();
    let scale = 1.0 + k / q + k * k;
    let low = Section::new(
        [scale, -2.0 * scale, scale],
        [scale, 2.0 * (k * k - 1.0), 1.0 - k / q + k * k],
    );
    let mut sections = [head, low];

    // A tenth of a second each; four of them are one look.
    let tenths: Vec<f64> = sound
        .chunks((rate * 0.1) as usize)
        .map(|part| {
            let sum: f64 = part
                .iter()
                .map(|frame| {
                    let [left, right] = run_all(&mut sections, frame);
                    left * left + right * right
                })
                .sum();
            sum / part.len() as f64
        })
        .collect();
    let looks: Vec<f64> = tenths
        .windows(4)
        .map(|four| four.iter().sum::<f64>() / 4.0)
        .collect();
    let mean = |floor: f64| {
        let loud = || looks.iter().filter(|power| **power > floor);
        loud().sum::<f64>() / loud().count().max(1) as f64
    };
    let floor = 10f64.powf((-70.0 + 0.691) / 10.0);
    let power = mean((mean(floor) * 0.1).max(floor));
    (-0.691 + 10.0 * power.max(1e-12).log10()) as f32
}

/// Makes a part so many times as loud, and turns it down around peaks that would be over the ceiling.
pub(crate) fn finish(sound: &mut [Stereo], rate: f32, gain: f32) {
    let step = (rate / 1000.0) as usize;
    let mut needed: Vec<f32> = sound
        .chunks(step)
        .map(|part| {
            let peak = part.iter().flatten().fold(0.0f32, |a, x| a.max(x.abs())) * gain;
            if peak > CEILING { CEILING / peak } else { 1.0 }
        })
        .collect();
    // It comes back up over some 80 thousandths of a second, also from the end to the start.
    let count = needed.len();
    let mut now = 1.0f32;
    for i in 0..2 * count {
        now = needed[i % count].min(now + (1.0 - now) * 0.0125);
        needed[i % count] = now;
    }
    // Between two steps the gain is that of the one that needs more.
    let edge = |i: usize| needed[i % count].min(needed[(i + count - 1) % count]);
    for (i, part) in sound.chunks_mut(step).enumerate() {
        let (from, to) = (edge(i), edge(i + 1));
        let len = part.len() as f32;
        for (j, frame) in part.iter_mut().enumerate() {
            let turn = gain * (from + (to - from) * j as f32 / len);
            *frame = frame.map(|x| x * turn);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::f32::consts::TAU;

    use super::*;

    fn sine(hz: f32, gain: f32, rate: f32) -> Vec<Stereo> {
        (0..(rate * 3.0) as usize)
            .map(|i| [(TAU * hz * i as f32 / rate).sin() * gain; 2])
            .collect()
    }

    fn level(sound: &[Stereo]) -> f32 {
        let power: f32 = sound.iter().map(|x| x[0] * x[0]).sum();
        10.0 * (2.0 * power / sound.len() as f32).log10()
    }

    #[test]
    fn loudness_is_that_of_the_recommendation() {
        // A sine of 997 Hz in both ears at -23 dB is as loud as that at every rate.
        for rate in [24000.0, 48000.0] {
            let sound = sine(997.0, 10f32.powf(-23.0 / 20.0), rate);
            assert!((loudness(&sound, rate) + 23.0).abs() < 0.1);
        }
    }

    #[test]
    fn tones_change_what_they_name() {
        let changed = |hz: f32, tone: Tone| {
            let mut sound = sine(hz, 0.5, 48000.0);
            let before = level(&sound);
            colour(&mut sound, 48000.0, &[tone]);
            level(&sound) - before
        };
        assert!((changed(1000.0, Tone::Around(1000.0, 1.0, 4.0)) - 4.0).abs() < 0.1);
        assert!(changed(8000.0, Tone::Around(1000.0, 1.0, 4.0)).abs() < 0.3);
        assert!((changed(12000.0, Tone::Top(3500.0, 3.0)) - 3.0).abs() < 0.3);
        assert!(changed(200.0, Tone::Top(3500.0, 3.0)).abs() < 0.1);
        assert!(changed(20.0, Tone::Above(80.0)) < -20.0);
    }

    #[test]
    fn a_part_stays_below_the_ceiling() {
        let mut sound = sine(100.0, 0.2, 48000.0);
        for frame in &mut sound[70_000..71_000] {
            *frame = frame.map(|x| x * 5.0);
        }
        let quiet = sound[1000];
        finish(&mut sound, 48000.0, 1.5);
        let peak = sound.iter().flatten().fold(0.0f32, |a, x| a.max(x.abs()));
        assert!(peak <= CEILING + 1e-4 && peak > CEILING * 0.8, "{peak}");
        assert!((sound[1000][0] - quiet[0] * 1.5).abs() < 1e-3);
    }

    #[test]
    fn loud_strokes_are_turned_down_and_quiet_ones_are_not() {
        let how = Squeeze {
            over: 0.2,
            ratio: 2.0,
            attack: 0.02,
            release: 0.1,
            lift: 1.0,
        };
        let changed = |gain: f32| {
            let mut sound = sine(400.0, gain, 48000.0);
            let before = level(&sound);
            squeeze(&mut sound, 48000.0, &how);
            level(&sound) - before
        };
        assert!(changed(0.05).abs() < 0.1);
        assert!(changed(0.9) < -3.0);
    }
}
