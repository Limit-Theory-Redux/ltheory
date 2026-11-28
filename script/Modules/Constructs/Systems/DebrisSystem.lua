local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local DebrisComponent = require("Modules.Constructs.Components.DebrisComponent")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---Breaks a lost ship up: a handful of jagged pieces of its hull (more for a larger ship) fly off with
---its motion plus a burst, tumbling, in its own hull material burnt out, and after a while shrink
---away. Pieces are drawn bodies outside physics: they hit nothing, and this system moves them.
---@class DebrisSystem
---@overload fun(self: DebrisSystem): DebrisSystem class internal
---@overload fun(): DebrisSystem class external
local DebrisSystem = Class("DebrisSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Distinct piece shapes, made once and shared.
local SHAPES = 6
-- Pieces a ship of bounding radius r breaks into: `PIECES_MIN` and one more per `PIECES_PER_M` of radius.
local PIECES_MIN, PIECES_PER_M, PIECES_MAX = 4, 40, 12
-- The burst's speed, metres a second, and a piece's size in bounding radii of its ship.
local BURST_MIN_MS, BURST_MAX_MS = 40, 220
local SIZE_MIN, SIZE_MAX = 0.08, 0.22
-- Seconds a piece lasts (it shrinks away in its last second).
local LIFE_MIN, LIFE_MAX = 12, 18

function DebrisSystem:registerVars()
    self.rng = RNG.Create(4243)
    ---@type Mesh[]
    self.shapes = nil
    ---@type Entity[]
    self.pieces = {}
end

function DebrisSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---A jagged shard: a short tube of irregular rings, pointed at both ends, faceted; its occlusion in
---the first texture coordinate (dark, as a generated hull's), radius 1.
---@param rng RNG
---@return Mesh
local function shard(rng)
    local builder = HullBuilder()
    local rings = {}
    local sides = rng:getInt(4, 6)
    for k, scale in ipairs({ 0.15, 1.0, rng:getUniformRange(0.5, 0.9), 0.1 }) do
        local points = {}
        for i = 0, sides - 1 do
            local a = (i + rng:getUniformRange(-0.3, 0.3)) / sides * math.pi * 2
            local r = scale * rng:getUniformRange(0.5, 1.0)
            points[#points + 1] = { math.cos(a) * r, math.sin(a) * r * rng:getUniformRange(0.3, 0.8) }
        end
        rings[#rings + 1] = { z = (k - 2.5) * rng:getUniformRange(0.4, 0.9), points = points }
    end
    builder:loft(rings, true)
    local mesh = builder:finish(1, true)
    mesh:computeAO(0.3)
    mesh:lockVertexData(function(vertices, count)
        for i = 0, tonumber(count) - 1 do vertices[i].uvx = vertices[i].uvx * 0.15 end
    end)
    return mesh
end

---Breaks the ship up where its body is, its pieces in `material`.
---@param body RigidBody The lost ship's
---@param material Material|nil Its hull's (none: no pieces)
function DebrisSystem:breakUp(body, material)
    if not material then return end
    local rng = self.rng
    if not self.shapes then
        self.shapes = {}
        for i = 1, SHAPES do self.shapes[i] = shard(rng) end
    end
    local pos, v = body:getPos(), body:getVelocity()
    local radius = body.getBoundingRadius and body:getBoundingRadius() or 0.005
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local count = math.min(PIECES_MAX, PIECES_MIN + math.floor(radius / metre / PIECES_PER_M))
    local now = Engine:getTime()
    for _ = 1, count do
        local dir = rng:getDir3()
        local burst = rng:getUniformRange(BURST_MIN_MS, BURST_MAX_MS) * metre
        local size = radius * rng:getUniformRange(SIZE_MIN, SIZE_MAX)
        local mesh = self.shapes[rng:getInt(1, SHAPES)]
        local rb = RigidBody.CreateBoxFromMesh(mesh)
        rb:setPos(Position(pos.x + dir.x * radius * 0.3, pos.y + dir.y * radius * 0.3, pos.z + dir.z * radius * 0.3))
        rb:setRot(Quat.FromAxisAngle(rng:getDir3(), rng:getUniformRange(0, math.pi * 2)))
        rb:setScale(size)
        local piece = Entity.Create("Debris",
            Physics.RigidBody(rb),
            Rendering.Render({ { mesh = mesh, material = material } }),
            Salvage.Burnt(now - rng:getUniformRange(0, 4)),
            DebrisComponent({
                velocity = { x = v.x + dir.x * burst, y = v.y + dir.y * burst, z = v.z + dir.z * burst },
                spinAxis = rng:getDir3(), spinRate = rng:getUniformRange(0.4, 2.5), size = size,
                life = rng:getUniformRange(LIFE_MIN, LIFE_MAX),
            }))
        self.pieces[#self.pieces + 1] = piece
    end
    Log.Debug("[Debris] a ship broke into %d pieces (%d drifting)", count, #self.pieces)
end

---@param data EventData
function DebrisSystem:onPreSim(data)
    local dt = data:deltaTime()
    if dt <= 0 or #self.pieces == 0 then return end
    local kept = {}
    for _, piece in ipairs(self.pieces) do
        local debris = Registry:hasEntity(piece) and piece:get(DebrisComponent)
        local rbc = debris and piece:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        if rb then
            debris.age = debris.age + dt
            if debris.age >= debris.life then
                Registry:destroyEntity(piece)
            else
                local p, v = rb:getPos(), debris.velocity
                rb:setPos(Position(p.x + v.x * dt, p.y + v.y * dt, p.z + v.z * dt))
                rb:setRot(Quat.FromAxisAngle(debris.spinAxis, debris.spinRate * dt):mul(rb:getRot()))
                -- Shrinks away over its last second.
                local left = debris.life - debris.age
                if left < 1 then rb:setScale(math.max(debris.size * left, debris.size * 0.01)) end
                kept[#kept + 1] = piece
            end
        end
    end
    self.pieces = kept
end

---Removes every piece (a new scene).
function DebrisSystem:clear()
    for _, piece in ipairs(self.pieces) do
        if Registry:hasEntity(piece) then Registry:destroyEntity(piece) end
    end
    self.pieces = {}
end

return DebrisSystem()
