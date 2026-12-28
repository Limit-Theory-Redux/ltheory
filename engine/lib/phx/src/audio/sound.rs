use std::sync::{Arc, Weak};
use std::time::Duration;

use battle_music::Track;
use kira::backend::Backend;
use kira::sound::static_sound::StaticSoundData;
use kira::sound::streaming::{Decoder, StreamingSoundData};
use kira::sound::{EndPosition, FromFileError, PlaybackPosition, Region, SoundData};
use kira::track::{SpatialTrackHandle, TrackHandle};
use kira::{AudioManager, Decibels, Frame, PlaySoundError, Tween};
use tracing::error;

use super::sound_instance::SoundHandle;

/// Sounds longer than this are streamed from their file while they play; shorter
/// ones are decoded into memory when loaded. Decoded audio takes about 350 KB per
/// second, while every streamed instance costs a file handle and a decoder thread,
/// which is too much for effects that are started in quick succession.
const STREAMING_THRESHOLD: Duration = Duration::from_secs(10);

/// The whole of a looping sound is its loop.
pub(crate) const WHOLE_SOUND: Region = Region {
    start: PlaybackPosition::Seconds(0.0),
    end: EndPosition::EndOfAudio,
};

enum SoundSource {
    /// Samples in memory, shared by all instances.
    Static(Box<StaticSoundData>),
    /// A decoder cannot be shared, so every instance opens the file anew.
    Streaming { duration: Duration },
    /// Computed samples, which belong to whoever made them; instances share them for as long as they play. They are
    /// kept as they are, at half of what decoded audio takes, and turned into frames bit by bit while they play.
    Computed {
        track: Weak<Track>,
        duration: Duration,
    },
}

/// Reads a [`Track`] in memory for one instance.
struct TrackReader {
    track: Arc<Track>,
    at: usize,
}

impl TrackReader {
    /// Frames handed out at a time.
    const CHUNK: usize = 2048;
}

impl Decoder for TrackReader {
    type Error = FromFileError;

    fn sample_rate(&self) -> u32 {
        self.track.rate
    }

    fn num_frames(&self) -> usize {
        self.track.frames.len()
    }

    fn decode(&mut self) -> Result<Vec<Frame>, Self::Error> {
        let rest = &self.track.frames[self.at..];
        let chunk = &rest[..rest.len().min(Self::CHUNK)];
        self.at += chunk.len();
        let level = |x: i16| f32::from(x) / 32768.0;
        Ok(chunk
            .iter()
            .map(|&[left, right]| Frame::new(level(left), level(right)))
            .collect())
    }

    fn seek(&mut self, index: usize) -> Result<usize, Self::Error> {
        self.at = index.min(self.track.frames.len());
        Ok(self.at)
    }
}

pub struct Sound {
    path: String,
    is_looping: bool,
    source: SoundSource,
}

/// The data of one instance of a [`Sound`], ready to be played.
pub(crate) enum PlayableSound {
    Static(StaticSoundData),
    Streaming(StreamingSoundData<FromFileError>),
}

/// Something sounds can be played on.
pub(crate) trait SoundPlayer {
    fn play_data<D: SoundData>(&mut self, data: D) -> Result<D::Handle, PlaySoundError<D::Error>>;
}

impl<B: Backend> SoundPlayer for AudioManager<B> {
    fn play_data<D: SoundData>(&mut self, data: D) -> Result<D::Handle, PlaySoundError<D::Error>> {
        self.play(data)
    }
}

impl SoundPlayer for SpatialTrackHandle {
    fn play_data<D: SoundData>(&mut self, data: D) -> Result<D::Handle, PlaySoundError<D::Error>> {
        self.play(data)
    }
}

impl SoundPlayer for TrackHandle {
    fn play_data<D: SoundData>(&mut self, data: D) -> Result<D::Handle, PlaySoundError<D::Error>> {
        self.play(data)
    }
}

impl PlayableSound {
    /// Starts the sound. The error describes why it could not be started.
    pub(crate) fn play_on(self, player: &mut impl SoundPlayer) -> Result<SoundHandle, String> {
        match self {
            Self::Static(data) => player
                .play_data(data)
                .map(SoundHandle::Static)
                .map_err(|err| format!("{err:?}")),
            Self::Streaming(data) => player
                .play_data(data)
                .map(SoundHandle::Streaming)
                .map_err(|err| format!("{err:?}")),
        }
    }
}

impl Sound {
    /// A sound of computed samples, silent once they are gone. `name` stands for its path.
    pub(crate) fn computed(name: String, track: &Arc<Track>, is_looping: bool) -> Self {
        let seconds = track.frames.len() as f64 / f64::from(track.rate);
        Self {
            path: name,
            is_looping,
            source: SoundSource::Computed {
                track: Arc::downgrade(track),
                duration: Duration::from_secs_f64(seconds),
            },
        }
    }

    /// Prepares an instance of the sound. Fails if the file of a streamed sound
    /// can no longer be opened, or the samples of a computed one are gone.
    pub(crate) fn instantiate(
        &self,
        volume: Decibels,
        fade_in: Tween,
    ) -> Result<PlayableSound, FromFileError> {
        let loop_region = self.is_looping.then_some(WHOLE_SOUND);

        Ok(match &self.source {
            SoundSource::Static(data) => PlayableSound::Static(
                data.clone()
                    .loop_region(loop_region)
                    .volume(volume)
                    .fade_in_tween(fade_in),
            ),
            SoundSource::Streaming { .. } => PlayableSound::Streaming(
                StreamingSoundData::from_file(&self.path)?
                    .loop_region(loop_region)
                    .volume(volume)
                    .fade_in_tween(fade_in),
            ),
            SoundSource::Computed { track, .. } => PlayableSound::Streaming(
                StreamingSoundData::from_decoder(TrackReader {
                    track: track.upgrade().ok_or_else(|| {
                        FromFileError::IoError(std::io::ErrorKind::NotFound.into())
                    })?,
                    at: 0,
                })
                .loop_region(loop_region)
                .volume(volume)
                .fade_in_tween(fade_in),
            ),
        })
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Sound {
    /// Loads a sound file. Sounds longer than 10 seconds are streamed from the
    /// file while they play, so it has to stay in place; shorter ones are decoded
    /// into memory.
    ///
    /// Logs an error and returns nothing if the file cannot be read.
    #[bind(name = "Load")]
    pub fn new(path: &str, is_looping: bool) -> Option<Self> {
        // Only the header is read here. Files that do not state their length
        // cannot be streamed and are decoded like short ones.
        let streamed_duration = StreamingSoundData::from_file(path)
            .ok()
            .map(|data| data.duration())
            .filter(|duration| *duration > STREAMING_THRESHOLD);

        let source = match streamed_duration {
            Some(duration) => SoundSource::Streaming { duration },
            None => match StaticSoundData::from_file(path) {
                Ok(data) => SoundSource::Static(Box::new(data)),
                Err(err) => {
                    error!("Cannot load sound '{path}': {err}");
                    return None;
                }
            },
        };

        Some(Self {
            path: path.into(),
            is_looping,
            source,
        })
    }

    /// Length of the sound in seconds.
    pub fn get_duration(&self) -> f32 {
        match &self.source {
            SoundSource::Static(data) => data.duration().as_secs_f32(),
            SoundSource::Streaming { duration } | SoundSource::Computed { duration, .. } => {
                duration.as_secs_f32()
            }
        }
    }

    pub fn get_path(&self) -> String {
        self.path.clone()
    }

    /// Whether the sound is streamed from its file instead of held in memory.
    pub fn is_streaming(&self) -> bool {
        matches!(self.source, SoundSource::Streaming { .. })
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use kira::AudioManagerSettings;
    use kira::backend::mock::{MockBackend, MockBackendSettings};

    use super::*;
    use crate::audio::SoundInstance;

    const SAMPLE_RATE: u32 = 8000;

    /// A silent mono WAV file that is removed when dropped.
    struct WavFile(PathBuf);

    impl WavFile {
        fn new(name: &str, seconds: u32) -> Self {
            let data_len = seconds * SAMPLE_RATE * 2;
            let mut bytes = Vec::new();
            bytes.extend_from_slice(b"RIFF");
            bytes.extend_from_slice(&(36 + data_len).to_le_bytes());
            bytes.extend_from_slice(b"WAVEfmt ");
            bytes.extend_from_slice(&16u32.to_le_bytes());
            bytes.extend_from_slice(&1u16.to_le_bytes()); // PCM
            bytes.extend_from_slice(&1u16.to_le_bytes()); // channels
            bytes.extend_from_slice(&SAMPLE_RATE.to_le_bytes());
            bytes.extend_from_slice(&(SAMPLE_RATE * 2).to_le_bytes());
            bytes.extend_from_slice(&2u16.to_le_bytes()); // block align
            bytes.extend_from_slice(&16u16.to_le_bytes()); // bits per sample
            bytes.extend_from_slice(b"data");
            bytes.extend_from_slice(&data_len.to_le_bytes());
            bytes.resize(bytes.len() + data_len as usize, 0);

            let path =
                std::env::temp_dir().join(format!("phx-audio-{}-{name}.wav", std::process::id()));
            std::fs::write(&path, bytes).expect("Cannot write the test sound");
            Self(path)
        }

        fn load(&self, is_looping: bool) -> Sound {
            Sound::new(self.0.to_str().expect("UTF-8 path"), is_looping)
                .expect("Cannot load the test sound")
        }
    }

    impl Drop for WavFile {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }

    fn mock_manager() -> AudioManager<MockBackend> {
        AudioManager::new(AudioManagerSettings {
            backend_settings: MockBackendSettings {
                sample_rate: SAMPLE_RATE,
            },
            ..Default::default()
        })
        .expect("Cannot create a mock audio manager")
    }

    fn play(manager: &mut AudioManager<MockBackend>, sound: &Sound) -> SoundInstance {
        let handle = sound
            .instantiate(Decibels::IDENTITY, Tween::default())
            .expect("Cannot open the sound")
            .play_on(manager)
            .expect("Cannot play the sound");
        SoundInstance::new(handle, 1.0, None)
    }

    /// Renders audio until `done` or for `seconds`, giving the decoder thread of
    /// a streamed sound time to keep up.
    fn render(manager: &mut AudioManager<MockBackend>, seconds: f64, done: impl Fn() -> bool) {
        // Kira renders 128 frames per call.
        let calls = (seconds * SAMPLE_RATE as f64 / 128.0) as u32;
        for _ in 0..calls {
            if done() {
                break;
            }
            let backend = manager.backend_mut();
            backend.on_start_processing();
            backend.process();
            std::thread::sleep(Duration::from_millis(1));
        }
    }

    #[test]
    fn only_long_sounds_are_streamed() {
        let short = WavFile::new("short", 2);
        let long = WavFile::new("long", 12);

        let short = short.load(false);
        let long = long.load(false);

        assert!(!short.is_streaming());
        assert!(long.is_streaming());
        assert_eq!(short.get_duration(), 2.0);
        assert_eq!(long.get_duration(), 12.0);
    }

    #[test]
    fn streamed_sound_plays_to_its_end() {
        let file = WavFile::new("end", 12);
        let sound = file.load(false);
        let mut manager = mock_manager();

        let mut instance = play(&mut manager, &sound);
        assert!(instance.is_playing());
        render(&mut manager, 5.0, || instance.get_play_pos() > 0.5);
        assert!(instance.get_play_pos() > 0.5);

        instance.set_play_pos(11.5);
        render(&mut manager, 5.0, || instance.is_stopped());
        assert!(instance.is_stopped());
    }

    #[test]
    fn looping_streamed_sound_starts_over() {
        let file = WavFile::new("loop", 12);
        let sound = file.load(true);
        let mut manager = mock_manager();

        let mut instance = play(&mut manager, &sound);
        instance.set_play_pos(11.5);
        render(&mut manager, 0.25, || false);
        render(&mut manager, 5.0, || instance.get_play_pos() < 5.0);

        assert!(instance.is_playing());
        assert!(instance.get_play_pos() < 5.0);
    }

    #[test]
    fn computed_sound_loops_and_can_be_played_twice() {
        let track = Arc::new(Track {
            rate: SAMPLE_RATE,
            frames: vec![[8192, -8192]; 12 * SAMPLE_RATE as usize],
        });
        let sound = Sound::computed("music".into(), &track, true);
        assert_eq!(sound.get_duration(), 12.0);
        assert!(!sound.is_streaming());

        let mut manager = mock_manager();
        let mut first = play(&mut manager, &sound);
        first.set_play_pos(11.5);
        render(&mut manager, 0.25, || false);
        let second = play(&mut manager, &sound);
        render(&mut manager, 5.0, || {
            first.get_play_pos() < 5.0 && second.get_play_pos() > 0.2
        });
        assert!(first.is_playing() && first.get_play_pos() < 5.0);
        assert!(second.is_playing() && second.get_play_pos() > 0.2);

        // What plays goes on without its owner.
        drop(track);
        let before = second.get_play_pos();
        render(&mut manager, 5.0, || second.get_play_pos() > before + 0.2);
        assert!(second.get_play_pos() > before + 0.2);
    }

    #[test]
    fn computed_sound_whose_samples_are_gone_cannot_be_instantiated() {
        let track = Arc::new(Track {
            rate: SAMPLE_RATE,
            frames: vec![[0; 2]; 8],
        });
        let sound = Sound::computed("music".into(), &track, false);
        drop(track);

        assert!(
            sound
                .instantiate(Decibels::IDENTITY, Tween::default())
                .is_err()
        );
    }

    #[test]
    fn streamed_sound_whose_file_is_gone_cannot_be_instantiated() {
        let file = WavFile::new("gone", 12);
        let sound = file.load(false);
        drop(file);

        assert!(
            sound
                .instantiate(Decibels::IDENTITY, Tween::default())
                .is_err()
        );
    }

    #[test]
    fn unreadable_file_loads_nothing() {
        let missing =
            std::env::temp_dir().join(format!("phx-audio-{}-missing.wav", std::process::id()));
        assert!(Sound::new(missing.to_str().expect("UTF-8 path"), false).is_none());

        let not_audio = WavFile::new("not-audio", 1);
        std::fs::write(&not_audio.0, b"not a sound").expect("Cannot write the test file");
        assert!(Sound::new(not_audio.0.to_str().expect("UTF-8 path"), false).is_none());
    }

    #[test]
    fn silent_instance_is_stopped() {
        let instance = SoundInstance::silent(1.0);

        assert!(instance.is_stopped());
        assert!(!instance.is_playing());
    }
}
