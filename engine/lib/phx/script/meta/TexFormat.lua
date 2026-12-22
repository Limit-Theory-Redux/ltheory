-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) TexFormat: integer
---@field R8 TexFormat
---@field R16 TexFormat
---@field R16F TexFormat
---@field R32F TexFormat
---@field RG8 TexFormat
---@field RG16 TexFormat
---@field RG16F TexFormat
---@field RG32F TexFormat
---@field RGBA8 TexFormat
---@field RGBA16 TexFormat
---@field RGBA16F TexFormat
---@field RGBA32F TexFormat
---@field Depth16 TexFormat
---@field Depth24 TexFormat
---@field Depth32F TexFormat
---@field RGBA8Srgb TexFormat
---@field Components fun(this: TexFormat): integer
---@field GetSize fun(this: TexFormat): integer
---@field IsColor fun(this: TexFormat): boolean
---@field IsDepth fun(this: TexFormat): boolean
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
    RGBA8Srgb = 15,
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
