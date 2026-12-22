local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local OreData = require("Shared.Data.OreData")

--- PlanetShowcase: one planet to look at, different per seed (the Planet
--- Showcase scenario; was the PlanetTest state). One star, one planet of a
--- random size and type, a ring for about a third of them, and one to three
--- moons spread around it.
local Ruleset = {
    name = "PlanetShowcase",
    seed = 12345,
    starSystems = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },
        aspects = {
            type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.StarSystemTypes.Single },
            age = { type = Enums.Gen.Rule.Fixed, value = 4.6e9 },          -- Solar-like
            metallicity = { type = Enums.Gen.Rule.Fixed, value = 0.02 },   -- Solar-like
            stability = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.StarSystem.Stability.Stable }
        }
    },
    stars = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },
        aspects = {
            position = {
                type = Enums.Gen.Rule.Fixed,
                default = Position(0, 0, 0)
            },
            type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.StarTypes.MainSequence },
            mass = { type = Enums.Gen.Rule.Fixed, value = 1.0 },
            luminosity = { type = Enums.Gen.Rule.Fixed, value = 1.0 }
        }
    },
    planets = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },
        aspects = {
            orbitRadius = { type = Enums.Gen.Rule.Fixed, value = 1.0 },    -- habitable-zone close-in
            size = { type = Enums.Gen.Rule.Range, min = 0.6, max = 2.5 },  -- Earth radii
            -- Any type, evenly (the exotics too: this is where to look at them)
            type = {
                type = Enums.Gen.Rule.Custom,
                default = Enums.Gen.PlanetTypes.Rocky,
                fn = function(rng, _rule, _context)
                    -- LTR_PLANET_RES sets the size of its maps (a small one bakes
                    -- fast on a software renderer)
                    local res = tonumber(os.getenv("LTR_PLANET_RES") or "")
                    if res then
                        Config.game.planetTexRes = math.floor(res)
                        Config.game.moonTexRes = math.floor(res)
                    end
                    -- LTR_PLANET_TYPE picks one (to look at or capture a type)
                    local forced = os.getenv("LTR_PLANET_TYPE")
                    for _, t in pairs(Enums.Gen.PlanetTypes) do
                        if t == forced then return t end
                    end
                    ---@type table<string, number>
                    local weights = {}
                    for _, t in pairs(Enums.Gen.PlanetTypes) do weights[t] = 1 end
                    return PlanetTables.pick(rng, weights) or Enums.Gen.PlanetTypes.Rocky
                end,
            },
            atmosphere = { type = Enums.Gen.Rule.Fixed, value = true },
            asteroidRing = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.AsteroidRingTypes.Rocky },
            temperature = { type = Enums.Gen.Rule.Fixed, value = 288 },    -- 15C, Earth-like
            gravity = { type = Enums.Gen.Rule.Fixed, value = 9.81 },
            rotationPeriod = { type = Enums.Gen.Rule.Fixed, value = 24 },  -- hours
            eccentricity = { type = Enums.Gen.Rule.Fixed, value = 0.0167 },-- Earth-like
            magneticField = { type = Enums.Gen.Rule.Fixed, value = true },
            inclination = { type = Enums.Gen.Rule.Fixed, value = 23.4 },    -- Earth's axial tilt
            longitudeOfAscendingNode = { type = Enums.Gen.Rule.Fixed, value = 0 },
            argumentOfPeriapsis = { type = Enums.Gen.Rule.Fixed, value = 0 },
            meanAnomaly = { type = Enums.Gen.Rule.Fixed, value = 0 }
        }
    },
    moons = {
        count = { type = Enums.Gen.Rule.Range, min = 1, max = 3 },
        aspects = {
            size = { type = Enums.Gen.Rule.Fixed, value = 0.27 },          -- (the generator sizes moons by planet type)
            type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.MoonTypes.Rocky },
            orbitalRadius = { type = Enums.Gen.Rule.Range, min = 2.5e5, max = 9e5 },  -- km
            inclination = { type = Enums.Gen.Rule.Range, min = 0, max = 10 },
            longitudeOfAscendingNode = { type = Enums.Gen.Rule.Range, min = 0, max = 360 },
            argumentOfPeriapsis = { type = Enums.Gen.Rule.Fixed, value = 0 },
            meanAnomaly = { type = Enums.Gen.Rule.Range, min = 0, max = 360 }
        }
    },
    asteroidRings = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },                -- (not read: the type decides)
        aspects = {
            -- A ring for about a third of the planets, of a kind its type may have
            type = {
                type = Enums.Gen.Rule.Custom,
                default = Enums.Gen.AsteroidRingTypes.None,
                fn = function(rng, _rule, context)
                    -- LTR_PLANET_RING picks one (to look at or capture a kind)
                    local forced = os.getenv("LTR_PLANET_RING")
                    for _, t in pairs(Enums.Gen.AsteroidRingTypes) do
                        if t == forced then return t end
                    end
                    if rng:getUniform() < 0.65 then return Enums.Gen.AsteroidRingTypes.None end
                    ---@type table<string, number>
                    local weights = {}
                    for t, w in pairs(PlanetTables.rings[context:get("planetType")] or {}) do
                        if t ~= Enums.Gen.AsteroidRingTypes.None then weights[t] = w end
                    end
                    return PlanetTables.pick(rng, weights) or Enums.Gen.AsteroidRingTypes.None
                end,
            },
            density = { type = Enums.Gen.Rule.Fixed, value = 0.5 },
            width = { type = Enums.Gen.Rule.Fixed, value = 0.1 },
            composition = {
                type = Enums.Gen.Rule.ByType,
                parentKey = "ringType",
                types = {
                    [Enums.Gen.AsteroidRingTypes.Rocky] = OreData.composition("basic_rocky"),
                    [Enums.Gen.AsteroidRingTypes.Icy] = OreData.composition("standard_ring_icy")
                }
            }
        }
    },
    asteroidBelts = {
        count = { type = Enums.Gen.Rule.Fixed, value = 0 },                -- rocks come from the planet's ring band
        aspects = {
            orbitRadius = { type = Enums.Gen.Rule.Fixed, value = 1.0 },
            type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.AsteroidRingTypes.Rocky },
            density = { type = Enums.Gen.Rule.Fixed, value = 0.5 },
            width = { type = Enums.Gen.Rule.Fixed, value = 0.05 },
            inclination = { type = Enums.Gen.Rule.Fixed, value = 5.0 },
            composition = {
                type = Enums.Gen.Rule.ByType,
                parentKey = "beltType",
                types = {
                    [Enums.Gen.AsteroidRingTypes.Rocky] = OreData.composition("basic_rocky")
                }
            }
        }
    },
    starZoneRadius = { type = Enums.Gen.Rule.Fixed, value = 5e9 },
    planetZoneRadius = { type = Enums.Gen.Rule.Fixed, value = 1e8 },
    moonZoneRadius = { type = Enums.Gen.Rule.Fixed, value = 1e6 },
}

return Ruleset
