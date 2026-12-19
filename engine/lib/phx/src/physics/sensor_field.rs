//! The geometry of a sensor's picture: what stands between the sensor and
//! each object, and which unresolved signals fall in one cell.
//!
//! `Modules/Sensors/SensorModel.lua` keeps the model (emissions, signal and
//! noise, tiers, the reasons it gives); this does its per-object passes over
//! every other object, which were the sensors' cost. The caller lists the
//! objects (`clear`, `add` for each, positions in metres from the sensor) and
//! calls `evaluate`; then, per object (0-based, in the order added):
//! - `is_blocked`: a planet nearer than it covers it (nothing gets through)
//! - `get_em`, `get_heat`, `get_light`: 0 or 1, what reaches the sensor (an
//!   asteroid nearer than it blocks EM and heat; the star's glare hides heat
//!   and light)
//! - `get_by`: what blocks a channel: 0 nothing, 1 an asteroid, 2 the glare
//! - `get_rocks`: asteroids within the rock distance of it (not counting
//!   itself, and none for an asteroid)
//! - `get_planets_behind`: planets farther than it, behind it
//!
//! For merging, `clear_candidates`, `add_candidate` for each unresolved
//! signal, `group_candidates(resolution)`: each candidate joins the first
//! group (in the order the groups were made) holding a candidate within
//! `resolution` degrees of it, else starts a group; `get_group` is its group.

use glam::DVec3;

/// Object kinds as `add` takes them
const KIND_PLANET: u32 = 1;
const KIND_ASTEROID: u32 = 2;
const KIND_STAR: u32 = 3;

/// `get_by` values
const BY_NONE: u32 = 0;
const BY_ASTEROID: u32 = 1;
const BY_GLARE: u32 = 2;

#[derive(Clone, Copy)]
struct Obj {
    p: DVec3,
    d2: f64,
    d: f64,
    r2: f64,
    kind: u32,
}

#[derive(Clone, Copy, Default)]
struct Out {
    blocked: bool,
    em: f64,
    heat: f64,
    light: f64,
    by: u32,
    rocks: u32,
    planets_behind: u32,
}

pub struct SensorField {
    objs: Vec<Obj>,
    out: Vec<Out>,
    planets: Vec<u32>,
    asteroids: Vec<u32>,
    rock: f64,
    cos_glare: f64,
    glare_min: f64,
    cand: Vec<DVec3>,
    group: Vec<u32>,
}

impl Default for SensorField {
    fn default() -> Self {
        Self {
            objs: Vec::new(),
            out: Vec::new(),
            planets: Vec::new(),
            asteroids: Vec::new(),
            rock: 0.0,
            cos_glare: 1.0,
            glare_min: f64::INFINITY,
            cand: Vec::new(),
            group: Vec::new(),
        }
    }
}

/// Whether `b` (nearer or farther, as the caller checks) lies on the line of
/// sight to `o`: the sight line passes within `b`'s radius. `strict` for the
/// "behind" test, which the model makes with `<`.
fn covers(o: &Obj, b: &Obj, strict: bool) -> bool {
    let dot = o.p.dot(b.p);
    if dot <= 0.0 {
        return false;
    }
    let lhs = b.d2 * o.d2 - dot * dot;
    let rhs = b.r2 * o.d2;
    if strict { lhs < rhs } else { lhs <= rhs }
}

#[luajit_ffi_gen::luajit_ffi]
impl SensorField {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets the objects. `rock_distance` (metres): a rock this near an
    /// object adds to its background; `glare_cos`: the cosine of the glare's
    /// half-angle round the star; `glare_min_distance`: objects nearer than
    /// this are not hidden by the glare.
    pub fn clear(&mut self, rock_distance: f64, glare_cos: f64, glare_min_distance: f64) {
        self.objs.clear();
        self.out.clear();
        self.rock = rock_distance;
        self.cos_glare = glare_cos;
        self.glare_min = glare_min_distance;
    }

    /// An object at `x, y, z` metres from the sensor; `kind` 1 planet,
    /// 2 asteroid, 3 star, 0 anything else. Returns its index.
    pub fn add(&mut self, x: f64, y: f64, z: f64, radius: f64, kind: u32) -> u32 {
        let p = DVec3::new(x, y, z);
        let d2 = p.length_squared();
        self.objs.push(Obj {
            p,
            d2,
            d: d2.sqrt(),
            r2: radius * radius,
            kind,
        });
        (self.objs.len() - 1) as u32
    }

    /// Works out every object's surroundings.
    pub fn evaluate(&mut self) {
        let objs = &self.objs;
        self.planets.clear();
        self.asteroids.clear();
        let mut star: Option<usize> = None;
        for (i, o) in objs.iter().enumerate() {
            match o.kind {
                KIND_PLANET => self.planets.push(i as u32),
                KIND_ASTEROID => self.asteroids.push(i as u32),
                KIND_STAR if star.is_none() => star = Some(i),
                _ => {}
            }
        }
        let rock = self.rock;
        let rock2 = rock * rock;
        self.out.clear();
        self.out.reserve(objs.len());
        for (i, o) in objs.iter().enumerate() {
            let mut e = Out {
                em: 1.0,
                heat: 1.0,
                light: 1.0,
                ..Out::default()
            };
            // 1. A planet nearer than it, in the way: nothing gets through
            if self.planets.iter().any(|&j| {
                let b = &objs[j as usize];
                j as usize != i && b.d < o.d && covers(o, b, false)
            }) {
                e.blocked = true;
                e.em = 0.0;
                e.heat = 0.0;
                e.light = 0.0;
                self.out.push(e);
                continue;
            }
            // 2. An asteroid nearer than it, in the way: EM and heat
            if self.asteroids.iter().any(|&j| {
                let b = &objs[j as usize];
                j as usize != i && b.d < o.d && covers(o, b, false)
            }) {
                e.em = 0.0;
                e.heat = 0.0;
                e.by = BY_ASTEROID;
            }
            // 3. The star's glare: heat and light
            if let Some(s) = star {
                let b = &objs[s];
                if s != i
                    && o.d > self.glare_min
                    && b.d > 0.0
                    && o.d > 0.0
                    && o.p.dot(b.p) > self.cos_glare * o.d * b.d
                {
                    e.heat = 0.0;
                    e.light = 0.0;
                    if e.by == BY_NONE {
                        e.by = BY_GLARE;
                    }
                }
            }
            // 4. Rocks next to it
            if o.kind != KIND_ASTEROID {
                for &j in &self.asteroids {
                    if j as usize == i {
                        continue;
                    }
                    let d = o.p - objs[j as usize].p;
                    if d.x.abs() < rock
                        && d.y.abs() < rock
                        && d.z.abs() < rock
                        && d.length_squared() < rock2
                    {
                        e.rocks += 1;
                    }
                }
            }
            // 5. Planets behind it
            for &j in &self.planets {
                let b = &objs[j as usize];
                if j as usize != i && b.d > o.d && covers(o, b, true) {
                    e.planets_behind += 1;
                }
            }
            self.out.push(e);
        }
    }

    pub fn get_count(&self) -> u32 {
        self.objs.len() as u32
    }

    pub fn is_blocked(&self, i: u32) -> bool {
        self.out.get(i as usize).is_some_and(|e| e.blocked)
    }

    pub fn get_em(&self, i: u32) -> f64 {
        self.out.get(i as usize).map_or(1.0, |e| e.em)
    }

    pub fn get_heat(&self, i: u32) -> f64 {
        self.out.get(i as usize).map_or(1.0, |e| e.heat)
    }

    pub fn get_light(&self, i: u32) -> f64 {
        self.out.get(i as usize).map_or(1.0, |e| e.light)
    }

    pub fn get_by(&self, i: u32) -> u32 {
        self.out.get(i as usize).map_or(BY_NONE, |e| e.by)
    }

    pub fn get_rocks(&self, i: u32) -> u32 {
        self.out.get(i as usize).map_or(0, |e| e.rocks)
    }

    pub fn get_planets_behind(&self, i: u32) -> u32 {
        self.out.get(i as usize).map_or(0, |e| e.planets_behind)
    }

    /// Forgets the merge candidates.
    pub fn clear_candidates(&mut self) {
        self.cand.clear();
        self.group.clear();
    }

    /// An unresolved signal at `x, y, z` metres from the sensor.
    pub fn add_candidate(&mut self, x: f64, y: f64, z: f64) {
        self.cand.push(DVec3::new(x, y, z));
    }

    /// Groups the candidates (see the module notes); returns how many groups.
    pub fn group_candidates(&mut self, resolution_degrees: f64) -> u32 {
        let limit = resolution_degrees.to_radians();
        self.group.clear();
        // Each group's members, by candidate index
        let mut groups: Vec<Vec<usize>> = Vec::new();
        for (i, &p) in self.cand.iter().enumerate() {
            let home = groups.iter().position(|members| {
                members.iter().any(|&q| {
                    let a = self.cand[q];
                    a.cross(p).length().atan2(a.dot(p)) <= limit
                })
            });
            match home {
                Some(g) => {
                    groups[g].push(i);
                    self.group.push(g as u32);
                }
                None => {
                    self.group.push(groups.len() as u32);
                    groups.push(vec![i]);
                }
            }
        }
        groups.len() as u32
    }

    /// The group of the `i`th candidate (0-based).
    pub fn get_group(&self, i: u32) -> u32 {
        self.group.get(i as usize).copied().unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_planet_in_front_blocks_and_one_behind_adds_background() {
        let mut f = SensorField::new();
        f.clear(100.0, 0.0f64.to_radians().cos(), 1e30);
        let ship = f.add(0.0, 0.0, 1000.0, 10.0, 0);
        let near_planet = f.add(0.0, 0.0, 500.0, 50.0, KIND_PLANET);
        let far = f.add(0.0, 30.0, 2000.0, 10.0, 0);
        let back_planet = f.add(0.0, 0.0, 5000.0, 400.0, KIND_PLANET);
        f.evaluate();
        assert!(f.is_blocked(ship));
        assert!(f.is_blocked(far));
        assert!(!f.is_blocked(near_planet));
        assert_eq!(f.get_planets_behind(near_planet), 1);
        // The near planet hides the far one too
        assert!(f.is_blocked(back_planet));
    }

    #[test]
    fn rocks_glare_and_merging() {
        let mut f = SensorField::new();
        f.clear(100.0, 5.0f64.to_radians().cos(), 10.0);
        let ship = f.add(0.0, 0.0, 1000.0, 10.0, 0);
        let rock = f.add(50.0, 0.0, 1000.0, 5.0, KIND_ASTEROID);
        let _star = f.add(0.0, 0.0, 1e9, 1e6, KIND_STAR);
        let shielded = f.add(0.0, 0.0, 3000.0, 5.0, 0);
        let rock_front = f.add(0.0, 0.0, 2000.0, 20.0, KIND_ASTEROID);
        f.evaluate();
        assert_eq!(f.get_rocks(ship), 1);
        assert_eq!(f.get_rocks(rock), 0);
        // In the glare: heat and light gone
        assert_eq!(f.get_heat(ship), 0.0);
        assert_eq!(f.get_light(ship), 0.0);
        assert_eq!(f.get_em(ship), 1.0);
        assert_eq!(f.get_by(ship), BY_GLARE);
        // Behind a rock: EM and heat gone, the rock named first
        assert_eq!(f.get_em(shielded), 0.0);
        assert_eq!(f.get_by(shielded), BY_ASTEROID);
        assert_eq!(f.get_em(rock_front), 1.0);

        f.clear_candidates();
        f.add_candidate(0.0, 0.0, 1000.0);
        f.add_candidate(1000.0, 0.0, 0.0);
        f.add_candidate(1.0, 0.0, 1000.0);
        assert_eq!(f.group_candidates(1.0), 2);
        assert_eq!(f.get_group(0), 0);
        assert_eq!(f.get_group(1), 1);
        assert_eq!(f.get_group(2), 0);
    }
}
