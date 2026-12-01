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
end)

---@param model CivModel
---@param years number
function CivDiplomacyProcess:step(model, years)
    local rates = model.rates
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
            r.tension = r.tension * rates.tensionDecay ^ years
                + count * rates.tensionPerBorder * (fa.aggression + fb.aggression) * years
            if r.tension >= rates.warAt and model.year - r.treaty > self.treatyYears then
                r.war, r.weariness = true, 0
                fa.wars, fb.wars = fa.wars + 1, fb.wars + 1
                model.activeWars[key] = true
                -- The aggressor first; the war follows from whatever last passed between them.
                local first, second = fa, fb
                if fb.aggression > fa.aggression then first, second = fb, fa end
                r.warEvent = model:record(model.Kind.WarDeclared, { actors = { first.id, second.id },
                    magnitude = 2 + count, cause = r.lastEvent })
                r.lastEvent = r.warEvent
                fa.lastWar, fb.lastWar = r.warEvent, r.warEvent
            end
        else
            local sa, sb = fa.fleet, fb.fleet
            fa.fleet = math.max(0, sa - sb * rates.battleLoss * years)
            fb.fleet = math.max(0, sb - sa * rates.battleLoss * years)
            local front = fronts[key] or {}
            if sa > sb * rates.conquestRatio and front[fb.id] then
                self:conquer(model, front[fb.id], fa, fb, r.warEvent)
            elseif sb > sa * rates.conquestRatio and front[fa.id] then
                self:conquer(model, front[fa.id], fb, fa, r.warEvent)
            end
            r.weariness = r.weariness + rates.wearinessPerYear * years
            if r.weariness >= rates.peaceAt then
                r.war, r.tension, r.treaty = false, 0, model.year
                fa.wars, fb.wars = fa.wars - 1, fb.wars - 1
                model.activeWars[key] = nil
                r.lastEvent = model:record(model.Kind.Treaty, { actors = { fa.id, fb.id }, outcome = "peace",
                    magnitude = 2, cause = r.warEvent })
            end
        end
    end
end

---@param model CivModel
---@param system CivSystem
---@param winner CivFaction
---@param loser CivFaction
---@param war integer|nil The war's event
function CivDiplomacyProcess:conquer(model, system, winner, loser, war)
    model:record(model.Kind.Conquest, { actors = { winner.id, loser.id }, place = system.id,
        outcome = system.capital and "capital" or "system", magnitude = 1 + system.stations / 5, cause = war })
    system.owner = winner.id
    system.stations = system.stations * 0.8
    system.pop = system.pop * 0.85
    system.capital = false
end

return CivDiplomacyProcess
