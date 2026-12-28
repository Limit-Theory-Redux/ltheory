//! Eight numbers that go through the same steps at once, and functions for them that are quick rather than exact: the
//! ear can't tell.

use std::ops::{Add, AddAssign, Div, Mul, Sub};

use wide::{CmpGe, CmpGt, CmpLt, f32x4, i32x4, u32x4};

pub(crate) const LANES: usize = 8;

#[derive(Clone, Copy, Default)]
pub(crate) struct Lanes([f32x4; 2]);

/// A number for every lane.
pub(crate) fn lanes(f: impl FnMut(usize) -> f32) -> Lanes {
    let [a, b, c, d, e, f, g, h] = std::array::from_fn(f);
    Lanes([f32x4::new([a, b, c, d]), f32x4::new([e, f, g, h])])
}

const fn four(x: f32) -> f32x4 {
    f32x4::new([x, x, x, x])
}

impl Lanes {
    pub const ZERO: Self = Self([f32x4::ZERO; 2]);

    /// The same number in every lane.
    #[inline(always)]
    pub fn all(x: f32) -> Self {
        let x = four(x);
        Self([x, x])
    }

    /// The first four and the last four.
    #[inline(always)]
    pub fn join(low: f32x4, high: f32x4) -> Self {
        Self([low, high])
    }

    #[inline(always)]
    fn map(self, f: impl Fn(f32x4) -> f32x4) -> Self {
        let [low, high] = self.0;
        Self([f(low), f(high)])
    }

    #[inline(always)]
    fn with(self, other: Self, f: impl Fn(f32x4, f32x4) -> f32x4) -> Self {
        Self([f(self.0[0], other.0[0]), f(self.0[1], other.0[1])])
    }

    #[inline(always)]
    pub fn min(self, most: f32) -> Self {
        self.with(Self::all(most), f32x4::fast_min)
    }

    #[inline(always)]
    pub fn max(self, least: f32) -> Self {
        self.with(Self::all(least), f32x4::fast_max)
    }

    /// `self * by + more`
    #[inline(always)]
    pub fn mul_add(self, by: Self, more: Self) -> Self {
        Self([
            self.0[0].mul_add(by.0[0], more.0[0]),
            self.0[1].mul_add(by.0[1], more.0[1]),
        ])
    }

    /// The first four and the last four added up.
    #[inline(always)]
    pub fn halves(self) -> f32x4 {
        self.0[0] + self.0[1]
    }

    /// All of them added up.
    #[inline(always)]
    pub fn sum(self) -> f32 {
        let [a, b, c, d] = self.halves().to_array();
        (a + b) + (c + d)
    }

    pub fn to_array(self) -> [f32; LANES] {
        let [[a, b, c, d], [e, f, g, h]] = self.0.map(f32x4::to_array);
        [a, b, c, d, e, f, g, h]
    }

    pub fn log2(self) -> Self {
        self.map(f32x4::log2)
    }

    /// What lies behind the point, of numbers that aren't below 0.
    #[inline(always)]
    pub fn fraction(self) -> Self {
        self.map(|x| x - f32x4::from_i32x4(x.fast_trunc_int()))
    }
}

macro_rules! operator {
    ($trait:ident, $name:ident) => {
        impl $trait for Lanes {
            type Output = Self;
            #[inline(always)]
            fn $name(self, other: Self) -> Self {
                self.with(other, f32x4::$name)
            }
        }
        impl $trait<f32> for Lanes {
            type Output = Self;
            #[inline(always)]
            fn $name(self, other: f32) -> Self {
                self.$name(Self::all(other))
            }
        }
    };
}
operator!(Add, add);
operator!(Sub, sub);
operator!(Mul, mul);
operator!(Div, div);

impl AddAssign for Lanes {
    #[inline(always)]
    fn add_assign(&mut self, other: Self) {
        *self = *self + other;
    }
}

/// Two to the power of each, within a hundredth of a percent; nothing below -120.
#[inline(always)]
pub(crate) fn exp2(x: Lanes) -> Lanes {
    (x.max(-120.0).min(120.0) + 127.0).map(|up| {
        let whole: i32x4 = up.fast_trunc_int();
        let part = up - f32x4::from_i32x4(whole);
        let curve = part
            .mul_add(const { four(0.010_89) }, const { four(0.055_8) })
            .mul_add(part, const { four(0.240_16) })
            .mul_add(part, const { four(std::f32::consts::LN_2) })
            .mul_add(part, const { four(1.0) });
        bytemuck::cast::<i32x4, f32x4>(whole << 23) * curve
    })
}

/// The sine of so many turns, each from 0 to 1.
#[inline(always)]
pub(crate) fn sine(x: Lanes) -> Lanes {
    x.map(|x| {
        let x = x - (x.cmp_gt(const { four(0.5) }) & const { four(1.0) });
        let y = x * const { four(16.0) } * (const { four(0.5) } - x.abs());
        (y * y.abs() - y).mul_add(const { four(0.225) }, y)
    })
}

/// The tangent of so many half turns, each from 0 to 0.46.
#[inline(always)]
pub(crate) fn tangent(x: Lanes) -> Lanes {
    let a = x * std::f32::consts::PI;
    let q = a * a;
    a * (q * (q - 105.0) + 945.0) / (q * (q * 15.0 - 420.0) + 945.0)
}

/// Soft clipping: 1 is never passed.
#[inline(always)]
pub(crate) fn tanh(x: Lanes) -> Lanes {
    let x = x.min(3.0).max(-3.0);
    let q = x * x;
    x * (q + 27.0) / (q * 9.0 + 27.0)
}

/// What is left of a turn after something has gone on by less than one.
#[inline(always)]
pub(crate) fn wrap(x: Lanes) -> Lanes {
    const ONE: f32x4 = four(1.0);
    x.map(|x| x - (x.cmp_ge(ONE) & ONE))
}

/// How a saw runs on, and what takes the hard edge off it, which would ring against the sample rate.
#[derive(Clone, Copy)]
pub(crate) struct Saw {
    step: Lanes,
    per_step: Lanes,
}

impl Saw {
    /// A saw that goes on by so many turns a sample.
    #[inline(always)]
    pub fn new(step: Lanes) -> Self {
        Self {
            step,
            per_step: Lanes::all(1.0) / step,
        }
    }

    /// The next sample; `phase` is how far it is in its turn.
    #[inline(always)]
    pub fn next(&self, phase: &mut Lanes) -> Lanes {
        *phase = wrap(*phase + self.step);
        self.at(*phase)
    }

    #[inline(always)]
    pub fn at(&self, phase: Lanes) -> Lanes {
        phase.with(self.per_step, |phase, per_step| {
            const ONE: f32x4 = four(1.0);
            const TWO: f32x4 = four(2.0);
            let low = phase * per_step - ONE;
            let high = (phase - ONE) * per_step + ONE;
            let low = low.cmp_lt(f32x4::ZERO) & (low * low);
            let high = high.cmp_gt(f32x4::ZERO) & (high * high);
            phase * TWO - ONE + low - high
        })
    }
}

/// White noise in every lane, from -1 to 1.
#[derive(Clone, Copy)]
pub(crate) struct Noise([u32x4; 2]);

impl Noise {
    /// None of the states may be 0.
    pub fn new([a, b, c, d, e, f, g, h]: [u32; LANES]) -> Self {
        Self([u32x4::new([a, b, c, d]), u32x4::new([e, f, g, h])])
    }

    #[inline(always)]
    pub fn next(&mut self) -> Lanes {
        self.0 = self.0.map(|mut x| {
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            x
        });
        Lanes(
            self.0.map(|x| {
                f32x4::from_i32x4(bytemuck::cast(x)) * const { four(1.0 / 2_147_483_648.0) }
            }),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quick_functions_are_close_to_the_exact_ones() {
        let one = |f: fn(Lanes) -> Lanes, x: f32| f(Lanes::all(x)).to_array()[3];
        for i in 0..=1000 {
            let x = i as f32 / 1000.0;
            let turn = (x * std::f32::consts::TAU).sin();
            assert!((one(sine, x) - turn).abs() < 2e-3, "the sine of {x} turns");
            let y = x * 40.0 - 30.0;
            let error = one(exp2, y) / y.exp2() - 1.0;
            assert!(error.abs() < 2e-4, "2 to the power of {y}");
            let half = x * 0.46;
            let exact = (half * std::f32::consts::PI).tan();
            let error = one(tangent, half) - exact;
            assert!(
                error.abs() <= 1e-3 * exact.max(1.0),
                "the tangent of {half}"
            );
            assert!(
                (one(tanh, y) - y.tanh()).abs() < 0.03,
                "soft clipping of {y}"
            );
        }
    }
}
