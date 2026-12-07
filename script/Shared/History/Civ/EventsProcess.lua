-- Design: doc/script/history.md

---The civilization model's turning points (`CivModel`): a faction reaches a new era when its research
---is enough; a large faction's system far from its capital secedes as a new faction; a faction broke
---for `collapseYears` collapses and its systems fall unowned; plague strikes a system now and then;
---a faction with no systems is gone. Each is written to the chronicle.
---@class CivEventsProcess
local CivEventsProcess = Class("CivEventsProcess", function(self)
    self.name = "events"
    -- A system that broke away doesn't again for this long.
    self.secessionMemory = 200
end)

---@param model CivModel
---@param years number
function CivEventsProcess:step(model, years)
    local rates, rng = model.rates, model.rng
    local alive, owned = model:territory()
    for _, faction in ipairs(alive) do
        local systems = owned[faction.id]
        if not systems then
            model:fall(faction)
            local ruler = model.figures[faction.ruler]
            model:record(model.Kind.Extinction, { actors = { faction.id }, figures = ruler and not ruler.died and { ruler.id } or {},
                magnitude = 2, cause = faction.lastWar })
            if ruler then model:retire(ruler, "fell with " .. faction.name) end
        else
            if faction.research >= rates.eraResearch * 2 ^ (faction.era - 1) then
                faction.era = faction.era + 1
                local scientist = model:newFigure(faction, "scientist")
                model:record(model.Kind.Discovery, { actors = { faction.id }, figures = { scientist.id },
                    outcome = "era " .. faction.era, magnitude = 1 + faction.era / 4 })
            end
            if faction.brokeYears >= rates.collapseYears then
                for _, s in ipairs(systems) do s.owner, s.capital = nil, false end
                model:fall(faction)
                local ruler = model.figures[faction.ruler]
                model:record(model.Kind.Collapse, { actors = { faction.id }, figures = ruler and not ruler.died and { ruler.id } or {},
                    magnitude = 1 + #systems })
                if ruler then model:retire(ruler, "fell with " .. faction.name) end
            elseif #systems >= 6 and rng:getUniform() < rates.secessionChance * #systems * years then
                -- The system farthest from its capital breaks away, with its neighbours of the same faction.
                local capital = systems[1]
                for _, s in ipairs(systems) do if s.capital then capital = s break end end
                -- The farthest system that hasn't broken away in `secessionMemory` years (one that has is
                -- slow to try again), measured in three dimensions.
                local far, farD = nil, -1
                for _, s in ipairs(systems) do
                    local d = (s.x - capital.x) ^ 2 + (s.y - capital.y) ^ 2 + ((s.z or 0) - (capital.z or 0)) ^ 2
                    local recent = s.secededAt and model.year - s.secededAt < self.secessionMemory
                    if d > farD and not s.capital and not recent then far, farD = s, d end
                end
                if not far then goto nextFaction end
                far.secededAt = model.year
                local rebel = model:found(faction)
                far.owner, far.capital = rebel.id, true
                local taken = 1
                for _, id in ipairs(far.links) do
                    local n = model.systems[id]
                    if n.owner == faction.id and not n.capital then n.owner = rebel.id taken = taken + 1 end
                end
                rebel.treasury = faction.treasury * taken / #systems
                faction.treasury = faction.treasury - rebel.treasury
                rebel.fleet = faction.fleet * taken / #systems
                faction.fleet = faction.fleet - rebel.fleet
                local relation = model:relation(faction.id, rebel.id)
                relation.tension = rates.warAt * 0.8
                rebel.foundingEvent = model:record(model.Kind.Schism, { actors = { rebel.id, faction.id }, place = far.id,
                    figures = { rebel.ruler, faction.ruler }, magnitude = 1 + taken, cause = faction.lastWar })
                relation.lastEvent = rebel.foundingEvent
            end
        end
        ::nextFaction::
    end
    -- Each system's chance a year, added up: the whole part strikes, the rest is a draw.
    local expected = rates.plagueChance * #model.systems * years
    local strikes = math.floor(expected)
    if rng:getUniform() < expected - strikes then strikes = strikes + 1 end
    for _ = 1, strikes do
        local s = model.systems[rng:getInt(1, #model.systems)]
        if s.pop > 0 then
            local toll = s.pop * rates.plagueToll
            s.pop = s.pop - toll
            model:record(model.Kind.Plague, { actors = s.owner and { s.owner } or {}, place = s.id, magnitude = toll })
        end
    end
end

return CivEventsProcess
