---The slots on a hull and what fits them: the slot types, the slot type of each weapon mount role, the
---internal slots of each ship blueprint, and the rules for a hull's size class and slot sizes
---(`FitRules`). `FittingData` checks them. Every figure here is a starting value, to tune.
---Design: doc/script/fitting.md

---@class SlotTypeDefinition
---@field name string
---@field takes string[] Module types (`ModuleTypeDefs`) and weapon families (`Enums.Weapon.Family`)
---@field unlessOwn string[]|nil The module types of `takes` it refuses on a hull with a slot of their own
---@field about string|nil A mount's: what the weapons it takes do, as `ModuleTypeDefinition` says of a module
---@field without string|nil A mount's: what the ship can't do with nothing on it
---@field planned boolean|nil Whether there are no weapons for it yet
---@field standard boolean|nil Whether a ship is always built with a module in it: the default design of
---the one module type it takes (`Loadouts.defaultDesign`)

---@class InternalSlotRules
---@field reserved table<string, string[]> Hull kind (ship or station) -> the slot types it always has
---@field byBlueprint table<string, string[]> Blueprint (a ship kind's name, or `Player`) -> its further slots
---@field further table<string, string[]> Hull kind -> the slot types that make up the count without a blueprint
---@field perSizeClass integer
---@field least integer

---@class SlotRulesDefinition
---@field slotTypes table<string, SlotTypeDefinition>
---@field mountTypes table<string, string> Mount role (`Enums.Weapon.MountRole`) or `default` -> slot type
---@field sizeClass { baseLengthM: number }
---@field internal InternalSlotRules
---@field slotSizes { bySizeClass: string[] }

---@type SlotRulesDefinition
local Slots = {
    -- What each slot type takes: one kind of module, but for the free slot, which takes any that isn't the
    -- ship's own machinery. A module fits a slot whose type takes its module type and whose size is its
    -- own or larger; a weapon fits a mount whose type takes its family. A free slot takes a shield or a plate
    -- only where it is the one place for it (`unlessOwn`): a second one would double what the ship withstands.
    -- Ids are stable: saves and mods name them.
    slotTypes = {
        reactor = { name = "Reactor", takes = { "reactor" }, standard = true },
        maneuvering = { name = "Maneuvering thrusters", takes = { "maneuvering-thrusters" }, standard = true },
        engine = { name = "Engine", takes = { "engine" }, standard = true },

        shield = { name = "Shield", takes = { "shield-generator" } },
        armor = { name = "Armor", takes = { "armor-plating" } },
        capacitor = { name = "Capacitor", takes = { "capacitor" } },
        sensor = { name = "Sensor", takes = { "sensor-array" } },
        computer = { name = "Computer", takes = { "computer" } },
        comms = { name = "Comms", takes = { "comms-relay" } },
        cloak = { name = "Cloak", takes = { "cloak" } },
        repair = { name = "Repair", takes = { "repair-module" } },
        heatsink = { name = "Heat sink", takes = { "heat-sink" } },
        cargo = { name = "Cargo", takes = { "cargo-pod" } },
        dronebay = { name = "Drone bay", takes = { "drone-bay" } },
        mining = { name = "Mining laser", takes = { "mining-laser" } },
        free = { name = "Free", takes = {
            "shield-generator", "armor-plating", "capacitor", "sensor-array", "computer", "comms-relay",
            "cloak", "repair-module", "heat-sink", "cargo-pod", "drone-bay", "mining-laser",
        }, unlessOwn = { "shield-generator", "armor-plating" } },

        -- A station's own. No module type goes in them yet.
        production = { name = "Production", takes = {} },
        service = { name = "Service", takes = {} },

        energy = {
            name = "Energy mount",
            takes = { "laser", "plasma" },
            about = "Fires bolts, pulses and beams. It needs no ammunition, but every shot draws on the capacitor.",
            without = "this mount fires nothing.",
        },
        ballistic = {
            name = "Ballistic mount",
            takes = {},
            about = "Fires solid slugs. They draw little power, but run on ammunition.",
            without = "this mount fires nothing.",
            planned = true,
        },
        missile = {
            name = "Missile mount",
            takes = { "missile" },
            about = "Launches missiles that home in on their target. Each launch draws on the capacitor.",
            without = "this mount launches nothing.",
        },
    },

    -- A weapon mount's slot type, by the mount's role (`Enums.Weapon.MountRole`); `default` for the rest.
    mountTypes = { default = "energy", missile = "missile" },

    -- A hull's size class: 0 for a hull about `baseLengthM` long, one more for each doubling of its
    -- length (`max(0, round(log2(length / baseLengthM)))`).
    sizeClass = { baseLengthM = 20 },

    -- A hull's internal slots: one for each slot type `reserved` on its kind of hull (a station keeps a
    -- reactor slot for its power, but has no maneuvering thrusters), then the ones its blueprint has:
    -- a slot for each module its default loadout (`LoadoutDefs`) carries, and a free one. A hull without
    -- a blueprint here has `perSizeClass` slots for each size class instead, and at least `least` in
    -- all, of the `further` types in turn.
    internal = {
        reserved = { ship = { "reactor", "maneuvering" }, station = { "reactor" } },
        -- A save names a slot by its place in its list, the reserved ones first. Add new ones at the end, after
        -- the free one: anywhere else, the modules of older saves end up in other slots.
        byBlueprint = {
            Player = { "capacitor", "sensor", "computer", "mining", "free" },
            Fighter = { "capacitor", "sensor", "free" },
            Bomber = { "shield", "capacitor", "sensor", "free" },
            Hauler = { "shield", "cargo", "cargo", "sensor", "free" },
            Miner = { "shield", "mining", "cargo", "sensor", "free" },
            Frigate = { "shield", "capacitor", "dronebay", "sensor", "computer", "armor", "free" },
            Corvette = { "shield", "capacitor", "sensor", "armor", "free" },
            Destroyer = { "shield", "capacitor", "sensor", "computer", "armor", "repair", "heatsink", "comms", "free" },
            Cruiser = { "shield", "capacitor", "dronebay", "sensor", "computer", "armor", "repair", "heatsink",
                "cargo", "comms", "free" },
            Battleship = { "shield", "capacitor", "dronebay", "sensor", "computer", "armor", "repair", "heatsink",
                "cargo", "comms", "free" },
            Dreadnought = { "shield", "capacitor", "dronebay", "dronebay", "sensor", "computer", "armor", "armor",
                "repair", "repair", "heatsink", "heatsink", "cargo", "cargo", "comms", "free" },
            Freighter = { "shield", "cargo", "cargo", "sensor", "comms", "free" },
            ExpeditionShip = { "shield", "cargo", "cargo", "dronebay", "sensor", "comms", "free" },
            ContainerShip = { "shield", "cargo", "cargo", "cargo", "cargo", "sensor", "comms", "free" },
            BulkFreighter = { "shield", "cargo", "cargo", "cargo", "cargo", "sensor", "comms", "free" },
            Tanker = { "shield", "cargo", "cargo", "cargo", "sensor", "comms", "free" },
            MiningBarge = { "shield", "mining", "cargo", "cargo", "sensor", "comms", "free" },
            IndustryShip = { "shield", "mining", "mining", "mining", "mining", "cargo", "cargo", "dronebay", "sensor",
                "comms", "free" },
        },
        further = { ship = { "free" }, station = { "production", "service", "free" } },
        perSizeClass = 2,
        least = 3,
    },

    -- The size of a hull's engine and internal slots, by its size class from 0; the last for any larger.
    slotSizes = { bySizeClass = { "sm", "sm", "m", "m", "l", "l", "xl" } },
}

return Slots
