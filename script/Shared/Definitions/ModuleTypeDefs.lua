---The module types: the kinds of module there are, by id, and the stats each type's modules carry. A
---stat has a kind (`number`, at least 0; `flag`, true or false; `text`) and says what it means. Every
---design of a type (`ModuleDesignDefs`) gives each of its stats. What a ship gets from them all together is
---the fold's (`StatFold`). Ids are stable: designs, slot types, saves and mods name them. `FittingData`
---checks them.
---Design: doc/script/fitting.md

---@class ModuleStatSpec
---@field kind string number, flag or text
---@field about string

---@class ModuleTypeDefinition
---@field name string
---@field stats table<string, ModuleStatSpec>

---@type table<string, ModuleTypeDefinition>
local ModuleTypes = {
    reactor = { name = "Reactor", stats = {
        output = { kind = "number", about = "MW it supplies" },
    } },
    engine = { name = "Engine", stats = {
        thrust = { kind = "number", about = "Forward thrust of a ship with one in every engine slot, N" },
        boost = { kind = "number", about = "Thrust added at full boost, as a share of its thrust" },
    } },
    ["maneuvering-thrusters"] = { name = "Maneuvering thrusters", stats = {
        strafe = { kind = "number", about = "Sideways thrust, N" },
        lift = { kind = "number", about = "Vertical thrust, N" },
        reverse = { kind = "number", about = "Reverse thrust, N" },
        pitch = { kind = "number", about = "Pitch torque, in flight profile torque units" },
        yaw = { kind = "number", about = "Yaw torque, in flight profile torque units" },
        roll = { kind = "number", about = "Roll torque, in flight profile torque units" },
    } },
    ["shield-generator"] = { name = "Shield generator", stats = {
        maxShield = { kind = "number", about = "Shield it holds" },
        regen = { kind = "number", about = "Shield it recharges a second" },
    } },
    ["armor-plating"] = { name = "Armor plating", stats = {
        armor = { kind = "number", about = "Armor it adds" },
    } },
    capacitor = { name = "Capacitor", stats = {
        capacity = { kind = "number", about = "Charge it adds to the ship's one pool, that weapons and boost draw on" },
        recharge = { kind = "number", about = "Charge the pool regains a second" },
    } },
    ["sensor-array"] = { name = "Sensor array", stats = {
        sensitivity = { kind = "number", about = "How faint a signal it still hears (x4 hears twice as far)" },
        resolution = { kind = "number", about = "Degrees per resolution cell" },
        heatBand = { kind = "flag", about = "Hears heat as well as power draw" },
        power = { kind = "number", about = "How hard its active modes shout" },
    } },
    computer = { name = "Computer", stats = {
        scanTime = { kind = "number", about = "Seconds to read one tier of a contact" },
        locks = { kind = "number", about = "Targets it can lock at once" },
        accuracy = { kind = "number", about = "How finely it identifies, 0 to 1" },
    } },
    ["comms-relay"] = { name = "Comms relay", stats = {
        range = { kind = "number", about = "How far it reaches, m" },
    } },
    cloak = { name = "Cloak", stats = {
        band = { kind = "number", about = "Share of the frequency axis it masks, 0 to 1" },
    } },
    ["repair-module"] = { name = "Repair module", stats = {
        rate = { kind = "number", about = "Module health it restores a second" },
    } },
    ["heat-sink"] = { name = "Heat sink", stats = {
        capacity = { kind = "number", about = "Heat it holds" },
        cooling = { kind = "number", about = "Heat it sheds a second" },
    } },
    ["cargo-pod"] = { name = "Cargo pod", stats = {
        capacity = { kind = "number", about = "Cargo mass it holds" },
    } },
    ["drone-bay"] = { name = "Drone bay", stats = {
        drones = { kind = "text", about = "The kind of drone it carries (DroneKindDefs)" },
        capacity = { kind = "number", about = "Drones it carries" },
        rangeM = { kind = "number", about = "How far from its ship it sends them, m" },
        launchS = { kind = "number", about = "Seconds between launches" },
        quietS = { kind = "number", about = "Seconds without a target before it recalls them" },
        rebuildS = { kind = "number", about = "Seconds to build a lost drone" },
    } },
    ["mining-laser"] = { name = "Mining laser", stats = {
        model = { kind = "text", about = "Its model in `Config.game.mining.lasers`: its reach, rate and charge" },
    } },
}

return ModuleTypes
