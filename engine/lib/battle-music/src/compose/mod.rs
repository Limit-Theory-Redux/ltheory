//! A seed becomes a whole piece: metre and groove, a form of sections, chords by function, voices that move little, a
//! tune grown from one motif, and a second voice against it. Many are drafted; the first that breaks no rule is kept.

mod groove;
mod harmony;
mod judge;
mod melody;

pub(crate) use groove::{Groove, strokes};
use harmony::{Chord, Mode, Voices, lead, progress};
use melody::{Ground, Slot};

use crate::rng::Rng;

/// The drafts a seed has before the best of them has to do.
const DRAFTS: usize = 60;
/// Bars in a section.
pub(crate) const SECTION: usize = 8;

/// What a battle feels like: its metre, its pace and its grooves.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Family {
    /// Slow and crushing.
    Siege,
    /// Rolling, three to the beat.
    Hunt,
    /// Heavy and mechanical, with iron.
    Machine,
    /// A heavy step.
    March,
    /// Seven to the bar, restless.
    Seven,
}

/// A part of the form, eight bars long.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Section {
    A,
    /// The first once more, and it comes to rest.
    Again,
    /// Another thought, which builds up to what follows.
    B,
    /// Everything at its highest.
    Top,
}

#[derive(Clone, PartialEq, Debug)]
pub(crate) struct Note {
    /// When it starts and how long it is, in steps.
    pub at: usize,
    pub len: usize,
    /// In half steps; 69 is the A of 440 Hz.
    pub pitch: i32,
    /// From 0 to 1.
    pub force: f64,
}

/// A composed piece, ready to be played.
#[derive(Clone, Debug)]
pub struct Piece {
    pub(crate) seed: u64,
    pub(crate) family: Family,
    pub(crate) key: i32,
    pub(crate) mode: Mode,
    /// Steps in a bar and in a beat, and how long one is in seconds.
    pub(crate) steps: usize,
    pub(crate) beat: usize,
    pub(crate) step: f64,
    /// The steps of a bar the beats fall on.
    pub(crate) beats: Vec<usize>,
    pub(crate) sections: Vec<Section>,
    /// One chord, and how the voices sing it, for each bar.
    pub(crate) chords: Vec<Chord>,
    pub(crate) voices: Vec<Voices>,
    pub(crate) bass: Vec<Note>,
    pub(crate) motion: Vec<Note>,
    pub(crate) tune: Vec<Note>,
    pub(crate) counter: Vec<Note>,
    /// Short chords of the brass on the accents of the drums; `pitch` is of no meaning.
    pub(crate) stabs: Vec<Note>,
    pub(crate) groove: Groove,
    /// The steps of a bar the great drums strike, which the others lean on.
    pub(crate) accents: Vec<usize>,
    pub(crate) colours: Colours,
}

/// Who else plays, drawn for each piece.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) struct Colours {
    /// Low voices sing the chords.
    pub choir: bool,
    /// The brass strikes the chords on the accents.
    pub stabs: bool,
    /// The strings sound like brass: a horn is what colours them.
    pub horns: bool,
    /// The tune is sung along.
    pub sung: bool,
}

impl Piece {
    /// The piece of a seed: always the same one for the same seed.
    pub fn compose(seed: u64) -> Self {
        let mut rng = Rng::new(seed.wrapping_mul(0x2545F4914F6CDD1D) ^ 0x51ab);
        // It decides how the battle feels, so it is drawn before anything is judged.
        let family = [
            Family::Siege,
            Family::Hunt,
            Family::Machine,
            Family::March,
            Family::Seven,
        ][rng.below(5)];

        let mut best = draft(&mut rng, seed, family);
        let mut faults = best.faults().len();
        for _ in 1..DRAFTS {
            if faults == 0 {
                break;
            }
            let next = draft(&mut rng, seed, family);
            let count = next.faults().len();
            if count < faults {
                (best, faults) = (next, count);
            }
        }
        best
    }

    pub fn family(&self) -> Family {
        self.family
    }

    pub fn bars(&self) -> usize {
        self.chords.len()
    }

    /// Whether bars of iron ring in it.
    pub(crate) fn has_iron(&self) -> bool {
        self.family == Family::Machine
    }

    pub(crate) fn section(&self, bar: usize) -> Section {
        self.sections[bar / SECTION]
    }

    /// The lowest tone of a bar.
    pub(crate) fn root(&self, bar: usize) -> i32 {
        root(self.key, &self.chords[bar])
    }
}

fn root(key: i32, chord: &Chord) -> i32 {
    let p = key + chord.root;
    if p > 38 { p - 12 } else { p }
}

/// The metre of a family, and what it draws from.
struct Metre {
    steps: usize,
    beats: &'static [usize],
    /// The slowest pace, in beats a minute, and how many paces there are from there.
    pace: (f64, usize),
    /// How two bars of a tune can be cut: lively, and calm.
    lively: &'static [&'static [usize]],
    calm: &'static [&'static [usize]],
}

impl Family {
    pub fn name(self) -> &'static str {
        match self {
            Family::Siege => "Siege",
            Family::Hunt => "Hunt",
            Family::Machine => "Machine",
            Family::March => "March",
            Family::Seven => "Seven",
        }
    }

    fn metre(self) -> Metre {
        let four = |pace| Metre {
            steps: 16,
            beats: &[0, 4, 8, 12],
            pace,
            lively: &[&[6, 2, 4, 4], &[4, 4, 6, 2], &[6, 2, 8], &[8, 2, 2, 4]],
            calm: &[&[8, 8], &[12, 4], &[16]],
        };
        match self {
            Family::Siege => four((62.0, 10)),
            Family::Hunt => Metre {
                steps: 12,
                beats: &[0, 3, 6, 9],
                pace: (66.0, 12),
                lively: &[&[6, 3, 3], &[3, 3, 6], &[9, 3], &[6, 6], &[6, 2, 1, 3]],
                calm: &[&[12], &[9, 3], &[6, 6]],
            },
            Family::Machine => four((80.0, 12)),
            Family::March => four((72.0, 12)),
            Family::Seven => Metre {
                steps: 14,
                beats: &[0, 4, 8],
                pace: (100.0, 16),
                lively: &[&[4, 4, 6], &[8, 6], &[8, 4, 2], &[4, 4, 4, 2]],
                calm: &[&[14], &[8, 6]],
            },
        }
    }

    fn colours(self, rng: &mut Rng) -> Colours {
        let mut one_of = |count| rng.below(count) == 0;
        // The brass strikes the chords in some, and most of these have horns.
        let (choir, stabs, horns, sung) = match self {
            Family::Siege => (one_of(2), false, false, one_of(2)),
            Family::Hunt => {
                let horns = one_of(2);
                (false, horns, horns, one_of(2))
            }
            Family::Machine => {
                let choir = one_of(3);
                (choir, !choir, false, one_of(3))
            }
            Family::March => {
                let horns = one_of(2);
                (false, horns, horns, false)
            }
            Family::Seven => {
                let choir = one_of(3);
                (choir, !choir, !choir && one_of(2), one_of(2))
            }
        };
        Colours {
            choir,
            stabs,
            horns,
            sung,
        }
    }
}

fn draft(rng: &mut Rng, seed: u64, family: Family) -> Piece {
    let slow = family != Family::Seven;
    let metre = family.metre();
    let (steps, beats) = (metre.steps, metre.beats);
    let bpm = metre.pace.0 + rng.below(metre.pace.1) as f64;
    let (beat, step) = if steps == 12 {
        (3, 20.0 / bpm)
    } else {
        (4, 15.0 / bpm)
    };
    // From D1 to B1.
    let key = 26 + rng.below(10) as i32;
    let mode = rng.weighted(&[
        (Mode::Aeolian, 0.5),
        (Mode::Phrygian, 0.3),
        (Mode::Dorian, 0.2),
    ]);
    let sections = if slow {
        vec![Section::A, Section::B, Section::Top]
    } else {
        rng.of(&[
            [Section::A, Section::Again, Section::B, Section::Top],
            [Section::A, Section::B, Section::Again, Section::Top],
        ])
        .to_vec()
    };

    let home = progress(rng, mode, Section::A, slow);
    let mut chords = Vec::with_capacity(sections.len() * SECTION);
    for section in &sections {
        let mut bars = progress(rng, mode, *section, slow);
        match section {
            Section::A => bars.clone_from(&home),
            Section::Again | Section::Top => bars[..4].copy_from_slice(&home[..4]),
            Section::B => (),
        }
        chords.extend(bars);
    }
    let voices = lead(key, &chords, 44);

    let groove = rng.of(family.grooves());
    let accents: Vec<usize> = strokes(groove.great[0]).map(|(i, _)| i).collect();
    let colours = family.colours(rng);

    let mut piece = Piece {
        seed,
        family,
        key,
        mode,
        steps,
        beat,
        step,
        beats: beats.to_vec(),
        sections,
        chords,
        voices,
        bass: Vec::new(),
        motion: Vec::new(),
        tune: Vec::new(),
        counter: Vec::new(),
        stabs: Vec::new(),
        groove,
        accents,
        colours,
    };
    piece.bass = piece.draw_bass(rng);
    piece.motion = piece.draw_motion(rng);
    piece.stabs = piece.place_stabs();
    let middle = piece.draw_tune(rng, &metre);
    piece.counter = piece.draw_counter(middle);
    piece
}

impl Piece {
    /// Roots in the rhythm of the groove, now and then the octave, and a step into the next chord.
    fn draw_bass(&self, rng: &mut Rng) -> Vec<Note> {
        let (steps, beat, bars) = (self.steps, self.beat, self.bars());
        let way = rng.below(3);
        let unit = if steps == 12 { 1 } else { 2 };
        let mut bass = Vec::new();
        for bar in 0..bars {
            let (chord, next) = (&self.chords[bar], &self.chords[(bar + 1) % bars]);
            let low = self.root(bar);
            for s in (0..steps).step_by(unit) {
                let on = self.accents.contains(&s);
                let plays = match (self.family, way) {
                    (Family::Hunt, 0) => s % 3 != 1,
                    (Family::Machine, _) => on || s % 2 == 0,
                    (Family::Siege, 0) => s % 4 != 2 || on,
                    (Family::Hunt | Family::Siege, _) => true,
                    (_, 0) => on || s % 4 == 0,
                    _ => true,
                };
                if !plays {
                    continue;
                }
                let last = s + unit >= steps;
                let mut pitch = low;
                if way == 2 && !on && s % (2 * beat) >= beat && !last && rng.chance(0.2) {
                    pitch = low + 12;
                }
                if last && next.root != chord.root && rng.chance(0.7) {
                    let scale = self.mode.scale(chord);
                    let goal = root(self.key, next);
                    let step = [goal - 1, goal + 1, goal - 2, goal + 2]
                        .into_iter()
                        .find(|x| {
                            scale.contains(&(x - self.key).rem_euclid(12))
                                && (x - low).abs() <= 7
                                && *x >= 24
                        });
                    pitch = step.unwrap_or(pitch);
                }
                let force = if on {
                    1.0
                } else if s % beat == 0 {
                    0.8
                } else {
                    0.62
                };
                let calm = self.section(bar) == Section::B;
                bass.push(Note {
                    at: bar * steps + s,
                    len: unit,
                    pitch,
                    force: force * if calm { 0.85 } else { 1.0 },
                });
            }
        }
        bass
    }

    /// One figure over the tones of the chord that keeps its shape while the chords change.
    fn draw_motion(&self, rng: &mut Rng) -> Vec<Note> {
        let (steps, beat) = (self.steps, self.beat);
        let long = rng.chance(0.5) && steps != 14;
        let cell = beat * if long { 2 } else { 1 };
        let mut figure: Vec<usize> = (0..cell).map(|_| rng.below(4)).collect();
        for i in 1..cell {
            while figure[i] == figure[i - 1] {
                figure[i] = rng.below(4);
            }
        }
        for i in cell..steps {
            figure.push(figure[i % cell]);
        }
        if rng.chance(0.5) {
            for voice in &mut figure[steps - beat..] {
                *voice = 3 - *voice;
            }
        }
        let rests: Vec<bool> = (0..steps)
            .map(|i| i % beat != 0 && !self.accents.contains(&i) && rng.chance(0.15))
            .collect();

        let mut motion = Vec::new();
        for (bar, voices) in self.voices.iter().enumerate() {
            for s in (0..steps).filter(|s| !rests[*s]) {
                motion.push(Note {
                    at: bar * steps + s,
                    len: 1,
                    pitch: voices[figure[s]],
                    force: if self.accents.contains(&s) {
                        1.0
                    } else if s % beat == 0 {
                        0.8
                    } else {
                        0.55
                    },
                });
            }
        }
        motion
    }

    fn place_stabs(&self) -> Vec<Note> {
        let mut stabs = Vec::new();
        for bar in 0..self.bars() {
            for (i, s) in self.accents.iter().enumerate() {
                let to = self.accents.get(i + 1).copied().unwrap_or(self.steps);
                stabs.push(Note {
                    at: bar * self.steps + s,
                    len: (to - s).min(self.beat + 2),
                    pitch: 0,
                    force: if i == 0 { 1.0 } else { 0.85 },
                });
            }
        }
        stabs
    }

    /// A motif of two bars, said again over the next chord, broken into pieces that climb, and brought to rest.
    /// Returns the height it moves around.
    fn draw_tune(&mut self, rng: &mut Rng, metre: &Metre) -> i32 {
        let motif = [rng.of(metre.lively), rng.of(metre.calm)];
        let answer = [rng.of(metre.calm), rng.of(metre.lively)];
        let motif = motif.map(|rhythm| (rhythm, contour(rng, rhythm.len())));
        let answer = answer.map(|rhythm| (rhythm, contour(rng, rhythm.len())));
        let middle = 51 + rng.below(4) as i32;
        let whole = ([self.steps], [0.0]);

        let mut slots = Vec::new();
        for (i, section) in self.sections.iter().enumerate() {
            for b in 0..SECTION {
                let bar = i * SECTION + b;
                let said = match (section, b) {
                    (_, 7) | (Section::B, 6) => None,
                    (Section::B, 0 | 2 | 4) => Some(&answer[0]),
                    (Section::B, _) => Some(&answer[1]),
                    (_, 0 | 2 | 4 | 5) => Some(&motif[0]),
                    _ => Some(&motif[1]),
                };
                let (rhythm, heights): (&[usize], &[f64]) = match said {
                    Some((rhythm, heights)) => (rhythm, heights),
                    None => (&whole.0, &whole.1),
                };
                let arc = [0.0, 1.0, 1.5, 1.0, 3.0, 5.0, 3.0, 0.0][b]
                    + match section {
                        Section::A => 0.0,
                        Section::Again => 0.5,
                        Section::B => 2.5,
                        Section::Top => 5.0,
                    };
                let tones = self.chords[bar].tones();
                let mut s = 0;
                for (len, height) in rhythm.iter().zip(heights) {
                    let rest = (b == 7).then(|| match section {
                        Section::Again => vec![0, tones[1]],
                        _ => tones.to_vec(),
                    });
                    slots.push(Slot {
                        at: bar * self.steps + s,
                        len: *len,
                        want: middle as f64 + arc + height,
                        strong: self.beats.contains(&s) || *len >= 2 * self.beat,
                        rest,
                    });
                    s += len;
                }
            }
        }
        self.tune = self.ground().line(middle - 7, middle + 12, &slots, None);
        middle
    }

    /// Slower than the tune, below it, and against it where it can.
    fn draw_counter(&self, middle: i32) -> Vec<Note> {
        let steps = self.steps;
        let half = if steps == 14 { 8 } else { steps / 2 };
        let mut slots = Vec::new();
        for bar in 0..self.bars() {
            for (i, (s, len)) in [(0, half), (half, steps - half)].into_iter().enumerate() {
                slots.push(Slot {
                    at: bar * steps + s,
                    len,
                    want: middle as f64 - 8.0 + if (bar + i) % 2 == 0 { 1.0 } else { -1.0 },
                    strong: true,
                    rest: None,
                });
            }
        }
        let line = self
            .ground()
            .line(middle - 17, middle + 1, &slots, Some(&self.tune));

        // A tone said twice in a bar is one long one.
        let mut counter: Vec<Note> = Vec::with_capacity(line.len());
        for note in line {
            match counter.last_mut() {
                Some(last) if last.pitch == note.pitch && last.at / steps == note.at / steps => {
                    last.len += note.len;
                }
                _ => counter.push(note),
            }
        }
        counter
    }

    fn ground(&self) -> Ground<'_> {
        Ground {
            key: self.key,
            mode: self.mode,
            chords: &self.chords,
            steps: self.steps,
            beat: self.beat,
        }
    }
}

/// How high each of `count` tones is wanted over the first.
fn contour(rng: &mut Rng, count: usize) -> Vec<f64> {
    let mut height = 0.0f64;
    let first = rng.of(&[-1.0, 1.0]);
    (0..count)
        .map(|i| {
            if i > 0 {
                let leap = rng.weighted(&[(2.0, 4.0), (4.0, 1.5), (5.0, 1.0), (7.0, 0.7)]);
                let way = if i == 1 {
                    first
                } else {
                    // Rather back than further off.
                    rng.of(&[-1.0, 1.0, -height.signum()])
                };
                height += leap * way;
            }
            height
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_seed_is_always_the_same_piece() {
        for seed in [0, 7, u64::MAX] {
            let text = format!("{:?}", Piece::compose(seed));
            assert_eq!(text, format!("{:?}", Piece::compose(seed)));
            assert_ne!(text, format!("{:?}", Piece::compose(seed ^ 1)));
        }
    }

    #[test]
    fn pieces_keep_to_the_rules() {
        let pieces: Vec<Piece> = (0..100).map(Piece::compose).collect();
        for piece in &pieces {
            assert_eq!(piece.faults(), Vec::<&str>::new(), "seed {}", piece.seed);
        }
        for name in ["Siege", "Hunt", "Machine", "March", "Seven"] {
            assert!(pieces.iter().any(|piece| piece.family().name() == name));
        }
    }
}
