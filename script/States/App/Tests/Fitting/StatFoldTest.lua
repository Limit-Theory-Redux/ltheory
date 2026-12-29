--[=[
StatFoldTest: checks what a ship gets from the modules in its slots, on real hulls, without drawing.

- Every ship kind in every style, as built, folds to its flight profile (`FlightProfileDefs`): the thrust,
  the turning and the boost its machines give are the profile's, whatever number of nozzles its hull has,
  and its modules leave a fifth of its class's mass to its hull, with the most nozzles a design can have.
  It flies by the profile itself, its body at that mass.
- A ship is built with what its loadout has: its shield, full, its armor, whole, its drone bay and its mining lasers.
  A warship's plates are a quarter of what it takes past its shield, and only warships have them. What its
  modules give is written down here for every kind (`AS_BUILT`), so a new design changes no ship by accident.
- A ship saved before its kind had a shield is loaded with its module's, full, and loses it with the module.
- A big working ship's hold is its pods' and nothing else: they add up to its kind's, at the smallest and
  the largest size its hulls are drawn at. A broken pod takes its part of the hold, all of them the whole.
- A damaged module gives its share: a shield generator at half its health half a shield, an engine out its
  part of the thrust and of the top speed, with the travel drive too. Repaired, the ship flies by its
  class's profile again. With an engine or all of them out, an order gets the thrust it counts on, ahead and
  astern.
- A plate wears with its armor's room: half a plate holds half of it, and mended it has the room again but not the
  armor, which repair gives back. Taken out it takes what is left of it along, and leaves the ship lighter; a new one
  is whole, and is no mend for the others.
- A module taken out leaves the ship lighter; one that doesn't fit its slot is refused.
- A heat sink speeds up the recharge of the pool its ship's weapons draw on by its share, by its health, as soon as it
  is fitted and until it is taken out; the pool holds as much. A broken capacitor regains nothing with one either.
- Cargo makes a ship heavier and slower to turn, not slower; it counts once the hold has changed
  (`ShipLoadSystem`), and no longer when it is gone.
- A mining laser the player found is a module like the others: one ship has it, broken or not, until it is
  taken off or lost with the ship.
- A hull built without a loadout keeps its profile and takes no module.
- A design the game has changed changes the ships built of it since, against their class's profile.

Launch: ltr Fitting/StatFoldTest
Logs "StatFoldTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local Fitting = require("Modules.Fitting")
local Physics = require("Modules.Physics.Components")
local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local ShipRepair = require("Modules.Docking.Managers.ShipRepair")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local BareHull = require("Shared.Definitions.BareHullDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local Items = require("Shared.Registries.Items")
local SaveMigrations = require("Core.Save.SaveMigrations")
local SaveSchema = require("Core.Save.SaveSchema")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local NavAgentHelper = require("Shared.Helpers.NavAgentHelper")
local ShipBodyRules = require("Config.Gen.Rulesets.Ships.ShipBodies")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")

---@class StatFoldTest: Application
local StatFoldTest = Subclass("StatFoldTest", Application)

local SEED = 5791
-- A profile's field -> the fold's: the forces in newtons, then the torques, in the profile's own units.
local FORCES = { thrustForward = "thrust", thrustReverse = "reverse", thrustRight = "strafe", thrustUp = "lift" }
-- What each kind's modules give it as it is built, in every style: its shield and what that recharges a second (how
-- many pirates hold a working ship hangs on these, doc/script/flight.md), its armor, its capacitor's charge and
-- recharge, its sensor's sensitivity, the seconds of a scan, and its drones.
local AS_BUILT = {
    Fighter = { 0, 0, 0, 90, 50, 1, 6, 0 }, Bomber = { 500, 25, 0, 24, 6, 1, 6, 0 },
    Corvette = { 1000, 40, 750, 100, 52, 1.5, 6, 0 }, Frigate = { 3000, 75, 2500, 100, 52, 1.5, 3, 4 },
    Destroyer = { 6500, 120, 5500, 120, 63, 4, 2.8, 0 }, Cruiser = { 10000, 180, 9500, 136, 71.4, 4, 2.8, 6 },
    Battleship = { 15000, 250, 15000, 172, 87.15, 4, 2.8, 8 },
    Dreadnought = { 37500, 600, 37500, 365, 193.6, 4, 2.8, 16 }, Hauler = { 375, 15, 0, 0, 0, 1, 6, 0 },
    Miner = { 300, 12, 0, 0, 0, 1, 6, 0 }, MiningBarge = { 1600, 45, 0, 0, 0, 4, 6, 0 },
    Freighter = { 1900, 50, 0, 0, 0, 1.5, 6, 0 }, IndustryShip = { 3000, 65, 0, 0, 0, 1.5, 6, 3 },
    Tanker = { 3150, 65, 0, 0, 0, 1.5, 6, 0 }, ContainerShip = { 4200, 80, 0, 0, 0, 1.5, 6, 0 },
    BulkFreighter = { 5000, 90, 0, 0, 0, 1.5, 6, 0 }, ExpeditionShip = { 1900, 50, 0, 0, 0, 1.5, 6, 3 },
}
-- The share of what a warship takes past its shield that its plates do.
local PLATED = 0.25
local TORQUES = { torquePitch = "pitch", torqueYaw = "yaw", torqueRoll = "roll" }

function StatFoldTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

---@param a number
---@param b number
---@param tolerance number|nil A share; a body's numbers are single precision
---@return boolean
local function near(a, b, tolerance)
    return math.abs(a - b) <= (tolerance or 1e-6) * math.max(math.abs(b), 1e-9)
end

---@param kindName string
---@param style table
---@param loadout string|nil
---@return Entity
local function build(kindName, style, loadout)
    local kind = ShipKinds[kindName]
    local config = { generation = HullStyles.generationOf(style, kind.style or kindName),
        hull = HullClasses:sizeOf(kindName), position = Position(0, 0, 0), loadout = loadout,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"] }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    return ShipGenerator:create(SEED, Enums.ShipType.Fighter, config)
end

local function destroy(ship)
    Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

local function bodyOf(ship)
    return ship:get(Physics.RigidBody):getRigidBody()
end

---The first slot of the ship with a module of `moduleType` in it.
---@return string|nil slotId, ShipModule|nil module
local function moduleOf(ship, moduleType)
    local slots = ship:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == moduleType then return slot.id, module end
    end
    return nil, nil
end

---Gives each engine of the ship `share` of its health.
---@param ship Entity
---@param share number
local function setEngines(ship, share)
    local slots = ship:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "engine" then
            Fitting.ShipFit.setHealth(ship, slot.id, module.health.max * share)
        end
    end
end

---@param kind ShipKindDefinition
---@return FlightProfile
local function classOf(kind)
    return FlightProfileRegistry:get(Enums.FlightProfile[kind.flightProfile or "Solo"])
end

---What the modules of a kind's ship weigh with the most nozzles a design of the kind can have, an engine on
---each: the most its rules draw, and the pods some families add (a pair, or a pod's four arms). A big
---working ship's rules are its own generator's: what `ship` weighs.
---@param kindName string
---@param ship Entity
---@return number kg
local function heaviestFit(kindName, ship)
    local slots, rules = ship:get(Fitting.Components.Slots), ShipBodyRules.kinds[kindName]
    local mass, engines = slots:getBuilt().mass, Fitting.SlotLayout.count(slots:getSlots(), "engine")
    if not rules then return mass end
    local _, engine = moduleOf(ship, "engine")
    return mass + (rules.engines.max + (rules.families.Pod and 4 or 2) - engines) * engine.mass
end

---A new ship's armor is whole, and a quarter of what it takes past its shield, if it has any (`AS_BUILT`).
---@param name string
---@param kind ShipKindDefinition
---@param defense DefenseComponent The ship's
function StatFoldTest:checkPlates(name, kind, defense)
    local armor = defense:getMaxArmor()
    self:check(defense:getArmor() == armor, "%s: its armor, whole (%g of %g)", name, defense:getArmor(), armor)
    self:check(armor == 0 or near(armor, PLATED * (armor + kind.hullHealth)), "%s: plates of %g to a hull of %g", name,
        armor, kind.hullHealth)
end

---A ship of `kindName` as it is built, against its class.
function StatFoldTest:checkAsBuilt(name, kindName, style)
    local kind = ShipKinds[kindName]
    local ship, class = build(kindName, style, kind.name), classOf(kind)
    local slots = ship:get(Fitting.Components.Slots)
    local stats, newton = slots:getBuilt(), ScaleConfig:toGameUnits(1, "starSystem")
    for field, stat in pairs(FORCES) do
        self:check(near(stats[stat] * newton, class[field]), "%s: %s of %g is its profile's %g", name, stat,
            stats[stat] * newton, class[field])
    end
    for field, stat in pairs(TORQUES) do
        self:check(near(stats[stat], class[field]), "%s: %s of %g is its profile's %g", name, stat, stats[stat],
            class[field])
    end
    self:check(near(stats.boost, class.boostGain), "%s: a boost of %g is its profile's %g", name, stats.boost,
        class.boostGain)
    local heaviest = heaviestFit(kind.style or kindName, ship)
    self:check(stats.mass > 0 and heaviest <= 0.8 * class.mass, "%s: its modules weigh up to %.0f kg of %.0f", name,
        heaviest, class.mass)
    self:check(Constructs.FlightProfile.ProfileOf(ship) == class, "%s: flies by its class's profile", name)
    self:check(near(bodyOf(ship):getMass(), class.mass, 1e-3), "%s: weighs its class's mass (%.0f kg)", name,
        bodyOf(ship):getMass())
    local defense, bay = ship:get(Constructs.Defense), ship:get(Drones.DroneBay)
    self:check(defense:getMaxShield() == stats.maxShield and defense:getCurrentShield() == stats.maxShield,
        "%s: its shield, full (%g of %g)", name, defense:getCurrentShield(), stats.maxShield)
    self:checkPlates(name, kind, defense)
    local drones = stats.droneBay and stats.droneBay.capacity or 0
    local gives = { defense:getMaxShield(), defense:getShieldRegen(), defense:getMaxArmor(), stats.charge,
        stats.recharge, stats.sensor.sensitivity, stats.scanTime, drones }
    self:check(table.concat(gives, ", ") == table.concat(AS_BUILT[kindName] or {}, ", "),
        "%s: its modules give what its kind has as built (%s)", name, table.concat(gives, ", "))
    self:check((bay and bay.capacity or 0) == drones, "%s: its drone bay", name)
    local laser = ship:get(Economy.MiningLaser)
    self:check((laser and laser:getCount() or 0) == stats.lasers and (stats.lasers > 0) == (kind.miningLaser == true),
        "%s: its mining lasers (%d)", name, stats.lasers)
    self:check(not kind.miningLaser or stats.lasers == (kind.lasers or 1) and stats.laserModel == "MkI",
        "%s: as many Mk I lasers as its kind", name)
    self:check(stats.hold == kind.capacity or not kind.big and stats.hold < kind.capacity,
        "%s: its pods hold %g, its kind %g", name, stats.hold, kind.capacity)
    destroy(ship)
end

---The same kind at the ends of the sizes its hulls are drawn at (`HullStyleDefs`): a hull's size sets its
---slots', and its pods have to fit the smallest.
function StatFoldTest:checkSizes(name, kindName, style)
    local kind = ShipKinds[kindName]
    local generation = HullStyles.generationOf(style, kindName)
    for _, radiusM in ipairs(generation.params.radiusM) do
        local slots = ShipGenerator:slotsOf(SEED, Enums.ShipType.Fighter, { generation = generation,
            hull = HullClasses:sizeOf(kindName), scale = ScaleConfig:toGameUnits(radiusM, "starSystem"),
            loadout = kindName })
        self:check(slots:getBuilt().hold == kind.capacity, "%s of %g m in radius: its pods hold %g, its kind %g",
            name, radiusM, slots:getBuilt().hold, kind.capacity)
    end
end

---An order steers a ship by one thrust, ahead and astern, also when its engines and its thrusters have not the same.
---@param ship Entity
---@param profile FlightProfile The ship's, its engines weaker than its thrusters
function StatFoldTest:checkSteeredThrust(ship, profile)
    local axes, input = ffi.new("double[?]", NavWorld.AxisCount()), Constructs.ControlInput()
    local steered = FlightProfileHelper.steeredThrust(profile)
    self:check(profile.thrustForward < profile.thrustReverse, "its engines are weaker than its thrusters")
    for way, thrust in pairs({ [1] = profile.thrustForward, [-1] = profile.thrustReverse }) do
        axes[tonumber(NavAxis.ThrustForward)] = way
        NavAgentHelper.writeAxes(axes, 0, ship, input, 1 / 60)
        local push = input:getThrustForward() * thrust
        self:check(near(push, way * steered), "an order's full axis %d pushes with %g of %g", way, push, steered)
    end
end

function StatFoldTest:checkDamage(style)
    local ShipFit, class = Fitting.ShipFit, classOf(ShipKinds.Frigate)
    local ship = build("Frigate", style, "Frigate")
    local defense, body = ship:get(Constructs.Defense), bodyOf(ship)
    local shield = defense:getMaxShield()
    local id, generator = moduleOf(ship, "shield-generator")
    self:check(shield > 0 and generator ~= nil, "a frigate has a shield")
    ShipFit.setHealth(ship, id, generator.health.max / 2)
    self:check(near(defense:getMaxShield(), shield / 2) and near(defense:getCurrentShield(), shield / 2),
        "half a generator holds half a shield (%g of %g)", defense:getMaxShield(), shield)
    ShipFit.setHealth(ship, id, generator.health.max)
    self:check(near(defense:getMaxShield(), shield) and near(defense:getCurrentShield(), shield / 2),
        "repaired, it has room to charge (%g of %g)", defense:getCurrentShield(), defense:getMaxShield())

    local slots = ship:get(Fitting.Components.Slots)
    local engines = Fitting.SlotLayout.count(slots:getSlots(), "engine")
    local engineId, engine = moduleOf(ship, "engine")
    ShipFit.setHealth(ship, engineId, 0)
    local profile, share = Constructs.FlightProfile.ProfileOf(ship), math.max(BareHull.thrust, 1 - 1 / engines)
    self:check(near(profile.thrustForward, class.thrustForward * share)
        and near(profile.maxSpeed, class.maxSpeed * share) and profile.thrustReverse == class.thrustReverse,
        "one of its %d engines out takes its part of the thrust", engines)
    self:check(near(profile.driveSpeed, class.driveSpeed * share), "and of its speed with the travel drive")
    self:checkSteeredThrust(ship, profile)
    setEngines(ship, 0)
    profile = Constructs.FlightProfile.ProfileOf(ship)
    self:check(near(profile.thrustForward, class.thrustForward * BareHull.thrust), "with none left, the hull's own")
    self:checkSteeredThrust(ship, profile)
    setEngines(ship, 1)
    self:check(Constructs.FlightProfile.ProfileOf(ship) == class, "repaired, it flies by its class's profile again")

    self:check(ShipFit.unfit(ship, engineId) == engine and near(body:getMass(), class.mass - engine.mass, 1e-3),
        "an engine taken out leaves it lighter (%.0f of %.0f kg)", body:getMass(), class.mass)
    self:check(not ShipFit.fit(ship, engineId, generator), "a shield generator fits no engine slot")
    self:check(ShipFit.fit(ship, engineId, engine) and near(body:getMass(), class.mass, 1e-3),
        "the engine goes back in")
    destroy(ship)
end

---A dreadnought's two plates, worn, mended, taken out and replaced.
function StatFoldTest:checkArmor(style)
    local ShipFit, ship = Fitting.ShipFit, build("Dreadnought", style, "Dreadnought")
    local defense, body = ship:get(Constructs.Defense), bodyOf(ship)
    local id, plate = moduleOf(ship, "armor-plating")
    local whole, one, mass = defense:getMaxArmor(), plate.stats.armor, body:getMass()
    local function has(left, most, what)
        self:check(near(defense:getArmor(), left) and near(defense:getMaxArmor(), most), "%s: %g of %g, not %g of %g",
            what, defense:getArmor(), defense:getMaxArmor(), left, most)
    end
    self:check(whole == 2 * one, "a dreadnought has two plates (%g of %g)", whole, one)
    ShipFit.setHealth(ship, id, plate.health.max / 2)
    has(1.5 * one, 1.5 * one, "half a plate holds half its armor")
    ShipFit.setHealth(ship, id, plate.health.max)
    has(1.5 * one, whole, "mended, it has room for the rest")
    defense:repairArmor(whole)
    has(whole, whole, "which repair fills")

    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(ShipKinds.Dreadnought.hullHealth)
    health:setCurrentHealth(ShipKinds.Dreadnought.hullHealth)
    defense:setCurrentArmor(0)
    local points, strength, left = ShipRepair:damageOf(ship)
    self:check(points == whole and near(points / strength, 0.25, 1e-9) and near(left, 0.75, 1e-9),
        "all its armor is a quarter of a whole repair (%g of %g, %g left)", points, strength, left)
    defense:setCurrentArmor(0.4 * whole)
    self:check(ShipFit.unfit(ship, id) == plate and near(body:getMass(), mass - plate.mass, 1e-3),
        "a plate taken out leaves it lighter (%.0f of %.0f kg)", body:getMass(), mass)
    has(0.4 * one, one, "it takes its part of what is left along")
    self:check(ShipFit.strengthOf(ship) == whole + (ship:get(CoreComponents.Health):getMaxHealth()),
        "the ship is measured by what it is built with")
    self:check(ShipFit.fit(ship, id, Fitting.ShipModule.create(Fitting.FittingData.get().designs["armor-xl"])),
        "a heavier plate fits")
    has(0.4 * one + 2 * one, 3 * one, "it comes whole, and mends no other")
    ShipFit.setHealth(ship, id, 0)
    has(one, one, "broken, it holds nothing")
    ShipFit.unfit(ship, id)
    has(one, one, "and takes nothing along")
    destroy(ship)
end

---A heat sink in a frigate's free slot, and the pool its weapons would draw on.
function StatFoldTest:checkHeatSink(style)
    local ShipFit = Fitting.ShipFit
    local ship = build("Frigate", style, "Frigate")
    local slots = ship:get(Fitting.Components.Slots)
    local pool = ship:add(Constructs.WeaponCapacitor({ banks = { { id = "pool" } } }))
    local function rate() return pool:getBanks()[1].chargeRate end
    ShipFit.refresh(ship)
    local bare, _, size = rate(), pool:getPool()
    local id
    for _, slot in ipairs(slots:getSlots()) do id = slot.type == "free" and slot.id or id end
    local sink = Fitting.ShipModule.create(Fitting.FittingData.get().designs["heatsink-m"])
    local gain, cooling = sink.stats.rechargeGain, sink.stats.cooling
    self:check(ShipFit.fit(ship, id, sink) and gain > 0 and near(rate(), bare * (1 + gain))
        and slots:getStats().cooling == cooling, "a heat sink speeds the recharge up at once (%g, %g without)", rate(),
        bare)
    self:check(select(2, pool:getPool()) == size, "the pool holds as much")
    ShipFit.setHealth(ship, id, sink.health.max / 2)
    self:check(near(rate(), bare * (1 + gain / 2)) and near(slots:getStats().cooling, cooling / 2),
        "at half its health by half as much (%g)", rate())
    ShipFit.setHealth(ship, id, 0)
    self:check(rate() == bare and slots:getStats().cooling == 0, "broken by nothing (%g)", rate())
    ShipFit.setHealth(ship, id, sink.health.max)
    local capacitorId, capacitor = moduleOf(ship, "capacitor")
    ShipFit.setHealth(ship, capacitorId, 0)
    self:check(rate() == 0, "a broken capacitor regains nothing with a sink either (%g)", rate())
    ShipFit.setHealth(ship, capacitorId, capacitor.health.max)
    self:check(ShipFit.unfit(ship, id) == sink and rate() == bare, "taken out, the recharge is as it was (%g)", rate())
    destroy(ship)
end

function StatFoldTest:checkCargo(style)
    local class = classOf(ShipKinds.Hauler)
    local ship = build("Hauler", style, "Hauler")
    local inventory, body = ship:get(Economy.Inventory), bodyOf(ship)
    local rate, held = Constructs.FlightProfile.ProfileOf(ship).pilotTurnRate, 100
    local unit = Items:getDefinition(Items.RawMaterials.IronOre.id).mass
    InventoryManager:add(inventory, Items.RawMaterials.IronOre.id, held)
    Fitting.Systems.ShipLoad:update()
    local profile = Constructs.FlightProfile.ProfileOf(ship)
    self:check(near(body:getMass(), class.mass + held * unit, 1e-3), "cargo weighs: %.0f kg with %.0f in the hold",
        body:getMass(), held * unit)
    self:check(profile.pilotTurnRate < rate and near(profile.maxSpeed, class.maxSpeed),
        "laden, it turns slower (%.2f of %.2f) and is as fast", profile.pilotTurnRate, rate)
    InventoryManager:remove(inventory, Items.RawMaterials.IronOre.id, held)
    Fitting.Systems.ShipLoad:update()
    self:check(Constructs.FlightProfile.ProfileOf(ship) == class and near(body:getMass(), class.mass, 1e-3),
        "unloaded, it flies as built")
    destroy(ship)
end

---A big ship's hold as its pods break, one after the other.
function StatFoldTest:checkPods(style)
    local kind = ShipKinds.Freighter
    local ship = build("Freighter", style, "Freighter")
    local slots, inventory = ship:get(Fitting.Components.Slots), ship:get(Economy.Inventory)
    inventory:setCapacity(kind.capacity)
    local left = kind.capacity
    for _, slot in ipairs(slots:getSlots()) do
        local pod = slots:getModule(slot.id)
        if pod and pod.type == "cargo-pod" then
            Fitting.ShipFit.setHealth(ship, slot.id, 0)
            left = left - pod.stats.capacity
            self:check(inventory:getCapacity() == left, "a broken pod takes its %g of the hold (%g left, not %g)",
                pod.stats.capacity, inventory:getCapacity(), left)
        end
    end
    self:check(left == 0, "a freighter without its pods holds nothing (%g)", left)
    destroy(ship)
end

---A working ship saved when its kind had no shield, laid over one built with its generator as a load does.
function StatFoldTest:checkOldShip(kindName, style)
    local ship = build(kindName, style, kindName)
    local defense, schema = ship:get(Constructs.Defense), SaveSchema.byId.DefenseComponent
    local full, regen = defense:getMaxShield(), defense:getShieldRegen()
    local ctx = { dropField = function() end }
    local record = SaveSchema.record(schema, defense, ctx)
    record._maxShield, record._currentShield, record._shieldRegen = 0, 0, 0
    SaveSchema.apply(schema, defense, SaveMigrations.migrate(schema.id, 2, schema.version, record, ctx), ctx)
    self:check(full > 0 and defense:getMaxShield() == full and defense:getCurrentShield() == full
        and defense:getShieldRegen() == regen, "an old %s gets its module's shield, full (%g of %g)",
        kindName, defense:getCurrentShield(), full)
    Fitting.ShipFit.unfit(ship, (moduleOf(ship, "shield-generator")))
    self:check(defense:getMaxShield() == 0 and defense:getShieldRegen() == 0, "and loses it with the module (%g)",
        defense:getMaxShield())
    destroy(ship)
end

---A mining laser the player found, on a miner and beside an industry ship.
function StatFoldTest:checkFoundLaser(style)
    local ShipFit, model = Fitting.ShipFit, "found:test"
    local ship, large = build("Miner", style, "Miner"), build("IndustryShip", style, "IndustryShip")
    LaserDesigns.clear()
    LaserDesigns.add({ model = model, name = "Orrin Dynamics Rockbiter", maker = "Orrin Dynamics",
        archetype = "Rockbiter", revision = 1, year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14,
        rechargeS = 5 })
    local found = LaserDesigns.get(model)
    self:check(LaserDesigns.waitsFor(ship) and not LaserDesigns.waitsFor(large),
        "a found laser waits for a ship with a single laser")

    local function fit()
        ShipFit.swapLasers(ship, model)
        LaserDesigns.swapped("MkI", model)
        return moduleOf(ship, "mining-laser")
    end
    local id, module = fit()
    local laser = ship:get(Economy.MiningLaser)
    self:check(module.stats.model == model and module.archetype == "Rockbiter" and module.year == 60,
        "it goes into the miner's slot")
    self:check(laser:getModel() == model and laser:getCount() == 1 and laser:getStats() == found,
        "and the miner mines with it alone")
    ShipFit.setHealth(ship, id, 0)
    local count, on = ShipFit.lasersOf(ship)
    self:check(not ship:get(Economy.MiningLaser) and count == 1 and on == model and not LaserDesigns.waitsFor(ship),
        "broken, it is still the one the miner has")
    ShipFit.setHealth(ship, id, module.health.max)
    self:check(ship:get(Economy.MiningLaser):getModel() == model, "repaired, the miner mines with it again")

    LaserDesigns.takeOff(ship)
    local _, first = moduleOf(ship, "mining-laser")
    self:check(found.state == "stored" and first.stats.model == "MkI"
        and ship:get(Economy.MiningLaser):getModel() == "MkI", "taken off, it waits and a Mk I takes its place")
    ShipFit.setHealth(ship, fit(), 0)
    LaserDesigns.lose(ship)
    self:check(found.state == "gone", "lost with the ship, broken or not")
    LaserDesigns.clear()
    destroy(ship)
    destroy(large)
end

function StatFoldTest:checkBare(style)
    local ship, class = build("Frigate", style, nil), classOf(ShipKinds.Frigate)
    local module = Fitting.ShipModule.create(Fitting.FittingData.get().designs["engine-sm"])
    self:check(Constructs.FlightProfile.ProfileOf(ship) == class, "a hull without a loadout keeps its profile")
    self:check(not Fitting.ShipFit.fit(ship, "engine.1", module) and Fitting.ShipFit.sensorDials(ship) == nil,
        "and takes no module")
    destroy(ship)
end

---A game whose engines were made stronger: its next ship is faster than its class.
function StatFoldTest:checkChangedDesign(style)
    local class = classOf(ShipKinds.Frigate)
    local before = build("Frigate", style, "Frigate")
    local _, engine = moduleOf(before, "engine")
    local design = DeepClone(Fitting.FittingData.get().designs[engine.blueprint])
    design.stats.thrust = design.stats.thrust * 1.5
    self:check(Fitting.ModuleDesigns.put(design) == nil, "the game changes its engine")
    local after = build("Frigate", style, "Frigate")
    local speed = Constructs.FlightProfile.ProfileOf(after).maxSpeed
    self:check(near(speed, class.maxSpeed * 1.5), "a frigate built since is faster (%g of %g)", speed, class.maxSpeed)
    Fitting.ShipFit.refresh(before)
    self:check(Constructs.FlightProfile.ProfileOf(before) == class, "one built before flies as it did")
    destroy(before)
    destroy(after)
    SaveGame.begin()
end

function StatFoldTest:onInit()
    self.passed, self.failures = 0, {}
    local names, styled = {}, nil
    for name in pairs(HullStyles.styles) do names[#names + 1] = name end
    table.sort(names)
    for _, styleName in ipairs(names) do
        local style = HullStyles.styles[styleName]
        for kindName, kind in pairs(ShipKinds) do
            if HullStyles.generationOf(style, kind.style or kindName) then
                self:checkAsBuilt(styleName .. " " .. kindName, kindName, style)
                if kind.big then self:checkSizes(styleName .. " " .. kindName, kindName, style) end
                if kindName == "Frigate" then styled = styled or style end
            end
        end
    end
    self:checkDamage(styled)
    self:checkArmor(styled)
    self:checkHeatSink(styled)
    self:checkCargo(styled)
    self:checkPods(styled)
    SaveGame.loadSchemas()
    for kindName in pairs(AS_BUILT) do
        if not ShipKinds[kindName].armed then self:checkOldShip(kindName, styled) end
    end
    self:checkFoundLaser(styled)
    self:checkBare(styled)
    self:checkChangedDesign(styled)

    Log.Info("StatFoldTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("StatFoldTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

return StatFoldTest
