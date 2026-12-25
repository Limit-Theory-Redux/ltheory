-- What an ion storm looks like (`StormShape`), each rule drawn with the storm's own seed
-- (`RuleEvaluator`), so the same storm looks the same in every run.
--
-- A storm is a body of thin charged gas. Charge turns such a body round its axis and rolls it up into
-- arms, its currents pinch into glowing cords, where gas sweeps into gas it piles up in fronts, and most of it
-- gathers in dense lumps that the star lights from its side.
-- Lengths are in the storm's own unit (a little less than its radius).
--
-- - `form`: a disc with spiral `arms`, a `rope` of two columns wound round each other, or an `eye` with
--   a wall of gas round a clear middle; `forms` gives each one's numbers:
--   `radius` and `height` its body across and along its axis; `wind` how far its arms trail (radians
--   per e-fold of distance from the axis); `twist` how far it turns along the axis (radians per unit);
--   `arms` how many; `contrast` how much denser they are than the gaps between them; `hollow` how clear
--   its middle is; `lean` how far its disc is bent;
-- - `lumps`, `fronts`, `haze`, `cords`: how much gas lies in dense round lumps, how much in fronts, how much
--   between them, how bright the cords are; `edge`: how thick a front's sharp side is;
-- - `depth`: extinction per unit of density and length;
-- - `turn`: how fast it turns, in degrees per second;
-- - `colours`: which of `palettes` it glows in: `thin`, `middle` and `dense` gas (linear), the `bolt`'s
--   colour and the light it calls out of the gas round it (`lit`). `charged` is nitrogen's and argon's
--   violet, `comet` the blue of a comet's ion tail, `hydrogen` the red and teal of a hydrogen nebula.
-- Design: doc/script/travel-and-weather.md

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end

return {
    form = {
        type = Rule.Weighted,
        values = {
            { value = "arms", weight = 0.5 },
            { value = "rope", weight = 0.25 },
            { value = "eye",  weight = 0.25 },
        },
    },
    forms = {
        arms = {
            radius = range(0.78, 1.0), height = range(0.34, 0.55), wind = range(1.6, 2.8), twist = range(-0.6, 0.6),
            arms = count(2, 4), contrast = range(1.4, 2.4), hollow = range(0, 0), lean = range(-0.35, 0.35),
        },
        rope = {
            radius = range(0.4, 0.56), height = range(0.95, 1.1), wind = range(0.3, 0.8), twist = range(3.0, 4.6),
            arms = count(2, 2), contrast = range(1.2, 2.0), hollow = range(0, 0), lean = range(0, 0),
        },
        eye = {
            radius = range(0.8, 0.95), height = range(0.5, 0.62), wind = range(0.7, 1.4), twist = range(-0.6, 0.6),
            arms = count(2, 4), contrast = range(0.7, 1.3), hollow = range(2.2, 3.2), lean = range(-0.35, 0.35),
        },
    },
    lumps = range(1.7, 2.4),
    fronts = range(0.28, 0.48),
    haze = range(0.14, 0.25),
    cords = range(0.55, 0.9),
    edge = range(0.045, 0.078),
    depth = range(2.7, 4.1),
    turn = range(0.05, 0.12),
    colours = {
        type = Rule.Weighted,
        values = {
            { value = "charged",  weight = 0.45 },
            { value = "comet",    weight = 0.3 },
            { value = "hydrogen", weight = 0.25 },
        },
    },
    palettes = {
        charged = {
            thin = { 0.16, 0.22, 1.0 }, middle = { 0.50, 0.20, 1.0 }, dense = { 1.0, 0.32, 0.72 },
            bolt = { 0.72, 0.82, 1.0 }, lit = { 0.70, 0.42, 1.0 }, glow = 0.27,
        },
        comet = {
            thin = { 0.06, 0.28, 1.0 }, middle = { 0.12, 0.62, 1.0 }, dense = { 0.55, 0.92, 1.0 },
            bolt = { 0.80, 0.90, 1.0 }, lit = { 0.36, 0.62, 1.0 }, glow = 0.22,
        },
        hydrogen = {
            thin = { 0.05, 0.55, 0.60 }, middle = { 0.55, 0.30, 0.45 }, dense = { 1.0, 0.22, 0.18 },
            bolt = { 0.80, 0.86, 1.0 }, lit = { 0.95, 0.42, 0.60 }, glow = 0.29,
        },
    },
}
