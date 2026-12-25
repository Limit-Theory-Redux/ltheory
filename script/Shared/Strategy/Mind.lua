local CivModel = require("Shared.History.CivModel")
local Order = require("Shared.History.Civ.OrderProcess")

-- Design: doc/script/strategy.md

---The history's side of the live link (`Modules/Strategy`): plain data in, plain data out, no
---entities, so it can run on a worker as the history does. A tick:
--- 1. **restrict**: the live system's facts go into the model: its factions' stations and ships there
---    are the model's holdings there (the live game is the authority on what exists where it runs),
---    ships and stations destroyed raise tension and weariness between their factions, trade earns the
---    treasuries their tax, raids, crimes and cleared raiders move the system's order and piracy, and
---    battles, lost stations and the player's deeds go into the chronicle;
--- 2. **step**: every process steps by the tick's years (the history steps alike at any size:
---    doc/script/history.md, "At any step");
--- 3. **lift**: what the tick decided for the live system becomes decisions for the live game (a
---    station or ships to build, once the growth carried comes to a whole one; a raid, a war or a
---    peace), and the live system's holdings are put back as they were: the model changes a live
---    system only through the live game.
---@class StrategyMind
local Mind = {}

---@class StrategyLiveFaction
---@field faction integer The history's faction id
---@field stations integer Its live stations in the system
---@field ships integer Its live ships there
---@field heldStations number What it held there in the history when the system was seeded
---@field heldFleet number
---@field seededStations integer The live stations and ships it was seeded with
---@field seededShips integer

---@class StrategySnapshot
---@field system integer|nil The live system's history id, nil when none is
---@field live StrategyLiveFaction[] In faction order
---@field signals table The folded signals (`StrategySignals:fold`)
---@field years number The model years the tick covers
---@field who string|nil How the chronicle names the player

---@class StrategyDecision
---@field kind string "expand", "fleet", "raid", "war" or "peace"
---@field faction integer
---@field target integer|nil The other faction (a raid's victim, a war's or peace's other side)
---@field count integer|nil Stations or ships
---@field year integer The model year it was made in
---@field reason string

---History stations a live station stands for, for a live faction.
---@param f StrategyLiveFaction
---@return number
function Mind.stationRatio(f)
    if (f.seededStations or 0) > 0 and (f.heldStations or 0) > 0 then return f.heldStations / f.seededStations end
    return 1
end

---History ships a live ship stands for.
---@param f StrategyLiveFaction
---@return number
function Mind.shipRatio(f)
    if (f.seededShips or 0) > 0 and (f.heldFleet or 0) > 0 then return f.heldFleet / f.seededShips end
    return 1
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
        end
    end
    model:tally(system)
    model:changed()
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
    -- Losses between pairs, summed by pair and system for the chronicle's battles.
    local battles, order = {}, {}
    each(signals, "combat.shipLost", function(victim, killer, system, count)
        if known(victim) and known(killer) and victim ~= killer then
            local rel = model:relation(victim, killer)
            rel.tension = math.min(1, rel.tension + count * cfg.tensionPerLoss)
            if rel.war then rel.weariness = (rel.weariness or 0) + count * cfg.wearinessPerLoss end
            local a, b = math.min(victim, killer), math.max(victim, killer)
            local key = (a * 65536 + b) * 65536 + system
            if not battles[key] then
                battles[key] = { a = a, b = b, system = system, lost = 0 }
                order[#order + 1] = key
            end
            battles[key].lost = battles[key].lost + count
        end
    end)
    table.sort(order)
    for _, key in ipairs(order) do
        local b = battles[key]
        if b.lost >= cfg.battleLosses and model.systems[b.system] then
            model:record(CivModel.Kind.Battle, { actors = { b.a, b.b }, place = b.system, magnitude = b.lost })
        end
    end
    each(signals, "combat.stationLost", function(victim, killer, system, count)
        if not known(victim) or not model.systems[system] then return end
        if known(killer) and killer ~= victim then
            local rel = model:relation(victim, killer)
            rel.tension = math.min(1, rel.tension + count * cfg.tensionPerStation)
        end
        for _ = 1, count do
            model:record(CivModel.Kind.StationLost, { actors = { victim, known(killer) and killer or nil }, place = system })
        end
    end)
    -- The player: their deeds in the chronicle, and what each faction thinks of them.
    local player = model.player or { standing = {} }
    model.player = player
    each(signals, "player.shipKill", function(victim, system, _, count)
        if not known(victim) or not model.systems[system] then return end
        player.standing[victim] = math.max(-1, (player.standing[victim] or 0) - 0.05 * count)
        model:record(CivModel.Kind.Deed, { actors = { victim }, place = system, magnitude = count, who = s.who })
    end)
    each(signals, "player.stationKill", function(victim, system, _, count)
        if not known(victim) or not model.systems[system] then return end
        player.standing[victim] = math.max(-1, (player.standing[victim] or 0) - 0.3 * count)
        model:record(CivModel.Kind.Deed, { actors = { victim }, place = system, magnitude = count, outcome = "station", who = s.who })
    end)
    each(signals, "economy.traded", function(faction, _, _, _, credits)
        if known(faction) then model.factions[faction].treasury = model.factions[faction].treasury + credits * cfg.tradeTax end
    end)
    restrictLaw(model, signals, cfg)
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
        before.holdings[f.faction] = h and { stations = h.stations, fleet = h.fleet, pop = h.pop } or { stations = 0, fleet = 0, pop = 0 }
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
---ship; what it shrinks takes from what is carried, down to nothing.
---@param model CivModel
---@param s StrategySnapshot
---@param before table `capture`'s
---@param decisions StrategyDecision[]
---@param state { grown: table<integer, { stations: number, fleet: number }>|nil }
local function lift(model, s, before, decisions, state)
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
        grown.fleet = math.max(0, grown.fleet + now.fleet - was.fleet)
        local stationRatio, shipRatio = Mind.stationRatio(f), Mind.shipRatio(f)
        local stations = math.floor(grown.stations / stationRatio + 1e-6)
        if stations >= 1 then
            decisions[#decisions + 1] = { kind = "expand", faction = f.faction, count = stations, year = year,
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
---@param state { grown: table|nil, ticks: integer }
---@param s StrategySnapshot
---@param cfg table `StrategyConfig`
---@param pause fun()|nil Between a year's processes
---@return StrategyDecision[]
function Mind.tick(model, state, s, cfg, pause)
    local decisions = {}
    if s.system and model.systems[s.system] then restrictHoldings(model, s) end
    restrictFacts(model, s, cfg)
    state.ticks = (state.ticks or 0) + 1
    if s.years <= 0 then return decisions end
    local live = s.system and model.systems[s.system] and #s.live > 0
    local before = live and capture(model, s)
    Mind.step(model, s.years, pause)
    if live then lift(model, s, before, decisions, state) end
    return decisions
end

return Mind
