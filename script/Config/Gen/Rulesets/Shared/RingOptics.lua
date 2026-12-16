-- How a planetary ring takes the light, by its class (`AsteroidFieldGenerator.ring`, drawn with the ring's
-- own RNG after its other aspects, the planet's type in the context as `planetType`):
--
-- - `class`: which of `classes` the ring is: dense (Saturn's A and B rings), sheer (its C ring and the
--   Cassini Division) or faint (Jupiter's and Neptune's rings, Saturn's dusty D, E, F and G rings). Of
--   the Solar System's four giants one has dense rings and the others faint or narrow dark ones; a
--   small world's debris ring is sheer at most.
-- - `classes`, each:
--   - `depth`: log10 of its densest zones' normal optical depth (its structure, include/planet_ring,
--     thins it down to a twentieth in other zones, ringlets and gaps): Saturn's B ring 0.4..5, its A
--     ring 0.4..1, its C ring 0.05..0.35; its dusty rings 1e-6..1e-3, Jupiter's main ring up to 8e-6,
--     Neptune's 0.003..0.01 (PDS Rings Node, de Pater et al. 2018). A faint ring below some 1e-3 is
--     not seen at all, even toward the star;
--   - `albedo`: its particles' single-scattering albedo, by its type (`Enums.Gen.AsteroidRingTypes`):
--     Saturn's icy B ring ~0.84, its C ring ~0.16, the dark rings of Uranus and Neptune 0.02..0.06;
--   - `thickness`: its full thickness (metres), rocks and dust: Saturn's main rings are some ten metres
--     thick, Jupiter's main ring 30..100 km; the game's rings are flown through, so a dense ring is some
--     ten km (its largest rocks are 3.5 km) and a faint one some tens of km.
-- Design: doc/script/space-lighting.md (Planetary rings)

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition
local T = Enums.Gen.PlanetTypes
local Icy, Rocky = Enums.Gen.AsteroidRingTypes.Icy, Enums.Gen.AsteroidRingTypes.Rocky

local function range(min, max) return { type = Rule.Range, min = min, max = max } end

local GIANTS = { weights = { dense = 0.25, sheer = 0.25, faint = 0.5 } }

return {
    class = {
        type = Rule.Weighted,
        values = {
            { value = "dense", weight = 0 }, { value = "sheer", weight = 0.2 }, { value = "faint", weight = 0.8 },
        },
        condition = {
            type = Condition.PlanetType,
            types = { [T.GasGiant] = GIANTS, [T.IceGiant] = GIANTS },
        },
    },
    classes = {
        dense = {
            depth = range(0.2, 0.7),
            albedo = { [Icy] = range(0.5, 0.85), [Rocky] = range(0.1, 0.3) },
            thickness = range(8e3, 15e3),
        },
        sheer = {
            depth = range(-1, -0.4),
            albedo = { [Icy] = range(0.15, 0.4), [Rocky] = range(0.05, 0.15) },
            thickness = range(8e3, 15e3),
        },
        faint = {
            depth = range(-4, -2),
            albedo = { [Icy] = range(0.3, 0.6), [Rocky] = range(0.03, 0.1) },
            thickness = range(15e3, 50e3),
        },
    },
}
