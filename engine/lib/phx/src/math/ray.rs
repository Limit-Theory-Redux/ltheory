use super::*;

#[derive(Debug, Copy, Clone)]
#[repr(C)]
pub struct Ray {
    pub p: Position,
    pub dir: DVec3,
    pub t_min: f64,
    pub t_max: f64,
}

#[luajit_ffi_gen::luajit_ffi(
    clone = true,
    typedef = "
        double px;
        double py;
        double pz;
        double dirx;
        double diry;
        double dirz;
        double tMin;
        double tMax;"
)]
impl Ray {
    pub fn get_point(&self, t: f64) -> Position {
        Position::from_dvec(self.p.v + self.dir * t)
    }
}
