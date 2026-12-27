---The kinds of AI ship there are, by what they carry: the size of their hold, a mining laser,
---weapons. A ship's equipment decides which jobs its AI can choose from (a hold: trade; a mining
---laser: mining; weapons: security and raids); the AI chooses among them as it goes.
---`SpawnerSystem:spawnAgent` builds one; `credits` is what an unowned one starts with. `crew` is the
---roles aboard (`CrewRoleDefs`), the commanding one first: every ship is manned, and its commander
---decides what it does. A lost ship leaves a wreck (`WreckSystem`) with its `scrap` and cargo.

---@class ShipKindDefinition
---@field name string
---@field capacity number The hold's mass capacity
---@field miningLaser boolean
---@field armed boolean
---@field credits number
---@field crew string[] Role ids, one person each
---@field scrap number What its wreck yields to salvage, in units of scrap
---@field wreckIntegrity number The damage its wreck takes before it breaks up
---@field armament string|nil Its `ArmamentRecipeDefs` entry, for an armed kind ("Fighter" by default)
---@field shield number|nil Its shield's capacity (none when nil): hits take it down before the hull
---@field shieldRegen number|nil Shield it recharges a second, after a few seconds without a hit
---@field driveStrength number|nil The damage to its hull that empties its full travel drive (`travelDrive.hitShare` of the
---hull when nil)
---@field flightProfile string|nil Its flight profile, a key of `Enums.FlightProfile` (Solo by default)
---@field sizeClass string|nil Its `Enums.Target.SizeClass` as a target ("small" by default)
---@field virtualDps number|nil Hull damage a second it deals in a fight away from the camera (`DormantShipSystem`), for
---an armed kind without point defence; one with it goes by its pairs of guns (`HullStyleDefs.gunPairsOf`)
---@field hullHealth number|nil Its hull's strength (the hull generator's default when nil). Tuned for combat
---at the doctrines' combat speeds: a fighter lasts about forty seconds in a dogfight.
---@field doctrine string|nil How it fights (`CombatDoctrineDefs`), when not by its hull size
---@field droneBay table|nil The drone bay it carries (`DroneBayComponent` spec: kind, capacity, ...), if any
---@field style string|nil The kind whose hull style it is built in (`HullStyleDefs`), when not its own
---@field hullClass string|nil Its hull ("Solo" by default), an `Enums.ShipHulls` name: the shipyard hull it
---is built from (the item `ShipHull,<class>`, made by that class's drydock), and the size its hull is built at
---when its kind has no size of its own (`HullStyleDefs.radiusOf`); its length gives its size tier
---(`Shared/Economy/HullClasses`)
---@field upkeep number|nil Its defense upkeep, in fighters' (1 by default)
---@field big boolean|nil A big working ship (`HullStyleDefs`' big kinds, sized by their generator): factions buy
---one for work too large for a light hold (`SpawnerSystem:upkeepFleets`); kept off the player's lists
---@field accepts string[]|nil What its hold takes, by item group or item name as the registry keeps it
---(no spaces: "LiquidWater"); anything when nil
---@field buys boolean|nil False for a kind that isn't bought yet: a big one whose work is still to come, a dreadnought
---until it has a price of its own (its hull is a battleship's)
---@field lasers integer|nil Mining lasers it fires at once (1 by default): a run takes ore that many times as fast
---@field wormholeDrive boolean|nil It opens wormholes to the systems next door by itself (`WormholeDriveSystem`)
---@field refineLines integer|nil Lines of an on-board refinery (`OnboardRefineryComponent`); none when nil

---@type table<string, ShipKindDefinition>
local ShipKinds = {
    Hauler = { name = "Hauler", capacity = 600, miningLaser = false, armed = false, credits = 8000, crew = { "Captain", "Mate", "Hand" }, scrap = 60, wreckIntegrity = 300, hullHealth = 1500,
        flightProfile = "Freighter", shield = 375, shieldRegen = 15 },
    Miner = { name = "Miner", capacity = 480, miningLaser = true, armed = false, credits = 500, crew = { "Captain", "Hand" }, scrap = 45, wreckIntegrity = 250, hullHealth = 1200,
        flightProfile = "Freighter", shield = 300, shieldRegen = 12 },
    Fighter = { name = "Fighter", capacity = 120, miningLaser = false, armed = true, credits = 2000, crew = { "Captain" }, scrap = 25, wreckIntegrity = 150, hullHealth = 600, virtualDps = 30 },
    Bomber = { name = "Bomber", capacity = 150, miningLaser = false, armed = true, credits = 3500,
        crew = { "Captain", "Hand" }, scrap = 40, wreckIntegrity = 300,
        armament = "Bomber", sizeClass = "small", hullHealth = 1800, doctrine = "Bomber", virtualDps = 50,
        shield = 500, shieldRegen = 25 },
    Frigate = { name = "Frigate", capacity = 300, miningLaser = false, armed = true, credits = 12000,
        crew = { "Captain", "Mate", "Hand", "Hand" }, scrap = 140, wreckIntegrity = 900,
        armament = "Frigate", sizeClass = "medium", hullHealth = 10000, flightProfile = "Warship",
        shield = 3000, shieldRegen = 75, droneBay = { kind = "Strike", capacity = 4 }, hullClass = "Medium", upkeep = 4 },
    -- A fast hunter and escort: it catches what a frigate can't and outlasts the fighters it flies with, with no
    -- heavy gun and no drones.
    Corvette = { name = "Corvette", capacity = 200, miningLaser = false, armed = true, credits = 6000,
        crew = { "Captain", "Mate", "Hand" }, scrap = 75, wreckIntegrity = 500, armament = "Capital",
        sizeClass = "small", hullHealth = 3000, flightProfile = "Corvette",
        shield = 1000, shieldRegen = 40, hullClass = "Compact", upkeep = 2 },
    -- A guard for big ships: point defence all round against fighters, bombers and missiles, one pair of heavy guns.
    Destroyer = { name = "Destroyer", capacity = 350, miningLaser = false, armed = true, credits = 30000,
        crew = { "Captain", "Mate", "Mate", "Hand", "Hand" }, scrap = 280, wreckIntegrity = 1900,
        armament = "Capital", sizeClass = "large", hullHealth = 22000, flightProfile = "Destroyer",
        shield = 6500, shieldRegen = 120, hullClass = "Large", upkeep = 6 },
    -- Leads a group where there is no battleship: as many heavy guns, two thirds of the hull, drones of its own.
    Cruiser = { name = "Cruiser", capacity = 380, miningLaser = false, armed = true, credits = 45000,
        crew = { "Captain", "Mate", "Mate", "Hand", "Hand", "Hand" }, scrap = 420, wreckIntegrity = 2800,
        armament = "Capital", sizeClass = "large", hullHealth = 38000, flightProfile = "Cruiser",
        shield = 10000, shieldRegen = 180, droneBay = { kind = "Strike", capacity = 6 }, hullClass = "Heavy",
        upkeep = 8 },
    -- Capital ships: very large hulls, slow and heavily armed, that lead a battle group (`BattleGroupDefs`) rather
    -- than work on their own.
    Battleship = { name = "Battleship", capacity = 400, miningLaser = false, armed = true, credits = 60000,
        crew = { "Captain", "Mate", "Mate", "Hand", "Hand", "Hand" }, scrap = 600, wreckIntegrity = 4000,
        armament = "Capital", sizeClass = "large", hullHealth = 60000,
        flightProfile = "Capital", shield = 15000, shieldRegen = 250,
        droneBay = { kind = "Strike", capacity = 8 }, hullClass = "VeryLarge", upkeep = 10 },
    Dreadnought = { name = "Dreadnought", capacity = 1000, miningLaser = false, armed = true, credits = 150000,
        crew = { "Captain", "Mate", "Mate", "Mate", "Hand", "Hand", "Hand", "Hand" }, scrap = 1800,
        wreckIntegrity = 12000, armament = "Capital", sizeClass = "large", hullHealth = 150000,
        flightProfile = "Dreadnought", shield = 37500, shieldRegen = 600,
        droneBay = { kind = "Strike", capacity = 16 }, hullClass = "VeryLarge", upkeep = 25, wormholeDrive = true,
        buys = false },
    -- The working ships' shields let them get away from a pirate or two, not from a raid: about four fighters hold a
    -- freighter near a station, about ten a bulk freighter.
    -- Big working ships: a spine with the cargo all round it, built by the freighter generator at its
    -- kind's size, from a large hull, or a very large one for the biggest holds.
    Freighter = { name = "Freighter", capacity = 8000, miningLaser = false, armed = false, credits = 40000,
        crew = { "Captain", "Mate", "Hand", "Hand" }, scrap = 300, wreckIntegrity = 2000, hullHealth = 12000,
        sizeClass = "large", flightProfile = "Bulk", shield = 1900, shieldRegen = 50, driveStrength = 370,
        hullClass = "Large", big = true },
    ContainerShip = { name = "ContainerShip", capacity = 20000, miningLaser = false, armed = false, credits = 80000,
        crew = { "Captain", "Mate", "Mate", "Hand", "Hand", "Hand" }, scrap = 750, wreckIntegrity = 4500,
        hullHealth = 25000, sizeClass = "large", flightProfile = "Bulk", shield = 4200, shieldRegen = 80,
        hullClass = "VeryLarge", big = true },
    BulkFreighter = { name = "BulkFreighter", capacity = 25000, miningLaser = false, armed = false, credits = 90000,
        crew = { "Captain", "Mate", "Mate", "Hand", "Hand", "Hand" }, scrap = 900, wreckIntegrity = 5000,
        hullHealth = 30000, sizeClass = "large", flightProfile = "Bulk", shield = 5000, shieldRegen = 90,
        hullClass = "VeryLarge", big = true },
    -- Gases and liquids only. Not bought until trade planning knows what a hold takes.
    Tanker = { name = "Tanker", capacity = 15000, miningLaser = false, armed = false, credits = 60000,
        crew = { "Captain", "Mate", "Hand", "Hand", "Hand" }, scrap = 600, wreckIntegrity = 3500, hullHealth = 20000,
        sizeClass = "large", flightProfile = "Bulk", shield = 3150, shieldRegen = 65, driveStrength = 620,
        hullClass = "Large", big = true,
        accepts = { "Gases", "LiquidWater" }, buys = false },
    -- Mines as a miner does, a run capped by time, until it gets its own work: not bought yet.
    MiningBarge = { name = "MiningBarge", capacity = 6000, miningLaser = true, armed = false, credits = 20000,
        crew = { "Captain", "Mate", "Hand", "Hand" }, scrap = 260, wreckIntegrity = 1800, hullHealth = 10000,
        sizeClass = "large", flightProfile = "Bulk", shield = 1600, shieldRegen = 45, driveStrength = 310,
        hullClass = "Large", big = true,
        buys = false },
    -- Mines with several lasers, refines its ore on board as it flies and sells the material
    -- (`OnboardRefining`); other miners feed it ore while it mines. Its drones build for its owner, or for
    -- whoever hires it (`Contractors`).
    IndustryShip = { name = "IndustryShip", capacity = 10000, miningLaser = true, lasers = 4, refineLines = 4,
        armed = false, credits = 60000, crew = { "Captain", "Mate", "Mate", "Hand", "Hand" }, scrap = 500,
        wreckIntegrity = 3000, hullHealth = 18000, sizeClass = "large", droneBay = { kind = "Builder", capacity = 3 },
        flightProfile = "Bulk", shield = 3000, shieldRegen = 65, hullClass = "Large", big = true },
}

return ShipKinds
