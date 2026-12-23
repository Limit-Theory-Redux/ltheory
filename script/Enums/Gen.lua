---@class (exact) EnumsGen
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

Enums.Gen.StarSystemTypes = {
    Single = "Single",
    Binary = "Binary",
    Trinary = "Trinary"
}

---@enum GenStarTypes
Enums.Gen.StarTypes = {
    MainSequence = "MainSequence",
    RedGiant = "RedGiant",
    WhiteDwarf = "WhiteDwarf"
}

---@enum GenPlanetTypes
Enums.Gen.PlanetTypes = {
    Rocky = "Rocky",       -- temperate land and sea
    GasGiant = "GasGiant", -- banded, warm colours
    Icy = "Icy",           -- frozen seas, wide caps
    Desert = "Desert",     -- dry, ochre, thin cloud
    Lava = "Lava",         -- close in, molten cracks that glow on the night side
    Ocean = "Ocean",       -- mostly sea, heavy cloud
    Barren = "Barren",     -- airless grey rock (Mercury, the Moon)
    Toxic = "Toxic",       -- smothered in yellow cloud (Venus)
    IceGiant = "IceGiant", -- banded, cold blues (Neptune)
    -- Uncommon, and real: worlds astronomers have found or expect
    HotJupiter = "HotJupiter", -- a giant hugging its star: night side aglow (51 Pegasi b)
    SuperPuff = "SuperPuff",   -- a giant as light as candy floss, hazy and swollen (Kepler-51)
    Eyeball = "Eyeball",       -- tidally locked: a scorched day face, an iced night, a green ring between
    Iron = "Iron",             -- a stripped metal core, bright and airless (Mercury writ large)
    Methane = "Methane",       -- orange haze over methane lakes (Titan)
    -- Exotic: rare (one in about nine systems has one)
    Carbon = "Carbon",         -- graphite plains, tar seas, diamond glints (55 Cancri e)
    Hycean = "Hycean",         -- a warm ocean under a hydrogen sky (K2-18b)
    Shattered = "Shattered",   -- broken by some old catastrophe: the molten core shows through
    Crystal = "Crystal",       -- silicate spires and glass rain, prismatic in the light
    Living = "Living",         -- choked with life: the night side glows with it
    Ecumenopolis = "Ecumenopolis", -- one dead city, pole to pole; a few districts still lit
}

---@enum GenMoonTypes
Enums.Gen.MoonTypes = {
    Rocky = "Rocky",
    Icy = "Icy"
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
