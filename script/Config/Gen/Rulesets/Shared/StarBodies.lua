-- A star's body by its type (`Enums.Gen.StarTypes`): its physical side and its look, rules drawn with
-- the star's own RNG (`RuleEvaluator`), so the same seed gives the same star in every run. A ruleset
-- refers to these as `stars.bodies` (and may give its own). The ranges follow the real classes.
--
-- Physical: `temperature` (K, its surface: its colour, by its black body), `radius` (solar radii) and
-- `mass` (solar masses). Its luminosity follows from them (R^2 T^4, the Sun's 1), and with it where
-- its planets are hot or cold; a body with a `luminosity` rule of its own (a neutron star, whose heat
-- is mostly X-rays; a black hole, its disc) has that instead. A neutron star's or a black hole's
-- radius is far larger than real (kilometres), so it can be seen.
--
-- Look (`look`):
-- - `style`: 0 a photosphere (granules, spots), 1 bands (a brown dwarf's clouds, glowing dimly);
-- - `granules` (0..1): the convection cells' size, from fine (a dwarf's) to a few huge ones (a giant's);
-- - `spots` (0..1): how many dark spots cross its active latitudes;
-- - `activity` (0..1): its corona and the bright faculae near its limb;
-- - `limb` (0..1): how far its disc darkens toward the edge (cool stars more than hot ones);
-- - `halo`: the size of the shell round it its corona, its gas or its disc are drawn on, in its radii;
-- - `beams` (0..1): how bright a pulsar's jets are and it flashes as its beams sweep past, `spin` their turns
--   a second, `tilt` (0..1) how far they lean from its spin axis; or how bright a black hole's jets are;
-- - `flares` (0..1): how often and how bright it flares (a magnetar's bursts);
-- - `disc` (0..1): the dusty disc round it (a protostar's); a black hole's (style 2) is its accretion disc;
-- - `prominences` (0..1): the loops of glowing gas and spicules over its limb;
-- - `spikes` (0..1): its lens flare's diffraction spikes (sharpest on a hot, point-like star);
-- - `streak` (0..1): its lens flare's anamorphic streak (long on a hot, bright star, none on a dim one);
-- - `oblate` (0..1): how much shorter its poles are than its equator, as it turns fast (hot stars; in whole
--   hundredths as it is drawn), its bulge cooler;
-- - `envelope` (0..1): how swollen it is: its edge without a line, dust standing off a supergiant;
-- - `crust` (0 or 1): a neutron star's crust in place of a photosphere;
-- - `gas`: what stands round it (1 a pulsar's remnant, 2 what a Wolf-Rayet star has blown off, 3 the cloud a
--   young star falls together from, 4 a magnetar's ring of dust), `gasAmount` (0..1) how much of it: of a young
--   star's cloud, a lot on a very young one, a trace once its disc is all that is left.
-- Style 2 is a black hole: its horizon black, its disc's light and the sky bent round it.
-- Design: doc/script/stars.md

local Rule = Enums.Gen.Rule
local T = Enums.Gen.StarTypes

local function fixed(value) return { type = Rule.Fixed, value = value } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end

---A star's body: its ranges and its look's.
local function star(temperature, radius, mass, look)
    look.style = look.style or fixed(0)
    look.bands = look.bands or fixed(0)
    look.halo = look.halo or fixed(4)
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
        prominences = range(0.5, 1.0), spikes = fixed(0.3), streak = range(0.3, 0.45),
    }),
    [T.K] = star({ 3900, 5300 }, { 0.7, 0.96 }, { 0.6, 0.9 }, {
        granules = range(0.15, 0.3), spots = range(0.2, 0.6), activity = range(0.3, 0.7), limb = range(0.65, 0.8),
        prominences = range(0.3, 0.7), spikes = fixed(0.4), streak = range(0.4, 0.55),
    }),
    [T.G] = star({ 5300, 6000 }, { 0.96, 1.15 }, { 0.9, 1.1 }, {
        granules = range(0.2, 0.35), spots = range(0.1, 0.5), activity = range(0.2, 0.6), limb = range(0.55, 0.7),
        prominences = range(0.2, 0.6), spikes = fixed(0.5), streak = range(0.5, 0.65),
    }),
    [T.F] = star({ 6000, 7500 }, { 1.15, 1.4 }, { 1.1, 1.4 }, {
        granules = range(0.25, 0.4), spots = range(0, 0.3), activity = range(0.2, 0.5), limb = range(0.5, 0.6),
        prominences = range(0.2, 0.5), spikes = fixed(0.6), streak = range(0.6, 0.75),
        oblate = range(0, 0.06),
    }),
    [T.A] = star({ 7500, 10000 }, { 1.4, 2.5 }, { 1.4, 2.1 }, {
        granules = range(0.3, 0.45), spots = fixed(0), activity = range(0.05, 0.2), limb = range(0.4, 0.5),
        prominences = range(0.05, 0.2), spikes = fixed(0.7), streak = range(0.7, 0.85),
        oblate = range(0, 0.2),
    }),
    [T.B] = star({ 10000, 30000 }, { 1.8, 6.6 }, { 2.1, 16 }, {
        granules = range(0.35, 0.5), spots = fixed(0), activity = range(0.1, 0.3), limb = range(0.3, 0.4),
        prominences = range(0.1, 0.3), spikes = fixed(0.85), streak = range(0.8, 0.95),
        oblate = range(0, 0.24),
    }),
    [T.O] = star({ 30000, 45000 }, { 6.6, 12 }, { 16, 60 }, {
        granules = range(0.4, 0.55), spots = fixed(0), activity = range(0.2, 0.4), limb = range(0.25, 0.35),
        prominences = range(0.2, 0.4), spikes = fixed(1.0), streak = range(0.9, 1.0),
        oblate = range(0, 0.12),
    }),
    -- A swollen star's few huge cells (as on R Doradus and pi1 Gruis), which leave no room for spots
    [T.RedGiant] = star({ 3300, 4700 }, { 10, 30 }, { 0.8, 3 }, {
        granules = range(0.8, 0.9), spots = fixed(0), activity = range(0.1, 0.3), limb = range(0.75, 0.9),
        prominences = range(0.1, 0.3), spikes = fixed(0.4), streak = range(0.5, 0.7),
        envelope = range(0.1, 0.3),
    }),
    [T.BlueGiant] = star({ 12000, 30000 }, { 6, 20 }, { 10, 30 }, {
        granules = range(0.5, 0.7), spots = fixed(0), activity = range(0.2, 0.4), limb = range(0.3, 0.4),
        prominences = range(0.2, 0.4), spikes = fixed(0.9), streak = range(0.9, 1.0),
        oblate = range(0, 0.15),
    }),
    -- Smaller than real red supergiants (hundreds of solar radii), so its planets' orbits lie outside it.
    [T.Supergiant] = star({ 3400, 4200 }, { 25, 38 }, { 10, 25 }, {
        granules = range(0.9, 1.0), spots = fixed(0), activity = range(0.2, 0.4), limb = range(0.8, 0.9),
        prominences = range(0.2, 0.4), spikes = fixed(0.5), streak = range(0.6, 0.8),
        envelope = range(0.8, 1.0),
    }),
    [T.WhiteDwarf] = star({ 8000, 40000 }, { 0.008, 0.02 }, { 0.5, 1.2 }, {
        granules = fixed(0), spots = fixed(0), activity = fixed(0), limb = range(0.2, 0.3),
        prominences = fixed(0), spikes = fixed(0.8), streak = range(0.4, 0.6),
    }),
    [T.BrownDwarf] = star({ 700, 2200 }, { 0.08, 0.12 }, { 0.015, 0.075 }, {
        style = fixed(1), bands = range(6, 12),
        granules = fixed(0), spots = fixed(0), activity = range(0, 0.2), limb = range(0.4, 0.6),
        prominences = fixed(0), spikes = fixed(0), streak = fixed(0.05),
    }),

    -- Rare and special.
    -- A T Tauri star: swollen, spotted and flaring, still in the dusty disc its planets form in.
    [T.Protostar] = star({ 3500, 5000 }, { 2, 4 }, { 0.5, 2 }, {
        granules = range(0.3, 0.5), spots = range(0.4, 0.7), activity = range(0.8, 1.0), limb = range(0.6, 0.75),
        disc = range(0.6, 1.0), halo = fixed(60), flares = range(0.2, 0.5),
        prominences = range(0.6, 1.0), spikes = fixed(0.4), streak = range(0.4, 0.6),
        gas = fixed(3), gasAmount = range(0.04, 1.0),
    }),
    -- Hotter than its colour can show; its wind's nebula many times its size.
    [T.WolfRayet] = star({ 40000, 120000 }, { 1, 4 }, { 10, 25 }, {
        granules = range(0.4, 0.6), spots = fixed(0), activity = range(0.8, 1.0), limb = range(0.2, 0.3),
        halo = fixed(60),
        prominences = range(0.2, 0.4), spikes = fixed(1.0), streak = range(0.9, 1.0),
        envelope = fixed(0.4), gas = fixed(2), gasAmount = range(0.6, 1.0),
    }),
    [T.Pulsar] = {
        temperature = range(300000, 1000000), radius = range(0.004, 0.006), mass = range(1.2, 2.1),
        luminosity = range(0.001, 0.01),
        look = {
            style = fixed(0), bands = fixed(0), granules = fixed(0), spots = fixed(0), limb = fixed(0.1),
            activity = fixed(0), beams = range(0.7, 1.0), spin = range(0.3, 2.5),
            tilt = range(0.2, 0.6), halo = fixed(4000),
            prominences = fixed(0), spikes = fixed(1.0), streak = fixed(0.6),
            crust = fixed(1), gas = fixed(1), gasAmount = range(0.7, 1.0),
        },
    },
    [T.Magnetar] = {
        temperature = range(500000, 1500000), radius = range(0.004, 0.006), mass = range(1.4, 2.2),
        luminosity = range(0.01, 0.1),
        look = {
            style = fixed(0), bands = fixed(0), granules = fixed(0), spots = fixed(0), limb = fixed(0.1),
            activity = fixed(0), beams = range(0.3, 0.6), spin = range(0.05, 0.2),
            tilt = range(0.3, 0.7), flares = range(0.6, 1.0), halo = fixed(4000),
            prominences = fixed(0), spikes = fixed(1.0), streak = fixed(0.8),
            crust = fixed(1), gas = fixed(4), gasAmount = range(0.6, 1.0),
        },
    },
    -- Its radius its horizon's; its temperature its disc's inner edge's (its light's colour).
    [T.BlackHole] = {
        temperature = range(4500, 9500), radius = range(0.06, 0.1), mass = range(5, 30),
        luminosity = range(0.05, 1.5),
        look = {
            style = fixed(2), bands = fixed(0), granules = fixed(0), spots = fixed(0), limb = fixed(0),
            activity = fixed(0), disc = range(0.5, 1.0), tilt = range(0.05, 0.35), spin = range(0.02, 0.08),
            halo = fixed(24),
            prominences = fixed(0), spikes = fixed(0.3), streak = fixed(0.4),
            -- One in five is fed fast enough to throw out jets
            beams = { type = Rule.Weighted, values = { { value = 0, weight = 4 }, { value = 1, weight = 1 } } },
        },
    },
}
