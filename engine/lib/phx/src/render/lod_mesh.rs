use super::Mesh;
use super::mesh_simplify::simplify_mesh;
use crate::rf::Rf;

/// Maximum distance sentinel for the coarsest LOD tier (matches `AsteroidMeshPool`).
const LOD_MAX_DIST: f32 = 1e16;
/// Minimum triangle count before automatic decimation is worthwhile.
const MIN_DECIMATE_TRIS: i32 = 16;

/* TODO : Merge meshes into single IBO/VBO so that we can skip all the rebinds
 *        (profiling shows that they are a huge perf drain in the rendering
 *         pipeline) */

/// A basic container for abstracting LOD rendering behavior. LodMesh consists of any number of (Mesh,
/// distMin, distMax) tuples. Drawing a requires passing a *distance squared* argument that is used to
/// determine which component(s) of the LodMesh to draw.
///
/// This object is cheap to clone, as the underlying data structure is reference counted.
#[derive(Clone)]
pub struct LodMesh {
    lod_levels: Rf<Vec<LodMeshEntry>>,
}

struct LodMeshEntry {
    mesh: Mesh,
    distance_squared_min: f32,
    distance_squared_max: f32,
}

#[luajit_ffi_gen::luajit_ffi]
impl LodMesh {
    #[bind(name = "Create")]
    pub fn new() -> LodMesh {
        LodMesh {
            lod_levels: Rf::new(Vec::new()),
        }
    }

    /// Build a 1-, 2-, or 3-tier `LodMesh` automatically from `mesh` using
    /// quadric-error decimation. `mesh` is cloned (shared `Rf` handle) for LOD 0
    /// and never mutated, keeping full-detail geometry intact for physics.
    ///
    /// Pass `lod2_dist <= lod1_dist` or `lod2_ratio <= 0.0` for a 2-tier chain.
    #[bind(name = "FromMesh")]
    pub fn from_mesh(
        mesh: &Mesh,
        lod1_dist: f32,
        lod1_ratio: f32,
        lod2_dist: f32,
        lod2_ratio: f32,
    ) -> LodMesh {
        let mut lod = LodMesh::new();
        let src_tris = mesh.get_index_count() / 3;

        let want_lod1 = src_tris >= MIN_DECIMATE_TRIS
            && lod1_dist > 0.0
            && lod1_ratio > 0.0
            && lod1_ratio < 0.99;
        if !want_lod1 {
            lod.add(mesh.clone(), 0.0, LOD_MAX_DIST);
            return lod;
        }

        let lod1 = simplify_mesh(mesh, lod1_ratio);
        let lod1_tris = lod1.get_index_count() / 3;
        if lod1_tris >= src_tris || lod1_tris < 4 {
            lod.add(mesh.clone(), 0.0, LOD_MAX_DIST);
            return lod;
        }

        lod.add(mesh.clone(), 0.0, lod1_dist);

        let want_lod2 = lod2_dist > lod1_dist && lod2_ratio > 0.0 && lod2_ratio < lod1_ratio;
        if want_lod2 {
            let lod2 = simplify_mesh(mesh, lod2_ratio);
            let lod2_tris = lod2.get_index_count() / 3;
            if lod2_tris < lod1_tris && lod2_tris >= 4 {
                lod.add(lod1, lod1_dist, lod2_dist);
                lod.add(lod2, lod2_dist, LOD_MAX_DIST);
                return lod;
            }
        }

        lod.add(lod1, lod1_dist, LOD_MAX_DIST);
        lod
    }

    // This simply forwards calls from Lua to the Clone trait.
    #[bind(name = "Clone")]
    fn clone_impl(&self) -> LodMesh {
        self.clone()
    }

    pub fn add(&mut self, mesh: Mesh, distance_min: f32, distance_max: f32) {
        self.lod_levels.as_mut().push(LodMeshEntry {
            mesh,
            distance_squared_min: distance_min * distance_min,
            distance_squared_max: distance_max * distance_max,
        });
    }

    pub fn get(&mut self, distance_squared: f32) -> Option<Mesh> {
        for level in &mut *self.lod_levels.as_mut() {
            if level.distance_squared_min <= distance_squared
                && distance_squared <= level.distance_squared_max
            {
                return Some(level.mesh.clone());
            }
        }

        None
    }

    pub fn level_count(&self) -> u32 {
        self.lod_levels.as_ref().len() as u32
    }
}
