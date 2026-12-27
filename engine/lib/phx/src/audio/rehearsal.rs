//! The game's mix without an output device: what would be heard goes into memory, as fast as it can be worked
//! out.

use glam::Quat;
use kira::backend::{Backend, Renderer};
use kira::track::MainTrackBuilder;
use kira::{AudioManager, AudioManagerSettings};

use super::bank;
use super::limiter::Limiter;
use super::mixer::{MixGroup, Mixer};
use super::synth::SAMPLE_RATE;
use crate::math::Position;

/// The samples worked out at a time.
const BLOCK: usize = 128;

/// An output that plays only when it is asked to.
struct Tape {
    renderer: Option<Renderer>,
    block: Vec<f32>,
}

impl Backend for Tape {
    type Settings = ();
    type Error = ();

    fn setup(_settings: (), internal_buffer_size: usize) -> Result<(Self, u32), ()> {
        let tape = Self {
            renderer: None,
            block: vec![0.0; internal_buffer_size * 2],
        };
        Ok((tape, SAMPLE_RATE))
    }

    fn start(&mut self, renderer: Renderer) -> Result<(), ()> {
        self.renderer = Some(renderer);
        Ok(())
    }
}

/// Plays the sounds of the bank through the same groups, effects and limiter as [`super::Audio`], whose
/// methods it has.
pub struct Rehearsal {
    manager: AudioManager<Tape>,
    mixer: Mixer,
    /// Samples the game's frames are ahead of the output, for they aren't whole blocks.
    owed: f64,
}

impl Rehearsal {
    pub fn new() -> Result<Self, String> {
        let mut manager = AudioManager::<Tape>::new(AudioManagerSettings {
            main_track_builder: MainTrackBuilder::new().with_built_effect(Box::new(Limiter::new())),
            internal_buffer_size: BLOCK,
            ..Default::default()
        })
        .map_err(|()| "Cannot set up an output in memory".to_string())?;
        let mixer = Mixer::new(&mut manager, bank::current)?;
        Ok(Self {
            manager,
            mixer,
            owed: 0.0,
        })
    }

    pub fn set_listener(&mut self, position: Position, orientation: Quat) {
        self.mixer.set_ear(position);
        self.mixer.turn_ear(orientation);
    }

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
        self.mixer
            .emit(sound, group, source, position, gain, pitch, reach);
    }

    pub fn start_voice(
        &mut self,
        sound: u32,
        group: MixGroup,
        position: Position,
        gain: f32,
        pitch: f32,
        reach: f32,
    ) -> u32 {
        self.mixer.start(sound, group, position, gain, pitch, reach)
    }

    pub fn set_voice(&mut self, id: u32, position: Position, gain: f32, pitch: f32, muffle: f32) {
        self.mixer.change(id, position, gain, pitch, muffle);
    }

    pub fn stop_voice(&mut self, id: u32, fade_millis: u64) {
        self.mixer.stop(id, fade_millis);
    }

    pub fn set_group_volume(&mut self, group: MixGroup, volume: f64, fade_millis: u64) {
        self.mixer.set_volume(group, volume, fade_millis);
    }

    pub fn set_group_muffle(&mut self, group: MixGroup, hz: f32, fade_millis: u64) {
        self.mixer.set_muffle(group, hz, fade_millis);
    }

    pub fn dip_music(&mut self, db: f32, down_millis: u64, hold_millis: u64, back_millis: u64) {
        self.mixer
            .dip_music(db, down_millis, hold_millis, back_millis);
    }

    pub fn set_room(&mut self, gain: f32, size: f32, fade_millis: u64) {
        self.mixer.set_room(gain, size, fade_millis);
    }

    pub fn set_distant_sound(&mut self, sound: u32) {
        self.mixer.set_distant_sound(sound);
    }

    pub fn voice_count(&self) -> usize {
        self.mixer.heard()
    }

    /// Plays one frame of the game, and adds what is heard of it to `out`.
    pub fn frame(&mut self, seconds: f64, out: &mut Vec<[f32; 2]>) {
        self.mixer.update(seconds);
        self.owed += seconds * SAMPLE_RATE as f64;
        let tape = self.manager.backend_mut();
        let Some(renderer) = &mut tape.renderer else {
            return;
        };
        renderer.on_start_processing();
        while self.owed >= BLOCK as f64 {
            renderer.process(&mut tape.block, 2);
            out.extend(tape.block.chunks_exact(2).map(|frame| [frame[0], frame[1]]));
            self.owed -= BLOCK as f64;
        }
    }
}
