//! Always-on timings of the scripts' scopes, cheap enough to leave running.
//!
//! The scripts give each scope name a slot number (`Shared.Tools.LuaTimers`)
//! and bracket the work with `begin(slot)` / `stop()`: no string crosses the
//! boundary and nothing is allocated per call (`TimeStamp.Now` makes a managed
//! object each time). `end_frame` once a frame adds each slot's time this
//! frame to the window; every `window` seconds the window becomes what the
//! getters report (per-frame mean and worst frame, calls a frame) and starts
//! again. Scopes nest: a slot's time includes the scopes inside it.
//!
//! The full profiler (`Profiler`, F10) records the same scopes as a trace
//! when it is on; this is the always-on summary.

use std::time::Instant;

#[derive(Clone, Copy, Default)]
struct Slot {
    /// This frame, so far
    frame_ms: f64,
    frame_calls: u32,
    /// The window being gathered
    sum_ms: f64,
    max_ms: f64,
    calls: u64,
    /// The last finished window
    mean_ms: f64,
    worst_ms: f64,
    calls_per_frame: f64,
}

pub struct ScopeTimers {
    slots: Vec<Slot>,
    open: Vec<(u32, Instant)>,
    window_start: Instant,
    window: f64,
    frames: u32,
    reported_frames: u32,
    reported_frame_ms: f64,
    frame_start: Instant,
    frame_sum_ms: f64,
    reports: u64,
}

impl Default for ScopeTimers {
    fn default() -> Self {
        let now = Instant::now();
        Self {
            slots: Vec::new(),
            open: Vec::new(),
            window_start: now,
            window: 1.0,
            frames: 0,
            reported_frames: 0,
            reported_frame_ms: 0.0,
            frame_start: now,
            frame_sum_ms: 0.0,
            reports: 0,
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl ScopeTimers {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// How many seconds each report covers (default 1).
    pub fn set_window(&mut self, seconds: f64) {
        if seconds.is_finite() && seconds > 0.0 {
            self.window = seconds;
        }
    }

    /// Starts timing the scope in `slot`.
    pub fn begin(&mut self, slot: u32) {
        let i = slot as usize;
        if i >= self.slots.len() {
            self.slots.resize(i + 1, Slot::default());
        }
        self.open.push((slot, Instant::now()));
    }

    /// Stops the scope begun last (`stop`: `end` is a Lua keyword). Returns false when none was open.
    pub fn stop(&mut self) -> bool {
        let Some((slot, at)) = self.open.pop() else {
            return false;
        };
        let ms = at.elapsed().as_secs_f64() * 1000.0;
        let s = &mut self.slots[slot as usize];
        s.frame_ms += ms;
        s.frame_calls += 1;
        true
    }

    /// Closes the frame. Scopes still open (an error skipped their end) are
    /// dropped. Returns true when a new report is ready.
    pub fn end_frame(&mut self) -> bool {
        self.open.clear();
        let now = Instant::now();
        self.frame_sum_ms += now.duration_since(self.frame_start).as_secs_f64() * 1000.0;
        self.frame_start = now;
        self.frames += 1;
        for s in &mut self.slots {
            s.sum_ms += s.frame_ms;
            s.max_ms = s.max_ms.max(s.frame_ms);
            s.calls += s.frame_calls as u64;
            s.frame_ms = 0.0;
            s.frame_calls = 0;
        }
        if now.duration_since(self.window_start).as_secs_f64() < self.window {
            return false;
        }
        let frames = self.frames.max(1) as f64;
        for s in &mut self.slots {
            s.mean_ms = s.sum_ms / frames;
            s.worst_ms = s.max_ms;
            s.calls_per_frame = s.calls as f64 / frames;
            s.sum_ms = 0.0;
            s.max_ms = 0.0;
            s.calls = 0;
        }
        self.reported_frames = self.frames;
        self.reported_frame_ms = self.frame_sum_ms / frames;
        self.frames = 0;
        self.frame_sum_ms = 0.0;
        self.window_start = now;
        self.reports += 1;
        true
    }

    /// How many reports there have been.
    pub fn get_reports(&self) -> u64 {
        self.reports
    }

    /// Frames in the last report.
    pub fn get_frames(&self) -> u32 {
        self.reported_frames
    }

    /// The mean whole-frame time over the last report, in ms.
    pub fn get_frame_ms(&self) -> f64 {
        self.reported_frame_ms
    }

    /// Slots seen so far (the highest slot begun, plus one).
    pub fn get_slot_count(&self) -> u32 {
        self.slots.len() as u32
    }

    /// The slot's mean time a frame over the last report, in ms.
    pub fn get_mean_ms(&self, slot: u32) -> f64 {
        self.slots.get(slot as usize).map_or(0.0, |s| s.mean_ms)
    }

    /// The slot's worst frame over the last report, in ms.
    pub fn get_worst_ms(&self, slot: u32) -> f64 {
        self.slots.get(slot as usize).map_or(0.0, |s| s.worst_ms)
    }

    /// How many times a frame the slot ran, on average, over the last report.
    pub fn get_calls(&self, slot: u32) -> f64 {
        self.slots
            .get(slot as usize)
            .map_or(0.0, |s| s.calls_per_frame)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nested_scopes_and_a_window() {
        let mut t = ScopeTimers::new();
        t.set_window(1e-9);
        t.begin(2);
        t.begin(0);
        std::thread::sleep(std::time::Duration::from_millis(2));
        assert!(t.stop());
        assert!(t.stop());
        assert!(!t.stop());
        assert!(t.end_frame());
        assert_eq!(t.get_slot_count(), 3);
        assert!(t.get_mean_ms(0) >= 2.0);
        assert!(t.get_mean_ms(2) >= t.get_mean_ms(0));
        assert_eq!(t.get_calls(2), 1.0);
        assert_eq!(t.get_mean_ms(1), 0.0);
        assert_eq!(t.get_mean_ms(9), 0.0);
    }

    #[test]
    fn an_unclosed_scope_is_dropped_at_the_frame_end() {
        let mut t = ScopeTimers::new();
        t.begin(0);
        t.end_frame();
        assert!(!t.stop());
    }
}
