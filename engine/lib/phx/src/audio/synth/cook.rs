//! Turns a recipe into samples.

use std::collections::VecDeque;

use super::dsp::{
    BLOCK, RATE, Rng, SAMPLE_RATE, Stretch, db_to_gain, filter, filter_fixed, peak, saturate, sway,
};
use super::recipe::{Envelope, FilterKind, Layer, Recipe, SourceKind};
use super::source::{self, Channels};
use super::{body, measure, space};

/// The highest a finished sound gets, between its samples too: one dB below full scale.
const CEILING_DB: f32 = -1.0;
/// Left and right are alike below this, in Hz, unless the recipe is `wide`: bass from one side only is weak and
/// unpleasant.
const MONO_BELOW: f64 = 120.0;
/// Nothing sounds below this, in Hz; it would only take headroom.
const FLOOR: f64 = 24.0;

/// A finished sound: left and right samples at [`SAMPLE_RATE`].
#[derive(Debug, Clone, PartialEq)]
pub struct Cooked {
    pub frames: Vec<[f32; 2]>,
    pub looped: bool,
}

impl Cooked {
    pub fn seconds(&self) -> f32 {
        self.frames.len() as f32 / SAMPLE_RATE as f32
    }
}

/// Cooks one take of a recipe. Equal recipes and takes give equal samples. Fails if [`Recipe::check`] does.
pub fn cook(recipe: &Recipe, take: u32) -> Result<Cooked, String> {
    recipe.check()?;
    let root = Rng::new(recipe.seed as u64).part(1000 + take as u64);
    let blocks = (recipe.seconds as f64 * RATE / BLOCK as f64).round() as usize;
    let len = blocks.max(1) * BLOCK;
    // A loop goes round until bodies and tails have settled, and its last turn is kept: its end then runs
    // into its start as any two moments of it do.
    let whole = if recipe.looped {
        let settling = (3.0 / recipe.seconds).ceil().max(1.0) as usize;
        Stretch {
            len: len * (settling + 1),
            turn: Some(len),
        }
    } else {
        Stretch { len, turn: None }
    };

    let mut out = vec![[0.0f32; 2]; whole.len];
    let mut send = vec![[0.0f32; 2]; whole.len];
    for (i, layer) in recipe.layers.iter().enumerate() {
        add_layer(layer, whole, &root.part(i as u64), &mut out, &mut send);
    }
    if let Some(space) = &recipe.space {
        space::surround(&send, &mut out, space, &root);
    }

    let mut sides = split(&out);
    if !recipe.wide {
        keep_bass_central(&mut sides);
    }
    for (i, f) in recipe.filters.iter().enumerate() {
        for side in &mut sides {
            filter(side, f, whole, &root.part(500 + i as u64));
        }
    }
    for (i, motion) in recipe.motions.iter().enumerate() {
        for side in &mut sides {
            sway(side, motion, whole, &root.part(600 + i as u64));
        }
    }
    let settled = whole.len - len;
    if let Some(drive) = &recipe.drive {
        let loudest = peak(&sides[0][settled..]).max(peak(&sides[1][settled..]));
        for side in &mut sides {
            saturate(side, drive, loudest);
        }
    }
    for side in &mut sides {
        for q in [0.541, 1.307] {
            filter_fixed(side, FilterKind::Low, recipe.top as f64, q);
        }
        filter_fixed(side, FilterKind::High, FLOOR, 0.707);
    }
    let mut frames: Vec<[f32; 2]> = (settled..whole.len)
        .map(|i| [sides[0][i], sides[1][i]])
        .collect();
    if !recipe.looped {
        fade_ends(&mut frames);
    }
    master(&mut frames, recipe.looped, recipe.loudness, recipe.crush);
    Ok(Cooked {
        frames,
        looped: recipe.looped,
    })
}

/// Cooks one layer and adds it to the dry sound and to what goes into the space.
fn add_layer(
    layer: &Layer,
    whole: Stretch,
    rng: &Rng,
    out: &mut [[f32; 2]],
    send: &mut [[f32; 2]],
) {
    let from = match whole.turn {
        Some(_) => 0,
        None => ((layer.at as f64 * RATE) as usize).min(whole.len),
    };
    let stretch = match whole.turn {
        Some(_) => whole,
        None => Stretch {
            len: life(layer, whole.len - from),
            turn: None,
        },
    };
    if stretch.len == 0 {
        return;
    }

    let mut channels = match whole.turn {
        None => source::render(layer, stretch, rng),
        Some(turn) => {
            let once = Stretch { len: turn, ..whole };
            let mut channels = source::render(layer, once, rng);
            for channel in &mut channels {
                *channel = channel.iter().copied().cycle().take(whole.len).collect();
            }
            channels
        }
    };
    // What is kept of a loop is its last turn, so that is what counts for its peak.
    let settled = whole.turn.map_or(0, |turn| whole.len - turn);
    let loudest = |channels: &Channels| {
        channels
            .iter()
            .fold(0.0f32, |max, channel| max.max(peak(&channel[settled..])))
    };

    for (i, f) in layer.filters.iter().enumerate() {
        for channel in &mut channels {
            filter(channel, f, stretch, &rng.part(50 + i as u64));
        }
    }
    if whole.turn.is_none() {
        for channel in &mut channels {
            shape(channel, &layer.envelope);
        }
    }
    for (i, motion) in layer.motions.iter().enumerate() {
        for channel in &mut channels {
            sway(channel, motion, stretch, &rng.part(60 + i as u64));
        }
    }
    if let Some(drive) = &layer.drive {
        let loudest = loudest(&channels);
        for channel in &mut channels {
            saturate(channel, drive, loudest);
        }
    }
    if let Some(body) = &layer.body {
        body::ring(&mut channels, body, layer.width, rng);
    }
    for (i, f) in layer.after.iter().enumerate() {
        for channel in &mut channels {
            filter(channel, f, stretch, &rng.part(70 + i as u64));
        }
    }

    let loudest = loudest(&channels);
    if loudest <= 0.0 {
        return;
    }
    let into_space = db_to_gain(layer.send);
    let balance = [1.0 - layer.pan.max(0.0), 1.0 + layer.pan.min(0.0)];
    for side in 0..2 {
        let channel = &channels[side.min(channels.len() - 1)];
        let level = |i: usize| {
            let db = layer.gain.as_ref().map_or(0.0, |g| g.at(stretch.time(i)));
            db_to_gain(db) * balance[side] / loudest
        };
        for (block, chunk) in channel.chunks(BLOCK).enumerate() {
            let first = block * BLOCK;
            let start = level(first);
            // At the end of a turn the curve jumps back to its start, which no slope should bridge.
            let next = first + BLOCK;
            let end = match whole.turn {
                Some(turn) if next % turn == 0 => start,
                _ => level(next),
            };
            for (i, s) in chunk.iter().enumerate() {
                let s = s * (start + (end - start) * i as f32 / BLOCK as f32);
                out[from + first + i][side] += s;
                send[from + first + i][side] += s * into_space;
            }
        }
    }
}

/// How many samples a layer needs until it has died away, at most `room`.
fn life(layer: &Layer, room: usize) -> usize {
    let own = layer.seconds.map(|s| s as f64).or_else(|| {
        let ring = layer
            .body
            .as_ref()
            .map_or(0.0, |body| body.ring as f64 * 1.1);
        let envelope = &layer.envelope;
        let start = (envelope.attack + envelope.hold) as f64;
        if let Some(decay) = envelope.decay {
            return Some(start + decay as f64 * 1.3 + ring);
        }
        match layer.source {
            SourceKind::Blast | SourceKind::Strike => {
                let last = layer.hits.iter().fold(0.0, |max: f32, hit| max.max(hit[0]));
                Some((last + layer.ms.unwrap_or(1.0) * 0.012) as f64 + ring + 0.02)
            }
            _ => None,
        }
    });
    own.map_or(room, |s| {
        ((s * RATE) as usize).clamp(BLOCK, BLOCK.max(room))
    })
    .min(room)
}

fn shape(samples: &mut [f32], envelope: &Envelope) {
    let attack = envelope.attack as f64 * RATE;
    let hold = envelope.hold as f64 * RATE;
    let fall = envelope
        .decay
        .map(|decay| 10f64.powf(-3.0 / (decay.max(1e-4) as f64 * RATE)));
    let release = envelope.release as f64 * RATE;
    let len = samples.len() as f64;
    let mut held = 1.0f64;
    for (i, s) in samples.iter_mut().enumerate() {
        let i = i as f64;
        let mut gain = 1.0;
        if i < attack {
            gain = (i / attack * std::f64::consts::FRAC_PI_2).sin().powi(2);
        } else if i > attack + hold {
            if let Some(fall) = fall {
                held *= fall;
                gain = held;
            }
        }
        if len - i < release {
            gain *= ((len - i) / release * std::f64::consts::FRAC_PI_2)
                .sin()
                .powi(2);
        }
        *s *= gain as f32;
    }
}

fn split(frames: &[[f32; 2]]) -> [Vec<f32>; 2] {
    [0, 1].map(|side| frames.iter().map(|f| f[side]).collect())
}

fn keep_bass_central(sides: &mut [Vec<f32>; 2]) {
    let [left, right] = sides;
    let mut differing: Vec<f32> = left
        .iter()
        .zip(&*right)
        .map(|(l, r)| (l - r) / 2.0)
        .collect();
    if peak(&differing) == 0.0 {
        return;
    }
    filter_fixed(&mut differing, FilterKind::High, MONO_BELOW, 0.707);
    for ((l, r), s) in left.iter_mut().zip(right.iter_mut()).zip(differing) {
        let common = (*l + *r) / 2.0;
        (*l, *r) = (common + s, common - s);
    }
}

/// Starts a sound within a fifth of a millisecond and lets its end die away to nothing.
fn fade_ends(frames: &mut [[f32; 2]]) {
    let len = frames.len();
    let rise = 10.min(len);
    let fall = (len * 3 / 10).min((0.5 * RATE) as usize).max(1);
    for (i, frame) in frames.iter_mut().enumerate() {
        let mut gain = (i as f32 / rise as f32).min(1.0);
        let left = len - 1 - i;
        if left < fall {
            gain *= (left as f32 / fall as f32 * std::f32::consts::FRAC_PI_2)
                .sin()
                .powi(2);
        }
        frame[0] *= gain;
        frame[1] *= gain;
    }
}

/// Brings a sound to `loudness` (LUFS), or as near as its peaks allow when the limiter takes `crush` dB off
/// them, and keeps it a decibel below full scale.
pub fn master(frames: &mut [[f32; 2]], looped: bool, loudness: f32, crush: f32) {
    let highest = frames
        .iter()
        .fold(0.0f32, |max, f| max.max(f[0].abs()).max(f[1].abs()));
    if highest <= 0.0 {
        return;
    }
    let most = db_to_gain(CEILING_DB + crush) / highest;
    let raw = frames.to_vec();
    let mut gain = db_to_gain(loudness - measure::loudness(&raw, looped));
    // The limiter takes some loudness away with the peaks; what is missing is made up for once.
    for round in 0..2 {
        gain = gain.min(most);
        for (frame, raw) in frames.iter_mut().zip(&raw) {
            *frame = raw.map(|s| s * gain);
        }
        limit(frames, looped);
        if round == 0 {
            gain *= db_to_gain(loudness - measure::loudness(frames, looped));
        }
    }
}

/// Turns the sound down around peaks above the ceiling: from 1.5 ms before them, and back up over some 60 ms.
fn limit(frames: &mut [[f32; 2]], looped: bool) {
    const AHEAD: usize = 72;
    let ceiling = db_to_gain(CEILING_DB);
    let peaks = measure::true_peaks(frames, looped);
    if peaks.iter().all(|p| *p <= ceiling) {
        return;
    }
    let len = frames.len();
    let turns = if looped { 2 } else { 1 };
    let needed = |i: usize| (ceiling / peaks[i % len].max(ceiling)).min(1.0);
    let total = len * turns;

    // The least gain within reach of every sample, then a slow way back up from it.
    let mut lowest = Vec::with_capacity(total);
    let mut window: VecDeque<usize> = VecDeque::new();
    let end = |i: usize| {
        if looped {
            i + AHEAD
        } else {
            (i + AHEAD).min(len - 1)
        }
    };
    let mut next = 0;
    let back = 1.0 - (-1.0 / (0.06 * RATE)).exp() as f32;
    let mut gain = 1.0f32;
    for i in 0..total {
        while next <= end(i) {
            while window.back().is_some_and(|w| needed(*w) >= needed(next)) {
                window.pop_back();
            }
            window.push_back(next);
            next += 1;
        }
        while window.front().is_some_and(|w| *w + AHEAD < i) {
            window.pop_front();
        }
        let least = window.front().map_or(1.0, |w| needed(*w));
        gain = (gain + (1.0 - gain) * back).min(least);
        lowest.push(gain);
    }

    // A mean over the reach ahead turns its steps into slopes that are down when the peak comes.
    let mut sum = 0.0f64;
    let mut smooth = vec![1.0f32; total];
    let at = |i: usize| lowest[i.min(total - 1)] as f64;
    for i in 0..AHEAD {
        sum += at(i);
    }
    for (i, smooth) in smooth.iter_mut().enumerate() {
        sum += at(i + AHEAD) - if i > 0 { at(i - 1) } else { 0.0 };
        *smooth = (sum / (AHEAD + 1) as f64) as f32;
    }
    for (i, frame) in frames.iter_mut().enumerate() {
        let gain = smooth[(turns - 1) * len + i].min(needed(i));
        frame[0] *= gain;
        frame[1] *= gain;
    }
}

#[cfg(test)]
mod tests {
    use super::super::measure::{Report, true_peaks};
    use super::super::recipe::{Curve, Filter, Motion, Space, Wave};
    use super::*;

    fn layer(source: SourceKind) -> Layer {
        Layer {
            source,
            gain: None,
            at: 0.0,
            seconds: None,
            colour: Default::default(),
            hz: Some(Curve::Fixed(110.3)),
            wave: Wave::Saw,
            voices: Some(3),
            detune: 20.0,
            fm: None,
            vibrato: None,
            ms: Some(6.0),
            rough: 0.3,
            hits: vec![],
            rate: Some(Curve::Fixed(17.0)),
            jitter: 0.1,
            pattern: vec![1.0, 0.5],
            range: Some([200.0, 900.0]),
            spread: 12.0,
            filters: vec![],
            envelope: Envelope::default(),
            motions: vec![],
            drive: None,
            body: None,
            after: vec![],
            width: 0.5,
            pan: 0.0,
            send: 0.0,
        }
    }

    fn recipe(layers: Vec<Layer>, looped: bool) -> Recipe {
        Recipe {
            seconds: 1.3,
            looped,
            layers,
            space: Some(Space {
                size: 10.0,
                seconds: 1.0,
                dark: 900.0,
                early: -10.0,
                late: -10.0,
            }),
            filters: vec![],
            motions: vec![],
            drive: None,
            wide: false,
            top: 9000.0,
            loudness: -16.0,
            crush: 4.0,
            seed: 3,
            takes: 1,
            level: 0.0,
        }
    }

    const KINDS: [SourceKind; 6] = [
        SourceKind::Noise,
        SourceKind::Tone,
        SourceKind::Blast,
        SourceKind::Strike,
        SourceKind::Pulses,
        SourceKind::Crackle,
    ];

    fn crackle(rate: f32, seconds: f32) -> Vec<f32> {
        let mut layer = layer(SourceKind::Crackle);
        layer.rate = Some(Curve::Fixed(rate));
        layer.spread = 0.0;
        layer.width = 0.0;
        let stretch = Stretch {
            len: (seconds as f64 * RATE) as usize,
            turn: None,
        };
        source::render(&layer, stretch, &Rng::new(5)).remove(0)
    }

    #[test]
    fn a_crackle_has_as_many_grains_as_asked_for() {
        // Grains of random signs add up by their power.
        let power = |rate| crackle(rate, 40.0).iter().map(|s| s * s).sum::<f32>();
        let one = power(100.0) / 100.0;
        for rate in [400.0, 1500.0] {
            let grains = power(rate) / one;
            assert!((grains / rate - 1.0).abs() < 0.12, "{grains} for {rate}");
        }
    }

    #[test]
    fn a_grain_does_not_ring() {
        let mut layer = layer(SourceKind::Crackle);
        layer.rate = Some(Curve::Fixed(2.0));
        layer.range = Some([1000.0, 1000.0]);
        layer.ms = Some(60.0);
        layer.rough = 0.0;
        let stretch = Stretch {
            len: RATE as usize * 4,
            turn: None,
        };
        let grains = source::render(&layer, stretch, &Rng::new(5)).remove(0);
        // A grain is over once a whole wave has stayed 40 dB below the loudest sample.
        let quiet = peak(&grains) * 0.01;
        let (mut longest, mut started, mut last) = (0, None, 0);
        for (at, _) in grains.iter().enumerate().filter(|(_, s)| s.abs() > quiet) {
            if started.is_none() || at - last > 48 {
                started = Some(at);
            }
            last = at;
            longest = longest.max(at + 1 - started.unwrap_or(at));
        }
        // Three waves of 1000 Hz.
        assert!((48..=150).contains(&longest), "{longest} samples");
    }

    #[test]
    fn every_source_makes_a_sound_without_a_fault() {
        for source in KINDS {
            for looped in [false, true] {
                // One blow a turn comes at the seam, and is a step there as it should.
                if looped && matches!(source, SourceKind::Blast | SourceKind::Strike) {
                    continue;
                }
                let mut layer = layer(source);
                layer.motions.push(Motion {
                    rate: Curve::Fixed(4.1),
                    depth: Curve::Fixed(0.5),
                    wave: Wave::Random,
                    phase: 0.0,
                });
                let recipe = recipe(vec![layer], looped);
                let sound = cook(&recipe, 0).expect("a valid recipe");
                let faults = Report::new(&sound).faults(looped);
                assert!(faults.is_empty(), "{source:?}, looped {looped}: {faults:?}");
            }
        }
    }

    #[test]
    fn equal_recipes_make_equal_sounds_and_takes_differ() {
        let recipe = recipe(vec![layer(SourceKind::Noise)], false);
        let first = cook(&recipe, 0).expect("a valid recipe");
        assert_eq!(first, cook(&recipe, 0).expect("a valid recipe"));
        assert_ne!(first, cook(&recipe, 1).expect("a valid recipe"));
    }

    #[test]
    fn a_sound_reaches_its_loudness_and_stays_below_full_scale() {
        let mut recipe = recipe(vec![layer(SourceKind::Tone)], false);
        for loudness in [-30.0, -16.0] {
            recipe.loudness = loudness;
            let sound = cook(&recipe, 0).expect("a valid recipe");
            let own = measure::loudness(&sound.frames, false);
            assert!((own - loudness).abs() < 0.5, "{own}");
        }
        recipe.loudness = 0.0;
        recipe.crush = 12.0;
        let sound = cook(&recipe, 0).expect("a valid recipe");
        let highest = true_peaks(&sound.frames, false)
            .iter()
            .fold(0.0f32, |max, p| max.max(*p));
        assert!(highest < db_to_gain(-0.5), "{highest}");
    }

    #[test]
    fn a_movement_of_the_whole_moves_all_layers_together() {
        let mut recipe = recipe(vec![layer(SourceKind::Tone)], true);
        recipe.space = None;
        recipe.crush = 0.0;
        recipe.motions.push(Motion {
            rate: Curve::Fixed(1.0 / 1.3),
            depth: Curve::Fixed(0.9),
            wave: Wave::Sine,
            phase: 0.0,
        });
        let sound = cook(&recipe, 0).expect("a valid recipe");
        let strength = |part: &[[f32; 2]]| part.iter().map(|f| f[0] * f[0]).sum::<f32>();
        let parts: Vec<f32> = sound
            .frames
            .chunks(sound.frames.len() / 8)
            .map(strength)
            .collect();
        let most = parts.iter().fold(0.0f32, |a, b| a.max(*b));
        let least = parts.iter().fold(f32::MAX, |a, b| a.min(*b));
        assert!(most > 10.0 * least, "{parts:?}");
        assert!(Report::new(&sound).faults(true).is_empty());
    }

    #[test]
    fn only_a_wide_sound_differs_between_the_sides_in_its_bass() {
        let mut rumble = layer(SourceKind::Noise);
        rumble.width = 1.0;
        rumble.filters.push(Filter {
            kind: FilterKind::Low,
            hz: Curve::Fixed(50.0),
            q: 0.707,
            db: 0.0,
            steep: true,
            motion: None,
        });
        let mut recipe = recipe(vec![rumble], true);
        recipe.space = None;
        let mut difference = |wide| {
            recipe.wide = wide;
            let frames = cook(&recipe, 0).expect("a valid recipe").frames;
            let power = |part: &dyn Fn(&[f32; 2]) -> f32| {
                frames.iter().map(|f| part(f).powi(2)).sum::<f32>()
            };
            power(&|f| f[0] - f[1]) / power(&|f| f[0] + f[1])
        };
        let (central, wide) = (difference(false), difference(true));
        assert!(central < 0.1, "{central}");
        assert!(wide > 0.3, "{wide}");
    }

    #[test]
    fn a_recipe_with_a_mistake_is_refused() {
        let mut recipe = recipe(vec![layer(SourceKind::Tone)], false);
        recipe.layers[0].hz = None;
        assert!(cook(&recipe, 0).is_err());
    }
}
