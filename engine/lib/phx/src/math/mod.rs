mod bit;
mod box3;
mod intercept;
mod intersect;
mod line_segment;
mod math;
mod matrix;
mod octree;
mod plane;
mod polygon;
mod position;
mod quat;
mod ray;
mod rng;
mod sphere;
mod triangle;

pub use bit::*;
pub use box3::*;
pub use intercept::*;
pub use intersect::*;
pub use line_segment::*;
pub use math::*;
pub use matrix::*;
pub use octree::*;
pub use plane::*;
pub use polygon::*;
pub use position::*;
pub use quat::*;
pub use ray::*;
pub use rng::*;
pub use sphere::*;
pub use triangle::*;

use crate::error::Error;

#[inline]
pub fn lerp(a: f64, b: f64, t: f64) -> f64 {
    a + t * (b - a)
}

#[inline]
pub fn saturate(t: f64) -> f64 {
    f64::clamp(t, 0.0, 1.0)
}

#[inline]
pub fn approximately_equal_f64(x: f64, y: f64) -> bool {
    f64::abs(x - y) < 1e-3
}

#[inline]
pub fn approximately_equal(x: f32, y: f32) -> bool {
    f32::abs(x - y) < 1e-3
}

#[inline]
pub fn validatef(x: f32) -> Error {
    match x.classify() {
        std::num::FpCategory::Nan => 0x20 as Error,
        std::num::FpCategory::Infinite => 0x4 as Error,
        std::num::FpCategory::Zero
        | std::num::FpCategory::Subnormal
        | std::num::FpCategory::Normal => 0 as Error,
    }
}

#[inline]
pub fn validate_f64(x: f64) -> Error {
    match x.classify() {
        std::num::FpCategory::Nan => 0x20 as Error,
        std::num::FpCategory::Infinite => 0x4 as Error,
        std::num::FpCategory::Subnormal => 0x8 as Error,
        std::num::FpCategory::Zero | std::num::FpCategory::Normal => 0 as Error,
    }
}

#[inline]
pub fn validate_vec2(v: Vec2) -> Error {
    let mut e = 0 as Error;
    e |= validatef(v.x);
    e |= validatef(v.y);
    e
}

#[inline]
pub fn validate_vec3(v: Vec3) -> Error {
    let mut e = 0 as Error;
    e |= validatef(v.x);
    e |= validatef(v.y);
    e |= validatef(v.z);
    e
}

#[inline]
pub fn reject_vec3(a: Vec3, b: Vec3) -> Vec3 {
    let d = a.dot(b);
    a - d * b
}
