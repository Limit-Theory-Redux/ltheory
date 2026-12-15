-- Design: doc/script/history.md

---The civilization model's diplomacy (`CivModel`): tension between two factions grows with the
---borders they share (links between their systems, and more for each system both are in) and their
---aggression, and decays; past `warAt` they go to war (unless a treaty still holds). The fighting is
---the systems': fleets move to the fronts (`DeploymentProcess`) and battle where both are present
---(`ConflictProcess`). Here, weariness grows each war year until a treaty ends it, for a few decades,
---and a side that has lost `sueAt` of the systems or ships it went to war with sues for peace.
---A liege and its sub-faction share space by design: their borders build tension only as far as the
---sub-faction is disloyal, and a war between them ends its allegiance.
---@class CivDiplomacyProcess
local CivDiplomacyProcess = Class("CivDiplomacyProcess", function(self)
    self.name = "diplomacy"
    self.treatyYears = 30
    -- A side that has lost this share of the systems or ships it went to war with sues for peace.
    self.sueAt = 0.5
    -- A system both are in counts as this many border links.
    self.sharedBorder = 2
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
            r.war = false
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
            if r.tension >= rates.warAt and model.year - r.treaty > self.treatyYears then
                r.war, r.weariness = true, 0
                -- What each side goes to war with, for what it loses.
                r.start = { [fa.id] = { systems = holdings[fa.id] or 0, fleet = fa.fleet },
                    [fb.id] = { systems = holdings[fb.id] or 0, fleet = fb.fleet } }
                fa.wars, fb.wars = fa.wars + 1, fb.wars + 1
                model.activeWars[key] = true
                -- The aggressor first; the war follows from whatever last passed between them.
                local first, second = fa, fb
                if aggressionOf(fb) > aggressionOf(fa) then first, second = fb, fa end
                local ruler, foe = model.figures[first.ruler], model.figures[second.ruler]
                if ruler and foe then ruler.rival, foe.rival = foe.id, ruler.id end
                local admiral = model:figureFor(first, "admiral")
                r.warEvent = model:record(model.Kind.WarDeclared, { actors = { first.id, second.id },
                    figures = { first.ruler, admiral.id }, magnitude = 2 + count, cause = r.lastEvent })
                r.lastEvent = r.warEvent
                fa.lastWar, fb.lastWar = r.warEvent, r.warEvent
                -- A sub-faction at war with its liege is sworn to it no more.
                if subject then model:pledge(subject, nil) end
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

return CivDiplomacyProcess
