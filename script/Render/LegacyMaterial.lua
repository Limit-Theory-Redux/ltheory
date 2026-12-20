-- TODO : Split materials in subdir + flesh them out more as a first-class
-- asset (maybe we can even put the glsl inline in the material files?)
-- TODO : Separate the concept of 'shading model' from 'material'
-- Metal shader is a specific shading model. Metal shader + metal/01_*
-- is a specific 'type' of metal
-- NOTE : Really they're just nested ShaderStates.

-- TODO: Remove hardcoded textures with a list of texture definitions
-- TODO: Allow other vertex shaders to be loaded rather than wvp
-- TODO: Allow variables to be updated automatically from other components
-- TODO: Update Material.Create constructor to take a vs and fs and blend mode as input.
-- TODO: Replace Material.Create so that it takes a MaterialInfo as input

-- Basically, incorporate the features of the "new" Material.lua (in Shared/Rendering/Material.lua)

local Material = Class("Material")

local allMaterials = {}

OnEvent('Engine.Reload', function()
    for i = 1, #allMaterials do
        allMaterials[i]:reload()
    end
end)

---@param tex Tex2D
local function setTextureState(tex)
    tex:genMipmap()
end

function Material.Create(name, diffuse, normal, spec)
    local self = Material()
    self.name = name
    self.texDiffuse = diffuse
    self.texNormal = normal
    self.texSpec = spec
    self.state = nil
    self.blendMode = BlendMode.Disabled

    if diffuse then
        setTextureState(diffuse)
    end

    if normal then
        setTextureState(normal)
    end

    if spec then
        setTextureState(spec)
    end

    self:reload()
    table.insert(allMaterials, self)
    return self
end

function Material:free()
    self.texDiffuse = nil
    self.texNormal = nil
    self.texSpec = nil
    self.state = nil
    for i, m in ipairs(allMaterials) do
        if m == self then
            remove(allMaterials, i)
            break
        end
    end
end

---@class LegacyShader : Shader
---@field hasVariable fun(self: LegacyShader, name: string): boolean
---@field getVariable fun(self: LegacyShader, name: string): integer

function Material:reload()
    local shaderState = rawget(_G, 'ShaderState')
    if not shaderState then return end
    local shader = Cache.Shader('wvp', self.name) --[[@as LegacyShader]]
    self.state = shaderState.Create(shader)

    if self.texDiffuse and shader:hasVariable('texDiffuse') then
        self.state:setTex2D('texDiffuse', self.texDiffuse)
    end

    if self.texNormal and shader:hasVariable('texNormal') then
        self.state:setTex2D('texNormal', self.texNormal)
    end

    if self.texSpec and shader:hasVariable('texSpec') then
        self.state:setTex2D('texSpec', self.texSpec)
    end

    self.imWorld   = shader:hasVariable('mWorld') and shader:getVariable('mWorld')
    self.imWorldIT = shader:hasVariable('mWorldIT') and shader:getVariable('mWorldIT')
    self.iScale    = shader:hasVariable('scale') and shader:getVariable('scale')
end

---@param body RigidBody
---@param entity Entity
---@param eye Position
function Material:updateState(body, entity, eye)
    -- Per-mesh instance uniforms are batched into ONE render command
    -- (Shader:ISetInstanceUniforms): mWorld + mWorldIT + scale. The old
    -- code sent three separate SetUniform commands with three FFI
    -- crossings, and computed mWorldIT via getToLocalMatrix (which
    -- REBUILDS the world matrix and inverts a fresh allocation). Deriving
    -- it from the cached world matrix halves the matrix allocations.
    --
    -- Allocations: getToWorldMatrix / getToLocalMatrix each build 2-3
    -- managed Matrix* (finalizer) objects. updateState runs once per
    -- mesh per frame (~1,200 meshes in the menu), so that was ~4,800
    -- managed Matrix allocations/frame - the main GC churn source. The
    -- _into variants write into a persistent scratch Matrix cdata owned
    -- by the material (no allocation); the values are consumed by
    -- iSetInstanceUniforms (which clones into the command) before the
    -- next mesh overwrites the scratch.
    local shader = self.state:shader()

    -- Lazy scratch matrices (plain cdata, no finalizer).
    if not self._scratchWorld then
        self._scratchWorld = Matrix()
        self._scratchWorldIT = Matrix()
    end

    local world = nil
    local worldIT = nil
    if self.imWorld then
        body:getToWorldMatrixInto(eye, self._scratchWorld)
        world = self._scratchWorld
    end
    if self.imWorldIT then
        -- getToLocalMatrixInto writes the world matrix into the scratch
        -- then inverts it in place - same result as world:inverse() with
        -- zero allocations.
        body:getToLocalMatrixInto(eye, self._scratchWorldIT)
        worldIT = self._scratchWorldIT
    end
    local scale = self.iScale and body:getScale() or nil
    if world then
        if worldIT and scale ~= nil then
            shader:iSetInstanceUniforms(self.imWorld, self.imWorldIT, self.iScale, world, worldIT, scale)
        else
            -- Materials that only use some of the trio: fall back to the
            -- individual setters so each present uniform still applies.
            shader:iSetMatrix(self.imWorld, world)
            if worldIT then shader:iSetMatrixT(self.imWorldIT, worldIT) end
            if scale ~= nil then shader:iSetFloat(self.iScale, scale) end
        end
    elseif worldIT then
        shader:iSetMatrixT(self.imWorldIT, worldIT)
        if scale ~= nil then shader:iSetFloat(self.iScale, scale) end
    elseif scale ~= nil then
        shader:iSetFloat(self.iScale, scale)
    end
    if self.onUpdateState then self.onUpdateState(shader, entity, eye) end
end

function Material:start()
    self.state:start()
    if self.onStart then self.onStart() end
end

function Material:stop()
    if self.onStop then self.onStop() end
    self.state:stop()
end

local cache = {}

function Material.Debug()
    if not cache.debug then
        cache.debug = Material.Create('material/devmat')
    end
    return cache.debug
end

function Material.DebugColor()
    if not cache.debugColor then
        cache.debugColor = Material.Create('material/solidcolor')
    end
    return cache.debugColor
end

function Material.DebugColorA()
    if not cache.debugColorA then
        cache.debugColorA = Material.Create('material/alphacolor')
    end
    return cache.debugColorA
end

function Material.Metal()
    if not cache.metal then
        cache.metal = Material.Create(
            'material/metal',
            Cache.Texture('metal/01_d'),
            Cache.Texture('metal/01_n'),
            Cache.Texture('metal/01_s'))
    end
    return cache.metal
end

function Material.Rock()
    if not cache.rock then
        cache.rock = Material.Create(
            'material/asteroid',
            Cache.Texture('rock'))
    end
    return cache.rock
end

return Material
