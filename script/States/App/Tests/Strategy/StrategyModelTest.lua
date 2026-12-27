-- Checks the live history's model side (`Shared/Strategy`, `Shared/History/Civ/MarketProcess`,
-- `Shared/History/Chronicle`, `Shared/History/LiveEntries`) without a game: signals pack, fold and order; a tick's rules write the
-- live system's holdings, losses, trade and the player's deeds into the model; what happens again in a year is
-- one entry with a number (`entries`), with its time of play and the system it is about; a year's decisions for
-- the live system come out and its holdings are put back; the market keeps its prices in range and
-- trades along a link from the cheap end to the dear one; the same inputs give the same history; the
-- same start stepped by a year, a tick and a tenth of a tick comes out alike (`stepping`); and what a
-- tick costs at 500, 2,000 and 5,000 systems (logged, and held to a budget).
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Strategy/StrategyModelTest
local Application = require("States.Application")
local History = require("Shared.History")
local CivModel = require("Shared.History.CivModel")
local Market = require("Shared.History.Civ.MarketProcess")
local CivStrategy = require("Shared.History.Civ.StrategyProcess")
local Chronicle = require("Shared.History.Chronicle")
local Signals = require("Shared.Strategy.Signals")
local Mind = require("Shared.Strategy.Mind")
local StrategyConfig = require("Config.Economy.StrategyConfig")

---@class StrategyModelTest: Application
local StrategyModelTest = Subclass("StrategyModelTest", Application)

-- What a live tick may cost at 5,000 systems: its market step, and a whole year (ms).
local MARKET_TICK_MS_5K = 25
local YEAR_MS_5K = 400

function StrategyModelTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("StrategyModelTest: FAILED: " .. what, ...)
    end
    return ok
end

---A history of `systems` systems, `years` long, from `seed`.
local function history(systems, years, seed)
    local model = History.runOnGalaxy(nil, seed or 7, years, { systems = systems })
    return model
end

---The first system held by two factions or more, and its holdings.
local function sharedSystem(model)
    for _, s in ipairs(model.systems) do
        local held = {}
        for _, h in ipairs(s.holdings) do
            if h.stations >= 1 then held[#held + 1] = h end
        end
        if #held >= 2 then return s, held end
    end
    return nil
end

function StrategyModelTest:signals()
    local key = Signals.pack(3, 0, 4123)
    local a, b, c = Signals.unpack(key)
    self:check(a == 3 and b == 0 and c == 4123, "a key packs and unpacks (%s %s %s)", a, b, c)
    local sig = Signals()
    sig:emit("combat.shipLost", 5, 2, 10)
    sig:emit("combat.shipLost", 1, 2, 10)
    sig:emit("combat.shipLost", 5, 2, 10)
    sig:emit("economy.traded", 5, 10, nil, 1200)
    local w = sig:fold()
    local lost = w["combat.shipLost"]
    self:check(#lost.keys == 2 and lost.keys[1] < lost.keys[2], "a fold is in key order (%d keys)", #lost.keys)
    self:check(lost.counts[2] == 2, "and counts each key's facts (%s)", tostring(lost.counts[2]))
    self:check(w["economy.traded"].values[1] == 1200, "values add up")
    self:check(not sig:pending("combat.shipLost"), "a fold empties the counters")
    self:check(not pcall(sig.emit, sig, "no.such.signal", 1), "an unknown signal is an error")
end

function StrategyModelTest:rules()
    local model = history(150, 120, 11)
    local system, held = sharedSystem(model)
    if not self:check(system ~= nil, "the history has a system held by two factions") then return end
    local a, b = held[1].faction, held[2].faction
    local live = {
        { faction = a, stations = 2, ships = 5, heldStations = held[1].stations, heldFleet = held[1].fleet, seededStations = 4, seededShips = 10 },
        { faction = b, stations = 1, ships = 0, heldStations = held[2].stations, heldFleet = held[2].fleet, seededStations = 2, seededShips = 4 },
    }
    table.sort(live, function(x, y) return x.faction < y.faction end)
    local sig = Signals()
    for _ = 1, 4 do sig:emit("combat.shipLost", a, b, system.id) end
    -- Two solo hulls and one worth three lost to an enemy, in the history's ships (`Mind.shipRatio`).
    sig:emit("war.shipLost", a, system.id, nil, 1)
    sig:emit("war.shipLost", a, system.id, nil, 1)
    sig:emit("war.shipLost", a, system.id, nil, 3)
    local fleet, worth = model.factions[a].fleet, held[1].fleet / 10
    sig:emit("combat.stationLost", b, a, system.id)
    sig:emit("player.shipKill", a, system.id)
    sig:emit("player.stationLost", b, system.id)
    sig:emit("economy.traded", a, system.id, nil, 100000)
    local tension = model:relation(a, b).tension
    local treasury = model.factions[a].treasury
    local events = #model.events
    local state = { grown = {}, ticks = 0 }
    local year = model.year
    -- The facts alone first (a tick of no time, as a jump writes them), then a tick that steps.
    Mind.tick(model, state, { system = system.id, live = live, signals = sig:fold(), years = 0, who = "Captain Test",
        deeds = { { kind = "built", system = system.id, realm = a } } }, StrategyConfig)
    for _, f in ipairs(live) do
        local h = model:holding(system, f.faction)
        local want = f.stations * Mind.stationRatio(f)
        self:check(h and math.abs(h.stations - want) < 1e-9, "the live system's stations are the model's (faction %d: %.3f, want %.3f)",
            f.faction, h and h.stations or -1, want)
    end
    local want = math.max(0, fleet - 5 * worth)
    local left = model.factions[a].fleet
    self:check(math.abs(left - want) < 1e-6, "ships lost at war leave the faction's fleet (%.2f, want %.2f)",
        left, want)
    self:check(model:relation(a, b).tension > tension or model:relation(a, b).tension >= 1, "losses raise the pair's tension")
    self:check(model.factions[a].treasury > treasury, "trade earns the treasury its tax")
    local kinds = {}
    for id = events + 1, #model.events do kinds[model.events[id].kind] = true end
    self:check(kinds.battle and kinds.stationLost and kinds.deed, "a battle, a lost station and the player's deed are recorded")
    local stations = {}
    for id = events + 1, #model.events do
        local e = model.events[id]
        if e.kind == "deed" and (e.outcome == "built" or e.outcome == "lost") then
            stations[e.outcome] = History.Narrator.line(model, e)
        end
    end
    self:check(stations.built ~= nil and stations.built:find("Captain Test", 1, true) ~= nil
        and stations.lost ~= nil and stations.lost:find("Captain Test", 1, true) ~= nil,
        string.format("so are the station they built and lost (%s; %s)", tostring(stations.built), tostring(stations.lost)))
    self:check((model.player.standing[a] or 0) < 0, "the player's kill costs their standing")
    local lines = Chronicle.lines(model, system.id, 5)
    local told = table.concat(lines, " | ")
    self:check(told:find("Captain Test", 1, true) ~= nil, "the chronicle tells the player's deed (%s)", told)
    self:check(Chronicle.count(model, system.id) >= 3, "the chronicle indexes the system's events")
    Mind.tick(model, state, { system = system.id, live = live, signals = Signals():fold(), years = 0.01 }, StrategyConfig)
    self:check(math.abs(model.year - year - 0.01) < 1e-12 and state.ticks == 2, "a tick steps the history by its years")

    -- A year that grows a live holding: decisions out, the holding put back.
    local liveA = live[1].faction == a and live[1] or live[2]
    -- It grows the live holding by three stations and four ships a year.
    local grow = { name = "grow", step = function(_, m, years)
        local h = m:holding(system, a)
        if h then
            h.stations = h.stations + 3 * Mind.stationRatio(liveA) * years
            h.fleet = h.fleet + 4 * Mind.shipRatio(liveA) * years
        end
    end }
    -- The year alone with it: the other processes change holdings too.
    local processes = model.processes
    model.processes = { grow }
    local before = model:holding(system, a).stations
    local decisions = Mind.tick(model, state, { system = system.id, live = live, signals = Signals():fold(), years = 1 }, StrategyConfig)
    model.processes = processes
    local expand, fleet
    for _, d in ipairs(decisions) do
        if d.kind == "expand" and d.faction == a then expand = d end
        if d.kind == "fleet" and d.faction == a then fleet = d end
    end
    self:check(expand and expand.count >= 3, "a year that grows the live holding decides stations (%s)", expand and expand.count or "none")
    self:check(fleet and fleet.count >= 4, "and ships (%s)", fleet and fleet.count or "none")
    self:check(math.abs(model:holding(system, a).stations - before) < 1e-9, "the live holding is put back after the year")

    -- The same growth a tick at a time: carried until it comes to whole stations and ships.
    model.processes = { grow }
    local stations, ships = 0, 0
    local tickState = { grown = {}, ticks = 0 }
    for _ = 1, 48 do
        for _, d in ipairs(Mind.tick(model, tickState, { system = system.id, live = live, signals = Signals():fold(), years = 1 / 48 }, StrategyConfig)) do
            if d.kind == "expand" and d.faction == a then stations = stations + d.count end
            if d.kind == "fleet" and d.faction == a then ships = ships + d.count end
        end
    end
    model.processes = processes
    self:check(stations == 3 and ships == 4, "a year of ticks decides the year's stations and ships (%d, %d)", stations, ships)
end

---What play writes: things that happen again between the same ones in a system and a year are one entry.
function StrategyModelTest:entries()
    local model = history(150, 120, 11)
    local system, held = sharedSystem(model)
    if not self:check(system ~= nil, "the history has a system held by two factions") then return end
    local a, b = math.min(held[1].faction, held[2].faction), math.max(held[1].faction, held[2].faction)
    local state, played, first = { grown = {}, ticks = 0 }, 0, #model.events
    -- A tick with these losses: { faction, killer, count }, the player's kills and the stations they destroyed.
    local function tick(t)
        local sig = Signals()
        for _, l in ipairs(t.lost or {}) do
            for _ = 1, l[3] do sig:emit("combat.shipLost", l[1], l[2], system.id) end
        end
        for _ = 1, t.kills or 0 do sig:emit("player.shipKill", a, system.id) end
        for _ = 1, t.stations or 0 do sig:emit("combat.stationLost", a, b, system.id) end
        for _ = 1, t.own or 0 do sig:emit("player.stationKill", a, system.id) end
        played = played + 600
        Mind.tick(model, state, { system = system.id, live = {}, signals = sig:fold(), years = 0, who = t.who,
            played = played }, StrategyConfig)
    end
    local function of(kind, outcome)
        local out = {}
        for id = first + 1, #model.events do
            local e = model.events[id]
            if e.kind == kind and e.outcome == outcome then out[#out + 1] = e end
        end
        return out
    end
    local least = StrategyConfig.battleLosses
    tick({ lost = { { a, b, least - 1 } } })
    self:check(#of("battle") == 0, "a tick with fewer losses than a battle's makes no entry")
    -- A fight of two ticks, a quiet one, and another fight.
    tick({ lost = { { a, b, least }, { b, a, 1 } } })
    tick({ lost = { { a, b, 1 } } })
    tick({})
    tick({ lost = { { b, a, least } } })
    local fought = of("battle")
    local e = fought[1] or { lost = {} }
    self:check(#fought == 1 and e.magnitude == 2 * least + 2, "the same two sides' fights in a system are one entry (%d, %s ships)",
        #fought, tostring(e.magnitude))
    self:check(e.lost[1] == least + 1 and e.lost[2] == least + 1, "with each side's losses (%s, %s)", tostring(e.lost[1]),
        tostring(e.lost[2]))
    self:check(e.times == 2 or (not model.legends and e.times == 3), "and how many fights they were (%s)", tostring(e.times))
    self:check(e.played == 1200 and e.grew == 3000, "written and added to at their times of play (%s, %s)", tostring(e.played),
        tostring(e.grew))
    self:check(e.id and History.Narrator.line(model, e):find("fight 2 times", 1, true) ~= nil, "which the narrator tells (%s)",
        e.id and History.Narrator.line(model, e) or "nothing")

    tick({ kills = 1, stations = 1, own = 1 })
    tick({ kills = 4, stations = 2, own = 1 })
    local kills, lost, own = of("deed"), of("stationLost"), of("deed", "station")
    self:check(#kills == 1 and kills[1].magnitude == 5, "so are the player's kills")
    self:check(#lost == 1 and lost[1].magnitude == 3 and #own == 1 and own[1].magnitude == 2, "and stations lost")
    self:check(#lost == 1 and History.Narrator.line(model, lost[1]):find("destroys 3 stations of", 1, true) ~= nil,
        "told with their number")
    tick({ kills = 1, who = "Captain Test" })
    self:check(#of("deed") == 2, "another name's deeds are their own")

    -- A fight with a name keeps its own entry: what comes after it is another.
    if model.legends then
        tick({ lost = { { a, b, History.Legends.setting("minShips") } } })
        tick({ lost = { { a, b, 2 } } })
        local named = of("battle")
        self:check(#named == 1 and named[1].legend ~= nil and model.legends[named[1].legend].event == named[1].id,
            "a fight that got a name goes on in its entry (%d)", #named)
        tick({})
        tick({ lost = { { a, b, least } } })
        self:check(#of("battle") == 2 and of("battle")[2].magnitude == least, "one after it has its own (%d)", #of("battle"))
    end

    -- Another year.
    model.year = math.floor(model.year) + 1
    tick({ kills = 1 })
    self:check(#of("deed") == 3, "another year's are another entry")

    -- What the history itself does while the game runs has its time, and the system it is about.
    local from = #model.events
    for _ = 1, 30 do
        Mind.tick(model, state, { live = {}, signals = Signals():fold(), years = 1, played = 9000 }, StrategyConfig)
    end
    local bare, placeless, near = 0, 0, 0
    for id = from + 1, #model.events do
        local new = model.events[id]
        if new.played ~= 9000 then bare = bare + 1 end
        if not new.place then
            placeless = placeless + 1
            if new.near and model.systems[new.near] then near = near + 1 end
        end
    end
    self:check(#model.events > from and bare == 0, "every event of a tick has its time (%d of %d without)", bare, #model.events - from)
    self:check(placeless > 0 and near >= 0.9 * placeless, "one with no place has the system it is about (%d of %d)", near, placeless)
    self:check(model.events[1].played == nil and model.events[1].near == nil, "the past has neither")
end

function StrategyModelTest:market()
    local model = history(300, 100, 5)
    local m = model.market
    self:check(m and m.systems == 300 and #m.price == 300 * #Market.Goods, "the history keeps a market of every system's goods")
    local inRange, prosperous = true, true
    for i, p in ipairs(m.price) do
        local g = Market.Goods[(i - 1) % #Market.Goods + 1]
        if p < g.base * 0.25 - 1e-9 or p > g.base * 5 + 1e-9 or p ~= p then inRange = false end
    end
    for _, v in ipairs(m.prosperity) do
        if v < 0 or v > 1 + 1e-9 or v ~= v then prosperous = false end
    end
    self:check(inRange, "prices stay within their range")
    -- How each good's prices spread: the share of systems at the floor and at the ceiling.
    local G = #Market.Goods
    local spread = {}
    for gi, g in ipairs(Market.Goods) do
        local low, high, sum, mk, us = 0, 0, 0, 0, 0
        for id = 1, m.systems do
            local p = m.price[(id - 1) * G + gi]
            if p <= g.base * 0.25 + 1e-6 then low = low + 1 end
            if p >= g.base * 5 - 1e-6 then high = high + 1 end
            sum = sum + p / g.base
            mk, us = mk + m.made[(id - 1) * G + gi], us + m.used[(id - 1) * G + gi]
        end
        spread[#spread + 1] = string.format("%s %.0f%%/%.0f%% mean %.2f made/used %.2f", g.name, 100 * low / m.systems, 100 * high / m.systems, sum / m.systems, mk / math.max(us, 1e-9))
        self.clamped = math.max(self.clamped or 0, (low + high) / m.systems)
    end
    Log.Info("StrategyModelTest: market at floor/ceiling: %s", table.concat(spread, "; "))
    self:check(self.clamped <= 0.3, "every good is off its price limits in most systems (worst %.0f%% at a limit)", 100 * self.clamped)
    self:check(prosperous, "prosperity is a share")
    -- Two linked systems, one dear in food: food moves to it.
    local a, b
    for _, s in ipairs(model.systems) do
        if #s.links > 0 then a, b = s.id, s.links[1] break end
    end
    local FOOD = 4
    m.stock[(a - 1) * G + FOOD], m.price[(a - 1) * G + FOOD] = 1e6, Market.Goods[FOOD].base * 0.3
    m.stock[(b - 1) * G + FOOD], m.price[(b - 1) * G + FOOD] = 0, Market.Goods[FOOD].base * 4
    local process = model:process("market")
    process:trade(model, m, 0.05)
    self:check(m.stock[(b - 1) * G + FOOD] > 0 and m.stock[(a - 1) * G + FOOD] < 1e6, "trade carries a good from the cheap end to the dear one")
    local goods = Market.of(model, a)
    self:check(goods and #goods == G and goods[1].label == "Ore", "a system's goods read out for the map")
    -- A market saved before it kept its trade figures (a game saved before them) steps as a new one would.
    m.flow, m.traded = nil, nil
    local stepped = pcall(process.step, process, model, 0.5)
    self:check(stepped and #m.flow == m.systems and #m.traded == m.systems,
        "a market saved without its trade figures gets them and steps on")
end

---The best of a faction's officers follows a ruler without an heir, and the year is kept.
function StrategyModelTest:succession()
    local model = history(150, 120, 11)
    local faction = model.factions[1]
    local officer = model:newFigure(faction, "admiral")
    faction.officers = { officer.id }
    local heir = CivStrategy.successor(model, faction, model.figures[faction.ruler])
    self:check(heir == officer and heir.role == "ruler", "the officer becomes ruler")
    self:check(officer.rose == model.year and #faction.officers == 0, "in this year, and leaves their post")
end

function StrategyModelTest:determinism()
    local function run()
        local model = history(200, 80, 3)
        local sig = Signals()
        local s = { system = 1, live = {}, signals = sig:fold(), years = 0.75 }
        local state = { grown = {}, ticks = 0 }
        for _ = 1, 4 do Mind.tick(model, state, s, StrategyConfig) end
        local sum = 0
        for _, p in ipairs(model.market.price) do sum = sum + p end
        local treasury = 0
        for _, f in ipairs(model.factions) do treasury = treasury + f.treasury end
        return #model.events, sum, treasury, model.year
    end
    local e1, p1, t1, y1 = run()
    local e2, p2, t2, y2 = run()
    self:check(e1 == e2 and p1 == p2 and t1 == t2 and y1 == y2, "the same inputs give the same history (%d/%d events, %.6f/%.6f)", e1, e2, p1, p2)
    self:check(math.abs(y1 - 83) < 1e-9, "four ticks of 0.75 years step the history three years (year %.2f)", y1)
end

-- The stepped run of `stepping`: its galaxy, the years run before it at a year's step, the years then
-- run at each step, the steps, and how far (a share) each step's history may be from the year's.
local STEP_SYSTEMS, STEP_START = 200, 150
local STEP_YEARS = tonumber(os.getenv("LTHEORY_STRATEGY_STEP_YEARS")) or 10
local STEPS = { 1, 1 / 48, 1 / 480 }
-- Amounts (systems owned, stations, fleets, people, treasuries) within this share of the year's
-- history; counts of a few (factions, wars declared, events) within `STEP_COUNT_SHARE` or
-- `STEP_COUNT_SLACK`, whichever is more: a war a month sooner or later changes what follows it.
local STEP_TOLERANCE = 0.15
local STEP_COUNT_SHARE, STEP_COUNT_SLACK = 1 / 3, 4
local STEP_COUNTS = { factions = true, wars = true, events = true }
-- The least share of systems with the same owner as the year's history.
local STEP_SAME_OWNER = 0.9
local STEP_SEED = tonumber(os.getenv("LTHEORY_STRATEGY_STEP_SEED")) or 5

---What a history comes to, for comparing two of them.
---@param model CivModel
---@param from integer The first event to count
---@return table<string, number>
local function summary(model, from)
    local out = { factions = 0, stations = 0, fleet = 0, pop = 0, treasury = 0, wars = 0, owned = 0, at = 0 }
    for _, f in ipairs(model.factions) do
        if f.alive then
            out.factions = out.factions + 1
            out.fleet, out.treasury = out.fleet + f.fleet, out.treasury + f.treasury
        end
    end
    for _, sys in ipairs(model.systems) do
        out.stations = out.stations + sys.stations
        if sys.owner then out.owned = out.owned + 1 end
        for _, h in ipairs(sys.holdings) do out.pop = out.pop + h.pop end
    end
    for _ in pairs(model.activeWars) do out.at = out.at + 1 end
    local events, kinds = 0, {}
    for i = from + 1, #model.events do
        events = events + 1
        local kind = model.events[i].kind
        kinds[kind] = (kinds[kind] or 0) + 1
        if kind == model.Kind.WarDeclared then out.wars = out.wars + 1 end
    end
    out.events = events
    local names = {}
    for kind in pairs(kinds) do names[#names + 1] = kind end
    table.sort(names, function(x, y) return tostring(x) < tostring(y) end)
    local told = {}
    for _, kind in ipairs(names) do told[#told + 1] = string.format("%s %d", tostring(kind), kinds[kind]) end
    out.kinds = table.concat(told, " ")
    return out
end

---The same start run on by a year, a tick and a tenth of a tick: the histories should come out alike.
function StrategyModelTest:stepping()
    local base, owners
    for _, step in ipairs(STEPS) do
        local model = history(STEP_SYSTEMS, STEP_START, STEP_SEED)
        local from = #model.events
        local clock = os.clock()
        model:run(STEP_YEARS, step)
        local ms = (os.clock() - clock) * 1000
        local sum = summary(model, from)
        -- The share of systems with the owner the year's history gave them.
        local same = 0
        for i, sys in ipairs(model.systems) do
            if owners and owners[i] == (sys.owner or 0) then same = same + 1 end
        end
        if not owners then
            owners = {}
            for i, sys in ipairs(model.systems) do owners[i] = sys.owner or 0 end
            same = #model.systems
        end
        local parts, worst, worstKey = { string.format("same owner %.0f%%", 100 * same / #model.systems) }, 0, "-"
        for _, key in ipairs({ "factions", "owned", "stations", "fleet", "pop", "treasury", "wars", "events" }) do
            local d = 0
            if base then
                local off = math.abs(sum[key] - base[key])
                -- How far off, as a share of what is allowed.
                if STEP_COUNTS[key] then
                    d = off / math.max(STEP_COUNT_SHARE * base[key], STEP_COUNT_SLACK)
                else
                    d = off / (STEP_TOLERANCE * math.max(math.abs(base[key]), 1))
                end
                if d > worst then worst, worstKey = d, key end
            end
            parts[#parts + 1] = string.format("%s %.0f%s", key, sum[key], base and string.format(" (%+.0f%%)", 100 * (sum[key] - base[key]) / math.max(math.abs(base[key]), 1)) or "")
        end
        Log.Info("StrategyModelTest: %d years by %.4g: %s; %.0f ms", STEP_YEARS, step, table.concat(parts, ", "), ms)
        Log.Info("StrategyModelTest:   events: %s", sum.kinds)
        if base then
            self:check(same >= STEP_SAME_OWNER * #model.systems, "a step of %.4g years leaves %.0f%% of the systems to the owner a year's step does (%.0f%%)",
                step, 100 * STEP_SAME_OWNER, 100 * same / #model.systems)
            self:check(worst <= 1, "and its history within the tolerance of a year's (worst: %s at %.0f%% of what is allowed)",
                worstKey, 100 * worst)
        end
        base = base or sum
    end
end

function StrategyModelTest:performance()
    for _, n in ipairs({ 500, 2000, 5000 }) do
        local clock = os.clock()
        local model = history(n, 30, 9)
        local genS = os.clock() - clock
        local market = model:process("market")
        local ticks = 48
        clock = os.clock()
        for _ = 1, ticks do market:step(model, 1 / 48) end
        local tickMs = (os.clock() - clock) * 1000 / ticks
        clock = os.clock()
        for _ = 1, 3 do Mind.year(model) end
        local yearMs = (os.clock() - clock) * 1000 / 3
        local alive = 0
        for _, f in ipairs(model.factions) do if f.alive then alive = alive + 1 end end
        Log.Info("StrategyModelTest: %d systems (%d factions alive): 30 years in %.2f s; a market tick %.2f ms, a year %.1f ms",
            n, alive, genS, tickMs, yearMs)
        if n == 5000 then
            self:check(tickMs <= MARKET_TICK_MS_5K, "a market tick at 5,000 systems within %d ms (%.2f)", MARKET_TICK_MS_5K, tickMs)
            self:check(yearMs <= YEAR_MS_5K, "a year at 5,000 systems within %d ms (%.1f)", YEAR_MS_5K, yearMs)
        end
    end
end

function StrategyModelTest:onInit()
    self.passed, self.failed = 0, 0
    for _, part in ipairs({ "signals", "rules", "entries", "market", "succession", "determinism", "stepping", "performance" }) do
        local ok, err = pcall(self[part], self)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("StrategyModelTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StrategyModelTest
