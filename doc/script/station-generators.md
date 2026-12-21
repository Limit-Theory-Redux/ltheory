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

## Stations grown from a grammar

A station kind with grammars (`Rulesets.Stations.Standard.grammar`: the works and factories, Colony and PowerPlant) is
grown from one of them, drawn by weight from its seed (`StationHull:grow`; doc/script/hull-grammars.md). The grammars
(`StationGrammars`) build from archetypes: a core with wheels (Wheel), a hub with pylons (Hub), a stack of wheels
(Stack), two great wheels on one core (Twin), a reactor with radiators (Reactor) and a flat flight deck with booms
ending in hangars, landing rings or sensor arrays (Deck). Each builds rough or elegant by its style's finish (`finish`),
in the style's shape language. A deck is laid in its system's plane. The station is built in metres, so its hangars fit
the ships that dock there; each hangar reserves its way in and is a port with green guides. A test grows every station
from one grammar with `LTHEORY_STATION_GRAMMAR=<name>`, or from none with `0`. The scale chart draws these stations in
plan view (looking down their axis).

Stations of one style differ by seed in more than shape: the ship ruleset's station rules
(`Config.Gen.ShipRulesets.StandardShips`, `stations`) roll each one's paint tone and warmth and its plate
size round its style's, and its kind's rules (`stationKinds`) how grimy and how brightly lit it is, ore
works and dens worn, colonies kept clean and lit on more decks. `StationKitTest` checks the variety: a
kind's grown stations keep their silhouettes apart over seeds in every form, each form builds a seed apart,
and paint, plates and wear spread. `Testbeds/StationGallery` lays one kind out in every style from several
seeds, for the eye.

Stations can also be laid out in modules, by what they run ([Station layouts](station-layouts.md)). That path is
opt-in, and its modules are stand-in blocks.

## What a station is made of

A station is a stacked spire ending in antenna needles, decks stacked round its hub like a wedding
cake, a broad habitat ring on spokes round the hub (a second smaller one on some), and its bulk:
columns of modules round the spire above and below the decks and rings, as far out as the rings.
Docking piers are connectors out through gaps in the bulk to hangars. Machinery, lights and an accent
band detail it as ships are detailed. Each style builds these of its own shapes:

| Style | Spire, decks, ring, piers |
|---|---|
| Industrial | octagonal drums, a boxy ring with needles, enclosed corridors braced by booms |
| Crystalline | diamond segments, faceted lens decks, a hexagonal ring, shard piers, glass tips |
| Alien | lobes and domes, a lumpy grown ring on curving spokes, curving stalks |
| Ancient | terraces banded with inlay, a square ring, massive bridges |

**It reads at its size.** A station is kilometres across, so it is built as a mass, not a frame: in
side view about half its box is solid (`Testbeds/ScaleChart` measures each kind). Its detail comes at
three scales:
- modules of a hundred metres or more;
- machinery of about ten metres on their faces;
- windows of a few metres, at their true size.

Its hangars are sized in metres from the radius the station is spawned at (its kind's `radiusM`). Their
mouths take the largest ship a port takes (larger ones use the berths), whatever the station's size.

Its material is the ships' with a station's layout: windows in decks along the spire, every side
windowed. Its plates and metal are drawn larger, since true-size plates would be a mosaic below a pixel.
Its windows and decks keep their true size, because they show its scale. Its sections are busier or
quieter. Where its panes are smaller than a pixel, blocks of them are lit or dark instead, as many lit
as the panes would be on average, so far-off windows hold still. The paint is fuller and the wear
lighter, and its engine-tagged parts are its lights.

A station's bulk houses what it runs. Its production modules (`StationEconomyDefs` kinds, of
`ProductionModuleDefs` types) go through the station ruleset (`Config/Gen/Rulesets/Stations`). Each
module type gives the looks of the hull modules that house it, by weight, and the features it adds.
Each column of the bulk draws one of the station's modules (by size) and then that module's look. So a
station of a new kind, or one that grows a module, is built of what it runs without code:

| Look | What it houses | Industrial | Crystalline | Alien | Ancient |
|---|---|---|---|---|---|
| habitat | crew, farms, settlements | octagonal drums | diamond segments | lobes | terraces |
| works | production halls | boxes | diamond prisms | clusters of domes | boxes banded with inlay |
| tanks | refining, storage | octagonal tanks | faceted tanks | round pods | square tanks |
| power | power, cooling | a mast with panels | glass panels | grown fins | slabs edged with inlay |

| Feature | Added by | What it builds |
|---|---|---|
| reactor | a reactor | a reactor sphere in containment rings in place of one end's needles (some at both ends), radiator fins |
| smelter | foundries, fabricators, electronics works, assembly halls | a smelter and long radiator fins on the upper spire |
| frame | a drydock | an open build frame as long as a capital hull in place of a column |

An outpost has a shorter spire, one deck, one pier and its bulk close round it. A colony has a second
habitat ring and more decks.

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
| `pier`, `hangar` | a docking pier out to its bay, or a connector out to a hangar sized in metres; marks the port |
| `bulk`, `module`, `buildFrame` | the module columns round the spire, a module in its look and the style's shapes, a drydock's build frame |
| `habitatPart`, `habitat`, `habitatDetail` | a habitat ring's moving part, the ring on its spokes with needles, its machinery and lights |
| `deckDetail`, `scatter`, `strobe`, `bayLights`, `cube`, `box` | machinery, lights and guides |
| `pod` | a structure hanging under a deck |
| `reactor`, `tanks`, `smelter` | a power plant's reactor, a refinery's tank cluster, a foundry's smelter block (radiator fins) |
| `radar` | the radar mast and its turning bar |
| `hardpoints` | the weapon sockets in mirrored pairs on the decks |
| `footing`, `strut` | a drum a module stands on, a support strut (asteroid bases, `doc/script/asteroid-bases.md`) |
| `block`, `orientedBox`, `bar`, `lattice`, `stripes` | a block of eight corners, a box turned any way, a square bar, a lattice girder, hazard stripes |
| `blastDoor`, `hangarSlot`, `headframe` | an asteroid base's entrance cut into its cave's throat: a bulkhead out to the walls round a slot (a den's and a hideout's set back in the throat, outlined to its rim, uneven and grimed), and a blast door's leaves and broken lintel, a hangar's raised door sections and containers, or a mine's gantry |

A piece builds alone in its local frame and returns the footprint of what it added: `{min, max, center,
radius}`, the box of its vertices and the sphere about it (nil when it adds none). It draws from the
context's random stream in the order of its code, so a seed keeps its station. `Gen/StationKitTest` holds
the proof: every form x station kind x three seeds is hashed (mesh, moving parts, sockets, ports)
against golden digests, and each piece builds alone with a footprint. A change to how stations look
takes new digests (`LTHEORY_STATION_KIT_DUMP`).

## Moving parts, lights and drones

A station is not static. `HullBuilder:part(pivot, axis, info, build)` builds a **moving part**. It
shares the hull's space, size and snapping, but `finish` writes it into a mesh of its own about its
pivot (`getParts`). Mounts never snap onto a moving part. `StationGenerator` gives each part the
hull's shading and draws it as a child entity (`StationPartEntity`). The station's body collides as
the hull with its parts at rest. `StationMotionSystem` turns the parts about the station's axis, in
closed form from the sim clock:

- **Habitat rings** turn at the rate that pulls 0.3–1 g at their rim (`sqrt(g / r)`), each its own
  way. Piers and the bulk keep clear of the space a ring, its spokes and its needles sweep. The two
  bays that were on the ring's rim now sit in the sides of the first hangars, and keep their place in
  the port list (a save holds a docked ship's port by its number). A hangar stands out past the bulk,
  so the ways into its bays are clear.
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

`Testbeds/StationLife` checks the parts' pivots, axes and rates and the drones' flight. It takes captures
from down the axis, across it, from far off or out along a port.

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
