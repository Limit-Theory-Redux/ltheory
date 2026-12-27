//! Takes the high frequencies out of a track, and costs nothing as long as it lets all of them through.

use std::f64::consts::PI;

use kira::command::{CommandReader, CommandWriter, ValueChangeCommand, command_writer_and_reader};
use kira::effect::{Effect, EffectBuilder};
use kira::info::Info;
use kira::{Frame, Parameter, Tween, Value};

use super::bus::settle;

/// The cutoff in Hz from which on nothing is taken out.
pub(crate) const OPEN: f32 = 20_000.0;

/// Adds a filter to a track, open at first.
pub(crate) struct Muffle;

pub(crate) struct MuffleHandle(CommandWriter<ValueChangeCommand<f64>>);

impl MuffleHandle {
    pub fn set_cutoff(&mut self, hz: f64, tween: Tween) {
        self.0.write(ValueChangeCommand {
            target: Value::Fixed(hz),
            tween,
        });
    }
}

impl EffectBuilder for Muffle {
    type Handle = MuffleHandle;

    fn build(self) -> (Box<dyn Effect>, MuffleHandle) {
        let (writer, commands) = command_writer_and_reader();
        let filter = Filter {
            commands,
            cutoff: Parameter::new(Value::Fixed(OPEN as f64), OPEN as f64),
            band: Frame::ZERO,
            low: Frame::ZERO,
        };
        (Box::new(filter), MuffleHandle(writer))
    }
}

/// A state variable low-pass, 12 dB an octave, without resonance.
struct Filter {
    commands: CommandReader<ValueChangeCommand<f64>>,
    cutoff: Parameter,
    band: Frame,
    low: Frame,
}

/// What a filter weighs its input and its memory with.
fn weights(hz: f64, dt: f64) -> [f32; 3] {
    let g = (PI * (hz * dt).clamp(0.0001, 0.49)).tan();
    let a = 1.0 / (1.0 + g * (g + 2.0));
    [a as f32, (g * a) as f32, (g * g * a) as f32]
}

impl Effect for Filter {
    fn on_start_processing(&mut self) {
        self.cutoff.read_command(&mut self.commands);
    }

    fn process(&mut self, input: &mut [Frame], dt: f64, info: &Info) {
        self.cutoff.update(dt * input.len() as f64, info);
        let (from, to) = (self.cutoff.previous_value(), self.cutoff.value());
        let open = OPEN as f64;
        if from >= open && to >= open {
            // As if it had followed all along, so that it sets in without a click.
            self.low = input.last().copied().unwrap_or(self.low);
            self.band = Frame::ZERO;
            return;
        }

        let mut w = weights(to, dt);
        let count = input.len() as f64;
        for (i, frame) in input.iter_mut().enumerate() {
            if from != to {
                w = weights(self.cutoff.interpolated_value((i + 1) as f64 / count), dt);
            }
            let rest = *frame - self.low;
            let band = self.band * w[0] + rest * w[1];
            let low = self.low + self.band * w[1] + rest * w[2];
            self.band = band * 2.0 - self.band;
            self.low = low * 2.0 - self.low;
            *frame = low;
        }
        settle(&mut self.band);
        settle(&mut self.low);
    }
}

#[cfg(test)]
mod tests {
    use kira::info::MockInfoBuilder;

    use super::super::convert::linear_tween;
    use super::*;

    const RATE: f64 = 48_000.0;

    /// Half a second of a tone, in the pieces the output works in.
    fn through(filter: &mut Box<dyn Effect>, hz: f64) -> (Vec<Frame>, Vec<Frame>) {
        let info = MockInfoBuilder::new().build();
        let tone: Vec<Frame> = (0..24_064)
            .map(|i| Frame::from_mono((i as f64 * hz / RATE * 2.0 * PI).sin() as f32))
            .collect();
        let mut out = tone.clone();
        for piece in out.chunks_mut(128) {
            filter.on_start_processing();
            filter.process(piece, 1.0 / RATE, &info);
        }
        (tone, out)
    }

    fn step(frames: &[Frame]) -> f32 {
        frames
            .windows(2)
            .map(|two| (two[1].left - two[0].left).abs())
            .fold(0.0, f32::max)
    }

    #[test]
    fn open_it_changes_nothing_and_closed_it_takes_out_the_highs() {
        let (mut filter, mut handle) = Muffle.build();
        let (tone, out) = through(&mut filter, 8000.0);
        assert!(tone == out);

        handle.set_cutoff(500.0, linear_tween(0));
        let (_, out) = through(&mut filter, 8000.0);
        let loudest = out[1000..].iter().map(|f| f.left.abs()).fold(0.0, f32::max);
        assert!(loudest < 0.01, "{loudest}");
        let (_, out) = through(&mut filter, 50.0);
        let loudest = out[1000..].iter().map(|f| f.left.abs()).fold(0.0, f32::max);
        assert!(loudest > 0.95, "{loudest}");

        handle.set_cutoff(OPEN as f64, linear_tween(30));
        let (tone, out) = through(&mut filter, 8000.0);
        assert!(tone[2000..] == out[2000..]);
    }

    #[test]
    fn it_closes_and_opens_without_a_click() {
        let (mut filter, mut handle) = Muffle.build();
        through(&mut filter, 300.0);
        for hz in [400.0, OPEN as f64] {
            handle.set_cutoff(hz, linear_tween(30));
            let (tone, out) = through(&mut filter, 300.0);
            // The first piece begins where the last tone ended.
            assert!(step(&out[128..]) < step(&tone) * 1.05, "{hz}");
        }
    }
}
