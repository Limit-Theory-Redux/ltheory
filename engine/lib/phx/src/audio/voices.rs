//! Weapon fire, explosions and the sonar ping, made fresh each time from a
//! handful of parameters: what the thing is (a family), how big, its pitch,
//! a seed (so no two shots or blasts are the same), how far off and to which
//! side. Each is built from layers the way the real thing makes its sound:
//! a muzzle blast through a resonant filter and the action's clack for a gun,
//! a coil's snap, ring and discharge for a railgun, an exhaust that roars and
//! recedes for a missile, a pressure boom, fireball, scattered debris and
//! later blasts for an explosion.

use std::f32::consts::TAU;

use kira::Frame;
use kira::info::Info;
use kira::sound::{Sound, SoundData};

use super::dsp::*;

/// What fires: decides the layers a shot is made of.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WeaponFamily {
    /// Kinetic gun: muzzle blast, the action cycling.
    Cannon,
    /// Twin-barrelled flak: two quick, bright blasts.
    Flak,
    /// Coil gun: snap, a zing down the rails, the coils ringing.
    Rail,
    /// Pulsed laser: capacitor snap and an electric chirp.
    Laser,
    /// Continuous beam: a short charged hum as it lights.
    Beam,
    /// Plasma: a magnetic thoom and a sizzling, resonant whoosh.
    Plasma,
    /// Missile: clamps let go, the motor lights and roars away.
    Missile,
}

impl WeaponFamily {
    pub fn from_name(name: &str) -> Option<Self> {
        match name {
            "cannon" => Some(Self::Cannon),
            "flak" => Some(Self::Flak),
            "rail" => Some(Self::Rail),
            "laser" => Some(Self::Laser),
            "beam" => Some(Self::Beam),
            "plasma" => Some(Self::Plasma),
            "missile" => Some(Self::Missile),
            _ => None,
        }
    }
}

/// Where and how loud: shared by every voice.
#[derive(Clone, Copy, Debug)]
pub struct Heard {
    pub volume: f32,
    /// 0 at the listener, 1 as far as it carries
    pub distance: f32,
    /// -1 left to 1 right
    pub pan: f32,
}

// ---------------------------------------------------------------------------
// Weapons

pub struct WeaponVoice {
    family: WeaponFamily,
    /// 0 small to 1 the biggest guns
    cal: f32,
    /// Pitch, this weapon's and this shot's together
    p: f32,
    t: f32,
    dur: f32,
    volume: f32,
    rng: Rng,
    placing: Placing,
    reverb: Reverb,
    // Layers' state
    phase_a: f32,
    phase_b: f32,
    blast: Svf,
    blast2: Svf,
    crack: Svf,
    sizzle: Svf,
    smooth: OnePole,
    turb: OnePole,
    turb2: OnePole,
    body: Body<3>,
    ring: Body<4>,
    struck: bool,
    /// When the action clacks, the second barrel fires, the motor lights
    t_event: f32,
}

impl WeaponVoice {
    pub fn new(family: WeaponFamily, calibre: f32, pitch: f32, seed: u32, heard: Heard) -> Self {
        let mut rng = Rng::new(seed);
        let cal = calibre.clamp(0.0, 1.0);
        // A shot is never quite the last one
        let p = pitch.clamp(0.4, 2.5) * rng.range(0.965, 1.035);
        let size = 1.25 - 0.55 * cal;
        let dur = match family {
            WeaponFamily::Cannon => 0.55 + 0.6 * cal,
            WeaponFamily::Flak => 0.5 + 0.3 * cal,
            WeaponFamily::Rail => 0.95 + 0.7 * cal,
            WeaponFamily::Laser => 0.42 + 0.2 * cal,
            WeaponFamily::Beam => 0.6 + 0.3 * cal,
            WeaponFamily::Plasma => 0.7 + 0.4 * cal,
            WeaponFamily::Missile => 1.6 + 1.0 * cal,
        };
        let wet = match family {
            WeaponFamily::Laser | WeaponFamily::Beam => 0.16,
            WeaponFamily::Missile => 0.3,
            _ => 0.22,
        };
        let mut body = Body::new();
        let mut ring = Body::new();

        let t_event = match family {
            WeaponFamily::Cannon | WeaponFamily::Flak => {
                // The action: a bolt slamming home, a little after the shot
                body.tune(
                    780.0 * size * p,
                    [1.0, 2.37, 3.91],
                    0.09 + 0.06 * cal,
                    &mut rng,
                );
                ring.tune(2300.0 * size * p, [1.0, 1.51, 2.23, 2.87], 0.05, &mut rng);
                if family == WeaponFamily::Flak {
                    rng.range(0.028, 0.04)
                } else {
                    0.035 + 0.025 * cal + rng.range(0.0, 0.01)
                }
            }
            WeaponFamily::Rail => {
                // The coils, ringing after the discharge
                ring.tune(
                    1150.0 * p,
                    [1.0, 2.31, 3.84, 5.12],
                    0.32 + 0.35 * cal,
                    &mut rng,
                );
                body.tune(190.0 * size * p, [1.0, 2.76, 5.4], 0.15, &mut rng);
                0.0
            }
            WeaponFamily::Missile => {
                // The clamps and rail as they let go
                body.tune(420.0 * size * p, [1.0, 2.71, 5.13], 0.14, &mut rng);
                ring.tune(1650.0 * size * p, [1.0, 1.63, 2.41, 3.37], 0.07, &mut rng);
                rng.range(0.05, 0.075)
            }
            _ => {
                ring.tune(3100.0 * p, [1.0, 1.73, 2.41, 3.19], 0.04, &mut rng);
                0.0
            }
        };
        Self {
            family,
            cal,
            p,
            t: 0.0,
            dur,
            volume: heard.volume.clamp(0.0, 1.5),
            rng,
            placing: Placing::new(heard.distance, heard.pan, wet),
            reverb: Reverb::new(0.7 + 0.5 * cal, 0.55 + 0.5 * cal, 3800.0),
            phase_a: 0.0,
            phase_b: 0.0,
            blast: Svf::default(),
            blast2: Svf::default(),
            crack: Svf::default(),
            sizzle: Svf::default(),
            smooth: OnePole::default(),
            turb: OnePole::default(),
            turb2: OnePole::default(),
            body,
            ring,
            struck: false,
            t_event,
        }
    }

    #[inline]
    fn osc_a(&mut self, hz: f32, dt: f32) -> f32 {
        self.phase_a = (self.phase_a + hz * dt) % 1.0;
        (self.phase_a * TAU).sin()
    }

    #[inline]
    fn osc_b(&mut self, hz: f32, dt: f32) -> f32 {
        self.phase_b = (self.phase_b + hz * dt) % 1.0;
        (self.phase_b * TAU).sin()
    }

    /// The source, mono, at time `t`.
    fn source(&mut self, t: f32, dt: f32) -> f32 {
        let cal = self.cal;
        let p = self.p;
        let size = 1.25 - 0.55 * cal;
        let n = self.rng.white();
        match self.family {
            WeaponFamily::Cannon | WeaponFamily::Flak => {
                let flak = self.family == WeaponFamily::Flak;
                // Muzzle blast: noise through a resonant band sweeping down
                let blast_at = |tt: f32| -> f32 {
                    if tt < 0.0 {
                        return 0.0;
                    }
                    2600.0 * size * p * (-tt * 28.0).exp() + 260.0 * size * p
                };
                let decay = if flak { 46.0 } else { 30.0 / (0.6 + cal) };
                let b1 = self.blast.run(n, blast_at(t), 0.9, dt).bp * ad(t, 0.0006, decay);
                // Flak: the second barrel
                let t2 = t - self.t_event;
                let b2 = if flak {
                    self.blast2.run(n, blast_at(t2), 0.9, dt).bp * ad(t2, 0.0006, decay) * 0.85
                } else {
                    0.0
                };
                // The crack: the top of the blast, gone in a few ms
                let crack = self.crack.run(n, 3800.0, 0.7, dt).hp * ad(t, 0.0003, 160.0);
                // The body: a thump sweeping down, saturated
                let thump_hz = 115.0 * size * p * (-t * 30.0).exp() + 44.0 * size;
                let thump =
                    drive(self.osc_a(thump_hz, dt), 1.8) * ad(t, 0.001, 14.0 / (0.45 + cal));
                // The action slamming home
                if !self.struck && t >= self.t_event && !flak {
                    self.struck = true;
                    self.body.strike(0.5);
                    self.ring.strike(0.25);
                }
                if flak && !self.struck && t >= self.t_event + 0.06 {
                    self.struck = true;
                    self.body.strike(0.3);
                }
                let action = self.body.run(0.0, dt) * 0.3 + self.ring.run(0.0, dt) * 0.18;
                (b1 + b2) * 1.6 + crack * (0.55 - 0.25 * cal) + thump * (0.45 + 0.4 * cal) + action
            }
            WeaponFamily::Rail => {
                if !self.struck {
                    self.struck = true;
                    self.ring.strike(0.4);
                    self.body.strike(0.6);
                }
                // The snap of the discharge
                let snap = self.crack.run(n, 5200.0, 0.8, dt).hp * ad(t, 0.0002, 320.0);
                // The kick
                let kick_hz = 72.0 * size * p * (-t * 18.0).exp() + 30.0;
                let kick = drive(self.osc_a(kick_hz, dt), 1.6) * ad(t, 0.0008, 9.0);
                // The zing: a slug's whine dropping away, frequency modulated
                let zing_hz = 4300.0 * p * (-t * 16.0).exp() + 520.0 * p;
                let fm = (self.phase_b * TAU * 1.414).sin() * 2.2 * (-t * 12.0).exp();
                self.phase_b = (self.phase_b + zing_hz * dt) % 1.0;
                let zing = (self.phase_b * TAU + fm).sin() * ad(t, 0.0015, 11.0);
                // The discharge buzz: a dark sawtooth dying away
                let saw = 2.0 * ((t * 118.0 * p) % 1.0) - 1.0;
                let buzz = self.smooth.lp(saw, 900.0, dt) * ad(t, 0.002, 15.0);
                // Air disturbed round the barrel
                let air = self.blast.run(n, 1500.0 * p, 1.2, dt).bp * ad(t, 0.004, 7.0);
                let rings = self.ring.run(0.0, dt) * 0.22 + self.body.run(0.0, dt) * 0.25;
                snap * 0.7
                    + kick * (0.75 + 0.35 * cal)
                    + zing * 0.2
                    + buzz * 0.22
                    + air * 0.35
                    + rings
            }
            WeaponFamily::Laser => {
                if !self.struck {
                    self.struck = true;
                    self.ring.strike(0.12);
                }
                // The capacitor's snap
                let snap = self.crack.run(n, 6200.0 * p, 2.0, dt).bp * ad(t, 0.0002, 260.0);
                // The chirp: a falling tone with a brassy FM edge
                let hz = (2500.0 * (-t * 26.0).exp() + 640.0) * p * size.sqrt();
                let index = 2.4 * (-t * 14.0).exp();
                let m = self.osc_b(hz * 1.41, dt);
                self.phase_a = (self.phase_a + hz * dt) % 1.0;
                let chirp = (self.phase_a * TAU + m * index).sin() * ad(t, 0.001, 15.0);
                // Sizzle: noise round the chirp, flickering
                let flicker = 0.5 + 0.5 * self.turb.lp(self.rng.white(), 180.0, dt).signum();
                let sizzle =
                    self.sizzle.run(n, hz * 1.6, 3.0, dt).bp * ad(t, 0.001, 22.0) * flicker;
                // A small thump at the mount
                let thump = self.osc_b_free(150.0 * size, t) * ad(t, 0.001, 45.0);
                snap * 0.6
                    + chirp * 0.34
                    + sizzle * 0.7
                    + thump * 0.3
                    + self.ring.run(0.0, dt) * 0.1
            }
            WeaponFamily::Beam => {
                // Lighting: a crackle, then a charged hum with its harmonics,
                // wavering, fading as the sound moves to the beam's own hum
                let crackle = self.crack.run(n, 4200.0, 1.5, dt).bp * ad(t, 0.0003, 70.0);
                let hum_hz = 104.0 * p * size;
                let saw = 2.0 * ((t * hum_hz * (1.0 + 0.004 * (t * 6.3 * TAU).sin())) % 1.0) - 1.0;
                let hum = self
                    .blast
                    .run(saw, 1600.0 + 1400.0 * (-t * 8.0).exp(), 1.4, dt)
                    .lp
                    * ad(t, 0.012, 3.6);
                let buzz_gate = 0.5 + 0.5 * (t * hum_hz * TAU).sin();
                let sizzle =
                    self.sizzle.run(n, 3200.0 * p, 2.5, dt).bp * buzz_gate * ad(t, 0.004, 6.0);
                crackle * 0.8 + hum * 0.32 + sizzle * 0.5
            }
            WeaponFamily::Plasma => {
                // The magnetic launch: a low thoom
                let thoom_hz = 92.0 * size * p * (-t * 13.0).exp() + 38.0 * size;
                let thoom = drive(self.osc_a(thoom_hz, dt), 2.0) * ad(t, 0.002, 8.0);
                // The bolt: noise in a resonant band sweeping down, driven hard
                let sweep = 1900.0 * p * (-t * 8.5).exp() + 240.0 * p;
                let body = self.blast.run(n, sweep, 3.2, dt).bp;
                let whoosh = drive(body * 2.5, 2.2) * ad(t, 0.004, 6.5);
                // A wobble in it: the bottle not quite holding
                let wob = 1.0 + 0.3 * (t * 31.0 * TAU).sin() * (-t * 5.0).exp();
                // Crackle: sparse sparks
                let spark = if self.rng.unit() < 380.0 * dt * (-t * 7.0).exp() {
                    self.rng.white()
                } else {
                    0.0
                };
                let crackle = self.crack.run(spark, 3000.0, 1.0, dt).hp;
                thoom * (0.6 + 0.3 * cal) + whoosh * 0.42 * wob + crackle * 0.5
            }
            WeaponFamily::Missile => {
                if !self.struck {
                    self.struck = true;
                    self.body.strike(0.55);
                    self.ring.strike(0.3);
                }
                let clunk = self.body.run(0.0, dt) * 0.35 + self.ring.run(0.0, dt) * 0.15;
                // Ignition
                let ti = t - self.t_event;
                let pop = self.crack.run(n, 1300.0 * size, 1.1, dt).bp * ad(ti, 0.001, 55.0);
                // The exhaust: a roar opening up, then going away from us,
                // rough with turbulence and crackle
                let open = (ti / 0.09).clamp(0.0, 1.0);
                let away = (-(ti - 0.12).max(0.0) * (1.6 - 0.5 * cal)).exp();
                let cut = (600.0 + 2600.0 * open * away) * size * p;
                let roar = self
                    .blast2
                    .run(self.blast.run(n, cut, 0.7, dt).lp, cut, 0.7, dt)
                    .lp;
                let turb = self
                    .turb2
                    .lp(self.turb.lp(self.rng.white(), 22.0, dt), 22.0, dt);
                let rough = (0.7 + 6.0 * turb).clamp(0.2, 1.6);
                let spark = if self.rng.unit() < 260.0 * dt * away {
                    self.rng.white()
                } else {
                    0.0
                };
                let crackle = self.sizzle.run(spark, 2400.0, 0.9, dt).hp;
                let motor = if ti > 0.0 { open * away } else { 0.0 };
                clunk + pop * 0.6 + (roar * 2.6 * rough + crackle * 0.35) * motor
            }
        }
    }

    /// A sine from the start, for a layer that needs no running phase.
    #[inline]
    fn osc_b_free(&self, hz: f32, t: f32) -> f32 {
        (t * hz * TAU).sin()
    }

    fn process_frame(&mut self, dt: f32) -> Frame {
        if self.t >= self.dur {
            return Frame::ZERO;
        }
        let t = self.t;
        self.t += dt;
        let x = self.source(t, dt) * tail_fade(t, self.dur, 0.25);
        let (l, r) = self.placing.place(x, dt);
        let (wl, wr) = self.reverb.run((l + r) * 0.5, dt);
        let w = self.placing.wet;
        Frame::new(
            limit(l * (1.0 - w * 0.5) + wl * w, self.volume),
            limit(r * (1.0 - w * 0.5) + wr * w, self.volume),
        )
    }
}

impl Sound for WeaponVoice {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        let dt = (dt as f32).clamp(1.0 / 192_000.0, 1.0 / 8_000.0);
        for frame in out.iter_mut() {
            *frame = self.process_frame(dt);
        }
    }

    fn finished(&self) -> bool {
        self.t >= self.dur
    }
}

// ---------------------------------------------------------------------------
// Explosions

const DEBRIS: usize = 4;
const LATER: usize = 3;

/// A later, smaller blast within the explosion.
#[derive(Clone, Copy, Default)]
struct Later {
    at: f32,
    size: f32,
    phase: f32,
    lp: Svf,
}

pub struct ExplosionVoice {
    /// 0 a fighter to 1 a capital ship
    z: f32,
    t: f32,
    dur: f32,
    volume: f32,
    rng: Rng,
    rng_r: Rng,
    placing: Placing,
    reverb: Reverb,
    boom_phase: f32,
    flash: Svf,
    roar_l: [Svf; 2],
    roar_r: [Svf; 2],
    turb_l: [OnePole; 2],
    turb_r: [OnePole; 2],
    groan: Svf,
    crackle: Svf,
    debris: [Mode; DEBRIS],
    debris_pan: [f32; DEBRIS],
    next_debris: usize,
    /// When each piece of debris strikes, in order
    debris_at: [f32; 24],
    debris_count: usize,
    later: [Later; LATER],
    later_count: usize,
}

impl ExplosionVoice {
    pub fn new(size: f32, seed: u32, heard: Heard) -> Self {
        let z = size.clamp(0.0, 1.0);
        let mut rng = Rng::new(seed);
        let rng_r = Rng::new(seed ^ 0xA5A5_1F1F);
        let dur = 2.6 + 3.4 * z;

        // Debris: sparse at first and after, thick in the first half second
        let debris_count = (7.0 + 15.0 * z + rng.range(0.0, 3.0)) as usize;
        let debris_count = debris_count.min(24);
        let mut debris_at = [f32::MAX; 24];
        for slot in debris_at.iter_mut().take(debris_count) {
            *slot = 0.04 + rng.unit().powf(1.8) * (0.9 + 1.6 * z);
        }
        debris_at[..debris_count].sort_by(|a, b| a.total_cmp(b));

        // Later blasts: fuel and magazines going up after the first
        let later_count = ((z * 3.2 + rng.range(-0.4, 0.6)).max(0.0) as usize).min(LATER);
        let mut later = [Later::default(); LATER];
        for (i, l) in later.iter_mut().take(later_count).enumerate() {
            l.at = rng.range(0.22, 0.55) + i as f32 * rng.range(0.25, 0.6);
            l.size = rng.range(0.35, 0.7);
        }

        Self {
            z,
            t: 0.0,
            dur,
            volume: heard.volume.clamp(0.0, 1.5),
            rng,
            rng_r,
            placing: Placing::new(heard.distance, heard.pan, 0.3),
            reverb: Reverb::new(1.1 + 0.8 * z, 1.4 + 1.8 * z, 2600.0),
            boom_phase: 0.0,
            flash: Svf::default(),
            roar_l: [Svf::default(); 2],
            roar_r: [Svf::default(); 2],
            turb_l: [OnePole::default(); 2],
            turb_r: [OnePole::default(); 2],
            groan: Svf::default(),
            crackle: Svf::default(),
            debris: [Mode::default(); DEBRIS],
            debris_pan: [0.0; DEBRIS],
            next_debris: 0,
            debris_at,
            debris_count,
            later,
            later_count,
        }
    }

    fn process_frame(&mut self, dt: f32) -> Frame {
        if self.t >= self.dur {
            return Frame::ZERO;
        }
        let t = self.t;
        self.t += dt;
        let z = self.z;
        let nl = self.rng.white();
        let nr = self.rng_r.white();

        // The flash: a broadband crack as it lets go
        let flash =
            self.flash.run(nl, 2200.0, 0.7, dt).hp * ad(t, 0.0004, 95.0) * (0.55 - 0.25 * z);

        // The pressure boom: a sub sweep, saturated
        let boom_hz = (75.0 - 32.0 * z) * (-t * (3.2 - 1.6 * z)).exp() + (30.0 - 9.0 * z);
        self.boom_phase = (self.boom_phase + boom_hz * dt) % 1.0;
        let boom = drive((self.boom_phase * TAU).sin(), 1.7) * ad(t, 0.005, 2.4 - 1.35 * z);

        // The fireball: dark noise rolling down, rough with turbulence, a
        // separate roar on each side
        let cut = (1500.0 - 750.0 * z) * (-t * (2.3 - 1.1 * z)).exp() + (95.0 - 35.0 * z);
        let roar_env = ad(t, 0.012 + 0.02 * z, 1.45 - 0.75 * z);
        let first_l = self.roar_l[0].run(nl, cut, 0.6, dt).lp;
        let roar_l = self.roar_l[1].run(first_l, cut, 0.6, dt).lp;
        let first_r = self.roar_r[0].run(nr, cut, 0.6, dt).lp;
        let roar_r = self.roar_r[1].run(first_r, cut, 0.6, dt).lp;
        let turb_hz = 7.0 - 3.0 * z;
        let slow_l = self.turb_l[0].lp(self.rng.white(), turb_hz, dt);
        let tl = self.turb_l[1].lp(slow_l, turb_hz, dt);
        let slow_r = self.turb_r[0].lp(self.rng_r.white(), turb_hz, dt);
        let tr = self.turb_r[1].lp(slow_r, turb_hz, dt);
        let gl = (0.75 + 9.0 * tl).clamp(0.25, 1.7);
        let gr = (0.75 + 9.0 * tr).clamp(0.25, 1.7);

        // Debris: pieces of hull striking, each its own ring, scattered
        while self.next_debris < self.debris_count && t >= self.debris_at[self.next_debris] {
            let i = self.next_debris % DEBRIS;
            let low = 320.0 - 140.0 * z;
            let hz = low * (1.0 + self.rng.unit() * (8.0 - 3.0 * z));
            self.debris[i].tune(hz, self.rng.range(0.07, 0.35 + 0.25 * z));
            // Later pieces land softer
            let falloff = (-self.debris_at[self.next_debris] * 1.2).exp();
            self.debris[i].strike(self.rng.range(0.25, 0.9) * falloff);
            self.debris_pan[i] = self.rng.range(-0.9, 0.9);
            self.next_debris += 1;
        }
        let mut deb_l = 0.0;
        let mut deb_r = 0.0;
        for i in 0..DEBRIS {
            let y = self.debris[i].run(0.0, dt);
            deb_l += y * (1.0 - self.debris_pan[i]) * 0.5;
            deb_r += y * (1.0 + self.debris_pan[i]) * 0.5;
        }

        // Later blasts
        let mut later = 0.0;
        for i in 0..self.later_count {
            let l = &mut self.later[i];
            let tt = t - l.at;
            if tt >= 0.0 {
                let hz = 95.0 * (-tt * 7.0).exp() + 40.0;
                l.phase = (l.phase + hz * dt) % 1.0;
                let thump = (l.phase * TAU).sin() * ad(tt, 0.003, 6.0);
                let burst = l.lp.run(nl, 900.0 * (-tt * 5.0).exp() + 150.0, 0.8, dt).lp
                    * ad(tt, 0.004, 4.5);
                later += (thump * 0.8 + burst * 1.8) * l.size;
            }
        }

        // The hull groaning as it tears (the bigger ones)
        let groan = if z > 0.35 {
            let gt = t - 0.35;
            let hz = 170.0 * (-gt.max(0.0) * 0.35).exp() + 70.0;
            self.groan.run(nl * 0.5 + nr * 0.5, hz, 14.0, dt).bp
                * (gt / 0.5).clamp(0.0, 1.0)
                * (-gt.max(0.0) * 0.9).exp()
                * (z - 0.35)
                * 1.6
        } else {
            0.0
        };

        // Fire crackling on in the tail
        let spark = if self.rng.unit() < (35.0 + 40.0 * z) * dt * (-t * 0.9).exp() {
            self.rng.white()
        } else {
            0.0
        };
        let crackle = self.crackle.run(spark, 1800.0, 1.2, dt).bp * 0.6;

        let centre = flash + boom * (0.75 + 0.3 * z) + later + groan + crackle;
        let roar_gain = 2.2 + 0.8 * z;
        // Mixed to sit with the weapons, the limiter only taking the peaks
        let fade = tail_fade(t, self.dur, 0.3) * 0.5;
        let src_l = (centre + roar_l * roar_gain * gl * roar_env + deb_l * 0.45) * fade;
        let src_r = (centre + roar_r * roar_gain * gr * roar_env + deb_r * 0.45) * fade;

        let (l, r) = self.placing.place_stereo(src_l, src_r, dt);
        let (wl, wr) = self.reverb.run((l + r) * 0.5, dt);
        let w = self.placing.wet;
        Frame::new(
            limit(l * (1.0 - w * 0.4) + wl * w, self.volume),
            limit(r * (1.0 - w * 0.4) + wr * w, self.volume),
        )
    }
}

impl Sound for ExplosionVoice {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        let dt = (dt as f32).clamp(1.0 / 192_000.0, 1.0 / 8_000.0);
        for frame in out.iter_mut() {
            *frame = self.process_frame(dt);
        }
    }

    fn finished(&self) -> bool {
        self.t >= self.dur
    }
}

// ---------------------------------------------------------------------------
// Sonar

/// The ping's tone, Hz.
const PING_HZ: f32 = 1320.0;
/// When the return comes back, seconds.
const RETURN_AT: f32 = 1.35;

/// An active sonar ping: one clean tone, struck and held a moment, blooming
/// into a long dark reverberation; then, faintly, the return -- a touch
/// lower (it comes back off something moving away), duller, and more echo
/// than tone. No overtones: a ping is a pure tone, and anything metallic in
/// it turns it into a bell.
pub struct SonarVoice {
    t: f32,
    dur: f32,
    volume: f32,
    reverb: Reverb,
    dull: OnePole,
    dull2: OnePole,
}

impl SonarVoice {
    pub fn new(volume: f32) -> Self {
        Self {
            t: 0.0,
            dur: 4.6,
            volume: volume.clamp(0.0, 1.5),
            reverb: Reverb::new(2.4, 3.2, 3400.0),
            dull: OnePole::default(),
            dull2: OnePole::default(),
        }
    }

    /// The tone `t` seconds after it sounded: a fast rise, held, then let go.
    #[inline]
    fn tone(t: f32, hz: f32) -> f32 {
        if t < 0.0 {
            return 0.0;
        }
        let env = if t < 0.006 {
            t / 0.006
        } else if t < 0.09 {
            1.0
        } else {
            (-(t - 0.09) * 7.5).exp()
        };
        // The transducer settles onto its note over the first few ms: 1.2%
        // sharp at the strike (the phase is the integral of that glide)
        let glide = 0.012 * (1.0 - (-t * 60.0).exp()) / 60.0;
        (TAU * hz * (t + glide)).sin() * env
    }

    fn process_frame(&mut self, dt: f32) -> Frame {
        if self.t >= self.dur {
            return Frame::ZERO;
        }
        let t = self.t;
        self.t += dt;
        let ping = Self::tone(t, PING_HZ);
        let back = Self::tone(t - RETURN_AT, PING_HZ * 0.988);
        let back = self.dull2.lp(self.dull.lp(back, 2400.0, dt), 2400.0, dt) * 0.16;
        let (wl, wr) = self.reverb.run(ping * 0.55 + back * 1.4, dt);
        let fade = tail_fade(t, self.dur, 0.2);
        let l = (ping * 0.5 + back * 0.6 + wl * 0.42) * fade;
        let r = (ping * 0.5 + back * 0.6 + wr * 0.42) * fade;
        Frame::new(limit(l, self.volume), limit(r, self.volume))
    }
}

impl Sound for SonarVoice {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        let dt = (dt as f32).clamp(1.0 / 192_000.0, 1.0 / 8_000.0);
        for frame in out.iter_mut() {
            *frame = self.process_frame(dt);
        }
    }

    fn finished(&self) -> bool {
        self.t >= self.dur
    }
}

// ---------------------------------------------------------------------------
// Kira: each voice as sound data, made into the sound on the game thread

pub enum VoiceData {
    Weapon(WeaponFamily, f32, f32, u32, Heard),
    Explosion(f32, u32, Heard),
    Sonar(f32),
}

impl SoundData for VoiceData {
    type Error = ();
    type Handle = ();

    fn into_sound(self) -> Result<(Box<dyn Sound>, Self::Handle), Self::Error> {
        let sound: Box<dyn Sound> = match self {
            Self::Weapon(family, calibre, pitch, seed, heard) => {
                Box::new(WeaponVoice::new(family, calibre, pitch, seed, heard))
            }
            Self::Explosion(size, seed, heard) => Box::new(ExplosionVoice::new(size, seed, heard)),
            Self::Sonar(volume) => Box::new(SonarVoice::new(volume)),
        };
        Ok((sound, ()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: f32 = 48_000.0;

    /// Run a voice to its end: every sample finite, something heard.
    fn render(sound: &mut dyn Sound) -> (Vec<f32>, Vec<f32>) {
        let info = kira::info::MockInfoBuilder::new().build();
        let mut l = Vec::new();
        let mut r = Vec::new();
        let mut buf = [Frame::ZERO; 512];
        for _ in 0..(RATE as usize * 10 / 512) {
            sound.process(&mut buf, 1.0 / RATE as f64, &info);
            for f in &buf {
                assert!(f.left.is_finite() && f.right.is_finite());
                l.push(f.left);
                r.push(f.right);
            }
            if sound.finished() {
                break;
            }
        }
        assert!(sound.finished(), "the voice should end");
        (l, r)
    }

    fn peak(v: &[f32]) -> f32 {
        v.iter().fold(0.0, |m, x| m.max(x.abs()))
    }

    const NEAR: Heard = Heard {
        volume: 0.8,
        distance: 0.1,
        pan: 0.0,
    };

    #[test]
    fn every_weapon_family_is_heard_and_ends() {
        for name in [
            "cannon", "flak", "rail", "laser", "beam", "plasma", "missile",
        ] {
            let family = WeaponFamily::from_name(name).expect("a family");
            for (cal, seed) in [(0.0, 1), (0.5, 2), (1.0, 3)] {
                let (l, _) = render(&mut WeaponVoice::new(family, cal, 1.0, seed, NEAR));
                let p = peak(&l);
                assert!(p > 0.05 && p < 2.0, "{name} at calibre {cal}: peak {p}");
            }
        }
    }

    #[test]
    fn no_two_shots_are_the_same() {
        let (a, _) = render(&mut WeaponVoice::new(
            WeaponFamily::Cannon,
            0.4,
            1.0,
            11,
            NEAR,
        ));
        let (b, _) = render(&mut WeaponVoice::new(
            WeaponFamily::Cannon,
            0.4,
            1.0,
            12,
            NEAR,
        ));
        let diff: f32 = a.iter().zip(&b).map(|(x, y)| (x - y).abs()).sum();
        assert!(diff > 1.0, "two seeds should differ");
    }

    #[test]
    fn explosions_of_every_size_are_heard_and_end() {
        for size in [0.0, 0.35, 0.7, 1.0] {
            let (l, r) = render(&mut ExplosionVoice::new(size, 7, NEAR));
            assert!(peak(&l) > 0.05 && peak(&r) > 0.05, "size {size}");
        }
    }

    #[test]
    fn far_is_quieter_and_duller_than_near() {
        let far = Heard {
            distance: 0.95,
            ..NEAR
        };
        let (near_l, _) = render(&mut ExplosionVoice::new(0.5, 5, NEAR));
        let (far_l, _) = render(&mut ExplosionVoice::new(0.5, 5, far));
        // Brightness: sample-to-sample change against the overall level
        let bright = |v: &[f32]| {
            let hf: f32 = v.windows(2).map(|w| (w[1] - w[0]).abs()).sum();
            let level: f32 = v.iter().map(|x| x.abs()).sum();
            hf / level.max(1e-6)
        };
        let (b_near, b_far) = (bright(&near_l), bright(&far_l));
        assert!(b_far < b_near * 0.5, "near {b_near}, far {b_far}");
    }

    #[test]
    fn the_sonar_ping_rings_and_ends() {
        let (l, _) = render(&mut SonarVoice::new(0.8));
        assert!(peak(&l) > 0.1);
        // Still sounding (the reverb) well after the tone is let go
        let late = &l[(RATE * 1.0) as usize..(RATE * 1.2) as usize];
        assert!(peak(late) > 0.01);
    }

    /// Write every voice out as WAV files, to listen to:
    ///   SFX_WAV_DIR=/some/dir cargo test -p phx --lib render_voices -- --ignored
    #[test]
    #[ignore]
    fn render_voices() {
        let dir = std::env::var("SFX_WAV_DIR").unwrap_or_else(|_| "sfx-wav".into());
        std::fs::create_dir_all(&dir).expect("a directory for the files");
        let write = |name: &str, (l, r): (Vec<f32>, Vec<f32>)| {
            let mut bytes = Vec::with_capacity(44 + l.len() * 4);
            let data_len = (l.len() * 4) as u32;
            bytes.extend_from_slice(b"RIFF");
            bytes.extend_from_slice(&(36 + data_len).to_le_bytes());
            bytes.extend_from_slice(b"WAVEfmt ");
            bytes.extend_from_slice(&16u32.to_le_bytes());
            bytes.extend_from_slice(&1u16.to_le_bytes());
            bytes.extend_from_slice(&2u16.to_le_bytes());
            bytes.extend_from_slice(&(RATE as u32).to_le_bytes());
            bytes.extend_from_slice(&(RATE as u32 * 4).to_le_bytes());
            bytes.extend_from_slice(&4u16.to_le_bytes());
            bytes.extend_from_slice(&16u16.to_le_bytes());
            bytes.extend_from_slice(b"data");
            bytes.extend_from_slice(&data_len.to_le_bytes());
            for (a, b) in l.iter().zip(&r) {
                for s in [a, b] {
                    let v = (s.clamp(-1.0, 1.0) * 32767.0) as i16;
                    bytes.extend_from_slice(&v.to_le_bytes());
                }
            }
            std::fs::write(format!("{dir}/{name}.wav"), bytes).expect("written");
        };
        for name in [
            "cannon", "flak", "rail", "laser", "beam", "plasma", "missile",
        ] {
            let family = WeaponFamily::from_name(name).expect("a family");
            // Three shots each, small to big, then one far off to the left
            let mut l = Vec::new();
            let mut r = Vec::new();
            for (i, cal) in [0.1, 0.5, 0.9].into_iter().enumerate() {
                let (a, b) = render(&mut WeaponVoice::new(
                    family,
                    cal,
                    1.0,
                    100 + i as u32,
                    NEAR,
                ));
                l.extend(a);
                r.extend(b);
            }
            let far = Heard {
                distance: 0.8,
                pan: -0.8,
                ..NEAR
            };
            let (a, b) = render(&mut WeaponVoice::new(family, 0.5, 1.0, 200, far));
            l.extend(a);
            r.extend(b);
            write(&format!("weapon_{name}"), (l, r));
        }
        for (name, size) in [
            ("small", 0.05),
            ("medium", 0.35),
            ("large", 0.65),
            ("capital", 1.0),
        ] {
            write(
                &format!("explosion_{name}"),
                render(&mut ExplosionVoice::new(size, 42, NEAR)),
            );
        }
        write("sonar_ping", render(&mut SonarVoice::new(0.8)));
    }
}
