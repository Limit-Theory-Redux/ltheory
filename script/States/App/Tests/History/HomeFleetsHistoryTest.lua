-- Checks the home fleets of the history (`Shared/History/Civ/HomeFleetProcess`, doc/script/history.md), without a
-- game:
-- - they begin once, on the history's present: the realms rich enough keep whole groups at systems they govern, the
--   first where their leader lives, no more than two in one system; pirate realms keep none; no realm's fleet
--   changes, and the systems' ships still add up to it;
-- - the seeding builds them ship for ship, apart from the rest of a faction's ships;
-- - their upkeep comes out of the treasury and no realm that keeps them goes broke of it;
-- - a battle costs them their share of the ships, and what is lost is built again at its pace, the largest first;
-- - what a realm can pay for: nothing, a frigate squadron, a cruiser group, then a battleship's; one it has it keeps
--   as it is;
-- - in the system the player is in they change through the live game only (`Mind.tick`), and an older game's there
--   come when the player has left;
-- - an officer without another post leads each, the same one at every visit, and no visit costs a realm an officer;
-- - the same history gives the same home fleets, and they cost little of a step.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr History/HomeFleetsHistoryTest
local Application = require("States.Application")
local History = require("Shared.History")
local HomeFleets = require("Shared.History.HomeFleets")
local Order = require("Shared.History.Civ.OrderProcess")
local Seeder = require("Shared.History.Seeder")
local Mind = require("Shared.Strategy.Mind")
local Signals = require("Shared.Strategy.Signals")
local StrategyConfig = require("Config.Economy.StrategyConfig")

---@class HomeFleetsHistoryTest: Application
local HomeFleetsTest = Subclass("HomeFleetsHistoryTest", Application)

local SYSTEMS, YEARS, SEED = 80, 1200, 11
-- A tick of the live history, in years.
local TICK = 600 / StrategyConfig.yearS

function HomeFleetsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("HomeFleetsHistoryTest: FAILED: " .. what, ...)
    end
    return ok
end

---@param begun boolean Whether its home fleets are set up
---@return CivModel
local function history(begun)
    local model = History.runOnGalaxy(nil, SEED, YEARS, { systems = SYSTEMS })
    if begun then model:process("homefleet"):begin(model) end
    return model
end

---Every home fleet: { system, holding, faction } each, in system order.
local function homes(model)
    local list = {}
    for _, s in ipairs(model.systems) do
        for _, h in ipairs(s.holdings) do
            if h.home then list[#list + 1] = { s = s, h = h, f = model.factions[h.faction] } end
        end
    end
    return list
end

---The first home fleet with a ship of the largest kind.
local function largest(model)
    for _, e in ipairs(homes(model)) do
        if (e.h.home.ships[HomeFleets.kinds()[1]] or 0) > 0 then return e end
    end
    error("no large home fleet")
end

---Them all as text, to compare two histories by.
local function told(model)
    local lines = {}
    for _, e in ipairs(homes(model)) do
        local ships = {}
        for _, kind in ipairs(HomeFleets.kinds()) do ships[#ships + 1] = tostring(e.h.home.ships[kind] or 0) end
        lines[#lines + 1] = string.format("%d:%d:%s:%s", e.s.id, e.f.id, table.concat(e.h.home.groups, "+"),
            table.concat(ships, ","))
    end
    return table.concat(lines, " ")
end

function HomeFleetsTest:beginning()
    local model = history(false)
    self:check(#homes(model) == 0, "the history before the game knows no home fleets")
    local fleets = {}
    for _, f in ipairs(model:territory()) do fleets[f.id] = f.fleet end
    self:check(model:process("homefleet"):begin(model), "they begin")
    self:check(not model:process("homefleet"):begin(model), "once")
    local list, seats, first = homes(model), 0, {}
    if not self:check(#list >= 3, "several realms keep them (%d)", #list) then return end
    for _, e in ipairs(list) do
        local name, home = e.f.name, e.h.home
        self:check(e.s.owner == e.f.id and e.h.stations >= 1, "%s keeps its at a system it governs", name)
        self:check(not Order.isFreehold(e.f), "%s is no pirate realm", name)
        self:check(#home.groups == 1 or (#home.groups == 2 and e.s.id == e.f.seat), "no more than two of %s's in one",
            name)
        self:check(HomeFleets.worthAt(e.h) == HomeFleets.worth(HomeFleets.shipsOf(home.groups)), "%s's are whole", name)
        self:check(e.h.fleet >= HomeFleets.worthAt(e.h) - 1e-6, "%s's are among its ships there", name)
        first[e.f.id] = first[e.f.id] or e.s.id == e.f.seat
        if e.s.id == e.f.seat then seats, first[e.f.id] = seats + 1, true end
    end
    for id, atSeat in pairs(first) do
        local seat = model.systems[model.factions[id].seat or 0]
        local governs = seat and seat.owner == id
        self:check(atSeat or not governs, "%s keeps one where its leader lives", model.factions[id].name)
    end
    local byFaction = model:holdingsByFaction()
    for id, fleet in pairs(fleets) do
        local there = 0
        for _, entry in ipairs(byFaction[id] or {}) do there = there + entry[2].fleet end
        self:check(model.factions[id].fleet == fleet, "%s has the fleet it had", model.factions[id].name)
        self:check(math.abs(there - fleet) <= fleet * 0.001 + 1e-6, "and it is all in its systems (%.2f of %.2f)",
            there, fleet)
    end
    self:check(told(model) == told(history(true)), "the same history gives the same home fleets")
    Log.Info("HomeFleetsHistoryTest: %d systems with home fleets, %d of them seats: %s", #list, seats, told(model))
end

function HomeFleetsTest:seeding()
    local model = history(true)
    local e = largest(model)
    local stations = {}
    for i = 1, 9 do
        stations[i] = { kind = i == 1 and "Shipyard" or "Refinery", planet = 1, angleDeg = 0, radii = 5,
            heightRadii = 0 }
    end
    local layout = { oreFields = {}, factions = {
        { type = Enums.FactionType.Empire, seed = 5, haulers = 4, miners = 2, fighters = 2, stations = stations } } }
    local seeded, taken = Seeder.seed(model, layout, e.s.id)
    local plan, was
    for i, t in ipairs(taken.factions) do
        if t.faction.id == e.f.id then plan, was = seeded.factions[i], t end
    end
    if not self:check(plan ~= nil and plan.groups ~= nil, "the seeding brings the home fleet") then return end
    local ships = {}
    for _, group in ipairs(plan.groups) do
        self:check(group.id == e.h.home.groups[group.slot], "group %d is a %s", group.slot, group.id)
        for _, s in ipairs(group.ships) do ships[s.kind] = (ships[s.kind] or 0) + s.count end
    end
    self:check(HomeFleets.worth(ships) == HomeFleets.worthAt(e.h), "ship for ship")
    self:check(math.abs(was.heldFleet + HomeFleets.worthAt(e.h) - e.h.fleet) < 1e-6,
        "and the rest of its ships besides")
end

function HomeFleetsTest:upkeep()
    local model = history(true)
    local process = model:process("homefleet")
    for _, e in ipairs(homes(model)) do
        local cost, before = 0, e.f.treasury
        for _, entry in ipairs(model:holdingsByFaction()[e.f.id]) do
            if entry[2].home then cost = cost + HomeFleets.upkeep(entry[2].home.ships) end
        end
        local income = HomeFleets.income(model, e.f, model:holdingsByFaction()[e.f.id])
        self:check(cost <= income * HomeFleets.incomeShare + 1, "%s's cost %.0f %% of its income", e.f.name,
            100 * cost / income)
        if not self:check(cost > 0, "%s's cost something", e.f.name) then break end
        process:keep(e.f, model:holdingsByFaction()[e.f.id], nil, TICK)
        self:check(math.abs(before - e.f.treasury - cost * TICK) < 1, "a tick of it comes out of the treasury")
    end
    model:run(5, 0.05)
    for _, e in ipairs(homes(model)) do
        self:check(e.f.treasury > 0, "%s still has money after five years", e.f.name)
    end
end

---The groups a realm keeps by its income, with a fleet and a treasury for any.
function HomeFleetsTest:sizes()
    local none = { large = 0, middle = 0, small = 0 }
    local _, large = HomeFleets.groupOf(HomeFleets.large)
    local _, middle = HomeFleets.groupOf(HomeFleets.middle)
    local _, small = HomeFleets.groupOf(HomeFleets.small)
    local function keeps(budget, has)
        local n, lesser = HomeFleets.afford(budget / HomeFleets.incomeShare, 1e15, 1e6, has or none)
        return string.format("%d %s", n, tostring(lesser))
    end
    self:check(keeps(math.min(middle, small) * 0.9) == "0 nil", "a poor realm keeps none")
    self:check(keeps(small * 1.05) == "0 Squadron", "one a little richer a squadron (%s)", keeps(small * 1.05))
    local middling = middle * HomeFleets.middleFrom * 1.05
    self:check(middling < large and keeps(middling) == "0 Cruiser", "a middling one a cruiser's (%s)", keeps(middling))
    self:check(keeps(large * 1.05) == "1 nil", "a rich one a battleship's (%s)", keeps(large * 1.05))
    self:check(keeps(large + small * 1.05) == "1 Squadron", "and a squadron with what is left")
    self:check(keeps(middling, { large = 0, middle = 0, small = 1 }) == "0 Squadron", "a squadron stays a squadron")
    self:check(keeps(middle * 0.9, { large = 0, middle = 1, small = 0 }) == "0 Cruiser",
        "and a cruiser's stays through a leaner time")
end

function HomeFleetsTest:losses()
    local model = history(true)
    local process = model:process("homefleet")
    local e = largest(model)
    local home, whole = e.h.home, HomeFleets.worthAt(e.h)
    local kinds = HomeFleets.kinds()
    -- Half its ships there lost: half of the home fleet, the lightest first.
    HomeFleets.suffer(e.h, e.h.fleet / 2, e.h.fleet)
    process:build(home, 0)
    local left = HomeFleets.worthAt(e.h)
    self:check(left < whole and left >= math.floor(whole / 2), "a battle takes its share of them (%d of %d left)", left,
        whole)
    self:check((home.ships[kinds[#kinds]] or 0) == 0, "the lightest first")
    -- (With what is lost of a ship that still flies.)
    local hours = (whole - left - home.work) / HomeFleets.hullsPerHour
    process:build(home, hours * 0.5 / HomeFleets.hoursPerYear)
    self:check(HomeFleets.worthAt(e.h) < whole, "they are not back at once")
    process:build(home, hours * 0.51 / HomeFleets.hoursPerYear)
    self:check(HomeFleets.worthAt(e.h) == whole, "but in time (%.1f h)", hours)
    home.ships = {}
    process:build(home, 9.5 / HomeFleets.hullsPerHour / HomeFleets.hoursPerYear)
    self:check((home.ships[kinds[1]] or 0) == 1, "the largest is built first")
end

---The live faction of a holding, as the game would report it.
local function live(e, ships, home)
    return { faction = e.f.id, stations = e.h.stations, ships = ships, home = home, heldStations = e.h.stations,
        heldFleet = ships, seededStations = e.h.stations, seededShips = ships, shipWorth = 1 }
end

function HomeFleetsTest:liveSystem()
    local model = history(true)
    local e = largest(model)
    model:process("strategy").live = e.s.id
    local rest = e.h.fleet - HomeFleets.worthAt(e.h)
    local fleet, lost = e.f.fleet, HomeFleets.kinds()[1]
    local ships = DeepClone(e.h.home.ships)
    ships[lost] = ships[lost] - 1
    local hull = HomeFleets.worth({ [lost] = 1 })
    local none = { keys = {}, counts = {}, values = {} }
    local signals = {}
    for _, def in ipairs(Signals.Defs) do signals[def.id] = none end
    signals["war.homeShipLost"] = { keys = { Signals.pack(e.f.id, e.s.id) }, counts = { 1 }, values = { hull } }
    local state = { grown = {}, ticks = 0 }
    local function tick(years)
        Mind.tick(model, state, { system = e.s.id, live = { live(e, rest, DeepClone(ships)) }, signals = signals,
            years = years, lossAt = {}, routes = {} }, StrategyConfig)
    end
    tick(0)
    self:check(math.abs(fleet - e.f.fleet - hull) < 1e-6, "a %s lost here costs the realm its %d hulls once",
        lost, hull)
    signals["war.homeShipLost"] = none
    for _ = 1, 20 do tick(TICK) end
    self:check((e.h.home and e.h.home.ships[lost] or -1) == ships[lost], "it is not built again but by the live game")
    self:check(math.abs(e.h.fleet - rest - HomeFleets.worth(ships)) < 1e-6, "and the holding is what the live game has")
    -- An older game, saved here
    local old = history(false)
    old:process("homefleet"):begin(old, e.s.id)
    local h = old:holding(old.systems[e.s.id], e.f.id)
    self:check(h.home ~= nil and h.home.awaited and HomeFleets.worthAt(h) == 0, "in an older game none is here yet")
    self:check(#homes(old) == #homes(history(true)), "but everywhere else")
    old:process("homefleet"):left(old, e.s.id)
    self:check(not h.home.awaited and HomeFleets.worthAt(h) == HomeFleets.worth(HomeFleets.shipsOf(h.home.groups)),
        "it is when the player has left")
    h.home.chest = 5000
    old:process("homefleet"):left(old, e.s.id)
    self:check(h.home.chest == nil, "and what was held here for a ship on order is not")
end

---Who leads the home fleets, visit after visit.
function HomeFleetsTest:officers()
    local model = history(true)
    local strategy = model:process("strategy")
    local led, without = 0, 0
    for _, e in ipairs(homes(model)) do
        for _, goal in ipairs(e.f.plan and e.f.plan.goals or {}) do goal.officer = nil end
        local before, first = table.concat(e.f.officers or {}, " "), nil
        for visit = 1, 5 do
            local officer = strategy:homeOfficer(model, e.f, e.s.id)
            if not officer then break end
            strategy:enlist(model, e.f, officer, e.s.id)
            first = first or officer
            self:check(officer == first, "%s has the same admiral on visit %d", e.s.name, visit)
        end
        self:check(table.concat(e.f.officers or {}, " ") == before, "%s keeps its officers", e.f.name)
        if first then led = led + 1 else without = without + 1 end
    end
    self:check(led > 0, "officers lead %d home fleets, %d have none", led, without)
    -- Two of one realm have an admiral each, and one who died or was relieved is replaced.
    local by = {}
    for _, e in ipairs(homes(model)) do
        local id = e.h.admiral
        self:check(not id or not by[id], "nobody leads two of them")
        if id then by[id] = e end
    end
    for id, e in pairs(by) do
        model.figures[id].relieved = model.year
        local after = strategy:homeOfficer(model, e.f, e.s.id)
        self:check(not after or after.id ~= id, "one who was relieved has the post no more")
    end
    Log.Info("HomeFleetsHistoryTest: officers lead %d home fleets, %d have none", led, without)
end

function HomeFleetsTest:cost()
    local model = history(true)
    model.timings = {}
    model:run(2, 0.01)
    local all = 0
    for _, seconds in pairs(model.timings) do all = all + seconds end
    Log.Info("HomeFleetsHistoryTest: %.3f ms a step of %.3f", model.timings.homefleet / 200 * 1000, all / 200 * 1000)
    self:check(model.timings.homefleet < all * 0.5, "they cost less than half of a step")
end

function HomeFleetsTest:onInit()
    self.passed, self.failed = 0, 0
    for _, part in ipairs({ "beginning", "seeding", "upkeep", "sizes", "losses", "liveSystem", "officers", "cost" }) do
        local ok, err = pcall(self[part], self)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("HomeFleetsHistoryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return HomeFleetsTest
