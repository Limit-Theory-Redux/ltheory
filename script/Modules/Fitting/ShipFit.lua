---A ship's fit: changes the modules in its slots and gives the ship what they come to (`StatFold`): its
---mass and how it flies, its shield, its armor, the capacitor its weapons draw on, its hold, its drone bay, its
---sensor's dials, its mining lasers and what its repair modules can do. What the rest of the game gives a ship of its
---kind (its flight profile, its hold's size) stands for its loadout of the starting designs; from there the fold moves
---each number by what its own modules give more or less. Run on every change of a module and of the power it gets
---(`ShipPowerSystem`), never each frame. A ship built without a loadout (a drone, a test's hull) is left as it is.
---Design: doc/script/fitting.md

local Constructs = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Drones = require("Modules.Drones.Components")
local Economy = require("Modules.Economy.Components")
local Physics = require("Modules.Physics.Components")
local Sensors = require("Modules.Sensors.Components")
local FittingComponents = require("Modules.Fitting.Components")
local FitRules = require("Modules.Fitting.FitRules")
local FittedFlight = require("Modules.Fitting.FittedFlight")
local FittingData = require("Modules.Fitting.FittingData")
local MendingOrder = require("Modules.Fitting.MendingOrder")
local ShipModule = require("Modules.Fitting.ShipModule")
local ShipPower = require("Modules.Fitting.ShipPower")
local StatFold = require("Modules.Fitting.StatFold")
local ModuleDamageDefs = require("Shared.Definitions.ModuleDamageDefs")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local SensorModel = require("Modules.Sensors.SensorModel")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")

local ShipFit = {}

local LASER, PLATING = "mining-laser", "armor-plating"
-- What a ship can't fly properly without: the reactor first, as it feeds the engines too.
local TO_FLY = { "reactor", "engine" }
-- Cargo that changes a ship's mass by less than this share of it waits for more: a hold filling unit by
-- unit is no new flight profile each time.
local LOAD_STEP = 0.001

---The ship's slots when it was built with a loadout, which the fold needs to measure against.
---@param ship Entity
---@return SlotsComponent|nil
local function slotsOf(ship)
    local slots = ship:get(FittingComponents.Slots)
    return slots and slots:getBuilt() and slots or nil
end

---The mass of what the ship's hold carries: an item's mass is in kilograms.
---@param ship Entity
---@return number kg
local function cargoOf(ship)
    local inventory = ship:get(Economy.Inventory)
    if not inventory then return 0 end
    return require("Modules.Economy.Managers.InventoryManager"):getMass(inventory)
end

---@param ship Entity
---@param slots SlotsComponent
---@param stats FittedStats
local function applyFlight(ship, slots, stats)
    local flight = ship:get(Constructs.FlightProfile)
    if not flight then return end
    local before, cargo = flight:getProfile(), cargoOf(ship)
    slots:setCargoMass(cargo)
    local profile = FittedFlight.profileOf(flight:getClass(), slots:getBuilt(), stats, cargo, flight:getOwn())
    flight:setProfile(profile)
    -- Its class's profile is on its body from the start.
    if profile == before and profile == flight:getClass() then return end
    local rbCmp = ship:get(Physics.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then FlightProfileHelper.applyToRigidBody(profile, rb) end
    local well = ship:get(Physics.GravityWell)
    if well then well:setLinearDrag(profile.linearDrag) end
end

---A new ship's shield is full; one that changes keeps its charge, up to what it holds now.
---@param ship Entity
---@param stats FittedStats
---@param was FittedStats|nil
local function applyShield(ship, stats, was)
    local defense = ship:get(Constructs.Defense)
    if not defense then return end
    if was and was.maxShield == stats.maxShield and was.shieldRegen == stats.shieldRegen then return end
    if not was and stats.maxShield <= 0 then return end
    local charge = was and defense:getCurrentShield() or stats.maxShield
    defense:setMaxShield(stats.maxShield)
    defense:setCurrentShield(charge)
    defense:setShieldRegen(stats.shieldRegen)
end

---A new ship's armor is whole. When its plates change, what is left of it stays, up to what they hold now: one that
---wears holds less, and mended it has the room again but not the armor, which is repaired apart
---(`DefenseComponent:repairArmor`).
---@param ship Entity
---@param stats FittedStats
---@param was FittedStats|nil
local function applyArmor(ship, stats, was)
    local defense = ship:get(Constructs.Defense)
    if not defense or (was and was.maxArmor or 0) == stats.maxArmor then return end
    local left = was and defense:getArmor() or stats.maxArmor
    defense:setMaxArmor(stats.maxArmor)
    defense:setCurrentArmor(left)
end

---Its weapons' capacitor, for a ship built with one of its own; else its armament's stays.
---@param ship Entity
---@param slots SlotsComponent
---@param stats FittedStats
local function applyCapacitor(ship, slots, stats)
    local capacitor = ship:get(Constructs.WeaponCapacitor)
    if capacitor and slots:getBuilt().charge > 0 then capacitor:setPool(stats.charge, stats.recharge) end
end

---The hold is given its size with the ship's kind, its built pods included: here it moves by what the
---pods hold more or less than before.
---@param ship Entity
---@param stats FittedStats
---@param was FittedStats|nil
local function applyHold(ship, stats, was)
    local inventory = was and was.hold ~= stats.hold and ship:get(Economy.Inventory)
    local capacity = inventory and inventory:getCapacity()
    if capacity then inventory:setCapacity(math.max(0, capacity + stats.hold - was.hold)) end
end

---@param ship Entity
---@param stats FittedStats
local function applyDroneBay(ship, stats)
    local bay = ship:get(Drones.DroneBay)
    if stats.droneBay and not bay then
        ship:add(Drones.DroneBay(stats.droneBay))
    elseif bay then
        bay:resize(stats.droneBay)
    end
end

---@param ship Entity
---@param stats FittedStats
---@param was FittedStats|nil
local function applyLasers(ship, stats, was)
    if was and was.lasers == stats.lasers and was.laserModel == stats.laserModel
        and was.laserSupply == stats.laserSupply then return end
    local laser = ship:get(Economy.MiningLaser)
    if stats.lasers > 0 then
        if laser then
            laser:setModel(stats.laserModel)
            laser:setCount(stats.lasers)
        else
            ship:add(Economy.MiningLaser(stats.laserModel, stats.lasers))
        end
        ship:get(Economy.MiningLaser):setSupply(stats.laserSupply)
    elseif laser and was then
        ship:remove(Economy.MiningLaser)
    end
end

---What its repair modules can do, while one of them runs. Once none does, nothing is asked of them any more.
---@param ship Entity
---@param stats FittedStats
local function applyRepair(ship, stats)
    local work = ship:get(FittingComponents.RepairWork)
    if stats.repair and work then
        work.rate = stats.repair
    elseif stats.repair then
        ship:add(FittingComponents.RepairWork(stats.repair))
    elseif work then
        ship:remove(FittingComponents.RepairWork)
        ShipPower.report(ship, "repair-module", 0)
    end
end

---The dials of a ship's sensor by its fitted array and computer; nil for a ship without a loadout.
---@param ship Entity
---@return SensorDials|nil
function ShipFit.sensorDials(ship)
    local slots = slotsOf(ship)
    if not slots then return nil end
    local stats = slots:getStats() or slots:getBuilt()
    local sensor = stats.sensor
    return { sensitivity = sensor.sensitivity, resolution = sensor.resolution,
        response = sensor.heatBand and SensorModel.responses.whole or SensorModel.responses.gapped,
        power = sensor.power, scanTime = stats.scanTime }
end

---What the modules come to, with the power they get.
---@param slots SlotsComponent
---@return FittedStats
local function foldOf(slots)
    local power = slots:getPower()
    if power then
        power:measure()
        power:balance(0)
    end
    return StatFold.of(slots)
end

---Folds the ship's modules, by the power each gets, and gives it what they come to. Call it when its modules
---have changed, and once a new ship has its slots and its body, before any of its modules changes.
---@param ship Entity
function ShipFit.refresh(ship)
    local slots = slotsOf(ship)
    if not slots then return end
    local was, stats = slots:getStats(), foldOf(slots)
    slots:setStats(stats)
    applyFlight(ship, slots, stats)
    applyShield(ship, stats, was)
    applyArmor(ship, stats, was)
    applyCapacitor(ship, slots, stats)
    applyHold(ship, stats, was)
    applyDroneBay(ship, stats)
    applyLasers(ship, stats, was)
    applyRepair(ship, stats)
    local sensor = was and ship:get(Sensors.Sensor)
    if sensor then sensor:setDials(require("Modules.Sensors.Systems.SensorSystem"):dialsFor(ship)) end
end

---Gives the ship the mass of the cargo it carries now. Call it when its hold has changed.
---@param ship Entity
function ShipFit.refreshLoad(ship)
    local slots = slotsOf(ship)
    local stats = slots and slots:getStats()
    local flight = stats and ship:get(Constructs.FlightProfile)
    if not flight then return end
    local cargo, before = cargoOf(ship), slots:getCargoMass()
    if cargo == before then return end
    if cargo > 0 and math.abs(cargo - before) < LOAD_STEP * flight:getProfile().mass then return end
    applyFlight(ship, slots, stats)
end

---The share of its armor a ship has left; 1 for one without.
---@param ship Entity
---@return number
function ShipFit.armorLeft(ship)
    local defense = ship:get(Constructs.Defense)
    local most = defense and defense:getMaxArmor() or 0
    return most > 0 and defense:getArmor() / most or 1
end

---What the hull of a ship and the plates its kind is built with take together: what a share of a ship's strength is
---measured against, so that a plate taken out or added doesn't change what a point of damage to it counts for.
---@param ship Entity
---@return number
function ShipFit.strengthOf(ship)
    local health, slots = ship:get(CoreComponents.Health), slotsOf(ship)
    return (health and health:getMaxHealth() or 0) + (slots and slots:getBuilt().maxArmor or 0)
end

---What is left of a ship's hull and armor, as a share of what the two take together. Its plates count as whole for
---that: one that breaks leaves the ship no better off.
---@param ship Entity
---@return number left 0 to 1; 0 for a wreck
---@return number hullPart The part of the two that is the hull's, up to 1 for a ship without plates
function ShipFit.leftOf(ship)
    local health, defense, slots = ship:get(CoreComponents.Health), ship:get(Constructs.Defense), slotsOf(ship)
    local hull = health and health:getCurrentHealth() or 0
    if hull <= 0 then return 0, 1 end
    local plates = 0
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        if module and module.type == PLATING then plates = plates + module.stats.armor end
    end
    local armor = defense and defense:getArmor() or 0
    local all = health:getMaxHealth() + math.max(plates, defense and defense:getMaxArmor() or 0)
    return (hull + armor) / all, health:getMaxHealth() / all
end

---The armor of a plate, by its health; 0 for any other module, and for none.
---@param module ShipModule|nil
---@return number
local function platingOf(module)
    if not module or module.type ~= PLATING then return 0 end
    return module.stats.armor * ShipModule.condition(module)
end

---Puts `module` in the slot `id`, or empties it (nil), and folds the ship. The armor left is spread evenly over a
---ship's plates: the one that comes out takes its part along, and the one that goes in is whole.
---@param ship Entity
---@param slots SlotsComponent
---@param id string
---@param module ShipModule|nil
local function change(ship, slots, id, module)
    -- What was mended since the last fold counts first, as the armor goes by the plates' health then.
    if slots:addMended(0) > 0 then ShipFit.refresh(ship) end
    local defense, out, new = ship:get(Constructs.Defense), platingOf(slots:getModule(id)), platingOf(module)
    local armor = defense and defense:getArmor() - out * ShipFit.armorLeft(ship) + new
    slots:setModule(id, module)
    ShipFit.refresh(ship)
    if defense and out + new > 0 then defense:setCurrentArmor(armor) end
end

---Fits `module` into the ship's slot `id`, in place of what is in it. A new plate is whole.
---@param ship Entity
---@param id string
---@param module ShipModule
---@return boolean fitted
---@return string|nil why Not
function ShipFit.fit(ship, id, module)
    local slots = slotsOf(ship)
    local slot = slots and slots:getSlot(id)
    if not slot then return false, "no slot " .. tostring(id) end
    local ok, why = FitRules.fits(FittingData.get(), slot, module)
    if not ok then return false, why end
    change(ship, slots, id, module)
    return true, nil
end

---Takes the module out of the ship's slot `id`.
---@param ship Entity
---@param id string
---@return ShipModule|nil module What was in it
function ShipFit.unfit(ship, id)
    local slots = slotsOf(ship)
    local module = slots and slots:getModule(id)
    if not module then return nil end
    change(ship, slots, id, nil)
    return module
end

---@class FitTrial What a change of one module would come to
---@field slots SlotsComponent A copy of the ship's, changed
---@field stats FittedStats
---@field profile FlightProfile|nil How the ship would fly, with the cargo it has now

---What the ship would come to with `module` in its slot `id`, or with that slot empty (nil), once its power
---has settled. The ship stays as it is. Nil for a ship without a loadout or without that slot.
---@param ship Entity
---@param id string
---@param module ShipModule|nil
---@return FitTrial|nil
function ShipFit.try(ship, id, module)
    local slots = slotsOf(ship)
    if not (slots and slots:getSlot(id)) then return nil end
    local changed, power = slots:copy(), slots:getPower()
    if power then changed:setPower(power:copyFor(changed)) end
    changed:setModule(id, module)
    local stats, flight = foldOf(changed), ship:get(Constructs.FlightProfile)
    local profile = flight
        and FittedFlight.profileOf(flight:getClass(), slots:getBuilt(), stats, cargoOf(ship), {}) or nil
    return { slots = changed, stats = stats, profile = profile }
end

---Sets the health of the module in the ship's slot `id`, within what it can have.
---@param ship Entity
---@param id string
---@param health number
function ShipFit.setHealth(ship, id, health)
    local slots = slotsOf(ship)
    local module = slots and slots:getModule(id)
    if not module then return end
    module.health.current = math.max(0, math.min(module.health.max, health))
    ShipFit.refresh(ship)
end

---Mends the ship's modules, broken ones too: each gets `share` of its whole health back, up to `most` of it. One
---that has more than that keeps it. The ship's hull and armor are left as they are.
---@param ship Entity
---@param share number 0 to 1
---@param most number|nil 0 to 1; whole when nil
---@return number restored The health its modules got back, together
---@return number whole And what they have when whole
function ShipFit.repairModules(ship, share, most)
    local slots, restored, whole = slotsOf(ship), 0, 0
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        local health = module and module.health
        if health then
            local had = health.current
            health.current = math.max(had, math.min(health.max * (most or 1), had + health.max * share))
            restored, whole = restored + health.current - had, whole + health.max
        end
    end
    if restored > 0 then ShipFit.refresh(ship) end
    return restored, whole
end

---Gives the ship's modules `points` of health, one after the other in the order repair modules mend in
---(`MendingOrder`), broken ones too. Its hull and armor are left as they are. The ship has what that comes to once
---it is worth a new fold (`ModuleDamageDefs.repair.foldShare`): a second's mending rarely is.
---@param ship Entity
---@param points number
---@return number left What its modules had no need of
function ShipFit.mendModules(ship, points)
    local slots = slotsOf(ship)
    if not slots then return points end
    local left, mended, reached = MendingOrder.spend(slots, points)
    if reached or mended > 0 and slots:addMended(mended) >= ModuleDamageDefs.repair.foldShare then
        ShipFit.refresh(ship)
    end
    return left
end

---The health of the ship's modules that aren't whole, as shares, to give another ship of its design.
---@param ship Entity
---@return table<string, number>|nil shares By slot id; nil when all are whole
function ShipFit.wearOf(ship)
    local slots, shares = slotsOf(ship), {}
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        local condition = module and ShipModule.condition(module) or 1
        if condition < 1 then shares[slot.id] = condition end
    end
    return next(shares) and shares or nil
end

---Gives the ship's modules the health `wearOf` read; the ones it doesn't name keep theirs.
---@param ship Entity
---@param shares table<string, number>
function ShipFit.setWear(ship, shares)
    local slots = slotsOf(ship)
    if not slots then return end
    for id, share in pairs(shares) do
        local module = slots:getModule(id)
        if module then module.health.current = module.health.max * share end
    end
    ShipFit.refresh(ship)
end

---Switches the module in the ship's slot `id` off, or on again. One that is off draws no power and gives the
---ship nothing, though it still weighs what it does; switched on, it takes a moment to work again
---(`ShipPower`). A module that draws no power can't be switched.
---@param ship Entity
---@param id string
---@param on boolean
---@return boolean switched Whether it is now on, or off, as asked
---@return string|nil why Not
function ShipFit.switch(ship, id, on)
    local slots = slotsOf(ship)
    local power = slots and slots:getPower()
    if not (power and slots:getModule(id)) then return false, "no module in slot " .. tostring(id) end
    if not power:canSwitch(id) then return false, "it draws no power" end
    power:setOff(id, not on)
    ShipFit.refresh(ship)
    return true, nil
end

---Whether a module of a type in the slots is unbroken. Whether it is on or gets power isn't counted.
---@param slots SlotsComponent
---@param moduleType string
---@return boolean
local function hasUnbroken(slots, moduleType)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == moduleType and ShipModule.condition(module) > 0 then return true end
    end
    return false
end

---What the ship can't fly properly without and hasn't got: a reactor, or else an engine, that isn't broken. It
---limps then, as a bare hull does (`BareHullDefs`).
---@param ship Entity
---@return string|nil moduleType "reactor" or "engine"; nil when it has both, or was built without a loadout
---@return number speed Its top speed now, as a share of its class's
function ShipFit.lacksToFly(ship)
    local slots, flight = slotsOf(ship), ship:get(Constructs.FlightProfile)
    if not (slots and flight) then return nil, 1 end
    for _, moduleType in ipairs(TO_FLY) do
        if not hasUnbroken(slots, moduleType) then
            return moduleType, flight:getProfile().maxSpeed / flight:getClass().maxSpeed
        end
    end
    return nil, 1
end

---The mining lasers in the ship's slots, working or not: how many there are, and the first one.
---@param ship Entity
---@return integer count
---@return ShipModule|nil first
local function laserModules(ship)
    local slots, count, first = slotsOf(ship), 0, nil
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        if module and module.type == LASER then count, first = count + 1, first or module end
    end
    return count, first
end

---Whether the ship mines with what is in its slots alone: one has a mining laser in it, working or not, or
---the ship was built with one and has had it taken out. Any other ship is lent one to mine with.
---@param ship Entity
---@return boolean
function ShipFit.minesFromSlots(ship)
    local slots = slotsOf(ship)
    return slots ~= nil and (slots:getBuilt().lasers > 0 or laserModules(ship) > 0)
end

---The ship's mining lasers, how many, and the model and the health of the first: those in its slots, working or
---not, else what it was given without a slot for one.
---@param ship Entity
---@return integer count
---@return string|nil model
---@return number|nil condition Its health as a share, as `ShipModule.condition`
function ShipFit.lasersOf(ship)
    local count, first = laserModules(ship)
    if first then return count, first.stats.model, ShipModule.condition(first) end
    local laser = ship:get(Economy.MiningLaser)
    if not laser then return 0, nil end
    return laser:getCount(), laser:getModel(), 1
end

---The design a mining laser of `model` (`LaserDesigns`) is built from; nil for one the game doesn't have. A laser
---the player found has the catalogue's first one, with its own maker, name, year and model.
---@param model string
---@return ModuleDesign|nil
function ShipFit.laserDesign(model)
    local data, first = FittingData.get(), nil
    for _, id in ipairs(data.designOrder) do
        local design = data.designs[id]
        if design.type == LASER then
            if design.stats.model == model then return design end
            first = first or design
        end
    end
    local found = first and LaserDesigns.get(model)
    if not (found and found.state) then return nil end
    return ShipModule.designOf({ own = { maker = found.maker, archetype = found.archetype or found.name,
        revision = found.revision, year = found.year, stats = { model = model } } }, first)
end

---Puts a new laser of `model` (`LaserDesigns`) in place of each of the ship's mining lasers that is of another model
---or damaged.
---@param ship Entity
---@param model string
function ShipFit.swapLasers(ship, model)
    local laser, slots = ship:get(Economy.MiningLaser), slotsOf(ship)
    if laser then laser:setModel(model) end
    local changed = false
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        local new = module and module.type == LASER
            and (module.stats.model ~= model or ShipModule.condition(module) < 1) and ShipFit.laserDesign(model)
        if new and FitRules.fits(FittingData.get(), slot, new) then
            slots:setModule(slot.id, ShipModule.create(new))
            changed = true
        end
    end
    if changed then ShipFit.refresh(ship) end
end

return ShipFit
