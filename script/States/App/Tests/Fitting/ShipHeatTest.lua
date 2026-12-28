--[=[
ShipHeatTest: checks the heat modules give off, how a hull glows with it on the sensors' axis, and that nothing
but a sensor goes by it, without drawing.

- A module gives off heat in step with the power it works on: a hull's engines together what one does, more with
  boost, nothing when off or broken. A reactor's goes by all of that, as a share of its output.
- A boost gives off the same heat whether the capacitor feeds it or the reactor.
- A heat sink takes its cooling off that heat, half of it at half its health and nothing when broken, and never more
  than there is. One of its hull's size takes a good part of the glow off every ship kind, and silences none.
- Every ship kind runs cool at rest, hotter flying flat out and hotter still with a boost, never past the top.
- The glow grows in a straight line with the heat and moves up the axis as it does. A ship at work glows more, and
  further up, than an idle one; a bigger hull less, and lower down, for the same heat. None of it is light.
- What is seen follows a change over a few seconds, so a throttle that comes and goes shows only in part.
- A station glows more while it produces.
- A sensor hears a boosting fighter by its glow from where it can't hear an idle one; a star's glare hides it. It
  knows how hot its own ship runs too.
- Two ships that do the same work, one of them giving off fifty times the heat, fly, recharge and draw power alike.

It logs how hot each ship kind and a station run and how far off a frigate's sensor hears them, also with a heat sink
in their free slot, and what working it out costs.

Launch: ltr Fitting/ShipHeatTest
Logs "ShipHeatTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Fitting = require("Modules.Fitting")
local Physics = require("Modules.Physics.Components")
local FittedSignature = require("Modules.Sensors.FittedSignature")
local HullGlow = require("Modules.Sensors.HullGlow")
local SensorComponents = require("Modules.Sensors.Components")
local SensorModel = require("Modules.Sensors.SensorModel")
local SensorSystem = require("Modules.Sensors.Systems.SensorSystem")
local ShipFlightSystem = require("Modules.Constructs.Systems.ShipFlightSystem")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local Spectrum = require("Modules.Sensors.Spectrum")
local StarLight = require("Modules.Sensors.StarLight")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local Primitive = require("Shared.Generation.Meshes.Primitive")

---@class ShipHeatTest: Application
local ShipHeatTest = Subclass("ShipHeatTest", Application)

local ShipHeat = Fitting.ShipHeat
local SEED, STEP_S = 5791, 0.1
local DARK = {}                  -- no star's light
local FIGHTER_M, STATION_M = 15, 1000 -- a fighter's radius and a station's, metres
local FIRST = Spectrum.binOf(12.2) -- the bins the glow lies in, up to where light begins
local SIGHT = Spectrum.binOf(14)
local ROUNDS = 2000              -- of the timed loops
-- The ship kinds whose ranges are logged.
local HEARD = { "Fighter", "Hauler", "Freighter", "Corvette", "Frigate", "Destroyer", "Cruiser", "Battleship",
    "Dreadnought" }

-- What a ship's modules are asked for, by what it does.
local FLYING = { engine = 1, ["maneuvering-thrusters"] = 1 }
local BOOSTING = { engine = 1, ["maneuvering-thrusters"] = 1, boost = 1 }
local FIGHTING = { engine = 1, ["maneuvering-thrusters"] = 1, capacitor = 1, ["shield-generator"] = 1 }

function ShipHeatTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

local function near(a, b, share) return math.abs(a - b) <= (share or 1e-9) * math.max(math.abs(b), 1e-9) end

---What a ship kind's hull is built from, at the kind's own size.
local function configOf(kindName)
    local config = { hull = HullClasses:sizeOf(kindName), loadout = kindName,
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), ShipKinds[kindName].style or kindName) }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    return config
end

---A ship kind's slots with its loadout, in its own hull.
local function slotsOf(kindName)
    local slots = ShipGenerator:slotsOf(SEED, Enums.ShipType.Fighter, configOf(kindName))
    slots:getPower():measure()
    return slots
end

---A ship kind's radius, in metres.
local function radiusOf(kindName)
    return ScaleConfig:toRealMeters(configOf(kindName).scale, "starSystem")
end

---The ship kinds that have a hull to be built in, by name.
local function kindNames()
    local names = {}
    for kindName, kind in pairs(ShipKinds) do
        if HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName) then
            names[#names + 1] = kindName
        end
    end
    table.sort(names)
    return names
end

---Asks every module of a type in `work` for that much, and the rest for none. A hull's capacitor feeds its
---boost, if it has one.
local function ask(slots, work)
    local power, stores = slots:getPower(), Fitting.StatFold.of(slots).charge > 0
    power:clearAsks()
    for moduleType, level in pairs(work) do
        if moduleType == "boost" then power:askBoost(level, stores) else power:ask(moduleType, level) end
    end
    power:balance(0)
end

---Fits the plain heat sink of a hull's size in its free slot.
---@return ShipModule
local function fitSink(slots)
    for _, slot in ipairs(slots:getSlots()) do
        if slot.type == "free" then
            local sink = Fitting.ShipModule.create(Fitting.FittingData.get().designs["heatsink-" .. slot.size])
            slots:setModule(slot.id, sink)
            return sink
        end
    end
    error("no free slot")
end

---@return SensorObject
local function objectOf(kind, radius)
    return { kind = kind, label = kind, radius = radius, hot = 0, pos = { x = 0, y = 0, z = 25000 } }
end

---What the glow of an object that is in the dark comes to, and the bin it is strongest in.
---@param object SensorObject
---@return number strength, integer peak
local function glowOf(object)
    local total, peak = 0, FIRST
    for i = FIRST, SIGHT - 1 do
        total = total + object.spectrum[i]
        if object.spectrum[i] > object.spectrum[peak] then peak = i end
    end
    return total, peak
end

---A hull of a kind that does `work`, as it is seen in the dark.
---@return SensorObject
local function seen(slots, radius, work)
    local object = objectOf("ship", radius)
    ask(slots, work)
    FittedSignature(slots):update(object, DARK)
    return object
end

---The first slot with a module of a type, and that module.
local function slotWith(slots, moduleType)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == moduleType then return slot.id, module end
    end
    error("no " .. moduleType)
end

-- Heat ------------------------------------------------------------------------------------------------------

function ShipHeatTest:checkModules()
    local slots = slotsOf("Frigate")
    local power = slots:getPower()
    local _, engine = slotWith(slots, "engine")
    local reactorId, reactor = slotWith(slots, "reactor")
    ---The heat of everything but the reactor, whose part goes by what they all work on.
    local function heat() return ShipHeat.of(slots) - reactor.heat * power:getUse() / power:getOutput() end
    ask(slots, {})
    local idle = heat()
    ask(slots, { engine = 1 })
    local flat = heat()
    local range = 1 - engine.power.idle / engine.power.full
    self:check(near(flat - idle, engine.heat * range), "its engines at work give off what one is built for: %.2f of %g",
        flat - idle, engine.heat)
    ask(slots, { engine = 0.5 })
    self:check(near(heat() - idle, engine.heat * range / 2), "and half of it at half throttle: %.2f", heat() - idle)
    ask(slots, { engine = 1, boost = 1 })
    self:check(near(heat() - idle, engine.heat * range * (1 + engine.stats.boost)),
        "boost gives off more, as it adds thrust: %.2f", heat() - idle)
    local stored = ShipHeat.of(slots)
    power:askBoost(1)
    power:balance(0)
    self:check(near(stored, ShipHeat.of(slots)), "as much on the capacitor as on the reactor: %.2f, %.2f", stored,
        ShipHeat.of(slots))

    ask(slots, FLYING)
    local flying = ShipHeat.of(slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "engine" then module.health.current = 0 end
    end
    power:measure()
    self:check(ShipHeat.of(slots) < flying - engine.heat, "broken engines give off nothing: %.2f of %.2f",
        ShipHeat.of(slots), flying)
    for _, slot in ipairs(slots:getSlots()) do
        if power:canSwitch(slot.id) then power:setOff(slot.id, true) end
    end
    power:measure()
    self:check(ShipHeat.of(slots) == 0, "with everything off a hull gives off no heat: %.2f", ShipHeat.of(slots))
    slots:getModule(reactorId).health.current = 0
    power:measure()
    self:check(ShipHeat.of(slots) == 0, "nor with a broken reactor: %.2f", ShipHeat.of(slots))
end

function ShipHeatTest:checkSinks()
    local slots = slotsOf("Frigate")
    ask(slots, FLYING)
    local hot = ShipHeat.of(slots)
    local sink = fitSink(slots)
    local cooling = sink.stats.cooling
    self:check(cooling > 0 and near(ShipHeat.of(slots), hot - cooling), "a heat sink takes its %g off: %.2f of %.2f",
        cooling, ShipHeat.of(slots), hot)
    sink.health.current = sink.health.max / 2
    self:check(near(ShipHeat.of(slots), hot - cooling / 2), "at half its health half of that: %.2f of %.2f",
        ShipHeat.of(slots), hot)
    sink.health.current = 0
    self:check(near(ShipHeat.of(slots), hot), "broken nothing: %.2f of %.2f", ShipHeat.of(slots), hot)
    sink.health.current, sink.stats.cooling = sink.health.max, 2 * hot
    self:check(ShipHeat.of(slots) == 0, "and never more than there is: %.2f", ShipHeat.of(slots))

    local listener = SensorModel.newState(SensorModel.hulls.frigate)
    for _, name in ipairs(kindNames()) do
        local radius = radiusOf(name)
        slots = slotsOf(name)
        local bare = seen(slots, radius, FLYING)
        fitSink(slots)
        local cooled = seen(slots, radius, FLYING)
        self:check(cooled.hot < 0.75 * bare.hot and cooled.hot > 0.1 * bare.hot,
            "%s glows clearly less with a sink of its size: %.2f, %.2f without", name, cooled.hot, bare.hot)
        local from, to = SensorModel.ranges(listener, bare).detect, SensorModel.ranges(listener, cooled).detect
        self:check(to <= from and to > 0.6 * from, "but isn't silent: heard from %.0f km, %.0f without", to / 1000,
            from / 1000)
    end
end

function ShipHeatTest:checkKinds()
    for _, name in ipairs(kindNames()) do
        local slots, radius = slotsOf(name), radiusOf(name)
        local idle, flying = seen(slots, radius, {}), seen(slots, radius, FLYING)
        local boosting = seen(slots, radius, BOOSTING)
        self:check(idle.hot > 0 and idle.hot < 0.15, "%s runs cool at rest: %.2f", name, idle.hot)
        self:check(flying.hot > 2 * idle.hot, "%s runs hotter as it works: %.2f, %.2f", name, idle.hot, flying.hot)
        self:check(boosting.hot <= 1 and (boosting.hot > flying.hot) == (boosting.mw > flying.mw),
            "%s runs hotter still with a boost, if it can feed one: %.2f, %.2f", name, flying.hot, boosting.hot)
        Log.Info("ShipHeatTest: HULL %-13s %4.0f m; level idle %.2f, flying %.2f, fighting %.2f, boosting %.2f", name,
            radius, idle.hot, flying.hot, seen(slots, radius, FIGHTING).hot, boosting.hot)
    end
end

-- The glow --------------------------------------------------------------------------------------------------

function ShipHeatTest:checkGlow()
    local radius, last = 90, -1
    local first = HullGlow.strength(HullGlow.levelOf(10, radius), radius)
    for heat = 10, 100, 10 do
        local level = HullGlow.levelOf(heat, radius)
        local strength, decade = HullGlow.strength(level, radius), HullGlow.decadeOf(level)
        self:check(near(strength, heat / 10 * first), "the glow grows in a straight line with the heat: %.3f at %g",
            strength, heat)
        self:check(decade > last, "and moves up the axis: 10^%.2f at %g", decade, heat)
        last = decade
    end
    self:check(HullGlow.levelOf(1e6, radius) == 1, "a hull runs no hotter than the top")
    for level = 0, 1, 0.1 do
        local light = 0
        for i = SIGHT, Spectrum.BINS do light = light + HullGlow.shape(level)[i] end
        self:check(light < 1e-3, "no glow is light: %.5f at level %.1f", light, level)
    end

    for _, name in ipairs({ "Fighter", "Frigate", "Battleship", "Dreadnought" }) do
        local slots = slotsOf(name)
        local idle, idlePeak = glowOf(seen(slots, radiusOf(name), {}))
        local flying, flyingPeak = glowOf(seen(slots, radiusOf(name), FLYING))
        self:check(flying > 2 * idle and flyingPeak > idlePeak,
            "%s at work glows more, and further up: %.2f at 10^%.1f, %.2f at 10^%.1f", name, idle,
            Spectrum.decadeOf(idlePeak), flying, Spectrum.decadeOf(flyingPeak))
    end
    local slots, smaller = slotsOf("Fighter"), nil
    for _, size in ipairs({ 15, 90, 400 }) do
        local object = seen(slots, size, FLYING)
        local glow, peak = glowOf(object)
        self:check(not smaller or glow < smaller.glow and object.hot < smaller.hot and peak <= smaller.peak,
            "the same heat shows less, and lower down, on a bigger hull: %.3f in bin %d at %d m", glow, peak, size)
        smaller = { glow = glow, hot = object.hot, peak = peak }
    end
end

---A signature of a fighter's slots, moved on in small steps as the sensor system does.
function ShipHeatTest:checkDelay()
    local slots = slotsOf("Fighter")
    ask(slots, {})
    local signature = SensorComponents.SensorSignature({ kind = "ship", label = "Fighter", radius = 15,
        fitted = FittedSignature(slots), lights = DARK })
    local function run(seconds, each)
        for _ = 1, math.floor(seconds / STEP_S + 0.5) do
            signature:step(STEP_S)
            if each then each(signature:getHeat()) end
        end
        return signature:getHeat()
    end
    run(STEP_S)
    local cold = signature:getHeat()
    local hot = seen(slots, 15, BOOSTING).hot
    self:check(near(cold, seen(slots, 15, {}).hot), "a ship is as hot as it is when it is first seen: %.2f", cold)
    ask(slots, BOOSTING)
    local last, steady = cold, true
    local function rising(level)
        steady, last = steady and level >= last and level <= hot, level
    end
    local part = (run(3, rising) - cold) / (hot - cold)
    self:check(part > 0.4 and part < 0.8, "after 3 s most of a change shows: %.2f of it", part)
    self:check(near(run(20, rising), hot, 0.02) and steady, "and later all of it, without passing it: %.3f of %.3f",
        last, hot)
    ask(slots, {})
    self:check(near(run(25), cold, 0.05), "it cools the same way: %.3f, %.3f", signature:getHeat(), cold)

    -- A second on, a second off
    local least, most = 1, 0
    for i = 1, 40 do
        ask(slots, i % 2 == 0 and BOOSTING or {})
        local level = run(1)
        if i > 20 then least, most = math.min(least, level), math.max(most, level) end
    end
    self:check(most - least < 0.5 * (hot - cold),
        "a throttle that comes and goes shows less than half of its swing: %.2f to %.2f", least, most)
end

function ShipHeatTest:checkStation()
    local slots = Fitting.StationFit.slotsOf(Primitive.IcoSphere(2, 1), nil,
        ScaleConfig:toGameUnits(STATION_M, "starSystem"), SEED)
    local smelter = ProductionModules.Smelter
    local production = Economy.Production({ { module = smelter, recipe = smelter.recipes[1], size = 4 } })
    local signature, object = FittedSignature(slots, production), objectOf("station", STATION_M)
    signature:update(object, DARK)
    local quiet, glow = object.hot, glowOf(object)
    production:getLines()[1].running = true
    signature:update(object, DARK)
    self:check(quiet > 0 and object.hot > quiet and glowOf(object) > glow,
        "a station glows more while it produces: %.2f, %.2f", quiet, object.hot)
    Log.Info("ShipHeatTest: STATION level at rest %.2f, a smelter of size 4 running %.2f", quiet, object.hot)
end

-- What sensors make of it -----------------------------------------------------------------------------------

---Something with a signature, `metres` away.
local function placed(name, x, z, ...)
    local transform = Physics.Transform()
    transform:setPos(Position(x * ScaleConfig.globalScale, 0, z * ScaleConfig.globalScale))
    transform:setScale(FIGHTER_M * ScaleConfig.globalScale)
    return Entity.Create(name, transform, ...)
end

---A listener and two fighters 20 km off, one at rest and one boosting, in a bare world.
function ShipHeatTest:checkHeard()
    Registry:clear()
    local function fighter(name, x, z, work)
        local slots = slotsOf("Fighter")
        ask(slots, work)
        return placed(name, x, z, SensorComponents.SensorSignature({ kind = "ship", label = name, radius = FIGHTER_M,
            fitted = FittedSignature(slots), lights = DARK }))
    end
    local own = slotsOf("Fighter")
    ask(own, BOOSTING)
    local listener = placed("Listener", 0, 0, SensorComponents.Sensor(SensorModel.hulls.frigate), own)
    fighter("Idle", 20000, 0, {})
    fighter("Boosting", 0, 20000, BOOSTING)
    SensorSystem:update(1.5)
    local sensor, tiers = listener:get(SensorComponents.Sensor), {}
    for object, reading in pairs(sensor:getReadings()) do tiers[object.label] = { reading.tier, reading.passive.at } end
    local boosting, idle = tiers.Boosting or {}, tiers.Idle or {}
    self:check(boosting[1] == 1 and boosting[2] > 12.5 and boosting[2] < 14,
        "a boosting fighter is heard from 20 km by its glow: T%s at 10^%.1f", tostring(boosting[1]), boosting[2] or 0)
    self:check(idle[1] == 0, "an idle one isn't: T%s", tostring(idle[1]))
    local hot = seen(own, FIGHTER_M, BOOSTING).hot
    self:check(near(sensor:getState().heat, HullGlow.follow(0, hot, 1.5), 1e-6),
        "and its own ship's heat shows: %.2f on the way to %.2f", sensor:getState().heat, hot)
    Registry:clear()

    local state = SensorModel.newState(SensorModel.hulls.frigate)
    local object = seen(slotsOf("Fighter"), 15, BOOSTING)
    state.objects = { object, { kind = "star", label = "Star", radius = 1e6, spectrum = Spectrum.new(),
        pos = { x = 0, y = 0, z = 6e7 } } }
    local glare = SensorModel.passive(state, object)
    self:check(glare.at < 12, "a star's glare hides the glow, and leaves its hum: at 10^%.1f", glare.at)
end

-- Nothing else goes by it -----------------------------------------------------------------------------------

---The fields that differ between two tables of numbers, as text; empty for none.
local function difference(a, b)
    local names = {}
    for name, value in pairs(a) do
        if type(value) == "table" then
            local inner = type(b[name]) == "table" and difference(value, b[name]) or "all"
            if inner ~= "" then names[#names + 1] = name .. "." .. inner end
        elseif type(value) == "number" and value ~= b[name] then
            names[#names + 1] = name
        end
    end
    return table.concat(names, " ")
end

---A frigate that flies, with a signature; its modules give off `factor` times what they are built for.
local function frigate(factor)
    local kind, hull = ShipKinds.Frigate, HullClasses:sizeOf("Frigate")
    local ship = ShipGenerator:create(SEED, Enums.ShipType.Fighter, {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Frigate"), hull = hull,
        scale = Config.game.shipHulls.scale[hull], position = Position(0, 0, 0), loadout = "Frigate",
        flightProfile = Enums.FlightProfile[kind.flightProfile] })
    ship:add(Constructs.ControlInput())
    local slots = ship:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module then module.heat = module.heat * factor end
    end
    ship:add(SensorComponents.SensorSignature({ kind = "ship", label = "Frigate", radius = 90,
        fitted = FittedSignature(slots), lights = DARK }))
    return ship
end

---Everything a ship can do now that its modules have a part in.
local function abilitiesOf(ship)
    local slots, power = ship:get(Fitting.Components.Slots), Fitting.ShipPower.of(ship)
    local defense = ship:get(Constructs.Defense)
    return { stats = Fitting.StatFold.of(slots), profile = Constructs.FlightProfile.ProfileOf(ship),
        load = power:getLoad(), asked = power:getAsked(), output = power:getOutput(), groups = power:groupsNow(),
        shield = defense:getCurrentShield(), maxShield = defense:getMaxShield() }
end

function ShipHeatTest:checkNothingReacts()
    local cool, hot = frigate(1), frigate(50)
    local worst, hottest = "", 0
    for step = 1, 300 do
        for _, ship in ipairs({ cool, hot }) do
            local input, power = ship:get(Constructs.ControlInput), Fitting.ShipPower.of(ship)
            input:setThrustForward(1)
            input:setYaw(1)
            input:setBoost(step % 100 < 50 and 1 or 0)
            power:ask("capacitor", 1)
            power:ask("shield-generator", 1)
            power:ask("sensor-array", step % 60 < 30 and 1 or 0)
        end
        ShipFlightSystem:update()
        Fitting.Systems.ShipPower:update(STEP_S)
        for _, ship in ipairs({ cool, hot }) do ship:get(SensorComponents.SensorSignature):step(STEP_S) end
        local differs = difference(abilitiesOf(cool), abilitiesOf(hot))
        if differs ~= "" then worst = string.format("%s after %.1f s", differs, step * STEP_S) end
        hottest = math.max(hottest, cool:get(SensorComponents.SensorSignature):getHeat())
    end
    self:check(hot:get(SensorComponents.SensorSignature):getHeat() > 0.99 and hottest < 0.95,
        "one runs as hot as a hull can, the other cooler: %.2f, %.2f",
        hot:get(SensorComponents.SensorSignature):getHeat(), hottest)
    self:check(worst == "", "a ship flies, recharges and draws power the same however hot it runs: %s", worst)
    for _, ship in ipairs({ cool, hot }) do
        Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
end

-- What is measured and logged -------------------------------------------------------------------------------

---How far off a hull is heard at rest, flying and boosting, as text.
---@param listener SensorState
---@param slots SlotsComponent
---@param radius number
---@return string
local function rangesOf(listener, slots, radius)
    local parts = {}
    for i, state in ipairs({ { "idle", {} }, { "flying", FLYING }, { "boosting", BOOSTING } }) do
        local object = seen(slots, radius, state[2])
        parts[i] = string.format("%s %.1f MW, level %.2f: glow %.0f km, all %.0f km", state[1], object.mw, object.hot,
            SensorModel.heardAt(HullGlow.strength(object.hot, object.radius)) / 1000,
            SensorModel.ranges(listener, object).detect / 1000)
    end
    return table.concat(parts, "; ")
end

local function logRanges()
    local listener = SensorModel.newState(SensorModel.hulls.frigate)
    for _, name in ipairs(HEARD) do
        local slots, radius = slotsOf(name), radiusOf(name)
        Log.Info("ShipHeatTest: HEARD %-11s %s", name, rangesOf(listener, slots, radius))
        local sink = fitSink(slots)
        Log.Info("ShipHeatTest: HEARD %-11s %s", "  " .. sink.blueprint, rangesOf(listener, slots, radius))
    end
end

local function microseconds(what)
    local from = Engine:getTime()
    for i = 1, ROUNDS do what(i) end
    return (Engine:getTime() - from) / ROUNDS * 1e6
end

local function logCost()
    local slots, object = slotsOf("Frigate"), objectOf("ship", 90)
    local signature = FittedSignature(slots)
    ask(slots, FLYING)
    local heat = microseconds(function() ShipHeat.of(slots) end)
    local same = microseconds(function() signature:update(object, StarLight.SUN, 1) end)
    local moving = microseconds(function(i)
        object.hot = i % 2
        signature:update(object, StarLight.SUN, 1)
    end)
    Log.Info("ShipHeatTest: COST of a frigate: its heat %.1f us, a look %.1f us, one that finds the glow moved %.1f us",
        heat, same, moving)
end

function ShipHeatTest:onInit()
    self.passed, self.failures = 0, {}
    self:checkModules()
    self:checkSinks()
    self:checkKinds()
    self:checkGlow()
    self:checkDelay()
    self:checkStation()
    self:checkHeard()
    self:checkNothingReacts()
    logRanges()
    logCost()

    Log.Info("ShipHeatTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("ShipHeatTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

return ShipHeatTest
