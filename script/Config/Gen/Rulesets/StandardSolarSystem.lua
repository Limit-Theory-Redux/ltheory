local OreData = require("Shared.Data.OreData")
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")

---@type Ruleset
local Ruleset = {
    name = "StandardSolarSystem",
    starSystems = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },
        aspects = {
            type = {
                type = Enums.Gen.Rule.Fixed,
                condition = {
                    type = Enums.Gen.Condition.StarCount,
                    ranges = {
                        { min = 1, max = 1, value = Enums.Gen.StarSystemTypes.Single },
                        { min = 2, max = 2, value = Enums.Gen.StarSystemTypes.Binary },
                        { min = 3, max = 3, value = Enums.Gen.StarSystemTypes.Trinary }
                    }
                },
                default = Enums.Gen.StarSystemTypes.Single
            },
            age = {
                type = Enums.Gen.Rule.Weighted,
                values = {
                    { value = 1e9,   weight = 0.2 },  -- 1 billion years
                    { value = 3e9,   weight = 0.3 },  -- 3 billion years
                    { value = 4.6e9, weight = 0.3 },  -- Solar-like
                    { value = 7e9,   weight = 0.15 }, -- Older
                    { value = 10e9,  weight = 0.05 }  -- Very old
                },
                default = 4.6e9
            },
            metallicity = {
                type = Enums.Gen.Rule.Range,
                min = 0.01,
                max = 0.04,
                default = 0.02
            },
            stability = {
                type = Enums.Gen.Rule.Weighted,
                values = {
                    { value = Enums.Gen.StarSystem.Stability.Stable },
                    { value = Enums.Gen.StarSystem.Stability.Unstable },
                    { value = Enums.Gen.StarSystem.Stability.Chaotic }
                },
                condition = {
                    type = Enums.Gen.Condition.Combined,
                    criteria = {
                        -- Young systems (0–5e9 years)
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 0,   max = 5e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 1,   max = 1 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.9,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.08,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 0.02
                            }
                        },
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 0,   max = 5e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 2,   max = 2 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.6,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.3,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 0.1
                            }
                        },
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 0,   max = 5e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 3,   max = 3 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.0,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.0,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 1.0
                            }
                        },
                        -- Older systems (5e9–13.8e9 years)
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 5e9, max = 13.8e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 1,   max = 1 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.95,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.04,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 0.01
                            }
                        },
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 5e9, max = 13.8e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 2,   max = 2 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.7,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.2,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 0.1
                            }
                        },
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge,         min = 5e9, max = 13.8e9 },
                                { type = Enums.Gen.Condition.StarCount,         min = 3,   max = 3 },
                                { type = Enums.Gen.Condition.SystemMetallicity, min = 0.0, max = 0.1 }
                            },
                            weights = {
                                [Enums.Gen.StarSystem.Stability.Stable] = 0.0,
                                [Enums.Gen.StarSystem.Stability.Unstable] = 0.0,
                                [Enums.Gen.StarSystem.Stability.Chaotic] = 1.0
                            }
                        }
                    }
                }
            }
        }
    },
    stars = {
        count = { type = Enums.Gen.Rule.Fixed, value = 1 },
        aspects = {
            position = {
                type = Enums.Gen.Rule.Fixed,
                default = Position(0, 0, 0)
            },
            type = {
                type = Enums.Gen.Rule.Fixed,
                value = Enums.Gen.StarTypes.MainSequence,
                condition = {
                    type = Enums.Gen.Condition.SystemAge,
                    ranges = {
                        { min = 1e9, max = 5e9,  value = Enums.Gen.StarTypes.MainSequence },
                        { min = 5e9, max = 8e9,  value = Enums.Gen.StarTypes.RedGiant },
                        { min = 8e9, max = 10e9, value = Enums.Gen.StarTypes.WhiteDwarf }
                    }
                }
            },
            mass = {
                type = Enums.Gen.Rule.Range,
                min = 0.8,
                max = 2.0,
                condition = {
                    type = Enums.Gen.Condition.StarType,
                    types = {
                        [Enums.Gen.StarTypes.MainSequence] = { min = 0.8, max = 1.5 },
                        [Enums.Gen.StarTypes.RedGiant] = { min = 1.0, max = 2.0 },
                        [Enums.Gen.StarTypes.WhiteDwarf] = { min = 0.8, max = 1.2 }
                    }
                }
            },
            luminosity = {
                type = Enums.Gen.Rule.Range,
                min = 0.1,
                max = 100,
                condition = {
                    type = Enums.Gen.Condition.StarMass,
                    ranges = {
                        { min = 0.8, max = 1.2, minLuminosity = 0.1,  maxLuminosity = 2.0 },
                        { min = 1.2, max = 1.6, minLuminosity = 2.0,  maxLuminosity = 20.0 },
                        { min = 1.6, max = 2.0, minLuminosity = 20.0, maxLuminosity = 100.0 }
                    }
                }
            }
        }
    },
    planets = {
        -- Up to eight: each planet is a generated surface texture, and a
        -- station sits by the first two
        count = {
            type = Enums.Gen.Rule.Weighted,
            values = {
                { value = 3, weight = 0.1 },
                { value = 4, weight = 0.15 },
                { value = 5, weight = 0.25 },
                { value = 6, weight = 0.25 },
                { value = 7, weight = 0.15 },
                { value = 8, weight = 0.1 },
            }
        },
        aspects = {
            orbitRadius = { type = Enums.Gen.Rule.Range, min = 0.2, max = 40.0 },
            -- By orbit, from the shared tables (PlanetTables.lua)
            type = PlanetTables.typeRule(),
            atmosphere = PlanetTables.atmosphereRule(),
            -- New orbital parameters for 3D positioning
            longitudeOfAscendingNode = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            },
            argumentOfPeriapsis = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            },
            meanAnomaly = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            }
        }
    },
    moons = {
        count = {
            type = Enums.Gen.Rule.Range,
            min = 0,
            max = 3,
            condition = { type = Enums.Gen.Condition.PlanetCount, ranges = { { min = 0, max = 4 }, { min = 5, max = 8 }, { min = 9, max = 12 } } }
        },
        aspects = {
            type = {
                type = Enums.Gen.Rule.Weighted,
                values = {
                    { value = Enums.Gen.MoonTypes.Rocky, weight = 0.6 },
                    { value = Enums.Gen.MoonTypes.Icy,   weight = 0.4 }
                },
                condition = {
                    type = Enums.Gen.Condition.PlanetType,
                    types = {
                        [Enums.Gen.PlanetTypes.GasGiant] = {
                            weights = {
                                [Enums.Gen.MoonTypes.Rocky] = 0.5,
                                [Enums.Gen.MoonTypes.Icy] = 0.5
                            }
                        },
                        [Enums.Gen.PlanetTypes.Rocky] = {
                            weights = {
                                [Enums.Gen.MoonTypes.Rocky] = 0.8,
                                [Enums.Gen.MoonTypes.Icy] = 0.2
                            }
                        },
                        [Enums.Gen.PlanetTypes.Icy] = {
                            weights = {
                                [Enums.Gen.MoonTypes.Rocky] = 0.3,
                                [Enums.Gen.MoonTypes.Icy] = 0.7
                            }
                        },
                        [Enums.Gen.PlanetTypes.Desert] = {
                            weights = {
                                [Enums.Gen.MoonTypes.Rocky] = 0.9,
                                [Enums.Gen.MoonTypes.Icy] = 0.1
                            }
                        }
                    }
                }
            },
            orbitalRadius = {
                type = Enums.Gen.Rule.Range,
                min = 1e5,
                max = 1e6,
            },
            inclination = { type = Enums.Gen.Rule.Range, min = 0.0, max = 5.0, default = 0.0 },
            longitudeOfAscendingNode = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            },
            argumentOfPeriapsis = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            },
            meanAnomaly = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 360,
                default = 0
            }
        }
    },
    asteroidRings = {
        count = { type = Enums.Gen.Rule.Chance, value = 0.3 }, -- (not read: the type decides)
        aspects = {
            -- Most planets have none; the giants most often (PlanetTables.lua)
            type = PlanetTables.ringRule(),
            density = {
                type = Enums.Gen.Rule.Range,
                min = 0.2,
                max = 1.0,
                default = 0.5
            },
            width = {
                type = Enums.Gen.Rule.Range,
                min = 0.05,
                max = 0.5,
                default = 0.1
            },
            composition = {
                type = Enums.Gen.Rule.ByType,
                parentKey = "ringType",
                ---@type table<string, OreEntry[]>
                types = {
                    [Enums.Gen.AsteroidRingTypes.Rocky] = OreData.composition("standard_ring_rocky"),
                    [Enums.Gen.AsteroidRingTypes.Icy] = OreData.composition("standard_ring_icy")
                }
            }
        }
    },
    asteroidBelts = {
        -- Each in its own gap between the planets (UniverseManager:_beltGaps)
        count = {
            type = Enums.Gen.Rule.Weighted,
            values = {
                { value = 0, weight = 0.15 },
                { value = 1, weight = 0.4 },
                { value = 2, weight = 0.3 },
                { value = 3, weight = 0.15 },
            }
        },
        aspects = {
            orbitRadius = {
                type = Enums.Gen.Rule.Range,
                condition = {
                    type = Enums.Gen.Condition.Combined,
                    criteria = {
                        -- Inner belts around Sun-like stars
                        {
                            conditions = {
                                {
                                    type = Enums.Gen.Condition.StarType,
                                    types = {
                                        [Enums.Gen.StarTypes.MainSequence] = true
                                    }
                                }
                            },
                            min = 1.0,
                            max = 3.5
                        },
                        -- Outer belts around Sun-like stars
                        {
                            conditions = {
                                {
                                    type = Enums.Gen.Condition.StarType,
                                    types = {
                                        [Enums.Gen.StarTypes.MainSequence] = true }
                                }
                            },
                            min = 3.5,
                            max = 15.0
                        },
                        -- For very young systems, belts are more compact
                        {
                            conditions = {
                                { type = Enums.Gen.Condition.SystemAge, min = 0, max = 1e9
                                }
                            },
                            min = 0.5,
                            max = 5.0
                        },
                        -- Around giant stars, belts are pushed outward
                        {
                            conditions = {
                                {
                                    type = Enums.Gen.Condition.StarType,
                                    types = {
                                        [Enums.Gen.StarTypes.RedGiant] = true }
                                }
                            },
                            min = 5.0,
                            max = 15.0
                        }
                    }
                }
            },
            -- By where it lies (its gap's orbit, beltOrbit): metal and rock close
            -- in, ice past the frost line
            type = {
                type = Enums.Gen.Rule.Custom,
                default = Enums.Gen.AsteroidBeltTypes.Rocky,
                ---@param rng RNG
                ---@param _rule Rule
                ---@param context GenerationContext
                ---@return string
                fn = function(rng, _rule, context)
                    local B = Enums.Gen.AsteroidBeltTypes
                    local orbit = context:get("beltOrbit") or 2.7
                    local weights = orbit < 2.0 and { [B.Metallic] = 0.45, [B.Rocky] = 0.55 }
                        or orbit < 5.0 and { [B.Metallic] = 0.25, [B.Rocky] = 0.45, [B.Icy] = 0.3 }
                        or { [B.Rocky] = 0.2, [B.Icy] = 0.8 }
                    return PlanetTables.pick(rng, weights) or B.Rocky
                end,
            },
            density = {
                type = Enums.Gen.Rule.Range,
                min = 0.1,
                max = 1.0,
                default = 0.5
            },
            width = {
                type = Enums.Gen.Rule.Range,
                min = 0.5,
                max = 5.0,
                default = 1.0
            },
            inclination = {
                type = Enums.Gen.Rule.Range,
                min = 0,
                max = 15,
                default = 5
            },
            composition = {
                type = Enums.Gen.Rule.ByType,
                parentKey = "beltType",
                ---@type table<string, OreEntry[]>
                types = {
                    [Enums.Gen.AsteroidBeltTypes.Rocky] = OreData.composition("standard_belt_rocky"),
                    [Enums.Gen.AsteroidBeltTypes.Metallic] = OreData.composition("standard_belt_metallic"),
                    [Enums.Gen.AsteroidBeltTypes.Icy] = OreData.composition("standard_belt_icy")
                }
            }
        }
    },
    starZoneRadius = { type = Enums.Gen.Rule.Fixed, value = 5e9 },        -- close to star only
    planetZoneRadius = { type = Enums.Gen.Rule.Range, min = 1e8, max = 1e9 }, -- larger planet zones
    moonZoneRadius = { type = Enums.Gen.Rule.Range, min = 1e6, max = 1e7 },
}

return Ruleset
