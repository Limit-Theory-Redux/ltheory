//! What a layer starts from: noise, tones, pressure waves, strikes, pulses and grains.

use std::f64::consts::PI;

use super::dsp::{BLOCK, Coefficients, RATE, Rng, State, Stretch, db_to_gain, moves};
use super::recipe::{Colour, FilterKind, Layer, SourceKind, Wave};

/// One or two channels of equal length. One stands for both sides alike.
pub(crate) type Channels = Vec<Vec<f32>>;

/// The layer's source over `stretch`: for a looped sound exactly one turn, whose end runs on into its start.
pub(crate) fn render(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    match layer.source {
        SourceKind::Noise => noise(layer, stretch, rng),
        SourceKind::Tone => tone(layer, stretch, rng),
        SourceKind::Blast => blast(layer, stretch),
        SourceKind::Strike => strike(layer, stretch, rng),
        SourceKind::Pulses => pulses(layer, stretch, rng),
        SourceKind::Crackle => crackle(layer, stretch, rng),
    }
}

/// The shares of what both sides have in common and of what differs, for a width of 0 to 1.
fn shares(width: f32) -> (f32, f32) {
    let angle = width.clamp(0.0, 1.0) * std::f32::consts::FRAC_PI_4;
    (angle.cos(), angle.sin())
}

fn white(len: usize, mut rng: Rng) -> Vec<f32> {
    (0..len).map(|_| rng.signed() as f32).collect()
}

/// Turns white noise pink: a sum of leaky averages of different lengths (P. Kellet's filter).
struct Pink([f64; 7]);

impl Pink {
    fn run(&mut self, white: f64) -> f64 {
        let b = &mut self.0;
        b[0] = 0.99886 * b[0] + white * 0.0555179;
        b[1] = 0.99332 * b[1] + white * 0.0750759;
        b[2] = 0.96900 * b[2] + white * 0.153852;
        b[3] = 0.86650 * b[3] + white * 0.3104856;
        b[4] = 0.55000 * b[4] + white * 0.5329522;
        b[5] = -0.7616 * b[5] - white * 0.0168980;
        let sum = b[..6].iter().sum::<f64>() + b[6] + white * 0.5362;
        b[6] = white * 0.115926;
        sum * 0.11
    }
}

fn coloured(mut samples: Vec<f32>, colour: Colour, looped: bool) -> Vec<f32> {
    let mut pink = Pink([0.0; 7]);
    let mut brown = 0.0f64;
    let mut run = |white: f32| -> f32 {
        let white = white as f64;
        match colour {
            Colour::White => white as f32,
            Colour::Pink => pink.run(white) as f32,
            Colour::Brown => {
                brown = brown * 0.998 + white * 0.063;
                brown as f32
            }
        }
    };
    if looped {
        // Once round first, so that the end leaves the filter as the start finds it.
        for s in &samples {
            run(*s);
        }
    }
    for s in &mut samples {
        *s = run(*s);
    }
    samples
}

fn noise(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    let looped = stretch.turn.is_some();
    let make = |part| coloured(white(stretch.len, rng.part(part)), layer.colour, looped);
    let common = make(1);
    if layer.width <= 0.0 {
        return vec![common];
    }
    let differing = make(2);
    let (a, b) = shares(layer.width);
    let side = |sign: f32| {
        common
            .iter()
            .zip(&differing)
            .map(|(m, s)| m * a + s * b * sign)
            .collect()
    };
    vec![side(1.0), side(-1.0)]
}

/// Rounds the corner of a jump at the wrap of `phase` (0 to 1), which moves by `step` a sample.
fn corner(phase: f64, step: f64) -> f64 {
    if phase < step {
        let x = phase / step;
        2.0 * x - x * x - 1.0
    } else if phase > 1.0 - step {
        let x = (phase - 1.0) / step;
        x * x + 2.0 * x + 1.0
    } else {
        0.0
    }
}

fn oscillate(wave: Wave, phase: f64, step: f64) -> f64 {
    let phase = phase.rem_euclid(1.0);
    match wave {
        Wave::Sine | Wave::Random | Wave::Throb => (phase * 2.0 * PI).sin(),
        Wave::Triangle => 1.0 - 4.0 * (phase - 0.5).abs(),
        Wave::Saw => 2.0 * phase - 1.0 - corner(phase, step),
        Wave::Square => {
            let half = (phase + 0.5).rem_euclid(1.0);
            let sign = if phase < 0.5 { 1.0 } else { -1.0 };
            sign + corner(phase, step) - corner(half, step)
        }
    }
}

fn tone(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    let hz = layer.hz.as_ref().expect("checked: a tone has hz");
    let vibrato = layer
        .vibrato
        .as_ref()
        .map(|motion| moves(motion, stretch, &rng.part(3)));

    // The base pitch as steps of phase, one a sample.
    let mut steps = Vec::with_capacity(stretch.len);
    for block in 0..stretch.len.div_ceil(BLOCK) {
        let mut hz = hz.ratio_at(stretch.time(block * BLOCK)) as f64;
        if let Some(vibrato) = &vibrato {
            hz *= 2f64.powf(vibrato[block] as f64 / 12.0);
        }
        let end = (steps.len() + BLOCK).min(stretch.len);
        steps.resize(end, hz / RATE);
    }
    let cycles: f64 = steps.iter().sum();
    // A loop's oscillators have to go round a whole number of times.
    let fit = |ratio: f64| {
        if stretch.turn.is_some() && cycles > 0.0 {
            (cycles * ratio).round().max(1.0) / cycles
        } else {
            ratio
        }
    };

    let count = layer.voices.unwrap_or(1).max(1);
    let sides = if layer.width > 0.0 && count > 1 { 2 } else { 1 };
    let mut channels = vec![vec![0.0f32; stretch.len]; sides];
    let mut starts = rng.part(4);
    for voice in 0..count {
        let place = if count > 1 {
            2.0 * voice as f64 / (count - 1) as f64 - 1.0
        } else {
            0.0
        };
        let ratio = fit(2f64.powf(place * layer.detune as f64 / 2400.0));
        let mut phase = if count > 1 { starts.unit() } else { 0.0 };
        let mut bend_phase = 0.0;
        // Neighbours in pitch go to opposite sides, so that neither side is the higher one.
        let side = if voice % 2 == 0 { 1.0 } else { -1.0 } * layer.width * place.abs() as f32;
        // Two alike would beat down to silence and up again.
        let weight = if count == 2 && voice == 1 { 0.4 } else { 1.0 };
        let gains = [(1.0 + side) * weight, (1.0 - side) * weight];
        let bend = layer
            .fm
            .as_ref()
            .map(|fm| (fm, fit(ratio * fm.ratio as f64)));
        for (i, step) in steps.iter().enumerate() {
            let own = step * ratio;
            let mut at = phase;
            if let Some((fm, ratio)) = &bend {
                let index = fm.index.at(stretch.time(i)) as f64;
                at += (bend_phase * 2.0 * PI).sin() * index / (2.0 * PI);
                bend_phase = (bend_phase + step * ratio).fract();
            }
            let value = oscillate(layer.wave, at, own) as f32 / count as f32;
            phase = (phase + own).fract();
            for (channel, gain) in channels.iter_mut().zip(gains) {
                channel[i] += value * gain;
            }
        }
    }
    channels
}

/// The times and strengths at which a layer's blast or strike comes.
fn hits(layer: &Layer) -> impl Iterator<Item = (f64, f32)> + '_ {
    std::iter::once((0.0, 1.0)).chain(
        layer
            .hits
            .iter()
            .map(|hit| (hit[0] as f64, db_to_gain(hit[1]))),
    )
}

/// Adds `value(seconds since at)` for `seconds` from `at` seconds on; round the turn of a loop.
fn add(
    samples: &mut [f32],
    looped: bool,
    at: f64,
    seconds: f64,
    mut value: impl FnMut(f64) -> f64,
) {
    let len = samples.len();
    let first = (at * RATE).ceil() as usize;
    let last = ((at + seconds) * RATE) as usize;
    for i in first..=last {
        let to = if looped { i % len } else { i };
        let Some(sample) = samples.get_mut(to) else {
            break;
        };
        *sample += value(i as f64 / RATE - at) as f32;
    }
}

/// The pressure of an ideal blast wave: a jump, a positive phase of `ms` and a weaker, longer suction, which
/// together move no air in the end. Its spectrum has its top near `240 / ms` Hz.
fn blast(layer: &Layer, stretch: Stretch) -> Channels {
    let phase = layer.ms.expect("checked: a blast has ms") as f64 / 1000.0;
    let mut samples = vec![0.0; stretch.len];
    for (at, gain) in hits(layer) {
        add(
            &mut samples,
            stretch.turn.is_some(),
            at,
            phase * 12.0,
            |t| {
                let rise = (t * 8000.0).min(1.0);
                let x = t / phase;
                rise * (1.0 - x) * (-x).exp() * gain as f64
            },
        );
    }
    vec![samples]
}

/// A push that swells and falls within `contact` seconds: the longer, the softer and heavier what hits.
fn push(contact: f64, gain: f64, rough: f64, mut rng: Rng) -> impl FnMut(f64) -> f64 {
    move |t| {
        let swell = (t / contact * PI).sin().max(0.0).powi(2);
        swell * gain * (1.0 - rough + rough * rng.signed() * 1.5)
    }
}

fn strike(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    let contact = layer.ms.expect("checked: a strike has ms") as f64 / 1000.0;
    let mut samples = vec![0.0; stretch.len];
    for (n, (at, gain)) in hits(layer).enumerate() {
        let push = push(
            contact,
            gain as f64,
            layer.rough as f64,
            rng.part(10 + n as u64),
        );
        add(&mut samples, stretch.turn.is_some(), at, contact, push);
    }
    vec![samples]
}

fn pulses(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    let contact = layer.ms.expect("checked: pulses have ms") as f64 / 1000.0;
    let rate = layer.rate.as_ref().expect("checked: pulses have a rate");
    let pattern: &[f32] = if layer.pattern.is_empty() {
        &[1.0]
    } else {
        &layer.pattern
    };
    let looped = stretch.turn.is_some();
    // In a loop the pattern has to come out whole, too.
    let rate_at = |t: f32| {
        let rate = rate.ratio_at(t) as f64;
        stretch.whole(rate / pattern.len() as f64) * pattern.len() as f64
    };
    let end = stretch.len as f64 / RATE;
    let mut dice = rng.part(5);
    let mut samples = vec![0.0; stretch.len];
    let mut at = 0.0;
    let mut n = 0;
    while at < end - 1e-6 {
        let gap = 1.0 / rate_at(at as f32).max(0.1);
        let late = dice.unit() * layer.jitter as f64 * gap;
        let push = push(
            contact,
            pattern[n % pattern.len()] as f64,
            layer.rough as f64,
            rng.part(100 + n as u64),
        );
        add(&mut samples, looped, at + late, contact, push);
        at += gap;
        n += 1;
    }
    vec![samples]
}

fn crackle(layer: &Layer, stretch: Stretch, rng: &Rng) -> Channels {
    let length = layer.ms.expect("checked: crackle has ms") as f64 / 1000.0;
    let rate = layer.rate.as_ref().expect("checked: crackle has a rate");
    let [low, high] = layer.range.expect("checked: crackle has a range");
    let looped = stretch.turn.is_some();
    let sides = if layer.width > 0.0 { 2 } else { 1 };
    let mut channels = vec![vec![0.0f32; stretch.len]; sides];
    let mut dice = rng.part(6);
    for block in 0..stretch.len.div_ceil(BLOCK) {
        let from = (block * BLOCK) as f64 / RATE;
        let expected = rate.at(from as f32).max(0.0) as f64 * BLOCK as f64 / RATE;
        // What comes by chance, one after each other's mean time apart on average, has such gaps.
        let gap = |dice: &mut Rng| -(1.0 - dice.unit()).ln();
        let mut chance = gap(&mut dice);
        while chance < expected {
            chance += gap(&mut dice);
            let at = from + dice.unit() * BLOCK as f64 / RATE;
            let hz = low as f64 * (high as f64 / low as f64).powf(dice.unit());
            let gain = db_to_gain(-layer.spread * dice.unit() as f32) as f64
                * if dice.unit() < 0.5 { 1.0 } else { -1.0 };
            let seconds = length * (0.5 + dice.unit());
            let pan = dice.signed() as f32 * layer.width;
            let rough = layer.rough as f64;
            let seed = dice.part(block as u64);
            // A tone that rings on is a drop of water: this one is gone after three waves.
            let knock = seconds.min(3.0 / hz);
            let around = Coefficients::new(FilterKind::Band, hz, 0.8, 0.0);
            // A deep band holds little of the noise, and is to be as strong as a high one.
            let lift = 0.6 * (RATE / hz).sqrt();
            for (channel, side) in channels.iter_mut().zip([1.0 + pan, 1.0 - pan]) {
                let (mut noise, mut state) = (seed.clone(), State::default());
                add(channel, looped, at, seconds, |t| {
                    let knock = (t * hz * 2.0 * PI).sin() * 10f64.powf(-3.0 * t / knock);
                    let grit =
                        state.run(&around, noise.signed() * lift) * 10f64.powf(-3.0 * t / seconds);
                    (knock * (1.0 - rough) + grit * rough) * gain * side as f64
                });
            }
        }
    }
    channels
}
