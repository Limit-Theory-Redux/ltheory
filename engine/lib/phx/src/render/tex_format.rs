#[luajit_ffi_gen::luajit_ffi(with_impl = true, repr = "u32")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TexFormat {
    R8,
    R16,
    R16F,
    R32F,
    RG8,
    RG16,
    RG16F,
    RG32F,
    RGBA8,
    RGBA16,
    RGBA16F,
    RGBA32F,
    Depth16,
    Depth24,
    Depth32F,
    /// Three unsigned floats packed in 32 bits (11, 11 and 10 bits: a 5-bit
    /// exponent each, 6, 6 and 5 bits of mantissa), no alpha: HDR color at
    /// half the memory of `RGBA16F`, for textures that need no alpha and no
    /// negative values.
    RG11B10F,
    /// Unsigned 16-bit floats, no alpha, compressed to 16 bytes per block of
    /// 4x4 texels: HDR color at a quarter of `RG11B10F`'s memory. Only for
    /// cubes that are generated (`TexGen`): it can't be rendered to, uploaded
    /// or read back, and an adapter may lack it
    /// (`Renderer:hasCompressedHdr`).
    BC6H,
}

#[luajit_ffi_gen::luajit_ffi]
impl TexFormat {
    pub fn components(this: Self) -> i32 {
        match this {
            Self::R8
            | Self::R16
            | Self::R16F
            | Self::R32F
            | Self::Depth16
            | Self::Depth24
            | Self::Depth32F => 1,
            Self::RG11B10F | Self::BC6H => 3,
            Self::RG8 | Self::RG16 | Self::RG16F | Self::RG32F => 2,
            Self::RGBA8 | Self::RGBA16 | Self::RGBA16F | Self::RGBA32F => 4,
        }
    }

    pub fn get_size(this: Self) -> i32 {
        match this {
            // `BC6H`: 16 bytes for 16 texels
            Self::R8 | Self::BC6H => 1,
            Self::R16 | Self::R16F | Self::RG8 | Self::Depth16 => 2,
            Self::Depth24 => 3,
            Self::R32F
            | Self::RG16
            | Self::RG16F
            | Self::RGBA8
            | Self::Depth32F
            | Self::RG11B10F => 4,
            Self::RG32F | Self::RGBA16 | Self::RGBA16F => 8,
            Self::RGBA32F => 16,
        }
    }

    pub fn is_color(this: Self) -> bool {
        this != Self::Depth16 && this != Self::Depth24 && this != Self::Depth32F
    }

    pub fn is_depth(this: Self) -> bool {
        this == Self::Depth16 || this == Self::Depth24 || this == Self::Depth32F
    }
}
