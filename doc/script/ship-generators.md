# Ship generators: plan

How ship hulls are made: a registry of hull generators, picked by id, the old ones kept beside new
ones learned from three prototype pages (flame profiles, industrial fighters, fractal extrusions).

## What there is

Every hull comes through the registry below: the old generators under their own ids beside the new
ones, and one create path for every ship type that builds the entity, the rigid body (a convex
decomposition of the mesh) and the ship data. A design's mesh, collision shape and mount sockets are
made once and shared by its ships. Ship kinds are built in their faction's style (`HullStyleDefs`),
and their weapons go on the hull's sockets (`HullMountDiscovery`).

## The prototypes, and what is taken from them

| Prototype | Technique | Taken as |
|---|---|---|
| Hull constructor (`gen4.html`) | An IFS "flame" profile (two affine maps, presets: bifurcated, classic, serrated, bulbous, plasma; noise, taper) gives radius along the length; revolved into a spindle or extruded flat | `FlameProfile` (seeded, binned into a smooth radius curve), the revolve and the bevelled extrusion cross-sections |
| Industrial fighter (`Initial Fighters…`) | The flame profile revolved with prism sides (3, 4, 6, 8), chamfer steps (radius quantised), clamped mid-body cylinders, an angled cut, swept wings; hardpoints on the wing tips | Cross-section kinds and modifiers; wings as lofted panels; hardpoints as mount sockets |
| Fractal flame engine (`satellite-beacon…`) | Flame variations (linear, sinusoidal, spherical, swirl, horseshoe, polar) bend a base curve into a mirrored outline, extruded with a bevel, then a modifier stack (wedge taper, armour ribs, flat belly and dorsal ridge, "Mandelbrot" thickening, 3-axis scale) | `FractalOutline`, and the modifier stack |

The prototypes draw point clouds and strut lattices (two of them) or a three.js extrusion; the game
needs closed triangle meshes, for drawing and for the collision shape. So every generator builds a
closed **loft**: rings of a cross-section along the length, joined, with end caps. Randomness comes
from the seed (the pages use `Math.random`), so a design is the same every time.

## The system

- `HullGenerators` (registry): id → generator `{ id, generate(seed, params) → { mesh, sockets, generator } }`.
  Registered: the old ones under their own ids (`legacy-fighter`, `legacy-basic`, `legacy-capital`,
  `layered-capital`) and the new ones (`flame-revolve`, `flame-extrude`, `industrial`,
  `fractal-extrude`, `hard-surface`, `organic`, `ancient`, `drone`), beside the station and gate
  generators (`station`, `legacy-station`, `gate`).
- `ShipGenerator` builds from `config.generation.id` through the registry; without one it uses the
  ship type's legacy generator (`legacy-fighter`, `legacy-basic`, `legacy-capital`).
- One create path for every type: meshes cached per (generator, seed, params), the sockets kept.
- Building blocks in `Shared/Generation/Hulls`: `FlameProfile`, `FractalOutline`, `HullShapes`
  (cross-sections of circles, prisms, bevelled slabs or outlines, chamfer steps, and the modifiers:
  taper, ribs, dorsal and ventral scale, thickening, cut), `HullBuilder` (rings → closed lofts, wings
  as panels, sockets), `HullParts` (engines, canopy or bridge, fin, greebles) and `HullCommon`
  (sockets from hardpoints).
- The new generators follow the prototypes' maths and defaults (every flame point a ring of its own,
  radius u × 8, the outline about 7 by 10), lengthened to the prototypes' longest (40) so the hulls are
  slender; the mesh is faceted (every triangle its own normal), as the prototypes draw it.
- Meshes come out the size of the legacy fighter (a radius of 1, length along z, nose at −z, the
  engine's forward), so the hull scales (`Config.game.shipHulls.scale`) mean what they did.
- `Testbeds/ShipGenerators`: a gallery of every generator and preset side by side, or of the styles
  (`LTHEORY_GALLERY_STYLES=1`), each kind at its size in the game; `LTHEORY_GALLERY_ZOOM`, `_PITCH`,
  `_YAW` and `_TURN` show a hull from every side.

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

Which of these a design has is rolled from a ship-generation ruleset (`Config/Gen/ShipRulesets`), in
the rule format of the system rulesets: defaults, then the style's rules, then the kind's (windows and
how many are lit, decks, bridge windows, canopy, markings, weathering, scratches).

Generators tag what they build in the vertices' second texture coordinate (`HullBuilder.Tag`): the
main body (windows go there and nowhere else), a bridge, a canopy, inlays and engine nozzles.

## Phases

1. **Built.** Registry with the old generators, one create path with the cache, building blocks, the
   four new generators, the gallery testbed (`LTHEORY_GALLERY_ONLY` picks generators).
2. **Built.** Ship kinds use them through the styles (`HullStyleDefs`); fighters' guns on their wing
   hardpoints (on the fore body without wings); frigates' mounts on their decks; the mounts placed on
   the hull's sockets (`HullMountDiscovery`).
3. **Built.** Stations, from a station generator of their own (`station`, `StationHull`): see
   [Station generators](station-generators.md).

## Sizes

A hull's radius is `Config.game.shipHulls.scale`, by hull class, in game units (one shows as 10 km):
Solo 15 m (the player's ship and fighters, some 30 m long), Small 25 m (haulers, miners, bombers),
Compact 45 m, Medium 90 m (frigates), Large 400 m and VeryLarge 1 km (capital ships, 800 m to 2 km
long). A station's radius comes from its kind's `radiusM` range (`StationEconomyDefs`), drawn by its
seed (`SpawnerSystem:stationRadiusM`): outposts 400–700 m, factories about 1 km, colonies and power
plants up to 2.5 km, shipyards, which build capital ships, 2.5–4 km. `Tests/Core/ScaleProbe` logs the
sizes of a running game.
