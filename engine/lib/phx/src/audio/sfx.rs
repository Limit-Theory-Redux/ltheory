use std::f32::consts::TAU;

use kira::Frame;
use kira::info::Info;
use kira::sound::{Sound, SoundData};

use super::dsp::Placing;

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
    ShieldBreak,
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
    DockEngage,
    UndockRelease,
    CloakEngage,
    CloakDisengage,
    JumpSpool,
    JumpTransit,
    JumpArrive,
    HarvestEngage,
    HarvestCycle,
    DiscoveryChime,
    RankFanfare,
    MarketAlert,
    AbilitySurge,
    AbilityPulse,
    AbilityBarrier,
    HazardAlarm,
    AlertChime,
}

/// Synthesis route for any name accepted by `Audio::play_sfx`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SfxTarget {
    Procedural(SfxKind),
    Sonar,
}

/// All SFX names supported by `Audio::play_sfx`, including `sonar_ping`.
pub const ALL_SFX_NAMES: &[&str] = &[
    "ui_click",
    "ui_confirm",
    "ui_error",
    "ui_hover",
    "ui_credits",
    "shield_hit",
    "shield_fizz",
    "shield_break",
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
    "dock_engage",
    "undock_release",
    "cloak_engage",
    "cloak_disengage",
    "jump_spool",
    "jump_transit",
    "jump_arrive",
    "harvest_engage",
    "harvest_cycle",
    "discovery_chime",
    "rank_fanfare",
    "market_alert",
    "ability_surge",
    "ability_pulse",
    "ability_barrier",
    "hazard_alarm",
    "alert_chime",
    "sonar_ping",
];

/// Resolve any supported `Audio::play_sfx` identifier into its synthesis route.
pub fn resolve_sfx_name(name: &str) -> Option<SfxTarget> {
    if name == "sonar_ping" {
        return Some(SfxTarget::Sonar);
    }
    SfxKind::from_name(name).map(SfxTarget::Procedural)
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
            "shield_break" => Some(Self::ShieldBreak),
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
            "dock_engage" => Some(Self::DockEngage),
            "undock_release" => Some(Self::UndockRelease),
            "cloak_engage" => Some(Self::CloakEngage),
            "cloak_disengage" => Some(Self::CloakDisengage),
            "jump_spool" => Some(Self::JumpSpool),
            "jump_transit" => Some(Self::JumpTransit),
            "jump_arrive" => Some(Self::JumpArrive),
            "harvest_engage" => Some(Self::HarvestEngage),
            "harvest_cycle" => Some(Self::HarvestCycle),
            "discovery_chime" => Some(Self::DiscoveryChime),
            "rank_fanfare" => Some(Self::RankFanfare),
            "market_alert" => Some(Self::MarketAlert),
            "ability_surge" => Some(Self::AbilitySurge),
            "ability_pulse" => Some(Self::AbilityPulse),
            "ability_barrier" => Some(Self::AbilityBarrier),
            "hazard_alarm" => Some(Self::HazardAlarm),
            "alert_chime" => Some(Self::AlertChime),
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
            Self::ShieldBreak => 0.52,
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
            Self::DockEngage => 0.42,
            Self::UndockRelease => 0.46,
            Self::CloakEngage => 0.58,
            Self::CloakDisengage => 0.48,
            Self::JumpSpool => 0.56,
            Self::JumpTransit => 0.85,
            Self::JumpArrive => 0.72,
            Self::HarvestEngage => 0.24,
            Self::HarvestCycle => 0.16,
            Self::DiscoveryChime => 0.46,
            Self::RankFanfare => 0.62,
            Self::MarketAlert => 0.34,
            Self::AbilitySurge => 0.38,
            Self::AbilityPulse => 0.40,
            Self::AbilityBarrier => 0.44,
            Self::HazardAlarm => 0.52,
            Self::AlertChime => 0.32,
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
            Self::ShieldBreak => (1.72, 0.24, 4.0, 1.28),
            // Clean and quiet: a hiss, not a hit
            Self::ShieldFizz => (1.0, 0.50, 2.0, 1.0),
            Self::WarpCharge | Self::WarpEngage => (1.38, 0.32, 3.2, 1.18),
            // Soft and clean: felt more than heard
            Self::WellEnter | Self::WellExit | Self::WellThrum => (1.05, 0.50, 2.0, 1.0),
            Self::DockEngage => (1.32, 0.34, 2.8, 1.14),
            Self::UndockRelease => (1.24, 0.36, 2.6, 1.12),
            Self::CloakEngage => (1.12, 0.46, 2.2, 1.08),
            Self::CloakDisengage => (1.16, 0.44, 2.3, 1.10),
            Self::JumpSpool => (1.26, 0.36, 2.6, 1.12),
            Self::JumpTransit => (1.34, 0.32, 3.0, 1.16),
            Self::JumpArrive => (1.32, 0.34, 2.9, 1.16),
            Self::HarvestEngage => (1.24, 0.38, 2.4, 1.10),
            Self::HarvestCycle => (1.12, 0.48, 2.1, 1.06),
            Self::DiscoveryChime => (1.10, 0.50, 2.0, 1.05),
            Self::RankFanfare => (1.14, 0.46, 2.2, 1.08),
            Self::MarketAlert => (1.16, 0.44, 2.2, 1.08),
            Self::AbilitySurge => (1.36, 0.32, 3.0, 1.18),
            Self::AbilityPulse => (1.32, 0.34, 2.8, 1.15),
            Self::AbilityBarrier => (1.22, 0.38, 2.5, 1.12),
            Self::HazardAlarm => (1.28, 0.36, 2.8, 1.16),
            Self::AlertChime => (1.12, 0.48, 2.1, 1.06),
        }
    }
}

pub struct ProceduralSfxData {
    kind: SfxKind,
    volume: f32,
    pitch: f32,
    distance: f32,
    pan: f32,
}

impl ProceduralSfxData {
    pub fn new(kind: SfxKind, volume: f32) -> Self {
        Self::new_spatial(kind, volume, 1.0, 0.0, 0.0)
    }

    pub fn new_spatial(kind: SfxKind, volume: f32, pitch: f32, distance: f32, pan: f32) -> Self {
        Self {
            kind,
            volume: volume.clamp(0.0, 1.5),
            pitch: if pitch.is_finite() {
                pitch.clamp(0.5, 2.0)
            } else {
                1.0
            },
            distance: if distance.is_finite() {
                distance.clamp(0.0, 1.0)
            } else {
                0.0
            },
            pan: if pan.is_finite() {
                pan.clamp(-1.0, 1.0)
            } else {
                0.0
            },
        }
    }
}

impl SoundData for ProceduralSfxData {
    type Error = ();
    type Handle = ();

    fn into_sound(self) -> Result<(Box<dyn Sound>, Self::Handle), Self::Error> {
        Ok((
            Box::new(ProceduralSfxSound::new_spatial(
                self.kind,
                self.volume,
                self.pitch,
                self.distance,
                self.pan,
            )),
            (),
        ))
    }
}

struct ProceduralSfxSound {
    kind: SfxKind,
    volume: f32,
    pitch: f32,
    placing: Option<Placing>,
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
    #[cfg(test)]
    fn new(kind: SfxKind, volume: f32) -> Self {
        Self::new_spatial(kind, volume, 1.0, 0.0, 0.0)
    }

    fn new_spatial(kind: SfxKind, volume: f32, pitch: f32, distance: f32, pan: f32) -> Self {
        let spatial = distance > 1e-4 || pan.abs() > 1e-4;
        Self {
            kind,
            volume,
            pitch: pitch.clamp(0.5, 2.0),
            placing: spatial.then(|| Placing::new(distance, pan, 0.0)),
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

        let real_dt = (dt_f / self.pitch).clamp(1.0 / 192_000.0, 0.05);
        // Fast-attack (2 ms) / snappy-release (65 ms) peak detector
        let peak = l.abs().max(r.abs());
        let coeff = if peak > self.env_state {
            (real_dt / 0.002).min(1.0)
        } else {
            (real_dt / 0.065).min(1.0)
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

        let mut out_l = (saturate(l * comp_gain, drive) * self.volume).tanh();
        let mut out_r = (saturate(r * comp_gain, drive) * self.volume).tanh();
        if let Some(placing) = &mut self.placing {
            (out_l, out_r) = placing.place_stereo(out_l, out_r, real_dt);
        }
        Frame::new(out_l, out_r)
    }

    fn process_sample(&mut self, dt: f64) -> Frame {
        if self.t >= self.duration {
            return Frame::ZERO;
        }
        let dt_f = (dt as f32).clamp(1.0 / 192_000.0, 0.05) * self.pitch;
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
            SfxKind::ShieldBreak => {
                // Catastrophic shield collapse: crisp capacitor shatter transient,
                // downward FM discharge whine, and a heavy sub-bass drop.
                let attack = (t / 0.004).min(1.0);
                let env = attack * (1.0 - norm).powf(1.5);
                let sweep_hz = 640.0 * (-t * 5.8).exp() + 54.0;
                self.phase_a = (self.phase_a + sweep_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + sweep_hz * 2.73 * dt_f) % 1.0;
                let fm = (self.phase_b * TAU).sin() * 1.8 * (-t * 7.5).exp();
                let collapse = ((self.phase_a * TAU) + fm).sin() * 0.62;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 3400.0 * (-t * 7.0).exp() + 260.0;
                let alpha = (dt_f * cut * TAU).min(0.88);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.94);
                let shatter = (-t * 18.0).exp() * 0.72;
                let left = (collapse + self.lp_state * shatter) * env * 0.72;
                let right = (collapse + self.lp_state_r * shatter) * env * 0.72;
                return self.apply_bus(left, right, dt_f);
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
            SfxKind::DockEngage => {
                // Mechanical docking latch: pneumatic seal hiss + two-stage magnetic clamp thud
                let nl = self.white();
                let nr = self.white_r();
                let cut = 760.0 + 480.0 * (1.0 - norm);
                let alpha = (dt_f * cut * TAU).min(0.45);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let hiss_env = (t / 0.025).min(1.0) * (-t * 7.5).exp() * 0.34;

                // Primary clamp lock at t = 0.02s
                let t1 = (t - 0.02).max(0.0);
                let e1 = if t >= 0.02 { (-t1 * 24.0).exp() } else { 0.0 };
                let hz1 = 128.0 - 44.0 * (t1 / 0.14).min(1.0);
                self.phase_a = (self.phase_a + hz1 * dt_f) % 1.0;
                let clamp1 = ((self.phase_a * TAU).sin() * 0.72
                    + (self.phase_a * TAU * 2.0).sin() * 0.18)
                    * e1;

                // Secondary heavy magnetic bolt seat at t = 0.17s
                let t2 = (t - 0.17).max(0.0);
                let e2 = if t >= 0.17 { (-t2 * 15.0).exp() } else { 0.0 };
                let hz2 = 84.0 - 26.0 * (t2 / 0.18).min(1.0);
                self.phase_b = (self.phase_b + hz2 * dt_f) % 1.0;
                let clamp2 = ((self.phase_b * TAU).sin() * 0.80
                    + (self.phase_b * TAU * 1.5).sin() * 0.16)
                    * e2;

                let left = (clamp1 * 0.48 + clamp2 * 0.56 + self.lp_state * hiss_env) * 0.58;
                let right = (clamp1 * 0.48 + clamp2 * 0.56 + self.lp_state_r * hiss_env) * 0.58;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::JumpSpool => {
                // Rising jump gate / drive charge tone: ascending fifth + soft airy shimmer
                let fade_out = (1.0 - ((norm - 0.80) / 0.20).clamp(0.0, 1.0)).powi(2);
                let env = (t / 0.10).min(1.0) * fade_out;
                let hz = 120.0 + 210.0 * norm * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 1.5 * dt_f) % 1.0;
                let n = self.white();
                self.lp_state +=
                    (n - self.lp_state) * (dt_f * (420.0 + 1100.0 * norm) * TAU).min(0.80);
                let chord = (self.phase_a * TAU).sin() * 0.54 + (self.phase_b * TAU).sin() * 0.36;
                (chord + self.lp_state * 0.26) * env * 0.42
            }
            SfxKind::JumpTransit => {
                // Deep inter-system transit swell: warm sub-drop + smooth stereo air sweep
                let tail_fade = (1.0 - ((norm - 0.68) / 0.32).clamp(0.0, 1.0)).powi(2);
                let attack = (t / 0.04).min(1.0);
                let sub_hz = 86.0 * (-t * 3.4).exp() + 38.0;
                self.phase_a = (self.phase_a + sub_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + (sub_hz * 1.5) * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 1800.0 * (-t * 3.2).exp() + 210.0;
                let alpha = (dt_f * cut * TAU).min(0.80);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.93);
                let sub = (self.phase_a * TAU).sin() * (-t * 2.2).exp() * 0.85
                    + (self.phase_b * TAU).sin() * (-t * 3.8).exp() * 0.24;
                let whoosh_env = (-t * 2.4).exp() * attack;
                let left = (sub + self.lp_state * 0.16 * whoosh_env) * attack * tail_fade * 0.56;
                let right = (sub + self.lp_state_r * 0.16 * whoosh_env) * attack * tail_fade * 0.56;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::HarvestEngage => {
                // Industrial harvesting tool lock-on: quick rising turbine chirp + low hum settle
                let env = (t / 0.015).min(1.0) * (1.0 - norm).powf(1.4);
                let chirp_hz = 220.0 + 340.0 * (t / 0.10).min(1.0) - 90.0 * norm;
                self.phase_a = (self.phase_a + chirp_hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + 110.0 * dt_f) % 1.0;
                let n = self.white();
                self.lp_state += (n - self.lp_state) * (dt_f * 900.0 * TAU).min(0.60);
                let lock = (self.phase_a * TAU).sin() * 0.48 + (self.phase_b * TAU).sin() * 0.42;
                let hiss = self.lp_state * (-t * 24.0).exp() * 0.24;
                (lock + hiss) * env * 0.46
            }
            SfxKind::HarvestCycle => {
                // Subtle extraction cycle pulse: soft low-mid tick + gentle crystalline harmonic
                let env = (t / 0.006).min(1.0) * (-t * 22.0).exp();
                let hz = 420.0 - 95.0 * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + 840.0 * dt_f) % 1.0;
                let body = (self.phase_a * TAU).sin() * 0.58 + (self.phase_b * TAU).sin() * 0.24;
                let click = self.white() * (-t * 140.0).exp() * 0.14;
                (body + click) * env * 0.42
            }
            SfxKind::DiscoveryChime => {
                // Warm exploration chime: two ascending bell notes (D5 -> A5) with soft shimmer
                let second = 0.09;
                self.phase_a = (self.phase_a + 587.33 * dt_f) % 1.0;
                let a_env = (-t * 7.5).exp() * (t / 0.008).min(1.0);
                let a = ((self.phase_a * TAU).sin() * 0.78
                    + (self.phase_a * TAU * 2.0).sin() * 0.22)
                    * a_env;
                let b = if t >= second {
                    let tb = t - second;
                    self.phase_b = (self.phase_b + 880.0 * dt_f) % 1.0;
                    let b_env = (-tb * 6.2).exp() * (tb / 0.008).min(1.0);
                    ((self.phase_b * TAU).sin() * 0.76 + (self.phase_b * TAU * 2.0).sin() * 0.24)
                        * b_env
                } else {
                    0.0
                };
                (a * 0.52 + b * 0.62) * 0.40
            }
            SfxKind::RankFanfare => {
                // Clean progression milestone: ascending three-note triad (C5 -> E5 -> G5)
                let e1 = (-t * 9.0).exp() * (t / 0.006).min(1.0);
                let t2 = (t - 0.11).max(0.0);
                let e2 = if t >= 0.11 {
                    (-t2 * 8.5).exp() * (t2 / 0.006).min(1.0)
                } else {
                    0.0
                };
                let t3 = (t - 0.22).max(0.0);
                let e3 = if t >= 0.22 {
                    (-t3 * 5.2).exp() * (t3 / 0.008).min(1.0)
                } else {
                    0.0
                };
                let n1 = ((t * 523.25 * TAU).sin() * 0.75 + (t * 1046.5 * TAU).sin() * 0.25) * e1;
                let n2 = ((t2 * 659.25 * TAU).sin() * 0.75 + (t2 * 1318.5 * TAU).sin() * 0.25) * e2;
                let n3 = ((t3 * 783.99 * TAU).sin() * 0.72
                    + (t3 * 1567.98 * TAU).sin() * 0.20
                    + (t3 * 2351.97 * TAU).sin() * 0.08)
                    * e3;
                (n1 * 0.44 + n2 * 0.48 + n3 * 0.64) * 0.44
            }
            SfxKind::MarketAlert => {
                // Crisp economy broadcast ping: clean two-tone data-relay ticker chime
                let split = 0.12;
                let e1 = (-t * 22.0).exp() * (t / 0.005).min(1.0);
                let t2 = (t - split).max(0.0);
                let e2 = if t >= split {
                    (-t2 * 14.0).exp() * (t2 / 0.005).min(1.0)
                } else {
                    0.0
                };
                self.phase_a = (self.phase_a + 987.77 * dt_f) % 1.0;
                let p1 = ((self.phase_a * TAU).sin() * 0.74
                    + (self.phase_a * TAU * 2.0).sin() * 0.18)
                    * e1;
                let p2 = if t >= split {
                    self.phase_b = (self.phase_b + 1318.51 * dt_f) % 1.0;
                    ((self.phase_b * TAU).sin() * 0.74 + (self.phase_b * TAU * 2.0).sin() * 0.18)
                        * e2
                } else {
                    0.0
                };
                (p1 * 0.50 + p2 * 0.60) * 0.44
            }
            SfxKind::UndockRelease => {
                // Mechanical clamp release: sharp unbolt click + rising pneumatic vent
                // + warm ascending thruster clearing hum (opposing DockEngage).
                let nl = self.white();
                let nr = self.white_r();
                let cut = 520.0 + 1600.0 * (1.0 - norm * 0.65);
                let alpha = (dt_f * cut * TAU).min(0.60);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let vent_env = (t / 0.015).min(1.0) * (1.0 - norm).powf(1.4) * 0.42;

                // Quick latch unbolt pop at t = 0.01s
                let unbolt_env = (-t * 36.0).exp() * (t / 0.003).min(1.0);
                let unbolt_hz = 160.0 + 90.0 * (t / 0.08).min(1.0);
                self.phase_a = (self.phase_a + unbolt_hz * dt_f) % 1.0;
                let unbolt = (self.phase_a * TAU).sin() * unbolt_env * 0.62;

                // Ascending clearing hum after release
                let t2 = (t - 0.07).max(0.0);
                let hum_env = if t >= 0.07 {
                    (t2 / 0.06).min(1.0) * (1.0 - norm).powf(1.3)
                } else {
                    0.0
                };
                let hum_hz = 78.0 + 68.0 * norm;
                self.phase_b = (self.phase_b + hum_hz * dt_f) % 1.0;
                let hum = ((self.phase_b * TAU).sin() * 0.68
                    + (self.phase_b * TAU * 1.5).sin() * 0.24)
                    * hum_env
                    * 0.52;

                let left = (unbolt + hum + self.lp_state * vent_env) * 0.56;
                let right = (unbolt + hum + self.lp_state_r * vent_env) * 0.56;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::CloakEngage => {
                // Stealth field phase-in: downward harmonic phase-shift + silky stereo air veil
                let env = (t / 0.035).min(1.0) * (1.0 - norm).powf(1.6);
                let hz = 520.0 * (-t * 3.6).exp() + 110.0;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + (hz * 1.498) * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 2200.0 * (1.0 - norm * 0.78) + 220.0;
                let alpha = (dt_f * cut * TAU).min(0.70);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.92);
                let shimmer = (self.phase_a * TAU).sin() * 0.52 + (self.phase_b * TAU).sin() * 0.34;
                let left = (shimmer + self.lp_state * 0.38) * env * 0.48;
                let right = (shimmer + self.lp_state_r * 0.38) * env * 0.48;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::CloakDisengage => {
                // Stealth field phase-out: brisk upward harmonic sweep + crisp capacitor snap
                let env = (t / 0.020).min(1.0) * (1.0 - norm).powf(1.4);
                let hz = 140.0 + 480.0 * norm * norm;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + (hz * 1.5) * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 480.0 + 2400.0 * norm;
                let alpha = (dt_f * cut * TAU).min(0.75);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.94);
                let snap = (-t * 28.0).exp() * 0.34;
                let sweep = (self.phase_a * TAU).sin() * 0.54 + (self.phase_b * TAU).sin() * 0.32;
                let left = (sweep + self.lp_state * (0.28 + snap)) * env * 0.50;
                let right = (sweep + self.lp_state_r * (0.28 + snap)) * env * 0.50;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::JumpArrive => {
                // Inter-system arrival snap: crisp spatial compression thump + bright harmonic settle
                let attack = (t / 0.008).min(1.0);
                let env = attack * (1.0 - norm).powf(1.5);
                let sub_hz = 135.0 * (-t * 6.5).exp() + 46.0;
                self.phase_a = (self.phase_a + sub_hz * dt_f) % 1.0;
                let chime_hz = 440.0 + 220.0 * (-t * 4.5).exp();
                self.phase_b = (self.phase_b + chime_hz * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 2600.0 * (-t * 4.8).exp() + 240.0;
                let alpha = (dt_f * cut * TAU).min(0.82);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * (alpha * 0.93);
                let thump = (self.phase_a * TAU).sin() * (-t * 4.2).exp() * 0.78;
                let bloom = (self.phase_b * TAU).sin() * (-t * 3.2).exp() * 0.34;
                let air = (-t * 5.0).exp() * 0.24;
                let left = (thump + bloom + self.lp_state * air) * env * 0.62;
                let right = (thump + bloom + self.lp_state_r * air) * env * 0.62;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::AbilitySurge => {
                // Energetic module/burner ignition: fast rising turbine fifth + crisp stereo jet rush
                let env = (t / 0.014).min(1.0) * (1.0 - norm).powf(1.45);
                let hz = 130.0 + 360.0 * norm.sqrt();
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 1.5 * dt_f) % 1.0;
                let nl = self.white();
                let nr = self.white_r();
                let cut = 600.0 + 1900.0 * (1.0 - norm * 0.5);
                let alpha = (dt_f * cut * TAU).min(0.78);
                self.lp_state += (nl - self.lp_state) * alpha;
                self.lp_state_r += (nr - self.lp_state_r) * alpha;
                let tone = (self.phase_a * TAU).sin() * 0.54 + (self.phase_b * TAU).sin() * 0.34;
                let left = (tone + self.lp_state * 0.44) * env * 0.56;
                let right = (tone + self.lp_state_r * 0.44) * env * 0.56;
                return self.apply_bus(left, right, dt_f);
            }
            SfxKind::AbilityPulse => {
                // Tactical field/grav/ECM pulse: punchy resonant sub-mid thump + descending ring pulse
                let env = (t / 0.008).min(1.0) * (1.0 - norm).powf(1.6);
                let hz = 240.0 * (-t * 6.0).exp() + 68.0;
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + (hz * 2.25) * dt_f) % 1.0;
                let mod_sig = 0.65 + 0.35 * (self.phase_b * TAU).sin();
                let body = (self.phase_a * TAU).sin() * mod_sig * 0.76;
                let n = self.white();
                self.lp_state += (n - self.lp_state) * (dt_f * 1400.0 * TAU).min(0.75);
                let transient = self.lp_state * (-t * 26.0).exp() * 0.38;
                (body + transient) * env * 0.58
            }
            SfxKind::AbilityBarrier => {
                // Defensive barrier/shield boost: crystalline fifth lock-in + warm sub-bass anchor
                let env = (t / 0.012).min(1.0) * (1.0 - norm).powf(1.4);
                let hz = 220.0 + 110.0 * (t / 0.14).min(1.0);
                self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                self.phase_b = (self.phase_b + hz * 1.5 * dt_f) % 1.0;
                let sub = (t * 92.0 * TAU).sin() * (-t * 8.0).exp() * 0.46;
                let chord = ((self.phase_a * TAU).sin() * 0.52
                    + (self.phase_b * TAU).sin() * 0.36
                    + (self.phase_b * TAU * 2.0).sin() * 0.16)
                    * 0.72;
                (sub + chord) * env * 0.54
            }
            SfxKind::HazardAlarm => {
                // Urgent dual-tone cockpit hazard klaxon (two crisp high-contrast alternating pulses)
                let period = 0.26;
                let local = t % period;
                let on_dur = 0.17;
                if local < on_dur {
                    let attack = (local / 0.008).min(1.0);
                    let release = ((on_dur - local) / 0.022).min(1.0);
                    let env = attack * release;
                    let hi = local < (on_dur * 0.5);
                    let hz = if hi { 880.0 } else { 622.25 };
                    self.phase_a = (self.phase_a + hz * dt_f) % 1.0;
                    self.phase_b = (self.phase_b + (hz * 1.5) * dt_f) % 1.0;
                    ((self.phase_a * TAU).sin() * 0.74 + (self.phase_b * TAU).sin() * 0.26)
                        * env
                        * 0.54
                } else {
                    0.0
                }
            }
            SfxKind::AlertChime => {
                // Clean two-note cockpit advisory chime (A5 -> E6, soft telemetry ping)
                let split = 0.085;
                let e1 = (-t * 20.0).exp() * (t / 0.004).min(1.0);
                let t2 = (t - split).max(0.0);
                let e2 = if t >= split {
                    (-t2 * 13.0).exp() * (t2 / 0.004).min(1.0)
                } else {
                    0.0
                };
                self.phase_a = (self.phase_a + 880.0 * dt_f) % 1.0;
                let a = ((self.phase_a * TAU).sin() * 0.78
                    + (self.phase_a * TAU * 2.0).sin() * 0.16)
                    * e1;
                let b = if t >= split {
                    self.phase_b = (self.phase_b + 1318.5 * dt_f) % 1.0;
                    ((self.phase_b * TAU).sin() * 0.78 + (self.phase_b * TAU * 2.0).sin() * 0.16)
                        * e2
                } else {
                    0.0
                };
                (a * 0.48 + b * 0.56) * 0.44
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
    use std::collections::HashSet;
    use std::fs;
    use std::path::Path;

    use super::*;

    #[test]
    fn procedural_sfx_kinds_generate_finite_and_finish() {
        let dt = 1.0 / 44_100.0;
        let mut tested = 0usize;
        for &name in ALL_SFX_NAMES {
            let Some(kind) = SfxKind::from_name(name) else {
                continue;
            };
            tested += 1;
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
        assert_eq!(tested, 37, "all 37 SfxKind variants should be tested");
    }

    #[test]
    fn resolve_sfx_name_covers_all_variants_and_sonar_ping() {
        for &name in ALL_SFX_NAMES {
            assert!(
                resolve_sfx_name(name).is_some(),
                "expected '{name}' to resolve in Audio::play_sfx registry"
            );
        }
        assert_eq!(resolve_sfx_name("sonar_ping"), Some(SfxTarget::Sonar));
        assert_eq!(resolve_sfx_name("nonexistent_sfx_name"), None);

        // Verify VoiceData::Sonar instantiates cleanly.
        let (sonar_sound, _) = crate::audio::VoiceData::Sonar(0.8)
            .into_sound()
            .expect("sonar sound");
        assert!(!sonar_sound.finished());
    }

    fn collect_lua_files(dir: &Path, out: &mut Vec<std::path::PathBuf>) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                collect_lua_files(&path, out);
            } else if path.extension().and_then(|s| s.to_str()) == Some("lua") {
                out.push(path);
            }
        }
    }

    fn extract_quoted_first_arg(line: &str, needle: &str) -> Vec<String> {
        let mut found = Vec::new();
        let mut rest = line;
        while let Some(idx) = rest.find(needle) {
            let after = &rest[idx + needle.len()..];
            let trimmed = after.trim_start();
            let quote = trimmed.as_bytes().first().copied();
            if quote == Some(b'"') || quote == Some(b'\'') {
                let q = quote.unwrap() as char;
                if let Some(end) = trimmed[1..].find(q) {
                    found.push(trimmed[1..1 + end].to_string());
                }
            }
            rest = after;
        }
        found
    }

    #[test]
    fn lua_script_sfx_names_match_rust_registry() {
        let script_dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../script");
        assert!(
            script_dir.is_dir(),
            "expected script directory at {}",
            script_dir.display()
        );

        let sfx_lua_path = script_dir.join("Shared/Audio/Sfx.lua");
        let sfx_lua = fs::read_to_string(&sfx_lua_path).expect("read Sfx.lua");

        // Parse Sfx.CUES entries and verify every mapped sfx name resolves in Rust.
        let mut cue_names = HashSet::new();
        let mut in_cues = false;
        let mut saw_sonar_ping_in_cues = false;
        for line in sfx_lua.lines() {
            let trimmed = line.trim();
            if trimmed.starts_with("Sfx.CUES") && trimmed.contains('{') {
                in_cues = true;
                continue;
            }
            if in_cues {
                if trimmed == "}" {
                    in_cues = false;
                    continue;
                }
                if trimmed.is_empty() || trimmed.starts_with("--") {
                    continue;
                }
                if let Some((key_part, val_part)) = trimmed.split_once('=') {
                    let cue_key = key_part.trim();
                    if !cue_key.is_empty() {
                        cue_names.insert(cue_key.to_string());
                    }
                    for sfx_name in extract_quoted_first_arg(val_part, "sfx =") {
                        if sfx_name == "sonar_ping" {
                            saw_sonar_ping_in_cues = true;
                        }
                        assert!(
                            resolve_sfx_name(&sfx_name).is_some(),
                            "Sfx.CUES['{cue_key}'] references unknown SFX '{sfx_name}'"
                        );
                    }
                }
            }
        }
        assert!(
            !cue_names.is_empty(),
            "Sfx.CUES should define semantic cues in Sfx.lua"
        );
        assert!(
            saw_sonar_ping_in_cues,
            "Sfx.CUES should include sonar_ping mapping"
        );

        // Scan all Lua files under script/ for Sfx.play("...") and Sfx.cue("...").
        let mut files = Vec::new();
        collect_lua_files(&script_dir, &mut files);
        assert!(!files.is_empty(), "expected Lua files under script/");

        let mut play_count = 0usize;
        let mut feedback_count = 0usize;
        let mut direct_cue_count = 0usize;
        let mut saw_sonar_ping_call = false;

        for file in files {
            let Ok(content) = fs::read_to_string(&file) else {
                continue;
            };
            let is_audio_facade = file
                .file_name()
                .and_then(|s| s.to_str())
                .is_some_and(|n| n == "Sfx.lua" || n == "FeedbackCue.lua");
            for (lineno, line) in content.lines().enumerate() {
                let code = line.split("--").next().unwrap_or("");
                // sonar_ping is played through a cue (`sfx = "sonar_ping"`)
                // or an NPC hail's `sfx` field as well as by Sfx.play.
                if code.contains("\"sonar_ping\"") {
                    saw_sonar_ping_call = true;
                }
                for needle in ["Sfx.play(", "Sfx.playSpatial("] {
                    for name in extract_quoted_first_arg(code, needle) {
                        play_count += 1;
                        if name == "sonar_ping" {
                            saw_sonar_ping_call = true;
                        }
                        assert!(
                            resolve_sfx_name(&name).is_some(),
                            "{}:{}: {needle}'{name}') is not registered in Rust Audio::play_sfx",
                            file.display(),
                            lineno + 1
                        );
                    }
                }
                for cue in extract_quoted_first_arg(code, "FeedbackCue.emit(") {
                    feedback_count += 1;
                    assert!(
                        cue_names.contains(&cue),
                        "{}:{}: FeedbackCue.emit('{cue}') is not defined in Sfx.CUES",
                        file.display(),
                        lineno + 1
                    );
                }
                for cue in extract_quoted_first_arg(code, "Sfx.cue(") {
                    if !is_audio_facade {
                        direct_cue_count += 1;
                    }
                    assert!(
                        cue_names.contains(&cue),
                        "{}:{}: Sfx.cue('{cue}') is not defined in Sfx.CUES",
                        file.display(),
                        lineno + 1
                    );
                }
            }
        }

        assert!(play_count > 0, "expected Sfx.play call sites in script/");
        assert!(
            feedback_count > 0,
            "expected FeedbackCue.emit call sites in script/"
        );
        assert!(
            direct_cue_count == 0,
            "expected zero direct Sfx.cue(...) calls outside FeedbackCue.lua/Sfx.lua, found {direct_cue_count}"
        );
        assert!(saw_sonar_ping_call, "expected a sonar_ping use in script/");
    }

    #[test]
    fn procedural_sfx_spatial_pan_and_pitch_behave_distinctly() {
        let dt = 1.0 / 44_100.0;

        // Stereo pan: pan = +1.0 pushes energy strongly to the right channel, -1.0 to the left.
        let mut right_sfx = ProceduralSfxSound::new_spatial(SfxKind::ShieldHit, 0.9, 1.0, 0.0, 1.0);
        let mut left_sfx = ProceduralSfxSound::new_spatial(SfxKind::ShieldHit, 0.9, 1.0, 0.0, -1.0);
        let (mut rl, mut rr, mut ll, mut lr) = (0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32);
        for _ in 0..4_000 {
            let rf = right_sfx.process_sample(dt);
            rl += rf.left * rf.left;
            rr += rf.right * rf.right;
            let lf = left_sfx.process_sample(dt);
            ll += lf.left * lf.left;
            lr += lf.right * lf.right;
        }
        assert!(
            rr > rl * 4.0,
            "pan=+1.0 should favor right channel (rr={rr}, rl={rl})"
        );
        assert!(
            ll > lr * 4.0,
            "pan=-1.0 should favor left channel (ll={ll}, lr={lr})"
        );

        // Pitch: higher pitch finishes sooner and has higher zero-crossing rate.
        let mut low = ProceduralSfxSound::new_spatial(SfxKind::AbilityPulse, 0.8, 0.72, 0.0, 0.0);
        let mut high = ProceduralSfxSound::new_spatial(SfxKind::AbilityPulse, 0.8, 1.32, 0.0, 0.0);
        let (mut low_samples, mut high_samples) = (0usize, 0usize);
        let (mut low_zc, mut high_zc) = (0usize, 0usize);
        let (mut prev_low, mut prev_high) = (0.0_f32, 0.0_f32);
        for _ in 0..44_100 * 3 {
            if !low.finished() {
                let f = low.process_sample(dt);
                if (f.left >= 0.0) != (prev_low >= 0.0) {
                    low_zc += 1;
                }
                prev_low = f.left;
                low_samples += 1;
            }
            if !high.finished() {
                let f = high.process_sample(dt);
                if (f.left >= 0.0) != (prev_high >= 0.0) {
                    high_zc += 1;
                }
                prev_high = f.left;
                high_samples += 1;
            }
            if low.finished() && high.finished() {
                break;
            }
        }
        assert!(
            high_samples < low_samples,
            "higher pitch should finish in fewer samples (high={high_samples}, low={low_samples})"
        );
        let low_rate = low_zc as f32 / low_samples as f32;
        let high_rate = high_zc as f32 / high_samples as f32;
        assert!(
            high_rate > low_rate * 1.4,
            "higher pitch should raise zero-crossing rate (high={high_rate}, low={low_rate})"
        );
    }
}
