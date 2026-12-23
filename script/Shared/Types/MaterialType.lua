local Material = require("Shared.Rendering.Material")
local Materials = require("Shared.Registries.Materials")
local Pipelines = require("Render.Pipelines")

---@class (exact) MaterialTextureSpec
---@field tex Tex1D|Tex2D|Tex3D|TexCube|nil  default texture (shared by every instance); set per instance otherwise
---@field sampler integer|nil                 a `Samplers.*` preset or `Sampler.Get(desc)`; default by texture kind

---@class (exact) MaterialTypeState
---@field blend BlendMode          picks the scene bucket (opaque, additive, alpha) and the blending
---@field cull CullFace|nil        default: that of the scene pass of the bucket
---@field depthTest boolean|nil    default: that of the scene pass of the bucket
---@field depthWrite boolean|nil   default: that of the scene pass of the bucket

--- A value for a `MaterialParams` field: a scalar, or a vector for a `vecN`.
---@alias MaterialParamValue number|boolean|Vec2f|Vec3f|Vec4f

--- Per-draw user buffer (`drawUser`, a `Vec4f[7]` cdata array) passed to `perDraw`.
---@alias DrawUserBuffer table<integer, Vec4f>

---@class (exact) MaterialTypeConstructor
---@field name string
---@field shader string[]                          { vertex, fragment } shader names for `Cache.Shader`
---@field state MaterialTypeState
---@field defaults table<string, MaterialParamValue>|nil `MaterialParams` fields every instance starts with
---@field textures table<string, MaterialTextureSpec>|nil
---@field perDraw fun(entity: Entity, user: DrawUserBuffer)|nil
---                  fills `drawUser` (a `Vec4f[7]`) of each drawn mesh; called for the meshes that survive culling
---@field timedPass string|nil  profiling: with `Config.render.debug.timedPasses` on, its draws go in a
---                  scene pass of their own, labelled `<bucket pass>.<timedPass>`, so its GPU time shows apart

local materialTypeClass = Class("MaterialType")
---@class (exact) MaterialType
---@field name string
---@field shader Shader
---@field state MaterialTypeState  with the scene-pass defaults filled in
---@field defaults table<string, MaterialParamValue>
---@field textures table<string, MaterialTextureSpec>
---@field perDraw fun(entity: Entity, user: DrawUserBuffer)|nil
---@field timedPass string|nil
---@field paramsType ffi.ctype*|nil  the LuaJIT type of the shader's `MaterialParams` block (see `regenerate`)
---@field paramsHash integer         `shader:blockHash('MaterialParams')` the type was made from
---@field new? fun(args: MaterialTypeConstructor): MaterialType|nil
---@overload fun(args: MaterialTypeConstructor): MaterialType
local MaterialType = materialTypeClass

--- Define and register a material type.
---@param args MaterialTypeConstructor
---@return MaterialType|nil
function MaterialType.new(args)
    if not args.name then
        Log.Warn("No name set for MaterialType")
        return nil
    end
    if Materials[args.name] then
        Log.Warn("Attempting to recreate material type: " .. args.name)
        return Materials[args.name]
    end
    if type(args.shader) ~= "table" or not args.shader[1] or not args.shader[2] then
        Log.Warn("shader = { vertex, fragment } missing for MaterialType: " .. args.name)
        return nil
    end
    if not args.state or args.state.blend == nil then
        Log.Warn("state.blend missing for MaterialType: " .. args.name)
        return nil
    end

    -- Fixed-function state: what the scene pass of the bucket used to push.
    local scene = (Pipelines.Scene[args.state.blend] or Pipelines.Alpha) --[[@as { cull: CullFace, depthTest: boolean, depthWrite: boolean }]]
    ---@generic T
    ---@param value T|nil
    ---@param default T
    ---@return T
    local function pick(value, default)
        if value ~= nil then return value end
        return default
    end
    local state = {
        blend = args.state.blend,
        cull = pick(args.state.cull, scene.cull),
        depthTest = pick(args.state.depthTest, scene.depthTest),
        depthWrite = pick(args.state.depthWrite, scene.depthWrite),
    }

    ---@class (exact) MaterialType
    local self = setmetatable({
        name = args.name,
        shader = Cache.Shader(args.shader[1], args.shader[2]),
        state = state,
        defaults = args.defaults or {},
        textures = args.textures or {},
        perDraw = args.perDraw,
        timedPass = args.timedPass,
    }, materialTypeClass)

    self:regenerate()

    -- Textures every instance shares need their mip chain once.
    for _, spec in pairs(self.textures) do
        if spec.tex then
            Material.EnsureMips(spec.tex, spec.sampler or Samplers.LinearMipRepeatAniso)
        end
    end

    return Materials:new(args.name, self)
end

--- (Re)make the LuaJIT type of the shader's `MaterialParams` block from its
--- current layout. Called when the type is created and after the shader was
--- hot reloaded (`Material.OnShaderReloaded`): a reload gives the shader a new
--- block layout, and with it a new ctype.
function MaterialType:regenerate()
    local shader = self.shader
    if shader:blockSize("MaterialParams") > 0 then
        self.paramsType = shader:blockType("MaterialParams")
        self.paramsHash = shader:blockHash("MaterialParams")
    else
        self.paramsType = nil
        self.paramsHash = 0
    end
end

--- A material with its own parameters and bind group: `instance:params()` for
--- the typed `MaterialParams`, `setTexture(name, tex)`, `commit()`.
---@return MaterialInstance
function MaterialType:instance()
    return Material(self)
end

return MaterialType
