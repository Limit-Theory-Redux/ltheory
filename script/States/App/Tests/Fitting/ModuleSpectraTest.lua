--[=[
ModuleSpectraTest: checks what modules give off along the sensors' axis, and how a ship's and a station's
signature adds up from them, without drawing.

- Every module type that draws power has a shape: it adds up to 1, most of it hums in one stretch at the
  low end, and none of it reaches the axis' light.
- Two modules of one make share their particle's lines and their maker's ripple, differ only in their own
  ripple, and give off the same total. Another maker's differs by its ripple, a new revision moves it, and a
  type of the same particle has its lines at the same places.
- Modules are numbered in turn, and a record keeps the number.
- A ship's signature is its modules' power, each in its shape, its heat and its light, and nothing else. It is
  louder as its modules work harder, and says what it does; one with its systems off is quieter, and with all of
  them off only its light is left.
- Its light goes with the stars' where it is; a cloak that works hides it.
- It is only added up again when something changes, and has what its sensor shouts while it scans in it.
- A station is louder while its shield recharges and while it produces, and the same one sounds the same each
  time it is built.

- Each ship kind is heard about as far as the power it draws says (`SensorModel.hullHeardWithin`).

It logs what each ship kind draws and how far a frigate's sensor hears it, and what a signature costs to make and
to keep up.

Launch: ltr Fitting/ModuleSpectraTest
Logs "ModuleSpectraTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Economy = require("Modules.Economy.Components")
local Fitting = require("Modules.Fitting")
local FittedSignature = require("Modules.Sensors.FittedSignature")
local HullGlow = require("Modules.Sensors.HullGlow")
local ModuleSpectra = require("Modules.Sensors.ModuleSpectra")
local SensorModel = require("Modules.Sensors.SensorModel")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local Spectrum = require("Modules.Sensors.Spectrum")
local StarLight = require("Modules.Sensors.StarLight")
local SpectrumDefs = require("Shared.Definitions.ModuleSpectrumDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

---@class ModuleSpectraTest: Application
local ModuleSpectraTest = Subclass("ModuleSpectraTest", Application)

local ShipModule, StationFit = Fitting.ShipModule, Fitting.StationFit
local SEED, BINS = 5791, Spectrum.BINS
local HUM, SIGHT = Spectrum.binOf(SpectrumDefs.hum.decade), Spectrum.binOf(14)
local REACH = (Spectrum.WINDOW - 1) / 2
local DARK = {} -- no star's light
-- A station of this radius, in metres, has slots of the largest size.
local STATION_M = 1000
-- Rounds of the timed loops.
local ROUNDS = 2000

function ModuleSpectraTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

local function near(a, b, share) return math.abs(a - b) <= (share or 1e-9) * math.max(math.abs(b), 1e-12) end

local function sum(row, from, to)
    local total = 0
    for i = from or 1, to or BINS do total = total + row[i] end
    return total
end

local function hum(row) return sum(row, HUM - REACH, HUM + REACH) end

local function design(id) return Fitting.FittingData.get().designs[id] end

---The largest share by which the bins of `a` differ from those of `b`, where there is anything.
local function furthest(a, b)
    local most = 0
    for i = 1, BINS do
        if b[i] > 1e-12 then most = math.max(most, math.abs(a[i] / b[i] - 1)) end
    end
    return most
end

---The largest step, as a factor, that a / b takes from one bin to the next.
local function roughest(a, b)
    local most = 1
    for i = 2, BINS do
        if math.min(b[i], b[i - 1], a[i], a[i - 1]) > 1e-12 then
            local step = (a[i] / b[i]) / (a[i - 1] / b[i - 1])
            most = math.max(most, step, 1 / step)
        end
    end
    return most
end

function ModuleSpectraTest:checkShapes()
    local drawing = { production = "Halden Yards" }
    for _, d in pairs(Fitting.FittingData.starting().designs) do
        if d.power.full > 0 then drawing[d.type] = d.maker end
    end
    for moduleType, maker in pairs(drawing) do
        local row = ModuleSpectra.ofMake(moduleType, maker, 1)
        self:check(row ~= nil, "%s has a shape", moduleType)
        if row then
            local low, light = hum(row), sum(row, SIGHT)
            self:check(near(sum(row), 1), "%s: its shape adds up to 1: %.6f", moduleType, sum(row))
            self:check(low > 0.75 and low < 0.95, "%s hums at the low end: %.2f of it", moduleType, low)
            self:check(light < 1e-6, "%s gives off no light: %.6f", moduleType, light)
        end
    end
    self:check(ModuleSpectra.ofMake("armor-plating", "Halden Yards", 1) == nil, "armor gives nothing off")
end

function ModuleSpectraTest:checkDetail()
    local ripple = SpectrumDefs.instance
    local a, b = ShipModule.create(design("shield-sm")), ShipModule.create(design("shield-sm"))
    self:check(b.serial == a.serial + 1, "modules are numbered in turn: %d, %d", a.serial, b.serial)
    self:check(ShipModule.record(a, design("shield-sm")).serial == a.serial, "a record keeps the number")
    local make = ModuleSpectra.ofMake(a.type, a.maker, a.revision)
    local rowA, rowB = ModuleSpectra.of(a), ModuleSpectra.of(b)
    self:check(near(sum(rowA), 1) and near(sum(rowB), 1), "two modules of a make give off the same total")
    -- Scaled back to its total, a bin moves by a little more than its own ripple.
    local offA, offB, between = furthest(rowA, make), furthest(rowB, make), furthest(rowA, rowB)
    self:check(offA < ripple * 1.5 and offB < ripple * 1.5,
        "each is its make's shape but for a ripple of its own: %.3f, %.3f", offA, offB)
    self:check(between > ripple / 2, "which tells them apart: %.3f", between)
    self:check(furthest(ModuleSpectra.of(a), rowA) == 0, "a module's shape is the same each time it is made")

    local other = ModuleSpectra.ofMake(a.type, "Another Yard", a.revision)
    self:check(furthest(other, make) > ripple * 2, "another maker's differs by more: %.3f", furthest(other, make))
    -- A line is much stronger than the bins beside it, a maker's ripple changes slowly.
    local flat = Spectrum.even(Spectrum.WINDOW)
    self:check(roughest(other, make) < 1.45 and roughest(make, flat) > 1.45,
        "but has the same lines: %.2f a bin between the two", roughest(other, make))
    local revised = ModuleSpectra.ofMake(a.type, a.maker, a.revision + 0.1)
    self:check(furthest(revised, make) > 0.01 and roughest(revised, make) < 1.45, "a new revision moves its ripple")
    self:checkLines()
end

---The bins of a shape that stand out from both bins beside them, among the hum's, where all types overlap.
local function linesOf(row)
    local lines = {}
    for i = HUM - REACH + 1, HUM + REACH - 1 do
        local beside = math.sqrt(row[i - 1] * row[i + 1])
        if row[i] > 1.6 * beside then lines[#lines + 1] = i end
    end
    return table.concat(lines, " ")
end

function ModuleSpectraTest:checkLines()
    local byParticle = {}
    for moduleType, entry in pairs(SpectrumDefs.types) do
        self:check(SpectrumDefs.particles[entry.particle] ~= nil, "%s: a known particle", moduleType)
        local lines = linesOf(ModuleSpectra.ofMake(moduleType, moduleType .. " maker", 1))
        local seen = byParticle[entry.particle]
        self:check(not seen or seen.lines == lines, "%s and %s share the %s's lines: %s, %s", moduleType,
            seen and seen.of or "", entry.particle, lines, seen and seen.lines or "")
        byParticle[entry.particle] = seen or { of = moduleType, lines = lines }
    end
end

---A ship kind's slots with its loadout, in its own hull at its own size, their power counted as a built ship's is
---(`ShipFit`).
local function slotsOf(kindName)
    local config = { hull = HullClasses:sizeOf(kindName), loadout = kindName,
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), ShipKinds[kindName].style or kindName) }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    local slots = ShipGenerator:slotsOf(SEED, Enums.ShipType.Fighter, config)
    slots:getPower():measure()
    return slots
end

---@return SensorObject
local function objectOf(kind, radius)
    return { kind = kind, label = kind, radius = radius, hot = 0, pos = { x = 0, y = 0, z = 0 } }
end

---Asks every module of a type in `work` for that much, and the rest for none.
local function ask(slots, work)
    local power = slots:getPower()
    power:clearAsks()
    for moduleType, level in pairs(work) do
        if moduleType == "boost" then power:askBoost(level) else power:ask(moduleType, level) end
    end
    power:balance(0)
end

function ModuleSpectraTest:checkShip()
    local slots = slotsOf("Frigate")
    local power, object = slots:getPower(), objectOf("ship", 90)
    local signature = FittedSignature(slots)
    ask(slots, {})
    self:check(signature:update(object, DARK) and not signature:update(object, DARK),
        "a signature is added up once while nothing changes")
    local glow = HullGlow.strength(object.hot, object.radius)
    self:check(near(object.mw, power:getLoad()) and near(sum(object.spectrum), 0.1 * object.mw + glow),
        "it is its modules' power and its heat, and nothing else: %.3f", sum(object.spectrum))
    local idle = hum(object.spectrum)
    self:check(object.activity == "idle", "a ship at rest idles: %s", object.activity)
    object.shout = 1000
    signature:update(object, DARK)
    self:check(hum(object.spectrum) > idle + 99, "its scan shouts: %.2f from %.2f", hum(object.spectrum), idle)
    object.shout = 0
    self:check(signature:update(object, DARK) and near(hum(object.spectrum), idle), "and is silent after")

    ask(slots, { engine = 1 })
    self:check(signature:update(object, DARK) and hum(object.spectrum) > idle * 1.5 and object.activity == "thrust",
        "its engines make it louder: %.2f from %.2f, %s", hum(object.spectrum), idle, object.activity)
    ask(slots, { engine = 1, capacitor = 1 })
    signature:update(object, DARK)
    self:check(object.activity == "firing", "its guns' recharge shows it fires: %s", object.activity)

    -- Its shield generator off, then everything.
    ask(slots, {})
    signature:update(object, DARK)
    local before, off = sum(object.spectrum), nil
    glow = HullGlow.strength(object.hot, object.radius)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "shield-generator" then
            off = module.power.idle
            power:setOff(slot.id, true)
        end
    end
    power:measure()
    local changed = signature:update(object, DARK)
    glow = glow - HullGlow.strength(object.hot, object.radius)
    self:check(changed and near(before - sum(object.spectrum), 0.1 * off + glow, 1e-6),
        "a system that is off takes its part away: %.3f of %.3f", before - sum(object.spectrum), before)
    for _, slot in ipairs(slots:getSlots()) do
        if power:canSwitch(slot.id) then power:setOff(slot.id, true) end
    end
    power:measure()
    signature:update(object, DARK)
    self:check(object.mw == 0 and sum(object.spectrum) == 0, "one with all of them off is silent")
    signature:update(object, StarLight.SUN)
    self:check(sum(object.spectrum) > 0 and near(sum(object.spectrum), sum(object.spectrum, SIGHT - REACH), 0.02),
        "but for its light: %.3f", sum(object.spectrum))
end

function ModuleSpectraTest:checkLight()
    local slots, object = slotsOf("Frigate"), objectOf("ship", 90)
    local signature = FittedSignature(slots)
    local function light(lights)
        signature:update(object, lights)
        return sum(object.spectrum, SIGHT)
    end
    local at1, at2 = light(StarLight.SUN), light({ { flux = 0.25, kelvin = 5772 } })
    self:check(near(at2, at1 / 4, 1e-6), "twice as far from its star, a quarter of the light: %.4f of %.4f", at2, at1)
    local both = light({ { flux = 1, kelvin = 5772 }, { flux = 0.25, kelvin = 5772 } })
    self:check(near(both, at1 * 1.25, 1e-6), "two stars light it both: %.4f", both)
    for _, slot in ipairs(slots:getSlots()) do
        if slot.type == "free" then slots:setModule(slot.id, ShipModule.create(design("cloak-m"))) end
    end
    slots:getPower():measure()
    local fitted = light(StarLight.SUN)
    ask(slots, { cloak = 1 })
    local cloaked = light(StarLight.SUN)
    self:check(near(fitted, at1, 1e-6) and object.activity == "cloak" and cloaked < at1 * 1e-3,
        "a cloak that works hides its light: %.4f, %s", cloaked, object.activity)
end

---@param seed integer
---@return SlotsComponent
local function stationSlots(seed)
    return StationFit.slotsOf(Primitive.IcoSphere(2, 1), nil, ScaleConfig:toGameUnits(STATION_M, "starSystem"), seed)
end

function ModuleSpectraTest:checkStation()
    local slots, object = stationSlots(SEED), objectOf("station", STATION_M)
    local smelter = ProductionModules.Smelter
    local production = Economy.Production({ { module = smelter, recipe = smelter.recipes[1], size = 2 } })
    local signature = FittedSignature(slots, production)
    signature:update(object, DARK)
    local quiet, idle = hum(object.spectrum), object.mw
    self:check(idle > 50, "a station's modules draw power: %.1f MW", idle)
    production:getLines()[1].running = true
    signature:update(object, DARK)
    self:check(near(object.mw - idle, 2 * (smelter.power.full - smelter.power.idle)) and hum(object.spectrum) > quiet,
        "a station is louder while it produces: %.1f MW from %.1f", object.mw, idle)
    slots:getPower():ask("shield-generator", 1)
    local producing = hum(object.spectrum)
    signature:update(object, DARK)
    self:check(hum(object.spectrum) > producing, "and while its shield recharges: %.1f MW", object.mw)

    local function built(seed)
        local copy = objectOf("station", STATION_M)
        FittedSignature(stationSlots(seed)):update(copy, DARK)
        return copy.spectrum
    end
    local again, another = furthest(built(SEED), built(SEED)), furthest(built(SEED + 1), built(SEED))
    self:check(again == 0 and another > 0.01, "the same station sounds the same each time it is built: %.3f, %.3f",
        again, another)
end

-- Every ship kind ------------------------------------------------------------------------------------------

local STATES = {
    { "idle", {} },
    { "flying", { engine = 1, ["maneuvering-thrusters"] = 1 } },
    { "fighting", { engine = 1, ["maneuvering-thrusters"] = 1, capacitor = 1, ["shield-generator"] = 1 } },
}

---Logs what a hull draws and how far off a frigate's sensor hears it, in each state, and checks that against
---what its power or its glow alone says, whichever is louder.
function ModuleSpectraTest:checkHull(name, slots, object)
    local signature, frigate = FittedSignature(slots), SensorModel.newState(SensorModel.hulls.frigate)
    local parts = {}
    for i, state in ipairs(STATES) do
        ask(slots, state[2])
        signature:update(object, StarLight.SUN)
        local heard, power = SensorModel.ranges(frigate, object).detect, SensorModel.hullHeardWithin(object.mw)
        local glow = SensorModel.heardAt(HullGlow.strength(object.hot, object.radius))
        self:check(near(math.max(power, glow), heard, 0.05),
            "%s, %s: heard at %.1f km, by its power at %.1f, its glow at %.1f", name, state[1], heard / 1000,
            power / 1000, glow / 1000)
        parts[i] = string.format("%s %.1f MW, heard at %.0f km", state[1], object.mw, heard / 1000)
    end
    Log.Info("ModuleSpectraTest: HULL %-13s %s", name, table.concat(parts, "; "))
end

function ModuleSpectraTest:checkHulls()
    local names = {}
    for kindName, kind in pairs(ShipKinds) do
        if HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName) then
            names[#names + 1] = kindName
        end
    end
    table.sort(names)
    for _, name in ipairs(names) do self:checkHull(name, slotsOf(name), objectOf("ship", 20)) end
end

local function microseconds(what)
    local from = Engine:getTime()
    for i = 1, ROUNDS do what(i) end
    return (Engine:getTime() - from) / ROUNDS * 1e6
end

local function logCost()
    local slots, object = slotsOf("Frigate"), objectOf("ship", 90)
    local power, signature = slots:getPower(), FittedSignature(slots)
    local made = microseconds(function() FittedSignature(slots):update(object, StarLight.SUN) end)
    local changed = microseconds(function(i)
        power:ask("engine", i % 2)
        signature:update(object, StarLight.SUN)
    end)
    local same = microseconds(function() signature:update(object, StarLight.SUN) end)
    Log.Info("ModuleSpectraTest: COST of a frigate's signature: made %.1f us, changed %.1f us, unchanged %.1f us", made,
        changed, same)
end

function ModuleSpectraTest:onInit()
    self.passed, self.failures = 0, {}
    self:checkShapes()
    self:checkDetail()
    self:checkShip()
    self:checkLight()
    self:checkStation()
    self:checkHulls()
    logCost()

    Log.Info("ModuleSpectraTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("ModuleSpectraTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

return ModuleSpectraTest
