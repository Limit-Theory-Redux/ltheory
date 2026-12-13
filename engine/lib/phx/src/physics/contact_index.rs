//! Where the ships of a system are, for "who is near here?" without a pass over every ship.
//!
//! The caller lists the contacts once a frame (`clear`, `add` for each, by its own index into its
//! own list) and asks `query` for those within a radius of a point: they come back nearest first
//! (`getFound`, `getFoundDistance`). The contacts are kept in a uniform grid of `cellSize` cubes,
//! so a query looks only at the cells its sphere touches; a query wider than the grid is worth
//! scans the contacts instead.

use std::collections::HashMap;

use glam::DVec3;

#[derive(Default)]
pub struct ContactIndex {
    cell: f64,
    pos: Vec<DVec3>,
    index: Vec<u32>,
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

#[luajit_ffi_gen::luajit_ffi]
impl ContactIndex {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets every contact; the grid's cubes are `cell_size` on a side from now on.
    #[bind(name = "Clear")]
    pub fn clear(&mut self, cell_size: f64) {
        self.cell = if cell_size > 0.0 && cell_size.is_finite() {
            cell_size
        } else {
            1.0
        };
        self.pos.clear();
        self.index.clear();
        // Keep the cells used last time (their storage), drop the rest
        self.grid.retain(|_, cell| {
            let used = !cell.is_empty();
            cell.clear();
            used
        });
        self.found.clear();
    }

    /// A contact at `x, y, z`, known to the caller as `index`.
    #[bind(name = "Add")]
    pub fn add(&mut self, index: u32, x: f64, y: f64, z: f64) {
        let p = DVec3::new(x, y, z);
        let slot = self.pos.len() as u32;
        self.pos.push(p);
        self.index.push(index);
        self.grid
            .entry(cell_of(self.cell, p))
            .or_default()
            .push(slot);
    }

    /// Contacts added.
    pub fn get_count(&self) -> u32 {
        self.pos.len() as u32
    }

    /// Finds the contacts within `radius` of `x, y, z`, nearest first. Returns how many.
    #[bind(name = "Query")]
    pub fn query(&mut self, x: f64, y: f64, z: f64, radius: f64) -> u32 {
        let Self {
            cell,
            pos,
            index,
            grid,
            found,
        } = self;
        found.clear();
        // (NaN fails this too)
        if radius.is_nan() || radius < 0.0 {
            return 0;
        }
        let at = DVec3::new(x, y, z);
        let r2 = radius * radius;
        let mut consider = |i: u32| {
            let d2 = pos[i as usize].distance_squared(at);
            if d2 <= r2 {
                found.push((d2.sqrt(), index[i as usize]));
            }
        };
        let span = (radius / *cell).ceil();
        // The cells the sphere touches, or the contacts themselves: whichever are fewer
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
        found.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
        found.len() as u32
    }

    /// The caller's index of the `i`th contact the last query found (0-based, nearest first).
    pub fn get_found(&self, i: u32) -> u32 {
        self.found.get(i as usize).map_or(0, |f| f.1)
    }

    /// How far the `i`th contact the last query found is from where it asked.
    pub fn get_found_distance(&self, i: u32) -> f64 {
        self.found.get(i as usize).map_or(f64::INFINITY, |f| f.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_the_near_ones_nearest_first() {
        let mut index = ContactIndex::new();
        index.clear(10.0);
        index.add(1, 0.0, 0.0, 0.0);
        index.add(2, 5.0, 0.0, 0.0);
        index.add(3, 100.0, 0.0, 0.0);
        index.add(4, -3.0, 0.0, 0.0);
        assert_eq!(index.query(0.0, 0.0, 0.0, 6.0), 3);
        assert_eq!(index.get_found(0), 1);
        assert_eq!(index.get_found(1), 4);
        assert_eq!(index.get_found(2), 2);
        assert_eq!(index.get_found_distance(2), 5.0);
        assert_eq!(index.query(100.0, 0.0, 0.0, 1.0), 1);
        assert_eq!(index.get_found(0), 3);
    }

    #[test]
    fn a_wide_query_scans_everything() {
        let mut index = ContactIndex::new();
        index.clear(1.0);
        for i in 0..50 {
            index.add(i, i as f64 * 1000.0, 0.0, 0.0);
        }
        assert_eq!(index.query(0.0, 0.0, 0.0, f64::INFINITY), 50);
        assert_eq!(index.query(0.0, 0.0, 0.0, 2500.0), 3);
    }

    #[test]
    fn clear_forgets() {
        let mut index = ContactIndex::new();
        index.clear(10.0);
        index.add(7, 1.0, 1.0, 1.0);
        index.clear(10.0);
        assert_eq!(index.query(1.0, 1.0, 1.0, 5.0), 0);
        assert_eq!(index.get_count(), 0);
    }
}
