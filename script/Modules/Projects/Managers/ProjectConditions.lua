local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/projects.md

---@param entity Entity
---@param itemId integer
---@return integer
local function held(entity, itemId)
    local inventory = entity:get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, itemId) or 0
end

---The predicates a project's condition is made of: `{ name, fields... }`, true when it holds. A
---predicate that can't be judged (its entity gone) is false, except `Gone`.
---@class ProjectConditions
local ProjectConditions = {}

local Predicates = {
    StockAtLeast = function(c)
        local station = Registry:alive(c.store or c.station)
        return station ~= nil and held(station, c.item) >= c.n
    end,
    Exists = function(c) return Registry:alive(c.entity) ~= nil end,
    Gone = function(c) return Registry:alive(c.entity) == nil end,
    After = function(c) return MarketplaceSystem:now() >= c.time end,
    -- A station's threat, or a hotspot's danger (a hotspot gone: none), below `level` for `forS`
    -- seconds on end. It keeps when the calm began on the condition itself.
    Calm = function(c)
        local threats = require("Modules.Factions.Systems.ThreatSystem")
        local danger = 0
        if c.spot then
            local spot = threats:getHotspot(c.spot)
            danger = spot and spot.danger or 0
        else
            local station = Registry:alive(c.station)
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
    -- A station or an extension finished (`ConstructionSites.finish`).
    Built = function(c) return c.target ~= nil and c.target.built == true end,
    -- A Rescue project's ship out of danger (`RescueProjectSystem` marks it).
    Saved = function(c) return c.target ~= nil and c.target.safe == true end,
    -- A ship on, or about to start, the leg an escort covers (`EconomyAgentSystem:escortable`).
    Escortable = function(c)
        local ship = Registry:alive(c.entity)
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

return ProjectConditions
