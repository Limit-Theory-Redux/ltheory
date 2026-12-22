-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) TexGen
---@field CubeBegin fun(r: Renderer, desc: GenDesc, size: integer, format: TexFormat, mips: integer): CubeGen
TexGen = {}

-- A new cube map like `cube`, to be generated a step at a time
-- (`CubeGen:step`): nothing is drawn yet.
---@param r Renderer
---@param desc GenDesc
---@param size integer
---@param format TexFormat
---@param mips integer
---@return CubeGen
function TexGen.CubeBegin(r, desc, size, format, mips) end
