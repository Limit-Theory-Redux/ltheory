use super::*;
use crate::error::Error;

#[derive(Debug, Copy, Clone)]
#[repr(C)]
pub struct Plane {
    pub n: Vec3,
    pub d: f32,
}

#[luajit_ffi_gen::luajit_ffi(
    clone = true,
    typedef = "
        float nx;
        float ny;
        float nz;
        float d;"
)]
impl Plane {
    pub fn validate(&self) -> Error {
        let mut e = 0 as Error;
        e |= validate_f64(self.d as f64); // TODO: whay cast to f64? There is validatef method for f32
        e |= validate_vec3(self.n);
        e
    }
}
