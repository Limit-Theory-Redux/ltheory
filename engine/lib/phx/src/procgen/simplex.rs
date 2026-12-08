//! Seeded simplex noise in 2D and 3D (after Stefan Gustavson's reference implementation), values in
//! about -1..1.

use crate::math::Rng;

const GRAD3: [[f64; 3]; 12] = [
    [1.0, 1.0, 0.0],
    [-1.0, 1.0, 0.0],
    [1.0, -1.0, 0.0],
    [-1.0, -1.0, 0.0],
    [1.0, 0.0, 1.0],
    [-1.0, 0.0, 1.0],
    [1.0, 0.0, -1.0],
    [-1.0, 0.0, -1.0],
    [0.0, 1.0, 1.0],
    [0.0, -1.0, 1.0],
    [0.0, 1.0, -1.0],
    [0.0, -1.0, -1.0],
];

/// Simplex noise with its own shuffled permutation.
#[derive(Clone)]
pub struct Simplex {
    perm: [u8; 512],
}

impl Simplex {
    pub fn new(seed: u64) -> Self {
        let mut rng = Rng::new(seed);
        let mut p: [u8; 256] = std::array::from_fn(|i| i as u8);
        for i in (1..256).rev() {
            let j = ((rng.get_uniform() * (i + 1) as f64) as usize).min(i);
            p.swap(i, j);
        }
        let perm = std::array::from_fn(|i| p[i & 255]);
        Self { perm }
    }

    #[inline]
    fn hash(&self, i: i64) -> usize {
        self.perm[(i & 511) as usize] as usize
    }

    #[inline]
    fn grad(&self, i: i64, j: i64, k: i64) -> &[f64; 3] {
        let h = self.hash(i + self.hash(j + self.hash(k) as i64) as i64);
        &GRAD3[h % 12]
    }

    pub fn noise2(&self, x: f64, y: f64) -> f64 {
        let f2 = 0.5 * (3f64.sqrt() - 1.0);
        let g2 = (3.0 - 3f64.sqrt()) / 6.0;
        let s = (x + y) * f2;
        let i = (x + s).floor();
        let j = (y + s).floor();
        let t = (i + j) * g2;
        let x0 = x - (i - t);
        let y0 = y - (j - t);
        let (i1, j1) = if x0 > y0 { (1, 0) } else { (0, 1) };
        let x1 = x0 - i1 as f64 + g2;
        let y1 = y0 - j1 as f64 + g2;
        let x2 = x0 - 1.0 + 2.0 * g2;
        let y2 = y0 - 1.0 + 2.0 * g2;
        let (ii, jj) = (i as i64 & 255, j as i64 & 255);
        let mut n = 0.0;
        for (cx, cy, oi, oj) in [(x0, y0, 0, 0), (x1, y1, i1, j1), (x2, y2, 1, 1)] {
            let t = 0.5 - cx * cx - cy * cy;
            if t > 0.0 {
                let g = self.grad(ii + oi, jj + oj, 0);
                let t2 = t * t;
                n += t2 * t2 * (g[0] * cx + g[1] * cy);
            }
        }
        70.0 * n
    }

    pub fn noise3(&self, x: f64, y: f64, z: f64) -> f64 {
        const F3: f64 = 1.0 / 3.0;
        const G3: f64 = 1.0 / 6.0;
        let s = (x + y + z) * F3;
        let i = (x + s).floor();
        let j = (y + s).floor();
        let k = (z + s).floor();
        let t = (i + j + k) * G3;
        let x0 = x - (i - t);
        let y0 = y - (j - t);
        let z0 = z - (k - t);
        let (o1, o2) = if x0 >= y0 {
            if y0 >= z0 {
                ([1, 0, 0], [1, 1, 0])
            } else if x0 >= z0 {
                ([1, 0, 0], [1, 0, 1])
            } else {
                ([0, 0, 1], [1, 0, 1])
            }
        } else if y0 < z0 {
            ([0, 0, 1], [0, 1, 1])
        } else if x0 < z0 {
            ([0, 1, 0], [0, 1, 1])
        } else {
            ([0, 1, 0], [1, 1, 0])
        };
        let (ii, jj, kk) = (i as i64 & 255, j as i64 & 255, k as i64 & 255);
        let corners = [
            ([0, 0, 0], 0.0),
            (o1, G3),
            (o2, 2.0 * G3),
            ([1, 1, 1], 3.0 * G3),
        ];
        let mut n = 0.0;
        for (o, g) in corners {
            let cx = x0 - o[0] as f64 + g;
            let cy = y0 - o[1] as f64 + g;
            let cz = z0 - o[2] as f64 + g;
            let t = 0.6 - cx * cx - cy * cy - cz * cz;
            if t > 0.0 {
                let gr = self.grad(ii + o[0], jj + o[1], kk + o[2]);
                let t2 = t * t;
                n += t2 * t2 * (gr[0] * cx + gr[1] * cy + gr[2] * cz);
            }
        }
        32.0 * n
    }

    /// Fractal noise: `octaves` layers, each at twice the frequency and half the amplitude of the
    /// last, normalised back to about -1..1. `z` is `None` in 2D.
    pub fn fbm(&self, x: f64, y: f64, z: Option<f64>, octaves: u32) -> f64 {
        let (mut sum, mut amp, mut norm, mut f) = (0.0, 1.0, 0.0, 1.0);
        for _ in 0..octaves.max(1) {
            sum += amp
                * match z {
                    Some(z) => self.noise3(x * f, y * f, z * f),
                    None => self.noise2(x * f, y * f),
                };
            norm += amp;
            amp *= 0.5;
            f *= 2.0;
        }
        sum / norm
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn noise_is_bounded_and_seeded() {
        let a = Simplex::new(1);
        let b = Simplex::new(2);
        let mut differs = false;
        for i in 0..2000 {
            let (x, y, z) = (i as f64 * 0.137, i as f64 * 0.071 - 3.0, i as f64 * 0.033);
            let n2 = a.noise2(x, y);
            let n3 = a.noise3(x, y, z);
            assert!((-1.01..=1.01).contains(&n2), "noise2 {n2}");
            assert!((-1.01..=1.01).contains(&n3), "noise3 {n3}");
            assert_eq!(n2, Simplex::new(1).noise2(x, y));
            differs |= (n2 - b.noise2(x, y)).abs() > 1e-9;
        }
        assert!(differs);
    }
}
