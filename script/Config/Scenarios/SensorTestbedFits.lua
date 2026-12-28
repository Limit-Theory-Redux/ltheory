-- What the ships and stations of the Sensor Testbed are fitted with, and how hard it works: the game's
-- loadouts, in slots without a hull, since most of them are too far off to have one. A flying fighter draws
-- about 8 MW, a frigate whose shield recharges 50, a battleship at work 570 and a station at work 540.

local FittedSignature = require("Modules.Sensors.FittedSignature")
local Economy = require("Modules.Economy.Components")
local FittingComponents = require("Modules.Fitting.Components")
local FittingData = require("Modules.Fitting.FittingData")
local Loadouts = require("Modules.Fitting.Loadouts")
local ShipPower = require("Modules.Fitting.ShipPower")
local SlotLayout = require("Modules.Fitting.SlotLayout")
local StatFold = require("Modules.Fitting.StatFold")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")

local SensorTestbedFits = {}

-- The size class of the hull each loadout is made for.
local SIZE_CLASS = { Fighter = 1, Corvette = 2, Frigate = 3, Destroyer = 4, Cruiser = 5, Battleship = 6,
    Dreadnought = 7, Station = 7 }
-- What a ship can be told to do, and its name.
SensorTestbedFits.activities = { "idle", "thrust", "boost", "firing", "cloak" }
SensorTestbedFits.activityNames = {
    idle = "Idle", thrust = "Thrusting", boost = "Boosting", firing = "Firing", cloak = "Cloaked",
}
-- What that asks of its modules; a cloaked one coasts.
local FLIES = { engine = 1, ["maneuvering-thrusters"] = 1 }
local WORK = {
    idle = {}, thrust = FLIES, boost = FLIES, cloak = { cloak = 1 },
    firing = { engine = 1, ["maneuvering-thrusters"] = 1, capacitor = 1 },
}
-- What always works, whatever else its hull does, by loadout.
local ALWAYS = {
    Battleship = { "sensor-array", "computer", "comms-relay", "repair-module", "drone-bay" },
    Station = { "sensor-array", "computer", "comms-relay" },
}
-- What a station produces, by module and size.
local PRODUCES = { Smelter = 2, Foundry = 2 }

---Slots as a hull of the loadout's size class has them, with its modules in them, and in a ship's free slot
---a cloak.
---@param loadout string
---@return SlotsComponent
local function slotsWith(loadout)
    local data, isStation = FittingData.get(), loadout == "Station"
    local radius = ScaleConfig:toGameUnits(data.baseLengthM * 2 ^ SIZE_CLASS[loadout] / 2, "starSystem")
    local slots = FittingComponents.Slots(SlotLayout.build(data, {
        lower = { x = -1, y = -1, z = -1 }, upper = { x = 1, y = 1, z = 1 }, radius = 1, scale = radius,
        hullKind = isStation and "station" or "ship", blueprint = not isStation and loadout or nil }))
    Loadouts.fit(slots, loadout)
    if not isStation then
        for _, cloak in ipairs({ "cloak-m", "cloak-sm" }) do
            if #Loadouts.fill(slots, { bySlotType = {}, internal = { cloak } }, data) == 0 then break end
        end
    end
    return slots
end

---@return ProductionComponent
local function production()
    local lines = {}
    for name, size in pairs(PRODUCES) do
        local module = ProductionModules[name]
        lines[#lines + 1] = { module = module, recipe = module.recipes[1], size = size }
    end
    local made = Economy.Production(lines)
    for _, line in ipairs(made:getLines()) do line.running = true end
    return made
end

---Has a fit do what a ship with this activity does.
---@param fit SensorTestbedFit
---@param activity string One of `SensorTestbedFits.activities`
function SensorTestbedFits.work(fit, activity)
    fit.activity = activity
    fit.power:clearAsks()
    for _, moduleType in ipairs(ALWAYS[fit.loadout] or {}) do fit.power:ask(moduleType, 1) end
    for moduleType, level in pairs(WORK[activity]) do fit.power:ask(moduleType, level) end
    fit.power:ask("shield-generator", fit.recharges and 1 or 0)
    fit.power:askBoost(activity == "boost" and 1 or 0, fit.stores)
    fit.power:balance(0)
end

---@class SensorTestbedFit
---@field power ShipPower
---@field signature FittedSignature
---@field activity string What a ship was last told to do
---@field recharges boolean Whether its shield recharges all the time
---@field stores boolean Whether it has a capacitor, which feeds its boost
---@field loadout string

---A loadout at work.
---@param loadout string
---@param activity string|nil Default: it flies
---@param shield number|nil How full its shield is, 0 to 1: below 1 it recharges
---@return SensorTestbedFit
function SensorTestbedFits.new(loadout, activity, shield)
    local slots, isStation = slotsWith(loadout), loadout == "Station"
    local power = ShipPower(slots)
    power:measure()
    slots:setPower(power)
    local fit = { power = power, signature = FittedSignature(slots, isStation and production() or nil),
        recharges = (shield or 1) < 1, stores = StatFold.of(slots).charge > 0, loadout = loadout }
    SensorTestbedFits.work(fit, activity or "thrust")
    return fit
end

return SensorTestbedFits
