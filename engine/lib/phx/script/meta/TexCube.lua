-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) TexCube
---@field Create fun(r: Renderer, size: integer, format: TexFormat): TexCube
---@field CreateDesc fun(r: Renderer, size: integer, format: TexFormat, mips: integer, usage: integer): TexCube
TexCube = {}

---@param r Renderer
---@param size integer
---@param format TexFormat
---@return TexCube
function TexCube.Create(r, size, format) end

-- A cube with `mips` levels (0 = the full chain) and the `TexUsage` bits
-- in `usage` (0 = the default for the kind).
---@param r Renderer
---@param size integer
---@param format TexFormat
---@param mips integer
---@param usage integer
---@return TexCube
function TexCube.CreateDesc(r, size, format, mips, usage) end

-- View of the whole cube, for sampling.
---@return TexView
function TexCube:view() end

-- View of one face at mip level 0, usable as a render attachment.
---@param face CubeFace
---@return TexView
function TexCube:faceView(face) end

-- View of one face at the given mip level, usable as a render attachment.
---@param face CubeFace
---@param level integer
---@return TexView
function TexCube:faceMipView(face, level) end

---@return TexFormat
function TexCube:getFormat() end

---@return integer
function TexCube:getSize() end
