-- Design: doc/script/history.md

---The civilization model's spending (`CivModel`): a faction keeps the fleet its stations call for
---(`fleetPerStation`, more at war), pays to replace what attrition takes (raids in peace, battles in
---war are the diplomacy process's), and once it holds `reserveYears` of tax it builds stations in its
---best systems and sometimes settles an unowned neighbour. A faction that can't pay its fleet for
---`collapseYears` in a row loses its ships and, past that, falls apart (the events process).
---@class CivInvestmentProcess
local CivInvestmentProcess = Class("CivInvestmentProcess", function(self)
    self.name = "investment"
end)

---@param model CivModel
---@param years number
function CivInvestmentProcess:step(model, years)
    local rates = model.rates
    local alive, owned = model:territory()
    for _, faction in ipairs(alive) do
        local systems = owned[faction.id] or {}
        local stations, tax = 0, 0
        for _, s in ipairs(systems) do stations = stations + s.stations end
        tax = stations * rates.stationTax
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
            -- It pays what it can: for the losses first, and a fleet shrinks by the share of them it
            -- can't replace (`lost` is the fleet many times over a year); anything past them builds.
            local afford = faction.treasury / rates.hullCost
            faction.treasury = 0
            local kept = afford < lost and faction.fleet * afford / lost or faction.fleet + afford - lost
            faction.fleet = math.max(0, math.min(wanted, kept))
            faction.brokeYears = faction.brokeYears + years
        end
        faction.research = faction.research + tax * rates.researchShare * years
        -- Stations: once the reserve is kept, the rest builds stations where people are most, in systems
        -- with room for more; at most a station a system a year.
        local reserve = tax * rates.reserveYears
        local room = {}
        for _, s in ipairs(systems) do
            local free = math.min(model:maxStations(s) - s.stations, years)
            if free >= 1 then room[#room + 1] = { s, math.floor(free) } end
        end
        table.sort(room, function(a, b)
            return a[1].pop * a[1].habitability / (a[1].stations + 1) > b[1].pop * b[1].habitability / (b[1].stations + 1)
        end)
        for _, entry in ipairs(room) do
            local s, free = entry[1], entry[2]
            local built = math.min(free, math.floor((faction.treasury - reserve) / rates.stationCost))
            if built <= 0 then break end
            faction.treasury = faction.treasury - built * rates.stationCost
            s.stations = s.stations + built
        end
        -- A treasury holds at most `treasuryYears` of tax; the rest flows back to its systems' stations.
        local most = tax * rates.treasuryYears
        if faction.treasury > most and #systems > 0 then
            local share = (faction.treasury - most) / #systems
            for _, s in ipairs(systems) do s.credits = s.credits + share end
            faction.treasury = most
        end
        -- Settling: a faction with means takes an unowned neighbour now and then.
        if faction.treasury > rates.stationCost and model.rng:getUniform() < rates.colonizeChance * years then
            for _, s in ipairs(systems) do
                for _, id in ipairs(s.links) do
                    local n = model.systems[id]
                    if not n.owner then
                        faction.treasury = faction.treasury - rates.stationCost
                        model:settle(n, faction, 1)
                        model:record(model.Kind.Colony, { actors = { faction.id }, place = n.id, magnitude = 1 })
                        goto settled
                    end
                end
            end
            ::settled::
        end
    end
end

return CivInvestmentProcess
