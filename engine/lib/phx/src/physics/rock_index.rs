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

use glam::DVec3;

use super::spatial_grid::SpatialGrid;

#[derive(Default)]
pub struct RockIndex {
    grid: SpatialGrid,
}

#[luajit_ffi_gen::luajit_ffi]
impl RockIndex {
    #[bind(name = "Create")]
    pub fn new() -> Self {
        Self::default()
    }

    /// Forgets every rock; the grid's cubes are `cell_size` on a side.
    pub fn clear(&mut self, cell_size: f64) {
        self.grid.clear(cell_size);
    }

    /// The next rock, resting at `x, y, z` from the belt's origin.
    pub fn add(&mut self, x: f64, y: f64, z: f64) {
        let id = self.grid.count();
        self.grid.add(id, DVec3::new(x, y, z));
    }

    /// Rocks added.
    pub fn get_count(&self) -> u32 {
        self.grid.count()
    }

    /// Finds the `k` rocks nearest `x, y, z` within `radius`. Returns how many.
    pub fn nearest(&mut self, x: f64, y: f64, z: f64, radius: f64, k: u32) -> u32 {
        self.grid.gather(DVec3::new(x, y, z), radius);
        self.grid.select_nearest(k)
    }

    /// Finds every rock within `radius` of `x, y, z`. Returns how many.
    pub fn within(&mut self, x: f64, y: f64, z: f64, radius: f64) -> u32 {
        self.grid.gather(DVec3::new(x, y, z), radius);
        self.grid.sort_found()
    }

    /// The rock (0-based, the order added) the last query found `i`th.
    pub fn get_found(&self, i: u32) -> u32 {
        self.grid.found_id(i)
    }

    /// Its squared distance from where the query asked.
    pub fn get_found_dist_sq(&self, i: u32) -> f64 {
        self.grid.found_dist_sq(i)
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
