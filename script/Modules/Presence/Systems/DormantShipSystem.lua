local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local PresenceComponents = require("Modules.Presence.Components")

-- Design: doc/script/presence.md

-- What a dormant ship gives up: the components the flight systems run it by.
local STASHED = {
    ConstructComponents.ControlInput,
    ConstructComponents.TravelDrive,
    PhysicsComponents.GravityWell,
}

---Puts the AI ships that wait for work far from the camera to sleep, the first step of keeping ships
---as data: a ship whose captain is waiting (or idle) with no order, not docked and not fighting, more
---than `sleepRange` from the camera (any, in a run without one), goes **dormant** (`DormantComponent`):
---its body leaves the physics world, its flight components (`STASHED`) come off, so the flight,
---travel drive and gravity systems pass it by, its weapons stop and it is no target. It waits by the
---nearest station, moving with it. It wakes when its captain takes a job (`wake`, from the economy
---agents) or the camera comes within `wakeRange`, where it waited. A ship a fighting ship targets
---stays awake, and a dormant one is no prey (`CombatAgentSystem`). At most
---`maxPerCheck` ships fall asleep a check (every `checkS`). Runs at PreSim.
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
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self.profiler:start()
    self:check()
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

---Whether the ship has nothing under way that needs it in the scene.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param targeted table<integer, boolean> The ships a fighting ship has as its target (followed by its order)
---@return boolean
local function resting(ship, agent, targeted)
    if targeted[ship.id] then return false end
    local State = Enums.EconomyAgentState
    -- Waiting for work, or for a port to wait in (a park its wait goes back to: it wakes for it).
    local parking = agent.job and agent.job.kind == "park"
    local waiting = (agent.state == State.Waiting and (not agent.resume or parking))
        or (agent.state == State.Idle and not agent.job)
    if not waiting or agent.order then return false end
    if require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then return false end
    if ship:get(require("Modules.Factions.Components").CombatAgent) then return false end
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
    end
    for ship in Registry:view(PresenceComponents.Dormant) do
        local body = bodyOf(ship)
        if eye and body and distance(body:getPos(), eye) <= self.wakeRange then waking[#waking + 1] = ship end
    end
    for commander, agent in Registry:iterEntities(Economy.EconomyAgent) do
        if #sleepers >= self.maxPerCheck then break end
        local ship = PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and not ship:get(PresenceComponents.Dormant) and resting(ship, agent, targeted) then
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
    local p = body:getPos()
    dormant.position = Position(p.x, p.y, p.z)
    local station = nearestStation(p)
    local stationBody = station and bodyOf(station)
    if stationBody then
        local s = stationBody:getPos()
        dormant.anchorId, dormant.offset = station.id, Vec3d(p.x - s.x, p.y - s.y, p.z - s.z)
    end
    self.world:removeRigidBody(body)
    ship:add(dormant)
end

---Wakes a dormant ship where it waited (nothing for one that is awake).
---@param ship Entity
function DormantShipSystem:wake(ship)
    local dormant = ship:get(PresenceComponents.Dormant)
    if not dormant then return end
    local body = bodyOf(ship)
    if body and self.world then
        local at = dormant.position
        local station = dormant.anchorId and Registry:hasEntity(Entity(dormant.anchorId)) and Entity(dormant.anchorId)
        local stationBody = station and bodyOf(station)
        if stationBody and dormant.offset then
            local s, o = stationBody:getPos(), dormant.offset
            at = Position(s.x + o.x, s.y + o.y, s.z + o.z)
        end
        body:setPos(at)
        self.world:addRigidBody(body)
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
