---How a ship shares its reactor's output: the groups its modules are fed in, the order each hull design
---feeds them in, and how fast a shortage comes and goes (`ShipPower`). When the modules ask for more than
---the reactor gives, the groups are fed in the design's order, so the last ones get less first.
---`PowerOrders` checks it. And what boost takes from a ship's capacitor (`BoostCharge`). Every figure here
---is a starting value, to tune.
---Design: doc/script/power.md

---@class PowerGroupDefinition
---@field name string
---@field takes string[] The module types (`ModuleTypeDefs`) fed in it
---@field boost boolean|nil What the engines draw for a boost that no capacitor feeds, past their own full
---power, is fed in it
---@field cutsOut boolean|nil It gets all it asks for or nothing, rather than a part

---@class BoostChargeDefinition
---@field poolS number Seconds of full boost a full capacitor feeds, for engines that add their own thrust once
---over (a boost of 1); one of 2 empties it in half the time
---@field fadeS number Seconds boost takes to fade out once the capacitor is empty
---@field restartAt number The share of a full capacitor that boost waits for after it ran it empty

---@class PowerDefinition
---@field groups table<string, PowerGroupDefinition>
---@field defaultOrder string[] Every group once, the first fed first
---@field orderByBlueprint table<string, string[]> A blueprint's own order: a ship kind's name, or `Player`
---@field resetS number Seconds a module takes to work again after it was off or offline
---@field recoverS number Seconds a group's shortage has to be over before it gets more again
---@field step number The steps a group's share comes in
---@field boost BoostChargeDefinition

-- A ship that runs from a fight: its engines get it away, and its shield takes what is left.
local TO_GET_AWAY = { "core", "sensors", "engines", "shields", "utility", "afterburner", "capacitors" }

---@type PowerDefinition
local Power = {
    groups = {
        core = { name = "Core systems", takes = { "computer", "maneuvering-thrusters" } },
        sensors = { name = "Sensors", takes = { "sensor-array", "comms-relay" } },
        shields = { name = "Shields", takes = { "shield-generator", "cloak" } },
        engines = { name = "Engines", takes = { "engine" } },
        utility = { name = "Utility", takes = { "drone-bay", "mining-laser", "repair-module" } },
        afterburner = { name = "Afterburner", takes = {}, boost = true, cutsOut = true },
        capacitors = { name = "Capacitor recharge", takes = { "capacitor" } },
    },

    -- Core systems first, weapons' recharge last: a ship short of power still steers and sees.
    defaultOrder = { "core", "sensors", "shields", "engines", "utility", "afterburner", "capacitors" },
    orderByBlueprint = { Hauler = TO_GET_AWAY, Miner = TO_GET_AWAY },

    resetS = 3,
    recoverS = 2,
    step = 0.05,

    boost = { poolS = 8, fadeS = 0.5, restartAt = 0.25 },
}

return Power
