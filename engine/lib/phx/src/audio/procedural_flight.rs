use std::f32::consts::TAU;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

use kira::Frame;
use kira::info::Info;
use kira::sound::{Sound, SoundData};

/// Lock-free parameters shared between Lua/main thread and the Kira audio thread
/// for continuous diegetic ship flight and docked hangar ambience.
pub struct FlightParams {
    volume: AtomicU32,
    flight: AtomicU32,
    boost: AtomicU32,
    charge: AtomicU32,
    travel: AtomicU32,
    well: AtomicU32,
    docked: AtomicU32,
    timbre: AtomicU32,
    stopped: AtomicBool,
}

impl FlightParams {
    pub fn new() -> Self {
        Self {
            volume: AtomicU32::new(0.0_f32.to_bits()),
            flight: AtomicU32::new(0.0_f32.to_bits()),
            boost: AtomicU32::new(0.0_f32.to_bits()),
            charge: AtomicU32::new(0.0_f32.to_bits()),
            travel: AtomicU32::new(0.0_f32.to_bits()),
            well: AtomicU32::new(0.0_f32.to_bits()),
            docked: AtomicU32::new(0.0_f32.to_bits()),
            timbre: AtomicU32::new(0.35_f32.to_bits()),
            stopped: AtomicBool::new(false),
        }
    }

    #[inline]
    pub fn set_volume(&self, v: f32) {
        self.volume
            .store(v.clamp(0.0, 1.5).to_bits(), Ordering::Relaxed);
    }

    #[inline]
    pub fn set_timbre(&self, timbre: f32) {
        let clamped = if timbre.is_finite() {
            timbre.clamp(0.0, 1.0)
        } else {
            0.35
        };
        self.timbre.store(clamped.to_bits(), Ordering::Relaxed);
    }

    #[inline]
    pub fn set_state(
        &self,
        flight: f32,
        boost: f32,
        charge: f32,
        travel: f32,
        well: f32,
        docked: f32,
    ) {
        self.flight
            .store(flight.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.boost
            .store(boost.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.charge
            .store(charge.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.travel
            .store(travel.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.well
            .store(well.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
        self.docked
            .store(docked.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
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

impl Default for FlightParams {
    fn default() -> Self {
        Self::new()
    }
}

/// Handle returned to `Audio` when the continuous flight soundscape is started.
pub struct ProceduralFlightHandle {
    pub params: Arc<FlightParams>,
}

/// Kira `SoundData` factory for the continuous procedural flight soundscape.
pub struct ProceduralFlightData {
    params: Arc<FlightParams>,
}

impl ProceduralFlightData {
    pub fn new() -> (Self, ProceduralFlightHandle) {
        let params = Arc::new(FlightParams::new());
        (
            Self {
                params: Arc::clone(&params),
            },
            ProceduralFlightHandle { params },
        )
    }
}

impl SoundData for ProceduralFlightData {
    type Error = ();
    type Handle = ();

    fn into_sound(self) -> Result<(Box<dyn Sound>, Self::Handle), Self::Error> {
        Ok((Box::new(ProceduralFlightSound::new(self.params)), ()))
    }
}

/// Continuous zero-allocation flight synthesizer: blends a whisper-quiet stealth
/// fighter sublight drive, heavy shock-diamond variable-crackle afterburner,
/// travel drive charge/warp harmonic field, gravity well undertone, and docked
/// hangar ambience.
struct ProceduralFlightSound {
    params: Arc<FlightParams>,
    // Smoothed live parameters (prevents zipper noise and clicks on transitions)
    s_vol: f32,
    s_flight: f32,
    s_boost: f32,
    s_charge: f32,
    s_travel: f32,
    s_well: f32,
    s_docked: f32,
    s_timbre: f32,
    // Oscillator & LFO phases (0..1)
    sub_phase: f32,
    turb_phase: f32,
    surge_lfo1: f32,
    surge_lfo2: f32,
    surge_lfo3: f32,
    wander_lfo: f32,
    warp_phase_a: f32,
    warp_phase_b: f32,
    warp_lfo: f32,
    well_phase_a: f32,
    well_phase_b: f32,
    dock_phase_a: f32,
    dock_phase_b: f32,
    dock_lfo: f32,
    // Sublight stealth drive 3-pole LP + 1-pole HP (eliminates broadband fan hiss)
    eng_lp1_l: f32,
    eng_lp2_l: f32,
    eng_lp3_l: f32,
    eng_lp1_r: f32,
    eng_lp2_r: f32,
    eng_lp3_r: f32,
    eng_hp_l: f32,
    eng_hp_r: f32,
    eng_flut1: f32,
    eng_flut2: f32,
    // Heavy shock-diamond afterburner 3-pole LP + HP + multi-rate crackle & stereo pops
    ab_lp1_l: f32,
    ab_lp2_l: f32,
    ab_lp3_l: f32,
    ab_lp1_r: f32,
    ab_lp2_r: f32,
    ab_lp3_r: f32,
    ab_hp_l: f32,
    ab_hp_r: f32,
    c_slow1: f32,
    c_slow2: f32,
    c_fast1: f32,
    c_fast2: f32,
    pop_env_l: f32,
    pop_env_r: f32,
    pop_lp_l: f32,
    pop_lp_r: f32,
    // Warp & docked 2-pole LP states
    warp_lp_l: f32,
    warp_lp_r: f32,
    warp_lp2_l: f32,
    warp_lp2_r: f32,
    dock_lp_l: f32,
    dock_lp_r: f32,
    dock_lp2_l: f32,
    dock_lp2_r: f32,
    // Independent xorshift PRNGs for stereo exhaust, flutter, crackle, and pops
    rng_l: u32,
    rng_r: u32,
    rng_f: u32,
    rng_c1: u32,
    rng_c2: u32,
    rng_pop_l: u32,
    rng_pop_r: u32,
    finished: bool,
}

impl ProceduralFlightSound {
    fn new(params: Arc<FlightParams>) -> Self {
        Self {
            params,
            s_vol: 0.0,
            s_flight: 0.0,
            s_boost: 0.0,
            s_charge: 0.0,
            s_travel: 0.0,
            s_well: 0.0,
            s_docked: 0.0,
            s_timbre: 0.35,
            sub_phase: 0.0,
            turb_phase: 0.0,
            surge_lfo1: 0.0,
            surge_lfo2: 0.0,
            surge_lfo3: 0.0,
            wander_lfo: 0.0,
            warp_phase_a: 0.0,
            warp_phase_b: 0.0,
            warp_lfo: 0.0,
            well_phase_a: 0.0,
            well_phase_b: 0.0,
            dock_phase_a: 0.0,
            dock_phase_b: 0.0,
            dock_lfo: 0.0,
            eng_lp1_l: 0.0,
            eng_lp2_l: 0.0,
            eng_lp3_l: 0.0,
            eng_lp1_r: 0.0,
            eng_lp2_r: 0.0,
            eng_lp3_r: 0.0,
            eng_hp_l: 0.0,
            eng_hp_r: 0.0,
            eng_flut1: 0.0,
            eng_flut2: 0.0,
            ab_lp1_l: 0.0,
            ab_lp2_l: 0.0,
            ab_lp3_l: 0.0,
            ab_lp1_r: 0.0,
            ab_lp2_r: 0.0,
            ab_lp3_r: 0.0,
            ab_hp_l: 0.0,
            ab_hp_r: 0.0,
            c_slow1: 0.0,
            c_slow2: 0.0,
            c_fast1: 0.0,
            c_fast2: 0.0,
            pop_env_l: 0.0,
            pop_env_r: 0.0,
            pop_lp_l: 0.0,
            pop_lp_r: 0.0,
            warp_lp_l: 0.0,
            warp_lp_r: 0.0,
            warp_lp2_l: 0.0,
            warp_lp2_r: 0.0,
            dock_lp_l: 0.0,
            dock_lp_r: 0.0,
            dock_lp2_l: 0.0,
            dock_lp2_r: 0.0,
            rng_l: 0x6A09_E667,
            rng_r: 0xBB67_AE85,
            rng_f: 0x3C6E_F372,
            rng_c1: 0x9E37_79B9,
            rng_c2: 0x517C_C1B7,
            rng_pop_l: 0x243F_6A88,
            rng_pop_r: 0x85A3_08D3,
            finished: false,
        }
    }

    #[inline]
    fn next_u32(state: &mut u32) -> u32 {
        let mut x = *state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        *state = if x == 0 { 1 } else { x };
        *state
    }

    #[inline]
    fn next_white(state: &mut u32) -> f32 {
        (Self::next_u32(state) as f32) / (u32::MAX as f32) * 2.0 - 1.0
    }

    #[inline]
    fn next_unit(state: &mut u32) -> f32 {
        (Self::next_u32(state) as f32) / (u32::MAX as f32)
    }

    #[inline]
    fn advance_phase(phase: &mut f32, hz: f32, dt: f32) -> f32 {
        *phase = (*phase + hz * dt) % 1.0;
        *phase
    }

    #[inline]
    fn process_sample(&mut self, dt_f: f32, stopped: bool) -> Frame {
        let target_vol = if stopped {
            0.0
        } else {
            FlightParams::get_f32(&self.params.volume)
        };
        let target_flight = FlightParams::get_f32(&self.params.flight);
        let target_boost = FlightParams::get_f32(&self.params.boost);
        let target_charge = FlightParams::get_f32(&self.params.charge);
        let target_travel = FlightParams::get_f32(&self.params.travel);
        let target_well = FlightParams::get_f32(&self.params.well);
        let target_docked = FlightParams::get_f32(&self.params.docked);
        let target_timbre = FlightParams::get_f32(&self.params.timbre);

        let vol_rate = if stopped { 14.0 } else { 10.0 };
        let k_vol = 1.0 - (-vol_rate * dt_f).exp();
        let k_fast = 1.0 - (-7.0 * dt_f).exp();
        let boost_rate = if target_boost > self.s_boost {
            5.5
        } else {
            3.8
        };
        let k_boost = 1.0 - (-boost_rate * dt_f).exp();
        let k_slow = 1.0 - (-3.5 * dt_f).exp();

        self.s_vol += (target_vol - self.s_vol) * k_vol;
        self.s_flight += (target_flight - self.s_flight) * k_fast;
        self.s_boost += (target_boost - self.s_boost) * k_boost;
        self.s_charge += (target_charge - self.s_charge) * k_fast;
        self.s_travel += (target_travel - self.s_travel) * k_slow;
        self.s_well += (target_well - self.s_well) * k_slow;
        self.s_docked += (target_docked - self.s_docked) * k_slow;
        self.s_timbre += (target_timbre - self.s_timbre) * k_slow;

        if stopped && self.s_vol < 0.0005 {
            self.s_vol = 0.0;
            self.finished = true;
            return Frame::ZERO;
        }
        if self.s_vol < 0.0002 {
            return Frame::ZERO;
        }

        let nl = Self::next_white(&mut self.rng_l);
        let nr = Self::next_white(&mut self.rng_r);
        let nf = Self::next_white(&mut self.rng_f);
        let space_mix = (1.0 - self.s_docked).clamp(0.0, 1.0);

        let f = self.s_flight;
        let b = self.s_boost;
        let timbre_pitch = 1.24 - 0.52 * self.s_timbre;
        let timbre_cut = 1.18 - 0.36 * self.s_timbre;

        // 1. Sublight Whisper Stealth Drive: ultra-quiet idle, velvety 3-pole rolled-off
        //    jet airframe rumble with organic combustion flutter — zero PC-fan hiss.
        let flut_hz = 15.0 + 14.0 * f;
        let fa = (dt_f * flut_hz * TAU).min(0.45);
        self.eng_flut1 += (nf - self.eng_flut1) * fa;
        self.eng_flut2 += (self.eng_flut1 - self.eng_flut2) * fa;

        let s1 = (Self::advance_phase(&mut self.surge_lfo1, 0.41 + 0.35 * f, dt_f) * TAU).sin();
        let s2 = (Self::advance_phase(&mut self.surge_lfo2, 1.17 + 0.85 * f, dt_f) * TAU).sin();
        let s3 = (Self::advance_phase(&mut self.surge_lfo3, 2.93 + 1.9 * b, dt_f) * TAU).sin();
        let surge_mod = 1.0 + 0.14 * s1 + 0.08 * s2 + 0.06 * s3;

        let base_cut = (75.0 + 135.0 * f) * timbre_cut;
        let ra = (dt_f * base_cut * TAU).min(0.55);
        self.eng_lp1_l += (nl - self.eng_lp1_l) * ra;
        self.eng_lp1_r += (nr - self.eng_lp1_r) * ra;
        self.eng_lp2_l += (self.eng_lp1_l - self.eng_lp2_l) * ra;
        self.eng_lp2_r += (self.eng_lp1_r - self.eng_lp2_r) * ra;
        self.eng_lp3_l += (self.eng_lp2_l - self.eng_lp3_l) * ra;
        self.eng_lp3_r += (self.eng_lp2_r - self.eng_lp3_r) * ra;

        let hpa = (dt_f * 28.0 * TAU).min(0.25);
        self.eng_hp_l += (self.eng_lp3_l - self.eng_hp_l) * hpa;
        self.eng_hp_r += (self.eng_lp3_r - self.eng_hp_r) * hpa;

        let flutter_env = 1.0 + (self.eng_flut2 * 4.2 * 0.40).clamp(-0.55, 0.95);
        let roar_l =
            ((self.eng_lp3_l - self.eng_hp_l) * (2.6 + 1.6 * f) * flutter_env * surge_mod).tanh();
        let roar_r =
            ((self.eng_lp3_r - self.eng_hp_r) * (2.6 + 1.6 * f) * flutter_env * surge_mod).tanh();

        let sub_hz = (42.0 + 34.0 * f + 8.0 * b) * timbre_pitch;
        let p_sub = Self::advance_phase(&mut self.sub_phase, sub_hz, dt_f) * TAU;
        let sub_body = p_sub.sin() * 0.72 + (p_sub * 2.0).sin() * 0.20;

        let turb_hz = (130.0 + 110.0 * f) * timbre_pitch;
        let pt = Self::advance_phase(&mut self.turb_phase, turb_hz, dt_f) * TAU;
        let whisper_turb = pt.sin() * (0.02 + 0.06 * f);

        let base_gain = (0.018 + 0.095 * f.powf(1.45)) * space_mix;
        let eng_l = (roar_l * 0.68 + sub_body * 0.28 + whisper_turb) * base_gain;
        let eng_r = (roar_r * 0.68 + sub_body * 0.28 + whisper_turb * 0.95) * base_gain;

        // 2. Heavy Shock-Diamond Afterburner: smooth natural ramp-in (no ignition thump)
        //    with wandering pressure pockets, irregular combustion crackle, and stereo pops.
        let boost_mix = b * space_mix;
        let (boost_l, boost_r) = if boost_mix > 0.001 {
            let nc1 = Self::next_white(&mut self.rng_c1);
            let nc2 = Self::next_white(&mut self.rng_c2);
            let wander =
                0.75 + 0.50 * (Self::advance_phase(&mut self.wander_lfo, 0.29, dt_f) * TAU).sin();

            // Slow rolling pressure pockets (~9 Hz modulated)
            let sa = (dt_f * (9.0 * wander) * TAU).min(0.45);
            self.c_slow1 += (nc1 - self.c_slow1) * sa;
            self.c_slow2 += (self.c_slow1 - self.c_slow2) * sa;

            // Fast irregular combustion crackle (~32 Hz modulated)
            let cfa = (dt_f * (32.0 * (0.8 + 0.4 * wander)) * TAU).min(0.45);
            self.c_fast1 += (nc2 - self.c_fast1) * cfa;
            self.c_fast2 += (self.c_fast1 - self.c_fast2) * cfa;

            // Stochastic stereo-decorrelated exhaust pops surging with pressure pockets
            let prob = 13.0 * (0.55 + 0.95 * (self.c_slow2 * 3.5 + 0.4).max(0.0)) * b * dt_f;
            if Self::next_unit(&mut self.rng_pop_l) < prob {
                let amp = 0.35 + 0.75 * Self::next_unit(&mut self.rng_pop_l);
                self.pop_env_l = (self.pop_env_l + amp).min(1.4);
            }
            if Self::next_unit(&mut self.rng_pop_r) < prob {
                let amp = 0.35 + 0.75 * Self::next_unit(&mut self.rng_pop_r);
                self.pop_env_r = (self.pop_env_r + amp).min(1.4);
            }
            let pop_dec = (-22.0 * dt_f).exp();
            self.pop_env_l *= pop_dec;
            self.pop_env_r *= pop_dec;

            let pa = (dt_f * (340.0 * timbre_cut) * TAU).min(0.55);
            self.pop_lp_l += (nl * self.pop_env_l - self.pop_lp_l) * pa;
            self.pop_lp_r += (nr * self.pop_env_r - self.pop_lp_r) * pa;

            // Dynamic 3-pole exhaust cutoff that breathes with each rolling pressure pocket
            let dyn_cut =
                (260.0 * (0.65 + 0.35 * b + 0.30 * self.c_slow2 * 2.5)).max(90.0) * timbre_cut;
            let aba = (dt_f * dyn_cut * TAU).min(0.55);
            self.ab_lp1_l += (nl - self.ab_lp1_l) * aba;
            self.ab_lp1_r += (nr - self.ab_lp1_r) * aba;
            self.ab_lp2_l += (self.ab_lp1_l - self.ab_lp2_l) * aba;
            self.ab_lp2_r += (self.ab_lp1_r - self.ab_lp2_r) * aba;
            self.ab_lp3_l += (self.ab_lp2_l - self.ab_lp3_l) * aba;
            self.ab_lp3_r += (self.ab_lp2_r - self.ab_lp3_r) * aba;

            let ab_hpa = (dt_f * 30.0 * TAU).min(0.25);
            self.ab_hp_l += (self.ab_lp3_l - self.ab_hp_l) * ab_hpa;
            self.ab_hp_r += (self.ab_lp3_r - self.ab_hp_r) * ab_hpa;
            let ab_raw_l = self.ab_lp3_l - self.ab_hp_l;
            let ab_raw_r = self.ab_lp3_r - self.ab_hp_r;

            let env_base = 1.0 + (self.c_slow2 * 4.5 + self.c_fast2 * 5.0 * 1.15).clamp(-0.55, 1.1);
            let drive_l = ab_raw_l * 4.6 * (env_base + self.pop_env_l * 0.55) * surge_mod;
            let drive_r = ab_raw_r * 4.6 * (env_base + self.pop_env_r * 0.55) * surge_mod;
            let jet_l = (drive_l + 0.16 * drive_l * drive_l).tanh() - 0.06;
            let jet_r = (drive_r + 0.16 * drive_r * drive_r).tanh() - 0.06;

            let ab_gain = 0.23 * boost_mix;
            let bl = (jet_l * 0.72 + self.pop_lp_l * 0.75 + sub_body * 0.22) * ab_gain;
            let br = (jet_r * 0.72 + self.pop_lp_r * 0.75 + sub_body * 0.22) * ab_gain;
            (bl, br)
        } else {
            (0.0, 0.0)
        };

        // 3. Travel drive charge spool & active warp resonant harmonic field.
        let warp_active = (self.s_charge.max(self.s_travel)) * space_mix;
        let (warp_l, warp_r) = if warp_active > 0.001 {
            let lfo = (Self::advance_phase(&mut self.warp_lfo, 0.65 + 1.4 * self.s_travel, dt_f)
                * TAU)
                .sin();
            let base_hz =
                46.0 + 16.0 * self.s_travel + 150.0 * self.s_charge * (1.0 - self.s_travel * 0.7);
            let wa = Self::advance_phase(&mut self.warp_phase_a, base_hz, dt_f) * TAU;
            let wb = Self::advance_phase(&mut self.warp_phase_b, base_hz * 1.5, dt_f) * TAU;
            let w_cut = 180.0 + 420.0 * self.s_charge + 320.0 * self.s_travel;
            let w_alpha = (dt_f * w_cut * TAU).min(0.65);
            self.warp_lp_l += (nl - self.warp_lp_l) * w_alpha;
            self.warp_lp_r += (nr - self.warp_lp_r) * w_alpha;
            self.warp_lp2_l += (self.warp_lp_l - self.warp_lp2_l) * w_alpha;
            self.warp_lp2_r += (self.warp_lp_r - self.warp_lp2_r) * w_alpha;

            let harm = (wa + 0.16 * wb.sin()).sin() * (0.56 + 0.14 * lfo)
                + wb.sin() * (0.28 + 0.12 * self.s_charge)
                + (wa * 2.0).sin() * (0.14 * self.s_travel)
                + (wa * 3.0).sin() * (0.06 * self.s_charge);
            let gain = (self.s_charge * 0.20 + self.s_travel * 0.26) * space_mix;
            let wl = (harm * 0.90 + self.warp_lp2_l * 0.10) * gain;
            let wr = (harm * 0.90 + self.warp_lp2_r * 0.10) * gain;
            (wl, wr)
        } else {
            (0.0, 0.0)
        };

        // 4. Gravity well deep sub-bass undertone.
        let well_mix = self.s_well * space_mix;
        let well_sig = if well_mix > 0.001 {
            let w1 = Self::advance_phase(&mut self.well_phase_a, 38.0, dt_f) * TAU;
            let w2 = Self::advance_phase(&mut self.well_phase_b, 39.2, dt_f) * TAU;
            (w1.sin() * 0.55 + w2.sin() * 0.45) * well_mix * 0.16
        } else {
            0.0
        };

        // 5. Docked hangar ambience: quiet station reactor hum + distant smoothed air bed.
        let (dock_l, dock_r) = if self.s_docked > 0.001 {
            let lfo =
                0.88 + 0.12 * (Self::advance_phase(&mut self.dock_lfo, 0.14, dt_f) * TAU).sin();
            let da = Self::advance_phase(&mut self.dock_phase_a, 48.0, dt_f) * TAU;
            let db = Self::advance_phase(&mut self.dock_phase_b, 96.2, dt_f) * TAU;
            let d_alpha = (dt_f * 140.0 * TAU).min(0.65);
            self.dock_lp_l += (nl - self.dock_lp_l) * d_alpha;
            self.dock_lp_r += (nr - self.dock_lp_r) * d_alpha;
            self.dock_lp2_l += (self.dock_lp_l - self.dock_lp2_l) * d_alpha;
            self.dock_lp2_r += (self.dock_lp_r - self.dock_lp2_r) * d_alpha;

            let hum = (da.sin() * 0.58 + (da * 1.5).sin() * 0.18 + db.sin() * 0.16) * lfo;
            let gain = self.s_docked * 0.11;
            let dl = (hum * 0.90 + self.dock_lp2_l * 0.10) * gain;
            let dr = (hum * 0.90 + self.dock_lp2_r * 0.10) * gain;
            (dl, dr)
        } else {
            (0.0, 0.0)
        };

        let left = (eng_l + boost_l + warp_l + well_sig + dock_l) * self.s_vol;
        let right = (eng_r + boost_r + warp_r + well_sig + dock_r) * self.s_vol;
        Frame::new(left.tanh(), right.tanh())
    }
}

impl Sound for ProceduralFlightSound {
    fn process(&mut self, out: &mut [Frame], dt: f64, _info: &Info) {
        let dt_f = (dt as f32).clamp(1.0 / 192_000.0, 0.05);
        let stopped = self.params.stopped.load(Ordering::Relaxed);
        for frame in out.iter_mut() {
            *frame = self.process_sample(dt_f, stopped);
        }
    }

    fn finished(&self) -> bool {
        self.finished
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn render_peak(
        sound: &mut ProceduralFlightSound,
        samples: usize,
        dt: f32,
        stopped: bool,
    ) -> (f32, f32) {
        let mut peak = 0.0_f32;
        let mut max_delta = 0.0_f32;
        let mut prev = Frame::ZERO;
        for i in 0..samples {
            let f = sound.process_sample(dt, stopped);
            assert!(
                f.left.is_finite() && f.right.is_finite(),
                "non-finite sample at {i}: {f:?}"
            );
            assert!(
                f.left.abs() <= 1.0 && f.right.abs() <= 1.0,
                "clipped sample at {i}: {f:?}"
            );
            peak = peak.max(f.left.abs()).max(f.right.abs());
            if i > 0 {
                let dl = (f.left - prev.left).abs();
                let dr = (f.right - prev.right).abs();
                max_delta = max_delta.max(dl).max(dr);
            }
            prev = f;
        }
        (peak, max_delta)
    }

    #[test]
    fn procedural_flight_renders_all_modes_smoothly_and_stops() {
        let dt = 1.0 / 44_100.0;
        let (data, handle) = ProceduralFlightData::new();
        handle.params.set_volume(0.8);
        let mut sound = ProceduralFlightSound::new(Arc::clone(&data.params));

        // 1. Sublight cruise (Whisper Stealth Drive)
        handle.params.set_state(0.6, 0.0, 0.0, 0.0, 0.0, 0.0);
        let (sublight_peak, _) = render_peak(&mut sound, 22_050, dt, false);
        assert!(
            sublight_peak > 0.012,
            "sublight drive should be audible, got peak={sublight_peak}"
        );

        // 2. Heavy shock-diamond afterburner should rise smoothly above sublight
        handle.params.set_state(1.0, 1.0, 0.0, 0.0, 0.0, 0.0);
        let (boost_peak, boost_delta) = render_peak(&mut sound, 44_100, dt, false);
        assert!(
            boost_peak > sublight_peak,
            "afterburner ({boost_peak}) should exceed sublight ({sublight_peak})"
        );
        assert!(
            boost_delta < 0.35,
            "afterburner transition should stay click-free, got max_delta={boost_delta}"
        );

        // 3. Travel drive charge & warp
        handle.params.set_state(0.4, 0.0, 0.8, 0.0, 0.0, 0.0);
        let (charge_peak, _) = render_peak(&mut sound, 22_050, dt, false);
        assert!(charge_peak > 0.05, "travel charge should be audible");

        handle.params.set_state(0.2, 0.0, 0.0, 1.0, 0.4, 0.0);
        let (warp_peak, _) = render_peak(&mut sound, 22_050, dt, false);
        assert!(warp_peak > 0.08, "travel warp rumble should be audible");

        // 4. Docked hangar ambience
        handle.params.set_state(0.0, 0.0, 0.0, 0.0, 0.0, 1.0);
        let (docked_peak, _) = render_peak(&mut sound, 44_100, dt, false);
        assert!(
            docked_peak > 0.02,
            "docked hangar hum should be audible, got peak={docked_peak}"
        );

        // 5. Stop fades cleanly to finished
        handle.params.stop();
        let _ = render_peak(&mut sound, 44_100, dt, true);
        assert!(sound.finished(), "flight sound should finish after stop()");
    }

    #[test]
    fn procedural_flight_hull_timbre_shifts_engine_pitch() {
        let dt = 1.0 / 44_100.0;
        let band_energy = |timbre: f32, probe_hz: f32| -> f32 {
            let (data, handle) = ProceduralFlightData::new();
            handle.params.set_volume(0.8);
            handle.params.set_timbre(timbre);
            handle.params.set_state(0.5, 0.0, 0.0, 0.0, 0.0, 0.0);
            let mut sound = ProceduralFlightSound::new(Arc::clone(&data.params));
            // Let smoothers settle
            for _ in 0..44_100 {
                let _ = sound.process_sample(dt, false);
            }
            let (mut re, mut im) = (0.0_f32, 0.0_f32);
            let window = 44_100;
            for i in 0..window {
                let f = sound.process_sample(dt, false);
                assert!(f.left.is_finite() && f.right.is_finite());
                let angle = TAU * probe_hz * (i as f32) * dt;
                re += f.left * angle.cos();
                im += f.left * angle.sin();
            }
            (re * re + im * im).sqrt() / (window as f32)
        };

        // At flight=0.5, base sub_hz = 59 Hz; S-class (0.0) -> 73.16 Hz, C-class (1.0) -> 42.48 Hz.
        let small_hi = band_energy(0.0, 73.16);
        let small_lo = band_energy(0.0, 42.48);
        let cap_hi = band_energy(1.0, 73.16);
        let cap_lo = band_energy(1.0, 42.48);
        assert!(
            small_hi > small_lo * 2.0,
            "S-class (timbre=0.0) should peak near 73.16 Hz (hi={small_hi}, lo={small_lo})"
        );
        assert!(
            cap_lo > cap_hi * 2.0,
            "C-class (timbre=1.0) should peak near 42.48 Hz (lo={cap_lo}, hi={cap_hi})"
        );
    }

    #[test]
    fn procedural_flight_sublight_is_subtle_and_low_fatigue() {
        let dt = 1.0 / 44_100.0;
        let (data, handle) = ProceduralFlightData::new();
        handle.params.set_volume(0.8);
        handle.params.set_timbre(0.35);
        handle.params.set_state(0.7, 0.0, 0.0, 0.0, 0.0, 0.0);
        let mut sound = ProceduralFlightSound::new(Arc::clone(&data.params));
        // Let smoothers settle
        for _ in 0..44_100 {
            let _ = sound.process_sample(dt, false);
        }

        let (peak, max_delta) = render_peak(&mut sound, 22_050, dt, false);
        assert!(
            peak > 0.015 && peak < 0.12,
            "sublight cruise should be whisper-subtle, got peak={peak}"
        );
        // Low sample-to-sample derivative confirms 3-pole rolloff removes broadband fan hiss
        assert!(
            max_delta < 0.025,
            "sublight cruise should stay smooth without fan hiss, got max_delta={max_delta}"
        );
    }
}
