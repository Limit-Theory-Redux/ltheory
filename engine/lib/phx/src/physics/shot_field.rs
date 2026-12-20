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
//! The sweep is in each contact's own frame: the contact moved during the step too, so the step
//! starts where the shot was relative to where the contact was then. A shot never hits the entity
//! that fired it or that entity's ship. A guided shot hits its own target within its proximity
//! radius, if that is wider than the target.

use glam::{DVec3, Vec3};
use rustc_hash::FxHashMap;

use crate::math::Position;

const EPSILON: f64 = 1e-6;
/// Maximum number of grid cells a single contact's swept AABB may cover before it is routed to
/// `large_contacts` instead of being inserted into every overlapping cell.
const MAX_CONTACT_CELLS: f64 = 64.0;
/// Safe upper bound on cell coordinate magnitude before converting `f64` to `i64`.
const MAX_CELL_COORD: f64 = 1e15;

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
    /// Seconds of steering left; negative: unlimited.
    fuel: f64,
}

#[derive(Clone, Copy)]
struct Contact {
    id: u64,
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
    free: Vec<u32>,
    contacts: Vec<Contact>,
    contact_by_id: FxHashMap<u64, usize>,
    has_duplicate_ids: bool,
    grid: FxHashMap<(i64, i64, i64), Vec<u32>>,
    large_contacts: Vec<u32>,
    seen_stamp: Vec<u32>,
    stamp: u32,
    cell_size: f64,
    inv_cell_size: f64,
    extent_scratch: Vec<f64>,
    events: Vec<Event>,
    #[cfg(test)]
    last_sweep_checks: usize,
}

struct CellBounds {
    min: (i64, i64, i64),
    max: (i64, i64, i64),
    count: f64,
}

struct SweepQuery {
    from: DVec3,
    step: DVec3,
    dt: f64,
    source: u64,
    source_ship: u64,
    target: u64,
    proximity: f64,
}

impl ShotField {
    fn contact_index(&self, id: u64) -> Option<usize> {
        self.contact_by_id.get(&id).copied()
    }

    fn choose_cell_size(&mut self, dt: f64) {
        self.extent_scratch.clear();
        for c in &self.contacts {
            if !c.alive || c.radius <= 0.0 || c.radius.is_nan() {
                continue;
            }
            let ext = (c.vel * dt).abs().max_element() + 2.0 * c.radius;
            if ext.is_finite() && ext > 0.0 {
                self.extent_scratch.push(ext);
            }
        }
        let contact_scale = percentile_75(&mut self.extent_scratch);

        self.extent_scratch.clear();
        for s in 0..self.live.len() {
            if !self.live[s] {
                continue;
            }
            let ext = (self.vel[s] * dt).abs().max_element();
            if ext.is_finite() && ext > 0.0 {
                self.extent_scratch.push(ext);
            }
        }
        let shot_scale = percentile_75(&mut self.extent_scratch);

        let raw = contact_scale.max(shot_scale).max(EPSILON) * 1.5;
        let cell_size = if raw.is_finite() && raw > 0.0 {
            2.0_f64.powi(raw.log2().ceil() as i32).max(EPSILON)
        } else {
            1.0
        };
        self.cell_size = cell_size;
        self.inv_cell_size = 1.0 / cell_size;
    }

    fn rebuild_grid(&mut self, dt: f64) {
        self.large_contacts.clear();
        // Retain previously used cell allocations and drop empty cells from prior steps.
        self.grid.retain(|_, cell| {
            let used = !cell.is_empty();
            cell.clear();
            used
        });
        if self.seen_stamp.len() < self.contacts.len() {
            self.seen_stamp.resize(self.contacts.len(), 0);
        }
        if self.contacts.is_empty() {
            return;
        }
        self.choose_cell_size(dt);
        let inv_cell = self.inv_cell_size;
        for (i, c) in self.contacts.iter().enumerate() {
            if !c.alive || c.radius <= 0.0 || c.radius.is_nan() {
                continue;
            }
            let prev_pos = c.pos - c.vel * dt;
            let pad = (c.radius * 1e-9).max(EPSILON);
            let expand = DVec3::splat(c.radius + pad);
            let min_p = c.pos.min(prev_pos) - expand;
            let max_p = c.pos.max(prev_pos) + expand;
            let Some(bounds) = cell_bounds(min_p, max_p, inv_cell) else {
                self.large_contacts.push(i as u32);
                continue;
            };
            if bounds.count > MAX_CONTACT_CELLS {
                self.large_contacts.push(i as u32);
                continue;
            }
            let idx = i as u32;
            for gx in bounds.min.0..=bounds.max.0 {
                for gy in bounds.min.1..=bounds.max.1 {
                    for gz in bounds.min.2..=bounds.max.2 {
                        self.grid.entry((gx, gy, gz)).or_default().push(idx);
                    }
                }
            }
        }
    }

    fn next_stamp(&mut self) -> u32 {
        self.stamp = self.stamp.wrapping_add(1);
        if self.stamp == 0 {
            self.seen_stamp.fill(0);
            self.stamp = 1;
        }
        self.stamp
    }

    fn sweep_all(&self, query: &SweepQuery) -> Option<(usize, DVec3)> {
        let mut best: Option<(usize, DVec3)> = None;
        let mut best_t = f64::INFINITY;
        for (i, c) in self.contacts.iter().enumerate() {
            test_contact(c, query, i, &mut best_t, &mut best);
        }
        best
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
        let desired = (c.pos + c.vel * g.lead - from).normalize_or(DVec3::NEG_Z);
        let v = self.vel[s];
        let speed = v.length();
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
    fn sweep(&mut self, s: usize, from: DVec3, to: DVec3, dt: f64) -> Option<(usize, DVec3)> {
        if self.contacts.is_empty() {
            return None;
        }
        let query = SweepQuery {
            from,
            step: to - from,
            dt,
            source: self.source[s],
            source_ship: self.source_ship[s],
            target: self.target[s],
            proximity: self.proximity[s],
        };
        let min_p = from.min(to);
        let max_p = from.max(to);
        let Some(bounds) = cell_bounds(min_p, max_p, self.inv_cell_size) else {
            #[cfg(test)]
            {
                self.last_sweep_checks += self.contacts.len();
            }
            return self.sweep_all(&query);
        };
        if bounds.count > self.contacts.len() as f64 {
            #[cfg(test)]
            {
                self.last_sweep_checks += self.contacts.len();
            }
            return self.sweep_all(&query);
        }

        let stamp = self.next_stamp();
        let mut best: Option<(usize, DVec3)> = None;
        let mut best_t = f64::INFINITY;
        #[cfg(test)]
        let mut checks = 0usize;

        for &ci in &self.large_contacts {
            let i = ci as usize;
            if self.seen_stamp[i] == stamp {
                continue;
            }
            self.seen_stamp[i] = stamp;
            #[cfg(test)]
            {
                checks += 1;
            }
            test_contact(&self.contacts[i], &query, i, &mut best_t, &mut best);
        }

        // Test the shot's target directly when its proximity radius exceeds that contact's own
        // radius so proximity hits are never culled by the contact-radius grid AABB.
        if query.target != 0 && query.proximity > 0.0 {
            if !self.has_duplicate_ids {
                if let Some(&i) = self.contact_by_id.get(&query.target)
                    && query.proximity > self.contacts[i].radius
                    && self.seen_stamp[i] != stamp
                {
                    self.seen_stamp[i] = stamp;
                    #[cfg(test)]
                    {
                        checks += 1;
                    }
                    test_contact(&self.contacts[i], &query, i, &mut best_t, &mut best);
                }
            } else {
                for (i, c) in self.contacts.iter().enumerate() {
                    if c.id == query.target
                        && query.proximity > c.radius
                        && self.seen_stamp[i] != stamp
                    {
                        self.seen_stamp[i] = stamp;
                        #[cfg(test)]
                        {
                            checks += 1;
                        }
                        test_contact(c, &query, i, &mut best_t, &mut best);
                    }
                }
            }
        }

        for gx in bounds.min.0..=bounds.max.0 {
            for gy in bounds.min.1..=bounds.max.1 {
                for gz in bounds.min.2..=bounds.max.2 {
                    if let Some(cell) = self.grid.get(&(gx, gy, gz)) {
                        for &ci in cell {
                            let i = ci as usize;
                            if self.seen_stamp[i] == stamp {
                                continue;
                            }
                            self.seen_stamp[i] = stamp;
                            #[cfg(test)]
                            {
                                checks += 1;
                            }
                            test_contact(&self.contacts[i], &query, i, &mut best_t, &mut best);
                        }
                    }
                }
            }
        }

        #[cfg(test)]
        {
            self.last_sweep_checks += checks;
        }
        best
    }
}

#[inline]
fn test_contact(
    c: &Contact,
    q: &SweepQuery,
    i: usize,
    best_t: &mut f64,
    best: &mut Option<(usize, DVec3)>,
) {
    if !c.alive || c.id == q.source || c.id == q.source_ship {
        return;
    }
    let mut radius = c.radius;
    if q.target == c.id && q.proximity > radius {
        radius = q.proximity;
    }
    if radius <= 0.0 {
        return;
    }
    // The step relative to the contact: from start + its motion this step, to the end.
    let m = c.vel * q.dt;
    let r0 = q.from + m;
    let rd = q.step - m;
    let len2 = rd.length_squared();
    let rel = c.pos - r0;
    let t = if len2 > 0.0 {
        (rel.dot(rd) / len2).clamp(0.0, 1.0)
    } else {
        0.0
    };
    if (rd * t - rel).length_squared() > radius * radius {
        return;
    }
    if let Some(t) = segment_sphere(r0, rd, c.pos, radius)
        && (t < *best_t || (t == *best_t && best.is_none_or(|(bi, _)| i < bi)))
    {
        *best_t = t;
        *best = Some((i, r0 + rd * t));
    }
}

#[inline]
fn cell_bounds(min_p: DVec3, max_p: DVec3, inv_cell: f64) -> Option<CellBounds> {
    if !min_p.is_finite() || !max_p.is_finite() {
        return None;
    }
    let min_x = (min_p.x * inv_cell).floor();
    let min_y = (min_p.y * inv_cell).floor();
    let min_z = (min_p.z * inv_cell).floor();
    let max_x = (max_p.x * inv_cell).floor();
    let max_y = (max_p.y * inv_cell).floor();
    let max_z = (max_p.z * inv_cell).floor();
    if min_x.abs() > MAX_CELL_COORD
        || min_y.abs() > MAX_CELL_COORD
        || min_z.abs() > MAX_CELL_COORD
        || max_x.abs() > MAX_CELL_COORD
        || max_y.abs() > MAX_CELL_COORD
        || max_z.abs() > MAX_CELL_COORD
    {
        return None;
    }
    let count = (max_x - min_x + 1.0) * (max_y - min_y + 1.0) * (max_z - min_z + 1.0);
    if !count.is_finite() {
        return None;
    }
    Some(CellBounds {
        min: (min_x as i64, min_y as i64, min_z as i64),
        max: (max_x as i64, max_y as i64, max_z as i64),
        count,
    })
}

fn percentile_75(values: &mut [f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    let idx = ((values.len() * 3) / 4).min(values.len() - 1);
    let (_, nth, _) = values.select_nth_unstable_by(idx, f64::total_cmp);
    *nth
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

    /// Makes the shot at `slot` guided: it turns toward its target's place `lead` seconds ahead at
    /// up to `turn_rate` radians a second, speeding up by `accel` up to `max_speed` (0: no limit),
    /// for `fuel` seconds (negative: as long as it flies).
    #[bind(name = "SetGuidance")]
    pub fn set_guidance(
        &mut self,
        slot: u32,
        turn_rate: f64,
        accel: f64,
        max_speed: f64,
        lead: f64,
        fuel: f64,
    ) {
        if let Some(g) = self.guide.get_mut(slot as usize) {
            *g = Guide {
                on: true,
                turn_rate,
                accel,
                max_speed,
                lead,
                fuel,
            };
        }
    }

    /// Removes the shot at `slot`; its slot is reused.
    #[bind(name = "Remove")]
    pub fn remove(&mut self, slot: u32) {
        let s = slot as usize;
        if self.live.get(s).copied().unwrap_or(false) {
            self.live[s] = false;
            self.free.push(slot);
        }
    }

    /// Live shots.
    pub fn get_count(&self) -> u32 {
        (self.live.len() - self.free.len()) as u32
    }

    #[bind(name = "ClearContacts")]
    pub fn clear_contacts(&mut self) {
        self.contacts.clear();
        self.contact_by_id.clear();
        self.has_duplicate_ids = false;
    }

    /// A contact shots can hit this step: its id, where it is, its velocity, its radius and whether
    /// it can still be hit (`alive`).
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
    ) {
        let idx = self.contacts.len();
        self.contacts.push(Contact {
            id,
            pos: DVec3::new(x, y, z),
            vel: DVec3::new(vx, vy, vz),
            radius,
            alive,
        });
        if *self.contact_by_id.entry(id).or_insert(idx) != idx {
            self.has_duplicate_ids = true;
        }
    }

    /// Steps every shot `dt` seconds (see the module docs). Returns the number of events.
    #[bind(name = "Step")]
    pub fn step(&mut self, dt: f64) -> u32 {
        self.events.clear();
        #[cfg(test)]
        {
            self.last_sweep_checks = 0;
        }
        if dt <= 0.0 {
            return 0;
        }
        self.rebuild_grid(dt);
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
        f.add_contact(7, x, 0.0, 0.0, 0.0, 0.0, 0.0, radius, true);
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
        f.add_contact(8, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, false);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 7, 0, 0.0);
        assert_eq!(f.step(0.1), 0);
    }

    #[test]
    fn a_crossing_contact_is_swept_in_its_own_frame() {
        // The contact (given where it is after the step) crossed into the shot's line during the
        // step: against where it was at the start the shot misses; relative to it, it strikes.
        let mut f = ShotField::new();
        f.add_contact(7, 10.0, 0.0, 5.0, 0.0, 0.0, 50.0, 1.0, true);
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
    fn a_guided_shot_turns_toward_its_target_at_its_rate() {
        let mut f = ShotField::new();
        f.add_contact(7, 0.0, 1000.0, 0.0, 0.0, 0.0, 0.0, 1.0, true);
        let s = f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 30.0, 1, 2, 7, 0.0);
        f.set_guidance(s, std::f64::consts::FRAC_PI_4, 0.0, 0.0, 0.0, -1.0);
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

    #[test]
    fn proximity_widens_only_its_own_target() {
        let mut f = ShotField::new();
        f.add_contact(7, 10.0, 3.0, 0.0, 0.0, 0.0, 0.0, 1.0, true);
        f.add_contact(8, 10.0, -3.0, 0.0, 0.0, 0.0, 0.0, 1.0, true);
        f.add(0.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 7, 5.0);
        assert_eq!(f.step(0.2), 1);
        assert_eq!(f.get_event_contact(0), 7);
    }

    #[test]
    fn get_pos_returns_shot_position_and_tracks_updates() {
        let mut f = ShotField::new();
        let s = f.add(1.0, 2.0, 3.0, 10.0, 20.0, 30.0, 5.0, 1, 2, 0, 0.0);
        assert!((f.get_pos(s).v - DVec3::new(1.0, 2.0, 3.0)).length() < 1e-9);
        f.step(0.5);
        assert!((f.get_pos(s).v - DVec3::new(6.0, 12.0, 18.0)).length() < 1e-9);
        f.set_pos(s, -4.0, 5.0, -6.0);
        assert!((f.get_pos(s).v - DVec3::new(-4.0, 5.0, -6.0)).length() < 1e-9);
        assert!((f.get_pos(999).v - DVec3::ZERO).length() < 1e-9);
    }

    /// Reference brute-force sweep used to verify exact parity against the spatial grid.
    fn brute_force_sweep(
        f: &ShotField,
        s: usize,
        from: DVec3,
        to: DVec3,
        dt: f64,
    ) -> Option<(usize, DVec3)> {
        let step = to - from;
        let mut best: Option<(usize, DVec3)> = None;
        let mut best_t = f64::INFINITY;
        for (i, c) in f.contacts.iter().enumerate() {
            if !c.alive || c.id == f.source[s] || c.id == f.source_ship[s] {
                continue;
            }
            let mut radius = c.radius;
            if f.target[s] == c.id && f.proximity[s] > radius {
                radius = f.proximity[s];
            }
            if radius <= 0.0 {
                continue;
            }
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

    fn assert_step_matches_brute_force(f: &mut ShotField, dt: f64) {
        let live_snapshot: Vec<usize> = (0..f.live.len()).filter(|&s| f.live[s]).collect();
        let initial_pos: Vec<DVec3> = f.pos.clone();
        let initial_vel: Vec<DVec3> = f.vel.clone();
        let initial_life: Vec<f64> = f.life.clone();
        let initial_target: Vec<u64> = f.target.clone();
        let initial_guide: Vec<Guide> = f.guide.clone();

        // Compute expected events using brute-force contact lookup and sweep.
        let mut expected = Vec::new();
        for &s in &live_snapshot {
            let from = initial_pos[s];
            let mut vel = initial_vel[s];
            let mut target = initial_target[s];
            let g = initial_guide[s];
            if g.on && g.fuel != 0.0 && target != 0 {
                if let Some(ci) = f.contacts.iter().position(|c| c.id == target) {
                    let c = f.contacts[ci];
                    let desired = (c.pos + c.vel * g.lead - from).normalize_or(DVec3::NEG_Z);
                    let speed = vel.length();
                    let current = vel.normalize_or(DVec3::NEG_Z);
                    let dir = rotate_toward(current, desired, g.turn_rate * dt);
                    let max_speed = if g.max_speed > 0.0 {
                        g.max_speed
                    } else {
                        speed + g.accel * dt.max(0.1)
                    };
                    vel = dir * max_speed.min(speed + g.accel * dt);
                } else {
                    target = 0;
                }
            }
            let to = from + vel * dt;
            let life = initial_life[s] - dt;
            let saved_target = f.target[s];
            f.target[s] = target;
            let hit = brute_force_sweep(f, s, from, to, dt);
            f.target[s] = saved_target;

            if let Some((ci, at)) = hit {
                expected.push((s as u32, SHOT_HIT, f.contacts[ci].id, at));
            } else if life <= 0.0 {
                expected.push((s as u32, SHOT_EXPIRED, 0, to));
            }
        }

        let n = f.step(dt) as usize;
        assert_eq!(n, expected.len(), "event count mismatch");
        for (idx, (exp_slot, exp_kind, exp_contact, exp_at)) in expected.into_iter().enumerate() {
            let i = idx as u32;
            assert_eq!(
                f.get_event_slot(i),
                exp_slot,
                "slot mismatch at event {idx}"
            );
            assert_eq!(
                f.get_event_kind(i),
                exp_kind,
                "kind mismatch at event {idx}"
            );
            assert_eq!(
                f.get_event_contact(i),
                exp_contact,
                "contact mismatch at event {idx}"
            );
            let actual_at = f.get_event_at(i).v;
            assert!(
                (actual_at - exp_at).length() < 1e-9,
                "hit position mismatch at event {idx}: actual={actual_at:?} expected={exp_at:?}"
            );
        }
    }

    #[test]
    fn parity_crossing_large_proximity_and_duplicate_ids() {
        let mut f = ShotField::new();
        // Normal crossing contact.
        f.add_contact(10, 50.0, 0.0, 5.0, 0.0, 0.0, 50.0, 1.5, true);
        // Large contact that exceeds MAX_CONTACT_CELLS and goes into large_contacts.
        f.add_contact(20, 400.0, 400.0, 400.0, 0.0, 0.0, 0.0, 250.0, true);
        // Small target hit only via large proximity radius (far outside its own radius).
        f.add_contact(30, 100.0, 40.0, 0.0, 0.0, 0.0, 0.0, 0.5, true);
        // Zero-radius target hit only via proximity radius.
        f.add_contact(31, -100.0, 10.0, 0.0, 0.0, 0.0, 0.0, 0.0, true);
        // Duplicate contact IDs: first at y=200 (for steer), second closer to another shot.
        f.add_contact(40, 0.0, 200.0, 0.0, 0.0, 0.0, 0.0, 1.0, true);
        f.add_contact(40, 0.0, -200.0, 0.0, 0.0, 0.0, 0.0, 1.0, true);
        // Two overlapping contacts at the exact same location to verify index tie-breaking.
        f.add_contact(50, -50.0, 0.0, 0.0, 0.0, 0.0, 0.0, 5.0, true);
        f.add_contact(51, -50.0, 0.0, 0.0, 0.0, 0.0, 0.0, 5.0, true);
        // Background contacts to set a small cell size.
        for i in 0..40 {
            f.add_contact(
                100 + i,
                1000.0 + (i as f64) * 30.0,
                0.0,
                0.0,
                0.0,
                0.0,
                0.0,
                1.0,
                true,
            );
        }

        // Shot 0: hits crossing contact 10.
        f.add(40.0, 0.0, 5.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        // Shot 1: hits large contact 20.
        f.add(100.0, 400.0, 400.0, 600.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);
        // Shot 2: hits target 30 only via wide proximity (45.0 > 0.5).
        f.add(90.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 30, 45.0);
        // Shot 3: hits zero-radius target 31 via proximity.
        f.add(-110.0, 0.0, 0.0, 100.0, 0.0, 0.0, 5.0, 1, 2, 31, 15.0);
        // Shot 4: guided toward duplicate ID 40 (must steer toward first entry at y=+200).
        let guided = f.add(0.0, 0.0, 0.0, 10.0, 0.0, 0.0, 5.0, 1, 2, 40, 0.0);
        f.set_guidance(guided, std::f64::consts::FRAC_PI_4, 0.0, 0.0, 0.0, -1.0);
        // Shot 5: starts inside both 50 and 51 (t=0.0 tie; must pick contact 50).
        f.add(-50.0, 0.0, 0.0, 10.0, 0.0, 0.0, 5.0, 1, 2, 0, 0.0);

        assert_step_matches_brute_force(&mut f, 0.1);
        // Verify guided shot steered toward +Y (first duplicate ID 40 entry).
        assert!(f.get_velocity(guided).y > 0.0);
        // Verify large_contacts actually handled the oversized contact.
        assert!(!f.large_contacts.is_empty());
    }

    #[test]
    fn parity_randomized_scene_matches_brute_force() {
        let mut seed = 0x1234_5678_9ABC_DEF0u64;
        let mut next_f64 = || {
            seed = seed
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            ((seed >> 11) as f64) * (1.0 / ((1u64 << 53) as f64))
        };

        let mut f = ShotField::new();
        for i in 0..80 {
            let id = if i % 19 == 0 && i > 0 {
                1
            } else {
                i as u64 + 1
            };
            let x = (next_f64() - 0.5) * 400.0;
            let y = (next_f64() - 0.5) * 400.0;
            let z = (next_f64() - 0.5) * 400.0;
            let vx = (next_f64() - 0.5) * 120.0;
            let vy = (next_f64() - 0.5) * 120.0;
            let vz = (next_f64() - 0.5) * 120.0;
            let radius = if i % 25 == 0 { 90.0 } else { next_f64() * 12.0 };
            let alive = i % 11 != 0;
            f.add_contact(id, x, y, z, vx, vy, vz, radius, alive);
        }

        for i in 0..120 {
            let x = (next_f64() - 0.5) * 400.0;
            let y = (next_f64() - 0.5) * 400.0;
            let z = (next_f64() - 0.5) * 400.0;
            let vx = (next_f64() - 0.5) * 600.0;
            let vy = (next_f64() - 0.5) * 600.0;
            let vz = (next_f64() - 0.5) * 600.0;
            let target = if i % 3 == 0 { (i % 80) as u64 + 1 } else { 0 };
            let proximity = if target != 0 { next_f64() * 25.0 } else { 0.0 };
            let slot = f.add(x, y, z, vx, vy, vz, 0.5, 999, 998, target, proximity);
            if i % 4 == 0 && target != 0 {
                f.set_guidance(slot, 1.2, 20.0, 500.0, 0.2, 10.0);
            }
        }

        for _ in 0..5 {
            assert_step_matches_brute_force(&mut f, 0.05);
        }
    }

    #[test]
    fn spatial_grid_avoids_all_pairs_scaling() {
        let mut f = ShotField::new();
        let num_contacts = 500usize;
        let num_shots = 200usize;

        for i in 0..num_contacts {
            let x = ((i % 10) as f64) * 200.0;
            let y = (((i / 10) % 10) as f64) * 200.0;
            let z = ((i / 100) as f64) * 200.0;
            f.add_contact(i as u64 + 1, x, y, z, 0.0, 0.0, 0.0, 5.0, true);
        }
        for i in 0..num_shots {
            let x = ((i % 10) as f64) * 200.0 + 10.0;
            let y = (((i / 10) % 10) as f64) * 200.0 + 10.0;
            let z = ((i / 100) as f64) * 200.0 + 10.0;
            f.add(x, y, z, 200.0, 0.0, 0.0, 5.0, 10_000, 10_001, 0, 0.0);
        }

        f.step(1.0 / 60.0);
        let all_pairs = num_contacts * num_shots;
        // With spatial broadphase, each shot checks only its local cells (far below S * C).
        assert!(
            f.last_sweep_checks < all_pairs / 20,
            "expected spatial culling to check < {} pairs, got {} (all-pairs = {})",
            all_pairs / 20,
            f.last_sweep_checks,
            all_pairs
        );
    }
}
