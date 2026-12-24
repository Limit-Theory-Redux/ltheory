-- A moon's body by its type (`Enums.Gen.MoonTypes`): its physical side and its look, rules drawn with
-- the moon's own RNG as a planet's are (`Config/Gen/Rulesets/Shared/PlanetBodies`). A ruleset refers
-- to these as `moons.bodies` (and may give its own). The context holds its planet's type, size
-- (`planetSize`, Earth radii) and temperature.
--
-- Physical: `size` (Earth radii), `density` (kg/m^3), `atmosphere` (a chance).
-- Look (`look`): a planet's look values (see PlanetBodies), and:
-- - `maria` (0..1): broad, smooth basins of dark basalt, flooded craters;
-- - `rays` (0..1): bright ejecta streaks round young craters;
-- - `lumpy` (0..1): how far its shape is from a sphere (a small body its gravity never rounded).
-- Design: doc/script/planets.md

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition
local T = Enums.Gen.MoonTypes

local function fixed(value) return { type = Rule.Fixed, value = value } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
---One of `palettes` ({ low, high, peak } each), by weight.
local function palettes(list)
    local values = {}
    for _, p in ipairs(list) do values[#values + 1] = { value = p, weight = p.weight or 1 } end
    return { type = Rule.Weighted, values = values }
end
---A size by its planet's: up to `small` round a small world, up to `giant` round a giant.
local function sizeByPlanet(small, giant)
    return {
        type = Rule.Range, min = small[1], max = small[2],
        condition = {
            type = Condition.Context, key = "planetSize",
            ranges = { { max = 2.5, from = small[1], to = small[2] }, { min = 2.5, from = giant[1], to = giant[2] } },
        },
    }
end

local NO = fixed(0)
local BLACK = fixed({ 0, 0, 0 })
local WHITE = fixed({ 0.9, 0.9, 0.9 })

---A look of an airless body: no sea, clouds or air.
local function airless(look)
    look.style = look.style or fixed(0)
    look.ocean, look.oceanColor = NO, BLACK
    look.clouds, look.cloudColor = NO, WHITE
    look.air, look.sky, look.haze = NO, fixed({ 1, 1, 1 }), NO
    -- Regolith with few rocks between its craters, many on their rims.
    look.rocks, look.rocksRough = look.rocks or fixed(0.02), look.rocksRough or fixed(0.35)
    look.beds, look.pebbles = look.beds or fixed(0.15), look.pebbles or fixed(0.12)
    look.bands, look.storms = NO, NO
    for _, key in ipairs({ "ice", "cracks", "lava", "lavaHeat", "volcanoes", "maria", "rays", "lumpy", "craters" }) do
        look[key] = look[key] or NO
    end
    return look
end

return {
    [T.Rocky] = {
        size = sizeByPlanet({ 0.05, 0.27 }, { 0.1, 0.42 }), density = range(3000, 3500), atmosphere = chance(0),
        look = airless {
            palette = palettes {
                -- highland anorthosite over dark mare basalt
                { low = { 0.05, 0.048, 0.046 }, high = { 0.12, 0.115, 0.11 }, peak = { 0.16, 0.155, 0.15 } },
                -- brownish
                { low = { 0.06, 0.05, 0.04 }, high = { 0.12, 0.105, 0.09 }, peak = { 0.16, 0.145, 0.13 } },
            },
            maria = range(0.15, 0.7), rays = range(0.2, 0.8), craters = range(0.7, 1.0), relief = range(1.0, 1.4),
        },
    },
    [T.Icy] = {
        size = sizeByPlanet({ 0.04, 0.2 }, { 0.08, 0.42 }), density = range(1600, 2400), atmosphere = chance(0),
        look = airless {
            palette = palettes {
                -- clean water ice
                { low = { 0.36, 0.35, 0.33 }, high = { 0.48, 0.48, 0.48 }, peak = { 0.55, 0.57, 0.6 } },
                -- dark old terrain and bright young grooves
                { low = { 0.14, 0.13, 0.12 }, high = { 0.32, 0.31, 0.3 }, peak = { 0.52, 0.53, 0.55 } },
            },
            cracks = range(0.3, 0.9), craters = range(0.05, 0.5), rays = range(0, 0.25), relief = range(0.3, 0.7),
        },
    },
    [T.Volcanic] = {
        size = sizeByPlanet({ 0.1, 0.25 }, { 0.2, 0.32 }), density = range(3300, 3600), atmosphere = chance(0),
        look = airless {
            palette = palettes {
                -- sulphur plains
                { low = { 0.3, 0.27, 0.09 }, high = { 0.46, 0.42, 0.15 }, peak = { 0.56, 0.54, 0.34 } },
                -- red and orange sulphur
                { low = { 0.3, 0.15, 0.06 }, high = { 0.44, 0.32, 0.13 }, peak = { 0.55, 0.5, 0.35 } },
            },
            lava = range(0.08, 0.2),
            lavaHeat = range(1700, 2200),
            -- Active volcanoes, their plumes falling back round them (no air to carry them away).
            volcanoes = range(0.5, 1.0),
            relief = range(0.6, 1.0),
        },
    },
    [T.Hazy] = {
        size = sizeByPlanet({ 0.2, 0.3 }, { 0.3, 0.42 }), density = range(1800, 2000), atmosphere = chance(1),
        look = {
            style = fixed(2),
            -- photochemical haze, orange-brown
            palette = palettes {
                { low = { 0.2, 0.12, 0.05 }, high = { 0.3, 0.2, 0.09 }, peak = { 0.36, 0.26, 0.13 } },
                { low = { 0.22, 0.15, 0.07 }, high = { 0.32, 0.24, 0.12 }, peak = { 0.38, 0.3, 0.17 } },
            },
            ocean = NO, oceanColor = BLACK, ice = NO, cracks = NO, lava = NO, lavaHeat = NO,
            clouds = NO, cloudColor = WHITE,
            -- Its haze scatters red and orange far more than blue (Rayleigh's own order turned round).
            air = range(0.8, 1.2), sky = fixed({ 1.0, 0.3, 0.06 }), haze = range(0.6, 0.9),
            airMass = fixed(28), -- nitrogen
            relief = NO, craters = NO, bands = NO, storms = NO, maria = NO, rays = NO, lumpy = NO,
        },
    },
    [T.Captured] = {
        size = range(0.02, 0.06), density = range(1800, 2200), atmosphere = chance(0),
        look = airless {
            palette = palettes {
                -- carbonaceous rock, among the darkest surfaces there are
                { low = { 0.035, 0.033, 0.03 }, high = { 0.065, 0.06, 0.055 }, peak = { 0.09, 0.085, 0.08 } },
                { low = { 0.045, 0.038, 0.03 }, high = { 0.075, 0.065, 0.055 }, peak = { 0.1, 0.09, 0.08 } },
            },
            craters = range(0.6, 1.0), relief = range(1.2, 1.6), lumpy = range(0.15, 0.3),
        },
    },
}
