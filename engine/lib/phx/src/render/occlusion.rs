//! A mesh's ambient occlusion at its vertices (`Mesh:computeAO`, `Mesh:aoJob`),
//! baked on a few threads of its own.
//!
//! Each triangle counts as a small disc that hides a part of the sky from a
//! vertex. The discs come as trees of nodes: seen from a vertex, a node that adds
//! little, or is small for its distance, counts as one, and any other gives way
//! to the nodes in it. Vertices that lie close together and face alike share a
//! walk through the trees, `LANES` at a time.

use std::sync::OnceLock;
use std::sync::mpsc::{Receiver, channel};

use rayon::prelude::*;

use super::Vertex;
use crate::math::Vec3;

/// The vertices that share a walk through the nodes.
const LANES: usize = 8;

/// A node further away than this many times its reach always counts as one.
const FAR: f32 = 4.0;

/// So does one whose most possible share of a vertex's sum, times the square of
/// its reach over its distance, is below this: what it is off by goes with both.
const SMALL: f32 = 3e-3;

/// The packets a thread takes at a time.
const PACKETS_PER_TURN: usize = 64;

/// A triangle as a disc of its area (over pi) at its middle.
#[derive(Clone, Copy)]
struct Disc {
    p: Vec3,
    area: f32,
    n: Vec3,
}

/// The discs of a part of a mesh as one: their middle, average area and mean
/// normal times their number, and how far they reach from the middle. A single
/// disc reaches nowhere, so it always counts as one.
#[derive(Clone, Copy)]
struct Node {
    p: Vec3,
    reach: f32,
    n: Vec3,
    area: f32,
    count: f32,
    /// The node after the last of those in it, which follow it.
    next: u32,
}

impl Node {
    fn of(discs: &[Disc]) -> Node {
        if let [disc] = discs {
            return Node {
                p: disc.p,
                reach: 0.0,
                n: disc.n,
                area: disc.area,
                count: 1.0,
                next: 0,
            };
        }
        let area: f32 = discs.iter().map(|d| d.area).sum();
        let count = discs.len() as f32;
        let p = discs.iter().map(|d| d.p * d.area).sum::<Vec3>() / area;
        let n = discs.iter().map(|d| d.n * d.area).sum::<Vec3>() / area;
        let reach = discs
            .iter()
            .map(|d| d.p.distance(p) + d.area.sqrt())
            .fold(0.0, f32::max);
        Node {
            p,
            reach,
            n: n * count,
            area: area / count,
            count,
            next: 0,
        }
    }
}

/// Which of the six ways along the axes `n` faces most.
fn facing(n: Vec3) -> usize {
    let a = n.abs();
    let axis = if a.x >= a.y && a.x >= a.z {
        0
    } else if a.y >= a.z {
        1
    } else {
        2
    };
    axis * 2 + usize::from(n[axis] < 0.0)
}

/// `items` split across the longest side of the box round their places, the first
/// `len` of them on the left.
fn split_at<T>(items: &mut [T], len: usize, place: impl Fn(&T) -> Vec3) -> (&mut [T], &mut [T]) {
    let (lo, hi) = items.iter().fold((Vec3::MAX, Vec3::MIN), |(lo, hi), item| {
        let p = place(item);
        (lo.min(p), hi.max(p))
    });
    let size = hi - lo;
    let axis = if size.x >= size.y && size.x >= size.z {
        0
    } else if size.y >= size.z {
        1
    } else {
        2
    };
    items.select_nth_unstable_by(len, |a, b| place(a)[axis].total_cmp(&place(b)[axis]));
    items.split_at_mut(len)
}

/// Adds the node of `discs` to `nodes`, and after it those of its four quarters.
fn add_nodes(discs: &mut [Disc], nodes: &mut Vec<Node>) {
    let at = nodes.len();
    nodes.push(Node::of(discs));
    if discs.len() > 1 {
        let (left, right) = split_at(discs, discs.len() / 2, |d| d.p);
        for half in [left, right] {
            if half.len() == 1 {
                add_nodes(half, nodes);
            } else {
                let (left, right) = split_at(half, half.len() / 2, |d| d.p);
                add_nodes(left, nodes);
                add_nodes(right, nodes);
            }
        }
    }
    nodes[at].next = nodes.len() as u32;
}

/// `discs` as six trees, one for each way they face (so the two sides of a wall
/// don't cancel out), one after the other: each node before those in it.
fn trees(discs: impl Iterator<Item = Disc>) -> Vec<Node> {
    let mut sides: [Vec<Disc>; 6] = Default::default();
    for disc in discs.filter(|d| d.area > 0.0) {
        sides[facing(disc.n)].push(disc);
    }
    let mut nodes = Vec::new();
    for side in sides.iter_mut().filter(|side| !side.is_empty()) {
        add_nodes(side, &mut nodes);
    }
    nodes
}

/// The triangles of a mesh as discs.
fn discs<'a>(vertices: &'a [Vertex], indices: &'a [i32]) -> impl Iterator<Item = Disc> + 'a {
    indices.chunks_exact(3).map(|t| {
        let [a, b, c] = [t[0], t[1], t[2]].map(|i| vertices[i as usize].p);
        let normal = Vec3::cross(c - a, b - a);
        let length = normal.length();
        Disc {
            p: (a + b + c) / 3.0,
            area: 0.5 * length / std::f32::consts::PI,
            n: if length > 1e-6 {
                normal / length
            } else {
                Vec3::X
            },
        }
    })
}

/// Orders the vertices `ids` so each run of `LANES` lies close together.
fn gather(vertices: &[Vertex], ids: &mut [u32]) {
    if ids.len() <= LANES {
        return;
    }
    let half = ids.len().div_ceil(LANES) / 2 * LANES;
    let (left, right) = split_at(ids, half, |&i| vertices[i as usize].p);
    gather(vertices, left);
    gather(vertices, right);
}

/// `LANES` vertices, one value for each in every array.
struct Packet {
    p: [[f32; LANES]; 3],
    n: [[f32; LANES]; 3],
}

impl Packet {
    /// The vertices `ids`; the last of them fills the lanes left over.
    fn of(vertices: &[Vertex], ids: &[u32]) -> Packet {
        let at = |lane: usize| &vertices[ids[lane.min(ids.len() - 1)] as usize];
        Packet {
            p: std::array::from_fn(|axis| std::array::from_fn(|lane| at(lane).p[axis])),
            n: std::array::from_fn(|axis| std::array::from_fn(|lane| at(lane).n[axis])),
        }
    }

    /// What all of `nodes` add at each vertex, and how many of them were looked at.
    fn occluded(&self, nodes: &[Node], radius: f32) -> ([f32; LANES], usize) {
        let mut total = [0.0; LANES];
        let (mut at, mut looked) = (0, 0);
        while let Some(node) = nodes.get(at) {
            looked += 1;
            let mut r = [[0.0; LANES]; 3];
            for ((r, p), middle) in r.iter_mut().zip(&self.p).zip(node.p.to_array()) {
                for (r, p) in r.iter_mut().zip(p) {
                    *r = middle - p;
                }
            }
            let (mut up, mut square) = ([0.0; LANES], [0.0; LANES]);
            for (r, n) in r.iter().zip(&self.n) {
                for lane in 0..LANES {
                    up[lane] += r[lane] * n[lane];
                    square[lane] += r[lane] * r[lane];
                }
            }
            // Behind every vertex: it hides nothing of what they see.
            if !up.iter().any(|&up| up > -node.reach) {
                at = node.next as usize;
                continue;
            }
            if node.reach > 0.0 && node.is_open(&up, &square, radius) {
                at += 1;
                continue;
            }
            for lane in 0..LANES {
                let square = square[lane] + 1e-16;
                let over = 1.0 / square.sqrt();
                let towards = r[0][lane] * node.n.x + r[1][lane] * node.n.y + r[2][lane] * node.n.z;
                let faces = (-towards * over).max(0.0);
                let sees = (4.0 * up[lane] * over).clamp(0.0, 1.0);
                let d = square / radius;
                let d = d * d;
                total[lane] += (1.0 - (d / (node.area + d)).sqrt()) * faces * sees;
            }
            at = node.next as usize;
        }
        (total, looked)
    }
}

impl Node {
    /// Whether it gives way to the nodes in it for any vertex that sees it, `up` over its plane
    /// and the root of `square` away.
    fn is_open(&self, up: &[f32; LANES], square: &[f32; LANES], radius: f32) -> bool {
        let near = (FAR * self.reach).powi(2);
        let reach = self.reach * self.reach;
        // Its share of the sum falls with the fourth power of the way to its nearest disc.
        let share = 0.5 * self.count * self.area * radius * radius;
        let mut open = false;
        for lane in 0..LANES {
            let way = (square[lane].sqrt() - self.reach).max(0.0);
            let way = (way * way) * (way * way);
            let most = share.min(self.count * way);
            open |= (up[lane] > -self.reach)
                & (square[lane] <= near)
                & (most * reach >= SMALL * square[lane] * way);
        }
        open
    }
}

/// The occlusion at each of `vertices`, 0 to 1 (none), of a mesh with these
/// triangles: `radius` is how far a hidden part of the sky still counts.
fn bake(vertices: &[Vertex], indices: &[i32], radius: f32) -> Vec<f32> {
    let nodes = trees(discs(vertices, indices));
    let mut sides: [Vec<u32>; 6] = Default::default();
    for (i, vertex) in vertices.iter().enumerate() {
        sides[facing(vertex.n)].push(i as u32);
    }
    let baked: Vec<([f32; LANES], &[u32])> = sides
        .par_iter_mut()
        .flat_map(|ids| {
            gather(vertices, ids);
            ids.par_chunks(LANES).with_min_len(PACKETS_PER_TURN)
        })
        .map(|ids| {
            let (total, _) = Packet::of(vertices, ids).occluded(&nodes, radius);
            (total.map(|total| (-2.0 * total.sqrt()).exp()), ids)
        })
        .collect();
    let mut result = vec![1.0; vertices.len()];
    for (values, ids) in baked {
        for (value, &i) in values.iter().zip(ids) {
            result[i as usize] = *value;
        }
    }
    result
}

/// The threads of the bakes: under half of the processor's, so the game keeps
/// its own. None when they can't be made.
fn pool() -> Option<&'static rayon::ThreadPool> {
    static POOL: OnceLock<Option<rayon::ThreadPool>> = OnceLock::new();
    POOL.get_or_init(|| {
        let cores = std::thread::available_parallelism().map_or(1, usize::from);
        rayon::ThreadPoolBuilder::new()
            .num_threads((cores / 2).saturating_sub(1).max(1))
            .thread_name(|i| format!("phx-occlusion-{i}"))
            .build()
            .inspect_err(|e| tracing::warn!("no threads for occlusion bakes: {e}"))
            .ok()
    })
    .as_ref()
}

/// Bakes the occlusion of the mesh of `vertices` and `indices` on threads of its
/// own, and sends it once done.
pub(super) fn start(vertices: Vec<Vertex>, indices: Vec<i32>, radius: f32) -> Receiver<Vec<f32>> {
    let (tx, rx) = channel();
    on_threads(move || {
        // Nobody may wait for it any more.
        let _ = tx.send(bake(&vertices, &indices, radius));
    });
    rx
}

/// Runs `run` on the threads the bakes run on (at once, where there are none).
pub(super) fn on_threads(run: impl FnOnce() + Send + 'static) {
    match pool() {
        Some(pool) => pool.spawn(run),
        None => run(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::Vec2;

    /// What one disc adds at `p` facing `n`.
    fn occluded(p: Vec3, n: Vec3, disc: &Disc, radius: f32) -> f32 {
        let r = disc.p - p;
        let d = r.length_squared() + 1e-16;
        let r = r / d.sqrt();
        let d = d / radius;
        (1.0 - 1.0 / (disc.area / (d * d) + 1.0).sqrt())
            * (-r.dot(disc.n)).max(0.0)
            * (4.0 * r.dot(n)).clamp(0.0, 1.0)
    }

    /// A wavy ground of `n` by `n` quads with a wall across it, both sides of it drawn.
    fn valley(n: usize) -> (Vec<Vertex>, Vec<i32>) {
        let (mut vertices, mut indices) = (Vec::new(), Vec::new());
        let mut sheet = |at: &dyn Fn(f32, f32) -> (Vec3, Vec3), turned: bool| {
            let first = vertices.len() as i32;
            let step = 1.0 / n as f32;
            for i in 0..=n {
                for j in 0..=n {
                    let (p, n) = at(i as f32 * step, j as f32 * step);
                    let uv = Vec2::ZERO;
                    vertices.push(Vertex { p, n, uv });
                }
            }
            let row = n as i32 + 1;
            for i in 0..n as i32 {
                for j in 0..n as i32 {
                    let a = first + i * row + j;
                    let quad = [a, a + 1, a + row, a + 1, a + row + 1, a + row];
                    for t in quad.chunks_exact(3) {
                        let last = if turned { [t[2], t[1]] } else { [t[1], t[2]] };
                        indices.extend([t[0], last[0], last[1]]);
                    }
                }
            }
        };
        let ground = |u: f32, v: f32| {
            let (x, y) = (2.0 * u - 1.0, 2.0 * v - 1.0);
            let n = Vec3::new(-0.9 * (6.0 * x).cos(), 0.0, 1.0).normalize();
            (Vec3::new(x, y, 0.15 * (6.0 * x).sin()), n)
        };
        let wall = |u: f32, v: f32| Vec3::new(0.4, 2.0 * u - 1.0, v);
        sheet(&ground, false);
        sheet(&|u, v| (wall(u, v), Vec3::X), false);
        sheet(&|u, v| (wall(u, v), Vec3::NEG_X), true);
        (vertices, indices)
    }

    #[test]
    fn the_discs_face_as_their_vertices_do() {
        let (vertices, indices) = valley(12);
        for (disc, t) in discs(&vertices, &indices).zip(indices.chunks_exact(3)) {
            assert!(disc.n.dot(vertices[t[0] as usize].n) > 0.5);
        }
    }

    #[test]
    fn nodes_keep_every_disc_and_its_facing() {
        let (vertices, indices) = valley(24);
        let given: Vec<Disc> = discs(&vertices, &indices).collect();
        let nodes = trees(given.iter().copied());
        let bits = |p: Vec3, n: Vec3| [p.x, p.y, p.z, n.x, n.z].map(f32::to_bits);
        let mut kept: Vec<_> = nodes
            .iter()
            .filter(|node| node.reach == 0.0)
            .map(|node| bits(node.p, node.n))
            .collect();
        let mut given: Vec<_> = given.iter().map(|d| bits(d.p, d.n)).collect();
        kept.sort();
        given.sort();
        assert!(kept == given);
        for (i, node) in nodes.iter().enumerate() {
            let next = node.next as usize;
            assert!(next > i && next <= nodes.len());
            assert_eq!(node.reach == 0.0, next == i + 1);
            let held: Vec<_> = nodes[i..next].iter().filter(|n| n.reach == 0.0).collect();
            assert_eq!(held.len() as f32, node.count);
            // Its mean normal is that of discs that face alike, times their number.
            assert!(node.n.length() > 0.7 * node.count);
            assert!(
                held.iter()
                    .all(|d| d.p.distance(node.p) <= node.reach + 1e-5)
            );
        }
    }

    #[test]
    fn a_bake_is_the_sum_of_every_disc() {
        let (vertices, indices) = valley(40);
        let all: Vec<Disc> = discs(&vertices, &indices).collect();
        // About the radius the hulls bake with, and one far over it.
        for (radius, mean, most) in [(0.05, 0.005, 0.03), (0.5, 0.008, 0.05)] {
            let baked = bake(&vertices, &indices, radius);
            assert_eq!(baked.len(), vertices.len());
            let (mut worst, mut off, mut count) = (0.0f32, 0.0, 0);
            for (vertex, value) in vertices.iter().zip(&baked).step_by(7) {
                let exact: f32 = all
                    .iter()
                    .map(|d| occluded(vertex.p, vertex.n, d, radius))
                    .sum();
                let by = (value - (-2.0 * exact.sqrt()).exp()).abs();
                worst = worst.max(by);
                off += by;
                count += 1;
            }
            let off = off / count as f32;
            assert!(off < mean, "off by {off} on average at radius {radius}");
            assert!(worst < most, "off by {worst} at radius {radius}");
        }
    }

    #[test]
    fn a_walk_skips_most_of_a_big_mesh() {
        let (vertices, indices) = valley(80);
        let nodes = trees(discs(&vertices, &indices));
        let mut ids: Vec<u32> = (0..vertices.len() as u32)
            .filter(|&i| facing(vertices[i as usize].n) == 4)
            .collect();
        gather(&vertices, &mut ids);
        let (mut looked, mut walks) = (0, 0);
        for ids in ids.chunks(LANES).step_by(11) {
            looked += Packet::of(&vertices, ids).occluded(&nodes, 0.05).1;
            walks += 1;
        }
        let share = looked as f32 / (walks * indices.len() / 3) as f32;
        assert!(share < 0.1, "{share} of the discs looked at");
    }

    #[test]
    fn a_mesh_of_nothing_bakes_unoccluded() {
        assert!(bake(&[], &[], 0.1).is_empty());
        let vertex = Vertex {
            p: Vec3::ZERO,
            n: Vec3::Z,
            uv: Vec2::ZERO,
        };
        // One triangle of no area, and a vertex whose normal is no number.
        let lost = Vertex {
            n: Vec3::NAN,
            ..vertex
        };
        assert_eq!(bake(&[vertex, vertex, lost], &[0, 1, 2], 0.1), [1.0; 3]);
    }

    #[test]
    fn a_bake_is_the_same_on_its_threads() {
        let (vertices, indices) = valley(16);
        let here = bake(&vertices, &indices, 0.1);
        let there = start(vertices, indices, 0.1).recv().unwrap();
        assert!(here == there);
    }
}
