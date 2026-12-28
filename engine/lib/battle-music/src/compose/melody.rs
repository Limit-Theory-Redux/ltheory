//! Lines that can be sung over the chords.

use super::Note;
use super::harmony::{Chord, Mode};

/// A tone that is still to be found.
pub(crate) struct Slot {
    /// When it starts and how long it is, in steps.
    pub at: usize,
    pub len: usize,
    /// How high it is wanted.
    pub want: f64,
    /// Whether it stands on a strong beat, and so on a tone of the chord.
    pub strong: bool,
    /// The only tones it may be, in half steps over the key tone, where a phrase comes to rest.
    pub rest: Option<Vec<i32>>,
}

/// What a line is sung over.
pub(crate) struct Ground<'a> {
    pub key: i32,
    pub mode: Mode,
    /// One for each bar.
    pub chords: &'a [Chord],
    /// Steps in a bar and in a beat.
    pub steps: usize,
    pub beat: usize,
}

impl Ground<'_> {
    fn tone(&self, p: i32) -> i32 {
        (p - self.key).rem_euclid(12)
    }

    fn in_chord(&self, at: usize, p: i32) -> bool {
        self.chords[at / self.steps].tones().contains(&self.tone(p))
    }

    /// How badly a tone fits its slot, and another line that sings at the same time.
    fn alone(&self, slot: &Slot, other: Option<&[Note]>, p: i32) -> f64 {
        let mut cost = (p as f64 - slot.want).abs() * 1.1;
        if !self.in_chord(slot.at, p) {
            cost += if slot.strong {
                60.0
            } else if slot.len > self.beat {
                40.0
            } else {
                2.0
            };
        }
        if let Some(rest) = &slot.rest
            && !rest.contains(&self.tone(p))
        {
            cost += 80.0;
        }
        let Some(other) = other else {
            return cost;
        };
        for t in (slot.at..slot.at + slot.len).step_by(2) {
            if let Some(q) = sung(other, t) {
                let harsh = match (q - p).rem_euclid(12) {
                    3 | 4 | 8 | 9 => 0.0,
                    0 => 2.0,
                    7 | 5 => 1.0,
                    1 | 11 => 12.0,
                    6 => 5.0,
                    _ => 4.0,
                };
                cost += harsh * 2.0 / (slot.len as f64).max(2.0) * 2.0;
                if q - p < 3 {
                    cost += 8.0;
                }
            }
        }
        cost
    }

    /// How badly a tone follows another.
    fn after(&self, slots: [&Slot; 2], other: Option<&[Note]>, a: i32, b: i32) -> f64 {
        let leap = (b - a).abs();
        let mut cost = match leap {
            0 => 2.5,
            1 | 2 => 0.0,
            3 | 4 => 1.0,
            5 => 2.0,
            7 => 3.0,
            12 => 5.0,
            6 | 8..=11 => 45.0,
            _ => 120.0,
        };
        if leap == 3 && matches!((self.tone(a), self.tone(b)), (8, 11) | (11, 8)) {
            cost += 45.0;
        }
        if !self.in_chord(slots[0].at, a) && leap > 2 {
            cost += 30.0;
        }
        if !self.in_chord(slots[1].at, b) && (leap > 2 || leap == 0) {
            cost += 30.0;
        }
        // The leading tone goes home.
        if self.tone(a) == 11 && self.chords[slots[1].at / self.steps].root == 0 && b - a != 1 {
            cost += 20.0;
        }
        if let Some(other) = other
            && let (Some(x), Some(y)) = (sung(other, slots[0].at), sung(other, slots[1].at))
        {
            let (before, after) = ((x - a).rem_euclid(12), (y - b).rem_euclid(12));
            if before == after
                && (before == 0 || before == 7)
                && a != b
                && x != y
                && (x - y).signum() == (a - b).signum()
            {
                cost += 150.0;
            }
            if (x - y).signum() == (b - a).signum() {
                cost -= 1.0;
            }
        }
        cost
    }

    /// The best line through the wanted heights, from `low` to `high`: strong beats on tones of the chord, others in
    /// passing, leaps answered. `other` is a line it goes against.
    pub fn line(&self, low: i32, high: i32, slots: &[Slot], other: Option<&[Note]>) -> Vec<Note> {
        let sets: Vec<Vec<i32>> = slots
            .iter()
            .map(|slot| {
                let scale = self.mode.scale(&self.chords[slot.at / self.steps]);
                (low..=high)
                    .filter(|p| scale.contains(&self.tone(*p)))
                    .collect()
            })
            .collect();
        let alone = |i: usize, p: i32| self.alone(&slots[i], other, p);
        let after = |i: usize, a: i32, b: i32| self.after([&slots[i - 1], &slots[i]], other, a, b);

        // For every pair of tones in a row the cheapest way there, so that a leap knows what comes after it.
        let mut cost: Vec<Vec<f64>> = vec![Vec::new()];
        for a in &sets[0] {
            for b in &sets[1] {
                cost[0].push(alone(0, *a) + alone(1, *b) + after(1, *a, *b));
            }
        }
        let mut from: Vec<Vec<usize>> = vec![Vec::new()];
        for i in 2..slots.len() {
            let (aa, bb, cc) = (&sets[i - 2], &sets[i - 1], &sets[i]);
            let own: Vec<f64> = cc.iter().map(|c| alone(i, *c)).collect();
            let mut costs = vec![f64::MAX; bb.len() * cc.len()];
            let mut origins = vec![0; bb.len() * cc.len()];
            for (y, b) in bb.iter().enumerate() {
                for (z, c) in cc.iter().enumerate() {
                    let here = own[z] + after(i, *b, *c);
                    let to = y * cc.len() + z;
                    for (x, a) in aa.iter().enumerate() {
                        let sum = cost[i - 2][x * bb.len() + y] + unanswered(*a, *b, *c) + here;
                        if sum < costs[to] {
                            (costs[to], origins[to]) = (sum, x);
                        }
                    }
                }
            }
            cost.push(costs);
            from.push(origins);
        }

        let last = &cost[slots.len() - 2];
        let mut at = (0..last.len())
            .min_by(|a, b| last[*a].total_cmp(&last[*b]))
            .unwrap_or(0);
        let mut line = vec![0; slots.len()];
        for i in (1..slots.len()).rev() {
            let (y, z) = (at / sets[i].len(), at % sets[i].len());
            line[i] = sets[i][z];
            line[i - 1] = sets[i - 1][y];
            if i >= 2 {
                at = from[i - 1][at] * sets[i - 1].len() + y;
            }
        }
        slots
            .iter()
            .zip(line)
            .map(|(slot, pitch)| Note {
                at: slot.at,
                len: slot.len,
                pitch,
                force: 1.0,
            })
            .collect()
    }
}

/// How bad three tones in a row are: a leap wants to be answered by a step back, and nothing stands still.
fn unanswered(a: i32, b: i32, c: i32) -> f64 {
    let (first, second) = (b - a, c - b);
    if first.abs() > 4 {
        if second != 0 && first.signum() == second.signum() {
            16.0 + second.abs() as f64
        } else if second.abs() > 4 {
            12.0
        } else {
            0.0
        }
    } else if first == 0 && second == 0 {
        14.0
    } else {
        0.0
    }
}

/// The tone a line sings at a step.
pub(crate) fn sung(line: &[Note], at: usize) -> Option<i32> {
    let next = line.partition_point(|note| note.at <= at);
    let note = &line[next.checked_sub(1)?];
    (at < note.at + note.len).then_some(note.pitch)
}
