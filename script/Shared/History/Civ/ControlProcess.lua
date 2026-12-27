-- Design: doc/script/history.md

---Who controls each system in the civilization model (`CivModel`), from its holdings: the faction that
---stands highest there, its stations and colonies (`CivModel:standing`), once it stands `margin` above
---the one that controls it now (or that one holds no station). A faction that takes a system from an
---enemy takes its colonies there. Each system is tallied here (`CivModel:tally`): its totals, its rival
---and whether it is contested. A system taken from an enemy is a conquest in the chronicle; one that
---passes to another faction in peace (its owner wrecked by a third, or gone) comes under that faction's
---dominance. An owner that loses its capital moves it to its largest system, or, taken by an enemy,
---falls apart `collapseOnCapital` of the time.
---@class CivControlProcess
local CivControlProcess = Class("CivControlProcess", function(self)
    self.name = "control"
    self.margin = 1.1
    self.collapseOnCapital = 0.33
end)

---@param model CivModel
---@param years number
function CivControlProcess:step(model, years)
    for _, s in ipairs(model.systems) do
        model:tally(s)
        local current = s.owner
        local leader, top = nil, 0
        for _, h in ipairs(s.holdings) do
            if h.stations > 0 then
                local w = model:standing(s, h)
                if w > top then leader, top = h, w end
            end
        end
        local own = current and model:holding(s, current)
        local next = current
        if not own or own.stations <= 0 then
            next = leader and leader.faction or nil
        elseif leader and leader.faction ~= current and top > model:standing(s, own) * self.margin then
            next = leader.faction
        end
        if next ~= current then self:change(model, s, current, next) end
    end
end

---The system passes from `from` (nil: no one controlled it) to `to` (nil: no one does now).
---@param model CivModel
---@param s CivSystem
---@param from integer|nil
---@param to integer|nil
function CivControlProcess:change(model, s, from, to)
    local wasCapital = s.capital
    s.owner, s.capital = to, false
    -- A new holder keeps the peace less well at first.
    s.order = (s.order or 0.5) * 0.7
    model:changed()
    model:tally(s)
    local loser = from and model.factions[from]
    if not (loser and loser.alive and to) then return end
    local winner = model.factions[to]
    local event
    if model:atWar(from, to) then
        model:takeColonies(s, from, to)
        local r = model:relation(from, to)
        local admiral = model:admiralAt(winner, s.id)
        event = model:record(model.Kind.Conquest, { actors = { to, from }, figures = { admiral.id }, place = s.id,
            outcome = wasCapital and "capital" or "system", magnitude = 1 + s.stations / 5, cause = r.warEvent })
        local strategy = model:process("strategy")
        if strategy then strategy:strike(model, loser, s.id, to, event) end
    else
        -- A sub-faction that outgrew its liege there rises over it.
        event = model:record(model.Kind.Dominance, { actors = { to, from }, place = s.id, magnitude = 1 + s.stations / 10,
            outcome = winner.liege == from and "rise" or nil, cause = model:relation(from, to).lastEvent })
    end
    if wasCapital then self:capitalLost(model, loser, event, model:atWar(from, to)) end
end

---The loser moves its capital to its largest system, or, when it was taken in a war, falls apart a
---share of the time.
---@param model CivModel
---@param loser CivFaction
---@param cause integer
---@param byForce boolean
function CivControlProcess:capitalLost(model, loser, cause, byForce)
    local best, bestStations
    for _, s in ipairs(model.systems) do
        if s.owner == loser.id then
            local h = model:holding(s, loser.id)
            if h and (not best or h.stations > bestStations) then best, bestStations = s, h.stations end
        end
    end
    if best and not (byForce and model:draw(loser) < self.collapseOnCapital) then
        best.capital = true
        return
    end
    local count = 0
    for _, s in ipairs(model.systems) do if s.owner == loser.id then count = count + 1 end end
    model:collapse(loser, model.Kind.Collapse, { outcome = "capital", magnitude = 1 + count, cause = cause })
end

return CivControlProcess
