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

/// Continuous zero-allocation flight synthesizer: blends sublight engine hum,
/// boost thruster roar, travel drive charge/warp harmonic rumble, gravity well
/// undertone, and docked mechanical hangar ambience.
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
    // Oscillator phases (0..1)
    eng_phase_a: f32,
    eng_phase_b: f32,
    eng_lfo: f32,
    boost_phase: f32,
    warp_phase_a: f32,
    warp_phase_b: f32,
    warp_lfo: f32,
    well_phase_a: f32,
    well_phase_b: f32,
    dock_phase_a: f32,
    dock_phase_b: f32,
    dock_lfo: f32,
    // Cascaded 2-pole low-pass filter states (steep 12 dB/oct rolloff eliminates fan hiss)
    eng_lp_l: f32,
    eng_lp_r: f32,
    eng_lp2_l: f32,
    eng_lp2_r: f32,
    boost_lp_l: f32,
    boost_lp_r: f32,
    boost_lp2_l: f32,
    boost_lp2_r: f32,
    warp_lp_l: f32,
    warp_lp_r: f32,
    warp_lp2_l: f32,
    warp_lp2_r: f32,
    dock_lp_l: f32,
    dock_lp_r: f32,
    dock_lp2_l: f32,
    dock_lp2_r: f32,
    // Stereo xorshift PRNGs
    rng_l: u32,
    rng_r: u32,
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
            eng_phase_a: 0.0,
            eng_phase_b: 0.0,
            eng_lfo: 0.0,
            boost_phase: 0.0,
            warp_phase_a: 0.0,
            warp_phase_b: 0.0,
            warp_lfo: 0.0,
            well_phase_a: 0.0,
            well_phase_b: 0.0,
            dock_phase_a: 0.0,
            dock_phase_b: 0.0,
            dock_lfo: 0.0,
            eng_lp_l: 0.0,
            eng_lp_r: 0.0,
            eng_lp2_l: 0.0,
            eng_lp2_r: 0.0,
            boost_lp_l: 0.0,
            boost_lp_r: 0.0,
            boost_lp2_l: 0.0,
            boost_lp2_r: 0.0,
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
            finished: false,
        }
    }

    #[inline]
    fn white_l(&mut self) -> f32 {
        let mut x = self.rng_l;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.rng_l = if x == 0 { 1 } else { x };
        (self.rng_l as f32) / (u32::MAX as f32) * 2.0 - 1.0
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
        let k_fast = 1.0 - (-8.0 * dt_f).exp();
        let k_slow = 1.0 - (-3.5 * dt_f).exp();

        self.s_vol += (target_vol - self.s_vol) * k_vol;
        self.s_flight += (target_flight - self.s_flight) * k_fast;
        self.s_boost += (target_boost - self.s_boost) * k_fast;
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

        let nl = self.white_l();
        let nr = self.white_r();
        let space_mix = (1.0 - self.s_docked).clamp(0.0, 1.0);

        // 1. Sublight ion/plasma drive: understated harmonic reactor purr with subtle
        //    FM plasma shimmer and slow organic breathing — no broadband fan hiss.
        //    Shaped by hull-class timbre (0 = light/high S-class, 1 = deep/heavy C-class).
        let timbre_pitch = 1.24 - 0.52 * self.s_timbre;
        let timbre_cut = 1.15 - 0.35 * self.s_timbre;
        let eng_hz = (52.0 + 56.0 * self.s_flight + 16.0 * self.s_boost) * timbre_pitch;
        let pa = Self::advance_phase(&mut self.eng_phase_a, eng_hz, dt_f) * TAU;
        let pb = Self::advance_phase(&mut self.eng_phase_b, eng_hz * 1.0035, dt_f) * TAU;
        let eng_lfo =
            (Self::advance_phase(&mut self.eng_lfo, 0.24 + 0.32 * self.s_flight, dt_f) * TAU).sin();

        // Deeply rolled-off 2-pole sub-air floor (only a faint warmth under acceleration)
        let eng_cut = (85.0 + 135.0 * self.s_flight) * timbre_cut;
        let eng_alpha = (dt_f * eng_cut * TAU).min(0.65);
        self.eng_lp_l += (nl - self.eng_lp_l) * eng_alpha;
        self.eng_lp_r += (nr - self.eng_lp_r) * eng_alpha;
        self.eng_lp2_l += (self.eng_lp_l - self.eng_lp2_l) * eng_alpha;
        self.eng_lp2_r += (self.eng_lp_r - self.eng_lp2_r) * eng_alpha;

        // Gentle FM plasma sheen + harmonic fifth/octave resonance
        let fm_depth = 0.08 + 0.14 * self.s_flight + 0.04 * eng_lfo;
        let sub_weight = 0.18 * self.s_timbre;
        let shimmer = (0.10 + 0.12 * self.s_flight) * (0.85 + 0.15 * eng_lfo);
        let eng_tone_l = (pa + fm_depth * (pa * 2.0).sin()).sin() * 0.60
            + (pa * 1.5).sin() * shimmer
            + (pa * 2.0).sin() * (0.12 + 0.06 * self.s_flight)
            + (pa * 0.5).sin() * sub_weight;
        let eng_tone_r = (pb + fm_depth * (pb * 2.0).sin()).sin() * 0.60
            + (pb * 1.5).sin() * shimmer
            + (pb * 2.0).sin() * (0.12 + 0.06 * self.s_flight)
            + (pb * 0.5).sin() * sub_weight;

        let flight_curve = self.s_flight * self.s_flight.sqrt().sqrt(); // s_flight^1.25
        let eng_gain = (0.045 + 0.130 * flight_curve) * space_mix;
        let sub_air_mix = 0.05 * self.s_flight;
        let eng_l = (eng_tone_l * 0.95 + self.eng_lp2_l * sub_air_mix) * eng_gain;
        let eng_r = (eng_tone_r * 0.95 + self.eng_lp2_r * sub_air_mix) * eng_gain;

        // 2. Boost plasma surge: warm harmonic overdrive + deeply smoothed low-mid thrust.
        let boost_mix = self.s_boost * space_mix;
        let (boost_l, boost_r) = if boost_mix > 0.001 {
            let b_hz = (78.0 + 54.0 * self.s_boost) * timbre_pitch;
            let bp = Self::advance_phase(&mut self.boost_phase, b_hz, dt_f) * TAU;
            let plasma_fm = (bp + 0.35 * (bp * 1.5).sin()).sin();
            let surge = ((plasma_fm * 0.72
                + (bp * 1.5).sin() * 0.28
                + (bp * 2.0).sin() * 0.22
                + (bp * 0.5).sin() * 0.20)
                * 1.25)
                .tanh();
            let b_cut = 160.0 + 360.0 * self.s_boost;
            let b_alpha = (dt_f * b_cut * TAU).min(0.65);
            self.boost_lp_l += (nl - self.boost_lp_l) * b_alpha;
            self.boost_lp_r += (nr - self.boost_lp_r) * b_alpha;
            self.boost_lp2_l += (self.boost_lp_l - self.boost_lp2_l) * b_alpha;
            self.boost_lp2_r += (self.boost_lp_r - self.boost_lp2_r) * b_alpha;
            let bl = (surge * 0.78 + self.boost_lp2_l * 0.22) * boost_mix * 0.24;
            let br = (surge * 0.78 + self.boost_lp2_r * 0.22) * boost_mix * 0.24;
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

        // 1. Sublight cruise
        handle.params.set_state(0.6, 0.0, 0.0, 0.0, 0.0, 0.0);
        let (sublight_peak, _) = render_peak(&mut sound, 22_050, dt, false);
        assert!(
            sublight_peak > 0.05,
            "sublight hum should be audible, got peak={sublight_peak}"
        );

        // 2. Boost roar should rise smoothly above sublight
        handle.params.set_state(1.0, 1.0, 0.0, 0.0, 0.0, 0.0);
        let (boost_peak, boost_delta) = render_peak(&mut sound, 22_050, dt, false);
        assert!(
            boost_peak > sublight_peak,
            "boost roar ({boost_peak}) should exceed sublight ({sublight_peak})"
        );
        assert!(
            boost_delta < 0.35,
            "boost transition should stay click-free, got max_delta={boost_delta}"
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

        // At flight=0.5, base eng_hz = 80 Hz; S-class (0.0) -> 99.2 Hz, C-class (1.0) -> 57.6 Hz.
        let small_hi = band_energy(0.0, 99.2);
        let small_lo = band_energy(0.0, 57.6);
        let cap_hi = band_energy(1.0, 99.2);
        let cap_lo = band_energy(1.0, 57.6);
        assert!(
            small_hi > small_lo * 3.0,
            "S-class (timbre=0.0) should peak near 99.2 Hz (hi={small_hi}, lo={small_lo})"
        );
        assert!(
            cap_lo > cap_hi * 3.0,
            "C-class (timbre=1.0) should peak near 57.6 Hz (lo={cap_lo}, hi={cap_hi})"
        );
    }

    #[test]
    fn procedural_flight_sublight_is_subtle_and_tonal() {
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
            peak > 0.05 && peak < 0.22,
            "sublight cruise should be subtle and unobtrusive, got peak={peak}"
        );
        // Low sample-to-sample derivative confirms absence of broadband high-frequency fan hiss
        assert!(
            max_delta < 0.025,
            "sublight cruise should be smooth/tonal without fan hiss, got max_delta={max_delta}"
        );
    }
}
