# Ship generators: plan

How ship hulls are made: a registry of hull generators, picked by id, the old ones kept beside new
ones learned from three prototype pages (flame profiles, industrial fighters, fractal extrusions).

## What there is now

`ShipGenerator` picks a generator by ship type: `ShipFighter.Standard` for a fighter,
`ShipBasic.Tube` for a basic ship, and for a capital `ShipCapital.Sausage` or, when
`config.generation.id` is `layered-capital`, `CapitalHullGenerator`. Three near-identical create
functions build the entity, the rigid body (a convex decomposition of the mesh) and the ship data.
Only fighters cache their mesh per design; a capital's mesh and collision shape are made again for
every ship, and a fighter's mount sockets are dropped.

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
  `fractal-extrude`).
- `ShipGenerator` builds from `config.generation.id` through the registry; without one it picks by
  ship type as before, so every existing caller keeps its hull.
- One create path for every type: meshes cached per (generator, seed, params), the sockets kept.
- Building blocks in `Shared/Generation/Hulls`: `FlameProfile`, `FractalOutline`, `HullLoft` (rings
  of circles, prisms, bevelled slabs or outlines → closed mesh), `HullModifiers` (taper, ribs, dorsal
  and ventral scale, thickening, chamfer, cylinder clamp, cut), wings, and sockets from hardpoints.
- The new generators follow the prototypes' maths and defaults (every flame point a ring of its own,
  radius u × 8, the outline about 7 by 10), lengthened to the prototypes' longest (40) so the hulls are
  slender; the mesh is faceted (every triangle its own normal), as the prototypes draw it.
- Meshes come out the size of the legacy fighter (a radius of 1, length along z, nose at −z, the
  engine's forward), so the hull scales (`Config.game.shipHulls.scale`) mean what they did.
- `Testbeds/ShipGenerators`: a gallery of every generator and preset side by side, to look at and
  compare.

## Ship classes

`ShipKindDefs` names each kind's generation (an id and parameters): fighters an industrial hull with
wings and their guns on the wing hardpoints, haulers a bulbous flame extrusion, miners a hexagonal
industrial hull with a clamped mid-body, frigates a fractal extrusion with ribs and a dorsal ridge.
The old generators stay available by id.

## Phases

1. **Built.** Registry with the old generators, one create path with the cache, building blocks, the
   four new generators, the gallery testbed (`LTHEORY_GALLERY_ONLY` picks generators).
2. Ship kinds use them; fighters' guns on their wing hardpoints; frigates' mounts on their decks.
3. Stations from `flame-revolve` (later).
