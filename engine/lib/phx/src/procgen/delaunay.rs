//! Delaunay triangulation of points in 2D (triangles) and 3D (tetrahedra), Bowyer-Watson: each point
//! removes the simplices whose circumsphere holds it and fills the hole with new ones to it. Points
//! go in sorted along x, and a simplex whose circumsphere ends left of the current point is finished
//! (no later point can fall in it), so each insertion only tests the open ones.
//!
//! The result is the triangulation's edges, each with whether it lies on the outer boundary (an edge
//! of only one triangle in 2D, an edge of a face of only one tetrahedron in 3D), and which points lie
//! on the convex hull (exactly in 2D; in 3D the corners of the faces of only one tetrahedron).

use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};

/// A hasher for integer keys (edges and faces packed into a u64).
#[derive(Default)]
struct KeyHasher(u64);

impl Hasher for KeyHasher {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        for &b in bytes {
            self.0 = (self.0 ^ b as u64).wrapping_mul(0x100000001b3);
        }
    }

    fn write_u64(&mut self, v: u64) {
        self.0 = (v ^ (v >> 29)).wrapping_mul(0xbf58476d1ce4e5b9);
        self.0 ^= self.0 >> 32;
    }
}

type KeyMap<V> = HashMap<u64, V, BuildHasherDefault<KeyHasher>>;

/// The edges of a Delaunay triangulation.
#[derive(Clone, Default)]
pub struct Triangulation {
    a: Vec<u32>,
    b: Vec<u32>,
    boundary: Vec<bool>,
    hull: Vec<bool>,
}

/// Points scaled into about -1..1 around their centre (well-conditioned circumspheres), and four
/// super-simplex corners well outside.
fn normalise(xs: &[f64], ys: &[f64], zs: Option<&[f64]>) -> Vec<[f64; 3]> {
    let n = xs.len();
    let mut lo = [f64::INFINITY; 3];
    let mut hi = [f64::NEG_INFINITY; 3];
    for i in 0..n {
        let p = [xs[i], ys[i], zs.map_or(0.0, |z| z[i])];
        for k in 0..3 {
            lo[k] = lo[k].min(p[k]);
            hi[k] = hi[k].max(p[k]);
        }
    }
    let span = (0..3).map(|k| hi[k] - lo[k]).fold(1e-9, f64::max) * 0.5;
    (0..n)
        .map(|i| {
            let p = [xs[i], ys[i], zs.map_or(0.0, |z| z[i])];
            std::array::from_fn(|k| (p[k] - 0.5 * (lo[k] + hi[k])) / span)
        })
        .collect()
}

/// Which points lie on the convex hull of the plane's points (Andrew's monotone chain; points on a
/// hull edge between two corners count too).
fn hull2(p: &[[f64; 3]], n: usize) -> Vec<bool> {
    let mut hull = vec![false; n];
    if n <= 3 {
        hull.iter_mut().for_each(|h| *h = true);
        return hull;
    }
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_by(|&a, &b| {
        p[a][0]
            .total_cmp(&p[b][0])
            .then(p[a][1].total_cmp(&p[b][1]))
    });
    let cross = |o: usize, a: usize, b: usize| {
        (p[a][0] - p[o][0]) * (p[b][1] - p[o][1]) - (p[a][1] - p[o][1]) * (p[b][0] - p[o][0])
    };
    let mut chain: Vec<usize> = Vec::with_capacity(2 * n);
    for pass in 0..2 {
        let start = chain.len();
        let iter: Box<dyn Iterator<Item = &usize>> = if pass == 0 {
            Box::new(order.iter())
        } else {
            Box::new(order.iter().rev())
        };
        for &i in iter {
            while chain.len() >= start + 2
                && cross(chain[chain.len() - 2], chain[chain.len() - 1], i) < 0.0
            {
                chain.pop();
            }
            chain.push(i);
        }
    }
    for i in chain {
        hull[i] = true;
    }
    hull
}

/// Point indices sorted by x.
fn sweep_order(p: &[[f64; 3]], n: usize) -> Vec<usize> {
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_by(|&a, &b| p[a][0].total_cmp(&p[b][0]).then(a.cmp(&b)));
    order
}

#[derive(Clone, Copy)]
struct Simplex<const K: usize> {
    v: [u32; K],
    centre: [f64; 3],
    r2: f64,
    /// The circumsphere's right end.
    right: f64,
}

fn edge_key(u: u32, v: u32) -> u64 {
    let (u, v) = if u < v { (u, v) } else { (v, u) };
    ((u as u64) << 32) | v as u64
}

/// A face packed into a u64, 21 bits a corner (up to 2 million points).
fn face_key(mut f: [u32; 3]) -> u64 {
    f.sort_unstable();
    ((f[0] as u64) << 42) | ((f[1] as u64) << 21) | f[2] as u64
}

fn face_of(key: u64) -> [u32; 3] {
    [
        (key >> 42) as u32,
        ((key >> 21) & 0x1f_ffff) as u32,
        (key & 0x1f_ffff) as u32,
    ]
}

impl Triangulation {
    fn from_keys(mut keys: Vec<u64>, boundary: &KeyMap<bool>, hull: Vec<bool>) -> Self {
        keys.sort_unstable();
        let mut t = Triangulation {
            hull,
            ..Default::default()
        };
        for key in keys {
            t.a.push((key >> 32) as u32);
            t.b.push((key & 0xffff_ffff) as u32);
            t.boundary
                .push(boundary.get(&key).copied().unwrap_or(false));
        }
        t
    }

    pub fn triangulate2(xs: &[f64], ys: &[f64]) -> Self {
        let n = xs.len().min(ys.len());
        if n < 2 {
            return Self::default();
        }
        let mut p = normalise(&xs[..n], &ys[..n], None);
        const S: f64 = 40.0;
        p.push([-S, -S, 0.0]);
        p.push([S, -S, 0.0]);
        p.push([0.0, S, 0.0]);

        let make = |v: [u32; 3], p: &[[f64; 3]]| -> Simplex<3> {
            let [a, b, c] = v.map(|i| p[i as usize]);
            let d = 2.0 * (a[0] * (b[1] - c[1]) + b[0] * (c[1] - a[1]) + c[0] * (a[1] - b[1]));
            if d == 0.0 {
                return Simplex {
                    v,
                    centre: a,
                    r2: f64::INFINITY,
                    right: f64::INFINITY,
                };
            }
            let (a2, b2, c2) = (
                a[0] * a[0] + a[1] * a[1],
                b[0] * b[0] + b[1] * b[1],
                c[0] * c[0] + c[1] * c[1],
            );
            let ux = (a2 * (b[1] - c[1]) + b2 * (c[1] - a[1]) + c2 * (a[1] - b[1])) / d;
            let uy = (a2 * (c[0] - b[0]) + b2 * (a[0] - c[0]) + c2 * (b[0] - a[0])) / d;
            let r2 = (a[0] - ux).powi(2) + (a[1] - uy).powi(2);
            Simplex {
                v,
                centre: [ux, uy, 0.0],
                r2,
                right: ux + r2.sqrt(),
            }
        };

        let mut open = vec![make([n as u32, n as u32 + 1, n as u32 + 2], &p)];
        let mut done: Vec<[u32; 3]> = Vec::new();
        let mut rim: KeyMap<u32> = KeyMap::default();
        let mut rim_list: Vec<u64> = Vec::new();
        for q in sweep_order(&p, n) {
            let [x, y, _] = p[q];
            rim_list.clear();
            let mut i = 0;
            while i < open.len() {
                let s = open[i];
                if s.right < x {
                    done.push(s.v);
                    open.swap_remove(i);
                    continue;
                }
                let (dx, dy) = (x - s.centre[0], y - s.centre[1]);
                if dx * dx + dy * dy < s.r2 {
                    let [a, b, c] = s.v;
                    for (u, v) in [(a, b), (b, c), (c, a)] {
                        let key = edge_key(u, v);
                        let count = rim.entry(key).or_insert(0);
                        if *count == 0 {
                            rim_list.push(key);
                        }
                        *count += 1;
                    }
                    open.swap_remove(i);
                } else {
                    i += 1;
                }
            }
            for &key in &rim_list {
                if rim.remove(&key) == Some(1) {
                    open.push(make(
                        [(key >> 32) as u32, (key & 0xffff_ffff) as u32, q as u32],
                        &p,
                    ));
                }
            }
        }
        done.extend(open.iter().map(|s| s.v));

        let mut triangles: KeyMap<u32> = KeyMap::default();
        let mut keys = Vec::new();
        for v in done {
            if v.iter().all(|&i| (i as usize) < n) {
                for (u, w) in [(v[0], v[1]), (v[1], v[2]), (v[2], v[0])] {
                    let key = edge_key(u, w);
                    let count = triangles.entry(key).or_insert(0);
                    if *count == 0 {
                        keys.push(key);
                    }
                    *count += 1;
                }
            }
        }
        let boundary: KeyMap<bool> = triangles.iter().map(|(&k, &c)| (k, c == 1)).collect();
        Self::from_keys(keys, &boundary, hull2(&p, n))
    }

    pub fn triangulate3(xs: &[f64], ys: &[f64], zs: &[f64]) -> Self {
        let n = xs.len().min(ys.len()).min(zs.len());
        if n < 2 {
            return Self::default();
        }
        let mut p = normalise(&xs[..n], &ys[..n], Some(&zs[..n]));
        const S: f64 = 40.0;
        p.push([S, S, S]);
        p.push([S, -S, -S]);
        p.push([-S, S, -S]);
        p.push([-S, -S, S]);

        let make = |v: [u32; 4], p: &[[f64; 3]]| -> Simplex<4> {
            let a = p[v[0] as usize];
            let rel = |i: usize| {
                let q = p[v[i] as usize];
                [q[0] - a[0], q[1] - a[1], q[2] - a[2]]
            };
            let (b, c, d) = (rel(1), rel(2), rel(3));
            let cross = |u: [f64; 3], w: [f64; 3]| {
                [
                    u[1] * w[2] - u[2] * w[1],
                    u[2] * w[0] - u[0] * w[2],
                    u[0] * w[1] - u[1] * w[0],
                ]
            };
            let (cd, db, bc) = (cross(c, d), cross(d, b), cross(b, c));
            let det = 2.0 * (b[0] * cd[0] + b[1] * cd[1] + b[2] * cd[2]);
            if det.abs() < 1e-14 {
                return Simplex {
                    v,
                    centre: a,
                    r2: f64::INFINITY,
                    right: f64::INFINITY,
                };
            }
            let len2 = |u: [f64; 3]| u[0] * u[0] + u[1] * u[1] + u[2] * u[2];
            let (b2, c2, d2) = (len2(b), len2(c), len2(d));
            let o: [f64; 3] = std::array::from_fn(|k| (b2 * cd[k] + c2 * db[k] + d2 * bc[k]) / det);
            let r2 = len2(o);
            Simplex {
                v,
                centre: [a[0] + o[0], a[1] + o[1], a[2] + o[2]],
                r2,
                right: a[0] + o[0] + r2.sqrt(),
            }
        };

        let s0 = n as u32;
        let mut open = vec![make([s0, s0 + 1, s0 + 2, s0 + 3], &p)];
        let mut done: Vec<[u32; 4]> = Vec::new();
        let mut hole: KeyMap<u32> = KeyMap::default();
        let mut hole_list: Vec<u64> = Vec::new();
        for q in sweep_order(&p, n) {
            let [x, y, z] = p[q];
            hole_list.clear();
            let mut i = 0;
            while i < open.len() {
                let s = open[i];
                if s.right < x {
                    done.push(s.v);
                    open.swap_remove(i);
                    continue;
                }
                let (dx, dy, dz) = (x - s.centre[0], y - s.centre[1], z - s.centre[2]);
                if dx * dx + dy * dy + dz * dz < s.r2 {
                    let [a, b, c, d] = s.v;
                    for f in [[a, b, c], [a, b, d], [a, c, d], [b, c, d]] {
                        let key = face_key(f);
                        let count = hole.entry(key).or_insert(0);
                        if *count == 0 {
                            hole_list.push(key);
                        }
                        *count += 1;
                    }
                    open.swap_remove(i);
                } else {
                    i += 1;
                }
            }
            for &key in &hole_list {
                if hole.remove(&key) == Some(1) {
                    let [u, v, w] = face_of(key);
                    open.push(make([u, v, w, q as u32], &p));
                }
            }
        }
        done.extend(open.iter().map(|s| s.v));

        let mut faces: KeyMap<u32> = KeyMap::default();
        let mut seen: KeyMap<bool> = KeyMap::default();
        let mut keys = Vec::new();
        for v in done {
            if v.iter().all(|&i| (i as usize) < n) {
                let [a, b, c, d] = v;
                for (u, w) in [(a, b), (a, c), (a, d), (b, c), (b, d), (c, d)] {
                    let key = edge_key(u, w);
                    if seen.insert(key, false).is_none() {
                        keys.push(key);
                    }
                }
                for f in [[a, b, c], [a, b, d], [a, c, d], [b, c, d]] {
                    *faces.entry(face_key(f)).or_insert(0) += 1;
                }
            }
        }
        let mut hull = vec![false; n];
        for (&key, &count) in &faces {
            if count == 1 {
                let [u, v, w] = face_of(key);
                for (s, t) in [(u, v), (u, w), (v, w)] {
                    seen.insert(edge_key(s, t), true);
                }
                for c in [u, v, w] {
                    hull[c as usize] = true;
                }
            }
        }
        Self::from_keys(keys, &seen, hull)
    }
}

#[luajit_ffi_gen::luajit_ffi]
impl Triangulation {
    /// The Delaunay triangulation of points `xs[i], ys[i]`.
    pub fn create2(xs: &[f64], ys: &[f64]) -> Triangulation {
        Triangulation::triangulate2(xs, ys)
    }

    /// The Delaunay tetrahedralisation of points `xs[i], ys[i], zs[i]`.
    pub fn create3(xs: &[f64], ys: &[f64], zs: &[f64]) -> Triangulation {
        Triangulation::triangulate3(xs, ys, zs)
    }

    /// Edges, each between two points (indices from 0, `edge_a < edge_b`), sorted.
    pub fn edge_count(&self) -> u32 {
        self.a.len() as u32
    }

    pub fn edge_a(&self, i: u32) -> u32 {
        self.a[i as usize]
    }

    pub fn edge_b(&self, i: u32) -> u32 {
        self.b[i as usize]
    }

    /// Whether the edge lies on the triangulation's outer boundary.
    pub fn is_boundary(&self, i: u32) -> bool {
        self.boundary[i as usize]
    }

    /// Points triangulated.
    pub fn point_count(&self) -> u32 {
        self.hull.len() as u32
    }

    /// Whether the `i`th point (from 0) lies on the convex hull.
    pub fn is_hull(&self, i: u32) -> bool {
        self.hull.get(i as usize).copied().unwrap_or(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::Rng;

    fn points(n: usize, seed: u64) -> (Vec<f64>, Vec<f64>, Vec<f64>) {
        let mut rng = Rng::new(seed);
        let xs = (0..n).map(|_| rng.get_uniform()).collect();
        let ys = (0..n).map(|_| rng.get_uniform()).collect();
        let zs = (0..n).map(|_| rng.get_uniform()).collect();
        (xs, ys, zs)
    }

    /// Whether every point is reached over the edges.
    fn connected(t: &Triangulation, n: usize) -> bool {
        let mut adj = vec![Vec::new(); n];
        for i in 0..t.a.len() {
            adj[t.a[i] as usize].push(t.b[i] as usize);
            adj[t.b[i] as usize].push(t.a[i] as usize);
        }
        let mut seen = vec![false; n];
        let mut stack = vec![0];
        seen[0] = true;
        while let Some(s) = stack.pop() {
            for &o in &adj[s] {
                if !seen[o] {
                    seen[o] = true;
                    stack.push(o);
                }
            }
        }
        seen.iter().all(|&s| s)
    }

    #[test]
    fn planar_edge_count() {
        // A triangulation of n points with h on the hull has 3n - 3 - h edges, h of them boundary.
        let (xs, ys, _) = points(500, 5);
        let t = Triangulation::triangulate2(&xs, &ys);
        let h = t.boundary.iter().filter(|&&b| b).count();
        assert!(h >= 3);
        // The hull's corners all lie on the boundary (which may also take in a few points just
        // inside the hull, where it bends in).
        let corners = t.hull.iter().filter(|&&c| c).count();
        assert!(corners >= 3 && corners <= h);
        for (i, &on) in t.hull.iter().enumerate() {
            if on {
                let i = i as u32;
                assert!((0..t.a.len()).any(|e| t.boundary[e] && (t.a[e] == i || t.b[e] == i)));
            }
        }
        assert_eq!(t.a.len(), 3 * 500 - 3 - h);
        assert!(connected(&t, 500));
    }

    #[test]
    fn edges_sorted_and_connected() {
        let (xs, ys, _) = points(200, 9);
        let t = Triangulation::triangulate2(&xs, &ys);
        assert!(connected(&t, 200));
        assert!(t.a.iter().zip(&t.b).all(|(a, b)| a < b));
    }

    #[test]
    fn tetrahedra_connect_everything() {
        let (xs, ys, zs) = points(1000, 3);
        let t = Triangulation::triangulate3(&xs, &ys, &zs);
        assert!(connected(&t, 1000));
        // About 7 edges per point in a 3D Delaunay triangulation of uniform points.
        let per = t.a.len() as f64 / 1000.0;
        assert!((5.0..9.0).contains(&per), "edges per point {per}");
        assert!(t.boundary.iter().any(|&b| b));
    }
}
