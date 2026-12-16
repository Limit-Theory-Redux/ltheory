# Station generators: plan

Stations are built as ships are (`doc/script/ship-generators.md`): by the faction's style, so a
faction's stations and ships read as one civilisation's, and by what the station does. A style's
station generator (`StationHull`) builds them; a style without one (Legacy) keeps the old generator
(`Shared/Generation/Meshes/StationOld`), in plain metal, docking ships at four points round its
equator.

## What they share with ships

- **The builder and parts**: `HullBuilder` (lofts, panels, sockets, exhausts, part tags) and
  `HullParts` (greebles, plates, vents, antennas, domes), so details match.
- **The styles**: each `HullStyleDefs` style but Legacy has a `stations` section beside its `kinds`:
  the station generator id and its params, given the station kind
  (`HullStyleDefs.stationGenerationOf`). A station takes the style's `material` (the `ShipHull`
  shader: plating, paint, windows, inlays, rust), so an Industrial station is grey plating with
  orange markings like its haulers, an Alien one grown and lobed like its ships.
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

A station is a core plus modules chosen by its job (`StationEconomyDefs` kinds):

| Kind | Modules |
|---|---|
| Power Plant | a reactor sphere in containment rings in place of one end's needles (some at both ends), radiator fins |
| Refinery | tank clusters round the lower spire (ore works as well) |
| Foundry | a smelter block and long radiator fins on the upper spire (fabricators, parts factories and shipyards as well) |
| Outpost | a shorter spire, one deck, one pier |
| Colony | a second habitat ring and more decks |

Every generated station has docking bays: the generator marks each bay's mouth and axis (like
sockets), and the station's `DockingPorts` come from them instead of the generic equator points, so
ships glide into real bays.

## The station kit

`StationKit` (`Shared/Generation/Hulls/StationKit.lua`) holds the pieces `StationHull` is composed of,
each built through a `HullBuilder` (`part`, `socket`, `port`) in the shape of the context's style
(`StationKit:context(builder, rng, form, H, R)`):

| Piece | What it builds |
|---|---|
| `segment`, `deck`, `needle` | a spire segment, a deck round the spire, an antenna needle |
| `pier` | a docking pier out to its bay; marks the port |
| `habitatPart`, `habitat`, `habitatDetail` | a habitat ring's moving part, the ring on its spokes with needles, its machinery and lights |
| `deckDetail`, `scatter`, `strobe`, `bayLights`, `cube`, `box` | machinery, lights and guides |
| `pod` | a structure hanging under the lowest deck |
| `reactor`, `tanks`, `smelter` | a power plant's reactor, a refinery's tank cluster, a foundry's smelter block (radiator fins) |
| `radar` | the radar mast and its turning bar |
| `hardpoints` | the weapon sockets in mirrored pairs on the decks |
| `footing`, `strut` | a drum a module stands on, a support strut (asteroid bases, `doc/script/asteroid-bases.md`) |
| `block`, `orientedBox`, `bar`, `lattice`, `stripes` | a block of eight corners, a box turned any way, a square bar, a lattice girder, hazard stripes |
| `blastDoor`, `hangarSlot`, `headframe` | an asteroid base's entrance cut into its cave's throat: a bulkhead out to the walls round a slot (a den's and a hideout's set back in the throat, outlined to its rim, uneven and grimed), and a blast door's leaves and broken lintel, a hangar's raised door sections and containers, or a mine's gantry |

A piece builds alone in its local frame and returns the footprint of what it added: `{min, max, center,
radius}`, the box of its vertices and the sphere about it (nil when it adds none). It draws from the
context's random stream in the order of its code, so `StationHull` composing the pieces in one order draws
what the monolithic builder did, and a seed keeps its station. `Gen/StationKitTest` holds the proof: every
form x station kind x three seeds is hashed (mesh, moving parts, sockets, ports) against golden digests
taken before the pieces were extracted, and each piece builds alone with a footprint.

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

1. **Built.** Station generators in `HullGenerators` with `legacy-station`; `StationGenerator` builds
   through it, keeps the cache and takes the generator's docking bays into `DockingPorts`.
2. **Built.** One generator (`StationHull`) in each style's form for the core and modules, kinds
   choosing modules; the ships gallery shows them from several sides (`LTHEORY_GALLERY_STATIONS=1`).
3. **Built.** Style material and feature rules on stations; ships dock into the bays.
4. Variety: options per station kind, as for ships. Open: a design varies with its seed (the spire's
   segments, the decks, a hub, hammerhead or wheel layout, a second ring by chance, the piers and
   hanging structures) and its kind's modules, but the styles' `stations` sections give no
   `variants` or `options`.
