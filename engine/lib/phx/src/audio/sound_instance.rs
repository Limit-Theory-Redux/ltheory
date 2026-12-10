use kira::sound::static_sound::StaticSoundHandle;
use kira::sound::streaming::StreamingSoundHandle;
use kira::sound::{FromFileError, PlaybackState};
use kira::track::SpatialTrackHandle;
use kira::{Decibels, Tween};
use tracing::warn;

use super::convert::{amplitude_to_decibels, linear_tween};
use crate::math::Position;

/// Kira's control handle of a playing sound.
pub(crate) enum SoundHandle {
    Static(StaticSoundHandle),
    Streaming(StreamingSoundHandle<FromFileError>),
}

/// The two kinds of handle have the same controls but no common trait.
macro_rules! forward {
    ($handle:expr, $method:ident($($arg:expr),*)) => {
        match $handle {
            SoundHandle::Static(handle) => handle.$method($($arg),*),
            SoundHandle::Streaming(handle) => handle.$method($($arg),*),
        }
    };
}

impl SoundHandle {
    fn state(&self) -> PlaybackState {
        forward!(self, state())
    }

    fn position(&self) -> f64 {
        forward!(self, position())
    }

    fn set_volume(&mut self, volume: Decibels, tween: Tween) {
        forward!(self, set_volume(volume, tween))
    }

    fn pause(&mut self, tween: Tween) {
        forward!(self, pause(tween))
    }

    fn resume(&mut self, tween: Tween) {
        forward!(self, resume(tween))
    }

    fn stop(&mut self, tween: Tween) {
        forward!(self, stop(tween))
    }

    fn seek_to(&mut self, position: f64) {
        forward!(self, seek_to(position))
    }

    fn seek_by(&mut self, amount: f64) {
        forward!(self, seek_by(amount))
    }
}

/// The spatial track a 3D sound plays on. Dropping it removes the track and
/// stops the sound.
struct EmitterInfo {
    emitter: SpatialTrackHandle,
    position: Position,
    audio_origin: Position,
}

pub struct SoundInstance {
    handle: Option<SoundHandle>,
    volume: f64, // keep track of volume because we can't get it from the handle
    emitter_info: Option<EmitterInfo>,
}

impl Drop for SoundInstance {
    fn drop(&mut self) {
        // A streamed sound that fails to decode stops, leaving the reason here.
        if let Some(SoundHandle::Streaming(handle)) = &mut self.handle {
            if let Some(err) = handle.pop_error() {
                warn!("A streamed sound stopped early: {err}");
            }
        }
    }
}

impl SoundInstance {
    pub(crate) fn new(
        handle: SoundHandle,
        init_volume: f64,
        emitter: Option<(SpatialTrackHandle, Position, Position)>,
    ) -> Self {
        Self {
            handle: Some(handle),
            volume: init_volume,
            emitter_info: emitter.map(|(emitter, position, audio_origin)| EmitterInfo {
                emitter,
                position,
                audio_origin,
            }),
        }
    }

    /// An instance of a sound that could not be played: it is stopped from the start.
    pub fn silent(volume: f64) -> Self {
        Self {
            handle: None,
            volume,
            emitter_info: None,
        }
    }

    // This recomputes the emitters position relative to the current listeners position. This should be called anytime that the listener's origin is updated.
    fn update_kira_emitter_position(&mut self) {
        if let Some(emitter_info) = &mut self.emitter_info {
            emitter_info.emitter.set_position(
                emitter_info
                    .position
                    .relative_to(emitter_info.audio_origin)
                    .to_array(),
                Tween::default(),
            );
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl SoundInstance {
    pub fn is_playing(&self) -> bool {
        if let Some(handle) = &self.handle {
            handle.state() == PlaybackState::Playing
        } else {
            false
        }
    }

    pub fn is_paused(&self) -> bool {
        if let Some(handle) = &self.handle {
            handle.state() == PlaybackState::Paused
        } else {
            false
        }
    }

    pub fn is_stopped(&self) -> bool {
        if let Some(handle) = &self.handle {
            handle.state() == PlaybackState::Stopped
        } else {
            true
        }
    }

    pub fn get_volume(&self) -> f64 {
        self.volume
    }

    /// Sets the volume as a linear amplitude, where `1.0` plays the sound unchanged.
    pub fn set_volume(&mut self, volume: f64, fade_millis: u64) {
        if let Some(handle) = &mut self.handle {
            handle.set_volume(amplitude_to_decibels(volume), linear_tween(fade_millis));
        }
        self.volume = volume;
    }

    pub fn pause(&mut self, fade_millis: u64) {
        if let Some(handle) = &mut self.handle {
            handle.pause(linear_tween(fade_millis));
        }
    }

    pub fn resume(&mut self, fade_millis: u64) {
        if let Some(handle) = &mut self.handle {
            handle.resume(linear_tween(fade_millis));
        }
    }

    pub fn stop(&mut self, fade_millis: u64) {
        if let Some(handle) = &mut self.handle {
            handle.stop(linear_tween(fade_millis));
        }
    }

    /// Releases the spatial track of a 3D sound, which stops the sound.
    pub fn free_emitter(&mut self) {
        self.emitter_info = None;
    }

    /// Playback position in seconds.
    pub fn get_play_pos(&self) -> f64 {
        self.handle.as_ref().map_or(0.0, SoundHandle::position)
    }

    /// Continues playback from a position in seconds.
    pub fn set_play_pos(&mut self, position: f64) {
        if let Some(handle) = &mut self.handle {
            handle.seek_to(position);
        }
    }

    pub fn move_play_pos(&mut self, offset: f64) {
        if let Some(handle) = &mut self.handle {
            handle.seek_by(offset);
        }
    }

    pub fn set_emitter_pos(&mut self, position: &Position) {
        if let Some(emitter_info) = &mut self.emitter_info {
            emitter_info.position = *position;
            self.update_kira_emitter_position()
        }
    }

    pub fn set_emitter_origin_pos(&mut self, origin: &Position) {
        if let Some(emitter_info) = &mut self.emitter_info {
            emitter_info.audio_origin = *origin;
            self.update_kira_emitter_position();
        }
    }

    pub fn emitter_pos(&self) -> Position {
        self.emitter_info
            .as_ref()
            .map(|emitter_info| emitter_info.position)
            .unwrap_or_default()
    }

    pub fn emitter_distance(&self, listener_pos: &Position) -> f32 {
        self.emitter_info
            .as_ref()
            .map(|emitter_info| listener_pos.distance(emitter_info.position) as f32)
            .unwrap_or(f32::MAX)
    }
}
