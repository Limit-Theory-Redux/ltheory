local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local PresenceComponents = require("Modules.Presence.Components")
local Rendering = require("Modules.Rendering.Components")

-- Design: doc/script/presence.md

-- What a virtual ship gives up: the components the flight systems run it by. It keeps its travel
-- drive, which the estimates of its legs (and its captain's planning) count, but without controls
-- the drive system passes it by.
local STASHED = {
    ConstructComponents.ControlInput,
    PhysicsComponents.GravityWell,
}

---Keeps the AI ships far from the camera as **virtual** ships (`DormantComponent`), the way to 1-2k
---ships: a virtual ship's body is out of the physics world, its flight components (`STASHED`) are off
---it, so the flight, travel drive, gravity and navigation systems pass it by, its weapons stop, it is
---no target and it isn't drawn. What it does goes on as data:
---
--- - **Flight**: the head order of its queue (a MoveTo: a job's leg or a docking's approach) is flown
---   by `move` instead of the navigation world: straight at the order's goal, at the speed the
---   navigation estimate gives for the leg (`Nav.estimate`), and done on arrival (`Nav.complete`);
--- - **Docking**: it docks at once on arrival and leaves its port at once (`DockingSystem`);
--- - **Mining**: it takes ore at the rate runs take it (`MiningSystem`);
--- - **Waiting**: a ship that waits for work with no order waits by the nearest station, moving with it.
---
---Any economic ship goes virtual more than `sleepRange` from the camera (any, in a run without one)
---unless it is fighting (`CombatAgent`), someone's target or ward, or gliding in or out of a port. It
---comes back where it is when the camera comes within `wakeRange`, or when a raider picks it as prey or
---an escort takes it as its ward (`wake`); its order then flies on from there. At most `maxPerCheck`
---ships go virtual a check (every `checkS`). Runs at PreSim.
---@class DormantShipSystem
local DormantShipSystem = Class("DormantShipSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function DormantShipSystem:registerVars()
    self.profiler = QuickProfiler("DormantShipSystem", false, false)
    self.wakeRange = ScaleConfig:toGameUnits(30e3, "starSystem")
    self.sleepRange = ScaleConfig:toGameUnits(40e3, "starSystem")
    self.checkS = 1
    self.untilCheck = 0
    self.maxPerCheck = 100
    -- A virtual ship's leg at no less than this (game units a second), when no estimate can be had.
    self.minSpeed = ScaleConfig:toGameUnits(500, "starSystem")
    self.enabled = os.getenv("LTHEORY_NO_DORMANCY") == nil
    ---@type Physics|nil
    self.world = nil
    ---@type WeaponCombatSystem|nil
    self.weaponCombat = nil
end

function DormantShipSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Gives it the scene's physics world and weapons.
---@param world Physics
---@param weaponCombat WeaponCombatSystem|nil
function DormantShipSystem:attach(world, weaponCombat)
    self.world, self.weaponCombat = world, weaponCombat
end

---Wakes every dormant ship and forgets the scene (before it is torn down).
function DormantShipSystem:clear()
    local dormant = {}
    for ship in Registry:view(PresenceComponents.Dormant) do dormant[#dormant + 1] = ship end
    for _, ship in ipairs(dormant) do self:wake(ship) end
    self.world, self.weaponCombat = nil, nil
end

---@param e EventData
function DormantShipSystem:onPreSim(e)
    if not self.world or not self.enabled then return end
    self.profiler:start()
    local dt = e:deltaTime()
    for ship, dormant in Registry:view(PresenceComponents.Dormant) do self:move(ship, dormant, dt) end
    self.untilCheck = self.untilCheck - dt
    if self.untilCheck <= 0 then
        self.untilCheck = self.checkS
        self:check()
    end
    self.profiler:stop()
end

---@return Position|nil
local function observer()
    if not CameraManager:getActiveCameraEntity() then return nil end
    return CameraManager:getEye()
end

---@param a Position
---@param b Position
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param ship Entity
---@return RigidBody|nil
local function bodyOf(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody()
end

---Whether the ship may be virtual: an economic ship (awake) that isn't fighting, nobody's target or
---ward, and not gliding in or out of a port.
---@param ship Entity
---@param targeted table<integer, boolean> The ships a fighting ship has as its target or ward
---@return boolean
local function virtualizable(ship, targeted)
    if targeted[ship.id] then return false end
    if ship:get(require("Modules.Factions.Components").CombatAgent) then return false end
    local Phase = Enums.DockingPhase
    local phase = require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship)
    if phase == Phase.Entering or phase == Phase.Leaving or phase == Phase.Failed then return false end
    return ship:get(ConstructComponents.ControlInput) ~= nil
end

---Puts ships to sleep and wakes those the camera comes near.
function DormantShipSystem:check()
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local eye = observer()
    local sleepers, waking = {}, {}
    local targeted = {}
    for _, combat in Registry:iterEntities(require("Modules.Factions.Components").CombatAgent) do
        if combat.target then targeted[combat.target] = true end
        if combat.ward then targeted[combat.ward] = true end
    end
    for ship in Registry:view(PresenceComponents.Dormant) do
        local body = bodyOf(ship)
        if targeted[ship.id] or (eye and body and distance(body:getPos(), eye) <= self.wakeRange) then
            waking[#waking + 1] = ship
        end
    end
    for commander in Registry:view(Economy.EconomyAgent) do
        if #sleepers >= self.maxPerCheck then break end
        local ship = PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and not ship:get(PresenceComponents.Dormant) and virtualizable(ship, targeted) then
            local body = bodyOf(ship)
            if body and (not eye or distance(body:getPos(), eye) > self.sleepRange) then sleepers[#sleepers + 1] = ship end
        end
    end
    for _, ship in ipairs(waking) do self:wake(ship) end
    for _, ship in ipairs(sleepers) do self:sleep(ship) end
end

---The station nearest a point, with a body.
---@param at Position
---@return Entity|nil
local function nearestStation(at)
    local best, bestDist = nil, math.huge
    for station in Registry:view(Economy.Marketplace) do
        local body = bodyOf(station)
        if body then
            local d = distance(body:getPos(), at)
            if d < bestDist then best, bestDist = station, d end
        end
    end
    return best
end

---@param ship Entity
---@return WeaponBattery|nil
function DormantShipSystem:batteryOf(ship)
    if not self.weaponCombat then return nil end
    for _, battery in ipairs(self.weaponCombat:getBatteries()) do
        if battery.ship == ship or (battery.ship and battery.ship.id == ship.id) then return battery end
    end
    return nil
end

---Puts a ship to sleep.
---@param ship Entity
function DormantShipSystem:sleep(ship)
    local body = bodyOf(ship)
    if not body or not self.world then return end
    local dormant = PresenceComponents.Dormant()
    for _, kind in ipairs(STASHED) do
        local component = ship:get(kind)
        if component then
            dormant.stashed[#dormant.stashed + 1] = component
            ship:remove(kind)
        end
    end
    local battery = self:batteryOf(ship)
    if battery and self.weaponCombat:suspendBattery(battery) then dormant.battery = battery end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    local render = ship:get(Rendering.Render)
    if render and render:isVisible() then
        render:setVisible(false)
        dormant.hidden = true
    end
    local p = body:getPos()
    dormant.position = Position(p.x, p.y, p.z)
    self.world:removeRigidBody(body)
    ship:add(dormant)
    self:anchor(ship, dormant)
end

---Ties a virtual ship that waits with no order to the nearest station, so it moves with it; one
---with an order (or in a port) moves on its own.
---@param ship Entity
---@param dormant DormantComponent
function DormantShipSystem:anchor(ship, dormant)
    dormant.anchorId, dormant.offset = nil, nil
    local queue = ship:get(require("Modules.Navigation").Components.OrderQueue)
    if (queue and queue:head()) or require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then return end
    local p = dormant.position
    local station = nearestStation(p)
    local stationBody = station and bodyOf(station)
    if stationBody then
        local s = stationBody:getPos()
        dormant.anchorId, dormant.offset = station.id, Vec3d(p.x - s.x, p.y - s.y, p.z - s.z)
    end
end

---The speed a virtual ship flies a leg of `length` toward `target` at: the leg's length over the
---navigation estimate's time, or `minSpeed`.
---@param ship Entity
---@param target Entity|Position
---@param length number
---@return number
function DormantShipSystem:legSpeed(ship, target, length)
    local Nav = require("Modules.Navigation")
    local ok, estimate = pcall(Nav.estimate, ship, target)
    local time = ok and estimate and estimate.reachable and estimate.time
    if time and time > 0 then return math.max(self.minSpeed, length / time) end
    return self.minSpeed
end

---Moves a virtual ship for `dt`: along its head order (a MoveTo) toward the order's goal, done on
---arrival; with no order, with the station it waits by.
---@param ship Entity
---@param dormant DormantComponent
---@param dt number
function DormantShipSystem:move(ship, dormant, dt)
    local body = bodyOf(ship)
    if not body then return end
    local Nav = require("Modules.Navigation")
    local queue = ship:get(Nav.Components.OrderQueue)
    local headId = queue and queue:head()
    local order = headId and Registry:getEntityById(headId)
    local navOrder = order and order:get(Nav.Components.NavOrder)
    local spec = order and order:get(Nav.Components.MoveToOrder)
    if not (navOrder and spec) or order:get(Nav.Components.OrderStatus):hasEnded() then
        local station = dormant.anchorId and Registry:getEntityById(dormant.anchorId)
        local stationBody = station and bodyOf(station)
        if stationBody and dormant.offset then
            local s, o = stationBody:getPos(), dormant.offset
            dormant.position = Position(s.x + o.x, s.y + o.y, s.z + o.z)
            body:setPos(dormant.position)
        elseif not dormant.anchorId and not require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then
            self:anchor(ship, dormant)
        end
        return
    end
    dormant.anchorId, dormant.offset = nil, nil
    local goal = require("Shared.Helpers.OrderHandlers")[Enums.NavOrderKind.MoveTo].goal(spec)
    if not goal then return end
    local p, t = body:getPos(), goal.targetPos
    local dx, dy, dz = t.x - p.x, t.y - p.y, t.z - p.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local left = d - (goal.safeRange or 0)
    if dormant.orderId ~= order.id then
        dormant.orderId = order.id
        local targetId = spec:getTargetEntityId()
        dormant.speed = self:legSpeed(ship, targetId and Registry:getEntityById(targetId) or t, math.max(left, 0))
    end
    local step = dormant.speed * dt
    local nx, ny, nz = d > 1e-9 and dx / d or 0, d > 1e-9 and dy / d or 0, d > 1e-9 and dz / d or 0
    if left <= step + (goal.arrivalRadius or 0) then
        local stop = math.max(0, d - math.max(left, 0))
        dormant.position = Position(t.x - nx * stop, t.y - ny * stop, t.z - nz * stop)
        body:setPos(dormant.position)
        dormant.orderId = nil
        Nav.complete(order)
        return
    end
    dormant.position = Position(p.x + nx * step, p.y + ny * step, p.z + nz * step)
    body:setPos(dormant.position)
    if d > 1e-9 then body:setRot(Quat.FromLook(Vec3f(nx, ny, nz), Vec3f(0, 1, 0))) end
end

---Brings a virtual ship back into the scene where it is (nothing for one that is not virtual). A
---ship in a port or on a mining run is placed by those systems.
---@param ship Entity
function DormantShipSystem:wake(ship)
    local dormant = ship:get(PresenceComponents.Dormant)
    if not dormant then return end
    local body = bodyOf(ship)
    if body and self.world then
        local placed = require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) ~= nil
            or ship:get(Economy.Mining) ~= nil
        if not placed then body:setPos(dormant.position) end
        self.world:addRigidBody(body)
    end
    if dormant.hidden then
        local render = ship:get(Rendering.Render)
        if render then render:setVisible(true) end
    end
    for _, component in ipairs(dormant.stashed) do ship:add(component) end
    if dormant.battery and self.weaponCombat then self.weaponCombat:resumeBattery(dormant.battery) end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(true) end
    ship:remove(PresenceComponents.Dormant)
end

---@param ship Entity
---@return boolean
function DormantShipSystem:isDormant(ship)
    return ship:get(PresenceComponents.Dormant) ~= nil
end

---How many ships are dormant.
---@return integer
function DormantShipSystem:count()
    local n = 0
    for _ in Registry:view(PresenceComponents.Dormant) do n = n + 1 end
    return n
end

return DormantShipSystem()
