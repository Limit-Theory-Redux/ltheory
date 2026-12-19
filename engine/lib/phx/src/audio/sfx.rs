use std::f32::consts::TAU;

use kira::Frame;
use kira::info::Info;
use kira::sound::{Sound, SoundData};

/// Procedural one-shot UI and combat sound effects synthesized directly on the
/// Kira audio thread (zero asset files, zero heap allocations in `process`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SfxKind {
    UiClick,
    UiConfirm,
    UiError,
    UiHover,
    UiCredits,
    ShieldHit,
    ShieldFizz,
    HullHit,
    PlayerHitRumble,
    WarpCharge,
    WarpEngage,
    WellEnter,
    WellExit,
    WellThrum,
    TradeBuy,
    TradeSell,
    IndustryCraft,
    IndustryReprocess,
    SalvoWarning,
}

impl SfxKind {
    pub fn from_name(name: &str) -> Option<Self> {
        match name {
            "ui_click" => Some(Self::UiClick),
            "ui_confirm" => Some(Self::UiConfirm),
            "ui_error" => Some(Self::UiError),
            "ui_hover" => Some(Self::UiHover),
            "ui_credits" => Some(Self::UiCredits),
            "shield_hit" => Some(Self::ShieldHit),
            "shield_fizz" => Some(Self::ShieldFizz),
            "hull_hit" => Some(Self::HullHit),
            "player_hit" => Some(Self::PlayerHitRumble),
            "warp_charge" => Some(Self::WarpCharge),
            "warp_engage" => Some(Self::WarpEngage),
            "well_enter" => Some(Self::WellEnter),
            "well_exit" => Some(Self::WellExit),
            "well_thrum" => Some(Self::WellThrum),
            "trade_buy" => Some(Self::TradeBuy),
            "trade_sell" => Some(Self::TradeSell),
            "industry_craft" => Some(Self::IndustryCraft),
            "industry_reprocess" => Some(Self::IndustryReprocess),
            "salvo_warning" => Some(Self::SalvoWarning),
            _ => None,
        }
    }

    fn duration(self) -> f32 {
        match self {
            Self::UiClick => 0.03,
            Self::UiConfirm => 0.024,
            Self::UiError => 0.23,
            Self::UiHover => 0.014,
            Self::UiCredits => 0.55,
            Self::ShieldHit => 0.08,
            Self::ShieldFizz => 0.22,
            Self::HullHit => 0.13,
            Self::PlayerHitRumble => 0.34,
            Self::WarpCharge => 0.50,
            Self::WarpEngage => 1.30,
            Self::WellEnter => 1.80,
            Self::WellExit => 1.40,
            Self::WellThrum => 2.60,
            Self::TradeBuy => 0.24,
            Self::TradeSell => 0.30,
            Self::IndustryCraft => 0.42,
            Self::IndustryReprocess => 0.46,
            Self::SalvoWarning => 0.48,
        }
    }

    /// Output bus dynamics & grit profile: `(drive, comp_thresh, comp_ratio, makeup)`.
    /// UI clicks stay crisp with light glue; weapons, impacts, and explosions get
    /// punchy peak compression and warm asymmetric saturation.
    fn bus_profile(self) -> (f32, f32, f32, f32) {
        match self {
            Self::UiClick | Self::UiConfirm | Self::UiError | Self::UiHover | Self::UiCredits => {
                (1.12, 0.55, 2.0, 1.05)
            }
            Self::SalvoWarning => (1.20, 0.42, 2.4, 1.12),
            Self::TradeBuy | Self::TradeSell => (1.15, 0.45, 2.2, 1.08),
            Self::IndustryCraft | Self::IndustryReprocess => (1.42, 0.30, 3.0, 1.18),
            Self::ShieldHit | Self::HullHit | Self::PlayerHitRumble => (1.75, 0.24, 4.2, 1.30),
            // Clean and quiet: a hiss, not a hit
            Self::ShieldFizz => (1.0, 0.50, 2.0, 1.0),
            Self::WarpCharge | Self::WarpEngage => (1.38, 0.32, 3.2, 1.18),
            // Soft and clean: felt more than heard
            Self::WellEnter | Self::WellExit | Self::WellThrum => (1.05, 0.50, 2.0, 1.0),
        }
    }
}

pub struct ProceduralSfxData {
    kind: SfxKind,
    volume: f32,
}

impl ProceduralSfxData {
    pub fn new(kind: SfxKind, volume: f32) -> Self {
        Self {
            kind,
            volume: volume.clamp(0.0, 1.5),
        }
    }
}

impl SoundData for ProceduralSfxData {
    type Error = ();
    type Handle = ();

    fn into_sound(self) -> Result<(Box<dyn Sound>, Self::Handle), Self::Error> {
        Ok((
            Box::new(ProceduralSfxSound::new(self.kind, self.volume)),
            (),
        ))
    }
}

struct ProceduralSfxSound {
    kind: SfxKind,
    volume: f32,
    t: f32,
    duration: f32,
    phase_a: f32,
    phase_b: f32,
    lp_state: f32,
    lp_state_r: f32,
    env_state: f32,
    rng: u32,
    rng_r: u32,
}

impl ProceduralSfxSound {
    fn new(kind: SfxKind, volume: f32) -> Self {
        Self {
            kind,
            volume,
            t: 0.0,
            duration: kind.duration(),
            phase_a: 0.0,
            phase_b: 0.0,
            lp_state: 0.0,
            lp_state_r: 0.0,
            env_state: 0.0,
            rng: 0x51A7_1235,
            rng_r: 0x9E37_79B9,
        }
    }

    #[inline]
    fn white(&mut self) -> f32 {
        let mut x = self.rng;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng = if x == 0 { 1 } else { x };
        (self.rng as f32) / (u32::MAX as f32) * 2.0 - 1.0
    }

    #[inline]
    fn white_r(&mut self) -> f32 {
        let mut x = self.rng_r;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng_r = if x == 0 { 1 } else { x };
        (self.rng_r as f32) / (u32::MAX as f32) * 2.0 - 1.0
    }

    /// Punchy peak compressor + warm asymmetric soft-clipping distortion bus.
    #[inline]
    fn apply_bus(&mut self, l: f32, r: f32, dt_f: f32) -> Frame {
        let (drive, thresh, ratio, makeup) = self.kind.bus_profile();

        // Fast-attack (2 ms) / snappy-release (65 ms) peak detector
        let peak = l.abs().max(r.abs());
        let coeff = if peak > self.env_state {
            (dt_f / 0.002).min(1.0)
        } else {
            (dt_f / 0.065).min(1.0)
        };
        self.env_state += (peak - self.env_state) * coeff;

        let comp_gain = if self.env_state > thresh {
            let over = self.env_state / thresh;
            over.powf(1.0 / ratio - 1.0)
        } else {
            1.0
        } * makeup;

        #[inline]
        fn saturate(x: f32, drive: f32) -> f32 {
            let d = x * drive;
            // Subtle asymmetric tube/tape curve (zero DC offset at silence)
            if d >= 0.0 {
                (d * 1.12).tanh() / 1.06
            } else {
                (d * 0.94).tanh() / 0.97
            }
        }

        let out_l = (saturate(l * comp_gain, drive) * self.volume).tanh();
        let out_r = (saturate(r * comp_gain, drive) * self.volume).tanh();
        Frame::new(out_l, out_r)
    }

    fn process_sample(&mut self, dt: f64) -> Frame {
        if self.t >= self.duration {
            return Frame::ZERO;
        }
        let dt_f = (dt as f32).clamp(1.0 / 192_000.0, 0.05);
        let t = self.t;
        self.t += dt_f;
        let norm = (t / self.duration).clamp(0.0, 1.0);

        let sig = match self.kind {
            SfxKind::UiClick => {
                // Crisp holographic UI click (1.11 kHz -> 470 Hz blip + snappy transient)
                let env = (1.0 - norm).powi(3) * (t / 0.002).min(1.0);
                let hz = 1110.0 - 640.0 * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                let click = self.white() * (-t * 240.0).exp() * 0.44;
                ((self.phase_a * TAU).sin() * 0.75 + click) * env * 0.44
            }
            SfxKind::UiConfirm => {
                // Tight percussive micro-detent click + punchy thock + glassy sheen
                let n = self.white();
                self.lp_state += (n - self.lp_state) * (dt_f * 2600.0 * TAU).min(0.85);
                let click = self.lp_state * (-t * 165.0).exp() * 0.60;
                let thock_hz = 480.0 - 80.0 * norm;
                self.phase_a = (self.phase_a + thock_hz * dt_f) % 1.0;
                let thock =
                    (self.phase_a * TAU).sin() * (-t * 120.0).exp() * (t / 0.001).min(1.0) * 0.40;
                // Subtle high glassy harmonic sheen (2040 Hz + 3060 Hz, fast decay)
                self.phase_b = (self.phase_b + 2040.0 * dt_f) % 1.0;
                let sheen_env = (-t * 72.0).exp() * (t / 0.0015).min(1.0);
                let sheen = ((self.phase_b * TAU).sin() * 0.65
                    + (self.phase_b * TAU * 1.5).sin() * 0.35)
                    * sheen_env
                    * 0.22;
                (click + thock + sheen) * 0.60
            }
            SfxKind::UiError => {
                // Tight muted double-thud (195 Hz -> 150 Hz)
                let split = self.duration * 0.45;
                let gap = self.duration * 0.50;
                let pulse = if t < split {
                    (-t * 42.0).exp()
                } else if t >= gap {
                    (-(t - gap) * (42.0 * 0.92)).exp()
                } else {
                    0.0
                };
                let hz = if t < gap { 195.0 } else { 150.0 };
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                let tri = 1.0 - 4.0 * (self.phase_a - 0.5).abs();
                tri * pulse * 0.38
            }
            SfxKind::UiHover => {
                // A faint dry tick: a few cycles of 2.6 kHz, gone in 14 ms
                let env = (1.0 - norm).powi(2) * (t / 0.0008).min(1.0);
                self.phase_a = (self.phase_a + 2600.0 * dt_f) % 1.0;
                (self.phase_a * TAU).sin() * env * 0.16
            }
            SfxKind::UiCredits => {
                // Credits in: two soft bell notes a fifth apart (E6 then B6),
                // each a sine with a quiet octave partial, ringing out
                let second = 0.075;
                self.phase_a = (self.phase_a + 1318.5 * dt_f) % 1.0;
                let a_env = (-t * 9.0).exp() * (t / 0.002).min(1.0);
                let a =
                    ((self.phase_a * TAU).sin() + (self.phase_a * TAU * 2.0).sin() * 0.18) * a_env;
                let b = if t >= second {
                    let tb = t - second;
                    self.phase_b = (self.phase_b + 1975.5 * dt_f) % 1.0;
                    let b_env = (-tb * 7.0).exp() * (tb / 0.002).min(1.0);
                    ((self.phase_b * TAU).sin() + (self.phase_b * TAU * 2.0).sin() * 0.15) * b_env
                } else {
                    0.0
                };
                (a * 0.55 + b * 0.65) * 0.26
            }
            SfxKind::ShieldHit => {
                // Tight low-resonant shield absorption thump + crackle
                let env = (-t * 8.0).exp() * (t / 0.003).min(1.0);
                let hz = 300.0 - 100.0 * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 2.41 * dt_f) % 1.0;
                let fm = (self.phase_b * TAU).sin() * 0.8 * env;
                let shimmer = ((self.phase_a * TAU) + fm).sin();
                let crackle = self.white() * (-t * 45.0).exp() * 0.60;
                (shimmer * 0.7 + crackle) * env * 0.20
            }
            SfxKind::ShieldFizz => {
                // Soft, muted shield deflection bump on contact: low resonant
                // thump with a gentle low-passed brush (no harsh hiss/whine)
                let env = (t / 0.010).min(1.0) * (1.0 - norm).powi(2);
                let n = self.white();
                self.lp_state += (n - self.lp_state) * (dt_f * 520.0 * TAU).min(0.9);
                let hz = 165.0 - 70.0 * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                let thump = (self.phase_a * TAU).sin() * 0.55 * (-t * 11.0).exp();
                (thump + self.lp_state * 0.35) * env * 0.12
            }
            SfxKind::HullHit => {
                // Heavy metallic hull crunch + sub impact thump
                let env = (-t * 12.0).exp();
                let hz = 110.0 - 75.0 * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                let noise = self.white();
                self.lp_state += (noise - self.lp_state) * (dt_f * 1250.0).min(1.0);
                let thump = (self.phase_a * TAU).sin() * 0.65;
                (thump + self.lp_state * 1.20) * env * 0.50
            }
            SfxKind::PlayerHitRumble => {
                // Deep cabin noise rumble + sub-bass impact thump when taking hits
                let env = (-t * 7.5).exp() * (t / 0.005).min(1.0);
                let sub_hz = 62.0 - 28.0 * norm;
                self.phase_a = (self.phase_a + sub_hz * dt_f) % 1.0;
                let noise = self.white();
                let cut = 260.0 * (1.0 - 0.6 * norm) + 75.0;
                self.lp_state += (noise - self.lp_state) * (dt_f * cut * 2.5).min(1.0);
                let sub = (self.phase_a * TAU).sin() * 0.55;
                (sub + self.lp_state * 1.15) * env * 0.65
            }
            SfxKind::WarpCharge => {
                // Deep sci-fi warp spool-up: low harmonic fifth + airy swell
                let fade_out = (1.0 - ((norm - 0.82) / 0.18).clamp(0.0, 1.0)).powi(2);
                let env = (t / 0.18).min(1.0) * fade_out;
                let hz = 70.0 + 90.0 * norm * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 1.5 * dt_f) % 1.0;
                let n = self.white();
                self.lp_state +=
                    (n - self.lp_state) * (dt_f * (320.0 + 950.0 * norm) * TAU).min(0.85);
                let chord = (self.phase_a * TAU).sin() * 0.55 + (self.phase_b * TAU).sin() * 0.52;
                (chord + self.lp_state * 0.78) * env * 0.24
            }
            SfxKind::WarpEngage => {
                // Cinematic warp engagement: deep resonant sub-drop + subtle stereo air
                let tail_fade = (1.0 - ((norm - 0.72) / 0.28).clamp(0.0, 1.0)).powi(2);
                let sub_hz = 74.0 * (-t * 4.2).exp() + 34.0;
                self.phase_a = (self.phase_a + sub_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + (sub_hz * 2.0) * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 2800.0 * (-t * 3.8).exp() + 180.0;
                let alpha = (dt_f * cut * TAU).min(0.85);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.94);
                let sub = (self.phase_a * TAU).sin() * (-t * 2.8).exp() * 1.15
                    + (self.phase_b * TAU).sin() * (-t * 5.0).exp() * 0.25;
                let whoosh_env = (-t * 2.6).exp() * (t / 0.015).min(1.0);
                let left = (sub + self.lp_state * 0.10 * whoosh_env) * tail_fade * 0.68;
                let right = (sub + self.lp_state_r * 0.10 * whoosh_env) * tail_fade * 0.68;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::WellEnter | SfxKind::WellExit => {
                // Crossing a gravity well's edge: a low tone sliding down
                // (into it) or up (out), a fifth over it, and a breath of air
                let into = self.kind == SfxKind::WellEnter;
                let env = (t / 0.35).min(1.0) * (1.0 - norm).powi(2);
                let slide = if into {
                    1.0 - 0.35 * norm
                } else {
                    0.70 + 0.35 * norm
                };
                let hz = 58.0 * slide;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 1.5 * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let alpha = (dt_f * 420.0 * TAU).min(0.85);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let tone = (self.phase_a * TAU).sin() * 0.62 + (self.phase_b * TAU).sin() * 0.22;
                let left = (tone + self.lp_state * 0.16) * env * 0.42;
                let right = (tone + self.lp_state_r * 0.16) * env * 0.42;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::WellThrum => {
                // Deep in a well: one slow, deep swell (the game repeats it)
                let env = (norm * std::f32::consts::PI).sin().powi(2);
                self.phase_a = (self.phase_a + 41.0 * dt_f) % 1.0;
                self.phase_b = (self.phase_b + 82.3 * dt_f) % 1.0;
                let beat = 0.75 + 0.25 * (t * 1.6 * TAU).sin();
                ((self.phase_a * TAU).sin() * 0.70 + (self.phase_b * TAU).sin() * 0.18)
                    * env
                    * beat
                    * 0.40
            }
            SfxKind::TradeBuy => {
                // Crisp metallic coin/credit debit clink: two-step chime + bright metallic ping
                let n1 = (-t * 28.0).exp();
                let t2 = (t - 0.055).max(0.0);
                let n2 = if t >= 0.055 { (-t2 * 18.0).exp() } else { 0.0 };
                let clink = (t * 1480.0 * TAU).sin() * 0.45
                    + (t * 2960.0 * TAU).sin() * 0.22
                    + (t * 4440.0 * TAU).sin() * 0.10;
                let settle = (t2 * 1175.0 * TAU).sin() * 0.48
                    + (t2 * 2350.0 * TAU).sin() * 0.20
                    + (t2 * 3525.0 * TAU).sin() * 0.08;
                let transient = self.white() * (-t * 160.0).exp() * 0.18;
                (clink * n1 + settle * n2 + transient) * 0.44
            }
            SfxKind::TradeSell => {
                // Bright three-coin credit cascade jingle (ascending metallic chimes)
                let e1 = (-t * 24.0).exp();
                let t2 = (t - 0.055).max(0.0);
                let e2 = if t >= 0.055 { (-t2 * 22.0).exp() } else { 0.0 };
                let t3 = (t - 0.115).max(0.0);
                let e3 = if t >= 0.115 { (-t3 * 13.0).exp() } else { 0.0 };
                let c1 = (t * 1318.5 * TAU).sin() * 0.42 + (t * 2637.0 * TAU).sin() * 0.18;
                let c2 = (t2 * 1568.0 * TAU).sin() * 0.44 + (t2 * 3136.0 * TAU).sin() * 0.18;
                let c3 = (t3 * 2093.0 * TAU).sin() * 0.50
                    + (t3 * 4186.0 * TAU).sin() * 0.22
                    + (t3 * 6279.0 * TAU).sin() * 0.08;
                let tick = self.white() * ((-t * 150.0).exp() + (-t2 * 150.0).exp()) * 0.12;
                (c1 * e1 + c2 * e2 + c3 * e3 + tick) * 0.42
            }
            SfxKind::IndustryCraft => {
                // Grounded sci-fi fabricator / data-relay engage: warm low hydraulic swell,
                // softly filtered pneumatic air, and a heavy damped magnetic lock thump.
                let swell = (t / 0.06).min(1.0) * (-(t - 0.14).max(0.0) * 6.5).exp();
                let hum_hz = 68.0 + 26.0 * (t / 0.24).min(1.0);
                self.phase_a = (self.phase_a + hum_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hum_hz * 1.5 * dt_f) % 1.0;
                let hum =
                    ((self.phase_a * TAU).sin() * 0.55 + (self.phase_b * TAU).sin() * 0.16) * swell;

                // Soft stereo-filtered pneumatic air hiss
                let nl = self.white();
                let nr = self.white_r();
                let cut = 520.0 + 820.0 * (t / 0.22).min(1.0) * (1.0 - norm * 0.5);
                let alpha = (dt_f * cut * TAU).min(0.45);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let air_env = (t / 0.04).min(1.0) * (1.0 - norm).powf(1.6) * 0.30;

                // Heavy damped magnetic latch thump at t = 0.22s
                let tl = (t - 0.22).max(0.0);
                let latch_env = if t >= 0.22 { (-tl * 20.0).exp() } else { 0.0 };
                let thump_hz = 96.0 - 48.0 * (tl / 0.14).min(1.0);
                let thump = ((tl * thump_hz * TAU).sin() * 0.72
                    + (tl * thump_hz * 2.0 * TAU).sin() * 0.18)
                    * latch_env;

                let left = (hum + thump + self.lp_state * air_env) * 0.52;
                let right = (hum + thump + self.lp_state_r * air_env) * 0.52;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::IndustryReprocess => {
                // Deep industrial ore crusher / smelter press: warm sub-bass hydraulic thrum,
                // low-pass filtered metallic crunch, and a soft pneumatic pressure vent tail.
                let press_env = (t / 0.035).min(1.0) * (1.0 - norm).powf(1.35);
                let sub_hz = 56.0 - 18.0 * norm;
                self.phase_a = (self.phase_a + sub_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + 112.0 * (1.0 - 0.25 * norm) * dt_f) % 1.0;
                let body = ((self.phase_a * TAU).sin() * 0.68 + (self.phase_b * TAU).sin() * 0.22)
                    * press_env;

                // Low-pass filtered granular crush + gentle stereo pressure release tail
                let nl = self.white();
                let nr = self.white_r();
                let crush_cut = 460.0 + 480.0 * (1.0 - norm).powi(2);
                let alpha = (dt_f * crush_cut * TAU).min(0.42);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let pulse = 0.72 + 0.28 * (t * 14.0 * TAU).sin();
                let crunch_env = press_env * pulse * 0.52;

                // Soft hydraulic settle thud near t = 0.26s
                let ts = (t - 0.26).max(0.0);
                let settle_env = if t >= 0.26 { (-ts * 16.0).exp() } else { 0.0 };
                let settle = (ts * 64.0 * TAU).sin() * settle_env * 0.48;

                let left = (body + settle + self.lp_state * crunch_env) * 0.54;
                let right = (body + settle + self.lp_state_r * crunch_env) * 0.54;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::SalvoWarning => {
                // Iconic sci-fi triple warning beep (3 rapid 90ms pulses over 0.48s)
                let period = 0.16;
                let local = t % period;
                let on_dur = 0.095;
                if local < on_dur {
                    let attack = (local / 0.008).min(1.0);
                    let release = ((on_dur - local) / 0.018).min(1.0);
                    let env = attack * release;
                    // Slight pitch step on the 3rd pulse for urgency
                    let step = if t >= 0.32 { 1.12 } else { 1.0 };
                    self.phase_a = (self.phase_a + 1180.0 * step * dt_f) % 1.0;
                    self.phase_b = (self.phase_b + 1770.0 * step * dt_f) % 1.0;
                    ((self.phase_a * TAU).sin() * 0.72 + (self.phase_b * TAU).sin() * 0.28)
                        * env
                        * 0.52
                } else {
                    0.0
                }
            }
        };

        self.apply_bus(sig, sig, dt_f)
    }
}

impl Sound for ProceduralSfxSound {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        for frame in out.iter_mut() {
            *frame = self.process_sample(dt);
        }
    }

    fn finished(&self) -> bool {
        self.t >= self.duration
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn procedural_sfx_kinds_generate_finite_and_finish() {
        let dt = 1.0 / 44_100.0;
        for name in [
            "ui_click",
            "ui_confirm",
            "ui_error",
            "ui_hover",
            "ui_credits",
            "shield_hit",
            "shield_fizz",
            "hull_hit",
            "player_hit",
            "warp_charge",
            "warp_engage",
            "well_enter",
            "well_exit",
            "well_thrum",
            "trade_buy",
            "trade_sell",
            "industry_craft",
            "industry_reprocess",
            "salvo_warning",
        ] {
            let kind = SfxKind::from_name(name).expect("known sfx kind");
            let mut sfx = ProceduralSfxSound::new(kind, 0.8);
            let mut peak = 0.0_f32;
            for _ in 0..44_100 * 5 {
                let f = sfx.process_sample(dt);
                assert!(f.left.is_finite() && f.right.is_finite());
                peak = peak.max(f.left.abs()).max(f.right.abs());
                if sfx.finished() {
                    break;
                }
            }
            assert!(peak > 0.02, "{name} should produce audible output");
            assert!(sfx.finished(), "{name} should finish");
        }
    }
}
