//! A scalar field over a galaxy, built from terms: shape primitives that add up and noise that adds
//! or scales. Positions are in galaxy units: the galaxy's radius is 1, z is the height above its
//! plane (0 in 2D). The galaxy generator (`script/Shared/Galaxy`) builds one per field (the density
//! systems are placed by, habitability, resources...) from a ruleset's terms.

use std::f64::consts::TAU;

use super::Simplex;

/// The kinds of a density field's terms. What `DensityField::add_term`'s parameters `a`..`f` mean
/// for each is listed there.
#[luajit_ffi_gen::luajit_ffi]
#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum DensityTermKind {
    Disc,
    Core,
    Arms,
    Bar,
    Ring,
    Clusters,
    Radial,
    Density,
    Constant,
}

#[derive(Clone)]
struct Term {
    kind: DensityTermKind,
    weight: f64,
    p: [f64; 6],
    /// Clusters: x, y, z, weight of each Gaussian.
    centres: Vec<[f64; 4]>,
}

#[derive(Clone)]
struct NoiseTerm {
    weight: f64,
    frequency: f64,
    octaves: u32,
    multiply: bool,
    offset: [f64; 3],
    noise: Simplex,
}

/// A field's terms. Shape terms add; noise terms add `weight * noise` or scale the sum by
/// `1 + weight * noise`. The value is at least 0.
#[derive(Clone)]
pub struct DensityField {
    dims: u32,
    terms: Vec<Term>,
    noises: Vec<NoiseTerm>,
}

/// 1 inside the galaxy's rim, falling smoothly to 0 a little outside it.
#[inline]
fn rim(r: f64) -> f64 {
    if r <= 0.85 {
        1.0
    } else if r >= 1.1 {
        0.0
    } else {
        let t = (r - 0.85) / 0.25;
        1.0 - t * t * (3.0 - 2.0 * t)
    }
}

/// Falloff with height above the plane.
#[inline]
fn height_falloff(z: f64, height: f64) -> f64 {
    if z == 0.0 {
        1.0
    } else {
        let h = if height > 0.0 { height } else { 0.08 };
        (-0.5 * (z / h) * (z / h)).exp()
    }
}

impl Term {
    /// What the term adds at a point; `r` is the distance from the axis, `density` the galaxy's
    /// density there (for Density terms).
    fn value(&self, x: f64, y: f64, z: f64, r: f64, density: f64) -> f64 {
        let p = &self.p;
        let w = self.weight;
        match self.kind {
            DensityTermKind::Disc => w * (-r / p[0]).exp() * rim(r) * height_falloff(z, p[1]),
            DensityTermKind::Core => {
                // Round, or flattened to a bulge `p[1]` high.
                let h = if p[1] > 0.0 { p[1] } else { p[0] };
                w * (-0.5 * (r * r / (p[0] * p[0]) + z * z / (h * h))).exp()
            }
            DensityTermKind::Arms => {
                let (count, twist, width, scale, height, offset) =
                    (p[0], p[1], p[2], p[3], p[4], p[5]);
                let theta = y.atan2(x) - offset - twist * r;
                let mut f = (theta * count / TAU).rem_euclid(1.0);
                if f > 0.5 {
                    f = 1.0 - f;
                }
                // Arms start a little out from the centre, where the core takes over.
                let start = if r < 0.08 { r / 0.08 } else { 1.0 };
                w * (-0.5 * (f / width) * (f / width)).exp()
                    * (-r / scale).exp()
                    * rim(r)
                    * start
                    * height_falloff(z, height)
            }
            DensityTermKind::Bar => {
                let (length, width, angle, height) = (p[0], p[1], p[2], p[3]);
                let (s, c) = angle.sin_cos();
                let u = (x * c + y * s) / length;
                let v = (-x * s + y * c) / width;
                w * (-0.5 * (u * u * u * u + v * v)).exp() * height_falloff(z, height)
            }
            DensityTermKind::Ring => {
                let d = (r - p[0]) / p[1];
                w * (-0.5 * d * d).exp() * height_falloff(z, p[2])
            }
            DensityTermKind::Clusters => {
                let s2 = 2.0 * p[0] * p[0];
                let sum: f64 = self
                    .centres
                    .iter()
                    .map(|c| {
                        let (dx, dy, dz) = (x - c[0], y - c[1], z - c[2]);
                        c[3] * (-(dx * dx + dy * dy + dz * dz) / s2).exp()
                    })
                    .sum();
                w * sum
            }
            DensityTermKind::Radial => w * (p[0] + (p[1] - p[0]) * r.min(1.0)),
            DensityTermKind::Density => w * density.max(0.0).powf(p[0]),
            DensityTermKind::Constant => w,
        }
    }

    fn is_shape(&self) -> bool {
        matches!(
            self.kind,
            DensityTermKind::Disc
                | DensityTermKind::Core
                | DensityTermKind::Arms
                | DensityTermKind::Bar
                | DensityTermKind::Ring
                | DensityTermKind::Clusters
        )
    }
}

impl DensityField {
    pub fn new(dims: u32) -> Self {
        Self {
            dims: if dims == 3 { 3 } else { 2 },
            terms: Vec::new(),
            noises: Vec::new(),
        }
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl DensityField {
    /// An empty field over a galaxy of `dims` dimensions (2 or 3).
    pub fn create(dims: u32) -> DensityField {
        DensityField::new(dims)
    }

    /// Adds a shape term. Its parameters, by kind:
    /// - Disc: `a` scale length, `b` half-thickness (3D)
    /// - Core: `a` Gaussian sigma, `b` its sigma in height (3D; 0: round)
    /// - Arms: `a` count, `b` twist (radians over the radius), `c` width (share of the gap between
    ///   arms), `d` scale length, `e` half-thickness, `f` offset angle
    /// - Bar: `a` half-length, `b` half-width, `c` angle, `d` half-thickness
    /// - Ring: `a` radius, `b` width, `c` half-thickness
    /// - Clusters: `a` sigma; its Gaussians come from `add_centre`
    /// - Radial: `a` value at the centre, `b` at the rim
    /// - Density: `a` power of the galaxy's density
    /// - Constant: none
    pub fn add_term(
        &mut self,
        kind: DensityTermKind,
        weight: f64,
        a: f64,
        b: f64,
        c: f64,
        d: f64,
        e: f64,
        f: f64,
    ) {
        self.terms.push(Term {
            kind,
            weight,
            p: [a, b, c, d, e, f],
            centres: Vec::new(),
        });
    }

    /// Adds a Gaussian at `x, y, z` of relative weight `w` to the last term (a Clusters term).
    pub fn add_centre(&mut self, x: f64, y: f64, z: f64, w: f64) {
        if let Some(term) = self.terms.last_mut() {
            term.centres.push([x, y, z, w]);
        }
    }

    /// Adds a noise term: fractal simplex noise of `octaves` at `frequency`, shifted by the offset,
    /// from `seed`. `multiply`: it scales the field by `1 + weight * noise`; else it adds
    /// `weight * noise`.
    pub fn add_noise(
        &mut self,
        weight: f64,
        frequency: f64,
        octaves: u32,
        multiply: bool,
        seed: u64,
        ox: f64,
        oy: f64,
        oz: f64,
    ) {
        self.noises.push(NoiseTerm {
            weight,
            frequency,
            octaves,
            multiply,
            offset: [ox, oy, oz],
            noise: Simplex::new(seed),
        });
    }

    /// The field's value at a point, at least 0; `density` is the galaxy's density there (0..1),
    /// for Density terms.
    pub fn sample(&self, x: f64, y: f64, z: f64, density: f64) -> f64 {
        let r = (x * x + y * y).sqrt();
        let mut sum: f64 = self
            .terms
            .iter()
            .map(|t| t.value(x, y, z, r, density))
            .sum();
        let mut scale = 1.0;
        for n in &self.noises {
            let f = n.frequency;
            let nz = if self.dims == 3 {
                Some(z * f + n.offset[2])
            } else {
                None
            };
            let v = n
                .noise
                .fbm(x * f + n.offset[0], y * f + n.offset[1], nz, n.octaves);
            if n.multiply {
                scale *= (1.0 + n.weight * v).max(0.0);
            } else {
                sum += n.weight * v;
            }
        }
        (sum * scale).max(0.0)
    }

    /// The index (from 0) of the shape term that adds most at the point, or -1 where none adds
    /// anything; for naming the galaxy's region a point lies in.
    pub fn region(&self, x: f64, y: f64, z: f64) -> i32 {
        let r = (x * x + y * y).sqrt();
        let mut best = -1;
        let mut best_value = 0.0;
        for (i, t) in self.terms.iter().enumerate() {
            if t.is_shape() {
                let v = t.value(x, y, z, r, 0.0);
                if v > best_value {
                    best = i as i32;
                    best_value = v;
                }
            }
        }
        best
    }
}

impl DensityField {
    /// The dimensions the field was built for.
    pub fn dims(&self) -> u32 {
        self.dims
    }
}

#[cfg(test)]
mod tests {
    use std::f64::consts::PI;

    use super::*;

    #[test]
    fn spiral_terms() {
        let mut field = DensityField::new(2);
        field.add_term(DensityTermKind::Core, 1.0, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0);
        field.add_term(DensityTermKind::Arms, 1.0, 2.0, 5.0, 0.15, 0.5, 0.0, 0.0);
        assert!(field.sample(0.0, 0.0, 0.0, 0.0) > field.sample(0.9, 0.0, 0.0, 0.0));
        assert_eq!(field.region(0.0, 0.01, 0.0), 0);
        assert!(field.sample(2.0, 0.0, 0.0, 0.0) < 1e-6);
        // On an arm (theta = twist * r) beats between arms.
        let r: f64 = 0.5;
        let on = field.sample(r * (5.0 * r).cos(), r * (5.0 * r).sin(), 0.0, 0.0);
        let off = field.sample(
            r * (5.0 * r + PI / 2.0).cos(),
            r * (5.0 * r + PI / 2.0).sin(),
            0.0,
            0.0,
        );
        assert!(on > 2.0 * off, "on {on} off {off}");
    }
}
