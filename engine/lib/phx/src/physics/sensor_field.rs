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

use std::collections::HashMap;

use glam::DVec3;

/// Object kinds as `add` takes them
const KIND_PLANET: u32 = 1;
const KIND_ASTEROID: u32 = 2;
const KIND_STAR: u32 = 3;

/// `get_by` values
const BY_NONE: u32 = 0;
const BY_ASTEROID: u32 = 1;
const BY_GLARE: u32 = 2;

/// Minimum asteroid count before the 3x3x3 spatial hash lookup beats a linear scan.
const ROCK_GRID_THRESHOLD: usize = 27;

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
    rock_grid: HashMap<(i64, i64, i64), Vec<u32>>,
    rock: f64,
    cos_glare: f64,
    glare_min: f64,
    cand: Vec<DVec3>,
    cand_dirs: Vec<(DVec3, bool)>,
    group_head: Vec<u32>,
    cand_next: Vec<u32>,
    group: Vec<u32>,
}

impl Default for SensorField {
    fn default() -> Self {
        Self {
            objs: Vec::new(),
            out: Vec::new(),
            planets: Vec::new(),
            asteroids: Vec::new(),
            rock_grid: HashMap::new(),
            rock: 0.0,
            cos_glare: 1.0,
            glare_min: f64::INFINITY,
            cand: Vec::new(),
            cand_dirs: Vec::new(),
            group_head: Vec::new(),
            cand_next: Vec::new(),
            group: Vec::new(),
        }
    }
}

fn cell_of(cell: f64, p: DVec3) -> (i64, i64, i64) {
    (
        (p.x / cell).floor() as i64,
        (p.y / cell).floor() as i64,
        (p.z / cell).floor() as i64,
    )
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
        self.asteroids
            .sort_unstable_by(|&a, &b| objs[a as usize].d.total_cmp(&objs[b as usize].d));

        let rock = self.rock;
        let rock2 = rock * rock;
        self.rock_grid.retain(|_, cell| {
            let used = !cell.is_empty();
            cell.clear();
            used
        });
        let use_rock_grid =
            rock > 0.0 && rock.is_finite() && self.asteroids.len() > ROCK_GRID_THRESHOLD;
        if use_rock_grid {
            for &j in &self.asteroids {
                let p = objs[j as usize].p;
                if p.is_finite() {
                    self.rock_grid.entry(cell_of(rock, p)).or_default().push(j);
                }
            }
        }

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
            for &j in &self.asteroids {
                let b = &objs[j as usize];
                if b.d >= o.d {
                    break;
                }
                if j as usize != i && b.d < o.d && covers(o, b, false) {
                    e.em = 0.0;
                    e.heat = 0.0;
                    e.by = BY_ASTEROID;
                    break;
                }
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
            if o.kind != KIND_ASTEROID && rock > 0.0 {
                if use_rock_grid && o.p.is_finite() {
                    let (cx, cy, cz) = cell_of(rock, o.p);
                    for gx in cx.saturating_sub(1)..=cx.saturating_add(1) {
                        for gy in cy.saturating_sub(1)..=cy.saturating_add(1) {
                            for gz in cz.saturating_sub(1)..=cz.saturating_add(1) {
                                if let Some(bucket) = self.rock_grid.get(&(gx, gy, gz)) {
                                    for &j in bucket {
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
                            }
                        }
                    }
                } else {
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
        let n = self.cand.len();
        self.group.clear();
        self.group.reserve(n);
        if limit.is_nan() || limit < 0.0 {
            for i in 0..n {
                self.group.push(i as u32);
            }
            return n as u32;
        }

        self.cand_dirs.clear();
        self.cand_dirs.reserve(n);
        for &p in &self.cand {
            let len = p.length();
            if len == 0.0 {
                self.cand_dirs.push((DVec3::ZERO, true));
            } else if len.is_finite() {
                self.cand_dirs.push((p / len, false));
            } else {
                self.cand_dirs.push((DVec3::NAN, false));
            }
        }

        self.group_head.clear();
        self.cand_next.clear();
        self.cand_next.resize(n, u32::MAX);

        let all_within = limit >= std::f64::consts::PI;
        let cos_limit = if all_within { -1.0 } else { limit.cos() };

        for i in 0..n {
            let (dir_p, zero_p) = self.cand_dirs[i];
            let p_finite = dir_p.is_finite();
            let mut home: Option<usize> = None;

            if p_finite {
                'groups: for g in 0..self.group_head.len() {
                    let mut q = self.group_head[g];
                    while q != u32::MAX {
                        let (dir_a, zero_a) = self.cand_dirs[q as usize];
                        let matched = if all_within || zero_a || zero_p {
                            dir_a.is_finite()
                        } else {
                            dir_a.dot(dir_p) >= cos_limit || (limit == 0.0 && dir_a == dir_p)
                        };
                        if matched {
                            home = Some(g);
                            break 'groups;
                        }
                        if all_within {
                            break;
                        }
                        q = self.cand_next[q as usize];
                    }
                }
            }

            match home {
                Some(g) => {
                    self.cand_next[i] = self.group_head[g];
                    self.group_head[g] = i as u32;
                    self.group.push(g as u32);
                }
                None => {
                    let g = self.group_head.len() as u32;
                    self.group_head.push(i as u32);
                    self.cand_next[i] = u32::MAX;
                    self.group.push(g);
                }
            }
        }

        self.group_head.len() as u32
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

    struct Lcg(u64);

    impl Lcg {
        fn next_u64(&mut self) -> u64 {
            self.0 = self
                .0
                .wrapping_mul(6_364_136_223_846_793_005)
                .wrapping_add(1_442_695_040_888_963_407);
            self.0
        }

        fn next_range(&mut self, lo: f64, hi: f64) -> f64 {
            let u = (self.next_u64() >> 11) as f64 / ((1u64 << 53) as f64);
            lo + (hi - lo) * u
        }
    }

    /// Original unindexed linear `evaluate` used as a reference oracle.
    fn reference_evaluate(objs: &[Obj], rock: f64, cos_glare: f64, glare_min: f64) -> Vec<Out> {
        let mut planets = Vec::new();
        let mut asteroids = Vec::new();
        let mut star: Option<usize> = None;
        for (i, o) in objs.iter().enumerate() {
            match o.kind {
                KIND_PLANET => planets.push(i as u32),
                KIND_ASTEROID => asteroids.push(i as u32),
                KIND_STAR if star.is_none() => star = Some(i),
                _ => {}
            }
        }
        let rock2 = rock * rock;
        let mut out = Vec::with_capacity(objs.len());
        for (i, o) in objs.iter().enumerate() {
            let mut e = Out {
                em: 1.0,
                heat: 1.0,
                light: 1.0,
                ..Out::default()
            };
            if planets.iter().any(|&j| {
                let b = &objs[j as usize];
                j as usize != i && b.d < o.d && covers(o, b, false)
            }) {
                e.blocked = true;
                e.em = 0.0;
                e.heat = 0.0;
                e.light = 0.0;
                out.push(e);
                continue;
            }
            if asteroids.iter().any(|&j| {
                let b = &objs[j as usize];
                j as usize != i && b.d < o.d && covers(o, b, false)
            }) {
                e.em = 0.0;
                e.heat = 0.0;
                e.by = BY_ASTEROID;
            }
            if let Some(s) = star {
                let b = &objs[s];
                if s != i
                    && o.d > glare_min
                    && b.d > 0.0
                    && o.d > 0.0
                    && o.p.dot(b.p) > cos_glare * o.d * b.d
                {
                    e.heat = 0.0;
                    e.light = 0.0;
                    if e.by == BY_NONE {
                        e.by = BY_GLARE;
                    }
                }
            }
            if o.kind != KIND_ASTEROID {
                for &j in &asteroids {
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
            for &j in &planets {
                let b = &objs[j as usize];
                if j as usize != i && b.d > o.d && covers(o, b, true) {
                    e.planets_behind += 1;
                }
            }
            out.push(e);
        }
        out
    }

    /// Original `Vec<Vec<usize>>` + `atan2` clustering used as a reference oracle.
    fn reference_group_candidates(cand: &[DVec3], resolution_degrees: f64) -> (u32, Vec<u32>) {
        let limit = resolution_degrees.to_radians();
        let mut group = Vec::with_capacity(cand.len());
        let mut groups: Vec<Vec<usize>> = Vec::new();
        for (i, &p) in cand.iter().enumerate() {
            let home = groups.iter().position(|members| {
                members.iter().any(|&q| {
                    let a = cand[q];
                    a.cross(p).length().atan2(a.dot(p)) <= limit
                })
            });
            match home {
                Some(g) => {
                    groups[g].push(i);
                    group.push(g as u32);
                }
                None => {
                    group.push(groups.len() as u32);
                    groups.push(vec![i]);
                }
            }
        }
        (groups.len() as u32, group)
    }

    fn assert_matches_reference(f: &SensorField) {
        let expected = reference_evaluate(&f.objs, f.rock, f.cos_glare, f.glare_min);
        assert_eq!(f.get_count() as usize, expected.len());
        for (i, exp) in expected.iter().enumerate() {
            let idx = i as u32;
            assert_eq!(f.is_blocked(idx), exp.blocked, "blocked mismatch at {i}");
            assert_eq!(f.get_em(idx), exp.em, "em mismatch at {i}");
            assert_eq!(f.get_heat(idx), exp.heat, "heat mismatch at {i}");
            assert_eq!(f.get_light(idx), exp.light, "light mismatch at {i}");
            assert_eq!(f.get_by(idx), exp.by, "by mismatch at {i}");
            assert_eq!(f.get_rocks(idx), exp.rocks, "rocks mismatch at {i}");
            assert_eq!(
                f.get_planets_behind(idx),
                exp.planets_behind,
                "planets_behind mismatch at {i}"
            );
        }
    }

    fn assert_groups_match_reference(f: &mut SensorField, resolution_degrees: f64) {
        let (exp_count, exp_groups) = reference_group_candidates(&f.cand, resolution_degrees);
        let got_count = f.group_candidates(resolution_degrees);
        assert_eq!(
            got_count, exp_count,
            "group count mismatch for resolution_degrees={resolution_degrees}"
        );
        for (i, &exp_g) in exp_groups.iter().enumerate() {
            assert_eq!(
                f.get_group(i as u32),
                exp_g,
                "group mismatch at candidate {i} for resolution_degrees={resolution_degrees}"
            );
        }
    }

    fn populate_dense_belt(f: &mut SensorField, seed: u64, num_asteroids: usize, num_ships: usize) {
        let mut rng = Lcg(seed);
        f.clear(250.0, 6.0f64.to_radians().cos(), 100.0);
        // Star + a few planets
        f.add(0.0, 0.0, 50_000.0, 2_000.0, KIND_STAR);
        f.add(1_500.0, -400.0, 2_000.0, 180.0, KIND_PLANET);
        f.add(-2_200.0, 600.0, 4_000.0, 320.0, KIND_PLANET);
        f.add(300.0, 100.0, 8_000.0, 500.0, KIND_PLANET);

        for _ in 0..num_asteroids {
            let x = rng.next_range(-2_500.0, 2_500.0);
            let y = rng.next_range(-600.0, 600.0);
            let z = rng.next_range(200.0, 5_000.0);
            let r = rng.next_range(5.0, 45.0);
            f.add(x, y, z, r, KIND_ASTEROID);
        }
        for _ in 0..num_ships {
            let x = rng.next_range(-2_500.0, 2_500.0);
            let y = rng.next_range(-600.0, 600.0);
            let z = rng.next_range(200.0, 5_500.0);
            let r = rng.next_range(5.0, 25.0);
            f.add(x, y, z, r, 0);
        }
    }

    #[test]
    fn dense_belt_matches_linear_reference_and_reuses_buffers() {
        let mut f = SensorField::new();
        populate_dense_belt(&mut f, 0x5EED_1234, 500, 100);
        f.evaluate();
        assert_matches_reference(&f);

        // Second evaluation on the same instance exercises rock_grid retain/reuse.
        populate_dense_belt(&mut f, 0xBEEF_5678, 300, 80);
        f.evaluate();
        assert_matches_reference(&f);

        // Third evaluation below the 27-asteroid threshold exercises linear fallback.
        populate_dense_belt(&mut f, 0xCAFE_9ABC, 20, 40);
        f.evaluate();
        assert_matches_reference(&f);

        // Candidate clustering equivalence over 100 candidates at multiple resolutions.
        let mut rng = Lcg(0x1357_9BDF);
        f.clear_candidates();
        for _ in 0..100 {
            let x = rng.next_range(-1_000.0, 1_000.0);
            let y = rng.next_range(-1_000.0, 1_000.0);
            let z = rng.next_range(-1_000.0, 1_000.0);
            f.add_candidate(x, y, z);
        }
        for res in [0.5, 2.0, 10.0, 45.0] {
            assert_groups_match_reference(&mut f, res);
        }
    }

    #[test]
    fn group_candidates_edge_cases() {
        let mut f = SensorField::new();
        f.clear_candidates();
        f.add_candidate(1.0, 2.0, 3.0);
        f.add_candidate(0.0, 0.0, 0.0);
        f.add_candidate(-1.0, 2.0, -3.0);
        f.add_candidate(1.0, 2.0, 3.0);
        f.add_candidate(0.0, 1000.0, 0.0);

        // Negative and NaN resolution: every candidate gets its own group.
        for res in [-10.0, -0.0001, f64::NAN] {
            assert_groups_match_reference(&mut f, res);
            assert_eq!(f.group_candidates(res), 5);
            for i in 0..5 {
                assert_eq!(f.get_group(i), i);
            }
        }

        // Zero, normal, and wide (>= 180 deg) resolutions.
        for res in [0.0, 1.0, 90.0, 180.0, 270.0, 720.0] {
            assert_groups_match_reference(&mut f, res);
        }

        // Zero-length candidate matches any finite candidate whenever limit >= 0.0.
        f.clear_candidates();
        f.add_candidate(0.0, 0.0, 0.0);
        f.add_candidate(100.0, 0.0, 0.0);
        f.add_candidate(-1.0, -2.0, -3.0);
        assert_eq!(f.group_candidates(0.0), 1);
        assert_eq!(f.get_group(0), 0);
        assert_eq!(f.get_group(1), 0);
        assert_eq!(f.get_group(2), 0);

        // Non-finite candidates mixed with finite and zero-length candidates.
        f.clear_candidates();
        f.add_candidate(f64::NAN, 0.0, 0.0);
        f.add_candidate(0.0, 0.0, 0.0);
        f.add_candidate(10.0, 0.0, 0.0);
        f.add_candidate(f64::INFINITY, 0.0, 0.0);
        f.add_candidate(-10.0, 0.0, 0.0);
        for res in [-1.0, 0.0, 5.0, 180.0, 360.0] {
            assert_groups_match_reference(&mut f, res);
        }
    }

    #[test]
    fn evaluate_non_finite_and_rock_distance_edge_cases() {
        // Non-positive and NaN rock_distance: step 4 skipped, rocks == 0.
        for rock_dist in [0.0, -50.0, f64::NAN] {
            let mut f = SensorField::new();
            f.clear(rock_dist, 1.0, f64::INFINITY);
            for i in 0..40 {
                f.add(f64::from(i), 0.0, 100.0, 2.0, KIND_ASTEROID);
            }
            let ship = f.add(5.0, 0.0, 100.0, 5.0, 0);
            f.evaluate();
            assert_matches_reference(&f);
            assert_eq!(f.get_rocks(ship), 0);
        }

        // Infinite rock_distance with > 27 asteroids falls back to linear scan.
        let mut f = SensorField::new();
        f.clear(f64::INFINITY, 1.0, f64::INFINITY);
        for i in 0..40 {
            f.add(f64::from(i) * 100.0, 0.0, 100.0, 2.0, KIND_ASTEROID);
        }
        let ship = f.add(0.0, 0.0, 100.0, 5.0, 0);
        f.evaluate();
        assert_matches_reference(&f);
        assert_eq!(f.get_rocks(ship), 40);

        // Non-finite object positions and negative-NaN asteroid distance.
        let neg_nan = f64::from_bits(0xfff8_0000_0000_0000);
        assert!(neg_nan.is_nan() && neg_nan.is_sign_negative());
        let mut f = SensorField::new();
        f.clear(100.0, 1.0, f64::INFINITY);
        // Asteroid with -NaN distance sorts first under total_cmp; must not break occlusion early.
        f.add(neg_nan, 0.0, 0.0, 10.0, KIND_ASTEROID);
        // Occluding asteroid in front of ship.
        f.add(0.0, 0.0, 500.0, 20.0, KIND_ASTEROID);
        // Enough extra asteroids to activate rock_grid (> 27).
        for i in 0..35 {
            f.add(1000.0 + f64::from(i) * 10.0, 0.0, 500.0, 5.0, KIND_ASTEROID);
        }
        let ship = f.add(0.0, 0.0, 1000.0, 10.0, 0);
        let _nan_ship = f.add(f64::NAN, 0.0, 1000.0, 10.0, 0);
        let _inf_ship = f.add(f64::INFINITY, 0.0, 1000.0, 10.0, 0);
        f.evaluate();
        assert_matches_reference(&f);
        assert_eq!(f.get_em(ship), 0.0);
        assert_eq!(f.get_by(ship), BY_ASTEROID);
    }

    #[test]
    fn benchmark_dense_belt_evaluate_and_group_candidates() {
        use std::time::Instant;

        let mut f = SensorField::new();
        populate_dense_belt(&mut f, 0xDEAD_BEEF, 500, 100);
        let mut rng = Lcg(0x0123_4567_89AB_CDEF);
        f.clear_candidates();
        for _ in 0..100 {
            f.add_candidate(
                rng.next_range(-1_000.0, 1_000.0),
                rng.next_range(-1_000.0, 1_000.0),
                rng.next_range(-1_000.0, 1_000.0),
            );
        }

        // Warm up reusable buffers once before timing.
        f.evaluate();
        assert_matches_reference(&f);
        assert_groups_match_reference(&mut f, 3.0);

        let iters = 30;

        let t0 = Instant::now();
        let mut ref_rocks = 0u64;
        for _ in 0..iters {
            let out = reference_evaluate(&f.objs, f.rock, f.cos_glare, f.glare_min);
            ref_rocks += out.iter().map(|e| u64::from(e.rocks)).sum::<u64>();
        }
        let ref_eval_elapsed = t0.elapsed();

        let t1 = Instant::now();
        let mut opt_rocks = 0u64;
        for _ in 0..iters {
            f.evaluate();
            opt_rocks += (0..f.get_count())
                .map(|i| u64::from(f.get_rocks(i)))
                .sum::<u64>();
        }
        let opt_eval_elapsed = t1.elapsed();
        assert_eq!(opt_rocks, ref_rocks);

        let t2 = Instant::now();
        let mut ref_groups = 0u64;
        for _ in 0..iters {
            let (count, _) = reference_group_candidates(&f.cand, 3.0);
            ref_groups += u64::from(count);
        }
        let ref_group_elapsed = t2.elapsed();

        let t3 = Instant::now();
        let mut opt_groups = 0u64;
        for _ in 0..iters {
            opt_groups += u64::from(f.group_candidates(3.0));
        }
        let opt_group_elapsed = t3.elapsed();
        assert_eq!(opt_groups, ref_groups);

        eprintln!(
            "SensorField benchmark ({iters} iters, 500 asteroids, 100 objects, 100 candidates):\n\
             \tevaluate:         linear={ref_eval_elapsed:?}, indexed={opt_eval_elapsed:?}\n\
             \tgroup_candidates: linear={ref_group_elapsed:?}, flat={opt_group_elapsed:?}"
        );
    }
}
