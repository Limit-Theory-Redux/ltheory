---The module types: the kinds of module there are, by id, and the stats each type's modules carry. A
---stat has a kind (`number`, at least 0; `flag`, true or false; `text`) and says what it means. Every
---design of a type (`ModuleDesignDefs`) gives each of its stats. What a ship gets from them all together is
---the fold's (`StatFold`). Ids are stable: designs, slot types, saves and mods name them. `FittingData`
---checks them. `about` and `without` tell the player what a type does, on the Loadout screen's card.
---Design: doc/script/fitting.md

---@class ModuleStatSpec
---@field kind string number, flag or text
---@field about string

---@class ModuleTypeDefinition
---@field name string
---@field about string What it does for its ship: a sentence or two
---@field without string What the ship can't do without one, as it reads after "Without one:"
---@field planned boolean|nil Whether it does nothing for its ship yet: the card says so
---@field stats table<string, ModuleStatSpec>

---@type table<string, ModuleTypeDefinition>
local ModuleTypes = {
    reactor = {
        name = "Reactor",
        about = "Makes the ship's power: its output is what every other module draws from.",
        without = "nothing powered works: no engines, shield, sensors or weapons.",
        stats = {
            output = { kind = "number", about = "MW it supplies" },
        },
    },
    engine = {
        name = "Engine",
        about = "Pushes the ship forward and gives it boost. A hull flies on all its nozzles together.",
        without = "that nozzle gives no thrust; with none working, the ship can only limp home.",
        stats = {
            thrust = { kind = "number", about = "Forward thrust of a ship with one in every engine slot, N" },
            boost = { kind = "number", about = "Thrust added at full boost, as a share of its thrust" },
        },
    },
    ["maneuvering-thrusters"] = {
        name = "Maneuvering thrusters",
        about = "Turn the ship, slide it sideways and brake it. The heavier the ship, the slower it answers.",
        without = "the ship can barely turn or stop.",
        stats = {
            strafe = { kind = "number", about = "Sideways thrust, N" },
            lift = { kind = "number", about = "Vertical thrust, N" },
            reverse = { kind = "number", about = "Reverse thrust, N" },
            pitch = { kind = "number", about = "Pitch torque, in flight profile torque units" },
            yaw = { kind = "number", about = "Yaw torque, in flight profile torque units" },
            roll = { kind = "number", about = "Roll torque, in flight profile torque units" },
        },
    },
    ["shield-generator"] = {
        name = "Shield generator",
        about = "Puts up a shield that takes hits before the hull does, and recharges it.",
        without = "every hit lands on the hull.",
        stats = {
            maxShield = { kind = "number", about = "Shield it holds" },
            regen = { kind = "number", about = "Shield it recharges a second" },
        },
    },
    ["armor-plating"] = {
        name = "Armor plating",
        about = "Takes what gets past the shield, before the hull and the modules do. Heavy, and only repair mends it.",
        without = "what gets past the shield goes straight to the hull.",
        stats = {
            armor = { kind = "number", about = "Damage it takes before the hull does" },
        },
    },
    capacitor = {
        name = "Capacitor",
        about = "Holds the charge the ship's weapons and boost draw on, in one pool, and refills it.",
        without = "the weapons have nothing to fire on, and boost runs on the reactor alone.",
        stats = {
            capacity = { kind = "number", about = "Charge it adds to the one pool that weapons and boost draw on" },
            recharge = { kind = "number", about = "Charge the pool regains a second" },
        },
    },
    ["sensor-array"] = {
        name = "Sensor array",
        about = "Hears what ships, stations and wrecks give off, far past what the eye can see, and scans them.",
        without = "the ship makes out only what is close enough to see by eye.",
        stats = {
            sensitivity = { kind = "number", about = "How faint a signal it still hears (x4 hears twice as far)" },
            resolution = { kind = "number", about = "Degrees per resolution cell" },
            heatBand = { kind = "flag", about = "Hears heat as well as power draw" },
            power = { kind = "number", about = "How hard its active modes shout" },
        },
    },
    computer = {
        name = "Computer",
        about = "Reads what the sensors hear, scan by scan: what a contact is and whose it is.",
        without = "every scan takes longer.",
        stats = {
            scanTime = { kind = "number", about = "Seconds to read one tier of a contact" },
            locks = { kind = "number", about = "Targets it can lock at once" },
            accuracy = { kind = "number", about = "How finely it identifies, 0 to 1" },
        },
    },
    ["comms-relay"] = {
        name = "Comms relay",
        about = "Carries the ship's radio. Patrols of its side come to its aid from as far as it reaches, and your "
            .. "ships share what they hear with each other while both ends reach.",
        without = "the ship has only its hull's transmitter, which reaches 10 km.",
        stats = {
            range = { kind = "number", about = "How far it reaches, m" },
        },
    },
    cloak = {
        name = "Cloak",
        about = "Hides one part of what sensors hear of the ship, on the charge its weapons and boost use. "
            .. "It stops when that runs out or the ship fires.",
        without = "the ship can only go quiet by switching its systems off.",
        stats = {
            center = { kind = "number", about = "The middle of what it masks, a power of ten on the frequency axis" },
            band = { kind = "number", about = "Share of the frequency axis it masks, 0 to 1" },
            lasts = { kind = "number", about = "Seconds a full capacitor keeps it going" },
        },
    },
    ["repair-module"] = {
        name = "Repair module",
        about = "Mends the ship's modules and armor in flight, then those of your other ships close by. Not the hull.",
        without = "damage stays until the ship reaches a station.",
        stats = {
            rate = { kind = "number", about = "Health it restores a second, to modules and armor" },
        },
    },
    ["heat-sink"] = {
        name = "Heat sink",
        about = "Carries off heat, so the hull glows less on sensors, and helps its capacitor recharge faster.",
        without = "the hull glows with all the heat its modules give off.",
        stats = {
            cooling = { kind = "number", about = "Heat it takes off what the ship's modules give off, a second" },
            rechargeGain = { kind = "number", about = "What it adds to the capacitors' recharge, as a share of it" },
        },
    },
    ["cargo-pod"] = {
        name = "Cargo pod",
        about = "Adds room to the hold, for cargo, ore and salvage.",
        without = "the hold is that much smaller.",
        stats = {
            capacity = { kind = "number", about = "Cargo mass it holds" },
        },
    },
    ["drone-bay"] = {
        name = "Drone bay",
        about = "Launches drones at the ship's target, calls them back and builds the lost ones again.",
        without = "the ship has no drones to send.",
        stats = {
            drones = { kind = "text", about = "The kind of drone it carries (DroneKindDefs)" },
            capacity = { kind = "number", about = "Drones it carries" },
            rangeM = { kind = "number", about = "How far from its ship it sends them, m" },
            launchS = { kind = "number", about = "Seconds between launches" },
            quietS = { kind = "number", about = "Seconds without a target before it recalls them" },
            rebuildS = { kind = "number", about = "Seconds to build a lost drone" },
        },
    },
    ["mining-laser"] = {
        name = "Mining laser",
        about = "Cuts ore from an asteroid's veins into the hold, in bursts, on a charge of its own.",
        without = "the ship can't mine.",
        stats = {
            model = { kind = "text", about = "Its model in `Config.game.mining.lasers`: its reach, rate and charge" },
        },
    },
}

return ModuleTypes
