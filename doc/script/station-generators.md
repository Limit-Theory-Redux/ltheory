# Station generators: plan

Stations are built today by one legacy generator (`Shared/Generation/Meshes/StationOld`) in plain
metal, whatever their faction or job, and dock ships at four points round their equator whatever
their shape. They should be built as ships are (`doc/script/ship-generators.md`): by the faction's
style, so a faction's stations and ships read as one civilisation's, and by what the station does.

## What they share with ships

- **The builder and parts**: `HullBuilder` (lofts, panels, sockets, exhausts, part tags) and
  `HullParts` (greebles, plates, vents, antennas, domes), so details match.
- **The styles**: each `HullStyleDefs` style gains a `stations` section beside its `kinds`, with the
  station generator id and params per station kind, and uses the style's `material` (the `ShipHull`
  shader: plating, paint, windows, inlays, rust) and its options, so an Industrial station is grey
  plating with orange markings like its haulers, an Alien one grown and lobed like its ships.
- **The rulesets**: the feature rules (`Config/Gen/ShipRulesets`) roll windows, markings and wear per
  station design; stations are crewed, so most have lit decks.
- **The registry**: `HullGenerators` holds the station generators beside the ships' (`station`); the
  old generator stays registered as `legacy-station`.

## What a station is made of

A station is a tall stacked spire ending in antenna needles, decks stacked round its hub like a
wedding cake, a broad thin habitat ring on spokes round the hub (a second smaller one on some), long
docking piers reaching out, and structures hanging under the lowest deck; machinery, lights and an
accent band detail it as ships are detailed. Each style builds these of its own shapes:

| Style | Spire, decks, ring, piers |
|---|---|
| Industrial | octagonal drums, a boxy ring with needles, truss piers ending in docking frames |
| Crystalline | diamond segments, faceted lens decks, a hexagonal ring, shard piers, glass tips |
| Alien | lobes and domes, a lumpy grown ring on curving spokes, pods on curving stalks |
| Ancient | terraces banded with inlay, a square ring, massive bridges with towers at their ends |

Its material is the ships' with a station's layout: windows in decks along the spire, every side
windowed; plates and windows drawn larger (true sizes fall below a pixel at a station's size); the
paint fuller and the wear lighter; its engine-tagged parts are its lights.

On it, modules by its job:

A station is a core plus modules chosen by its job (`StationEconomyDefs` kinds):

| Kind | Modules |
|---|---|
| Power Plant | reactor spheres in containment rings, radiator fins |
| Refinery | ore hoppers, tank clusters, refining towers |
| Foundry | smelter blocks with glowing vents, heat radiators |
| Outpost | a small hub, a mast, a pad |
| Colony | habitat ring or stacked habitat drums, many lit decks |

Every station has docking bays: the generator marks each bay's mouth and axis (like sockets), and the
station's `DockingPorts` come from them instead of the generic equator points, so ships glide into
real bays.

## Moving parts, lights and drones

A station is not static. `HullBuilder:part(pivot, axis, info, build)` builds a **moving part**. It
shares the hull's space, size and snapping, but `finish` writes it into a mesh of its own about its
pivot (`getParts`). Mounts never snap onto a moving part. `StationGenerator` gives each part the
hull's shading and draws it as a child entity (`StationPartEntity`). The station's body collides as
the hull with its parts at rest. `StationMotionSystem` turns the parts about the station's axis, in
closed form from the sim clock:

- **Habitat rings** turn at the rate that pulls 0.3–1 g at their rim (`sqrt(g / r)`), each its own
  way. Piers keep clear of the space a ring, its spokes and its needles sweep. The two bays that were
  on the ring's rim now sit beside the first piers' ends, and keep their place in the port list (a
  save holds a docked ship's port by its number).
- **A radar** stands on the top deck's face, on `x = 0`, where no mount pair stands. Its bar turns at
  a steady rate.

**Lights** are tagged `Tag.Light` plus a pattern (`HullBuilder.Light`). The hull shader's `navLight`
draws each pattern on the shaders' time (`shaderTime`, simulated seconds from `Renderer:setShaderTime`):
- steady lights;
- red and amber beacons (every fourth light of a row);
- white strobes on the spire's tips;
- green guide lights round every bay.

**Drones** (`StationDroneSystem`) fly between a station's bays, only for the stations near the camera.
They are bodies drawn only, from a capped pool. Each flies an arc round the station's axis that swings
out past the piers' ends, and waits out of sight in each bay.

`Testbeds/StationLife` checks the parts' pivots, axes and rates and the drones' flight, and takes
captures from down the axis, across it or from far off.

## Per style

- **Industrial**: a truss spine or hub with spokes, boxy modules bolted on, cylinders and tanks.
- **Crystalline**: faceted spires and plates round a central shard, sharp radial symmetry.
- **Alien**: a lobed central body with grown pods on stalks, blade-like vanes, pores for windows.
- **Ancient**: a monumental block base with terraced towers, inlaid panels, dense machinery.

## Steps

1. Station generators in `HullGenerators` with `legacy-station`; `StationGenerator` builds through
   it, keeps the cache and takes the generator's docking bays into `DockingPorts`.
2. A first generator per style for the core and modules, kinds choosing modules; the ships gallery
   (or a station gallery) to look at them from several sides.
3. Style material and feature rules on stations; docking bays verified in the economy testbed (ships
   dock into the bays).
4. Variety: options per station kind, as for ships.
