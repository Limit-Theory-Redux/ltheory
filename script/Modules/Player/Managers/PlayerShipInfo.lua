local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CoreComponents = require("Modules.Core.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Constructs = require("Modules.Constructs.Components")
local FittingComponents = require("Modules.Fitting.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---@class PlayerShipMount
---@field id string The socket's id
---@field zone string|nil Fore, mid or aft
---@field side string|nil Port or starboard
---@field size string|nil The mount's size class (sm, m, l, xl)
---@field role string|nil What the mount is for (line, heavy, point defense, missile...)
---@field weapon string|nil The weapon on it, by name; nil for an empty mount
---@field group integer|nil The weapon group that fires it

---@class PlayerShipBank
---@field id string Its energy's name, as the armament names the bank ("laser", "plasma")
---@field charge number
---@field maxCharge number
---@field rate number The charge it regains a second
---@field used boolean Whether a weapon on the ship draws on it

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
---@field banks PlayerShipBank[] Its capacitor's banks; none without a capacitor
---@field power PlayerShipPower|nil What its reactors supply and its modules draw; nil without modules
---@field groups PlayerShipGroup[] Its weapon groups, in the order the wheel picks them
---@field picked integer The weapon group the trigger fires

---The ship the player flies, read: its hull, flight numbers, defense, engines, hold and mounts (each
---mount's socket from the hull's generation, the weapon its turret carries when the ship is armed,
---from its weapon battery, and the weapon group that fires it), its capacitor's banks, and the power
---its fitted modules supply and draw. Read only.
---@class PlayerShipInfo
local PlayerShipInfo = Class("PlayerShipInfo", function(self) end)

-- The hull types' names, by `Enums.ShipType`.
local TYPES = {
    [Enums.ShipType.Fighter] = "Fighter", [Enums.ShipType.Basic] = "Basic", [Enums.ShipType.Capital] = "Capital",
}

---The weapon battery of the ship (`WeaponCombatSystem`, through `DormantShipSystem:batteryOf`), or
---nil for an unarmed ship.
---@param ship Entity
---@return WeaponBattery|nil
local function batteryOf(ship)
    return require("Modules.Presence").DormantShips:batteryOf(ship)
end

---The weapons on the battery's turrets by mount id, and the capacitor groups they draw on.
---@param battery WeaponBattery|nil
---@return table<string, string> weapons, table<integer, boolean> draws
local function armamentOf(battery)
    local weapons, draws = {}, {}
    if not battery then return weapons, draws end
    local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
    for _, turret in ipairs(battery.turrets or {}) do
        local component = turret.component
        local weapon = component and WeaponSystem:resolveWeapon(component)
        if weapon then
            weapons[component:getMountId()] = weapon.name
            if weapon.capacitorGroup then draws[weapon.capacitorGroup] = true end
        end
    end
    return weapons, draws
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

---The capacitor's banks, each marked used when a weapon draws on it.
---@param ship Entity
---@param draws table<integer, boolean> The capacitor groups the weapons draw on (`armamentOf`)
---@return PlayerShipBank[]
local function banksOf(ship, draws)
    local capacitor = ship:get(Constructs.WeaponCapacitor)
    local banks = {}
    for _, bank in ipairs(capacitor and capacitor:getBanks() or {}) do
        banks[#banks + 1] = { id = bank.id, charge = bank.charge, maxCharge = bank.maxCharge, rate = bank.chargeRate,
            used = bank.groupId ~= nil and draws[bank.groupId] == true }
    end
    return banks
end

---What the fitted reactors supply and the fitted modules draw; nil without a module fitted.
---@param slots SlotsComponent|nil
---@return PlayerShipPower|nil
local function powerOf(slots)
    local power, fitted = { output = 0, idle = 0, full = 0, draws = {} }, false
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        if module then
            fitted = true
            if module.type == "reactor" then power.output = power.output + (module.stats.output or 0) end
            local idle, full = module.power and module.power.idle or 0, module.power and module.power.full or 0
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

---Adds the hull's type and class and its flight numbers to `s`.
---@param s PlayerShipSummary
---@param ship Entity
---@param data ShipDataComponent|nil
local function addFlight(s, ship, data)
    local profile = Constructs.FlightProfile.ProfileOf(ship)
    local perMetre = ScaleConfig:toGameUnits(1, "starSystem")
    s.type = data and TYPES[data:getShipType()] or "?"
    s.class = data and (data:getClass() or data:getVariant()) or nil
    s.profile = profile and profile.name or "?"
    s.mass = profile and profile.mass or 0
    s.maxSpeed = profile and perMetre > 0 and profile.maxSpeed / perMetre or 0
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

---The player's ship, or nil without one.
---@return PlayerShipSummary|nil
function PlayerShipInfo:summary()
    local ship = PlayerManager:getShip()
    if not ship then return nil end
    local data = ship:get(Constructs.ShipData)
    local _, used, capacity = PlayerManager:cargo()
    local battery = batteryOf(ship)
    local weapons, draws = armamentOf(battery)
    local mounts = mountsOf(data, weapons)
    local groups, picked = groupsOf(ship, battery, mounts)
    local slots = ship:get(FittingComponents.Slots)
    local s = {
        name = self:nameOf(ship, ship:get(NameComponent)),
        cargoMass = used, cargoCapacity = capacity,
        mounts = mounts, groups = groups, picked = picked,
        sizeClass = slots and slots:getSizeClass() or nil,
        banks = banksOf(ship, draws), power = powerOf(slots),
    }
    addFlight(s, ship, data)
    s.class = require("Modules.Player.Managers.PlayerShipSwap"):kindOf(ship) or s.class
    addCondition(s, ship)
    return s
end

return PlayerShipInfo()
