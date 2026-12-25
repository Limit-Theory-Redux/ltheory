-- Design: doc/script/history.md

---The civilization model's diplomacy (`CivModel`): tension between two factions grows with the
---borders they share (links between their systems, and more for each system both are in) and their
---aggression, and decays; past `warAt` either leader may go to war (`CivStrategyProcess:willing`), unless a
---treaty still holds. The fighting is
---the systems': fleets move to the fronts (`DeploymentProcess`) and battle where both are present
---(`ConflictProcess`). Here, weariness grows each war year until a treaty ends it, for a few decades,
---and a side that has lost `sueAt` of the systems or ships it went to war with sues for peace.
---A liege and its sub-faction share space by design: their borders build tension only as far as the
---sub-faction is disloyal, and a war between them ends its allegiance.
---When a faction goes to war, each of its sub-factions that the enemy is within reach of (in a system it
---holds stations in, or one next to it) joins it (loyalty `joinAt` or more), stays out,
---or under `defectAt` goes over to the enemy (sworn to it, at war with its old liege) when the enemy is the
---stronger. A war joined is tied to the war it was joined for, and ends in peace with it.
---@class CivDiplomacyProcess
local CivDiplomacyProcess = Class("CivDiplomacyProcess", function(self)
    self.name = "diplomacy"
    self.treatyYears = 30
    -- A side that has lost this share of the systems or ships it went to war with sues for peace.
    self.sueAt = 0.5
    -- A system both are in counts as this many border links.
    self.sharedBorder = 2
    -- A sub-faction this loyal joins its liege's war; one under `defectAt` goes over to a stronger enemy.
    self.joinAt, self.defectAt = 0.6, 0.3
end)

---The two go to war: `first` the aggressor. Returns the war's event.
---@param model CivModel
---@param first CivFaction
---@param second CivFaction
---@param holdings table<integer, integer> Each faction's systems
---@param magnitude number
---@param cause integer|nil
---@param figures integer[]
---@return integer
function CivDiplomacyProcess:declare(model, first, second, holdings, magnitude, cause, figures)
    local key = model.pairKey(first.id, second.id)
    local r = model:relation(first.id, second.id)
    r.war, r.weariness = true, 0
    -- What each side goes to war with, for what it loses.
    r.start = { [first.id] = { systems = holdings[first.id] or 0, fleet = first.fleet },
        [second.id] = { systems = holdings[second.id] or 0, fleet = second.fleet } }
    first.wars, second.wars = first.wars + 1, second.wars + 1
    model.activeWars[key] = true
    r.warEvent = model:record(model.Kind.WarDeclared, { actors = { first.id, second.id }, figures = figures,
        magnitude = magnitude, cause = cause })
    r.lastEvent = r.warEvent
    first.lastWar, second.lastWar = r.warEvent, r.warEvent
    -- A sub-faction at war with its liege is sworn to it no more.
    if first.liege == second.id then model:pledge(first, nil) end
    if second.liege == first.id then model:pledge(second, nil) end
    return r.warEvent
end

---The sub-factions of both sides of the war `key` that just began take their stand: each joins its
---liege, stays out, or goes over to the enemy.
---@param model CivModel
---@param key string The war's pair key
---@param holdings table<integer, integer>
function CivDiplomacyProcess:takeSides(model, key, holdings)
    local a, b = model.pairOf(key)
    local fa, fb = model.factions[a], model.factions[b]
    local war = model:relation(a, b).warEvent
    local byFaction = model:holdingsByFaction()
    -- Each side's strength, for whether going over is worth it: its stations everywhere and its fleet.
    local function strength(f)
        local s = f.fleet * 0.5 / model.rates.fleetPerStation
        for _, entry in ipairs(byFaction[f.id] or {}) do s = s + entry[2].stations end
        return s
    end
    -- Whether the enemy is within the sub-faction's reach: in a system it holds stations in, or governing
    -- one next to it.
    local function reaches(sub, enemy)
        for _, entry in ipairs(byFaction[sub.id] or {}) do
            local s = entry[1]
            local h = model:holding(s, enemy.id)
            if s.owner == enemy.id or (h and h.stations > 0) then return true end
            for _, id in ipairs(s.links) do
                if model.systems[id].owner == enemy.id then return true end
            end
        end
        return false
    end
    -- Whether `f` is sworn to `sub`, or to one sworn to it, up the chain.
    local function below(f, sub)
        local seen = {}
        while f and f.liege and not seen[f.id] do
            if f.liege == sub.id then return true end
            seen[f.id] = true
            f = model.factions[f.liege]
        end
        return false
    end
    for _, side in ipairs({ { fa, fb }, { fb, fa } }) do
        local liege, enemy = side[1], side[2]
        for _, sub in ipairs(model:subjectsOf(liege)) do
            if sub.alive and sub.id ~= enemy.id and sub.liege == liege.id and not model:atWar(sub.id, enemy.id)
                and not below(enemy, sub) then
                local loyalty = sub.loyalty or 0
                if loyalty >= self.joinAt and reaches(sub, enemy) then
                    self:declare(model, sub, enemy, holdings, 1, war, { sub.ruler })
                    local r = model:relation(sub.id, enemy.id)
                    r.joined = key
                    model:record(model.Kind.Allegiance, { actors = { sub.id, liege.id, enemy.id },
                        figures = { sub.ruler }, outcome = "joined", magnitude = 1, cause = war })
                elseif loyalty < self.defectAt and strength(enemy) > strength(liege) then
                    model:pledge(sub, enemy, 0.6)
                    model:record(model.Kind.Allegiance, { actors = { sub.id, liege.id, enemy.id },
                        figures = { sub.ruler }, outcome = "defected", magnitude = 2, cause = war })
                    self:declare(model, sub, liege, holdings, 2, war, { sub.ruler })
                    model:relation(sub.id, liege.id).joined = key
                    model:relation(sub.id, enemy.id).tension = 0
                end
            end
        end
    end
end

---@param model CivModel
---@param years number
function CivDiplomacyProcess:step(model, years)
    local rates = model.rates
    -- Each faction's systems now, for what a war has cost it.
    local holdings = {}
    for _, s in ipairs(model.systems) do
        if s.owner then holdings[s.owner] = (holdings[s.owner] or 0) + 1 end
    end
    -- Shared borders, by pair of factions: links between systems they control, and systems both hold
    -- stations in.
    local borders = {}
    for _, s in ipairs(model.systems) do
        if s.owner then
            for _, id in ipairs(s.links) do
                local o = model.systems[id]
                if o.owner and o.owner ~= s.owner then
                    local key = model.pairKey(s.owner, o.owner)
                    borders[key] = (borders[key] or 0) + 1
                end
            end
        end
        local list = s.holdings
        for i = 1, #list - 1 do
            if list[i].stations > 0 then
                for j = i + 1, #list do
                    if list[j].stations > 0 then
                        local key = model.pairKey(list[i].faction, list[j].faction)
                        borders[key] = (borders[key] or 0) + self.sharedBorder
                    end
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
    -- Each faction's aggression under its ruler, for this step.
    local aggression = {}
    local function aggressionOf(f)
        local a = aggression[f.id]
        if not a then
            a = model:aggressionOf(f)
            aggression[f.id] = a
        end
        return a
    end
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
            r.war, r.joined = false, nil
            r.lastEvent = model:record(model.Kind.WarEnded, { actors = { fa.alive and fa.id or fb.id, fa.alive and fb.id or fa.id },
                outcome = "gone", magnitude = 2, cause = r.warEvent })
            fa.wars, fb.wars = math.max(0, fa.wars - 1), math.max(0, fb.wars - 1)
            model.activeWars[key] = nil
        elseif not r.war then
            -- Rival rulers carry their grudge into it.
            local ra, rb = model.figures[fa.ruler], model.figures[fb.ruler]
            local grudge = (ra and rb and (ra.rival == rb.id or rb.rival == ra.id)) and 0.3 or 0
            -- A year's tension is `decay · tension + input`; over `years` it decays and builds by the
            -- same law in closed form (`input · (1 - decay^years) / (1 - decay)`), so any steps give
            -- what a year's step gives, and the same tension it settles at.
            local decay = rates.tensionDecay
            local input = count * rates.tensionPerBorder * (aggressionOf(fa) + aggressionOf(fb)) + grudge
            local subject = (fa.liege == fb.id and fa) or (fb.liege == fa.id and fb) or nil
            if subject then input = input * (1 - (subject.loyalty or 0)) end
            local kept = decay ^ years
            r.tension = r.tension * kept + input * (decay < 1 and (1 - kept) / (1 - decay) or years)
            if r.tension >= rates.warAt and model.year - r.treaty > self.treatyYears
                and model.year >= (r.askAt or -math.huge) then
                -- The aggressor first; the war follows from whatever last passed between them.
                local first, second = fa, fb
                if aggressionOf(fb) > aggressionOf(fa) then first, second = fb, fa end
                -- Either leader may start it, or neither will for now.
                local strategy = model:process("strategy")
                if strategy and not strategy:willing(model, first, second, grudge > 0) then
                    first, second = second, first
                    if not strategy:willing(model, first, second, grudge > 0) then
                        r.askAt = model.year + strategy.askYears
                        goto nextPair
                    end
                end
                r.askAt = nil
                local ruler, foe = model.figures[first.ruler], model.figures[second.ruler]
                if ruler and foe then ruler.rival, foe.rival = foe.id, ruler.id end
                local admiral = model:admiralAt(first, 0)
                self:declare(model, first, second, holdings, 2 + count, r.lastEvent, { first.ruler, admiral.id })
                -- A war between a liege and its sub-faction is theirs alone.
                if not subject then self:takeSides(model, key, holdings) end
            end
        else
            r.weariness = r.weariness + rates.wearinessPerYear * years
            -- A side that has lost half its systems or ships sues for peace on the other's terms.
            local function beaten(f)
                local start = r.start and r.start[f.id]
                if not start then return false end
                local systems = holdings[f.id] or 0
                return systems < start.systems * self.sueAt or f.fleet < start.fleet * self.sueAt
            end
            local sued = (fa.alive and beaten(fa) and fa) or (fb.alive and beaten(fb) and fb) or nil
            -- A war joined for another ends with it.
            local over = r.joined and not model.activeWars[r.joined]
            if over then sued = nil end
            if (r.weariness >= rates.peaceAt or sued or over) and fa.alive and fb.alive then
                r.war, r.tension, r.treaty, r.joined = false, 0, model.year, nil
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

return CivDiplomacyProcess
