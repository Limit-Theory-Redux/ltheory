local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Gen.Primitive")
local ffi = require("ffi")

--- The mining laser, seen: while the laser runs, a beam from the laser's
--- mount (the ship's nose when that is not known) to the rock, cutting at one spot on the face toward the ship, then
--- lifting and striking another. Each strike flares in, holds with a
--- flicker, and the hit point glows (a point light at the cut).
---
--- One entity while it runs (a render fn and the light), gone when it stops.
--- Looks only: what is cut and when is Meridian:updateMining's.
---
--- The module is the player's beam; `MiningBeam.new()` makes another, each
--- with its own entity (the NPC Bakunawas' lances: Meridian:updateLunarBeams).
---@class (exact) MiningBeamState
---@field ship Entity
---@field rock Entity
---@field style string
---@field surface? boolean
---@field source? fun(): Position|nil
---@field spot? number[]
---@field strikeTime? number
---@field t number
---@field seed? number

---@class (exact) MiningBeam
---@field entity Entity|nil
---@field state MiningBeamState|nil
---@field new fun(): MiningBeam
local MiningBeam = {
    entity = nil,
    state = nil,
}
local Instance = { __index = MiningBeam }

--- Another beam, apart from the player's.
---@return MiningBeam
function MiningBeam.new()
    return setmetatable({ entity = nil, state = nil }, Instance)
end

-- `width`: times WIDTH; `steady`: one unbroken beam on one spot, no strikes;
-- `glow`: the cut light's brightness
local STYLES = {
    mining  = { color = Color(1.00, 0.55, 0.20, 1.0), light = Color(1.0, 0.6, 0.25, 1.0), width = 1, glow = 2.5 },
    salvage = { color = Color(0.20, 0.92, 0.88, 1.0), light = Color(0.25, 0.95, 0.90, 1.0), width = 1, glow = 2.5 },
    -- The Lunar Lance: a siege beam, thick and steady, lighting the moon's face
    lance   = { color = Color(0.78, 1.00, 0.86, 1.0), light = Color(0.80, 1.0, 0.90, 1.0), width = 7, glow = 14,
                steady = true },
}
local WIDTH = 0.004                  -- game units (40 m)
local STRIKE_MIN, STRIKE_MAX = 2.4, 4.2 -- seconds on one spot
local GAP = 0.10                     -- seconds the beam is off between spots
local FLARE = 0.14                   -- seconds a strike takes to come up

---@type Mesh|nil
local beamMesh
---@type Shader|nil
local beamShader
---@type ShaderBlockType<DrawBlockData>|nil
local DrawBlock

local rng = RNG.Create(7331)

---@param entity Entity|nil
---@return Position|nil, number radius, Quat|nil
local function place(entity)
    if not entity or not entity:isValid() then return nil, 0, nil end
    local rbCmp = entity:get(Physics.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() or 0, body:getRot() end
    local transform = entity:get(Physics.Transform)
    if transform then return transform:getPos(), transform:getScale() or 0, nil end
    return nil, 0, nil
end

--- A new spot on the rock's face toward the ship: a direction from the
--- rock's centre, kept in the rock's own frame so the cut turns with it.
---@param s MiningBeamState
local function newSpot(s)
    local shipPos = place(s.ship)
    local rockPos = place(s.rock)
    if not shipPos or not rockPos then return end
    local rel = shipPos:relativeTo(rockPos)
    local len = rel:length()
    if len < 1e-9 then return end
    -- Toward the ship, tightly clustered (~18 deg) so irregular asteroid meshes
    -- are always hit cleanly rather than grazed in empty space.
    local x, y, z = rel.x / len, rel.y / len, rel.z / len
    -- (a moon's face is huge next to the ship: the spots stay close together)
    local spread = s.surface and 0.004 or 0.28
    x = x + (rng:getUniform() * 2 - 1) * spread
    y = y + (rng:getUniform() * 2 - 1) * spread
    z = z + (rng:getUniform() * 2 - 1) * spread
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-6 then x, y, z, l = rel.x / len, rel.y / len, rel.z / len, 1 end
    s.spot = { x / l, y / l, z / l }
    s.strikeTime = (STYLES[s.style] or STYLES.mining).steady and math.huge
        or STRIKE_MIN + rng:getUniform() * (STRIKE_MAX - STRIKE_MIN)
    s.t = 0
    s.seed = rng:getUniform() * 100
end

--- Where the beam starts and where it hits, this frame.
---@param s MiningBeamState
---@return Position|nil from, Position|nil to
local function endpoints(s)
    local shipPos, shipRadius, shipRot = place(s.ship)
    local rockPos, rockRadius = place(s.rock)
    if not shipPos or not rockPos or not s.spot then return nil, nil end
    local from = s.source and s.source() or shipPos
    if from == shipPos and shipRot then
        local f = shipRot:getForward()
        local k = shipRadius * 0.6
        from = Position(shipPos.x + f.x * k, shipPos.y + f.y * k, shipPos.z + f.z * k)
    end
    -- Anchor well inside the bounding sphere so bumpy asteroid faces are always
    -- hit; a moon is round, and hit at its surface
    local r = rockRadius * (s.surface and 0.99 or 0.55)
    local to = Position(rockPos.x + s.spot[1] * r, rockPos.y + s.spot[2] * r, rockPos.z + s.spot[3] * r)
    return from, to
end

--- How bright the beam is now (0 between strikes).
---@param s MiningBeamState
---@return number
local function strength(s)
    if s.t < 0 then return 0 end
    local up = math.min(1, s.t / FLARE)
    -- A steady beam swells and settles, slowly
    if (STYLES[s.style] or STYLES.mining).steady then return up * (0.90 + 0.10 * math.sin(s.t * 3.1)) end
    local flicker = 0.80 + 0.20 * math.sin(s.t * 47 + s.seed) * math.sin(s.t * 13.7 + s.seed * 2)
    return up * flicker
end

---@param s MiningBeamState|nil a beam's state
---@param blendMode BlendMode
local function draw(s, blendMode)
    if blendMode ~= BlendMode.Additive then return end
    if not s then return end
    local a = strength(s)
    if a <= 0.01 then return end
    local from, to = endpoints(s)
    if not from or not to then return end

    local axis = Vec3f(to.x - from.x, to.y - from.y, to.z - from.z)
    local length = axis:length()
    if length ~= length or length <= 1e-6 then return end

    if not beamMesh then
        beamMesh = Primitive.Billboard(-1, 0, 1, 1)
        beamShader = Cache.Shader("billboard/axis_draw", "effect/beam_draw")
        DrawBlock = beamShader:blockType("DrawBlock")
    end

    local eye = CameraManager:getEye()
    local startRelative = Vec3f(from.x - eye.x, from.y - eye.y, from.z - eye.z)
    local direction = axis:normalize()
    local matrix = Matrix.LookUp(startRelative, -direction, Math.OrthoVector(direction))

    local pass = Renderer:currentPass()
    ---@cast beamShader -nil
    ---@cast DrawBlock -nil
    ---@cast beamMesh -nil
    pass:setPipeline(Pipelines.get(beamShader, Pipelines.Additive))
    local d = pass:alloc(DrawBlock)
    ffi.copy(d.mWorld, matrix, 64)
    local user = d.drawUser
    local style = STYLES[s.style] or STYLES.mining
    local col = style.color
    user[0], user[1], user[2], user[3] = col.r, col.g, col.b, a
    user[4], user[5], user[6] = WIDTH * style.width * (0.7 + 0.3 * a), length, s.seed
    pass:drawMesh(beamMesh)
end

--- Start the beam (mining or salvaging began), or keep it on the same target.
---@param ship Entity
---@param rock Entity
---@param source (fun(): Position|nil)|nil where the laser's mount is now (else the ship's nose)
---@param style string|nil "mining" (default), "salvage" or "lance"
---@param surface boolean|nil a round body (a moon): the beam strikes its surface, close round the point nearest the ship
function MiningBeam:start(ship, rock, source, style, surface)
    style = style or "mining"
    if self.state and self.state.rock == rock and self.state.ship == ship and self.state.style == style then return end
    self:stop()
    self.state = { ship = ship, rock = rock, t = 0, source = source, style = style, surface = surface == true }
    newSpot(self.state)
    local lightColor = (STYLES[style] or STYLES.mining).light
    self.entity = Entity.Create("MiningBeamEntity",
        Physics.Transform(),
        Rendering.PointLight(lightColor, 0.25, 0),
        Rendering.Render(function(_entity, blendMode) draw(self.state, blendMode) end))
end

--- Stop the beam (mining stopped).
function MiningBeam:stop()
    if self.entity and self.entity:isValid() then
        Registry:destroyEntity(self.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.entity, self.state = nil, nil
end

--- Each frame: move between strikes, and keep the light on the cut.
---@param dt number
function MiningBeam:update(dt)
    local s = self.state
    if not s then return end
    if not (s.ship and s.ship:isValid() and s.rock and s.rock:isValid()) then
        self:stop()
        return
    end
    s.t = s.t + (dt or 0)
    if s.t >= s.strikeTime then
        newSpot(s)
        s.t = -GAP -- dark for a moment: the beam lifts and strikes anew
    end

    local entity = self.entity
    if not entity or not entity:isValid() then return end
    local _, to = endpoints(s)
    local transform = entity:get(Physics.Transform)
    if transform and to then transform:setPos(to) end
    local light = entity:get(Rendering.PointLight)
    if light and light.setIntensity then
        light:setIntensity((STYLES[s.style] or STYLES.mining).glow * strength(s))
    end
end

return MiningBeam
