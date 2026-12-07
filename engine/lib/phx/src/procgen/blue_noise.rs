//! Blue-noise placement of exactly `count` points against a density field, in 2D or 3D:
//!
//! 1. Candidates: uniform Poisson-disc samples (Bridson) over the domain, clearly more than `count`
//!    (`candidates_per_point` times as many).
//! 2. Void-and-cluster thinning: each candidate's energy is the sum over the other remaining ones of
//!    `exp(-d^2 / (2 sigma^2))`, sigma `sigma_factor` candidate spacings. The candidate whose energy
//!    most exceeds its density-scaled target is removed, and its share taken off its neighbours'
//!    energies, until `count` remain. The target is the energy the remaining points would have,
//!    spread evenly, scaled by the density there over the mean (by `density_weight`: 0 spreads them
//!    evenly, 1 follows the density), so dense places keep more points.
//!
//! Candidates where the density is below `cutoff` of the mean are dropped first: places the density
//! leaves (near) empty are not part of the galaxy, and thinning alone would leave a sparse floor of
//! points there.
//!
//! The result keeps the candidates' minimum spacing everywhere and follows the density.

use std::cmp::Ordering;
use std::collections::BinaryHeap;

use super::DensityField;
use crate::math::Rng;

/// A candidate's score in the thinning heap: the largest first, the lower index on a tie.
struct Entry(f64, u32);

impl PartialEq for Entry {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for Entry {}

impl PartialOrd for Entry {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for Entry {
    fn cmp(&self, other: &Self) -> Ordering {
        self.0.total_cmp(&other.0).then(other.1.cmp(&self.1))
    }
}

/// Points placed by `BluePoints::sample`, with the density (over the candidates' peak) at each.
#[derive(Clone, Default)]
pub struct BluePoints {
    x: Vec<f64>,
    y: Vec<f64>,
    z: Vec<f64>,
    density: Vec<f64>,
    candidates: u32,
}

/// A uniform grid of cells over the domain's box: candidate indices per cell.
struct Grid {
    cell: f64,
    min: [f64; 3],
    size: [i64; 3],
    cells: Vec<Vec<u32>>,
}

impl Grid {
    fn new(cell: f64, radius: f64, height: f64) -> Self {
        let side = ((2.0 * radius / cell).ceil() as i64).max(1);
        let depth = ((2.0 * height / cell).ceil() as i64).max(1);
        Self {
            cell,
            min: [-radius, -radius, -height],
            size: [side, side, depth],
            cells: vec![Vec::new(); (side * side * depth) as usize],
        }
    }

    fn coords(&self, p: [f64; 3]) -> [i64; 3] {
        std::array::from_fn(|k| {
            (((p[k] - self.min[k]) / self.cell) as i64).clamp(0, self.size[k] - 1)
        })
    }

    fn insert(&mut self, i: u32, p: [f64; 3]) {
        let c = self.coords(p);
        let k = ((c[2] * self.size[1] + c[1]) * self.size[0] + c[0]) as usize;
        self.cells[k].push(i);
    }

    /// Calls `f` with every index in the cells within `reach` cells of `p`.
    fn around(&self, p: [f64; 3], reach: i64, mut f: impl FnMut(u32)) {
        let c = self.coords(p);
        for z in (c[2] - reach).max(0)..=(c[2] + reach).min(self.size[2] - 1) {
            for y in (c[1] - reach).max(0)..=(c[1] + reach).min(self.size[1] - 1) {
                for x in (c[0] - reach).max(0)..=(c[0] + reach).min(self.size[0] - 1) {
                    let k = ((z * self.size[1] + y) * self.size[0] + x) as usize;
                    for &i in &self.cells[k] {
                        f(i);
                    }
                }
            }
        }
    }
}

#[inline]
fn dist2(a: [f64; 3], b: [f64; 3]) -> f64 {
    (a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2) + (a[2] - b[2]).powi(2)
}

/// Uniform Poisson-disc samples at least `spacing` apart within `radius` of the axis and `height`
/// of the plane (Bridson: grow from active samples, `TRIES` attempts each).
fn poisson_disc(rng: &mut Rng, dims: u32, radius: f64, height: f64, spacing: f64) -> Vec<[f64; 3]> {
    const TRIES: u32 = 30;
    let inside = |p: [f64; 3]| p[0] * p[0] + p[1] * p[1] <= radius * radius && p[2].abs() <= height;
    // Cells no wider than spacing / sqrt(dims): at most one sample a cell; neighbours within 2 cells.
    let mut grid = Grid::new(spacing / (dims as f64).sqrt(), radius, height);
    let mut points: Vec<[f64; 3]> = Vec::new();
    let mut active: Vec<u32> = Vec::new();
    let first = [0.0, 0.0, 0.0];
    grid.insert(0, first);
    points.push(first);
    active.push(0);
    while !active.is_empty() {
        let slot = ((rng.get_uniform() * active.len() as f64) as usize).min(active.len() - 1);
        let base = points[active[slot] as usize];
        let mut placed = false;
        for _ in 0..TRIES {
            // A point between one and two spacings away, uniform in the shell's directions.
            let r = spacing * (1.0 + rng.get_uniform());
            let p = if dims == 3 {
                let d = rng.get_dir3();
                [
                    base[0] + r * d.x as f64,
                    base[1] + r * d.y as f64,
                    base[2] + r * d.z as f64,
                ]
            } else {
                let a = rng.get_angle();
                [base[0] + r * a.cos(), base[1] + r * a.sin(), 0.0]
            };
            if !inside(p) {
                continue;
            }
            let mut free = true;
            grid.around(p, 2, |j| {
                if free && dist2(p, points[j as usize]) < spacing * spacing {
                    free = false;
                }
            });
            if free {
                let i = points.len() as u32;
                grid.insert(i, p);
                points.push(p);
                active.push(i);
                placed = true;
                break;
            }
        }
        if !placed {
            active.swap_remove(slot);
        }
    }
    points
}

#[luajit_ffi_gen::luajit_ffi]
impl BluePoints {
    /// Exactly `count` points (fewer only when the candidates are fewer) within `radius` of the axis
    /// and, in 3D, `height` of the plane, by void-and-cluster thinning of Poisson-disc candidates
    /// against `field`. `candidates_per_point` (default 5 when 0), `sigma_factor` (the energy's
    /// Gaussian width in candidate spacings, default 1.9 when 0) and `density_weight` (0 even, 1
    /// following the density) tune it; candidates below `cutoff` times the mean density are dropped
    /// first. Deterministic from `seed`.
    pub fn sample(
        field: &DensityField,
        count: u32,
        radius: f64,
        height: f64,
        candidates_per_point: f64,
        sigma_factor: f64,
        density_weight: f64,
        cutoff: f64,
        seed: u64,
    ) -> BluePoints {
        let dims = field.dims();
        let count = count as usize;
        let height = if dims == 3 { height } else { 0.0 };
        let per_point = if candidates_per_point > 0.0 {
            candidates_per_point
        } else {
            5.0
        };
        let sigma_factor = if sigma_factor > 0.0 {
            sigma_factor
        } else {
            1.9
        };
        let mut out = BluePoints::default();
        if count == 0 {
            return out;
        }
        let mut rng = Rng::new(seed);

        // 1. Candidates. A maximal Poisson-disc set packs about 0.7 samples per spacing^dims of
        // volume; shrink the spacing until there are enough.
        let volume = if dims == 3 {
            std::f64::consts::PI * radius * radius * 2.0 * height
        } else {
            std::f64::consts::PI * radius * radius
        };
        let wanted = (count as f64 * per_point).max(count as f64 + 8.0);
        let mut spacing = (0.7 * volume / wanted).powf(1.0 / dims as f64);
        // No volume (a flat or negative height) leaves no room to separate points.
        if !(spacing > 0.0) || !spacing.is_finite() {
            return out;
        }
        let mut cand = poisson_disc(&mut rng, dims, radius, height, spacing);
        for _ in 0..4 {
            if cand.len() > count {
                break;
            }
            spacing *= 0.7;
            cand = poisson_disc(&mut rng, dims, radius, height, spacing);
        }
        // Dropped where the density is (nearly) zero, while enough remain.
        let mut dens: Vec<f64> = cand
            .iter()
            .map(|p| field.sample(p[0], p[1], p[2], 0.0))
            .collect();
        let floor = cutoff.max(0.0) * dens.iter().sum::<f64>() / dens.len().max(1) as f64;
        if dens.iter().filter(|&&d| d >= floor).count() > count {
            let mut i = 0;
            cand.retain(|_| {
                i += 1;
                dens[i - 1] >= floor
            });
            dens.retain(|&d| d >= floor);
        }
        let n = cand.len();
        out.candidates = n as u32;

        // 2. Void-and-cluster thinning.
        let peak = dens.iter().cloned().fold(0.0, f64::max).max(1e-12);
        let mean = (dens.iter().sum::<f64>() / n as f64).max(1e-12);
        let sigma = sigma_factor * spacing;
        let inv = 1.0 / (2.0 * sigma * sigma);
        let cutoff = 3.0 * sigma;
        let mut grid = Grid::new(cutoff, radius, height);
        for (i, &p) in cand.iter().enumerate() {
            grid.insert(i as u32, p);
        }
        let kernel = |a: [f64; 3], b: [f64; 3]| {
            let d2 = dist2(a, b);
            if d2 < cutoff * cutoff {
                (-d2 * inv).exp()
            } else {
                0.0
            }
        };
        let mut energy = vec![0.0; n];
        for i in 0..n {
            let p = cand[i];
            let mut e = 0.0;
            grid.around(p, 1, |j| {
                if j as usize != i {
                    e += kernel(p, cand[j as usize]);
                }
            });
            energy[i] = e;
        }
        // The energy `count` points spread evenly would each have, and each candidate's target.
        let even = count as f64 / volume
            * (2.0 * std::f64::consts::PI * sigma * sigma).powf(dims as f64 / 2.0);
        let target: Vec<f64> = dens
            .iter()
            .map(|&d| density_weight * even * d / mean)
            .collect();
        // The candidate furthest above its target goes first. Removals only lower energies, so a
        // heap entry's score is never below its candidate's current one: an entry popped with a
        // higher score than its candidate's now goes back with the current one, and the first one
        // popped that is current is the largest.
        let mut alive = vec![true; n];
        let mut heap: BinaryHeap<Entry> = (0..n)
            .map(|i| Entry(energy[i] - target[i], i as u32))
            .collect();
        let mut remaining = n;
        while remaining > count {
            let Some(Entry(score, i)) = heap.pop() else {
                break;
            };
            let gone = i as usize;
            if !alive[gone] {
                continue;
            }
            let now = energy[gone] - target[gone];
            if now < score {
                heap.push(Entry(now, i));
                continue;
            }
            alive[gone] = false;
            remaining -= 1;
            let p = cand[gone];
            grid.around(p, 1, |j| {
                let j = j as usize;
                if alive[j] {
                    energy[j] -= kernel(p, cand[j]);
                }
            });
        }
        // In candidate order.
        let active: Vec<u32> = (0..n as u32).filter(|&i| alive[i as usize]).collect();
        for i in active {
            let p = cand[i as usize];
            out.x.push(p[0]);
            out.y.push(p[1]);
            out.z.push(p[2]);
            out.density.push(dens[i as usize] / peak);
        }
        out
    }

    /// Points placed.
    pub fn count(&self) -> u32 {
        self.x.len() as u32
    }

    /// Candidates the points were thinned from.
    pub fn candidate_count(&self) -> u32 {
        self.candidates
    }

    /// The `i`th point's x (from 0).
    pub fn x(&self, i: u32) -> f64 {
        self.x[i as usize]
    }

    pub fn y(&self, i: u32) -> f64 {
        self.y[i as usize]
    }

    pub fn z(&self, i: u32) -> f64 {
        self.z[i as usize]
    }

    /// The density at the `i`th point, over the candidates' peak (0..1).
    pub fn density(&self, i: u32) -> f64 {
        self.density[i as usize]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::procgen::DensityTermKind;

    fn field(dims: u32) -> DensityField {
        let mut f = DensityField::new(dims);
        f.add_term(DensityTermKind::Core, 1.0, 0.15, 0.0, 0.0, 0.0, 0.0, 0.0);
        f.add_term(DensityTermKind::Disc, 0.4, 0.5, 0.1, 0.0, 0.0, 0.0, 0.0);
        f.add_noise(0.5, 3.0, 3, true, 7, 0.0, 0.0, 0.0);
        f
    }

    #[test]
    fn exact_count_deterministic_spaced() {
        for dims in [2, 3] {
            let f = field(dims);
            for count in [1, 25, 300, 1000] {
                let a = BluePoints::sample(&f, count, 1.0, 0.2, 0.0, 0.0, 1.0, 0.05, 3);
                let b = BluePoints::sample(&f, count, 1.0, 0.2, 0.0, 0.0, 1.0, 0.05, 3);
                assert_eq!(a.count(), count, "dims {dims} count {count}");
                assert!(a.candidate_count() > count);
                assert_eq!(a.x, b.x);
                assert_eq!(a.z, b.z);
                let n = a.count() as usize;
                for i in 0..n.min(200) {
                    for j in (i + 1)..n {
                        let d = (a.x[i] - a.x[j]).powi(2)
                            + (a.y[i] - a.y[j]).powi(2)
                            + (a.z[i] - a.z[j]).powi(2);
                        assert!(d > 1e-10);
                    }
                }
            }
        }
    }

    #[test]
    fn a_volume_without_height_places_nothing() {
        let f = field(3);
        for height in [0.0, -0.1] {
            let p = BluePoints::sample(&f, 100, 1.0, height, 0.0, 0.0, 1.0, 0.05, 3);
            assert_eq!(p.count(), 0, "height {height}");
        }
    }

    #[test]
    fn follows_the_density() {
        // More points near the dense core than the same area at the rim.
        let f = field(2);
        let p = BluePoints::sample(&f, 600, 1.0, 0.0, 0.0, 0.0, 1.0, 0.05, 11);
        let near = (0..p.count())
            .filter(|&i| p.x(i).hypot(p.y(i)) < 0.3)
            .count();
        let far = (0..p.count())
            .filter(|&i| {
                let r = p.x(i).hypot(p.y(i));
                (0.7..0.76).contains(&r)
            })
            .count();
        // The ring 0.7..0.76 has about the area of the disc of radius 0.3.
        assert!(near > 2 * far.max(1), "near {near} far {far}");
        // With no density weight, about even.
        let even = BluePoints::sample(&f, 600, 1.0, 0.0, 0.0, 0.0, 0.0, 0.05, 11);
        let near_even = (0..even.count())
            .filter(|&i| even.x(i).hypot(even.y(i)) < 0.3)
            .count();
        assert!(near_even < near, "even {near_even} weighted {near}");
    }
}
