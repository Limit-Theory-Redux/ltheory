local Registry = require("Core.ECS.Registry")
local TravelComponents = require("Modules.Travel.Components")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

-- Design: ai/inter-system-travel.md

---A journey of several jumps (ai/inter-system-travel.md): the fewest jumps from the player's
---system to another, through systems whose gates the player knows (located or better), flown gate
---after gate. The autopilot flies through the first gate; each time the player comes out in the next
---system of the route it flies on to the gate of the one after, until the last. Cancelling the
---autopilot ends the journey; so does arriving anywhere off the route.
---@class GalaxyRoute
local GalaxyRoute = Class("GalaxyRoute", function(self)
    self:clear()
end)

---Whether the player knows system `id` well enough to fly through it: where its gates are.
---@param id integer
---@return boolean
local function passable(id)
    return Knowledge:levelOf("system", id) >= DiscoveryDefs.Level.Located
end

---The systems on the shortest route (fewest jumps) from `from` to `to`, both included, through systems
---the player knows (the end may be any), or nil when there is none.
---@param graph { systems: table<integer, { links: integer[] }> }
---@param from integer
---@param to integer
---@return integer[]|nil
function GalaxyRoute.plan(graph, from, to)
    if not graph or not from or not to or from == to or not graph.systems[to] then return nil end
    local prev, queue, head = { [from] = 0 }, { from }, 1
    while head <= #queue do
        local s = queue[head]
        head = head + 1
        if s == to then break end
        -- Onward only from where the player is and from systems they know.
        if s == from or passable(s) then
            for _, o in ipairs(graph.systems[s].links) do
                if not prev[o] then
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

---Forgets the journey.
function GalaxyRoute:clear()
    ---@type integer[]|nil The systems of the journey, the start first
    self.path = nil
    -- The index in `path` of the system the player is in.
    self.at = 1
end

---Whether a journey is under way.
---@return boolean
function GalaxyRoute:active()
    return self.path ~= nil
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
        return false, "no gate leads on"
    end
    local ok, why = require("Modules.Travel.Systems.GateEntrySystem"):flyThrough(gate)
    if not ok then self:clear() end
    return ok, why
end

---Starts the journey along `path` (from the player's system, `GalaxyRoute.plan`).
---@param path integer[]
---@return boolean ok, string|nil why
function GalaxyRoute:begin(path)
    if not path or #path < 2 then return false, "no route" end
    self.path, self.at = path, 1
    return self:flyOn()
end

---The player came out in system `id` (a jump finished): on the route, the journey flies on to the
---next gate, or ends at the last system; anywhere else it ends.
---@param id integer
function GalaxyRoute:arrived(id)
    if not self.path then return end
    if self.path[self.at + 1] ~= id then
        self:clear()
        return
    end
    self.at = self.at + 1
    if self.at >= #self.path then
        self:clear()
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Journey's end")
        return
    end
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%d jump%s to go", self:jumpsLeft(), self:jumpsLeft() == 1 and "" or "s")
    self:flyOn()
end

return GalaxyRoute()
