local Pipelines = require('Render.Pipelines')
local ffi = require('ffi')
-- Required here, not the Gen global: that is only there once the game state
-- has loaded the Legacy namespace, and the menu loads this file for every app.
local Primitive = require('Shared.Gen.Primitive')

---@class PulseRenderState
---@field mode BlendMode
---@field eye Position
---@field headSize? number
---@field tailWidth? number
---@field tailLength? number
---@class Pulse : CFFIType
---@field source integer
---@field type integer
---@field pos Position
---@field vel Vec3f
---@field dir Vec3f
---@field lifeMax number
---@field life number
---@field dist number
---@field matrix Matrix
---@field new fun(self: Pulse): Pulse
---@field refreshMatrix fun(self: Pulse, eye: Position)
---@field Render fun(projectiles: WeaponProjectile[], state: PulseRenderState)

local Pulse = CType.Struct('Pulse') --[[@as Pulse]]
Pulse:add(CType.Int32, 'source')
Pulse:add(CType.Int32, 'type')
Pulse:add(CType.Position, 'pos')
Pulse:add(CType.Vec3f, 'vel')
Pulse:add(CType.Vec3f, 'dir')
Pulse:add(CType.Float32, 'lifeMax')
Pulse:add(CType.Float32, 'life')
Pulse:add(CType.Float32, 'dist')
Pulse:add(CType.Matrix, 'matrix')

---@type Mesh|nil
local meshHead
---@type Mesh|nil
local meshTail
---@type Shader|nil
local shaderHead
---@type Shader|nil
local shaderTail
---@type Shader|nil
local shaderMissileHead
---@type Shader|nil
local shaderMissileTail
---@type Shader|nil
local shaderLaserBoltHead
---@type Shader|nil
local shaderLaserBoltTail
---@type ShaderBlockType|nil
local DrawBlock

Preload.Add(function()
    meshHead = Primitive.Billboard(-1, -1, 1, 1)
    meshTail = Primitive.Billboard(-1, -1, 1, 0)
    shaderHead = Cache.Shader('billboard/quad_draw', 'effect/pulsehead_draw')
    shaderTail = Cache.Shader('billboard/axis_draw', 'effect/pulsetail_draw')
    shaderMissileHead = Cache.Shader('billboard/quad_draw', 'effect/missilehead_draw')
    shaderMissileTail = Cache.Shader('billboard/axis_draw', 'effect/missiletail_draw')
    shaderLaserBoltHead = Cache.Shader('billboard/quad_draw', 'effect/laserbolthead_draw')
    shaderLaserBoltTail = Cache.Shader('billboard/axis_draw', 'effect/laserbolttail_draw')
    DrawBlock = shaderHead:blockType('DrawBlock')
end)

Pulse:setInitializer(function(self)
    self.matrix = Matrix.Identity()
end)

Pulse:addOnDestruct(function(self)
    DecRef(self.source)
end)

Pulse:define()

---@param eye Position
function Pulse:refreshMatrix(eye)
    self.matrix = Matrix.LookUp(self.pos:relativeTo(eye), self.dir:inverse(), Math.OrthoVector(self.dir))
end

---@param proj WeaponProjectile
---@return boolean
local function isPulse(proj)
    return proj.shaderKey ~= 'missile' and proj.shaderKey ~= 'laserbolt'
end

---@param proj WeaponProjectile
---@return boolean
local function isMissile(proj)
    return proj.shaderKey == 'missile'
end

---@param proj WeaponProjectile
---@return boolean
local function isLaserBolt(proj)
    return proj.shaderKey == 'laserbolt'
end

--- Draw `mesh` once per projectile `want` selects, in the additive pass: the
--- pipeline carries the shader and the additive scene state, the draw block
--- the transform (`drawUser[0]` color and alpha, `drawUser[1]` sprite size).
---@param pass RenderPass
---@param shader Shader
---@param mesh Mesh
---@param projectiles WeaponProjectile[]
---@param want fun(proj: WeaponProjectile): boolean
---@param fillSize fun(user: table<integer, number>, proj: WeaponProjectile, pulse: Pulse)
local function drawSprites(pass, shader, mesh, projectiles, want, fillSize)
    ---@cast DrawBlock ShaderBlockType
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    for i = 1, #projectiles do
        local proj = projectiles[i]
        if want(proj) then
            local pulse = proj.effect
            ---@type DrawBlockData
            local d = pass:alloc(DrawBlock)
            ffi.copy(d.mWorld, pulse.matrix.m, 64)
            local user = d.drawUser
            user[0], user[1], user[2] = proj.pColorR, proj.pColorG, proj.pColorB
            user[3] = pulse.life / pulse.lifeMax
            fillSize(user, proj, pulse)
            pass:drawMesh(mesh)
        end
    end
end

---@param projectiles WeaponProjectile[]
---@param state PulseRenderState
function Pulse.Render(projectiles, state)
    if state.mode == BlendMode.Additive then
        do -- Recalculate matrices.
            for i = 1, #projectiles do
                local proj  = projectiles[i]
                local pulse = proj.effect
                pulse:refreshMatrix(state.eye)
            end
        end

        local pass = Renderer:currentPass()

        ---@param user table<integer, number>
        ---@param proj WeaponProjectile
        local function headSize(user, proj)
            user[4] = proj.pulseHeadSize or state.headSize or 16
        end
        ---@param user table<integer, number>
        ---@param proj WeaponProjectile
        ---@param pulse Pulse
        local function tailSize(user, proj, pulse)
            user[4] = proj.pulseTailWidth or state.tailWidth or 16
            user[5] = min(proj.pulseTailLength or state.tailLength or Config.gen.compTurretPulseStats.size,
                1.5 * pulse.dist)
        end

        ---@cast meshHead Mesh
        ---@cast meshTail Mesh
        ---@cast shaderHead Shader
        ---@cast shaderTail Shader
        ---@cast shaderMissileHead Shader
        ---@cast shaderMissileTail Shader
        ---@cast shaderLaserBoltHead Shader
        ---@cast shaderLaserBoltTail Shader

        do -- Heads
            Profiler.Begin('Pulse.RenderAdditive.Head')
            drawSprites(pass, shaderHead, meshHead, projectiles, isPulse, headSize)
            drawSprites(pass, shaderMissileHead, meshHead, projectiles, isMissile, headSize)
            drawSprites(pass, shaderLaserBoltHead, meshHead, projectiles, isLaserBolt, headSize)
            Profiler.End()
        end

        do -- Tails
            Profiler.Begin('Pulse.RenderAdditive.Tail')
            drawSprites(pass, shaderTail, meshTail, projectiles, isPulse, tailSize)
            drawSprites(pass, shaderMissileTail, meshTail, projectiles, isMissile, tailSize)
            drawSprites(pass, shaderLaserBoltTail, meshTail, projectiles, isLaserBolt, tailSize)
            Profiler.End()
        end
    end
end

return Pulse
