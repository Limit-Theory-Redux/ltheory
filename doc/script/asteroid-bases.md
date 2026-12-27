# Asteroid bases

In belts, rings and ore fields some stations are built into a big rock: a pirate den in a rift, hard to find; a
mining outpost on a belt's biggest body; a smuggler's hideout. Every base is dug in, as a mine is: a cut with a level
floor in the rock's broadest face, one works filling it, a way in at its floor down a tunnel to a cave. Its works back
into the walls of the cut and step down to a paved floor. Many have more: a station's body grown out of the
rock or holding it, or a band round its waist (see "What is outside the cut"). Small ships berth in the
cave, larger ones over pads in the cut and at the hulls outside. All of it is in the style of the faction that built
it, and as rough as the people who keep it.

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
| `cave` | the cave's `capsules` (its tunnel's length in bent legs), `bend`, `chamberR` (`Config.gen.asteroids.carve` fields) |
| `cut` | the cut: `long`, `wide` (half sizes), `round` (its corners), `deep`, `gate` (how far along it the way in lies), `tunnel` (that one's radius), `benches`, `benchHigh`, `benchWide` (the steps its walls go back in), `noise` (how broken they are); lengths in shares of the rock's |
| `outside` | what it has outside its cut: `pit` (nothing) or `hulls`, of a kind that suits its form (`BaseHulls`) |
| `cutBeside` | the rules of `cut` that differ for a base with something outside: a smaller cut |
| `works` | how the works stand along the cut's walls: `lotLong`, `lotDeep`, `lotGap`, `even` (both sides alike), `lining` and `bare` (how high its walls are lined, how much is left bare rock), `crossings` (galleries over the floor), and its `zones` |
| `kitUnitM` | how large a kit unit (a station's girth scale) is, metres; smaller in a narrow cut, so works fit round its way in |
| `mount` | a weapon socket's mount (role and size class) |
| `stealth` | how large a thing its signal is (a station is 1) |
| `berths`, `outerBerths` | berths in the cave (a den 2 to 4, an outpost 3 to 6), and over the pads in the cut |
| `caveShipRadiusM`, `outerShipRadiusM` | the largest ship (its radius, metres) a berth in the cave takes (fighters and haulers), and one in the cut (frigates) |
| `minSockets` | the fewest weapon sockets it has |
| `look` | how it looks (see "Look"): its way in (`entrance`), its `lamp` and how many `lamps` round the way in, its tunnel's `guide` and its `berthLight`, how `rough` it is, its hull's `age`, `upkeep` and `grime` |

A zone says what its works are for, how many it wants, whether it wants a large lot (`area`) or one near the way in
(`near`), how high it stands (a share of the cut's depth) and whether it takes the lots left over (`again`).

The types:

- **den**: a crag or a broken chunk, a narrow rift with broken walls, a blast door in its floor, a long bent tunnel to
  a small chamber; guns near the way in, stores, power and quarters, much of its walls bare rock; a faint signal
  (`stealth` 0.35), a few dim lamps.
- **smugglerHideout**: a den variant kept by independents behind a hangar door: mostly stores, containers stacked by
  the door, more berths, a slightly louder signal.
- **miningOutpost**: a large chunk or cratered body, an open pit dug in steps, a headframe over a short wide tunnel to
  a large chamber; the control over the way in, the plant on the largest lots, its power, the quarters away from both;
  it wants to be found, and is lit bright.

Elongated, metallic, shard and slab rocks have no face broad enough for a cut, so the types do not ask for them.

## The generator's stages

`AsteroidBaseGenerator:generate(seed, type, style, kind, opts)` is pure: the same arguments build the
same base. Each stage draws from a random stream of its own, so a change to one stage's draws leaves
the others' alone:

1. **Host.** The base's kind, builders, place and stealth; the rock's archetype (or `opts.archetype`),
   its radius and its seed. The rock is `AsteroidProcMesh.roll(seed, { sizeClass = "large",
   archetype, carve })`, generated once per fingerprint while a base uses it.
2. **Carve.** The cave's and the cut's parameters from the type's `cave` and `cut` rules, handed to the roll as
   `carve`. The rock digs the cut where its rim lies highest and most even (`AsteroidCuts`), smaller on a narrow face;
   boulders over it go. The rim is measured on the rock as the density shader makes it (`AsteroidSurface`), a thin
   shelf over a gap left out: on the plain lobes a rim stands where the rock's faces broke off, and the cut would lie
   open there. It rolls the tunnel from the way in at its floor; where no tunnel holds, the cut is all there is
   (`doc/script/asteroids.md`, "Carved caves"). The cave frame (`stats.cave`) gives the cut, the mouth, axis, path and
   chamber in the mesh's own coordinates.
3. **Kit.** How large a kit unit is, what the works are built of, its guns' mounts.
4. **Placement.** The cut laid out (`AsteroidBaseLayout`), rays on the rock's 64³ level (`HullRays`): see below. Then
   what it has outside its cut (`AsteroidBaseHulls`), on a stream of its own, and the berths; then each berth's glide is
   checked and its clamp built.
5. **Look.** The type's `look` rules, drawn on a stream of their own: the way in and its shape, the lamps, how rough
   the base is and its hull's wear (see "Look").

The kit's mesh is finished in the rock's coordinates (its radius `Config.gen.asteroids.radius`), so
the rock and the kit are drawn on one body at the scale of the rock's radius. The result holds:

- `host`: the rock's spec, fingerprint, LOD mesh, xform and its 64³ mesh and trimesh;
- `kit`: the kit's mesh and its shape, its moving parts (each a mesh about its pivot, its axis and rate), the
  style's station generation;
- `modules`: the works on each lot (its zone as `kind`, its base point, up, along and in from the wall, half sizes,
  height);
- `outside`: what it has outside its cut, and its `hulls`: each its `family`, its `foot` in the rock, its `axis`, its
  `size` (a body's radius in the rock's units) and where to `look` at it;
- `sockets`: weapon sockets in a station hull's shape, each on the kit's deck under its slot and facing
  as the deck does;
- `berths`: where a ship lies, its way out (unit), its path out to open space, how far round it is
  clear (the largest ship it takes), whether it is outside the cave, the wall or pad it is held from, its
  way in (`via`: its gate outside the cut, the way in's middle, then the cave's path to the
  chamber's middle), the glide
  checked along it, its clamp;
- `ports`, one per berth: where a ship lies and its way out, `maxShipRadiusM`, `outer`, `via` and the
  clamp's part: data that the docking reads, whatever the works look like;
- `traffic`: the mouth's axis and the guide lights along the tunnel (`at`, and how far `along` it);
- `cave`: the cave frame and the way in's (`frame`: centre, axis, radius, throat); `front`: the
  way the base faces (out of its cut, or a plain rock's front);
- `fallbacks`: what fell back, and how often.

`AsteroidBaseGenerator:meshes(base, lod)` gives what it is drawn with: the rock at a level in the
asteroid material with its ore, and the kit and its moving parts in the style's hull material (their
occlusion and albedo set once).

## How a cut is laid out

`CutPlan` (`Shared/Generation/Hulls/Bases`) works in kit units about the middle of the cut's floor, before anything is
built:

- **Outline.** A rectangle with rounded corners, from a slot to a round pit: the foot of the rock walls.
- **Ways of the ships.** The way in with its collar and an apron round it; the pads for the large ships, one at the far
  end from it, one at the near end or beside the first. Straight up from both stays open.
- **Lots.** The walls are divided into lots with gaps between them: the short ends first, then the long sides, or on
  through round a round pit. A lot is as deep as the ships' ways and the lots across leave it, and ends where that
  changes. An `even` cut's far side is its near one's twin. The rock rounds off a tight
  corner: rays tell whether a works in one stands in the rock as it is, and one that does not reaches further from its
  wall, or is left out.
- **Zones.** Each zone in turn takes the free lot that suits it best by its size and how near it is to the way in, so
  the control stands over the way in, the plant is the largest works and the quarters lie away from it.
- **The rim.** The ground round the cut is measured from above. No works stands much higher than the rim behind it,
  and where the rim falls away, its back is closed and runs down into the rock.

## What is built

`CutWorks` fills it, all on the surfaces the faction's stations and ships have ([hull skin](hull-skin.md)), in true size
on the kit's `kitUnitM`:

- a **floor** paved in lanes from wall to wall, open round the way in, with an apron over the lanes' ends;
- the **walls** between the lots lined and buttressed up to a coping, a share of them bare rock;
- on each lot a **works** that backs into the rock: a foot with doors or windows by its zone, tiers over it, pillars up
  its front, and its crown;
- **mains** from one lot to the next, **galleries** over the floor clear of the ships' ways, **pads** lit round;
- **gun towers** up the bare walls to the rim, until the base has its fewest sockets. A turret is built no larger than
  its pad, and the smallest pad (`leastPad`) is large enough for the base's recipe, so a base run as a large kind of
  station (a mine that is a refinery) is armed as one run as a small kind. A gun whose deck something else
  stands on or over is left out first.

Each form masses its works its own way:

| Form | A works is |
|---|---|
| industrial | chamfered blocks set back on each other, uneven to one end |
| ancient | battered tiers behind tall square pillars, windows as slits |
| crystalline | a low bed, and out of it slanted blades side by side |
| organic | a low bed, and over it scaled pods grown out of the rock, one great and lesser ones round it |

`Crowns` puts on a roof only what a works needs in the open, and that huge and set into it: a plant's furnace, vessels
or
ore hoppers, a store's tanks, a reactor's dome between banks of radiators, the control's tower and dish, quarters, guns
with a sensor turning between them. The rest is inside. What each lot is shaped by is drawn anew from
`Config/Gen/Rulesets/Bases/BaseModules.lua` (`works`, a form's own in `worksOf`).

The works and the way in are built twice by the same draws: whole, and their shape alone. The shapes make a mesh of
their own (`kit.shape`): the kit's far level and what ships collide with. A Legacy style builds in the industrial form.

## Berths

- **In the cut.** Over its pads, for ships of `outerShipRadiusM`, their way straight out, each held from its pad.
- **In the cave.** For ships of `caveShipRadiusM` at most, as many as the type's `berths`: round its chamber (along its
  axes and between them, never in its middle, which is the way to every berth), each clear round it, far enough from
  the other berths and from the lane (the way in to the chamber's middle) that a ship gliding to one passes the ships in
  the others, with a way from the middle to it that meets no rock. Places with a wall near behind them are tried first,
  so most berths lie against the rock where a clamp reaches them. A row of lights stands on the wall nearest each, and
  green guides along the tunnel's walls.
- **Without a cave** they lie over the cut's floor along its middle, and the doors of the way in are shut.
- **Glides.** Each berth's glide, the smooth curve in from outside its gate through its `via` to it
  (`DockPath`, as the docking flies it), and the straight line out from its gate until past the base,
  keep a ship's radius off the rock and the kit at every sample (rays round each); and no berth's ship
  stands in another's glide. A berth that fails is dropped (`berthsDropped`). Where none is
  left, ships lie over the cut's floor, as in a cut without a cave.
- **Clamps.** A berth gets a clamp: an arm (`Shared/Generation/Hulls/BerthClamp.lua`, built alone, so its look is its
  own) hinged on the wall or the pad behind it, reaching to just off a docked ship's hull. It is a moving part
  (`info.kind` `clamp`, rate 0) that stands open (`info.open`) until the docking closes it.

## Look

What a base looks like past its faction's form is the type's `look` rules (`Rulesets.Bases.Standard`), drawn on the
look's own stream:

- **Way in** (`Hulls/Bases/Entrances`): one collar let into the floor. Its inner wall is the way through, in the
  faction's section (a cut octagon, a hexagon, a square, a round), longer along the cut, its face plated and lit, the
  faction's crown standing round it: blocks and lamps, blades, pylons, or curling horns.
  - `blastDoor` (a den's): two thick door leaves run back into pockets over its sides, their teeth clear of
    the way through.
  - `hangarSlot` (a hideout's): a wide mouth, its door hauled up beside it in sections, containers stacked
    against the collar across from it.
  - `headframe` (a mine's): a lattice gantry over it, a hoist house running along the beam, a gallery back into the
    works.
- **Lights.** The hull shader's light patterns include a bright white work light (`Work`) and a dim red
  and a dim amber lamp (`DimRed`, `DimAmber`, steady): a den's few lamps are dim red or amber, a mine's
  work lights bright. The tunnel's guides and the berths' rows take the look's `guide` and `berthLight`.
- **Wear.** `age` and `upkeep` are the kit's wear (`meshes` returns them as `wear`; the entity that
  draws the kit sets them, `HullMaterials.setWear`): a den's hull is old and neglected (faded, chipped,
  rusted, patched), a mine's worked but kept up. Age fades paint pale, so grime, not age, is what
  darkens a base: `grime` darkens the style's paint, accent and bare metal, lights fewer of its
  windows and weathers it (`meshes` draws the kit in that grimed material): a den's is dark, a mine's
  near its style's own.

## What is outside the cut

`AsteroidBaseHulls` (`Modules/Constructs/Managers/Generators`) builds it, by the base's `outside` rule. How large, how
deep in the rock and which bodies a form builds with is in `Config/Gen/Rulesets/Bases/BaseHulls.lua`.

| Kind | What it is |
|---|---|
| `pit` | nothing: the cut is all there is |
| `grown` | a station's body as massive as the rock's end it breaks out of, about half of it still in the rock; crystalline: a cluster of straight prisms fanned out of one buried root (`Druse`) |
| `threaded` | the same at both ends of the rock, as if one shaft ran right through |
| `held` | a claw: a crescent with the rock in its middle, its talons bent over the rock from either side, none over the cut (organic only) |
| `ringed` | a wheel round the rock on struts rooted in it, ships' pads on its rim, a round ring turning beside it |
| `clasped` | a heavy band round the rock's waist, works and pads on it, gripping the rock with claws |

- **The hulls are the faction's own.** A body is one of the stations' (`StationBodies`), of the families its form
  prefers, with that body's docks, guns and moving parts. The band is `Bases/Clasp`: a section of its form's own, swept
  round the rock and built with the same rows of plates and windows; so is the wheel, `Bases/Halo`. Only its round
  rings turn, for their crews' weight, a second one the other way; the wheel and its struts are fixed to the rock.
- **The rock says where.** Rays find its ends, the plane it is slimmest in and its
  waist's outline, all clear of the cut and its ships' ways. The band follows the ground, only narrow dips filled,
  and lies where the least of it stands off the rock; its foundation's walls go down into the ground.
- **A foot goes deep.** A hull stands on the low side of the ground round it, so rock is all round its foot; braces run
  from its flanks into the ground.
- **What spins stays clear.** A ring that turns round a hull's length never meets the rock: the hull is raised until it
  does not. Other moving parts that end up inside the rock are left out.
- **Each form has its kinds** (`BaseHulls.suits`). One that does not suit it, or that the rock has no place for, gives
  way to the form's other kinds, and they to `pit` (`fallbacks.outside`).

## Fallbacks

Nothing fails; each stage falls back, and `fallbacks` counts it:

| Fallback | When |
|---|---|
| `host` = `chunk`, `plain` | the rock could not be made: a chunk with the cut, then a plain one |
| `cave` = `dent`, `none` | no tunnel held (after the roll's re-rolls, `caveRerolls`): the cut alone; on a plain rock nothing |
| `socketsDropped` | slots with no deck of the kit under them, or a deck turned too far from the slot; the works have a spare gun tower for one |
| `berthsShort` | berths the type asked for that found no clear place |
| `outerShort` | pads the cut had no room for |
| `berthsDropped` | berths whose glide met the rock or the kit, or passed another berth's ship |
| `glideMet` | what the last of those glides met, and how far along |
| `outside` | the kind asked for, where it did not suit the form or the rock had no place for it |
| `error` | anything past the rock that failed: what is built so far is kept |

## Tests and testbed

`Gen/AsteroidBaseTest` builds every rock archetype a base may have x every hull style (types and seeds in turn), and
checks that none errors; that each has its works and every one stands in the cut (rock under it and behind it, none over it, and
the kit's mesh where it stands); that every kind of base has its hulls and their feet are in the rock; that every
berth's path out meets neither rock nor kit and ends in open space; that each base has its type's fewest sockets; that
the kit's shape reaches as far as the kit in far fewer triangles; and, for some, that the same base is built again,
here and on a worker (a digest of the rock, kit, parts, sockets, ports and berths). Every entrance is built in every
form, open and shut. It logs how often each fallback was taken.

`Testbeds/AsteroidBaseGallery` shows a grid of bases (a row per style, a column per type and seed), a turntable, a
close-up of the cut, a near view of its works, the whole base (`wide`) and where its first hull meets the rock
(`hull`). `LTHEORY_BASE_OUTSIDE=<kind,...>` builds these kinds in turn. Its moving parts turn (`StationMotionSystem`);
its clamps stand open. `LTHEORY_BASE_TOUR=<dir>` saves these views of every base and quits.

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
the kit's occlusion (a job on threads of its own), the collision mesh, the entity, the field rocks
cleared and the turrets' mounts. The rock's steps are single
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
