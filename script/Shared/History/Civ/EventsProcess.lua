local Ways = require("Shared.History.Ways")
local Why = require("Shared.History.Reasons").Why

-- Design: doc/script/history.md

---The civilization model's turning points (`CivModel`): a faction reaches a new era when its research
---is enough; a large faction's system far from its capital secedes as a new faction, with its
---neighbours; a faction's local branch, its stations in a system it doesn't control and cut off from
---its own (no system next door where it holds any), breaks away as a faction of its own; a faction
---broke for `collapseYears` collapses and its stations fall to no one; plague strikes a system now
---and then; a faction with no stations left is gone. Each is written to the chronicle. A breakaway's
---cradle is the system it broke away in (`CivModel:setCradle`); a fallen faction's stations are left
---as ruins.
---
---Allegiance (`CivModel:pledge`): a large faction charters sub-factions in its own systems, sworn to it.
---A branch that breaks away in another's system swears to that system's governor if it shares its
---origin, or else may stay loyal to the faction it came from; only the rest stand alone. A secession
---stands alone.
---@class CivEventsProcess
local CivEventsProcess = Class("CivEventsProcess", function(self)
    self.name = "events"
    -- A system that broke away doesn't again for this long.
    self.secessionMemory = 200
    -- A cut-off branch's yearly chance to break away, a station, and the fewest stations it takes.
    self.branchChance = 0.002
    self.branchStations = 2
    -- A branch that breaks away with no governor of its origin stays loyal to its own faction this often.
    self.loyalBranch = 0.35
    -- A faction with this many systems charters sub-factions: with this share of its stations in one
    -- of them that holds at least `charterStations` of its own.
    self.charterSystems = 4
    self.charterShare = 0.35
    self.charterStations = 2
end)

---@param model CivModel
---@param years number
function CivEventsProcess:step(model, years)
    local rates = model.rates
    local alive, owned = model:territory()
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(alive) do
        local held = byFaction[faction.id] or {}
        local stations = 0
        for _, entry in ipairs(held) do stations = stations + entry[2].stations end
        local systems = owned[faction.id] or {}
        if stations <= 0 then
            model:collapse(faction, model.Kind.Extinction, { magnitude = 2, cause = faction.lastWar })
        else
            if faction.research >= rates.eraResearch * 2 ^ (faction.era - 1) then
                faction.era = faction.era + 1
                local scientist = model:newFigure(faction, "scientist")
                model:record(model.Kind.Discovery, { actors = { faction.id }, figures = { scientist.id },
                    outcome = "era " .. faction.era, magnitude = 1 + faction.era / 4 })
            end
            if faction.brokeYears >= rates.collapseYears then
                model:collapse(faction, model.Kind.Collapse, { magnitude = 1 + #systems })
            elseif #systems >= 6 and model:happens(faction, "secession", rates.secessionChance * #systems, years) then
                self:secede(model, faction, systems)
            elseif #systems >= self.charterSystems
                and model:happens(faction, "charter", rates.charterChance * #systems, years) then
                self:charter(model, faction, systems)
            else
                self:branchAway(model, faction, held, years)
            end
        end
    end
    -- Each system's chance a year, added up: the whole part strikes, the rest is a draw.
    -- Plagues strike the galaxy at a rate by its systems, a few in a long step.
    local galaxy, span = model.galaxy, years
    while model:happens(galaxy, "plague", rates.plagueChance * #model.systems, span) do
        span = 0
        local s = model.systems[1 + math.floor(model:draw(galaxy) * #model.systems)]
        if s.pop > 0 then
            local toll = s.pop * rates.plagueToll
            for _, h in ipairs(s.holdings) do h.pop = h.pop * (1 - rates.plagueToll) end
            s.freePop = s.freePop * (1 - rates.plagueToll)
            s.pop = s.pop - toll
            model:record(model.Kind.Plague, { actors = s.owner and { s.owner } or {}, place = s.id, magnitude = toll })
        end
    end
end

---A new faction split off `faction`, with `share` of its treasury and fleet, and the tension between
---them; its first ruler is a rebel unless `role` says otherwise. Its founding is recorded by the caller.
---@param model CivModel
---@param faction CivFaction
---@param share number
---@return CivFaction rebel
local function splitOff(model, faction, share, tension, role)
    local rebel = model:found(faction, role)
    rebel.treasury = faction.treasury * share
    faction.treasury = faction.treasury - rebel.treasury
    rebel.fleet = faction.fleet * share
    faction.fleet = faction.fleet - rebel.fleet
    model:relation(faction.id, rebel.id).tension = model.rates.warAt * tension
    return rebel
end

---The system farthest from the capital breaks away, with the faction's neighbouring systems: the
---faction's stations there become the new faction's, and the other factions present stay.
---@param model CivModel
---@param faction CivFaction
---@param systems CivSystem[] The systems it controls
function CivEventsProcess:secede(model, faction, systems)
    local capital = systems[1]
    for _, s in ipairs(systems) do if s.capital then capital = s break end end
    -- The farthest system that hasn't broken away in `secessionMemory` years (one that has is slow to
    -- try again), measured in three dimensions.
    local far, farD = nil, -1
    for _, s in ipairs(systems) do
        local d = (s.x - capital.x) ^ 2 + (s.y - capital.y) ^ 2 + ((s.z or 0) - (capital.z or 0)) ^ 2
        local recent = s.secededAt and model.year - s.secededAt < self.secessionMemory
        if d > farD and not s.capital and not recent then far, farD = s, d end
    end
    if not far then return end
    far.secededAt = model.year
    local taken = { far }
    for _, id in ipairs(Ways.from(far)) do
        local n = model.systems[id]
        if n.owner == faction.id and not n.capital then taken[#taken + 1] = n end
    end
    local rebel = splitOff(model, faction, #taken / #systems, 0.8)
    for _, s in ipairs(taken) do
        local h = model:holding(s, faction.id)
        if h then
            h.faction = rebel.id
            model:takeColonies(s, faction.id, rebel.id)
        end
        s.owner = rebel.id
        s.order = (s.order or 0.5) * 0.6
        model:tally(s)
    end
    model:changed()
    far.capital = true
    model:setCradle(rebel, far)
    -- Under a cautious or a just ruler it may stay on as a vassal: what a lasting empire is made of.
    local ruler = faction.ruler and model.figures[faction.ruler]
    local stays = not Ways.isOpen(model) and (model:hasTrait(ruler, "cautious") or model:hasTrait(ruler, "just"))
        and model:draw(rebel) < Ways.rules(model).vassalChance
    if stays then
        model:pledge(rebel, faction, 0.5 + 0.3 * model:draw(rebel))
        model:relation(faction.id, rebel.id).tension = 0
    end
    rebel.foundingEvent = model:record(model.Kind.Schism, { actors = { rebel.id, faction.id }, place = far.id,
        outcome = stays and "vassal" or nil, figures = { rebel.ruler, faction.ruler }, magnitude = 1 + #taken,
        cause = faction.lastWar, why = Why.Far, whyOf = capital.id })
    model:relation(faction.id, rebel.id).lastEvent = rebel.foundingEvent
end

---A cut-off branch of the faction may break away: its stations in a system another controls, with
---none of its own next door. The branch becomes a faction of its own there.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param years number
function CivEventsProcess:branchAway(model, faction, held, years)
    local total = 0
    for _, entry in ipairs(held) do total = total + entry[2].stations end
    -- The branches that could break away, each at a rate by its stations: one hazard for the faction,
    -- then the branch drawn by its share of the rate.
    local branches, rate = nil, 0
    for _, entry in ipairs(held) do
        local s, h = entry[1], entry[2]
        if s.owner ~= faction.id and h.stations >= self.branchStations and h.stations < total then
            local cutOff = true
            for _, id in ipairs(Ways.from(s)) do
                local n = model:holding(model.systems[id], faction.id)
                if n and n.stations > 0 then cutOff = false break end
            end
            if cutOff then
                branches = branches or {}
                branches[#branches + 1] = entry
                rate = rate + self.branchChance * h.stations
            end
        end
    end
    if not branches or not model:happens(faction, "branch", rate, years) then return end
    local pick, entry = model:draw(faction) * rate, branches[#branches]
    for _, e in ipairs(branches) do
        pick = pick - self.branchChance * e[2].stations
        if pick <= 0 then entry = e break end
    end
    local s, h = entry[1], entry[2]
    local cause = s.owner and model:relation(faction.id, s.owner).lastEvent or nil
    local rebel = splitOff(model, faction, h.stations / total, 0.6)
    h.faction = rebel.id
    model:takeColonies(s, faction.id, rebel.id)
    model:setCradle(rebel, s)
    model:changed()
    model:tally(s)
    -- Founded in another's space: sworn to its governor if they share an origin, else loyal to its own
    -- faction now and then, else on its own.
    local governor = s.owner and model.factions[s.owner]
    local outcome, governorId = "branch", nil
    if governor and governor.alive and governor.id ~= faction.id and model:sameOrigin(rebel, governor) then
        model:pledge(rebel, governor, 0.4 + 0.4 * model:draw(rebel))
        model:relation(governor.id, rebel.id).tension = 0
        outcome, governorId = "sworn", governor.id
    elseif model:draw(rebel) < self.loyalBranch then
        model:pledge(rebel, faction, 0.5 + 0.4 * model:draw(rebel))
        model:relation(faction.id, rebel.id).tension = 0
        outcome = "loyal"
    end
    local actors = { rebel.id, faction.id }
    if governorId then actors[3] = governorId end
    rebel.foundingEvent = model:record(model.Kind.Schism, { actors = actors, place = s.id,
        outcome = outcome, figures = { rebel.ruler, faction.ruler }, magnitude = 1 + h.stations / 5,
        cause = cause, why = Why.CutOff })
    model:relation(faction.id, rebel.id).lastEvent = rebel.foundingEvent
end

---The faction charters a sub-faction in one of its own systems away from its capital, the one where it
---holds the most stations: `charterShare` of them become the new faction's, sworn to it.
---@param model CivModel
---@param faction CivFaction
---@param systems CivSystem[] The systems it controls
function CivEventsProcess:charter(model, faction, systems)
    -- A system with a sub-faction of its already isn't chartered again.
    local chartered = {}
    for _, sub in ipairs(model:subjectsOf(faction)) do
        if sub.cradle then chartered[sub.cradle] = true end
    end
    local best, bestH = nil, nil
    for _, s in ipairs(systems) do
        local h = model:holding(s, faction.id)
        if not s.capital and not chartered[s.id] and h and h.stations >= self.charterStations
            and (not bestH or h.stations > bestH.stations) then
            best, bestH = s, h
        end
    end
    if not best then return end
    -- A little of its treasury, none of its fleet: its founder is the faction's, no rebel.
    local sub = splitOff(model, faction, 0.05, 0, "founder")
    faction.fleet, sub.fleet = faction.fleet + sub.fleet, 0
    model:shift(best, bestH, sub.id, self.charterShare, 1)
    model:relation(faction.id, sub.id).tension = 0
    model:setCradle(sub, best)
    model:pledge(sub, faction, 0.7 + 0.3 * model:draw(sub))
    model:tally(best)
    sub.foundingEvent = model:record(model.Kind.Charter, { actors = { sub.id, faction.id }, place = best.id,
        figures = { sub.ruler, faction.ruler }, magnitude = 1 + bestH.stations / 10 })
    model:relation(faction.id, sub.id).lastEvent = sub.foundingEvent
end

-- Interpreted on ARM64 on purpose: LuaJIT's ARM64 backend compiled `step` (with `branchAway` inlined) into an
-- invalid instruction (SIGILL, #777). A station count is a whole number in one holding and a fraction in another;
-- on ARM64 LuaJIT keeps those apart (dual-number mode) and loads them as `int` and `num`. In the unrolled loop its
-- load forwarding (`fwd_ahload`) handed an int load to a float add without a conversion. x86-64 has only one
-- number type, so it compiles both as usual. Both run once a year per faction.
local jit = require("jit")
if jit.arch == "arm64" then
    jit.off(CivEventsProcess.step)
    jit.off(CivEventsProcess.branchAway)
end

return CivEventsProcess
