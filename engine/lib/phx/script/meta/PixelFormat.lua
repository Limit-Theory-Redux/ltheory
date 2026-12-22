-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) PixelFormat: integer
---@field DepthComponent PixelFormat
---@field Red PixelFormat
---@field RGB PixelFormat
---@field RGBA PixelFormat
---@field BGR PixelFormat
---@field BGRA PixelFormat
---@field RG PixelFormat
---@field Components fun(this: PixelFormat): integer
PixelFormat = {
    DepthComponent = 0,
    Red = 1,
    RGB = 2,
    RGBA = 3,
    BGR = 4,
    BGRA = 5,
    RG = 6,
}

---@param this PixelFormat
---@return integer
function PixelFormat.Components(this) end
