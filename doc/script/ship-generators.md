# Ship generators: plan

How ship hulls are made: a registry of hull generators, picked by id, the old ones kept beside the
new ones (hard-surface, organic, ancient).

Ship kinds are now built as [one body](ship-bodies.md) in their faction's [language](hull-skin.md)
(the `ship` generator). The registry, the materials, the turrets, the mounts and the big ships below are shared.

## What there is

Every hull comes through the registry below: the old generators under their own ids beside the new
ones, and one create path for every ship type that builds the entity, the rigid body (a convex
decomposition of the mesh) and the ship data. A design's mesh, collision shape and mount sockets are
made once and shared by its ships. Ship kinds are built in their faction's style (`HullStyleDefs`),
and their weapons go on the hull's sockets (`HullMountDiscovery`).

## The prototypes, and what is taken from them

| Prototype | Technique | Taken as |
|---|---|---|
| Hull constructor (`gen4.html`) | An IFS "flame" profile (two affine maps, presets: bifurcated, classic, serrated, bulbous, plasma; noise, taper) gives radius along the length | `FlameProfile` (seeded, binned into a smooth radius curve): the planform of a blended wing-body |
| Industrial fighter (`Initial Fighters…`) | Swept wings; hardpoints on the wing tips | Wings as lofted panels; hardpoints as mount sockets |

The prototypes draw point clouds and strut lattices (two of them) or a three.js extrusion; the game
needs closed triangle meshes, for drawing and for the collision shape. So every generator builds a
closed **loft**: rings of a cross-section along the length, joined, with end caps. Randomness comes
from the seed (the pages use `Math.random`), so a design is the same every time.

## The system

- `HullGenerators` (registry): id → generator `{ id, generate(seed, params) → { mesh, sockets, generator } }`.
  Registered: the old ones under their own ids (`legacy-fighter`, `legacy-basic`, `legacy-capital`,
  `layered-capital`) and the new ones (`hard-surface`, `organic`, `ancient`, `drone`), beside the
  station and gate generators (`station`, `legacy-station`, `gate`).
- `ShipGenerator` builds from `config.generation.id` through the registry; without one it uses the
  ship type's legacy generator (`legacy-fighter`, `legacy-basic`, `legacy-capital`).
- One create path for every type: meshes cached per (generator, seed, params), the sockets kept.
- Building blocks in `Shared/Generation/Hulls`: `FlameProfile` (a blended wing-body's planform),
  `HullShapes` (the bevelled slab cross-section), `HullBuilder` (rings → closed lofts, wings and pads
  as boxes, sockets, tags), `HullParts` (engines, canopy or bridge, fin, greebles) and `HullCommon`
  (the generator record, deck points and mount sockets from descriptors).
- Meshes come out the size of the legacy fighter (a radius of 1, length along z, nose at −z, the
  engine's forward), so the hull scales (`Config.game.shipHulls.scale`) mean what they did.
- `Testbeds/ShipGenerators`: a gallery of every generator side by side, or of the styles
  (`LTHEORY_GALLERY_STYLES=1`), each kind at its size in the game; `LTHEORY_GALLERY_ZOOM`, `_PITCH`,
  `_YAW` and `_TURN` show a hull from every side; `LTHEORY_GALLERY_SLOTS=1` marks each hull's slots.
- Each ship and station gets its slots from its hull's sockets and nozzles (`SlotLayout`): see
  [Ship modules and slots](fitting.md).

## Built while the frames go on

A new hull design is built in a `FrameScheduler` task, so the game keeps drawing while it is built.
No step of it holds a frame for long:

- **Side by side.** A system that loads asks for the hulls of all its stations and ships as its build starts
  (`SpawnerSystem:makeAhead`), a task each: workers cut some while the shadows of others are baked.
- **The hull.** `HullBuilder` lets the frame go on every few thousand faces as it lays them into
  meshes.
- **Occlusion.** `GenUtil.ComputeAO` leaves the bake to a few threads of its own (`Mesh:aoJob`,
  `render/occlusion.rs`) and never waits for them. The triangles count as discs in trees, those that face
  alike in one: seen from a vertex, a part of the hull that adds little, or is small for its distance, counts
  as one, and any other gives way to the parts in it, down to single triangles. Vertices that lie together
  share a walk through the trees.
- **The collision shape.** A new design's convex decomposition is built on a thread of its own
  (`Mesh:collisionJob`). The ship's body is made once it is done; the designs built before have
  theirs already. Stations do the same.
- **Outside a task** (`Mesh:computeAO`, a body made at once), these wait as before: a new design made there stalls
  its frame for up to a second. So whoever brings ships into a running game (ship orders, fleets, war waves,
  hunters) asks `SpawnerSystem:designsReady` first, which starts the owner's hulls of the kind as tasks, and tries
  again while it is false. `DroneSystem:hullReady` does the same for a carrier's drones.

## Ship classes and styles

`HullStyleDefs` gives each style (a civilisation's way of building: Industrial, Crystalline, Alien,
Ancient; Legacy keeps the old hulls) a generation per ship kind, and each faction type builds in a
style. A kind's params take ranges (`{lo, hi}`), picked by the design's seed, and two ways to make a
kind's designs differ in kind, not only in size:

- `variants`: alternative designs; the seed picks one.
- `options`: `{chance, set}` entries, each rolled on its own (canards, tail fins, a spine, a wing
  planform, a hood or a ring, no nacelles, a faceted hull...); `set` is laid over the design (`parts`
  merged into its parts). The designs of a kind are combinations of them.

The picks come from an RNG of the scrambled seed (`HullGenerators`), so neighbouring seeds differ as
much as distant ones.

A hard-surface hull can be a **blended wing-body** (`blended`, an Industrial fighter option): its
sections themselves widen into the wings, so hull and wings are one loft with smooth roots. The span
along the length follows a fractal flame's radii (`FlameProfile`, smoothed, at least 40% of the span
inside the wing), over a long swept leading edge and a tapered trailing one; the section is a
superellipse lens that thins toward the tips (`tip`). The decks go on the wings where they reach out
most.

## Hull material and features

Generated hulls draw with the `ShipHull` material (`res/shader/fragment/material/shiphull.glsl`):
plating (running-bond plates, some split or joined, or hexagonal scales) with grooved seams and grime,
paint in the style's colours, markings, rust and scratches, windows, bridge glazing, canopy glass,
inlays and engine glow. Every size is in metres (the draw scale times 10 km), so a detail keeps its
size on a small hull and a large one.

Under the paint is the metal texture (`res/tex2d/metal/01_*`: colour, gloss and relief), at its true
size too: 3 m a tile (`METAL_TILE_M`; on a station, times its detail scale), its plates about a metre
across and its rivets a few centimetres. Its colour shows through the paint at 40% (`METAL_WEAR`): in
full, its plates, smaller than the hull's, would read as a second plating. Where a tile is only a few
pixels across it fades to its mean, so no mosaic of its plates' tones covers a hull seen from afar.
The legacy `Metal` material (a hull without a generated style, turrets) tiles it the same way.

A hull's paint has its style's livery over it, a second colour in a pattern (`livery`, `liveryColor`).
On a modelled hull (`HullSkin`), a ship's, a station's or a gate's, it is the faction's paint scheme
(`paintScheme`), laid out over the hull as a whole: on a ship along its length and the same on both
sides, on a station from its middle to its ends, on a gate round its ring. With the windows (`glowColor` and the language's
`windows` row) and the outline (the rules' `likes` and `forms`, [ship bodies](ship-bodies.md)) it is
what tells one faction's works from another's:

| Style | Paint | Scheme | Windows |
|---|---|---|---|
| Industrial | Bone grey, oxide orange | Whole sections, a warning band beside each | Warm white, rows of small panes |
| Crystalline | Pale ceramic, slate blue | Swept slashes | Cold white, long ribbons |
| Alien | Umber, near black | Its lower side and far ends, in blotches | Pale green pores |
| Ancient | Gunmetal, oxblood | Its prow and a stripe along its middle; a station's ends and a band round it; a gate's crown | Ember red, tall slits |

On other hulls the pattern is in metres: countershading, splinter, dazzle bands or mottle.

Every hull has an age and an upkeep (`HullMaterials.wearOf`, per draw in `drawUser[2]`), from its
name (the same hull always looks as old) and its owner's faction kind (the Empire keeps its hulls
up, Marauders hardly at all; independents poorly). Nothing of it is saved: it is worked out on a
hull's first draw (plain arithmetic on its name's hash) and kept on its render component
(`materialState`), so it goes with the entity. The years left unmended
fade the paint (most on the upper side), chip it to the metal along plate edges, darken the seams,
wear and pit the forward faces, soot the hull toward its engines, add rust and scratches, and leave
fewer windows lit. The years mended show as replaced plates, in fresh paint or bare primer. The tail
is tinted by heat however a ship is kept, and every hull, the newest too, has large faint patches
of tone. Rust streaks run aft, the way the thrust runs, not down. A turret shares its hull's material
and wears as its ship does (`wearOf` follows its `Parent`), but its barrels' ends are sooted and
heat-tinted by its shots in place of the engine soot and the forward wear.

A modelled hull shows its service whatever its upkeep: paint browned by ultraviolet on the side that faced the star
longest, soot and dust in its corners (its baked occlusion), in clouds over its plates and in streaks, paint flaked to
primer and metal, rust. Its colours are those of real materials: oxides, grey and bone paints, ceramic, bare metal.
Bright colour is left to lights and drives.

`Testbeds/HullCloseups` saves close-ups of a fighter and a frigate (`LTHEORY_HULL_KINDS`, `_SHOTS`),
in other styles (`_STYLES`), at given ages and upkeeps (`_WEARS`, `age:upkeep` pairs) and distances
(`_DISTANCES`).

Which of these a design has is rolled from a ship-generation ruleset (`Config/Gen/ShipRulesets`), in
the rule format of the system rulesets: defaults, then the style's rules, then the kind's (windows and
how many are lit, decks, bridge windows, canopy, markings, weathering, scratches).

Generators tag what they build in the vertices' second texture coordinate (`HullBuilder.Tag`): the
main body (windows go there and nowhere else), a bridge, a canopy, inlays and engine nozzles.

A nozzle glows as a hot throat in the drive's colour, down a bell whose wall warms to a dull red, inside a
dark metal rim. The shader finds a pixel's place in the bell from its normal: `HullBuilder:exhaust` (and
`HullBuilder:nozzle`, for a coarse level) marks the mouth, and `finish` leans the nozzle's faces toward its
axis by how far off it they are. The throat follows the ship's forward thrust and the bell warms and cools
over seconds (`HullMaterials.drivesOf`). A wreck's nozzles, and those of a ship asleep, are cold.

## Turrets

A turret is its weapon type's look built in its hull style's form (`Shared/Generation/Hulls/TurretLooks`),
from the hull builder's lofts:

- **Looks.** Laser emitters (one shape for every laser colour), a ringed bolt barrel, a long charge
  lance, a plasma chamber and nozzle, ion coils, a particle accelerator, railgun rails, an autocannon's
  barrels and drum, a flak bore, arc prongs, a disruptor dish, and rocket, torpedo and swarm launchers.
  A generated weapon looks like the weapon it was generated from (`baseWeaponId`).
- **Forms.** The form is the style's stations' form: an industrial octagon between cheek plates, a
  crystalline hexagon under fins, an ancient round on terraces, a grown lobe that swells along its tubes.
- **Accents.** Lenses, coils and emitters are tagged as inlays, so they take the style's accent colour.
- **Laser tint.** A laser turret's emitters glow in its beam's colour instead: the shared laser look,
  tinted per draw. `TurretLoadoutGenerator:emitterTintOf` takes the colour from its laser profile
  and sets it as the turret's `RenderComponent.emitterTint`. The hull material's `perDraw` hands it
  to the shader in `drawUser[3]`.
- **Sharing.** One mesh is built for each look and form, and every turret shares it. Its base ring and
  its seat on the hull are the same for every look. Its muzzles are `muzzleReach` ahead, where its
  flashes burst.
- **Built ahead.** A look takes a few milliseconds to build, so `TurretLooks:warm` builds them all in a
  `FrameScheduler` task from startup, within the scheduler's budget, before any ship flies.
- **Occlusion.** Each vertex's occlusion is shaded from the way it faces and its height above the ring,
  not baked with `Mesh:computeAO`, which the frame waits for.
- **Checks.** `Tests/Constructs/TurretLooksTest` checks every look in every form. To see them all,
  run `LTHEORY_ARSENAL_SHOW=turrets Testbeds/Arsenal`. To see every weapon type fitted on a fighter,
  a frigate and a station of two styles, each turret close up, run `LTHEORY_ARSENAL_SHOW=types`
  (`LTHEORY_ARSENAL_KINDS` picks the hulls).

## Mount pads

Each mount socket is modelled on its hull (`Shared/Generation/Hulls/MountPads`), in the style's form
(the form its turrets take, `HullShapes:formSection`; a style's ship kinds get it as `mountForm`):

- **The pad.** `HullBuilder:finish` builds it into the hull's mesh where the socket ended up. A gun's
  socket gets a barbette sunk into the hull and standing a little proud of it, its deck closed. A
  launcher's socket (`MountRole.Missile`) gets a square plate with four closed hatches. The socket
  moves to the pad's centre on top, where its turret stands, and is marked `padded`.
- **A cradle.** A gun's socket on a flank, its normal across the hull's axis (`mountAxis`: up for a
  ship, the spire for a station, so a station's deck rims), gets a cradle (`MountPads:onFlank`). It
  is a barbette standing further out, braced back to the hull on either side along the axis. Each
  brace reaches as far as the hull is there under it (a ray into the hull before its pads), so none
  hangs past a rim's edge.
- **A hull's own plinth.** Where a hull models what its guns stand on (a socket's `plinth`: a capital
  ship's, `ShipBodies`), no pad is built: the socket stays on the plinth and is marked `padded` too.
- **An empty mount.** A gun's pad with nothing fitted shows a bearing ring, a bolt circle, a cable port
  and a capped centre in the accent colour. These are no part of the hull: a ship's empty mounts are a
  mesh of their own, drawn with its hull (`TurretLoadoutGenerator:showEmpty`, called by
  `ShipArmamentManager:installLoadout` for the mounts left without a weapon). Calling it again
  replaces them, so what is fitted changes what shows with no hull rebuilt. The mesh is shared by
  the ships of a hull whose same mounts are empty.
- **Why not in the hull.** One hull design flies at several sizes (a cruiser is a frigate's hull at
  400 m) and its turrets are sized in metres, so a pad is often much wider than its turret. An empty
  look built into the pad would show round a small fitted turret.
- **Size.** A pad is the socket's footprint across. It is sunk 0.6 of its radius, but no deeper than
  0.45 of the hull's thickness under it, so a pad on a thin wing doesn't show through its far side.
- **Checks.** `Tests/Constructs/TurretLooksTest` checks that each style's fighter, bomber and frigate
  have a pad under every socket, that their mounts stand on them, that the empty mounts are whole and
  shared, and that each style's outpost stands its flank sockets on cradles. `LTHEORY_ARSENAL_SHOW=mounts Testbeds/Arsenal` shows a fighter, a bomber and a frigate of
  two styles, each fully armed, empty and half fitted, with close ups, and a station of each style.

## Big ships: the cargo kit

Big working ships (freighters, tankers, barges, industry ships) are built from `CargoKit`
(`Shared/Generation/Hulls/CargoKit.lua`), along z like every hull, in a style's form. It is the ships'
counterpart of the station kit. Each piece builds alone through the context's `HullBuilder` and returns
its footprint (`StationKit.footprintSince`). Pieces that hold cargo also return where the cargo goes, so
the cargo can be built apart from the hull in any amount.

| Piece | What it builds |
|---|---|
| `spine` | a box keel, an open truss (chords, frames, braces) or a lofted keel |
| `commandBlock` | a windowed deckhouse with a bridge and a mast (for a station's or a hull's deck) |
| `driveBlock` | a drum with engine bells, marked as exhausts |
| `hatchDeck`, `containerBay` | hatches with covers; a bay with lashing bridges |
| `hopper`, `gantry` | an open ore hopper; an open frame of portals |
| `containers`, `oreHeap`, `girders` | the cargo of a bay, a hopper or a gantry, in any amount |
| `tankRow`, `pipeRack` | spheres on skirts or lying cylinders; pipes on supports |
| `processStack`, `radiators` | columns round a block of plant, a flare; radiator panels |
| `crane`, `boom`, `drillHead` | moving parts: a jib on a pedestal, an unloading boom, a spinning cutter |
| `runningLights` | lights along the ship, with red and amber beacons |

`Gen/CargoKitTest` checks every piece in every form for three things:

- It builds alone with a footprint.
- It is closed: every edge of its triangles is shared by two of them.
- It matches a golden digest (`MeshDigest`, shared with `Gen/StationKitTest`).

The test also checks the cargo: a bay takes containers up to what it holds, and heaps and girder stacks rise
with the fill.

A context whose `movingParts` is false builds cranes, booms and drill heads into the hull instead. The big
kinds turn it on (`HullStyleDefs`), and each piece becomes a part of the result (see "Moving parts" below).
A part built inside `rolled` gets its pivot and axis rolled with it.

## Big ships: the freighter generator

`FreighterHull` (generator id `freighter`) builds every big working ship from the kit. It is a
spacecraft, not a sea ship, so it has no deck and no up:

- A spine runs the ship's length as its mounting bus.
- Cargo sections are clamped all round the spine at a steady pitch, with a collar and clamps between
  them. `HullBuilder:rolled` lays a piece built on top of the spine round it at the other sides.
- The crew lives in a drum at the nose, in a drum ahead of the drive, or both.
- Aft of the cargo come a shield, a bare stretch of spine with radiator pairs set as an X, and the drive
  block with its engine bells.

Real transfer-vehicle studies and other games' haulers share this anatomy. NASA's Mars transfer vehicle
puts the habitat and the propulsion at the two ends of a truss, with tanks along it. In X4 and EVE, cargo
modules are clamped round a core, and the crew and drive share one heavy block.

Each kind's size is a range of radii in metres (`HullStyleDefs`), drawn by the design's seed. The hull is
built in metres, so its details keep their true size on every ship. `FreighterHull.radiusOf(seed, params)`
gives the size without building the hull.

The layout comes from the ship ruleset's `layouts` by kind (`Config/Gen/ShipRulesets/StandardShips.lua`),
rolled with `RuleEvaluator` from the seed. It sets:

- the spine and how many sections it carries;
- where the crew lives;
- the cargo classes (modules, containers, spheres, cylinders, hopper, process, gantry) and how they mix;
- how many copies of a section stand round the spine;
- how many radiators, cranes and engine bells there are;
- the ship's length against its breadth.

Every style builds the big kinds in its stations' form. The ruleset's `styleLayouts` lays each style's rules
over the kinds':

- **Industrial** keeps the kinds' own rules: octagons and truss.
- **Crystalline** gets hex shards round a faceted keel, six to a section, with facets kept sharp.
- **Alien** gets a grown keel with pods round it in odd numbers, the crew deep aft.
- **Ancient** gets terraced blocks four-square round a box spine, crewed at both ends.

The pressurised cargo modules take the form as well: boxes (Industrial), hex shards pointed at both ends
(Crystalline), seed pods on stalks (Alien) and two-step terraced blocks (Ancient). Only flat-topped modules
carry hatches.

The result's `cargo` lists the bays, hoppers and gantries in the finished hull's coordinates, each with its
`roll` about the axis, so that the cargo can be built apart from the hull.

### Cargo you can see

`FreighterHull.cargoMesh(generator, fill, seed)` builds what a design's hull carries at a fill, in the finished
hull's coordinates, from the slots in its generator record: containers in the bays (laid from the middle column
out, tier by tier), an ore heap rising in each hopper, girders stacked in each gantry's bay (at most four layers,
as thick as the bay is deep).

`CargoLook:show(ship, fill)` draws it. The mesh sits beside the hull in the ship's render, the way empty mounts
do. It is built in five fill buckets (0, 25, 50, 75 and 100%) the first time a design needs each, and shared by
every ship of the design; changing bucket swaps the mesh and never rebuilds the hull. It is marked `detail`, so
it is left out while the hull draws its envelope. Nothing is saved: the look follows the fill. The gallery
shows it with `LTHEORY_GALLERY_FILL` (a fill, or `ramp` for empty to full along each row).

### Moving parts

A big ship's cranes, boom and drill are parts of its result, as a station's habitat rings are. `ShipGenerator`
makes each one an entity of its own (`StationPartEntity`) in the hull's material, and `StationMotionSystem`
places it about the ship's own axes. Each part's `info` says how it moves:

- a crane slews to and fro (`swing`) while the ship is docked (`when = "docked"`), and finishes its stroke
  where it was built when the ship leaves;
- the boom does the same, slower and through less;
- the drill turns while the ship mines (`when = "mining"`) and stays where it stopped.

The angle is found in closed form from the sim clock since the work began, so a part far off is placed only
when its ship moves. A part is drawn as its ship is: hidden with a hidden (virtual) ship, and left out while the
ship draws its envelope, its coarsest level. A dead ship's parts stay where they were. The gallery moves them all the time with
`LTHEORY_GALLERY_WORK=1`.

### Envelope: level of detail and collision

The generator also builds an **envelope**: the same zones as blocks and tubes of six or eight sides, a few
hundred triangles. It is finished with the hull's own move and scale (`finish`'s `center.s`), so the two line
up. The result returns it twice:

- `lods = { shape, envelope }`: the hull's shape without its surface's detail ([Hull surfaces](hull-skin.md)),
  then the envelope. `ShipGenerator` hands them to the ship's render component (`setLods`). The scene
  collection draws each in place of the hull while the hull's radius covers fewer than `lodPx`'s pixels, with
  hysteresis. Below the far-dot threshold the dot takes over, cross-faded as for every body.
- `collision = envelope`: the ship's convex decomposition is built from it, not from the full hull, so a big
  design's collision is cheap to build and step.

A virtual (dormant) ship is drawn out to a range that grows with its size: out to where its radius covers half
a pixel (`DormantShipSystem:showRangeOf`), and never less than the fixed `showRange`. A big hull no longer
vanishes while it is still several pixels tall.

`Gen/FreighterHullTest` builds every style's big kinds at three seeds and checks each design:

- it stays within its triangle budget;
- its size is the one its seed gives;
- it has engines;
- its cargo slots lie within the hull;
- its cargo look draws nothing empty and more as it fills (at most 60k triangles), within the hull, finite,
  and the same for the same fill (container ships, barges and constructors);
- its envelope is at most 1500 triangles and an eighth of the hull's, is its collision shape, and lines up
  with the hull;
- its cranes, boom and drill are moving parts within the hull, each about a unit axis, a crane's rolled with
  it round the ship; a crane swings only while docked and ends its stroke where it was built, and a drill
  turns only while mining and stays where it stopped;
- the same seed builds the same hull, and it matches a golden digest.

`LTHEORY_GALLERY_BIG=1` shows the big ships at their true sizes, under the style's frigates and
battleships.

## Phases

1. **Built.** Registry with the old generators, one create path with the cache, building blocks, the
   gallery testbed (`LTHEORY_GALLERY_ONLY` picks generators).
2. **Built.** Ship kinds use them through the styles (`HullStyleDefs`); fighters' guns on their wing
   hardpoints (on the fore body without wings); frigates' mounts on their decks; the mounts placed on
   the hull's sockets (`HullMountDiscovery`).
3. **Built.** Stations, from a station generator of their own (`station`, `StationHull`): see
   [Station generators](station-generators.md).

## Sizes

A ship's length puts it in one of seven **size tiers** (`ShipTierDefs`), each known by the warship of that size:

| Tier | Length | Warship | Others |
|---|---|---|---|
| T1 | up to 60 m | Fighter | the player's first ship, hauler, miner, bomber |
| T2 | 60 to 150 m | Corvette, about 100 m | |
| T3 | 150 to 250 m | Frigate, 180 m | |
| T4 | 250 to 500 m | Destroyer, about 350 m | freighter, tanker, mining barge |
| T5 | 500 m to 1 km | Cruiser, about 750 m | bulk freighter, container ship, industry ship, constructor |
| T6 | 1 to 3 km | Battleship, about 2 km | |
| T7 | over 3 km | Dreadnought, about 4 km | |

A length on a border counts to the tier above it, except 1 km, which is still T5. A tier is a size and nothing else: a
ship that isn't a warship shows its own kind with it ("Tanker, T4"). `HullClasses:tierOf` reads a kind's tier from its
own definition, so a new kind needs no code: a kind whose generator sets its size (`radiusM` in `HullStyleDefs`: the
other warships from the corvette up and the big working ships) has that one, and its seed draws a size from the range;
the others have their hull class's radius (`Config.game.shipHulls.scale`, authored in metres and converted to game
units): Solo 15 m, Small 25 m, Compact 45 m, Medium 90 m, Large 400 m, Heavy 700 m and VeryLarge 1 km.
`SpawnerSystem.scaleOf` gives a ship's radius either way. The hull class is the hull a shipyard sells, not the ship's
size. A station's radius comes from its kind's `radiusM` range (`StationEconomyDefs`), drawn by its seed
(`SpawnerSystem:stationRadiusM`): outposts 400–700 m, factories about 1 km, colonies and power plants up to 2.5 km,
shipyards, which build capital ships, 2.5–4 km. `Tests/Core/ScaleProbe` logs the sizes of a running game.

### Scale chart

`Testbeds/ScaleChart` builds one of each ship kind, drone kind, station kind and asteroid base type as the
game spawns them, in one style (`LTHEORY_SCALE_STYLE`, the independents' by default): ships at the size
`SpawnerSystem.scaleOf` gives the design, stations rescaled to the midpoint of their kind's `radiusM` as
`SpawnerSystem:spawnStation` does, and each base as large as its rock. It draws each design's outline, a side
view over a top view, at true relative scale, labelled with its largest size. There are three bands, each at its
own scale with a scale bar and known lengths drawn at that scale (the ISS, a Boeing 747, 1 km, a Star
Destroyer):

- stations, the bases, the largest ship and a fighter;
- big ships and capital hulls, with a frigate;
- small ships and drones, zoomed in.

It logs each design's length, beam, height, spawn radius and how much of its side view is solid.
`LTHEORY_SCALE_SHOT=<png>` saves the chart and quits.

The outlines come from `Shared/Helpers/HullOutline.lua`:

- `geometryOf` reads a construct's meshes, its station parts included, into one geometry in metres;
- `rasterize` fills a side or top view into cells, giving the spans to draw it with;
- `area` gives a view's solid area.
