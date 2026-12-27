-- Design: doc/script/history.md

---The civilization model's economy (`CivModel`): each faction's stations in a system (its holding)
---earn their net into the system and pay its tax, both scaled by the faction's era, by how well the
---stations are manned (its people there over what they support) and by war: an enemy present in the
---system, or an enemy's system next to it; its people there grow toward what its stations and colonies
---support (`CivModel:supported`), and its stations are manned by them.
---People of no faction stay as they are. A holding in a system another faction governs, at peace with
---it, pays the governor a levy out of that tax: a share by the governor's kind of state (`CivRates.levy`).
---Each faction keeps the share of its tax it paid away (`levyShare`) and the levies it takes a year
---(`levyIn`), both of late. A lawless system (`CivOrderProcess.lawlessness`) makes less and grows
---slower: up to `lawlessOutput` of both.
---@class CivEconomyProcess
local NameCulture = require("Shared.History.NameCulture")
local Ways = require("Shared.History.Ways")

local CivEconomyProcess = Class("CivEconomyProcess", function(self)
    self.name = "economy"
    -- How much of last year's levy figures a faction keeps in `levyShare` and `levyIn`.
    self.levyMemory = 0.8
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
    for _, id in ipairs(Ways.from(system)) do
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
    -- This step's station tax and levies, by faction.
    local taxed, paid, received = {}, {}, {}
    for _, s in ipairs(model.systems) do
        local governor = s.owner and model.factions[s.owner]
        local levy = 0
        if governor and governor.alive then
            levy = rates.levy[NameCulture.KindOfPolity[governor.culture and governor.culture.polity] or ""] or 0
        end
        for _, h in ipairs(s.holdings) do
            local faction = model.factions[h.faction]
            if h.stations > 0 and faction.alive then
                local crews = h.stations * rates.popPerStation * s.habitability
                local supported = model:supported(s, h)
                local manned = math.min(1, h.pop / math.max(crews * 0.5, 1e-6))
                local war = anyWar and faction.wars > 0 and threatened(model, s, h.faction)
                -- What the market gave the system of what it needed (`CivMarketProcess`): a lean year
                -- costs a little output, a full one adds a little.
                local fed = prosperity and math.max(0.85, math.min(1.03, 0.85 + 0.15 * prosperity[s.id])) or 1
                local lawless = (s.piracy or 0) * (1 - (s.order or 1)) * (rates.lawlessOutput or 0)
                local output = (rates.eraOutput ^ (faction.era - 1)) * manned * (war and self.warOutput or 1) * fed
                    * (1 - lawless) * years
                s.credits = s.credits + h.stations * rates.stationNet * output
                local tax = h.stations * rates.stationTax * output
                local due = 0
                if levy > 0 and h.faction ~= governor.id and not model:atWar(h.faction, governor.id) then
                    due = tax * levy
                    governor.treasury = governor.treasury + due
                    received[governor.id] = (received[governor.id] or 0) + due
                end
                faction.treasury = faction.treasury + tax - due
                taxed[h.faction] = (taxed[h.faction] or 0) + tax
                paid[h.faction] = (paid[h.faction] or 0) + due
                -- People grow toward what the stations and colonies support, and leave when there is less.
                local g = supported > h.pop and growth * (1 - lawless) or growth
                h.pop = h.pop + (supported - h.pop) * g
            end
        end
    end
    local kept = self.levyMemory ^ years
    for _, f in ipairs(model.factions) do
        if f.alive then
            local share = (paid[f.id] or 0) / math.max(taxed[f.id] or 0, 1e-9)
            f.levyShare = (f.levyShare or 0) * kept + share * (1 - kept)
            f.levyIn = (f.levyIn or 0) * kept + (received[f.id] or 0) / years * (1 - kept)
        end
    end
end

return CivEconomyProcess
