use glam::{Quat, Vec3};
use kira::listener::ListenerHandle;
use kira::track::{MainTrackBuilder, SpatialTrackBuilder, SpatialTrackDistances};
use kira::{AudioManager, AudioManagerSettings, Tween};
use tracing::warn;

use super::convert::{amplitude_to_decibels, linear_tween};
use super::limiter::Limiter;
use super::mixer::{MixGroup, Mixer};
use super::sound::SoundPlayer;
use super::sound_instance::SoundHandle;
use super::{Sound, SoundInstance, bank};
use crate::math::Position;

/// How far 3D sounds pan between the ears: the ear facing away from a sound
/// keeps half of its amplitude.
const SPATIALIZATION_STRENGTH: f32 = 0.5;

/// Starts an instance of a sound, logging why if that fails.
fn start(
    sound: &Sound,
    init_volume: f64,
    fade_millis: u64,
    player: &mut impl SoundPlayer,
) -> Option<SoundHandle> {
    let data = sound.instantiate(
        amplitude_to_decibels(init_volume),
        linear_tween(fade_millis),
    );

    data.map_err(|err| err.to_string())
        .and_then(|data| data.play_on(player))
        .inspect_err(|err| warn!("Cannot play sound {}: {err}", sound.get_path()))
        .ok()
}

/// What plays through the output device.
struct Output {
    manager: AudioManager,
    listener: ListenerHandle,
    mixer: Mixer,
}

impl Output {
    /// Opens the default output device. Says why it cannot.
    fn open() -> Result<Self, String> {
        let mut manager = AudioManager::new(AudioManagerSettings {
            main_track_builder: MainTrackBuilder::new().with_built_effect(Box::new(Limiter::new())),
            ..Default::default()
        })
        .map_err(|err| format!("Cannot open the audio output device: {err}"))?;
        let listener = manager
            .add_listener(Vec3::ZERO.to_array(), Quat::IDENTITY.to_array())
            .map_err(|err| format!("Cannot add a listener: {err}"))?;
        let mixer = Mixer::new(&mut manager, bank::current)?;
        Ok(Self {
            manager,
            listener,
            mixer,
        })
    }
}

pub struct Audio {
    /// None on a computer without a working output device: all is silent then.
    output: Option<Output>,
    listener_position: Position,
    listener_orientation: Quat,
    audio_origin: Position,
}

#[luajit_ffi_gen::luajit_ffi]
impl Audio {
    /// Opens the default output device and creates the listener for 3D sounds.
    ///
    /// Without a device that opens, logs a warning and gives an `Audio` on which every sound is silent.
    #[bind(name = "Create")]
    pub fn new() -> Self {
        let output = Output::open()
            .inspect_err(|err| warn!("The game stays silent. {err}"))
            .ok();
        bank::set_device(output.is_some());
        Self::with_output(output)
    }

    /// Whether there is an output device, so that anything can be heard.
    pub fn has_device(&self) -> bool {
        self.output.is_some()
    }

    /// Plays the sound. A sound that cannot be played, as when the sound limit is
    /// reached, logs a warning and returns an instance that is already stopped.
    pub fn play(&mut self, sound: &mut Sound, init_volume: f64, fade_millis: u64) -> SoundInstance {
        let Some(output) = &mut self.output else {
            return SoundInstance::silent(init_volume);
        };
        match start(sound, init_volume, fade_millis, &mut output.manager) {
            Some(handle) => SoundInstance::new(handle, init_volume, None),
            None => SoundInstance::silent(init_volume),
        }
    }

    /// Plays the sound as a part of a group, whose volume and muffling it follows from then on.
    pub fn play_in(
        &mut self,
        group: MixGroup,
        sound: &mut Sound,
        init_volume: f64,
        fade_millis: u64,
    ) -> SoundInstance {
        let Some(output) = &mut self.output else {
            return SoundInstance::silent(init_volume);
        };
        match start(sound, init_volume, fade_millis, output.mixer.track(group)) {
            Some(handle) => SoundInstance::new(handle, init_volume, None),
            None => SoundInstance::silent(init_volume),
        }
    }

    /// Plays the sound at a position on a spatial track of its own, panned and
    /// attenuated for the listener.
    ///
    /// The volume falls off linearly in decibels, from full volume at the
    /// minimum distance to silence at the maximum distance.
    pub fn play_3d(
        &mut self,
        sound: &mut Sound,
        init_volume: f64,
        fade_millis: u64,
        init_pos: Position,
        min_distance: f32,
        max_distance: f32,
    ) -> SoundInstance {
        let Some(output) = &mut self.output else {
            return SoundInstance::silent(init_volume);
        };
        let spatial_track = output.manager.add_spatial_sub_track(
            &output.listener,
            init_pos.relative_to(self.audio_origin).to_array(),
            SpatialTrackBuilder::new()
                .distances(SpatialTrackDistances {
                    min_distance,
                    max_distance,
                })
                .spatialization_strength(SPATIALIZATION_STRENGTH)
                .sound_capacity(1),
        );
        let mut spatial_track = match spatial_track {
            Ok(track) => track,
            Err(err) => {
                warn!("Cannot add a spatial track for {}: {err}", sound.get_path());
                return SoundInstance::silent(init_volume);
            }
        };

        match start(sound, init_volume, fade_millis, &mut spatial_track) {
            Some(handle) => SoundInstance::new(
                handle,
                init_volume,
                Some((spatial_track, init_pos, self.audio_origin)),
            ),
            None => SoundInstance::silent(init_volume),
        }
    }

    pub fn set_listener_pos(&mut self, pos: &Position) {
        self.listener_position = *pos;
        self.place_listener();
    }

    pub fn listener_pos(&self) -> Position {
        self.listener_position
    }

    pub fn set_listener_rot(&mut self, rot: &Quat) {
        if let Some(output) = &mut self.output {
            output
                .listener
                .set_orientation(rot.to_array(), Tween::default());
            output.mixer.turn_ear(*rot);
        }

        self.listener_orientation = *rot;
    }

    pub fn listener_rot(&self) -> Quat {
        self.listener_orientation
    }

    /// Updates the origin in Kira's coordinate system.
    ///
    /// As Kira maintains a 32-bit coordinate system, if the listener strays too far away from the origin, we will start to have difficulty with 32-bit precision.
    /// If this function is called, the listener and all new sounds will have their position calculated from the new origin in Kira's coordinate system.
    pub fn set_origin_pos(&mut self, origin: &Position) {
        self.audio_origin = *origin;
        self.place_listener();
    }

    pub fn origin_pos(&self) -> Position {
        self.audio_origin
    }

    /// Number of sounds alive: sounds on the main track plus one per spatial
    /// track of a 3D sound.
    pub fn get_loaded_count(&mut self) -> u64 {
        self.output.as_mut().map_or(0, |output| {
            let manager = &mut output.manager;
            (manager.main_track().num_sounds() + manager.num_sub_tracks() - Mixer::TRACKS) as u64
        })
    }

    /// Maximum number of sounds: the main track's sound capacity plus the
    /// maximum number of spatial tracks for 3D sounds.
    pub fn get_total_count(&mut self) -> u64 {
        self.output.as_mut().map_or(0, |output| {
            let manager = &mut output.manager;
            (manager.main_track().sound_capacity() + manager.sub_track_capacity() - Mixer::TRACKS)
                as u64
        })
    }

    /// Plays a computed sound once: `sound` is its number from `SoundBank.cook`, `group` whose voices it
    /// takes, `source` who makes it (0 for nobody). Equal sounds one source makes within 0.05 s are heard as
    /// one, a little louder. `gain` is in dB, a `pitch` of 1 leaves it as it was made. A looped sound would never
    /// end, so it is refused with a warning.
    ///
    /// In the groups World and Distant it comes from `pos`, at full strength up to `reach` away and 6 dB less
    /// for each doubling beyond. Whether it is heard among all others is decided in `update`.
    #[allow(clippy::too_many_arguments)]
    pub fn emit(
        &mut self,
        sound: u32,
        group: MixGroup,
        source: u32,
        pos: &Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) {
        if let Some(output) = &mut self.output {
            output
                .mixer
                .emit(sound, group, source, *pos, gain, pitch, reach);
        }
    }

    /// Starts a computed sound that `setVoice` can change and `stopVoice` end, as `emit` does otherwise. Gives its
    /// number, or 0 if there is no such sound. A looped one lasts until it is stopped: out of reach it is silent,
    /// and it comes back when the listener does. One that ends by itself is over once it has ended or others were
    /// louder; its number does nothing from then on.
    pub fn start_voice(
        &mut self,
        sound: u32,
        group: MixGroup,
        pos: &Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) -> u32 {
        self.output.as_mut().map_or(0, |output| {
            output.mixer.start(sound, group, *pos, gain, pitch, reach)
        })
    }

    /// Moves and changes a sound from `startVoice`; nothing above `muffle` Hz is heard of it.
    pub fn set_voice(&mut self, voice: u32, pos: &Position, gain: f32, pitch: f32, muffle: f32) {
        if let Some(output) = &mut self.output {
            output.mixer.change(voice, *pos, gain, pitch, muffle);
        }
    }

    pub fn stop_voice(&mut self, voice: u32, fade_millis: u64) {
        if let Some(output) = &mut self.output {
            output.mixer.stop(voice, fade_millis);
        }
    }

    /// Chooses which of the computed sounds are heard, and places them around the listener. Once a frame.
    pub fn update(&mut self, seconds: f64) {
        if let Some(output) = &mut self.output {
            output.mixer.update(seconds);
        }
    }

    /// Number of computed sounds heard at the moment.
    pub fn get_voice_count(&self) -> u32 {
        self.output
            .as_ref()
            .map_or(0, |output| output.mixer.heard() as u32)
    }

    /// Sets a group's volume as a linear amplitude, for what plays in it already too.
    pub fn set_group_volume(&mut self, group: MixGroup, volume: f64, fade_millis: u64) {
        if let Some(output) = &mut self.output {
            output.mixer.set_volume(group, volume, fade_millis);
        }
    }

    /// Muffles a group: nothing above `hz` is heard of it. 20000 opens it again.
    pub fn set_group_muffle(&mut self, group: MixGroup, hz: f32, fade_millis: u64) {
        if let Some(output) = &mut self.output {
            output.mixer.set_muffle(group, hz, fade_millis);
        }
    }

    /// Lets the Music group step back by `db` within `down_millis`. It comes back within `back_millis`, once
    /// `hold_millis` have passed since the last call.
    pub fn dip_music(&mut self, db: f32, down_millis: u64, hold_millis: u64, back_millis: u64) {
        if let Some(output) = &mut self.output {
            output
                .mixer
                .dip_music(db, down_millis, hold_millis, back_millis);
        }
    }

    /// Sets the room that shots, hits and blasts are heard in: how loud it answers, in dB, and how large it is,
    /// from 0, a cabin, to 1, a hall without end.
    pub fn set_room(&mut self, gain: f32, size: f32, fade_millis: u64) {
        if let Some(output) = &mut self.output {
            output.mixer.set_room(gain, size, fade_millis);
        }
    }

    /// Sets the looped sound in which the World sounds that get no voice are heard: up to three beds, where
    /// most of them are, as loud as they would be together.
    pub fn set_distant_sound(&mut self, sound: u32) {
        if let Some(output) = &mut self.output {
            output.mixer.set_distant_sound(sound);
        }
    }
}

impl Audio {
    fn with_output(output: Option<Output>) -> Self {
        Self {
            output,
            listener_position: Position::ZERO,
            listener_orientation: Quat::IDENTITY,
            audio_origin: Position::ZERO,
        }
    }

    fn place_listener(&mut self) {
        if let Some(output) = &mut self.output {
            let position = self.listener_position.relative_to(self.audio_origin);
            output
                .listener
                .set_position(position.to_array(), Tween::default());
            output.mixer.set_ear(self.listener_position);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn without_a_device_everything_is_silent_and_nothing_fails() {
        let mut audio = Audio::with_output(None);
        let place = Position::new(1.0, 2.0, 3.0);

        assert!(!audio.has_device());
        audio.set_listener_pos(&place);
        audio.set_origin_pos(&place);
        audio.set_listener_rot(&Quat::IDENTITY);
        assert_eq!(audio.listener_pos(), place);
        audio.emit(0, MixGroup::World, 1, &place, 0.0, 1.0, 100.0);
        let voice = audio.start_voice(0, MixGroup::Own, &place, 0.0, 1.0, 100.0);
        assert_eq!(voice, 0);
        audio.set_voice(voice, &place, 0.0, 1.0, 1000.0);
        audio.stop_voice(voice, 10);
        audio.set_group_volume(MixGroup::Music, 0.5, 0);
        audio.dip_music(6.0, 300, 1000, 4000);
        audio.set_room(-12.0, 0.5, 100);
        audio.update(0.016);
        assert_eq!(audio.get_voice_count(), 0);
        assert_eq!(audio.get_loaded_count(), 0);
    }
}
