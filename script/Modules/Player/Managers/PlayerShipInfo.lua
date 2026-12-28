local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CoreComponents = require("Modules.Core.Components")
local ShipPower = require("Modules.Fitting.ShipPower")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local FittingComponents = require("Modules.Fitting.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- Design: doc/script/player.md

---@class PlayerShipMount
---@field id string The socket's id
---@field zone string|nil Fore, mid or aft
---@field side string|nil Port or starboard
---@field size string|nil The mount's size class (sm, m, l, xl)
---@field role string|nil What the mount is for (line, heavy, point defense, missile...)
---@field weapon string|nil The weapon on it, by name; nil for an empty mount
---@field group integer|nil The weapon group that fires it

---@class PlayerShipCapacitor
---@field charge number
---@field maxCharge number
---@field rate number The charge it regains a second

---@class PlayerShipDraw
---@field type string Its module type
---@field name string Its module's archetype
---@field idle number MW drawn idle
---@field full number MW drawn fully working

---@class PlayerShipPower
---@field output number MW its reactors supply
---@field idle number MW its modules draw idle, in all
---@field full number MW they draw fully working, in all
---@field draws PlayerShipDraw[] Each fitted module that draws power, in slot order

---@class PlayerShipGroup
---@field kind string guns, missiles or mining (`PlayerWeaponGroups.KINDS`)
---@field mounts integer How many mounts it fires

---@class PlayerShipSummary
---@field name string Its name ("Your ship" without one of its own)
---@field type string The hull's type (fighter, basic, capital)
---@field class string|nil The hull's class or variant
---@field profile string The flight profile's name
---@field mass number kg
---@field maxSpeed number m/s, without the travel drive
---@field acceleration number m/s2 along the nose at full thrust, without boost, for the mass it has now
---@field turnRate number deg/s of full steering, for the mass it has now
---@field travelDrive boolean
---@field health number|nil
---@field maxHealth number|nil
---@field shield number|nil
---@field maxShield number|nil
---@field armor number|nil
---@field shieldRegen number|nil
---@field engines integer
---@field afterburnerFuel number|nil The afterburner's fuel now
---@field afterburnerMax number|nil What its tank holds
---@field cargoMass number
---@field cargoCapacity number
---@field mounts PlayerShipMount[]
---@field sizeClass integer|nil Its hull's size class (`SlotsComponent`); nil without slots
---@field capacitor PlayerShipCapacitor|nil The one pool its weapons and boost draw on; nil without a capacitor
---@field power PlayerShipPower|nil What its reactors supply and its modules draw; nil without modules
---@field groups PlayerShipGroup[] Its weapon groups, in the order the wheel picks them
---@field picked integer The weapon group the trigger fires

---The ship the player flies, or another of theirs, read: its hull, flight numbers, defense, engines, hold
---and mounts (each mount's socket from the hull's generation, the weapon its turret carries when the ship
---is armed, from its weapon battery, and the weapon group that fires it), its capacitor, and the power
---its fitted modules supply and draw. Read only.
---@class PlayerShipInfo
local PlayerShipInfo = Class("PlayerShipInfo", function(self) end)

-- The hull types' names, by `Enums.ShipType`.
local TYPES = {
    [Enums.ShipType.Fighter] = "Fighter", [Enums.ShipType.Basic] = "Basic", [Enums.ShipType.Capital] = "Capital",
}

---The weapon battery of the ship (`WeaponCombatSystem`, through `DormantShipSystem:batteryOf`; a virtual
---ship, as one docked is, keeps its own), or nil for an unarmed ship.
---@param ship Entity
---@return WeaponBattery|nil
local function batteryOf(ship)
    local dormant = ship:get(require("Modules.Presence.Components").Dormant)
    return dormant and dormant.battery or require("Modules.Presence").DormantShips:batteryOf(ship)
end

---The weapons on the battery's turrets by mount id.
---@param battery WeaponBattery|nil
---@return table<string, string> weapons
local function armamentOf(battery)
    local weapons = {}
    if not battery then return weapons end
    local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
    for _, turret in ipairs(battery.turrets or {}) do
        local component = turret.component
        local weapon = component and WeaponSystem:resolveWeapon(component)
        if weapon then weapons[component:getMountId()] = weapon.name end
    end
    return weapons
end

---The mounts: the hull's sockets with what each carries.
---@param data ShipDataComponent|nil
---@param weapons table<string, string> The weapons by mount id (`armamentOf`); emptied
---@return PlayerShipMount[]
local function mountsOf(data, weapons)
    local mounts = {}
    for _, socket in ipairs(data and data:getGeneratedMountSockets() or {}) do
        local id = socket.socketId or tostring(#mounts + 1)
        mounts[#mounts + 1] = { id = id, zone = socket.zone, side = socket.side, size = socket.mountSizeClass,
            role = socket.mountRole, weapon = weapons[id] }
        weapons[id] = nil
    end
    -- Turrets on mounts the hull's sockets don't list.
    for id, name in pairs(weapons) do mounts[#mounts + 1] = { id = tostring(id), weapon = name } end
    return mounts
end

---The weapon groups (`PlayerWeaponGroups.groupsOf`), each mount's group set on it, and the picked one.
---@param ship Entity
---@param battery WeaponBattery|nil
---@param mounts PlayerShipMount[]
---@return PlayerShipGroup[] groups, integer picked
local function groupsOf(ship, battery, mounts)
    local PlayerWeaponGroups = require("Modules.Player.Managers.PlayerWeaponGroups")
    local groups, picked = PlayerWeaponGroups.groupsOf(ship, battery)
    local list, byMount = {}, {}
    for i, group in ipairs(groups) do
        list[i] = { kind = group.kind, mounts = #group.mounts }
        for _, id in ipairs(group.mounts) do byMount[tostring(id)] = i end
    end
    for _, mount in ipairs(mounts) do mount.group = byMount[tostring(mount.id)] end
    return list, picked
end

---The capacitor's charge, over all it holds; nil for a ship without one, or with one that holds nothing.
---@param ship Entity
---@return PlayerShipCapacitor|nil
local function capacitorOf(ship)
    local capacitor = ship:get(Constructs.WeaponCapacitor)
    local pool = { charge = 0, maxCharge = 0, rate = 0 }
    for _, bank in ipairs(capacitor and capacitor:getBanks() or {}) do
        pool.charge, pool.maxCharge = pool.charge + bank.charge, pool.maxCharge + bank.maxCharge
        pool.rate = pool.rate + bank.chargeRate
    end
    return pool.maxCharge > 0 and pool or nil
end

---What the fitted reactors supply, by their health, and the fitted modules draw (`ShipPower`); nil without a
---module fitted.
---@param slots SlotsComponent|nil
---@return PlayerShipPower|nil
local function powerOf(slots)
    if not slots then return nil end
    local share, fitted = slots:getPower() or ShipPower(slots), false
    local power = { output = share:reactorOutput(), idle = 0, full = 0, draws = {} }
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module then
            fitted = true
            local idle, range = share:drawsOf(module)
            local full = idle + range
            if full > 0 then
                power.idle, power.full = power.idle + idle, power.full + full
                power.draws[#power.draws + 1] =
                    { type = module.type, name = module.archetype, idle = idle, full = full }
            end
        end
    end
    return fitted and power or nil
end

---The ship's name; "Your ship" while nothing has named it.
---@param ship Entity
---@param name NameComponent|nil
---@return string
function PlayerShipInfo:nameOf(ship, name)
    return name and name:getOwnName() or "Your ship"
end

---How fast a ship picks up speed and turns, for the mass its profile has.
---@param profile FlightProfile|nil
---@return number acceleration m/s2, along the nose at full thrust
---@return number turnRate deg/s of full steering
local function agilityOf(profile)
    if not profile then return 0, 0 end
    return profile.thrustForward / profile.mass / ScaleConfig:toGameUnits(1, "starSystem"), profile.pilotTurnRate
end

---Puts what a flight profile makes of a ship in `s`: its mass, its top speed and its agility.
---@param s PlayerShipSummary
---@param profile FlightProfile|nil
local function setFlight(s, profile)
    s.mass = profile and profile.mass or 0
    s.maxSpeed = profile and profile.maxSpeed / ScaleConfig:toGameUnits(1, "starSystem") or 0
    s.acceleration, s.turnRate = agilityOf(profile)
end

---What the nimblest kinds of ship reach, as they are built: what a ship's own figures compare with.
---@return number acceleration m/s2, along the nose at full thrust
---@return number turnRate deg/s of full steering
function PlayerShipInfo:nimblest()
    local acceleration, turnRate = 0, 0
    for _, kind in pairs(ShipKinds) do
        local a, t = agilityOf(FlightProfileRegistry:get(Enums.FlightProfile[kind.flightProfile or "Solo"]))
        acceleration, turnRate = math.max(acceleration, a), math.max(turnRate, t)
    end
    return acceleration, turnRate
end

---Adds the hull's type and class and its flight numbers to `s`.
---@param s PlayerShipSummary
---@param ship Entity
---@param data ShipDataComponent|nil
local function addFlight(s, ship, data)
    local profile = Constructs.FlightProfile.ProfileOf(ship)
    s.type = data and TYPES[data:getShipType()] or "?"
    s.class = data and (data:getClass() or data:getVariant()) or nil
    s.profile = profile and profile.name or "?"
    setFlight(s, profile)
    s.travelDrive = ship:get(Constructs.TravelDrive) ~= nil
end

---Adds the hull's and shield's state and the engines' to `s`.
---@param s PlayerShipSummary
---@param ship Entity
local function addCondition(s, ship)
    local health, defense = ship:get(CoreComponents.Health), ship:get(Constructs.Defense)
    if health then s.health, s.maxHealth = health:getCurrentHealth(), health:getMaxHealth() end
    if defense then
        s.shield, s.maxShield = defense:getCurrentShield(), defense:getMaxShield()
        s.armor, s.shieldRegen = defense:getArmor(), defense:getShieldRegen()
    end
    local engines = ship:get(Constructs.Engines)
    s.engines = engines and #engines:getEngines() or 0
    if engines then s.afterburnerFuel, s.afterburnerMax = engines:getCurrentFuel(), engines:getAfterburnerFuel() end
end

---What the ship is in words ("Hauler") when it is one of the player's fleet, flown or not; nil otherwise.
---@param ship Entity
---@return string|nil
local function fleetKindOf(ship)
    if ship == PlayerManager:getShip() then
        return require("Modules.Player.Managers.PlayerShipSwap"):kindOf(ship)
    end
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if entry.entity == ship then return ShipKinds[entry.kind].name end
    end
    return nil
end

---What the ship is in words: one of the player's fleet by its kind ("Hauler"), else by its hull's class.
---@param ship Entity
---@return string
function PlayerShipInfo:kindOf(ship)
    local data = ship:get(Constructs.ShipData)
    return fleetKindOf(ship) or data and (data:getClass() or data:getVariant() or TYPES[data:getShipType()]) or "?"
end

---The mass of what the ship's hold carries, and what it takes.
---@param ship Entity
---@return number used, number capacity
local function holdOf(ship)
    local inventory = ship:get(Economy.Inventory)
    if not inventory then return 0, 0 end
    return InventoryManager:getMass(inventory), inventory:getCapacity()
end

---A ship of the player's: the one they fly by default. Nil without one.
---@param ship Entity|nil
---@return PlayerShipSummary|nil
function PlayerShipInfo:summary(ship)
    ship = ship or PlayerManager:getShip()
    if not ship then return nil end
    local data = ship:get(Constructs.ShipData)
    local used, capacity = holdOf(ship)
    local battery = batteryOf(ship)
    local mounts = mountsOf(data, armamentOf(battery))
    local groups, picked = groupsOf(ship, battery, mounts)
    local slots = ship:get(FittingComponents.Slots)
    local s = {
        name = self:nameOf(ship, ship:get(NameComponent)),
        cargoMass = used, cargoCapacity = capacity,
        mounts = mounts, groups = groups, picked = picked,
        sizeClass = slots and slots:getSizeClass() or nil,
        capacitor = capacitorOf(ship), power = powerOf(slots),
    }
    addFlight(s, ship, data)
    s.class = fleetKindOf(ship) or s.class
    addCondition(s, ship)
    return s
end

---A ship's summary as a change of its modules would make it (`ShipFit.try`): its power and how it flies are
---the change's, the rest is `s`'s.
---@param s PlayerShipSummary
---@param trial FitTrial
---@return PlayerShipSummary
function PlayerShipInfo:tried(s, trial)
    local after = {}
    for key, value in pairs(s) do after[key] = value end
    after.power = powerOf(trial.slots)
    if trial.profile then setFlight(after, trial.profile) end
    return after
end

return PlayerShipInfo()
