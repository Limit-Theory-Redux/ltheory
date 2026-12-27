local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local PhysicsComponents = require("Modules.Physics.Components")
local Docking = require("Modules.Docking.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local ControlOwnerSystem = require("Modules.Constructs.Systems.ControlOwnerSystem")
local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
local NameComponent = require("Modules.Core.Components.NameComponent")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---@class PlayerCourse
---@field entity Entity|nil Flown to, or through when it is a gate
---@field point Position|nil
---@field place AutoPilotPlace|nil A point beside it is flown to

---Docking for the player's ship. Every frame it finds the station the player could dock at: the
---nearest with docking ports whose hull is within `Config.game.player.dockRangeRadii` of its radius.
---`dock` asks `DockingSystem` for a port there, before ships still flying in: the ship's controls go
---to the docking (as to the autopilot) while it flies in, glides into the port and is held there; the
---player's flight keys during the approach call it off. When every port holds a docked ship, the ask
---waits: it is made again until a port is free (a waiting ship may be leaving for the player), while
---the station stays in reach. `undock` glides the ship out (or stops the wait), and once it is clear
---the player has the controls again, or the autopilot flies a course plotted while docked
---(`plot`), or a journey to another system begun there (`GalaxyRoute`). `status` is what the HUD
---shows. Runs at PreSim.
---@class PlayerDockingSystem
local PlayerDockingSystem = Class("PlayerDockingSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerDockingSystem:registerVars()
    self.profiler = QuickProfiler("PlayerDockingSystem", false, false)
    ---@type Entity|nil The station in reach, when not docking
    self.inReach = nil
    ---@type Entity|nil The station whose ports are all held, where the player waits to dock
    self.waitingAt = nil
    -- Whether the player's ship docks (or leaves a port) now, as last seen.
    self.docking = false
    self.lastPhase = nil
    ---@type PlayerCourse|nil What the autopilot flies once the ship is out of its port
    self.course = nil
    -- Seconds between looks for a station in reach.
    self.scanS = 0.25
    self.untilScan = 0
    -- The station that last turned the player away (`Reputation:refusal`), why, and when it was told
    -- (seconds of play): told again no sooner than `refusalNoticeS`.
    self.refusedAt, self.refusedWhy, self.refusalToldAt = nil, nil, -math.huge
    self.refusalNoticeS = 30
    self.clock = 0
end

function PlayerDockingSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or tostring(entity)
end

---Has the autopilot fly a course plotted.
---@param ship Entity
---@param course PlayerCourse
---@return boolean flying False when its place is gone or its gate is closed
local function fly(ship, course)
    if course.place then return AutoPilotSystem:engagePlace(ship, course.place) end
    if course.entity and require("Modules.Travel.Managers.GateManager"):isGate(course.entity) then
        return (require("Modules.Travel.Systems.GateEntrySystem"):flyThrough(course.entity))
    end
    AutoPilotSystem:engage(ship, course.point or course.entity)
    return true
end

---@param e EventData
function PlayerDockingSystem:onPreSim(e)
    local ship = PlayerManager:getShip()
    if not ship then
        self.inReach, self.waitingAt, self.docking, self.lastPhase = nil, nil, false, nil
        return
    end
    self.profiler:start()
    local phase = DockingSystem:phaseOf(ship)
    if self.docking and phase == nil then
        -- Out of the port (or the docking failed and was released): the player flies again, or the
        -- autopilot flies the course plotted, or the journey begun, while docked.
        self.docking = false
        local course = self:plotted()
        self.course = nil
        if not (course and fly(ship, course)) and not require("Modules.Travel.Managers.GalaxyRoute"):leftPort() then
            ControlOwnerSystem:setManual(ship, true)
        end
    elseif phase == Enums.DockingPhase.Failed then
        DockingSystem:release(ship)
    end
    self.lastPhase = phase
    self.clock = self.clock + e:deltaTime()
    if phase == nil then
        self.untilScan = self.untilScan - e:deltaTime()
        if self.untilScan <= 0 then
            self.untilScan = self.scanS
            self.inReach = self:findInReach(ship)
            if self.refusedAt and self.refusedAt ~= self.inReach then self.refusedAt, self.refusedWhy = nil, nil end
            if self.waitingAt then
                -- Out of reach, the wait ends; in reach, the ask is made again.
                if self.inReach ~= self.waitingAt then self.waitingAt = nil else self:dock() end
            end
        end
    else
        self.inReach = nil
    end
    self.profiler:stop()
end

---The nearest station with ports whose hull is within reach of the ship.
---@param ship Entity
---@return Entity|nil
function PlayerDockingSystem:findInReach(ship)
    local body = bodyOf(ship)
    if not body then return nil end
    local at = body:getPos()
    local best, bestGap = nil, math.huge
    for station, ports in Registry:view(Docking.DockingPorts) do
        local stationBody = #ports:getPorts() > 0 and bodyOf(station)
        if stationBody then
            local radius = stationBody:getBoundingRadius()
            local gap = at:distance(stationBody:getPos()) - radius
            if gap <= radius * Config.game.player.dockRangeRadii and gap < bestGap then best, bestGap = station, gap end
        end
    end
    return best
end

---Asks to dock at the station in reach: the ship docks, or waits for a port when every one holds a
---docked ship. False with no station in reach, or a docking already under way.
---@return boolean
function PlayerDockingSystem:dock()
    local ship, station = PlayerManager:getShip(), self.inReach
    if not ship or not station or not Registry:hasEntity(station) or DockingSystem:phaseOf(ship) then
        return false
    end
    -- A station of a realm the player stands Hostile with, or is wanted in, turns them away.
    local why = require("Modules.Factions.Managers.Reputation"):refusal(station)
    if why then
        self.waitingAt = nil
        self.refusedAt, self.refusedWhy = station, why
        if self.clock - self.refusalToldAt >= self.refusalNoticeS then
            self.refusalToldAt = self.clock
            require("Modules.Player.Managers.PlayerFaction"):notify("refusal", "DOCKING REFUSED", nameOf(station),
                "The station turns you away: " .. why .. ".")
        end
        Log.Info("Player: %s refuses docking: %s", nameOf(station), why)
        return true
    end
    self.refusedAt, self.refusedWhy = nil, nil
    -- The player goes before ships still flying in, and is never shut out by ships that only wait in
    -- the ports. Waiting leaves the autopilot flying.
    if not DockingSystem:requestDock(ship, station, true, true) then
        if self.waitingAt ~= station then
            self.waitingAt = station
            Log.Info("Player: every port at %s is taken, waiting", nameOf(station))
        end
        return true
    end
    self.waitingAt = nil
    if AutoPilotSystem:isActive(ship) then AutoPilotSystem:disengage(ship) end
    -- The docking's order flies the ship in: the player's input lets go of it.
    ControlOwnerSystem:setManual(ship, false)
    self.docking = true
    require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "dock" })
    Log.Info("Player: docking at %s", nameOf(station))
    return true
end

---Leaves the port (or calls off a docking still on its way, or the wait for a port).
---@return boolean
function PlayerDockingSystem:undock()
    if self.waitingAt then
        self.waitingAt = nil
        return true
    end
    local ship = PlayerManager:getShip()
    if not ship or not DockingSystem:phaseOf(ship) then return false end
    local undocked = DockingSystem:undock(ship)
    if undocked then require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "undock" }) end
    return undocked
end

---Plots a course while docked: once the ship is out of its port, the autopilot flies it (nil: no course, the
---player flies). It takes the place of a journey that waits for the undocking.
---@param course PlayerCourse|nil
function PlayerDockingSystem:plot(course)
    self.course = course
    local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
    if course and GalaxyRoute.waiting then GalaxyRoute:clear() end
end

---Plots a course to an entity (`plot`); nil: no course.
---@param target Entity|nil
function PlayerDockingSystem:setCourse(target)
    self:plot(target and { entity = target } or nil)
end

---The course plotted while docked, or nil.
---@return PlayerCourse|nil
function PlayerDockingSystem:plotted()
    local entity = self.course and self.course.entity
    if entity and not Registry:hasEntity(entity) then self.course = nil end
    return self.course
end

---The entity the course plotted leads to; nil without one, and for a course to a point or a place.
---@return Entity|nil
function PlayerDockingSystem:getCourse()
    local course = self:plotted()
    return course and course.entity or nil
end

---The player took the controls while the ship flies in: the docking is called off.
function PlayerDockingSystem:cancelApproach()
    local ship = PlayerManager:getShip()
    if ship and DockingSystem:phaseOf(ship) == Enums.DockingPhase.Approaching then DockingSystem:undock(ship) end
end

---The station the player's ship docks at, is docked at or is leaving.
---@return Entity|nil
function PlayerDockingSystem:station()
    local ship = PlayerManager:getShip()
    local docking = ship and ship:get(Docking.Docking)
    local station = docking and require("Core.ECS.Entity")(docking:getStation())
    return station and Registry:hasEntity(station) and station or nil
end

---Whether the player's ship docks, is docked or leaves a port: the docking has its controls.
---@return boolean
function PlayerDockingSystem:isInPort()
    local ship = PlayerManager:getShip()
    return ship ~= nil and DockingSystem:phaseOf(ship) ~= nil
end

---@return boolean
function PlayerDockingSystem:isDocked()
    local ship = PlayerManager:getShip()
    return ship ~= nil and DockingSystem:isDocked(ship)
end

---What the action line shows of docking (`PlayerActions`): the station in reach, the docking's phase, the
---wait for a port, or why the station refuses.
---@param _ship Entity
---@return PlayerAction|nil
function PlayerDockingSystem:action(_ship)
    local ShipActions = require("Input.ActionBindings.ShipActions")
    local phase = self.lastPhase
    if phase == Enums.DockingPhase.Approaching then
        return { id = "undock", text = "Docking at " .. nameOf(self:station()), busy = true,
            binding = ShipActions.Undock, verb = "call off", keep = true }
    elseif phase == Enums.DockingPhase.Entering then
        return { id = "dock", text = "Entering " .. nameOf(self:station()), busy = true }
    elseif phase == Enums.DockingPhase.Docked then
        return nil -- the docked screens show
    elseif phase == Enums.DockingPhase.Leaving then
        return { id = "undock", text = "Undocking", busy = true }
    elseif self.refusedAt and self.refusedAt == self.inReach then
        return { id = "dock", text = string.format("%s refuses docking: %s", nameOf(self.refusedAt), self.refusedWhy),
            warn = true }
    elseif self.waitingAt then
        return { id = "undock", text = "Waiting for a free port at " .. nameOf(self.waitingAt), busy = true,
            binding = ShipActions.Undock, verb = "call off", keep = true }
    elseif self.inReach then
        return { id = "dock", text = nameOf(self.inReach), binding = ShipActions.Dock, verb = "dock" }
    end
    return nil
end

return PlayerDockingSystem()
