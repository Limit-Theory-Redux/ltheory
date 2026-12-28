//! What can be said about a sound without hearing it: loudness, peaks, where its energy lies, how it begins
//! and ends, whether a loop shows its seam, and how much two sounds are alike.

use std::f64::consts::PI;

use super::cook::Cooked;
use super::dsp::{RATE, SAMPLE_RATE, filter_fixed};
use super::recipe::FilterKind;

/// Below this nothing is heard, in dB of full scale.
const SILENCE_DB: f32 = -100.0;
/// The window loudness is taken over, and the step it moves by, in samples: 0.4 s and 10 ms.
const WINDOW: usize = SAMPLE_RATE as usize * 2 / 5;
const STEP: usize = SAMPLE_RATE as usize / 100;

/// The bands energy is told apart by, in Hz.
pub const BANDS: [(&str, f32, f32); 5] = [
    ("sub", 20.0, 60.0),
    ("low", 60.0, 250.0),
    ("mid", 250.0, 2000.0),
    ("high", 2000.0, 6000.0),
    ("air", 6000.0, 20_000.0),
];

fn to_db(power: f64) -> f32 {
    if power <= 1e-10 {
        SILENCE_DB
    } else {
        10.0 * power.log10() as f32
    }
}

struct Biquad {
    b: [f64; 3],
    a: [f64; 2],
    x: [f64; 2],
    y: [f64; 2],
}

impl Biquad {
    fn new(b: [f64; 3], a: [f64; 2]) -> Self {
        Self {
            b,
            a,
            x: [0.0; 2],
            y: [0.0; 2],
        }
    }

    fn run(&mut self, x: f64) -> f64 {
        let y = self.b[0] * x + self.b[1] * self.x[0] + self.b[2] * self.x[1]
            - self.a[0] * self.y[0]
            - self.a[1] * self.y[1];
        self.x = [x, self.x[0]];
        self.y = [y, self.y[0]];
        y
    }
}

/// How the ear weighs a sound's power, sample by sample, both sides together (the K weighting of ITU-R
/// BS.1770, whose numbers hold for 48 kHz).
fn weighted(frames: &[[f32; 2]], looped: bool) -> Vec<f64> {
    let mut power = vec![0.0; frames.len()];
    for side in 0..2 {
        let mut head = Biquad::new(
            [1.53512485958697, -2.69169618940638, 1.19839281085285],
            [-1.69065929318241, 0.73248077421585],
        );
        let mut bass = Biquad::new([1.0, -2.0, 1.0], [-1.99004745483398, 0.99007225036621]);
        let turns = if looped { 2 } else { 1 };
        for turn in 0..turns {
            for (power, frame) in power.iter_mut().zip(frames) {
                let y = bass.run(head.run(frame[side] as f64));
                if turn + 1 == turns {
                    *power += y * y;
                }
            }
        }
    }
    power
}

/// The loudness of the loudest 0.4 s, in LUFS. What a sound is shorter by counts as silence.
pub fn loudness(frames: &[[f32; 2]], looped: bool) -> f32 {
    let power = weighted(frames, looped);
    let len = power.len();
    let mut sums = Vec::with_capacity(len + 1);
    let mut sum = 0.0;
    sums.push(0.0);
    for p in &power {
        sum += p;
        sums.push(sum);
    }
    let mean = if looped && len <= WINDOW {
        sum / len as f64
    } else {
        (0..len)
            .step_by(STEP)
            .map(|from| {
                let to = from + WINDOW;
                let round = if looped && to > len {
                    sums[to - len]
                } else {
                    0.0
                };
                (sums[to.min(len)] - sums[from] + round) / WINDOW as f64
            })
            .fold(0.0, f64::max)
    };
    to_db(mean) - 0.691
}

/// The highest value at and around every sample, between samples too (four times the rate).
pub fn true_peaks(frames: &[[f32; 2]], looped: bool) -> Vec<f32> {
    const REACH: isize = 8;
    let len = frames.len() as isize;
    // Three points between two samples, each a windowed sinc of its neighbours.
    let weights: Vec<Vec<f32>> = (1..4)
        .map(|part| {
            let shift = part as f64 / 4.0;
            (1 - REACH..=REACH)
                .map(|n| {
                    let x = n as f64 - shift;
                    let sinc = (PI * x).sin() / (PI * x);
                    let window = 0.5 + 0.5 * (PI * x / (REACH as f64 + 1.0)).cos();
                    (sinc * window) as f32
                })
                .collect()
        })
        .collect();
    let mut peaks: Vec<f32> = frames.iter().map(|f| f[0].abs().max(f[1].abs())).collect();
    let loudest = peaks.iter().fold(0.0f32, |max, p| max.max(*p));
    for i in 0..len {
        // Between quiet samples there is no peak that matters.
        let near = peaks[i as usize].max(peaks[((i + 1) % len) as usize]);
        if near < loudest * 0.5 {
            continue;
        }
        for weights in &weights {
            let mut sum = [0.0f32; 2];
            for (n, weight) in (1 - REACH..=REACH).zip(weights) {
                let at = i + n;
                let at = if looped { at.rem_euclid(len) } else { at };
                if (0..len).contains(&at) {
                    let frame = frames[at as usize];
                    sum[0] += frame[0] * weight;
                    sum[1] += frame[1] * weight;
                }
            }
            let between = sum[0].abs().max(sum[1].abs());
            peaks[i as usize] = peaks[i as usize].max(between);
        }
    }
    peaks
}

/// The power at each frequency of `samples`, whose number is a power of two.
fn spectrum(samples: Vec<f64>) -> Vec<f64> {
    let len = samples.len();
    let mut re = samples;
    let mut im = vec![0.0; len];
    let mut j = 0;
    for i in 1..len {
        let mut bit = len >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j |= bit;
        if i < j {
            re.swap(i, j);
        }
    }
    let mut size = 2;
    while size <= len {
        let angle = -2.0 * PI / size as f64;
        for from in (0..len).step_by(size) {
            for k in 0..size / 2 {
                let (sin, cos) = (angle * k as f64).sin_cos();
                let (a, b) = (from + k, from + k + size / 2);
                let x = re[b] * cos - im[b] * sin;
                let y = re[b] * sin + im[b] * cos;
                (re[b], im[b]) = (re[a] - x, im[a] - y);
                (re[a], im[a]) = (re[a] + x, im[a] + y);
            }
        }
        size *= 2;
    }
    (0..len / 2)
        .map(|i| re[i] * re[i] + im[i] * im[i])
        .collect()
}

const FFT: usize = 8192;

/// The mean power at each frequency (steps of [`SAMPLE_RATE`] / 8192 Hz) of a stretch of a sound, both sides
/// together.
pub fn mean_spectrum(frames: &[[f32; 2]]) -> Vec<f64> {
    let mut mean = vec![0.0; FFT / 2];
    let short = frames.len() <= FFT;
    let mut from = 0;
    loop {
        let part = &frames[from..frames.len().min(from + FFT)];
        for side in 0..2 {
            let mut samples: Vec<f64> = part.iter().map(|f| f[side] as f64).collect();
            // A short sound has its own beginning and end; a piece of a longer one gets soft edges.
            if !short {
                for (i, s) in samples.iter_mut().enumerate() {
                    *s *= 0.5 - 0.5 * (2.0 * PI * i as f64 / FFT as f64).cos();
                }
            }
            samples.resize(FFT, 0.0);
            for (mean, power) in mean.iter_mut().zip(spectrum(samples)) {
                *mean += power;
            }
        }
        from += FFT / 2;
        if from >= frames.len() || short {
            break;
        }
    }
    mean
}

fn band_power(spectrum: &[f64], low: f32, high: f32) -> f64 {
    let step = RATE as f32 / FFT as f32;
    let from = (low / step).ceil().max(1.0) as usize;
    let to = ((high / step).ceil() as usize).clamp(from + 1, spectrum.len());
    spectrum[from.min(to - 1)..to].iter().sum()
}

/// The strength of a sound every 5 ms, in dB.
pub fn envelope(frames: &[[f32; 2]]) -> Vec<f32> {
    frames
        .chunks(SAMPLE_RATE as usize / 200)
        .map(|chunk| {
            let sum: f64 = chunk
                .iter()
                .map(|f| (f[0] as f64).powi(2) + (f[1] as f64).powi(2))
                .sum();
            to_db(sum / (2 * chunk.len()) as f64)
        })
        .collect()
}

/// What a sound looks like to a comparison: how much energy lies in each of 24 bands from 40 Hz to 10 kHz
/// in its first 30 ms, the 120 ms after that, and the rest, in dB below its strongest.
pub fn print(frames: &[[f32; 2]]) -> Vec<f32> {
    let cuts = [0, 1440, 7200, frames.len()].map(|cut| cut.min(frames.len()));
    let mut print = Vec::with_capacity(72);
    for cut in cuts.windows(2) {
        if cut[0] == cut[1] {
            print.extend([SILENCE_DB; 24]);
            continue;
        }
        let spectrum = mean_spectrum(&frames[cut[0]..cut[1]]);
        print.extend((0..24).map(|band| {
            let edge = |n: usize| 40.0 * 250f32.powf(n as f32 / 24.0);
            to_db(band_power(&spectrum, edge(band), edge(band + 1)))
        }));
    }
    let top = print.iter().fold(f32::MIN, |max, db| max.max(*db));
    print.iter().map(|db| (db - top).max(-50.0)).collect()
}

/// How far two prints are apart, in dB on average.
pub fn difference(a: &[f32], b: &[f32]) -> f32 {
    let sum: f32 = a.iter().zip(b).map(|(a, b)| (a - b).powi(2)).sum();
    (sum / a.len().min(b.len()).max(1) as f32).sqrt()
}

#[derive(Debug, Clone)]
pub struct Report {
    pub seconds: f32,
    /// The loudest 0.4 s, in LUFS.
    pub loudness: f32,
    /// The highest point between samples, in dB of full scale.
    pub peak: f32,
    /// How far the highest point is above the loudest 5 ms, in dB.
    pub crest: f32,
    /// A constant offset, in dB of full scale.
    pub offset: f32,
    /// How strong the last 5 ms are, in dB of full scale (not of interest in a loop).
    pub end: f32,
    /// Milliseconds from the first sound to its strongest 5 ms.
    pub attack: f32,
    /// Seconds from the strongest 5 ms until it is 20 and 40 dB down for good.
    pub fall20: f32,
    pub fall40: f32,
    /// Share of the energy in each of [`BANDS`], in percent.
    pub bands: [f32; 5],
    /// Half of the energy lies below this, in Hz.
    pub middle: f32,
    /// The strongest third of an octave, in Hz.
    pub strongest: f32,
    /// Loudness lost on speakers without bass (nothing below 150 Hz), in dB.
    pub small_speaker: f32,
    /// Loudness lost when both sides play from one speaker, in dB.
    pub mono: f32,
    /// A loop's jump from its last sample to its first, in its usual largest step from one sample to the
    /// next. About 1 or less can't be heard.
    pub seam: f32,
    /// The change of strength across the seam, in the usual change between two neighbouring 20 ms.
    pub seam_level: f32,
}

impl Report {
    pub fn new(sound: &Cooked) -> Self {
        let frames = &sound.frames;
        let looped = sound.looped;
        let own = loudness(frames, looped);
        let peak = true_peaks(frames, looped)
            .iter()
            .fold(0.0f32, |max, p| max.max(*p));
        let peak = to_db((peak as f64).powi(2));

        let envelope = envelope(frames);
        let (top, strongest_part) =
            envelope
                .iter()
                .enumerate()
                .fold(
                    (0, f32::MIN),
                    |max, (i, db)| if *db > max.1 { (i, *db) } else { max },
                );
        let first = envelope
            .iter()
            .position(|db| *db > strongest_part - 40.0)
            .unwrap_or(0);
        let fall = |by: f32| {
            let last = envelope.iter().rposition(|db| *db > strongest_part - by);
            last.unwrap_or(top).saturating_sub(top) as f32 * 0.005
        };

        let spectrum = mean_spectrum(frames);
        let total = band_power(&spectrum, 20.0, 20_000.0).max(1e-12);
        let step = SAMPLE_RATE as f32 / FFT as f32;
        let mut sum = 0.0;
        let middle = spectrum
            .iter()
            .enumerate()
            .skip(1)
            .find(|(_, power)| {
                sum += **power;
                sum > total / 2.0
            })
            .map_or(0.0, |(i, _)| i as f32 * step);
        let third = |n: i32| 25.0 * 2f32.powf(n as f32 / 3.0);
        let strongest = (0..29)
            .map(|n| {
                (
                    third(n),
                    band_power(&spectrum, third(n) * 0.891, third(n) * 1.122),
                )
            })
            .fold(
                (0.0, 0.0),
                |max, band| if band.1 > max.1 { band } else { max },
            )
            .0;

        let without_bass = {
            let mut sides = [0, 1].map(|side| frames.iter().map(|f| f[side]).collect::<Vec<f32>>());
            for side in &mut sides {
                for q in [0.541, 1.307] {
                    filter_fixed(side, FilterKind::High, 150.0, q);
                }
            }
            let frames: Vec<[f32; 2]> = sides[0]
                .iter()
                .zip(&sides[1])
                .map(|(l, r)| [*l, *r])
                .collect();
            loudness(&frames, looped)
        };
        let from_one: Vec<[f32; 2]> = frames.iter().map(|f| [(f[0] + f[1]) / 2.0; 2]).collect();
        let offset = frames
            .iter()
            .fold([0.0f64; 2], |sum, f| {
                [sum[0] + f[0] as f64, sum[1] + f[1] as f64]
            })
            .map(|sum| (sum / frames.len() as f64).abs());

        let (seam, seam_level) = if looped { seams(frames) } else { (0.0, 0.0) };
        Self {
            seconds: sound.seconds(),
            loudness: own,
            peak,
            crest: peak - strongest_part,
            offset: to_db(offset[0].max(offset[1]).powi(2)),
            end: *envelope.last().unwrap_or(&SILENCE_DB),
            attack: (top.saturating_sub(first)) as f32 * 5.0,
            fall20: fall(20.0),
            fall40: fall(40.0),
            bands: BANDS
                .map(|(_, low, high)| (band_power(&spectrum, low, high) / total * 100.0) as f32),
            middle,
            strongest,
            small_speaker: own - without_bass,
            mono: own - loudness(&from_one, looped),
            seam,
            seam_level,
        }
    }

    /// What is broken about the sound, if anything is.
    pub fn faults(&self, looped: bool) -> Vec<String> {
        let mut faults = Vec::new();
        let mut check = |bad: bool, what: String| {
            if bad {
                faults.push(what);
            }
        };
        check(self.peak > -0.5, format!("peak {:.1} dB", self.peak));
        check(
            self.loudness < -40.0,
            format!("nearly silent: {:.1} LUFS", self.loudness),
        );
        check(self.offset > -50.0, format!("offset {:.0} dB", self.offset));
        check(
            self.mono > 4.0,
            format!("loses {:.1} dB in mono", self.mono),
        );
        if looped {
            check(
                self.seam > 1.5,
                format!("a click at the seam: {:.1}", self.seam),
            );
            check(
                self.seam_level > 3.0,
                format!("a step at the seam: {:.1}", self.seam_level),
            );
        } else {
            check(
                self.end > -60.0,
                format!("cut off at the end: {:.0} dB", self.end),
            );
        }
        faults
    }
}

/// The jump over a loop's seam and the change of strength across it, each in units of what is usual in it.
fn seams(frames: &[[f32; 2]]) -> (f32, f32) {
    let jump = |a: &[f32; 2], b: &[f32; 2]| (a[0] - b[0]).abs().max((a[1] - b[1]).abs());
    let mut steps: Vec<f32> = frames.windows(2).map(|f| jump(&f[0], &f[1])).collect();
    steps.sort_by(f32::total_cmp);
    let usual = steps[steps.len() * 99 / 100].max(1e-6);
    let seam = jump(&frames[frames.len() - 1], &frames[0]) / usual;

    let part = SAMPLE_RATE as usize / 50;
    let level = |frames: &[[f32; 2]]| {
        let sum: f64 = frames
            .iter()
            .map(|f| (f[0] as f64).powi(2) + (f[1] as f64).powi(2))
            .sum();
        to_db(sum / part as f64)
    };
    let levels: Vec<f32> = frames.chunks_exact(part).map(level).collect();
    let mut changes: Vec<f32> = levels.windows(2).map(|l| (l[0] - l[1]).abs()).collect();
    changes.sort_by(f32::total_cmp);
    let usual = changes
        .get(changes.len() * 9 / 10)
        .copied()
        .unwrap_or(1.0)
        .max(0.5);
    let across = (level(&frames[frames.len() - part..]) - level(&frames[..part])).abs();
    (seam, across / usual)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(hz: f64, gain: f64, seconds: f64) -> Cooked {
        let frames = (0..(seconds * RATE) as usize)
            .map(|i| [((i as f64 * hz / RATE * 2.0 * PI).sin() * gain) as f32; 2])
            .collect();
        Cooked {
            frames,
            looped: false,
        }
    }

    /// The recommendation's own example: a full 997 Hz sine on one side is -3.01 LUFS.
    #[test]
    fn a_full_sine_has_the_loudness_the_recommendation_gives() {
        let mut sound = sine(997.0, 1.0, 1.0);
        for frame in &mut sound.frames {
            frame[1] = 0.0;
        }
        let loudness = loudness(&sound.frames, false);
        assert!((loudness + 3.01).abs() < 0.1, "{loudness}");
    }

    #[test]
    fn a_peak_between_samples_is_found() {
        // A quarter of the rate, sampled 45 degrees off its tops.
        let frames: Vec<[f32; 2]> = (0..4800)
            .map(|i| [((i as f64 * 0.5 + 0.25) * PI).sin() as f32; 2])
            .collect();
        let highest = true_peaks(&frames, true)
            .iter()
            .fold(0.0f32, |m, p| m.max(*p));
        assert!((highest - 1.0).abs() < 0.03, "{highest}");
    }

    #[test]
    fn a_report_finds_the_pitch_and_the_half_of_the_energy() {
        let report = Report::new(&sine(400.0, 0.5, 1.0));
        assert_eq!(report.strongest, 400.0);
        assert!((report.middle - 400.0).abs() < 10.0, "{}", report.middle);
        assert!(report.bands[2] > 99.0);
    }

    #[test]
    fn a_cut_loop_shows_its_seam_and_a_whole_one_does_not() {
        let mut whole = sine(100.0, 0.5, 1.0);
        whole.looped = true;
        assert!(Report::new(&whole).seam <= 1.1);
        whole.frames.truncate(47_880);
        assert!(Report::new(&whole).seam > 5.0);
    }
}
