//! Shots in flight, stepped as one batch.
//!
//! A field holds every shot of a fight in flat arrays: where it is, its velocity, how long it has
//! left, who fired it, what it homes on. Each frame the caller lists the contacts shots can hit
//! (`addContact`, after `clearContacts`), then `step` moves every shot, steers the guided ones
//! toward their target, sweeps each step against the contacts and reports what happened as events:
//! a shot that reached a contact (`HIT`, the closest along its step) or ran out of time (`EXPIRED`).
//!
//! The field decides nothing about damage: a hit is reported and the shot flies on until the caller
//! removes it, so a hit the caller rejects (a shield that lets the shot through) needs no undo. An
//! expired shot is reported every step until it is removed.
//!
//! A slot is reused once its shot is removed. Something that keeps a shot by its slot (an entity that
//! stands for a missile, `FieldBodyComponent`) keeps the slot's generation with it: a handle is the
//! pair, and `isCurrent` tells whether the shot it named is still there or the slot now holds another.
//!
//! The sweep is in each contact's own frame: the contact moved during the step too, so the step
//! starts where the shot was relative to where the contact was then. A shot never hits the entity
//! that fired it or that entity's ship, nor a contact that ship owns (a missile it launched, which is a
//! contact itself). A guided shot hits its own target within its proximity
//! radius, if that is wider than the target.

use glam::{DVec3, Vec3};

use crate::math::Position;

const EPSILON: f64 = 1e-6;

/// Event kinds (`getEventKind`).
pub const SHOT_HIT: u32 = 1;
pub const SHOT_EXPIRED: u32 = 2;

#[derive(Clone, Copy, Default)]
struct Guide {
    on: bool,
    turn_rate: f64,
    accel: f64,
    /// 0: none (the speed may grow by `accel` a step, at least a tenth of a second's worth).
    max_speed: f64,
    lead: f64,
    /// The least of the lead, however near the target is.
    least_lead: f64,
    /// Seconds of steering left; negative: unlimited.
    fuel: f64,
}

#[derive(Clone, Copy)]
struct Contact {
    id: u64,
    /// The ship it belongs to (a missile's launcher), whose shots pass it; 0 for none.
    owner: u64,
    pos: DVec3,
    vel: DVec3,
    radius: f64,
    alive: bool,
}

#[derive(Clone, Copy)]
struct Event {
    slot: u32,
    kind: u32,
    contact: u64,
    at: DVec3,
    from: DVec3,
    to: DVec3,
}

#[derive(Default)]
pub struct ShotField {
    live: Vec<bool>,
    pos: Vec<DVec3>,
    vel: Vec<DVec3>,
    life: Vec<f64>,
    flown: Vec<f64>,
    source: Vec<u64>,
    source_ship: Vec<u64>,
    target: Vec<u64>,
    proximity: Vec<f64>,
    guide: Vec<Guide>,
    /// Each slot's generation: counted up when its shot is removed, never 0.
    generation: Vec<u32>,
    free: Vec<u32>,
    contacts: Vec<Contact>,
    events: Vec<Event>,
}

impl ShotField {
    fn contact_index(&self, id: u64) -> Option<usize> {
        self.contacts.iter().position(|c| c.id == id)
    }

    /// Steers a guided shot at `slot` toward its target's lead point, from `from`.
    fn steer(&mut self, s: usize, from: DVec3, dt: f64) {
        let g = self.guide[s];
        if !g.on || g.fuel == 0.0 || self.target[s] == 0 {
            return;
        }
        let Some(ci) = self.contact_index(self.target[s]) else {
            // The target is gone: the shot flies straight on.
            self.target[s] = 0;
            return;
        };
        let c = self.contacts[ci];
        let v = self.vel[s];
        let speed = v.length();
        // No further ahead than the time left to fly: near a fast target it would pass in front of it. The
        // contact already stands where it is at the end of this step, the shot where it starts it.
        let lead = if speed > 0.0 {
            g.lead
                .min(((c.pos - from).length() / speed - dt).max(g.least_lead))
        } else {
            g.lead
        };
        let desired = (c.pos + c.vel * lead - from).normalize_or(DVec3::NEG_Z);
        let current = v.normalize_or(DVec3::NEG_Z);
        let dir = rotate_toward(current, desired, g.turn_rate * dt);
        let max_speed = if g.max_speed > 0.0 {
            g.max_speed
        } else {
            speed + g.accel * dt.max(0.1)
        };
        self.vel[s] = dir * max_speed.min(speed + g.accel * dt);
        if g.fuel > 0.0 {
            self.guide[s].fuel = (g.fuel - dt).max(0.0);
        }
    }

    /// The closest contact the step `from`..`to` of the shot at `s` reaches: its index, `t` along
    /// the step and where on the step it is reached.
    fn sweep(&self, s: usize, from: DVec3, to: DVec3, dt: f64) -> Option<(usize, DVec3)> {
        let step = to - from;
        let mut best: Option<(usize, DVec3)> = None;
        let mut best_t = f64::INFINITY;
        for (i, c) in self.contacts.iter().enumerate() {
            if !c.alive
                || c.id == self.source[s]
                || c.id == self.source_ship[s]
                || (c.owner != 0 && c.owner == self.source_ship[s])
            {
                continue;
            }
            let mut radius = c.radius;
            if self.target[s] == c.id && self.proximity[s] > radius {
                radius = self.proximity[s];
            }
            if radius <= 0.0 {
                continue;
            }
            // The step relative to the contact: from start + its motion this step, to the end.
            let m = c.vel * dt;
            let r0 = from + m;
            let rd = step - m;
            let len2 = rd.length_squared();
            let rel = c.pos - r0;
            let t = if len2 > 0.0 {
                (rel.dot(rd) / len2).clamp(0.0, 1.0)
            } else {
                0.0
            };
            if (rd * t - rel).length_squared() > radius * radius {
                continue;
            }
            if let Some(t) = segment_sphere(r0, rd, c.pos, radius)
                && t < best_t
            {
                best_t = t;
                best = Some((i, r0 + rd * t));
            }
        }
        best
    }
}

/// The first `t` in 0..1 at which `start + d * t` is on the sphere (0 if it starts inside).
fn segment_sphere(start: DVec3, d: DVec3, center: DVec3, radius: f64) -> Option<f64> {
    let f = start - center;
    let c = f.length_squared() - radius * radius;
    if c <= 0.0 {
        return Some(0.0);
    }
    let a = d.length_squared();
    if a < EPSILON {
        return None;
    }
    let b = 2.0 * f.dot(d);
    let disc = b * b - 4.0 * a * c;
    if disc < 0.0 {
        return None;
    }
    let root = disc.sqrt();
    [(-b - root) / (2.0 * a), (-b + root) / (2.0 * a)]
        .into_iter()
        .filter(|t| (0.0..=1.0).contains(t))
        .reduce(f64::min)
}

/// `current` turned toward `desired` by at most `max_angle` radians (both unit length).
fn rotate_toward(current: DVec3, desired: DVec3, max_angle: f64) -> DVec3 {
    let max_angle = max_angle.max(0.0);
    let angle = current.dot(desired).clamp(-1.0, 1.0).acos();
    if angle <= max_angle || angle < EPSILON {
        return desired;
    }
    let axis = current.cross(desired);
    let axis = if axis.length() < EPSILON {
        let basis = if current.x.abs() < 0.8 {
            DVec3::X
        } else {
            DVec3::Y
        };
        current.cross(basis).normalize()
    } else {
        axis.normalize()
    };
    (current * max_angle.cos() + axis.cross(current) * max_angle.sin()).normalize()
}

#[luajit_ffi_gen::luajit_ffi]
impl ShotField {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Adds a shot: where it is, its velocity, seconds it lives, the entity that fired it and that
    /// entity's ship (never hit; 0 for none), its target (0 for none) and its proximity radius
    /// against it (0 for none). Returns its slot.
    #[bind(name = "Add")]
    #[allow(clippy::too_many_arguments)]
    pub fn add(
        &mut self,
        x: f64,
        y: f64,
        z: f64,
        vx: f64,
        vy: f64,
        vz: f64,
        lifetime: f64,
        source: u64,
        source_ship: u64,
        target: u64,
        proximity: f64,
    ) -> u32 {
        let slot = match self.free.pop() {
            Some(s) => s as usize,
            None => {
                self.live.push(false);
                self.pos.push(DVec3::ZERO);
                self.vel.push(DVec3::ZERO);
                self.life.push(0.0);
                self.flown.push(0.0);
                self.source.push(0);
                self.source_ship.push(0);
                self.target.push(0);
                self.proximity.push(0.0);
                self.guide.push(Guide::default());
                self.generation.push(1);
                self.live.len() - 1
            }
        };
        self.live[slot] = true;
        self.pos[slot] = DVec3::new(x, y, z);
        self.vel[slot] = DVec3::new(vx, vy, vz);
        self.life[slot] = lifetime;
        self.flown[slot] = 0.0;
        self.source[slot] = source;
        self.source_ship[slot] = source_ship;
        self.target[slot] = target;
        self.proximity[slot] = proximity;
        self.guide[slot] = Guide::default();
        slot as u32
    }

    /// Makes the shot at `slot` guided: it turns toward its target's place `lead` seconds ahead (or
    /// when it gets there, if that is sooner, but at least `least_lead`) at up to `turn_rate`
    /// radians a second, speeding up by `accel` up to `max_speed` (0: no limit), for `fuel` seconds
    /// (negative: as long as it flies).
    #[bind(name = "SetGuidance")]
    pub fn set_guidance(
        &mut self,
        slot: u32,
        turn_rate: f64,
        accel: f64,
        max_speed: f64,
        lead: f64,
        least_lead: f64,
        fuel: f64,
    ) {
        if let Some(g) = self.guide.get_mut(slot as usize) {
            *g = Guide {
                on: true,
                turn_rate,
                accel,
                max_speed,
                lead,
                least_lead,
                fuel,
            };
        }
    }

    /// Removes the shot at `slot`; its slot is reused, under the next generation.
    #[bind(name = "Remove")]
    pub fn remove(&mut self, slot: u32) {
        let s = slot as usize;
        if self.live.get(s).copied().unwrap_or(false) {
            self.live[s] = false;
            self.generation[s] = self.generation[s].wrapping_add(1).max(1);
            self.free.push(slot);
        }
    }

    /// The generation of the shot at `slot` (0 for a slot the field never had): with the slot, a
    /// handle to this shot alone.
    pub fn get_generation(&self, slot: u32) -> u32 {
        self.generation.get(slot as usize).copied().unwrap_or(0)
    }

    /// Whether the handle `slot`, `generation` still names a shot in flight (not one removed, its
    /// slot empty or holding another).
    pub fn is_current(&self, slot: u32, generation: u32) -> bool {
        let s = slot as usize;
        generation != 0
            && self.live.get(s).copied().unwrap_or(false)
            && self.generation[s] == generation
    }

    /// Live shots.
    pub fn get_count(&self) -> u32 {
        (self.live.len() - self.free.len()) as u32
    }

    #[bind(name = "ClearContacts")]
    pub fn clear_contacts(&mut self) {
        self.contacts.clear();
    }

    /// A contact shots can hit this step: its id, where it is, its velocity, its radius, whether it
    /// can still be hit (`alive`) and the ship it belongs to, whose shots pass it (0 for none).
    #[bind(name = "AddContact")]
    #[allow(clippy::too_many_arguments)]
    pub fn add_contact(
        &mut self,
        id: u64,
        x: f64,
        y: f64,
        z: f64,
        vx: f64,
        vy: f64,
        vz: f64,
        radius: f64,
        alive: bool,
        owner: u64,
    ) {
        self.contacts.push(Contact {
            id,
            owner,
            pos: DVec3::new(x, y, z),
            vel: DVec3::new(vx, vy, vz),
            radius,
            alive,
        });
    }

    /// Steps every shot `dt` seconds (see the module docs). Returns the number of events.
    #[bind(name = "Step")]
    pub fn step(&mut self, dt: f64) -> u32 {
        self.events.clear();
        if dt <= 0.0 {
            return 0;
        }
        for s in 0..self.live.len() {
            if !self.live[s] {
                continue;
            }
            let from = self.pos[s];
            self.steer(s, from, dt);
            let to = from + self.vel[s] * dt;
            self.pos[s] = to;
            self.flown[s] += (to - from).length();
            self.life[s] -= dt;
            if let Some((ci, at)) = self.sweep(s, from, to, dt) {
                self.events.push(Event {
                    slot: s as u32,
                    kind: SHOT_HIT,
                    contact: self.contacts[ci].id,
                    at,
                    from,
                    to,
                });
            } else if self.life[s] <= 0.0 {
                self.events.push(Event {
                    slot: s as u32,
                    kind: SHOT_EXPIRED,
                    contact: 0,
                    at: to,
                    from,
                    to,
                });
            }
        }
        self.events.len() as u32
    }

    /// The shot event `i` (0-based) of the last step is about.
    pub fn get_event_slot(&self, i: u32) -> u32 {
        self.events.get(i as usize).map_or(0, |e| e.slot)
    }

    /// `SHOT_HIT` (1) or `SHOT_EXPIRED` (2).
    pub fn get_event_kind(&self, i: u32) -> u32 {
        self.events.get(i as usize).map_or(0, |e| e.kind)
    }

    /// The contact a hit reached (0 for an expiry).
    pub fn get_event_contact(&self, i: u32) -> u64 {
        self.events.get(i as usize).map_or(0, |e| e.contact)
    }

    /// Where the hit is on the shot's step (relative to where the contact is now).
    #[bind(out_param = true)]
    pub fn get_event_at(&self, i: u32) -> Position {
        Position::from_dvec(self.events.get(i as usize).map_or(DVec3::ZERO, |e| e.at))
    }

    /// Where the shot's step began.
    #[bind(out_param = true)]
    pub fn get_event_from(&self, i: u32) -> Position {
        Position::from_dvec(self.events.get(i as usize).map_or(DVec3::ZERO, |e| e.from))
    }

    /// Where the shot's step ended.
    #[bind(out_param = true)]
    pub fn get_event_to(&self, i: u32) -> Position {
        Position::from_dvec(self.events.get(i as usize).map_or(DVec3::ZERO, |e| e.to))
    }

    /// Where the shot at `slot` is.
    #[bind(out_param = true)]
    pub fn get_pos(&self, slot: u32) -> Position {
        Position::from_dvec(self.pos.get(slot as usize).copied().unwrap_or(DVec3::ZERO))
    }

    /// Moves the shot at `slot` to `x, y, z` (where it struck).
    #[bind(name = "SetPos")]
    pub fn set_pos(&mut self, slot: u32, x: f64, y: f64, z: f64) {
        if let Some(p) = self.pos.get_mut(slot as usize) {
            *p = DVec3::new(x, y, z);
        }
    }

    /// The velocity of the shot at `slot`.
    #[bind(out_param = true)]
    pub fn get_velocity(&self, slot: u32) -> Vec3 {
        self.vel
            .get(slot as usize)
            .map_or(Vec3::ZERO, |v| v.as_vec3())
    }

    /// How far the shot at `slot` has flown.
    pub fn get_flown(&self, slot: u32) -> f64 {
        self.flown.get(slot as usize).copied().unwrap_or(0.0)
    }

    /// Whether the guided shot at `slot` still steers (it has a target and fuel).
    pub fn is_steering(&self, slot: u32) -> bool {
        let s = slot as usize;
        s < self.guide.len() && self.guide[s].on && self.guide[s].fuel != 0.0 && self.target[s] != 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field_with_rock(x: f64, radius: f64) -> ShotField {
        let mut f = ShotField::new();
        f.add_contact(7, x, 0.0, 0.0, 0.0, 0.0, 0.0, radius, true, 0);
        f
    }

    #[test]
    fn a_shot_hits_the_contact_in_its_way_where_it_meets_it() {
        let mut f = field_with_rock(10.0, 1.0);
        let s = f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        assert_eq!(f.step(0.1), 1);
        assert_eq!(f.get_event_kind(0), SHOT_HIT);
        assert_eq!(f.get_event_slot(0), s);
        assert_eq!(f.get_event_contact(0), 7);
        assert!((f.get_event_at(0).v.x - 9.0).abs() < 1e-9);
        assert!((f.get_flown(s) - 10.0).abs() < 1e-9);
    }

    #[test]
    fn a_shot_passes_its_own_ship_and_dead_contacts() {
        let mut f = field_with_rock(10.0, 1.0);
        f.add_contact(8, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, false, 0);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 7, 0, 0.0);
        assert_eq!(f.step(0.1), 0);
    }

    #[test]
    fn a_shot_passes_the_contacts_its_own_ship_owns() {
        // A missile (contact 8) launched by ship 2: that ship's shots pass it, others' hit it.
        let mut f = ShotField::new();
        f.add_contact(8, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, true, 2);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        assert_eq!(f.step(0.1), 0);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 3, 4, 0, 0.0);
        assert_eq!(f.step(0.1), 1);
        assert_eq!(f.get_event_contact(0), 8);
    }

    #[test]
    fn a_crossing_contact_is_swept_in_its_own_frame() {
        // The contact (given where it is after the step) crossed into the shot's line during the
        // step: against where it was at the start the shot misses; relative to it, it strikes.
        let mut f = ShotField::new();
        f.add_contact(7, 10.0, 0.0, 5.0, 0.0, 0.0, 50.0, 1.0, true, 0);
        f.add(0.0, 0.0, 5.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        assert_eq!(f.step(0.1), 1);
        assert_eq!(f.get_event_kind(0), SHOT_HIT);
    }

    #[test]
    fn a_shot_expires_and_is_reported_until_removed() {
        let mut f = ShotField::new();
        let s = f.add(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.15, 1, 2, 0, 0.0);
        assert_eq!(f.step(0.1), 0);
        assert_eq!(f.step(0.1), 1);
        assert_eq!(f.get_event_kind(0), SHOT_EXPIRED);
        assert_eq!(f.step(0.1), 1);
        f.remove(s);
        assert_eq!(f.step(0.1), 0);
        assert_eq!(f.get_count(), 0);
        // Its slot is reused.
        assert_eq!(f.add(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1, 2, 0, 0.0), s);
    }

    #[test]
    fn a_handle_goes_stale_when_its_shot_is_removed() {
        let mut f = ShotField::new();
        let s = f.add(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        let g = f.get_generation(s);
        assert!(g != 0 && f.is_current(s, g));
        f.remove(s);
        assert!(!f.is_current(s, g));
        // The slot is reused for another shot, under another generation.
        let t = f.add(5.0, 0.0, 0.0, 1.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        assert_eq!(t, s);
        assert!(!f.is_current(s, g));
        assert!(f.is_current(t, f.get_generation(t)));
        assert!(!f.is_current(s, 0) && !f.is_current(99, 1));
        assert_eq!(f.get_generation(99), 0);
    }

    #[test]
    fn a_guided_shot_turns_toward_its_target_at_its_rate() {
        let mut f = ShotField::new();
        f.add_contact(7, 0.0, 1000.0, 0.0, 0.0, 0.0, 0.0, 1.0, true, 0);
        let s = f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 30.0, 1, 2, 7, 0.0);
        f.set_guidance(s, std::f64::consts::FRAC_PI_4, 0.0, 0.0, 0.0, 0.0, -1.0);
        f.step(1.0);
        let v = f.get_velocity(s);
        // 45 degrees of the 90 to the target, at the same speed.
        assert!((v.x - v.y).abs() < 1e-3 && (v.length() - 100.0).abs() < 1e-3);
        assert!(f.is_steering(s));
        // A target that is gone stops the steering.
        f.clear_contacts();
        f.step(1.0);
        assert!(!f.is_steering(s));
    }

    /// Whether a missile meets a target 20 in radius that crosses its way at 400 a second.
    fn meets_a_crosser(rate: f64, least_lead: f64) -> bool {
        let (dt, speed) = (1.0 / rate, 400.0);
        let mut f = ShotField::new();
        let s = f.add(0.0, 0.0, 0.0, 16_000.0, 0.0, 0.0, 4.0, 1, 2, 7, 0.0);
        f.set_guidance(s, 1.0, 34_000.0, 37_000.0, 0.35, least_lead, 4.0);
        (1..=(2.0 * rate) as i32).any(|i| {
            f.clear_contacts();
            let y = speed * dt * f64::from(i);
            f.add_contact(7, 20_000.0, y, 0.0, 0.0, speed, 0.0, 20.0, true, 0);
            f.step(dt) == 1
        })
    }

    #[test]
    fn a_guided_shot_meets_a_small_fast_target_crossing_its_way() {
        for rate in [15.0, 20.0, 60.0, 240.0] {
            assert!(meets_a_crosser(rate, 0.0), "at {rate} steps a second");
            // Always looking the whole lead ahead, it passes in front of it.
            assert!(!meets_a_crosser(rate, 0.35), "at {rate} steps a second");
        }
    }

    #[test]
    fn proximity_widens_only_its_own_target() {
        let mut f = ShotField::new();
        f.add_contact(7, 10.0, 3.0, 0.0, 0.0, 0.0, 0.0, 1.0, true, 0);
        f.add_contact(8, 10.0, -3.0, 0.0, 0.0, 0.0, 0.0, 1.0, true, 0);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 7, 5.0);
        assert_eq!(f.step(0.2), 1);
        assert_eq!(f.get_event_contact(0), 7);
    }
}
