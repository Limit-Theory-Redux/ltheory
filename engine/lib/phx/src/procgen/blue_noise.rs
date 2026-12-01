//! Blue-noise placement of exactly `count` points against a density field, in 2D or 3D.
//!
//! Candidates are drawn by rejection against the density, so there are more where it is high; then
//! dart throwing keeps a candidate unless an earlier kept one lies within the pair's spacing, a
//! spacing that shrinks where the density is high (`scale * density^(-1/dims)`, clamped to
//! `max_spread` times the narrowest). A search over the scale finds the widest spacing that keeps at
//! least `count`, and the last kept beyond `count` are dropped. The result keeps a minimum distance
//! everywhere and follows the density.
//!
//! A seed-offset tiled blue-noise texture (projective blue noise) could replace the candidates and
//! the dart throwing later; the interface (a density in, `count` points out) stays the same.

use super::DensityField;
use crate::math::Rng;

/// Points placed by `BluePoints::sample`, with the density (over its peak) at each.
#[derive(Clone, Default)]
pub struct BluePoints {
    x: Vec<f64>,
    y: Vec<f64>,
    z: Vec<f64>,
    density: Vec<f64>,
}

struct Candidates {
    x: Vec<f64>,
    y: Vec<f64>,
    z: Vec<f64>,
    d: Vec<f64>,
    /// Spacing at scale 1.
    rel: Vec<f64>,
}

/// A uniform grid of cells over the candidates' box, as linked lists (`head` per cell, `next` per
/// candidate), so that a throw allocates nothing per cell.
struct Grid {
    cell: f64,
    min: [f64; 3],
    size: [i64; 3],
    head: Vec<u32>,
    next: Vec<u32>,
}

const NONE: u32 = u32::MAX;

impl Grid {
    fn new(cell: f64, radius: f64, height: f64, dims: u32, n: usize) -> Self {
        let side = ((2.0 * radius / cell).ceil() as i64).max(1) + 1;
        let depth = if dims == 3 {
            ((2.0 * height / cell).ceil() as i64).max(1) + 1
        } else {
            1
        };
        let cells = (side * side * depth) as usize;
        Self {
            cell,
            min: [-radius, -radius, -height],
            size: [side, side, depth],
            head: vec![NONE; cells],
            next: vec![NONE; n],
        }
    }

    #[inline]
    fn coords(&self, x: f64, y: f64, z: f64) -> [i64; 3] {
        [
            (((x - self.min[0]) / self.cell) as i64).clamp(0, self.size[0] - 1),
            (((y - self.min[1]) / self.cell) as i64).clamp(0, self.size[1] - 1),
            (((z - self.min[2]) / self.cell) as i64).clamp(0, self.size[2] - 1),
        ]
    }

    #[inline]
    fn index(&self, c: [i64; 3]) -> usize {
        ((c[2] * self.size[1] + c[1]) * self.size[0] + c[0]) as usize
    }

    fn insert(&mut self, i: u32, c: [i64; 3]) {
        let k = self.index(c);
        self.next[i as usize] = self.head[k];
        self.head[k] = i;
    }
}

impl Candidates {
    /// Dart throwing at `scale`: the kept candidates' indices, in the order kept.
    fn throw(&self, scale: f64, spread: f64, radius: f64, height: f64, dims: u32) -> Vec<u32> {
        let n = self.x.len();
        // Cells as wide as the widest spacing: neighbours lie in the 3 (x 3 x 3) cells around.
        let mut grid = Grid::new(scale * spread, radius, height, dims, n);
        let reach_z = if dims == 3 { 1 } else { 0 };
        let mut kept = Vec::new();
        for i in 0..n {
            let (x, y, z) = (self.x[i], self.y[i], self.z[i]);
            let ri = self.rel[i] * scale;
            let c = grid.coords(x, y, z);
            let mut ok = true;
            'search: for dz in -reach_z..=reach_z {
                let cz = c[2] + dz;
                if cz < 0 || cz >= grid.size[2] {
                    continue;
                }
                for dy in -1..=1 {
                    let cy = c[1] + dy;
                    if cy < 0 || cy >= grid.size[1] {
                        continue;
                    }
                    for dx in -1..=1 {
                        let cx = c[0] + dx;
                        if cx < 0 || cx >= grid.size[0] {
                            continue;
                        }
                        let mut j = grid.head[grid.index([cx, cy, cz])];
                        while j != NONE {
                            let ju = j as usize;
                            let s = 0.5 * (ri + self.rel[ju] * scale);
                            let (ex, ey, ez) = (x - self.x[ju], y - self.y[ju], z - self.z[ju]);
                            if ex * ex + ey * ey + ez * ez < s * s {
                                ok = false;
                                break 'search;
                            }
                            j = grid.next[ju];
                        }
                    }
                }
            }
            if ok {
                kept.push(i as u32);
                grid.insert(i as u32, c);
            }
        }
        kept
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl BluePoints {
    /// Exactly `count` points (fewer only if the density is 0 almost everywhere) within `radius` of
    /// the axis and, in 3D, `height` of the plane, by blue noise against `field`. `oversample`
    /// candidates are drawn per point wanted (default 6 when 0), and sparse places get spacings at
    /// most `max_spread` times the densest's (default 3 when 0). Deterministic from `seed`.
    pub fn sample(
        field: &DensityField,
        count: u32,
        radius: f64,
        height: f64,
        oversample: f64,
        max_spread: f64,
        seed: u64,
    ) -> BluePoints {
        let dims = field.dims();
        let count = count as usize;
        let height = if dims == 3 { height } else { 0.0 };
        let oversample = if oversample > 0.0 { oversample } else { 6.0 };
        let spread = if max_spread > 0.0 { max_spread } else { 3.0 };
        let mut rng = Rng::new(seed);
        let mut out = BluePoints::default();
        if count == 0 {
            return out;
        }

        let draw = |rng: &mut Rng| {
            let x = rng.get_uniform_range(-radius, radius);
            let y = rng.get_uniform_range(-radius, radius);
            let z = if dims == 3 {
                rng.get_uniform_range(-height, height)
            } else {
                0.0
            };
            (x, y, z)
        };

        // The density's peak, from a scatter of probes (a little above, so rejection stays fair).
        let mut peak: f64 = 0.0;
        for _ in 0..4000 {
            let (x, y, z) = draw(&mut rng);
            if x * x + y * y <= radius * radius {
                peak = peak.max(field.sample(x, y, z, 0.0));
            }
        }
        if peak <= 0.0 {
            peak = 1.0;
        }
        peak *= 1.15;

        // Candidates by rejection against the density.
        let wanted = ((count as f64 * oversample) as usize).max(count + 16);
        let mut cand = Candidates {
            x: Vec::with_capacity(wanted),
            y: Vec::with_capacity(wanted),
            z: Vec::with_capacity(wanted),
            d: Vec::with_capacity(wanted),
            rel: Vec::with_capacity(wanted),
        };
        let mut tries = 0usize;
        while cand.x.len() < wanted && tries < wanted * 400 {
            tries += 1;
            let (x, y, z) = draw(&mut rng);
            if x * x + y * y > radius * radius {
                continue;
            }
            let d = field.sample(x, y, z, 0.0);
            if d > 0.0 && rng.get_uniform() * peak < d {
                let rel = d / peak;
                cand.x.push(x);
                cand.y.push(y);
                cand.z.push(z);
                cand.d.push(rel);
                cand.rel.push(rel.powf(-1.0 / dims as f64).min(spread));
            }
        }

        // The widest scale that keeps `count`: bisect on a log scale around the even spacing.
        let volume = if dims == 3 {
            std::f64::consts::PI * radius * radius * 2.0 * height
        } else {
            std::f64::consts::PI * radius * radius
        };
        let even = (volume / count as f64).powf(1.0 / dims as f64);
        let (mut lo, mut hi) = (even * 0.05, even * 1.5);
        let mut best = cand.throw(hi, spread, radius, height, dims);
        if best.len() < count {
            best = Vec::new();
            for _ in 0..14 {
                let mid = (lo * hi).sqrt();
                let kept = cand.throw(mid, spread, radius, height, dims);
                if kept.len() >= count {
                    lo = mid;
                    best = kept;
                } else {
                    hi = mid;
                }
            }
            if best.is_empty() {
                best = cand.throw(lo, spread, radius, height, dims);
            }
        }

        for &i in best.iter().take(count) {
            let i = i as usize;
            out.x.push(cand.x[i]);
            out.y.push(cand.y[i]);
            out.z.push(cand.z[i]);
            out.density.push(cand.d[i]);
        }
        out
    }

    /// Points placed.
    pub fn count(&self) -> u32 {
        self.x.len() as u32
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

    /// The density at the `i`th point, over the field's peak (about 0..1).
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
                let a = BluePoints::sample(&f, count, 1.0, 0.12, 0.0, 0.0, 3);
                let b = BluePoints::sample(&f, count, 1.0, 0.12, 0.0, 0.0, 3);
                assert_eq!(a.count(), count, "dims {dims} count {count}");
                assert_eq!(a.x, b.x);
                // No two points on top of each other.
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
}
