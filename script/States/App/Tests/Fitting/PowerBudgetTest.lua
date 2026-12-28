--[=[
PowerBudgetTest: checks how ships share their reactor's output among their modules, on real hulls, without
drawing.

- The orders of the power groups check: a group left out, named twice or unknown is found.
- Every ship kind in every style, whatever work its modules are asked for: while the load stays under the
  output, everything is fed and its modules come to exactly what they did when it was built; past it, the load
  never passes the output, and no group gets power that one before it in the order lacks.
- Every kind flies at full throttle and full turn by its class's own profile.
- A fighter fitted past its capacity sheds in order as more is asked: its capacitor recharges slower, its
  boost cuts out, its engines weaken, its shield recharges slower; its thrusters and sensor keep theirs.
  Switching its shield generator off brings the rest back, after a moment; switched on again, it resets first.
- The systems that run the modules report their work: flight, shield and sensor.
- Half a reactor feeds half. Without one everything is offline and the ship limps as a bare hull; repaired,
  it flies as built once its modules have reset.
- A hull design with an order of its own sheds by that one.
- A ship that leaves the scene is left under way, and costs nothing more.
- A drone bay switched off keeps its drones, and its builders build nothing; a mining laser switched off is
  gone until it is on again.
- A mining laser the player found draws power as one from the catalogue, and none when it is broken.

It logs what each default loadout draws, idle and at full work, and what its reactor gives.

Launch: ltr Fitting/PowerBudgetTest
Logs "PowerBudgetTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local Contractors = require("Modules.Construction.Managers.Contractors")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local Fitting = require("Modules.Fitting")
local Sensors = require("Modules.Sensors.Components")
local SensorSystem = require("Modules.Sensors.Systems.SensorSystem")
local BoostCharge = require("Modules.Constructs.Managers.BoostCharge")
local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
local ShipFlightSystem = require("Modules.Constructs.Systems.ShipFlightSystem")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local PowerDefs = require("Shared.Definitions.PowerDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")

---@class PowerBudgetTest: Application
local PowerBudgetTest = Subclass("PowerBudgetTest", Application)

local ShipFit, ShipPower, PowerSystem = Fitting.ShipFit, Fitting.ShipPower, Fitting.Systems.ShipPower
local SEED, STEP_S = 5791, 0.1
-- How often each kind is asked for work at random.
local ROUNDS = 60
-- MW a load may pass its output by: rounding.
local SLACK = 1e-5
-- The module types some system asks for work.
local WORKING = { "engine", "maneuvering-thrusters", "shield-generator", "capacitor", "sensor-array", "computer",
    "drone-bay", "mining-laser" }

function PowerBudgetTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

local function near(a, b) return math.abs(a - b) <= 1e-6 * math.max(math.abs(b), 1e-9) end

local function slotsOf(ship) return ship:get(Fitting.Components.Slots) end

local function classOf(ship) return ship:get(Constructs.FlightProfile):getClass() end

local function profileOf(ship) return Constructs.FlightProfile.ProfileOf(ship) end

---A ship kind's hull as the game builds it, the size its generator gives it included.
---@param kindName string
---@param style HullStyle
---@return table
local function hullConfig(kindName, style)
    local kind = ShipKinds[kindName]
    local config = { generation = HullStyles.generationOf(style, kind.style or kindName),
        hull = HullClasses:sizeOf(kindName), position = Position(0, 0, 0), loadout = kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"] }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    return config
end

---@param kindName string
---@param style table
---@return Entity A ship of the kind as it is built, that flies
local function build(kindName, style)
    local ship = ShipGenerator:create(SEED, Enums.ShipType.Fighter, hullConfig(kindName, style))
    ship:add(Constructs.ControlInput())
    return ship
end

local function destroy(ship)
    Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

---The slot of the ship's first module of a type.
local function slotOf(ship, moduleType)
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        if module and module.type == moduleType then return slot.id, module end
    end
    error("no " .. moduleType)
end

---Flies the ship for `seconds`, its modules asked for `work` by type, and its boost by `work.boost`.
local function fly(ship, work, seconds)
    local power, input = ShipPower.of(ship), ship:get(Constructs.ControlInput)
    for _ = 1, math.ceil(seconds / STEP_S - 1e-9) do
        input:setThrustForward(work.engine or 0)
        input:setYaw(work["maneuvering-thrusters"] or 0)
        input:setBoost(work.boost or 0)
        ShipFlightSystem:update()
        for _, moduleType in ipairs(WORKING) do
            if moduleType ~= "engine" and moduleType ~= "maneuvering-thrusters" then
                power:ask(moduleType, work[moduleType] or 0)
            end
        end
        PowerSystem:update(STEP_S)
    end
end

---The stats that differ between two folds, as text; empty for none.
local function difference(a, b)
    local names = {}
    for name, value in pairs(a) do
        if type(value) == "table" then
            local inner = b[name] and difference(value, b[name]) or "all"
            if inner ~= "" then names[#names + 1] = name .. "." .. inner end
        elseif value ~= b[name] then
            names[#names + 1] = name
        end
    end
    return table.concat(names, " ")
end

function PowerBudgetTest:checkOrders()
    local tables, problems = Fitting.PowerOrders.build(PowerDefs)
    self:check(tables ~= nil, "the power orders check: %s", table.concat(problems or {}, "; "))
    local bad = DeepClone(PowerDefs)
    bad.groups.utility.takes = { "drone-bay", "mining-laser", "engine" }
    bad.defaultOrder = { "core", "core", "shields", "engines", "utility", "afterburner", "warp" }
    bad.orderByBlueprint = { Rowboat = PowerDefs.defaultOrder }
    tables, problems = Fitting.PowerOrders.build(bad)
    local text = table.concat(problems or {}, "; ")
    for _, part in ipairs({ "none takes repair-module", "engine is in", "core twice", "unknown group 'warp'",
        "no sensors", "no capacitors", "Rowboat: no such blueprint" }) do
        self:check(tables == nil and text:find(part, 1, true) ~= nil, "'%s' is found (%s)", part, text)
    end
end

---Asks a kind's modules for work at random, and checks what each group gets.
---@param name string
---@param slots SlotsComponent With its default loadout
---@param kindName string
function PowerBudgetTest:checkAnyWork(name, slots, kindName)
    local power = ShipPower(slots, kindName)
    slots:setPower(power)
    local built, over, worst = slots:getBuilt(), 0, nil
    for _ = 1, ROUNDS do
        for _, moduleType in ipairs(WORKING) do
            power:ask(moduleType, self.rng:getInt(0, 1) * self.rng:getUniformRange(0, 1))
        end
        power:askBoost(self.rng:getInt(0, 3) == 0 and 1 or 0)
        power:measure()
        power:balance(0)
        local changed = difference(built, Fitting.StatFold.of(slots))
        if power:getAsked() <= power:getOutput() then
            if power:isShort() or changed ~= "" then worst = "fed in full, it lacks " .. changed end
        else
            over = over + 1
            if power:getLoad() > power:getOutput() + SLACK then worst = "it draws more than its reactor gives" end
        end
        local lacking = nil
        for _, group in ipairs(power:groupsNow()) do
            local cut = PowerDefs.groups[group.id].cutsOut
            if lacking and group.supply > 0 and power:workAsked(group.id) > 0 then
                worst = group.id .. " is fed before " .. lacking
            end
            if group.supply < 1 and not cut then lacking = lacking or group.id end
        end
    end
    self:check(worst == nil, "%s: %s", name, tostring(worst))
    self.over = self.over + over
end

---A kind as it is built: at any work, and flown.
function PowerBudgetTest:checkKind(name, kindName, style)
    local ship = build(kindName, style)
    fly(ship, { engine = 1, ["maneuvering-thrusters"] = 1 }, 1)
    local power = ShipPower.of(ship)
    self:check(not power:isShort() and profileOf(ship) == classOf(ship),
        "%s: at full throttle it flies by its class's profile (%.1f of %g MW)", name, power:getAsked(),
        power:getOutput())
    self:check(difference(slotsOf(ship):getBuilt(), slotsOf(ship):getStats()) == "", "%s: flown, it is as built", name)
    self:checkAnyWork(name, slotsOf(ship), kindName)
    destroy(ship)
end

---What of its stats the ship has, as shares of `full`, and of its boost.
local function sharesOf(ship, full)
    local stats = slotsOf(ship):getStats()
    return { recharge = stats.recharge / full.recharge, boost = BoostCharge.shareOf(ship),
        thrust = stats.thrust / full.thrust, regen = stats.shieldRegen / full.shieldRegen,
        yaw = stats.yaw / full.yaw, sensor = stats.sensor.power / full.sensor.power }
end

function PowerBudgetTest:checkShed(ship, full, what, work, expected)
    fly(ship, work, 0.3)
    local power, shares = ShipPower.of(ship), sharesOf(ship, full)
    for name, share in pairs(shares) do
        local least, most = 1, 1
        if expected[name] then least, most = expected[name][1], expected[name][2] end
        self:check(share >= least - 1e-6 and share <= most + 1e-6, "%s: %s at %.2f, not %.2f to %.2f", what, name,
            share, least, most)
    end
    self:check(power:getLoad() <= power:getOutput() + SLACK, "%s: it draws %.2f of %g MW", what, power:getLoad(),
        power:getOutput())
end

---A fighter with a shield generator in its free slot: 23 MW of modules on a reactor of 15.
function PowerBudgetTest:checkShedding(style)
    local ship = build("Fighter", style)
    local data = Fitting.FittingData.get()
    self:check(ShipFit.fit(ship, "internal.5", Fitting.ShipModule.create(data.designs["shield-sm"])),
        "a fighter takes a shield generator")
    local full, power = slotsOf(ship):getStats(), ShipPower.of(ship)
    local work = { engine = 1, ["shield-generator"] = 1 }
    self:checkShed(ship, full, "flying and charging its shield", work, {})
    work.capacitor = 1
    self:checkShed(ship, full, "and its capacitor", work, { recharge = { 0.1, 0.9 } })
    work.boost = 1
    self:checkShed(ship, full, "and boosting", work, { recharge = { 0.1, 0.9 }, boost = { 0, 0 } })
    work["maneuvering-thrusters"] = 1
    self:checkShed(ship, full, "and turning", work, { recharge = { 0, 0 }, boost = { 0, 0 }, thrust = { 0.5, 0.95 } })
    self:check(profileOf(ship).thrustForward < classOf(ship).thrustForward
        and profileOf(ship).torqueYaw == classOf(ship).torqueYaw, "it is slower, and turns as well as ever")
    work["sensor-array"] = 1
    self:checkShed(ship, full, "and scanning", work,
        { recharge = { 0, 0 }, boost = { 0, 0 }, thrust = { 0, 0 }, regen = { 0.4, 0.95 } })
    self:check(near(ship:get(Constructs.Defense):getMaxShield(), full.maxShield), "its shield holds as much")

    self:checkSwitch(ship, full, power, work)
    destroy(ship)
end

---The short fighter's shield generator off, and on again.
function PowerBudgetTest:checkSwitch(ship, full, power, work)
    local generator, module = slotOf(ship, "shield-generator")
    local defense = ship:get(Constructs.Defense)
    work.boost = 0
    self:check(ShipFit.switch(ship, generator, false) and power:stateOf(generator) == "off"
        and power:drawOf(generator) == 0 and defense:getMaxShield() == 0, "its shield generator is off")
    fly(ship, work, PowerDefs.recoverS / 2)
    self:check(power:isShort(), "what was short stays so a moment")
    fly(ship, work, PowerDefs.recoverS)
    local shares = sharesOf(ship, full)
    self:check(not power:isShort() and shares.recharge == 1 and shares.boost == 1 and shares.thrust == 1,
        "with its shield generator off all the rest is fed (%.1f of %g MW)", power:getAsked(), power:getOutput())

    self:check(ShipFit.switch(ship, generator, true) and power:stateOf(generator) == "resetting"
        and near(power:drawOf(generator), module.power.idle) and defense:getMaxShield() == 0,
        "switched on, its shield generator resets")
    fly(ship, {}, PowerDefs.resetS / 2)
    self:check(power:stateOf(generator) == "resetting", "for a while")
    fly(ship, {}, PowerDefs.resetS)
    self:check(power:stateOf(generator) == "idle" and near(defense:getMaxShield(), full.maxShield)
        and defense:getCurrentShield() == 0, "then it gives a shield again, that has to charge")
    self:check(not ShipFit.switch(ship, slotOf(ship, "reactor"), false), "a reactor can't be switched off")
end

---What the systems themselves report.
function PowerBudgetTest:checkReports(style)
    local ship = build("Frigate", style)
    local power, input = ShipPower.of(ship), ship:get(Constructs.ControlInput)
    local engine, _ = slotOf(ship, "engine")
    local function flown(forward, right, yaw, boost)
        input:setThrustForward(forward)
        input:setThrustRight(right)
        input:setYaw(yaw)
        input:setBoost(boost)
        ShipFlightSystem:update()
        PowerSystem:update(STEP_S)
        return power:levelOf(engine), power:levelOf((slotOf(ship, "maneuvering-thrusters")))
    end
    local engines, thrusters = flown(0.3, 0, 0, 0)
    local module = slotsOf(ship):getModule(engine)
    local idle, range = power:drawsOf(module)
    self:check(near(engines, 0.3) and thrusters == 0 and near(power:drawOf(engine), idle + 0.3 * range),
        "at 30%% throttle an engine draws 30%% of the way from idle to full (%.3f MW)", power:drawOf(engine))
    engines, thrusters = flown(-0.5, 0.2, 0.7, 0)
    self:check(engines == 0 and near(thrusters, 0.7), "astern and turning, the thrusters work (%.2f)", thrusters)
    engines = flown(1, 0, 0, 1)
    self:check(engines == 1 and near(power:drawOf(engine), idle + (1 + module.stats.boost) * range),
        "boost draws as it adds thrust")
    flown(0, 0, 0, 0)

    local defense, generator = ship:get(Constructs.Defense), (slotOf(ship, "shield-generator"))
    local step = { deltaTime = function() return STEP_S end }
    defense:setCurrentShield(1)
    ShieldSystem:onPreSim(step)
    self:check(power:levelOf(generator) == 1 and power:stateOf(generator) == "working", "a shield that charges works")
    defense:setCurrentShield(defense:getMaxShield())
    ShieldSystem:onPreSim(step)
    self:check(power:stateOf(generator) == "idle", "a full one is idle")

    local sensor, array = ship:add(Sensors.Sensor(SensorSystem:dialsFor(ship))), (slotOf(ship, "sensor-array"))
    sensor:getState().scanning = true
    SensorSystem:scan(ship, sensor, STEP_S)
    self:check(power:levelOf(array) == 1 and power:levelOf((slotOf(ship, "computer"))) == 1, "a scan works the sensor")
    sensor:getState().scanning = false
    SensorSystem:scan(ship, sensor, STEP_S)
    self:check(power:levelOf(array) == 0, "and leaves it idle after")
    destroy(ship)
end

function PowerBudgetTest:checkReactor(style)
    local ship = build("Frigate", style)
    local power, defense = ShipPower.of(ship), ship:get(Constructs.Defense)
    local reactor, module = slotOf(ship, "reactor")
    local generator, output = (slotOf(ship, "shield-generator")), power:getOutput()
    fly(ship, { engine = 1 }, 0.3)
    ShipFit.setHealth(ship, reactor, module.health.max / 2)
    self:check(near(power:getOutput(), output / 2), "half a reactor gives half (%g of %g MW)", power:getOutput(),
        output)
    ShipFit.setHealth(ship, reactor, 0)
    local bare = profileOf(ship)
    self:check(power:getOutput() == 0 and power:getLoad() == 0 and power:stateOf(generator) == "offline"
        and defense:getMaxShield() == 0 and near(bare.thrustForward, 0.1 * classOf(ship).thrustForward)
        and near(bare.torqueYaw, 0.2 * classOf(ship).torqueYaw), "without a reactor it limps as a bare hull")
    ShipFit.setHealth(ship, reactor, module.health.max)
    self:check(power:stateOf(generator) == "resetting" and profileOf(ship).thrustForward == bare.thrustForward,
        "repaired, its modules reset")
    fly(ship, { engine = 1 }, PowerDefs.resetS + STEP_S)
    self:check(profileOf(ship) == classOf(ship) and near(defense:getMaxShield(), slotsOf(ship):getBuilt().maxShield),
        "then it flies as built")
    -- Modules at rest that the output no longer covers go offline from the last group on.
    ShipFit.setHealth(ship, reactor, module.health.max * 0.15)
    self:check(power:stateOf((slotOf(ship, "capacitor"))) == "offline"
        and power:stateOf((slotOf(ship, "maneuvering-thrusters"))) ~= "offline"
        and power:getLoad() <= power:getOutput() + SLACK, "on %.1f MW its last modules go offline", power:getOutput())
    destroy(ship)
end

---A design that feeds its capacitor first, and its engines last.
function PowerBudgetTest:checkOwnOrder(style)
    PowerDefs.orderByBlueprint.Fighter =
        { "capacitors", "core", "sensors", "shields", "utility", "engines", "afterburner" }
    local ship = build("Fighter", style)
    PowerDefs.orderByBlueprint.Fighter = nil
    local built = slotsOf(ship):getBuilt()
    fly(ship, { engine = 1, boost = 1, capacitor = 1, ["sensor-array"] = 1, ["maneuvering-thrusters"] = 1 }, 0.3)
    local stats, power = slotsOf(ship):getStats(), ShipPower.of(ship)
    self:check(power:isShort() and stats.recharge == built.recharge and BoostCharge.shareOf(ship) == 0,
        "a design of its own order feeds its capacitor first")
    destroy(ship)
end

---Haulers and miners get away on full engines while their shield recharges with what is left.
function PowerBudgetTest:checkGettingAway(style)
    for _, kindName in ipairs({ "Hauler", "Miner" }) do
        local ship = build(kindName, style)
        local built, power = slotsOf(ship):getBuilt(), ShipPower.of(ship)
        local flight = { engine = 1, ["maneuvering-thrusters"] = 1, ["shield-generator"] = 1 }
        fly(ship, flight, 0.3)
        self:check(not power:isShort(), "a %s flies flat out with its shield recharging (%.1f of %g MW)", kindName,
            power:getAsked(), power:getOutput())
        flight["sensor-array"] = 1
        fly(ship, flight, 0.3)
        local stats = slotsOf(ship):getStats()
        self:check(power:isShort() and near(profileOf(ship).thrustForward, classOf(ship).thrustForward)
            and stats.shieldRegen > 0 and stats.shieldRegen < built.shieldRegen,
            "with a scan on top the %s keeps its engines, and its shield recharges slower (%.1f of %g MW, %g of %g)",
            kindName, power:getAsked(), power:getOutput(), stats.shieldRegen, built.shieldRegen)
        destroy(ship)
    end
end

function PowerBudgetTest:checkLeaving(style)
    local ship = build("Frigate", style)
    local power, generator = ShipPower.of(ship), (slotOf(ship, "shield-generator"))
    fly(ship, { engine = 1, boost = 1, capacitor = 1, ["sensor-array"] = 1, ["shield-generator"] = 1,
        ["maneuvering-thrusters"] = 1, ["drone-bay"] = 1 }, 0.3)
    self:check(power:isShort() and BoostCharge.shareOf(ship) == 0, "a frigate at full work is short")
    ShipFit.switch(ship, generator, false)
    ShipFit.switch(ship, generator, true)
    self:check(PowerSystem.flying[ship.id] ~= nil and power:stateOf(generator) == "resetting", "one that flies")
    ship:remove(Constructs.ControlInput)
    PowerSystem:update(STEP_S)
    self:check(PowerSystem.flying[ship.id] == nil and power:stateOf(generator) == "idle" and not power:isShort()
        and power:levelOf((slotOf(ship, "engine"))) == 1
        and difference(slotsOf(ship):getBuilt(), slotsOf(ship):getStats()) == "",
        "out of the scene it flies on, all of it fed")
    ShipFit.switch(ship, generator, false)
    ShipFit.switch(ship, generator, true)
    self:check(power:stateOf(generator) == "idle", "where nothing has to reset")
    destroy(ship)
end

function PowerBudgetTest:checkBays(style)
    local carrier, miner = build("Frigate", style), build("Miner", style)
    local bay, slot = carrier:get(Drones.DroneBay), (slotOf(carrier, "drone-bay"))
    local aboard = bay.aboard
    ShipFit.switch(carrier, slot, false)
    self:check(aboard > 0 and bay.aboard == aboard and not bay.on, "a drone bay that is off keeps its drones")
    ShipFit.switch(carrier, slot, true)
    self:check(bay.aboard == aboard and bay.on, "and launches them again when it is on")
    slot = slotOf(miner, "mining-laser")
    ShipFit.switch(miner, slot, false)
    self:check(miner:get(Economy.MiningLaser) == nil and ShipFit.minesFromSlots(miner), "a mining laser is off")
    ShipFit.switch(miner, slot, true)
    self:check(miner:get(Economy.MiningLaser) ~= nil, "and on again")
    destroy(carrier)
    destroy(miner)
    self:checkBuilders(style)
end

function PowerBudgetTest:checkBuilders(style)
    local ship = build("IndustryShip", style)
    local slot, builders = slotOf(ship, "drone-bay"), Contractors.dronesOf(ship)
    self:check(builders > 0 and builders == ship:get(Drones.DroneBay).capacity, "%d builder drones", builders)
    ShipFit.switch(ship, slot, false)
    self:check(Contractors.dronesOf(ship) == 0, "they build nothing with their bay off")
    ShipFit.switch(ship, slot, true)
    self:check(Contractors.dronesOf(ship) == builders, "and build again with it on")
    destroy(ship)
end

function PowerBudgetTest:checkFoundLaser(style)
    local ship, model = build("Miner", style), "found:power"
    local power, work, id, first = ShipPower.of(ship), { ["mining-laser"] = 1 }, slotOf(ship, "mining-laser")
    fly(ship, work, 0.3)
    local draw, idle = power:drawOf(id), power:getLoad() - power:drawOf(id)
    self:check(near(draw, first.power.full), "a mining laser that fires draws its full power (%.1f MW)", draw)
    LaserDesigns.clear()
    LaserDesigns.add({ model = model, name = "Rockbiter", year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14,
        rechargeS = 5 })
    ShipFit.swapLasers(ship, model)
    fly(ship, work, 0.3)
    self:check(ship:get(Economy.MiningLaser):getModel() == model and near(power:drawOf(id), draw)
        and power:stateOf(id) == "working", "a found one draws the same (%.1f MW)", power:drawOf(id))
    ShipFit.setHealth(ship, id, 0)
    fly(ship, work, 0.3)
    self:check(ship:get(Economy.MiningLaser) == nil and power:drawOf(id) == 0 and power:stateOf(id) == "offline"
        and near(power:getLoad(), idle), "broken, it stops and draws nothing")
    LaserDesigns.clear()
    destroy(ship)
end

---@class PowerHullCount
---@field least integer The fewest engine slots a style gives the kind
---@field most integer
---@field outputs table<number, string[]> The styles by the output of the reactor they give it, in MW

---Counts a kind's hull in one style: a longer one has larger slots, and with them a larger reactor.
---@param styleName string
---@param slots SlotsComponent
---@param count PowerHullCount|nil The kind's count so far
---@return PowerHullCount
local function countHull(styleName, slots, count)
    local engines, power = Fitting.SlotLayout.count(slots:getSlots(), "engine"), ShipPower(slots)
    power:measure()
    count = count or { least = engines, most = engines, outputs = {} }
    count.least, count.most = math.min(count.least, engines), math.max(count.most, engines)
    local styles = count.outputs[power:getOutput()] or {}
    styles[#styles + 1], count.outputs[power:getOutput()] = styleName, styles
    return count
end

---Logs what a kind's default loadout draws, and its engine slots and reactors in all styles.
---@param kindName string
---@param slots SlotsComponent
---@param count PowerHullCount
local function logLoadout(kindName, slots, count)
    local power, sum = ShipPower(slots, kindName), 0
    power:measure()
    local at = {}
    for _, state in ipairs({ { "idle", 0, 0 }, { "full", 1, 0 }, { "boosted", 1, 1 } }) do
        for _, slot in ipairs(slots:getSlots()) do
            local module = slots:getModule(slot.id)
            if module then power:ask(module.type, state[2]) end
        end
        power:askBoost(state[3])
        at[state[1]] = power:getAsked()
    end
    power:clearAsks()
    power:ask("engine", 1)
    power:ask("maneuvering-thrusters", 1)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "engine" then sum = module.power.full end
    end
    local outputs = {}
    for output, styles in pairs(count.outputs) do
        outputs[#outputs + 1] = string.format("%g MW: %s", output, table.concat(styles, ", "))
    end
    table.sort(outputs)
    Log.Info("PowerBudgetTest: REACTORS %-13s %s", kindName, table.concat(outputs, "; "))
    Log.Info("PowerBudgetTest: LOADOUT %-13s output %6.1f idle %6.1f flying %6.1f full %6.1f boosted %6.1f"
        .. " (%s MW an engine, %d to %d nozzles)", kindName, power:getOutput(), at.idle, power:getAsked(), at.full,
        at.boosted, sum, count.least, count.most)
end

function PowerBudgetTest:onInit()
    self.passed, self.failures, self.over = 0, {}, 0
    self.rng = RNG.Create(SEED)
    local names, styled, loadouts, counts = {}, nil, {}, {}
    for name in pairs(HullStyles.styles) do names[#names + 1] = name end
    table.sort(names)
    self:checkOrders()
    for _, styleName in ipairs(names) do
        local style = HullStyles.styles[styleName]
        for kindName, kind in pairs(ShipKinds) do
            if HullStyles.generationOf(style, kind.style or kindName) then
                self:checkKind(styleName .. " " .. kindName, kindName, style)
                if kindName == "Frigate" then styled = styled or style end
                local slots = ShipGenerator:slotsOf(SEED, Enums.ShipType.Fighter, hullConfig(kindName, style))
                loadouts[kindName], counts[kindName] = slots, countHull(styleName, slots, counts[kindName])
            end
        end
    end
    self:check(self.over > 0, "some work passes some outputs")
    self:checkShedding(styled)
    self:checkReports(styled)
    self:checkReactor(styled)
    self:checkOwnOrder(styled)
    self:checkGettingAway(styled)
    self:checkLeaving(styled)
    self:checkBays(styled)
    self:checkFoundLaser(styled)
    self:logLoadouts(loadouts, counts)

    Log.Info("PowerBudgetTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("PowerBudgetTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

---The default loadouts of every kind, and the player's, in a fighter's hull.
function PowerBudgetTest:logLoadouts(loadouts, counts)
    local hull = HullClasses:sizeOf("Fighter")
    loadouts.Player = ShipGenerator:slotsOf(SEED, Enums.ShipType.Fighter, { hull = hull,
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter"),
        scale = Config.game.shipHulls.scale[hull], loadout = "Player" })
    counts.Player = counts.Fighter
    local names = {}
    for name in pairs(loadouts) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do logLoadout(name, loadouts[name], counts[name]) end
end

return PowerBudgetTest
