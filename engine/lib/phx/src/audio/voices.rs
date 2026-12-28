//! Which sounds are heard when more want to be than can: a choice made once a frame, without the output
//! device, so that it can be tested.

use crate::math::Position;

/// How much louder than the quietest one playing a newcomer must be to take its place, in dB. Without it two
/// sounds of about equal loudness would take turns every frame.
const NEWCOMER_DB: f32 = 3.0;
/// Seconds within which one source's equal sounds are one event to the ear.
const TOGETHER: f64 = 0.05;
/// The most a volley is louder than one of its shots, in dB.
const VOLLEY_DB: f32 = 4.0;
/// How far a sound reaches, in the distance up to which it is at full strength.
const FARTHEST: f64 = 100.0;
/// The highest frequency of a sound just beyond its reach, in Hz, and how fast that sinks with the distance.
const DULL_FROM: f64 = 16_000.0;
const DULL_BY: f64 = 0.65;
/// Quieter than this at the ear a sound gets no voice, in LUFS.
const INAUDIBLE: f32 = -66.0;

/// The rumbling beds distant fights are heard as, and the seconds in which one calms down.
pub(crate) const STORMS: usize = 3;
const STORM_SECONDS: f64 = 1.5;

/// Who makes a sound; each has voices of its own, which the others can't take.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Part {
    /// What lasts of the player's ship: its engine, the hum of its cabin.
    Engine,
    /// What happens to the player's ship and what it does.
    Own,
    /// Everything else, heard from where it is.
    World,
    /// Fights too far or too many for voices of their own.
    Distant,
    /// The place around: wind, a station's hum.
    Around,
    /// Clicks, radio and signals.
    Interface,
}

pub(crate) const PARTS: [(Part, usize); 6] = [
    (Part::Engine, 7),
    (Part::Own, 9),
    (Part::World, 19),
    (Part::Distant, STORMS),
    (Part::Around, 2),
    (Part::Interface, 4),
];

/// Something that sounds, or wants to.
#[derive(Debug, Clone)]
pub(crate) struct Voice {
    pub sound: usize,
    /// Whether it lasts until it is stopped. One that doesn't is over once it has ended or lost its slot.
    pub looped: bool,
    pub part: Part,
    /// Who made it, to tell a volley from two ships' shots; 0 for nobody.
    pub source: u32,
    pub position: Position,
    /// How loud it is up close, in LUFS.
    pub loudness: f32,
    /// How much of that comes from the caller, in dB.
    pub gain: f32,
    pub pitch: f32,
    /// The distance up to which it is at full strength.
    pub reach: f64,
    /// The highest frequency heard, in Hz.
    pub muffle: f32,
    /// The number by which it can be changed and stopped; 0 if it can't.
    pub id: u32,
    pub born: f64,
    /// How many equal ones it stands for.
    pub count: u32,
    /// Its place among the output's, once it is heard.
    pub slot: Option<usize>,
}

/// How much a sound loses over `distance`, in dB: none up to `reach`, then 6 for each doubling, and all of it
/// at a hundred times the reach.
pub(crate) fn falloff(distance: f64, reach: f64) -> f32 {
    let far = distance / reach.max(1e-6);
    if far <= 1.0 {
        return 0.0;
    }
    if far >= FARTHEST {
        return -200.0;
    }
    // The last half fades out the rest.
    let edge = ((FARTHEST - far) / (FARTHEST / 2.0)).min(1.0);
    (20.0 * (edge / far).log10()) as f32
}

/// The highest frequency left of a sound at `distance`, in Hz: far ones are duller, which tells them from quiet
/// near ones. All of it up to `reach`.
pub(crate) fn dull(distance: f64, reach: f64) -> f32 {
    let far = distance / reach.max(1e-6);
    if far <= 1.0 {
        return f32::MAX;
    }
    (DULL_FROM * far.powf(-DULL_BY)) as f32
}

impl Voice {
    /// What a volley adds to one shot, in dB.
    pub fn volley(&self) -> f32 {
        (6.0 * (self.count as f32).log10()).min(VOLLEY_DB)
    }

    /// How far it is weakened on its way to the ear, in dB.
    pub fn loss(&self, ear: Position) -> f32 {
        match self.part {
            Part::Engine | Part::Own | Part::Around | Part::Interface => 0.0,
            Part::World | Part::Distant => falloff(self.position.distance(ear), self.reach),
        }
    }

    /// The highest frequency heard of it at the ear, in Hz.
    pub fn clear(&self, ear: Position) -> f32 {
        match self.part {
            Part::World => self
                .muffle
                .min(dull(self.position.distance(ear), self.reach)),
            _ => self.muffle,
        }
    }

    /// How loud it is at the ear, in LUFS.
    pub fn heard(&self, ear: Position) -> f32 {
        self.loudness + self.gain + self.volley() + self.loss(ear)
    }
}

/// A distant fight: where most of it happens, and how loud it is.
#[derive(Debug, Clone, Copy)]
pub(crate) struct Storm {
    pub position: Position,
    power: f64,
}

impl Storm {
    /// In LUFS.
    pub fn loudness(&self) -> f32 {
        (10.0 * self.power.max(1e-12).log10()) as f32
    }
}

/// What has changed since the last choice.
#[derive(Debug, Default)]
pub(crate) struct Changes {
    /// Places in [`Voices::list`] of those that are heard from now on.
    pub start: Vec<usize>,
    /// Output slots that are free again: they fall silent, or their sound has ended.
    pub stop: Vec<usize>,
}

#[derive(Default)]
pub(crate) struct Voices {
    pub list: Vec<Voice>,
    pub storms: [Option<Storm>; STORMS],
    now: f64,
    order: Vec<(f32, usize)>,
}

impl Voices {
    /// Asks for a sound. One that its source made a moment ago is made stronger instead.
    pub fn want(&mut self, mut voice: Voice) {
        voice.born = self.now;
        if voice.source != 0 && voice.id == 0 {
            let same = self.list.iter_mut().find(|other| {
                other.sound == voice.sound
                    && other.source == voice.source
                    && other.id == 0
                    && self.now - other.born < TOGETHER
            });
            if let Some(same) = same {
                same.count += 1;
                same.gain = same.gain.max(voice.gain);
                return;
            }
        }
        self.list.push(voice);
    }

    /// Chooses who is heard from `ear`. `ended` tells whether the sound in a slot has come to its end.
    pub fn choose(
        &mut self,
        seconds: f64,
        ear: Position,
        ended: impl Fn(usize) -> bool,
        changes: &mut Changes,
    ) {
        self.now += seconds;
        changes.start.clear();
        changes.stop.clear();
        self.list.retain(|voice| match voice.slot {
            Some(slot) if !voice.looped && ended(slot) => {
                changes.stop.push(slot);
                false
            }
            _ => true,
        });
        self.calm(seconds);

        for (part, room) in PARTS {
            self.order.clear();
            for (i, voice) in self.list.iter().enumerate() {
                if voice.part == part {
                    let mut rank = voice.heard(ear);
                    if rank < INAUDIBLE {
                        rank = f32::NEG_INFINITY;
                    } else if voice.slot.is_some() {
                        rank += NEWCOMER_DB;
                    }
                    self.order.push((rank, i));
                }
            }
            // The louder first; of two alike the elder.
            self.order
                .sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)));
            for (place, (rank, i)) in self.order.iter().enumerate() {
                let voice = &mut self.list[*i];
                let heard = place < room && *rank > f32::NEG_INFINITY;
                match voice.slot {
                    None if heard => changes.start.push(*i),
                    Some(slot) if !heard => {
                        voice.slot = None;
                        changes.stop.push(slot);
                    }
                    _ => {}
                }
            }
        }

        // What ends by itself and got no voice is over; of others' shots the storms keep the noise.
        for i in 0..self.list.len() {
            let voice = &self.list[i];
            if !voice.looped && voice.slot.is_none() && !changes.start.contains(&i) {
                let heard = voice.heard(ear);
                if voice.part == Part::World && heard >= INAUDIBLE {
                    let position = voice.position;
                    self.feed(position, heard, ear);
                }
            }
        }
    }

    /// Lets go of what ends by itself and has no slot: after the chosen have got theirs.
    pub fn forget(&mut self) {
        self.list
            .retain(|voice| voice.looped || voice.slot.is_some());
    }

    pub fn find(&mut self, id: u32) -> Option<&mut Voice> {
        self.list.iter_mut().find(|voice| voice.id == id && id != 0)
    }

    fn calm(&mut self, seconds: f64) {
        let left = (-seconds / STORM_SECONDS).exp();
        for place in &mut self.storms {
            if let Some(storm) = place {
                storm.power *= left;
                if storm.loudness() < INAUDIBLE {
                    *place = None;
                }
            }
        }
    }

    /// Adds a shot that isn't heard by itself to the storm it is nearest to, or to a new one.
    fn feed(&mut self, position: Position, heard: f32, ear: Position) {
        // A shot's 0.4 s of loudness, spread over the time a storm lasts.
        let power = 10f64.powf(heard as f64 / 10.0) * 0.4 / STORM_SECONDS;
        let near = position.distance(ear) * 0.5;
        let nearest = (0..STORMS)
            .filter_map(|i| self.storms[i].map(|storm| (storm.position.distance(position), i)))
            .min_by(|a, b| a.0.total_cmp(&b.0));
        let free = self.storms.iter().position(Option::is_none);
        let to = match (nearest, free) {
            (Some((distance, i)), _) if distance < near => i,
            (_, Some(free)) => free,
            (Some((_, i)), None) => i,
            (None, None) => return,
        };
        let storm = self.storms[to].get_or_insert(Storm {
            position,
            power: 0.0,
        });
        storm.power += power;
        let way = position.v - storm.position.v;
        storm.position = Position::from_dvec(storm.position.v + way * (power / storm.power));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn voice(part: Part, distance: f64) -> Voice {
        Voice {
            sound: 0,
            looped: false,
            part,
            source: 0,
            position: Position::new(distance, 0.0, 0.0),
            loudness: -18.0,
            gain: 0.0,
            pitch: 1.0,
            reach: 100.0,
            muffle: 20_000.0,
            id: 0,
            born: 0.0,
            count: 1,
            slot: None,
        }
    }

    /// Chooses, and gives those who are heard a slot.
    fn choose(voices: &mut Voices, seconds: f64) -> Changes {
        let mut changes = Changes::default();
        voices.choose(seconds, Position::ZERO, |_| false, &mut changes);
        for i in &changes.start {
            voices.list[*i].slot = Some(*i);
        }
        voices.forget();
        changes
    }

    #[test]
    fn sound_falls_off_by_6_db_a_doubling_and_ends() {
        assert_eq!(falloff(50.0, 100.0), 0.0);
        assert!((falloff(200.0, 100.0) + 6.0).abs() < 0.1);
        assert!((falloff(1600.0, 100.0) + 24.1).abs() < 0.1);
        assert!(falloff(9_900.0, 100.0) < -60.0);
        assert!(falloff(10_000.0, 100.0) < -100.0);
    }

    fn room(part: Part) -> usize {
        PARTS
            .iter()
            .find(|(other, _)| *other == part)
            .map_or(0, |(_, room)| *room)
    }

    #[test]
    fn the_nearest_get_the_voices_and_the_rest_feeds_a_storm() {
        let mut voices = Voices::default();
        for i in 0..60 {
            voices.want(voice(Part::World, 100.0 + i as f64 * 20.0));
        }
        let changes = choose(&mut voices, 0.016);
        assert_eq!(changes.start.len(), room(Part::World));
        assert!(
            voices
                .list
                .iter()
                .all(|v| v.position.v.x < 100.0 + room(Part::World) as f64 * 20.0)
        );
        assert!(voices.storms.iter().any(Option::is_some));
    }

    #[test]
    fn what_is_far_is_duller() {
        assert!(dull(50.0, 100.0) >= 20_000.0);
        let (near, far) = (dull(300.0, 100.0), dull(5000.0, 100.0));
        assert!((6000.0..12_000.0).contains(&near), "{near}");
        assert!((800.0..2000.0).contains(&far), "{far}");
        let mut own = voice(Part::Own, 5000.0);
        own.muffle = 3000.0;
        assert_eq!(own.clear(Position::ZERO), 3000.0);
    }

    #[test]
    fn own_sounds_are_heard_however_loud_the_battle() {
        let mut voices = Voices::default();
        for _ in 0..200 {
            voices.want(voice(Part::World, 10.0));
        }
        let mut own = voice(Part::Own, 0.0);
        own.gain = -20.0;
        voices.want(own);
        choose(&mut voices, 0.016);
        assert!(
            voices
                .list
                .iter()
                .any(|v| v.part == Part::Own && v.slot.is_some())
        );
    }

    #[test]
    fn a_slightly_louder_newcomer_takes_no_place() {
        let mut voices = Voices::default();
        for _ in 0..room(Part::World) {
            voices.want(voice(Part::World, 200.0));
        }
        choose(&mut voices, 0.016);
        voices.want(voice(Part::World, 160.0)); // 2 dB louder
        assert!(choose(&mut voices, 0.016).start.is_empty());
        voices.want(voice(Part::World, 120.0)); // 4 dB louder
        let changes = choose(&mut voices, 0.016);
        assert_eq!((changes.start.len(), changes.stop.len()), (1, 1));
    }

    #[test]
    fn a_volley_is_one_louder_sound() {
        let mut voices = Voices::default();
        for _ in 0..6 {
            let mut shot = voice(Part::World, 50.0);
            shot.source = 7;
            voices.want(shot);
        }
        assert_eq!(voices.list.len(), 1);
        assert_eq!(voices.list[0].volley(), VOLLEY_DB);
        choose(&mut voices, 0.1);
        let mut later = voice(Part::World, 50.0);
        later.source = 7;
        voices.want(later);
        assert_eq!(voices.list.len(), 2);
    }

    #[test]
    fn a_lasting_sound_out_of_reach_comes_back_with_the_ear() {
        let mut voices = Voices::default();
        let mut hum = voice(Part::World, 50_000.0);
        hum.id = 3;
        hum.looped = true;
        voices.want(hum);
        assert!(choose(&mut voices, 0.016).start.is_empty());
        voices.find(3).expect("kept").position = Position::new(100.0, 0.0, 0.0);
        assert_eq!(choose(&mut voices, 0.016).start.len(), 1);
    }
}
