//! Where a belt's rocks are, for "which rocks are near here?" without a pass
//! over every rock of the belt.
//!
//! The rocks are listed once (`clear`, `add` for each, in the belt's order:
//! rock `i` is the `i`th added, 0-based) at their resting places relative to
//! the belt's origin, into a uniform grid of `cell_size` cubes. A query looks
//! only at the cells its sphere touches (or scans every rock, when that is
//! fewer):
//! - `nearest(x, y, z, radius, k)`: the `k` nearest within `radius`
//! - `within(x, y, z, radius)`: every rock within `radius`
//!
//! both nearest first (ties by index), read with `get_found` and
//! `get_found_dist_sq`. Rocks drift a little round their resting places; the
//! caller widens a query by the most a rock drifts and checks exactly.

use std::collections::HashMap;

use glam::DVec3;

#[derive(Default)]
pub struct RockIndex {
    cell: f64,
    pos: Vec<DVec3>,
    grid: HashMap<(i64, i64, i64), Vec<u32>>,
    found: Vec<(f64, u32)>,
}

fn cell_of(cell: f64, p: DVec3) -> (i64, i64, i64) {
    (
        (p.x / cell).floor() as i64,
        (p.y / cell).floor() as i64,
        (p.z / cell).floor() as i64,
    )
}

impl RockIndex {
    /// Every rock within `radius` of `at` into `found`, unsorted.
    fn gather(&mut self, at: DVec3, radius: f64) {
        let Self {
            cell,
            pos,
            grid,
            found,
        } = self;
        found.clear();
        if radius.is_nan() || radius < 0.0 {
            return;
        }
        let r2 = radius * radius;
        let mut consider = |i: u32| {
            let d2 = pos[i as usize].distance_squared(at);
            if d2 <= r2 {
                found.push((d2, i));
            }
        };
        let span = (radius / *cell).ceil();
        if !span.is_finite() || (2.0 * span + 1.0).powi(3) > pos.len() as f64 {
            for i in 0..pos.len() as u32 {
                consider(i);
            }
        } else {
            let (cx, cy, cz) = cell_of(*cell, at);
            let s = span as i64;
            for gx in cx - s..=cx + s {
                for gy in cy - s..=cy + s {
                    for gz in cz - s..=cz + s {
                        for &i in grid.get(&(gx, gy, gz)).map_or(&[][..], |c| c.as_slice()) {
                            consider(i);
                        }
                    }
                }
            }
        }
    }
}

fn by_distance(a: &(f64, u32), b: &(f64, u32)) -> std::cmp::Ordering {
    a.0.total_cmp(&b.0).then(a.1.cmp(&b.1))
}

#[luajit_ffi_gen::luajit_ffi]
impl RockIndex {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets every rock; the grid's cubes are `cell_size` on a side.
    pub fn clear(&mut self, cell_size: f64) {
        self.cell = if cell_size > 0.0 && cell_size.is_finite() {
            cell_size
        } else {
            1.0
        };
        self.pos.clear();
        self.grid.clear();
        self.found.clear();
    }

    /// The next rock, resting at `x, y, z` from the belt's origin.
    pub fn add(&mut self, x: f64, y: f64, z: f64) {
        let p = DVec3::new(x, y, z);
        let i = self.pos.len() as u32;
        self.pos.push(p);
        self.grid.entry(cell_of(self.cell, p)).or_default().push(i);
    }

    /// Rocks added.
    pub fn get_count(&self) -> u32 {
        self.pos.len() as u32
    }

    /// Finds the `k` rocks nearest `x, y, z` within `radius`. Returns how many.
    pub fn nearest(&mut self, x: f64, y: f64, z: f64, radius: f64, k: u32) -> u32 {
        self.gather(DVec3::new(x, y, z), radius);
        let k = k as usize;
        if k == 0 {
            self.found.clear();
        } else if self.found.len() > k {
            self.found.select_nth_unstable_by(k - 1, by_distance);
            self.found.truncate(k);
        }
        self.found.sort_unstable_by(by_distance);
        self.found.len() as u32
    }

    /// Finds every rock within `radius` of `x, y, z`. Returns how many.
    pub fn within(&mut self, x: f64, y: f64, z: f64, radius: f64) -> u32 {
        self.gather(DVec3::new(x, y, z), radius);
        self.found.sort_unstable_by(by_distance);
        self.found.len() as u32
    }

    /// The rock (0-based, the order added) the last query found `i`th.
    pub fn get_found(&self, i: u32) -> u32 {
        self.found.get(i as usize).map_or(0, |f| f.1)
    }

    /// Its squared distance from where the query asked.
    pub fn get_found_dist_sq(&self, i: u32) -> f64 {
        self.found.get(i as usize).map_or(f64::INFINITY, |f| f.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nearest_first_and_capped() {
        let mut idx = RockIndex::new();
        idx.clear(10.0);
        for i in 0..100 {
            idx.add(f64::from(i), 0.0, 0.0);
        }
        assert_eq!(idx.nearest(50.2, 0.0, 0.0, 5.0, 3), 3);
        assert_eq!(idx.get_found(0), 50);
        assert_eq!(idx.get_found(1), 51);
        assert_eq!(idx.get_found(2), 49);
        assert_eq!(idx.within(0.0, 0.0, 0.0, 2.5), 3);
        assert_eq!(idx.get_found(2), 2);
        assert_eq!(idx.nearest(500.0, 0.0, 0.0, 5.0, 3), 0);
        // A query wider than the grid is worth scans the rocks
        assert_eq!(idx.within(0.0, 0.0, 0.0, 1e9), 100);
        assert_eq!(idx.within(0.0, 0.0, 0.0, f64::NAN), 0);
    }
}
