local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/projects.md

---@param id integer|nil
---@return Entity|nil
local function alive(id)
    if not id then return nil end
    local entity = Entity(id)
    return Registry:hasEntity(entity) and entity or nil
end

---@param entity Entity
---@param itemId integer
---@return integer
local function held(entity, itemId)
    local inventory = entity:get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, itemId) or 0
end

---The predicates a project's condition is made of: `{ name, fields... }`, true when it holds. A
---predicate that can't be judged (its entity gone) is false, except `Gone`. `ShipCount` and
---`ShipBuilt` read the ships counters the spawner keeps (`setShipCounter`).
---@class ProjectConditions
local ProjectConditions = {}

-- Counts the owner's ships of a role: fun(ownerId, role): integer, and the ships it built since a time.
local shipCounter, builtCounter = nil, nil

---Gives the conditions what counts an owner's ships.
---@param count fun(ownerId: integer, role: string): integer
---@param builtSince fun(ownerId: integer, role: string, since: number): integer
function ProjectConditions.setShipCounter(count, builtSince)
    shipCounter, builtCounter = count, builtSince
end

local Predicates = {
    StockAtLeast = function(c)
        local station = alive(c.station)
        return station ~= nil and held(station, c.item) >= c.n
    end,
    HoldsAtLeast = function(c)
        local entity = alive(c.entity)
        return entity ~= nil and held(entity, c.item) >= c.n
    end,
    CreditsAtLeast = function(c)
        local entity = alive(c.entity)
        return entity ~= nil and AccountManager:balanceOf(entity) >= c.n
    end,
    Exists = function(c) return alive(c.entity) ~= nil end,
    Gone = function(c) return alive(c.entity) == nil end,
    Before = function(c) return MarketplaceSystem:now() < c.time end,
    After = function(c) return MarketplaceSystem:now() >= c.time end,
    ShipCount = function(c)
        return shipCounter ~= nil and shipCounter(c.owner, c.role) >= c.n
    end,
    ShipBuilt = function(c)
        return builtCounter ~= nil and builtCounter(c.owner, c.role, c.since or 0) >= 1
    end,
    -- A station's threat, or a hotspot's danger (a hotspot gone: none), below `level` for `forS`
    -- seconds on end. It keeps when the calm began on the condition itself.
    Calm = function(c)
        local threats = require("Modules.Factions.Systems.ThreatSystem")
        local danger = 0
        if c.spot then
            local spot = threats:getHotspot(c.spot)
            danger = spot and spot.danger or 0
        else
            local station = alive(c.station)
            danger = station and threats:threatOf(station) or 0
        end
        if danger >= (c.level or 1) then
            c.calmSince = nil
            return false
        end
        local now = MarketplaceSystem:now()
        c.calmSince = c.calmSince or now
        return now - c.calmSince >= (c.forS or 0)
    end,
    -- An Explore project's region seen (its `Scout` method sets `seenBy` when a ship gets there).
    Seen = function(c) return c.target ~= nil and c.target.seenBy ~= nil end,
    -- A Recover project's cargo all brought in (`ProjectMethods.payRecover` counts it).
    Recovered = function(c) return c.target ~= nil and (c.target.recovered or 0) >= (c.target.quantity or 0) end,
    -- A ship on, or about to start, the leg an escort covers (`EconomyAgentSystem:escortable`).
    Escortable = function(c)
        local ship = alive(c.entity)
        return ship ~= nil and require("Modules.Economy.Systems.EconomyAgentSystem"):escortable(ship)
    end,
}

---Whether a condition holds now. A condition may also be `{ "All", c1, c2... }`, `{ "Any", ... }` or
---`{ "Not", c }`.
---@param condition table|nil
---@return boolean
function ProjectConditions.holds(condition)
    if not condition then return false end
    local name = condition[1]
    if name == "Not" then return not ProjectConditions.holds(condition[2]) end
    if name == "All" or name == "Any" then
        local any = name == "Any"
        for i = 2, #condition do
            local ok = ProjectConditions.holds(condition[i])
            if any and ok then return true end
            if not any and not ok then return false end
        end
        return not any
    end
    local predicate = Predicates[name]
    assert(predicate, "ProjectConditions: no predicate " .. tostring(name))
    return predicate(condition) == true
end

---A condition's text, for listings.
---@param condition table|nil
---@return string
function ProjectConditions.describe(condition)
    if not condition then return "-" end
    local parts = {}
    for k, v in pairs(condition) do
        if k ~= 1 then parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
    end
    table.sort(parts)
    return tostring(condition[1]) .. "(" .. table.concat(parts, ", ") .. ")"
end

return ProjectConditions
