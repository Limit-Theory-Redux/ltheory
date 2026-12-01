-- Design: doc/script/history.md

---The civilization model's turning points (`CivModel`): a faction reaches a new era when its research
---is enough; a large faction's system far from its capital secedes as a new faction; a faction broke
---for `collapseYears` collapses and its systems fall unowned; plague strikes a system now and then;
---a faction with no systems is gone. Each is written to the chronicle.
---@class CivEventsProcess
local CivEventsProcess = Class("CivEventsProcess", function(self)
    self.name = "events"
end)

---@param model CivModel
---@param years number
function CivEventsProcess:step(model, years)
    local rates, rng = model.rates, model.rng
    local alive, owned = model:territory()
    for _, faction in ipairs(alive) do
        local systems = owned[faction.id]
        if not systems then
            faction.alive = false
            model:note("%s is no more", faction.name)
        else
            if faction.research >= rates.eraResearch * 2 ^ (faction.era - 1) then
                faction.era = faction.era + 1
                model:note("%s enters era %d", faction.name, faction.era)
            end
            if faction.brokeYears >= rates.collapseYears then
                for _, s in ipairs(systems) do s.owner, s.capital = nil, false end
                faction.alive = false
                model:note("%s collapses; its %d systems fall away", faction.name, #systems)
            elseif #systems >= 6 and rng:getUniform() < rates.secessionChance * #systems * years then
                -- The system farthest from its capital breaks away, with its neighbours of the same faction.
                local capital = systems[1]
                for _, s in ipairs(systems) do if s.capital then capital = s break end end
                local far, farD = nil, -1
                for _, s in ipairs(systems) do
                    local d = (s.x - capital.x) ^ 2 + (s.y - capital.y) ^ 2
                    if d > farD then far, farD = s, d end
                end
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
                model:relation(faction.id, rebel.id).tension = rates.warAt * 0.8
                model:note("%s secedes from %s with %d systems", rebel.name, faction.name, taken)
            end
        end
    end
    if rng:getUniform() < rates.plagueChance * #model.systems * years then
        local s = model.systems[rng:getInt(1, #model.systems)]
        if s.pop > 0 then
            s.pop = s.pop * (1 - rates.plagueToll)
            model:note("plague in system %d", s.id)
        end
    end
end

return CivEventsProcess
