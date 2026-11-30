local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Constructs = require("Modules.Constructs.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---@class PlayerShipMount
---@field id string The socket's id
---@field zone string|nil Fore, mid or aft
---@field side string|nil Port or starboard
---@field size string|nil The mount's size class (sm, m, l, xl)
---@field role string|nil What the mount is for (line, heavy, point defense, missile...)
---@field weapon string|nil The weapon on it, by name; nil for an empty mount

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
---@field afterburnerFuel number|nil
---@field cargoMass number
---@field cargoCapacity number
---@field mounts PlayerShipMount[]

---The ship the player flies, read for the Ship overview and Loadout screens: its hull, flight numbers,
---defense, engines, hold and mounts (each mount's socket from the hull's generation, and the weapon
---its turret carries when the ship is armed, from its weapon battery). Read only.
---@class PlayerShipInfo
local PlayerShipInfo = Class("PlayerShipInfo", function(self) end)

-- The hull types' names, by `Enums.ShipType`.
local TYPES = { [Enums.ShipType.Fighter] = "Fighter", [Enums.ShipType.Basic] = "Basic", [Enums.ShipType.Capital] = "Capital" }

---The weapon battery of the ship (`WeaponCombatSystem`), or nil for an unarmed ship.
---@param ship Entity
---@return WeaponBattery|nil
local function batteryOf(ship)
    local combat = require("Modules.Presence").DormantShips.weaponCombat
    for _, battery in ipairs(combat and combat:getBatteries() or {}) do
        if battery.ship and battery.ship.id == ship.id then return battery end
    end
    return nil
end

---The mounts: the hull's sockets with what each carries.
---@param ship Entity
---@param data ShipDataComponent|nil
---@return PlayerShipMount[]
local function mountsOf(ship, data)
    local weapons = {}
    local battery = batteryOf(ship)
    if battery then
        local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
        for _, turret in ipairs(battery.turrets or {}) do
            local component = turret.component
            local ok, weapon = pcall(WeaponSystem.resolveWeapon, WeaponSystem, component)
            if component and ok and weapon then weapons[component:getMountId()] = weapon.name end
        end
    end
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

---The ship's name; "Your ship" while it has only its entity kind's (a ship made without a name).
---@param ship Entity
---@param name NameComponent|nil
---@return string
function PlayerShipInfo:nameOf(ship, name)
    local text = name and name:getName()
    if not text or text == "" or text:match("Entity$") then return "Your ship" end
    return text
end

---The player's ship, or nil without one.
---@return PlayerShipSummary|nil
function PlayerShipInfo:summary()
    local ship = PlayerManager:getShip()
    if not ship then return nil end
    local data = ship:get(Constructs.ShipData)
    local name = ship:get(NameComponent)
    local profile = Constructs.FlightProfile.ProfileOf(ship)
    local defense = ship:get(Constructs.Defense)
    local engines = ship:get(Constructs.Engines)
    local _, used, capacity = PlayerManager:cargo()
    local perMetre = ScaleConfig:toGameUnits(1, "starSystem")
    return {
        name = self:nameOf(ship, name),
        type = data and TYPES[data:getShipType()] or "?",
        class = data and (data:getClass() or data:getVariant()) or nil,
        profile = profile and profile.name or "?",
        mass = profile and profile.mass or 0,
        maxSpeed = profile and perMetre > 0 and profile.maxSpeed / perMetre or 0,
        travelDrive = ship:get(Constructs.TravelDrive) ~= nil,
        health = defense and defense:getCurrentHealth(), maxHealth = defense and defense:getMaxHealth(),
        shield = defense and defense:getCurrentShield(), maxShield = defense and defense:getMaxShield(),
        armor = defense and defense:getArmor(), shieldRegen = defense and defense:getShieldRegen(),
        engines = engines and #engines:getEngines() or 0,
        afterburnerFuel = engines and engines:getAfterburnerFuel() or nil,
        cargoMass = used, cargoCapacity = capacity,
        mounts = mountsOf(ship, data),
    }
end

return PlayerShipInfo()
