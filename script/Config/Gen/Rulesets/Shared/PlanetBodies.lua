-- A planet's body by its type (`Enums.Gen.PlanetTypes`): its physical side and its look, each a rule
-- drawn with the planet's own RNG (`RuleEvaluator`), so the same seed gives the same planet in every
-- run. A ruleset refers to these as `planets.bodies` (and may give its own). `UniverseManager` draws
-- the physical side when it generates the planet; `SolarSystemVisualizer` draws the look when the
-- planet is drawn, with the planet's type, temperature and size in the context.
--
-- Physical: `size` (Earth radii), `density` (kg/m^3), `albedo` (its temperature's), `day` (hours, a
-- rotation before its size and orbit stretch it), `magnetic` and `atmosphere` (chances).
--
-- Climate (`Climate`), drawn with an RNG of their own: `tilt` (degrees, its axis's from its orbit's),
-- and with air, `pressure` (bar at its surface) and `greenhouse` (its air's infrared optical depth:
-- Earth's about 0.84, Venus's about 140).
--
-- Look (`look`), all colours linear albedo:
-- - `style`: 0 terrain (a surface seen through its air), 1 bands (a giant's cloud belts), 2 deck (a
--   cloud deck that hides the surface);
-- - `palette`: { low, high, peak }: lowlands, highlands, peaks (terrain); belts, zones, storms (bands);
--   on a world with plants, its plant-covered ground, and `dry`: its bare ground where its climate is too
--   dry or too cold for them;
-- - `ocean` (share of the surface under it) and `oceanColor` (its deep colour);
-- - `ice` (how far the polar caps reach, 0..1; snow on high ground with it), `cracks` (lines across
--   an icy crust), `lava` (how much of a cracked crust's lava shows: its cracks open, lakes where they
--   meet, seas over the lowest ground) and `lavaHeat` (its hottest lava's temperature, K: the black
--   body its glow is);
-- - `clouds` (cover, 0..1) and `cloudColor`;
-- - `air` (how thick its atmosphere looks, 0 none), `sky` (its scattering by colour, Earth's 1, 1, 1)
--   and `haze` (dust and droplets: a paler, whiter limb);
-- - `airMass` (what its air is made of, grams a mole; an Earth's 29 without it): with its gravity and its
--   temperature, how high its air reaches (`PlanetLook.setAir`);
-- - `relief` (its shadows' depth), `craters` (0..1), `bands` (belts round a giant) and `storms` (0..1);
-- - `plants` (0..1): how much of its ground plants cover where its climate is warm and wet enough
--   (`PlanetClimate`); a fixed rule, so it draws nothing from its RNG; `plantColor` (theirs, seen close up).
-- - `lowlands` (how far its continents are worn down to low plains, 0..1: Earth's 1, most of its land low
--   near its coasts; 0 their full relief);
-- - `rain` (its runoff at its wettest latitudes, m a year: what rain leaves to its rivers) and `evaporation` (a
--   lake's loss from its surface less the rain on it, m a year): its drainage (`PlanetDrainage`), its rivers
--   and lakes, and where its basins close; 0 rain, none; `erodibility` (how deep its rivers cut their valleys,
--   1 as Earth's);
-- - `rocks` and `rocksRough` (the share of its ground under loose rocks on open plains and on its roughest ground,
--   scree and blocky country; `TerrainRocks`): Mars's plains 0.03 to 0.07, its rockiest landing site and
--   craters' rims 0.2 to 0.35;
-- - `beds` (0..1): how far its bare rock shows its beds (sediment's, or lava flows'), and `pebbles` (0..1): the share
--   of its bare plains pebbles pave (a desert's pavement 0.65 to 0.95): include/ground_marks;
-- - `rainy`, `dusty` and `misty` (how often it rains or snows, dust storms blow in its dry lands and mist lies on
--   its wet, cool ones, against the usual, 1): its weather (include/planet_weather). Rain needs seas and clouds.
-- Design: doc/script/planets.md

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition
local T = Enums.Gen.PlanetTypes

local function fixed(value) return { type = Rule.Fixed, value = value } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
---One of `palettes` ({ low, high, peak } each), by weight.
local function palettes(list)
    local values = {}
    for _, p in ipairs(list) do values[#values + 1] = { value = p, weight = p.weight or 1 } end
    return { type = Rule.Weighted, values = values }
end
---A rule on the planet's temperature (K): the first of `ranges` ({ max = K, ... }) it is within.
local function byTemperature(rule, ranges)
    rule.condition = { type = Condition.Context, key = "temperature", ranges = ranges }
    return rule
end

local NO = fixed(0)
local WHITE_CLOUDS = fixed({ 0.9, 0.9, 0.9 })
local EARTH_SKY = fixed({ 1.0, 1.0, 1.0 })
local DEEP_WATER = fixed({ 0.003, 0.01, 0.032 })

return {
    [T.Rocky] = {
        size = range(0.5, 1.6), density = fixed(5500), albedo = range(0.2, 0.35), day = range(18, 36),
        magnetic = chance(0.6), atmosphere = chance(0.7),
        tilt = range(0, 40), pressure = range(0.05, 1.0), greenhouse = range(0.05, 0.8),
        look = {
            style = fixed(0),
            palette = palettes {
                -- basalt and dust
                { low = { 0.11, 0.09, 0.07 }, high = { 0.2, 0.17, 0.13 }, peak = { 0.32, 0.3, 0.27 } },
                { low = { 0.1, 0.1, 0.09 }, high = { 0.18, 0.17, 0.15 }, peak = { 0.3, 0.29, 0.27 } },  -- grey rock
                { low = { 0.16, 0.1, 0.06 }, high = { 0.24, 0.16, 0.1 }, peak = { 0.3, 0.25, 0.2 } },   -- iron-rich
            },
            -- Seas where it is warm enough to hold them, ice caps where it is cold.
            ocean = byTemperature(range(0, 0.15), {
                { max = 250, from = 0, to = 0.3 }, { max = 330, from = 0.2, to = 0.6 },
            }),
            oceanColor = DEEP_WATER,
            ice = byTemperature(range(0, 0.05), {
                { max = 230, from = 0.3, to = 0.6 }, { max = 290, from = 0.05, to = 0.25 },
            }),
            lava = NO, lavaHeat = NO,
            rocks = fixed(0.07), rocksRough = fixed(0.3),
            beds = fixed(0.5), pebbles = fixed(0.3),
            rainy = fixed(1), dusty = fixed(0.5), misty = fixed(1),
            clouds = range(0.1, 0.5), cloudColor = WHITE_CLOUDS,
            air = range(0.4, 1.0), sky = EARTH_SKY, haze = range(0.1, 0.4),
            airMass = fixed(44), -- carbon dioxide
            relief = range(0.7, 1.2), craters = range(0, 0.2), bands = NO, storms = NO,
            -- Worn low where water ran (from 250 K, where it holds seas); a cold world keeps most of its
            -- relief, as Mars does; a hot dry one lies in plains, as Venus does.
            lowlands = byTemperature(fixed(1), { { max = 250, value = 0.3 } }),
            -- Temperate ones rain as a drier Earth; cold or thin-aired ones as early Mars, their beds mostly dry.
            rain = byTemperature(range(0.2, 0.6), { { max = 250, from = 0.03, to = 0.15 } }),
            evaporation = byTemperature(range(0.8, 1.6), { { max = 250, from = 0.3, to = 0.8 } }),
            erodibility = fixed(0.8),
        },
    },
    [T.Terran] = {
        size = range(0.8, 1.5), density = fixed(5500), albedo = range(0.28, 0.32), day = range(20, 30),
        magnetic = chance(0.9), atmosphere = chance(1),
        tilt = range(5, 35), pressure = range(0.7, 1.5), greenhouse = range(0.5, 1.2),
        look = {
            style = fixed(0),
            palette = palettes {
                -- forest, steppe, rock
                { low = { 0.04, 0.07, 0.03 }, high = { 0.12, 0.11, 0.07 }, peak = { 0.25, 0.23, 0.2 },
                  dry = { 0.36, 0.27, 0.17 } },
                { low = { 0.06, 0.08, 0.03 }, high = { 0.2, 0.16, 0.1 }, peak = { 0.28, 0.25, 0.22 },
                  dry = { 0.4, 0.28, 0.16 } }, -- savanna
            },
            ocean = range(0.55, 0.75), oceanColor = DEEP_WATER,
            ice = range(0.1, 0.3), lava = NO, lavaHeat = NO,
            rocks = fixed(0.02), rocksRough = fixed(0.2),
            beds = fixed(0.7), pebbles = fixed(0.2),
            rainy = fixed(1), dusty = fixed(1), misty = fixed(1),
            clouds = range(0.35, 0.6), cloudColor = WHITE_CLOUDS,
            air = range(0.8, 1.1), sky = EARTH_SKY, haze = range(0.15, 0.3),
            relief = range(0.8, 1.2), craters = NO, bands = NO, storms = NO, plants = fixed(1),
            lowlands = fixed(1),
            rain = range(0.6, 1.0), evaporation = range(0.6, 1.2), erodibility = fixed(1),
            plantColor = fixed({ 0.095, 0.135, 0.045 }),
        },
    },
    [T.Ocean] = {
        size = range(0.9, 2.2), density = fixed(4000), albedo = range(0.25, 0.35), day = range(16, 30),
        magnetic = chance(0.7), atmosphere = chance(1),
        tilt = range(0, 40), pressure = range(0.8, 3.0), greenhouse = range(0.7, 1.6),
        look = {
            style = fixed(0),
            palette = palettes {
                -- beaches, green isles
                { low = { 0.3, 0.27, 0.2 }, high = { 0.08, 0.1, 0.05 }, peak = { 0.22, 0.2, 0.18 },
                  dry = { 0.3, 0.27, 0.2 } },
                -- volcanic isles
                { low = { 0.2, 0.18, 0.15 }, high = { 0.12, 0.1, 0.08 }, peak = { 0.2, 0.19, 0.18 },
                  dry = { 0.2, 0.18, 0.15 } },
            },
            ocean = range(0.88, 0.97),
            oceanColor = palettes {
                { low = { 0.003, 0.01, 0.032 } },
                { low = { 0.004, 0.018, 0.03 } },
            },
            ice = byTemperature(range(0.05, 0.2), { { max = 260, from = 0.3, to = 0.5 } }),
            lava = NO, lavaHeat = NO,
            rocks = fixed(0.02), rocksRough = fixed(0.25),
            beds = fixed(0.4), pebbles = fixed(0.15),
            rainy = fixed(1), dusty = fixed(0.3), misty = fixed(1),
            clouds = range(0.45, 0.7), cloudColor = WHITE_CLOUDS,
            air = range(0.9, 1.2), sky = EARTH_SKY, haze = range(0.2, 0.35),
            relief = range(0.5, 0.9), craters = NO, bands = NO, storms = NO, plants = fixed(1),
            lowlands = fixed(1),
            rain = range(0.8, 1.2), evaporation = range(0.5, 1.0), erodibility = fixed(1),
            plantColor = fixed({ 0.095, 0.135, 0.052 }),
        },
    },
    [T.Desert] = {
        size = range(0.4, 1.3), density = fixed(5200), albedo = range(0.25, 0.4), day = range(18, 40),
        magnetic = chance(0.3), atmosphere = chance(0.5),
        tilt = range(0, 45), pressure = range(0.006, 0.5), greenhouse = range(0.05, 0.5),
        look = {
            style = fixed(0),
            palette = palettes {
                { low = { 0.4, 0.27, 0.16 }, high = { 0.5, 0.37, 0.24 }, peak = { 0.36, 0.27, 0.2 } }, -- sand and dunes
                -- iron-oxide dust
                { low = { 0.3, 0.15, 0.08 }, high = { 0.38, 0.22, 0.13 }, peak = { 0.28, 0.2, 0.15 } },
                -- pale salt flats
                { low = { 0.42, 0.36, 0.27 }, high = { 0.52, 0.47, 0.38 }, peak = { 0.4, 0.37, 0.33 } },
            },
            ocean = NO, oceanColor = DEEP_WATER,
            ice = byTemperature(range(0, 0.05), { { max = 240, from = 0.1, to = 0.25 } }),
            lava = NO, lavaHeat = NO,
            rocks = fixed(0.03), rocksRough = fixed(0.2),
            beds = fixed(1), pebbles = fixed(0.8),
            rainy = fixed(1), dusty = fixed(1), misty = fixed(0),
            clouds = range(0, 0.1), cloudColor = fixed({ 0.85, 0.78, 0.68 }),
            -- Its dust, as yellow-brown as Mars's, which takes in most of the blue it meets.
            air = range(0.15, 0.5), sky = fixed({ 0.6, 0.46, 0.32 }), haze = range(0.5, 0.9),
            airMass = fixed(44), -- carbon dioxide
            relief = range(0.8, 1.3), craters = range(0, 0.3), bands = NO, storms = NO,
            lowlands = fixed(0.4),
            -- Rare storms: dry beds that run now and then, ending in closed basins' playas.
            rain = range(0.02, 0.08), evaporation = range(1.5, 2.5),
            -- Soft ground, cut deep by rare floods: wadis and canyons.
            erodibility = fixed(1.2),
            -- Sand seas on its low ground, their dunes built by its winds.
            dunes = range(0.3, 1.0),
        },
    },
    [T.Barren] = {
        size = range(0.2, 0.9), density = fixed(4500), albedo = range(0.1, 0.2), day = range(20, 80),
        magnetic = chance(0.1), atmosphere = chance(0),
        tilt = range(0, 30),
        look = {
            style = fixed(0),
            palette = palettes {
                { low = { 0.07, 0.07, 0.07 }, high = { 0.14, 0.135, 0.13 }, peak = { 0.22, 0.21, 0.2 } }, -- regolith
                { low = { 0.09, 0.08, 0.07 }, high = { 0.16, 0.14, 0.12 }, peak = { 0.24, 0.22, 0.19 } }, -- brownish
            },
            ocean = NO, oceanColor = DEEP_WATER, ice = range(0, 0.1), lava = NO, lavaHeat = NO,
            rocks = fixed(0.03), rocksRough = fixed(0.35),
            beds = fixed(0.15), pebbles = fixed(0.12),
            clouds = NO, cloudColor = WHITE_CLOUDS, air = NO, sky = EARTH_SKY, haze = NO,
            relief = range(1.0, 1.5), craters = range(0.6, 1.0), bands = NO, storms = NO,
        },
    },
    [T.Lava] = {
        size = range(0.4, 1.4), density = fixed(5800), albedo = range(0.05, 0.15), day = range(20, 60),
        magnetic = chance(0.4), atmosphere = chance(0.6),
        tilt = range(0, 30), pressure = range(0.01, 10), greenhouse = range(0.1, 8),
        look = {
            style = fixed(0),
            palette = palettes {
                -- (low: fresh crust; high: old crust under ash; peak: what its vents breathe out)
                -- scorched basalt under grey-mauve ash, stained by sulphur
                { low = { 0.02, 0.013, 0.012 }, high = { 0.14, 0.105, 0.098 }, peak = { 0.26, 0.15, 0.05 } },
                -- darker, its ash like soot, its sulphur burnt orange
                { low = { 0.016, 0.012, 0.012 }, high = { 0.1, 0.082, 0.08 }, peak = { 0.22, 0.1, 0.035 } },
                -- crust rusted by hot steam
                { low = { 0.024, 0.013, 0.01 }, high = { 0.17, 0.09, 0.065 }, peak = { 0.28, 0.16, 0.06 } },
            },
            -- Seas of lava on its low ground.
            ocean = range(0.04, 0.22), oceanColor = DEEP_WATER, ice = NO,
            lava = range(0.25, 0.6),
            -- Hotter than basalt lava (about 1400 K), which a screen shows as red where the eye sees orange: orange,
            -- yellow only where it wells up.
            lavaHeat = range(1750, 2050),
            -- Active volcanoes: shields with a lava lake in each caldera, flows down their flanks, ash.
            volcanoes = range(0.25, 1.0),
            -- Lava springs from its active ground and runs down in rivers, into lakes and the seas: so much of it, how
            -- fast it sets on the way, and how easily its hot streams cut their beds.
            rain = fixed(0.6), evaporation = fixed(0.8), erodibility = fixed(0.5),
            -- Ash clouds; thin air under a little rust-coloured haze (its scattering red and yellow, little blue),
            -- the black crust seen through it.
            rocks = fixed(0.1), rocksRough = fixed(0.4),
            beds = fixed(0.15), pebbles = fixed(0.55),
            rainy = fixed(0), dusty = fixed(0.5), misty = fixed(0),
            clouds = range(0, 0.15), cloudColor = fixed({ 0.1, 0.09, 0.08 }),
            air = range(0.1, 0.35), sky = fixed({ 1.0, 0.45, 0.17 }), haze = range(0.15, 0.35),
            airMass = fixed(64), -- sulphur dioxide
            relief = range(0.9, 1.3), craters = NO, bands = NO, storms = NO,
        },
    },
    [T.Toxic] = {
        size = range(0.8, 1.4), density = fixed(5200), albedo = range(0.6, 0.75), day = range(60, 100),
        magnetic = chance(0.1), atmosphere = chance(1),
        tilt = range(0, 40), pressure = range(10, 95), greenhouse = range(30, 150),
        look = {
            style = fixed(2),
            palette = palettes {
                -- sulphuric acid clouds
                { low = { 0.413, 0.338, 0.195 }, high = { 0.525, 0.45, 0.3 }, peak = { 0.585, 0.525, 0.39 } },
                -- greenish haze
                { low = { 0.375, 0.36, 0.24 }, high = { 0.465, 0.45, 0.338 }, peak = { 0.54, 0.525, 0.435 } },
            },
            ocean = NO, oceanColor = DEEP_WATER, ice = NO, lava = NO, lavaHeat = NO,
            clouds = range(0.8, 1), cloudColor = fixed({ 0.8, 0.72, 0.5 }),
            air = range(1.3, 1.8), sky = fixed({ 0.8, 0.65, 0.35 }), haze = range(0.7, 1),
            airMass = fixed(44), -- carbon dioxide
            relief = NO, craters = NO, bands = range(3, 6), storms = range(0, 0.3),
        },
    },
    [T.Icy] = {
        size = range(0.3, 1.6), density = fixed(2000), albedo = range(0.5, 0.7), day = range(30, 80),
        magnetic = chance(0.3), atmosphere = chance(0.3),
        tilt = range(0, 40), pressure = range(0.001, 1.5), greenhouse = range(0, 0.5),
        look = {
            style = fixed(0),
            palette = palettes {
                -- water ice
                { low = { 0.44, 0.48, 0.528 }, high = { 0.576, 0.608, 0.64 }, peak = { 0.656, 0.672, 0.688 } },
                -- dirty ice
                { low = { 0.4, 0.36, 0.336 }, high = { 0.56, 0.544, 0.528 }, peak = { 0.64, 0.632, 0.624 } },
            },
            ocean = NO, oceanColor = DEEP_WATER, ice = NO, cracks = range(0.3, 0.9),
            lava = NO, lavaHeat = NO,
            rocks = fixed(0.02), rocksRough = fixed(0.2),
            beds = fixed(0.4), pebbles = fixed(0.06),
            rainy = fixed(1), dusty = fixed(0), misty = fixed(1),
            clouds = range(0, 0.1), cloudColor = WHITE_CLOUDS,
            air = range(0, 0.4), sky = fixed({ 0.8, 0.9, 1.0 }), haze = range(0.1, 0.3),
            airMass = fixed(28), -- nitrogen
            relief = range(0.5, 0.9), craters = range(0.1, 0.5), bands = NO, storms = NO,
        },
    },
    [T.IceGiant] = {
        size = range(3.5, 5.5), density = fixed(1600), albedo = range(0.28, 0.32), day = range(14, 20),
        magnetic = chance(1), atmosphere = chance(1),
        tilt = range(0, 100),
        look = {
            style = fixed(1),
            palette = palettes {
                -- methane cyan
                { low = { 0.21, 0.364, 0.42 }, high = { 0.266, 0.42, 0.462 }, peak = { 0.42, 0.504, 0.546 } },
                -- deep blue
                { low = { 0.14, 0.238, 0.434 }, high = { 0.182, 0.294, 0.476 }, peak = { 0.385, 0.434, 0.546 } },
            },
            ocean = NO, oceanColor = DEEP_WATER, ice = NO, lava = NO, lavaHeat = NO,
            clouds = range(0, 0.15), cloudColor = WHITE_CLOUDS,
            air = range(0.5, 0.8), sky = fixed({ 0.7, 0.9, 1.0 }), haze = range(0.2, 0.4),
            airMass = fixed(2.6), -- hydrogen, helium and methane
            relief = NO, craters = NO, bands = range(4, 9), storms = range(0, 0.3),
        },
    },
    [T.GasGiant] = {
        size = range(6, 11), density = fixed(1300), albedo = range(0.45, 0.55), day = range(9, 14),
        magnetic = chance(1), atmosphere = chance(1),
        tilt = range(0, 30),
        look = {
            style = fixed(1),
            palette = palettes {
                -- ammonia belts and zones
                { low = { 0.273, 0.195, 0.13 }, high = { 0.468, 0.429, 0.358 }, peak = { 0.358, 0.182, 0.104 } },
                -- pale gold
                { low = { 0.358, 0.305, 0.215 }, high = { 0.488, 0.455, 0.364 }, peak = { 0.403, 0.293, 0.195 } },
                -- dusky
                { low = { 0.234, 0.195, 0.169 }, high = { 0.403, 0.377, 0.338 }, peak = { 0.325, 0.195, 0.143 } },
            },
            ocean = NO, oceanColor = DEEP_WATER, ice = NO, lava = NO, lavaHeat = NO,
            clouds = NO, cloudColor = WHITE_CLOUDS,
            air = range(0.35, 0.55), sky = fixed({ 0.75, 0.7, 0.6 }), haze = range(0.3, 0.5),
            airMass = fixed(2.3), -- hydrogen and helium
            relief = NO, craters = NO, bands = range(8, 16), storms = range(0.3, 1),
        },
    },
}
