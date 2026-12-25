local Registry = require("Core.ECS.Registry")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Legends = require("Shared.History.Legends")
local ShipLegends = require("Shared.History.ShipLegends")
local Components = require("Modules.History.Components")

-- Design: doc/script/history.md (Famous ships)

---The live game's lead warships: the first warship a faction of the history has in the live system (the
---largest of its war fleet, when it has one there) bears a famous name of its past (`ShipLegends.lead`), the
---rest their kind's. What it is named for is kept on it (`NamedForComponent`). When it is lost, the next
---warship the faction gets there takes its place.
---@class Flagships
local Flagships = Class("Flagships", function(self)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
end)

local function legendOn(entity)
    local named = Registry:hasEntity(entity) and entity:get(Components.NamedFor)
    local last = require("Modules.History").Genesis.last
    local legends = last and last.model and last.model.legends
    local legend = named and legends and legends[named.legend]
    return legend and legend.kind == Legends.Kind.Flagship and legend or nil
end

---The name a new warship of a history's faction takes as its lead here; nil when it has one, or none is told of.
---@param faction integer|nil The history's faction
---@return CivLegend|nil
function Flagships:nameFor(faction)
    local last = require("Modules.History").Genesis.last
    local here = last and last.taken and last.taken.system
    if not faction or not here or not last.model.legends then return nil end
    for entity in Registry:view(Components.NamedFor) do
        local legend = legendOn(entity)
        if legend and legend.sides[1] == faction then return nil end
    end
    return ShipLegends.lead(last.model, faction, here.id)
end

---@param e { ship: Entity }
function Flagships:onShipLost(e)
    local legend = e.ship and legendOn(e.ship)
    if legend then ShipLegends.lose(legend) end
end

return Flagships()
