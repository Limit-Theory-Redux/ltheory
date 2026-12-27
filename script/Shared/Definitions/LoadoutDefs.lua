---The default loadouts: the modules a ship is built with, by blueprint: a ship kind (`ShipKindDefs`, by
---name) or `Player` for the player's ship. Every figure here is a starting value, to tune.
---
---A standard slot (`SlotDefs`: the reactor, maneuvering and engine slots) gets the design of its type at
---its size, or the largest smaller one, unless the loadout names one by slot type
---(`reactor = "reactor-m"`). `internal` lists the modules for the internal slots, each fitted into the
---most particular free one it fits: a slot of its own type before a free slot. A ship built without a
---loadout gets only its standard slots' defaults. Designs are `ModuleDesignDefs` ids; `Loadouts` checks
---them, and that each finds a slot on its blueprint.
---Design: doc/script/fitting.md

---@class LoadoutDefinition
---@field internal string[]|nil The designs for the internal slots, in order. Any other key is a slot
---type, naming the design its slots get in place of their default.

---@type table<string, LoadoutDefinition>
local LoadoutDefs = {
    Player = { internal = { "capacitor-sm-twin", "sensor-sm", "computer-sm", "mining-sm" } },
    Fighter = { internal = { "capacitor-sm-twin", "sensor-sm" } },
    Bomber = { internal = { "shield-sm", "capacitor-sm-plasma", "sensor-sm" } },
    Hauler = { internal = { "cargo-sm", "cargo-sm", "sensor-sm" } },
    Miner = { internal = { "mining-sm", "cargo-sm", "sensor-sm" } },
    Frigate = { internal = { "shield-m", "capacitor-m-twin", "dronebay-m", "sensor-m", "computer-m", "armor-m" } },
    Corvette = { internal = { "shield-m", "capacitor-m-twin", "sensor-m", "armor-m" } },
    Destroyer = { internal = {
        "shield-l", "capacitor-m-twin", "sensor-l", "computer-l", "armor-l", "heatsink-m", "repair-m", "comms-m",
    } },
    Cruiser = { internal = {
        "shield-l", "capacitor-m-twin", "dronebay-l", "sensor-l", "computer-l", "armor-l", "repair-m",
        "heatsink-m", "cargo-m", "comms-m",
    } },
    Battleship = { internal = {
        "shield-l", "capacitor-m-twin", "dronebay-l", "sensor-l", "computer-l", "armor-l", "repair-m",
        "heatsink-m", "cargo-m", "comms-m",
    } },
    Dreadnought = { internal = {
        "shield-xl", "capacitor-m-twin", "dronebay-l", "dronebay-l", "sensor-l", "computer-l", "armor-l", "armor-l",
        "repair-m", "repair-m", "heatsink-m", "heatsink-m", "cargo-l", "cargo-m", "comms-m",
    } },

    -- Big working ships: holds of pods, a sensor to find their way and comms to deal.
    Freighter = { internal = { "cargo-l", "cargo-l", "sensor-m", "comms-m" } },
    ContainerShip = { internal = { "cargo-l", "cargo-l", "cargo-l", "cargo-l", "sensor-m", "comms-m" } },
    BulkFreighter = { internal = { "cargo-l", "cargo-l", "cargo-l", "cargo-l", "sensor-m", "comms-m" } },
    Tanker = { internal = { "cargo-l", "cargo-l", "cargo-l", "sensor-m", "comms-m" } },
    MiningBarge = { internal = { "mining-sm", "cargo-l", "cargo-l", "sensor-l", "comms-m" } },
    IndustryShip = { internal = {
        "mining-sm", "mining-sm", "mining-sm", "mining-sm", "cargo-l", "cargo-l", "dronebay-m-builder", "sensor-m",
        "comms-m",
    } },
}

return LoadoutDefs
