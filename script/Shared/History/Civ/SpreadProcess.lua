local Needs = require("Shared.History.Needs")
local Order = require("Shared.History.Civ.OrderProcess")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/history.md ("Ways")

---How civilization spreads where ways have to be opened (`Shared/History/Ways`, the ruleset `StandardSpread`); under
---the open rule it does nothing, and `CivInvestmentProcess` settles neighbours.
---
--- - **The frontier fund.** A realm puts a share of its tax aside for new systems, and spends it on nothing else.
--- - **A new system** costs a voyage, an outpost and a gate at both ends, times how hard it is (`Ways.difficulty`).
---   A people builds gates from its second era on, and dares harder ways with each era. Over a way that works, a
---   stable wormhole's among them, it needs only the outpost; a derelict gate only has to be mended.
--- - **New gates** between settled systems, its own or a neighbour's at peace, once they are the easier work.
---   Pirate realms build none: they live on the ways of others.
--- - **Far colonies**, behind a hard way, govern themselves: realms sworn to who founded them.
--- - **Finds.** A stable wormhole in or next to a realm's systems may teach it, once, how gates are made.
--- - **Openings.** Now and then an unstable wormhole opens in a realm's systems for a while. It teaches the realm as a
---   find does, or it falls shut behind settlers who went through, and they are a people of their own from then on.
--- - **Derelict gates.** A gate whose systems no one holds any more at either end falls silent.
---@class CivSpreadProcess
local CivSpreadProcess = Class("CivSpreadProcess", function(self)
    self.name = "spread"
    -- A realm looks for its next work this often, years: a system next door may have become easier.
    self.lookEvery = 10
end)

---@class SpreadWork
---@field way integer Its index in `CivModel.ways`
---@field system integer Where it leads
---@field hard number
---@field cost number Credits
---@field settles boolean Whether it settles the system; else it only opens the way

---What a work costs: `parts` stations' worth at a difficulty.
local function costOf(model, parts, hard)
    return parts * hard * model.rates.stationCost
end

---The easiest work a faction could do next, or nil: a free system next to one it holds stations in, or a way to a
---settled one that has no gates yet. What promises a system what the faction is short of looks easier.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param stretch number|nil How far beyond what its era dares it looks (1 without)
---@return SpreadWork|nil
function CivSpreadProcess:best(model, faction, held, stretch)
    local rules, investment = Ways.rules(model), model:process("investment")
    local reach = Ways.reachOf(model, faction) * (stretch or 1)
    local builds = faction.era >= rules.gateEra and not Order.isFreehold(faction)
    local ease = model:fromOrigin(faction, model.Origin.Hardy) and investment and investment.hardyDifficulty or 1
    local best, bestLooks
    local function consider(way, system, hard, parts, looks, settles)
        if not best or looks < bestLooks or (looks == bestLooks and way < best.way) then
            best = { way = way, system = system.id, hard = hard, cost = costOf(model, parts, hard), settles = settles }
            bestLooks = looks
        end
    end
    for _, entry in ipairs(held) do
        local s = entry[1]
        if entry[2].stations > 0 and s.ways then
            for i, index in ipairs(s.ways) do
                local way, n = model.ways[index], model.systems[s.links[i]]
                local works = Ways.works(way.state)
                local gates = works and 0 or rules.gates * (way.state == "derelict" and rules.repair or 1)
                if works or builds then
                    if not n.owner and #n.holdings == 0 then
                        local hard = Ways.difficulty(model, way, n) * ease
                        if hard <= reach then
                            local voyage = way.state == "none" and rules.voyage or 0
                            local promise = (investment and investment.needSettles or 0) * Needs.promise(faction, n)
                            consider(index, n, hard, rules.outpost + voyage + gates, hard / (1 + promise), true)
                        end
                    elseif not works and n.owner and not model:atWar(faction.id, n.owner)
                        and not Order.isFreehold(model.factions[n.owner]) then
                        local hard = way.hard * model.settleDifficulty
                        if hard <= reach then consider(index, n, hard, gates, hard * rules.linkPatience, false) end
                    end
                end
            end
        end
    end
    return best
end

---Does a work: opens its way and settles the system it leads to.
---@param model CivModel
---@param faction CivFaction
---@param work SpreadWork
---@return CivFaction settler Who holds the system now
function CivSpreadProcess:carryOut(model, faction, work)
    local way, system = model.ways[work.way], model.systems[work.system]
    if not Ways.works(way.state) then Ways.open(model, work.way, model.year, faction.id) end
    if not work.settles then return faction end
    if work.hard <= Ways.rules(model).farAway then
        model:settle(system, faction, 1)
        model:record(model.Kind.Colony, { actors = { faction.id }, place = system.id, magnitude = 1 })
        return faction
    end
    local realm = model:found(faction, "founder")
    realm.treasury = model.rates.stationCost
    model:settle(system, realm, 1)
    system.capital = true
    model:setCradle(realm, system)
    model:pledge(realm, faction, 0.7 + 0.3 * model:draw(realm))
    realm.foundingEvent = model:record(model.Kind.Charter, { actors = { realm.id, faction.id }, place = system.id,
        outcome = "far", figures = { realm.ruler, faction.ruler }, magnitude = 1.5 })
    model:relation(faction.id, realm.id).lastEvent = realm.foundingEvent
    return realm
end

---What the stable wormholes near a faction teach it. Each once.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param years number
function CivSpreadProcess:finds(model, faction, held, years)
    if #self.wormholes == 0 then return end
    local near = {}
    for _, entry in ipairs(held) do
        if entry[2].stations > 0 then
            near[entry[1].id] = true
            for _, id in ipairs(entry[1].open or entry[1].links) do near[id] = true end
        end
    end
    local rules = Ways.rules(model)
    for _, index in ipairs(self.wormholes) do
        local way = model.ways[index]
        local known = faction.finds and faction.finds.of[index]
        if not known and (near[way.a] or near[way.b])
            and model:happens(faction, "find" .. index, rules.findChance, years) then
            self:find(model, faction, 1, near[way.a] and way.a or way.b, index)
        end
    end
end

---A faction learns from a wormhole: research toward its next era, each find worth half the one before.
---@param model CivModel
---@param faction CivFaction
---@param worth number Against a stable wormhole's
---@param place integer|nil Where it was seen
---@param index integer|nil The stable wormhole's way
function CivSpreadProcess:find(model, faction, worth, place, index)
    local rules = Ways.rules(model)
    local finds = faction.finds or { count = 0, of = {} }
    faction.finds = finds
    if index then finds.of[index] = true end
    local next = model.rates.eraResearch * 2 ^ (faction.era - 1)
    faction.research = faction.research
        + next * (rules.findWorth or 0.3) * worth * (rules.findNext or 0.5) ^ finds.count
    finds.count = finds.count + 1
    model:record(model.Kind.Discovery, { actors = { faction.id }, figures = { faction.ruler }, place = place,
        outcome = "wormhole", magnitude = 1 })
end

---The empty system of another cluster an opening in `from` leads settlers to: one picked from those `openingJumps`
---links away; nil without one.
---@param model CivModel
---@param faction CivFaction
---@param from CivSystem
---@return CivSystem|nil
local function beyond(model, faction, from)
    local range = Ways.rules(model).openingJumps
    local jumps, queue, head, list = { [from.id] = 0 }, { from.id }, 1, {}
    while queue[head] do
        local s = model.systems[queue[head]]
        head = head + 1
        local n = jumps[s.id]
        if n >= range[1] and s.cluster ~= from.cluster and not s.owner and #s.holdings == 0 then list[#list + 1] = s end
        for _, id in ipairs(n < range[2] and s.links or {}) do
            if not jumps[id] then
                jumps[id] = n + 1
                queue[#queue + 1] = id
            end
        end
    end
    return #list > 0 and list[math.floor(model:draw(faction) * #list) + 1] or nil
end

---The unstable wormholes that open in a faction's systems, for a while.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
---@param years number
function CivSpreadProcess:openings(model, faction, held, years)
    local rules = Ways.rules(model)
    if not rules.openingChance or #held == 0
        or not model:happens(faction, "opening", rules.openingChance * #held, years) then return end
    local place = held[math.floor(model:draw(faction) * #held) + 1][1]
    if model:draw(faction) < rules.openingLost and faction.era >= rules.gateEra then
        local system = beyond(model, faction, place)
        if not system then return end
        local realm = model:found(faction, "founder")
        realm.treasury = model.rates.stationCost
        model:settle(system, realm, 1)
        system.capital = true
        model:setCradle(realm, system)
        realm.foundingEvent = model:record(model.Kind.Charter, { actors = { realm.id, faction.id }, place = system.id,
            outcome = "cutOff", figures = { realm.ruler, faction.ruler }, magnitude = 2 })
    elseif model:draw(faction) < rules.openingFind then
        self:find(model, faction, rules.openingWorth, place.id)
    end
end

---Lets the gates no one holds at either end fall silent.
---@param model CivModel
function CivSpreadProcess:abandon(model)
    for index, way in ipairs(model.ways) do
        if way.state == "active" and way.kind ~= "stable" and not way.mended
            and not model.systems[way.a].owner and not model.systems[way.b].owner then
            Ways.set(model, index, "derelict")
        end
    end
end

---@param model CivModel
---@param years number
function CivSpreadProcess:step(model, years)
    if Ways.isOpen(model) or not model.ways then return end
    local rules = Ways.rules(model)
    if not self.wormholes then
        self.wormholes = {}
        for index, way in ipairs(model.ways) do
            if way.kind == "stable" then self.wormholes[#self.wormholes + 1] = index end
        end
    end
    if self.abandonedAt ~= model.version then
        self:abandon(model)
        self.abandonedAt = model.version
    end
    local alive = model:territory()
    local byFaction = model:holdingsByFaction()
    for _, faction in ipairs(alive) do
        local held = byFaction[faction.id] or {}
        local stations = 0
        for _, entry in ipairs(held) do stations = stations + entry[2].stations end
        local tax = stations * model.rates.stationTax
        local fund = faction.frontier or 0
        local share = math.min(math.max(0, faction.treasury), tax * rules.fund * years,
            math.max(0, tax * rules.fund * rules.fundYears - fund))
        faction.treasury, fund = faction.treasury - share, fund + share
        faction.frontier = fund
        self:finds(model, faction, held, years)
        self:openings(model, faction, held, years)
        -- The next work is looked for now and then, and again once there is enough for it.
        local work = faction.work
        if (not work or fund >= work.cost) and model.year >= (faction.lookAt or 0) or (work and fund >= work.cost) then
            work = self:best(model, faction, held)
            faction.work = work
            faction.lookAt = model.year + self.lookEvery
            if work and fund >= work.cost then
                faction.frontier = fund - work.cost
                self:carryOut(model, faction, work)
                faction.work, faction.lookAt = nil, model.year
            end
        end
    end
end

---Makes sure a game starts in a living region: the start system and at least `startSystems` in all, joined by ways that
---work. Where the history left less, the easiest ways there are opened and what lies on them settled.
---@param model CivModel
---@param start integer
function CivSpreadProcess:liveliness(model, start)
    if Ways.isOpen(model) or not model.ways or not model.systems[start] then return end
    local wanted = math.min(Ways.rules(model).startSystems, #model.systems)
    for _ = 1, #model.systems do
        local region = Ways.region(model, start)
        if #region >= wanted then return end
        local inside = {}
        for _, id in ipairs(#region > 0 and region or { start }) do inside[id] = true end
        -- The easiest way on from the region (from the start itself while no one holds it), to a held system if one
        -- can be reached at all: the least summed difficulty from the region out.
        local cost, prev, done = {}, {}, {}
        for id in pairs(inside) do cost[id] = 0 end
        local goal
        while not goal do
            local at, least = nil, math.huge
            for _, s in ipairs(model.systems) do
                if cost[s.id] and not done[s.id] and cost[s.id] < least then at, least = s, cost[s.id] end
            end
            if not at then break end
            done[at.id] = true
            if at.owner and not inside[at.id] then goal = at.id break end
            for i, id in ipairs(at.links) do
                local way = model.ways[at.ways[i]]
                local c = least + (Ways.works(way.state) and 0.01 or way.hard)
                if not cost[id] or c < cost[id] then cost[id], prev[id] = c, at.id end
            end
        end
        if not goal then
            -- No one lives anywhere it leads: the region's own realm settles its easiest neighbour.
            for _, s in ipairs(model.systems) do
                if prev[s.id] and inside[prev[s.id]] and (not goal or cost[s.id] < cost[goal]) then goal = s.id end
            end
            if not goal then return end
        end
        local owner = model.factions[model.systems[goal].owner or model.systems[start].owner or 0]
        if not owner then return end
        local id = goal
        while id do
            local s = model.systems[id]
            if not s.owner then
                model:settle(s, owner, 1)
                model:record(model.Kind.Colony, { actors = { owner.id }, place = s.id, magnitude = 1 })
            end
            local before = prev[id]
            local index = before and Ways.between(model, s, before)
            if before and not model.systems[before].owner then
                model:settle(model.systems[before], owner, 1)
                model:record(model.Kind.Colony, { actors = { owner.id }, place = before, magnitude = 1 })
            end
            if index and not Ways.works(model.ways[index].state) then Ways.open(model, index, model.year, owner.id) end
            id = before
        end
    end
end

return CivSpreadProcess
