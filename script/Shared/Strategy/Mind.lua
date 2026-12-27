local CivModel = require("Shared.History.CivModel")
local LiveLegends = require("Shared.History.LiveLegends")
local LiveEntries = require("Shared.History.LiveEntries")
local Order = require("Shared.History.Civ.OrderProcess")
local HomeFleets = require("Shared.History.HomeFleets")
local Needs = require("Shared.History.Needs")
local ConvoyChoice = require("Shared.Strategy.ConvoyChoice")
local PlayerParty = require("Shared.Diplomacy.PlayerParty")

-- Design: doc/script/strategy.md

---The history's side of the live link (`Modules/Strategy`): plain data in, plain data out, no
---entities, so it can run on a worker as the history does. A tick:
--- 1. **restrict**: the live system's facts go into the model: its factions' stations and ships there
---    are the model's holdings there (the live game is the authority on what exists where it runs),
---    ships and stations destroyed raise tension and weariness between their factions, trade earns the
---    treasuries their tax, raids, crimes and cleared raiders move the system's order and piracy,
---    battles, lost stations and the player's deeds go into the chronicle, and the leaders of those
---    concerned hear of it (`CivStrategyProcess:news`); how short the live system's stations are of each
---    good sets its prices in the history's market (`restrictMarket`), and ships lost to pirates its piracy;
--- 2. **step**: every process steps by the tick's years (the history steps alike at any size:
---    doc/script/history.md, "At any step");
--- 3. **lift**: what the tick decided for the live system becomes decisions for the live game (a
---    station or ships to build, once the growth carried comes to a whole one; a raid, a war or a
---    peace; the trade convoys its leaders want sent), and the live system's holdings are put back as
---    they were: the model changes a live system only through the live game.
---@class StrategyMind
local Mind = {}

---@class StrategyLiveFaction
---@field faction integer The history's faction id
---@field stations integer Its live stations in the system
---@field ships integer Its live ships there, in solo hulls, without its home fleet
---@field home table<string, integer>|nil The live ships of its home fleet, by kind; nil when none is in the scene
---@field heldStations number What it held there in the history when the system was seeded
---@field heldFleet number Without its home fleet, as `seededShips`
---@field seededStations integer The live stations and ships it was seeded with
---@field seededShips integer
---@field shipWorth number|nil History ships a live one stands for, where it was seeded with none

---@class StrategySnapshot
---@field system integer|nil The live system's history id, nil when none is
---@field live StrategyLiveFaction[] In faction order
---@field market table<integer, number>|nil How well stocked the live system is with each good (`LiveMarket.fills`)
---@field routes integer[]|nil The systems the live system's working gates lead to
---@field signals table The folded signals (`StrategySignals:fold`)
---@field years number The model years the tick covers
---@field who string|nil How the chronicle names the player
---@field played number|nil Seconds of play so far, for what the tick writes
---@field lossAt table<integer, number[]>|nil Where each faction lost most of its ships there (`LiveLegends.mark`)
---@field player PlayerFacts|nil What the player and their faction are now
---@field lossReach number|nil How far apart ships are lost in one place

---@class StrategyDecision
---@field kind string "expand", "fleet", "raid", "war", "peace" or "convoy"
---@field faction integer
---@field from integer|nil The system a convoy sets off from, and the one it trades with (`to`)
---@field to integer|nil
---@field target integer|nil The other faction (a raid's victim, a war's or peace's other side)
---@field count integer|nil Stations or ships
---@field good integer|nil What a station or a convoy is wanted for (`CivMarketProcess.Goods`): for a station, the
---good its faction is shortest of
---@field year integer The model year it was made in
---@field reason string

---History stations a live station stands for, for a live faction.
---@param f StrategyLiveFaction
---@return number
function Mind.stationRatio(f)
    if (f.seededStations or 0) > 0 and (f.heldStations or 0) > 0 then return f.heldStations / f.seededStations end
    return 1
end

---History ships a live ship stands for; one of a home fleet is itself.
---@param f StrategyLiveFaction
---@return number
function Mind.shipRatio(f)
    if (f.seededShips or 0) > 0 and (f.heldFleet or 0) > 0 then return f.heldFleet / f.seededShips end
    return f.shipWorth or 1
end

---@param model CivModel
---@param s StrategySnapshot
local function restrictHoldings(model, s)
    local system = s.system and model.systems[s.system]
    if not system then return end
    for _, f in ipairs(s.live) do
        local h = model:hold(system, f.faction)
        if h then
            h.stations = f.stations * Mind.stationRatio(f)
            h.fleet = f.ships * Mind.shipRatio(f)
            if f.home then
                if h.home then h.home.ships = f.home end
                h.fleet = h.fleet + HomeFleets.worth(f.home)
            end
        end
    end
    model:tally(system)
    model:changed()
end

-- A good this much of what its stations keep is as good as none.
local LEAST_FILL = 0.05

---The live system's prices in the history's market: what they were when the system was first measured, moved as its
---stock of each good has since. Its stations never hold all they would like to, so it is the change that tells. A
---good that runs shorter than it has been so far strains the relations of the factions living there with their
---neighbours who have it to spare.
---@param model CivModel
---@param s StrategySnapshot
---@param cfg table `StrategyConfig`
---@param state { market: table|nil }
local function restrictMarket(model, s, cfg, state)
    local market = model:process("market")
    if not market or not s.market or not s.system or not model.systems[s.system] then return end
    local m = market:ensure(model)
    local goods = market.Goods
    local base = (s.system - 1) * #goods
    local seen = state.market
    if not seen or seen.system ~= s.system then
        seen = { system = s.system, price = {}, fill = {}, lack = {} }
        state.market = seen
    end
    for g = 1, #goods do
        local fill = s.market[g]
        if fill then
            fill = math.max(LEAST_FILL, fill)
            if not seen.fill[g] or seen.fill[g] == 0 then
                seen.price[g], seen.fill[g] = m.price[base + g], fill
                seen.lack[g] = Needs.lack(m.price[base + g], goods[g].base)
            end
            market:setPrice(model, s.system, g, seen.price[g] * market.answer(fill / seen.fill[g]))
            local lack = Needs.lack(m.price[base + g], goods[g].base)
            if lack > seen.lack[g] then
                Mind.strain(model, s, g, (lack - seen.lack[g]) * cfg.tensionPerShortage)
                seen.lack[g] = lack
            end
        else
            -- A list without holes: a save keeps it as one.
            seen.price[g], seen.fill[g], seen.lack[g] = seen.price[g] or 0, seen.fill[g] or 0, seen.lack[g] or 0
        end
    end
end

---A shortage of a good strains what the live system's factions have to those next door who make more of it than
---they use, by how much they have to spare.
---@param model CivModel
---@param s StrategySnapshot
---@param g integer
---@param strain number
function Mind.strain(model, s, g, strain)
    local m, n = model.market, #model:process("market").Goods
    local system = model.systems[s.system]
    local spare = {}
    for _, id in ipairs(system.links) do
        local owner = model.systems[id].owner
        local i = (id - 1) * n + g
        if owner and m.made[i] > m.used[i] then
            spare[owner] = math.max(spare[owner] or 0, (m.made[i] - m.used[i]) / m.made[i])
        end
    end
    for _, f in ipairs(s.live) do
        for owner, share in pairs(spare) do
            if owner ~= f.faction and f.stations > 0 then
                local rel = model:relation(f.faction, owner)
                rel.tension = math.min(1, rel.tension + strain * share)
            end
        end
    end
end

---Walks a folded signal's entries: `fn(a, b, c, count, value)`.
local function each(signals, id, fn)
    local w = signals[id]
    if not w then return end
    local unpack = require("Shared.Strategy.Signals").unpack
    for i, key in ipairs(w.keys) do
        local a, b, c = unpack(key)
        fn(a, b, c, w.counts[i], w.values[i])
    end
end

---Folds the live system's law into its order and piracy: raids and crimes pull order down, and raids that
---pay draw more raiders; raiders destroyed do the reverse. In a pirate realm's own space its raiders are
---its peace, so killing them brings no order. Each fact closes a share of the gap, so many of them never
---pass the ends.
---@param model CivModel
---@param signals table
---@param cfg table `StrategyConfig`
local function restrictLaw(model, signals, cfg)
    -- `x` moved toward `goal` by `share` of the gap, `times` over.
    local function toward(x, goal, share, times)
        return goal + (x - goal) * (1 - share) ^ times
    end
    each(signals, "law.raid", function(_, system, _, count)
        local s = model.systems[system]
        if not s then return end
        Order.ensure(s)
        s.order, s.piracy = toward(s.order, 0, cfg.raidOrder, count), toward(s.piracy, 1, cfg.raidPiracy, count)
    end)
    each(signals, "law.offence", function(_, system, _, count)
        local s = model.systems[system]
        if not s then return end
        Order.ensure(s)
        s.order = toward(s.order, 0, cfg.offenceOrder, count)
    end)
    each(signals, "law.cleared", function(_, system, _, _, worth)
        local s = model.systems[system]
        if not s then return end
        Order.ensure(s)
        s.piracy = toward(s.piracy, 0, cfg.clearedPiracy, worth)
        if not Order.isFreehold(s.owner and model.factions[s.owner]) then
            s.order = toward(s.order, 1, cfg.clearedOrder, worth)
        end
    end)
end

---@param model CivModel
---@param s StrategySnapshot
---@param cfg table `StrategyConfig`
local function restrictFacts(model, s, cfg)
    local signals = s.signals or {}
    local known = function(id) return id > 0 and model.factions[id] ~= nil end
    local lossAt = s.lossAt or {}
    -- Losses between pairs, summed by pair and system for the chronicle's battles.
    local battles, order = {}, {}
    local strategy = model:process("strategy")
    each(signals, "combat.shipLost", function(victim, killer, system, count)
        if strategy then strategy:news(model, victim, killer, system, count) end
        if known(victim) and known(killer) and victim ~= killer then
            local rel = model:relation(victim, killer)
            rel.tension = math.min(1, rel.tension + count * cfg.tensionPerLoss)
            if rel.war then rel.weariness = (rel.weariness or 0) + count * cfg.wearinessPerLoss end
            local a, b = math.min(victim, killer), math.max(victim, killer)
            local key = (a * 65536 + b) * 65536 + system
            if not battles[key] then
                battles[key] = { a = a, b = b, system = system, lost = 0, of = { [a] = 0, [b] = 0 } }
                order[#order + 1] = key
            end
            battles[key].lost = battles[key].lost + count
            battles[key].of[victim] = battles[key].of[victim] + count
        end
    end)
    table.sort(order)
    for _, key in ipairs(order) do
        local b = battles[key]
        if model.systems[b.system] then
            local fight = { system = b.system, sides = { b.a, b.b }, lost = { b.of[b.a], b.of[b.b] } }
            LiveLegends.fought(model, { system = b.system, sides = fight.sides, lost = fight.lost,
                event = LiveEntries.battle(model, fight, cfg.battleLosses, s.played),
                at = lossAt[b.of[b.b] > b.of[b.a] and b.b or b.a], reach = s.lossReach })
        end
    end
    each(signals, "combat.stationLost", function(victim, killer, system, count)
        if strategy then strategy:news(model, victim, killer, system, 0, count) end
        if not known(victim) or not model.systems[system] then return end
        if known(killer) and killer ~= victim then
            local rel = model:relation(victim, killer)
            rel.tension = math.min(1, rel.tension + count * cfg.tensionPerStation)
        end
        LiveEntries.add(model, CivModel.Kind.StationLost,
            { actors = { victim, known(killer) and killer or nil }, place = system, magnitude = count },
            { played = s.played })
    end)
    -- Ships lost to enemies are gone from their faction's fleet, wherever it goes next (what a ship meets in
    -- peace is the model's own attrition).
    local ratios = {}
    for _, f in ipairs(s.live) do ratios[f.faction] = Mind.shipRatio(f) end
    each(signals, "war.shipLost", function(victim, _, _, _, hulls)
        local faction = known(victim) and model.factions[victim]
        if faction then faction.fleet = math.max(0, faction.fleet - hulls * (ratios[victim] or 1)) end
    end)
    each(signals, "war.homeShipLost", function(victim, _, _, _, hulls)
        local faction = known(victim) and model.factions[victim]
        if faction then faction.fleet = math.max(0, faction.fleet - hulls) end
    end)
    -- The player: their deeds in the chronicle, and what each faction thinks of them.
    local player = model.player or { standing = {} }
    model.player = player
    each(signals, "player.shipKill", function(victim, system, _, count)
        if not known(victim) or not model.systems[system] then return end
        player.standing[victim] = math.max(-1, (player.standing[victim] or 0) - 0.05 * count)
        local on = LiveLegends.underWay(model, { system = system, sides = { victim }, player = true }) ~= nil
        local event = LiveEntries.add(model, CivModel.Kind.Deed,
            { actors = { victim }, place = system, magnitude = count, who = s.who }, { played = s.played, on = on })
        LiveLegends.fought(model, { system = system, event = event, sides = { victim }, lost = { count },
            player = true, who = s.who, at = lossAt[victim], reach = s.lossReach })
    end)
    LiveLegends.endTick(model)
    each(signals, "player.stationBuilt", function(realm, system, _, count)
        for _ = 1, model.systems[system] and count or 0 do
            model:record(CivModel.Kind.Deed, { actors = { known(realm) and realm or nil }, place = system,
                outcome = "built", who = s.who })
        end
    end)
    each(signals, "player.stationLost", function(killer, system, _, count)
        for _ = 1, model.systems[system] and count or 0 do
            model:record(CivModel.Kind.Deed, { actors = { known(killer) and killer or nil }, place = system,
                outcome = "lost", who = s.who })
        end
    end)
    each(signals, "player.stationKill", function(victim, system, _, count)
        if not known(victim) or not model.systems[system] then return end
        player.standing[victim] = math.max(-1, (player.standing[victim] or 0) - 0.3 * count)
        LiveEntries.add(model, CivModel.Kind.Deed, { actors = { victim }, place = system, magnitude = count,
            outcome = "station", who = s.who }, { played = s.played })
    end)
    each(signals, "economy.traded", function(faction, _, _, _, credits)
        if known(faction) then model.factions[faction].treasury = model.factions[faction].treasury + credits * cfg.tradeTax end
    end)
    restrictLaw(model, signals, cfg)
    -- Who trades with each other has something to lose.
    each(signals, "economy.between", function(seller, buyer, _, _, credits)
        if known(seller) and known(buyer) and seller ~= buyer then
            local rel = model:relation(seller, buyer)
            rel.tension = math.max(0, rel.tension - credits * cfg.calmPerCredit)
        end
    end)
    each(signals, "economy.raided", function(system, _, _, count)
        local place = model.systems[system]
        if place then place.piracy = 1 - (1 - (place.piracy or 0)) * (1 - cfg.piracyPerRaid) ^ count end
    end)
end

---What the live system's factions hold there, to put back after a year and to tell what it decided.
---@param model CivModel
---@param s StrategySnapshot
---@return table
local function capture(model, s)
    local system = model.systems[s.system]
    local before = { holdings = {}, wars = {} }
    for _, f in ipairs(s.live) do
        local h = model:holding(system, f.faction)
        before.holdings[f.faction] = h and { stations = h.stations, fleet = h.fleet, pop = h.pop,
            home = HomeFleets.worthAt(h) } or { stations = 0, fleet = 0, pop = 0, home = 0 }
    end
    for i = 1, #s.live - 1 do
        for j = i + 1, #s.live do
            local a, b = s.live[i].faction, s.live[j].faction
            before.wars[CivModel.pairKey(a, b)] = model:atWar(a, b)
        end
    end
    before.events = #model.events
    return before
end

---Tells what the tick decided for the live system, then puts its holdings back. A holding's growth is
---carried from tick to tick (`state.grown`, by faction) until it comes to a whole live station or
---ship; what it shrinks takes from what is carried, down to nothing. The home fleet is no part of it: what that
---is short of is built for it (`HomeFleetSystem`).
---@param model CivModel
---@param s StrategySnapshot
---@param before table `capture`'s
---@param decisions StrategyDecision[]
---@param state { grown: table<integer, { stations: number, fleet: number }>|nil }
---@param cfg table `StrategyConfig`
local function lift(model, s, before, decisions, state, cfg)
    local system = model.systems[s.system]
    local year = model.year
    state.grown = state.grown or {}
    for _, f in ipairs(s.live) do
        local was = before.holdings[f.faction]
        local h = model:holding(system, f.faction)
        local now = h or { stations = 0, fleet = 0 }
        local grown = state.grown[f.faction] or { stations = 0, fleet = 0 }
        state.grown[f.faction] = grown
        grown.stations = math.max(0, grown.stations + now.stations - was.stations)
        -- (A home fleet given up is of the rest of the fleet from now on.)
        local restWas = h and h.home and was.fleet - was.home or was.fleet
        grown.fleet = math.max(0, grown.fleet + now.fleet - HomeFleets.worthAt(h) - restWas)
        local stationRatio, shipRatio = Mind.stationRatio(f), Mind.shipRatio(f)
        local stations = math.floor(grown.stations / stationRatio + 1e-6)
        if stations >= 1 then
            local good, lack = nil, 0
            for g, need in ipairs(model.factions[f.faction].needs or {}) do
                if need > lack then good, lack = g, need end
            end
            decisions[#decisions + 1] = { kind = "expand", faction = f.faction, count = stations,
                year = year, good = good,
                reason = string.format("its holding grew by %.2f stations", grown.stations) }
            grown.stations = math.max(0, grown.stations - stations * stationRatio)
        end
        local ships = math.floor(grown.fleet / shipRatio + 1e-6)
        if ships >= 1 then
            decisions[#decisions + 1] = { kind = "fleet", faction = f.faction, count = ships, year = year,
                reason = string.format("its fleet grew by %.1f", grown.fleet) }
            grown.fleet = math.max(0, grown.fleet - ships * shipRatio)
        end
        -- Put back: the live game decides what the system holds.
        if not h and (was.stations > 0 or was.fleet > 0) then h = model:hold(system, f.faction) end
        if h then h.stations, h.fleet, h.pop = was.stations, was.fleet, was.pop end
    end
    -- Stations taken in the live system by force: a raid by the taker, for the live game to fight.
    for id = before.events + 1, #model.events do
        local e = model.events[id]
        if e.place == s.system and (e.kind == CivModel.Kind.Raid or e.kind == CivModel.Kind.Seizure or e.kind == CivModel.Kind.Conquest) then
            decisions[#decisions + 1] = { kind = "raid", faction = e.actors[1], target = e.actors[2], year = year,
                reason = "the history's " .. e.kind }
        end
    end
    for i = 1, #s.live - 1 do
        for j = i + 1, #s.live do
            local a, b = s.live[i].faction, s.live[j].faction
            local was, now = before.wars[CivModel.pairKey(a, b)], model:atWar(a, b)
            if now ~= was then
                decisions[#decisions + 1] = { kind = now and "war" or "peace", faction = a, target = b, year = year,
                    reason = now and "they went to war" or "they made peace" }
            end
        end
    end
    model:tally(system)
    model:changed()
    local here = {}
    for _, f in ipairs(s.live) do
        if f.stations > 0 then here[#here + 1] = f.faction end
    end
    for _, wish in ipairs(ConvoyChoice.wishes(model, s.system, s.routes or {}, here, cfg.convoys)) do
        decisions[#decisions + 1] = { kind = "convoy", faction = wish.faction, from = wish.from, to = wish.to,
            good = wish.good, year = year, reason = ConvoyChoice.reason(model, wish) }
    end
end

---Steps every process by `years`; `pause()` (when given) runs between processes and within the
---market's step, for a caller that spreads the step over frames.
---@param model CivModel
---@param years number
---@param pause fun()|nil
function Mind.step(model, years, pause)
    for _, process in ipairs(model.processes) do
        process:step(model, years, pause)
        if pause then pause() end
    end
    model.year = model.year + years
end

---A whole history year of every process (`step`).
---@param model CivModel
---@param pause fun()|nil
function Mind.year(model, pause)
    Mind.step(model, 1, pause)
end

---A tick: restrict, step, lift (see above). `state` is the link's own and saved: the growth carried
---to the next tick (`lift`) and the ticks run.
---@param model CivModel
---@param state { grown: table|nil, ticks: integer, market: table|nil }
---@param s StrategySnapshot
---@param cfg table `StrategyConfig`
---@param pause fun()|nil Between a year's processes
---@return StrategyDecision[]
function Mind.tick(model, state, s, cfg, pause)
    local decisions = {}
    if s.player then PlayerParty.update(model, s.player) end
    if s.system and model.systems[s.system] then restrictHoldings(model, s) end
    restrictMarket(model, s, cfg, state)
    local events = #model.events
    restrictFacts(model, s, cfg)
    state.ticks = (state.ticks or 0) + 1
    if s.years <= 0 then
        LiveEntries.stamp(model, events, s.played)
        return decisions
    end
    local live = s.system and model.systems[s.system] and #s.live > 0
    local before = live and capture(model, s)
    Mind.step(model, s.years, pause)
    LiveEntries.stamp(model, events, s.played)
    if live then lift(model, s, before, decisions, state, cfg) end
    return decisions
end

return Mind
