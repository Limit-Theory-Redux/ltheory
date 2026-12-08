local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Nav = require("Modules.Navigation")
local ApproachSpec = require("Shared.Types.ApproachSpec")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PresenceComponents = require("Modules.Presence.Components")
local DroneComponents = require("Modules.Drones.Components")
local DroneKinds = require("Shared.Definitions.DroneKindDefs")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

-- Design: doc/script/drones.md

---Flies the drones (`DroneComponent`) and runs the carriers' bays (`DroneBayComponent`). A bay looks
---round its carrier every `bayThinkS` for hostile ships within its range (one scan of the targets a
---bay; the drones never scan): with some there, it launches a drone every `launchS` until all are
---out, and its drones engage them, spread over the nearest few by their slots; with none for
---`quietS`, it calls them back, and each one that reaches the carrier is taken aboard. A drone thinks
---every `droneThinkS` (the drones' thinking staggered over frames) and flies navigation orders: a
---Follow to hold its slot round the carrier, an Orbit round the hostile it engages (its nose on it;
---its turrets track and fire on their own), a MoveTo back to the carrier. A drone lost breaks up
---(`WeaponCombatSystem`'s death effects) and is gone a moment later; its bay builds another in
---`rebuildS`. Drones only ever fly near the camera: a bay farther from it than the ships' sleep range
---(`DormantShipSystem`), or in a run without one, launches none and takes any out aboard at once (a
---carrier gone virtual too). A lost carrier leaves its drones to fight on until they have nothing to
---engage, then they go dark. Runs at PreSim.
---@class DroneSystem
---@overload fun(self: DroneSystem): DroneSystem class internal
---@overload fun(): DroneSystem class external
local DroneSystem = Class("DroneSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Game units in a metre.
local M = 1e-4

function DroneSystem:registerVars()
    self.bayThinkS = 1.0
    self.droneThinkS = 0.5
    -- Seconds a destroyed drone's hull stays (its death effects play) before it is taken away.
    self.wreckS = 1.0
    -- A returning drone this near the carrier's hull (metres) is aboard.
    self.dockM = 600
    -- A returning drone flies to this far off the carrier's hull (metres), well inside `dockM`: an
    -- order's own approach to a ship or station stops outside it.
    self.returnGapM = 200
    -- A drone this far past its bay's range from the carrier (metres) breaks off.
    self.leashM = 15000
    self.now = 0
    ---@type Entity[] Orders cancelled, released once they have ended
    self.cancelled = {}
    self.serial = 0
end

function DroneSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function DroneSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---@param id integer|nil
---@return Entity|nil
local function alive(id)
    if not id then return nil end
    local entity = Entity(id)
    return Registry:hasEntity(entity) and entity or nil
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbc = entity and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody() or nil
end

local function destroyed(entity)
    local health = entity:get(CoreComponents.Health)
    return health ~= nil and health:isDestroyed()
end

---A carrier that can fly drones now: in the scene (not virtual), its hull whole.
local function active(carrier)
    return carrier ~= nil and bodyOf(carrier) ~= nil and not destroyed(carrier)
        and carrier:get(PresenceComponents.Dormant) == nil
end

---@param dt number
function DroneSystem:update(dt)
    self.now = self.now + (dt or 0)
    self:releaseCancelled()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    self.constructs = spawner.constructs
    self.weaponCombat = spawner.hooks and spawner.hooks.weaponCombat
    for carrier, bay in Registry:view(DroneComponents.DroneBay) do
        self:updateBay(carrier, bay)
    end
    local drones = self.droneScratch or {}
    self.droneScratch = drones
    local n = 0
    for drone, component in Registry:view(DroneComponents.Drone) do
        n = n + 1
        drones[n] = drone
        drones[-n] = component
    end
    for i = 1, n do
        self:updateDrone(drones[i], drones[-i])
        drones[i], drones[-i] = nil, nil
    end
end

-- Bays --------------------------------------------------------------------------------------------

---Whether a carrier at `pos` is near enough the camera to fly drones: within the ships' sleep range
---of it (`DormantShipSystem`); never in a run without a camera.
---@param pos Position
---@return boolean
function DroneSystem:nearCamera(pos)
    if not CameraManager:getActiveCameraEntity() then return false end
    local eye = CameraManager:getEye()
    local range = require("Modules.Presence").DormantShips.sleepRange
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    return dx * dx + dy * dy + dz * dz <= range * range
end

---The hostiles within `range` (game units) of `from`, nearest first, at most `max`.
---@param team string|nil The carrier's weapons team
---@return integer[] ids
local function hostilesNear(from, range, team, max)
    local found = {}
    for other, targetable in Registry:view(ConstructComponents.Targetable) do
        if targetable:isEnabled() and FactionManager:teamsHostile(team, targetable:getTeam()) then
            local body = bodyOf(other)
            if body and not destroyed(other) then
                local p = body:getPos()
                local dx, dy, dz = p.x - from.x, p.y - from.y, p.z - from.z
                local d2 = dx * dx + dy * dy + dz * dz
                if d2 < range * range then found[#found + 1] = { id = other.id, d2 = d2 } end
            end
        end
    end
    table.sort(found, function(a, b) return a.d2 < b.d2 end)
    local ids = {}
    for i = 1, math.min(max, #found) do ids[i] = found[i].id end
    return ids
end

---@param carrier Entity
---@param bay DroneBayComponent
function DroneSystem:updateBay(carrier, bay)
    local now = self.now
    -- Drones lost or taken aboard leave the bay's list (`removeDrone`); a bay builds the lost again.
    if bay.aboard + #bay.out < bay.capacity then
        bay.rebuildAt = bay.rebuildAt or now + bay.rebuildS
        if now >= bay.rebuildAt then
            bay.aboard, bay.rebuildAt = bay.aboard + 1, nil
        end
    end
    if not active(carrier) then
        -- Gone virtual (or lost, or out of the scene): its drones aboard at once, or left alone.
        if #bay.out > 0 and carrier:get(PresenceComponents.Dormant) then self:recallAll(bay) end
        return
    end
    if not self:nearCamera(bodyOf(carrier):getPos()) then
        if #bay.out > 0 then self:recallAll(bay) end
        bay.targets = {}
        return
    end
    if now < bay.nextThinkAt then return end
    -- Staggered: carriers think in different frames.
    bay.nextThinkAt = now + self.bayThinkS * (0.9 + 0.2 * ((carrier.id * 2654435761) % 1000) / 1000)
    local targetable = carrier:get(ConstructComponents.Targetable)
    local team = targetable and targetable:getTeam() or FactionManager:teamOf(carrier)
    local pos = bodyOf(carrier):getPos()
    bay.targets = hostilesNear(pos, bay.rangeM * M, team, 3)
    if #bay.targets > 0 then
        bay.quietSince = nil
        if bay.aboard > 0 and now >= bay.nextLaunchAt and self.constructs and self.weaponCombat then
            if self:launch(carrier, bay) then
                bay.aboard = bay.aboard - 1
                bay.nextLaunchAt = now + bay.launchS
            end
        end
    else
        bay.quietSince = bay.quietSince or now
    end
end

---Takes every drone of the bay aboard now (its carrier left the scene).
---@param bay DroneBayComponent
function DroneSystem:recallAll(bay)
    for i = #bay.out, 1, -1 do
        local drone = alive(bay.out[i])
        local component = drone and drone:get(DroneComponents.Drone)
        if component then self:removeDrone(drone, component, true) end
    end
end

---The style a carrier builds its drones in: its faction's (`HullStyleDefs`), its drone kind's
---generation in it, else in the industrial style.
local function generationFor(carrier)
    local faction = FactionManager:factionOf(carrier)
    local style = HullStyles.forFactionType(faction and faction:get(Factions.Faction):getType())
    return HullStyles.generationOf(style, "Drone") or HullStyles.generationOf(HullStyles.styles.Industrial, "Drone"),
        faction
end

---Launches one drone of the bay from the carrier's back.
---@param carrier Entity
---@param bay DroneBayComponent
---@return boolean launched
function DroneSystem:launch(carrier, bay)
    local kind = assert(DroneKinds[bay.kind], "DroneSystem: no drone kind " .. tostring(bay.kind))
    local body = bodyOf(carrier)
    local pos, rot = body:getPos(), body:getRot()
    local radius = carrier:get(PhysicsComponents.RigidBody):getRadius() or 0.01
    local slot = bay.launched
    bay.launched = bay.launched + 1
    -- Out of its back, a little to the side of the last one.
    local up, right = rot:getUp(), rot:getRight()
    local side = (slot % 2 == 0 and 1 or -1) * radius * 0.4
    local start = Position(pos.x + up.x * radius * 1.3 + right.x * side, pos.y + up.y * radius * 1.3 + right.y * side,
        pos.z + up.z * radius * 1.3 + right.z * side)
    local generation, faction = generationFor(carrier)
    -- One design per faction and kind: its hull is made once and shared.
    local seed = ((faction and faction.id or 0) * 7919 + #kind.name * 104729) % 2147483647
    local config = {
        hull = Enums.ShipHulls.Solo,
        position = start,
        scale = kind.scale,
        isKinematic = false,
        flightProfile = Enums.FlightProfile[kind.flightProfile],
        sizeClass = kind.sizeClass,
        generation = generation,
    }
    local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
    local ok, construction = pcall(function()
        return ArmedShipBuilder:build(ArmamentRecipes[kind.armament](seed, config, seed),
            { constructManager = self.constructs, shipConfig = config })
    end)
    if not ok or not construction then
        Log.Warn("[Drones] %s could not launch a drone: %s", tostring(carrier), tostring(construction))
        bay.nextLaunchAt = self.now + 10
        return false
    end
    local targetable = carrier:get(ConstructComponents.Targetable)
    local team = targetable and targetable:getTeam() or FactionManager:teamOf(carrier)
    local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
    self.serial = self.serial + 1
    local name = string.format("%s Drone %d", kind.name, self.serial)
    local battery = self.weaponCombat:addBattery(WeaponBattery(construction, { name = name, aiActive = true, team = team }))
    local drone = construction.shipHandle.root
    drone:get(NameComponent):setName(name)
    if not drone:get(ConstructComponents.TravelDrive) then drone:add(ConstructComponents.TravelDrive()) end
    if not drone:get(ConstructComponents.ControlInput) then drone:add(ConstructComponents.ControlInput()) end
    drone:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(drone).linearDrag))
    if faction then drone:add(Factions.FactionMembership(faction.id)) end
    -- A target of the carrier's enemies, by the carrier's team.
    local own = drone:get(ConstructComponents.Targetable)
    if own then own:setTeam(team) else drone:add(ConstructComponents.Targetable(team, kind.sizeClass)) end
    drone:get(ConstructComponents.Targetable):setSizeClass(kind.sizeClass)
    local health = drone:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(kind.hullHealth)
        health:setCurrentHealth(kind.hullHealth)
    end
    drone:add(DroneComponents.Drone({
        carrierId = carrier.id, kind = bay.kind, slot = slot, launchedAt = self.now,
        handle = construction.shipHandle, battery = battery,
    }))
    bay.out[#bay.out + 1] = drone.id
    return true
end

-- Drones ------------------------------------------------------------------------------------------

function DroneSystem:releaseCancelled()
    local waiting = {}
    for _, order in ipairs(self.cancelled) do
        if Registry:hasEntity(order) then
            if order:get(Nav.Components.OrderStatus):hasEnded() then Nav.release(order) else waiting[#waiting + 1] = order end
        end
    end
    self.cancelled = waiting
end

---Ends the drone's order (released once it has ended).
---@param component DroneComponent
function DroneSystem:dropOrder(component)
    local order = component.order
    component.order, component.orderFor = nil, nil
    if not order or not Registry:hasEntity(order) then return end
    if order:get(Nav.Components.OrderStatus):hasEnded() then
        Nav.release(order)
    else
        Nav.cancel(order)
        self.cancelled[#self.cancelled + 1] = order
    end
end

---Gives the drone an order for `key` (its state and target), unless it flies one for it already.
---An order that has ended (a leg flown to its stop) is given again: its target may have moved on.
function DroneSystem:fly(drone, component, key, spec)
    if component.orderFor == key and component.order and Registry:hasEntity(component.order)
        and not component.order:get(Nav.Components.OrderStatus):hasEnded() then return end
    self:dropOrder(component)
    component.order = Nav.order(drone, spec)
    component.orderFor = key
end

---Takes a drone out of the scene: aboard its carrier (`docked`), or gone (lost, or gone dark).
---@param drone Entity
---@param component DroneComponent
---@param docked boolean
function DroneSystem:removeDrone(drone, component, docked)
    self:dropOrder(component)
    local carrier = alive(component.carrierId)
    local bay = carrier and carrier:get(DroneComponents.DroneBay)
    if bay then
        for i = #bay.out, 1, -1 do
            if bay.out[i] == drone.id then table.remove(bay.out, i) end
        end
        if docked then bay.aboard = math.min(bay.capacity, bay.aboard + 1) end
    end
    if component.battery and self.weaponCombat then self.weaponCombat:removeBattery(component.battery) end
    if self.constructs and component.handle then
        self.constructs:destroy(component.handle)
    elseif Registry:hasEntity(drone) then
        Registry:destroyEntity(drone, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

---@param drone Entity
---@param component DroneComponent
function DroneSystem:updateDrone(drone, component)
    local now = self.now
    if destroyed(drone) then
        component.lostAt = component.lostAt or now
        self:dropOrder(component)
        if now - component.lostAt >= self.wreckS then self:removeDrone(drone, component, false) end
        return
    end
    local body = bodyOf(drone)
    if not body then return end
    if now < component.nextThinkAt then return end
    component.nextThinkAt = now + self.droneThinkS * (0.8 + 0.4 * ((drone.id * 2654435761) % 1000) / 1000)

    local kind = DroneKinds[component.kind]
    local carrier = alive(component.carrierId)
    local bay = carrier and active(carrier) and carrier:get(DroneComponents.DroneBay)
    local pos = body:getPos()

    -- What to engage: its pick among the bay's targets (by its slot), else, carrier lost, its own.
    local target = alive(component.targetId)
    if target and (destroyed(target) or not bodyOf(target)) then target = nil end
    if bay then
        local leash = (bay.rangeM + self.leashM) * M
        local cp = bodyOf(carrier):getPos()
        local tp = target and bodyOf(target):getPos()
        if tp then
            local dx, dy, dz = tp.x - cp.x, tp.y - cp.y, tp.z - cp.z
            if dx * dx + dy * dy + dz * dz > leash * leash then target = nil end
        end
        if not target and #bay.targets > 0 then
            target = alive(bay.targets[component.slot % #bay.targets + 1])
            if target and destroyed(target) then target = nil end
        end
        if not target and bay.quietSince and now - bay.quietSince >= bay.quietS then
            component.state = "return"
        elseif target then
            component.state = "engage"
        elseif component.state ~= "return" then
            component.state = "escort"
        end
    elseif not target then
        -- No carrier to go back to and nothing to fight: it goes dark.
        self:removeDrone(drone, component, false)
        return
    else
        component.state = "engage"
    end
    component.targetId = target and target.id or nil

    if component.state == "engage" then
        local targetRb = target:get(PhysicsComponents.RigidBody)
        local radius = math.max(targetRb and targetRb:getRadius() or 0.003, 1e-4)
        self:fly(drone, component, "engage:" .. target.id, Nav.Orders.Orbit {
            target = target, altitude = math.max(1.5, kind.orbitM * M / radius),
            facing = { target = target }, priority = Nav.Priority.Combat,
        })
    elseif component.state == "escort" then
        local radiusM = (carrier:get(PhysicsComponents.RigidBody):getRadius() or 0.01) / M
        local count = math.max(1, bay.capacity)
        local a = 2 * math.pi * (component.slot % count) / count
        local reach = radiusM + kind.escortM
        self:fly(drone, component, "escort", Nav.Orders.Follow {
            target = carrier, offset = Vec3d(math.cos(a) * reach, radiusM * 0.5 + math.sin(a) * reach * 0.4, -radiusM * 0.2),
            priority = Nav.Priority.Combat,
        })
    elseif component.state == "return" then
        local cp = bodyOf(carrier):getPos()
        local radius = carrier:get(PhysicsComponents.RigidBody):getRadius() or 0.01
        local dx, dy, dz = cp.x - pos.x, cp.y - pos.y, cp.z - pos.z
        if math.sqrt(dx * dx + dy * dy + dz * dz) <= radius + self.dockM * M then
            self:removeDrone(drone, component, true)
            return
        end
        self:fly(drone, component, "return", Nav.Orders.MoveTo {
            target = carrier, approach = ApproachSpec.Of { kind = Enums.ApproachKind.StandOff, gapM = self.returnGapM },
            priority = Nav.Priority.Combat,
        })
    end
end

---A carrier's drones: aboard and in flight.
---@param carrier Entity
---@return integer aboard, integer out
function DroneSystem:countOf(carrier)
    local bay = carrier:get(DroneComponents.DroneBay)
    if not bay then return 0, 0 end
    return bay:count()
end

return DroneSystem()
