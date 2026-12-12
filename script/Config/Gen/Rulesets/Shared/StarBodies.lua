-- A star's body by its type (`Enums.Gen.StarTypes`): its physical side and its look, rules drawn with
-- the star's own RNG (`RuleEvaluator`), so the same seed gives the same star in every run. A ruleset
-- refers to these as `stars.bodies` (and may give its own). The ranges follow the real classes.
--
-- Physical: `temperature` (K, its surface: its colour, by its black body), `radius` (solar radii) and
-- `mass` (solar masses). Its luminosity follows from them (R^2 T^4, the Sun's 1), and with it where
-- its planets are hot or cold.
--
-- Look (`look`):
-- - `style`: 0 a photosphere (granules, spots), 1 bands (a brown dwarf's clouds, glowing dimly);
-- - `granules` (0..1): the convection cells' size, from fine (a dwarf's) to a few huge ones (a giant's);
-- - `spots` (0..1): how many dark spots cross its active latitudes;
-- - `activity` (0..1): its corona and the bright faculae near its limb;
-- - `limb` (0..1): how far its disc darkens toward the edge (cool stars more than hot ones).
-- Design: doc/script/stars.md

local Rule = Enums.Gen.Rule
local T = Enums.Gen.StarTypes

local function fixed(value) return { type = Rule.Fixed, value = value } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end

---A star's body: its ranges and its look's.
local function star(temperature, radius, mass, look)
    look.style = look.style or fixed(0)
    look.bands = look.bands or fixed(0)
    return {
        temperature = range(temperature[1], temperature[2]),
        radius = range(radius[1], radius[2]),
        mass = range(mass[1], mass[2]),
        look = look,
    }
end

return {
    [T.M] = star({ 2400, 3900 }, { 0.12, 0.6 }, { 0.08, 0.6 }, {
        granules = range(0.1, 0.3), spots = range(0.3, 0.8), activity = range(0.5, 1.0), limb = range(0.7, 0.85),
    }),
    [T.K] = star({ 3900, 5300 }, { 0.7, 0.96 }, { 0.6, 0.9 }, {
        granules = range(0.15, 0.3), spots = range(0.2, 0.6), activity = range(0.3, 0.7), limb = range(0.65, 0.8),
    }),
    [T.G] = star({ 5300, 6000 }, { 0.96, 1.15 }, { 0.9, 1.1 }, {
        granules = range(0.2, 0.35), spots = range(0.1, 0.5), activity = range(0.2, 0.6), limb = range(0.55, 0.7),
    }),
    [T.F] = star({ 6000, 7500 }, { 1.15, 1.4 }, { 1.1, 1.4 }, {
        granules = range(0.25, 0.4), spots = range(0, 0.3), activity = range(0.2, 0.5), limb = range(0.5, 0.6),
    }),
    [T.A] = star({ 7500, 10000 }, { 1.4, 2.5 }, { 1.4, 2.1 }, {
        granules = range(0.3, 0.45), spots = fixed(0), activity = range(0.05, 0.2), limb = range(0.4, 0.5),
    }),
    [T.B] = star({ 10000, 30000 }, { 1.8, 6.6 }, { 2.1, 16 }, {
        granules = range(0.35, 0.5), spots = fixed(0), activity = range(0.1, 0.3), limb = range(0.3, 0.4),
    }),
    [T.O] = star({ 30000, 45000 }, { 6.6, 12 }, { 16, 60 }, {
        granules = range(0.4, 0.55), spots = fixed(0), activity = range(0.2, 0.4), limb = range(0.25, 0.35),
    }),
    [T.RedGiant] = star({ 3300, 5000 }, { 10, 30 }, { 0.8, 3 }, {
        granules = range(0.8, 1.0), spots = range(0, 0.2), activity = range(0.1, 0.3), limb = range(0.75, 0.9),
    }),
    [T.BlueGiant] = star({ 12000, 30000 }, { 6, 20 }, { 10, 30 }, {
        granules = range(0.5, 0.7), spots = fixed(0), activity = range(0.2, 0.4), limb = range(0.3, 0.4),
    }),
    -- Smaller than real red supergiants (hundreds of solar radii), so its planets' orbits lie outside it.
    [T.Supergiant] = star({ 3400, 4200 }, { 25, 38 }, { 10, 25 }, {
        granules = range(0.9, 1.0), spots = range(0, 0.15), activity = range(0.2, 0.4), limb = range(0.8, 0.9),
    }),
    [T.WhiteDwarf] = star({ 8000, 40000 }, { 0.008, 0.02 }, { 0.5, 1.2 }, {
        granules = fixed(0), spots = fixed(0), activity = fixed(0), limb = range(0.2, 0.3),
    }),
    [T.BrownDwarf] = star({ 700, 2200 }, { 0.08, 0.12 }, { 0.015, 0.075 }, {
        style = fixed(1), bands = range(6, 12),
        granules = fixed(0), spots = fixed(0), activity = range(0, 0.2), limb = range(0.4, 0.6),
    }),
}
