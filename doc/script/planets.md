# Planets and moons: types, bodies and looks

A planet's or a moon's type, its body and its look all come from the rulesets (`script/Config/Gen/Rulesets`),
drawn by `RuleEvaluator` with the planet's generation context. No code path picks a type or a
colour, so a ruleset alone can retune a type or add one.

## Types

`Enums.Gen.PlanetTypes` lists the types:

| Type | What it is |
|---|---|
| Terran | rare: green and brown land, blue sea, white clouds |
| Ocean | nearly all water, scattered islands, thick clouds |
| Rocky | mixed terrain, seas when it is warm enough, ice caps when it is cold |
| Desert | dunes, dry basins and dust, no sea, thin dusty air |
| Barren | airless grey rock, cratered |
| Lava | close to its star: scorched crust; rivers, lakes and seas of lava; fissures; erupting, smoking volcanoes |
| Toxic | a thick yellow-brown cloud deck hides the surface |
| Icy | white and blue ice crossed by reddish cracks |
| Ice giant | blue-green, faint bands |
| Gas giant | belts and zones, storms, no surface |

**Which type a planet is.** The ruleset's `planets.aspects.type` rule chooses it. The standard
rulesets weigh the types by the starlight the planet gets (`insolation`, Earth's 1), a `Context`
condition on the luminosity over the orbit's radius squared:
- scorched (4 and more): lava, barren, desert and toxic worlds;
- hot: toxic, desert and rocky worlds;
- temperate (0.35 to 1.6): rocky, desert and ocean worlds, sometimes a Terran one;
- past the frost line: gas giants, with ice giants and icy worlds;
- the cold outer system: ice giants and icy worlds.

A range's `weights` name every type: `planetWeights` gives the types it does not name none, since
a range's weights replace only the ones they name.

**Showing a type.** `Config/UI/PlanetTypes` holds each type's name and colour on the maps (the
system map's bodies and legend, the map view). It holds presentation only.

## Bodies

Each type's body is a table of rules: `planets.bodies[type]` in the ruleset, else the shared
`Config/Gen/Rulesets/Shared/PlanetBodies`. `UniverseManager` draws them with the planet's RNG:

| Rule | What it gives |
|---|---|
| `size` | Earth radii |
| `density` | kg/m³; with the size, its gravity |
| `albedo` | its equilibrium temperature, from the star's light at its orbit, and the starlight a [sensor](sensors.md#natural-bodies) sees it reflect |
| `day` | hours; its size and orbit stretch it |
| `magnetic`, `atmosphere` | chances |
| `tilt` | degrees: its axis's tilt from its orbit's |
| `pressure`, `greenhouse` | its air's: bar at its surface, and its infrared optical depth |

- A ruleset's own `planets.aspects.atmosphere` decides the atmosphere for every type, if it has
  one.
- Close in, a small world loses its air.

The temperature is the body's equilibrium temperature, with no greenhouse warming: Earth's is
about 255 K.

The climate rules (`tilt`, `pressure` and `greenhouse`) are drawn with an RNG of their own, and
give every planet with a surface its climate: its temperatures by latitude through its year, its
ice line and its liquid water ([climate.md](climate.md)).

**Names.** A galaxy system's bodies are named after it as they are made (`BodyNames`): its star
the system's name ("Bropo"; "Bropo A", "Bropo B" with more stars), its planets the system's with
their number by orbit, nearest the star first ("Bropo I", "Bropo II"), and a planet's moons the
planet's with a letter ("Bropo I a"). Worlds people would live on often have a
name of their own instead (`BodyNames.own`; how often by type is `StandardNames.worlds`), kept with the galaxy. A
system without a name (a scenario's own) leaves its bodies unnamed, and the UI labels them by their kind.

## Looks

A body's `look` rules (`PlanetLook.draw`) give its look. They are drawn with an RNG of the planet's
own, so changing a look's rules moves nothing else in the system. The context holds the planet's
type, size and temperature, so a rule can ask for them: a rocky world's seas and ice caps follow
its temperature.

| Value | What it is |
|---|---|
| `style` | 0 terrain (a surface seen through its air); 1 bands (a giant's belts); 2 deck (a cloud deck) |
| `palette` | low, high and peak colours (lowlands, highlands, peaks; belts, zones, storms; the deck's shades) |
| `ocean`, `oceanColor` | the share of the surface under the sea (of lava on a lava world), and the deep sea's colour |
| `ice` | how far the polar caps reach (snow on high ground with them, on a world with seas) |
| `cracks` | lines across an icy crust |
| `lava`, `lavaHeat` | how much of a cracked crust's lava shows, and its hottest lava's temperature (K) |
| `volcanoes` | the share of its eight volcano sites that are active (0 none) |
| `clouds`, `cloudColor` | cloud cover, and the clouds' colour |
| `airMass` | what its air is made of (grams a mole, 29 without it): how high it reaches |
| `air`, `sky`, `haze` | its air's thickness, its Rayleigh scattering by colour (Earth's 1, 1, 1), its dust |
| `relief`, `craters` | the terrain's shading depth, and how cratered it is |
| `dunes` | its sand's supply (0 none): sand seas on its low ground, their dunes from scattered crescents to ridges |
| `lowlands` | continents worn to low plains (Terran, Ocean 1; Rocky 1, below 250 K 0.3; Desert 0.4; others 0) |
| `bands`, `storms` | a giant's belts, and its storms |
| `rocks`, `rocksRough` | the share of its ground under loose rocks, on open plains and on its roughest ground |
| `beds`, `pebbles` | how far its bare rock shows its beds, and the share of its bare plains pebbles pave |
| `rainy`, `dusty`, `misty` | how often it rains, blows dust and lies under mist, against the usual (1) |
| `plants` | how much of its ground plants cover where it is warm and wet enough (Terran, Ocean: 1) |

A world without air draws its look without sky, haze, clouds or dunes (`PlanetLook.withoutAir`).

A world's climate map ([climate.md](climate.md), Readers) shades its look where it has one:

- on a world with plants, its palette is its plant-covered ground, and its palette's `dry` colour its
  bare ground where its climate is too dry or too cold for plants;
- on a world with seas, its climate's ice and snow take the place of its `ice` caps; on one without, its lakes and
  rivers freeze by its climate, and its caps stay;
- its clouds gather where it rains.

Colours are albedos: real reflectances (basalt, regolith, iron-oxide dust, water ice, ammonia
and sulphuric-acid clouds), low in saturation. The colour cast comes from the atmosphere's
scattering and the star's light, and the contrast from the lighting: the terminator, the limb,
the slopes and their shadows.

From within, the air hides what lies behind it (`material/atmosphere`): the nebula gets through by
`exp(-light overhead / kSkyGlare - kBackdropVeil * depth² overhead)` on top of the air's extinction, and each
direction's own light lies over it. A day sky hides it. At dusk the air's own light carries the sky, deep blue
overhead and the sunset's orange low toward the star in a blue air, and the nebula is veiled twice as far. By
night the air's thickness still veils the nebula to a faint even glow, and the air scatters some of its light,
so the sky meets the ground at about its darkness. A thin air (a fifth of an Earth's) takes about a tenth; none,
nothing. The stars are points: they are drawn brighter by what the veil takes (`Backdrop.starGain`), so only the
air along the ray dims them. From sunset the nebula's light on ships and rocks is veiled with it, and the
exposure holds back its brightening, in part from sunset and in full once the sun is well under
(`PlanetTerrainSystem`, `PlanetLook.backdropVeil`); a night keeps the lift space has. Moons, the sun and ships
are told from the sky by the scene's depth.

The look lives on the planet (`CelestialComponents.Gen.Planet`). `SolarSystemVisualizer` bakes
it and writes it into the materials (`PlanetMaterials.planet`); the map's planetshine reads its
albedo (`PlanetLook.albedo`).

## Moons

Moons are drawn as planets are, with looks of their own. Their types (`Enums.Gen.MoonTypes`):

| Type | What it is |
|---|---|
| Rocky | grey and cratered, dark basalt basins (maria), bright ray craters |
| Icy | a bright crust of ice crossed by cracks, few craters |
| Volcanic | sulphur plains, glowing cracks and active volcanoes: its giant's tides heat it |
| Hazy | an orange haze hides its surface |
| Captured | a small, dark, lumpy rock its planet caught |

The ruleset's `moons.aspects.type` rule chooses the type by its planet's (a `PlanetType`
condition):
- giants hold icy, volcanic and hazy moons;
- small worlds hold rocky ones;
- any planet may have caught a small rock.

Each type's body is `moons.bodies[type]`, else the shared `Config/Gen/Rulesets/Shared/MoonBodies`:
- its `size` (by its planet's, `planetSize`), `density` and `atmosphere`;
- its look, a planet's look values plus three of its own:
  - `maria`: broad, smooth basins of dark basalt, which hold only small, young craters;
  - `rays`: bright streaks round young craters;
  - `lumpy`: how far its shape is from a sphere.

A lumpy moon's mesh is its own (`Primitive.LumpySphere`, by its seed): stretched and pushed in and
out by a few broad bumps, and it collides with a coarser one's convex hull. `Config/UI/PlanetTypes` holds the
moon types' names and colours on the maps as well.

## The surface: baked once, shaded per pixel

`gen/planet` bakes the surface into the planet's cube map, in two sizes (`PlanetSurfaceMaps`): a small one, 256
texels a side, when the planet is drawn, and its full one, at the Texture Quality setting's size, while it is large on
screen. The full one is drawn a few rows a frame, without waiting for the GPU, and swapped in when it is done; well
below that size on screen the planet goes back to its small one. So a system holds one or two full maps, not one a
body. A start draws the full maps its first view wants before it is shown. The shaders read the map's size from it,
and only they read it: the terrain, the climate and the seas come from the look.

Each texel holds:
- **x**, for terrain: the height, 0.5 at the sea's level.
  - Continents are a domain-warped field, with broad basins and steep shelves.
  - Mountain belts run along the boundaries of low-frequency plates, on land only (`planetBelt`): chains side by
    side, each a few hundred kilometres long, in a belt that swells, narrows and ends along its length, with a lower
    range that leaves it and joins it again. Bodies much smaller than Mars have none.
  - Craters come at two scales: a bowl and a raised rim, each of its own size.
- **x**, for the other styles: a band's place in its belt, or the deck's swirl.
- **y**: the terrain's variation, a giant's storms (a great spot and small ovals), or the deck's
  finer swirl.
- **z**: the cloud field: weather systems times their billows, more cloud at the equator and the
  sixtieth parallels, less at the thirtieth. For a body with ray craters (and so no clouds), the rays.
- **w**: on a world with drainage, the share of the texel under its lakes and
  rivers, just over 0 along a dry bed and below 0 on a playa. On a world with lava, the signed distance (hundredths of
  a radian) to its molten lava, below 0 within it (`lavaPlace` and
  `lavaSea`, in `include/lava_field`):
  - volcanic provinces lie between old, quiet crust: more of them the more lava shows;
  - in them fissures open along the zero lines of a warped noise, each to its own width, winding and tapering out,
    smaller ones branching off to one side of each; elsewhere the crust pulled apart in thin arcs side by side;
  - its drainage's rivers and lakes hold lava as well (`channelLava`, in `include/planet_channels`);
  - calderas a few tens to a few hundred kilometres wide (on an Earth) hold lakes, as Io's paterae do, and a few of the
    larger ones erupt (`lavaEruption`);
  - seas of lava fill the lowest ground (`ocean`), as water does on other worlds, their shores its own;
  - each active volcano (`include/volcano`) raises a shield in the height, with a lava lake in its
    caldera and flows winding down its flanks.
  A distance, not a mask: the material finds the lava's edge between texels. Close up, where a
  texel spans several pixels, it evaluates the same field again at each pixel near the lava, so
  cracks narrower than a texel stay sharp as well.
  The lava is part of the ground (`lavaGround`, the last step of `planetHeight`), so the terrain's mesh, what lands on
  it and the rocks all find it: seas and caldera lakes lie level, a lake a little under the lowest ground round
  it with walls down to it, and a flow runs smooth in its bed. `PlanetLook.water` is the sea's share that is
  water, for the climate and the weather: none here.

### One height function

A terrain world's height is one function, `planetHeight` in `include/planet_height`, used by
everything that needs the ground:
- `planetBaseHeight` is the terrain the bake stores: continents, mountain chains, craters, maria and
  volcanoes' shields. The bake (`gen/planet`) calls it and nothing finer. Its noise is laid out from
  a precise point (below), so the terrain holds its shape however close it is drawn.
- `planetDetail` adds what is finer than the map: ridged octaves, and small craters at several
  scales. Each octave keeps 0.6 of the last's height at about twice its frequency, so slopes steepen
  toward the smaller scales as eroded land's do: hills on the plains, crags in the mountains. Below a
  couple of hundred metres the octaves fall off faster (soil and scree smooth the ground). Its relief
  grows with the ground's height and varies by region, plains beside broken country (mountains are broken
  wherever they stand); it is 0 on the sea floor. Each octave averages 0, so the detail roughens the ground
  without lifting it, and fading it in or out leaves the ground's mean where it was. Each octave fades
  out where it is finer than the given footprint (the size, in radians, of what one sample covers),
  so a sample taken from afar sees only the map's terrain and nothing aliases.
- `planetHeight` is their sum.

Worn continents (`lowlands` 1) stand as Earth's land does (ETOPO1, Eakins & Sharman 2012: median ~420 m,
mean ~800 m; ETOPO5: about 73% of land below 1 km, 89% below 2 km, 99% below 4 km): most of it low near
the coasts, uplands rising slowly inland, a plateau raised behind each young mountain belt and a thin tail
of summits. Unworn ones keep their continents' full relief, as cratered and airless worlds do. The test
`Gen/PlanetHypsometryTest` reads whole worlds of each type back and checks their land's percentiles.

The CPU reads the same function through the GPU (`PlanetHeight`, in `Modules/CelestialObjects`):
`gen/planet_height` draws a patch of one cube face, a rectangle of the face's uv at a size and
footprint of its own, into a texture, and `PlanetHeight.request` / `poll` read it back a few frames
later without stalling a frame (`readNow` waits, for tests and tools). Each texel holds the height
with its detail, the map's height and the variation. So colliders, landing and the terrain's mesh all
stand on the ground the shading shows. `PlanetHeight.altitude` turns a height into a distance over the
sphere in the planet's radii, at the same scale the shading's slopes use.

### Ships and the ground

A terrain body's collider is its sphere, but ships don't collide with it (`NearbyBodies.GROUND_GROUP`).
`GroundContactSystem` holds them instead, after each physics step: it reads the ground under a ship and
ahead of it as small tiles of the terrain's own heights (`PlanetGround`, `PlanetTerrain.requestGround`),
keeps the ship over it and takes away the part of its velocity that runs into the slope, so it slides.
Under seas the ground is the water's surface. A ship whose ground is not yet read comes no lower, and one
found under the ground rises to it a little at a time. Gas giants and lumpy moons keep their colliders.
Only ships near a body are looked at. Routes and stand-offs keep 1.5 radii out, above any mountain.
Rays (shots, beams, sensors, aiming) see the sphere, but one from or to a low valley under it passes that
body's sphere and is stopped by one under all its ground (`GroundSpheres`).

A unit direction in 32-bit floats resolves about 6e-8 radians, under a metre on an Earth-sized
world, and the noise scales it up, so its rounding would show as steps in the ground. A
`PlanetPoint` holds a direction as two parts instead: `hi`, rounded to 12 significant bits, and
`lo`, the small rest. A noise lattice's cell and the place within it (`planetLattice`,
`planetLatticeAt`) come from `hi` times the frequency's top bits, which is exact, plus small terms.
The terrain's patches build their points from their centre and a small offset from it, so the
ground is precise to well under a centimetre. The detail stops at `kPlanetDetailMaxFreq`, about
3 m on an Earth-sized world: finer ground is for the materials and scatter drawn on it.

### Drainage

Where a world's rain runs is not local: a river's size depends on everything upstream of it, so no function
of one point can say it. `PlanetDrainage` (in `Modules/CelestialObjects`) solves it once per world over a cube
of coarse cells (256 a face's side, ~39 km on an Earth), from the heights `PlanetHeight` reads back at their
centres:
- A flood from the sea's coasts, or on a world without seas from its lowest cell, finds the ground's hollows
  and the way out of each (Priority-Flood, Barnes, Lehman & Mulla 2014).
- The hollows that hold no lake are breached: the way out is cut down to the hollow's lowest cell (Lindsay 2016),
  as rivers cut through the ridges in their way, where that takes no more than a valley's greatest depth. What is
  left is filled to its spill point, with a tiny slope over the filled ground so that flats drain too.
- A hollow too deep for that keeps its own drainage, as Earth's closed basins do: its rivers run down its own ground
  into a small lake or a salt flat at its lowest cells. So no river stands on a dike over the ground beside it.
- Each cell flows to its steepest neighbour of eight over the filled ground, across the cube's edges as on a
  face, each way's slope lessened by chance (always the same for a cell). By slope alone, rivers on a plain run
  side by side in straight lines and never meet (Fairfield & Leymarie 1991). The flood's order puts every cell
  after the one it flows to, so each cell's drainage area and discharge are summed in one pass back through it.
- A depression filled deeper than ~130 m (on an Earth) over three cells or more holds a lake, on a world with
  seas the steepest of them up to 2.5 % of its land (Earth's lakes cover 1.8 %, Messager et al. 2016); the
  rivers have cut their way out of the others. A lake's catchment's runoff meets its surface's evaporation. An
  open lake fills to its spill point and passes on what it does not evaporate. A closed (endorheic) lake stands
  over its lowest ground where the two balance and passes on nothing; the flat floor just above its water is a
  playa or salt flat. A world without seas ends in a closed lake round its lowest cell.
- Closed lakes' water is where a next pass of the flood ends, so their basins drain over the ground into them
  rather than across a fill to a spill point the water never reaches; a lake that then fills opens again and
  stays open. The passes go on until no lake closes or opens.

Rain comes from the look's `rain` (runoff at the wettest latitudes, m a year) and `evaporation` (a lake's net
loss, m a year), laid out by latitude as Earth's circulation lays them: wet at the equator and at the
mid-latitudes' storm tracks, dry under the subtropics' sinking air and at the cold poles, varied by a smooth
field from the seed. A climate's precipitation can be given in their place. Terran, Ocean and temperate Rocky
worlds rain enough for rivers that run and lakes that overflow; Desert and cold Rocky worlds rain little, so
their beds are mostly dry and their basins closed; Barren and Icy worlds have no rain and no drainage.

A lava world drains lava. Its springs stand in for rain (`PlanetDrainage.springs`): its active ground pours it out, by
the cube of its activity (`LavaPlace.activity`, which the heights are read with), and it runs downhill, joins, gathers
in lakes and reaches the seas by the same solve, skinning over on the way (`evaporation`). Its rivers are some five
times as wide as water's for their flow, and the smallest run on out of sight under their own crust.

The rivers carve their valleys. A few implicit steps of stream-power incision (Braun & Willett 2013) cut each
channel's bed toward the cell it flows to, faster the larger the area draining through it, never below a fall that
eases with that area (Flint's law). Nothing lifts the ground back up, so a big river's cut would reach the whole
height above its sea: a valley takes at most half the relief round it (its ground's span over the cells two out),
so lowland rivers stay shallow and gorges stay in high ground, up to ~1.3 km on an Earth. The look's
`erodibility` scales the cutting (soft desert ground cuts deeper). Beds fall down every channel: one in the
little a breach leaves of a hollow is raised to the next, the ground sloping down from it, and each stands at
least its channel's gentlest fall above the next, so a big river's bed climbs inland from its mouth, but never
above the filled ground, so none runs on a dike. On a world with seas no valley cuts its land below them.

A valley is as wide as its river's drainage area's square root (hydraulic geometry: width grows with discharge to the
power 0.5), ~250 m across a small channel's half on an Earth, and wider where it is deep, its walls standing at most
0.4 rise over run. On flat land (little relief round the channel, the sea's floor counted at its level) it is up to
four times as wide, its walls at most 0.12 steep: room for the whole belt of its river's bends. Every reader of the
terrain's height carves the same valleys from a texture of the map's channels (`PlanetChannelMap`,
include/planet_channels): the far body's bake, the terrain's patches and the CPU's readback, so colliders, cities and
the far body see the same ground. A point looks for channels in the cells round it, each channel the segment from its
cell's centre to the next's (as Génevaux et al. 2013's river primitives: a skeleton and a profile across it). Within a
valley's half-width the ground is replaced by its profile: a flat floor on the bed and walls rising to the ground as
it stands, never above it, so the valley ends where its walls meet the ground, with no seam at the cells' or faces'
edges. Its sides run out in spurs and in again in bays by noise, and its width and its flatness go over from one
cell's to the next's. The floor is a floodplain, a fifth of a narrow valley and two fifths of a wide one: the ground's
finer detail fades out across it and up the foot of its walls, as sediment buries it, so a trunk river's valley reads
from the air as a flat band between rough slopes, and a floor near its sea's level never dips under it. A wide floor
away from its river keeps some of the ground's own relief. Toward the sea a floor slopes down to the coast and ends
there, at bays on its way too, but by the river itself, whose estuary runs on into the sea. The channels bend between
the cells' centres by noise, long bends and shorter ones, so rivers meander instead of running the grid's eight ways,
and still pass through every centre the map was solved at. The map is solved from the ground as it stands, before its
valleys.

Water fills what the map says holds it. A second half of the map's texture keeps, a cell, its lake's level, the level
its floor reaches where it dries, and the half-widths of its river and of the bed its floods sweep:
- **Lakes.** A lake's water stands at its one level wherever the ground, detail and all, is below it, so its shore is
  the ground's own, with bays and islands. The map knows a lake by its coarse cells alone, whose ground it only just
  covers, so its floor sinks from the shore inward: a lake is one body with a ragged shore, and only its highest hills
  stand out of it as islands. A fifth of a cell out from its cells a low rim holds the ground over the water, open
  where a river's valley passes, and between two lakes at different levels the ground stands over the higher one. No
  valley is carved under a lake: a river's lays its floor out just over the water by the shore, its even floor giving
  way to the ground's own relief, which holds the lake's bays and islands, and the river narrows away there. Where a
  closed lake dries, the ground just above its water flattens into a pale playa.
- **Bumps finer than the mesh.** The pixel adds the ground's relief that a patch's vertices are too far apart for. A
  valley's even floor (`channelEven`) and a playa bury that part too, so patches of every spacing look alike there.
- **Rivers.** A river is as wide as its discharge makes it, 7.2 m times its square root in cubic metres a second
  (Andreadis et al. 2013's bankfull width), at most a tenth of its valley. It meanders within its valley's floor
  (`channelMeander`): a round bend every thirteen of its widths, turning on two widths at its tightest, and long
  swings of five such, their belt up to 16 widths across (Williams 1986), each reach's bends wider or tighter by
  chance; a narrow valley leaves it little room and it runs nearly straight. The bends lie along the channel's line,
  so a river never breaks off or crosses itself; noise at six lengths frays its banks. Dry country's own channels are
  sandy beds as wide as their floods; a river from wetter ground runs on through it with the water it brings. The
  bed's edge is ragged, bare in the middle and grown over by its rim; the ground beside running water is damp, darker,
  and carries plants even in a desert, where the summers are warm enough.
- **Close up and far off.** On the terrain's mesh a pixel looks for the river itself where the far body's map has
  one within a few texels, and a river thinner than a pixel takes its share of it, so none flickers or vanishes. It
  first notes which of the nine cells round it have a valley there, then works out those one after another
  (`planetRiver`): a GPU shades pixels in step, and pixels that find theirs in different cells would each wait for
  all the others'. A patch fine enough to hold a river's banks also cuts its bed and sets its surface a little below
  the floor. The far body's map keeps each texel's share of water (**w**, on a world with drainage).
- Inland water is shaded as the sea is, by its depth: rivers a little silty, lakes clear, both frozen where their own
  climate is below 0 °C at the season, on worlds without a sea as well (without a climate map, under the `ice` caps
  alone); the ground beside them is then neither wet nor dark. Their ice (`floatingIce`) is clear and dark in some
  places and white with bubbles in others, crossed by the pale ridges of refrozen cracks; snow lies over it whole
  where much falls, and on a dry world in a few drifts strung out along the wind. What of it lies bare mirrors the sky
  and its star, stiller than water does. No rock and no grass stands in it. The sea's ice (`packIce`) is white even
  where no snow lies on it, and lies in plates and floes with sharp edges, leads of open water between them that close
  up as it freezes; from afar they run together into one calm tone.

A world's map is solved when it is first materialized, before its surface is baked, so its valleys never pop
in (`PlanetDrainage.prepare`): in a load, a slice of each frame as the bake's, the frames going on. Its texture is
kept in memory by look and solved again on the next load, never saved; the map itself, tens of megabytes of
arrays, goes once the texture is made (`mapOf` is for tests and tools that read its cells), and the grid of cells
the maps are solved on goes with the system (`forgetGrids`). `request` and `update` run it a slice at a time, `solve`
at once for tests and tools. `LTHEORY_DRAINAGE=0` turns drainage off: no world is carved.

## The terrain: the ground as geometry

Close to a terrain world (`PlanetLook.Styles.Terrain`), the ground is drawn as a mesh
(`PlanetTerrain`, run by `PlanetTerrainSystem`), not as the sphere's shading. The system switches
it on when the planet's disk grows past a few hundred pixels on screen, and back off a little below
that, so it does not flicker at the edge. While it shows, the sphere's own surface mesh is hidden.
Its air, clouds and shading stay the same material's.

- **Patches.** Each cube face is a quadtree of square patches, each a grid of 64 x 64 quads
  (CDLOD). A patch splits where it would be drawn with more than about seven pixels a quad, or
  where the eye is closer than a few patch sizes. A patch behind the horizon or outside the view
  is not drawn and its children not made. The patches in view are drawn nearest first.
- **Seen, then shaded.** The patches are drawn before the scene with no more than which patch each pixel shows and how
  far off it is (`PlanetTerrain.see`, `material/planet_terrain_seen`). `material/planet_terrain` then shades the ground
  over the whole view: a pixel's place is its ray's at that distance, and its patch's values lie in
  a texture, a row a patch. Shaded as they are drawn, triangles about a pixel large run the ground's shader several
  times a pixel, as a GPU shades two by two pixels for every triangle that touches one of them.
- **A quarter a frame.** The ground's shading is most of what a planet that fills the view costs, so a frame shades
  one pixel of every two by two, each of the four in turn (`PlanetTerrain:shade`, before the scene).
  `material/planet_terrain_kept` puts the whole picture together: the pixels shaded now, and the others from the last
  picture, where the same place was (found by its distance and the last view). A view that stands still shows after four
  frames exactly what shading every pixel would. A place that was not in the last picture (it lay behind a hill or
  outside the view) takes the mean of the pixels shaded round it until its own turn, within three frames, and while the
  view moves a pixel kept stays within the light of those round it. When the view
  cuts (the first frame, a new size, a turn or a move too large to follow: `isCut`), all four turns are shaded at once.
  `material/planet_terrain_shown` then copies the picture into the scene with its depth, which rocks, grass and trees
  are drawn after and against.
- **From afar.** Where a pixel spans hundreds of metres and the eye is above the clouds' weather
  (`PlanetTerrain:isAfar`), a second program shades the ground: `material/planet_terrain_afar`, the same code
  (`include/planet_terrain_shade`, `planet_surface`) without what a pixel there cannot show: rocks, trees and their
  shade, the marks of the ground, waves, rain and mist. Those have faded out before the height it takes over at, so
  no change shows there. A branch would not spare all of it, since a GPU keeps registers for the code it skips as
  well. The air is marched in fewer steps, noise finer than a pixel is left out of the rivers' valleys, and so are
  rivers under a fiftieth of a pixel. Where a pixel spans kilometres, a frame shades an eighth of them: every other
  square of the quarter's, as on a chessboard, so a still view is whole after eight frames. They are drawn side by
  side, since a GPU shades pixels in groups and pixels left out within one save nothing. The patches of such a view
  are kept from frame to frame until the eye has moved by a thousandth of its height or turned by a few degrees
  (`keptView`).
- **Coarser grids.** A patch is drawn with every fourth or every second vertex of its grid where that moves its
  ground by less than about a pixel (`PlanetTerrain.errorPx`). Seen at a low angle, quads a few pixels wide are
  a fraction of a pixel high, and triangles that small cost more than they show. How far off each
  coarser grid lies at most is found with the tile's altitudes (`gen/terrain_range`). Only the shape depends on the
  grid: the slope, the hollows, the water's depth and the sky seen are read from the tile by the pixel
  (`include/terrain_slope`).
- **Tiles.** Each patch's ground is made on the GPU (`gen/terrain_patch`) into a tile of an atlas
  shared by every planet. A texel holds the ground's altitude and how far it moves to the parent's
  ground. A tile holds the patch's grid with a border of two texels, so each vertex's normal comes
  from its neighbours, also on the patch's edge. A few tiles are made a frame, the nearest and
  coarsest first. A patch whose tile is not made yet is drawn by its parent. The coarsest levels
  stay made; the others are evicted least recently used first, and never one in use this frame or
  the last.
- **Sky seen.** A tile is made with eight more texels round its border, and `gen/terrain_sky` finds how much
  of the sky each vertex sees past the ground round it: the highest the ground rises along eight directions
  within eight vertices, the planet's curve taken away. A patch takes the share its parent's tile found for
  the ground beyond where that is smaller, so a fine patch sees the large valleys its coarse ones do. The
  share rides in the morph's low 5 bits, and the depth of the water over the vertex in the 11 above them
  (`terrainPack`), which leaves the morph itself to 1 part in 256; what a tile keeps for
  its children lies in a carry texture beside the atlas, read only while tiles are made. `gen/terrain_copy`
  moves the finished tile into the atlas. The ground's sky light and bounce light take it (**Bounce light**
  below): a hollow sees less sky and more of its sunlit sides.
- **Bounds.** Each tile's lowest and highest altitudes are read back a few frames later
  (`gen/terrain_range`). Its bounding sphere and the horizon test come from them, so a valley
  splits no earlier than it needs to and a mountain is not culled while it shows. Until they are
  read, a tile is bounded by its parent's span.
- **Seams.** Where a patch meets a coarser one, its odd vertices move onto the coarser ground over
  the last part of its range (the morph), and its ground's own detail fades out with it. So
  neighbouring levels meet without cracks. A skirt hangs from each patch's edge, so no pixel gap
  shows where two patches round off differently.
- **Precision.** A patch's vertices are offsets from its centre, made in the vertex shader
  (`include/terrain_grid`), and the centre is relative to the eye. No large number is rounded
  anywhere between the ground and the screen.
- **Shading.** The material shades the mesh as it shades the sphere. In place of the map's slope,
  the mesh's normal turns the light. The detail finer than a vertex's spacing turns it per pixel:
  `planetDetailBandD` gives the band between the vertex spacing and the pixel's footprint, with its
  gradient worked out analytically, in one evaluation a pixel. Its octaves stop where a pixel
  would cover them, so the cost stays bounded at any distance.
- **Relief.** The mesh holds a quarter of the relief the far body is shaded with (about 9.5 km
  peaks on an Earth-sized world). The light is turned by the far body's full relief from orbit, so
  the ground's forms read from space, easing to the mesh's own as the eye comes down from about a
  third of the planet's radius over the ground to a fiftieth. The far body and the mesh shade alike
  at any height, so the ground does not jump when the mesh takes over.
  Only the great forms are overstated: those as wide as the surface map's texels at its lowest
  quality (`kBroadForm`) and the craters, and in ranges the finer relief with them. The hills on the
  plains turn the light less from high up than they would by their slopes (`kPlainRelief`). Each octave
  of them is steeper than the last, so what a pixel just shows of them would otherwise cover a plain
  with one even pattern, like leather.
- **Shades.** The map's variation ends a few texels wide. From afar `groundShade` carries it on down to
  the pixel, every octave as strong as the last, each fading as a pixel grows past it. It breaks up the
  edges of snow, plants and maria too, and shows snow of many ages. It eases in with the eye's height
  over the world (`kFarShade`), not with the distance: a view's far ground is the same as that at its feet,
  and none of it changes as the eye flies toward it.
- **Lines on ice.** An icy crust's cracks are found by the pixel (`include/ice_lines`), after Europa's
  lineae: great arcs up to a thousand kilometres long, tapering at their ends, the narrower the more of
  them, with a pair of ridges and darker, reddish ground along them. They swell and thin along their way,
  and the pair closes to one ridge in places.
- **Shores.** Where the mesh is coarse (from about 250 m between vertices), the depth of the water is read
  through the spline that gives the ground's slope (`terrainRise`), so a shore follows the ground's height
  and not the triangles.
- **Pressure.** When the atlas fills, the split distance shrinks a little each frame until it fits,
  and grows back when there is room.
- **Colliders.** Ground for colliders is read back at the level that puts about one vertex every
  four metres under the eye, as soon as that level's patch is in view. It is ready before a ship
  gets there.
- **Shadows.** The patches drawn cast into the star's shadow map (`vertex/terrain_shadow`, the
  terrain's render function's shadow function), and `material/planet_terrain` reads it
  (`include/planet_sun_shadow`). The opaque pass draws before the frame's map is made, so the ground
  reads the last frame's, moved by how far the eye went since. Hills shade the valleys, and ships and
  stations shade the ground.

### The ground close up

Within a few hundred metres, the ground's own material takes over from the far body's palette
(`include/planet_ground`), from the patch's precise point:
- **Layers.** Bare rock where it is steep, sand along the shore, plants below the tree line as much as the
  world's `plants` cover there (by its climate, as the far body's palette has them, and the grass alike),
  soil elsewhere. Their edges are broken up by noise tens of metres across, so the ground is patchy rather
  than banded.
- **Detail.** Octaves from 40 m down to a centimetre give each layer its colour variation and its own
  slope (cracked rock, clods, a tangle of plants, sand ripples). Rock is about as steep in each octave, near 9
  degrees: measured ground's slopes hardly fall with scale (Hurst exponents of 0.5 to 0.95, the Moon's near 0.9 from
  metres to hundreds of metres). Each octave fades out where a pixel covers it. The lattice wraps
  every 65536 cells exactly, so the noise holds its precision at any frequency.
- **Marks.** Over its layers the ground bears what its world does to it (`include/ground_marks`), at the sizes such
  marks have, each where its cause is. So worlds differ by their wind, water, frost, heat and impacts rather than by a
  list of types.
  - *Loose sand* (sand seas, sheets blown between them, shores): ripples 13 cm apart across the wind, but for patches a
    few metres wide without any. Crests fork, end and wander, and their spacing changes from place to place, as real
    ones do. In thin air a second kind lies over them, about 3 m apart, as on Mars (Lapotre et al. 2016): short winding
    crests that rise and die away. In thick air there are larger ones of coarse grain, in patches.
  - *Steep rock*: its beds, by its height, hard ones paler and standing out over soft ones. `beds` sets how clearly: a
    desert's sandstone all of it, a shattered airless crust hardly.
  - *Dry plains*: pebbles, a desert's pavement of them (its stones cover over 65% of such ground: Wood et al. 2005).
    `pebbles` sets the share.
  - *Dried lakes*: salt in polygons 1.7 m across with raised rims (Lasser et al. 2023), mud cracked every 14 cm toward
    their shores.
  - *Ground frozen for good* (a yearly mean under about -4 °C, on a world with water): polygons 12 m across, troughs
    over their wedges of ice.
  - *Airless ground*: craters from 160 m down to under a metre, each doubling of size covering about 3% of the ground
    (the Moon's maria 1.1 to 6.5%, from the counts in Minton et al. 2019), most of them old, shallow and soft. Under
    thin air there are fewer.
  - *A lava world's crust*: cooling cracks 2.6 m apart, and ropes in the lobes that wrinkled as they flowed.
  - *Ice under wind*: blue ice, scoured bare in patches (albedo 0.56 to snow's 0.8), and rippled.

  Cracks and pebbles come from a second baked volume (`GroundNoise.cells`, `gen/ground_cells`): a tiling field of cells,
  each texel the distance to its cell's border and the place from its centre. One filtered read gives a seam's width and
  the slope of the bank beside it, or a pebble's round top. Each mark fades out with the pixel's footprint, and what its
  world has no cause for costs a branch.
- **Snow** has a depth, the same for the ground, the rocks and the grass (`snowPack`, include/planet_climate).
  - On a world with a climate and seas it is a year's account, month by month: what falls below about 1 °C, less 3 mm
    of water a day for each degree over freezing (Shea et al. 2009), the days swinging 2.3 K about their month's mean.
    So it deepens through the winter and lingers in spring, and what no summer melts piles up as an ice sheet. It
    settles from 180 kg a cubic metre in the cold to 320 as it thaws. A climate like Moscow's gets about 0.6 m by
    March, one like Paris's none.
  - From high up a snowed-in country is darker than its snow (`kSnowCountry`), as its hollows, rock and shrubs are
    (0.39 of blue light over snowed-in mixed forest, 0.87 over barren land: Moody et al. 2007), and its
    cover ends in patches: uneven by the ground's
    shades and height, its climate read off its place by noise down to a few tens of kilometres (`climatePlace`).
  - The weather lays new snow on it (`snowFallen`): what its clouds let fall over the last half day, found by turning
    their field back, so the ground stays white after a storm has passed and nothing has to be kept.
  - The share of the ground it hides is tanh(depth / (2.5 z (density / 100)^1.6)) (Niu and Yang 2007), z the ground's
    roughness: 5 mm of sand, 1 cm of soil, 3 of grass, 4 of rock. Close up it lies in the hollows of the ground's
    detail first, so stones and clods stand out of a thin cover. It buries their relief as it deepens and has its own
    drifts instead.
  - Steep ground keeps less of it, by its broad form more than by its bumps: all below 35°, 7% past 60°, where walls
    still hold some (Sommer et al. 2015).
  - New snow is whiter than settled snow, and the ground between its patches is wet where it thaws.
  - Without a climate map it lies on the polar caps and on high ground, lower toward the poles, under a world with `ice`
    and seas. A dry world's ice is its polar caps alone: snow needs water to fall.
- **Light.** The star's light has its black body's colour, on the ground, the rocks, the grass, the air and the clouds
  alike: a red dwarf's worlds lie under orange light and a dim, warm sky. Nebulae light only the night side, faintly.
  Beside the star's light, the sky lights the ground from all it sees of it, blue-tinted
  under an Earth's air (shadowed ground blue). The star's light itself is what the air leaves of it
  on its way down (`sunThroughAir`), so a low sun lights the land red and orange. The sky's light is found for
  the land's mean height (`gen/planet_sky_light`), and the far body's ground is lit, and seen through the air, at
  the height its map gives it: ground two kilometres up lies over most of a dusty world's haze, and looks the same
  before and after the terrain takes over from the far body.
- **Bounce light.** A slope sees the sky over (1 + cos tilt) / 2 of its view and ground over the rest. That
  ground, taken as bright as the slope and lit as level ground, lights it in turn: a shadowed slope is lit by the
  sunlit ground before it, strongly over snow, ice and sand, and an airless world's shadows get it as their only
  light. Under air, the ground and the air trade light: the air sends back its spherical albedo of what the
  ground sends up (`planetAirAlbedo`, about 3% of red to 12% of blue under an Earth's air), so bright ground gets
  more of the sky's light.
- **Grass.** On the finest patches within about 70 m, `gen/terrain_scatter` makes a tile of tufts for
  each, half a metre or so apart: each on the patch's own ground, as tall as the plants layer there
  allows (none on rock, sand or bare patches), tinted as the ground's plants are. `vertex/terrain_grass`
  draws each tuft as a fan of blades that lean, curve and sway in a drifting gust field. Each blade's root
  lies on the ground at its own place, its slope read from the tufts beside its own, a little under it, and
  is slim there. Farther patches draw every second or fourth tuft with wider blades. The tufts such a patch
  lacks sink into the ground just before it changes, one by one as the eye moves, so it stays as full and
  nothing pops. Blades stay at least part of a pixel wide, and the grass thins out with distance into the
  ground's own plants. `material/planet_grass`
  lights them as the ground: the star's light through the air and its shadow map, the sky's, and the
  light through a blade when the star is behind it. A blade's root has the colour of the ground's plants, in the
  ground's light, so it grows out of them without an edge. Snow round it lights it from below, as half of what a
  standing blade sees is the ground. Grass stands out of the snow by what it is taller than it,
  catches new snow on its blades, and withers to straw in the cold half of the year, as the ground's plants do.
- **Woods.** `include/planet_plants` says how much of the ground trees and shrubs cover, how high they stand and of
  which kind, from the climate there. The trees near the eye and the ground that shows them from farther off both
  read it, so a wood lies in the same place from orbit and from beside it. Its noise is `placeNoiseValue`, worked out
  from the lattice in every shader: the baked volume (`groundNoiseValue`) holds another pattern. The grass's tile keeps
  the woods over each tuft, for its shade.
  - *Water* is M, the rain over what the ground's warmth can give back (Holdridge). Trees grow from 0.15 of it, as
    many as they may be from 0.75 (Sankaran et al. 2005). From 0.6 to 1.6 land is either closed forest or open
    savanna, hardly ever half wooded, as fire keeps it one or the other (Staver et al. 2011): noise tens of
    kilometres broad picks which, with a sharp edge. Past that it is forest.
  - *Warmth*: the tree line is where the days over 0.9 °C last about three months and have a mean of 6.4 °C
    (Paulsen and Körner 2014), its last trees low and scattered.
  - *Kinds*: broadleaf trees, conifers where winters freeze hard or summers are short (fewer than some 900
    degree-days over 5 °C, Dallmeyer et al. 2019), flat-topped trees over warm savanna, and shrubs, most where it is too dry or too cold for trees. Broadleaf trees turn below 12 °C on the way into winter and
    stand bare in it. Rivers have a strip of trees whatever the rain.
  - `TreeGrowth` grows one tree of each of eight kinds, the same on every machine. Its twigs grow toward points
    strewn through the crown's envelope until those are used up (space colonization, Runions et al. 2007), and a
    branch is as thick as what it carries (the pipe model). A spruce is built in whorls, a fern of fronds. The points
    lie in clumps, so a crown has boughs with gaps between them.
  - `TreeImages` keeps their branches and sprays of leaves in a texture, and bakes each kind's pictures from 64 sides
    of the half sphere over it (an octahedral impostor): how light its leaves are, where they are wood, how much sky
    they see, their normals and depths. It does so once for all planets, a little each frame, when the eye first comes
    near wooded ground.
  - `TerrainTrees` draws them near the eye, trees to 900 m and shrubs to 150 m (`gen/terrain_trees` places as many
    as cover the ground as much as the woods do, their kinds by the climate). To 110 m a tree, to 40 m a shrub, is
    its branches and sprays (`vertex/terrain_tree`), fewer and larger sprays farther off, each then the picture of a
    whole bough. A conifer's spray is drawn needle by needle, so the sky and its wood show between them. Each tree is
    broader or slimmer than the next, leans its own way and has its own shade of leaf. Past that it is one quad,
    which `material/planet_tree` fills from the three pictures nearest the eye's way, moved by their depths so that
    they agree. Either is lit as leaves are: through them as well as on them,
    and shaded by the crown toward the star and by the wood round it.
  - Under them lies a litter (`woodsFloor`, include/planet_canopy). Near the eye its leaves show one by one, 7 to 12 cm
    long as a beech's are: brown old ones, this autumn's copper ones and a few still yellow, lying over each other in
    two layers of the baked cells (`GroundNoise.cells`), two leaves to a cell. A cell's place is no good within a texel
    of its border, where the volume blends two cells, so the leaves end short of it. In places
    a metre or two wide they lie thin and the soil shows. Needles and moss hide them.
  - The ground finds the shade of the trees on it from the same tiles (`include/terrain_tree_shade`), row by
    row of cells toward the star. It looks at more cells beside the way than a crown's shadow is wide, and a tree's
    shade fades before the edge of what is looked at, so no cell shows as a straight line in it.
  - Each tree ends at a distance of its own over the last quarter of their range, at close to its full size, and the
    ground shows as large a share of its painted crowns there as trees have ended: no line where one hands over to
    the other.
  - Past them the ground shows its woods itself (`include/planet_canopy`): while a pixel is smaller than a crown, each
    crown as a round body of its own height, found along the line of sight, so it hides what is behind it and shades
    its neighbour, as uneven in brightness as the trees; then their mean, in which a low view shows more of the
    crowns and a low star more of the ground in shade. Both are darker toward the star and brighter away from it,
    and as bright as each other.
  - Only worlds with `plants` have any: no plants grow without liquid water and air. Nothing collides with a tree.
- **Rocks and trees** are both `TerrainObjects`, each kind in tiers of patches as wide as it is seen far, placed
  once on the GPU in tiles of one atlas they share.
- **Rocks.** `TerrainRocks` scatters loose rocks near the eye in three ranges of size, each on patches as wide
  as it is seen far: stones of 0.1 to 0.35 m to 55 m, rocks to 1 m to 160 m, boulders to 5 m to 650 m.
  - `gen/terrain_rocks` places a patch's once, a tile of an atlas, one rock a cell at most. How many of each
    size follows counts on Mars and the Moon: rocks of `D` metres and more cover k exp(-q D) of the ground,
    q = 1.79 + 0.152 / k (Golombek and Rapp 1997). k is the look's `rocks` on open plains and `rocksRough` on
    scree and blocky country; clusters gather and thin them, sand and sheer walls have next to none.
  - None lies on molten lava, nor on a patch under the sea. A patch's rocks are placed again once its world's
    climate map comes, for their snow.
  - The atlas keeps a rock's place in its cell, its size and its snow, and round each patch's cells a border of its
    neighbours' rocks, whose shade falls on it. Each patch drawn draws the rocks on it and
    stands them on its own ground, morph and all: the ground of a coarser patch lies metres off a finer one's on
    steep land, where a rock kept at one height would float.
  - `include/terrain_rock` makes each a block of its own: a ball stretched and cut by random planes, turned and
    partly buried. It shrinks away before it is a pixel wide. `material/planet_rock` lights it as the ground. Snow
    buries its foot as deep as it lies there and caps what stands out, on its flatter faces.
  - The ground works out the shade of the rocks on it itself (`include/terrain_rock_shade`): each pixel reads the
    rocks in the four cells toward the star from the same tiles and takes each for a flattened ball on the plane of
    the ground there, for a shadow and for the sky it hides at its foot. A texel of the star's shadow map spans
    several rocks, so they do not cast into it, and no rock shades another. Nothing collides with any of them.
- **Weather.** `include/planet_weather` gives a terrain world one weather, from the place and the time alone, for
  its ground, its sky, the rocks and grass on it, and the drops round the eye.
  - The cloud field is the surface map's, in two layers carried by winds of about 20 m/s. Each layer turns as a
    whole, about an axis of its own, so its clouds keep their shapes however long they drift, and where the layers
    pass over each other clouds gather and dissolve. The clock is the economy's (`MarketplaceSystem:now`): simulated
    seconds, kept in a save. Clouds lie where the field is over the level
    their cover sets, rain where it is over a higher one: the level that gives the place's yearly rain at 2 mm an
    hour. So rain is always under cloud and a wet coast sees more of it than a steppe. It falls as snow below
    freezing, as half snow and half rain at 1 °C (Jennings et al. 2018). Dust storms have a field of their own in dry
    lands, mist one in wet cool ones, thickest at a low star.
    The look's `rainy`, `dusty` and `misty` scale how often each comes.
  - Within the field, clouds have a structure of their own (`cloudPaint`): a baked noise volume (`CloudNoise`, 128
    texels a side) at seven sizes, its sides from 0.9 of a radian to 0.00032 (from 5,700 km to 2 on an Earth). The
    great sizes read its smooth noise, drawn out along the latitudes, and make fronts and streaks; the small ones read
    its billows and make puffs. Each size is turned its own way (`paintTurned`) and read smooth past its texels
    (`paintSmooth`), or the volume's rows would show as straight lines and rows of like tufts. Smooth winds wind them
    round (`cloudWinds`), the great sizes farthest, so clouds bend without breaking. The winds
    have three wavelengths of their own, each strong in some regions and still in others,
    so no wave repeats over a world. In still air the clouds close to decks of cells tens of kilometres wide, as the
    low cloud under a sea's highs does. Each size shows as far as a pixel resolves it, and they close up deep in a
    weather system. From high up each size is weaker than the last (`kPaintAfar`), as clouds are from space: their
    brightness has a spectrum of the wavenumber's -5/3 power. Their light is the rise of this structure toward the star,
    taken over one and a half texels of each size's volume at least (`smoothReach`): over less, a texture read between
    its texels rises in steps, which show as a grid.
  - Fourteen cyclones a world (`cyclones`), placed by its seed along a storm track in each hemisphere, gather the
    field into one broad spiral band each, with a slot of dry air beside it: against the clock in the north, with it
    in the south. The band's shape is the mean of 200 Atlantic storms' (Dacre et al. 2012). Their winds turn the
    clouds only a little, so an arm is made of puffs, not of threads.
  - From higher than 30 km the clouds are painted on the ground with that structure: denser toward its middle, thin at
    its edges, brighter where it falls off toward the star, and casting their shadow away from it. From orbit they
    hide the ground by their thickness (`cloudThick`): thin ones are veils, and only the thickest are white.
  - Clouds of water and ice are as thick as the air has vapour for (`PlanetLook.cloudDepth`): an Earth's from 0.8 of its
    air up, thin veils on a Mars, whose clouds have an optical depth of 0.1 to 0.5. A lava world's are ash, thick in any
    air.
  - From lower they stand over the ground, crossing over between 30 and 15 km: a layer 1.3 to 3.2 km up, its cover as
    much as the structure's broad part hides from orbit, its shape the same volume's. So one weather is as broken from
    near as from far, and a sky closes only where its clouds are thick; the wettest climates come near full cover, but
    only a world wholly under cloud has it (`cloudsUnder`; satellites see 55% of the Earth's land and 72% of its sea
    covered: King et al. 2013). A ray crosses clear air in steps as long as the billows still
    fall short of a cloud's surface, so no thin cloud is missed; where one lands in cloud its surface is found by
    halving the way back, and short steps go on from there, with two samples toward the star at each: 128 steps in all
    at most. Where they close up they stand on an unbroken layer, so the hollows between the billows show cloud, not
    holes. From under them a cloud is as bright as what comes down through the billows overhead (a share of
    1 / (1 + 0.11 depth)), so an overcast has dark bellies and pale gaps. They shade the ground by their own shape,
    and under an overcast the sky's light is white and even.
  - `PlanetClouds` marches them once a frame for the sky and the ground alike, a ray for each block of 2 x 2 pixels
    (`light/clouds`), after the frame's lighting and before its transparent things (`RenderCoreSystem:addOverLit`). They
    are then put over the ground and the ships on it (`light/clouds_apply`), each pixel taking the rays round it that
    ended as far off as it lies, so a ridge or a hull keeps its edge; the air's shell takes them over the sky as it
    draws, under every effect in front of them.
  - Rain, dust and mist are haze over the ground in closed form: rain's extinction 0.12 R^0.81 a kilometre at R mm
    an hour, dust to a few hundred metres' sight, mist lying 70 m deep. The eye's height over the ground is measured
    from the terrain's own heights under it (`PlanetWeather.groundUnderEye`), the same for the ground, the sky, the
    grass and the rocks, so all lie equally deep in it. The haze near the eye lies on the ground under it, so a
    valley's mist leaves its hills clear; past 5 to 40 km it lies on the land's own broad height. Rays into the sky
    pass over the planet's curve, so mist seen from over it ends along the horizon. Over far ways the
    weather turns from the eye's to that of the place seen, so mist round the eye hides clear land beyond it. Mist
    also spreads a low star's light: less comes straight from the star, and part of it from all round, into the
    shadows too.
  - `PlanetWeather` draws the drops: one mesh of quads in a 24 m box round the eye (half of them within 4 m),
    placed in its vertex shader, which reads the weather itself. Streaks are as long as the drop moves against the
    eye in a 25th of a second. Nothing of it touches a ship.
- **Sea.** On the mesh the sea is where the ground lies at its level, so the coastline is the mesh's
  own. Close up its surface has waves at three scales drifting with the wind, a Fresnel reflection of
  the sky along the reflected ray (`atmospherePlanetSpan`), the light scattered back from beneath,
  and the star's glint, spreading where a pixel no longer resolves the waves.

### Shading

`material/planet` shades it each frame:
- The slope from the map round the point turns the light, and a few steps toward the star give
  the mountains their shadows. Close up, where a texel of the map spans several pixels, the slope of
  `planetDetail` across a pixel turns the light as well, so the ground keeps its relief as it
  nears.
- Lowlands, highlands and peaks follow the height and its variation, with bare rock on steep
  slopes.
- On a lava world, detail finer than the map (`include/planet_detail`): rough ground whose bumps
  turn the light, and flows of their own ages as darker and paler lobes (`lavaFlowAge`). What its vents breathe out
  settles pale round them. Each octave fades out where a pixel
  would cover it, so a body seen from afar pays for none of it and nothing shimmers.
- The sea darkens with depth (light absorbed on its way down and up) and shows the sun's glint.
- Polar caps reach further over high ground, and over the sea as well.
- Lava is a black body (`include/blackbody`), its emission in HDR:
  - across a crack its temperature climbs from about 950 K at the edge to the look's `lavaHeat`
    at the middle of its widest openings, and its brightness with it: deep red edges, white-yellow middles that
    bloom;
  - the crust beside it is darker, glows dull red as it cools, and is broken by cooling joints that glow where it is
    still hot; from near by that dull glow shows in winding cracks and thin patches, its skin dark; levees line the
    cracks and the cracks sink into the ground;
  - a lake or a sea lies level under a black, wrinkled crust (`lavaCrust`, in `include/lava_crust`): it glows along a
    broken rim, in the seams between the plates the drifting crust breaks into, and where the crust has sunk (Kilauea's
    lakes, and Io's hot-rimmed ones). The plates come at eight scales, from ~150 km across down to ~10 m on an Earth,
    each drawn while the pixel shows, the light of the finer seams together. The finer ones' noise tears the wider
    seams ragged and opens and shuts them along their length, so most of the net is only a line in the skin; one wide
    enough to look into is hottest along its middle, where the lava wells up, under the thin plates it skins over with.
    Where the crust grinds on a shore or has sunk its plates lie apart on open lava, angular as they broke, closer
    together farther out. That rim narrows with the pixel (its narrow side) down to a few metres.
  - its glow is a black body's, and falls with its temperature as the light one sees does (`kLavaFade`), not as its
    heat: lava a fifth cooler than the hottest is orange, a third cooler a dim red (as USGS reads lava's colours).
    Lava too bright for its temperature clips to pink on the screen.
  - the molten lava churns slowly;
  - from orbit, where a pixel spans some hundred metres and more, its crust and its lava are drawn whole instead
    (`lavaAfar`, in `include/lava_afar`): old ground under wind-drawn ash, black fresh flows round the lava, sulphur a
    way off it; seas and lakes under a black crust of the same two broadest plates, which glows along its shores, in
    its seams and between the rafts where lava wells up; streams that run open in some stretches and half under their
    crust in others; and a wide red glow on the smoke
    round them. A few small, very hot vents outshine all of it, as on Io, where half of the volcanoes' heat comes from
    1.2 % of the ground and dark flows cover far more for little of it (Veeder et al. 2012);
  - it glows the same by day and by night, so on the night side its fissures and lakes show.
  - on a world bright with sulphur, as Io, the joints show on young flows alone: these lie dark, pale frost gathers in
    fields over the old ground between them, and the crust is smoother.
  The edges are smoothed over the pixel's footprint and follow the rock's detail close up; the
  cracks, joints and churn fade out where a pixel would cover them, so none of it aliases.
- Active volcanoes (`ashAt`) pour out ash:
  - under air, a column over the vent that the wind blows into a plume, which widens and billows
    as it drifts and shades the ground beneath;
  - under none, an umbrella of frost that falls back round the vent;
  - each eruption waxes and wanes on its own, and its vent lights the ash from below;
  - close up, finer billows show, darker where denser ash shades them from the star;
  - a lava world's erupting calderas trail smoke of their own (`lavaSmoke`);
  - from lower than 30 km their smoke stands over the ground, marched with the clouds (`light/clouds`,
    `include/volcano_plume`): a column that widens by some 0.15 of its height as it takes in air (Morton, Taylor and
    Turner 1956), leans with the wind and spreads into an umbrella that drifts off downwind, its foot lit by its own
    fire. It rises 8 to 24 km over the volcanoes and the calderas, as great eruptions do (Mastin et al. 2009), and one
    to four over small vents along the lava. Which vents smoke is found once a frame's corner
    (`vertex/fullscreen_clouds`): the five that look largest.
- An airless body's regolith scatters the light back toward the star (Lommel-Seeliger): its disk
  is lit evenly to the limb, and brighter still opposite the star (the opposition surge).
- The clouds drift in two layers, each its own way, and shade the ground beneath them.
- A giant's bands each drift their own way.
- A deck's and a giant's cloud tops have the clouds' own structure (`deckTops`), drawn out along the winds, its broad
  swirls standing out: it tints them and lights them by their shape. A giant's drifts at one pace, since its bands'
  winds would wind so fine a structure up. Its bright high clouds (`giantClouds`) are soft threads along its
  latitudes, in groups round the middle ones, its equator and poles quiet, as Neptune's. Its great spot is wound
  round its middle, with a pale collar.
- Over it all, its air (`atmospherePlanet`) scatters by its `sky`, `haze` and `air`. The
  atmosphere shell (`material/atmosphere`) draws the same air round the limb.
  - Its height is real: it thins over its scale height, RT / Mg, from its temperature, its gravity and what it
    is made of (`airMass`; `PlanetLook.setAir`). An Earth's is about 8 km, so far hills fade into it within
    tens of kilometres. A cold, light air on a small moon stands high.
  - From space that would be a line a pixel or two wide, as on photos of the Earth, so there its height is drawn 4
    times as great (`airTopSeen`): it grows from 0.02 radii over the ground to 0.45, its optical depth the same.
  - `air` and `haze` set its optical depth straight up, whatever its height, so a world's disc from orbit does not
    depend on it. Haze lies lower than the air. Its depth goes by the square of `haze`: clean air's 0.004 at 0, a
    clear world's 0.02 at 0.2, a dusty desert's 0.1 to 0.3 at 0.5 to 0.9. Thick haze spreads the star's glow wider,
    and more so along the horizon, where the light has met dust on its way already; it keeps the `sky`'s colour, which
    it has by the light it takes in.
    Haze is also what lights a desert's shaded slopes: clean thin air leaves them near black.
  - The star's light reaches each sample through the air's column toward it in closed form
    (`airColumn`, a Chapman function), not by a march of its own.
  Light the air has scattered before lights it again (`kAgain`), from all round and through a quarter of the depth the
  star's beam meets. An Earth's sky gets about a third of its light that way; a thick air's horizon nearly all, so it
  stays pale under a low star instead of going dark. A desert's dust takes in blue, so its sky is yellow-brown, the
  darker and bluer the less dust there is (Mars's: Bell et al. 2006).

## Checking it

- `Gen/PlanetTypesTest` checks:
  - every ruleset against `RulesetValidator`;
  - that every planet and moon type appears across many standard systems, each where its rules
    put it, with bodies that fit their type and looks within their bounds;
  - that a seed gives the same planets, moons and looks twice.
- `Gen/PlanetHeightTest` checks that a patch over a whole face, with no detail, is the baked face
  texel for texel on several worlds (both take a texel's exact middle, `planetTexel`); that the detail
  is there close up and not at the bake's footprint, about 0 on average and rougher on high ground; and
  that a request read later gives the heights read at once.
- `Gen/PlanetTerrainTest` makes terrain tiles on several worlds and checks that:
  - neighbouring patches share their edge's vertices, on a face and across a cube's edge;
  - a patch's vertices morph onto its parent's ground;
  - each tile's range read back is its vertices' lowest and highest;
  - the ground stays within the terrain's relief;
  - a lake lies flat at its level across two patches.
- `Gen/PlanetDrainageTest` solves the drainage of several worlds of each type and checks that every land cell
  drains to the sea or a closed basin without cycles; that no river stands over the ground that is there; that
  lakes lie at or below their spill points and close only where their inflow fails, a few held open where it
  about meets their loss; that rivers cross the cube's edges and its edges hold no more lakes than its faces'
  middles; that the networks of the big basins (Strahler order 4 and up), averaged over a type's worlds, follow
  Horton's bifurcation ratio (2.7..5, Earth's 3..5 with a coarse grid's few orders at the low end) and, on wet
  worlds, Hack's law (exponent 0.45..0.65; a dry world's rivers end spreading on fans and playas); that wet
  worlds' lakes are few and dry worlds end in many closed basins; that the ground read back is carved by each
  cell's depth and its lakes stand at their level over their own cells alone; and that the sliced solve gives
  the same map. `LTHEORY_DRAINAGE_SHOTS=<dir>` saves each type's map as an equirectangular image.
- `Gen/TerrainTreesTest` places the trees of a square of patches under one climate at a time and checks that a wet
  temperate land is closed forest, its crowns over as much of the ground as its rule has; that a dry one has few
  trees and more shrubs, a desert and a polar land none; that a cold one's are conifers; that a patch's border
  holds its neighbours' trees and a patch placed again has the same.
- `Gen/TreeImagesTest` checks that each kind of tree grows the same twice inside its ball, that each of its pictures
  shows it and none cuts it off, and that a spray's picture covers a fair share of its square.
  `LTHEORY_TREES=<dir>` saves the pictures.
- `Testbeds/PlanetAltitude` holds the camera low over an Earth-sized world at true scale, the star
  low ahead, with the terrain's patches, tiles and level of detail on screen;
  `LTHEORY_ALTITUDE=<metres>` sets the height and `LTHEORY_ALTITUDE_TOUR=<dir>` saves views from
  300 km down to a walker's 2 m (below 20 m the camera looks ahead, nearly level).
  `LTHEORY_ALTITUDE_SUN`, `_SUN_TURN`, `_SITE`, `_LAND` (stand on ground at least that high), `_SEA=1` (over the
  nearest sea), `_COLD=<C>` with `_RAIN=<mm>` (land of that climate), `_PLAIN=1` (the most level ground within about
  100 km) and `_NEBULA` set the scene, `_RING=dense` lays a ring's shadow over it; `LTHEORY_TERRAIN=0` draws the
  sphere alone.
- `Testbeds/PlanetGallery` draws:
  - every type side by side;
  - one type at six seeds;
  - one close up;
  - every moon type at two seeds, and each close up.

  `LTHEORY_PLANET_TOUR=<dir>` saves all of them; `LTHEORY_PLANET_TOUR_TYPES=Lava,Volcanic` narrows it
  to those types, each from the day side, across the terminator, from the night side and from low
  over its surface.
