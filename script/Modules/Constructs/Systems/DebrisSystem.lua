local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local DebrisComponent = require("Modules.Constructs.Components.DebrisComponent")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")

---Shrapnel from a lost ship's blast: a handful of small jagged shards (more for a larger ship) fly
---off with its motion plus a fast burst, tumbling, in its own hull material burnt out, and after a
---few seconds shrink away (the hull's own pieces stay, `DebrisFieldSystem`). A dying station sheds
---wreckage where its explosions go off (`spray`): slower, longer-lasting plates and girders. Shards are drawn
---bodies outside physics: they hit nothing, and this system moves them.
---@class DebrisSystem
---@overload fun(self: DebrisSystem): DebrisSystem class internal
---@overload fun(): DebrisSystem class external
local DebrisSystem = Class("DebrisSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Distinct piece shapes, made once and shared (`prepareShapes`).
local SHAPES = 6
-- The seed of the shapes' own generator (apart from the pieces', so making them changes no roll).
local SHAPES_SEED = 4244
-- Pieces a ship of bounding radius r breaks into: `PIECES_MIN` and one more per `PIECES_PER_M` of radius.
local PIECES_MIN, PIECES_PER_M, PIECES_MAX = 3, 60, 8
-- The burst's speed, metres a second, and a piece's size in bounding radii of its ship.
local BURST_MIN_MS, BURST_MAX_MS = 80, 300
local SIZE_MIN, SIZE_MAX = 0.05, 0.14
-- Seconds a piece lasts (it shrinks away in its last second).
local LIFE_MIN, LIFE_MAX = 5, 9
-- A spray's (`spray`) speed, metres a second, and seconds its pieces last.
local SPRAY_MIN_MS, SPRAY_MAX_MS = 25, 110
local SPRAY_LIFE_MIN, SPRAY_LIFE_MAX = 25, 45

function DebrisSystem:registerVars()
    self.rng = RNG.Create(4243)
    ---@type Mesh[]|nil The shard shapes once all are made (`prepareShapes`)
    self.shapes = nil
    ---@type Entity[]
    self.pieces = {}
    self:prepareShapes()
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
    GenUtil.ComputeAO(mesh, 0.3) -- over frames when made in a task
    require("Shared.Helpers.HullMaterials").scaleAlbedo(mesh, 0.15)
    return mesh
end

---Makes the shard shapes ahead of the first blast, as a task over frames: each bakes its occlusion
---on the GPU, and baked all at once at a ship's death the six stalled that frame for most of a second.
---Until they are made, a blast throws no shrapnel (its hull's own pieces still fly, `DebrisFieldSystem`).
function DebrisSystem:prepareShapes()
    if self.shapes or self.shapesTask then return end
    self.shapesTask = FrameScheduler:spawn("debris shapes", function()
        local rng = RNG.Create(SHAPES_SEED)
        local shapes = {}
        for i = 1, SHAPES do
            shapes[i] = shard(rng)
            FrameScheduler:checkpoint()
        end
        self.shapes, self.shapesTask = shapes, nil
    end)
end

---A shard flung from `at` along `dir` at `speed` (game units a second) on top of `v`, `size` large,
---in `material`, lasting `life` seconds.
function DebrisSystem:shard(at, dir, speed, v, size, material, life)
    local rng = self.rng
    if not self.shapes then return end
    local mesh = self.shapes[rng:getInt(1, SHAPES)]
    local rb = RigidBody.CreateBoxFromMesh(mesh)
    rb:setPos(at)
    rb:setRot(Quat.FromAxisAngle(rng:getDir3(), rng:getUniformRange(0, math.pi * 2)))
    rb:setScale(size)
    local piece = Entity.Create("Debris",
        Physics.RigidBody(rb),
        Rendering.Render({ { mesh = mesh, material = material } }),
        Salvage.Burnt(SimClock:now() - rng:getUniformRange(0, 4)),
        DebrisComponent({
            velocity = { x = v.x + dir.x * speed, y = v.y + dir.y * speed, z = v.z + dir.z * speed },
            spinAxis = rng:getDir3(), spinRate = rng:getUniformRange(0.4, 2.5), size = size, life = life,
        }))
    self.pieces[#self.pieces + 1] = piece
end

---Breaks the ship up where its body is, its pieces in `material`.
---@param body RigidBody The lost ship's
---@param material Material|nil Its hull's (none: no pieces)
function DebrisSystem:breakUp(body, material)
    if not material then return end
    local rng = self.rng
    local pos, v = body:getPos(), body:getVelocity()
    local radius = body.getBoundingRadius and body:getBoundingRadius() or 0.005
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    local count = math.min(PIECES_MAX, PIECES_MIN + math.floor(radius / metre / PIECES_PER_M))
    for _ = 1, count do
        local dir = rng:getDir3()
        local at = Position(pos.x + dir.x * radius * 0.3, pos.y + dir.y * radius * 0.3, pos.z + dir.z * radius * 0.3)
        self:shard(at, dir, rng:getUniformRange(BURST_MIN_MS, BURST_MAX_MS) * metre, v,
            radius * rng:getUniformRange(SIZE_MIN, SIZE_MAX), material, rng:getUniformRange(LIFE_MIN, LIFE_MAX))
    end
    Log.Debug("[Debris] a ship broke into %d pieces (%d drifting)", count, #self.pieces)
end

---Plates and girders blown off a hull at `at` (a station's, as it dies): `count` shards of about
---`size` flung out round `normal`, slower than a ship's shrapnel and lasting longer, the wreckage
---drifting off the burning hulk.
---@param at Position World
---@param normal Vec3f World, the hull's surface there
---@param v Vec3f The hull's velocity
---@param size number Game units
---@param count integer
---@param material Material|nil The hull's (none: no pieces)
function DebrisSystem:spray(at, normal, v, size, count, material)
    if not material then return end
    local rng = self.rng
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    for _ = 1, count do
        local scatter = rng:getDir3()
        local dx, dy, dz = normal.x + scatter.x * 0.6, normal.y + scatter.y * 0.6, normal.z + scatter.z * 0.6
        local dl = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-6)
        self:shard(at, Vec3f(dx / dl, dy / dl, dz / dl), rng:getUniformRange(SPRAY_MIN_MS, SPRAY_MAX_MS) * metre, v,
            size * rng:getUniformRange(0.5, 1.5), material, rng:getUniformRange(SPRAY_LIFE_MIN, SPRAY_LIFE_MAX))
    end
end

-- Scratch values the shards' moves fill in (no allocation per shard and frame).
local scratchPos, scratchRot = Position(0, 0, 0), Quat.Identity()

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
                scratchPos.x, scratchPos.y, scratchPos.z = p.x + v.x * dt, p.y + v.y * dt, p.z + v.z * dt
                rb:setPos(scratchPos)
                -- Its spin since the last step, then its turn so far.
                local half = debris.spinRate * dt * 0.5
                local sh, axis = math.sin(half), debris.spinAxis
                scratchRot.x, scratchRot.y, scratchRot.z, scratchRot.w = axis.x * sh, axis.y * sh, axis.z * sh, math.cos(half)
                scratchRot:iMul(rb:getRot())
                rb:setRot(scratchRot)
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
