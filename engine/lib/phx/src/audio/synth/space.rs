//! Where a sound happens: first reflections and a dense tail.
//!
//! The tail is a feedback delay network: eight delays whose lengths share no factor, mixed by a Hadamard
//! matrix, so echoes thicken fast and no pitch stands out.

use super::dsp::{RATE, Rng, db_to_gain};
use super::recipe::Space;

const LINES: usize = 8;
/// Metres a second, in air.
const SOUND_SPEED: f64 = 343.0;
/// The delays' lengths in a space's size, spread so that none is near a simple ratio of another.
const LENGTHS: [f64; LINES] = [1.0, 1.153, 1.327, 1.489, 1.683, 1.871, 2.093, 2.371];

struct Delay {
    samples: Vec<f32>,
    at: usize,
}

impl Delay {
    fn new(len: usize) -> Self {
        Self {
            samples: vec![0.0; len.max(1)],
            at: 0,
        }
    }

    fn read(&self) -> f32 {
        self.samples[self.at]
    }

    fn write(&mut self, value: f32) {
        self.samples[self.at] = value;
        self.at = (self.at + 1) % self.samples.len();
    }
}

/// Smears a click over time without colouring it.
struct Diffuser(Delay);

impl Diffuser {
    fn run(&mut self, x: f32) -> f32 {
        const G: f32 = 0.6;
        let held = self.0.read();
        let y = held - G * x;
        self.0.write(x + G * y);
        y
    }
}

fn next_prime(mut n: usize) -> usize {
    let prime = |n: usize| n > 1 && (2..).take_while(|d| d * d <= n).all(|d| n % d != 0);
    while !prime(n) {
        n += 1;
    }
    n
}

/// Adds the space around `send` to left and right.
pub(crate) fn surround(send: &[[f32; 2]], out: &mut [[f32; 2]], space: &Space, rng: &Rng) {
    let mut dice = rng.part(40);
    let reach = space.size as f64 / SOUND_SPEED * RATE;

    // First reflections: single walls, each duller and weaker than the one before.
    let early = db_to_gain(space.early);
    for n in 0..9 {
        let delay = (reach * (0.32 + 0.31 * n as f64 + dice.unit() * 0.2)) as usize + 1;
        let gain = early * 0.82f32.powi(n);
        let pan = dice.signed() as f32;
        // The wall's treble loss, as a one-pole filter.
        let keep = 0.35 + 0.05 * n as f32;
        let mut held = 0.0;
        for i in delay..out.len() {
            let x = (send[i - delay][0] + send[i - delay][1]) * 0.5;
            held = x * (1.0 - keep) + held * keep;
            out[i][0] += held * gain * (1.0 - pan * 0.6);
            out[i][1] += held * gain * (1.0 + pan * 0.6);
        }
    }

    // The tail. Each line loses per pass what its length is of the time the tail lasts, the treble above
    // `dark` three times as much.
    let base = (reach * 0.55).clamp(300.0, 9000.0);
    let mut lines: Vec<Delay> = LENGTHS
        .iter()
        .map(|length| Delay::new(next_prime((base * length) as usize)))
        .collect();
    let loss = |len: usize, seconds: f64| 10f64.powf(-3.0 * len as f64 / RATE / seconds) as f32;
    let pole = (-2.0 * std::f64::consts::PI * space.dark as f64 / RATE).exp() as f32;
    let gains: Vec<(f32, f32)> = lines
        .iter()
        .map(|line| {
            let len = line.samples.len();
            let seconds = space.seconds as f64;
            (loss(len, seconds), loss(len, seconds / 3.0))
        })
        .collect();
    let mut held = [0.0f32; LINES];
    let mut diffusers: [Vec<Diffuser>; 2] = [
        [142usize, 379, 107, 277]
            .map(|len| Diffuser(Delay::new(len)))
            .into(),
        [149usize, 367, 113, 271]
            .map(|len| Diffuser(Delay::new(len)))
            .into(),
    ];
    let late = db_to_gain(space.late) * 0.5;
    for (send, out) in send.iter().zip(out.iter_mut()) {
        let mut into = [0.0f32; 2];
        for (side, diffusers) in diffusers.iter_mut().enumerate() {
            into[side] = diffusers.iter_mut().fold(send[side], |x, d| d.run(x));
        }
        let mut taps = [0.0f32; LINES];
        for i in 0..LINES {
            let x = lines[i].read();
            // Below `dark` the line's own loss, above it the greater one.
            held[i] = x * (1.0 - pole) + held[i] * pole;
            let (low, high) = gains[i];
            taps[i] = held[i] * low + (x - held[i]) * high;
        }
        out[0] += (taps[0] + taps[2] - taps[4] + taps[6]) * late;
        out[1] += (taps[1] - taps[3] + taps[5] + taps[7]) * late;
        // Hadamard: three rounds of sums and differences.
        let mut width = 1;
        while width < LINES {
            for from in (0..LINES).step_by(width * 2) {
                for i in from..from + width {
                    let (a, b) = (taps[i], taps[i + width]);
                    (taps[i], taps[i + width]) = (a + b, a - b);
                }
            }
            width *= 2;
        }
        for i in 0..LINES {
            // The rounds made it sqrt(8) louder.
            lines[i].write(taps[i] * 0.353_553_4 + into[i % 2]);
        }
    }
}
