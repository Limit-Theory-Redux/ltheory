# Asteroid bases

In belts, rings and ore fields some stations are built into a big rock: a pirate den in a hollow
crag, hard to find; a mining outpost on a belt's biggest body; a smuggler's hideout. A base is a
large carved asteroid (its host), an entrance cut into its cave's throat, berths in its chamber for
small ships and outside the mouth for larger ones, and modules standing on the rock around the mouth, all in the style of the faction that built it, and as rough as the people who keep it.

`AsteroidBaseGenerator` (`Modules/Constructs/Managers/Generators`) builds one from a seed, a base type,
a hull style and a station kind. `Testbeds/AsteroidBaseGallery` shows them; `Gen/AsteroidBaseTest`
checks them. `SpawnerSystem:spawnStation{ base }` builds one into the world as a station.

## Data

What a base type is built of is data: `Config/Gen/Rulesets/Bases/StandardBases.lua`, registered as
`Rulesets.Bases.Standard`. Each rule is drawn by `RuleEvaluator`. Per type (`types.<name>`):

| Rule | What it gives |
|---|---|
| `kind` | the station kind it runs as (`StationEconomyDefs`): `Den`, `Outpost` |
| `builders` | who builds it: an `Enums.FactionType` name, or `independent` |
| `where` | where it is found: `belt`, `ring`, `oreField` |
| `host.archetype` | the rock's archetype, by weight |
| `host.radiusM` | the rock's radius, metres |
| `cave` | the cave's `tunnelR`, `capsules` (its length in bent legs), `bend`, `chamberR`, `shafts` (`Config.gen.asteroids.carve` fields, in the rock's units) |
| `kitUnitM` | how large a kit unit (a station's girth scale) is, metres |
| `kit` | the modules, in order, each with a count |
| `spread` | how far from the mouth's axis the modules stand (`from`, `to`, degrees round the rock's middle) |
| `mount` | a weapon socket's mount (role and size class) |
| `stealth` | how large a thing its signal is (a station is 1) |
| `berths`, `outerBerths` | berths in the cave (a den 2 to 4, an outpost 3 to 6), and outside on the docking frame |
| `caveShipRadiusM`, `outerShipRadiusM` | the largest ship (its radius, metres) a berth in the cave takes (fighters and haulers), and one outside it (frigates) |
| `minSockets` | the fewest weapon sockets it has |
| `look` | how it looks (see "Look"): its `entrance`, its `lamp` and how many `lamps` round the entrance, its tunnel's `guide` and its `berthLight`, how `rough` it is, its hull's `age`, `upkeep` and `grime`, how far back its entrance is cut into the throat (`sink`) and how far its outline follows the rim (`rim`) |

The types:

- **den**: a crag or a broken chunk, a long bent tunnel to a small chamber behind a blast door; a
  half-sunk bunker, an antenna cluster, guns behind blast walls, scrap, a salvaged hull section, armour
  plates and camouflage netting low round the mouth; a faint signal (`stealth` 0.35), a few dim lamps.
- **smugglerHideout**: a den variant kept by independents behind a hangar door: cobbled together from
  containers, scrap and salvage, a little more room (storage tanks, more berths), a slightly louder
  signal.
- **miningOutpost**: a large chunk or cratered body, a short wide tunnel to a large chamber with light
  shafts under a headframe; industrial modules spread over the rock (a smelter, tanks, a reactor, ore
  hoppers, conveyors and pipes into the rock, floodlight masts), a sensor tower and piers; it wants to
  be found, and is lit bright.

Elongated, metallic and slab rocks are mostly too thin for a tunnel (their caves fall back to dents),
so the types weigh them low.

## The generator's stages

`AsteroidBaseGenerator:generate(seed, type, style, kind, opts)` is pure: the same arguments build the
same base. Each stage draws from a random stream of its own, so a change to one stage's draws leaves
the others' alone:

1. **Host.** The base's kind, builders, place and stealth; the rock's archetype (or `opts.archetype`),
   its radius and its seed. The rock is `AsteroidProcMesh.roll(seed, { sizeClass = "large",
   archetype, carve })`, generated once per fingerprint while a base uses it.
2. **Carve.** The cave's parameters from the type's `cave` rules, handed to the roll as `carve`. The
   roll itself falls back from a tunnel to a dent to none (`doc/script/asteroids.md`, "Carved caves");
   the cave frame (`stats.cave`) gives the mouth, axis, path, chamber and shafts in the mesh's own
   coordinates.
3. **Kit.** The modules the type's `kit` counts call for, each built alone in a `HullBuilder` of its
   own in the style's form (`Shared/Generation/Hulls/BaseModules.lua`, its pieces in `Hulls/Bases`), shaped by
   the rules in `Config/Gen/Rulesets/Bases/BaseModules.lua`:

   | Module | Built of |
   |---|---|
   | `hab` | two to four decks set back on each other, windows round them, a tower with a strobe; a dish; a socket on its top deck |
   | `tower` | a slim mast to a control deck, a sensor that turns over it, a dish or two that follow |
   | `tanks` | a refinery's tank cluster round its core, in its builders' shapes (`modulesOf`: round, crystals, pods or drums); a socket on the core |
   | `smelter` | a foundry's hot end: a closed vessel, its ring main, a throat aglow, radiators off its foot |
   | `reactor` | a power plant's reactor on its mast over its shield, radiators tapering up to it |
   | `antenna` | a tall lattice needle in hoops, short ones round its foot |
   | `battery` | a low drum with a socket on its face; on a rough base, blast walls round it and one lamp |
   | `pier` | a head house and the style's docking arm out to its berth (a port) |
   | `bunker` | a low blockhouse half sunk into the rock, slit windows, plates leant on its walls, a cupola with a socket |
   | `antennas` | a rough hut under needles of drawn heights and lean, a dish that turns |
   | `scrap` | hull plates, girders and pipe sections tumbled into a mound |
   | `hullChunk` | a length of a ship's hull on its side, half buried, its frames out of its break |
   | `plating` | armour laid over the rock, some of it in the accent |
   | `camo` | camouflage netting draped over poles down to the ground |
   | `containers` | freight containers in stacks under a crane that travels over them |
   | `conveyor` | an enclosed belt gallery from its head house on trestles down into the rock |
   | `pipes` | pipes arching over the rock on bents, diving into it at both ends |
   | `hopper` | an ore works' intake: a barred hopper over the drum mill that turns under it |
   | `floodMast` | a lattice mast with work lights across its top |

   Its plates and seams are the ones its faction's stations and ships have ([hull skin](hull-skin.md)), in true
   size on the kit's `kitUnitM`, and as battered as its base is rough.

   Each module, and the entrance, is built twice by the same draws: whole, and its shape alone. The shapes make a
   mesh of their own (`kit.shape`): the kit's far level and what ships collide with.

   A module may be sunk into the rock (`sink`): its ground is that far above its lowest point.

   A Legacy style builds in the industrial form.
4. **Placement.** Rays on the rock's 64³ level (`HullRays`): see below. The docking frame first,
   with the berths outside it, then the modules (the large first), then the berths inside; then each
   berth's glide is checked and its clamp built.
5. **Look.** The type's `look` rules, drawn on a stream of their own: the entrance and its shape, the
   lamps, how rough the base is and its hull's wear (see "Look").

The kit's mesh is finished in the rock's coordinates (its radius `Config.gen.asteroids.radius`), so
the rock and the kit are drawn on one body at the scale of the rock's radius. The result holds:

- `host`: the rock's spec, fingerprint, LOD mesh, xform and its 64³ mesh and trimesh;
- `kit`: the kit's mesh and its shape, its moving parts (each a mesh about its pivot, its axis and rate), the
  style's station generation;
- `modules`: where each stands (its base point, up, sideways axes, half sizes, height, struts);
- `sockets`: weapon sockets in a station hull's shape, each on the kit's deck under its slot and facing
  as the deck does;
- `berths`: where a ship lies, its way out (unit), its path out to open space, how far round it is
  clear (the largest ship it takes), whether it is outside the cave, the wall its lights stand on, its
  way in (`via`: its gate outside the mouth, the docking frame's middle, then the cave's path to the
  chamber's middle), the glide
  checked along it, its clamp;
- `ports`, one per berth: where a ship lies and its way out, `maxShipRadiusM`, `outer`, `via` and the
  clamp's part: data that the docking reads, whatever the frame and modules look like;
- `traffic`: the mouth's axis and the guide lights along the tunnel (`at`, and how far `along` it);
- `cave`: the cave frame and the docking frame (`frame`: centre, axis, radius, throat); `front`: the
  way the base faces (the mouth, or a surface base's front);
- `fallbacks`: what fell back, and how often.

`AsteroidBaseGenerator:meshes(base, lod)` gives what it is drawn with: the rock at a level in the
asteroid material with its ore, and the kit and its moving parts in the style's hull material (their
occlusion and albedo set once).

## Placement rules

- **Where.** A module is tried round the base's front: a direction drawn between the type's `spread`
  angles from the mouth's axis, the ground met by a ray in toward the rock's middle there.
- **Ground.** Two more rays beside the first give the ground's plane; ground steeper than about 63
  degrees off the way out is refused. The module stands along the plane's normal, turned at random
  about it.
- **No float.** Five rays down its footprint (its middle and four corners) find the ground under it;
  its base rests on the highest. It stands where at least four meet the ground within a tenth of its
  size under its base. Otherwise every gap must be within 0.3 of its size, and each gets a leg down
  to the ground; a wider gap or a ray that meets nothing refuses the place.
- **No sink.** Rays up its middle and corners and across it at two heights meet no rock: nothing of
  the rock rises through it.
- **Clear of the cave.** Its sphere, with what sinks under it, keeps clear of the mouth and the way
  in to it, of the tunnel's legs, the chamber and the shafts' outlets, of the berths outside the frame
  and of the modules placed before it.
- **Footing.** Each module stands on a footing with claws, sunk a little into the rock (the rock it is drawn on
  near the camera is finer than the one it was placed on).
- **Docking frame.** From outside the mouth inward, the first ring of rays across the axis that meets
  the throat's walls far enough off holds the frame: the way through a little wider than the tunnel,
  struts out to every other wall. The entrance is built there (see "Look"). A dent's throat is a third
  of its rim. A dent's frame is fitted to its hollow: as wide as the walls round the throat allow (a few
  rays may miss, as a dent opens wide), up to a little past the rim.
- **Berths outside.** Beside the mouth's rim, out along its axis, each on an arm from the frame, clear
  round it (for a ship of `outerShipRadiusM`) and of a straight way out; a quarter turn apart at least.
- **Berths inside.** For ships of `caveShipRadiusM` at most, as many as the type's `berths`. A tunnel's
  round its chamber (along its axes and between them, never in its middle, which is the way to every
  berth), a dent's on its hollow's floor; each clear round it, far enough from the other berths and
  from the lane (the way in to the chamber's middle) that a ship gliding to one passes the ships in
  the others, with a way from the middle to it that meets no rock. Places with a wall near behind them
  are tried first, so most berths lie against the rock where a clamp reaches them. A row of lights stands on the wall
  nearest each, and green guides along the tunnel's walls.
- **Glides.** Each berth's glide, the smooth curve in from outside its gate through its `via` to it
  (`DockPath`, as the docking flies it), and the straight line out from its gate until past the base,
  keep a ship's radius off the rock and the kit at every sample (rays round each); and no berth's ship
  stands in another's glide. A berth that fails is dropped (`berthsDropped`).
- **Clamps.** A berth with a wall or frame behind it gets a clamp: an arm (`Shared/Generation/Hulls/BerthClamp.lua`,
  built alone, so its look is its own) hinged there, reaching to just off a docked ship's hull. It is a
  moving part (`info.kind` `clamp`, rate 0) that stands open (`info.open`) until the docking closes it.
- **Piers.** A pier's port is a berth when it is clear round it and of its way out.

## Look

A base is not a station glued onto a rock, and its entrance is no jump gate: nothing of it is a ring
standing free in the mouth, nothing is lit evenly round the way in. What it looks like is the type's
`look` rules (`Rulesets.Bases.Standard`), drawn on the look's own stream:

- **Entrance** (`Hulls/Bases/Entrances`), built in the throat where the frame stands, its axis the cave's: one
  collar grown into the rock. Its inner wall is the way through, in the faction's section (a cut octagon, a
  hexagon, a square, a round), never nearer the axis than the frame's ring was, so the berths' ways out keep
  their room. From there its face runs out in rows of plating, windows and machinery to the throat's walls,
  which the frame's rays found, and a little into the rock, so its outline is the cave's own. Buttresses
  reach on into the rock, and out of its rim stands the faction's crown: blocks and lamps, blades, pylons,
  or curling horns.
- **Cut into the rock** (a den's and a hideout's entrance): set back `sink` radii of the way through
  in the throat (from the mouth where the frame stands out past it), so the rock's lip stands round
  it, its inner wall drawn out a share `rim` of the way to the throat's walls. Its faces are grimed (`grime`)
  past the hull material's wear. The arms still reach from it to the berths.
  - `blastDoor` (a den's): two thick door leaves run back into pockets over its sides, their teeth clear of
    the way through.
  - `hangarSlot` (a hideout's): a wide mouth, its door hauled up beside it in sections, containers stacked
    against the collar across from it.
  - `headframe` (a mine's): a lattice gantry rising from it out of the mouth beside the way through, a hoist
    house and its boom on it.
  Lamps (`lamp`, `lamps`) stand at drawn places round the collar, none near another; the arms out to the
  berths outside end in one each.
- **Lights.** The hull shader's light patterns include a bright white work light (`Work`) and a dim red
  and a dim amber lamp (`DimRed`, `DimAmber`, steady): a den's few lamps are dim red or amber, a mine's
  work lights bright. The tunnel's guides and the berths' rows take the look's `guide` and `berthLight`.
- **Modules.** The type's `kit` picks them: rough ones for a den or a hideout, a mine's works for an
  outpost; each in the faction's form (sections, needles, the hull material), so a faction still reads.
- **Wear.** `age` and `upkeep` are the kit's wear (`meshes` returns them as `wear`; the entity that
  draws the kit sets them, `HullMaterials.setWear`): a den's hull is old and neglected (faded, chipped,
  rusted, patched), a mine's worked but kept up. Age fades paint pale, so grime, not age, is what
  darkens a base: `grime` darkens the style's paint, accent and bare metal, lights fewer of its
  windows and weathers it (`meshes` draws the kit in that grimed material): a den's is dark, a mine's
  near its style's own.

## Fallbacks

Nothing fails; each stage falls back, and `fallbacks` counts it:

| Fallback | When |
|---|---|
| `host` = `plain`, `chunk` | the carved roll failed: the rock without a cave, then a plain chunk |
| `cave` = `dent`, `none` | no tunnel held (after the roll's re-rolls, `caveRerolls`): a hangar dent, else a surface base |
| `frame` = `loose` | no ring of rays held the frame: the frame stands just outside the mouth, its struts leaning back to the rock behind it (a cut-in entrance is still set back into the throat, from the mouth) |
| `retried` | a module stood at a later try than its first |
| `smaller` | a module stood at three quarters or about half of its drawn size, where no place held it whole |
| `struts` | struts added under modules standing off uneven ground |
| `dropped` | a module that stood nowhere (or failed to build) |
| `extraBatteries` | emplacements added to reach the type's fewest sockets |
| `socketsDropped` | slots with no deck of the kit under them, or a deck turned too far from the slot |
| `berthsShort` | berths the type asked for that found no clear place |
| `outerShort` | berths outside the frame that found no place; a surface base's berth over its modules |
| `berthsDropped` | berths whose glide met the rock or the kit, or passed another berth's ship |
| `error` | anything past the rock that failed: what is built so far is kept |

A surface base (cave `none`) gathers round a front drawn from its seed, and berths at its piers' ends,
else over its modules.

## Tests and testbed

`Gen/AsteroidBaseTest` builds every rock archetype x every hull style x three seeds (the base types in
turn), and checks that none errors; that every module stands (its footprint and
clearance re-cast on the 64³ rock, and the kit's mesh where it stands); that every berth's path out
meets neither rock nor kit and ends in open space; that each base has its type's fewest sockets; and
that the kit's shape reaches as far as the kit in far fewer triangles; and, for the first seed, that it builds
the same base again (a digest of the rock, kit, parts, sockets, ports and berths). Every entrance is built in
every form, and nothing of it stands in the way through. It logs how often each fallback was taken.

`Testbeds/AsteroidBaseGallery` shows a grid of bases (a row per style, a column per type and seed),
a turntable and a close-up looking into the mouth. Its moving parts turn (`StationMotionSystem`); its
clamps stand open. `LTHEORY_BASE_TOUR=<dir>` saves a turntable and a close-up of every base and quits.

## As a station

`AsteroidBaseConstruct.create(base, { position, rotation, world, collisionLod })` makes a base a station
entity: the kit and the rock drawn on one body (the kit first, so what reads a hull's first mesh, its
death's explosions and its weapons' line of fire, finds the station's modules), its kit worn as its
look has it (`HullMaterials.setWear` on the station and its moving parts), its moving parts (radars,
clamps) as station parts, a kinematic body whose collision is the triangles of the rock at
`collisionLod` (the 64³ level its kit was placed on by default) and the kit's shape (a decomposition would
close the cave), a warm light in a tunnel's chamber, and its berths as docking ports with traffic
control (`doc/script/docking.md`): each port's way in and size, a holding ring past the planner's safe
sphere, the guide lights. It carries an `AsteroidBase` component: its type, its rock's seed, archetype
and fingerprint, its stealth, its clearance (how far round it its traffic flies: its ports' gates and
exits and its holding rings, with a margin) and its rock's levels of detail.

`ConstructManager:createAsteroidBase` builds one in a construction scope, its handle a station's: its
hardpoints the base's sockets, its hull (`generatedMesh`) the rock's collision level and the kit as one
mesh, so its turrets' mounts are walled in by the rock as well as the kit.

### Spawning

`SpawnerSystem:spawnStation{ kind, position, owner, base = { type } }` builds a station of a kind into a
rock (`buildBase`): a base of that type from the station's seed, in its owner's style, turned as its
seed has it (or `base.rotation`), as large as its rock; armed on its sockets with a station's turrets of
its kind (`turretRadius`: their size and least pads those of its kind's station, not of its rock),
shielded and equipped as any station of its kind, and its guns' line of fire tested against the rock
and the kit. `base.hostSeed` and `base.archetype` force its rock (a saved base's).

The game builds bases only in its tasks (`FrameScheduler`): New Game's, a jump's and a load's. There all
past the rock (the kit, its placing, the berths and the sockets) is made on a worker thread from the rock's
`RAY_LOD` mesh (`AsteroidBaseGenerator:fit`, `HullJobs.fit`), and the frames are drawn meanwhile. They are
drawn too between the steps of each of the rock's levels (its volume read back, its surface, its occlusion),
the kit's occlusion (a job run `GenUtil.STEP_SECONDS` a frame), the collision mesh, the entity, the field rocks cleared and the turrets' mounts. The rock's steps are single
engine calls, each far longer than the rest (`Save/AsteroidBaseSaveTest` measures them apart). A direct
call outside a task (a test, a testbed) builds the whole base in one frame. A rock is made once while a
base uses it, not cached on disk: each base has a rock of its own.

### Levels of detail and shadows

`AsteroidBaseSystem` (at `PreRender`) gives each base's rock the coarsest level whose grid still has a
cell every `lodPixelsPerCell` pixels across it on screen, one distance per base, as the field rocks
measure theirs; the kit draws its shape alone where its detail would be under a pixel
(`RenderComponent:setLods`). Into the star's shadow map a base casts its rock's collision level
and its kit while it is large in the map, and its rock's coarser levels alone where its kit would be a
few texels. Its work each frame is timed (`frameMs`) under the profiler's `Gen.AsteroidBase`, as the
generator's is.

### Clearance

No belt or ring rock stands within a base's clearance: rocks rolled after the base (its system built
again) are cleared as they are rolled, and a base built in a field already rolled clears it then
(`AsteroidBaseSystem:clearFields`, `AsteroidFieldSystem:clearSphere`). A cleared rock keeps its place in
its field's list, so every rock keeps its index and what was mined from it; it is neither drawn, cast
into the shadow map, bucketed nor made an entity, and the field's draw is built again without it.

### Discovery

A base is a station to discovery, as large a thing as its `stealth` (a station is 1): a den (0.35) is
heard and located that share as far off.

### Saves

The station's recipe (`spawner.station`, version 2) holds `base = { type, hostSeed, archetype,
fingerprint }`; everything else is built again from the station's seed, its kind and its owner's style.
A station saved before bases (a version 1 recipe) is none; a base type gone since is reported and the
station built as one that is no base. Docking saves nothing, so a ship docked in a base's cave loads in
its berth: once the loaded world is in place, `AsteroidBaseSystem` moves the ships inside the rock out to
its holding slots, at rest, beside the base as a ship docked at any station loads beside it.

### Destroyed

A base dies as a station does (`DestructionSystem`): its last seconds' explosions go off on its kit's
plates and blow its plates and girders off, its final blast, and it burns out. Its rock stays round its
burnt kit, with its body: `AsteroidBaseSystem` puts out its lights, its chamber's and every light it
carries. Its economy goes as any station's (`SpawnerSystem:loseStation`).

`Docking/CaveDockingTest` docks ships at bases built so (`doc/script/docking.md`); `Save/AsteroidBaseSaveTest`
spawns, saves, loads, finds and destroys them.

## What later steps add

- **Placement rules**: belts, rings and ore fields in the economy plan's context, a late-drawn
  `asteroidBases` rule, dens and outposts turned into bases.
- **Live dens**: pirates docking in the cave, selling loot and launching.
