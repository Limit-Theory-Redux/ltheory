-- Design: doc/script/history.md

---The civilization model's spending (`CivModel`): a faction keeps the fleet its stations call for
---(`fleetPerStation`, more at war), pays to replace what attrition takes (raids in peace; battles are
---the conflict process's), and once it holds `reserveYears` of tax it builds stations where its people
---are, in systems with room. It sometimes settles an unowned neighbour, or founds a station in a
---neighbour's system it is at peace with (a foothold, which strains their relation). In another's
---system it builds up to `minorityShare` of the owner's stations: a minority grows, but a system
---changes hands by force (`ConflictProcess`), not by building. A faction that can't pay its fleet for
---`collapseYears` in a row loses its ships and, past that, falls apart (the events process).
---
---How far civilization spreads is a rule, not a quota: a system's hardness to settle grows with how
---poor it is (1 - habitability), how dangerous, and how far it lies (its link against the galaxy's mean
---link). A faction settles the easiest unowned neighbour (one that promises what it is short of looks
---easier, `needSettles`) whose hardness, times the model's
---`settleDifficulty`, stays within `settleReach`, at a cost that grows with it; ruins are half as hard.
---What lies beyond stays uncivilized. That is the open rule; where ways have to be opened, `CivSpreadProcess`
---settles instead. A hardy faction (from a harsh cradle) finds settling easier.
---
---Now and then a faction with means founds a colony on a free world of a system it holds stations in
---(`colonyChance`): the system where its people are most, at a station's cost.
---
---Security is an investment like the rest: after its fleet, a faction pays for order in each system it
---governs (`security`, which `CivOrderProcess` turns into order) as far as it pays back, up to what the
---system's lawlessness would cost its stations, and no more than its piracy calls for; in all between
---1 and 10 % of its tax. A lawless
---system is harder to settle (`lawlessSettle`).
---@class CivInvestmentProcess
local Order = require("Shared.History.Civ.OrderProcess")
local Needs = require("Shared.History.Needs")
local Ways = require("Shared.History.Ways")

local CivInvestmentProcess = Class("CivInvestmentProcess", function(self)
    self.name = "investment"
    self.minorityShare = 0.5
    -- A year's chance that a faction with means founds a station in a neighbour's system, and the
    -- tension it adds between them.
    self.footholdChance = 0.04
    self.footholdTension = 0.15
    -- The hardest system a faction settles, at a `settleDifficulty` of 1; a hardy faction's difficulty.
    self.settleReach = 0.75
    self.hardyDifficulty = 0.7
    -- How much easier than its hardness a place looks that could make what the faction is short of most.
    self.needSettles = 1
    -- An insular faction's footholds, and a prospector's research, against another's.
    self.insularFootholds = 0.5
    self.prospectorResearch = 1.3
    -- What a faction spends on security a year, at least and at most, as shares of its tax.
    self.securityFloor = 0.01
    self.securityCap = 0.1
end)

---Pays for order in each system the faction governs, as far as it pays back: what its lawlessness
---would cost the stations there at the system's piracy (their tax and net, times `lawlessOutput`), no
---more than full order costs (`CivOrderProcess.securityNeed`). The whole is kept between
---`securityFloor` and `securityCap` of the faction's tax (owner's answer 17 on #884), so no faction
---goes bare or broke on it, and comes out of the treasury as far as it goes. Sets each system's
---`security`, credits a year.
---@param model CivModel
---@param faction CivFaction
---@param held table[] Its holdings, `{ system, holding }`
---@param years number
function CivInvestmentProcess:security(model, faction, held, years)
    local rates = model.rates
    local perStation = (rates.stationTax + rates.stationNet) * (rates.lawlessOutput or 0)
    local wants, total, stations = self.wants or {}, 0, 0
    self.wants = wants
    for i, entry in ipairs(held) do
        local s, h = entry[1], entry[2]
        local want = 0
        if s.owner == faction.id then
            want = math.min(Order.securityNeed(model, s), (s.stations or 0) * perStation * math.max(s.piracy or 0, 0.1))
        end
        wants[i] = want
        total = total + want
        stations = stations + h.stations
    end
    local tax = stations * rates.stationTax
    local budget = math.max(tax * self.securityFloor, math.min(tax * self.securityCap, total))
    -- Nothing wanted, or no budget to pay from (no stations, so no tax): the owned systems get none.
    if total <= 0 or budget <= 0 then
        for _, entry in ipairs(held) do entry[1].security = entry[1].owner == faction.id and 0 or entry[1].security end
        return
    end
    local afford = years > 0 and math.min(1, math.max(0, faction.treasury) / (budget * years)) or 0
    local scale = budget / total * afford
    local spent = 0
    for i, entry in ipairs(held) do
        local s = entry[1]
        if s.owner == faction.id then
            s.security = math.min(wants[i] * scale, Order.securityNeed(model, s))
            spent = spent + s.security * years
        end
    end
    faction.treasury = faction.treasury - spent
end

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
            -- It pays what it can: for the losses first, and a fleet shrinks by the share of them it
            -- can't replace (`lost` is the fleet many times over a year); anything past them builds.
            local afford = faction.treasury / rates.hullCost
            faction.treasury = 0
            local kept = afford < lost and faction.fleet * afford / lost or faction.fleet + afford - lost
            faction.fleet = math.max(0, math.min(wanted, kept))
            faction.brokeYears = faction.brokeYears + years
        end
        self:security(model, faction, held, years)
        local research = rates.researchShare * (model:fromOrigin(faction, model.Origin.Prospector) and self.prospectorResearch or 1)
        faction.research = faction.research + tax * research * years
        -- Stations: once the reserve is kept, the rest builds stations where people are most, in systems
        -- with room for more; at most a station a system a year, and in another's system no more than
        -- `minorityShare` of the owner's.
        local reserve = tax * rates.reserveYears
        local room = {}
        for _, entry in ipairs(held) do
            local s, h = entry[1], entry[2]
            -- A holding builds a station a year at most: its allowance grows by the years (up to a
            -- year's, or the step's), so a step of a year and twelve of a month build alike.
            h.build = math.min((h.build or 0) + years, math.max(1, years))
            if h.stations > 0 then
                local free = math.min(model:maxStations(s) - s.stations, h.build)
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
            h.stations, h.build = h.stations + built, h.build - built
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
            if Ways.isOpen(model) and model:happens(faction, "colonize", rates.colonizeChance, years) then
                self:settleNeighbour(model, faction, held)
            end
            if model:happens(faction, "colonyWorld", rates.colonyChance, years) then
                self:foundColony(model, faction, held)
            end
            local footholds = self.footholdChance * (model:fromOrigin(faction, model.Origin.Insular) and self.insularFootholds or 1)
            if faction.treasury > rates.stationCost * 2 and model:happens(faction, "foothold", footholds, years) then
                self:foothold(model, faction, held)
            end
        end
    end
end

---How hard a system is to settle from a neighbour: poorer, more dangerous and farther is harder;
---ruins are half as hard.
---@param model CivModel
---@param from CivSystem
---@param system CivSystem
---@return number
function CivInvestmentProcess:hardness(model, from, system)
    local h = (1 - system.habitability) * (1 + (system.danger or 0)) * model:reach(from, system)
        * (1 + (model.rates.lawlessSettle or 0) * Order.lawlessness(system))
    if system.freeStations > 0 then h = h * 0.5 end
    return h
end

---Settles the easiest unowned system next to one the faction holds stations in, if it is within reach
---(`settleReach` over the model's and the faction's difficulty), at a cost that grows with its hardness.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivInvestmentProcess:settleNeighbour(model, faction, held)
    local rates = model.rates
    local difficulty = model.settleDifficulty * (model:fromOrigin(faction, model.Origin.Hardy) and self.hardyDifficulty or 1)
    local best, bestHard, bestLooks
    for _, entry in ipairs(held) do
        if entry[2].stations > 0 then
            for _, id in ipairs(entry[1].links) do
                local n = model.systems[id]
                if not n.owner and #n.holdings == 0 then
                    local hard = self:hardness(model, entry[1], n) * difficulty
                    if hard <= self.settleReach then
                        -- What it could make of what the faction is short of makes up for some of it.
                        local looks = hard / (1 + self.needSettles * Needs.promise(faction, n))
                        if not best or looks < bestLooks or (looks == bestLooks and n.id < best.id) then
                            best, bestHard, bestLooks = n, hard, looks
                        end
                    end
                end
            end
        end
    end
    if not best then return end
    local cost = rates.stationCost * (1 + bestHard)
    if faction.treasury < cost then return end
    faction.treasury = faction.treasury - cost
    model:settle(best, faction, 1)
    model:record(model.Kind.Colony, { actors = { faction.id }, place = best.id, magnitude = 1 })
end

---Founds a colony on a free world in the system the faction has the most people in, among those it
---holds stations in and that have a world no one lives on, at a station's cost.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivInvestmentProcess:foundColony(model, faction, held)
    local best, bestPop
    for _, entry in ipairs(held) do
        local s, h = entry[1], entry[2]
        if h.stations > 0 and (not best or h.pop > bestPop) then
            local free = #s.colonies < (s.worlds or 0)
            for _, c in ipairs(s.colonies) do if not c.faction then free = true end end
            if free then best, bestPop = s, h.pop end
        end
    end
    if not best then return end
    local colony = model:colonize(best, faction)
    if not colony then return end
    faction.treasury = faction.treasury - model.rates.stationCost
    model:record(model.Kind.Colony, { actors = { faction.id }, place = best.id, outcome = "world", magnitude = 0.5 })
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
            for _, id in ipairs(Ways.from(entry[1])) do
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
