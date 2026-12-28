//! The small parts every sound is built with: random numbers, filters, saturation, movements.

use std::f64::consts::{LN_2, PI};

use super::recipe::{Drive, Filter, FilterKind, Motion, Shape, Wave};

pub const SAMPLE_RATE: u32 = 48_000;
pub(crate) const RATE: f64 = SAMPLE_RATE as f64;

/// Curves and movements are worked out once for this many samples, with a straight line between.
pub(crate) const BLOCK: usize = 32;

/// A splitmix64 generator: equal seeds give equal sounds on every machine.
#[derive(Clone)]
pub(crate) struct Rng(u64);

fn scramble(mut z: u64) -> u64 {
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

impl Rng {
    pub fn new(seed: u64) -> Self {
        Self(scramble(seed.wrapping_add(0x9e37_79b9_7f4a_7c15)))
    }

    /// Another generator, for part `n` of the same thing.
    pub fn part(&self, n: u64) -> Self {
        Self::new(self.0 ^ scramble(n.wrapping_mul(0x9e37_79b9_7f4a_7c15)))
    }

    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        scramble(self.0)
    }

    /// 0 to 1.
    pub fn unit(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }

    /// -1 to 1.
    pub fn signed(&mut self) -> f64 {
        self.unit() * 2.0 - 1.0
    }
}

pub(crate) fn db_to_gain(db: f32) -> f32 {
    10f32.powf(db / 20.0)
}

pub(crate) fn peak(samples: &[f32]) -> f32 {
    samples.iter().fold(0.0, |max, s| max.max(s.abs()))
}

/// Samples of a stretch of time. A looped sound goes round `turn` samples; what stands in a buffer longer
/// than that is the same turn again and again, so that filters, bodies and tails have settled in the last.
#[derive(Clone, Copy)]
pub(crate) struct Stretch {
    pub len: usize,
    pub turn: Option<usize>,
}

impl Stretch {
    /// Seconds into the sound (into its turn) at a sample.
    pub fn time(&self, i: usize) -> f32 {
        let i = self.turn.map_or(i, |turn| i % turn);
        i as f32 / SAMPLE_RATE as f32
    }

    /// Cycles a second near `rate` that fit a whole number of times into a turn.
    pub fn whole(&self, rate: f64) -> f64 {
        match self.turn {
            None => rate,
            Some(turn) => {
                let turns = turn as f64 / RATE;
                (rate * turns).round().max(1.0) / turns
            }
        }
    }
}

/// Coefficients of a state variable filter (after A. Simper, "Solving the continuous SVF equations using
/// trapezoidal integration"), which stays stable while its frequency moves.
#[derive(Clone, Copy)]
pub(crate) struct Coefficients {
    a1: f64,
    a2: f64,
    a3: f64,
    m0: f64,
    m1: f64,
    m2: f64,
}

impl Coefficients {
    pub fn new(kind: FilterKind, hz: f64, q: f64, db: f64) -> Self {
        let warped = (PI * (hz / RATE).clamp(1e-5, 0.49)).tan();
        let a = 10f64.powf(db / 40.0);
        let (g, k, m0, m1, m2) = match kind {
            FilterKind::Low => (warped, 1.0 / q, 0.0, 0.0, 1.0),
            FilterKind::High => (warped, 1.0 / q, 1.0, -1.0 / q, -1.0),
            FilterKind::Band => (warped, 1.0 / q, 0.0, 1.0 / q, 0.0),
            FilterKind::Notch => (warped, 1.0 / q, 1.0, -1.0 / q, 0.0),
            FilterKind::Bell => {
                let k = 1.0 / (q * a);
                (warped, k, 1.0, k * (a * a - 1.0), 0.0)
            }
            FilterKind::LowShelf => {
                let k = 1.0 / q;
                (warped / a.sqrt(), k, 1.0, k * (a - 1.0), a * a - 1.0)
            }
            FilterKind::HighShelf => {
                let k = 1.0 / q;
                (warped * a.sqrt(), k, a * a, k * (1.0 - a) * a, 1.0 - a * a)
            }
        };
        let a1 = 1.0 / (1.0 + g * (g + k));
        let a2 = g * a1;
        Self {
            a1,
            a2,
            a3: g * a2,
            m0,
            m1,
            m2,
        }
    }
}

#[derive(Clone, Copy, Default)]
pub(crate) struct State {
    ic1: f64,
    ic2: f64,
}

impl State {
    #[inline]
    pub fn run(&mut self, c: &Coefficients, v0: f64) -> f64 {
        let v3 = v0 - self.ic2;
        let v1 = c.a1 * self.ic1 + c.a2 * v3;
        let v2 = self.ic2 + c.a2 * self.ic1 + c.a3 * v3;
        self.ic1 = 2.0 * v1 - self.ic1;
        self.ic2 = 2.0 * v2 - self.ic2;
        c.m0 * v0 + c.m1 * v1 + c.m2 * v2
    }
}

/// Runs a filter with fixed settings over `samples`.
pub(crate) fn filter_fixed(samples: &mut [f32], kind: FilterKind, hz: f64, q: f64) {
    let c = Coefficients::new(kind, hz, q, 0.0);
    let mut state = State::default();
    for s in samples {
        *s = state.run(&c, *s as f64) as f32;
    }
}

/// Runs a recipe's filter over `samples`.
pub(crate) fn filter(samples: &mut [f32], filter: &Filter, stretch: Stretch, rng: &Rng) {
    let motion = filter
        .motion
        .as_ref()
        .map(|motion| moves(motion, stretch, rng));
    let mut states = [State::default(); 2];
    let runs = if filter.steep { 2 } else { 1 };
    for (block, chunk) in samples.chunks_mut(BLOCK).enumerate() {
        let i = block * BLOCK;
        let mut hz = filter.hz.ratio_at(stretch.time(i)) as f64;
        if let Some(motion) = &motion {
            hz *= 2f64.powf(motion[block] as f64);
        }
        let c = Coefficients::new(filter.kind, hz, filter.q as f64, filter.db as f64);
        for state in &mut states[..runs] {
            for s in chunk.iter_mut() {
                *s = state.run(&c, *s as f64) as f32;
            }
        }
    }
}

/// A movement's value at the start of every block, plus one at the end: -depth to depth.
pub(crate) fn moves(motion: &Motion, stretch: Stretch, rng: &Rng) -> Vec<f32> {
    let blocks = stretch.len.div_ceil(BLOCK) + 1;
    let mut rng = rng.clone();
    let seed = rng.next();
    // The cycles in one turn of a loop, after which a random walk comes back to where it began.
    let around = stretch.turn.map(|turn| {
        (stretch.whole(motion.rate.at(0.0) as f64) * turn as f64 / RATE).round() as i64
    });
    let lattice = |i: i64| {
        let i = around.map_or(i, |n| i.rem_euclid(n.max(1)));
        Rng::new(seed ^ i as u64).signed()
    };

    let mut phase = motion.phase as f64;
    let step = BLOCK as f64 / RATE;
    (0..blocks)
        .map(|block| {
            let t = stretch.time(block * BLOCK);
            // Rounding would move a jump in the wave from one turn to the next.
            if stretch.turn.is_some_and(|turn| block * BLOCK % turn == 0) {
                phase = motion.phase as f64;
            }
            let turn = phase.rem_euclid(1.0);
            let value = match motion.wave {
                Wave::Sine => (turn * 2.0 * PI).sin(),
                Wave::Triangle => 1.0 - 4.0 * (turn - 0.5).abs(),
                Wave::Saw => 1.0 - 2.0 * turn,
                Wave::Square => ((turn * 2.0 * PI).sin() * 6.0).tanh(),
                Wave::Throb => (0.5 - 0.5 * (turn * 2.0 * PI).cos()).powi(3) * 2.0 - 1.0,
                Wave::Random => {
                    let i = phase.floor() as i64;
                    let x = turn * turn * (3.0 - 2.0 * turn);
                    lattice(i) * (1.0 - x) + lattice(i + 1) * x
                }
            };
            phase += stretch.whole(motion.rate.ratio_at(t) as f64) * step;
            value as f32 * motion.depth.at(t)
        })
        .collect()
}

/// Weakens `samples` by a movement of depth 0 to 1.
pub(crate) fn sway(samples: &mut [f32], motion: &Motion, stretch: Stretch, rng: &Rng) {
    let values = moves(motion, stretch, rng);
    for (block, chunk) in samples.chunks_mut(BLOCK).enumerate() {
        let depth = motion.depth.at(stretch.time(block * BLOCK));
        let gain = |value: f32| 1.0 - (depth - value) * 0.5;
        let (from, to) = (gain(values[block]), gain(values[block + 1]));
        for (i, s) in chunk.iter_mut().enumerate() {
            *s *= from + (to - from) * i as f32 / BLOCK as f32;
        }
    }
}

type Function = fn(f64) -> f64;

/// A shape and its integral: a saturated sample is the shape's mean over the step from the sample before
/// (antiderivative antialiasing), which keeps the harmonics it adds from folding back as hiss.
fn shape_of(shape: Shape) -> (Function, Function) {
    match shape {
        Shape::Tube => (f64::tanh, |x| {
            x.abs() + (-2.0 * x.abs()).exp().ln_1p() - LN_2
        }),
        Shape::Hard => (
            |x| x.clamp(-1.0, 1.0),
            |x| {
                if x.abs() <= 1.0 {
                    0.5 * x * x
                } else {
                    x.abs() - 0.5
                }
            },
        ),
        Shape::Fold => (
            |x| (x * PI / 2.0).sin(),
            |x| -(x * PI / 2.0).cos() * 2.0 / PI,
        ),
    }
}

/// Saturates `samples`, whose loudest is taken to be `peak`, and leaves their peak near 1.
pub(crate) fn saturate(samples: &mut [f32], drive: &Drive, peak: f32) {
    if peak <= 0.0 {
        return;
    }
    let (shape, integral) = shape_of(drive.shape);
    let gain = (db_to_gain(drive.db) / peak) as f64;
    let bias = drive.bias as f64;
    let mut x0 = bias;
    let mut f0 = integral(x0);
    for s in samples.iter_mut() {
        let x1 = *s as f64 * gain + bias;
        let f1 = integral(x1);
        let y = if (x1 - x0).abs() > 1e-4 {
            (f1 - f0) / (x1 - x0)
        } else {
            shape((x0 + x1) * 0.5)
        };
        (x0, f0) = (x1, f1);
        *s = y as f32;
    }
    // An off-centre shape leaves an offset behind.
    if bias != 0.0 {
        filter_fixed(samples, FilterKind::High, 12.0, 0.707);
    }
}

#[cfg(test)]
mod tests {
    use super::super::recipe::Curve;
    use super::*;

    fn sine(hz: f64, len: usize) -> Vec<f32> {
        (0..len)
            .map(|i| (i as f64 * hz / RATE * 2.0 * PI).sin() as f32)
            .collect()
    }

    fn level(samples: &[f32]) -> f32 {
        peak(&samples[samples.len() / 2..])
    }

    #[test]
    fn low_pass_keeps_the_low_and_takes_the_high() {
        let (mut low, mut high) = (sine(100.0, 48_000), sine(8000.0, 48_000));
        filter_fixed(&mut low, FilterKind::Low, 1000.0, 0.707);
        filter_fixed(&mut high, FilterKind::Low, 1000.0, 0.707);
        assert!((level(&low) - 1.0).abs() < 0.02, "{}", level(&low));
        assert!(level(&high) < 0.03, "{}", level(&high));
    }

    #[test]
    fn saturation_stays_within_its_limit_and_adds_no_offset() {
        for shape in [Shape::Tube, Shape::Hard, Shape::Fold] {
            let mut samples = sine(110.0, 48_000);
            let drive = Drive {
                db: 18.0,
                shape,
                bias: 0.3,
            };
            saturate(&mut samples, &drive, 1.0);
            let settled = &samples[24_000..];
            let mean = settled.iter().sum::<f32>() / settled.len() as f32;
            assert!(level(&samples) < 1.8, "{shape:?}");
            assert!(mean.abs() < 0.01, "{shape:?}: {mean}");
        }
    }

    #[test]
    fn a_movement_in_a_loop_ends_where_it_began() {
        let turn = 48_000 / BLOCK * BLOCK;
        let stretch = Stretch {
            len: turn * 2,
            turn: Some(turn),
        };
        for wave in [Wave::Sine, Wave::Random, Wave::Throb, Wave::Saw] {
            let motion = Motion {
                rate: Curve::Fixed(3.3),
                depth: Curve::Fixed(1.0),
                wave,
                phase: 0.0,
            };
            let values = moves(&motion, stretch, &Rng::new(7));
            for i in 0..turn / BLOCK {
                assert!(
                    (values[i] - values[i + turn / BLOCK]).abs() < 1e-3,
                    "{wave:?}"
                );
            }
        }
    }
}
