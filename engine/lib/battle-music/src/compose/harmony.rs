//! Chords, and four voices that sing them.

use super::Section;
use crate::rng::Rng;

/// What a chord does: rests at home, leads away, or pulls back.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Function {
    Home,
    Away,
    Tense,
}

/// A triad. `root` and `third` are half steps, over the key tone and over the root.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) struct Chord {
    pub root: i32,
    pub third: i32,
    pub function: Function,
}

const fn chord(root: i32, third: i32, function: Function) -> Chord {
    Chord {
        root,
        third,
        function,
    }
}

use Function::{Away, Home, Tense};

const TONIC: Chord = chord(0, 3, Home);
const DOMINANT: Chord = chord(7, 4, Tense);

impl Chord {
    /// Its three tones, in half steps over the key tone, below 12.
    pub fn tones(&self) -> [i32; 3] {
        [
            self.root % 12,
            (self.root + self.third) % 12,
            (self.root + 7) % 12,
        ]
    }
}

/// A minor scale of its own colour.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Mode {
    Aeolian,
    Phrygian,
    Dorian,
}

impl Mode {
    fn steps(self) -> [i32; 7] {
        match self {
            Mode::Aeolian => [0, 2, 3, 5, 7, 8, 10],
            Mode::Phrygian => [0, 1, 3, 5, 7, 8, 10],
            Mode::Dorian => [0, 2, 3, 5, 7, 9, 10],
        }
    }

    /// The scale, bent so that all tones of the chord belong to it.
    pub fn scale(self, chord: &Chord) -> Vec<i32> {
        let tones = chord.tones();
        let mut scale = self.steps().to_vec();
        for tone in tones {
            if scale.contains(&tone) {
                continue;
            }
            let near = (0..scale.len())
                .filter(|i| !tones.contains(&scale[*i]))
                .min_by_key(|i| {
                    let d = (scale[*i] - tone).rem_euclid(12);
                    d.min(12 - d)
                });
            if let Some(near) = near {
                scale[near] = tone;
            }
        }
        scale.sort_unstable();
        scale.dedup();
        scale
    }

    /// The chords that lead away from home, and how likely each is.
    fn away(self) -> [(Chord, f64); 3] {
        match self {
            Mode::Aeolian => [
                (chord(5, 3, Away), 2.0),
                (chord(8, 4, Away), 1.4),
                (chord(1, 4, Away), 0.7),
            ],
            Mode::Phrygian => [
                (chord(1, 4, Away), 2.2),
                (chord(5, 3, Away), 1.2),
                (chord(8, 4, Away), 1.0),
            ],
            Mode::Dorian => [
                (chord(5, 4, Away), 2.2),
                (chord(8, 4, Away), 0.8),
                (chord(10, 4, Away), 0.8),
            ],
        }
    }
}

/// Eight bars by function: `T0` and `V` are the chords of the key and of its fifth, `T`, `S` and `D` one that rests,
/// leads away or pulls back, `T2` one that rests elsewhere, and `M` the far chord of the section.
fn shapes(section: Section, slow: bool) -> &'static [&'static str] {
    match (section, slow) {
        (Section::A, false) => &[
            "T0 T0 T0 T0 S S T0 V",
            "T0 T0 T0 S T0 T0 S V",
            "T0 T0 S T0 T0 T0 S D",
        ],
        (Section::A, true) => &["T0 T0 S T0 T0 S S V", "T0 S T0 T0 T S D V"],
        (Section::Again, _) => &["T0 T0 T0 T0 T S V T0", "T0 T0 T0 T0 T0 S V T0"],
        (Section::B, false) => &["M M S S T2 T2 V V", "M D T0 T S S V V", "M M T0 T0 S S V V"],
        (Section::B, true) => &["M S T0 T2 S S V V", "M D T0 S M S V V"],
        (Section::Top, _) => &["T0 T S S T S V V", "T0 T0 S D T S V V", "T0 S T D M S V V"],
    }
}

/// Eight bars of chords. How well one follows another is weighed by the step between their roots.
pub(crate) fn progress(rng: &mut Rng, mode: Mode, section: Section, slow: bool) -> Vec<Chord> {
    let home = [
        (TONIC, 3.0),
        (chord(8, 4, Home), 1.6),
        (chord(3, 4, Home), 1.0),
    ];
    let away = mode.away();
    let tense = [(DOMINANT, 2.4), (chord(10, 4, Tense), 1.3)];

    let row = rng.of(shapes(section, slow));
    let far = if rng.chance(0.35) {
        chord(8, 3, Home)
    } else {
        rng.of(&[chord(8, 4, Home), chord(3, 4, Home), chord(5, 3, Away)])
    };

    let mut bars: Vec<Chord> = Vec::with_capacity(8);
    for word in row.split(' ') {
        let last = bars.last().copied();
        let mut pick = |list: &[(Chord, f64)]| {
            let list: Vec<(Chord, f64)> = list
                .iter()
                .map(|(next, weight)| {
                    let follows = last.map_or(1.0, |last: Chord| {
                        match (next.root - last.root).rem_euclid(12) {
                            0 => 0.25,
                            5 | 7 => 1.3,
                            3 | 4 | 8 | 9 => 1.1,
                            1 | 2 | 10 | 11 => 1.0,
                            _ => 0.05,
                        }
                    });
                    (*next, weight * follows)
                })
                .collect();
            rng.weighted(&list)
        };
        bars.push(match word {
            "T0" => TONIC,
            "V" => DOMINANT,
            "T" => pick(&home),
            "S" => pick(&away),
            "D" => pick(&tense),
            "M" => far,
            _ => match pick(&home) {
                TONIC => chord(3, 4, Home),
                other => other,
            },
        });
    }
    if !slow {
        for bar in [0, 2, 4] {
            if section == Section::B && rng.chance(0.6) {
                bars[bar + 1] = bars[bar];
            }
        }
    }
    bars
}

pub(crate) type Voices = [i32; 4];

/// How many pairs of voices go in fifths or octaves side by side, the bass among them.
pub(crate) fn parallels(from: &Voices, to: &Voices, bass_from: i32, bass_to: i32) -> usize {
    let mut moves: Vec<(i32, i32)> = from.iter().copied().zip(to.iter().copied()).collect();
    let step = (bass_to - bass_from + 6).rem_euclid(12) - 6;
    moves.push((bass_from - 24, bass_from - 24 + step));

    let mut count = 0;
    for (i, a) in moves.iter().enumerate() {
        for b in &moves[i + 1..] {
            let (before, after) = ((a.0 - b.0).rem_euclid(12), (a.1 - b.1).rem_euclid(12));
            if before == after
                && (before == 0 || before == 7)
                && a.0 != a.1
                && (a.1 - a.0).signum() == (b.1 - b.0).signum()
            {
                count += 1;
            }
        }
    }
    count
}

/// All ways to set a chord for four voices close together, between `low` and 21 half steps over it.
fn settings(key: i32, chord: &Chord, low: i32) -> Vec<Voices> {
    let tones = chord.tones();
    let tone = |p: i32| (p - key).rem_euclid(12);
    let all: Vec<i32> = (low..low + 22)
        .filter(|p| tones.contains(&tone(*p)))
        .collect();
    let mut found = Vec::new();
    for a in 0..all.len() {
        for b in a + 1..all.len() {
            for c in b + 1..all.len() {
                for d in c + 1..all.len() {
                    let voices = [all[a], all[b], all[c], all[d]];
                    let sung = voices.map(tone);
                    if (9..=16).contains(&(voices[3] - voices[0]))
                        && tones.iter().all(|x| sung.contains(x))
                        && sung.iter().filter(|x| **x == tones[1]).count() <= 2
                    {
                        found.push(voices);
                    }
                }
            }
        }
    }
    found
}

/// Four voices close together: of all ways to set each chord, the chain that moves least without fifths or octaves in
/// a row.
pub(crate) fn lead(key: i32, chords: &[Chord], low: i32) -> Vec<Voices> {
    let sets: Vec<Vec<Voices>> = chords.iter().map(|c| settings(key, c, low)).collect();
    let step = |i: usize, a: &Voices, b: &Voices| -> f64 {
        if chords[i] == chords[i - 1] {
            return if a == b { 0.0 } else { 50.0 };
        }
        let mut cost = 0.0;
        for (x, y) in a.iter().zip(b) {
            cost += ((x - y).abs() as f64).powf(1.3);
        }
        let (from, to) = (chords[i - 1].root % 12 + key, chords[i].root % 12 + key);
        cost + 300.0 * parallels(a, b, from, to) as f64
    };
    let middle = low as f64 + 10.0;
    let own = |v: &Voices| (v.iter().sum::<i32>() as f64 / 4.0 - middle).abs() * 0.6;

    let mut cost: Vec<Vec<f64>> = vec![sets[0].iter().map(own).collect()];
    let mut from: Vec<Vec<usize>> = vec![vec![0; sets[0].len()]];
    for i in 1..sets.len() {
        let (mut costs, mut origins) = (Vec::new(), Vec::new());
        for b in &sets[i] {
            let (mut best, mut origin) = (f64::MAX, 0);
            for (j, a) in sets[i - 1].iter().enumerate() {
                let sum = cost[i - 1][j] + step(i, a, b);
                if sum < best {
                    (best, origin) = (sum, j);
                }
            }
            costs.push(best + own(b));
            origins.push(origin);
        }
        cost.push(costs);
        from.push(origins);
    }

    let last = &cost[sets.len() - 1];
    let mut at = (0..last.len())
        .min_by(|a, b| last[*a].total_cmp(&last[*b]))
        .unwrap_or(0);
    let mut chain = Vec::with_capacity(sets.len());
    for i in (0..sets.len()).rev() {
        chain.push(sets[i][at]);
        at = from[i][at];
    }
    chain.reverse();
    chain
}
