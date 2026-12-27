//! Groups of sounds with a volume and a muffling of their own, and the voices the computed sounds play on.
//!
//! ```text
//! music ───────────────┐
//! interface ───────────┤
//! effects ─ room, glue ┴─ limiter ─ output
//!   engine, own ship, world, distant fights, surroundings
//! ```
//!
//! What happens is heard over what lasts: music, engine and surroundings step back under shots, hits and
//! blasts, others' under the player's own, and all of it under a signal.
//!
//! Every voice's track, filter and place are made once and used again and again, so that a shot costs the
//! game a few numbers. The ear stays at the origin of the output's coordinates and the voices are placed
//! around it, which keeps them exact however far out in a system it is.

use std::sync::Arc;
use std::time::Duration;

use glam::{Quat, Vec3};
use kira::backend::Backend;
use kira::effect::{Effect, EffectBuilder};
use kira::listener::ListenerHandle;
use kira::sound::PlaybackState;
use kira::sound::static_sound::StaticSoundHandle;
use kira::track::{SpatialTrackBuilder, SpatialTrackHandle, TrackBuilder, TrackHandle};
use kira::{AudioManager, Decibels, Easing, PlaybackRate, StartTime, Tween};
use tracing::warn;

use super::bank::Bank;
use super::bus::{Doorway, Duck, Glue, Level, Room, RoomEffect, RoomHandle, Tap};
use super::convert::{amplitude_to_decibels, linear_tween};
use super::muffle::{Muffle, MuffleHandle, OPEN};
use super::sound::WHOLE_SOUND;
use super::voices::{Changes, PARTS, Part, STORMS, Voice, Voices};
use crate::math::Position;

/// How far a sound pans between the ears: the ear facing away keeps this much less of its amplitude.
const PANNING: f32 = 0.6;
/// How much two playings of the same sound differ in pitch, up and down.
const PITCH_SPREAD: f64 = 0.04;
/// Milliseconds in which a voice follows a new place or loudness, and in which one that is stopped fades.
const FOLLOW: u64 = 30;
const FADE: u64 = 60;
/// Frames after which a place nobody plays in rests, long after the last sound in it has faded; and the
/// milliseconds a sound that wakes it waits, so that it doesn't begin before the place is fully open.
const RESTS: u64 = 60;
const WAKES: u64 = 3;
/// How far from the ear every sound is placed: far enough that both ears hear it from the same side.
const AWAY: f32 = 10.0;
/// A storm's bed is heard at full strength from anywhere: its shots' distance is in its loudness already.
const EVERYWHERE: f64 = f64::MAX;
/// The highest frequency heard of a storm, in Hz.
const STORM_MUFFLE: f32 = 1200.0;
/// The numbers of the storms' voices, from here up.
const STORM_IDS: u32 = u32::MAX - STORMS as u32;

/// A group of sounds that can be turned down or muffled together.
#[luajit_ffi_gen::luajit_ffi]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MixGroup {
    Music,
    /// Clicks, radio and signals.
    Interface,
    /// All that happens in the world: the groups below.
    Effects,
    /// What lasts of the player's ship: its engine, the hum of its cabin. From no direction.
    Engine,
    /// What the player's ship does and what hits it. Heard through the hull, from no direction.
    Own,
    /// Everything else, heard from where it is.
    World,
    /// The rumble of far fights.
    Distant,
    /// The place around: wind, a station's hum. From no direction.
    Around,
}

impl MixGroup {
    fn part(self) -> Option<Part> {
        match self {
            Self::Interface => Some(Part::Interface),
            Self::Engine => Some(Part::Engine),
            Self::Own => Some(Part::Own),
            Self::World => Some(Part::World),
            Self::Distant => Some(Part::Distant),
            Self::Around => Some(Part::Around),
            Self::Music | Self::Effects => None,
        }
    }
}

/// A group's track with the filter that muffles it.
struct Group {
    track: TrackHandle,
    muffle: MuffleHandle,
}

fn builder() -> (TrackBuilder, MuffleHandle) {
    let mut builder = TrackBuilder::new();
    let muffle = builder.add_effect(Muffle);
    (builder, muffle)
}

/// How much of a group goes into the room, in dB. The room of a far one is a larger part of it.
const SEND_OWN: f32 = -4.0;
const SEND_WORLD: f32 = 0.0;
const SEND_DISTANT: f32 = 0.0;

/// The room until another is set.
const ROOM: Room = Room {
    gain: -10.0,
    size: 0.6,
};

/// How far one group steps back under others, at most, and the loudness of these at which it begins, in dB.
struct Under {
    from: f32,
    most: f32,
}

const ENGINE_UNDER_SHOTS: Under = Under {
    from: -32.0,
    most: 7.0,
};
const AROUND_UNDER_SHOTS: Under = Under {
    from: -32.0,
    most: 8.0,
};
const MUSIC_UNDER_SHOTS: Under = Under {
    from: -28.0,
    most: 4.0,
};
const WORLD_UNDER_OWN: Under = Under {
    from: -26.0,
    most: 4.0,
};
const EFFECTS_UNDER_SIGNALS: Under = Under {
    from: -34.0,
    most: 4.0,
};

impl Under {
    fn build(&self, keys: &[&Level]) -> Box<dyn Effect> {
        let keys = keys.iter().map(|key| (*key).clone()).collect();
        Box::new(Duck::new(keys, self.from, self.most))
    }
}

enum Output {
    Flat(TrackHandle),
    Placed(SpatialTrackHandle),
}

/// One voice of the output.
struct Slot {
    part: Part,
    output: Output,
    muffle: MuffleHandle,
    sound: Option<StaticSoundHandle>,
    /// Whether a voice holds it. One that doesn't may still fade out.
    taken: bool,
    /// Whether its output isn't worked out until the next sound.
    resting: bool,
    /// When it was let go, by the mixer's count of frames.
    since: u64,
    /// What it was last told: loudness in dB, highest frequency, pitch.
    told: [f32; 3],
}

impl Slot {
    fn ended(&self) -> bool {
        self.sound
            .as_ref()
            .is_none_or(|sound| sound.state() == PlaybackState::Stopped)
    }

    fn tell(&mut self, db: f32, hz: f32, pitch: f32, tween: Tween) {
        let differs = |a: f32, b: f32, by: f32| (a - b).abs() > by;
        if differs(self.told[0], db, 0.05) {
            let volume = Decibels(db.max(Decibels::SILENCE.0));
            match &mut self.output {
                Output::Flat(track) => track.set_volume(volume, tween),
                Output::Placed(track) => track.set_volume(volume, tween),
            }
            self.told[0] = db;
        }
        if differs(self.told[1], hz, hz * 0.01) {
            self.muffle.set_cutoff(hz as f64, tween);
            self.told[1] = hz;
        }
        if differs(self.told[2], pitch, 0.001) {
            if let Some(sound) = &mut self.sound {
                sound.set_playback_rate(PlaybackRate(pitch as f64), tween);
            }
            self.told[2] = pitch;
        }
    }

    fn place(&mut self, position: [f32; 3], tween: Tween) {
        if let Output::Placed(track) = &mut self.output {
            track.set_position(position, tween);
        }
    }

    /// Stops working out a place in which nothing is heard, or goes on with it.
    fn rest(&mut self, rest: bool) {
        self.resting = rest;
        let now = linear_tween(0);
        match (&mut self.output, rest) {
            (Output::Flat(track), true) => track.pause(now),
            (Output::Flat(track), false) => track.resume(now),
            (Output::Placed(track), true) => track.pause(now),
            (Output::Placed(track), false) => track.resume(now),
        }
    }

    fn stop(&mut self, fade: u64) {
        if let Some(sound) = &mut self.sound {
            sound.stop(linear_tween(fade));
        }
    }
}

/// Where a sound is placed: in its direction, however near it is, for its distance is in its loudness already.
/// One at the ear itself is straight ahead.
fn around(sound: &Position, ear: Position, facing: Quat) -> [f32; 3] {
    let place = sound.relative_to(ear);
    let way = place.try_normalize().unwrap_or(facing * Vec3::NEG_Z);
    (way * AWAY).to_array()
}

/// The music stepping back.
struct Dip {
    /// How far, in dB.
    db: f32,
    /// Seconds until it comes back, and the milliseconds that takes.
    left: f64,
    back: u64,
}

pub(crate) struct Mixer {
    ear: ListenerHandle,
    position: Position,
    facing: Quat,
    music: Group,
    interface: Group,
    effects: Group,
    room: RoomHandle,
    engine: Group,
    own: Group,
    world: Group,
    distant: Group,
    around: Group,
    music_volume: Decibels,
    dip: Option<Dip>,
    slots: Vec<Slot>,
    voices: Voices,
    changes: Changes,
    /// Tells which sounds there are now.
    newest: fn() -> Arc<Bank>,
    bank: Arc<Bank>,
    /// The take each sound played last.
    last_takes: Vec<usize>,
    distant_sound: Option<usize>,
    next_id: u32,
    dice: u32,
    frame: u64,
}

impl Mixer {
    /// The tracks it takes of the output's own: music, interface and effects.
    pub const TRACKS: usize = 3;

    pub fn new<B: Backend>(
        manager: &mut AudioManager<B>,
        newest: fn() -> Arc<Bank>,
    ) -> Result<Self, String> {
        let failed = |err: &dyn std::fmt::Display| format!("Cannot set up the sound groups: {err}");
        let ear = manager
            .add_listener([0.0; 3], Quat::IDENTITY.to_array())
            .map_err(|err| failed(&err))?;
        let mut add = |parent: Option<&mut Group>, effects: Vec<Box<dyn Effect>>| {
            let (mut builder, muffle) = builder();
            for effect in effects {
                builder.add_built_effect(effect);
            }
            let track = match parent {
                Some(parent) => parent.track.add_sub_track(builder),
                None => manager.add_sub_track(builder),
            };
            let track = track.map_err(|err| failed(&err))?;
            Ok::<_, String>(Group { track, muffle })
        };
        let doorway = Doorway::default();
        let (signals, own_level, world_level) = (Level::new(), Level::new(), Level::new());
        let tap = |level: &Level, send| -> Box<dyn Effect> {
            Box::new(Tap::new(level.clone(), doorway.clone(), send))
        };
        let shots = [&own_level, &world_level];
        let (room_effect, room) = RoomEffect {
            room: ROOM,
            doorway: doorway.clone(),
        }
        .build();

        let interface = add(None, vec![tap(&signals, None)])?;
        let mut effects = add(
            None,
            vec![
                room_effect,
                EFFECTS_UNDER_SIGNALS.build(&[&signals]),
                Box::new(Glue::new()),
            ],
        )?;
        let own = add(Some(&mut effects), vec![tap(&own_level, Some(SEND_OWN))])?;
        let world = add(
            Some(&mut effects),
            vec![
                WORLD_UNDER_OWN.build(&[&own_level]),
                tap(&world_level, Some(SEND_WORLD)),
            ],
        )?;
        let distant = add(
            Some(&mut effects),
            vec![
                WORLD_UNDER_OWN.build(&[&own_level]),
                tap(&Level::new(), Some(SEND_DISTANT)),
            ],
        )?;
        let engine = add(Some(&mut effects), vec![ENGINE_UNDER_SHOTS.build(&shots)])?;
        let around = add(Some(&mut effects), vec![AROUND_UNDER_SHOTS.build(&shots)])?;
        let music = add(
            None,
            vec![MUSIC_UNDER_SHOTS.build(&[&own_level, &world_level, &signals])],
        )?;
        let mut mixer = Self {
            ear,
            position: Position::ZERO,
            facing: Quat::IDENTITY,
            music,
            interface,
            effects,
            room,
            engine,
            own,
            world,
            distant,
            around,
            music_volume: Decibels::IDENTITY,
            dip: None,
            slots: Vec::new(),
            voices: Voices::default(),
            changes: Changes::default(),
            newest,
            bank: Arc::default(),
            last_takes: Vec::new(),
            distant_sound: None,
            next_id: 0,
            dice: 0x9e37_79b9,
            frame: 0,
        };
        for (part, count) in PARTS {
            for _ in 0..count {
                let slot = mixer.add_slot(part).map_err(|err| failed(&err))?;
                mixer.slots.push(slot);
            }
        }
        Ok(mixer)
    }

    fn add_slot(&mut self, part: Part) -> Result<Slot, kira::ResourceLimitReached> {
        // A stopped sound may still fade out while the next one plays.
        const SOUNDS: usize = 4;
        let ear = self.ear.id();
        let track = &mut self
            .group(match part {
                Part::Engine => MixGroup::Engine,
                Part::Own => MixGroup::Own,
                Part::World => MixGroup::World,
                Part::Distant => MixGroup::Distant,
                Part::Around => MixGroup::Around,
                Part::Interface => MixGroup::Interface,
            })
            .track;
        let (output, muffle) = if matches!(part, Part::World | Part::Distant) {
            let mut builder = SpatialTrackBuilder::new()
                .attenuation_function(None)
                .spatialization_strength(PANNING)
                .sound_capacity(SOUNDS)
                .sub_track_capacity(0);
            let muffle = builder.add_effect(Muffle);
            let track = track.add_spatial_sub_track(ear, [0.0; 3], builder)?;
            (Output::Placed(track), muffle)
        } else {
            let mut builder = TrackBuilder::new()
                .sound_capacity(SOUNDS)
                .sub_track_capacity(0);
            let muffle = builder.add_effect(Muffle);
            (Output::Flat(track.add_sub_track(builder)?), muffle)
        };
        Ok(Slot {
            part,
            output,
            muffle,
            sound: None,
            taken: false,
            resting: false,
            since: 0,
            told: [0.0, OPEN, 1.0],
        })
    }

    fn group(&mut self, group: MixGroup) -> &mut Group {
        match group {
            MixGroup::Music => &mut self.music,
            MixGroup::Interface => &mut self.interface,
            MixGroup::Effects => &mut self.effects,
            MixGroup::Engine => &mut self.engine,
            MixGroup::Own => &mut self.own,
            MixGroup::World => &mut self.world,
            MixGroup::Distant => &mut self.distant,
            MixGroup::Around => &mut self.around,
        }
    }

    /// The track of a group, for sounds that are played by hand.
    pub fn track(&mut self, group: MixGroup) -> &mut TrackHandle {
        &mut self.group(group).track
    }

    pub fn set_ear(&mut self, position: Position) {
        self.position = position;
    }

    pub fn turn_ear(&mut self, orientation: Quat) {
        self.facing = orientation;
        self.ear
            .set_orientation(orientation.to_array(), linear_tween(FOLLOW));
    }

    pub fn set_volume(&mut self, group: MixGroup, volume: f64, fade: u64) {
        let mut volume = amplitude_to_decibels(volume);
        if group == MixGroup::Music {
            self.music_volume = volume;
            // It stays as far back from the new volume.
            volume.0 -= self.dip.as_ref().map_or(0.0, |dip| dip.db);
        }
        self.group(group)
            .track
            .set_volume(volume, linear_tween(fade));
    }

    pub fn set_muffle(&mut self, group: MixGroup, hz: f32, fade: u64) {
        let hz = hz.clamp(20.0, OPEN) as f64;
        self.group(group).muffle.set_cutoff(hz, linear_tween(fade));
    }

    /// Sets how loud the room is, in dB, and how large, from 0 to 1.
    pub fn set_room(&mut self, gain: f32, size: f32, fade: u64) {
        self.room.set(Room { gain, size }, linear_tween(fade));
    }

    /// Turns the music down by `db` within `down`, holds it there for `hold` after the last call, and lets it
    /// come back within `back` (all in milliseconds).
    pub fn dip_music(&mut self, db: f32, down: u64, hold: u64, back: u64) {
        let before = self.dip.as_ref().map_or(0.0, |dip| dip.db);
        let db = db.abs().max(before);
        if db > before {
            let volume = Decibels(self.music_volume.0 - db);
            self.music.track.set_volume(volume, linear_tween(down));
        }
        self.dip = Some(Dip {
            db,
            left: hold as f64 / 1000.0,
            back,
        });
    }

    /// The sound distant fights are heard as.
    pub fn set_distant_sound(&mut self, sound: u32) {
        // With new sounds the choice before is void, not the one made here.
        self.renew();
        self.distant_sound = Some(sound as usize);
    }

    /// Asks for a sound that plays once.
    #[allow(clippy::too_many_arguments)]
    pub fn emit(
        &mut self,
        sound: u32,
        group: MixGroup,
        source: u32,
        position: Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) {
        self.renew();
        let Some(voice) = self.voice(sound, group, position, gain, pitch, reach) else {
            return;
        };
        if voice.looped {
            warn!("Sound {sound} never ends, so only a voice that can be stopped plays it");
            return;
        }
        self.voices.want(Voice { source, ..voice });
    }

    /// Starts a sound that can be changed and stopped, and gives its number; 0 if there is no such sound. The
    /// number of one that ends by itself means nothing from then on.
    pub fn start(
        &mut self,
        sound: u32,
        group: MixGroup,
        position: Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) -> u32 {
        self.renew();
        let Some(voice) = self.voice(sound, group, position, gain, pitch, reach) else {
            return 0;
        };
        self.next_id = self.next_id % (STORM_IDS - 1) + 1;
        let id = self.next_id;
        self.voices.want(Voice { id, ..voice });
        id
    }

    fn voice(
        &self,
        sound: u32,
        group: MixGroup,
        position: Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) -> Option<Voice> {
        let part = group.part()?;
        let known = self.bank.sounds.get(sound as usize)?;
        Some(Voice {
            sound: sound as usize,
            looped: known.looped,
            part,
            source: 0,
            position,
            loudness: known.loudness + known.level,
            gain,
            pitch,
            reach: reach as f64,
            muffle: OPEN,
            id: 0,
            born: 0.0,
            count: 1,
            slot: None,
        })
    }

    pub fn change(&mut self, id: u32, position: Position, gain: f32, pitch: f32, muffle: f32) {
        if let Some(voice) = self.voices.find(id) {
            voice.position = position;
            voice.gain = gain;
            voice.pitch = pitch;
            voice.muffle = muffle.clamp(20.0, OPEN);
        }
    }

    pub fn stop(&mut self, id: u32, fade: u64) {
        let Some(voice) = self.voices.find(id) else {
            return;
        };
        if let Some(slot) = voice.slot.take() {
            self.let_go(slot, fade);
        }
        self.voices.list.retain(|voice| voice.id != id);
    }

    /// Sounds heard at the moment.
    pub fn heard(&self) -> usize {
        self.slots.iter().filter(|slot| slot.taken).count()
    }

    /// Takes up a new bank. What still plays from the old one stops.
    fn renew(&mut self) {
        let bank = (self.newest)();
        if !Arc::ptr_eq(&bank, &self.bank)
            && !(bank.sounds.is_empty() && self.bank.sounds.is_empty())
        {
            self.take_bank(bank);
        }
    }

    fn take_bank(&mut self, bank: Arc<Bank>) {
        for slot in 0..self.slots.len() {
            self.let_go(slot, FADE);
        }
        self.voices = Voices::default();
        self.last_takes = vec![0; bank.sounds.len()];
        self.distant_sound = None;
        self.bank = bank;
    }

    fn let_go(&mut self, slot: usize, fade: u64) {
        let slot = &mut self.slots[slot];
        slot.stop(fade);
        slot.taken = false;
        slot.since = self.frame;
    }

    /// Chooses who is heard and places them around the ear. Once a frame.
    pub fn update(&mut self, seconds: f64) {
        self.renew();
        self.step(seconds);
    }

    fn step(&mut self, seconds: f64) {
        self.frame += 1;
        if let Some(dip) = &mut self.dip {
            dip.left -= seconds;
            if dip.left <= 0.0 {
                let back = Tween {
                    start_time: StartTime::Immediate,
                    duration: Duration::from_millis(dip.back),
                    easing: Easing::Linear,
                };
                self.music.track.set_volume(self.music_volume, back);
                self.dip = None;
            }
        }

        self.follow_storms();
        let slots = &self.slots;
        self.voices.choose(
            seconds,
            self.position,
            |slot| slots[slot].ended(),
            &mut self.changes,
        );
        for i in 0..self.changes.stop.len() {
            self.let_go(self.changes.stop[i], FADE);
        }
        for i in 0..self.changes.start.len() {
            let voice = self.changes.start[i];
            self.play(voice);
        }
        self.voices.forget();

        let tween = linear_tween(FOLLOW);
        for voice in &self.voices.list {
            if let Some(slot) = voice.slot {
                let slot = &mut self.slots[slot];
                let loudness = self.bank.sounds[voice.sound].loudness;
                let db = voice.heard(self.position) - loudness;
                // What nobody changes keeps the pitch it was given with its chance difference.
                let pitch = if voice.id == 0 {
                    slot.told[2]
                } else {
                    voice.pitch
                };
                slot.tell(db, voice.clear(self.position).min(OPEN), pitch, tween);
                slot.place(around(&voice.position, self.position, self.facing), tween);
            }
        }

        let frame = self.frame;
        for slot in &mut self.slots {
            if !slot.taken && !slot.resting && slot.ended() && frame > slot.since + RESTS {
                slot.rest(true);
            }
        }
    }

    /// Lets every storm there is be heard as a lasting sound.
    fn follow_storms(&mut self) {
        let Some(sound) = self.distant_sound else {
            return;
        };
        for i in 0..STORMS {
            let id = STORM_IDS + i as u32;
            match self.voices.storms[i] {
                None => self.stop(id, 1000),
                Some(storm) => {
                    if self.voices.find(id).is_none() {
                        let voice = self.voice(
                            sound as u32,
                            MixGroup::Distant,
                            storm.position,
                            0.0,
                            1.0,
                            1.0,
                        );
                        let Some(voice) = voice else { return };
                        self.voices.want(Voice {
                            id,
                            reach: EVERYWHERE,
                            ..voice
                        });
                    }
                    if let Some(voice) = self.voices.find(id) {
                        voice.position = storm.position;
                        voice.muffle = STORM_MUFFLE;
                        // A bed never drowns what is near.
                        voice.gain = (storm.loudness() - voice.loudness).min(0.0);
                    }
                }
            }
        }
    }

    /// A number by chance.
    fn roll(&mut self) -> u32 {
        self.dice ^= self.dice << 13;
        self.dice ^= self.dice >> 17;
        self.dice ^= self.dice << 5;
        self.dice
    }

    /// Gives a voice a slot and starts its sound. Without one, or with its sound not cooked yet, it stays silent.
    fn play(&mut self, voice: usize) {
        let (dice, place) = (self.roll(), self.roll() as f64 / u32::MAX as f64);
        let voice = &mut self.voices.list[voice];
        let sound = &self.bank.sounds[voice.sound];
        let last = &mut self.last_takes[voice.sound];
        let Some((take, data)) = sound.take(dice as usize, *last) else {
            return;
        };
        // The slot that has been free the longest: what fades out in it is nearest to its end.
        let free = self
            .slots
            .iter()
            .enumerate()
            .filter(|(_, slot)| slot.part == voice.part && !slot.taken)
            .min_by_key(|(_, slot)| (!slot.ended(), slot.since))
            .map(|(i, _)| i);
        let Some(free) = free else {
            return;
        };
        *last = take;

        let slot = &mut self.slots[free];
        let now = linear_tween(0);
        let db = voice.heard(self.position) - sound.loudness;
        let pitch = if voice.id == 0 {
            voice.pitch as f64 * (1.0 + PITCH_SPREAD * (place * 2.0 - 1.0))
        } else {
            voice.pitch as f64
        };
        slot.sound = None;
        slot.tell(db, voice.clear(self.position).min(OPEN), pitch as f32, now);
        slot.place(around(&voice.position, self.position, self.facing), now);
        let mut data = data.clone().playback_rate(PlaybackRate(pitch));
        if slot.resting {
            slot.rest(false);
            data = data.start_time(StartTime::Delayed(Duration::from_millis(WAKES)));
        }
        if sound.looped {
            // Two ships of a kind don't hum in step.
            let from = data.duration().as_secs_f64() * place;
            data = data
                .loop_region(WHOLE_SOUND)
                .start_position(from)
                .fade_in_tween(linear_tween(FADE));
        }
        let played = match &mut slot.output {
            Output::Flat(track) => track.play(data),
            Output::Placed(track) => track.play(data),
        };
        match played {
            Ok(handle) => {
                slot.sound = Some(handle);
                slot.taken = true;
                voice.slot = Some(free);
            }
            Err(err) => warn!("Cannot play a computed sound: {err:?}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;
    use std::sync::Mutex;

    use kira::backend::mock::{MockBackend, MockBackendSettings};
    use kira::effect::Effect;
    use kira::info::Info;
    use kira::track::MainTrackBuilder;
    use kira::{AudioManagerSettings, Frame};

    use super::super::limiter::Limiter;
    use super::super::synth::{Curve, Envelope, Layer, Recipe, SourceKind};
    use super::*;

    const RATE: u32 = 48_000;
    /// Samples in a frame of the game, in whole buffers of the output.
    const FRAME: usize = 128 * 6;

    const SHOT: u32 = 0;
    const HUM: u32 = 1;

    thread_local! {
        /// The bank of the test that runs on this thread.
        static NEWEST: RefCell<Arc<Bank>> = RefCell::default();
    }

    fn cook_sounds() {
        let bank = Bank::cooked(vec![
            ("shot".into(), noise(0.2, false).into()),
            ("hum".into(), noise(1.0, true).into()),
        ]);
        NEWEST.set(Arc::new(bank));
    }

    /// Notes the highest value that reaches the output, and the power of all on each side.
    #[derive(Default)]
    struct Heard {
        peak: f32,
        sides: [f64; 2],
    }

    struct Tap(Arc<Mutex<Heard>>);

    impl Effect for Tap {
        fn process(&mut self, input: &mut [Frame], _dt: f64, _info: &Info) {
            let mut heard = self.0.lock().unwrap();
            for frame in input {
                heard.peak = heard.peak.max(frame.left.abs()).max(frame.right.abs());
                heard.sides[0] += (frame.left as f64).powi(2);
                heard.sides[1] += (frame.right as f64).powi(2);
            }
        }
    }

    fn noise(seconds: f32, looped: bool) -> Recipe {
        let layer = Layer {
            source: SourceKind::Noise,
            gain: None,
            at: 0.0,
            seconds: None,
            colour: Default::default(),
            hz: Some(Curve::Fixed(100.0)),
            wave: Default::default(),
            voices: None,
            detune: 0.0,
            fm: None,
            vibrato: None,
            ms: None,
            rough: 0.0,
            hits: vec![],
            rate: None,
            jitter: 0.0,
            pattern: vec![],
            range: None,
            spread: 0.0,
            filters: vec![],
            envelope: Envelope::default(),
            motions: vec![],
            drive: None,
            body: None,
            after: vec![],
            width: 0.0,
            pan: 0.0,
            send: 0.0,
        };
        Recipe {
            seconds,
            looped,
            layers: vec![layer],
            space: None,
            filters: vec![],
            motions: vec![],
            drive: None,
            wide: false,
            top: 9000.0,
            loudness: -18.0,
            crush: 4.0,
            seed: 1,
            takes: 2,
            level: 0.0,
        }
    }

    struct Rig {
        manager: AudioManager<MockBackend>,
        mixer: Mixer,
        heard: Arc<Mutex<Heard>>,
    }

    impl Rig {
        fn new() -> Self {
            let heard = Arc::new(Mutex::new(Heard::default()));
            let mut manager = AudioManager::<MockBackend>::new(AudioManagerSettings {
                backend_settings: MockBackendSettings { sample_rate: RATE },
                main_track_builder: MainTrackBuilder::new()
                    .with_built_effect(Box::new(Limiter::new()))
                    .with_built_effect(Box::new(Tap(heard.clone()))),
                ..Default::default()
            })
            .expect("a mock manager");
            cook_sounds();
            let mixer =
                Mixer::new(&mut manager, || NEWEST.with_borrow(Arc::clone)).expect("a mixer");
            Self {
                manager,
                mixer,
                heard,
            }
        }

        fn play_music(&mut self) {
            self.mixer.renew();
            let (_, data) = self.mixer.bank.sounds[HUM as usize]
                .take(0, 0)
                .expect("cooked");
            let data = data.clone().loop_region(WHOLE_SOUND);
            self.mixer
                .track(MixGroup::Music)
                .play(data)
                .expect("room for music");
        }

        fn frame(&mut self) {
            self.mixer.update(FRAME as f64 / RATE as f64);
            let backend = self.manager.backend_mut();
            backend.on_start_processing();
            for _ in 0..FRAME / 128 {
                backend.process();
            }
        }

        /// The power a frame has on the left and on the right.
        fn sides(&mut self, frames: usize) -> [f64; 2] {
            self.heard.lock().unwrap().sides = [0.0; 2];
            for _ in 0..frames {
                self.frame();
            }
            self.heard
                .lock()
                .unwrap()
                .sides
                .map(|side| side / frames as f64)
        }

        fn power(&mut self, frames: usize) -> f64 {
            self.sides(frames).iter().sum()
        }
    }

    impl Mixer {
        fn shoot(&mut self, group: MixGroup, distance: f64) {
            let place = Position::new(distance, 0.0, 0.0);
            self.emit(SHOT, group, 0, place, 0.0, 1.0, 300.0);
        }

        fn hum(&mut self, group: MixGroup, reach: f32) -> u32 {
            self.start(HUM, group, Position::ZERO, 0.0, 1.0, reach)
        }
    }

    #[test]
    fn a_battle_of_500_shots_a_second_stays_within_its_voices_and_never_clips() {
        let mut rig = Rig::new();
        rig.mixer.set_distant_sound(HUM);
        let effects: usize = PARTS
            .iter()
            .filter(|(part, _)| *part != Part::Interface)
            .map(|(_, count)| count)
            .sum();
        assert_eq!(effects, 40);
        let mut most = 0;
        for frame in 0..180 {
            for shot in 0..8 {
                rig.mixer.shoot(
                    MixGroup::World,
                    200.0 + (frame * 37 + shot * 911) as f64 % 9000.0,
                );
            }
            rig.mixer.shoot(MixGroup::Own, 0.0);
            rig.frame();
            most = most.max(rig.mixer.heard());
        }
        assert!((20..=40).contains(&most), "{most} voices");
        assert!(rig.mixer.voices.storms.iter().any(Option::is_some));
        let peak = rig.heard.lock().unwrap().peak;
        assert!((0.3..1.0).contains(&peak), "peak {peak}");
    }

    #[test]
    fn a_group_can_be_silenced_while_its_sounds_play() {
        let mut rig = Rig::new();
        rig.mixer.hum(MixGroup::Own, 1.0);
        let before = rig.power(30);
        rig.mixer.set_volume(MixGroup::Effects, 0.0, 0);
        rig.power(3);
        let after = rig.power(30);
        assert!(before > 0.0 && after < before * 1e-5, "{before} {after}");
    }

    #[test]
    fn distance_weakens_a_lasting_sound_and_stopping_ends_it() {
        let mut rig = Rig::new();
        let hum = rig.mixer.hum(MixGroup::World, 100.0);
        let near = rig.power(60);
        rig.mixer
            .change(hum, Position::new(0.0, 0.0, -800.0), 0.0, 1.0, OPEN);
        rig.power(10);
        let far = rig.power(60);
        let fall = 10.0 * (far / near).log10();
        assert!(
            (-21.0..-15.0).contains(&fall),
            "{fall} dB over three doublings"
        );
        rig.mixer.stop(hum, 10);
        rig.power(10);
        assert_eq!(rig.mixer.heard(), 0);
        // The room answers for a while, then all is still.
        assert!(rig.power(10) < far * 0.1);
        rig.power(600);
        assert_eq!(rig.power(10), 0.0);
    }

    #[test]
    fn a_place_that_rested_plays_the_next_sound_in_full() {
        let mut rig = Rig::new();
        let first = rig.mixer.hum(MixGroup::World, 100.0);
        let before = rig.power(60);
        rig.mixer.stop(first, 10);
        rig.power(RESTS as usize * 10);
        assert!(rig.mixer.slots.iter().all(|slot| slot.resting));
        rig.mixer.hum(MixGroup::World, 100.0);
        let after = rig.power(60);
        assert_eq!(
            rig.mixer.slots.iter().filter(|slot| !slot.resting).count(),
            1
        );
        let change = 10.0 * (after / before).log10();
        assert!(change.abs() < 1.0, "{change} dB");
    }

    #[test]
    fn music_steps_back_and_returns() {
        let mut rig = Rig::new();
        rig.play_music();
        let before = rig.power(63);
        rig.mixer.dip_music(6.0, 50, 100, 200);
        rig.power(4);
        let under = rig.power(2);
        rig.power(40);
        let after = rig.power(63);
        assert!(under < before * 0.5, "{before} {under}");
        assert!((after / before - 1.0).abs() < 0.1, "{before} {after}");
    }

    #[test]
    fn music_can_be_turned_off_while_it_has_stepped_back() {
        let mut rig = Rig::new();
        rig.play_music();
        rig.mixer.dip_music(6.0, 0, 60_000, 100);
        rig.power(3);
        let under = rig.power(63);
        rig.mixer.set_volume(MixGroup::Music, 0.5, 0);
        rig.mixer.dip_music(6.0, 0, 60_000, 100);
        rig.power(3);
        let half = 10.0 * (rig.power(63) / under).log10();
        assert!((half + 6.0).abs() < 0.3, "{half} dB");
        rig.mixer.set_volume(MixGroup::Music, 0.0, 0);
        rig.power(3);
        assert!(rig.power(30) < under * 1e-5);
    }

    #[test]
    fn even_what_is_near_is_heard_from_its_side() {
        // One unit is ten kilometres: half of one is a fight around the ship.
        for distance in [0.05, 0.5, 50.0] {
            let mut rig = Rig::new();
            let hum = rig.mixer.hum(MixGroup::World, 100.0);
            for side in [1.0, -1.0] {
                let place = Position::new(distance * side, 0.0, 0.0);
                rig.mixer.change(hum, place, 0.0, 1.0, OPEN);
                rig.power(10);
                let [left, right] = rig.sides(30);
                let lean = 10.0 * (right / left).log10() * side;
                assert!(lean > 4.0, "{lean} dB at {distance}");
            }
        }
    }

    #[test]
    fn a_sound_at_the_ear_is_on_neither_side() {
        let mut rig = Rig::new();
        rig.mixer.hum(MixGroup::World, 100.0);
        let [left, right] = rig.sides(30);
        assert!((left / right - 1.0).abs() < 0.03, "{left} {right}");
    }

    #[test]
    fn the_distant_sound_chosen_right_after_cooking_stays() {
        let mut rig = Rig::new();
        rig.frame();
        cook_sounds();
        rig.mixer.set_distant_sound(HUM);
        rig.frame();
        assert_eq!(rig.mixer.distant_sound, Some(HUM as usize));
    }

    #[test]
    fn a_started_sound_that_ends_gives_its_place_back() {
        let mut rig = Rig::new();
        let start = |rig: &mut Rig| {
            let place = Position::ZERO;
            rig.mixer.start(SHOT, MixGroup::Own, place, 0.0, 1.0, 1.0)
        };
        let first = start(&mut rig);
        rig.frame();
        assert_eq!(rig.mixer.heard(), 1);
        rig.power(20);
        assert_eq!(rig.mixer.heard(), 0);
        assert!(rig.mixer.voices.list.is_empty());

        // Its number no longer reaches whoever has the place now.
        start(&mut rig);
        rig.frame();
        rig.mixer.stop(first, 0);
        rig.frame();
        assert_eq!(rig.mixer.heard(), 1);
        assert!(rig.power(2) > 0.0);
    }

    #[test]
    fn a_looped_sound_is_not_emitted() {
        let mut rig = Rig::new();
        rig.mixer
            .emit(HUM, MixGroup::Own, 1, Position::ZERO, 0.0, 1.0, 1.0);
        assert_eq!(rig.power(10), 0.0);
        assert!(rig.mixer.voices.list.is_empty());
    }
}
