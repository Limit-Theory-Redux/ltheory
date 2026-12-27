//! Texture creation and update descriptions.
//!
//! `TexDesc { dim, format, size, mips, usage }` is everything the executor
//! needs to allocate a texture. Pixel updates are format-agnostic: a
//! [`TexRegion`] plus bytes that are already in the texture's own
//! [`TexFormat`] layout (tightly packed rows), so the executor never has to
//! handle `pixel format x data type` pairs. [`convert_texels`] does the
//! conversion from the engine's `(PixelFormat, DataFormat)` source layouts on
//! the main thread.

use std::borrow::Cow;

use crate::render::{CubeFace, DataFormat, PixelFormat, TexDim, TexFormat};

/// Usage bits for `TexUsages` and for the Lua `desc.usage` field
/// (`bit.bor(TexUsage.Sampled, TexUsage.CopySrc)`).
#[luajit_ffi_gen::luajit_ffi(repr = "u32")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TexUsage {
    /// Sampled by shaders.
    Sampled = 1,
    /// Rendered to (a pass attachment). Not valid for 1D textures.
    Attachment = 2,
    /// Read back or copied from.
    CopySrc = 4,
    /// Uploaded to or copied into.
    CopyDst = 8,
    /// Data read only with `texelFetch` (never filtered or blended): `R32F`
    /// and `RGBA32F` keep full precision on every adapter, also on those that
    /// cannot filter 32-bit floats. Implies `Sampled`.
    Data = 16,
}

/// A set of [`TexUsage`] bits; the executor maps it to `wgpu::TextureUsages`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct TexUsages(pub u32);

impl TexUsages {
    pub const SAMPLED: u32 = TexUsage::Sampled as u32;
    pub const ATTACHMENT: u32 = TexUsage::Attachment as u32;
    pub const COPY_SRC: u32 = TexUsage::CopySrc as u32;
    pub const COPY_DST: u32 = TexUsage::CopyDst as u32;
    pub const DATA: u32 = TexUsage::Data as u32;

    /// What a texture of this kind gets when the caller does not say: sampled,
    /// copied from and to, and rendered to unless it is 1D.
    pub fn default_for(dim: TexDim) -> Self {
        let mut bits = Self::SAMPLED | Self::COPY_SRC | Self::COPY_DST;
        if dim != TexDim::D1 {
            bits |= Self::ATTACHMENT;
        }
        Self(bits)
    }

    pub fn contains(self, bit: u32) -> bool {
        self.0 & bit != 0
    }
}

/// Everything needed to create a texture.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct TexDesc {
    pub dim: TexDim,
    pub format: TexFormat,
    /// Width, height, depth. `[n, 1, 1]` for 1D, `[n, n, 1]` for cubes (the
    /// layer count of a cube is always six).
    pub size: [u32; 3],
    /// Mip levels to allocate, at least 1 (see [`TexDesc::with_mips`]).
    pub mips: u32,
    pub usage: TexUsages,
}

/// Number of levels in the full mip chain of a texture of this kind and size.
pub fn full_mip_count(dim: TexDim, size: [u32; 3]) -> u32 {
    let largest = match dim {
        TexDim::D1 => size[0],
        TexDim::D2 | TexDim::Cube => size[0].max(size[1]),
        TexDim::D3 => size[0].max(size[1]).max(size[2]),
    };
    32 - largest.max(1).leading_zeros()
}

impl TexDesc {
    fn new(dim: TexDim, format: TexFormat, size: [u32; 3]) -> Self {
        Self {
            dim,
            format,
            size: size.map(|s| s.max(1)),
            mips: 1,
            usage: TexUsages::default_for(dim),
        }
    }

    pub fn d1(size: u32, format: TexFormat) -> Self {
        Self::new(TexDim::D1, format, [size, 1, 1])
    }

    pub fn d2(width: u32, height: u32, format: TexFormat) -> Self {
        Self::new(TexDim::D2, format, [width, height, 1])
    }

    pub fn d3(width: u32, height: u32, depth: u32, format: TexFormat) -> Self {
        Self::new(TexDim::D3, format, [width, height, depth])
    }

    pub fn cube(size: u32, format: TexFormat) -> Self {
        Self::new(TexDim::Cube, format, [size, size, 1])
    }

    /// `mips` levels, clamped to the full chain; `0` asks for the full chain.
    /// Depth formats never get a chain.
    pub fn with_mips(mut self, mips: u32) -> Self {
        let full = full_mip_count(self.dim, self.size);
        self.mips = if TexFormat::is_depth(self.format) {
            1
        } else if mips == 0 {
            full
        } else {
            mips.min(full)
        };
        self
    }

    pub fn with_usage(mut self, usage: TexUsages) -> Self {
        self.usage = usage;
        self
    }

    /// Size of one level, `max(1, size >> level)` per axis (the layer count
    /// of a cube stays 1: its faces are separate regions).
    pub fn level_size(&self, level: u32) -> [u32; 3] {
        let shift = |s: u32| (s >> level).max(1);
        match self.dim {
            TexDim::D1 => [shift(self.size[0]), 1, 1],
            TexDim::D2 | TexDim::Cube => [shift(self.size[0]), shift(self.size[1]), 1],
            TexDim::D3 => [
                shift(self.size[0]),
                shift(self.size[1]),
                shift(self.size[2]),
            ],
        }
    }

    /// Levels of the full mip chain of this texture.
    pub fn full_chain(&self) -> u32 {
        full_mip_count(self.dim, self.size)
    }

    /// Bytes of one tightly packed level of one face (or the whole volume).
    pub fn level_bytes(&self, level: u32) -> usize {
        let s = self.level_size(level);
        s[0] as usize * s[1] as usize * s[2] as usize * TexFormat::get_size(self.format) as usize
    }

    /// Bytes of the whole texture: every level of every face.
    pub fn total_bytes(&self) -> u64 {
        let faces = if self.dim == TexDim::Cube { 6 } else { 1 };
        let levels = 0..self.mips.max(1);
        faces * levels.map(|l| self.level_bytes(l) as u64).sum::<u64>()
    }
}

/// The part of a texture an update writes: one mip level, a box of texels.
/// For a cube the layer of `origin[2]` is the face (`CubeFace` order: +X, -X,
/// +Y, -Y, +Z, -Z) and `size[2]` is 1.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct TexRegion {
    pub level: u32,
    pub origin: [u32; 3],
    pub size: [u32; 3],
}

impl TexRegion {
    /// All of `level` of a 1D, 2D or 3D texture.
    pub fn level(desc: &TexDesc, level: u32) -> Self {
        Self {
            level,
            origin: [0; 3],
            size: desc.level_size(level),
        }
    }

    /// All of one face of a cube at `level`.
    pub fn face(desc: &TexDesc, face: CubeFace, level: u32) -> Self {
        let s = desc.level_size(level);
        Self {
            level,
            origin: [0, 0, face_layer(face)],
            size: [s[0], s[1], 1],
        }
    }

    /// A rectangle of mip level 0 of a 2D texture.
    pub fn rect(x: u32, y: u32, width: u32, height: u32) -> Self {
        Self {
            level: 0,
            origin: [x, y, 0],
            size: [width, height, 1],
        }
    }

    /// Bytes of the region in `format`, tightly packed.
    pub fn bytes(&self, format: TexFormat) -> usize {
        self.texels() * TexFormat::get_size(format) as usize
    }

    pub fn texels(&self) -> usize {
        self.size[0] as usize * self.size[1] as usize * self.size[2] as usize
    }
}

/// Array layer of a cube face (0 to 5, in `CUBE_FACES` order).
pub fn face_layer(face: CubeFace) -> u32 {
    face as u32
}

// ----------------------------------------------------------------------------
// Texel conversion
// ----------------------------------------------------------------------------

/// How a [`TexFormat`] stores one component.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Scalar {
    Unorm8,
    Unorm16,
    Half,
    Float,
    /// 24-bit depth in the 32 bits of an unsigned int (`DEPTH_COMPONENT24`
    /// uploaded as `UNSIGNED_INT`).
    Unorm32,
    /// Three unsigned floats packed in one 32-bit word (`RG11B10F`).
    PackedRg11b10,
}

fn native_layout(format: TexFormat) -> (usize, Scalar) {
    use TexFormat as F;
    let comps = TexFormat::components(format) as usize;
    let scalar = match format {
        F::R8 | F::RG8 | F::RGBA8 => Scalar::Unorm8,
        F::R16 | F::RG16 | F::RGBA16 | F::Depth16 => Scalar::Unorm16,
        F::R16F | F::RG16F | F::RGBA16F => Scalar::Half,
        F::R32F | F::RG32F | F::RGBA32F | F::Depth32F => Scalar::Float,
        F::Depth24 => Scalar::Unorm32,
        F::RG11B10F => Scalar::PackedRg11b10,
        F::BC6H => panic!("BC6H textures are generated, their texels can't be uploaded or read"),
    };
    (comps, scalar)
}

/// `f32` to IEEE half bits, round to nearest even.
pub fn f32_to_f16(value: f32) -> u16 {
    let bits = value.to_bits();
    let sign = ((bits >> 16) & 0x8000) as u16;
    let exp = (((bits >> 23) & 0xff) as i32) - 127 + 15;
    let mant = bits & 0x7f_ffff;
    if (bits >> 23) & 0xff == 0xff {
        // Inf or NaN.
        return sign | 0x7c00 | if mant != 0 { 0x200 } else { 0 };
    }
    if exp <= 0 {
        if exp < -10 {
            return sign;
        }
        let m = mant | 0x80_0000;
        let shift = (14 - exp) as u32;
        let mut v = m >> shift;
        let rem = m & ((1u32 << shift) - 1);
        let halfway = 1u32 << (shift - 1);
        if rem > halfway || (rem == halfway && (v & 1) == 1) {
            v += 1;
        }
        sign | v as u16
    } else if exp >= 31 {
        sign | 0x7c00
    } else {
        let mut v = ((exp as u32) << 10) | (mant >> 13);
        let rem = mant & 0x1fff;
        if rem > 0x1000 || (rem == 0x1000 && (v & 1) == 1) {
            v += 1;
        }
        sign | v as u16
    }
}

/// IEEE half bits to `f32`.
pub fn f16_to_f32(bits: u16) -> f32 {
    let sign = if bits & 0x8000 != 0 { -1.0 } else { 1.0 };
    let exponent = ((bits >> 10) & 0x1f) as i32;
    let mantissa = (bits & 0x03ff) as u32;
    match exponent {
        0 => sign * (mantissa as f32 / 1024.0) * 2.0f32.powi(-14),
        0x1f => {
            if mantissa == 0 {
                sign * f32::INFINITY
            } else {
                f32::NAN
            }
        }
        _ => sign * (1.0 + mantissa as f32 / 1024.0) * 2.0f32.powi(exponent - 15),
    }
}

/// The `TexFormat` whose layout is `pixel` x `data`, if there is one (the
/// readback API speaks `TexFormat`; the older `get_data(pixelFormat,
/// dataFormat)` calls map onto it here).
pub fn format_for_layout(pixel: PixelFormat, data: DataFormat) -> Option<TexFormat> {
    use TexFormat as F;
    let comps = PixelFormat::components(pixel);
    if matches!(pixel, PixelFormat::BGR | PixelFormat::BGRA) || comps == 3 {
        return None;
    }
    Some(match (comps, data) {
        (1, DataFormat::U8) => F::R8,
        (1, DataFormat::U16) => F::R16,
        (1, DataFormat::Float) => F::R32F,
        (2, DataFormat::U8) => F::RG8,
        (2, DataFormat::U16) => F::RG16,
        (2, DataFormat::Float) => F::RG32F,
        (4, DataFormat::U8) => F::RGBA8,
        (4, DataFormat::U16) => F::RGBA16,
        (4, DataFormat::Float) => F::RGBA32F,
        _ => return None,
    })
}

/// A non-negative float as an unsigned float of a 5-bit exponent and
/// `mantissa` bits, as `RG11B10F` packs them: rounded to nearest, negatives
/// are 0, values beyond the largest finite one are that one, NaN stays NaN.
fn f32_to_ufloat(value: f32, mantissa: u32) -> u32 {
    if value.is_nan() {
        return (0x1f << mantissa) | 1;
    }
    // The exponent has the width and bias of a half's: drop its sign and the
    // mantissa bits that don't fit.
    let half = f32_to_f16(value.max(0.0)) as u32 & 0x7fff;
    let shift = 10 - mantissa;
    let rounded = (half + (1 << (shift - 1)) - 1 + ((half >> shift) & 1)) >> shift;
    rounded.min((0x1f << mantissa) - 1)
}

fn ufloat_to_f32(bits: u32, mantissa: u32) -> f32 {
    f16_to_f32((bits << (10 - mantissa)) as u16)
}

/// RGB as an `RG11B10F` texel.
pub fn pack_rg11b10(rgb: [f32; 3]) -> u32 {
    f32_to_ufloat(rgb[0], 6) | f32_to_ufloat(rgb[1], 6) << 11 | f32_to_ufloat(rgb[2], 5) << 22
}

/// An `RG11B10F` texel as RGB.
pub fn unpack_rg11b10(bits: u32) -> [f32; 3] {
    [
        ufloat_to_f32(bits & 0x7ff, 6),
        ufloat_to_f32((bits >> 11) & 0x7ff, 6),
        ufloat_to_f32(bits >> 22, 5),
    ]
}

/// Bytes a texel of `format` takes in its native layout.
fn texel_stride(format: TexFormat) -> usize {
    match native_layout(format) {
        (_, Scalar::PackedRg11b10) => 4,
        (comps, scalar) => comps * scalar_bytes(scalar),
    }
}

/// A texel in the native layout of `format`, as RGBA floats: components the
/// format lacks are 0, alpha is 1.
fn decode_texel(format: TexFormat, texel: &[u8]) -> [f32; 4] {
    let mut rgba = [0.0f32, 0.0, 0.0, 1.0];
    match native_layout(format) {
        (_, Scalar::PackedRg11b10) => {
            let bits = u32::from_ne_bytes([texel[0], texel[1], texel[2], texel[3]]);
            rgba[..3].copy_from_slice(&unpack_rg11b10(bits));
        }
        (comps, scalar) => {
            let size = scalar_bytes(scalar);
            for (c, value) in rgba.iter_mut().enumerate().take(comps) {
                *value = decode_component(scalar, &texel[c * size..(c + 1) * size]);
            }
        }
    }
    rgba
}

/// Append RGBA floats as a texel in the native layout of `format`; components
/// it lacks are dropped.
fn encode_texel(format: TexFormat, rgba: [f32; 4], out: &mut Vec<u8>) {
    match native_layout(format) {
        (_, Scalar::PackedRg11b10) => {
            out.extend_from_slice(&pack_rg11b10([rgba[0], rgba[1], rgba[2]]).to_ne_bytes());
        }
        (comps, scalar) => {
            for &v in rgba.iter().take(comps) {
                write_component(scalar, v, out);
            }
        }
    }
}

/// A component of a texel in the native layout of `scalar`, as a float.
fn decode_component(scalar: Scalar, bytes: &[u8]) -> f32 {
    match scalar {
        Scalar::PackedRg11b10 => unreachable!("packed texels are decoded whole"),
        Scalar::Unorm8 => bytes[0] as f32 / 255.0,
        Scalar::Unorm16 => u16::from_ne_bytes([bytes[0], bytes[1]]) as f32 / 65535.0,
        Scalar::Half => f16_to_f32(u16::from_ne_bytes([bytes[0], bytes[1]])),
        Scalar::Float => f32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
        Scalar::Unorm32 => {
            (u32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]) as f64 / 4294967295.0)
                as f32
        }
    }
}

fn scalar_bytes(scalar: Scalar) -> usize {
    match scalar {
        Scalar::Unorm8 => 1,
        Scalar::Unorm16 | Scalar::Half => 2,
        Scalar::Float | Scalar::Unorm32 | Scalar::PackedRg11b10 => 4,
    }
}

/// Convert texels from the native layout of `src` to that of `dst` (both
/// tightly packed; the readback path of the wgpu executor, which reads in the
/// texture's own format). Components `src` lacks are 0, alpha is 1, and
/// components `dst` lacks are dropped; values go through `f32` and are
/// rounded and clamped as OpenGL does for a `glReadPixels` into a fixed-point
/// type. Equal formats are returned as they are.
pub fn convert_format(src: TexFormat, bytes: &[u8], dst: TexFormat) -> Cow<'_, [u8]> {
    if src == dst {
        return Cow::Borrowed(bytes);
    }
    let stride = texel_stride(src);
    let mut out = Vec::with_capacity(bytes.len() / stride.max(1) * texel_stride(dst));
    for texel in bytes.chunks_exact(stride) {
        encode_texel(dst, decode_texel(src, texel), &mut out);
    }
    Cow::Owned(out)
}

fn source_scalar_size(df: DataFormat) -> usize {
    DataFormat::get_size(df) as usize
}

/// A component of the source as a float: integers are normalized the way
/// OpenGL does it (unsigned `c / max`, signed `max(c / max, -1)`).
fn read_component(df: DataFormat, bytes: &[u8]) -> f32 {
    match df {
        DataFormat::U8 => bytes[0] as f32 / 255.0,
        DataFormat::I8 => (bytes[0] as i8 as f32 / 127.0).max(-1.0),
        DataFormat::U16 => u16::from_ne_bytes([bytes[0], bytes[1]]) as f32 / 65535.0,
        DataFormat::I16 => (i16::from_ne_bytes([bytes[0], bytes[1]]) as f32 / 32767.0).max(-1.0),
        DataFormat::U32 => {
            (u32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]) as f64 / 4294967295.0)
                as f32
        }
        DataFormat::I32 => {
            ((i32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]) as f64 / 2147483647.0)
                .max(-1.0)) as f32
        }
        DataFormat::Float => f32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
    }
}

fn write_component(scalar: Scalar, value: f32, out: &mut Vec<u8>) {
    match scalar {
        Scalar::PackedRg11b10 => unreachable!("packed texels are encoded whole"),
        Scalar::Unorm8 => out.push((value.clamp(0.0, 1.0) * 255.0).round() as u8),
        Scalar::Unorm16 => {
            out.extend_from_slice(&((value.clamp(0.0, 1.0) * 65535.0).round() as u16).to_ne_bytes())
        }
        Scalar::Half => out.extend_from_slice(&f32_to_f16(value).to_ne_bytes()),
        Scalar::Float => out.extend_from_slice(&value.to_ne_bytes()),
        Scalar::Unorm32 => out.extend_from_slice(
            &((value.clamp(0.0, 1.0) as f64 * 4294967295.0).round() as u32).to_ne_bytes(),
        ),
    }
}

/// Convert `bytes`, tightly packed texels laid out as `pixel` x `data`, to the
/// native layout of `dst`. Components the source lacks are 0, except alpha,
/// which is 1 (what OpenGL does for an `RGB` upload into an `RGBA8` texture);
/// components `dst` lacks are dropped. Integer and float sources are converted
/// with OpenGL's rules (round to nearest, clamp for normalized destinations). A
/// source that already is in the native layout is returned as it is.
pub fn convert_texels(
    pixel: PixelFormat,
    data: DataFormat,
    bytes: &[u8],
    dst: TexFormat,
) -> Cow<'_, [u8]> {
    let (dst_comps, dst_scalar) = native_layout(dst);
    let src_comps = PixelFormat::components(pixel) as usize;
    let swizzled = matches!(pixel, PixelFormat::BGR | PixelFormat::BGRA);
    let native_scalar = matches!(
        (data, dst_scalar),
        (DataFormat::U8, Scalar::Unorm8)
            | (DataFormat::U16, Scalar::Unorm16)
            | (DataFormat::Float, Scalar::Float)
    );
    if src_comps == dst_comps && native_scalar && !swizzled {
        return Cow::Borrowed(bytes);
    }

    let scalar_size = source_scalar_size(data);
    let src_stride = src_comps * scalar_size;
    let texels = bytes.len() / src_stride.max(1);
    let mut out = Vec::with_capacity(texels * texel_stride(dst));
    for texel in bytes.chunks_exact(src_stride).take(texels) {
        // Source channels in R, G, B, A order.
        let mut rgba = [0.0f32, 0.0, 0.0, 1.0];
        for c in 0..src_comps {
            let at = c * scalar_size;
            let v = read_component(data, &texel[at..at + scalar_size]);
            let channel = if swizzled && c < 3 { 2 - c } else { c };
            rgba[channel] = v;
        }
        encode_texel(dst, rgba, &mut out);
    }
    Cow::Owned(out)
}

/// Convert float texels (tightly packed, `comps` floats each) to the native
/// layout of `dst`. Convenience over [`convert_texels`] for engine-side data.
pub fn convert_floats(pixel: PixelFormat, floats: &[f32], dst: TexFormat) -> Vec<u8> {
    #[allow(unsafe_code)]
    // SAFETY: reinterpreting `f32`s as their bytes.
    let bytes = unsafe {
        std::slice::from_raw_parts(floats.as_ptr() as *const u8, std::mem::size_of_val(floats))
    };
    convert_texels(pixel, DataFormat::Float, bytes, dst).into_owned()
}

/// Convert a slice of engine data (`Vec3`s, `Vec4`s, floats, ...) laid out as
/// `pixel` x `data` to the native layout of `dst`.
pub fn convert_slice<T>(data: &[T], pixel: PixelFormat, df: DataFormat, dst: TexFormat) -> Vec<u8> {
    #[allow(unsafe_code)]
    // SAFETY: a byte view of plain data the caller owns for the call.
    let bytes = unsafe {
        std::slice::from_raw_parts(data.as_ptr() as *const u8, std::mem::size_of_val(data))
    };
    convert_texels(pixel, df, bytes, dst).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::CUBE_FACES;

    #[test]
    fn face_layers_follow_cube_face_order() {
        for (layer, face) in CUBE_FACES.iter().enumerate() {
            assert_eq!(face_layer(*face), layer as u32);
            assert_eq!(CubeFace::get(layer as i32), *face);
        }
    }

    #[test]
    fn mip_counts() {
        assert_eq!(full_mip_count(TexDim::D2, [1, 1, 1]), 1);
        assert_eq!(full_mip_count(TexDim::D2, [256, 128, 1]), 9);
        assert_eq!(full_mip_count(TexDim::D2, [1280, 720, 1]), 11);
        assert_eq!(full_mip_count(TexDim::D1, [256, 1, 1]), 9);
        assert_eq!(full_mip_count(TexDim::D3, [8, 16, 4]), 5);
    }

    #[test]
    fn desc_mips_are_clamped() {
        let d = TexDesc::d2(64, 64, TexFormat::RGBA8);
        assert_eq!(d.mips, 1);
        assert_eq!(d.with_mips(0).mips, 7);
        assert_eq!(d.with_mips(3).mips, 3);
        assert_eq!(d.with_mips(99).mips, 7);
        assert_eq!(
            TexDesc::d2(64, 64, TexFormat::Depth32F).with_mips(0).mips,
            1
        );
    }

    #[test]
    fn level_sizes_halve_and_stop_at_one() {
        let d = TexDesc::d3(8, 4, 2, TexFormat::R8);
        assert_eq!(d.level_size(0), [8, 4, 2]);
        assert_eq!(d.level_size(1), [4, 2, 1]);
        assert_eq!(d.level_size(3), [1, 1, 1]);
        assert_eq!(d.level_bytes(1), 8);
    }

    #[test]
    fn default_usage_excludes_attachment_for_1d() {
        assert!(!TexUsages::default_for(TexDim::D1).contains(TexUsages::ATTACHMENT));
        assert!(TexUsages::default_for(TexDim::D2).contains(TexUsages::ATTACHMENT));
    }

    #[test]
    fn native_layouts_pass_through() {
        let bytes = [1u8, 2, 3, 4];
        let out = convert_texels(PixelFormat::RGBA, DataFormat::U8, &bytes, TexFormat::RGBA8);
        assert!(matches!(out, Cow::Borrowed(_)));
        let floats = [0.5f32, 0.25];
        let out = convert_floats(PixelFormat::RG, &floats, TexFormat::RG32F);
        assert_eq!(out.len(), 8);
    }

    #[test]
    fn rgb_float_to_rgba8_rounds_and_sets_alpha() {
        let out = convert_floats(
            PixelFormat::RGB,
            &[0.0, 0.5, 1.0, 0.2, 0.4, 0.6],
            TexFormat::RGBA8,
        );
        assert_eq!(out, vec![0, 128, 255, 255, 51, 102, 153, 255]);
    }

    #[test]
    fn float_to_half() {
        let out = convert_floats(PixelFormat::RG, &[0.0, 1.0], TexFormat::RG16F);
        assert_eq!(out, [0u16.to_ne_bytes(), 0x3c00u16.to_ne_bytes()].concat());
        assert_eq!(f32_to_f16(65504.0), 0x7bff);
        assert_eq!(f32_to_f16(1e-8), 0);
        assert_eq!(f32_to_f16(f32::INFINITY), 0x7c00);
    }

    #[test]
    fn bgr_is_swizzled() {
        let out = convert_texels(
            PixelFormat::BGR,
            DataFormat::U8,
            &[10, 20, 30],
            TexFormat::RGBA8,
        );
        assert_eq!(out.as_ref(), &[30, 20, 10, 255]);
    }

    #[test]
    fn layouts_map_to_formats() {
        assert_eq!(
            format_for_layout(PixelFormat::Red, DataFormat::Float),
            Some(TexFormat::R32F)
        );
        assert_eq!(
            format_for_layout(PixelFormat::RGBA, DataFormat::U8),
            Some(TexFormat::RGBA8)
        );
        assert_eq!(format_for_layout(PixelFormat::RGB, DataFormat::Float), None);
    }

    #[test]
    fn rg11b10_packs_and_unpacks() {
        // Exact where the mantissa fits, rounded to nearest where it doesn't.
        let exact = [1.0, 0.5, 96.0];
        assert_eq!(unpack_rg11b10(pack_rg11b10(exact)), exact);
        let third = unpack_rg11b10(pack_rg11b10([1.0 / 3.0; 3]));
        assert!((third[0] - 1.0 / 3.0).abs() <= 1.0 / 3.0 / 128.0);
        assert!((third[2] - 1.0 / 3.0).abs() <= 1.0 / 3.0 / 64.0);
        // Negatives are 0; beyond the largest finite value, that value.
        assert_eq!(
            unpack_rg11b10(pack_rg11b10([-1.0, 1e9, 1e9])),
            [0.0, 65024.0, 64512.0]
        );
        let rgb = pack_rg11b10([0.25, 2.0, 8.0]).to_ne_bytes();
        let as_rgba16f = convert_format(TexFormat::RG11B10F, &rgb, TexFormat::RGBA16F);
        let back = convert_format(TexFormat::RGBA16F, &as_rgba16f, TexFormat::RG11B10F);
        assert_eq!(&back[..], &rgb);
    }

    #[test]
    fn readback_conversion_between_formats() {
        // RGBA16F (1.0, 0.5, 0.25, 2.0) -> RGBA8 clamps and rounds.
        let half = |v: f32| f32_to_f16(v).to_ne_bytes();
        let src: Vec<u8> = [1.0, 0.5, 0.25, 2.0]
            .iter()
            .flat_map(|&v| half(v))
            .collect();
        let out = convert_format(TexFormat::RGBA16F, &src, TexFormat::RGBA8);
        assert_eq!(out.as_ref(), &[255, 128, 64, 255]);
        // RGBA16F -> R32F keeps the first component as a float.
        let out = convert_format(TexFormat::RGBA16F, &src, TexFormat::R32F);
        assert_eq!(out.as_ref(), 1.0f32.to_ne_bytes());
        // R8 -> RGBA8 fills green and blue with 0 and alpha with 1.
        let out = convert_format(TexFormat::R8, &[7], TexFormat::RGBA8);
        assert_eq!(out.as_ref(), &[7, 0, 0, 255]);
        // Same format: untouched.
        assert!(matches!(
            convert_format(TexFormat::RG8, &[1, 2], TexFormat::RG8),
            Cow::Borrowed(_)
        ));
        assert_eq!(f16_to_f32(f32_to_f16(0.75)), 0.75);
    }
}
