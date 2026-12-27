local HomeFleets = require("Shared.History.HomeFleets")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/history.md

---Where the civilization model's fleets are (`CivModel`), a step at a time. A realm's home fleets are at their bases
---(`CivHomeFleetProcess`); what follows is about its other ships. A faction at peace keeps
---its ships in its systems, each holding a share by its stations. At war, `warShare` of its fleet goes
---to the goals its leader set (`CivStrategyProcess`), by the share each was given, with what the officer in
---charge adds to it (`CivHolding.edge`). The rest garrisons its holdings, twice as many where an enemy is
---present or next door; where the leader lives there are half as many again. A fleet in a
---system where its faction has no stations is a holding of ships alone, which the battles there
---(`ConflictProcess`) may turn into stations taken.
---@class CivDeploymentProcess
local CivDeploymentProcess = Class("CivDeploymentProcess", function(self)
    self.name = "deployment"
    self.warShare = 0.6
    -- A border holding's weight in the garrison, against an inner one's.
    self.borderWeight = 2
    -- That of the leader's seat, against another's.
    self.seatWeight = 1.5
end)

---@param model CivModel
---@param years number
function CivDeploymentProcess:step(model, years)
    for _, s in ipairs(model.systems) do
        for _, h in ipairs(s.holdings) do h.fleet, h.edge = 0, nil end
    end
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(model.factions) do
        local held = byFaction[faction.id]
        if held and faction.alive and faction.fleet > 0 then
            local fleet = faction.fleet - self:atHome(faction, held)
            if faction.wars > 0 then
                self:deploy(model, faction, held, fleet)
            else
                self:garrison(held, fleet)
            end
        end
    end
end

---Leaves the home fleets where they are, as far as the faction's fleet goes.
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@return number ships In them
function CivDeploymentProcess:atHome(faction, held)
    local ships = 0
    for _, entry in ipairs(held) do
        local h = entry[2]
        local there = math.min(HomeFleets.worthAt(h), faction.fleet - ships)
        if there > 0 then h.fleet, ships = h.fleet + there, ships + there end
    end
    return ships
end

---Whether the system has an enemy of the faction present, or is next to an enemy's system.
local function frontier(model, s, factionId)
    for _, o in ipairs(s.holdings) do
        if o.stations > 0 and model:atWar(factionId, o.faction) then return true end
    end
    for _, id in ipairs(Ways.from(s)) do
        local owner = model.systems[id].owner
        if owner and model:atWar(factionId, owner) then return true end
    end
    return false
end

---At peace: the fleet spread over its holdings by their stations.
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param fleet number
function CivDeploymentProcess:garrison(held, fleet)
    local total = 0
    for _, entry in ipairs(held) do total = total + entry[2].stations end
    if total <= 0 then return end
    local each = fleet / total
    for _, entry in ipairs(held) do
        local h = entry[2]
        h.fleet = h.fleet + h.stations * each
    end
end

---At war: `warShare` to the leader's goals, the rest garrisoned, twice as many on its borders.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param fleet number
function CivDeploymentProcess:deploy(model, faction, held, fleet)
    local sent = 0
    local strategy = model:process("strategy")
    for _, goal in ipairs(faction.plan and faction.plan.goals or {}) do
        local h = model:hold(model.systems[goal.system], faction.id)
        if h then
            local ships = fleet * self.warShare * goal.share
            h.fleet, h.edge = h.fleet + ships, strategy and strategy:edgeOf(model, goal) or nil
            sent = sent + ships
        end
    end
    -- The rest garrisons its stations.
    local weights, total = {}, 0
    for i, entry in ipairs(held) do
        local h = entry[2]
        local w = 0
        if h.stations > 0 then
            w = h.stations * (frontier(model, entry[1], faction.id) and self.borderWeight or 1)
                * (entry[1].id == faction.seat and self.seatWeight or 1)
        end
        weights[i], total = w, total + w
    end
    if total <= 0 then return end
    local rest = fleet - sent
    for i, entry in ipairs(held) do
        if weights[i] > 0 then entry[2].fleet = entry[2].fleet + rest * weights[i] / total end
    end
end

return CivDeploymentProcess
