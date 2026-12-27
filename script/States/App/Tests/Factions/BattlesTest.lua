-- Battles (`BattleSystem`, `BattleReports`, doc/script/battles.md). Checks the sums alone first: who is on
-- which side, and how strengths compare. Then starts the Galaxy scenario with a history and, far from
-- everyone, lets two hostile bands of fighters meet, eight against four:
-- - it is found as one battle with two sides, the larger one stronger and ahead;
-- - nobody told of it, so the player knows nothing, the maps show no mark, and a comparison with it says so;
-- - a trader near it tells of it: a guess with its age, and a mark on the map;
-- - the player's ship comes close: what its sensor makes out, as it is now;
-- - the player shoots at one side: their ship is counted in the battle, and the strengths are as they are,
--   the window reads both sides' ships, and the player's ship is compared with them;
-- - with weaker hulls the fight is fought out: the side that was ahead wins, and the battle and its mark end.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/BattlesTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local NameComponent = require('Modules.Core.Components.NameComponent')
local Celestial = require('Modules.CelestialObjects.Components')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local BattleSystem = require('Modules.Factions.Systems.BattleSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local BattleReports = require('Modules.Player.Managers.BattleReports')
local FleetOdds = require('Modules.Player.Managers.FleetOdds')
local MapBattles = require('Modules.Map.MapBattles')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local BattleSides = require('Shared.Combat.BattleSides')
local CombatPower = require('Shared.Combat.CombatPower')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local WorldEvents = require('Shared.Helpers.WorldEvents')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local SimPacing = require('States.App.Tests.Support.SimPacing')
local Game = require('States.App.LTheoryRedux')

local BattlesTest = Subclass("BattlesTest", Game)

-- Simulated seconds a step may take, and the fight to its end.
local STEP_S, FIGHT_S = 90, 600
local TIME_SCALE = 4
local MANY, FEW = 8, 4
-- The fighters' hulls: strong enough to last through the checks, then weak enough to fight it out.
local STRONG, WEAK = 1e6, 300

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
BattlesTest.autostartScenario = scenario
BattlesTest.autostartSeed = 7

function BattlesTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("BattlesTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BattlesTest: FAILED: " .. what, ...)
    end
    return ok
end

function BattlesTest:finish()
    self.done = true
    for _, unsubscribe in ipairs(self.unsubscribe or {}) do unsubscribe() end
    Log.Info("BattlesTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- The sums alone -------------------------------------------------------------------------------------

---The groups' sides as text: "a+b | c", each side's teams in order.
local function sidesText(group)
    local sides = {}
    for i, side in ipairs(group.sides) do
        local teams = {}
        for j, team in ipairs(side) do teams[j] = tostring(team) end
        sides[i] = table.concat(teams, "+")
    end
    return table.concat(sides, " | ")
end

function BattlesTest:checkSides()
    local ships, duels = {}, {}
    local function ship(id, team, x) ships[id] = { id = id, team = team, x = x or 0, y = 0, z = 0 } end
    for id = 1, 5 do ship(id, 1) end
    for id = 6, 9 do ship(id, 2) end
    for i = 1, 4 do duels[i] = { i, i + 5 } end
    duels[5] = { 5, 6 }
    local function never() return false end
    local groups = BattleSides.groups(ships, duels, never, 50)
    self:check(#groups == 1, "single fights at one place are one: %d groups", #groups)
    -- Ship 5 helps ship 1 against ship 6: the two are one fight.
    for id = 1, 9 do ships[id].x = (id == 5 and 1 or id < 5 and id or id - 5) * 100 end
    groups = BattleSides.groups(ships, duels, never, 50)
    self:check(#groups == 4, "far from each other they are fights of their own: %d groups", #groups)
    for id = 1, 9 do ships[id].x = 0 end

    -- The player and a third faction help one side each, a fourth fights both; another pair is 100 away.
    ship(10, "player")
    ship(11, 3)
    ship(12, 4)
    ship(20, 1, 100)
    ship(21, 2, 100)
    for _, duel in ipairs({ { 10, 7 }, { 11, 1 }, { 12, 2 }, { 12, 8 }, { 20, 21 } }) do duels[#duels + 1] = duel end
    groups = BattleSides.groups(ships, duels, never, 50)
    self:check(#groups == 2 and #groups[1].ships == 12, "fights of the same teams near each other are one: %d groups",
        #groups)
    local text = sidesText(groups[1])
    self:check(text == "1+player | 2+3 | 4", "each helps whom it fights beside: %s", text)
    self:check(#BattleSides.groups(ships, duels, never, 200) == 1, "a wider reach joins the pair farther off")
end

function BattlesTest:checkStrength()
    local hit = { small = 0.6, medium = 1, large = 1 }
    local function fleet(n, rate, staying, size)
        local ships = {}
        for i = 1, n do ships[i] = { rate = rate, staying = staying, size = size or "small" } end
        return ships
    end
    local one, ten, twenty = fleet(1, 30, 600), fleet(10, 30, 600), fleet(20, 30, 600)
    local ratio = CombatPower.strength(twenty, ten, hit) / CombatPower.strength(ten, twenty, hit)
    self:check(math.abs(ratio - 2) < 1e-6, "twice the ships are twice as strong (%.2f)", ratio)
    local hurt = CombatPower.strength(fleet(10, 30, 300), ten, hit) / CombatPower.strength(ten, ten, hit)
    self:check(hurt < 0.75 and hurt > 0.6, "at half their hulls ships are weaker (%.2f)", hurt)
    self:check(CombatPower.strength(fleet(1, 120, 13000, "medium"), one, hit) > CombatPower.strength(one, one, hit) * 5,
        "a frigate is worth more than five fighters")
    -- Light guns (300 of the 400, 50 a second each, a quarter of it on a large ship) count against what one of them
    -- brings down in 300 s only: fighters, and a large ship with less than 3750 left.
    local gun = { rate = 50, shieldRate = 50, hullRate = 50, toLarge = 0.25, mostS = 300 }
    local light = { { rate = 400, light = 300, lightGun = gun, staying = 9000, size = "large" } }
    local large = fleet(1, 100, 9000, "large")
    local full = fleet(1, 400, 9000, "large")
    self:check(math.abs(CombatPower.strength(light, large, hit) / CombatPower.strength(full, large, hit) - 0.5) < 1e-6
        and CombatPower.strength(light, ten, hit) == CombatPower.strength(full, ten, hit),
        "light guns don't count against a whole large ship, and do against fighters")
    local dying = fleet(1, 100, 3000, "large")
    local due = math.sqrt((100 + 300 / 4) / 400)
    self:check(math.abs(CombatPower.strength(light, dying, hit) / CombatPower.strength(full, dying, hit) - due) < 1e-6,
        "and count with the share they do against one that is nearly lost")
    -- A large hull is hit less the narrower it is, down to a share; the others go by their size class.
    local narrow = { share = 0.6, radiusM = 180, fullM = 380 }
    local function hitOn(size, radiusM) return CombatPower.hitOn(size, radiusM, hit, narrow) end
    self:check(hitOn("large", 170) == 0.6 and math.abs(hitOn("large", 280) - 0.8) < 1e-6 and hitOn("large", 900) == 1
        and hitOn("medium", 110) == 1 and hitOn("small", 12) == 0.6, "a narrow large hull is hit less than a wide one")
    local slim = fleet(1, 100, 9000, "large")
    slim[1].hit = 0.6
    self:check(math.abs(CombatPower.strength(full, slim, hit) / CombatPower.strength(full, large, hit)
        - math.sqrt(0.6)) < 1e-6, "and a side is as much weaker against it")
    self:check(CombatPower.balance(10, 10) == 0.5 and CombatPower.standing(0.5, 0) == 0, "even strengths: even")
    self:check(CombatPower.standing(CombatPower.balance(20, 10), 0) == 2, "twice as strong: far ahead")
    self:check(CombatPower.standing(0.5, -0.2) < 0, "an even fight that is going badly: behind")
end

-- In the game ----------------------------------------------------------------------------------------

---@param at Position
---@param dx number Metres
---@param dy number|nil
---@param dz number|nil
local function off(at, dx, dy, dz)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"),
        at.y + ScaleConfig:toGameUnits(dy or 0, "starSystem"), at.z + ScaleConfig:toGameUnits(dz or 0, "starSystem"))
end

local function setHull(ship, hull)
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(hull)
    health:setCurrentHealth(hull)
end

function BattlesTest:movePlayer(at)
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The player's ship to 3 km from the middle of the fight, wherever it has moved to.
function BattlesTest:joinFight()
    local battle = self:battle()
    self:movePlayer(battle and off(battle, 0, 0, 3000) or off(self.at, 0, 0, 3000))
end

---What the player's sensor makes of the fight's ships, for a check that failed.
---@return string
function BattlesTest:sensorTells()
    local sensor = self.playerShip:get(require('Modules.Sensors.Components').Sensor)
    local battle = self:battle()
    if not sensor or not battle then return "no " .. (sensor and "battle" or "sensor") end
    local views, told = {}, {}
    for _, view in ipairs(sensor:getObjects() or {}) do
        if view.entity then views[view.entity.id] = view end
    end
    for _, side in ipairs(battle.sides) do
        for _, ship in ipairs(side.ships) do
            local view = views[ship.id]
            local reading = view and sensor:getReadings()[view]
            local km = view and math.sqrt(view.pos.x ^ 2 + view.pos.y ^ 2 + view.pos.z ^ 2) / 1000
            told[#told + 1] = view and string.format("%s at %.0f km (%s)", reading and reading.tier or "-", km,
                tostring(reading and reading.why)) or "unheard"
        end
    end
    return table.concat(told, "; ")
end

---`n` fighters of `leader`'s on a patrol round the middle.
function BattlesTest:band(leader, n, x)
    local ships = {}
    for i = 1, n do
        local ship = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = leader, economy = false,
            position = off(self.at, x, (i - n / 2) * 400) })
        ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { off(self.at, 1000), off(self.at, -1000) }))
        setHull(ship, STRONG)
        ships[i] = ship
    end
    return ships
end

---The battle the test's fighters are in.
---@return Battle|nil, BattleSide|nil many, BattleSide|nil few
function BattlesTest:battle()
    for _, battle in ipairs(BattleSystem:getBattles()) do
        local many, few
        for _, side in ipairs(battle.sides) do
            if side.teams[self.many.id] then many = side end
            if side.teams[self.few.id] then few = side end
        end
        if many and few then return battle, many, few end
    end
    return nil
end

function BattlesTest:marks()
    local n = 0
    MapBattles.addMarks(function(e) if self.id and e.battle == self.id then n = n + 1 end end)
    return n
end

function BattlesTest:go(step)
    Log.Info("BattlesTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function BattlesTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

---Whether a step's time is over: then its check fails and the test ends.
function BattlesTest:tooLong(what, limit)
    if self:elapsed() < (limit or STEP_S) then return false end
    self:check(false, "%s within %d s", what, limit or STEP_S)
    self:finish()
    return true
end

---The name of the station, planet or moon nearest the battle.
function BattlesTest:nearestPlace()
    local best, near = nil, math.huge
    local Station = require('Modules.Constructs.Components').SpaceStation
    for _, kind in ipairs({ Station, Celestial.Planet, Celestial.Moon }) do
        for entity in Registry:view(kind) do
            local name = entity:get(NameComponent)
            local d = name and name:getOwnName() and EntityPosition.Get(entity):distance(self.at)
            if d and d < near then best, near = name:getOwnName(), d end
        end
    end
    return best
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    self:checkSides()
    self:checkStrength()
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and (not self.entry or entry.entity.id < self.entry.entity.id) then
            self.entry = entry
        end
    end
    if not self:check(self.entry ~= nil, "a faction is here") then return self:finish() end
    -- Away from everyone else: two bands of marauders, whom nobody would hear of a fight from.
    self.at = off(EntityPosition.Get(self.playerShip), 0, 3e6)
    setHull(self.playerShip, 1e8)
    local manyLeader, fewLeader
    self.many, manyLeader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 41, credits = 0 })
    self.few, fewLeader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 42, credits = 0 })
    FactionManager:setBaseline(self.many, self.few, -1)
    FactionManager:setRelation(self.many, self.few, -1)
    self.manyShips, self.fewShips = self:band(manyLeader, MANY, -4000), self:band(fewLeader, FEW, 4000)
    self.unsubscribe = {
        WorldEvents:subscribe("BattleBegun", function(e) self.begun = (self.begun or 0) + 1 self.last = e.battle end),
        WorldEvents:subscribe("BattleEnded", function(e) if e.battle.id == self.id then self.ended = e end end),
    }
    self:go("found")
end

function steps.found(self)
    local battle, many, few = self:battle()
    if not battle or #many.ids + #few.ids < MANY + FEW then
        self:tooLong("the fight is found with all its ships")
        return
    end
    self.id = battle.id
    self:check(#many.ids == MANY and #few.ids == FEW, "%d against %d fighters", #many.ids, #few.ids)
    -- Twice the ships, but each band has guns of its own.
    local function guns(ships)
        local rate = 0
        for _, ship in ipairs(ships) do rate = rate + BattleSystem.weaponRate(ship) end
        return rate
    end
    local ratio = many.strength / few.strength
    local due = math.sqrt(guns(self.manyShips) / guns(self.fewShips) * MANY / FEW)
    self:check(ratio > 1 and math.abs(ratio - due) < 0.1 * due,
        "the larger side is stronger, by its ships and guns (%.0f to %.0f: %.2f, %.2f due)", many.strength,
        few.strength, ratio, due)
    local lead = battle.standing * (battle.sides[1] == many and 1 or -1)
    self:check(lead == 2, "and far ahead (%d)", lead)
    self:go("unknown")
end

function steps.unknown(self)
    if self:elapsed() < 10 then return end
    self:check(self:battle() ~= nil and self:battle().id == self.id, "it goes on as the same battle")
    self:check(BattleReports.reports[self.id] == nil and self:marks() == 0, "nobody told: no report, no mark")
    local odds = FleetOdds:against({ self.playerShip }, self.manyShips[1])
    self:check(odds ~= nil and not odds.known and odds.others == 0, "and their strength is unknown to the player")
    self.trader = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = self.entry.leader, economy = false,
        position = off(self.at, 0, 0, 80e3) })
    setHull(self.trader, STRONG)
    self:go("reported")
end

function steps.reported(self)
    local report = BattleReports.reports[self.id]
    if not report then
        self:tooLong("a trader near it tells of it")
        return
    end
    local a, b = report.sides[1], report.sides[2]
    self:check(report.source == "reported", "told by %s", tostring(report.by))
    self:check(report.place == self:nearestPlace(), "near the place it is nearest to (%s)", tostring(report.place))
    self:check(a.low < a.high and b.low < b.high and a.ships == nil, "a guess: %d to %d against %d to %d",
        a.low, a.high, b.low, b.high)
    local battle = self:battle()
    self:check(battle ~= nil and a.low <= battle.sides[1].strength * 1.05 and a.high >= battle.sides[1].strength * 0.95,
        "the guess holds the strength (%.0f)", battle and battle.sides[1].strength or 0)
    self:check(self:marks() == 1, "the maps mark it")
    self:go("sensed")
end

function steps.sensed(self)
    self:joinFight()
    local report, battle = BattleReports.reports[self.id], self:battle()
    if not battle or not report or report.source == "reported" then
        if self:elapsed() >= STEP_S then
            Log.Info("BattlesTest: the report is %s; the sensor has %s", report and report.source or "none",
                self:sensorTells())
        end
        self:tooLong("the player's sensor sees it")
        return
    end
    local side, real = report.sides[1], battle.sides[1].strength
    self:check(side.low <= real * 1.05 and side.high >= real * 0.95,
        "close by they sense it (%s): %.0f in %.0f to %.0f", report.source, real, side.low, side.high)
    self:check(BattleReports:age(report) < 5, "as it is now (%.1f s old)", BattleReports:age(report))
    local lines = MapBattles.lines({ battle = self.id })
    self:check(#lines >= 5 and lines[3].bar ~= nil, "the map's panel tells it in %d lines", #lines)
    report.at = report.at - 20
    local known = MapBattles.lines({ battle = self.id })[5]
    self:check(known[1]:find("^Last ") ~= nil, "out of sight, it says how old that is: %s %s", known[1], known[2])
    report.at = report.at + 20
    self:go("joined")
end

function steps.joined(self)
    self:joinFight()
    if not self.fired or self:elapsed() - self.fired > 5 then
        self.fired = self:elapsed()
        DamageEvents:report(self.fewShips[1].id, self.playerShip, 1)
    end
    local report, own = BattleReports.reports[self.id], 0
    for _, side in ipairs(report and report.sides or {}) do own = own + side.own end
    if own == 0 then
        self:tooLong("the player's ship is counted in the battle")
        return
    end
    self:check(own == 1, "the player's ship is counted in the battle")
    local battle, exact = self:battle(), report.source == "seen"
    for i, side in ipairs(report.sides) do
        local real = battle and battle.sides[i] and battle.sides[i].strength or 0
        exact = exact and side.low == side.high and side.ships ~= nil and math.abs(side.low - real) <= real * 0.1
    end
    self:check(exact, "in it, the strengths are as they are (%s)", report.source)
    local details, counted, mine, whole = BattleReports:detail(report), 0, 0, true
    for i, detail in ipairs(details or {}) do
        for _, kind in ipairs(detail.kinds) do counted = counted + kind.count end
        mine = mine + #detail.own
        whole = whole and detail.hull > 0.9 and detail.rate > 0 and report.sides[i] ~= nil
    end
    local ships = 0
    for _, side in ipairs(battle and battle.sides or {}) do ships = ships + #side.ships end
    self:check(counted == ships and mine == 1 and whole, "the window counts %d of %d ships, %d the player's", counted,
        ships, mine)
    self:check(#report.track > 1, "it kept how the balance went (%d times)", #report.track)
    local facing = MapBattles.facing(report)
    self:check(facing ~= nil and facing.left.stance == "own", "the player's side is at the left")
    local odds = FleetOdds:against({ self.playerShip }, self.fewShips[1])
    self:check(odds ~= nil and odds.known and odds.own > 0 and odds.high > 0 and FleetOdds.WORDS[odds.standing] ~= nil,
        "the player's ship compared with them: %.0f to %.0f and %d near it", odds and odds.own or 0,
        odds and odds.high or 0, odds and odds.others or 0)
    for _, ships in ipairs({ self.manyShips, self.fewShips }) do
        for _, ship in ipairs(ships) do if Registry:hasEntity(ship) then setHull(ship, WEAK) end end
    end
    self:movePlayer(off(self.at, 0, -3e6))
    self.lost = 0
    self:go("fought")
end

function steps.fought(self)
    local _, many, few = self:battle()
    if many then self.lost = math.max(self.lost, many.lost + few.lost) end
    if not self.ended then
        self:tooLong("the fight is fought out", FIGHT_S)
        return
    end
    local winner = self.ended.winner
    self:check(winner ~= nil and winner.teams[self.many.id] ~= nil, "the side that was ahead wins (after %.0f s)",
        self:elapsed())
    self:check(self.lost >= FEW - 1, "losses were counted (%d)", self.lost)
    self:check(self.begun ~= nil, "battles tell when they begin")
    self:go("over")
end

function steps.over(self)
    if BattleReports.reports[self.id] then
        self:tooLong("the mark of a battle that is over goes")
        return
    end
    self:check(self:marks() == 0, "the mark is gone")
    self:finish()
end

function BattlesTest:onInit()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
end

function BattlesTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function BattlesTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
end

function BattlesTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    local ok, err = xpcall(function() steps[self.step or "start"](self) end, debug.traceback)
    if not ok then
        self:check(false, "step %s ran: %s", tostring(self.step), tostring(err))
        self:finish()
    end
end

return BattlesTest
