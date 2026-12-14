# Stars: types, bodies and looks

A star's type, its body and its look all come from the rulesets (`script/Config/Gen/Rulesets`),
drawn by `RuleEvaluator` with the system's generation context, as planets' do
([Planets and moons](planets.md)). Its colour is its black body's at its temperature, the same
colour for its disc, the light it casts, the maps and the UI.

## Types

`Enums.Gen.StarTypes` lists the types:

| Type | What it is | Temperature (K) | Radius (Sun's) |
|---|---|---|---|
| M | red dwarf: most stars, spotted and active | 2400 to 3900 | 0.12 to 0.6 |
| K | orange dwarf | 3900 to 5300 | 0.7 to 0.96 |
| G | yellow dwarf, as the Sun | 5300 to 6000 | 0.96 to 1.15 |
| F | yellow-white | 6000 to 7500 | 1.15 to 1.4 |
| A | white | 7500 to 10000 | 1.4 to 2.5 |
| B | blue-white, bright | 10000 to 30000 | 1.8 to 6.6 |
| O | blue, the hottest and rarest | 30000 to 45000 | 6.6 to 12 |
| Red giant | an old star swollen, huge convection cells | 3300 to 5000 | 10 to 30 |
| Blue giant | a young massive star | 12000 to 30000 | 6 to 20 |
| Supergiant | a red supergiant near its end | 3400 to 4200 | 25 to 38 |
| White dwarf | a dead star's tiny hot core | 8000 to 40000 | 0.008 to 0.02 |
| Brown dwarf | too small to shine: dim, red, banded | 700 to 2200 | 0.08 to 0.12 |
| Protostar | still forming, wrapped in its dusty disc | 3500 to 5000 | 2 to 4 |
| Wolf-Rayet | a massive star blowing off its outer layers into a nebula | 40000 to 120000 | 1 to 4 |
| Pulsar | a spinning neutron star sweeping two beams | 300000 to 1000000 | 0.004 to 0.006 |
| Magnetar | a neutron star with a vast magnetic field: slower beams, flares | 500000 to 1500000 | 0.004 to 0.006 |
| Black hole | no light of its own: a lensed sky and a hot accretion disc | (its disc's) 7000 to 16000 | 0.06 to 0.1 |

The last five are the special types. A neutron star's and a black hole's radii are far larger
than real (a neutron star is ~10 km), so they show at all; their luminosity is their own rule.

A supergiant is far smaller than a real one (hundreds of solar radii), so the orbits of its
planets lie outside it.

**Which type a star is.** The ruleset's `stars.aspects.type` rule chooses it. The standard ruleset
weighs the types by the system's age (a `SystemAge` condition): young systems still hold hot,
short-lived O and B stars and blue giants; old ones the red giants and white dwarfs giants leave.
Red dwarfs are the most common at every age, as in the galaxy. A weighted rule draws only the
values it lists, so the rule lists every type (at weight 0) and each age range weighs them.

The special types are rare and follow the age and the galaxy's region too (a `Combined`
condition of `SystemAge` and `Region`): protostars and Wolf-Rayet stars only in young systems,
most in the star-forming arms and clusters; pulsars, magnetars and black holes only in older
ones, most toward the core and the bar, where massive stars have lived and died longest.

**The galaxy's view.** `GalaxyGenerator` knows each system's first star before the system is
built (`s.star`: its type, temperature and age), from the same rules with the system's seed and
its galaxy context (`StarLook.primary`). `UniverseManager` builds the first star of a system's
first star system with that type, temperature and age, so the galaxy map shows the star the
system holds.

## Bodies

Each type's body rules are in `stars.bodies` (default `Config/Gen/Rulesets/Shared/StarBodies`):
its `temperature` (K), `radius` (solar radii) and `mass` (solar masses), and its `look`. Its
luminosity follows from them: R² (T / 5772 K)⁴, the Sun's 1, unless the body has a
`luminosity` rule of its own (a neutron star's, a black hole's disc's). The luminosity sets the starlight
each planet gets, and with it which planet types its rules place where: a red dwarf's planets are
mostly cold, a blue star's scorched. A ruleset that wants the Sun fixes the G body with
`Shared/SunBody`.

`UniverseManager:_generateStar` draws the type, then the body, and puts the star's `Type`,
`Temperature`, `Luminosity` and `Mass` on it, its scale by its radius, and its look (drawn with
an RNG of its own, so its look's rules move nothing else) in `Gen.Star`. The context then holds
`starType`, `starTemperature`, `starRadius`, `starMass` and `luminosity` for the rules after it.

## Looks

A look's values (`StarLook.KEYS`), each a rule in the type's `look`:
- `style`: 0 a photosphere, 1 bands (a brown dwarf's glowing clouds), with `bands` across it;
- `granules`: 0 fine convection cells (a dwarf's) to 1 a few huge ones (a giant's);
- `spots`: how many dark spots cross its active latitudes;
- `activity`: its corona and the bright faculae near its limb;
- `limb`: how far its disc darkens and reddens toward the edge (more on a cool star);
- `flares`: bursts of light on its disc and round it (a magnetar's, a young star's);
- `halo`: the radius, in its own radii, of the shell its light round it is drawn on (4 by default);
- `beams`, `spin`, `tilt`: a pulsar's two beams, how fast they sweep round its spin axis and how
  far they lean off it;
- `wind`: a Wolf-Rayet star's nebula, a clumped shell of glowing hydrogen and oxygen;
- `disc`: a protostar's dusty disc, ringed where planets form, or a black hole's accretion disc;
- `style` 2: a black hole.

`SolarSystemVisualizer` writes the look into the star's `Star` material (`PlanetMaterials.star`)
and, when it has activity, beams, a wind or a disc, a `StarCorona` shell `halo` of its radii round
it, added to what is behind it. A black hole has no disc of its own: its `BlackHole` shell
(`material/blackhole.glsl`) bends each ray round it (a Schwarzschild orbit, stepped), shows the
sky it bends, black where a ray falls in, and its disc as the rays cross it, hotter inward and
brighter on its side coming toward the eye. Both shells face inward, so one layer draws from
outside or from within. `material/star.glsl` draws granules that rise and sink, supergranulation, spots in the
bands either side of the equator, faculae and limb darkening, its equator turning faster than
its poles. Its brightness follows its temperature on a log scale, so a red dwarf glows dimmer and
a blue star brighter without either leaving the picture's range.

## Colour

`Shared/Rendering/Blackbody` gives a black body's colour by its temperature (the Planckian locus,
linear sRGB, brightest channel 1; below 1667 K dimmer and deeper red). The same colour:
- tints the disc and the corona;
- is the light the star casts (`CelestialLightingSystem`), made up halfway toward full brightness
  as an eye adapts, which planets, rings and air are lit by;
- marks the star on the galaxy and system maps and in the target panel (`StarTypes.colorOf`; a
  magnetar and a black hole have a colour of their own, as they show).

## Names

`Config/UI/StarTypes` names each type and orders them in legends. A main-sequence star's name
carries its class and a subclass by its temperature ("G2 yellow dwarf", "M6 red dwarf"); the
others by their type ("Red giant"). The system map, its info panel and the jump card use it.

## Checks

`RulesetValidator` checks every star type a ruleset draws has a body with its temperature, radius
and mass rules and a look, and `validateAll` that every type is drawn by some ruleset.
`Gen/StarTypesTest` checks the rules by age and region, the bodies, the colours, the names, the
generated stars and that a galaxy's systems are built with the first star the galaxy knows of
them. The planet gallery (`Testbeds/PlanetGallery`, numpad 2) shows every type side by side and
each close up.
