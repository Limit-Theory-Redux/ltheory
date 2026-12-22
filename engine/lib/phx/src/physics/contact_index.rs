//! Where the ships of a system are, for "who is near here?" without a pass over every ship.
//!
//! The caller lists the contacts once a frame (`clear`, `add` for each, by its own index into its
//! own list) and asks `query` for those within a radius of a point: they come back nearest first
//! (`getFound`, `getFoundDistance`). The contacts are kept in a uniform grid of `cellSize` cubes,
//! so a query looks only at the cells its sphere touches; a query wider than the grid is worth
//! scans the contacts instead.

use glam::DVec3;

use super::spatial_grid::SpatialGrid;

#[derive(Default)]
pub struct ContactIndex {
    grid: SpatialGrid,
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
        self.grid.clear(cell_size);
    }

    /// A contact at `x, y, z`, known to the caller as `index`.
    #[bind(name = "Add")]
    pub fn add(&mut self, index: u32, x: f64, y: f64, z: f64) {
        self.grid.add(index, DVec3::new(x, y, z));
    }

    /// Contacts added.
    pub fn get_count(&self) -> u32 {
        self.grid.count()
    }

    /// Finds the contacts within `radius` of `x, y, z`, nearest first. Returns how many.
    #[bind(name = "Query")]
    pub fn query(&mut self, x: f64, y: f64, z: f64, radius: f64) -> u32 {
        self.grid.gather(DVec3::new(x, y, z), radius);
        self.grid.sort_found()
    }

    /// The caller's index of the `i`th contact the last query found (0-based, nearest first).
    pub fn get_found(&self, i: u32) -> u32 {
        self.grid.found_id(i)
    }

    /// How far the `i`th contact the last query found is from where it asked.
    pub fn get_found_distance(&self, i: u32) -> f64 {
        self.grid.found_distance(i)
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
