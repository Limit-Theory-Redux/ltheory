---The module designs every game starts with: what modules are built from. A game copies them and from then
---on has its own, which its save holds (`ModuleDesigns`). A design gives every number a module built from
---it starts with: a module copies them (`ShipModule.create`), and from then on its numbers are its own.
---`FittingData` checks each against its module type (`ModuleTypeDefs`) and keeps them in this order,
---the catalogue's: a slot's default design is the first of its type at its size. A machine's thrust and
---torque are what the whole ship gets with one in every slot for it, however many those are; a flight
---profile (`FlightProfileDefs`) is what they give the ship it is for. Every figure here is a starting
---value, to tune.
---Design: doc/script/fitting.md

---@class ModuleDesign
---@field id string Never reused: saves name it
---@field type string Its module type (`ModuleTypeDefs`)
---@field size string sm, m, l or xl
---@field maker string
---@field archetype string
---@field revision number
---@field year integer The year it was made
---@field health number
---@field power { idle: number, full: number } MW drawn idle and fully working
---@field heat number What it gives off, fully working (`ShipHeat`)
---@field mass number kg
---@field volume number m3
---@field stats table<string, any> Every stat its type names and no other
---@field traits string[]

---@type ModuleDesign[]
local ModuleDesigns = {
    -- Reactors
    { id = "reactor-sm", type = "reactor", size = "sm",
        maker = "Halden Yards", archetype = "Ember reactor", revision = 1.0, year = 142,
        health = 200, power = { idle = 0, full = 0 }, heat = 6, mass = 600, volume = 3,
        stats = { output = 15 },
        traits = {} },
    { id = "reactor-m", type = "reactor", size = "m",
        maker = "Halden Yards", archetype = "Hearth reactor", revision = 1.0, year = 142,
        health = 600, power = { idle = 0, full = 0 }, heat = 20, mass = 2400, volume = 12,
        stats = { output = 60 },
        traits = {} },
    { id = "reactor-l", type = "reactor", size = "l",
        maker = "Orrin Dynamics", archetype = "Forge reactor", revision = 1.0, year = 140,
        health = 2400, power = { idle = 0, full = 0 }, heat = 120, mass = 12000, volume = 60,
        stats = { output = 600 },
        traits = {} },
    { id = "reactor-xl", type = "reactor", size = "xl",
        maker = "Orrin Dynamics", archetype = "Crucible reactor", revision = 1.0, year = 140,
        health = 8000, power = { idle = 0, full = 0 }, heat = 400, mass = 48000, volume = 240,
        stats = { output = 2400 },
        traits = {} },

    -- Engines
    { id = "engine-sm", type = "engine", size = "sm",
        maker = "Halden Yards", archetype = "Swift drive", revision = 1.0, year = 142,
        health = 150, power = { idle = 0.5, full = 4 }, heat = 10, mass = 400, volume = 2,
        stats = { thrust = 1000000, boost = 1 },
        traits = {} },
    { id = "engine-sm-haul", type = "engine", size = "sm",
        maker = "Halden Yards", archetype = "Drover drive", revision = 1.0, year = 142,
        health = 200, power = { idle = 0.5, full = 5 }, heat = 12, mass = 700, volume = 3,
        stats = { thrust = 1500000, boost = 1 },
        traits = {} },
    { id = "engine-m", type = "engine", size = "m",
        maker = "Halden Yards", archetype = "Haul drive", revision = 1.0, year = 142,
        health = 450, power = { idle = 1.5, full = 12 }, heat = 30, mass = 1600, volume = 8,
        stats = { thrust = 1500000, boost = 1 },
        traits = {} },
    { id = "engine-l", type = "engine", size = "l",
        maker = "Orrin Dynamics", archetype = "Bastion drive", revision = 1.0, year = 140,
        health = 1800, power = { idle = 6, full = 48 }, heat = 120, mass = 6400, volume = 32,
        stats = { thrust = 1500000, boost = 1 },
        traits = {} },
    { id = "engine-xl", type = "engine", size = "xl",
        maker = "Orrin Dynamics", archetype = "Leviathan drive", revision = 1.0, year = 140,
        health = 7200, power = { idle = 24, full = 192 }, heat = 480, mass = 25600, volume = 128,
        stats = { thrust = 2400000, boost = 1 },
        traits = {} },

    -- Maneuvering thrusters
    { id = "thrusters-sm", type = "maneuvering-thrusters", size = "sm",
        maker = "Halden Yards", archetype = "Wren thrusters", revision = 1.0, year = 142,
        health = 120, power = { idle = 0.2, full = 2 }, heat = 4, mass = 300, volume = 1.5,
        stats = { strafe = 250000, lift = 250000, reverse = 1000000, pitch = 50, yaw = 50, roll = 15 },
        traits = {} },
    { id = "thrusters-sm-haul", type = "maneuvering-thrusters", size = "sm",
        maker = "Halden Yards", archetype = "Drover thrusters", revision = 1.0, year = 142,
        health = 160, power = { idle = 0.2, full = 2.5 }, heat = 5, mass = 500, volume = 2.5,
        stats = { strafe = 225000, lift = 225000, reverse = 1500000, pitch = 140, yaw = 140, roll = 42 },
        traits = {} },
    { id = "thrusters-m", type = "maneuvering-thrusters", size = "m",
        maker = "Halden Yards", archetype = "Gull thrusters", revision = 1.0, year = 142,
        health = 360, power = { idle = 0.6, full = 6 }, heat = 12, mass = 1200, volume = 6,
        stats = { strafe = 225000, lift = 225000, reverse = 1500000, pitch = 250, yaw = 250, roll = 75 },
        traits = {} },
    { id = "thrusters-l", type = "maneuvering-thrusters", size = "l",
        maker = "Orrin Dynamics", archetype = "Heron thrusters", revision = 1.0, year = 140,
        health = 1440, power = { idle = 2.4, full = 24 }, heat = 48, mass = 4800, volume = 24,
        stats = { strafe = 225000, lift = 225000, reverse = 1500000, pitch = 10000, yaw = 10000, roll = 3000 },
        traits = {} },
    { id = "thrusters-xl", type = "maneuvering-thrusters", size = "xl",
        maker = "Orrin Dynamics", archetype = "Albatross thrusters", revision = 1.0, year = 140,
        health = 5760, power = { idle = 9.6, full = 96 }, heat = 192, mass = 19200, volume = 96,
        stats = { strafe = 360000, lift = 360000, reverse = 2400000, pitch = 80000, yaw = 80000, roll = 24000 },
        traits = {} },

    -- Shield generators
    { id = "shield-sm", type = "shield-generator", size = "sm",
        maker = "Orrin Dynamics", archetype = "Aegis shield", revision = 1.0, year = 140,
        health = 100, power = { idle = 1, full = 8 }, heat = 6, mass = 500, volume = 2.5,
        stats = { maxShield = 500, regen = 25 },
        traits = {} },
    { id = "shield-m", type = "shield-generator", size = "m",
        maker = "Orrin Dynamics", archetype = "Rampart shield", revision = 1.0, year = 140,
        health = 400, power = { idle = 3, full = 25 }, heat = 20, mass = 2000, volume = 10,
        stats = { maxShield = 3000, regen = 75 },
        traits = {} },
    { id = "shield-l", type = "shield-generator", size = "l",
        maker = "Orrin Dynamics", archetype = "Bulwark shield", revision = 1.0, year = 140,
        health = 1600, power = { idle = 20, full = 150 }, heat = 100, mass = 8000, volume = 40,
        stats = { maxShield = 15000, regen = 250 },
        traits = {} },
    { id = "shield-xl", type = "shield-generator", size = "xl",
        maker = "Orrin Dynamics", archetype = "Citadel shield", revision = 1.0, year = 140,
        health = 6400, power = { idle = 60, full = 500 }, heat = 320, mass = 32000, volume = 160,
        stats = { maxShield = 60000, regen = 600 },
        traits = {} },

    -- Armor plating
    { id = "armor-sm", type = "armor-plating", size = "sm",
        maker = "Halden Yards", archetype = "Scale plating", revision = 1.0, year = 142,
        health = 250, power = { idle = 0, full = 0 }, heat = 0, mass = 1500, volume = 2,
        stats = { armor = 100 },
        traits = {} },
    { id = "armor-m", type = "armor-plating", size = "m",
        maker = "Halden Yards", archetype = "Slab plating", revision = 1.0, year = 142,
        health = 1000, power = { idle = 0, full = 0 }, heat = 0, mass = 6000, volume = 8,
        stats = { armor = 400 },
        traits = {} },
    { id = "armor-l", type = "armor-plating", size = "l",
        maker = "Halden Yards", archetype = "Keel plating", revision = 1.0, year = 142,
        health = 4000, power = { idle = 0, full = 0 }, heat = 0, mass = 24000, volume = 32,
        stats = { armor = 1600 },
        traits = {} },

    -- Capacitors
    { id = "capacitor-sm", type = "capacitor", size = "sm",
        maker = "Orrin Dynamics", archetype = "Cell capacitor", revision = 1.0, year = 140,
        health = 100, power = { idle = 0.2, full = 3 }, heat = 2, mass = 300, volume = 1.5,
        stats = { capacity = 90, recharge = 50 },
        traits = {} },
    { id = "capacitor-sm-light", type = "capacitor", size = "sm",
        maker = "Orrin Dynamics", archetype = "Light cell capacitor", revision = 1.0, year = 140,
        health = 100, power = { idle = 0.1, full = 2 }, heat = 1, mass = 250, volume = 1.2,
        stats = { capacity = 24, recharge = 6 },
        traits = {} },
    { id = "capacitor-sm-drone", type = "capacitor", size = "sm",
        maker = "Orrin Dynamics", archetype = "Drone cell capacitor", revision = 1.0, year = 140,
        health = 60, power = { idle = 0.1, full = 1.5 }, heat = 1, mass = 120, volume = 0.6,
        stats = { capacity = 28, recharge = 16 },
        traits = {} },
    { id = "capacitor-m", type = "capacitor", size = "m",
        maker = "Orrin Dynamics", archetype = "Stack capacitor", revision = 1.0, year = 140,
        health = 300, power = { idle = 0.5, full = 6 }, heat = 4, mass = 1000, volume = 5,
        stats = { capacity = 54, recharge = 26 },
        traits = {} },

    -- Sensor arrays
    { id = "sensor-sm", type = "sensor-array", size = "sm",
        maker = "Tamsin Optics", archetype = "Glance array", revision = 1.0, year = 144,
        health = 80, power = { idle = 1, full = 6 }, heat = 3, mass = 200, volume = 1,
        stats = { sensitivity = 1, resolution = 0.115, heatBand = true, power = 1000 },
        traits = {} },
    { id = "sensor-m", type = "sensor-array", size = "m",
        maker = "Tamsin Optics", archetype = "Gaze array", revision = 1.0, year = 144,
        health = 240, power = { idle = 3, full = 20 }, heat = 8, mass = 800, volume = 4,
        stats = { sensitivity = 1.5, resolution = 0.08, heatBand = true, power = 2000 },
        traits = {} },
    { id = "sensor-l", type = "sensor-array", size = "l",
        maker = "Tamsin Optics", archetype = "Vigil array", revision = 1.0, year = 144,
        health = 960, power = { idle = 12, full = 80 }, heat = 30, mass = 3200, volume = 16,
        stats = { sensitivity = 4, resolution = 0.02, heatBand = true, power = 5000 },
        traits = {} },

    -- Computers
    { id = "computer-sm", type = "computer", size = "sm",
        maker = "Tamsin Optics", archetype = "Abacus computer", revision = 1.0, year = 144,
        health = 60, power = { idle = 0.5, full = 1 }, heat = 1, mass = 80, volume = 0.4,
        stats = { scanTime = 3, locks = 1, accuracy = 0.5 },
        traits = {} },
    { id = "computer-m", type = "computer", size = "m",
        maker = "Tamsin Optics", archetype = "Ledger computer", revision = 1.0, year = 144,
        health = 180, power = { idle = 1.5, full = 3 }, heat = 2, mass = 320, volume = 1.6,
        stats = { scanTime = 3, locks = 2, accuracy = 0.7 },
        traits = {} },
    { id = "computer-l", type = "computer", size = "l",
        maker = "Tamsin Optics", archetype = "Oracle computer", revision = 1.0, year = 144,
        health = 720, power = { idle = 6, full = 12 }, heat = 6, mass = 1280, volume = 6.4,
        stats = { scanTime = 4, locks = 4, accuracy = 0.85 },
        traits = {} },

    -- Comms relays
    { id = "comms-sm", type = "comms-relay", size = "sm",
        maker = "Tamsin Optics", archetype = "Chirp relay", revision = 1.0, year = 144,
        health = 60, power = { idle = 0.2, full = 2 }, heat = 1, mass = 100, volume = 0.5,
        stats = { range = 10000 },
        traits = {} },
    { id = "comms-m", type = "comms-relay", size = "m",
        maker = "Tamsin Optics", archetype = "Herald relay", revision = 1.0, year = 144,
        health = 180, power = { idle = 0.6, full = 6 }, heat = 3, mass = 400, volume = 2,
        stats = { range = 40000 },
        traits = {} },

    -- Cloaks
    { id = "cloak-sm", type = "cloak", size = "sm",
        maker = "Orrin Dynamics", archetype = "Veil cloak", revision = 1.0, year = 140,
        health = 80, power = { idle = 0.5, full = 12 }, heat = 15, mass = 400, volume = 2,
        stats = { band = 0.05 },
        traits = {} },
    { id = "cloak-m", type = "cloak", size = "m",
        maker = "Orrin Dynamics", archetype = "Shroud cloak", revision = 1.0, year = 140,
        health = 240, power = { idle = 1.5, full = 48 }, heat = 60, mass = 1600, volume = 8,
        stats = { band = 0.1 },
        traits = {} },

    -- Repair modules
    { id = "repair-sm", type = "repair-module", size = "sm",
        maker = "Halden Yards", archetype = "Mender repair module", revision = 1.0, year = 142,
        health = 100, power = { idle = 0.2, full = 5 }, heat = 4, mass = 350, volume = 2,
        stats = { rate = 2 },
        traits = {} },
    { id = "repair-m", type = "repair-module", size = "m",
        maker = "Halden Yards", archetype = "Wright repair module", revision = 1.0, year = 142,
        health = 300, power = { idle = 0.6, full = 15 }, heat = 12, mass = 1400, volume = 8,
        stats = { rate = 8 },
        traits = {} },

    -- Heat sinks
    { id = "heatsink-sm", type = "heat-sink", size = "sm",
        maker = "Halden Yards", archetype = "Fin heat sink", revision = 1.0, year = 142,
        health = 120, power = { idle = 0, full = 0 }, heat = 0, mass = 500, volume = 2,
        stats = { capacity = 100, cooling = 10 },
        traits = {} },
    { id = "heatsink-m", type = "heat-sink", size = "m",
        maker = "Halden Yards", archetype = "Vane heat sink", revision = 1.0, year = 142,
        health = 360, power = { idle = 0, full = 0 }, heat = 0, mass = 2000, volume = 8,
        stats = { capacity = 400, cooling = 40 },
        traits = {} },

    -- Cargo pods
    { id = "cargo-sm", type = "cargo-pod", size = "sm",
        maker = "Halden Yards", archetype = "Crate pod", revision = 1.0, year = 142,
        health = 150, power = { idle = 0, full = 0 }, heat = 0, mass = 400, volume = 6,
        stats = { capacity = 150 },
        traits = {} },
    { id = "cargo-m", type = "cargo-pod", size = "m",
        maker = "Halden Yards", archetype = "Hold pod", revision = 1.0, year = 142,
        health = 450, power = { idle = 0, full = 0 }, heat = 0, mass = 1600, volume = 24,
        stats = { capacity = 600 },
        traits = {} },
    { id = "cargo-l", type = "cargo-pod", size = "l",
        maker = "Halden Yards", archetype = "Barge pod", revision = 1.0, year = 142,
        health = 1800, power = { idle = 0, full = 0 }, heat = 0, mass = 6400, volume = 96,
        stats = { capacity = 2400 },
        traits = {} },

    -- Drone bays
    { id = "dronebay-m", type = "drone-bay", size = "m",
        maker = "Orrin Dynamics", archetype = "Hive drone bay", revision = 1.0, year = 140,
        health = 400, power = { idle = 1, full = 10 }, heat = 6, mass = 3000, volume = 30,
        stats = { drones = "Strike", capacity = 4, rangeM = 30000, launchS = 1.2, quietS = 10, rebuildS = 45 },
        traits = {} },
    -- Builder drones never launch at anyone, so the range and the times say nothing here.
    { id = "dronebay-m-builder", type = "drone-bay", size = "m",
        maker = "Halden Yards", archetype = "Mason drone bay", revision = 1.0, year = 142,
        health = 400, power = { idle = 1, full = 10 }, heat = 6, mass = 3000, volume = 30,
        stats = { drones = "Builder", capacity = 3, rangeM = 30000, launchS = 1.2, quietS = 10, rebuildS = 45 },
        traits = {} },
    { id = "dronebay-l", type = "drone-bay", size = "l",
        maker = "Orrin Dynamics", archetype = "Brood drone bay", revision = 1.0, year = 140,
        health = 1600, power = { idle = 2, full = 20 }, heat = 12, mass = 6000, volume = 60,
        stats = { drones = "Strike", capacity = 8, rangeM = 30000, launchS = 1.2, quietS = 10, rebuildS = 45 },
        traits = {} },

    -- Mining lasers
    { id = "mining-sm", type = "mining-laser", size = "sm",
        maker = "Halden Yards", archetype = "Mining Laser Mk I", revision = 1.0, year = 142,
        health = 100, power = { idle = 0.1, full = 3 }, heat = 5, mass = 250, volume = 1.2,
        stats = { model = "MkI" },
        traits = {} },
    { id = "mining-sm-mk2", type = "mining-laser", size = "sm",
        maker = "Halden Yards", archetype = "Mining Laser Mk II", revision = 1.0, year = 142,
        health = 120, power = { idle = 0.1, full = 4 }, heat = 7, mass = 300, volume = 1.4,
        stats = { model = "MkII" },
        traits = {} },
    { id = "mining-sm-mk3", type = "mining-laser", size = "sm",
        maker = "Orrin Dynamics", archetype = "Mining Laser Mk III", revision = 1.0, year = 142,
        health = 140, power = { idle = 0.2, full = 6 }, heat = 10, mass = 360, volume = 1.6,
        stats = { model = "MkIII" },
        traits = {} },
}

return ModuleDesigns
