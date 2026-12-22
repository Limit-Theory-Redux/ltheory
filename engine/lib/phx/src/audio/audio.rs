use glam::Quat;
use kira::listener::ListenerHandle;
use kira::track::{SpatialTrackBuilder, SpatialTrackDistances};
use kira::{AudioManager, AudioManagerSettings, Tween};

use super::convert::{amplitude_to_decibels, linear_tween};
use super::{
    Heard, ProceduralFlightData, ProceduralFlightHandle, ProceduralMusicData,
    ProceduralMusicHandle, ProceduralSfxData, SfxTarget, Sound, SoundInstance, VoiceData,
    WeaponFamily, resolve_sfx_name,
};
use crate::math::*;

/// How far 3D sounds pan between the ears: the ear facing away from a sound
/// keeps half of its amplitude.
const SPATIALIZATION_STRENGTH: f32 = 0.5;

struct AudioBackend {
    audio_manager: AudioManager,
    listener: ListenerHandle,
}

pub struct Audio {
    backend: Option<AudioBackend>,
    listener_pos: Position,
    listener_rot: Quat,
    audio_origin: Position,
    procedural_music: Option<ProceduralMusicHandle>,
    procedural_flight: Option<ProceduralFlightHandle>,
}

#[luajit_ffi_gen::luajit_ffi]
impl Audio {
    /// Opens the default output device and creates the listener for 3D sounds.
    ///
    /// Falls back to a silent no-op backend if no audio output device is available.
    #[bind(name = "Create")]
    pub fn new() -> Self {
        let position = Position::ZERO;
        let orientation = Quat::IDENTITY;

        let backend = AudioManager::new(AudioManagerSettings::default())
            .map_err(|e| tracing::warn!("Audio disabled (cannot create audio manager): {e}"))
            .ok()
            .and_then(|mut audio_manager| {
                let listener = audio_manager
                    .add_listener(
                        position.relative_to(Position::ZERO).to_array(),
                        orientation.to_array(),
                    )
                    .map_err(|e| tracing::warn!("Audio disabled (cannot add listener): {e}"))
                    .ok()?;
                Some(AudioBackend {
                    audio_manager,
                    listener,
                })
            });

        Self {
            backend,
            listener_pos: position,
            listener_rot: orientation,
            audio_origin: Position::ZERO,
            procedural_music: None,
            procedural_flight: None,
        }
    }

    pub fn play(&mut self, sound: &mut Sound, init_volume: f64, fade_millis: u64) -> SoundInstance {
        let Some(backend) = &mut self.backend else {
            return SoundInstance::silent(init_volume);
        };
        let sound_data = sound
            .sound_data()
            .volume(amplitude_to_decibels(init_volume))
            .fade_in_tween(linear_tween(fade_millis));

        match backend.audio_manager.play(sound_data) {
            Ok(sound_handle) => SoundInstance::new(sound_handle, init_volume, None),
            Err(e) => {
                tracing::warn!("Audio::play failed: {e}");
                SoundInstance::silent(init_volume)
            }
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
        let Some(backend) = &mut self.backend else {
            return SoundInstance::silent(init_volume);
        };
        let mut spatial_track = match backend.audio_manager.add_spatial_sub_track(
            &backend.listener,
            init_pos.relative_to(self.audio_origin).to_array(),
            SpatialTrackBuilder::new()
                .distances(SpatialTrackDistances {
                    min_distance,
                    max_distance,
                })
                .spatialization_strength(SPATIALIZATION_STRENGTH)
                .sound_capacity(1),
        ) {
            Ok(h) => h,
            Err(e) => {
                tracing::warn!("Audio::play_3d failed (cannot add spatial track): {e}");
                return SoundInstance::silent(init_volume);
            }
        };

        let sound_data = sound
            .sound_data()
            .volume(amplitude_to_decibels(init_volume))
            .fade_in_tween(linear_tween(fade_millis));

        match spatial_track.play(sound_data) {
            Ok(sound_handle) => SoundInstance::new(
                sound_handle,
                init_volume,
                Some((spatial_track, init_pos, self.audio_origin)),
            ),
            Err(e) => {
                tracing::warn!("Audio::play_3d failed: {e}");
                SoundInstance::silent(init_volume)
            }
        }
    }

    pub fn set_listener_pos(&mut self, pos: &Position) {
        if let Some(backend) = &mut self.backend {
            backend.listener.set_position(
                pos.relative_to(self.audio_origin).to_array(),
                Tween::default(),
            );
        }
        self.listener_pos = *pos;
    }

    pub fn listener_pos(&self) -> Position {
        self.listener_pos
    }

    pub fn set_listener_rot(&mut self, rot: &Quat) {
        if let Some(backend) = &mut self.backend {
            backend
                .listener
                .set_orientation(rot.to_array(), Tween::default());
        }
        self.listener_rot = *rot;
    }

    pub fn listener_rot(&self) -> Quat {
        self.listener_rot
    }

    /// Updates the origin in Kira's coordinate system.
    ///
    /// As Kira maintains a 32-bit coordinate system, if the listener strays too far away from the origin, we will start to have difficulty with 32-bit precision.
    /// If this function is called, the listener and all new sounds will have their position calculated from the new origin in Kira's coordinate system.
    pub fn set_origin_pos(&mut self, origin: &Position) {
        self.audio_origin = *origin;

        if let Some(backend) = &mut self.backend {
            backend.listener.set_position(
                self.listener_pos.relative_to(self.audio_origin).to_array(),
                Tween::default(),
            );
        }
    }

    pub fn origin_pos(&self) -> Position {
        self.audio_origin
    }

    /// Number of sounds alive: sounds on the main track plus one per spatial
    /// track of a 3D sound.
    pub fn get_loaded_count(&mut self) -> u64 {
        self.backend
            .as_mut()
            .map(|b| {
                (b.audio_manager.main_track().num_sounds() + b.audio_manager.num_sub_tracks())
                    as u64
            })
            .unwrap_or(0)
    }

    /// Maximum number of sounds: the main track's sound capacity plus the
    /// maximum number of spatial tracks for 3D sounds.
    pub fn get_total_count(&mut self) -> u64 {
        self.backend
            .as_mut()
            .map(|b| {
                (b.audio_manager.main_track().sound_capacity()
                    + b.audio_manager.sub_track_capacity()) as u64
            })
            .unwrap_or(0)
    }

    /// Start the real-time procedural space soundtrack (idempotent).
    pub fn start_procedural_music(&mut self, volume: f32) -> bool {
        if let Some(handle) = &self.procedural_music {
            handle.params.set_volume(volume);
            return true;
        }
        let Some(backend) = &mut self.backend else {
            return false;
        };
        let (data, handle) = ProceduralMusicData::new();
        handle.params.set_volume(volume);
        match backend.audio_manager.play(data) {
            Ok(_) => {
                self.procedural_music = Some(handle);
                true
            }
            Err(e) => {
                tracing::warn!("Audio::start_procedural_music failed: {e}");
                false
            }
        }
    }

    /// Fade out and stop the procedural soundtrack.
    pub fn stop_procedural_music(&mut self) {
        if let Some(handle) = self.procedural_music.take() {
            handle.params.stop();
        }
    }

    /// Set the procedural soundtrack volume (0..1).
    pub fn set_procedural_music_volume(&mut self, volume: f32) {
        if let Some(handle) = &self.procedural_music {
            handle.params.set_volume(volume);
        }
    }

    /// Update the procedural soundtrack's live game-state parameters.
    pub fn set_procedural_music_state(
        &mut self,
        intensity: f32,
        warp: f32,
        docked: f32,
        hostility: f32,
        seed: u32,
    ) {
        if let Some(handle) = &self.procedural_music {
            handle
                .params
                .set_state(intensity, warp, docked, hostility, seed);
        }
    }

    /// Start the continuous procedural flight and docked hangar soundscape (idempotent).
    pub fn start_flight_audio(&mut self, volume: f32) -> bool {
        if let Some(handle) = &self.procedural_flight {
            handle.params.set_volume(volume);
            return true;
        }
        let Some(backend) = &mut self.backend else {
            return false;
        };
        let (data, handle) = ProceduralFlightData::new();
        handle.params.set_volume(volume);
        match backend.audio_manager.play(data) {
            Ok(_) => {
                self.procedural_flight = Some(handle);
                true
            }
            Err(e) => {
                tracing::warn!("Audio::start_flight_audio failed: {e}");
                false
            }
        }
    }

    /// Fade out and stop the continuous procedural flight soundscape.
    pub fn stop_flight_audio(&mut self) {
        if let Some(handle) = self.procedural_flight.take() {
            handle.params.stop();
        }
    }

    /// Set the continuous flight soundscape volume (0..1.5).
    pub fn set_flight_audio_volume(&mut self, volume: f32) {
        if let Some(handle) = &self.procedural_flight {
            handle.params.set_volume(volume);
        }
    }

    /// Update the continuous flight soundscape's live ship-state parameters.
    pub fn set_flight_audio_state(
        &mut self,
        flight: f32,
        boost: f32,
        charge: f32,
        travel: f32,
        well: f32,
        docked: f32,
    ) {
        if let Some(handle) = &self.procedural_flight {
            handle
                .params
                .set_state(flight, boost, charge, travel, well, docked);
        }
    }

    /// Set the continuous flight soundscape's hull-class timbre (`0.0` = light S-class,
    /// `1.0` = heavy C-class capital).
    pub fn set_flight_audio_timbre(&mut self, timbre: f32) {
        if let Some(handle) = &self.procedural_flight {
            handle.params.set_timbre(timbre);
        }
    }

    /// Play a procedural one-shot UI, exploration, harvesting, travel, or combat
    /// SFX (`ui_click`, `ui_confirm`, `ui_error`, `ui_hover`, `ui_credits`,
    /// `shield_hit`, `hull_hit`, `player_hit`, `warp_charge`, `warp_engage`,
    /// `dock_engage`, `jump_spool`, `jump_transit`, `harvest_engage`,
    /// `harvest_cycle`, `discovery_chime`, `rank_fanfare`, `market_alert`,
    /// `sonar_ping`, ...).
    pub fn play_sfx(&mut self, kind: &str, volume: f32) {
        self.play_sfx_spatial(kind, volume, 1.0, 0.0, 0.0);
    }

    /// Play a procedural one-shot SFX with pitch multiplier (`0.5..=2.0`),
    /// normalized distance (`0.0` close .. `1.0` far), and stereo pan (`-1.0`
    /// left .. `1.0` right).
    pub fn play_sfx_spatial(
        &mut self,
        kind: &str,
        volume: f32,
        pitch: f32,
        distance: f32,
        pan: f32,
    ) {
        let Some(target) = resolve_sfx_name(kind) else {
            tracing::warn!("Audio::play_sfx: unknown SFX name '{kind}'");
            return;
        };
        let Some(backend) = &mut self.backend else {
            return;
        };
        if volume <= 0.001 {
            return;
        }
        match target {
            SfxTarget::Sonar => {
                let _ = backend.audio_manager.play(VoiceData::Sonar(volume));
            }
            SfxTarget::Procedural(sfx_kind) => {
                let _ = backend.audio_manager.play(ProceduralSfxData::new_spatial(
                    sfx_kind, volume, pitch, distance, pan,
                ));
            }
        }
    }

    /// A weapon firing, made fresh for this shot: `family` (`cannon`,
    /// `flak`, `rail`, `laser`, `beam`, `plasma`, `missile`), `calibre` 0
    /// (small) to 1 (the biggest), `pitch` (1 as made; each weapon type its
    /// own), `seed` (a different one each shot), `distance` 0 (here) to 1
    /// (as far as it carries) and `pan` -1 (left) to 1 (right).
    #[allow(clippy::too_many_arguments)]
    pub fn play_weapon(
        &mut self,
        family: &str,
        calibre: f32,
        pitch: f32,
        seed: u32,
        volume: f32,
        distance: f32,
        pan: f32,
    ) {
        let Some(backend) = &mut self.backend else {
            return;
        };
        let Some(family) = WeaponFamily::from_name(family) else {
            return;
        };
        if volume <= 0.001 {
            return;
        }
        let heard = Heard {
            volume,
            distance,
            pan,
        };
        let _ = backend
            .audio_manager
            .play(VoiceData::Weapon(family, calibre, pitch, seed, heard));
    }

    /// An explosion: `size` 0 (a fighter) to 1 (a capital ship), `seed` (a
    /// different one each time), `distance` and `pan` as for `play_weapon`.
    pub fn play_explosion(&mut self, size: f32, seed: u32, volume: f32, distance: f32, pan: f32) {
        let Some(backend) = &mut self.backend else {
            return;
        };
        if volume <= 0.001 {
            return;
        }
        let heard = Heard {
            volume,
            distance,
            pan,
        };
        let _ = backend
            .audio_manager
            .play(VoiceData::Explosion(size, seed, heard));
    }
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use tracing::field::{Field, Visit};
    use tracing::{Event, Level, Metadata, Subscriber, span};

    use super::*;

    struct CaptureWarnings {
        warnings: Arc<Mutex<Vec<String>>>,
    }

    struct MsgVisitor(String);

    impl Visit for MsgVisitor {
        fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
            if field.name() == "message" {
                self.0 = format!("{value:?}");
            }
        }
    }

    impl Subscriber for CaptureWarnings {
        fn enabled(&self, metadata: &Metadata<'_>) -> bool {
            *metadata.level() <= Level::WARN
        }
        fn new_span(&self, _span: &span::Attributes<'_>) -> span::Id {
            span::Id::from_u64(1)
        }
        fn record(&self, _span: &span::Id, _values: &span::Record<'_>) {}
        fn record_follows_from(&self, _span: &span::Id, _follows: &span::Id) {}
        fn event(&self, event: &Event<'_>) {
            if *event.metadata().level() == Level::WARN {
                let mut v = MsgVisitor(String::new());
                event.record(&mut v);
                self.warnings.lock().unwrap().push(v.0);
            }
        }
        fn enter(&self, _span: &span::Id) {}
        fn exit(&self, _span: &span::Id) {}
    }

    #[test]
    fn play_sfx_warns_on_unknown_name_and_accepts_known_names() {
        let warnings = Arc::new(Mutex::new(Vec::new()));
        let subscriber = CaptureWarnings {
            warnings: Arc::clone(&warnings),
        };
        let mut audio = Audio {
            backend: None,
            listener_pos: Position::ZERO,
            listener_rot: Quat::IDENTITY,
            audio_origin: Position::ZERO,
            procedural_music: None,
            procedural_flight: None,
        };

        tracing::subscriber::with_default(subscriber, || {
            audio.play_sfx("sonar_ping", 0.8);
            audio.play_sfx("dock_engage", 0.7);
            audio.play_sfx("shield_break", 0.8);
            audio.play_sfx("undock_release", 0.7);
            audio.play_sfx("cloak_engage", 0.7);
            audio.play_sfx("cloak_disengage", 0.7);
            audio.play_sfx("jump_arrive", 0.7);
            audio.play_sfx("ability_surge", 0.7);
            audio.play_sfx("ability_pulse", 0.7);
            audio.play_sfx("ability_barrier", 0.7);
            audio.play_sfx("hazard_alarm", 0.8);
            audio.play_sfx("alert_chime", 0.7);
            audio.play_sfx("totally_unknown_sfx", 0.8);
        });

        let captured = warnings.lock().unwrap();
        assert_eq!(
            captured.len(),
            1,
            "expected exactly one warning for unknown SFX, got: {captured:?}"
        );
        assert!(
            captured[0].contains("totally_unknown_sfx"),
            "warning should mention the unknown SFX name, got: {}",
            captured[0]
        );
    }

    #[test]
    fn flight_audio_methods_are_safe_noops_without_backend() {
        let mut audio = Audio {
            backend: None,
            listener_pos: Position::ZERO,
            listener_rot: Quat::IDENTITY,
            audio_origin: Position::ZERO,
            procedural_music: None,
            procedural_flight: None,
        };

        assert!(!audio.start_flight_audio(0.8));
        audio.set_flight_audio_volume(0.5);
        audio.set_flight_audio_state(0.6, 0.8, 0.2, 0.5, 0.3, 0.0);
        audio.set_flight_audio_timbre(0.7);
        audio.play_sfx_spatial("shield_hit", 0.9, 1.1, 0.2, -0.8);
        audio.stop_flight_audio();
        assert!(audio.procedural_flight.is_none());
    }
}
