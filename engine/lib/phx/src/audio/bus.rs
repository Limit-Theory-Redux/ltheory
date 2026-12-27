//! What the groups do to each other: they share a room, and quieten what plays under them. Also what holds
//! the sum together.
//!
//! All of it runs within one block of the output, on the output's thread.

use std::f64::consts::PI;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

use kira::command::{CommandReader, CommandWriter, ValueChangeCommand, command_writer_and_reader};
use kira::effect::reverb::{ReverbBuilder, ReverbHandle};
use kira::effect::{Effect, EffectBuilder};
use kira::info::Info;
use kira::{Decibels, Frame, Mix, Parameter, Tween, Value};

/// Seconds over which a group's loudness is measured.
const HEARD: f64 = 0.02;

fn db(power: f32) -> f32 {
    10.0 * power.max(1e-12).log10()
}

fn amplitude(db: f32) -> f32 {
    10f32.powf(db / 20.0)
}

/// How much of the way a value goes in `seconds` when it has two thirds of it behind it after `time`.
fn share(seconds: f64, time: f64) -> f32 {
    (1.0 - (-seconds / time).exp()) as f32
}

/// How loud a group is at the moment, in dB below full scale.
#[derive(Clone)]
pub(crate) struct Level(Arc<AtomicU32>);

impl Level {
    pub fn new() -> Self {
        Self(Arc::new(AtomicU32::new(f32::NEG_INFINITY.to_bits())))
    }

    fn set(&self, db: f32) {
        self.0.store(db.to_bits(), Ordering::Relaxed);
    }

    fn get(&self) -> f32 {
        f32::from_bits(self.0.load(Ordering::Relaxed))
    }
}

/// What the groups send into the room they share.
#[derive(Clone, Default)]
pub(crate) struct Doorway(Arc<Mutex<Vec<Frame>>>);

/// Measures a group, and sends some of it into the room.
pub(crate) struct Tap {
    level: Level,
    power: f32,
    doorway: Doorway,
    send: f32,
}

impl Tap {
    /// `send` is what goes into the room, in dB; nothing goes in without it.
    pub fn new(level: Level, doorway: Doorway, send: Option<f32>) -> Self {
        Self {
            level,
            power: 0.0,
            doorway,
            send: send.map_or(0.0, amplitude),
        }
    }
}

impl Effect for Tap {
    fn process(&mut self, input: &mut [Frame], dt: f64, _info: &Info) {
        let mut power = 0.0;
        for frame in input.iter() {
            power += frame.left * frame.left + frame.right * frame.right;
        }
        power /= 2.0 * input.len().max(1) as f32;
        self.power += (power - self.power) * share(dt * input.len() as f64, HEARD);
        self.level.set(db(self.power));

        if self.send > 0.0 && power > 0.0 {
            let mut room = self.doorway.0.lock().unwrap_or_else(|err| err.into_inner());
            if room.len() < input.len() {
                room.resize(input.len(), Frame::ZERO);
            }
            for (into, frame) in room.iter_mut().zip(input.iter()) {
                *into += *frame * self.send;
            }
        }
    }
}

/// How large a room sounds, and how much of it is heard.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Room {
    /// In dB.
    pub gain: f32,
    /// From 0, a cabin, to 1, a hall without end.
    pub size: f32,
}

pub(crate) struct RoomHandle {
    gain: CommandWriter<ValueChangeCommand<Decibels>>,
    reverb: ReverbHandle,
}

impl RoomHandle {
    pub fn set(&mut self, room: Room, tween: Tween) {
        self.gain.write(ValueChangeCommand {
            target: Value::Fixed(Decibels(room.gain.max(Decibels::SILENCE.0))),
            tween,
        });
        let (feedback, damping) = room.walls();
        self.reverb.set_feedback(feedback, tween);
        self.reverb.set_damping(damping, tween);
    }
}

impl Room {
    /// How much comes back from its walls, and how much of the highs they take. A large one is dark.
    fn walls(self) -> (f64, f64) {
        let size = self.size.clamp(0.0, 1.0) as f64;
        (0.55 + 0.4 * size, 0.35 + 0.35 * size)
    }
}

/// Adds what comes back of the room to a track. The lows stay out of it: they would only blur.
pub(crate) struct RoomEffect {
    pub room: Room,
    pub doorway: Doorway,
}

struct RoomProcess {
    doorway: Doorway,
    gains: CommandReader<ValueChangeCommand<Decibels>>,
    gain: Parameter<Decibels>,
    reverb: Box<dyn Effect>,
    cut: Pass,
    /// Seconds until it rests.
    left: f64,
    wet: Vec<Frame>,
}

/// The frequency below which nothing goes into the room, in Hz.
const ROOM_LOWS: f64 = 220.0;
/// The room rests once it has been quieter than this (its power) for so many seconds: a sound that goes on fading
/// into nothing would cost ever more to work out on some processors.
const ROOM_STILL: f32 = 1e-13;
const ROOM_RESTS: f64 = 0.3;

impl EffectBuilder for RoomEffect {
    type Handle = RoomHandle;

    fn build(self) -> (Box<dyn Effect>, RoomHandle) {
        let (feedback, damping) = self.room.walls();
        let (reverb, handle) = ReverbBuilder::new()
            .feedback(feedback)
            .damping(damping)
            .mix(Mix::WET)
            .build();
        let (writer, gains) = command_writer_and_reader();
        let gain = Decibels(self.room.gain);
        let process = RoomProcess {
            doorway: self.doorway,
            gains,
            gain: Parameter::new(Value::Fixed(gain), gain),
            reverb,
            cut: Pass::default(),
            left: 0.0,
            wet: Vec::new(),
        };
        (
            Box::new(process),
            RoomHandle {
                gain: writer,
                reverb: handle,
            },
        )
    }
}

impl Effect for RoomProcess {
    fn init(&mut self, sample_rate: u32, internal_buffer_size: usize) {
        self.reverb.init(sample_rate, internal_buffer_size);
        self.wet.resize(internal_buffer_size, Frame::ZERO);
        self.doorway
            .0
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .resize(internal_buffer_size, Frame::ZERO);
    }

    fn on_change_sample_rate(&mut self, sample_rate: u32) {
        self.reverb.on_change_sample_rate(sample_rate);
    }

    fn on_start_processing(&mut self) {
        self.gain.read_command(&mut self.gains);
        self.reverb.on_start_processing();
    }

    fn process(&mut self, input: &mut [Frame], dt: f64, info: &Info) {
        let seconds = dt * input.len() as f64;
        self.gain.update(seconds, info);
        if self.wet.len() < input.len() {
            self.wet.resize(input.len(), Frame::ZERO);
        }
        let wet = &mut self.wet[..input.len()];
        {
            let mut room = self.doorway.0.lock().unwrap_or_else(|err| err.into_inner());
            for (i, frame) in wet.iter_mut().enumerate() {
                *frame = room.get_mut(i).map_or(Frame::ZERO, std::mem::take);
            }
        }
        if wet.iter().any(|frame| *frame != Frame::ZERO) {
            self.left = ROOM_RESTS;
        }
        self.left -= seconds;
        if self.left <= 0.0 {
            return;
        }
        let weights = Weights::new(ROOM_LOWS, dt);
        for frame in wet.iter_mut() {
            *frame = self.cut.split(*frame, weights).1;
        }
        self.cut.settle();
        self.reverb.process(wet, dt, info);
        let power = wet.iter().map(|f| f.left * f.left + f.right * f.right);
        if power.sum::<f32>() > ROOM_STILL * wet.len() as f32 {
            self.left = ROOM_RESTS;
        }
        let count = input.len() as f64;
        for (i, (frame, wet)) in input.iter_mut().zip(wet.iter()).enumerate() {
            let gain = self.gain.interpolated_value((i + 1) as f64 / count);
            *frame += *wet * gain.as_amplitude();
        }
    }
}

/// Turns a group down while others are loud, and lets it come back after them.
pub(crate) struct Duck {
    keys: Vec<Level>,
    /// The loudness of the others at which it begins to step back, in dB below full scale.
    from: f32,
    /// How far it steps back at most, in dB.
    most: f32,
    /// How far it has stepped back, in dB.
    back: f32,
}

/// Seconds a group takes to step back and to return.
const DUCK_DOWN: f64 = 0.012;
const DUCK_UP: f64 = 0.35;
/// How many dB a group steps back for each dB the others are over the mark.
const DUCK_RATIO: f32 = 0.6;

impl Duck {
    pub fn new(keys: Vec<Level>, from: f32, most: f32) -> Self {
        Self {
            keys,
            from,
            most,
            back: 0.0,
        }
    }
}

impl Effect for Duck {
    fn process(&mut self, input: &mut [Frame], dt: f64, _info: &Info) {
        let loudest = self
            .keys
            .iter()
            .map(Level::get)
            .fold(f32::NEG_INFINITY, f32::max);
        let wanted = ((loudest - self.from) * DUCK_RATIO).clamp(0.0, self.most);
        let time = if wanted > self.back {
            DUCK_DOWN
        } else {
            DUCK_UP
        };
        let before = self.back;
        self.back += (wanted - before) * share(dt * input.len() as f64, time);
        if self.back < 0.01 && before < 0.01 {
            self.back = 0.0;
            return;
        }
        let (from, to) = (amplitude(-before), amplitude(-self.back));
        let step = (to - from) / input.len().max(1) as f32;
        let mut gain = from;
        for frame in input {
            gain += step;
            *frame *= gain;
        }
    }
}

/// One second-order filter that gives what is below its frequency and what is above, 12 dB an octave each.
#[derive(Default)]
struct Pass {
    band: Frame,
    low: Frame,
}

/// What a [`Pass`] weighs its input and its memory with.
#[derive(Clone, Copy)]
struct Weights {
    a: f32,
    b: f32,
    c: f32,
}

impl Weights {
    fn new(hz: f64, dt: f64) -> Self {
        let g = (PI * (hz * dt).min(0.49)).tan();
        let a = 1.0 / (1.0 + g * (g + std::f64::consts::SQRT_2));
        Self {
            a: a as f32,
            b: (g * a) as f32,
            c: (g * g * a) as f32,
        }
    }
}

impl Pass {
    fn split(&mut self, frame: Frame, w: Weights) -> (Frame, Frame) {
        let rest = frame - self.low;
        let band = self.band * w.a + rest * w.b;
        let low = self.low + self.band * w.b + rest * w.c;
        self.band = band * 2.0 - self.band;
        self.low = low * 2.0 - self.low;
        (low, frame - band * std::f32::consts::SQRT_2 - low)
    }

    /// Forgets what is too quiet to be heard, instead of fading it for ever.
    fn settle(&mut self) {
        for held in [&mut self.band, &mut self.low] {
            settle(held);
        }
    }
}

/// Makes a value held from sample to sample nothing at all once it can't be heard.
pub(crate) fn settle(held: &mut Frame) {
    if held.left.abs() < 1e-12 && held.right.abs() < 1e-12 {
        *held = Frame::ZERO;
    }
}

/// Parts the lows from the rest, 24 dB an octave each way (Linkwitz-Riley). Together they are as loud as the input
/// at every frequency.
#[derive(Default)]
struct Split {
    both: Pass,
    low: Pass,
    rest: Pass,
}

impl Split {
    fn part(&mut self, frame: Frame, w: Weights) -> (Frame, Frame) {
        let (low, rest) = self.both.split(frame, w);
        (self.low.split(low, w).0, self.rest.split(rest, w).1)
    }
}

/// One band of [`Glue`].
struct Band {
    /// The loudness from which on it is held back, in dB below full scale.
    from: f32,
    /// How much of what is over that is taken away.
    take: f32,
    /// Seconds in which it sets in and lets go.
    down: f64,
    up: f64,
    power: f32,
    back: f32,
    gain: f32,
}

impl Band {
    /// The gain for the next few samples, from the mean power of the last.
    fn follow(&mut self, power: f32, seconds: f64) -> f32 {
        const KNEE: f32 = 6.0;
        self.power += (power - self.power) * share(seconds, HEARD);
        let over = db(self.power) - self.from;
        let over = if over <= -KNEE {
            0.0
        } else if over < KNEE {
            (over + KNEE) * (over + KNEE) / (4.0 * KNEE)
        } else {
            over
        };
        let wanted = over * self.take;
        let time = if wanted > self.back {
            self.down
        } else {
            self.up
        };
        self.back += (wanted - self.back) * share(seconds, time);
        amplitude(-self.back)
    }
}

/// Holds many sounds together: the lows and the rest are each held back when they pile up, so that a blast
/// neither takes the rest with it nor turns into mud, and the lows come from the middle.
pub(crate) struct Glue {
    split: Split,
    low: Band,
    rest: Band,
}

/// The frequency that parts the two bands, in Hz.
const LOWS: f64 = 130.0;
/// Samples for which a gain is worked out at a time.
const PIECE: usize = 32;

impl Glue {
    pub fn new() -> Self {
        let band = |from, take, down, up| Band {
            from,
            take,
            down,
            up,
            power: 0.0,
            back: 0.0,
            gain: 1.0,
        };
        Self {
            split: Split::default(),
            low: band(-19.0, 0.6, 0.03, 0.25),
            rest: band(-19.0, 0.45, 0.02, 0.2),
        }
    }
}

impl Effect for Glue {
    fn process(&mut self, input: &mut [Frame], dt: f64, _info: &Info) {
        let weights = Weights::new(LOWS, dt);
        let mut lows = [0.0f32; PIECE];
        for piece in input.chunks_mut(PIECE) {
            let (mut low_power, mut rest_power) = (0.0, 0.0);
            for (frame, low) in piece.iter_mut().zip(&mut lows) {
                let (below, rest) = self.split.part(*frame, weights);
                *low = (below.left + below.right) * 0.5;
                *frame = rest;
                low_power += *low * *low;
                rest_power += (frame.left * frame.left + frame.right * frame.right) * 0.5;
            }
            let count = piece.len() as f32;
            let seconds = dt * piece.len() as f64;
            let low_to = self.low.follow(low_power / count, seconds);
            let rest_to = self.rest.follow(rest_power / count, seconds);
            let low_step = (low_to - self.low.gain) / count;
            let rest_step = (rest_to - self.rest.gain) / count;
            for pass in [
                &mut self.split.both,
                &mut self.split.low,
                &mut self.split.rest,
            ] {
                pass.settle();
            }
            for (frame, low) in piece.iter_mut().zip(&lows) {
                self.low.gain += low_step;
                self.rest.gain += rest_step;
                *frame = *frame * self.rest.gain + Frame::from_mono(*low * self.low.gain);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use kira::info::MockInfoBuilder;

    use super::super::convert::linear_tween;
    use super::*;

    const RATE: f64 = 48_000.0;

    fn tone(hz: f64, level: f32, seconds: f64) -> Vec<Frame> {
        (0..(seconds * RATE) as usize)
            .map(|i| Frame::from_mono((i as f64 * hz / RATE * 2.0 * PI).sin() as f32 * level))
            .collect()
    }

    fn run(effect: &mut dyn Effect, frames: &mut [Frame]) {
        let info = MockInfoBuilder::new().build();
        for piece in frames.chunks_mut(128) {
            effect.on_start_processing();
            effect.process(piece, 1.0 / RATE, &info);
        }
    }

    /// The mean loudness of the last quarter.
    fn end(frames: &[Frame]) -> f32 {
        let last = &frames[frames.len() * 3 / 4..];
        db(last.iter().map(|f| f.left * f.left).sum::<f32>() / last.len() as f32)
    }

    #[test]
    fn a_group_steps_back_under_a_loud_one_and_returns() {
        let level = Level::new();
        let mut tap = Tap::new(level.clone(), Doorway::default(), None);
        let mut duck = Duck::new(vec![level], -30.0, 6.0);

        let mut quiet = tone(200.0, 0.1, 0.5);
        let before = quiet.clone();
        run(&mut duck, &mut quiet);
        assert!(before == quiet);

        run(&mut tap, &mut tone(100.0, 0.5, 0.3));
        let mut under = tone(200.0, 0.1, 0.5);
        run(&mut duck, &mut under);
        assert!((end(&before) - end(&under) - 6.0).abs() < 0.1);

        run(&mut tap, &mut vec![Frame::ZERO; 24_000]);
        let mut after = tone(200.0, 0.1, 3.0);
        run(&mut duck, &mut after);
        assert!((end(&before) - end(&after)).abs() < 0.1);
    }

    #[test]
    fn the_glue_leaves_the_quiet_alone_and_holds_back_the_loud() {
        for hz in [60.0, 1000.0] {
            let quiet = tone(hz, 0.02, 1.0);
            let mut out = quiet.clone();
            run(&mut Glue::new(), &mut out);
            assert!((end(&quiet) - end(&out)).abs() < 0.2, "{hz} Hz");
            let loud = tone(hz, 0.9, 1.0);
            let mut out = loud.clone();
            run(&mut Glue::new(), &mut out);
            let back = end(&loud) - end(&out);
            assert!((4.0..12.0).contains(&back), "{hz} Hz: {back} dB");
        }
    }

    #[test]
    fn a_loud_low_leaves_the_highs_as_they_are() {
        let high = tone(3000.0, 0.02, 1.0);
        let mut both: Vec<Frame> = high
            .iter()
            .zip(tone(50.0, 0.8, 1.0))
            .map(|(a, b)| *a + b)
            .collect();
        run(&mut Glue::new(), &mut both);
        // The difference of neighbours is mostly the high tone.
        let steps = |frames: &[Frame]| -> f32 {
            let last = &frames[frames.len() / 2..];
            last.windows(2)
                .map(|two| (two[1].left - two[0].left).powi(2))
                .sum()
        };
        let change = db(steps(&both) / steps(&high));
        assert!(change.abs() < 1.0, "{change} dB");
    }

    #[test]
    fn a_room_answers_after_the_sound_and_falls_silent() {
        let doorway = Doorway::default();
        let mut tap = Tap::new(Level::new(), doorway.clone(), Some(0.0));
        let room = Room {
            gain: 0.0,
            size: 0.8,
        };
        let (mut effect, mut handle) = RoomEffect { room, doorway }.build();
        effect.init(RATE as u32, 128);
        let info = MockInfoBuilder::new().build();
        let mut piece = |shot: bool, handle: &mut RoomHandle, hz: f64, close: bool| {
            if close {
                handle.set(
                    Room {
                        gain: -60.0,
                        ..room
                    },
                    linear_tween(0),
                );
            }
            let mut out = Vec::new();
            let mut input = if shot {
                tone(hz, 0.5, 0.1)
            } else {
                vec![Frame::ZERO; 48_000]
            };
            for block in input.chunks_mut(128) {
                tap.process(block, 1.0 / RATE, &info);
                let mut heard = vec![Frame::ZERO; block.len()];
                effect.on_start_processing();
                effect.process(&mut heard, 1.0 / RATE, &info);
                out.extend(heard);
            }
            out.iter().map(|f| f.left * f.left).sum::<f32>()
        };
        piece(true, &mut handle, 800.0, false);
        let answer = piece(false, &mut handle, 800.0, false);
        assert!(answer > 0.0);
        let later: Vec<f32> = (0..8)
            .map(|_| piece(false, &mut handle, 800.0, false))
            .collect();
        assert!(later[1] < answer * 0.1, "{answer} {later:?}");
        assert_eq!(later[7], 0.0);
        piece(true, &mut handle, 40.0, false);
        let low = piece(false, &mut handle, 40.0, false);
        assert!(low < answer * 0.2, "{answer} {low}");
        piece(true, &mut handle, 800.0, true);
        assert!(piece(false, &mut handle, 800.0, true) < answer * 1e-4);
    }
}
