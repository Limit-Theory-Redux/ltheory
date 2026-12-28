//! War drums as struck skins, a bar of iron and a great gong.

use std::f32::consts::TAU;

use super::lanes::{LANES, lanes, tanh};
use super::mix::{BLOCK, Mix, Place};
use crate::rng::Rng;

/// The rate strokes are made at.
const RATE: f32 = 48000.0;
/// How hard strokes are struck, and how many there are of each.
const FORCES: [f32; 4] = [0.35, 0.55, 0.78, 1.0];
const TAKES: usize = 9;

/// A drum, and how many play it.
#[derive(Clone, Copy)]
pub(crate) struct Skin {
    /// Its lowest tone, and how long that rings.
    pub hz: f32,
    pub ring: f32,
    /// How far a hard stroke stretches it.
    pub bend: f32,
    /// How long the stick stays on it, in seconds, and how loud it slaps.
    pub stick: f32,
    pub slap: f32,
    /// How much sooner its higher tones die.
    pub dull: f32,
    /// How much of a push comes from below its lowest tone.
    pub deep: f32,
    pub players: usize,
    pub wide: f32,
    pub gain: f32,
}

pub(crate) const ODAIKO: Skin = Skin {
    hz: 47.0,
    ring: 1.9,
    bend: 0.30,
    stick: 0.0036,
    slap: 0.30,
    dull: 1.15,
    deep: 1.1,
    players: 5,
    wide: 0.35,
    gain: 1.0,
};
pub(crate) const TAIKO: Skin = Skin {
    hz: 79.0,
    ring: 0.80,
    bend: 0.22,
    stick: 0.0020,
    slap: 0.42,
    dull: 1.0,
    deep: 0.25,
    players: 7,
    wide: 0.75,
    gain: 0.72,
};
pub(crate) const TOM: Skin = Skin {
    hz: 122.0,
    ring: 0.36,
    bend: 0.16,
    stick: 0.0014,
    slap: 0.55,
    dull: 0.9,
    deep: 0.0,
    players: 6,
    wide: 0.95,
    gain: 0.42,
};

/// The tones of a stretched skin with air behind it: how high over the lowest, and how many lines that stand still
/// cross it.
const TONES: [(f32, f32); 22] = [
    (1.0, 0.0),
    (1.50, 1.0),
    (1.97, 2.0),
    (2.11, 0.0),
    (2.44, 3.0),
    (2.70, 1.0),
    (2.90, 4.0),
    (3.22, 2.0),
    (3.36, 5.0),
    (3.42, 0.0),
    (3.73, 3.0),
    (3.98, 1.0),
    (4.21, 4.0),
    (4.52, 2.0),
    (4.71, 0.0),
    (5.02, 3.0),
    (5.40, 1.0),
    (5.85, 2.0),
    (6.30, 0.0),
    (6.90, 1.0),
    (7.55, 2.0),
    (8.30, 3.0),
];

/// Something that rings with one tone.
#[derive(Clone, Copy)]
struct Tone {
    hz: f32,
    /// Seconds until it has fallen to about a third.
    ring: f32,
    /// Where in its turn it starts, from 0 to 1.
    phase: f32,
    gain: f32,
    /// From -1, left, to 1.
    pan: f32,
    /// Seconds it takes to come up; 0 for at once.
    comes: f32,
}

/// Lets tones ring together for `len` samples at most, each until it is `quiet` times as loud as at its start. `bend` is
/// how much higher they start than they end. Hands over block for block their sum and how far it leans to the right.
fn ring(
    tones: &mut [Tone],
    rate: f32,
    len: usize,
    quiet: f32,
    bend: f32,
    mut out: impl FnMut(usize, &[f32; BLOCK], &[f32; BLOCK]),
) {
    // Those that die together go together.
    tones.sort_by(|a, b| b.ring.total_cmp(&a.ring));
    for group in tones.chunks(LANES) {
        let of = |f: &dyn Fn(&Tone) -> f32| lanes(|i| group.get(i).map_or(0.0, f));
        let fall = of(&|t| (-1.0 / (t.ring * rate)).exp());
        let rise = of(&|t| {
            if t.comes > 0.0 {
                (-1.0 / (t.comes * rate)).exp()
            } else {
                0.0
            }
        });
        let turn = of(&|t| t.hz / rate) * TAU;
        let pan = of(&|t| t.pan);
        let mut x = of(&|t| (t.phase * TAU).cos() * t.gain);
        let mut y = of(&|t| (t.phase * TAU).sin() * t.gain);
        let mut missing = of(&|t| if t.comes > 0.0 { 1.0 } else { 0.0 });
        let samples = len.min((-quiet.ln() * group[0].ring * rate) as usize);

        for block in 0..samples.div_ceil(BLOCK) {
            let t = (block * BLOCK) as f32 / rate;
            let angle = turn * (1.0 + bend * (-t / 0.055).exp());
            let square = angle * angle;
            let cos = (square * (square * (1.0 / 24.0) - 0.5) + 1.0) * fall;
            let sin = angle * (square * (square * (1.0 / 120.0) - 1.0 / 6.0) + 1.0) * fall;
            let (mut all, mut lean) = ([0.0; BLOCK], [0.0; BLOCK]);
            for i in 0..BLOCK {
                let now = y - y * missing;
                all[i] = now.sum();
                lean[i] = (now * pan).sum();
                (x, y) = (x * cos - y * sin, x * sin + y * cos);
                missing = missing * rise;
            }
            out(block * BLOCK, &all, &lean);
        }
    }
}

/// One stroke: a stick that stays on the skin for a moment drives all its tones, which slacken as they die.
fn stroke(rng: &mut Rng, skin: &Skin, force: f32) -> Vec<f32> {
    let len = (skin.ring * 1.9 * RATE) as usize;
    let mut sound = vec![0.0; len + BLOCK];
    let size = 1.0 + 0.07 * rng.signed();
    // From the middle to the rim.
    let place = 0.12 + 0.38 * rng.unit32();
    let touch = skin.stick * (1.35 - 0.6 * force) * (0.85 + 0.3 * rng.unit32());
    let grain = rng.unit32() * TAU;

    let mut tones = Vec::with_capacity(TONES.len() * 2);
    for (i, (ratio, lines)) in TONES.iter().enumerate() {
        let near = if *lines == 0.0 {
            1.0 - 0.45 * place * ratio.sqrt()
        } else {
            (place * 2.2).powf(lines * 0.55) * 0.95
        };
        // No skin is stretched evenly, so every tone is two that beat against each other.
        for twin in [false, true] {
            let apart = if twin {
                0.011 * (1.0 + rng.unit32())
            } else {
                0.0
            };
            let hz = skin.hz * size * ratio * (1.0 + 0.004 * rng.signed() + apart);
            let driven = 1.0 / (1.0 + (hz * touch * 1.5).powi(2));
            tones.push(Tone {
                hz,
                ring: skin.ring * ratio.powf(-skin.dull) * (0.8 + 0.4 * rng.unit32()) / 2.3,
                phase: rng.unit32() * 0.05 + if i > 2 { rng.unit32() } else { 0.0 },
                gain: near * driven * if twin { 0.4 } else { 0.75 } * (0.8 + 0.4 * rng.unit32()),
                pan: 0.0,
                comes: 0.0,
            });
        }
    }
    let bend = skin.bend * force * force * (1.0 - 0.25 * place);
    ring(&mut tones, RATE, len, 0.0015, bend, |at, sum, _| {
        for (to, x) in sound[at..].iter_mut().zip(sum) {
            *to += x;
        }
    });
    sound.truncate(len);
    slap(rng, skin, force, grain, &mut sound);
    if skin.deep > 0.0 {
        push(skin.hz * 0.86 * size, skin.deep * force, &mut sound);
    }

    let start = 0.0007 * RATE;
    for (i, x) in sound.iter_mut().take(start as usize).enumerate() {
        *x *= i as f32 / start;
    }
    for part in sound.chunks_mut(LANES) {
        let y = lanes(|i| part.get(i).copied().unwrap_or(0.0)) * 1.25;
        let y = tanh(y + y * y * 0.18).to_array();
        part.copy_from_slice(&y[..part.len()]);
    }
    for (i, x) in sound.iter_mut().rev().take(2400).enumerate() {
        *x *= i as f32 / 2400.0;
    }
    let last = sound.iter().rposition(|x| x.abs() > 2e-4).unwrap_or(0);
    sound.truncate(last + 1);
    sound
}

/// The stick itself: a short burst that is brighter the harder it hits.
fn slap(rng: &mut Rng, skin: &Skin, force: f32, grain: f32, sound: &mut [f32]) {
    let k = 1.0 - (-TAU * (1600.0 + 7000.0 * force * force) / RATE).exp();
    let fall = |seconds: f32| (-1.0 / (seconds * RATE)).exp();
    let falls = [fall(0.004), fall(0.028), fall(0.09)];
    let mut levels = [2.6, 0.9, 0.12];
    let gain = skin.slap * 4.2 * (0.35 + force);
    let (mut first, mut second, mut slow) = (0.0, 0.0, 0.0);
    for (i, x) in sound.iter_mut().take((0.25 * RATE) as usize).enumerate() {
        first += k * (rng.signed() - first);
        second += k * (first - second);
        slow += 0.03 * (second - slow);
        let grit = 1.0 + 0.5 * (i as f32 / RATE * 900.0 + grain).sin();
        *x += (second - slow) * gain * grit * (levels[0] + levels[1] + levels[2]);
        for (level, fall) in levels.iter_mut().zip(falls) {
            *level *= fall;
        }
    }
}

/// A push from below the lowest tone, which drops into place.
fn push(hz: f32, gain: f32, sound: &mut [f32]) {
    let (drop, fall) = ((-1.0 / (0.022 * RATE)).exp(), (-1.0 / (0.36 * RATE)).exp());
    let (mut above, mut level, mut phase) = (95.0, gain, 0.0f32);
    for x in sound {
        phase = (phase + (hz + above) / RATE).fract();
        *x += (TAU * phase).sin() * level;
        above *= drop;
        level *= fall;
    }
}

/// Strokes of a drum at four strengths, so that no two in a row are the same.
pub(crate) struct Strokes {
    skin: Skin,
    takes: Vec<Vec<f32>>,
}

impl Strokes {
    pub fn new(mut rng: Rng, skin: Skin) -> Self {
        let takes = FORCES
            .iter()
            .flat_map(|force| [*force; TAKES])
            .map(|force| stroke(&mut rng, &skin, force))
            .collect();
        Self { skin, takes }
    }
}

/// A row of drummers, who are never quite together.
pub(crate) struct Drummers<'a> {
    strokes: &'a Strokes,
    last: usize,
    /// Room for a stroke as it is played.
    played: Vec<f32>,
}

impl<'a> Drummers<'a> {
    pub fn new(strokes: &'a Strokes) -> Self {
        Self {
            strokes,
            last: 0,
            played: Vec::new(),
        }
    }

    /// All strike at the time `at`, in seconds.
    pub fn hit(&mut self, mix: &mut Mix, rng: &mut Rng, at: f64, force: f64) {
        let skin = &self.strokes.skin;
        let level = match force {
            f if f < 0.45 => 0,
            f if f < 0.66 => 1,
            f if f < 0.88 => 2,
            _ => 3,
        };
        for player in 0..skin.players {
            self.last = (self.last + 1 + rng.below(6)) % TAKES;
            let take = &self.strokes.takes[level * TAKES + self.last];
            let side = (player as f32 + 0.5) / skin.players as f32 * 2.0 - 1.0;
            let pan = skin.wide * side;
            let late = (rng.signed() + rng.signed()) as f64 * 0.0035;
            let gain = skin.gain * force as f32 * (0.82 + 0.36 * rng.unit32())
                / (skin.players as f32).sqrt();
            let far = gain * (0.35 + 0.35 * rng.unit32());
            let speed = (1.0 + 0.03 * rng.signed()) * RATE / mix.rate;

            self.played.clear();
            let len = ((take.len() - 1) as f32 / speed) as usize;
            self.played.extend((0..len).map(|i| {
                let from = i as f32 * speed;
                let whole = from as usize;
                let part = from - whole as f32;
                match take.get(whole..whole + 2) {
                    Some(pair) => pair[0] + (pair[1] - pair[0]) * part,
                    None => 0.0,
                }
            }));
            let place = Place {
                dry: [gain * (1.0 - pan), gain * (1.0 + pan)],
                wet: [far * (1.0 - pan * 0.5), far * (1.0 + pan * 0.5)],
            };
            mix.add(mix.sample(at + late), &self.played, place);
        }
    }
}

/// A great gong: a crowd of low uneven tones that swells before it fades.
pub(crate) fn gong(mix: &mut Mix, rng: &mut Rng, at: f64, force: f32) {
    let mut tones: Vec<Tone> = (0..70)
        .map(|_| {
            let hz = 62.0 * 26f32.powf(rng.unit32().powf(0.9));
            let deep = 110.0 / hz;
            Tone {
                hz,
                phase: rng.unit32(),
                pan: rng.signed() * 0.8,
                ring: 3.2 * deep.powf(0.42) * (0.7 + 0.6 * rng.unit32()),
                gain: force * 0.034 * deep.powf(0.25),
                comes: 0.004 + 0.00045 * hz,
            }
        })
        .collect();
    let (rate, start) = (mix.rate, mix.sample(at));
    ring(
        &mut tones,
        rate,
        (5.5 * rate) as usize,
        0.002,
        0.0,
        |i, sum, lean| mix.add_group(start + i, sum, lean, [1.0, 0.5], [1.0, 0.0]),
    );
}

/// A heavy bar of iron.
pub(crate) fn iron(mix: &mut Mix, rng: &mut Rng, at: f64, force: f32) {
    let base = 172.0 * (1.0 + 0.02 * rng.signed());
    let mut tones = [1.0, 2.32, 2.76, 4.18, 5.40, 6.73, 8.93, 11.3, 13.9].map(|ratio: f32| Tone {
        hz: base * ratio * (1.0 + 0.004 * rng.signed()),
        ring: 0.75 / (1.0 + ratio * 0.22),
        phase: rng.unit32(),
        pan: rng.signed() * 0.5,
        gain: force * 0.12 / ratio.powf(0.45),
        comes: 0.0003,
    });
    let (rate, start) = (mix.rate, mix.sample(at));
    ring(
        &mut tones,
        rate,
        (1.8 * rate) as usize,
        0.002,
        0.0,
        |i, sum, lean| mix.add_group(start + i, sum, lean, [1.0, 0.7], [1.0, 0.0]),
    );
}
