local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Salvage = require("Modules.Salvage.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/asteroid-bases.md

---The asteroid bases of the scene (`AsteroidBase` components). Each frame, before drawing, each base's
---rock draws the coarsest level whose grid still has a cell every `lodPixelsPerCell` pixels across it
---on screen (one distance per base, as the field rocks measure theirs); its kit stays one mesh. A base
---burnt out (`Burnt`) has its lights put out, its own and those it carries: its rock stays, dark, round
---its burnt kit. Belt and ring rocks are kept out of each base's clearance (`clearFields`,
---`clearRolled`). Its work each frame is timed (`frameMs`) under the profiler's `Gen.AsteroidBase`.
---@class AsteroidBaseSystem
local AsteroidBaseSystem = Class("AsteroidBaseSystem", function(self)
    self:registerVars()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

function AsteroidBaseSystem:registerVars()
    -- The last frame's work, in milliseconds, and how many bases it covered.
    self.frameMs = 0
    self.frameBases = 0
end

---@param e EventData
function AsteroidBaseSystem:onPreRender(e)
    local clock = TimeStamp.Now()
    Profiler.Begin('Gen.AsteroidBase')
    self.frameBases = self:update()
    Profiler.End()
    self.frameMs = clock:getElapsed() * 1000
end

---Swaps every base's rock level and puts out a burnt base's lights.
---@return integer bases
function AsteroidBaseSystem:update()
    -- No camera (a headless test, a start not yet past its loading): no screen to measure on.
    local eye = CameraManager:getActiveCameraEntity() and CameraManager:getEye()
    local ppu, perCell
    if eye then
        local fov = CameraManager:getFov() * 0.5 * (math.pi / 180)
        ppu = 720 / (2 * math.tan(fov))
        perCell = Config.gen.asteroids.lodPixelsPerCell or 1.5
    end
    local count = 0
    for station, base in Registry:view(Constructs.AsteroidBase) do
        count = count + 1
        if eye and base.hostEntry and #base.lods > 0 then
            local rbc = station:get(Physics.RigidBody)
            local rb = rbc and rbc:getRigidBody()
            if rb then
                local p = rb:getPos()
                local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
                local d = math.sqrt(math.max(dx * dx + dy * dy + dz * dz, 1e-12))
                local lod = AsteroidMeshPool.lodFor(2 * base.scale * ppu / d / perCell, #base.lods)
                if lod ~= base.lod then
                    base.lod = lod
                    station:get(Rendering.Render):swapMesh(base.hostEntry, base.lods[lod])
                end
            end
        end
        if not base.dark and station:get(Salvage.Burnt) then self:darken(station, base) end
        if base.freeTrapped then
            base.freeTrapped = nil
            self:freeTrapped(station)
        end
    end
    return count
end

---Moves the ships inside a base's rock (a ship that was docked in its cave when the game was saved loads
---free in its berth, and docking saves nothing) out to its holding slots, at rest: beside the base, as a
---ship docked at any station loads beside it. A ship docking now is left to its docking. How many moved.
---@param station Entity
---@return integer moved
function AsteroidBaseSystem:freeTrapped(station)
    local Docking = require("Modules.Docking.Components")
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local Dormant = require("Modules.Presence.Components").Dormant
    local base = station:get(Constructs.AsteroidBase)
    local rbc = station:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    local ports = station:get(Docking.DockingPorts)
    local traffic = ports and ports.traffic
    if not (base and rb and traffic) then return 0 end
    local pos, rot, radius = rb:getPos(), rb:getRot(), rb:getBoundingRadius()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local inside = base.scale * Config.gen.asteroids.radius
    local ships = {}
    for _, agent in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        ships[#ships + 1] = agent.entity
    end
    local player = require("Modules.Player.Managers.PlayerManager"):getShip()
    if player then ships[#ships + 1] = player end
    local moved = 0
    for _, ship in ipairs(ships) do
        if Registry:hasEntity(ship) and not ship:get(Docking.Docking) then
            local dormant = ship:get(Dormant)
            local body = ship:get(Physics.RigidBody)
            body = body and body:getRigidBody()
            local at = dormant and dormant.position or (body and body:getPos())
            if at and at:distance(pos) < inside then
                moved = moved + 1
                local slot = DockingSystem.slotRadii(traffic, moved)
                local r, u, f = slot.right * radius, slot.up * radius, slot.forward * radius
                local to = Position(pos.x + right.x * r + up.x * u + forward.x * f,
                    pos.y + right.y * r + up.y * u + forward.y * f, pos.z + right.z * r + up.z * u + forward.z * f)
                if dormant and dormant.position then dormant.position = to end
                if body then
                    body:setPos(to)
                    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
                end
            end
        end
    end
    if moved > 0 then
        Log.Info("AsteroidBaseSystem: %d ships loaded in a base's cave moved out to its holding ring", moved)
    end
    return moved
end

---Puts out a base's lights: its own (the chamber's) and every light it carries (the docking's guides).
---@param station Entity
---@param base AsteroidBaseComponent
function AsteroidBaseSystem:darken(station, base)
    base.dark = true
    for _, light in ipairs(base.lights) do
        local point = Registry:hasEntity(light) and light:get(Rendering.PointLight)
        if point then point:setEnabled(false) end
    end
    local children = station:get(CoreComponents.Children)
    if children then
        for child in children:iterChildren() do
            local point = Registry:hasEntity(child) and child:get(Rendering.PointLight)
            if point then point:setEnabled(false) end
        end
    end
end

---The belts and rings of the scene: their entities with rocks.
---@return Entity[]
local function fields()
    local Celestial = require("Modules.CelestialObjects.Components")
    local out = {}
    for field in Registry:view(Celestial.AsteroidBeltData) do out[#out + 1] = field end
    return out
end

---Keeps the rocks of every belt and ring out of a base's clearance (`AsteroidFieldSystem:clearSphere`),
---those rolled before it was built. How many rocks went.
---@param station Entity
---@return integer
function AsteroidBaseSystem:clearFields(station)
    local base = station:get(Constructs.AsteroidBase)
    local rbc = station:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if not (base and rb) then return 0 end
    local Fields = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
    local cleared = 0
    for _, field in ipairs(fields()) do
        cleared = cleared + Fields:clearSphere(field, rb:getPos(), base.clearanceRadius, true)
        FrameScheduler:checkpoint()
    end
    return cleared
end

---Keeps the rocks of a belt or ring just rolled out of every base's clearance (before its draw is built).
---@param field Entity
---@return integer cleared
function AsteroidBaseSystem:clearRolled(field)
    local Fields = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
    local cleared = 0
    for station, base in Registry:view(Constructs.AsteroidBase) do
        local rbc = station:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        if rb then cleared = cleared + Fields:clearSphere(field, rb:getPos(), base.clearanceRadius, false) end
    end
    return cleared
end

return AsteroidBaseSystem()
