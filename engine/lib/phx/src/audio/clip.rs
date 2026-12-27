//! A computed sound as it is kept: 16 bits a sample, half of what the mixer works with, and the player that
//! turns it into sound.
//!
//! Every clip uses all its bits, however quiet the sound is: its loudest sample is the largest number, and `scale`
//! brings it back. What the rounding adds lies about 100 dB below that.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use kira::command::{CommandReader, CommandWriter, ValueChangeCommand, command_writer_and_reader};
use kira::info::Info;
use kira::sound::{Sound, SoundData};
use kira::{Decibels, Frame, Parameter, PlaybackRate, Tween, Value, interpolate_frame};

use super::synth::SAMPLE_RATE;

#[derive(Clone)]
pub(crate) struct Clip {
    samples: Arc<[[i16; 2]]>,
    scale: f32,
}

impl Clip {
    pub fn new(frames: &[[f32; 2]]) -> Self {
        let peak = frames
            .iter()
            .flatten()
            .fold(0.0, |m: f32, s| m.max(s.abs()));
        let scale = peak.max(f32::MIN_POSITIVE) / i16::MAX as f32;
        Self {
            samples: frames
                .iter()
                .map(|frame| frame.map(|sample| (sample / scale).round() as i16))
                .collect(),
            scale,
        }
    }

    fn frame(&self, at: usize) -> Frame {
        let [left, right] = self.samples[at];
        Frame::new(left as f32 * self.scale, right as f32 * self.scale)
    }

    /// Ready to be played once, at `rate` times its pitch and speed.
    pub fn play(&self, rate: f64) -> Start {
        Start {
            clip: self.clone(),
            rate,
            wait: 0.0,
            from: 0,
            looped: false,
            fade: None,
        }
    }
}

/// How a clip is to be played.
pub(crate) struct Start {
    clip: Clip,
    rate: f64,
    wait: f64,
    from: usize,
    looped: bool,
    fade: Option<Tween>,
}

impl Start {
    /// It stays silent for so many seconds first.
    pub fn after(mut self, seconds: f64) -> Self {
        self.wait = seconds;
        self
    }

    /// It goes round without end, from `share` of its length on, and fades in.
    pub fn looped(mut self, share: f64, fade: Tween) -> Self {
        let last = self.clip.samples.len().saturating_sub(1);
        self.from = ((self.clip.samples.len() as f64 * share) as usize).min(last);
        self.looped = true;
        self.fade = Some(fade);
        self
    }
}

/// Changes a clip that plays, and stops it.
pub(crate) struct ClipHandle {
    rate: CommandWriter<ValueChangeCommand<PlaybackRate>>,
    stop: CommandWriter<Tween>,
    ended: Arc<AtomicBool>,
}

impl ClipHandle {
    pub fn set_rate(&mut self, rate: f64, tween: Tween) {
        self.rate.write(ValueChangeCommand {
            target: Value::Fixed(PlaybackRate(rate)),
            tween,
        });
    }

    pub fn stop(&mut self, fade: Tween) {
        self.stop.write(fade);
    }

    pub fn ended(&self) -> bool {
        self.ended.load(Ordering::Relaxed)
    }
}

impl SoundData for Start {
    type Error = ();
    type Handle = ClipHandle;

    fn into_sound(self) -> Result<(Box<dyn Sound>, ClipHandle), ()> {
        let (rate, rates) = command_writer_and_reader();
        let (stop, stops) = command_writer_and_reader();
        let ended = Arc::new(AtomicBool::new(false));
        let full = Parameter::new(Value::Fixed(Decibels::IDENTITY), Decibels::IDENTITY);
        let volume = self.fade.map_or(full, |tween| {
            let silent = Value::Fixed(Decibels::SILENCE);
            let mut volume = Parameter::new(silent, Decibels::SILENCE);
            volume.set(Value::Fixed(Decibels::IDENTITY), tween);
            volume
        });
        let mut player = Player {
            rates,
            stops,
            ended: ended.clone(),
            rate: Parameter::new(Value::Fixed(PlaybackRate(self.rate)), PlaybackRate(1.0)),
            volume,
            stopping: false,
            wait: self.wait,
            at: self.from,
            looped: self.looped,
            near: [Frame::ZERO; 4],
            left: 0,
            between: 0.0,
            clip: self.clip,
        };
        // So that it begins with its first sample.
        for _ in 0..3 {
            player.advance();
        }
        Ok((Box::new(player), ClipHandle { rate, stop, ended }))
    }
}

struct Player {
    clip: Clip,
    rates: CommandReader<ValueChangeCommand<PlaybackRate>>,
    stops: CommandReader<Tween>,
    ended: Arc<AtomicBool>,
    rate: Parameter<PlaybackRate>,
    volume: Parameter<Decibels>,
    stopping: bool,
    /// Seconds until it begins.
    wait: f64,
    /// The sample that is taken up next.
    at: usize,
    looped: bool,
    /// The samples around the moment that is heard, how many of them are still of the clip, and how far that moment
    /// is from the second to the third.
    near: [Frame; 4],
    left: usize,
    between: f64,
}

impl Player {
    /// Takes up the next sample; silence after the last.
    fn advance(&mut self) {
        self.near.copy_within(1.., 0);
        let there = self.at < self.clip.samples.len();
        if there {
            self.near[3] = self.clip.frame(self.at);
            self.left = 4;
            self.at += 1;
            if self.looped && self.at == self.clip.samples.len() {
                self.at = 0;
            }
        } else {
            self.near[3] = Frame::ZERO;
            self.left = self.left.saturating_sub(1);
        }
        if self.left == 0 {
            self.end();
        }
    }

    fn end(&mut self) {
        self.ended.store(true, Ordering::Relaxed);
    }
}

impl Sound for Player {
    fn on_start_processing(&mut self) {
        self.rate.read_command(&mut self.rates);
        if let Some(fade) = self.stops.read() {
            self.stopping = true;
            self.volume.set(Value::Fixed(Decibels::SILENCE), fade);
        }
    }

    fn process(&mut self, out: &mut [Frame], dt: f64, info: &Info) {
        let seconds = dt * out.len() as f64;
        self.rate.update(seconds, info);
        let faded = self.volume.update(seconds, info);
        if self.stopping && faded {
            self.end();
        }
        self.wait -= seconds;
        if self.finished() || self.wait > 0.0 {
            out.fill(Frame::ZERO);
            return;
        }

        let count = out.len() as f64;
        let step = SAMPLE_RATE as f64 * dt;
        for (i, frame) in out.iter_mut().enumerate() {
            let time = (i + 1) as f64 / count;
            let [a, b, c, d] = self.near;
            let heard = interpolate_frame(a, b, c, d, self.between as f32);
            *frame = heard * self.volume.interpolated_value(time).as_amplitude();
            self.between += step * self.rate.interpolated_value(time).0.abs();
            while self.between >= 1.0 {
                self.between -= 1.0;
                self.advance();
            }
        }
    }

    fn finished(&self) -> bool {
        self.ended.load(Ordering::Relaxed)
    }
}

#[cfg(test)]
mod tests {
    use kira::info::MockInfoBuilder;
    use kira::sound::PlaybackState;
    use kira::sound::static_sound::{StaticSoundData, StaticSoundHandle, StaticSoundSettings};

    use super::super::convert::linear_tween;
    use super::super::sound::WHOLE_SOUND;
    use super::*;

    const BLOCK: usize = 128;

    /// A falling tone, `peak` at its loudest.
    fn tone(count: usize, peak: f32) -> Vec<[f32; 2]> {
        (0..count)
            .map(|i| {
                let t = i as f32 / SAMPLE_RATE as f32;
                let fall = peak * (-6.0 * t).exp();
                [(t * 2300.0).sin() * fall, (t * 1700.0).cos() * fall]
            })
            .collect()
    }

    /// The same sound as the audio library plays it from full samples.
    fn whole(frames: &[[f32; 2]], rate: f64) -> StaticSoundData {
        StaticSoundData {
            sample_rate: SAMPLE_RATE,
            frames: frames.iter().map(|f| Frame::new(f[0], f[1])).collect(),
            settings: StaticSoundSettings::default().playback_rate(PlaybackRate(rate)),
            slice: None,
        }
    }

    struct Both {
        ours: (Box<dyn Sound>, ClipHandle),
        theirs: (Box<dyn Sound>, StaticSoundHandle),
    }

    impl Both {
        fn new(ours: Start, theirs: StaticSoundData) -> Self {
            Self {
                ours: ours.into_sound().expect("a sound"),
                theirs: theirs.into_sound().expect("a sound"),
            }
        }

        /// Plays both, and gives the loudest sample and the largest difference.
        fn play(&mut self, blocks: usize) -> [f32; 2] {
            let info = MockInfoBuilder::new().build();
            let dt = 1.0 / SAMPLE_RATE as f64;
            let (mut a, mut b) = ([Frame::ZERO; BLOCK], [Frame::ZERO; BLOCK]);
            let (mut peak, mut apart) = (0.0f32, 0.0f32);
            for _ in 0..blocks {
                self.ours.0.on_start_processing();
                self.theirs.0.on_start_processing();
                self.ours.0.process(&mut a, dt, &info);
                self.theirs.0.process(&mut b, dt, &info);
                for (a, b) in a.iter().zip(&b) {
                    peak = peak.max(b.left.abs()).max(b.right.abs());
                    let off = *a - *b;
                    apart = apart.max(off.left.abs()).max(off.right.abs());
                }
            }
            [peak, apart]
        }

        fn ended(&self) -> [bool; 2] {
            let theirs = self.theirs.1.state() == PlaybackState::Stopped;
            [self.ours.1.ended(), theirs]
        }
    }

    #[test]
    fn a_quiet_sound_keeps_all_its_bits() {
        for peak in [0.9, 0.01, 0.0001] {
            let frames = tone(20_000, peak);
            let clip = Clip::new(&frames);
            let noise = frames
                .iter()
                .enumerate()
                .map(|(i, frame)| (clip.frame(i).left - frame[0]).powi(2))
                .sum::<f32>()
                / frames.len() as f32;
            let below = 20.0 * (noise.sqrt() / peak).log10();
            assert!(below < -98.0, "{below} dB");
        }
        assert_eq!(Clip::new(&[[0.0; 2]]).frame(0), Frame::ZERO);
    }

    #[test]
    fn a_sound_plays_as_from_full_samples() {
        let frames = tone(9000, 0.5);
        let clip = Clip::new(&frames);
        for rate in [1.0, 0.71, 1.37] {
            let mut both = Both::new(clip.play(rate), whole(&frames, rate));
            let [peak, apart] = both.play(40);
            assert!(peak > 0.3 && apart < 0.0001, "{peak} {apart}");
            assert_eq!(both.ended(), [false, false]);
            both.play(80);
            assert_eq!(both.ended(), [true, true]);
        }
    }

    #[test]
    fn a_loop_changes_its_pitch_and_stops_as_from_full_samples() {
        let frames = tone(3000, 0.5);
        let fade = linear_tween(40);
        let theirs = whole(&frames, 1.1)
            .loop_region(WHOLE_SOUND)
            .start_position(kira::sound::PlaybackPosition::Samples(1500))
            .fade_in_tween(fade);
        let mut both = Both::new(Clip::new(&frames).play(1.1).looped(0.5, fade), theirs);
        let [peak, apart] = both.play(100);
        assert!(peak > 0.3 && apart < 0.0001, "{peak} {apart}");
        both.ours.1.set_rate(0.8, fade);
        both.theirs.1.set_playback_rate(PlaybackRate(0.8), fade);
        let [_, apart] = both.play(100);
        assert!(apart < 0.0001, "{apart}");
        assert_eq!(both.ended(), [false, false]);
        both.ours.1.stop(fade);
        both.theirs.1.stop(fade);
        let [peak, apart] = both.play(100);
        assert!(peak > 0.1 && apart < 0.0001, "{peak} {apart}");
        assert_eq!(both.ended(), [true, true]);
    }

    #[test]
    fn a_sound_waits_before_it_begins() {
        let clip = Clip::new(&tone(9000, 0.5));
        let (mut sound, _handle) = clip.play(1.0).after(0.003).into_sound().expect("a sound");
        let info = MockInfoBuilder::new().build();
        let mut heard = Vec::new();
        for _ in 0..4 {
            let mut out = [Frame::ZERO; BLOCK];
            sound.process(&mut out, 1.0 / SAMPLE_RATE as f64, &info);
            heard.push(out.iter().any(|frame| *frame != Frame::ZERO));
        }
        // 0.003 s are a little more than one block of 128 samples.
        assert_eq!(heard, [false, true, true, true]);
    }
}
