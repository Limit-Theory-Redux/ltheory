//! Who plays what in each part of a piece, and how the part is finished.

use std::sync::OnceLock;

use super::drums::{Drummers, ODAIKO, Strokes, TAIKO, TOM, gong, iron};
use super::master::Tone::{Above, Around, Top};
use super::master::{Squeeze, Tone, colour, finish, loudness, squeeze};
use super::mix::Mix;
use super::players::{DARK, DIGGING, GROWL, MONKS, Players, TROMBONES, sub};
use super::space::{Body, Space, Stereo};
use super::synth::{BLAST, DRONE, HAZE, PULSE, Played, Synth, TICK, VOICE};
use crate::compose::{Note, Piece, SECTION, Section, strokes};
use crate::rng::Rng;

/// A part of a piece. All but the last are equally long and go round and round, so they can come and go while the
/// others play on.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Part {
    /// The great war drums that carry it.
    Ground,
    /// A second row of drums.
    Drive,
    Bass,
    /// A low figure that runs on.
    Motion,
    Chords,
    Tune,
    /// Heavy blasts and a second voice.
    Crown,
    /// A heart, and a voice that leans in.
    Danger,
    /// One blow that opens or closes the piece, played once.
    Strike,
}

/// A part as sound.
pub struct Track {
    /// Frames in a second.
    pub rate: u32,
    /// Left and right.
    pub frames: Vec<[i16; 2]>,
}

/// The drums of a piece, made when they are first needed.
pub struct Drums {
    seed: u64,
    great: OnceLock<Strokes>,
    middle: OnceLock<Strokes>,
    small: OnceLock<Strokes>,
}

impl Drums {
    fn great(&self) -> &Strokes {
        self.great.get_or_init(|| {
            Strokes::new(
                Rng::new(self.seed.wrapping_mul(131).wrapping_add(1)),
                ODAIKO,
            )
        })
    }

    fn middle(&self) -> &Strokes {
        self.middle.get_or_init(|| {
            Strokes::new(Rng::new(self.seed.wrapping_mul(131).wrapping_add(2)), TAIKO)
        })
    }

    fn small(&self) -> &Strokes {
        self.small.get_or_init(|| {
            Strokes::new(Rng::new(self.seed.wrapping_mul(131).wrapping_add(3)), TOM)
        })
    }
}

/// The rate of what is bright, and of what is not.
const FULL: u32 = 48000;
const HALF: u32 = FULL / 2;
/// Seconds by which a part begins before its first bar, so that its first stroke is whole.
const EARLY: f32 = 0.01;
/// How long the strike rings, and when it falls.
const STRIKE: (f64, f64) = (9.0, 0.075);

const fn wood(seed: u64) -> Body {
    Body {
        seed,
        low: 70.0,
        high: 7000.0,
        peak: 480.0,
        ring: 0.04,
        direct: 0.8,
    }
}
const HORN: Body = Body {
    seed: 31,
    low: 130.0,
    high: 6500.0,
    peak: 750.0,
    ring: 0.016,
    direct: 0.8,
};
const SHELL: Body = Body {
    seed: 77,
    low: 45.0,
    high: 3200.0,
    peak: 150.0,
    ring: 0.035,
    direct: 1.9,
};

/// How a part is finished.
struct Finish {
    /// Seconds the hall rings, and how loud it is.
    hall: (f32, f32),
    tones: &'static [Tone],
    squeeze: Option<Squeeze>,
    /// How loud it is, in dB below full scale.
    loudness: f32,
}

/// What all parts get at the end, so that they sound like one piece.
const TOGETHER: [Tone; 5] = [
    Above(26.0),
    Around(46.0, 1.1, 1.0),
    Around(210.0, 0.7, -3.5),
    Around(1200.0, 0.6, 4.0),
    Top(3500.0, 3.0),
];

impl Part {
    pub const ALL: [Part; 9] = [
        Part::Ground,
        Part::Drive,
        Part::Bass,
        Part::Motion,
        Part::Chords,
        Part::Tune,
        Part::Crown,
        Part::Danger,
        Part::Strike,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Part::Ground => "Ground",
            Part::Drive => "Drive",
            Part::Bass => "Bass",
            Part::Motion => "Motion",
            Part::Chords => "Chords",
            Part::Tune => "Tune",
            Part::Crown => "Crown",
            Part::Danger => "Danger",
            Part::Strike => "Strike",
        }
    }

    pub fn from_name(name: &str) -> Option<Part> {
        Part::ALL.into_iter().find(|part| part.name() == name)
    }

    fn rate(self) -> u32 {
        match self {
            Part::Ground | Part::Drive | Part::Strike => FULL,
            _ => HALF,
        }
    }

    fn finish(self) -> Finish {
        let plain = |hall, tones, loudness| Finish {
            hall,
            tones,
            squeeze: None,
            loudness,
        };
        match self {
            Part::Ground => Finish {
                hall: (2.8, 0.55),
                tones: &[
                    Above(26.0),
                    Around(48.0, 1.2, 2.5),
                    Around(190.0, 1.0, -3.5),
                    Around(900.0, 0.7, 5.0),
                    Around(3200.0, 0.8, 3.0),
                ],
                squeeze: Some(Squeeze {
                    over: 0.18,
                    ratio: 2.2,
                    attack: 0.022,
                    release: 0.14,
                    lift: 1.5,
                }),
                loudness: -14.5,
            },
            Part::Drive => Finish {
                hall: (2.4, 0.45),
                tones: &[
                    Above(70.0),
                    Around(190.0, 1.0, -3.0),
                    Around(900.0, 0.7, 5.0),
                    Around(3000.0, 0.8, 3.0),
                ],
                squeeze: Some(Squeeze {
                    over: 0.2,
                    ratio: 2.0,
                    attack: 0.015,
                    release: 0.1,
                    lift: 1.3,
                }),
                loudness: -17.5,
            },
            Part::Bass => plain(
                (2.4, 0.35),
                &[
                    Above(28.0),
                    Around(55.0, 1.0, 2.5),
                    Around(220.0, 1.0, -2.5),
                    Around(1400.0, 0.7, 3.0),
                ],
                -21.9,
            ),
            Part::Motion => plain((2.4, 0.5), &[Above(90.0)], -26.4),
            Part::Chords => plain((3.4, 0.8), &[Above(80.0), Around(250.0, 1.0, -2.0)], -27.4),
            Part::Tune => plain(
                (3.4, 0.8),
                &[
                    Above(60.0),
                    Around(280.0, 1.0, -2.0),
                    Around(1500.0, 0.8, 2.0),
                ],
                -25.4,
            ),
            Part::Crown => plain((3.4, 0.8), &[Above(36.0), Around(250.0, 1.0, -2.0)], -24.4),
            Part::Danger => plain((3.4, 0.8), &[Above(30.0), Around(250.0, 1.0, -1.5)], -23.4),
            Part::Strike => plain((4.0, 0.8), &[Above(26.0)], -14.5),
        }
    }
}

/// The frequency of a tone.
fn hz(pitch: i32) -> f32 {
    440.0 * ((pitch - 69) as f32 / 12.0).exp2()
}

/// An octave up from where a small speaker has nothing left.
fn heard(pitch: i32) -> i32 {
    if pitch < 28 { pitch + 12 } else { pitch }
}

impl Piece {
    /// How long a bar is, in seconds.
    pub fn bar(&self) -> f64 {
        self.len(FULL) as f64 / FULL as f64 / self.bars() as f64
    }

    /// How long the piece is, in seconds.
    pub fn seconds(&self) -> f64 {
        self.len(FULL) as f64 / FULL as f64
    }

    /// Frames of a part that goes round: whole ones at every rate.
    fn len(&self, rate: u32) -> usize {
        let steps = (self.steps * self.bars()) as f64;
        (self.step * steps * FULL as f64 / 64.0).round() as usize * 64 / (FULL / rate) as usize
    }

    /// The drums it is played on.
    pub fn drums(&self) -> Drums {
        Drums {
            seed: self.seed,
            great: OnceLock::new(),
            middle: OnceLock::new(),
            small: OnceLock::new(),
        }
    }

    /// Plays a part.
    pub fn play(&self, part: Part, drums: &Drums) -> Track {
        let rate = part.rate();
        // The strike falls silent long before it would come round.
        let len = match part {
            Part::Strike => (STRIKE.0 * 1.5 * rate as f64) as usize,
            _ => self.len(rate),
        };
        let mut stage = Stage {
            piece: self,
            drums,
            step: self.bar() / self.steps as f64,
            rng: Rng::new(
                self.seed
                    .wrapping_mul(131)
                    .wrapping_add(part as u64 * 977 + 17),
            ),
            mix: Mix::new(rate as f32, len),
        };
        let body = stage.play(part);
        if let Some(body) = body {
            let body = Space::body(&body, rate as f32);
            stage.mix.dry = body.answer(&stage.mix.dry);
            stage.mix.wet = body.answer(&stage.mix.wet);
        }
        stage.play_synths(part);
        if !matches!(
            part,
            Part::Ground | Part::Drive | Part::Danger | Part::Strike
        ) {
            stage.duck();
        }
        let mut sound = stage.finish(&part.finish());
        if part == Part::Strike {
            fade_out(&mut sound, rate);
        } else {
            sound.rotate_right((EARLY * rate as f32) as usize);
        }
        Track {
            rate,
            frames: sound
                .iter()
                .map(|frame| frame.map(|x| (x * 32767.0).round() as i16))
                .collect(),
        }
    }
}

fn fade_out(sound: &mut Vec<Stereo>, rate: u32) {
    sound.truncate((STRIKE.0 * rate as f64) as usize);
    let (len, fade) = (sound.len(), rate as f32 * 1.5);
    for (i, frame) in sound.iter_mut().enumerate() {
        let left = ((len - i) as f32 / fade).min(1.0);
        *frame = frame.map(|x| x * left);
    }
}

/// How loud a sound is on average.
fn level(sound: &[Stereo]) -> f32 {
    let power: f32 = sound
        .chunks(1024)
        .map(|part| part.iter().flatten().map(|x| x * x).sum::<f32>())
        .sum();
    (power / sound.len() as f32).sqrt()
}

/// A part while it is played.
struct Stage<'a> {
    piece: &'a Piece,
    drums: &'a Drums,
    /// Seconds a step takes.
    step: f64,
    rng: Rng,
    mix: Mix,
}

impl Stage<'_> {
    fn time(&self, step: usize) -> f64 {
        step as f64 * self.step
    }

    /// How hard all play in a bar.
    fn force(&self, bar: usize) -> f64 {
        match self.piece.section(bar) {
            Section::A => 0.88,
            Section::Again => 0.94,
            Section::B => 0.8,
            Section::Top => 1.0,
        }
    }

    /// Stretches of one chord, two bars long at most: the first bar and the seconds from there.
    fn spans(&self) -> Vec<(usize, f64)> {
        let chords = &self.piece.chords;
        let bar = self.time(self.piece.steps);
        let mut spans = Vec::new();
        let mut at = 0;
        while at < chords.len() {
            let goes_on = (at + 1) % SECTION != 0 && chords.get(at + 1) == Some(&chords[at]);
            let bars = if goes_on { 2 } else { 1 };
            spans.push((at, bar * bars as f64));
            at += bars;
        }
        spans
    }

    fn start(&self, bar: usize) -> f64 {
        self.time(bar * self.piece.steps)
    }

    /// Lets players play a tone.
    fn say(&mut self, who: &Players, pitch: i32, at: f64, len: f64, force: f64) {
        who.play(&mut self.mix, &mut self.rng, hz(pitch), at, len, force);
    }

    /// Lets the orchestra or the drums play a part. Returns what colours them.
    fn play(&mut self, part: Part) -> Option<Body> {
        match part {
            Part::Ground => self.ground(),
            Part::Drive => self.drive(),
            Part::Bass => self.bass(),
            Part::Motion => self.motion(),
            Part::Chords => self.chords(),
            Part::Tune => self.tune(),
            Part::Crown => self.crown(),
            Part::Danger => self.danger(),
            Part::Strike => self.strike(),
        }
        Some(match part {
            Part::Ground | Part::Drive => SHELL,
            Part::Bass => wood(12),
            Part::Motion => wood(23),
            Part::Chords if !self.piece.colours.horns => wood(34),
            Part::Danger => wood(45),
            Part::Strike => return None,
            _ => HORN,
        })
    }

    fn ground(&mut self) {
        let (piece, drums) = (self.piece, self.drums);
        let (steps, beat) = (piece.steps, piece.beat);
        let (mut great, mut middle) = (Drummers::new(drums.great()), Drummers::new(drums.middle()));
        for bar in 0..piece.bars() {
            let start = self.start(bar);
            let (section, b) = (piece.section(bar), bar % SECTION);
            let force = self.force(bar);
            let thin = section == Section::B && b < 4;
            let builds = section == Section::B && b >= 6;
            let ends = usize::from(b % 4 == 3);
            let step = self.step;
            let (mix, rng) = (&mut self.mix, &mut self.rng);
            let mut hit = |drummers: &mut Drummers, step_at: f64, force: f64| {
                drummers.hit(mix, rng, start + step_at * step, force);
            };

            for (i, f) in strokes(piece.groove.great[ends]) {
                hit(&mut great, i as f64, f * force);
                if f > 0.7 {
                    hit(&mut middle, i as f64, f * force * 0.7);
                }
            }
            if builds {
                // Two bars that grow, and hold their breath for the last beat.
                let from = (b - 6) * steps;
                for i in 0..steps {
                    let x = (from + i) as f64 / (2 * steps) as f64;
                    if from + i < 2 * steps - beat && (i % 2 == 0 || x > 0.45) {
                        hit(&mut middle, i as f64, 0.3 + 0.7 * x);
                    }
                }
                continue;
            }
            if !thin {
                for (i, f) in strokes(piece.groove.middle[ends]) {
                    hit(&mut middle, i as f64, f * force);
                }
                // Every second bar answers the one before it.
                if b % 2 == 1 {
                    for i in [beat + beat / 2, steps - beat - 1, steps - beat / 2] {
                        hit(&mut middle, i as f64, 0.62 * force);
                    }
                }
                if b % 4 == 2 {
                    hit(&mut great, (steps - 2) as f64, 0.72 * force);
                }
                if matches!(section, Section::Top | Section::Again) {
                    for i in (1..steps).step_by(2) {
                        let f = 0.36 + 0.12 * (i % beat) as f64 / beat as f64;
                        hit(&mut middle, i as f64, f * force);
                    }
                }
                if b == 3 {
                    // A roll into the second half.
                    for i in 0..beat * 2 {
                        let x = i as f64 / (beat * 2) as f64;
                        hit(
                            &mut middle,
                            (steps - beat) as f64 + i as f64 * 0.5,
                            0.35 + 0.55 * x,
                        );
                    }
                    hit(&mut great, (steps - beat) as f64, 0.8);
                }
            }
            if b == 7 {
                for i in 0..beat {
                    hit(
                        &mut middle,
                        (steps - beat + i) as f64,
                        0.7 + 0.08 * i as f64,
                    );
                }
            }
        }
    }

    fn drive(&mut self) {
        let (piece, drums) = (self.piece, self.drums);
        let (mut small, mut middle) = (Drummers::new(drums.small()), Drummers::new(drums.middle()));
        for bar in 0..piece.bars() {
            let section = piece.section(bar);
            if section == Section::B && bar % SECTION < 4 {
                continue;
            }
            let (start, force) = (self.start(bar), self.force(bar));
            for (i, f) in strokes(piece.groove.small) {
                let accent = if piece.accents.contains(&i) { 0.2 } else { 0.0 };
                let at = start + self.time(i);
                let f = (f * 1.25 + accent).min(1.0) * force;
                small.hit(&mut self.mix, &mut self.rng, at, f);
            }
            for (i, f) in strokes(piece.groove.middle[1]) {
                let at = start + self.time(i);
                middle.hit(&mut self.mix, &mut self.rng, at, f * force * 0.7);
            }
            if (piece.has_iron() || section == Section::Top)
                && let Some(last) = piece.accents.last()
            {
                let at = start + self.time(*last);
                iron(&mut self.mix, &mut self.rng, at, 0.9 * force as f32);
            }
        }
    }

    fn bass(&mut self) {
        let piece = self.piece;
        for note in &piece.bass {
            let (at, len) = (self.time(note.at), self.time(note.len) * 0.75);
            let force = note.force * self.force(note.at / piece.steps);
            let low = if note.pitch < 30 { 12 } else { 0 };
            self.say(&DIGGING, note.pitch + low, at, len, force);
            self.say(&DIGGING, note.pitch + 12, at, len, force * 0.6);
        }
        for (bar, len) in self.spans() {
            let (root, at, len) = (piece.root(bar), self.start(bar), len * 0.97);
            let force = self.force(bar);
            self.say(&GROWL, heard(root), at, len, 0.8 * force);
            self.say(&DARK, root + 12, at, len, 0.7 * force);
            sub(&mut self.mix, hz(heard(root)), at, len, 0.75 * force);
        }
    }

    /// The tone of the running figure, where it lies low.
    fn figure(note: &Note) -> i32 {
        note.pitch - if note.pitch > 60 { 12 } else { 0 }
    }

    fn motion(&mut self) {
        let piece = self.piece;
        for note in &piece.motion {
            let force = note.force * self.force(note.at / piece.steps);
            let (at, len) = (self.time(note.at), self.step * 0.6);
            self.say(&DIGGING, Self::figure(note), at, len, force);
        }
    }

    fn chords(&mut self) {
        let piece = self.piece;
        for (bar, len) in self.spans() {
            let (at, force) = (self.start(bar), self.force(bar));
            for pitch in &piece.voices[bar][..3] {
                self.say(&DARK, *pitch, at, len * 0.97, force);
                if piece.colours.choir {
                    self.say(&MONKS, pitch - 12, at, len * 0.95, 0.8 * force);
                }
            }
        }
        if !piece.colours.stabs {
            return;
        }
        for stab in &piece.stabs {
            let bar = stab.at / piece.steps;
            if piece.section(bar) == Section::B && bar % SECTION < 6 {
                continue;
            }
            let (at, len) = (self.time(stab.at), self.time(stab.len) * 0.8);
            let force = stab.force * self.force(bar) * 0.85;
            for over in [12, 19] {
                self.say(&TROMBONES, piece.root(bar) + over, at, len, force);
            }
        }
    }

    fn tune(&mut self) {
        let piece = self.piece;
        for note in &piece.tune {
            let (at, len) = (self.time(note.at), self.time(note.len) * 0.95);
            let force = self.force(note.at / piece.steps);
            self.say(&TROMBONES, note.pitch, at, len, force);
            self.say(&TROMBONES, note.pitch - 12, at, len, force * 0.8);
            let along = if piece.colours.sung { &MONKS } else { &DARK };
            self.say(along, note.pitch, at, len, force * 0.7);
        }
    }

    fn crown(&mut self) {
        let piece = self.piece;
        for note in &piece.counter {
            let (at, len) = (self.time(note.at), self.time(note.len) * 0.95);
            let force = self.force(note.at / piece.steps) * 0.7;
            self.say(&TROMBONES, note.pitch, at, len, force);
        }
        let many = Players {
            count: 8,
            spread: 12.0,
            ..TROMBONES
        };
        for (bar, len) in self.spans() {
            let (at, force) = (self.start(bar), self.force(bar));
            let root = piece.root(bar);
            let root = if root < 30 { root + 12 } else { root };
            for (over, f) in [(0, 1.0), (7, 0.6), (12, 0.8)] {
                self.say(&many, root + over, at, len * 0.8, f * force);
            }
            if piece.section(bar) == Section::Top {
                for over in [12, 19] {
                    self.say(&MONKS, root + over, at, len * 0.95, 0.9);
                }
            }
        }
        for bar in (0..piece.bars()).step_by(SECTION) {
            let at = self.start(bar);
            gong(&mut self.mix, &mut self.rng, at, 0.8);
        }
    }

    fn danger(&mut self) {
        let piece = self.piece;
        let mut great = Drummers::new(self.drums.great());
        for bar in 0..piece.bars() {
            let beat = self.start(bar) + self.time(piece.steps / 2 + piece.beat / 2);
            for (late, force) in [(0.0, 0.6), (0.19, 0.45)] {
                great.hit(&mut self.mix, &mut self.rng, beat + late, force);
            }
        }
        for (bar, len) in self.spans() {
            let at = self.start(bar);
            // It leans on the chord from the tone above, and gives way.
            let rest = piece.voices[bar][1];
            let scale = piece.mode.scale(&piece.chords[bar]);
            let near = scale.contains(&(rest + 1 - piece.key).rem_euclid(12));
            let above = rest + if near { 1 } else { 2 };
            for (pitch, from, to) in [(above, 0.0, 0.45), (rest, 0.45, 0.97)] {
                let (at, len) = (at + len * from, len * (to - from));
                self.say(&DARK, pitch, at, len, 1.0);
                self.say(&TROMBONES, pitch - 12, at, len, 0.6);
            }
            self.say(&MONKS, piece.root(bar) + 12, at, len * 0.95, 1.0);
        }
    }

    fn strike(&mut self) {
        let (drums, at) = (self.drums, STRIKE.1);
        Drummers::new(drums.great()).hit(&mut self.mix, &mut self.rng, at, 1.2);
        Drummers::new(drums.middle()).hit(&mut self.mix, &mut self.rng, at, 1.0);
        gong(&mut self.mix, &mut self.rng, at, 1.0);
        let key = self.piece.key;
        let low = if key < 30 { key + 12 } else { key };
        let many = Players {
            count: 8,
            spread: 14.0,
            release: 0.9,
            bright: 1.0,
            ..TROMBONES
        };
        for (over, force) in [(0, 1.0), (7, 0.7), (12, 0.9)] {
            self.say(&many, low + over, at, 2.0, force);
        }
        sub(&mut self.mix, hz(low), at, 2.4, 0.9);
    }

    /// Lets the synthesizers play along and puts the orchestra behind them.
    fn play_synths(&mut self, part: Part) {
        // How loud the orchestra is beside them.
        let share = match part {
            Part::Bass => 0.5,
            Part::Tune | Part::Crown => 0.45,
            Part::Motion | Part::Chords => 0.35,
            Part::Strike => 1.0,
            Part::Ground | Part::Drive | Part::Danger => return,
        };
        let room = Mix::new(self.mix.rate, self.mix.dry.len());
        let orchestra = std::mem::replace(&mut self.mix, room);
        for (synth, mut tones) in self.hum_part(part) {
            // Those of one length go together.
            tones.sort_by(|a, b| a.len.total_cmp(&b.len));
            synth.play(&mut self.mix, &mut self.rng, &tones);
        }
        let share = if part == Part::Strike {
            share
        } else {
            share * level(&self.mix.dry) / level(&orchestra.dry).max(1e-9)
        };
        for (to, from, gain) in [
            (&mut self.mix.dry, &orchestra.dry, share * 0.7),
            (&mut self.mix.wet, &orchestra.wet, share * 1.3),
        ] {
            for (to, from) in to.iter_mut().zip(from) {
                to[0] += from[0] * gain;
                to[1] += from[1] * gain;
            }
        }
    }

    /// A tone for a synthesizer in a bar. Over every section they open further.
    fn hum(&self, bar: usize, pitch: i32, at: f64, len: f64, force: f64) -> Played {
        let top = self.piece.section(bar) == Section::Top;
        Played {
            hz: hz(pitch),
            at,
            len,
            force: force * self.force(bar),
            open: 0.65 + 0.8 * (bar % SECTION) as f64 / 7.0 + if top { 0.35 } else { 0.0 },
        }
    }

    /// The same for a note.
    fn hum_note(&self, note: &Note, pitch: i32, share: f64, force: f64) -> Played {
        let (at, len) = (self.time(note.at), self.time(note.len) * share);
        self.hum(note.at / self.piece.steps, pitch, at, len, force)
    }

    /// Lets the synthesizers of a part play, each its tones.
    fn hum_part(&self, part: Part) -> Vec<(&'static Synth, Vec<Played>)> {
        let piece = self.piece;
        let spans = || self.spans().into_iter();
        match part {
            Part::Bass => {
                let pulse = piece.bass.iter();
                let pulse = pulse.map(|n| self.hum_note(n, heard(n.pitch), 0.7, n.force));
                let drone = spans().map(|(bar, len)| {
                    self.hum(
                        bar,
                        heard(piece.root(bar)),
                        self.start(bar),
                        len * 0.98,
                        0.8,
                    )
                });
                vec![(&PULSE, pulse.collect()), (&DRONE, drone.collect())]
            }
            Part::Motion => {
                let tick = piece.motion.iter();
                let tick = tick.map(|n| self.hum_note(n, Self::figure(n), 0.6, n.force));
                vec![(&TICK, tick.collect())]
            }
            Part::Chords => {
                let haze = spans().flat_map(|(bar, len)| {
                    piece.voices[bar][..3]
                        .iter()
                        .map(move |pitch| self.hum(bar, *pitch, self.start(bar), len * 0.98, 1.0))
                });
                vec![(&HAZE, haze.collect())]
            }
            Part::Tune => {
                let voice = piece.tune.iter().flat_map(|n| {
                    [(0, 0.8), (-12, 1.0)]
                        .map(|(over, force)| self.hum_note(n, n.pitch + over, 0.96, force))
                });
                vec![(&VOICE, voice.collect())]
            }
            Part::Crown => {
                let blast = spans().flat_map(|(bar, len)| {
                    let root = heard(piece.root(bar));
                    [(0, 1.0), (7, 0.5), (12, 0.75)].map(|(over, force)| {
                        self.hum(bar, root + over, self.start(bar), len * 0.85, force)
                    })
                });
                vec![(&BLAST, blast.collect())]
            }
            Part::Strike => {
                let blast = [(0, 1.0), (7, 0.6), (12, 0.9)].map(|(over, force)| Played {
                    hz: hz(heard(piece.key) + over),
                    at: STRIKE.1,
                    len: 2.4,
                    force,
                    open: 1.3,
                });
                vec![(&BLAST, blast.to_vec())]
            }
            Part::Ground | Part::Drive | Part::Danger => Vec::new(),
        }
    }

    /// Steps back for a moment whenever a great drum is struck hard, so that the drum has room.
    fn duck(&mut self) {
        let rate = self.mix.rate;
        let shape: Vec<f32> = (0..(0.5 * rate) as usize)
            .map(|i| {
                let t = i as f32 / rate;
                1.0 - 0.45 * (-t / 0.13).exp() * (t / 0.004).min(1.0)
            })
            .collect();
        let mut gains = vec![1.0f32; self.mix.dry.len()];
        let len = gains.len();
        for bar in 0..self.piece.bars() {
            let ends = usize::from(bar % 4 == 3);
            for (i, force) in strokes(self.piece.groove.great[ends]) {
                if force < 0.75 {
                    continue;
                }
                let at = self.mix.sample(self.start(bar) + self.time(i));
                for (j, gain) in shape.iter().enumerate() {
                    let to = &mut gains[(at + j) % len];
                    *to = to.min(*gain);
                }
            }
        }
        for (frame, gain) in self.mix.dry.iter_mut().zip(&gains) {
            *frame = frame.map(|x| x * gain);
        }
    }

    /// Puts the part into its hall and makes it ready to be heard.
    fn finish(self, how: &Finish) -> Vec<Stereo> {
        let Mix { rate, dry, wet } = self.mix;
        let (seconds, gain) = how.hall;
        let mut sound = Space::hall(seconds, rate).answer(&wet);
        for (to, from) in sound.iter_mut().zip(&dry) {
            *to = [to[0] * gain + from[0], to[1] * gain + from[1]];
        }
        if let Some(squeezed) = &how.squeeze {
            let peak = sound.iter().flatten().fold(1e-9f32, |a, x| a.max(x.abs()));
            for frame in &mut sound {
                *frame = frame.map(|x| x * 0.95 / peak);
            }
            colour(&mut sound, rate, how.tones);
            squeeze(&mut sound, rate, squeezed);
        } else {
            colour(&mut sound, rate, how.tones);
        }
        let gain = how.loudness - loudness(&sound, rate);
        colour(&mut sound, rate, &TOGETHER);
        finish(&mut sound, rate, 10f32.powf(gain / 20.0));
        sound
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parts_go_round_together_and_without_a_break() {
        let piece = Piece::compose(5);
        let drums = piece.drums();
        for part in [Part::Ground, Part::Chords, Part::Danger] {
            let track = piece.play(part, &drums);
            let seconds = track.frames.len() as f64 / f64::from(track.rate);
            assert_eq!(seconds, piece.seconds(), "{part:?}");

            // From the last frame to the first is a step like those around it.
            let step = |a: [i16; 2], b: [i16; 2]| (i32::from(a[0]) - i32::from(b[0])).abs();
            let frames = &track.frames;
            let last = frames.len() - 1;
            let largest = frames[..2000]
                .windows(2)
                .chain(frames[last - 2000..].windows(2))
                .map(|pair| step(pair[0], pair[1]))
                .max();
            assert!(Some(step(frames[last], frames[0])) <= largest, "{part:?}");
            assert!(frames.iter().flatten().any(|x| x.unsigned_abs() > 1000));
        }
    }

    #[test]
    fn the_strike_ends_in_silence() {
        let piece = Piece::compose(2);
        let track = piece.play(Part::Strike, &piece.drums());
        assert!(
            track
                .frames
                .last()
                .is_some_and(|end| end.iter().all(|x| x.abs() < 4))
        );
    }
}
