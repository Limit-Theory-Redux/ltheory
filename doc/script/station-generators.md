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
- **The registry**: `StationGenerators`, like `HullGenerators`, ids to generators; the old generator
  stays registered as `legacy-station`.

## What a station is made of

A station is a core plus modules chosen by its job (`StationEconomyDefs` kinds):

| Kind | Modules |
|---|---|
| Power Plant | solar wings or a reactor sphere with radiators |
| Refinery | ore hoppers, tank clusters, refining towers |
| Foundry | smelter blocks with glowing vents, heat radiators |
| Outpost | a small hub, a mast, a pad |
| Colony | habitat ring or stacked habitat drums, many lit decks |

Every station has docking bays: the generator marks each bay's mouth and axis (like sockets), and the
station's `DockingPorts` come from them instead of the generic equator points, so ships glide into
real bays.

## Per style

- **Industrial**: a truss spine or hub with spokes, boxy modules bolted on, cylinders and tanks.
- **Crystalline**: faceted spires and plates round a central shard, sharp radial symmetry.
- **Alien**: a lobed central body with grown pods on stalks, blade-like vanes, pores for windows.
- **Ancient**: a monumental block base with terraced towers, inlaid panels, dense machinery.

## Steps

1. `StationGenerators` registry with `legacy-station`; `StationGenerator` builds through it, keeps
   the cache and takes the generator's docking bays into `DockingPorts`.
2. A first generator per style for the core and modules, kinds choosing modules; the ships gallery
   (or a station gallery) to look at them from several sides.
3. Style material and feature rules on stations; docking bays verified in the economy testbed (ships
   dock into the bays).
4. Variety: options per station kind, as for ships.
