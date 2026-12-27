-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Tex2D
Tex2D = {}

---@param r Renderer
---@param sx integer
---@param sy integer
---@param format TexFormat
---@return Tex2D
function Tex2D.Create(r, sx, sy, format) end

-- A texture with `mips` levels (0 = the full chain) and the `TexUsage`
-- bits in `usage` (0 = the default for the kind).
---@param r Renderer
---@param sx integer
---@param sy integer
---@param format TexFormat
---@param mips integer
---@param usage integer
---@return Tex2D
function Tex2D.CreateDesc(r, sx, sy, format, mips, usage) end

---@param r Renderer
---@param name string
---@return Tex2D
function Tex2D.Load(r, name) end

---@return Tex2D
function Tex2D:clone() end

---@param r Renderer
---@return Tex2D
function Tex2D.ScreenCapture(r) end

---@param r Renderer
---@param path string
function Tex2D:save(r, path) end

-- Like `save`, but only reads the texture here: a thread compresses and
-- writes it. The file is there once `saves_running` no longer counts it,
-- unless it could not be written.
---@param r Renderer
---@param path string
function Tex2D:saveAsync(r, path) end

-- How many pictures of `save_async` are still being written.
---@return integer
function Tex2D.SavesRunning() end

-- Waits until every picture of `save_async` is written.
function Tex2D.FinishSaves() end

-- View of the whole texture: mip level 0 as a render attachment, every
-- level when sampled (`TexView:mips` narrows it).
---@return TexView
function Tex2D:view() end

-- View of one mip level, usable as a render attachment.
---@param level integer
---@return TexView
function Tex2D:mipView(level) end

---@param r Renderer
---@param red number
---@param green number
---@param blue number
---@param alpha number
function Tex2D:clear(r, red, green, blue, alpha) end

-- A new texture with the same description and contents (every mip
-- level), copied on the GPU.
---@param r Renderer
---@return Tex2D
function Tex2D:deepClone(r) end

-- Fill the mip levels below 0 from level 0.
---@param r Renderer
function Tex2D:genMipmap(r) end

---@param r Renderer
---@param pf PixelFormat
---@param df DataFormat
---@return Bytes
function Tex2D:getDataBytes(r, pf, df) end

---@return TexFormat
function Tex2D:getFormat() end

---@return Vec2i
function Tex2D:getSize() end

-- Size of mip `level`: each side halves per level and stops at 1.
---@param level integer
---@return Vec2i
function Tex2D:getSizeLevel(level) end

---@param r Renderer
---@param data Bytes
---@param pf PixelFormat
---@param df DataFormat
function Tex2D:setDataBytes(r, data, pf, df) end

---@param r Renderer
---@param x integer
---@param y integer
---@param red number
---@param green number
---@param blue number
---@param alpha number
function Tex2D:setTexel(r, x, y, red, green, blue, alpha) end
