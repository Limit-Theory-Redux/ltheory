---The default loadouts: the modules a hull is built with, by blueprint: a ship kind (`ShipKindDefs`, by
---name), `Player` for the player's ship, or `Station` for every station (`StationFit`). Every figure here is
---a starting value, to tune.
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
    Player = { internal = { "capacitor-sm", "sensor-sm", "computer-sm", "mining-sm" } },
    Fighter = { internal = { "capacitor-sm", "sensor-sm" } },
    Bomber = { internal = { "shield-sm", "capacitor-sm-light", "sensor-sm" } },
    -- Working ships of the small hulls fly on the haul machinery, made for their weight.
    Hauler = { engine = "engine-sm-haul", maneuvering = "thrusters-sm-haul",
        internal = { "shield-sm-haul", "cargo-sm", "cargo-sm", "sensor-sm", "comms-sm" } },
    Miner = { engine = "engine-sm-haul", maneuvering = "thrusters-sm-haul",
        internal = { "shield-sm-miner", "mining-sm", "cargo-sm", "sensor-sm", "comms-sm" } },
    Frigate = { internal = { "shield-m", "capacitor-m", "dronebay-m", "sensor-m", "computer-m", "armor-m" } },
    -- A hunter's stronger drives behind a lighter shield than a frigate's.
    Corvette = { engine = "engine-m-hunter", maneuvering = "thrusters-m-hunter",
        internal = { "shield-m-light", "capacitor-m", "sensor-m", "armor-m-light" } },
    Destroyer = { engine = "engine-l-light", maneuvering = "thrusters-l-light", internal = {
        "shield-l-light", "capacitor-m-deep", "sensor-l", "computer-l", "armor-l-light", "heatsink-m", "repair-m",
        "comms-m",
    } },
    Cruiser = { reactor = "reactor-l", engine = "engine-l-heavy", maneuvering = "thrusters-l-heavy", internal = {
        "shield-l-mid", "capacitor-m-double", "dronebay-l-light", "sensor-l", "computer-l", "armor-l-mid", "repair-m",
        "heatsink-m", "cargo-sm", "comms-m",
    } },
    Battleship = { internal = {
        "shield-l", "capacitor-l", "dronebay-l", "sensor-l", "computer-l", "armor-l", "repair-m",
        "heatsink-m", "cargo-sm", "comms-m",
    } },
    -- Twice a battleship's weight, on machinery made for it.
    Dreadnought = { engine = "engine-xl-heavy", maneuvering = "thrusters-xl-heavy", internal = {
        "shield-xl", "capacitor-xl", "dronebay-l", "dronebay-l", "sensor-l", "computer-l", "armor-xl-light",
        "armor-xl-light", "repair-m", "repair-m", "heatsink-m", "heatsink-m", "cargo-m", "cargo-sm", "comms-m",
    } },

    -- Big working ships: a shield to get away behind, holds of pods, which add up to their kind's `capacity`
    -- (`ShipKindDefs`), a sensor to find their way and comms to deal. The largest fly on the same machinery as
    -- the rest: a capital ship's would weigh more than they do.
    Freighter = { internal = { "shield-m-freight", "cargo-l-stack", "cargo-l-deep", "sensor-m", "comms-m" } },
    -- Smaller than the rest: its slots take pods for a part of what its hull holds.
    ExpeditionShip = { internal = { "shield-m-freight", "cargo-m", "cargo-m", "dronebay-m-builder", "sensor-m",
        "comms-m" } },
    ContainerShip = { reactor = "reactor-l", engine = "engine-l", maneuvering = "thrusters-l", internal = {
        "shield-l-container", "cargo-l-stack", "cargo-l-stack", "cargo-l-stack", "cargo-l-stack", "sensor-m", "comms-m",
    } },
    BulkFreighter = { reactor = "reactor-l", engine = "engine-l", maneuvering = "thrusters-l", internal = {
        "shield-l-bulk", "cargo-l-silo", "cargo-l-silo", "cargo-l-silo", "cargo-l-silo", "sensor-m", "comms-m",
    } },
    Tanker = { internal = {
        "shield-m-tanker", "cargo-l-stack", "cargo-l-stack", "cargo-l-stack", "sensor-m", "comms-m",
    } },
    MiningBarge = { internal = {
        "shield-m-barge", "mining-sm", "cargo-l-deep", "cargo-l-deep", "sensor-l", "comms-m",
    } },
    IndustryShip = { reactor = "reactor-l", engine = "engine-l", maneuvering = "thrusters-l", internal = {
        "shield-m-industry", "mining-sm", "mining-sm", "mining-sm", "mining-sm", "cargo-l-stack", "cargo-l-stack",
        "dronebay-m-builder", "sensor-m", "comms-m",
    } },

    -- What every station has besides its reactor, as far as it has free slots.
    Station = { internal = { "shield-xl", "sensor-l", "computer-l", "comms-m" } },
}

return LoadoutDefs
