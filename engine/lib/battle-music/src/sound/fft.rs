//! The Fourier transform, for lengths of a power of two.

use std::f32::consts::TAU;

/// Complex numbers, the real and the imaginary parts each in a row.
#[derive(Clone)]
pub(crate) struct Spectrum {
    pub re: Vec<f32>,
    pub im: Vec<f32>,
}

impl Spectrum {
    pub fn zero(len: usize) -> Self {
        Self {
            re: vec![0.0; len],
            im: vec![0.0; len],
        }
    }
}

/// Transforms of one length, with what they need worked out once.
pub(crate) struct Fft {
    len: usize,
    /// The turns of every step, one step after the other.
    turns: Vec<Vec<[f32; 6]>>,
}

impl Fft {
    pub fn new(len: usize) -> Self {
        assert!(len.is_power_of_two());
        let mut turns = Vec::new();
        let mut n = len;
        while n >= 4 {
            let angle = |k: usize| {
                let (sin, cos) = (-(TAU as f64) * k as f64 / n as f64).sin_cos();
                (cos as f32, sin as f32)
            };
            turns.push(
                (0..n / 4)
                    .map(|k| {
                        let (a, b, c) = (angle(k), angle(2 * k), angle(3 * k));
                        [a.0, a.1, b.0, b.1, c.0, c.1]
                    })
                    .collect(),
            );
            n /= 4;
        }
        Self { len, turns }
    }

    pub fn len(&self) -> usize {
        self.len
    }

    /// Transforms `x`; `spare` has the same length and holds nothing of use before or after. The way back is the same
    /// with the real and the imaginary parts swapped, and `len` times as loud.
    pub fn run(&self, x: &mut Spectrum, spare: &mut Spectrum) {
        let mut stride = 1;
        for turns in &self.turns {
            step4(
                (&x.re, &x.im),
                (&mut spare.re, &mut spare.im),
                turns,
                stride,
            );
            std::mem::swap(x, spare);
            stride *= 4;
        }
        if stride < self.len {
            let half = self.len / 2;
            for (from, to) in [(&x.re, &mut spare.re), (&x.im, &mut spare.im)] {
                let (a, b) = from.split_at(half);
                let (sum, difference) = to.split_at_mut(half);
                for i in 0..half {
                    sum[i] = a[i] + b[i];
                    difference[i] = a[i] - b[i];
                }
            }
            std::mem::swap(x, spare);
        }
    }

    pub fn back(&self, x: &mut Spectrum, spare: &mut Spectrum) {
        std::mem::swap(&mut x.re, &mut x.im);
        self.run(x, spare);
        std::mem::swap(&mut x.re, &mut x.im);
    }
}

/// One step of four, from one row to the other, so that nothing has to be put in order at the end.
fn step4(from: (&[f32], &[f32]), to: (&mut [f32], &mut [f32]), turns: &[[f32; 6]], stride: usize) {
    let quarter = from.0.len() / 4;
    let (re, im) = from;
    let (re0, rest) = re.split_at(quarter);
    let (re1, rest) = rest.split_at(quarter);
    let (re2, re3) = rest.split_at(quarter);
    let (im0, rest) = im.split_at(quarter);
    let (im1, rest) = rest.split_at(quarter);
    let (im2, im3) = rest.split_at(quarter);

    let blocks =
        to.0.chunks_exact_mut(4 * stride)
            .zip(to.1.chunks_exact_mut(4 * stride));
    for ((p, turn), (out_re, out_im)) in turns.iter().enumerate().zip(blocks) {
        let [ar, ai, br, bi, cr, ci] = *turn;
        let at = p * stride..(p + 1) * stride;
        let (r0, r1, r2, r3) = (
            &re0[at.clone()],
            &re1[at.clone()],
            &re2[at.clone()],
            &re3[at.clone()],
        );
        let (i0, i1, i2, i3) = (
            &im0[at.clone()],
            &im1[at.clone()],
            &im2[at.clone()],
            &im3[at],
        );
        let (or0, rest) = out_re.split_at_mut(stride);
        let (or1, rest) = rest.split_at_mut(stride);
        let (or2, or3) = rest.split_at_mut(stride);
        let (oi0, rest) = out_im.split_at_mut(stride);
        let (oi1, rest) = rest.split_at_mut(stride);
        let (oi2, oi3) = rest.split_at_mut(stride);
        let or3 = &mut or3[..stride];
        let oi3 = &mut oi3[..stride];
        for q in 0..stride {
            let (sr, si) = (r0[q] + r2[q], i0[q] + i2[q]);
            let (dr, di) = (r0[q] - r2[q], i0[q] - i2[q]);
            let (tr, ti) = (r1[q] + r3[q], i1[q] + i3[q]);
            // The other difference, a quarter turn back.
            let (ur, ui) = (i1[q] - i3[q], r3[q] - r1[q]);
            or0[q] = sr + tr;
            oi0[q] = si + ti;
            let (xr, xi) = (dr + ur, di + ui);
            or1[q] = xr * ar - xi * ai;
            oi1[q] = xr * ai + xi * ar;
            let (xr, xi) = (sr - tr, si - ti);
            or2[q] = xr * br - xi * bi;
            oi2[q] = xr * bi + xi * br;
            let (xr, xi) = (dr - ur, di - ui);
            or3[q] = xr * cr - xi * ci;
            oi3[q] = xr * ci + xi * cr;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_is_the_transform_and_goes_back() {
        for len in [4, 8, 64, 128] {
            let fft = Fft::new(len);
            let mut x = Spectrum::zero(len);
            for i in 0..len {
                x.re[i] = ((i * i) % 7) as f32 - 3.0;
                x.im[i] = ((i * 5) % 11) as f32 - 5.0;
            }
            let start = x.clone();
            let mut spare = Spectrum::zero(len);
            fft.run(&mut x, &mut spare);
            for k in 0..len {
                let (mut re, mut im) = (0.0, 0.0);
                for i in 0..len {
                    let (sin, cos) = (-TAU * (i * k % len) as f32 / len as f32).sin_cos();
                    re += start.re[i] * cos - start.im[i] * sin;
                    im += start.re[i] * sin + start.im[i] * cos;
                }
                assert!(
                    (x.re[k] - re).abs() < 0.01 && (x.im[k] - im).abs() < 0.01,
                    "{len}: {k}"
                );
            }
            fft.back(&mut x, &mut spare);
            for i in 0..len {
                assert!((x.re[i] / len as f32 - start.re[i]).abs() < 1e-3);
                assert!((x.im[i] / len as f32 - start.im[i]).abs() < 1e-3);
            }
        }
    }
}
