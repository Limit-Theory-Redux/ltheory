-- Checks the legends of a history (`Shared/History/Legends`, doc/script/history.md#legends):
-- - a hand-made war's battles record each side's losses, and become legends with their sides, year,
--   admirals and outcome; the trail runs through them in year order and ends at the capital taken;
-- - a war without a capital taken ends at the fleet one side lost, or at a cache of the losers' a jump
--   away; a war names at most `maxPerWar` battles;
-- - names are whole (no word left out) and in the losing side's voice;
-- - over a whole history, the events and the model's random streams are the same with and without the
--   legends, two runs give the same legends, and every trail runs forward to its war's end;
-- - they save and load the same, and a save from before them gets them, its battlefields' losses split.
-- Logs what the pass takes and each failed check, and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/LegendsTest
local Application = require("States.Application")
local History = require("Shared.History")

local Legends = History.Legends
local Kind, Outcome = Legends.Kind, Legends.Outcome
local RULES = require("Config.Gen.Rulesets").History.Legends

---@class HistoryLegendsTest: Application
local LegendsTest = Subclass("HistoryLegendsTest", Application)

function LegendsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("LegendsTest: FAILED: " .. what, ...)
    end
    return ok
end

---Whether two plain values are the same all through; else where they differ.
local function same(a, b, path)
    path = path or "it"
    if rawtype(a) ~= rawtype(b) then return false, path end
    if rawtype(a) ~= "table" then return a == b, path end
    for k, v in pairs(a) do
        local ok, where = same(v, b[k], path .. "." .. tostring(k))
        if not ok then return false, where end
    end
    for k in pairs(b) do
        if a[k] == nil then return false, path .. "." .. tostring(k) end
    end
    return true
end

---A model of `count` systems in a row, two factions at war since year 100: the first holds system 1, the
---second every other one, its capital the last.
local function atWar(seed, count)
    local model = History.standard({ seed = seed })
    for id = 1, count do
        model.systems[id] = {
            id = id, x = id * 10, y = 0, links = {}, owner = nil, holdings = {}, freeStations = 0, freePop = 0,
            contested = false, stations = 0, pop = 0, credits = 0, habitability = 0.9, capital = false, danger = 0,
            colonies = {}, worlds = 1,
        }
    end
    for id = 1, count - 1 do model:link(model.systems[id], model.systems[id + 1]) end
    local a, b = model:found(nil), model:found(nil)
    model:settle(model.systems[1], a, 4)
    for id = 2, count do model:settle(model.systems[id], b, 3) end
    model.systems[1].capital, model.systems[count].capital = true, true
    model.year = 100
    local war = model:process("diplomacy"):declare(model, a, b, {}, 2, nil,
        { a.ruler, model:figureFor(a, "admiral").id })
    return model, a, b, war
end

---Fights a year in a system with these fleets, over nothing but the ships there, or for the system, which the
---first faction then takes (`taken`).
local function fight(model, a, b, systemId, year, fleetA, fleetB, taken)
    model.year = year
    local s = model.systems[systemId]
    local ha, hb = model:hold(s, a.id), model:hold(s, b.id)
    ha.fleet, hb.fleet = fleetA, fleetB
    ha.stations = 0
    if not taken then hb.stations = 0 end
    model:process("conflict"):battle(model, s, ha, hb, 1)
    if taken then
        ha.stations = 5
        model:process("control"):change(model, s, b.id, a.id)
    end
end

---The legends of a model whose every event the annals tell of.
local function legendsOf(model, share)
    local annals = History.Annals(model, { notableShare = share or 1 })
    annals:score()
    return Legends.compile(model, annals)
end

---The last thing a history's wars left to find.
local function lastEnd(legends)
    local last
    for _, l in ipairs(legends) do if Legends.isTrailEnd(l) then last = l end end
    return last
end

---How many of these legends are battles and the ends of their trails.
local function ofWars(legends)
    local n = 0
    for _, l in ipairs(legends) do
        if l.kind == Kind.Battle or Legends.isTrailEnd(l) then n = n + 1 end
    end
    return n
end

function LegendsTest:capitalWar()
    local model, a, b, war = atWar(3, 5)
    fight(model, a, b, 3, 101, 4000, 2600, true)
    fight(model, a, b, 4, 104, 3000, 1500, true)
    fight(model, a, b, 2, 105, 40, 30, false)
    fight(model, a, b, 5, 107, 3500, 1800, true)
    local field = model.remnantsAt[3][1]
    self:check(field.lostA and math.abs(field.lostA + field.lostB - field.amount) < 1e-6,
        "a battlefield keeps each side's losses (%s and %s of %.1f)", tostring(field.lostA), tostring(field.lostB),
            field.amount)
    local lossesA = math.min(a.id, b.id) == a.id and field.lostA or field.lostB
    self:check(lossesA < field.amount * 0.5, "the stronger side lost less (%.1f of %.1f)", lossesA, field.amount)

    local events = #model.events
    local legends = legendsOf(model)
    self:check(#model.events == events, "the legends record no event")
    self:check(ofWars(legends) == 4, "three battles and the trail's end are told of, not the skirmish (%d)",
        ofWars(legends))
    local places, years = {}, {}
    local legend = legends[1]
    while legend do
        places[#places + 1], years[#years + 1] = legend.system, legend.year
        self:check(legend.notable and legend.name ~= nil and not legend.name:find("[{}]"), "it is named whole (%s)",
            tostring(legend.name))
        self:check(legend.sides[1] == b.id and legend.sides[2] == a.id, "its sides are the losers and the winners")
        self:check(legend.war == war, "it belongs to its war")
        local admiral = model.figures[legend.victor]
        self:check(admiral and Legends.isAdmiral(admiral) and admiral.faction == a.id, "it knows the winning admiral")
        legend = legends[legend.next]
    end
    self:check(table.concat(places, " ") == "3 4 5 5", "the trail runs in year order to the capital (%s)",
        table.concat(places, " "))
    self:check(table.concat(years, " ") == "101 104 107 107", "each has its outcome's year (%s)", table.concat(years,
        " "))
    self:check(legends[1].outcome == Outcome.Conquest and legends[3].outcome == Outcome.Capital
        and legends[4].kind == Kind.Capital, "their outcomes are the history's")
    self:check(legends[1].lost[1] > legends[1].lost[2], "the losers lost the most (%.0f, %.0f)", legends[1].lost[1],
        legends[1].lost[2])
    self:check(Legends.title(legends[1]):find(", 101$") ~= nil, "its title has the year (%s)",
        Legends.title(legends[1]))
    self:check(Legends.ofRemnant(model, field) == legends[1], "its battlefield finds it")
    self:check(ofWars(Legends.at(model, 5)) == 2 and ofWars(Legends.at(model, 1)) == 0, "a system finds its own")
    for _, l in ipairs(legends) do Log.Info("LegendsTest: %s: %s", l.kind, Legends.title(l)) end
end

function LegendsTest:otherEnds()
    local big = RULES.fleetShips.value
    local model, a, b = atWar(4, 5)
    fight(model, a, b, 3, 101, big * 30, big * 20, false)
    local legends = legendsOf(model)
    local last = lastEnd(legends)
    self:check(last.kind == Kind.Fleet and last.system == 3 and last.sides[1] == b.id,
        "a side that lost enough ends the trail at its lost fleet (%s)", last.kind)
    self:check(legends[1].outcome == Outcome.Battle, "a battle that settled nothing is one")

    model, a, b = atWar(5, 5)
    fight(model, a, b, 3, 101, 650, 650, false)
    legends = legendsOf(model)
    last = lastEnd(legends)
    self:check(last.kind == Kind.Cache and (last.system == 2 or last.system == 4),
        "else at a cache a jump away (%s in %d)", last.kind, last.system)

    -- Many battles of one war the annals tell of; without the annals, the costliest and those that cost at
    -- least half as much.
    local most = RULES.maxPerWar.value
    model, a, b = atWar(6, most + 4)
    for id = 2, most + 3 do
        local share = id <= 4 and 1 or 0.4
        fight(model, a, b, id, 100 + id, (4000 - id) * share, 2000 * share, true)
    end
    local function named()
        local n = 0
        for _, l in ipairs(model.legends) do
            if l.notable and l.kind == Kind.Battle then n = n + 1 end
        end
        return n
    end
    legendsOf(model)
    self:check(named() == most, "a war names at most %d battles (%d)", most, named())
    Legends.compile(model, { notable = {} })
    self:check(named() == 3, "without notable events those near the costliest are named (%d)", named())
end

function LegendsTest:history()
    local options = { systems = 60, annals = false, legends = false }
    local model = History.runOnGalaxy(nil, 11, 500, options)
    local plain = History.runOnGalaxy(nil, 11, 500, options)
    local clock = TimeStamp.Now()
    Legends.compile(model)
    local seconds = clock:getElapsed()
    Log.Info("LegendsTest: %d legends of %d events and %d remnants in %.1f ms", #model.legends, #model.events,
        #model.remnants, seconds * 1000)
    self:check(#model.legends > 0, "a history leaves legends")
    local ok, where = same(model.events, plain.events)
    self:check(ok, "the events are the same with and without the legends (%s)", tostring(where))
    ok, where = same(model.factions, plain.factions)
    self:check(ok, "so are the factions and their streams (%s)", tostring(where))
    ok, where = same(model.figures, plain.figures)
    self:check(ok, "so are the figures (%s)", tostring(where))
    Legends.compile(plain)
    ok, where = same(model.legends, plain.legends)
    self:check(ok, "two runs give the same legends (%s)", tostring(where))

    local broken, unnamed, voiced = 0, 0, {}
    for id, l in ipairs(model.legends) do
        local alone, placeless = l.kind == Kind.Cradle or l.kind == Kind.Flagship, l.kind == Kind.Flagship
        if l.id ~= id or #l.sides ~= (alone and 1 or 2) then broken = broken + 1 end
        if not (model.systems[l.system] or (placeless and not l.system)) then broken = broken + 1 end
        if l.notable and (not l.name or l.name:find("[{}]")) then unnamed = unnamed + 1 end
        if l.notable then voiced[Legends.voiceOf(model, l)] = true end
        local after = l.next and model.legends[l.next]
        if l.next and not (after and after.id > id and after.war == l.war) then broken = broken + 1 end
        if l.notable and l.kind == Kind.Battle and not l.next then broken = broken + 1 end
        -- A founding names no place: the faction's cradle is where it rose.
        local place = l.event and (model.events[l.event].place
            or l.kind == Kind.Cradle and model.factions[l.sides[1]].cradle) or nil
        if l.event and place ~= l.system then broken = broken + 1 end
    end
    self:check(broken == 0, "every legend is where its event was, and its trail runs on (%d not)", broken)
    self:check(unnamed == 0, "every notable legend has a whole name (%d not)", unnamed)
    self:check(next(voiced) ~= nil, "they are told in the losers' voices")
    self:telling(model, plain)
    self:save(model)
    self:liveFights(model)
end

---What a battle's site and its captains tell (`LegendTeller`).
function LegendsTest:telling(model, plain)
    local Teller, Narrator = History.LegendTeller, History.Narrator
    local broken, silent, changed, alike, untold, mixed, entries = 0, 0, 0, 0, 0, 0, {}
    for id, l in ipairs(model.legends) do
        if Legends.isTrailEnd(l) then
            local lines = Teller.site(model, l)
            local last = lines[#lines]
            if #lines < 2 or last:find("[{}]") or not last:find("^%u") then untold = untold + 1 end
        elseif l.kind == Kind.Battle and l.notable then
            local text = table.concat(Teller.site(model, l), "\n")
            local whole = text:find(tostring(math.floor(l.year)), 1, true)
                and text:find(Narrator.factionName(model, l.sides[2]), 1, true)
                and text:find(Narrator.systemName(model, l.system), 1, true)
            for _, figure in ipairs({ l.victor or l.defender, l.defender or l.victor }) do
                whole = whole and text:find(Narrator.figureName(model, figure), 1, true)
            end
            if not whole or text:find("[{}]") then broken = broken + 1 end
            if text ~= table.concat(Teller.site(plain, plain.legends[id]), "\n") then changed = changed + 1 end
            for side = 1, 2 do
                local one, two = Teller.captain(model, l, side, 1), Teller.captain(model, l, side, 2)
                if not (one and two) or one:find("[{}]") then silent = silent + 1 end
                if one == two then alike = alike + 1 end
                -- An entry's number stands for it: on every visit, and for no other.
                for nth = 1, 12 do
                    local line, key = Teller.captain(model, l, side, nth)
                    local said = string.format("%d %d %s", id, side, line)
                    local _, again = Teller.captain(plain, plain.legends[id], side, nth)
                    if key ~= again or (entries[key] or said) ~= said then mixed = mixed + 1 end
                    if (entries[said] or key) ~= key then mixed = mixed + 1 end
                    entries[key], entries[said] = said, key
                end
            end
        end
    end
    self:check(broken == 0, "each battle's telling has its year, place, winners and admirals (%d not)", broken)
    self:check(changed == 0, "and reads the same again (%d not)", changed)
    self:check(mixed == 0, "each captain's entry has a number of its own (%d not)", mixed)
    self:check(untold == 0, "each trail's end tells its war and what was left (%d not)", untold)
    self:check(silent == 0, "each side's captains left an entry (%d not)", silent)
    self:check(alike == 0, "and two of a side say different things (%d not)", alike)
end

---Saves and loads the model as the game does, and as a save from before legends.
function LegendsTest:save(model)
    local Genesis = require("Modules.History").Genesis
    local SaveFile = require("SaveFile")
    require("Modules.History.Save")
    local section = require("Core.Save.SaveGame").sections.history
    local ctx = require("Core.Save.SaveContext")("load")
    local before = Genesis.last
    Genesis.last = { years = 500, seconds = 0, events = model.events, model = model }
    local data = SaveFile.decode(SaveFile.encode(section.save()))
    section.load(data, ctx)
    local ok, where = same(Genesis.last.model.legends, model.legends)
    self:check(ok, "the legends save and load the same (%s)", tostring(where))

    data = SaveFile.decode(SaveFile.encode(section.save()))
    data.model.legends = nil
    for _, r in ipairs(data.model.remnants) do r.lostA, r.lostB = nil, nil end
    section.load(data, ctx)
    local old = Genesis.last.model
    self:check(#old.legends == #model.legends, "a save from before legends gets them (%d, %d)", #old.legends,
        #model.legends)
    local split = true
    for _, r in ipairs(old.remnants) do
        if r.kind == model.Remnant.Battlefield then split = split and r.lostA == r.amount * 0.5
            and r.lostB == r.lostA end
    end
    self:check(split, "its battlefields' losses are split evenly")
    Genesis.last = before
end

---The running game's fights: one fight over several ticks is one legend, and one after a pause another.
function LegendsTest:liveFights(model)
    local LiveLegends = History.LiveLegends
    local before, least = #model.legends, Legends.setting("minShips")
    local function tick(lost, player)
        if lost then
            LiveLegends.fought(model, { system = 1, sides = player and { 1 } or { 1, 2 }, player = player,
                lost = player and { lost } or { lost, 1 } })
        end
        LiveLegends.endTick(model)
        return #model.legends - before
    end
    self:check(tick(least / 2) == 0, "half a legend's losses make none")
    self:check(tick(least / 2) == 1, "the other half in the next tick makes one")
    local first = model.legends[before + 1]
    self:check(first.live and first.notable and first.name ~= nil and first.lost[1] == least and first.lost[2] == 2,
        "with the losses of both (%s, %s)", tostring(first.name), tostring(first.lost[1]))
    self:check(tick(5) == 1 and first.lost[1] == least + 5, "what follows adds to it (%s)", tostring(first.lost[1]))
    tick()
    self:check(#model.fights == 0, "a tick without a loss ends it")
    self:check(tick(least - 2) == 1, "the next fight starts from nothing")
    self:check(tick(least, true) == 2, "the player's own is counted apart")
    self:check(model.legends[before + 2].who ~= nil, "and named after them (%s)",
        tostring(model.legends[before + 2].name))
    tick()
    tick()
    self:check(tick(least) == 3 and first.lost[1] == least + 5, "a later battle is one of its own")
    local at
    for _, x in ipairs({ 900, 10, 12, 500, 11, 9, 800 }) do at = LiveLegends.mark(at, x, 0, 0, 1, 20) end
    self:check(at[1] == 12, "a fight is where most ships were lost (%s)", at[1])
end

function LegendsTest:onInit()
    self.passed, self.failed = 0, 0
    self:capitalWar()
    self:otherEnds()
    self:history()
    Log.Info("LegendsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return LegendsTest
