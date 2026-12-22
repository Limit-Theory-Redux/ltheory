-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Tex1D
---@field Create fun(r: Renderer, size: integer, format: TexFormat): Tex1D
---@field CreateDesc fun(r: Renderer, size: integer, format: TexFormat, mips: integer, usage: integer): Tex1D
Tex1D = {}

---@param r Renderer
---@param size integer
---@param format TexFormat
---@return Tex1D
function Tex1D.Create(r, size, format) end

-- A texture with `mips` levels (0 = the full chain) and the `TexUsage`
-- bits in `usage` (0 = the default for the kind).
---@param r Renderer
---@param size integer
---@param format TexFormat
---@param mips integer
---@param usage integer
---@return Tex1D
function Tex1D.CreateDesc(r, size, format, mips, usage) end

-- View of the whole texture, for sampling.
---@return TexView
function Tex1D:view() end

---@return Tex1D
function Tex1D:clone() end

---@return TexFormat
function Tex1D:getFormat() end

---@return integer
function Tex1D:getSize() end
