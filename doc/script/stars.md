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
| Red giant | an old star swollen, huge convection cells | 3300 to 4700 | 10 to 30 |
| Blue giant | a young massive star | 12000 to 30000 | 6 to 20 |
| Supergiant | a red supergiant near its end | 3400 to 4200 | 25 to 38 |
| White dwarf | a dead star's tiny hot core | 8000 to 40000 | 0.008 to 0.02 |
| Brown dwarf | too small to shine: a dull glow, orange to red brown, banded | 700 to 2200 | 0.08 to 0.12 |
| Protostar | still forming, wrapped in its dusty disc | 3500 to 5000 | 2 to 4 |
| Wolf-Rayet | a massive star blowing off its outer layers into a nebula | 40000 to 120000 | 1 to 4 |
| Pulsar | a spinning neutron star that flashes, in the remnant of what it was | 300000 to 1000000 | 0.004 to 0.006 |
| Magnetar | a neutron star with a vast magnetic field: flares, a ring of dust | 500000 to 1500000 | 0.004 to 0.006 |
| Black hole | no light of its own: a lensed sky and a hot accretion disc | (its disc's) 4500 to 9500 | 0.06 to 0.1 |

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
- `granules`: 0 fine convection cells (a dwarf's) to 1 a few huge ones (a supergiant's);
- `spots`: how many groups of dark spots stand in its active latitudes; their size and how dark they are
  follow its temperature (wide and mild on a red dwarf, small and dark on a Sun);
- `activity`: its corona and the bright faculae near its limb;
- `limb`: how far its disc darkens and reddens toward the edge (more on a cool star);
- `flares`: bursts of light on its disc and round it (a magnetar's, a young star's);
- `halo`: the radius, in its own radii, of the shell its light round it is drawn on (4 by default);
- `beams`, `spin`, `tilt`: how bright a pulsar's jets are and it flashes as its beams sweep past, how fast
  they turn and how far they lean off its spin axis; or how bright a black hole's jets are;
- `disc`: a protostar's dusty disc, ringed where planets form, or a black hole's accretion disc;
- `prominences`: its chromosphere's red rim over its limb, the jets fringing it and the arches and
  curtains of glowing gas hung in its field;
- `oblate`: how much shorter its poles are than its equator (a share, in whole hundredths), on a star that
  turns fast; its bulge is cooler and so darker;
- `envelope`: how swollen it is: its edge gives way to thin outer layers instead of ending in a line, and a
  supergiant stands behind the dust it has thrown off;
- `crust`: 1 for a neutron star, a glassy crust in place of a photosphere;
- `gas`, `gasAmount`: what stands round it (1 a pulsar's remnant, 2 what a Wolf-Rayet star has blown off, 3 the
  cloud a young star falls together from, 4 a magnetar's ring of dust) and how much of it;
- `spikes`: its lens flare's diffraction spikes (sharpest on a hot, point-like star, none on a brown
  dwarf);
- `streak`: its lens flare's anamorphic streak (long on a hot, bright star, barely any on a dim one);
- `style` 2: a black hole.

A key added to `StarLook.KEYS` goes at its end, so a seed draws the same values for the keys before it.

`SolarSystemVisualizer` writes the look into the star's materials (`PlanetMaterials.star`, `starGas`): its
surface (`Star`), a `StarCorona` shell for what stands over its limb, added to what is behind it, and for a
star with gas round it a `StarGas` shell `halo` of its radii, drawn over what is behind it. All shells face
inward, so one layer draws from outside or from within.

**Its surface** (`material/star.glsl`, `include/star_surface`) is worked out as temperatures, and its light
follows from them by Planck's law. So a spot or a lane is darker and redder by the right amount: strongly
on a red dwarf, hardly on a blue star. The limb darkens the same way, as the eye sees higher, cooler layers at a
slant. A star hotter than about 10000 K has no convection cells, as its outer layers don't boil. Its brightness
as a whole follows its temperature on a log scale, so a red dwarf glows dimmer and a blue star brighter without
either leaving the picture's range.

**The gas round special stars** (`gen/star_gas`, `include/star_gas`, `material/stargas.glsl`) is a volume baked
once from the star's seed, over a few frames (`StarGasVolumes`), holding its light, its colour and the dust in it.
The shell marches it, and adds what moves on top: the rings, wisps and jets of a pulsar's wind, a young
star's disc and jets, the light of a magnetar's bursts running out through its ring. It fades in once it is
baked. How finely it is marched follows the volumetric quality.

**A black hole** has no surface of its own: its `BlackHole` shell (`material/blackhole.glsl`) bends each ray
round it (a Schwarzschild orbit, stepped), shows the sky it bends, black where a ray falls in, and its thin
disc as the rays cross it, its far side bent over the top and under the bottom. The disc is hottest a little
outside its inner edge. The brightening of its side coming toward the eye is held back to a tenth, so both
sides show. One in five is fed fast enough to throw out two thin, knotted jets along its axis, as a quasar
does.

## Up close

The disc is drawn at its HDR brightness: its middle past the tone curve's white, so it burns white
and blooms, its darkened limb back in its colour, with the lens flare's veiling glare spreading over the
frame as it grows. As it fills the view (its angular radius from about 6° to 30°) the exposure adapts to
it, as an eye does (`RenderCoreSystem:adaptToStar`, asked for by `LensFlareSystem:drawStar`, by its
disc's luminance): everything in the frame darkens and its disc's colour, granules and spots show
under the glare; the exposure eases back once the star no longer fills the view. With the auto exposure on
(`ExposureManager`, see `doc/engine/renderer.md`) the meter does this instead: the disc's brightest share caps the
exposure. The meter would also bring a brown dwarf's faint disc up to any star's brightness, and the sky with it:
`ExposureManager:holdBrightening` keeps the exposure down as one fills the view, so it looks as dim as it is. The
space haze's glow
lies over the disc as over everything, but the haze does not hide the disc: the star is the light it
glows with. Its granules, the bright network between them and the filaments of its spots' penumbrae each fade
in once they span a few pixels (`include/planet_detail`'s `detailFade`), from integer hashes, so nothing
tiles, repeats or shimmers.

Its shell (`material/starcorona.glsl`) holds what stands over the limb, all fixed to the star, so it
stays put as the eye moves round it:
- the corona, starlight scattered along its field's lines: helmets over its middle latitudes, plumes over
  its poles;
- the chromosphere, a thin rim (hydrogen's red line) fringed with jets;
- prominences, cool gas hung in its field as arches and curtains of fine threads. Each hangs in a plane of
  its own, which the eye's ray crosses once;
- a swollen star's outer layers and the dust in front of them.

Each is found along the ray analytically, without a march.

What is finer than a pixel is widened and dimmed in step, so it fades out rather than flickers.

## Lens flare

`LensFlareSystem:drawStar` gives each star of the system its own flare, from its look and its light at
the camera:
- its colour is its black body's; the anamorphic streak's is mixed toward the lens coating's blue, more
  for a longer streak;
- its strength grows with its flux at the camera (L / d² in solar constants: about 0.45 at the Sun's
  light at 1 AU, 0.3 more for each tenfold flux) and with its disc's apparent size;
- the streak's length and brightness follow the look's `streak` and the strength, the starburst round it the
  look's `spikes`, the ghosts and the arc across from it the strength;
- a star's bursts (a magnetar's, a young star's) brighten it in step with its surface's;
- as its disc grows, veiling glare spreads over the frame; once the exposure adapts to a disc filling the
  view, the glare and the flare ease.

The lens is an anamorphic one (`filter/lensflare`): it squeezes the picture sideways onto the film, and it is
stretched out again to be shown. So the ghosts, pictures of its iris, are tall ovals, their rims brighter and split
into colours, and the starburst is wider than it is tall. The streak starts at the disc's edge, so a large disc hides
none of it, and stays bright wherever the star stands in the frame, while the rest eases toward the frame's edge.

A brown dwarf, dim and with no spikes, barely flares; a white dwarf or a neutron star is a sharp point
of spikes once near. A planet or a moon in front of the star hides the share of its disc it covers (two
flat circles' overlap), so its flare fades as the limb crosses it; a star smaller than a few pixels is
taken as that large, so the fade still takes a few pixels. Low over a world with clouds, those before the star and the
ground hide it too (`PlanetClouds.screen`).

Everything else hides it by the scene's depth: hulls (the player's own too), stations, rocks and gates. The flare's
vertex stage reads 64 points over the star's disc (at least three texels in radius) from the depth of the frame just
drawn, in the view before any lens projection, with no readback; a point is covered where something stands nearer than
the star's surface, and one off the screen counts as open. The share shown is the smaller of this and the planets' and
moons' exact cover, and the veiling glare follows it. An explosion's flash is hidden the same way, but not by what lies
within its own size.

A star that is no entity of the scene gets its flare from its look alone (`LensFlareSystem:drawStarAt`): the one of the
next system, seen through a wormhole (`LaneScene:drawFlare`). `StarLook.expected` draws that look from the star's type
before its system is built.

## Heat

Close to a star its light burns (`StarHeatSystem`, `Config.game.starHeat`). The flux, L / d² in solar
constants (the Sun's light at 1 AU), is measured against two thresholds, each the larger of a flux of
its own and a share per luminosity. A bright star's thresholds rise with it, so its planets' orbits
(from 0.2 AU, where the flux is 25 L) stay cool:
- from the warning's threshold on, the HUD warns: `HudFeeds.heat` holds the player's ship's heat, and
  the `heat` event happens while it lasts. The `heat-warning` element shows how near the flux is to the
  damage's threshold, then what burns;
- past the damage's threshold, every ship with a body takes damage a second in proportion to how far
  past the threshold the flux is, up to a cap: its shield first, its recharge held while it burns, then
  its hull.

Ships are checked a few times a second, each check dealing the damage of the time since the last. Each
star carries a cost zone of the warning's radius, so navigation plans round its heat. The autopilot,
given a star as its target, stops outside that radius ([navigation](nav/navigation.md#the-players-autopilot)).

For a Sun-like star the warning starts at about 0.09 AU (20 of its radii) and the damage at about 0.07
AU (15 radii). Past four suns' luminosity both lie at 0.18 and 0.14 AU at every luminosity. A large cool
giant may reach past those radii, so its heat only warns, or does nothing, until a ship nears its
surface.

## Colour

`Shared/Rendering/Blackbody` gives a black body's colour by its temperature (the Planckian locus,
linear sRGB, brightest channel 1; below 1667 K dimmer and deeper red). The same colour:
- tints the disc and the corona;
- is the light the star casts (`CelestialLightingSystem`), made up halfway toward full brightness
  as an eye adapts, which planets, rings and air are lit by. It is one light for all in view, as bright as it is
  where the camera is: past where it is an Earth's it dims a little as the camera flies out
  (`Config.render.spaceLight.starDimming`), to two thirds in the outermost orbits. A far world seen from near the
  star is so lit in full;
- marks the star on the galaxy and system maps and in the target panel (`StarTypes.colorOf`; a
  magnetar and a black hole have a colour of their own, as they show).

## Names

`Config/UI/StarTypes` names each type and orders them in legends. A main-sequence star's name
carries its class and a subclass by its temperature ("G2 yellow dwarf", "M6 red dwarf"); the
others by their type ("Red giant"). The system map, its info panel and the jump card use it.

## Checks

`Constructs/StarHeatTest` holds the player's ship beyond the warning's radius (no warning, no damage),
between the radii (the warning, no damage) and near the star (damage at the configured rate, the
shield first). It then flies the ship at the star and checks that the warning comes first, and that
the star carries its cost zone. The planet gallery's `approach` view shows a star at the game's scale
with its flare from four distances. Its `occlusion` view shows a planet's limb crossing a star. Both
are in its star tour (`LTHEORY_PLANET_TOUR_VIEWS=stars`).

`RulesetValidator` checks every star type a ruleset draws has a body with its temperature, radius
and mass rules and a look, and `validateAll` that every type is drawn by some ruleset.
`Gen/StarTypesTest` checks the rules by age and region, the bodies, the colours, the names, the
generated stars and that a galaxy's systems are built with the first star the galaxy knows of
them. The planet gallery (`Testbeds/PlanetGallery`, numpad 2) shows every type side by side and
each close up, at several seeds (`LTHEORY_STAR_SEEDS`) and without what the lens lays over them.
