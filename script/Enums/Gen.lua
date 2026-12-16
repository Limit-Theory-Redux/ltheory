Enums.Gen = {}

---@enum GenRule
Enums.Gen.Rule = {
    Count    = 1,
    Chance   = 2,
    Fixed    = 3,
    Range    = 4,
    Weighted = 5,
    ByType   = 6,
    Custom   = 7
}

---@enum GenCondition
Enums.Gen.Condition = {
    SystemAge = 1,
    StarCount = 2,
    StarType = 3,
    StarMass = 4,
    StarIndex = 5,
    OrbitRadius = 6,
    PlanetType = 7,
    PlanetSize = 8,
    PlanetCount = 9,
    SystemMetallicity = 10,
    -- Galaxy generation: what is known of a system where it lies in the galaxy (`GalaxyGenerator`)
    Density = 11,        -- the galaxy's density there, 0..1
    GalacticRadius = 12, -- distance from the galaxy's axis over its radius
    Habitability = 13,   -- 0..1
    Danger = 14,         -- 0..1
    Region = 15,         -- the galaxy's part (`Enums.Gen.GalaxyRegions`), matched by `types`
    ClusterSize = 16,    -- systems in its cluster
    SystemCount = 17,    -- systems in the galaxy
    GalaxyShape = 18,    -- the galaxy's drawn shape (`Enums.Gen.GalaxyShapes`), matched by `types`
    Context = 19,        -- any number in the generation context, named by the condition's `key`
                         -- (e.g. "resourceMetals" in a galaxy's system), matched by `ranges`
    -- Industry (`EconomyPlanner`): what is known of the faction a rule is drawn for
    FactionType = 20,    -- the faction's type (`Enums.FactionType`), matched by `types`
    Combined = 100
}

Enums.Gen.StarSystem = {
    ---@enum GenStarSystemStability
    Stability = {
        Stable = "Stable",
        Unstable = "Unstable",
        Chaotic = "Chaotic"
    }
}

---@enum GenGalaxyShapes
Enums.Gen.GalaxyShapes = {
    Spiral = "Spiral",
    BarredSpiral = "BarredSpiral",
    Elliptical = "Elliptical",
    Ring = "Ring",
    Clustered = "Clustered",
    Irregular = "Irregular",
}

---@enum GenGalaxyRegions
Enums.Gen.GalaxyRegions = {
    Core = "Core",
    Bar = "Bar",
    Arms = "Arms",
    Disc = "Disc",
    Ring = "Ring",
    Clusters = "Clusters",
    Halo = "Halo",
}

Enums.Gen.StarSystemTypes = {
    Single = "Single",
    Binary = "Binary",
    Trinary = "Trinary"
}

---@enum GenStarTypes
-- Each type's body (temperature, radius, mass, look) comes from the ruleset's `stars.bodies`
-- (`Config/Gen/Rulesets/Shared/StarBodies`); its name from `Config/UI/StarTypes`.
Enums.Gen.StarTypes = {
    M = "M",                   -- red dwarf: most stars
    K = "K",                   -- orange dwarf
    G = "G",                   -- yellow dwarf, as the Sun
    F = "F",                   -- yellow-white
    A = "A",                   -- white
    B = "B",                   -- blue-white, bright
    O = "O",                   -- blue, hottest and rarest
    RedGiant = "RedGiant",     -- an old star swollen to many times its size
    BlueGiant = "BlueGiant",
    Supergiant = "Supergiant", -- a red supergiant, near its end
    WhiteDwarf = "WhiteDwarf", -- a dead star's hot, tiny core
    BrownDwarf = "BrownDwarf", -- too small to shine as a star: dim, red, banded
    -- Rare and special
    Protostar = "Protostar",   -- a young star still in its dusty disc (T Tauri)
    WolfRayet = "WolfRayet",   -- a massive star blowing off its outer layers in a glowing nebula
    Pulsar = "Pulsar",         -- a spinning neutron star sweeping two beams
    Magnetar = "Magnetar",     -- a neutron star with a vast magnetic field, flaring
    BlackHole = "BlackHole",   -- a collapsed star: its horizon, its bright disc, the sky bent round it
}

---@enum GenPlanetTypes
-- Each type's body (size, density, rotation, look) comes from the ruleset's `planets.bodies`
-- (`Config/Gen/Rulesets/Shared/PlanetBodies`); its name and map colour from `PlanetTypeDefs`.
Enums.Gen.PlanetTypes = {
    Rocky = "Rocky",       -- mixed terrain, seas possible
    Desert = "Desert",     -- dunes and dry basins, thin dusty air
    Barren = "Barren",     -- airless cratered rock
    Lava = "Lava",         -- dark crust, glowing cracks and seas, close to its star
    Ocean = "Ocean",       -- nearly all water, scattered islands, thick clouds
    Terran = "Terran",     -- rare: green and blue, white clouds
    Toxic = "Toxic",       -- a thick yellow-brown cloud deck hides the surface
    Icy = "Icy",           -- white and blue ice, cracks, no liquid
    IceGiant = "IceGiant", -- blue-green, faint bands
    GasGiant = "GasGiant", -- banded clouds with storms, no surface
}

---@enum GenMoonTypes
Enums.Gen.MoonTypes = {
    Rocky = "Rocky",       -- grey and cratered, dark basalt basins, bright ray craters
    Icy = "Icy",           -- a bright crust of ice crossed by cracks, few craters
    Volcanic = "Volcanic", -- sulphur plains and glowing vents: a giant's tides heat it
    Hazy = "Hazy",         -- an orange haze hides its surface
    Captured = "Captured", -- a small, dark, lumpy rock its planet caught
}

---@enum GenAsteroidRingTypes
Enums.Gen.AsteroidRingTypes = {
    None = "None",
    Rocky = "Rocky",
    Icy = "Icy"
}

---@enum GenAsteroidBeltTypes
Enums.Gen.AsteroidBeltTypes = {
    Rocky = "Rocky",
    Metallic = "Metallic",
    Icy = "Icy"
}

---@enum GenAsteroidTypes
Enums.Gen.AsteroidTypes = {
    Resource = "Resource"
}
