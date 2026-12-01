-- Design: doc/script/history.md

---The civilization model's economy (`CivModel`): each owned system's stations earn their net and pay
---their faction's tax, both scaled by the faction's era, by how well the stations are manned (people
---over what they support) and by war on its border; its people grow toward what its stations
---support. An unowned system's few people stay as they are.
---@class CivEconomyProcess
local CivEconomyProcess = Class("CivEconomyProcess", function(self)
    self.name = "economy"
end)

---@param model CivModel
---@param years number
function CivEconomyProcess:step(model, years)
    local rates = model.rates
    for _, s in ipairs(model.systems) do
        local faction = s.owner and model.factions[s.owner]
        if faction and s.stations > 0 then
            local supported = s.stations * rates.popPerStation * s.habitability
            local manned = math.min(1, s.pop / math.max(supported * 0.5, 1e-6))
            local atWar = false
            for _, id in ipairs(s.links) do
                local other = model.systems[id].owner
                if other and other ~= s.owner and model:relation(s.owner, other).war then atWar = true break end
            end
            local output = (rates.eraOutput ^ (faction.era - 1)) * manned * (atWar and 0.6 or 1) * years
            s.credits = s.credits + s.stations * rates.stationNet * output
            faction.treasury = faction.treasury + s.stations * rates.stationTax * output
            -- People grow toward what the stations support, and leave when there is less.
            local growth = rates.popGrowth * years
            s.pop = s.pop + (supported - s.pop) * math.min(1, growth)
        end
    end
end

return CivEconomyProcess
