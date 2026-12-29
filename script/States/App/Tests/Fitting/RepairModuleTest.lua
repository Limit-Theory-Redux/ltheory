-- What a ship's repair modules mend, in a running game: the default scenario with its economy, and a destroyer of the
-- player's (its loadout has a repair module) held still away from it all, with other ships beside it.
-- - They mend its worn modules at their design's rate and full power, and stop drawing it once all is whole. The
--   hull is left as it is.
-- - The order: each module to half its health first, then all of them whole, both times by their types; armor last.
-- - Armor comes back up to what the ship's plates hold: of a worn or broken one once that is mended, of another one
--   that is fitted all it holds, and none without a plate.
-- - Its ship is given what that comes to in steps: at once when a module works again or is whole, and never far behind.
-- - One that is worn mends slower, one that is broken or off not at all, also when a virtual ship has it. Short of
--   power it mends as much slower, and while the shield's recharge takes all there is, nothing.
-- - With its own ship whole it mends the player's others close by, the most worn first, a broken repair module too.
--   Not those farther off, a stranger's beside it, one that lies docked or a wreck.
-- - A long step of time mends as much as many short ones.
-- - One fitted on the player's ship mends it; taken out, nothing is asked of it.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Fitting/RepairModuleTest
--
-- Logs how long each loadout with a repair module takes to mend all its modules, what a turn costs and each failed
-- check, and ends with a failure exit code. Design: doc/script/fitting.md

local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Scenarios = require('Config.Scenarios')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local Docking = require('Modules.Docking.Components')
local Economy = require('Modules.Economy.Components')
local ShipGenerator = require('Modules.Constructs.Managers.Generators.ShipGenerator')
local Fitting = require('Modules.Fitting')
local Physics = require('Modules.Physics.Components')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local Defs = require('Shared.Definitions.ModuleDamageDefs').repair
local PowerDefs = require('Shared.Definitions.PowerDefs')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local HullClasses = require('Shared.Economy.HullClasses')
local Game = require('States.App.LTheoryRedux')

---@class RepairModuleTest: LimitTheoryRedux
local RepairModuleTest = Subclass("RepairModuleTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'RepairModuleTest')

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
RepairModuleTest.autostartScenario = scenario
RepairModuleTest.autostartSeed = 1

local MendingOrder, ShipFit = Fitting.MendingOrder, Fitting.ShipFit
local ShipModule, ShipPower, StatFold = Fitting.ShipModule, Fitting.ShipPower, Fitting.StatFold
local RepairSystem, PowerSystem = Fitting.Systems.Repair, Fitting.Systems.ShipPower
local RepairWork = Fitting.Components.RepairWork
local TYPE = "repair-module"
local SETTLE_FRAMES = 60
-- Where the ships are held, above the player's ship, and how far from the destroyer the others are: within its
-- reach and past it.
local ABOVE_M, NEAR_M, FAR_M = 60000, 3000, 20000
-- Seconds the game runs with the destroyer mending, and the step in which the rest is run by hand.
local WATCH_S, STEP_S = 6, 0.25
-- Armor for the ships, and a hull's share left that nothing here mends.
local ARMOR, HULL_LEFT = 1000, 0.6
-- The smallest step below 1.
local ROUNDING = 2 ^ -53
-- Turns timed for the log.
local TIMED = 2000

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function RepairModuleTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RepairModuleTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RepairModuleTest: FAILED: " .. what, ...)
    end
    return ok
end

local function near(a, b, off) return math.abs(a - b) <= (off or 1e-6) * math.max(1, math.abs(b)) end

local function slotsOf(ship) return ship:get(Fitting.Components.Slots) end

---The first slot whose module is of a type, and the module.
local function slotOf(ship, moduleType)
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        if module and module.type == moduleType then return slot.id, module end
    end
    error("no " .. moduleType)
end

---Gives the ship's first module of a type a share of its health.
local function wear(ship, moduleType, share)
    local id, module = slotOf(ship, moduleType)
    ShipFit.setHealth(ship, id, module.health.max * share)
    return module
end

---The health all of its modules have.
local function healthOf(ship)
    local sum = 0
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        if module then sum = sum + module.health.current end
    end
    return sum
end

local function isWhole(ship)
    local defense = ship:get(Constructs.Defense)
    return ShipFit.wearOf(ship) == nil and defense:getArmor() == defense:getMaxArmor()
end

---Makes a ship whole but for its hull, with armor on it, and its repair modules idle.
local function renew(ship)
    ShipFit.repairModules(ship, 1)
    local health, defense = ship:get(CoreComponents.Health), ship:get(Constructs.Defense)
    health:setCurrentHealth(health:getMaxHealth() * HULL_LEFT)
    defense:setCurrentShield(defense:getMaxShield())
    defense:setMaxArmor(ARMOR)
end

local function hullIsLeft(ship)
    local health = ship:get(CoreComponents.Health)
    return near(health:getCurrentHealth(), health:getMaxHealth() * HULL_LEFT)
end

---Runs the ships' power and their repair modules for so long, without the rest of the game.
local function run(seconds, step)
    step = step or STEP_S
    for _ = 1, math.floor(seconds / step + 0.5) do
        PowerSystem:update(step)
        RepairSystem:update(step)
    end
end

---Has a ship's repair modules find their work, or that there is none.
local function look() run(2 * Defs.everyS) end

---A still ship above the player's, `offsetM` metres beside that place.
---@param kindName string
---@param offsetM number
---@param owner Entity
function RepairModuleTest:place(kindName, offsetM, owner)
    local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
    local p = self.playerShip:get(Physics.RigidBody):getRigidBody():getPos()
    local handle = self.constructManager:createShip({ seed = 5791, shipType = Enums.ShipType.Fighter, config = {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName), hull = hull,
        scale = Config.game.shipHulls.scale[hull], loadout = kindName, isKinematic = true,
        position = Position(p.x + metres(offsetM), p.y + metres(ABOVE_M), p.z), rotation = Quat.Identity(),
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
    } })
    local ship = handle.root
    ship:get(CoreComponents.Health):setMaxHealth(kind.hullHealth)
    ship:add(Constructs.Targetable("debug", kind.sizeClass))
    ship:add(Economy.Ownership(owner.id))
    -- Its power is balanced as a flown ship's is.
    ship:add(Constructs.ControlInput())
    renew(ship)
    self.handles[#self.handles + 1] = handle
    return ship
end

function RepairModuleTest:testOrder()
    local ship = self.destroyer
    renew(ship)
    local wants = {
        { TYPE, 0.4, 0.5 }, { "reactor", 0.2, 0.5 }, { "shield-generator", 0, 0.5 }, { "sensor-array", 0.1, 0.5 },
        { "comms-relay", 0.3, 0.5 },
        { TYPE, 0.5, 1 }, { "reactor", 0.5, 1 }, { "shield-generator", 0.5, 1 }, { "sensor-array", 0.5, 1 },
        { "computer", 0.7, 1 }, { "comms-relay", 0.5, 1 },
    }
    for _, want in ipairs(wants) do
        if want[3] == 0.5 then wear(ship, want[1], want[2]) end
    end
    wear(ship, "computer", 0.7)
    local slots, off = slotsOf(ship), {}
    for _, want in ipairs(wants) do
        local module, upTo = MendingOrder.next(slots)
        local is = module and ShipModule.condition(module) or -1
        if not (module and module.type == want[1] and upTo == want[3] and near(is, want[2])) then
            off[#off + 1] = string.format("%s for %s", module and module.type or "none", want[1])
        end
        if module then MendingOrder.spend(slots, module.health.max * upTo - module.health.current) end
    end
    self:check(#off == 0, "modules are mended in order: to half first, then whole (%s)", table.concat(off, ", "))
    self:check(MendingOrder.next(slots) == nil and MendingOrder.spend(slots, 10) == 10,
        "and whole ones take no more")

    local engines = {}
    for _, slot in ipairs(slots:getSlots()) do
        if slot.type == "engine" then engines[#engines + 1] = slot.id end
    end
    ShipFit.setHealth(ship, engines[1], 0.8 * slots:getModule(engines[1]).health.max)
    ShipFit.setHealth(ship, engines[#engines], 0.6 * slots:getModule(engines[1]).health.max)
    self:check(#engines > 1 and MendingOrder.next(slots) == slots:getModule(engines[#engines]),
        "of %d engines the most worn comes first", #engines)
    renew(ship)
end

---The game runs by itself: what the repair module does and draws.
function RepairModuleTest:testInGame()
    local ship = self.destroyer
    renew(ship)
    local power, id, module = ShipPower.of(ship), slotOf(ship, TYPE)
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end
    self:check(ship:get(RepairWork) ~= nil and not ship:get(RepairWork).working and power:stateOf(id) == "idle"
        and near(power:drawOf(id), module.power.idle), "with nothing to mend it idles (%g MW)", power:drawOf(id))
    wear(ship, "engine", 0)
    local had = healthOf(ship)
    local from = RepairSystem.now
    repeat coroutine.yield() until RepairSystem.now - from >= WATCH_S
    local restored, most = healthOf(ship) - had, module.stats.rate * (RepairSystem.now - from)
    -- It finds the engine at its first turn, and is given what it mended at the next ones.
    self:check(restored > 0 and restored <= most * 1.001 and restored >= most - 2.1 * module.stats.rate * Defs.everyS,
        "in %.1f s it mends %.1f, at %g a second", RepairSystem.now - from, restored, module.stats.rate)
    self:check(power:stateOf(id) == "working" and near(power:drawOf(id), module.power.full),
        "and draws its full power (%g MW)", power:drawOf(id))
    self:check(hullIsLeft(ship), "the hull is as it was")
end

function RepairModuleTest:testWhole()
    local ship = self.destroyer
    renew(ship)
    local power, id, module = ShipPower.of(ship), slotOf(ship, TYPE)
    local engine, defense = wear(ship, "engine", 0.9), ship:get(Constructs.Defense)
    defense:setCurrentArmor(ARMOR / 2)
    look()
    run(0.05 * engine.health.max / module.stats.rate)
    self:check(ShipModule.condition(engine) > 0.9 and defense:getArmor() == ARMOR / 2, "modules come before armor")
    run(0.1 * engine.health.max / module.stats.rate)
    local armor = defense:getArmor()
    self:check(ShipModule.condition(engine) == 1 and armor > ARMOR / 2 and armor < ARMOR,
        "which has its turn once they are whole (%.0f)", armor)
    run(10)
    self:check(near(defense:getArmor() - armor, 10 * module.stats.rate, 1e-3), "at the same rate (%.1f in 10 s)",
        defense:getArmor() - armor)
    run(ARMOR / module.stats.rate)
    self:check(isWhole(ship) and hullIsLeft(ship), "in the end all is whole but the hull")
    self:check(not ship:get(RepairWork).working and power:stateOf(id) == "idle"
        and near(power:drawOf(id), module.power.idle), "and it idles again (%g MW)", power:drawOf(id))

    -- As the last turn may leave them, when what the turns add up to is a rounding error short.
    engine.health.current = engine.health.max * (1 - ROUNDING)
    defense:setCurrentArmor(ARMOR * (1 - ROUNDING))
    local short = ShipModule.condition(engine) < 1 and defense:getArmor() < ARMOR
    look()
    self:check(short and isWhole(ship), "nor does a rounding error keep it from being whole")
end

---Its own armor plate worn, swapped, broken and taken out: the armor it gets back is what its plates hold then.
function RepairModuleTest:testPlates()
    local ship, designs = self.destroyer, Fitting.FittingData.get().designs
    renew(ship)
    local defense, rate = ship:get(Constructs.Defense), select(2, slotOf(ship, TYPE)).stats.rate
    local id, plate = slotOf(ship, "armor-plating")
    local holds = plate.stats.armor
    -- In place of what `renew` gave it.
    defense:setMaxArmor(holds)
    local function has(armor, most) return near(defense:getArmor(), armor) and near(defense:getMaxArmor(), most) end
    local function mend(points)
        look()
        run(points / rate + 2, 1)
    end

    ShipFit.setHealth(ship, id, plate.health.max / 2)
    defense:setCurrentArmor(0)
    self:check(has(0, holds / 2), "half a plate has room for half its armor (%g)", defense:getMaxArmor())
    mend(plate.health.max / 2 + holds)
    self:check(isWhole(ship) and has(holds, holds), "it is mended, and then all its armor (%g of %g)",
        defense:getArmor(), holds)

    defense:setCurrentArmor(holds / 2)
    local heavy = designs["armor-l"]
    self:check(ShipFit.fit(ship, id, ShipModule.create(heavy)) and has(heavy.stats.armor, heavy.stats.armor),
        "a heavier plate comes whole (%g)", defense:getArmor())
    defense:setCurrentArmor(heavy.stats.armor - 100)
    mend(500)
    self:check(has(heavy.stats.armor, heavy.stats.armor), "shot at, it is mended to all it holds (%g)",
        defense:getArmor())

    ShipFit.setHealth(ship, id, 0.9 * heavy.health)
    ShipFit.mendModules(ship, 1)
    self:check(ShipFit.fit(ship, id, plate) and has(holds, holds),
        "one that goes in while the other is being mended is whole too (%g of %g)", defense:getArmor(), holds)

    ShipFit.setHealth(ship, id, 0)
    self:check(has(0, 0), "a broken one holds none")
    mend(plate.health.max + holds)
    self:check(isWhole(ship) and has(holds, holds), "until it is mended (%g of %g)", defense:getArmor(), holds)

    ShipFit.unfit(ship, id)
    look()
    self:check(has(0, 0) and not ship:get(RepairWork).working, "without a plate there is no armor to mend")
    ShipFit.fit(ship, id, plate)
    renew(ship)
end

---The ship isn't folded for each turn's mending, but what it has is never far behind its modules' health.
function RepairModuleTest:testFolds()
    local ship = self.destroyer
    renew(ship)
    local slots, engine, engines = slotsOf(ship), wear(ship, "engine", 0), 0
    for _, slot in ipairs(slots:getSlots()) do engines = engines + (slot.type == "engine" and 1 or 0) end
    local last, folds, turns, behind = slots:getStats(), 0, 0, 0
    look()
    run(Defs.everyS)
    self:check(ShipModule.condition(engine) > 0 and slots:getStats() ~= last,
        "an engine that works again counts at once")
    while ShipModule.condition(engine) < 1 and turns < 2000 do
        last = slots:getStats()
        run(Defs.everyS)
        turns, folds = turns + 1, folds + (slots:getStats() ~= last and 1 or 0)
        behind = math.max(behind, StatFold.of(slots).thrust - slots:getStats().thrust)
    end
    local most = Defs.foldShare * engine.stats.thrust / engines
    self:check(behind > 0 and behind <= most * 1.001, "its ship's thrust is at most %.1f%% of it behind (%.1f%%)",
        100 * Defs.foldShare, 100 * Defs.foldShare * behind / most)
    -- One for each step, and one each for the half and the whole.
    self:check(folds > 0 and folds <= 1 / Defs.foldShare + 2, "%d turns mend it with %d folds", turns, folds)
    self:check(near(slots:getStats().thrust, slots:getBuilt().thrust), "and once it is whole all of it counts")
    renew(ship)
end

function RepairModuleTest:testStates()
    local ship = self.destroyer
    renew(ship)
    local power, id, module = ShipPower.of(ship), slotOf(ship, TYPE)
    wear(ship, "reactor", 0.9)
    wear(ship, TYPE, 0.5)
    look()
    local had = healthOf(ship)
    run(1)
    self:check(near(healthOf(ship) - had, module.stats.rate / 2, 0.05), "half a module mends half as much (%.2f)",
        healthOf(ship) - had)
    run(module.health.max / module.stats.rate * 2)
    self:check(ShipModule.condition(module) == 1, "and mends itself")

    wear(ship, "reactor", 0.9)
    ShipFit.switch(ship, id, false)
    had = healthOf(ship)
    run(20)
    self:check(healthOf(ship) == had and ship:get(RepairWork) == nil and power:drawOf(id) == 0,
        "switched off it mends nothing and draws nothing")
    ShipFit.switch(ship, id, true)
    run(PowerDefs.resetS - 2 * STEP_S)
    self:check(healthOf(ship) == had, "switched on it first starts up")
    run(3 * Defs.everyS)
    self:check(healthOf(ship) > had, "and then goes on")

    ShipFit.setHealth(ship, id, 0)
    had = healthOf(ship)
    run(20)
    self:check(healthOf(ship) == had and power:stateOf(id) == "offline" and power:askedOf(TYPE) == 0,
        "a broken one mends nothing, itself neither")

    -- As a ship is left that goes virtual: nothing asked of its modules, and nobody balancing its power.
    renew(ship)
    wear(ship, "reactor", 0.9)
    look()
    PowerSystem:leave(ship)
    had = healthOf(ship)
    for _ = 1, 40 do RepairSystem:update(STEP_S) end
    self:check(near(healthOf(ship) - had, 10 * module.stats.rate, 0.11), "a virtual ship's goes on mending (%.0f)",
        healthOf(ship) - had)
    -- Its engines were left at full work.
    power:clearAsks()
    run(PowerDefs.recoverS + 1)
end

function RepairModuleTest:testShortage()
    local ship = self.destroyer
    renew(ship)
    local power, id, module = ShipPower.of(ship), slotOf(ship, TYPE)
    local _, reactor = slotOf(ship, "reactor")
    local output, range = reactor.stats.output, module.power.full - module.power.idle
    -- Enough for what everything draws at rest and half of what the repair module asks for.
    reactor.stats.output = power.idle + range / 2
    wear(ship, "sensor-array", 0.6)
    run(3 * Defs.everyS)
    local had = healthOf(ship)
    run(10)
    local restored = healthOf(ship) - had
    self:check(near(power:supplyOf(TYPE), 0.5, 0.06) and near(restored, 10 * module.stats.rate * power:supplyOf(TYPE),
        0.1), "with %.2f of its power it mends %.1f in 10 s", power:supplyOf(TYPE), restored)
    power:ask("shield-generator", 1)
    run(2 * Defs.everyS)
    had = healthOf(ship)
    run(10)
    self:check(healthOf(ship) == had and power:drawOf(id) < module.power.full / 2 and ship:get(RepairWork) ~= nil,
        "a shield that recharges takes it all, and it mends nothing")
    power:ask("shield-generator", 0)
    run(PowerDefs.recoverS + 3 * Defs.everyS)
    self:check(healthOf(ship) > had, "it goes on once the shield is up")
    reactor.stats.output = output
    renew(ship)
    run(PowerDefs.recoverS + 1)
end

---The destroyer whole, and four ships that aren't: the player's two close by, a stranger's beside them and the
---player's past its reach.
function RepairModuleTest:testOthers()
    local ship = self.destroyer
    local close, second, stranger, far = self.close, self.second, self.stranger, self.far
    local others = { close, second, stranger, far }
    local _, module = slotOf(ship, TYPE)
    local rate = module.stats.rate
    renew(ship)
    for _, other in ipairs(others) do renew(other) end
    look()
    self:check(not ship:get(RepairWork).working, "among whole ships it idles")

    wear(ship, "reactor", 0.99)
    for _, other in ipairs(others) do
        wear(other, "engine", 0.5)
        other:get(Constructs.Defense):setCurrentArmor(ARMOR / 2)
    end
    wear(second, "shield-generator", 0)
    local had = {}
    for i, other in ipairs(others) do had[i] = healthOf(other) end
    look()
    run(1)
    self:check(healthOf(close) == had[1] and healthOf(second) == had[2], "its own ship comes first")
    run(0.01 * select(2, slotOf(ship, "reactor")).health.max / rate + 1)
    self:check(isWhole(ship), "then it is whole")
    had[2] = healthOf(second)
    run(10)
    self:check(near(healthOf(second) - had[2], 10 * rate, 1e-3) and healthOf(close) == had[1],
        "it mends the player's most worn ship close by, at the same rate (%.1f in 10 s)", healthOf(second) - had[2])
    run(4 * healthOf(second) / rate, 1)
    self:check(isWhole(close) and isWhole(second), "in time both are whole, their armor too")
    self:check(hullIsLeft(close) and hullIsLeft(second), "but not their hulls")
    self:check(healthOf(stranger) == had[3] and stranger:get(Constructs.Defense):getArmor() == ARMOR / 2,
        "a stranger's ship beside them is as it was")
    self:check(healthOf(far) == had[4] and far:get(Constructs.Defense):getArmor() == ARMOR / 2,
        "and so is one of the player's %g km off", FAR_M / 1000)
    self:check(not ship:get(RepairWork).working, "with those it idles")
end

function RepairModuleTest:testDocked()
    local ship, close = self.destroyer, self.close
    renew(ship)
    renew(close)
    local docking = close:add(Docking.Docking(SpawnerSystem:getStations()[1].entity.id, 1))
    docking:setPhase(Enums.DockingPhase.Docked)
    local engine = wear(close, "engine", 0.5)
    run(10)
    self:check(ShipModule.condition(engine) == 0.5, "a ship that lies docked is left to its dock")
    close:remove(Docking.Docking)
    docking = ship:add(Docking.Docking(SpawnerSystem:getStations()[1].entity.id, 1))
    docking:setPhase(Enums.DockingPhase.Docked)
    ship:get(Constructs.Defense):setCurrentArmor(ARMOR / 2)
    run(10)
    self:check(ShipModule.condition(engine) == 0.5 and ship:get(Constructs.Defense):getArmor() == ARMOR / 2
        and ShipPower.of(ship):askedOf(TYPE) == 0, "and docked, its own repair module rests")
    ship:remove(Docking.Docking)

    renew(ship)
    close:get(CoreComponents.Health):setCurrentHealth(0)
    run(10)
    self:check(ShipModule.condition(engine) == 0.5, "a destroyed ship isn't mended")
    renew(close)
end

---A ship's broken repair module, mended by another ship's; and all of it in one step.
function RepairModuleTest:testLongStep()
    local ship, second = self.destroyer, self.second
    renew(ship)
    renew(self.close)
    renew(second)
    local _, module = slotOf(ship, TYPE)
    local data = Fitting.FittingData.get()
    local slot
    for _, entry in ipairs(slotsOf(second):getSlots()) do
        slot = slot or entry.type == "free" and entry.id
    end
    local fitted = slot and ShipFit.fit(second, slot, ShipModule.create(data.designs["repair-sm"]))
    self:check(fitted == true, "a frigate is fitted with a repair module of its own")
    wear(second, TYPE, 0)
    wear(ship, "engine", 0.5)
    ship:get(Constructs.Defense):setCurrentArmor(0)
    look()
    local lacks = select(2, slotOf(ship, "engine")).health
    local seconds = (lacks.max - lacks.current + ARMOR) / module.stats.rate
    self:check(ShipModule.condition(select(2, slotOf(second, TYPE))) == 0, "a broken one waits")
    RepairSystem:update(seconds)
    self:check(isWhole(ship) and ShipModule.condition(select(2, slotOf(second, TYPE))) < 0.2,
        "one long step mends what many short ones do")
    run(60)
    self:check(isWhole(second) and second:get(RepairWork) ~= nil, "and the broken one is mended by the other's")
    ShipFit.unfit(second, slot)
end

function RepairModuleTest:testPlayer()
    local ship = self.playerShip
    local slot
    for _, entry in ipairs(slotsOf(ship):getSlots()) do
        slot = slot or entry.type == "free" and not slotsOf(ship):getModule(entry.id) and entry.id
    end
    local design = Fitting.FittingData.get().designs["repair-sm"]
    self:check(slot and ship:get(RepairWork) == nil and ShipFit.fit(ship, slot, ShipModule.create(design)) == true
        and near(ship:get(RepairWork).rate, design.stats.rate), "the player's ship is fitted with one")
    ShipFit.repairModules(ship, 1)
    local engine = wear(ship, "engine", 0.5)
    run(10)
    self:check(ShipModule.condition(engine) > 0.5, "it mends their engine (%.2f)", ShipModule.condition(engine))
    ShipFit.unfit(ship, slot)
    self:check(ship:get(RepairWork) == nil and ShipPower.of(ship):askedOf(TYPE) == 0, "taken out, it is gone")
    ShipFit.repairModules(ship, 1)
end

---Logs how long a ship's repair modules take for all of its modules, by its kind.
function RepairModuleTest:logRates()
    local style = HullStyles.forFactionType(nil)
    for _, kindName in ipairs({ "Destroyer", "Cruiser", "Battleship", "Dreadnought" }) do
        local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
        local slots = ShipGenerator:slotsOf(5791, Enums.ShipType.Fighter, { hull = hull, loadout = kindName,
            generation = HullStyles.generationOf(style, kind.style or kindName),
            scale = Config.game.shipHulls.scale[hull] })
        local sum, rate = 0, StatFold.of(slots).repair or 0
        for _, slot in ipairs(slots:getSlots()) do
            local module = slots:getModule(slot.id)
            if module then sum = sum + module.health.max end
        end
        Log.Info("RepairModuleTest: MENDS %s: %g a second of %g, all in %.0f minutes", kindName, rate, sum,
            sum / math.max(rate, 1e-6) / 60)
    end
end

---Logs what a turn costs, with all in reach whole and with an engine to mend.
function RepairModuleTest:logCost()
    local ship = self.destroyer
    local work = ship:get(RepairWork)
    for _, case in ipairs({ { "all whole", 1 }, { "an engine to mend", 0 } }) do
        renew(ship)
        renew(self.close)
        renew(self.second)
        wear(ship, "engine", case[2])
        local from = TimeStamp.Now()
        for _ = 1, TIMED do
            RepairSystem.now = RepairSystem.now + 1e-3
            RepairSystem:turn(ship, work)
        end
        Log.Info("RepairModuleTest: COST %s: %.1f us a turn", case[1], from:getElapsed() * 1e6 / TIMED)
    end
end

function RepairModuleTest:run()
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end
    self.handles = {}
    local player, stranger = PlayerManager:getPlayer(), SpawnerSystem:getFactions()[1].leader
    self.destroyer = self:place("Destroyer", 0, player)
    self.close, self.second = self:place("Frigate", NEAR_M, player), self:place("Frigate", NEAR_M + 500, player)
    self.stranger, self.far = self:place("Frigate", -NEAR_M, stranger), self:place("Frigate", -FAR_M, player)
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end
    self:testInGame()
    self:testOrder()
    self:testWhole()
    self:testPlates()
    self:testFolds()
    self:testStates()
    self:testShortage()
    self:testOthers()
    self:testDocked()
    self:testLongStep()
    self:testPlayer()
    self:logRates()
    self:logCost()
    for _, handle in ipairs(self.handles) do self.constructManager:destroy(handle) end
end

function RepairModuleTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.loadJob then return end
    self.script = self.script or coroutine.create(function() self:run() end)
    local ok, err = coroutine.resume(self.script, data:deltaTime())
    if not ok then self:check(false, "%s", debug.traceback(self.script, err)) end
    if ok and coroutine.status(self.script) ~= "dead" then return end
    self.finished = true
    Log.Info("RepairModuleTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RepairModuleTest
