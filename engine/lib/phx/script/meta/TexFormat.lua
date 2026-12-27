-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class TexFormat
---@field R8 integer
---@field R16 integer
---@field R16F integer
---@field R32F integer
---@field RG8 integer
---@field RG16 integer
---@field RG16F integer
---@field RG32F integer
---@field RGBA8 integer
---@field RGBA16 integer
---@field RGBA16F integer
---@field RGBA32F integer
---@field Depth16 integer
---@field Depth24 integer
---@field Depth32F integer
---@field RG11B10F integer Three unsigned floats packed in 32 bits (11, 11 and 10 bits: a 5-bit exponent each, 6, 6 and 5 bits of mantissa), no alpha: HDR color at half the memory of `RGBA16F`, for textures that need no alpha and no negative values.
---@field BC6H integer Unsigned 16-bit floats, no alpha, compressed to 16 bytes per block of 4x4 texels: HDR color at a quarter of `RG11B10F`'s memory. Only for cubes that are generated (`TexGen`): it can't be rendered to, uploaded or read back, and an adapter may lack it (`Renderer:hasCompressedHdr`).
TexFormat = {
    R8 = 0,
    R16 = 1,
    R16F = 2,
    R32F = 3,
    RG8 = 4,
    RG16 = 5,
    RG16F = 6,
    RG32F = 7,
    RGBA8 = 8,
    RGBA16 = 9,
    RGBA16F = 10,
    RGBA32F = 11,
    Depth16 = 12,
    Depth24 = 13,
    Depth32F = 14,
    -- Three unsigned floats packed in 32 bits (11, 11 and 10 bits: a 5-bit
    -- exponent each, 6, 6 and 5 bits of mantissa), no alpha: HDR color at
    -- half the memory of `RGBA16F`, for textures that need no alpha and no
    -- negative values.
    RG11B10F = 15,
    -- Unsigned 16-bit floats, no alpha, compressed to 16 bytes per block of
    -- 4x4 texels: HDR color at a quarter of `RG11B10F`'s memory. Only for
    -- cubes that are generated (`TexGen`): it can't be rendered to, uploaded
    -- or read back, and an adapter may lack it
    -- (`Renderer:hasCompressedHdr`).
    BC6H = 16,
}

---@param this TexFormat
---@return integer
function TexFormat.Components(this) end

---@param this TexFormat
---@return integer
function TexFormat.GetSize(this) end

---@param this TexFormat
---@return boolean
function TexFormat.IsColor(this) end

---@param this TexFormat
---@return boolean
function TexFormat.IsDepth(this) end
