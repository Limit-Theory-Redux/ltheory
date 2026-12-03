# Asteroid debris

Small rocks, gravel and dust round the camera inside an asteroid belt or ring. A field's own rocks
are 0.5–50 km across and tens of kilometres apart (one game unit is 10 km), so at ship scale a field
would be mountains with empty space between. The debris fills that space where the camera is, and
only there.

The system is `AsteroidDebrisSystem` (`script/Modules/CelestialObjects/Systems/`), its state the
`AsteroidDebris` component on one render entity; the config is
`script/Config/Render/AsteroidDebrisConfig.lua` (`Config.render.asteroidDebris`). The game enables
it for every game; **Settings > Graphics > Asteroid Detail** picks Off, Low, Medium (the default) or
High.

## What is drawn

| Layer | Sizes | Seen out to | Drawn as |
|---|---|---|---|
| Boulders | 30–250 m | 10 km | opaque rocks, the field's small shapes, a finer mesh within 1.5 km |
| Rocks | 3–30 m | 2.5 km | the same, a finer mesh within 300 m |
| Gravel | 0.5–5 m | 500 m | the same, coarse meshes |
| Motes | specks | 125 m | additive streaks, lit by the star |

The rocks are the field's own: the small (then medium) variants of its palette
(`AsteroidVariantSet`, see [Asteroids](asteroids.md)), with their surfaces, so a metal-rich belt's
gravel is metal-rich and an icy ring's is icy. Each rock is squashed, turned and tinted on its own,
so a handful of meshes make every rock different. They go through the deferred lighting like any
opaque mesh: lit by the star, shaded by the star's shadow map (the big rocks' shadows fall on them),
by SSAO and the planets' shadows, and seen through the space fog. At High they also cast into the
shadow map's cascade round the ship (`shadowCascadeMax`): the rocks more than two texels of it
across.

The motes are the field's dust as specks: the colour of its regolith, lit by the star with a forward
lobe (they glint looking toward the star), dark in the shade of the big rocks near the camera (a ray
to the star against each), and streaking with the camera's motion. They add to the space dust of
the speed effects (`SpaceDustEntity`), which is everywhere; these are only in fields.

## Where the rocks are

Nothing is stored per rock. Each layer is a cube of slots `cell` wide that wraps round the camera,
as the space dust's does: each slot has a place in the unit cube, and the copy of it nearest the
camera is drawn. That copy is the slot's lattice cell (`include/asteroid_debris.glsl`, `dbCopy`), so a
copy is the same rock while it is in view, and size, turn, spin, squash and tint are hashes of the
slot and its cell. A rock shrinks away over the last 30% of half the cube, before its slot wraps.

How much of the field is at a rock decides whether it is there:

- **The band**: the field's density across its band and plane, as
  `AsteroidBeltDataComponent:densityAt` lays out its rocks (and the shaft dust). A place has all of
  it from 30% of the band's peak (`bandFull`), so only the band's rims thin out.
- **Clusters**: two octaves of value noise on a world lattice (20 km and 5 km cells), from the exact
  cell numbers (so it does not shimmer far from the origin) and the same in every layer, so gravel
  gathers where the boulders do. Between clusters a field keeps `floor` (30%) of its density.
- **Rubble round the big rocks**: the 16 field rocks nearest the camera (the ones
  `AsteroidFieldSystem` spawned as entities) add density falling off over 0.6 of their radius plus
  3 km beyond their surface; nothing is inside them.

Each slot has a rank in its box; a rock grows from nothing as the density passes its rank, so
clusters thin out into ever smaller rocks rather than ending at a line. The rocks also keep clear of the player's ship (none within 1.5 of its radius, all from twice
that) and thin out when the camera moves faster than a few of the layer's cubes a second (a cube
flown through in a frame would be a new set of rocks every frame).

## Cost

All of it is drawn by the GPU from a list of slot indices: one instanced draw per layer, shape and
LOD (at most 3 × 6 × 2), plus the motes' one mesh. The vertex shader places each rock; a slot that is
not there collapses to a point. Every vertex places its own rock, so the shader checks the cheap
things first (past the rim, at the ship) and evaluates the cluster noise only where a rock could
still be there.

Per frame the CPU finds the fields round the camera (`AsteroidFieldSystem:dustFieldsNear`) and, a
few times a second, the big rocks nearest it; then it culls each layer's cube in boxes (`buckets`³
of them): boxes past the rim or out of the view are dropped, boxes near the camera also go to the
finer mesh's list, and of each kept box only the slots whose rank the field's density here can
reach are listed (copied in runs, not per rock). Outside a field nothing is drawn and the CPU does
no more than the field lookup.

Quality sets the slots per layer, the meshes' LODs, the motes, the number of shapes and whether the
rocks cast shadows:

| Quality | Boulders | Rocks | Gravel | Motes | Shapes | Casts |
|---|---|---|---|---|---|---|
| Low | 700 | 900 | 600 | 600 | 3 | no |
| Medium | 1400 | 1800 | 1400 | 1400 | 4 | no |
| High | 2600 | 3200 | 2600 | 2600 | 6 | yes |

**Measured** on an M1 Air at 1920×1080, in the default system's belt well inside its band
(`Testbeds/AsteroidDebris`, `LTHEORY_DEBRIS_SHOT=core`), each quality's average GPU frame time
against the same view without debris (about 42 ms there), phases of 170 frames:

| Quality | GPU time added | CPU time (the system's frame) |
|---|---|---|
| Low | +0.6 ms | 0.23 ms |
| Medium | +2.2 ms | 0.26 ms |
| High | +2.8 ms | 0.28 ms |

The phases scatter by about ±1.3 ms on that machine, so read these as rough. Outside a field the
cost is the field lookup alone.

## Testbed

`Testbeds/AsteroidDebris` starts the default scenario (the player's ship next to a belt rock) with
the HUD hidden:

- `LTHEORY_DEBRIS_SHOT=ship|sun|rock|wide`: the ship with the star to one side, the ship against the
  star, the nearest big rock and its rubble, or far back into the field.
- `LTHEORY_DEBRIS_QUALITY=Off|Low|Medium|High` over the setting; `_YAW`, `_DIST` turn and move the
  view; `_FLY=<units/s>` flies the ship straight ahead.
- `LTHEORY_DEBRIS_AB=<frames>`: from frame 300 the debris goes off and on in turns, and each phase's
  average frame and GPU time is logged (`[AsteroidDebris] gpu`): the cost with and without, in one
  run.
