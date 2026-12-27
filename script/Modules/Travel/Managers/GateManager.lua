local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Travel = require("Modules.Travel.Components")
local GateEntity = require("Modules.Travel.Entities.GateEntity")
local GalaxyGates = require("Shared.Galaxy.GalaxyGates")
local HullJobs = require("Shared.Generation.Hulls.HullJobs")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local Rendering = require("Modules.Rendering.Components")
local NearbyBodies = require("Shared.Helpers.NearbyBodies")

-- The gates of the star system the player is in: the galaxy's gate records (`GalaxyGates`) of that
-- system, built as gate entities at its edge, each in the direction of the system its link leads to,
-- its front (and its approach) facing the system. A gate is built in the style of the faction that runs
-- it (or the industrial one for a gate nobody runs), its design from its record's seed, size and state
-- (`GateHull`). The gates are the scene's: they go with the system.
--
-- Design: ai/inter-system-travel.md, section 2

---@class GateManager
---@overload fun(self: GateManager): GateManager class internal
---@overload fun(): GateManager class external
local GateManager = Class("GateManager", function(self)
    -- The gate hulls made so far, by design, while a gate uses one (weak), and what each came with.
    self.meshes = setmetatable({}, { __mode = "v" })
    self.results = setmetatable({}, { __mode = "k" })
    -- The hulls being made on the workers (`HullJobs`), by design.
    self.jobs = {}
end)

-- The mouth's radius in metres, by the gate's size: a ship of the size's class passes through it.
GateManager.MOUTH_M = { 300, 500, 900 }
-- The lights round a gate's mouth, on its front (the system's side): how many, how far out and in
-- front (mouth radii), how far each reaches, and how bright (by the mouth's radius: a light's
-- brightness falls with its distance, so a bigger gate's lights are as bright on its hull). Their
-- colour by the gate's state; a gate in no state here is dark.
local LIGHTS = { count = 8, out = 1.2, front = 0.35, reach = 2.5, strength = 0.1 }
local LIGHT_COLORS = {
    active = Color(0.55, 0.78, 1.0, 1.0),
    building = Color(1.0, 0.72, 0.35, 1.0),
    damaged = Color(1.0, 0.45, 0.3, 1.0),
    closed = Color(0.9, 0.25, 0.2, 1.0),
}

---The galaxy's gates for `galaxy` and the history `model` (nil: open gates everywhere), made once
---for each pair and kept up with the history's ways.
---@param galaxy GalaxyGraph
---@param model CivModel|nil
---@return GalaxyGates
function GateManager:gatesOf(galaxy, model)
    if self.galaxy ~= galaxy or self.model ~= model or not self.gates then
        self.galaxy, self.model = galaxy, model
        self.gates = GalaxyGates.build(galaxy, model)
        local crossable, links = self.gates:count()
        Log.Info("GateManager: %d of the galaxy's %d links have working gates", crossable, links)
    end
    self.gates:refresh()
    return self.gates
end

local function keyOf(seed, generation)
    return generation.id .. "|" .. tostring(seed) .. "|" .. HullMaterials.signature(generation.params)
end

---Starts making the hull of a gate design on a worker (`HullJobs`), unless it is made or on its way.
---@param seed integer
---@param generation table {id, params, material, features}
function GateManager:requestHull(seed, generation)
    local key = keyOf(seed, generation)
    if self.meshes[key] or self.jobs[key] then return end
    self.jobs[key] = HullJobs.request(generation.id, seed, generation.params)
end

---The hull of a gate design, made once while a gate uses it: on a worker (`requestHull`), waited for
---here (inside a task the frames go on meanwhile); only its occlusion is baked here, on the GPU.
---@param seed integer
---@param generation table {id, params, material, features}
---@return Mesh mesh, table result {mouth, slots, generator, lods, lodPx, collision}
function GateManager:hullOf(seed, generation)
    local key = keyOf(seed, generation)
    local mesh = self.meshes[key]
    if mesh then return mesh, self.results[mesh] end
    self:requestHull(seed, generation)
    local clock = TimeStamp.Now()
    local result = HullJobs.wait(self.jobs[key])
    self.jobs[key] = nil
    mesh = result.mesh
    Log.Debug("GateManager: %s hull of %d vertices, waited %.0f ms", generation.id, mesh:getVertexCount(),
        clock:getElapsed() * 1000)
    local reach = (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius()
    GenUtil.ComputeAO(mesh, reach)
    FrameScheduler:checkpoint()
    local albedo = result.generator and result.generator.albedo
    if albedo and albedo ~= 1 then HullMaterials.scaleAlbedo(mesh, albedo) end
    -- Its far level as light on the whole as the hull it stands in for (`StationGenerator`).
    for _, lod in ipairs(result.lods or {}) do
        GenUtil.ComputeAO(lod, reach)
        HullMaterials.scaleAlbedo(lod, HullMaterials.meanShade(mesh) / math.max(HullMaterials.meanShade(lod), 1e-3))
        FrameScheduler:checkpoint()
    end
    -- The record must not refer to its key: LuaJIT would then never free the mesh.
    result.mesh = nil
    self.meshes[key], self.results[mesh] = mesh, result
    return mesh, result
end

---The style a gate is built in: its owner's (a history faction, by the live kind it reads as).
---@param gate GalaxyGate
---@param model CivModel|nil
---@return HullStyle
local function styleOf(gate, model)
    local faction = gate.owner and model and model.factions[gate.owner]
    if not faction then return HullStyles.forFactionType(nil) end
    return HullStyles.forFactionType(require("Shared.History.Seeder").kindOf(faction))
end

---Builds the gate entity for `gate` at `position`, its front facing along `inward`.
---@param gate GalaxyGate
---@param model CivModel|nil
---@param position Position
---@param inward Vec3f Unit length, from the gate into the system
---@return Entity entity
function GateManager:build(gate, model, position, inward)
    local generation = HullStyles.gateGenerationOf(styleOf(gate, model), gate.size, gate.state)
    local mesh, result = self:hullOf(gate.seed, generation)
    local material = HullMaterials.of(gate.seed, generation)
    local meshScale = mesh:getRadius()
    local mouth = result.mouth
    local slots = {}
    for i, s in ipairs(result.slots or {}) do
        slots[i] = { right = s.x / meshScale, up = s.y / meshScale, forward = -s.z / meshScale }
    end
    local entity = GateEntity(gate.seed, { { mesh = mesh, material = material } },
        Travel.Gate(gate.id, gate.toward,
            { right = mouth.x / meshScale, up = mouth.y / meshScale, forward = -mouth.z / meshScale,
                radius = mouth.radius / meshScale, ring = (mouth.ring or mouth.radius) / meshScale },
            slots))
    if result.lods then entity:get(Rendering.Render):setLods(result.lods, result.lodPx) end
    FrameScheduler:checkpoint()
    -- Its own triangles (its shape's, without its surfaces' detail): a gate never moves, and a convex decomposition of
    -- its ring can close the mouth a ship flies through.
    local rb = RigidBody.CreateTrimeshFromMesh(result.collision or mesh)
    rb:setKinematic(true)
    -- Avoidance flies ships through its mouth, not round it.
    rb:setCollisionGroup(NearbyBodies.GATE_GROUP)
    rb:setPos(position)
    rb:setRot(Quat.FromLookUp(inward, Vec3f(0, 1, 0)))
    -- Scaled so its mouth is as wide as its size asks.
    local mouthM = GateManager.MOUTH_M[gate.size] or GateManager.MOUTH_M[1]
    rb:setScale(ScaleConfig:toGameUnits(mouthM, "starSystem") * meshScale / mouth.radius)
    entity:get(Physics.RigidBody):setRigidBody(rb)
    self:light(entity, gate.state)
    require("Modules.Travel.Systems.GateGuideSystem"):add(entity, gate.state, generation.params.form)
    return entity
end

---Lights a gate's mouth (`LIGHTS`), in its state's colour: a ring of lights on its front, which light
---its rim and what passes through it. A derelict gate stays dark.
---@param entity Entity A gate, placed
---@param state string The gate's state
function GateManager:light(entity, state)
    local color = LIGHT_COLORS[state]
    if not color then return end
    local mouth, radius = self:mouthOf(entity)
    local rot = entity:get(Physics.RigidBody):getRigidBody():getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local sources = {}
    for i = 1, LIGHTS.count do
        local a = (i - 0.5) / LIGHTS.count * math.pi * 2
        local c, s = math.cos(a) * LIGHTS.out * radius, math.sin(a) * LIGHTS.out * radius
        local f = LIGHTS.front * radius
        sources[i] = { position = Position(
            mouth.x + right.x * c + up.x * s + forward.x * f,
            mouth.y + right.y * c + up.y * s + forward.y * f,
            mouth.z + right.z * c + up.z * s + forward.z * f) }
    end
    local light = Rendering.PointLight(color, LIGHTS.reach * radius, LIGHTS.strength * radius)
    light:setSources(sources)
    entity:add(light)
end

---The world position of a gate's mouth, its radius (the clear way through) and its ring's (inside the solid
---ring round it, where a wormhole's rim lies), in game units.
---@param entity Entity A gate
---@return Position centre, number radius, number ring
function GateManager:mouthOf(entity)
    local gate = entity:get(Travel.Gate)
    local rb = entity:get(Physics.RigidBody):getRigidBody()
    local scale = rb:getScale()
    local m = gate.mouth
    local offset = rb:getRot():mulV(Vec3f(m.right * scale, m.up * scale, -m.forward * scale))
    local p = rb:getPos()
    return Position(p.x + offset.x, p.y + offset.y, p.z + offset.z), m.radius * scale, (m.ring or m.radius) * scale
end

---A gate's mouth and axes: its centre and radius (`mouthOf`), its forward axis (out of the front, into
---the system) and its right axis. A point on the axis `k` mouth radii in front is `mouth + forward * k * radius`.
---@param entity Entity A gate
---@return Position mouth, number radius, Vec3f forward, Vec3f right
function GateManager:frameOf(entity)
    local mouth, radius = self:mouthOf(entity)
    local rot = entity:get(Physics.RigidBody):getRigidBody():getRot()
    return mouth, radius, rot:getForward(), rot:getRight()
end

---The point `k` mouth radii along a gate's axis from its mouth (in front for k > 0, behind for k < 0).
---@param entity Entity A gate
---@param k number
---@return Position
function GateManager:pointOnAxis(entity, k)
    local mouth, radius, f = self:frameOf(entity)
    local d = k * radius
    return Position(mouth.x + f.x * d, mouth.y + f.y * d, mouth.z + f.z * d)
end

---Builds the gates of the galaxy's system `systemId` (those that are anything but `none`) in the
---live scene of `game`, each at the system's edge toward the system it leads to
---(`game:systemEdgeToward`), and adds them to the scene. Returns them by the system they lead to.
---@param game LimitTheoryRedux
---@param systemId integer
---@param model CivModel|nil
---@return table<integer, Entity> gates
function GateManager:materialize(game, systemId, model)
    local gates = self:gatesOf(game.galaxy, model)
    -- Every hull is started first, so the workers make them side by side.
    for _, gate in ipairs(gates.bySystem[systemId] or {}) do
        if gate.state ~= "none" then
            self:requestHull(gate.seed, HullStyles.gateGenerationOf(styleOf(gate, model), gate.size, gate.state))
        end
    end
    local built = {}
    for _, gate in ipairs(gates.bySystem[systemId] or {}) do
        if gate.state ~= "none" then
            local position, inward = game:systemEdgeToward(gate.toward)
            local entity = self:build(gate, model, position, inward)
            game:addSceneEntity(entity, { occludes = true, addBody = true })
            built[gate.toward] = entity
            FrameScheduler:checkpoint()
        end
    end
    return built
end

---Whether `entity` is a gate still in the registry.
---@param entity Entity|nil
---@return boolean
function GateManager:isGate(entity)
    return entity ~= nil and Registry:hasEntity(entity) and entity:get(Travel.Gate) ~= nil
end

return GateManager()
