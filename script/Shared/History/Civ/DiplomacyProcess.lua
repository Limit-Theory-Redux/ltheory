-- Design: doc/script/history.md

---The civilization model's diplomacy and wars (`CivModel`): tension between two factions grows with
---the borders they share and their aggression, and decays; past `warAt` they go to war (unless a treaty
---still holds). At war, each year their fleets wear each other down (each loses `battleLoss` of the
---other's ships), a border system falls to a side `conquestRatio` times stronger, and weariness grows
---until a treaty ends it, for a few decades.
---@class CivDiplomacyProcess
local CivDiplomacyProcess = Class("CivDiplomacyProcess", function(self)
    self.name = "diplomacy"
    self.treatyYears = 30
    -- A side that has lost this share of the systems or ships it went to war with sues for peace.
    self.sueAt = 0.5
    -- A year's chance to take a border system: from the strength ratio over `conquestRatio`, within these.
    self.minConquest = 0.1
    self.maxConquest = 0.6
    -- When its capital falls, a faction moves it to its best system, or collapses this often.
    self.collapseOnCapital = 0.33
end)

---@param model CivModel
---@param years number
function CivDiplomacyProcess:step(model, years)
    local rates = model.rates
    -- Each faction's systems now, for what a war has cost it.
    local holdings = {}
    for _, s in ipairs(model.systems) do
        if s.owner then holdings[s.owner] = (holdings[s.owner] or 0) + 1 end
    end
    -- Shared borders, by pair of factions, and one border system of each side to fight over.
    local borders, fronts = {}, {}
    for _, s in ipairs(model.systems) do
        if s.owner then
            for _, id in ipairs(s.links) do
                local o = model.systems[id]
                if o.owner and o.owner ~= s.owner then
                    local key = model.pairKey(s.owner, o.owner)
                    borders[key] = (borders[key] or 0) + 1
                    fronts[key] = fronts[key] or {}
                    fronts[key][s.owner] = s
                end
            end
        end
    end
    -- The pairs to look at: those that share a border, and those at war whether they still do or not,
    -- in order (the model is deterministic from its seed).
    local seen, keys = {}, {}
    for key in pairs(borders) do if not seen[key] then seen[key] = true keys[#keys + 1] = key end end
    for key in pairs(model.activeWars) do if not seen[key] then seen[key] = true keys[#keys + 1] = key end end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local count = borders[key] or 0
        local a, b = model.pairOf(key)
        local fa, fb = model.factions[a], model.factions[b]
        local r = model:relation(fa.id, fb.id)
        -- A faction that fell earlier in this step (a capital lost) has nothing more to do but end its wars.
        if not r.war and not (fa.alive and fb.alive) then goto nextPair end
        if not r.contact and count > 0 then
            r.contact = model:record(model.Kind.FirstContact, { actors = { fa.id, fb.id }, magnitude = 1 })
            r.lastEvent = r.contact
        end
        if r.war and not (fa.alive and fb.alive) then
            -- A side is gone: the war ends with it.
            r.war = false
            r.lastEvent = model:record(model.Kind.WarEnded, { actors = { fa.alive and fa.id or fb.id, fa.alive and fb.id or fa.id },
                outcome = "gone", magnitude = 2, cause = r.warEvent })
            fa.wars, fb.wars = math.max(0, fa.wars - 1), math.max(0, fb.wars - 1)
            model.activeWars[key] = nil
        elseif not r.war then
            -- Rival rulers carry their grudge into it.
            local ra, rb = model.figures[fa.ruler], model.figures[fb.ruler]
            local grudge = (ra and rb and (ra.rival == rb.id or rb.rival == ra.id)) and 0.3 or 0
            r.tension = r.tension * rates.tensionDecay ^ years
                + (count * rates.tensionPerBorder * (model:aggressionOf(fa) + model:aggressionOf(fb)) + grudge) * years
            if r.tension >= rates.warAt and model.year - r.treaty > self.treatyYears then
                r.war, r.weariness = true, 0
                -- What each side goes to war with, for what it loses.
                r.start = { [fa.id] = { systems = holdings[fa.id] or 0, fleet = fa.fleet },
                    [fb.id] = { systems = holdings[fb.id] or 0, fleet = fb.fleet } }
                fa.wars, fb.wars = fa.wars + 1, fb.wars + 1
                model.activeWars[key] = true
                -- The aggressor first; the war follows from whatever last passed between them.
                local first, second = fa, fb
                if model:aggressionOf(fb) > model:aggressionOf(fa) then first, second = fb, fa end
                local ruler, foe = model.figures[first.ruler], model.figures[second.ruler]
                if ruler and foe then ruler.rival, foe.rival = foe.id, ruler.id end
                local admiral = model:figureFor(first, "admiral")
                r.warEvent = model:record(model.Kind.WarDeclared, { actors = { first.id, second.id },
                    figures = { first.ruler, admiral.id }, magnitude = 2 + count, cause = r.lastEvent })
                r.lastEvent = r.warEvent
                fa.lastWar, fb.lastWar = r.warEvent, r.warEvent
            end
        else
            local sa, sb = fa.fleet, fb.fleet
            fa.fleet = math.max(0, sa - sb * rates.battleLoss * years)
            fb.fleet = math.max(0, sb - sa * rates.battleLoss * years)
            -- A border system falls to a side well stronger, by a chance that grows with its strength.
            -- The fronts were found before this step's conquests: a system another pair has taken since
            -- is no longer there to take.
            local front = {}
            for id, system in pairs(fronts[key] or {}) do
                if system.owner == id then front[id] = system end
            end
            local function chance(strong, weak)
                local ratio = strong / math.max(weak, 1e-6)
                return math.max(self.minConquest, math.min(self.maxConquest, (ratio - rates.conquestRatio) / 2)) * years
            end
            if sa > sb * rates.conquestRatio and front[fb.id] and model.rng:getUniform() < chance(sa, sb) then
                self:conquer(model, front[fb.id], fa, fb, r.warEvent)
            elseif sb > sa * rates.conquestRatio and front[fa.id] and model.rng:getUniform() < chance(sb, sa) then
                self:conquer(model, front[fa.id], fb, fa, r.warEvent)
            end
            r.weariness = r.weariness + rates.wearinessPerYear * years
            -- A side that has lost half its systems or ships sues for peace on the other's terms.
            local function beaten(f)
                local start = r.start and r.start[f.id]
                if not start then return false end
                local systems = holdings[f.id] or 0
                return systems < start.systems * self.sueAt or f.fleet < start.fleet * self.sueAt
            end
            local sued = (fa.alive and beaten(fa) and fa) or (fb.alive and beaten(fb) and fb) or nil
            if (r.weariness >= rates.peaceAt or sued) and fa.alive and fb.alive then
                r.war, r.tension, r.treaty = false, 0, model.year
                fa.wars, fb.wars = fa.wars - 1, fb.wars - 1
                model.activeWars[key] = nil
                local winner = sued and (sued == fa and fb or fa)
                r.lastEvent = model:record(model.Kind.Treaty, { actors = winner and { winner.id, sued.id } or { fa.id, fb.id },
                    outcome = sued and "terms" or "peace", figures = { fa.ruler, fb.ruler }, magnitude = sued and 3 or 2,
                    cause = r.warEvent })
            end
        end
        ::nextPair::
    end
end

---@param model CivModel
---@param system CivSystem
---@param winner CivFaction
---@param loser CivFaction
---@param war integer|nil The war's event
function CivDiplomacyProcess:conquer(model, system, winner, loser, war)
    local admiral = model:figureFor(winner, "admiral")
    model:record(model.Kind.Conquest, { actors = { winner.id, loser.id }, figures = { admiral.id }, place = system.id,
        outcome = system.capital and "capital" or "system", magnitude = 1 + system.stations / 5, cause = war })
    local conquest = #model.events
    local wasCapital = system.capital
    system.owner = winner.id
    system.stations = system.stations * 0.8
    system.pop = system.pop * 0.85
    system.capital = false
    if not wasCapital then return end
    -- The capital fallen: the loser moves it to its best system, or falls apart.
    local best
    for _, s in ipairs(model.systems) do
        if s.owner == loser.id and (not best or s.stations > best.stations) then best = s end
    end
    if best and model.rng:getUniform() >= self.collapseOnCapital then
        best.capital = true
    elseif best then
        local count = 0
        for _, s in ipairs(model.systems) do
            if s.owner == loser.id then s.owner, s.capital, count = nil, false, count + 1 end
        end
        loser.alive = false
        local ruler = model.figures[loser.ruler]
        model:record(model.Kind.Collapse, { actors = { loser.id }, figures = ruler and not ruler.died and { ruler.id } or {},
            outcome = "capital", magnitude = 1 + count, cause = conquest })
        if ruler then model:retire(ruler, "fell with " .. loser.name) end
    end
end

return CivDiplomacyProcess
