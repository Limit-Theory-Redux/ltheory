-- Design: doc/script/history.md

---The civilization model's spending (`CivModel`): a faction keeps the fleet its stations call for
---(`fleetPerStation`, more at war), pays to replace what attrition takes (raids in peace; battles are
---the conflict process's), and once it holds `reserveYears` of tax it builds stations where its people
---are, in systems with room. It sometimes settles an unowned neighbour, or founds a station in a
---neighbour's system it is at peace with (a foothold, which strains their relation). In another's
---system it builds up to `minorityShare` of the owner's stations: a minority grows, but a system
---changes hands by force (`ConflictProcess`), not by building. A faction that can't pay its fleet for
---`collapseYears` in a row loses its ships and, past that, falls apart (the events process).
---@class CivInvestmentProcess
local CivInvestmentProcess = Class("CivInvestmentProcess", function(self)
    self.name = "investment"
    self.minorityShare = 0.5
    -- A year's chance that a faction with means founds a station in a neighbour's system, and the
    -- tension it adds between them.
    self.footholdChance = 0.04
    self.footholdTension = 0.15
end)

---@param model CivModel
---@param years number
function CivInvestmentProcess:step(model, years)
    local rates = model.rates
    local alive = model:territory()
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(alive) do
        local held = byFaction[faction.id] or {}
        local stations = 0
        for _, entry in ipairs(held) do stations = stations + entry[2].stations end
        local tax = stations * rates.stationTax
        -- The fleet: what its stations call for, half again at war; attrition replaced at hull cost.
        local atWar = faction.wars > 0
        local wanted = stations * rates.fleetPerStation * (atWar and 1.5 or 1)
        -- Ships lost over the step (each place refilled many times a year at the measured rate), and
        -- those to build up to what is wanted.
        local lost = faction.fleet * rates.attrition * years
        local cost = (lost + math.max(0, wanted - faction.fleet)) * rates.hullCost
        if faction.treasury >= cost then
            faction.treasury = faction.treasury - cost
            faction.fleet = math.max(faction.fleet, wanted)
            faction.brokeYears = 0
        else
            -- It replaces what it can; the rest of the fleet is lost.
            local afford = faction.treasury / rates.hullCost
            faction.treasury = 0
            faction.fleet = math.max(0, math.min(wanted, faction.fleet - lost + afford))
            faction.brokeYears = faction.brokeYears + years
        end
        faction.research = faction.research + tax * rates.researchShare * years
        -- Stations: once the reserve is kept, the rest builds stations where people are most, in systems
        -- with room for more; at most a station a system a year, and in another's system no more than
        -- `minorityShare` of the owner's.
        local reserve = tax * rates.reserveYears
        local room = {}
        for _, entry in ipairs(held) do
            local s, h = entry[1], entry[2]
            if h.stations > 0 then
                local free = math.min(model:maxStations(s) - s.stations, years)
                if s.owner ~= faction.id then
                    local own = s.owner and model:holding(s, s.owner)
                    free = math.min(free, (own and own.stations or 0) * self.minorityShare - h.stations)
                end
                if free >= 1 then room[#room + 1] = { s, h, math.floor(free) } end
            end
        end
        table.sort(room, function(a, b)
            local wa = a[2].pop * a[1].habitability / (a[2].stations + 1)
            local wb = b[2].pop * b[1].habitability / (b[2].stations + 1)
            if wa ~= wb then return wa > wb end
            return a[1].id < b[1].id
        end)
        for _, entry in ipairs(room) do
            local s, h, free = entry[1], entry[2], entry[3]
            local built = math.min(free, math.floor((faction.treasury - reserve) / rates.stationCost))
            if built <= 0 then break end
            faction.treasury = faction.treasury - built * rates.stationCost
            h.stations = h.stations + built
            s.stations = s.stations + built
        end
        -- A treasury holds at most `treasuryYears` of tax; the rest flows back to the systems it is in.
        local most = tax * rates.treasuryYears
        if faction.treasury > most and #held > 0 then
            local share = (faction.treasury - most) / #held
            for _, entry in ipairs(held) do entry[1].credits = entry[1].credits + share end
            faction.treasury = most
        end
        -- Settling: a faction with means takes an unowned neighbour now and then, or founds a station
        -- in a neighbour's system.
        if faction.treasury > rates.stationCost then
            if model.rng:getUniform() < rates.colonizeChance * years then self:settleNeighbour(model, faction, held) end
            if faction.treasury > rates.stationCost * 2 and model.rng:getUniform() < self.footholdChance * years then
                self:foothold(model, faction, held)
            end
        end
    end
end

---Settles the first unowned system next to one the faction holds stations in.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivInvestmentProcess:settleNeighbour(model, faction, held)
    local rates = model.rates
    for _, entry in ipairs(held) do
        if entry[2].stations > 0 then
            for _, id in ipairs(entry[1].links) do
                local n = model.systems[id]
                if not n.owner and #n.holdings == 0 then
                    faction.treasury = faction.treasury - rates.stationCost
                    model:settle(n, faction, 1)
                    model:record(model.Kind.Colony, { actors = { faction.id }, place = n.id, magnitude = 1 })
                    return
                end
            end
        end
    end
end

---Founds a station in the most habitable system next to the faction's that another faction controls,
---one it is at peace with, that has room and isn't full of factions, and that it holds no station in.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivInvestmentProcess:foothold(model, faction, held)
    local best
    for _, entry in ipairs(held) do
        if entry[2].stations > 0 then
            for _, id in ipairs(entry[1].links) do
                local n = model.systems[id]
                local h = model:holding(n, faction.id)
                if n.owner and n.owner ~= faction.id and not model:atWar(faction.id, n.owner)
                    and (not h or h.stations <= 0) and (h or #n.holdings < model.maxHolders)
                    and n.stations + 1 <= model:maxStations(n)
                    and (not best or n.habitability > best.habitability) then
                    best = n
                end
            end
        end
    end
    if not best then return end
    local h = model:hold(best, faction.id)
    if not h then return end
    faction.treasury = faction.treasury - model.rates.stationCost
    h.stations = h.stations + 1
    h.pop = h.pop + model.rates.popPerStation * best.habitability * 0.25
    model:tally(best)
    local r = model:relation(faction.id, best.owner)
    r.tension = r.tension + self.footholdTension
    r.lastEvent = model:record(model.Kind.Foothold, { actors = { faction.id, best.owner }, place = best.id, magnitude = 0.5 })
end

return CivInvestmentProcess
