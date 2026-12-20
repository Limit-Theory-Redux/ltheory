use std::f32::consts::{FRAC_PI_2, TAU};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

use kira::Frame;
use kira::info::Info;
use kira::sound::{Sound, SoundData};

/// Lock-free parameters shared between Lua/main thread and the Kira audio thread.
pub struct MusicParams {
    volume: AtomicU32,
    intensity: AtomicU32,
    warp: AtomicU32,
    docked: AtomicU32,
    hostility: AtomicU32,
    seed: AtomicU32,
    stopped: AtomicBool,
}

impl MusicParams {
    pub fn new() -> Self {
        Self {
            volume: AtomicU32::new(0.5_f32.to_bits()),
            intensity: AtomicU32::new(0.0_f32.to_bits()),
            warp: AtomicU32::new(0.0_f32.to_bits()),
            docked: AtomicU32::new(0.0_f32.to_bits()),
            hostility: AtomicU32::new(0.0_f32.to_bits()),
            seed: AtomicU32::new(1),
            stopped: AtomicBool::new(false),
        }
    }

    #[inline]
    pub fn set_volume(&self, v: f32) {
        self.volume
            .store(v.clamp(0.0, 1.5).to_bits(), Ordering::Relaxed);
    }

    #[inline]
    pub fn set_state(&self, intensity: f32, warp: f32, docked: f32, hostility: f32, seed: u32) {
        self.intensity
            .store(intensity.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.warp
            .store(warp.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.docked
            .store(docked.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.hostility
            .store(hostility.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.seed.store(seed.max(1), Ordering::Relaxed);
    }

    #[inline]
    pub fn stop(&self) {
        self.stopped.store(true, Ordering::Relaxed);
    }

    #[inline]
    fn get_f32(a: &AtomicU32) -> f32 {
        f32::from_bits(a.load(Ordering::Relaxed))
    }
}

/// Handle returned to `Audio` when procedural music is started.
pub struct ProceduralMusicHandle {
    pub params: Arc<MusicParams>,
}

/// Kira `SoundData` factory for the procedural soundtrack.
pub struct ProceduralMusicData {
    params: Arc<MusicParams>,
}

impl ProceduralMusicData {
    pub fn new() -> (Self, ProceduralMusicHandle) {
        let params = Arc::new(MusicParams::new());
        (
            Self {
                params: Arc::clone(&params),
            },
            ProceduralMusicHandle { params },
        )
    }
}

impl SoundData for ProceduralMusicData {
    type Error = ();
    type Handle = ();

    fn into_sound(self) -> Result<(Box<dyn Sound>, Self::Handle), Self::Error> {
        Ok((Box::new(ProceduralMusicSound::new(self.params)), ()))
    }
}

/// 2-pole Chamberlin State-Variable Filter (low-pass + band-pass outputs).
struct SvFilter {
    low: f32,
    band: f32,
}

impl SvFilter {
    fn new() -> Self {
        Self {
            low: 0.0,
            band: 0.0,
        }
    }

    #[inline]
    fn process_lp_bp(
        &mut self,
        input: f32,
        cutoff_hz: f32,
        q: f32,
        sample_rate: f32,
    ) -> (f32, f32) {
        let f = (2.0 * (std::f32::consts::PI * cutoff_hz / sample_rate).sin()).clamp(0.001, 0.85);
        let damp = (1.0 / q.max(0.5)).clamp(0.15, 2.0);
        self.low += f * self.band;
        let high = input - self.low - damp * self.band;
        self.band += f * high;
        self.low = self.low.clamp(-8.0, 8.0);
        self.band = self.band.clamp(-8.0, 8.0);
        (self.low, self.band)
    }

    #[inline]
    fn lowpass(&mut self, input: f32, cutoff_hz: f32, q: f32, sample_rate: f32) -> f32 {
        self.process_lp_bp(input, cutoff_hz, q, sample_rate).0
    }

    #[inline]
    fn bandpass(&mut self, input: f32, cutoff_hz: f32, q: f32, sample_rate: f32) -> f32 {
        self.process_lp_bp(input, cutoff_hz, q, sample_rate).1
    }
}

/// Paul Kellet 3-pole pink noise approximation for warm space textures.
struct PinkNoise {
    b0: f32,
    b1: f32,
    b2: f32,
}

impl PinkNoise {
    fn new() -> Self {
        Self {
            b0: 0.0,
            b1: 0.0,
            b2: 0.0,
        }
    }

    #[inline]
    fn process(&mut self, white: f32) -> f32 {
        self.b0 = 0.99765 * self.b0 + white * 0.0990460;
        self.b1 = 0.96300 * self.b1 + white * 0.2965164;
        self.b2 = 0.57000 * self.b2 + white * 1.0526913;
        (self.b0 + self.b1 + self.b2 + white * 0.1848) * 0.12
    }
}

/// Fixed-size comb filter for lush space reverb.
struct CombFilter {
    buf: Vec<f32>,
    idx: usize,
    damp_state: f32,
}

impl CombFilter {
    fn new(len: usize) -> Self {
        Self {
            buf: vec![0.0; len.max(1)],
            idx: 0,
            damp_state: 0.0,
        }
    }

    #[inline]
    fn process(&mut self, input: f32, feedback: f32, damp: f32) -> f32 {
        let out = self.buf[self.idx];
        self.damp_state = out * (1.0 - damp) + self.damp_state * damp;
        self.buf[self.idx] = input + self.damp_state * feedback;
        self.idx += 1;
        if self.idx >= self.buf.len() {
            self.idx = 0;
        }
        out
    }
}

/// Fixed-size allpass diffuser for reverb tail smoothness.
struct AllpassFilter {
    buf: Vec<f32>,
    idx: usize,
}

impl AllpassFilter {
    fn new(len: usize) -> Self {
        Self {
            buf: vec![0.0; len.max(1)],
            idx: 0,
        }
    }

    #[inline]
    fn process(&mut self, input: f32) -> f32 {
        let delayed = self.buf[self.idx];
        let out = -input + delayed;
        self.buf[self.idx] = input + delayed * 0.5;
        self.idx += 1;
        if self.idx >= self.buf.len() {
            self.idx = 0;
        }
        out
    }
}

/// Lightweight stereo Schroeder reverb tuned for wide ambient space tails.
struct SpaceReverb {
    combs_l: [CombFilter; 4],
    combs_r: [CombFilter; 4],
    allpass_l: [AllpassFilter; 2],
    allpass_r: [AllpassFilter; 2],
}

impl SpaceReverb {
    fn new() -> Self {
        Self {
            combs_l: [
                CombFilter::new(2111),
                CombFilter::new(2543),
                CombFilter::new(2971),
                CombFilter::new(3407),
            ],
            combs_r: [
                CombFilter::new(2161),
                CombFilter::new(2609),
                CombFilter::new(3037),
                CombFilter::new(3469),
            ],
            allpass_l: [AllpassFilter::new(347), AllpassFilter::new(761)],
            allpass_r: [AllpassFilter::new(379), AllpassFilter::new(811)],
        }
    }

    #[inline]
    fn process(&mut self, in_l: f32, in_r: f32) -> (f32, f32) {
        let mono = (in_l + in_r) * 0.5;
        let fb = 0.89;
        let damp = 0.28;
        let mut l = 0.0;
        let mut r = 0.0;
        for c in &mut self.combs_l {
            l += c.process(mono, fb, damp);
        }
        for c in &mut self.combs_r {
            r += c.process(mono, fb, damp);
        }
        l *= 0.25;
        r *= 0.25;
        for a in &mut self.allpass_l {
            l = a.process(l);
        }
        for a in &mut self.allpass_r {
            r = a.process(r);
        }
        (l, r)
    }
}

/// Filtered stereo ping-pong tape delay for ambient arpeggios, plucks, and textures.
struct PingPongDelay {
    buf_l: Vec<f32>,
    buf_r: Vec<f32>,
    idx_l: usize,
    idx_r: usize,
    lp_l: f32,
    lp_r: f32,
}

impl PingPongDelay {
    fn new() -> Self {
        Self {
            buf_l: vec![0.0; 27121], // ~615 ms @ 44.1 kHz
            buf_r: vec![0.0; 39028], // ~885 ms @ 44.1 kHz
            idx_l: 0,
            idx_r: 0,
            lp_l: 0.0,
            lp_r: 0.0,
        }
    }

    #[inline]
    fn process(&mut self, in_l: f32, in_r: f32, feedback: f32, damp: f32) -> (f32, f32) {
        let raw_l = self.buf_l[self.idx_l];
        let raw_r = self.buf_r[self.idx_r];
        // One-pole low-pass inside feedback loop so echoes darken and melt into space
        let alpha = (1.0 - damp).clamp(0.08, 0.95);
        self.lp_l += (raw_l - self.lp_l) * alpha;
        self.lp_r += (raw_r - self.lp_r) * alpha;
        self.buf_l[self.idx_l] = (in_l + self.lp_r * feedback).clamp(-4.0, 4.0);
        self.buf_r[self.idx_r] = (in_r + self.lp_l * feedback).clamp(-4.0, 4.0);
        self.idx_l += 1;
        if self.idx_l >= self.buf_l.len() {
            self.idx_l = 0;
        }
        self.idx_r += 1;
        if self.idx_r >= self.buf_r.len() {
            self.idx_r = 0;
        }
        (self.lp_l, self.lp_r)
    }
}

#[derive(Clone, Copy)]
struct Grain {
    active: bool,
    read_pos: f32,
    rate: f32,
    phase: f32,
    inv_dur: f32,
    pan_l: f32,
    pan_r: f32,
    gain: f32,
}

impl Grain {
    fn inactive() -> Self {
        Self {
            active: false,
            read_pos: 0.0,
            rate: 1.0,
            phase: 0.0,
            inv_dur: 1.0,
            pan_l: 0.5,
            pan_r: 0.5,
            gain: 0.0,
        }
    }
}

/// Real-time stereo granular cloud: records ambient synth/arp/texture audio into a
/// ring buffer and plays back overlapping Hann-windowed, pitch-shifted micro-grains
/// (0.5x deep wash, 1x cloud, 1.5x fifth shimmer, 2x crystalline octave sparkle).
struct GranularCloud {
    buf_l: Vec<f32>,
    buf_r: Vec<f32>,
    write_idx: usize,
    grains: [Grain; 6],
    spawn_timer: f32,
    next_slot: usize,
}

impl GranularCloud {
    const BUF_LEN: usize = 110_250; // ~2.5 s @ 44.1 kHz

    fn new() -> Self {
        Self {
            buf_l: vec![0.0; Self::BUF_LEN],
            buf_r: vec![0.0; Self::BUF_LEN],
            write_idx: 0,
            grains: [Grain::inactive(); 6],
            spawn_timer: 0.35,
            next_slot: 0,
        }
    }

    #[inline]
    fn read_interp(buf: &[f32], pos: f32) -> f32 {
        let len = buf.len();
        let len_f = len as f32;
        let wrapped = pos.rem_euclid(len_f);
        let i0 = (wrapped as usize) % len;
        let i1 = (i0 + 1) % len;
        let frac = wrapped - wrapped.floor();
        buf[i0] * (1.0 - frac) + buf[i1] * frac
    }

    #[inline]
    fn process(
        &mut self,
        in_l: f32,
        in_r: f32,
        dt: f32,
        sr: f32,
        r1: f32,
        r2: f32,
        r3: f32,
        r4: f32,
    ) -> (f32, f32) {
        self.buf_l[self.write_idx] = in_l;
        self.buf_r[self.write_idx] = in_r;

        self.spawn_timer -= dt;
        if self.spawn_timer <= 0.0 {
            self.spawn_timer = 0.22 + r1 * 0.34;
            let slot = self.next_slot % self.grains.len();
            self.next_slot = (self.next_slot + 1) % self.grains.len();

            // Pitch rates: deep half-speed wash, unison haze, fifth & octave shimmer
            const RATES: [f32; 5] = [0.5, 1.0, 1.0, 1.5, 2.0];
            let rate = RATES[((r2 * RATES.len() as f32) as usize).min(RATES.len() - 1)];
            let dur = 0.85 + r3 * 1.45;
            // Read 0.20s..2.15s behind write head so forward-pitched grains stay in valid audio
            let delay_samples = (0.20 + r4 * 1.95) * sr;
            let len_f = Self::BUF_LEN as f32;
            let read_pos = (self.write_idx as f32 - delay_samples).rem_euclid(len_f);

            let pan = (r1 * 1.5 - 0.75).clamp(-0.85, 0.85);
            let pan_r = 0.5 * (1.0 + pan);
            let gain = if rate > 1.2 { 0.30 } else { 0.42 };

            self.grains[slot] = Grain {
                active: true,
                read_pos,
                rate,
                phase: 0.0,
                inv_dur: 1.0 / dur,
                pan_l: 1.0 - pan_r,
                pan_r,
                gain,
            };
        }

        let mut out_l = 0.0_f32;
        let mut out_r = 0.0_f32;
        let len_f = Self::BUF_LEN as f32;

        for g in &mut self.grains {
            if !g.active {
                continue;
            }
            let win = 0.5 * (1.0 - (g.phase * TAU).cos()); // smooth Hann window
            let sl = Self::read_interp(&self.buf_l, g.read_pos);
            let sr_s = Self::read_interp(&self.buf_r, g.read_pos);
            let mono = (sl + sr_s) * 0.5 * win * g.gain;
            out_l += mono * g.pan_l;
            out_r += mono * g.pan_r;

            g.read_pos += g.rate;
            if g.read_pos >= len_f {
                g.read_pos -= len_f;
            }
            g.phase += dt * g.inv_dur;
            if g.phase >= 1.0 {
                g.active = false;
            }
        }

        self.write_idx += 1;
        if self.write_idx >= Self::BUF_LEN {
            self.write_idx = 0;
        }
        (out_l, out_r)
    }
}

#[inline]
fn midi_to_hz(midi: f32) -> f32 {
    440.0 * 2.0_f32.powf((midi - 69.0) / 12.0)
}

#[inline]
fn soft_saw(phase: f32) -> f32 {
    let p = phase * TAU;
    (p.sin() + 0.45 * (2.0 * p).sin() + 0.20 * (3.0 * p).sin()) * 0.65
}

#[inline]
fn triangle(phase: f32) -> f32 {
    let x = phase - phase.floor();
    if x < 0.5 {
        4.0 * x - 1.0
    } else {
        3.0 - 4.0 * x
    }
}

/// Arp and motif step that stays silent.
const REST: f32 = -1.0;

// Wide, open-interval harmonic dyads (semitones above bass root) — spaced high and
// sparse so they read as an airy deep-space haze rather than sustained organ triads.
const HAZE_SECURE: [[f32; 2]; 6] = [
    [19.0, 26.0], // open fifth + 9th (+1 oct)
    [14.0, 24.0], // sus2 + double octave
    [17.0, 26.0], // open 4th + 9th
    [19.0, 28.0], // 5th + major 10th shimmer
    [21.0, 26.0], // 6th + 9th, pastoral
    [16.0, 23.0], // major 10th + maj7 glow
];

const HAZE_FRONTIER: [[f32; 2]; 6] = [
    [19.0, 27.0], // 5th + minor 10th
    [14.0, 22.0], // 9th + b7
    [17.0, 24.0], // sus4 + octave
    [19.0, 26.0], // open 5th + 9th
    [21.0, 27.0], // Dorian 6th + minor 10th
    [15.0, 22.0], // minor 3rd + b7
];

const HAZE_LAWLESS: [[f32; 2]; 6] = [
    [19.0, 27.0], // minor shadow
    [20.0, 27.0], // b6 + minor 10th
    [14.0, 22.0], // hollow sus2 / b7
    [19.0, 25.0], // dark 5th + b9
    [15.0, 20.0], // minor 3rd + b6
    [17.0, 22.0], // 4th + b7, hollow quartal
];

const HAZE_OMINOUS: [[f32; 2]; 6] = [
    [18.0, 27.0], // tritone shadow + minor 10th
    [13.0, 25.0], // Phrygian b9 octave
    [20.0, 26.0], // b6 + 9th tension
    [18.0, 24.0], // diminished 5th + octave
    [13.0, 18.0], // b9 + tritone
    [15.0, 21.0], // diminished stack
];

// High-register modal arpeggio patterns (semitones above bass root) for EVE-like
// hypnotic background synth sequences during exploration. REST leaves a gap.
const AMBIENT_ARP_SECURE: [[f32; 8]; 6] = [
    [24.0, 26.0, 31.0, 28.0, 24.0, 31.0, 33.0, 26.0], // open Lydian/add9 drift
    [19.0, 24.0, 28.0, 31.0, 26.0, 31.0, 28.0, 24.0], // shimmering fifths
    [24.0, REST, 31.0, 26.0, REST, 28.0, 31.0, REST], // sparse call
    [31.0, 28.0, 26.0, 24.0, 26.0, 28.0, 31.0, 33.0], // rocking fall and rise
    [24.0, 31.0, 36.0, 31.0, 26.0, 31.0, 38.0, 31.0], // fifth pedal
    [28.0, REST, 26.0, 24.0, REST, 19.0, 24.0, 26.0], // settling answer
];
const AMBIENT_ARP_DARK: [[f32; 8]; 6] = [
    [24.0, 27.0, 31.0, 26.0, 24.0, 31.0, 34.0, 27.0], // Aeolian/Dorian space drift
    [19.0, 24.0, 27.0, 31.0, 29.0, 27.0, 26.0, 24.0], // melancholic descent
    [24.0, REST, 27.0, 31.0, REST, 26.0, 24.0, REST], // sparse call
    [31.0, 27.0, 26.0, 24.0, 22.0, 24.0, 26.0, 27.0], // rocking minor
    [24.0, 31.0, 34.0, 31.0, 27.0, 31.0, 36.0, 31.0], // fifth pedal
    [19.0, REST, 22.0, 24.0, REST, 27.0, 26.0, 22.0], // low question
];
const AMBIENT_ARP_OMINOUS: [[f32; 8]; 6] = [
    [24.0, 25.0, 31.0, 27.0, 24.0, 30.0, 25.0, 31.0], // Phrygian/tritone tension
    [19.0, 25.0, 27.0, 31.0, 25.0, 24.0, 30.0, 27.0], // deep-space void arp
    [24.0, REST, 25.0, REST, 30.0, REST, 25.0, 24.0], // halting semitones
    [31.0, 30.0, 27.0, 25.0, 24.0, 25.0, 27.0, 30.0], // chromatic sink
    [24.0, 30.0, 36.0, 30.0, 25.0, 30.0, 37.0, 30.0], // tritone pedal
    [18.0, REST, 24.0, 25.0, REST, 30.0, 24.0, REST], // void echo
];

// Pure pentatonic/diatonic intervals for occasional distant starlight bells
const PLUCK_SCALE_SECURE: [f32; 6] = [24.0, 26.0, 28.0, 31.0, 33.0, 36.0];
const PLUCK_SCALE_DARK: [f32; 6] = [24.0, 26.0, 27.0, 31.0, 34.0, 36.0];
const PLUCK_SCALE_OMINOUS: [f32; 6] = [24.0, 25.0, 27.0, 30.0, 31.0, 34.0];

/// One mood of free flight. The arp, haze and bells stay the same instruments;
/// a movement changes how they are played. Movements rotate every phrase or two.
#[derive(Clone, Copy)]
struct ExploreMovement {
    /// Arp steps per beat: 2 eighths, 1 quarters, 3 triplets, 4/3 dotted eighths.
    steps_per_beat: f32,
    /// Arp register shift in semitones.
    octave: f32,
    /// Scales the chance of each arp step sounding.
    density: f32,
    /// Arp note decay rate (higher = shorter notes).
    decay: f32,
    /// Mean seconds between starlight bells.
    pluck_period: f32,
    /// Bells play short three-note motifs instead of single notes.
    motifs: bool,
}

const EXPLORE_MOVEMENTS: [ExploreMovement; 8] = [
    // Drift: hypnotic steady eighths
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 0.0,
        density: 1.0,
        decay: 2.6,
        pluck_period: 8.75,
        motifs: false,
    },
    // Slow bloom: sparse sustained notes with long tails, melodic bells
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 0.0,
        density: 0.52,
        decay: 1.35,
        pluck_period: 6.5,
        motifs: true,
    },
    // Shimmer: lighter, brighter, crisp decay
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 0.0,
        density: 0.76,
        decay: 3.6,
        pluck_period: 10.0,
        motifs: false,
    },
    // Low murmur: an octave down, warm and close
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: -12.0,
        density: 0.82,
        decay: 2.0,
        pluck_period: 8.5,
        motifs: true,
    },
    // High glints: an octave up and sparse
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 12.0,
        density: 0.50,
        decay: 3.8,
        pluck_period: 11.5,
        motifs: false,
    },
    // Echoing pulse: buoyant steady eighths with motif bells
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 0.0,
        density: 0.88,
        decay: 2.1,
        pluck_period: 7.5,
        motifs: true,
    },
    // Deep resonance: low octave pedal with lingering bell motifs
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: -12.0,
        density: 0.58,
        decay: 1.5,
        pluck_period: 6.0,
        motifs: true,
    },
    // Celestial chimes: airy high octave with delicate melodic motifs
    ExploreMovement {
        steps_per_beat: 2.0,
        octave: 12.0,
        density: 0.64,
        decay: 2.4,
        pluck_period: 7.0,
        motifs: true,
    },
];

// Warp styles, one picked each time the drive engages. All keep the octave +
// fifth shimmer as the shared theme and add their own voice on top.
const WARP_SHIMMER: usize = 0;
const WARP_ASCENT: usize = 1;
const WARP_CHOIR: usize = 2;
const WARP_PULSE: usize = 3;
const WARP_STYLES: usize = 4;

// Rising 16th-note figures for the ascent style (semitones above the root)
const WARP_ARP_BRIGHT: [f32; 8] = [24.0, 28.0, 31.0, 36.0, 38.0, 43.0, 36.0, 31.0];
const WARP_ARP_DARK: [f32; 8] = [24.0, 27.0, 31.0, 36.0, 39.0, 43.0, 36.0, 31.0];

// Multi-bar dark cinematic chord progressions (root offsets in semitones) so
// combat evolves across 4-bar phrases instead of repeating on one root note.
const COMBAT_PROGRESSIONS: [[f32; 4]; 8] = [
    [0.0, 8.0, 10.0, 5.0], // Cyberpunk Dorian/Aeolian: i -> bVI -> bVII -> iv
    [0.0, 1.0, 10.0, 7.0], // Dark Phrygian tension:    i -> bII -> bVII -> v
    [0.0, 3.0, 8.0, 7.0],  // Vangelis noir drama:      i -> bIII -> bVI -> V
    [0.0, 8.0, 5.0, 1.0],  // Industrial descent:       i -> bVI -> iv -> bII
    [0.0, 10.0, 8.0, 7.0], // Aeolian fall:             i -> bVII -> bVI -> V
    [0.0, 5.0, 3.0, 10.0], // Heroic minor:             i -> iv -> bIII -> bVII
    [0.0, 3.0, 10.0, 8.0], // Open minor loop:          i -> bIII -> bVII -> bVI
    [0.0, 1.0, 0.0, 10.0], // Phrygian pendulum:        i -> bII -> i -> bVII
];

// Six 16-step bass groove patterns (accents 0..1; 0 = rest for breathing room)
const COMBAT_BASS_ACCENTS: [[f32; 16]; 6] = [
    // 0: Driving syncopated cyberpunk 16ths
    [
        1.0, 0.0, 0.55, 0.85, 0.0, 0.45, 0.80, 0.35, 0.95, 0.0, 0.60, 0.85, 0.40, 0.0, 0.90, 0.50,
    ],
    // 1: Heavy cyber-gallop (Blade Runner 2049 / Cyberpunk 2077 mid-bass)
    [
        1.0, 0.40, 0.75, 0.0, 0.90, 0.0, 0.65, 0.45, 1.0, 0.35, 0.80, 0.0, 0.85, 0.55, 0.70, 0.0,
    ],
    // 2: Half-time brooding tension (leaves space for Vangelis CS-80 brass swells)
    [
        1.0, 0.0, 0.0, 0.65, 0.0, 0.0, 0.80, 0.0, 0.90, 0.0, 0.0, 0.55, 0.0, 0.60, 0.0, 0.45,
    ],
    // 3: Relentless climax octave-drive
    [
        1.0, 0.50, 0.80, 0.55, 0.90, 0.45, 0.85, 0.50, 1.0, 0.50, 0.80, 0.60, 0.95, 0.55, 0.90,
        0.70,
    ],
    // 4: Broken beat: off-grid stabs that lean on the kick
    [
        1.0, 0.0, 0.0, 0.75, 0.0, 0.0, 0.85, 0.0, 0.0, 0.65, 0.0, 0.80, 0.0, 0.50, 0.0, 0.0,
    ],
    // 5: Straight eighth pulse under a four-on-the-floor kick
    [
        1.0, 0.0, 0.70, 0.0, 0.90, 0.0, 0.70, 0.0, 1.0, 0.0, 0.70, 0.0, 0.90, 0.0, 0.75, 0.45,
    ],
];

// Bass interval shapes (semitones above current chord root), one per accent pattern
const COMBAT_BASS_INTERVALS: [[f32; 16]; 6] = [
    [
        0.0, 0.0, 0.0, 12.0, 0.0, 0.0, 7.0, 0.0, 0.0, 0.0, 12.0, 7.0, 0.0, 0.0, 10.0, 7.0,
    ],
    [
        0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 3.0, 0.0, 0.0, 0.0, 12.0, 0.0, 7.0, 0.0, 10.0, 0.0,
    ],
    [
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 0.0, 0.0, 0.0, 0.0, 12.0, 0.0, 7.0, 0.0, 3.0,
    ],
    [
        0.0, 12.0, 0.0, 7.0, 0.0, 12.0, 10.0, 7.0, 0.0, 12.0, 0.0, 15.0, 12.0, 10.0, 7.0, 12.0,
    ],
    [
        0.0, 0.0, 0.0, 12.0, 0.0, 0.0, 7.0, 0.0, 0.0, 10.0, 0.0, 12.0, 0.0, 7.0, 0.0, 0.0,
    ],
    [
        0.0, 0.0, 0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 0.0, 12.0, 0.0, 10.0, 12.0,
    ],
];

/// Drum and bass style for one 4-bar combat section. Masks hold one bit per 16th step.
#[derive(Clone, Copy)]
struct CombatGroove {
    /// Index into the bass accent and interval tables.
    bass: usize,
    kick: u16,
    /// Extra kicks once the fight heats up.
    kick_hot: u16,
    snare: u16,
    /// Half-time feel: a single fill snare on bar 4, no kick fill.
    half_time: bool,
    hats: bool,
    /// Rotating tension arpeggio on top.
    arp: bool,
}

const fn steps(list: &[usize]) -> u16 {
    let mut mask = 0u16;
    let mut i = 0;
    while i < list.len() {
        mask |= 1 << list[i];
        i += 1;
    }
    mask
}

const COMBAT_GROOVES: [CombatGroove; 6] = [
    // 0 Build: syncopated bass + light kick
    CombatGroove {
        bass: 0,
        kick: steps(&[0, 8]),
        kick_hot: steps(&[14]),
        snare: steps(&[4, 12]),
        half_time: false,
        hats: true,
        arp: false,
    },
    // 1 Drive: cyber-gallop + industrial snare + sparse arp
    CombatGroove {
        bass: 1,
        kick: steps(&[0, 8]),
        kick_hot: steps(&[6, 10]),
        snare: steps(&[4, 12]),
        half_time: false,
        hats: true,
        arp: true,
    },
    // 2 Half-time: brooding bass, room for the brass
    CombatGroove {
        bass: 2,
        kick: steps(&[0, 10]),
        kick_hot: 0,
        snare: steps(&[8]),
        half_time: true,
        hats: false,
        arp: false,
    },
    // 3 Climax: full octave drive
    CombatGroove {
        bass: 3,
        kick: steps(&[0, 8]),
        kick_hot: steps(&[6, 10]),
        snare: steps(&[4, 12]),
        half_time: false,
        hats: true,
        arp: true,
    },
    // 4 Broken beat: off-grid kicks and stabs
    CombatGroove {
        bass: 4,
        kick: steps(&[0, 7, 10]),
        kick_hot: steps(&[13]),
        snare: steps(&[4, 12]),
        half_time: false,
        hats: true,
        arp: true,
    },
    // 5 Pulse: four-on-the-floor march
    CombatGroove {
        bass: 5,
        kick: steps(&[0, 4, 8, 12]),
        kick_hot: steps(&[14]),
        snare: steps(&[4, 12]),
        half_time: false,
        hats: true,
        arp: false,
    },
];

// Section orders for a 16-bar combat cycle (indexes into COMBAT_GROOVES). Each
// fight picks one, and a long fight moves to another every cycle.
const COMBAT_ARRANGEMENTS: [[usize; 4]; 6] = [
    [0, 1, 2, 3], // build, drive, half-time, climax
    [0, 4, 2, 3], // build, broken beat, half-time, climax
    [5, 1, 2, 4], // march, drive, half-time, broken beat
    [2, 0, 1, 3], // tense half-time opening
    [0, 2, 1, 5], // build, half-time, drive, march
    [4, 1, 2, 3], // broken-beat opening
];

// CS-80 brass melody pools (above system root): heroic, lament, Phrygian menace
const BRASS_MELODY_POOLS: [[f32; 8]; 3] = [
    [12.0, 14.0, 15.0, 19.0, 20.0, 22.0, 24.0, 26.0],
    [12.0, 15.0, 17.0, 19.0, 20.0, 22.0, 24.0, 27.0],
    [12.0, 13.0, 15.0, 19.0, 20.0, 24.0, 25.0, 27.0],
];

// Rotating high-register combat arpeggio figures (used sparingly in Drive/Climax)
const COMBAT_ARP_PATTERNS: [[f32; 8]; 8] = [
    [12.0, 15.0, 19.0, 24.0, 22.0, 19.0, 15.0, 14.0],
    [19.0, 24.0, 22.0, 19.0, 15.0, 19.0, 20.0, 19.0],
    [12.0, 19.0, 24.0, 26.0, 24.0, 19.0, 15.0, 19.0],
    [15.0, 19.0, 22.0, 24.0, 19.0, 20.0, 19.0, 14.0],
    [24.0, 22.0, 19.0, 15.0, 12.0, 15.0, 19.0, 22.0],
    [12.0, 24.0, 12.0, 22.0, 12.0, 19.0, 12.0, 15.0],
    [19.0, 15.0, 12.0, 15.0, 19.0, 22.0, 24.0, 27.0],
    [12.0, 14.0, 15.0, 19.0, 15.0, 14.0, 12.0, 10.0],
];

// Low, brooding 8-step station ostinatos (semitones above the root)
const DOCK_BASS_NOTES: [[f32; 8]; 6] = [
    [0.0, 0.0, 1.0, 0.0, 7.0, 0.0, 3.0, 1.0], // Phrygian industrial grind
    [0.0, 0.0, 7.0, 0.0, 8.0, 7.0, 0.0, 10.0], // Heavy steel bulkhead groove
    [0.0, 0.0, 3.0, 0.0, 5.0, 0.0, 3.0, 7.0], // Lounge minor walk
    [0.0, 12.0, 0.0, 10.0, 0.0, 7.0, 0.0, 5.0], // Maintenance octave bounce
    [0.0, 0.0, 0.0, 0.0, 7.0, 0.0, 5.0, 0.0], // Night-cycle pedal
    [0.0, 0.0, 3.0, 0.0, 0.0, 7.0, 0.0, 10.0], // Freight tresillo
];

// Soft electric-piano chords for the quieter station grooves (semitones above root + 12)
const DOCK_KEYS_CHORDS: [[f32; 3]; 4] = [
    [15.0, 19.0, 22.0], // i m7 colour
    [12.0, 15.0, 19.0], // i
    [10.0, 14.0, 17.0], // bVII
    [8.0, 12.0, 15.0],  // bVI
];

/// One station groove. Masks hold one bit per 8th step. Grooves rotate every 8 bars.
#[derive(Clone, Copy)]
struct DockGroove {
    bpm_offset: f32,
    thud: u8,
    /// Softer thuds that sound about two times in three.
    ghost: u8,
    clank: u8,
    clank_prob: f32,
    /// Index into DOCK_BASS_NOTES.
    bass: usize,
    /// Chance of a bass note on an odd step (even steps always sound).
    bass_density: f32,
    keys: u8,
}

const DOCK_GROOVES: [DockGroove; 6] = [
    // Grind: the original hangar groove
    DockGroove {
        bpm_offset: 0.0,
        thud: 0b0000_0001,
        ghost: 0b0010_0000,
        clank: 0b0100_1000,
        clank_prob: 0.55,
        bass: 0,
        bass_density: 0.45,
        keys: 0,
    },
    // Bulkhead: heavier offbeat thuds
    DockGroove {
        bpm_offset: 2.0,
        thud: 0b0000_0001,
        ghost: 0b1010_0000,
        clank: 0b0100_1000,
        clank_prob: 0.45,
        bass: 1,
        bass_density: 0.45,
        keys: 0,
    },
    // Lounge: slower, keys over a walking bass, few clanks
    DockGroove {
        bpm_offset: -6.0,
        thud: 0b0000_0001,
        ghost: 0,
        clank: 0b0100_0000,
        clank_prob: 0.15,
        bass: 2,
        bass_density: 0.25,
        keys: 0b0000_1001,
    },
    // Maintenance shift: busy machinery
    DockGroove {
        bpm_offset: -2.0,
        thud: 0b0001_0001,
        ghost: 0b0100_0000,
        clank: 0b1100_1100,
        clank_prob: 0.7,
        bass: 3,
        bass_density: 0.3,
        keys: 0,
    },
    // Night cycle: sparse pedal and a single chord per bar
    DockGroove {
        bpm_offset: -10.0,
        thud: 0b0000_0001,
        ghost: 0,
        clank: 0b0001_0000,
        clank_prob: 0.3,
        bass: 4,
        bass_density: 0.0,
        keys: 0b0000_0001,
    },
    // Freight: tresillo thuds and a pushier bass
    DockGroove {
        bpm_offset: 4.0,
        thud: 0b0100_1001,
        ghost: 0,
        clank: 0b1000_0100,
        clank_prob: 0.45,
        bass: 5,
        bass_density: 0.55,
        keys: 0,
    },
];

/// Real-time procedural space soundtrack synthesizer.
struct ProceduralMusicSound {
    params: Arc<MusicParams>,

    // Smoothed control parameters
    cur_vol: f32,
    cur_intensity: f32,
    cur_warp: f32,
    cur_docked: f32,
    cur_hostility: f32,
    active_seed: u32,
    rng_state: u32,

    // Deep breathing bass drone (primary foundation)
    root_hz: f32,
    root_phase_a: f32,
    root_phase_b: f32,
    sub_phase: f32,
    fifth_drone_phase: f32,
    drone_filter_l: SvFilter,
    drone_filter_r: SvFilter,

    // Occasional ominous mood drift (weaves dark passages into ambient exploration)
    ominous_chords_left: u8,
    ominous_blend: f32,

    // Sparse, wide-spaced 2-voice atmospheric haze (replaces organ triads)
    chord_timer: f32,
    chord_step: usize,
    chord_xfade: f32, // 0 = bank A, 1 = bank B
    using_bank_b: bool,
    bank_a_hz: [f32; 2],
    bank_b_hz: [f32; 2],
    bank_a_phase_l: [f32; 2],
    bank_a_phase_r: [f32; 2],
    bank_b_phase_l: [f32; 2],
    bank_b_phase_r: [f32; 2],
    lfo_phase: f32,
    evolve_phase_a: f32,
    evolve_phase_b: f32,

    // Atmospheric space noise & resonant cosmic dust textures
    pink: PinkNoise,
    tex_lfo: f32,
    tex_lfo_b: f32,
    tex_rumble_filter: SvFilter,
    tex_dust_filter_l: SvFilter,
    tex_dust_filter_r: SvFilter,

    // Background ambient high-synth arpeggiator (EVE Online style)
    amb_arp_timer: f32,
    amb_arp_step: usize,
    amb_arp_phrase_lfo: f32,
    amb_arp_env: f32,
    amb_arp_attack: f32,
    amb_arp_hz: f32,
    amb_arp_phase: f32,
    amb_arp_mod_phase: f32,
    amb_arp_pan: f32,
    amb_arp_vel: f32,
    amb_arp_filter: SvFilter,
    explore_movement: usize,

    // Sparse distant starlight bell plucks
    pluck_timer: f32,
    pluck_env: f32,
    pluck_attack: f32,
    pluck_hz: f32,
    pluck_phase: f32,
    pluck_mod_phase: f32,
    pluck_pan: f32,
    pluck_idx: usize,
    pluck_motif_left: u8,
    pluck_motif_up: bool,

    // Evolving Cyberpunk / Vangelis Combat Sequencer (multi-bar structure)
    step_timer: f32,
    step_index: usize,
    combat_bar: usize,
    combat_prog_idx: usize,
    combat_filter_lfo: f32,
    combat_engaged: bool,
    combat_arrangement: usize,
    brass_pool: usize,
    pulse_env: f32,
    pulse_hz: f32,
    pulse_phase_a: f32,
    pulse_phase_b: f32,
    pulse_sub_phase: f32,
    kick_env: f32,
    kick_phase: f32,
    snare_env: f32,
    snare_phase: f32,
    snare_filter: SvFilter,
    hat_env: f32,
    hat_filter: SvFilter,
    arp_env: f32,
    arp_hz: f32,
    arp_phase: f32,
    arp_pan: f32,

    // Vangelis / Blade Runner CS-80 Brass Lead Swells
    brass_timer: f32,
    brass_env: f32,
    brass_attack: f32,
    brass_hz: f32,
    brass_target_hz: f32,
    brass_phase_a: f32,
    brass_phase_b: f32,
    brass_phase_c: f32,
    brass_vib_phase: f32,
    brass_filter_l: SvFilter,
    brass_filter_r: SvFilter,

    // Industrial & Gritty Docked Station Music
    dock_step_timer: f32,
    dock_step: usize,
    dock_bar: usize,
    dock_thud_env: f32,
    dock_thud_phase: f32,
    dock_clank_env: f32,
    dock_clank_phase_a: f32,
    dock_clank_phase_b: f32,
    dock_clank_pan: f32,
    dock_bass_env: f32,
    dock_bass_hz: f32,
    dock_bass_phase_a: f32,
    dock_bass_phase_b: f32,
    dock_drone_phase: f32,
    dock_lfo: f32,
    dock_bass_filter: SvFilter,
    dock_clank_filter: SvFilter,
    dock_grit_filter: SvFilter,
    dock_engaged: bool,
    dock_groove: usize,
    dock_keys_env: f32,
    dock_keys_hz: [f32; 3],
    dock_keys_phase: [f32; 3],
    dock_keys_mod_phase: [f32; 3],

    // Warp: shared shimmer plus one style voice per engage
    warp_phase_a: f32,
    warp_phase_b: f32,
    warp_engaged: bool,
    warp_style: usize,
    warp_step_timer: f32,
    warp_step: usize,
    warp_arp_env: f32,
    warp_arp_hz: f32,
    warp_arp_phase: f32,
    warp_arp_pan: f32,
    warp_voice_phase: [f32; 6],
    warp_lfo: f32,
    warp_gate_phase: f32,
    warp_filter_l: SvFilter,
    warp_filter_r: SvFilter,

    // Filters & spatial FX (granular cloud + filtered ping-pong delay + space reverb)
    pad_filter_l: SvFilter,
    pad_filter_r: SvFilter,
    pulse_filter: SvFilter,
    granular: GranularCloud,
    delay: PingPongDelay,
    reverb: SpaceReverb,
}

impl ProceduralMusicSound {
    fn new(params: Arc<MusicParams>) -> Self {
        let mut s = Self {
            params,
            cur_vol: 0.0,
            cur_intensity: 0.0,
            cur_warp: 0.0,
            cur_docked: 0.0,
            cur_hostility: 0.0,
            active_seed: 1,
            rng_state: 0x9E37_79B9,
            root_hz: midi_to_hz(36.0),
            root_phase_a: 0.0,
            root_phase_b: 0.25,
            sub_phase: 0.0,
            fifth_drone_phase: 0.13,
            drone_filter_l: SvFilter::new(),
            drone_filter_r: SvFilter::new(),
            ominous_chords_left: 0,
            ominous_blend: 0.0,
            chord_timer: 0.0,
            chord_step: 0,
            chord_xfade: 0.0,
            using_bank_b: false,
            bank_a_hz: [220.0, 329.63],
            bank_b_hz: [220.0, 329.63],
            bank_a_phase_l: [0.0, 0.41],
            bank_a_phase_r: [0.17, 0.79],
            bank_b_phase_l: [0.05, 0.63],
            bank_b_phase_r: [0.29, 0.89],
            lfo_phase: 0.0,
            evolve_phase_a: 0.15,
            evolve_phase_b: 0.42,
            pink: PinkNoise::new(),
            tex_lfo: 0.0,
            tex_lfo_b: 0.37,
            tex_rumble_filter: SvFilter::new(),
            tex_dust_filter_l: SvFilter::new(),
            tex_dust_filter_r: SvFilter::new(),
            amb_arp_timer: 0.6,
            amb_arp_step: 0,
            amb_arp_phrase_lfo: 0.18, // start partway into first gentle swell
            amb_arp_env: 0.0,
            amb_arp_attack: 0.0,
            amb_arp_hz: 523.25,
            amb_arp_phase: 0.0,
            amb_arp_mod_phase: 0.0,
            amb_arp_pan: 0.0,
            amb_arp_vel: 0.7,
            amb_arp_filter: SvFilter::new(),
            explore_movement: 0,
            pluck_timer: 4.5,
            pluck_env: 0.0,
            pluck_attack: 0.0,
            pluck_hz: 440.0,
            pluck_phase: 0.0,
            pluck_mod_phase: 0.0,
            pluck_pan: 0.0,
            pluck_idx: 0,
            pluck_motif_left: 0,
            pluck_motif_up: true,
            step_timer: 0.0,
            step_index: 0,
            combat_bar: 0,
            combat_prog_idx: 0,
            combat_filter_lfo: 0.0,
            combat_engaged: false,
            combat_arrangement: 0,
            brass_pool: 0,
            pulse_env: 0.0,
            pulse_hz: 65.41,
            pulse_phase_a: 0.0,
            pulse_phase_b: 0.0,
            pulse_sub_phase: 0.0,
            kick_env: 0.0,
            kick_phase: 0.0,
            snare_env: 0.0,
            snare_phase: 0.0,
            snare_filter: SvFilter::new(),
            hat_env: 0.0,
            hat_filter: SvFilter::new(),
            arp_env: 0.0,
            arp_hz: 293.66,
            arp_phase: 0.0,
            arp_pan: 0.0,
            brass_timer: 1.5,
            brass_env: 0.0,
            brass_attack: 0.0,
            brass_hz: 220.0,
            brass_target_hz: 220.0,
            brass_phase_a: 0.0,
            brass_phase_b: 0.31,
            brass_phase_c: 0.67,
            brass_vib_phase: 0.0,
            brass_filter_l: SvFilter::new(),
            brass_filter_r: SvFilter::new(),
            dock_step_timer: 0.0,
            dock_step: 0,
            dock_bar: 0,
            dock_thud_env: 0.0,
            dock_thud_phase: 0.0,
            dock_clank_env: 0.0,
            dock_clank_phase_a: 0.0,
            dock_clank_phase_b: 0.0,
            dock_clank_pan: 0.0,
            dock_bass_env: 0.0,
            dock_bass_hz: 55.0,
            dock_bass_phase_a: 0.0,
            dock_bass_phase_b: 0.21,
            dock_drone_phase: 0.0,
            dock_lfo: 0.0,
            dock_bass_filter: SvFilter::new(),
            dock_clank_filter: SvFilter::new(),
            dock_grit_filter: SvFilter::new(),
            dock_engaged: false,
            dock_groove: 0,
            dock_keys_env: 0.0,
            dock_keys_hz: [220.0; 3],
            dock_keys_phase: [0.0, 0.33, 0.67],
            dock_keys_mod_phase: [0.0; 3],
            warp_phase_a: 0.0,
            warp_phase_b: 0.0,
            warp_engaged: false,
            warp_style: WARP_SHIMMER,
            warp_step_timer: 0.0,
            warp_step: 0,
            warp_arp_env: 0.0,
            warp_arp_hz: 440.0,
            warp_arp_phase: 0.0,
            warp_arp_pan: 0.0,
            warp_voice_phase: [0.0, 0.17, 0.33, 0.5, 0.67, 0.83],
            warp_lfo: 0.0,
            warp_gate_phase: 0.0,
            warp_filter_l: SvFilter::new(),
            warp_filter_r: SvFilter::new(),
            pad_filter_l: SvFilter::new(),
            pad_filter_r: SvFilter::new(),
            pulse_filter: SvFilter::new(),
            granular: GranularCloud::new(),
            delay: PingPongDelay::new(),
            reverb: SpaceReverb::new(),
        };
        s.set_system_key(1);
        s
    }

    #[inline]
    fn next_rand(&mut self) -> f32 {
        let mut x = self.rng_state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng_state = if x == 0 { 1 } else { x };
        (self.rng_state as f32) / (u32::MAX as f32)
    }

    #[inline]
    fn next_white(&mut self) -> f32 {
        self.next_rand() * 2.0 - 1.0
    }

    /// A random index in `0..count` other than `current`, so a new variation
    /// never repeats the one just heard.
    fn pick_other(&mut self, count: usize, current: usize) -> usize {
        if count < 2 {
            return 0;
        }
        let offset = 1 + (self.next_rand() * (count - 1) as f32) as usize % (count - 1);
        (current + offset) % count
    }

    #[inline]
    fn root_midi(&self) -> f32 {
        // Deep, resonant space roots: A1 (33), C2 (36), D2 (38), E2 (40), F2 (41)
        const ROOTS: [f32; 5] = [33.0, 36.0, 38.0, 40.0, 41.0];
        ROOTS[(self.active_seed as usize) % ROOTS.len()]
    }

    fn haze_frequencies(&self, step: usize) -> [f32; 2] {
        let root = self.root_midi();
        let bank = if self.ominous_chords_left > 0 {
            &HAZE_OMINOUS
        } else if self.cur_hostility < 0.35 {
            &HAZE_SECURE
        } else if self.cur_hostility < 0.65 {
            &HAZE_FRONTIER
        } else {
            &HAZE_LAWLESS
        };
        let dyad = bank[step % bank.len()];
        [midi_to_hz(root + dyad[0]), midi_to_hz(root + dyad[1])]
    }

    fn set_system_key(&mut self, seed: u32) {
        self.active_seed = seed;
        self.rng_state = seed.wrapping_mul(1664525).wrapping_add(1013904223).max(1);
        self.root_hz = midi_to_hz(self.root_midi());
        self.ominous_chords_left = 0;
        let freqs = self.haze_frequencies(0);
        self.bank_a_hz = freqs;
        self.bank_b_hz = freqs;
        self.chord_step = 0;
        self.chord_timer = 0.0;
        self.amb_arp_step = 0;
        self.explore_movement = (seed as usize / 7) % EXPLORE_MOVEMENTS.len();
    }

    fn trigger_next_chord(&mut self) {
        // Usually the next harmony, now and then one further on, so the
        // haze does not always cycle in the same order.
        let stride = if self.next_rand() < 0.3 { 2 } else { 1 };
        self.chord_step = (self.chord_step + stride) % 12;
        if self.ominous_chords_left > 0 {
            self.ominous_chords_left -= 1;
        } else {
            // Periodically drift into an ominous deep-space passage even in secure space
            let chance = 0.25 + 0.28 * self.cur_hostility;
            if self.next_rand() < chance {
                self.ominous_chords_left = if self.next_rand() < 0.5 { 2 } else { 3 };
            }
        }
        let next = self.haze_frequencies(self.chord_step);
        self.using_bank_b = !self.using_bank_b;
        if self.using_bank_b {
            self.bank_b_hz = next;
        } else {
            self.bank_a_hz = next;
        }
    }

    fn process_sample(&mut self, dt: f64) -> Frame {
        let dt_f = (dt as f32).clamp(1.0 / 192_000.0, 0.05);
        let sr = 1.0 / dt_f;

        let target_vol = if self.params.stopped.load(Ordering::Relaxed) {
            0.0
        } else {
            MusicParams::get_f32(&self.params.volume)
        };
        let target_intensity = MusicParams::get_f32(&self.params.intensity);
        let target_warp = MusicParams::get_f32(&self.params.warp);
        let target_docked = MusicParams::get_f32(&self.params.docked);
        let target_hostility = MusicParams::get_f32(&self.params.hostility);
        let seed = self.params.seed.load(Ordering::Relaxed);

        if seed != self.active_seed {
            self.set_system_key(seed);
        }

        let k_fast = (dt_f * 4.0).min(1.0);
        let k_med = (dt_f * 1.2).min(1.0);
        let k_slow = (dt_f * 0.45).min(1.0);
        self.cur_vol += (target_vol - self.cur_vol) * k_fast;
        self.cur_intensity += (target_intensity - self.cur_intensity) * k_med;
        self.cur_warp += (target_warp - self.cur_warp) * k_med;
        self.cur_docked += (target_docked - self.cur_docked) * k_med;
        self.cur_hostility += (target_hostility - self.cur_hostility) * k_slow;

        if self.cur_vol < 1e-4 && target_vol < 1e-4 {
            return Frame::ZERO;
        }

        // 1. Slow harmonic drift (28s per shift in exploration, 12s in combat)
        let chord_period = 28.0 - 16.0 * self.cur_intensity;
        self.chord_timer += dt_f;
        if self.chord_timer >= chord_period {
            self.chord_timer -= chord_period;
            self.trigger_next_chord();
        }

        // Long 7s equal-power crossfade so harmonic shifts dissolve seamlessly
        let xfade_target = if self.using_bank_b { 1.0 } else { 0.0 };
        let xfade_step = dt_f / 7.0;
        if self.chord_xfade < xfade_target {
            self.chord_xfade = (self.chord_xfade + xfade_step).min(1.0);
        } else if self.chord_xfade > xfade_target {
            self.chord_xfade = (self.chord_xfade - xfade_step).max(0.0);
        }
        let gain_a = (self.chord_xfade * FRAC_PI_2).cos();
        let gain_b = (self.chord_xfade * FRAC_PI_2).sin();

        // 2. Deep Breathing Bass Drone (harmonic foundation) + Sparse Ghostly Haze
        self.lfo_phase = (self.lfo_phase + dt_f * (0.028 + 0.045 * self.cur_intensity)) % 1.0;
        self.evolve_phase_a = (self.evolve_phase_a + dt_f * 0.0085) % 1.0; // ~118s slow arc
        self.evolve_phase_b = (self.evolve_phase_b + dt_f * 0.0135) % 1.0; // ~74s counter-arc
        let lfo = 0.5 + 0.5 * (self.lfo_phase * TAU).sin();
        let evolve_a = 0.5 + 0.5 * (self.evolve_phase_a * TAU).sin();
        let evolve_b = 0.5 + 0.5 * (self.evolve_phase_b * TAU).sin();

        self.root_phase_a = (self.root_phase_a + self.root_hz * 0.9992 * dt_f) % 1.0;
        self.root_phase_b = (self.root_phase_b + self.root_hz * 1.0008 * dt_f) % 1.0;
        self.sub_phase = (self.sub_phase + (self.root_hz * 0.5) * dt_f) % 1.0;
        self.fifth_drone_phase = (self.fifth_drone_phase + (self.root_hz * 1.4983) * dt_f) % 1.0;
        let om_target = if self.ominous_chords_left > 0 {
            1.0
        } else {
            0.0
        };
        self.ominous_blend += (om_target - self.ominous_blend) * k_slow;

        // Solid, warm sub + detuned bass fundamental + gentle breathing overtone
        let sub_drone = (self.sub_phase * TAU).sin()
            * (0.24 + 0.12 * evolve_a + 0.10 * self.ominous_blend + 0.18 * self.cur_warp);
        let fifth_under = (self.fifth_drone_phase * TAU).sin() * (0.055 * evolve_b);
        let raw_drone_l = (self.root_phase_a * TAU).sin() * 0.30
            + soft_saw(self.root_phase_a) * (0.14 + 0.10 * lfo)
            + fifth_under
            + sub_drone;
        let raw_drone_r = (self.root_phase_b * TAU).sin() * 0.30
            + soft_saw(self.root_phase_b) * (0.14 + 0.10 * lfo)
            + fifth_under
            + sub_drone;
        let drone_cut = (95.0
            + 110.0 * lfo
            + 65.0 * evolve_a
            + 120.0 * self.cur_warp
            + 90.0 * self.cur_intensity)
            * (1.0 - 0.35 * self.cur_docked);
        let drone_l = self
            .drone_filter_l
            .lowpass(raw_drone_l, drone_cut, 1.15, sr);
        let drone_r = self
            .drone_filter_r
            .lowpass(raw_drone_r, drone_cut * 1.04, 1.15, sr);

        // Ghostly, wide-interval 2-voice atmospheric haze (no sustained mid organ triads!)
        let mut haze_l = 0.0_f32;
        let mut haze_r = 0.0_f32;
        let voice_gains = [
            0.085_f32 * (0.35 + 0.65 * evolve_a),
            0.065_f32 * (0.25 + 0.75 * evolve_b),
        ];
        let detunes = [0.0014_f32, 0.0019];

        for i in 0..2 {
            let fa = self.bank_a_hz[i];
            let fb = self.bank_b_hz[i];
            self.bank_a_phase_l[i] =
                (self.bank_a_phase_l[i] + fa * (1.0 - detunes[i]) * dt_f) % 1.0;
            self.bank_a_phase_r[i] =
                (self.bank_a_phase_r[i] + fa * (1.0 + detunes[i]) * dt_f) % 1.0;
            self.bank_b_phase_l[i] =
                (self.bank_b_phase_l[i] + fb * (1.0 - detunes[i]) * dt_f) % 1.0;
            self.bank_b_phase_r[i] =
                (self.bank_b_phase_r[i] + fb * (1.0 + detunes[i]) * dt_f) % 1.0;

            let al = (self.bank_a_phase_l[i] * TAU).sin() * 0.75
                + triangle(self.bank_a_phase_l[i]) * 0.25;
            let ar = (self.bank_a_phase_r[i] * TAU).sin() * 0.75
                + triangle(self.bank_a_phase_r[i]) * 0.25;
            let bl = (self.bank_b_phase_l[i] * TAU).sin() * 0.75
                + triangle(self.bank_b_phase_l[i]) * 0.25;
            let br = (self.bank_b_phase_r[i] * TAU).sin() * 0.75
                + triangle(self.bank_b_phase_r[i]) * 0.25;

            haze_l += (al * gain_a + bl * gain_b) * voice_gains[i];
            haze_r += (ar * gain_a + br * gain_b) * voice_gains[i];
        }

        let haze_cutoff = (260.0
            + 320.0 * lfo
            + 200.0 * evolve_b
            + 360.0 * self.cur_warp
            + 260.0 * self.cur_intensity)
            * (1.0 - 0.25 * self.ominous_blend)
            * (1.0 - 0.50 * self.cur_docked);
        haze_l = self.pad_filter_l.lowpass(haze_l, haze_cutoff, 0.75, sr);
        haze_r = self
            .pad_filter_r
            .lowpass(haze_r, haze_cutoff * 1.05, 0.75, sr);

        // 3. Atmospheric Space Noise & Resonant Cosmic Dust Textures
        let white = self.next_white();
        let pink = self.pink.process(white);
        self.tex_lfo = (self.tex_lfo + dt_f * 0.023) % 1.0;
        self.tex_lfo_b = (self.tex_lfo_b + dt_f * 0.037) % 1.0;
        let tex_sweep_a = 0.5 + 0.5 * (self.tex_lfo * TAU).sin();
        let tex_sweep_b = 0.5 + 0.5 * (self.tex_lfo_b * TAU).sin();

        let rumble_cut = 62.0 + 44.0 * tex_sweep_a + 60.0 * self.cur_warp;
        let rumble_gain = 0.22 + 0.42 * self.cur_warp + 0.10 * self.ominous_blend;
        let rumble = self.tex_rumble_filter.lowpass(pink, rumble_cut, 0.9, sr) * rumble_gain;

        // Swept stereo band-pass cosmic dust/air whispers (feeds granulator & reverb)
        let dust_cut_l = 280.0 + 780.0 * tex_sweep_a + 240.0 * self.cur_warp;
        let dust_cut_r = 340.0 + 820.0 * tex_sweep_b + 240.0 * self.cur_warp;
        let dust_gain = (0.055 + 0.055 * self.cur_warp) * (1.0 - 0.45 * self.cur_docked);
        let dust_l = self.tex_dust_filter_l.bandpass(pink, dust_cut_l, 2.4, sr) * dust_gain;
        let dust_r = self.tex_dust_filter_r.bandpass(pink, dust_cut_r, 2.4, sr) * dust_gain;
        let tex_l = rumble * (1.0 - 0.35 * self.cur_docked) + dust_l;
        let tex_r = rumble * (1.0 - 0.35 * self.cur_docked) + dust_r;

        // 4a. Background Ambient High-Synth Arpeggiator (EVE Online exploration texture)
        let phrase_next = self.amb_arp_phrase_lfo + dt_f * 0.0225; // ~44s breathing cycle
        if phrase_next >= 1.0 && self.next_rand() < 0.55 {
            // A new movement about every one or two phrases
            self.explore_movement = self.pick_other(EXPLORE_MOVEMENTS.len(), self.explore_movement);
        }
        self.amb_arp_phrase_lfo = phrase_next % 1.0;
        let movement = EXPLORE_MOVEMENTS[self.explore_movement];
        let phrase_raw = 0.5 + 0.5 * (self.amb_arp_phrase_lfo * TAU).sin();
        // Smooth swell that recedes gently for ~15s and blooms for ~29s
        let phrase_swell = ((phrase_raw - 0.18) / 0.82).clamp(0.0, 1.0);
        let phrase_level = phrase_swell * phrase_swell * (1.0 - 0.70 * self.cur_intensity);

        let amb_bpm = 74.0 + ((self.active_seed % 5) as f32) * 3.0;
        let amb_step_dur = 60.0 / (amb_bpm * movement.steps_per_beat);
        self.amb_arp_timer -= dt_f;
        if self.amb_arp_timer <= 0.0 {
            self.amb_arp_timer += amb_step_dur;
            let step = self.amb_arp_step;
            self.amb_arp_step = (self.amb_arp_step + 1) % 8;

            // Subtle probabilistic rests on offbeats keep the arp organic & non-mechanical
            let play_prob = if step.is_multiple_of(2) { 0.88 } else { 0.68 } * movement.density;
            if phrase_level > 0.02 && self.cur_docked < 0.85 && self.next_rand() < play_prob {
                let patterns = if self.ominous_chords_left > 0 {
                    &AMBIENT_ARP_OMINOUS
                } else if self.cur_hostility < 0.40 {
                    &AMBIENT_ARP_SECURE
                } else {
                    &AMBIENT_ARP_DARK
                };
                let pat = &patterns[((self.active_seed as usize)
                    + self.chord_step
                    + self.explore_movement)
                    % patterns.len()];
                let semi = pat[step];
                if semi >= 0.0 {
                    self.amb_arp_hz = midi_to_hz(self.root_midi() + semi + movement.octave);
                    self.amb_arp_env = 1.0;
                    self.amb_arp_attack = 0.0;
                    self.amb_arp_vel = 0.55 + 0.45 * self.next_rand();
                    // Gentle stereo drift across the background
                    let base_pan = if step.is_multiple_of(2) { -0.45 } else { 0.45 };
                    self.amb_arp_pan =
                        (base_pan + (self.next_rand() - 0.5) * 0.45).clamp(-0.85, 0.85);
                }
            }
        }

        let mut amb_arp_l = 0.0_f32;
        let mut amb_arp_r = 0.0_f32;
        if self.amb_arp_env > 1e-4 {
            self.amb_arp_attack = (self.amb_arp_attack + dt_f * 26.0).min(1.0); // soft 38ms pluck attack
            self.amb_arp_phase = (self.amb_arp_phase + self.amb_arp_hz * dt_f) % 1.0;
            self.amb_arp_mod_phase = (self.amb_arp_mod_phase + self.amb_arp_hz * 2.0 * dt_f) % 1.0;
            // Glassy FM + triangle tone, muted through a decaying low-pass filter
            let fm = (self.amb_arp_mod_phase * TAU).sin() * (0.28 * self.amb_arp_env);
            let raw_arp = ((self.amb_arp_phase * TAU) + fm).sin() * 0.65
                + triangle(self.amb_arp_phase) * 0.35;
            let arp_cut = (680.0 + 1650.0 * self.amb_arp_env * self.amb_arp_env)
                * (1.0 - 0.45 * self.cur_docked);
            let filt_arp = self.amb_arp_filter.lowpass(raw_arp, arp_cut, 1.05, sr);
            let sig = filt_arp
                * self.amb_arp_env
                * self.amb_arp_attack
                * self.amb_arp_vel
                * phrase_level
                * 0.135;
            let pan_r = 0.5 * (1.0 + self.amb_arp_pan);
            amb_arp_l = sig * (1.0 - pan_r);
            amb_arp_r = sig * pan_r;
            self.amb_arp_env *= (-dt_f * movement.decay).exp();
        }

        // 4b. Sparse Distant Starlight Bell Plucks
        self.pluck_timer -= dt_f;
        if self.pluck_timer <= 0.0 {
            let continuing = self.pluck_motif_left > 0;
            self.pluck_timer = if continuing {
                0.55 + self.next_rand() * 0.2
            } else {
                movement.pluck_period * (0.63 + self.next_rand() * 0.74)
            };
            if self.cur_intensity < 0.45 && self.cur_docked < 0.7 {
                let scale = if self.ominous_chords_left > 0 {
                    &PLUCK_SCALE_OMINOUS
                } else if self.cur_hostility < 0.45 {
                    &PLUCK_SCALE_SECURE
                } else {
                    &PLUCK_SCALE_DARK
                };
                let last = scale.len() - 1;
                if continuing {
                    // Step along the scale, turning back at either end
                    self.pluck_motif_left -= 1;
                    if self.pluck_motif_up && self.pluck_idx == last
                        || !self.pluck_motif_up && self.pluck_idx == 0
                    {
                        self.pluck_motif_up = !self.pluck_motif_up;
                    }
                    self.pluck_idx = if self.pluck_motif_up {
                        self.pluck_idx + 1
                    } else {
                        self.pluck_idx - 1
                    };
                } else {
                    self.pluck_idx = (self.next_rand() * scale.len() as f32) as usize % scale.len();
                    if movement.motifs && self.next_rand() < 0.6 {
                        self.pluck_motif_left = 2;
                        self.pluck_motif_up = self.next_rand() < 0.5;
                        self.pluck_timer = 0.55 + self.next_rand() * 0.2;
                    }
                }
                self.pluck_hz = midi_to_hz(self.root_midi() + scale[self.pluck_idx]);
                self.pluck_env = 1.0;
                self.pluck_attack = 0.0;
                self.pluck_pan = self.next_rand() * 1.4 - 0.7;
            } else {
                self.pluck_motif_left = 0;
            }
        }

        let mut pluck_l = 0.0_f32;
        let mut pluck_r = 0.0_f32;
        if self.pluck_env > 1e-4 {
            self.pluck_attack = (self.pluck_attack + dt_f * 7.0).min(1.0); // soft ambient swell
            self.pluck_phase = (self.pluck_phase + self.pluck_hz * dt_f) % 1.0;
            self.pluck_mod_phase = (self.pluck_mod_phase + self.pluck_hz * 3.0 * dt_f) % 1.0;
            let fm = (self.pluck_mod_phase * TAU).sin() * 0.18 * self.pluck_env;
            let sig = ((self.pluck_phase * TAU) + fm).sin()
                * self.pluck_env
                * self.pluck_attack
                * 0.10
                * (1.0 - self.cur_intensity * 0.7);
            let pan_r = 0.5 * (1.0 + self.pluck_pan);
            pluck_l = sig * (1.0 - pan_r);
            pluck_r = sig * pan_r;
            self.pluck_env *= (-dt_f * 0.55).exp(); // long dreamy decay
        }

        // 5. Evolving Vangelis / Blade Runner + Cyberpunk Combat Score
        //    16-bar macro structure (4 sections x 4 bars):
        //      Section 0 (Build):     syncopated bass + light kick + distant brass
        //      Section 1 (Drive):     cyber-gallop + industrial snare + sparse arp
        //      Section 2 (Half-time): brooding half-time bass + soaring CS-80 brass swell
        //      Section 3 (Climax):    full octave drive + heavy drums + bar-4 fills
        let mut combat_l = 0.0_f32;
        let mut combat_r = 0.0_f32;
        let mut arp_send_l = 0.0_f32;
        let mut arp_send_r = 0.0_f32;
        let mut brass_l = 0.0_f32;
        let mut brass_r = 0.0_f32;
        let mut snare_rev = 0.0_f32;

        let combat_active = self.cur_intensity * (1.0 - self.cur_docked);
        if combat_active > 0.01 && !self.combat_engaged {
            // A new fight: pick its arrangement and brass mood, start from bar 1
            self.combat_engaged = true;
            self.combat_arrangement =
                self.pick_other(COMBAT_ARRANGEMENTS.len(), self.combat_arrangement);
            self.brass_pool = self.pick_other(BRASS_MELODY_POOLS.len(), self.brass_pool);
            self.combat_bar = usize::MAX; // the first step wraps it to bar 0
            self.step_index = 0;
            self.step_timer = 0.0;
        } else if combat_active < 0.005 {
            self.combat_engaged = false;
        }
        if combat_active > 0.01 {
            // Steady cyberpunk groove tempo (intensity drives layers/filters, not BPM drift)
            let bpm = 112.0_f32;
            let step_dur = 60.0 / (bpm * 4.0);
            self.combat_filter_lfo = (self.combat_filter_lfo + dt_f * 0.095) % 1.0;
            let filter_sweep = 0.5 + 0.5 * (self.combat_filter_lfo * TAU).sin();

            self.step_timer += dt_f;
            if self.step_timer >= step_dur {
                self.step_timer -= step_dur;
                let step = self.step_index % 16;
                self.step_index = (self.step_index + 1) % 16;
                if step == 0 {
                    self.combat_bar = self.combat_bar.wrapping_add(1);
                    // Rotate chord progression every 8 bars so long fights keep evolving
                    if self.combat_bar.is_multiple_of(8) {
                        self.combat_prog_idx =
                            (self.combat_prog_idx + 1 + ((self.next_rand() * 3.0) as usize))
                                % COMBAT_PROGRESSIONS.len();
                    }
                    // A long fight moves to another arrangement every 16 bars
                    if self.combat_bar > 0 && self.combat_bar.is_multiple_of(16) {
                        self.combat_arrangement =
                            self.pick_other(COMBAT_ARRANGEMENTS.len(), self.combat_arrangement);
                        if self.next_rand() < 0.5 {
                            self.brass_pool =
                                self.pick_other(BRASS_MELODY_POOLS.len(), self.brass_pool);
                        }
                    }
                }

                let bar_in_phrase = self.combat_bar % 4;
                let section = (self.combat_bar / 4) % 4;
                let groove = COMBAT_GROOVES[COMBAT_ARRANGEMENTS[self.combat_arrangement][section]];
                let is_fill_bar = bar_in_phrase == 3;
                let prog = COMBAT_PROGRESSIONS[(self.combat_prog_idx
                    + (self.active_seed as usize))
                    % COMBAT_PROGRESSIONS.len()];
                let chord_offset = prog[bar_in_phrase];
                let bass_root = self.root_midi() + chord_offset;

                let accent = COMBAT_BASS_ACCENTS[groove.bass][step];
                if accent > 0.01 {
                    let interval = COMBAT_BASS_INTERVALS[groove.bass][step];
                    self.pulse_hz = midi_to_hz(bass_root + interval);
                    self.pulse_env = accent * (0.85 + 0.15 * self.next_rand());
                }

                // Section kick pattern, extra kicks when the fight heats up, bar-4 fill
                let hit = |mask: u16| mask & (1 << step) != 0;
                let trigger_kick = hit(groove.kick)
                    || (combat_active > 0.5 && hit(groove.kick_hot))
                    || (is_fill_bar && !groove.half_time && step == 14);
                if trigger_kick {
                    self.kick_env = if step == 0 { 1.0 } else { 0.85 };
                    self.kick_phase = 0.0;
                }

                // Industrial gated-reverb snare on the section's backbeat + bar-4 fills
                let trigger_snare = hit(groove.snare)
                    || if groove.half_time {
                        is_fill_bar && step == 14
                    } else {
                        is_fill_bar && (step == 14 || step == 15) && self.next_rand() < 0.7
                    };
                if trigger_snare && combat_active > 0.28 {
                    self.snare_env = if hit(groove.snare) { 1.0 } else { 0.65 };
                    self.snare_phase = 0.0;
                }

                // Syncopated hi-hat / industrial shaker
                if groove.hats && step % 2 == 1 && self.next_rand() < 0.82 {
                    self.hat_env = if step % 4 == 3 { 0.72 } else { 0.36 };
                }

                // Sparse rotating tension arpeggio (only in Drive & Climax, with rests)
                if groove.arp
                    && combat_active > 0.40
                    && step.is_multiple_of(2)
                    && self.next_rand() < 0.72
                {
                    let arp_pat = COMBAT_ARP_PATTERNS[(self.combat_bar
                        + (self.active_seed as usize))
                        % COMBAT_ARP_PATTERNS.len()];
                    let note = arp_pat[(step / 2) % arp_pat.len()];
                    self.arp_hz = midi_to_hz(bass_root + note);
                    self.arp_env = 0.85 + 0.15 * self.next_rand();
                    self.arp_pan = ((step as f32 * 0.37).sin() * 0.65).clamp(-0.75, 0.75);
                }
            }

            // Gritty Cyberpunk Reese / Mid-Bass (detuned saw stack + sub + asymmetric drive)
            self.pulse_phase_a = (self.pulse_phase_a + self.pulse_hz * 0.997 * dt_f) % 1.0;
            self.pulse_phase_b = (self.pulse_phase_b + self.pulse_hz * 1.003 * dt_f) % 1.0;
            self.pulse_sub_phase = (self.pulse_sub_phase + (self.pulse_hz * 0.5) * dt_f) % 1.0;
            let raw_pulse = (soft_saw(self.pulse_phase_a) + soft_saw(self.pulse_phase_b)) * 0.55
                + (self.pulse_sub_phase * TAU).sin() * 0.50;
            let gritty_pulse = (raw_pulse * (1.35 + 0.95 * combat_active)).tanh();
            let pulse_cut = 130.0
                + (520.0 + 1150.0 * combat_active + 480.0 * filter_sweep)
                    * self.pulse_env
                    * self.pulse_env;
            let filt_pulse = self.pulse_filter.lowpass(gritty_pulse, pulse_cut, 1.55, sr)
                * self.pulse_env
                * 0.34
                * combat_active;
            self.pulse_env *= (-dt_f * 9.5).exp();

            // Punchy sub-kick
            let mut kick = 0.0_f32;
            if self.kick_env > 1e-4 {
                let kick_hz = 38.0 + 92.0 * self.kick_env * self.kick_env;
                self.kick_phase = (self.kick_phase + kick_hz * dt_f) % 1.0;
                kick = ((self.kick_phase * TAU).sin() * 1.35).tanh()
                    * self.kick_env
                    * 0.32
                    * combat_active;
                self.kick_env *= (-dt_f * 13.5).exp();
            }

            // Industrial metallic snare (snappy noise burst + low-mid body -> cavern reverb)
            let mut snare = 0.0_f32;
            if self.snare_env > 1e-4 {
                let sn_hz = 165.0 + 70.0 * self.snare_env;
                self.snare_phase = (self.snare_phase + sn_hz * dt_f) % 1.0;
                let sn_noise = self.snare_filter.bandpass(white, 1350.0, 1.1, sr);
                let sn_body = (self.snare_phase * TAU).sin() * 0.45;
                snare = (sn_noise * 0.85 + sn_body) * self.snare_env * 0.24 * combat_active;
                snare_rev = snare * 1.15;
                self.snare_env *= (-dt_f * 17.5).exp();
            }

            let mut hat = 0.0_f32;
            if self.hat_env > 1e-4 {
                hat = self.hat_filter.bandpass(pink, 3400.0, 1.4, sr)
                    * self.hat_env
                    * 0.055
                    * combat_active;
                self.hat_env *= (-dt_f * 42.0).exp();
            }

            if self.arp_env > 1e-4 {
                self.arp_phase = (self.arp_phase + self.arp_hz * dt_f) % 1.0;
                let arp_level = ((combat_active - 0.35) / 0.65).clamp(0.0, 1.0);
                let arp_sig = soft_saw(self.arp_phase) * self.arp_env * 0.10 * arp_level;
                let pan_r = 0.5 * (1.0 + self.arp_pan);
                arp_send_l = arp_sig * (1.0 - pan_r);
                arp_send_r = arp_sig * pan_r;
                self.arp_env *= (-dt_f * 8.5).exp();
            }

            // Vangelis / Blade Runner CS-80 Brass Lead Swells (long expressive cinematic notes)
            self.brass_timer -= dt_f;
            if self.brass_timer <= 0.0 {
                self.brass_timer = 4.2 + self.next_rand() * 4.8;
                let prog = COMBAT_PROGRESSIONS[(self.combat_prog_idx
                    + (self.active_seed as usize))
                    % COMBAT_PROGRESSIONS.len()];
                let chord_offset = prog[self.combat_bar % 4];
                let pool = &BRASS_MELODY_POOLS[self.brass_pool];
                let idx = (self.next_rand() * pool.len() as f32) as usize % pool.len();
                let next_hz = midi_to_hz(self.root_midi() + chord_offset + pool[idx]);
                if self.brass_env < 0.05 {
                    self.brass_hz = next_hz;
                }
                self.brass_target_hz = next_hz;
                self.brass_env = 1.0;
                self.brass_attack = 0.0;
            }

            if self.brass_env > 1e-4 {
                // Smooth analog portamento glide + expressive CS-80 vibrato
                self.brass_hz += (self.brass_target_hz - self.brass_hz) * (dt_f * 3.5).min(1.0);
                self.brass_attack = (self.brass_attack + dt_f * 0.78).min(1.0); // ~1.3s lush swell
                self.brass_vib_phase = (self.brass_vib_phase + dt_f * 4.6) % 1.0;
                let vib = 1.0 + 0.0045 * (self.brass_vib_phase * TAU).sin() * self.brass_attack;
                let hz = self.brass_hz * vib;

                self.brass_phase_a = (self.brass_phase_a + hz * 0.9945 * dt_f) % 1.0;
                self.brass_phase_b = (self.brass_phase_b + hz * dt_f) % 1.0;
                self.brass_phase_c = (self.brass_phase_c + hz * 1.0055 * dt_f) % 1.0;

                let raw_l =
                    soft_saw(self.brass_phase_a) * 0.55 + soft_saw(self.brass_phase_b) * 0.45;
                let raw_r =
                    soft_saw(self.brass_phase_c) * 0.55 + soft_saw(self.brass_phase_b) * 0.45;
                let swell = self.brass_attack * self.brass_attack * self.brass_env;
                let br_cut = 240.0 + (1750.0 + 650.0 * combat_active) * swell;
                let gain = swell * (0.14 + 0.08 * combat_active) * combat_active;
                brass_l = self.brass_filter_l.lowpass(raw_l, br_cut, 2.1, sr) * gain;
                brass_r = self.brass_filter_r.lowpass(raw_r, br_cut * 1.03, 2.1, sr) * gain;
                self.brass_env *= (-dt_f * 0.24).exp(); // long majestic decay into reverb
            }

            combat_l = filt_pulse + kick + snare + hat + arp_send_l * 0.55 + brass_l * 0.65;
            combat_r = filt_pulse + kick + snare + hat + arp_send_r * 0.55 + brass_r * 0.65;
        }

        // 5b. Industrial & Gritty Docked Station Soundtrack (fades in smoothly when docked)
        let mut dock_l = 0.0_f32;
        let mut dock_r = 0.0_f32;
        let mut dock_rev_l = 0.0_f32;
        let mut dock_rev_r = 0.0_f32;
        if self.cur_docked > 0.01 && !self.dock_engaged {
            // Docking: pick a groove for this visit
            self.dock_engaged = true;
            self.dock_groove = self.pick_other(DOCK_GROOVES.len(), self.dock_groove);
            self.dock_bar = usize::MAX; // the first step wraps it to bar 0
            self.dock_step = 0;
        } else if self.cur_docked < 0.005 {
            self.dock_engaged = false;
        }
        if self.cur_docked > 0.01 {
            let d_lvl = self.cur_docked;
            self.dock_lfo = (self.dock_lfo + dt_f * 0.06) % 1.0;
            let d_sweep = 0.5 + 0.5 * (self.dock_lfo * TAU).sin();

            // Slow station groove (~70..90 BPM, 8th-note steps)
            let groove = DOCK_GROOVES[self.dock_groove];
            let dock_bpm = 80.0 + ((self.active_seed % 4) as f32) * 2.0 + groove.bpm_offset;
            let dock_step_dur = 60.0 / (dock_bpm * 2.0);
            self.dock_step_timer += dt_f;
            if self.dock_step_timer >= dock_step_dur {
                self.dock_step_timer -= dock_step_dur;
                let step = self.dock_step % 8;
                self.dock_step = (self.dock_step + 1) % 8;
                if step == 0 {
                    self.dock_bar = self.dock_bar.wrapping_add(1);
                    // A long stay moves to another groove every 8 bars
                    if self.dock_bar > 0 && self.dock_bar.is_multiple_of(8) {
                        self.dock_groove = self.pick_other(DOCK_GROOVES.len(), self.dock_groove);
                    }
                }
                let groove = DOCK_GROOVES[self.dock_groove];
                let hit = |mask: u8| mask & (1 << step) != 0;

                // Distant hydraulic bulkhead thud (main beats + softer ghosts)
                if hit(groove.thud) {
                    self.dock_thud_env = if step == 0 { 1.0 } else { 0.85 };
                    self.dock_thud_phase = 0.0;
                } else if hit(groove.ghost) && self.next_rand() < 0.65 {
                    self.dock_thud_env = 0.68;
                    self.dock_thud_phase = 0.0;
                }

                // Sparse metallic hangar clank / industrial machinery ping
                if hit(groove.clank) && self.next_rand() < groove.clank_prob {
                    self.dock_clank_env = 0.55 + 0.45 * self.next_rand();
                    self.dock_clank_phase_a = 0.0;
                    self.dock_clank_phase_b = 0.0;
                    self.dock_clank_pan = self.next_rand() * 1.4 - 0.7;
                }

                // Gritty low-register bass ostinato
                if step.is_multiple_of(2) || self.next_rand() < groove.bass_density {
                    let pat = DOCK_BASS_NOTES[groove.bass];
                    self.dock_bass_hz = midi_to_hz(self.root_midi() + pat[step]);
                    self.dock_bass_env = if step == 0 { 1.0 } else { 0.72 };
                }

                // Soft electric-piano chord, one chord per bar
                if hit(groove.keys) {
                    let chord = DOCK_KEYS_CHORDS[self.dock_bar % DOCK_KEYS_CHORDS.len()];
                    let base = self.root_midi() + 12.0;
                    for (hz, semi) in self.dock_keys_hz.iter_mut().zip(chord) {
                        *hz = midi_to_hz(base + semi);
                    }
                    self.dock_keys_env = if step == 0 { 1.0 } else { 0.7 };
                }
            }

            // Gritty saturated industrial hull/reactor drone
            self.dock_drone_phase = (self.dock_drone_phase + (self.root_hz * 0.998) * dt_f) % 1.0;
            let raw_ind = soft_saw(self.dock_drone_phase) * 0.65
                + soft_saw((self.dock_drone_phase * 1.498) % 1.0) * 0.25
                + pink * 0.35;
            let gritty_ind = (raw_ind * 2.15).tanh();
            let ind_drone =
                self.dock_grit_filter
                    .lowpass(gritty_ind, 150.0 + 210.0 * d_sweep, 1.45, sr)
                    * 0.22
                    * d_lvl;

            // Gritty bass ostinato
            let mut d_bass = 0.0_f32;
            if self.dock_bass_env > 1e-4 {
                self.dock_bass_phase_a =
                    (self.dock_bass_phase_a + self.dock_bass_hz * 0.996 * dt_f) % 1.0;
                self.dock_bass_phase_b =
                    (self.dock_bass_phase_b + self.dock_bass_hz * 1.004 * dt_f) % 1.0;
                let raw_b =
                    (soft_saw(self.dock_bass_phase_a) + soft_saw(self.dock_bass_phase_b)) * 0.55;
                let dist_b = (raw_b * 2.25).tanh();
                let b_cut = 160.0 + (420.0 + 240.0 * d_sweep) * self.dock_bass_env;
                d_bass = self.dock_bass_filter.lowpass(dist_b, b_cut, 1.65, sr)
                    * self.dock_bass_env
                    * 0.26
                    * d_lvl;
                self.dock_bass_env *= (-dt_f * 3.8).exp();
            }

            // Distant hydraulic piston thud
            let mut d_thud = 0.0_f32;
            if self.dock_thud_env > 1e-4 {
                let th_hz = 34.0 + 46.0 * self.dock_thud_env * self.dock_thud_env;
                self.dock_thud_phase = (self.dock_thud_phase + th_hz * dt_f) % 1.0;
                d_thud = ((self.dock_thud_phase * TAU).sin() * 1.5).tanh()
                    * self.dock_thud_env
                    * 0.24
                    * d_lvl;
                self.dock_thud_env *= (-dt_f * 8.5).exp();
            }

            // Metallic hangar clank (inharmonic FM ring + grit noise -> cavern reverb)
            let mut clank_l = 0.0_f32;
            let mut clank_r = 0.0_f32;
            if self.dock_clank_env > 1e-4 {
                let c_hz = self.root_hz * 4.0;
                self.dock_clank_phase_a = (self.dock_clank_phase_a + c_hz * dt_f) % 1.0;
                self.dock_clank_phase_b = (self.dock_clank_phase_b + c_hz * 2.76 * dt_f) % 1.0;
                let metal = ((self.dock_clank_phase_a * TAU)
                    + (self.dock_clank_phase_b * TAU).sin() * 1.8)
                    .sin();
                let grit = self.dock_clank_filter.bandpass(white, 980.0, 2.2, sr);
                let cl = (metal * 0.45 + grit * 0.55) * self.dock_clank_env * 0.14 * d_lvl;
                let pan_r = 0.5 * (1.0 + self.dock_clank_pan);
                clank_l = cl * (1.0 - pan_r);
                clank_r = cl * pan_r;
                self.dock_clank_env *= (-dt_f * 11.0).exp();
            }

            // Electric-piano keys (FM sine, slow decay, voices spread across the field)
            let mut keys_l = 0.0_f32;
            let mut keys_r = 0.0_f32;
            if self.dock_keys_env > 1e-4 {
                const KEY_PANS: [f32; 3] = [0.35, 0.5, 0.65];
                for i in 0..3 {
                    let hz = self.dock_keys_hz[i];
                    self.dock_keys_phase[i] = (self.dock_keys_phase[i] + hz * dt_f) % 1.0;
                    self.dock_keys_mod_phase[i] =
                        (self.dock_keys_mod_phase[i] + hz * 2.0 * dt_f) % 1.0;
                    let fm = (self.dock_keys_mod_phase[i] * TAU).sin() * 0.9 * self.dock_keys_env;
                    let v = ((self.dock_keys_phase[i] * TAU) + fm).sin()
                        * self.dock_keys_env
                        * 0.045
                        * d_lvl;
                    keys_l += v * (1.0 - KEY_PANS[i]);
                    keys_r += v * KEY_PANS[i];
                }
                self.dock_keys_env *= (-dt_f * 1.6).exp();
            }

            dock_l = ind_drone + d_bass + d_thud + clank_l + keys_l;
            dock_r = ind_drone + d_bass + d_thud + clank_r + keys_r;
            dock_rev_l = clank_l * 1.2 + d_thud * 0.35 + ind_drone * 0.30 + keys_l * 1.1;
            dock_rev_r = clank_r * 1.2 + d_thud * 0.35 + ind_drone * 0.30 + keys_r * 1.1;
        }

        // 6. Warp: the octave + fifth shimmer is the shared theme; each engage of the
        //    drive also picks a style voice (ascending arp, choir, or gated pulse).
        if target_warp > 0.3 && !self.warp_engaged {
            self.warp_engaged = true;
            self.warp_style = self.pick_other(WARP_STYLES, self.warp_style);
            self.warp_step = 0;
            self.warp_step_timer = 0.0;
        } else if target_warp < 0.05 && self.cur_warp < 0.05 {
            self.warp_engaged = false;
        }
        let mut warp_l = 0.0_f32;
        let mut warp_r = 0.0_f32;
        let mut warp_echo_l = 0.0_f32;
        let mut warp_echo_r = 0.0_f32;
        if self.cur_warp > 0.01 {
            let w = self.cur_warp;
            let root = self.root_midi();
            let w_hz_a = midi_to_hz(root + 24.0);
            let w_hz_b = midi_to_hz(root + 31.0);
            self.warp_phase_a = (self.warp_phase_a + w_hz_a * dt_f) % 1.0;
            self.warp_phase_b = (self.warp_phase_b + w_hz_b * dt_f) % 1.0;
            let sa = (self.warp_phase_a * TAU).sin();
            let sb = (self.warp_phase_b * TAU).sin();
            let core = if self.warp_style == WARP_SHIMMER {
                1.0
            } else {
                0.5
            };
            let g = 0.10 * w * core;
            warp_l = (sa * 0.65 + sb * 0.35) * g;
            warp_r = (sb * 0.65 + sa * 0.35) * g;
            self.warp_lfo = (self.warp_lfo + dt_f * 0.11) % 1.0;
            let sweep = 0.5 + 0.5 * (self.warp_lfo * TAU).sin();
            let minor = self.cur_hostility >= 0.45 || self.ominous_chords_left > 0;

            match self.warp_style {
                WARP_ASCENT => {
                    // Rising 16th-note figure, an octave higher at full warp
                    let step_dur = 60.0 / (132.0 * 4.0);
                    self.warp_step_timer += dt_f;
                    if self.warp_step_timer >= step_dur {
                        self.warp_step_timer -= step_dur;
                        let pat = if minor {
                            &WARP_ARP_DARK
                        } else {
                            &WARP_ARP_BRIGHT
                        };
                        let step = self.warp_step % pat.len();
                        self.warp_step = (self.warp_step + 1) % pat.len();
                        let lift = if w > 0.9 { 12.0 } else { 0.0 };
                        self.warp_arp_hz = midi_to_hz(root + pat[step] + lift);
                        self.warp_arp_env = 0.75 + 0.25 * self.next_rand();
                        self.warp_arp_pan = if step.is_multiple_of(2) { -0.5 } else { 0.5 };
                    }
                    if self.warp_arp_env > 1e-4 {
                        self.warp_arp_phase = (self.warp_arp_phase + self.warp_arp_hz * dt_f) % 1.0;
                        let tone = (self.warp_arp_phase * TAU).sin() * 0.7
                            + triangle(self.warp_arp_phase) * 0.3;
                        let sig = tone * self.warp_arp_env * 0.06 * w;
                        let pan_r = 0.5 * (1.0 + self.warp_arp_pan);
                        warp_echo_l = sig * (1.0 - pan_r);
                        warp_echo_r = sig * pan_r;
                        self.warp_arp_env *= (-dt_f * 10.0).exp();
                    }
                }
                WARP_CHOIR => {
                    // Three detuned voices through a slowly moving vowel formant
                    let third = if minor { 27.0 } else { 28.0 };
                    let notes = [root + 19.0, root + 24.0, root + third];
                    let mut raw_l = 0.0_f32;
                    let mut raw_r = 0.0_f32;
                    for (i, note) in notes.iter().enumerate() {
                        let hz = midi_to_hz(*note);
                        let pl = &mut self.warp_voice_phase[i * 2];
                        *pl = (*pl + hz * 0.997 * dt_f) % 1.0;
                        raw_l += triangle(*pl);
                        let pr = &mut self.warp_voice_phase[i * 2 + 1];
                        *pr = (*pr + hz * 1.003 * dt_f) % 1.0;
                        raw_r += triangle(*pr);
                    }
                    let formant = 520.0 + 760.0 * sweep + 300.0 * w;
                    let gain = 0.035 * w;
                    warp_l += (self.warp_filter_l.bandpass(raw_l, formant, 1.8, sr) * 1.4
                        + raw_l * 0.2)
                        * gain;
                    warp_r += (self.warp_filter_r.bandpass(raw_r, formant * 1.07, 1.8, sr) * 1.4
                        + raw_r * 0.2)
                        * gain;
                }
                WARP_PULSE => {
                    // Stacked fifths gated on eighth notes, opening up with the drive
                    self.warp_gate_phase = (self.warp_gate_phase + dt_f * 4.0) % 1.0;
                    let gate = (-self.warp_gate_phase * 5.0).exp();
                    let notes = [root + 12.0, root + 19.0, root + 24.0];
                    let mut raw_l = 0.0_f32;
                    let mut raw_r = 0.0_f32;
                    for (i, note) in notes.iter().enumerate() {
                        let hz = midi_to_hz(*note);
                        let pl = &mut self.warp_voice_phase[i * 2];
                        *pl = (*pl + hz * 0.998 * dt_f) % 1.0;
                        raw_l += soft_saw(*pl);
                        let pr = &mut self.warp_voice_phase[i * 2 + 1];
                        *pr = (*pr + hz * 1.002 * dt_f) % 1.0;
                        raw_r += soft_saw(*pr);
                    }
                    let cut = 280.0 + 1700.0 * w * gate + 300.0 * sweep;
                    let gain = 0.045 * w * (0.25 + 0.75 * gate);
                    warp_l += self.warp_filter_l.lowpass(raw_l, cut, 1.3, sr) * gain;
                    warp_r += self.warp_filter_r.lowpass(raw_r, cut * 1.04, 1.3, sr) * gain;
                }
                _ => {}
            }
            warp_l += warp_echo_l;
            warp_r += warp_echo_r;
        }

        // 7. Granular Shimmer Cloud + Filtered Stereo Tape Delay + Lush Space Reverb
        let r1 = self.next_rand();
        let r2 = self.next_rand();
        let r3 = self.next_rand();
        let r4 = self.next_rand();
        let space_wet = 1.0 - 0.65 * self.cur_docked;
        let gran_in_l =
            (amb_arp_l * 0.90 + pluck_l * 0.85 + dust_l * 0.95 + haze_l * 0.45) * space_wet;
        let gran_in_r =
            (amb_arp_r * 0.90 + pluck_r * 0.85 + dust_r * 0.95 + haze_r * 0.45) * space_wet;
        let (gran_l, gran_r) = self
            .granular
            .process(gran_in_l, gran_in_r, dt_f, sr, r1, r2, r3, r4);

        let delay_fb = 0.58 + 0.10 * evolve_b;
        let delay_damp = 0.42 + 0.22 * self.cur_docked;
        let (del_l, del_r) = self.delay.process(
            amb_arp_l * 0.85
                + pluck_l * 0.90
                + gran_l * 0.25
                + arp_send_l
                + brass_l * 0.45
                + warp_echo_l * 0.8,
            amb_arp_r * 0.85
                + pluck_r * 0.90
                + gran_r * 0.25
                + arp_send_r
                + brass_r * 0.45
                + warp_echo_r * 0.8,
            delay_fb,
            delay_damp,
        );

        let rev_in_l = drone_l * 0.15
            + haze_l * 0.85
            + gran_l * 0.85
            + dust_l * 0.65
            + (amb_arp_l + pluck_l + del_l) * 0.72
            + warp_l * 0.90
            + arp_send_l * 0.40
            + brass_l * 1.10
            + snare_rev
            + dock_rev_l;
        let rev_in_r = drone_r * 0.15
            + haze_r * 0.85
            + gran_r * 0.85
            + dust_r * 0.65
            + (amb_arp_r + pluck_r + del_r) * 0.72
            + warp_r * 0.90
            + arp_send_r * 0.40
            + brass_r * 1.10
            + snare_rev
            + dock_rev_r;
        let (rev_l, rev_r) = self.reverb.process(rev_in_l, rev_in_r);

        // 8. Drone-anchored, textural space mix + industrial docked + warm soft limiter
        let rev_mix = (0.64 + 0.14 * evolve_a) * (1.0 - 0.15 * self.cur_docked);
        let space_drone_gain = 0.82 * (1.0 - 0.55 * self.cur_docked);
        let mix_l = drone_l * space_drone_gain
            + haze_l * 0.22 * space_wet
            + tex_l
            + amb_arp_l * 0.24
            + pluck_l * 0.45
            + gran_l * 0.55
            + del_l * 0.65
            + combat_l
            + dock_l
            + warp_l
            + rev_l * rev_mix;
        let mix_r = drone_r * space_drone_gain
            + haze_r * 0.22 * space_wet
            + tex_r
            + amb_arp_r * 0.24
            + pluck_r * 0.45
            + gran_r * 0.55
            + del_r * 0.65
            + combat_r
            + dock_r
            + warp_r
            + rev_r * rev_mix;

        let out_l = (mix_l * self.cur_vol).tanh();
        let out_r = (mix_r * self.cur_vol).tanh();
        Frame::new(out_l, out_r)
    }
}

impl Sound for ProceduralMusicSound {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        for frame in out.iter_mut() {
            *frame = self.process_sample(dt);
        }
    }

    fn finished(&self) -> bool {
        self.params.stopped.load(Ordering::Relaxed) && self.cur_vol < 1e-4
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn procedural_music_generates_finite_audio_and_stops_cleanly() {
        let (_data, handle) = ProceduralMusicData::new();
        let mut sound = ProceduralMusicSound::new(Arc::clone(&handle.params));

        handle.params.set_volume(0.8);
        handle.params.set_state(0.0, 0.0, 0.0, 0.1, 42);
        let dt = 1.0 / 44_100.0;
        let mut peak_ambient = 0.0_f32;
        for _ in 0..4410 {
            let f = sound.process_sample(dt);
            assert!(f.left.is_finite() && f.right.is_finite());
            peak_ambient = peak_ambient.max(f.left.abs()).max(f.right.abs());
        }
        assert!(
            peak_ambient > 0.01,
            "expected audible ambient signal, got {peak_ambient}"
        );
        assert!(peak_ambient <= 1.0, "output must stay bounded");

        // Multi-bar Cyberpunk / Vangelis combat mode
        handle.params.set_state(1.0, 0.0, 0.0, 0.8, 42);
        let mut peak_combat = 0.0_f32;
        for _ in 0..44_100 * 3 {
            let f = sound.process_sample(dt);
            assert!(f.left.is_finite() && f.right.is_finite());
            peak_combat = peak_combat.max(f.left.abs()).max(f.right.abs());
        }
        assert!(
            peak_combat > 0.05,
            "expected audible combat signal, got {peak_combat}"
        );
        assert!(peak_combat <= 1.0, "combat output must stay bounded");

        // Industrial & gritty docked station mode
        handle.params.set_state(0.0, 0.0, 1.0, 0.3, 42);
        let mut peak_docked = 0.0_f32;
        for _ in 0..44_100 * 2 {
            let f = sound.process_sample(dt);
            assert!(f.left.is_finite() && f.right.is_finite());
            peak_docked = peak_docked.max(f.left.abs()).max(f.right.abs());
        }
        assert!(
            peak_docked > 0.05,
            "expected audible docked industrial signal, got {peak_docked}"
        );
        assert!(peak_docked <= 1.0, "docked output must stay bounded");

        handle.params.stop();
        for _ in 0..44_100 * 3 {
            let _ = sound.process_sample(dt);
            if sound.finished() {
                break;
            }
        }
        assert!(sound.finished(), "expected sound to finish after stop");
    }

    /// Plays `seconds` of audio in the given state; returns the peak level.
    fn play(sound: &mut ProceduralMusicSound, seconds: f32) -> f32 {
        let dt = 1.0 / 44_100.0;
        let mut peak = 0.0_f32;
        for _ in 0..(seconds * 44_100.0) as usize {
            let f = sound.process_sample(dt);
            assert!(f.left.is_finite() && f.right.is_finite());
            peak = peak.max(f.left.abs()).max(f.right.abs());
        }
        peak
    }

    fn sound_in(state: (f32, f32, f32, f32)) -> (ProceduralMusicSound, ProceduralMusicHandle) {
        let (_data, handle) = ProceduralMusicData::new();
        let sound = ProceduralMusicSound::new(Arc::clone(&handle.params));
        handle.params.set_volume(0.8);
        handle
            .params
            .set_state(state.0, state.1, state.2, state.3, 42);
        (sound, handle)
    }

    #[test]
    fn every_explore_movement_is_audible() {
        for movement in 0..EXPLORE_MOVEMENTS.len() {
            let (mut sound, _handle) = sound_in((0.0, 0.0, 0.0, 0.3));
            sound.explore_movement = movement;
            sound.amb_arp_phrase_lfo = 0.3; // mid-swell, no rotation during the test
            let peak = play(&mut sound, 4.0);
            assert!(
                peak > 0.01 && peak <= 1.0,
                "movement {movement}: peak {peak}"
            );
        }
    }

    #[test]
    fn every_warp_style_is_audible() {
        for style in 0..WARP_STYLES {
            let (mut sound, _handle) = sound_in((0.0, 1.0, 0.0, 0.3));
            play(&mut sound, 0.05); // engages the drive and picks a style
            sound.warp_style = style;
            let peak = play(&mut sound, 4.0);
            assert!(
                peak > 0.02 && peak <= 1.0,
                "warp style {style}: peak {peak}"
            );
        }
    }

    #[test]
    fn every_dock_groove_is_audible() {
        for groove in 0..DOCK_GROOVES.len() {
            let (mut sound, _handle) = sound_in((0.0, 0.0, 1.0, 0.3));
            play(&mut sound, 0.05);
            sound.dock_groove = groove;
            let peak = play(&mut sound, 4.0);
            assert!(
                peak > 0.05 && peak <= 1.0,
                "dock groove {groove}: peak {peak}"
            );
        }
    }

    #[test]
    fn every_combat_arrangement_is_audible() {
        for arrangement in 0..COMBAT_ARRANGEMENTS.len() {
            let (mut sound, _handle) = sound_in((1.0, 0.0, 0.0, 0.8));
            play(&mut sound, 0.05);
            sound.combat_arrangement = arrangement;
            let peak = play(&mut sound, 4.0);
            assert!(
                peak > 0.05 && peak <= 1.0,
                "arrangement {arrangement}: peak {peak}"
            );
        }
    }

    #[test]
    fn variations_rotate_and_never_repeat_back_to_back() {
        let (mut sound, handle) = sound_in((0.0, 0.0, 0.0, 0.3));
        for _ in 0..50 {
            let before = sound.warp_style;
            let next = sound.pick_other(WARP_STYLES, before);
            assert_ne!(next, before);
            assert!(next < WARP_STYLES);
        }

        // Each new engage of the drive picks a new warp style
        let mut styles = vec![];
        for _ in 0..6 {
            handle.params.set_state(0.0, 1.0, 0.0, 0.3, 42);
            play(&mut sound, 0.5);
            styles.push(sound.warp_style);
            handle.params.set_state(0.0, 0.0, 0.0, 0.3, 42);
            play(&mut sound, 6.0);
        }
        for pair in styles.windows(2) {
            assert_ne!(pair[0], pair[1], "warp styles {styles:?}");
        }

        // Each docking picks a new groove
        let mut grooves = vec![];
        for _ in 0..4 {
            handle.params.set_state(0.0, 0.0, 1.0, 0.3, 42);
            play(&mut sound, 0.5);
            grooves.push(sound.dock_groove);
            handle.params.set_state(0.0, 0.0, 0.0, 0.3, 42);
            play(&mut sound, 6.0);
        }
        for pair in grooves.windows(2) {
            assert_ne!(pair[0], pair[1], "dock grooves {grooves:?}");
        }
    }

    /// Writes a WAV of every variation for listening:
    /// `LTR_MUSIC_WAV_DIR=/some/dir cargo test -p phx render_music_samples -- --ignored`
    #[test]
    #[ignore]
    fn render_music_samples() {
        let Ok(dir) = std::env::var("LTR_MUSIC_WAV_DIR") else {
            return;
        };
        let dir = std::path::PathBuf::from(dir);
        std::fs::create_dir_all(&dir).unwrap();

        fn render(name: &str, dir: &std::path::Path, sound: &mut ProceduralMusicSound, secs: f32) {
            let dt = 1.0 / 44_100.0;
            let n = (secs * 44_100.0) as usize;
            let mut data = Vec::with_capacity(n * 4);
            for _ in 0..n {
                let f = sound.process_sample(dt);
                for v in [f.left, f.right] {
                    data.extend_from_slice(&((v.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes());
                }
            }
            let mut wav = Vec::with_capacity(44 + data.len());
            wav.extend_from_slice(b"RIFF");
            wav.extend_from_slice(&(36 + data.len() as u32).to_le_bytes());
            wav.extend_from_slice(b"WAVEfmt ");
            wav.extend_from_slice(&16u32.to_le_bytes());
            wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
            wav.extend_from_slice(&2u16.to_le_bytes()); // stereo
            wav.extend_from_slice(&44_100u32.to_le_bytes());
            wav.extend_from_slice(&(44_100u32 * 4).to_le_bytes());
            wav.extend_from_slice(&4u16.to_le_bytes());
            wav.extend_from_slice(&16u16.to_le_bytes());
            wav.extend_from_slice(b"data");
            wav.extend_from_slice(&(data.len() as u32).to_le_bytes());
            wav.extend_from_slice(&data);
            std::fs::write(dir.join(format!("{name}.wav")), wav).unwrap();
        }

        for movement in 0..EXPLORE_MOVEMENTS.len() {
            let (mut sound, _h) = sound_in((0.0, 0.0, 0.0, 0.3));
            sound.amb_arp_phrase_lfo = 0.25;
            sound.explore_movement = movement;
            play(&mut sound, 4.0); // let the drone settle
            sound.explore_movement = movement;
            render(&format!("freefly_{movement}"), &dir, &mut sound, 20.0);
        }
        for style in 0..WARP_STYLES {
            let (mut sound, _h) = sound_in((0.0, 1.0, 0.0, 0.3));
            play(&mut sound, 0.05);
            sound.warp_style = style;
            render(&format!("warp_{style}"), &dir, &mut sound, 12.0);
        }
        for groove in 0..DOCK_GROOVES.len() {
            let (mut sound, _h) = sound_in((0.0, 0.0, 1.0, 0.3));
            play(&mut sound, 0.05);
            sound.dock_groove = groove;
            render(&format!("docked_{groove}"), &dir, &mut sound, 16.0);
        }
        for arrangement in 0..COMBAT_ARRANGEMENTS.len() {
            let (mut sound, _h) = sound_in((1.0, 0.0, 0.0, 0.8));
            play(&mut sound, 0.05);
            sound.combat_arrangement = arrangement;
            render(&format!("combat_{arrangement}"), &dir, &mut sound, 36.0);
        }
    }
}
