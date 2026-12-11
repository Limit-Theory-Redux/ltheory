-- Design: doc/script/history.md

---The civilization model's economy (`CivModel`): each faction's stations in a system (its holding)
---earn their net into the system and pay its tax, both scaled by the faction's era, by how well the
---stations are manned (its people there over what they support) and by war: an enemy present in the
---system, or an enemy's system next to it; its people there grow toward what its stations support.
---People of no faction stay as they are.
---@class CivEconomyProcess
local CivEconomyProcess = Class("CivEconomyProcess", function(self)
    self.name = "economy"
    -- Output under war, against peace.
    self.warOutput = 0.6
end)

---Whether the faction has an enemy in the system or in a system next to it.
---@param model CivModel
---@param system CivSystem
---@param factionId integer
---@return boolean
local function threatened(model, system, factionId)
    for _, o in ipairs(system.holdings) do
        if model:atWar(factionId, o.faction) then return true end
    end
    for _, id in ipairs(system.links) do
        local other = model.systems[id].owner
        if other and model:atWar(factionId, other) then return true end
    end
    return false
end

---@param model CivModel
---@param years number
function CivEconomyProcess:step(model, years)
    local rates = model.rates
    -- People close `popGrowth` of the gap to what the stations support a year, compounded over any
    -- span (a step of a year closes the year's share, two of half a year the same).
    local growth = 1 - (1 - math.min(1, rates.popGrowth)) ^ years
    local anyWar = next(model.activeWars) ~= nil
    local prosperity = model.market and model.market.prosperity
    for _, s in ipairs(model.systems) do
        for _, h in ipairs(s.holdings) do
            local faction = model.factions[h.faction]
            if h.stations > 0 and faction.alive then
                local supported = h.stations * rates.popPerStation * s.habitability
                local manned = math.min(1, h.pop / math.max(supported * 0.5, 1e-6))
                local war = anyWar and faction.wars > 0 and threatened(model, s, h.faction)
                -- What the market gave the system of what it needed (`CivMarketProcess`): a lean year
                -- costs a little output, a full one adds a little.
                local fed = prosperity and math.max(0.85, math.min(1.03, 0.85 + 0.15 * prosperity[s.id])) or 1
                local output = (rates.eraOutput ^ (faction.era - 1)) * manned * (war and self.warOutput or 1) * fed * years
                s.credits = s.credits + h.stations * rates.stationNet * output
                faction.treasury = faction.treasury + h.stations * rates.stationTax * output
                -- People grow toward what the stations support, and leave when there is less.
                h.pop = h.pop + (supported - h.pop) * growth
            end
        end
    end
end

return CivEconomyProcess
