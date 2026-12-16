# Asteroid bases

In belts, rings and ore fields some stations are built into a big rock: a pirate den in a hollow
crag, hard to find; a mining outpost on a belt's biggest body; a smuggler's hideout. A base is a
large carved asteroid (its host), a lit docking frame round its cave's mouth, berths in its chamber,
and station-kit modules standing on the rock around the mouth, all in the style of the faction that
built it.

`AsteroidBaseGenerator` (`Modules/Constructs/Managers/Generators`) builds one from a seed, a base type,
a hull style and a station kind. `Testbeds/AsteroidBaseGallery` shows them; `Gen/AsteroidBaseTest`
checks them.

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
| `berths`, `outerBerths` | berths in the cave, and outside on the docking frame |
| `minSockets` | the fewest weapon sockets it has |

The types:

- **den**: a crag or a broken chunk, a long bent tunnel to a small chamber, a habitat block, a mast
  and guns low round the mouth; a faint signal (`stealth` 0.35).
- **smugglerHideout**: a den variant kept by independents: a little more room (storage tanks, more
  berths), a slightly louder signal.
- **miningOutpost**: a large chunk or cratered body, a short wide tunnel to a large chamber with light
  shafts, industrial modules spread over the rock (a smelter, tanks, a reactor), a sensor tower and
  piers; it wants to be found.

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
   own from `StationKit` pieces in the style's form (`Shared/Generation/Hulls/BaseModules.lua`):

   | Module | Built of |
   |---|---|
   | `hab` | a short spire, one or two lit decks with machinery, a needle with a strobe; a socket on its top deck |
   | `tower` | a slim mast, a small deck and a radar whose bar turns (a moving part) |
   | `tanks` | a tank cluster round a core on a footing; a socket on the core |
   | `smelter` | a smelter block round a core, long radiator fins above it |
   | `reactor` | a reactor sphere in containment rings, radiator fins |
   | `antenna` | a long needle with a strobe, short ones round its foot |
   | `battery` | a low drum with a socket on its face and lights round its rim |
   | `pier` | a block and the style's docking pier out to its berth (a port) |

   A Legacy style builds in the industrial form.
4. **Placement.** Rays on the rock's 64³ level (`HullRays`): see below. The docking frame first,
   with the berths outside it, then the modules (the large first), then the berths inside.

The kit's mesh is finished in the rock's coordinates (its radius `Config.gen.asteroids.radius`), so
the rock and the kit are drawn on one body at the scale of the rock's radius. The result holds:

- `host`: the rock's spec, fingerprint, LOD mesh, xform and its 64³ mesh and trimesh;
- `kit`: the kit's mesh, its moving parts (each a mesh about its pivot, its axis and rate), the
  style's station generation;
- `modules`: where each stands (its base point, up, sideways axes, half sizes, height, struts);
- `sockets`: weapon sockets in a station hull's shape;
- `berths`: where a ship lies, its way out (unit), its path out to open space, how far round it is
  clear, whether it is outside the cave, the wall its lights stand on; `ports`, one per berth;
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
  size under its base. Otherwise every gap must be within 0.3 of its size, and each gets a strut down
  to the ground; a wider gap or a ray that meets nothing refuses the place.
- **No sink.** Rays up its middle and corners and across it at two heights meet no rock: nothing of
  the rock rises through it.
- **Clear of the cave.** Its sphere, with what sinks under it, keeps clear of the mouth and the way
  in to it, of the tunnel's legs, the chamber and the shafts' outlets, of the berths outside the frame
  and of the modules placed before it.
- **Footing.** Each module stands on a footing sunk a little into the rock (the rock it is drawn on
  near the camera is finer than the one it was placed on).
- **Docking frame.** From outside the mouth inward, the first ring of rays across the axis that meets
  the throat's walls far enough off holds the frame: a ring in the style a little wider than the
  tunnel, struts out to every other wall, green guides round its inner rim, red and amber beacons round
  its outer one. A dent's throat is a third of its rim.
- **Berths outside.** Beside the mouth's rim, out along its axis, each on an arm from the frame, clear
  round it and of a straight way out; a quarter turn apart at least.
- **Berths inside.** A tunnel's in its chamber (its middle, then along its axes), a dent's in its
  hollow; each clear round it, with a path out through the chamber's middle and back along the tunnel
  past the mouth that meets no rock. A row of lights stands on the wall nearest each, and green
  guides along the tunnel's walls.
- **Piers.** A pier's port is a berth when it is clear round it and of its way out.

## Fallbacks

Nothing fails; each stage falls back, and `fallbacks` counts it:

| Fallback | When |
|---|---|
| `host` = `plain`, `chunk` | the carved roll failed: the rock without a cave, then a plain chunk |
| `cave` = `dent`, `none` | no tunnel held (after the roll's re-rolls, `caveRerolls`): a hangar dent, else a surface base |
| `frame` = `loose` | no ring of rays held the frame: it stands just outside the mouth, its struts leaning back to the rock behind it |
| `retried` | a module stood at a later try than its first |
| `struts` | struts added under modules standing off uneven ground |
| `dropped` | a module that stood nowhere (or failed to build) |
| `extraBatteries` | emplacements added to reach the type's fewest sockets |
| `berthsShort` | berths the type asked for that found no clear place |
| `outerShort` | berths outside the frame that found no place; a surface base's berth over its modules |
| `error` | anything past the rock that failed: what is built so far is kept |

A surface base (cave `none`) gathers round a front drawn from its seed, and berths at its piers' ends,
else over its modules.

## Tests and testbed

`Gen/AsteroidBaseTest` builds every rock archetype x every hull style x four seeds (the base types in
turn), each twice, and checks that none errors; that every module stands (its footprint and
clearance re-cast on the 64³ rock, and the kit's mesh where it stands); that every berth's path out
meets neither rock nor kit and ends in open space; that each base has its type's fewest sockets; and
that the same seed builds the same base (a digest of the rock, kit, parts, sockets, ports and berths).
It logs how often each fallback was taken.

`Testbeds/AsteroidBaseGallery` shows a grid of bases (a row per style, a column per type and seed),
a turntable and a close-up looking into the mouth. Its moving parts turn (`StationMotionSystem`).
`LTHEORY_BASE_TOUR=<dir>` saves a turntable and a close-up of every base and quits.

## What later steps add

- **Cave docking**: ports with paths through the tunnel, glides slower inside, a size filter that sends
  frigates and larger to the outer berths.
- **Spawning and saves**: a base spawned as a station (its trimesh collision of the 64³ rock and the
  kit, its sockets armed, its parts as station parts), an `AsteroidBase` component and system (LOD
  swaps), a save record that rebuilds it from its seed, belt rocks kept out of its clearance, its
  stealth in discovery.
- **Placement rules**: belts, rings and ore fields in the economy plan's context, a late-drawn
  `asteroidBases` rule, dens and outposts turned into bases.
- **Live dens**: pirates docking in the cave, selling loot and launching; the base fighting, burning
  and dying like any station.
