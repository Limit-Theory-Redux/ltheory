-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Tex2D
---@field Create fun(r: Renderer, sx: integer, sy: integer, format: TexFormat): Tex2D
---@field CreateDesc fun(r: Renderer, sx: integer, sy: integer, format: TexFormat, mips: integer, usage: integer): Tex2D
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

---@return Tex2D
function Tex2D:clone() end

-- View of the whole texture: mip level 0 as a render attachment, every
-- level when sampled (`TexView:mips` narrows it).
---@return TexView
function Tex2D:view() end

-- View of one mip level, usable as a render attachment.
---@param level integer
---@return TexView
function Tex2D:mipView(level) end

---@return TexFormat
function Tex2D:getFormat() end

---@return Vec2i
function Tex2D:getSize() end

-- Size of mip `level`: each side halves per level and stops at 1.
---@param level integer
---@return Vec2i
function Tex2D:getSizeLevel(level) end
