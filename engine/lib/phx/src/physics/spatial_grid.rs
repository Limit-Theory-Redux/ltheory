//! Shared 3D uniform spatial hash grid for sphere proximity queries.

use std::cmp::Ordering;
use std::collections::HashMap;

use glam::DVec3;

#[derive(Default)]
pub(crate) struct SpatialGrid {
    cell: f64,
    pos: Vec<DVec3>,
    ids: Vec<u32>,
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

fn by_distance(a: &(f64, u32), b: &(f64, u32)) -> Ordering {
    a.0.total_cmp(&b.0).then(a.1.cmp(&b.1))
}

impl SpatialGrid {
    /// Clears all stored points and sets the grid cell size, retaining buckets used last time.
    pub(crate) fn clear(&mut self, cell_size: f64) {
        self.cell = if cell_size > 0.0 && cell_size.is_finite() {
            cell_size
        } else {
            1.0
        };
        self.pos.clear();
        self.ids.clear();
        // Keep the cells used last time (their storage), drop the rest
        self.grid.retain(|_, cell| {
            let used = !cell.is_empty();
            cell.clear();
            used
        });
        self.found.clear();
    }

    /// Inserts a point with caller-defined `id`.
    pub(crate) fn add(&mut self, id: u32, p: DVec3) {
        let slot = self.pos.len() as u32;
        self.pos.push(p);
        self.ids.push(id);
        self.grid
            .entry(cell_of(self.cell, p))
            .or_default()
            .push(slot);
    }

    /// Number of points currently stored.
    pub(crate) fn count(&self) -> u32 {
        self.pos.len() as u32
    }

    /// Collects every point within `radius` of `at` into `found` as `(dist_sq, id)`, unsorted.
    pub(crate) fn gather(&mut self, at: DVec3, radius: f64) {
        let Self {
            cell,
            pos,
            ids,
            grid,
            found,
        } = self;
        found.clear();
        // (NaN fails this too)
        if radius.is_nan() || radius < 0.0 {
            return;
        }
        let r2 = radius * radius;
        let mut consider = |i: u32| {
            let d2 = pos[i as usize].distance_squared(at);
            if d2 <= r2 {
                found.push((d2, ids[i as usize]));
            }
        };
        let span = (radius / *cell).ceil();
        // The cells the sphere touches, or the points themselves: whichever are fewer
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

    /// Sorts gathered results nearest first (ties broken by ID) and returns the count.
    pub(crate) fn sort_found(&mut self) -> u32 {
        self.found.sort_unstable_by(by_distance);
        self.found.len() as u32
    }

    /// Keeps up to the `k` nearest gathered results, sorted nearest first, and returns the count.
    pub(crate) fn select_nearest(&mut self, k: u32) -> u32 {
        let k = k as usize;
        if k == 0 {
            self.found.clear();
        } else if self.found.len() > k {
            self.found.select_nth_unstable_by(k - 1, by_distance);
            self.found.truncate(k);
        }
        self.sort_found()
    }

    /// ID of the `i`th result from the last query (0 if out of bounds).
    pub(crate) fn found_id(&self, i: u32) -> u32 {
        self.found.get(i as usize).map_or(0, |f| f.1)
    }

    /// Squared distance of the `i`th result from the last query (`f64::INFINITY` if out of bounds).
    pub(crate) fn found_dist_sq(&self, i: u32) -> f64 {
        self.found.get(i as usize).map_or(f64::INFINITY, |f| f.0)
    }

    /// Euclidean distance of the `i`th result from the last query (`f64::INFINITY` if out of bounds).
    pub(crate) fn found_distance(&self, i: u32) -> f64 {
        self.found
            .get(i as usize)
            .map_or(f64::INFINITY, |f| f.0.sqrt())
    }
}
