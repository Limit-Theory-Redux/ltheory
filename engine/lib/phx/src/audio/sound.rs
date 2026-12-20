use kira::sound::static_sound::StaticSoundData;
use kira::sound::{EndPosition, PlaybackPosition, Region};
use tracing::error;

pub struct Sound {
    path: String,
    sound_data: StaticSoundData,
}

impl Sound {
    pub fn sound_data(&self) -> &StaticSoundData {
        &self.sound_data
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Sound {
    #[bind(name = "Load")]
    pub fn new(path: &str, is_looping: bool) -> Option<Self> {
        let mut sound_data = match StaticSoundData::from_file(path) {
            Ok(sound_data) => sound_data,
            Err(err) => {
                error!("Cannot load sound: {path}. Error: {err}");
                return None;
            }
        };

        if is_looping {
            // Loop over whole audio
            sound_data = sound_data.loop_region(Region {
                start: PlaybackPosition::Seconds(0.0),
                end: EndPosition::EndOfAudio,
            });
        }

        Some(Self {
            path: path.into(),
            sound_data,
        })
    }

    pub fn get_duration(&self) -> f32 {
        self.sound_data.duration().as_secs_f32()
    }

    pub fn get_path(&self) -> String {
        self.path.clone()
    }
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::Sound;
    use crate::audio::SoundInstance;

    #[test]
    fn load_returns_none_for_missing_file() {
        let missing_path =
            std::env::temp_dir().join(format!("phx_missing_audio_{}.ogg", std::process::id()));
        let _ = fs::remove_file(&missing_path);

        assert!(Sound::new(missing_path.to_str().unwrap(), false).is_none());
        assert!(Sound::new(missing_path.to_str().unwrap(), true).is_none());
    }

    #[test]
    fn load_returns_none_for_invalid_audio_file() {
        let invalid_path =
            std::env::temp_dir().join(format!("phx_invalid_audio_{}.ogg", std::process::id()));
        fs::write(&invalid_path, b"not valid audio data").expect("failed to write temp audio file");

        let result = Sound::new(invalid_path.to_str().unwrap(), false);
        let _ = fs::remove_file(&invalid_path);

        assert!(result.is_none());
    }

    #[test]
    fn silent_sound_instance_reports_stopped() {
        let instance = SoundInstance::silent(1.0);
        assert!(instance.is_stopped());
        assert!(!instance.is_playing());
        assert!(!instance.is_paused());
    }
}
