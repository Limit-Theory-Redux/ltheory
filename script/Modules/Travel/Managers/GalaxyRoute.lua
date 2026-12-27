local Registry = require("Core.ECS.Registry")
local TravelComponents = require("Modules.Travel.Components")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

-- Design: ai/inter-system-travel.md

---A journey of several jumps (ai/inter-system-travel.md): the fewest jumps from the player's system to
---another, through systems whose gates the player knows (located or better) and over no link they know
---to be closed, flown gate after gate. The autopilot flies through the first gate; each time the
---player comes out in the next system of the route it flies on to the gate of the one after, until the
---last. Cancelling the autopilot ends the journey; so does arriving anywhere off the route.
---
---A journey may lead on to a thing the player knew in the last system (a `GalaxyCourse`): there the
---autopilot flies to it as it is now, or the player is told that it is gone. One started while the ship
---is in a port waits until it is out (`PlayerDockingSystem`).
---@class GalaxyRoute
local GalaxyRoute = Class("GalaxyRoute", function(self)
    self:clear()
end)

---A course to a thing in another system, as the player last saw it (`SystemMemory`).
---@class GalaxyCourse
---@field path integer[] The systems to it, the player's first
---@field system integer
---@field key string|nil Its key in the atlas
---@field what string `SeenThing.what`, or "wreck"
---@field name string
---@field x number Where it was (game units)
---@field y number
---@field z number

---Whether the player knows system `id` well enough to fly through it: where its gates are.
---@param id integer
---@return boolean
local function passable(id)
    return Knowledge:levelOf("system", id) >= DiscoveryDefs.Level.Located
end

---Whether the player is in system `a` or `b`, or has been.
local function visited(a, b)
    local Atlas = require("Modules.Discovery.Managers.Atlas")
    local SystemMemory = require("Modules.Discovery.Managers.SystemMemory")
    return a == Atlas.here or b == Atlas.here or SystemMemory:of(a) ~= nil or SystemMemory:of(b) ~= nil
end

---Whether the player knows the link between systems `a` and `b` can't be crossed: they are in one of
---the two, or have been, and one of its gates doesn't work.
---@param a integer
---@param b integer
---@return boolean
function GalaxyRoute.knownClosed(a, b)
    local gates = require("Modules.Travel.Managers.GateManager").gates
    if not gates or not visited(a, b) then return false end
    return not gates:crossable(a, b)
end

-- A link reads as the worse of its two gates, the worst first.
local GATE_STATES = { "none", "derelict", "closed", "building", "damaged" }

---What the player knows of the gates on the link between systems `a` and `b`: the worse of the two
---states ("active" when both work whole), or nil while they know neither end (with discovery off they
---know every link).
---@param a integer
---@param b integer
---@return GateState|nil
function GalaxyRoute.knownGates(a, b)
    local gates = require("Modules.Travel.Managers.GateManager").gates
    if not gates or (Knowledge:enabled() and not visited(a, b)) then return nil end
    local gate = gates:between(a, b)
    if not gate then return nil end
    local far = gates.list[gate.peer]
    for _, state in ipairs(GATE_STATES) do
        if gate.state == state or far.state == state then return state end
    end
    return "active"
end

---The systems on the shortest route (fewest jumps) from `from` to `to`, both included, through systems
---the player knows (the end may be any), or nil when there is none.
---@param graph { systems: table<integer, { links: integer[] }> }
---@param from integer
---@param to integer
---@param closed (fun(a: integer, b: integer): boolean)|nil The links the route leaves out
---@return integer[]|nil
function GalaxyRoute.plan(graph, from, to, closed)
    if not graph or not from or not to or from == to or not graph.systems[to] then return nil end
    local prev, queue, head = { [from] = 0 }, { from }, 1
    while head <= #queue do
        local s = queue[head]
        head = head + 1
        if s == to then break end
        -- Onward only from where the player is and from systems they know.
        if s == from or passable(s) then
            for _, o in ipairs(graph.systems[s].links) do
                if not prev[o] and not (closed and closed(s, o)) then
                    prev[o] = s
                    queue[#queue + 1] = o
                end
            end
        end
    end
    if not prev[to] then return nil end
    local path, s = {}, to
    while s ~= 0 do
        table.insert(path, 1, s)
        s = prev[s]
    end
    return path
end

---The route a journey of the player's flies: `plan` without the links they know to be closed.
---@param graph { systems: table<integer, { links: integer[] }> }
---@param from integer
---@param to integer
---@return integer[]|nil
function GalaxyRoute.journey(graph, from, to)
    return GalaxyRoute.plan(graph, from, to, GalaxyRoute.knownClosed)
end

---Forgets the journey.
function GalaxyRoute:clear()
    ---@type integer[]|nil The systems of the journey, the start first
    self.path = nil
    -- The index in `path` of the system the player is in.
    self.at = 1
    ---@type GalaxyCourse|nil What it leads to in its last system
    self.course = nil
    -- Whether it starts once the ship is out of its port.
    self.waiting = false
end

---Whether a journey is under way.
---@return boolean
function GalaxyRoute:active()
    return self.path ~= nil
end

---Whether the journey leads to the thing of `course`.
---@param course GalaxyCourse
---@return boolean
function GalaxyRoute:leadsTo(course)
    local c = self.course
    return c ~= nil and c.system == course.system and c.what == course.what and c.key == course.key
        and c.x == course.x and c.y == course.y and c.z == course.z
end

---The system the journey jumps to next, or nil.
---@return integer|nil
function GalaxyRoute:nextSystem()
    return self.path and self.path[self.at + 1] or nil
end

---The jumps the journey has left.
---@return integer
function GalaxyRoute:jumpsLeft()
    return self.path and (#self.path - self.at) or 0
end

---The gate of the live system that leads to system `toward`, or nil.
---@param toward integer
---@return Entity|nil
local function gateToward(toward)
    for entity in Registry:view(TravelComponents.Gate) do
        if entity:get(TravelComponents.Gate).toward == toward then return entity end
    end
    return nil
end

---Flies through the gate to the route's next system. Returns whether it could.
---@return boolean ok, string|nil why
function GalaxyRoute:flyOn()
    local nextId = self:nextSystem()
    local gate = nextId and gateToward(nextId)
    if not gate then
        self:clear()
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("No gate here leads on: the course ends here")
        return false, "no gate leads on"
    end
    local ok, why = require("Modules.Travel.Systems.GateEntrySystem"):flyThrough(gate)
    if not ok then self:clear() end
    return ok, why
end

---Starts the journey along `path` (from the player's system, `GalaxyRoute.plan`), on to the thing of
---`course` at its end; out of its port first, when the ship is in one.
---@param path integer[]
---@param course GalaxyCourse|nil
---@return boolean ok, string|nil why
function GalaxyRoute:begin(path, course)
    if not path or #path < 2 then return false, "no route" end
    self:clear()
    self.path, self.course = path, course
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    if PlayerDockingSystem:isInPort() then
        PlayerDockingSystem:setCourse(nil)
        self.waiting = true
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Course set: the autopilot flies it once you have undocked")
        return true
    end
    return self:flyOn()
end

---The ship is out of its port: a journey that waited for it starts. Returns whether one did.
---@return boolean
function GalaxyRoute:leftPort()
    if not self.waiting then return false end
    self.waiting = false
    return (self:flyOn())
end

---The wreck a course leads to: of those of its name, the one nearest to where it lay; nil once it is gone.
---@param course GalaxyCourse
---@return Entity|nil
local function wreckOf(course)
    local QueryKinds = require("Shared.Query.QueryKinds")
    local Wreck = require("Modules.Salvage.Components").Wreck
    local at = Position(course.x, course.y, course.z)
    local found, nearest
    for _, wreck in ipairs(require("Modules.Salvage.Systems.WreckSystem"):getWrecks()) do
        if Registry:hasEntity(wreck) and wreck:get(Wreck):getName() == course.name then
            local d = QueryKinds.positionOf(wreck):distance(at)
            if not nearest or d < nearest then found, nearest = wreck, d end
        end
    end
    return found
end

---@param course GalaxyCourse
local function gone(course)
    Log.Info("GalaxyRoute: %s is gone from system %d", course.name, course.system)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%s is gone: the course ends here", course.name)
end

---In the journey's last system: the autopilot flies on to the thing of `course` as it is now (a wreck: to
---a point beside it), or to where it was when it is no entity (an ore field, a signal); one that is gone
---ends the course here.
---@param course GalaxyCourse
local function flyToCourse(course)
    local InGame = require("UI.HmGui.Views.Gameplay.InGame")
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not ship then return end
    local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
    if course.what == "field" or course.what == "signal" then
        AutoPilotSystem:engage(ship, Position(course.x, course.y, course.z))
    elseif course.what == "wreck" then
        local wreck = wreckOf(course)
        if not wreck then return gone(course) end
        local AutoPilotPlaces = require("Modules.Constructs.Managers.AutoPilotPlaces")
        AutoPilotSystem:engagePlace(ship, AutoPilotPlaces.wreck(wreck))
    else
        local thing = require("Modules.Discovery.Managers.SystemMemory"):find(course.key, course.what, course.name)
        if not thing then return gone(course) end
        AutoPilotSystem:engage(ship, thing)
    end
    InGame:noticef("The last jump: flying on to %s", course.name)
end

---Here in system `id` the next gate may turn out to be closed, which the player could not know before:
---the journey then takes another way to its end, if there is one.
---@param id integer
function GalaxyRoute:goRound(id)
    if not GalaxyRoute.knownClosed(id, self:nextSystem()) then return end
    local galaxy = require("Modules.Travel.Managers.GateManager").galaxy
    local way = GalaxyRoute.journey(galaxy, id, self.path[#self.path])
    if not way then return end
    self.path, self.at = way, 1
    if self.course then self.course.path = way end
end

---The player came out in system `id` (a jump finished): on the route, the journey flies on to the
---next gate, or at the last system on to what it leads to there, or ends; anywhere else it ends.
---@param id integer
function GalaxyRoute:arrived(id)
    if not self.path then return end
    if self.path[self.at + 1] ~= id then
        self:clear()
        return
    end
    self.at = self.at + 1
    if self.at >= #self.path then
        local course = self.course
        self:clear()
        if course then return flyToCourse(course) end
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Journey's end")
        return
    end
    self:goRound(id)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%d jump%s to go", self:jumpsLeft(), self:jumpsLeft() == 1 and "" or "s")
    self:flyOn()
end

return GalaxyRoute()
