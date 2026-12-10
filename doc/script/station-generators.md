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
