//! Reads the finished notes and names every rule they break.

use super::harmony::parallels;
use super::{Note, Piece, SECTION, Section};

impl Piece {
    pub(crate) fn faults(&self) -> Vec<&'static str> {
        let mut faults = Vec::new();
        for line in [&self.tune, &self.counter] {
            self.judge_line(line, &mut faults);
        }
        self.judge_together(&mut faults);
        self.judge_tune(&mut faults);

        if self.chords[self.bars() - 1].root != 7 && self.chords[self.bars() - 1].root != 10 {
            faults.push("the end doesn't lead back");
        }
        let mut kinds: Vec<(i32, i32)> = self.chords.iter().map(|c| (c.root, c.third)).collect();
        kinds.sort_unstable();
        kinds.dedup();
        if kinds.len() < 4 {
            faults.push("too few chords");
        }
        faults
    }

    fn tone(&self, pitch: i32) -> i32 {
        (pitch - self.key).rem_euclid(12)
    }

    fn in_chord(&self, note: &Note) -> bool {
        let chord = &self.chords[note.at / self.steps];
        chord.tones().contains(&self.tone(note.pitch))
    }

    /// Whether it can be sung.
    fn judge_line(&self, line: &[Note], faults: &mut Vec<&'static str>) {
        for pair in line.windows(2) {
            let leap = (pair[1].pitch - pair[0].pitch).abs();
            if leap == 6 || (8..=11).contains(&leap) || leap > 12 {
                faults.push("a leap that can't be sung");
            }
            if !self.in_chord(&pair[0]) && leap > 2 {
                faults.push("a passing tone that doesn't pass");
            }
            let tones = (self.tone(pair[0].pitch), self.tone(pair[1].pitch));
            if leap == 3 && matches!(tones, (8, 11) | (11, 8)) {
                faults.push("a stretched second");
            }
        }
        for three in line.windows(3) {
            let first = three[1].pitch - three[0].pitch;
            let second = three[2].pitch - three[1].pitch;
            if first.abs() > 4 && second != 0 && first.signum() == second.signum() {
                faults.push("a leap without an answer");
            }
        }
        for note in line {
            let strong = self.beats.contains(&(note.at % self.steps)) && note.len >= self.beat;
            if strong && !self.in_chord(note) {
                faults.push("a foreign tone on a strong beat");
            }
        }
    }

    /// How the voices go together from bar to bar.
    fn judge_together(&self, faults: &mut Vec<&'static str>) {
        let bass = |bar: usize| self.chords[bar].root % 12 + self.key;
        let last = |line: &[Note], at: usize| {
            let next = line.partition_point(|note| note.at <= at);
            line[next.saturating_sub(1)].pitch
        };
        for bar in 1..self.bars() {
            let (from, to) = (&self.voices[bar - 1], &self.voices[bar]);
            if parallels(from, to, bass(bar - 1), bass(bar)) > 0 {
                faults.push("fifths or octaves in a row");
            }
            let at = bar * self.steps;
            let (x, y) = (last(&self.tune, at - 1), last(&self.tune, at));
            let (u, v) = (last(&self.counter, at - 1), last(&self.counter, at));
            let (before, after) = ((x - u).rem_euclid(12), (y - v).rem_euclid(12));
            if before == after && (before == 0 || before == 7) && x != y && u != v {
                faults.push("tune and second voice run in fifths or octaves");
            }
            if v >= y {
                faults.push("the second voice crosses the tune");
            }
        }
    }

    /// Whether the tune goes somewhere.
    fn judge_tune(&self, faults: &mut Vec<&'static str>) {
        let pitches = || self.tune.iter().map(|note| note.pitch);
        let (low, high) = (pitches().min().unwrap_or(0), pitches().max().unwrap_or(0));
        let late = |note: &Note| {
            matches!(
                self.sections[note.at / self.steps / SECTION],
                Section::Top | Section::B
            )
        };
        if !self.tune.iter().filter(|n| n.pitch == high).all(late) {
            faults.push("the highest tone comes too early");
        }
        let still = self
            .tune
            .windows(3)
            .filter(|w| w[0].pitch == w[1].pitch && w[1].pitch == w[2].pitch)
            .count();
        if still > self.bars() / 8 {
            faults.push("a tune that stands still");
        }
        if high - low < 9 {
            faults.push("a tune without reach");
        }
    }
}
