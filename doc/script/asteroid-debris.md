# Asteroid debris

Small rocks, gravel and dust round the camera inside an asteroid belt or ring. A field's own rocks
are 25 m to 3.5 km in radius, most a few hundred metres (`Config.gen.asteroidProfiles`), and far
apart (one game unit is 10 km), so at ship scale a field would be lone rocks with empty space between. The debris fills that space where the camera is, and
only there. It has no bodies (outside rubble pockets) and a ship flies through it, so no debris rock
is bigger than about 15 m: anything that looks solid enough to hit is one of the field's own rocks,
which have bodies near the ship.

The system is `AsteroidDebrisSystem` (`script/Modules/CelestialObjects/Systems/`), its state the
`AsteroidDebris` component on one render entity; the config is
`script/Config/Render/AsteroidDebrisConfig.lua` (`Config.render.asteroidDebris`). The game enables
it for every game; **Settings > Graphics > Asteroid Detail** picks Off, Low, Medium (the default) or
High. The same setting sets how fine the ground of every asteroid is drawn (`doc/script/asteroids.md`, Cost).

## What is drawn

| Layer | Sizes | Seen out to | Drawn as |
|---|---|---|---|
| Boulders | 6–15 m | 10 km | opaque rocks, the field's small shapes, a finer mesh within 1.5 km |
| Rocks | 3–12 m | 2.5 km | the same, a finer mesh within 300 m |
| Gravel | 0.5–5 m | 500 m | the same, coarse meshes |
| Motes | specks | 125 m | additive streaks, lit by the star |

The rocks are the field's own: the small (then medium) variants of its palette
(`AsteroidVariantSet`, see [Asteroids](asteroids.md)), with their surfaces, so a metal-rich belt's
gravel is metal-rich and an icy ring's is icy. Each rock is squashed, turned and tinted on its own,
so a handful of meshes make every rock different. They blend in their faces' own normals (most
where a rock is a few pixels across), so each has a lit side, hard edges and a dark back; the coarse
meshes' baked occlusion darkens them only in part; about one rock in ten is a brighter fresh chip. They go through the deferred lighting like any
opaque mesh: lit by the star, shaded by the star's shadow map (the big rocks' shadows fall on them),
by SSAO and the planets' shadows, and seen through the space fog. At High they also cast into the
shadow map's cascade round the ship (`shadowCascadeMax`): the boulders more than two texels of it
across, with their coarse mesh (the smaller tiers are `noShadows`).

The motes are the field's dust as specks: the colour of its regolith, lit by the star with a forward
lobe (they glint looking toward the star), dark in the shade of the big rocks near the camera (a ray
to the star against each), and streaking with the camera's motion. Round a ship at rest none show (a
speck with nothing to streak along is a dot hanging in the view): they fade in as it gets under way
(`motes.fadeIn`, as the space dust's layers do). They add to the space dust of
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
  gathers where the boulders do. Between clusters a field keeps `floor` (10%) of its density, so
  there are sparse gaps.
- **Rubble round the big rocks**: the 16 field rocks nearest the camera (the ones
  `AsteroidFieldSystem` spawned as entities) add density falling off over 0.8 of their radius plus
  4 km beyond their surface; nothing is inside them.

Each slot has a rank in its box; a rock grows from nothing as the density passes its rank, so
clusters thin out into ever smaller rocks rather than ending at a line. The rocks also keep clear of the player's ship (none within 1.5 of its radius, all from twice
that) and thin out when the camera moves faster than a few of the layer's cubes a second (a cube
flown through in a frame would be a new set of rocks every frame).

## Rubble pockets

Each belt and ring has a few rubble pockets (`AsteroidPockets`, `Config.render.asteroidDebris.pockets`):
spheres of 4–10 km radius, 6–10 per field, rolled from the field's seed, within its band and near its
plane. In a pocket:

- **More debris.** Two more GPU tiers draw only there (`pocketRocks`, 2–25 m; `pocketGravel`,
  0.4–4 m), as dense as the pocket is at a point (all of it in its core, falling to nothing at its
  rim), in the same clusters; the other tiers gain 1.5 × the pocket's density.
- **A haze of its own dust.** The nearest three pockets are blobs of the space fog
  (`AsteroidPockets.hazeBlobs`, handed to the fog in `CelestialLightingSystem`): dust that glows
  nowhere, lit by the star like the dust clouds, so a pocket reads from afar as a dusty patch in the field.
- **Rocks you can push and hit** (`AsteroidRubbleSystem`, below).

A [dense field](dense-places.md) has no band: its knots are its pockets, and its lane is kept free of debris,
which lies thicker along the lane's edge (`dbLane`).

## Rubble round the player's ship

In a pocket, the rocks round the player's ship are things it can push aside and that hit it
(`AsteroidRubbleSystem`, its state the `AsteroidRubble` component; `Config.render.asteroidDebris.rubble`).

- **Where they are.** On a lattice in the field's frame (80 m cells): each cell holds up to one
  rock, as many as the pocket is dense there, each one's place, size (1.5–12 m), shape (the debris'
  shapes), turn and spin hashed from its cell. They are the same rocks whenever the ship comes back.
  The rocks of the cells within the quality's reach of the ship's cell are kept (2, 3 or 4 cells each
  way) and drawn in the sphere inside that cube (160, 240, 320 m), instanced from a small data texture (5 texels a rock,
  `vertex/wvp_asteroid_rubble`); they shrink away towards that rim, so none pops in. The debris tiers of their size (`rocks`, `pocketRocks`, `rubbleSized`) leave that
  sphere to them, so every rock of that size near the ship is one it can hit.
- **Bodies.** The nearest within 150 m get a physics body from a pool the quality caps (Low 12,
  Medium 24, High 48): a sphere, its mass a small share of the ship's (by volume), with some drag.
  The ship pushes them aside and they bounce away (restitution 0.7, little drag). A body is taken back from a rock that falls
  behind, and the rock stays where it drifted to (the last 2048 such rocks are remembered).
- **Hits.** Each step the ship's path is swept through the lattice, so hits count at any speed (at
  travel speeds a body would be passed in one step), and the bodies' closing speeds are checked.
  Above `impact.minSpeed` (60 m/s) the rock's kinetic energy (at 2500 kg/m³) is damage,
  `damagePerMJ` per MJ up to `maxDamage` (25), once per rock every `cooldown` (4 s): to the shield first (its bubble
  lights, `ShieldSystem`), then the armor and the hull ([what a hit does](weapons.md#what-a-hit-does)), with chips and
  dust that splash off it (`ImpactEffectEntity`). From
  `shatterSpeed` (400 m/s) the rock breaks up and is gone; slower, it is knocked along the ship's
  way. Below the threshold (80 m/s) a rock is only a nudge. A 5 m rock at 120 m/s does about 0.3
  damage, a 12 m one about 4; at 600 m/s about 7 and 25. Measured through a pocket's core: at
  120 m/s, 9 hits and 8 damage in 12 s (the shield takes it); at 580 m/s, about 6 hits and 90
  damage a second (slow down in rubble). The ship is a sphere of `shipShare` (0.6) of its bounding radius.
- **Fast flight.** Past six lattice cells a second the rocks shrink away and their bodies are taken
  back; only the hits along the path still count.
- **Bounded.** Only the player's ship has rubble; AI ships fly through the drawn debris. The rocks
  drawn and the bodies are capped by the quality, the lattice is walked only when the ship enters
  another cell (and then only the face of cells that came into the cube), and the bodies'
  transforms are the only per-frame upload.

## Cost

All of it is drawn by the GPU from a list of slot indices: one instanced draw per layer, shape and
LOD, plus the motes' one mesh. Each layer's rocks are placed once a frame by a small fullscreen pass
(`gen/asteroid_debris_place`: two pixels per slot, a row per shape, into two RGBA32F textures: centre
and size, squash and tint, turn), which checks the cheap things first (past the rim, at the ship)
and evaluates the cluster noise only where a rock could still be there; the rock and shadow vertex
shaders only fetch it. A slot that is not there collapses to a point.

Per frame the CPU finds the fields round the camera (`AsteroidFieldSystem:dustFieldsNear`) and, a
few times a second, the big rocks nearest it; then it culls each layer's cube in boxes (`buckets`³
of them): boxes past the rim or out of the view are dropped, boxes near the camera also go to the
finer mesh's list, and of each kept box only the slots whose rank the field's density here can
reach are listed (copied in runs, not per rock). Outside a field nothing is drawn and the CPU does
no more than the field lookup.

Quality sets the slots per layer, the meshes' LODs, the motes, the number of shapes and whether the
rocks cast shadows:

| Quality | Boulders | Rocks | Gravel | Pocket rocks / gravel | Motes | Shapes | Casts | Rubble bodies / reach |
|---|---|---|---|---|---|---|---|---|
| Low | 700 | 900 | 600 | 900 / 900 | 600 | 3 | no | 12 / 160 m |
| Medium | 1400 | 1800 | 1400 | 1800 / 1800 | 1400 | 4 | no | 24 / 240 m |
| High | 2600 | 2400 | 2000 | 1800 / 1800 | 2000 | 5 | larger tiers | 48 / 320 m |

(Slots at full density: the boulders, rocks and gravel draw half to six tenths of them, by their
`density`, in a field of the rules' default density (`densityReference`, 0.5). A field's own
`density` scales that: a field of 1.0 draws twice as many, up to every slot, and one of 0.1 a fifth.)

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

Since then the mid-size tier and the clusters came in; the plain field measured again (Off at both
ends, about 46 ms there): Low and Medium within the noise of Off, High +4.5 ms.

**In a rubble pocket** (`LTHEORY_DEBRIS_SHOT=pocket`, seed 1, the ship at rest in the pocket with
every rubble body in use; each phase against the Off phases either side of it, about 42 ms):

| Quality | GPU time added | Rubble CPU (the system's frame) |
|---|---|---|
| Medium | +2.1 ms | 0.2 ms (0.3 ms flying through at 120 m/s) |
| High | +4.0 to +4.8 ms | 0.3 ms |

(Before the placement pass, when every vertex placed its own rock: Medium +3.3, High +6.0 to +6.4.)

The plain field on the same build: Low +0.7 ms, Medium +1.3 ms, High +4.1 ms.

Flying fast (580 m/s) the rubble keeps no rocks or bodies and costs 0.06 ms; only its hits are
found. A pocket's GPU cost is its two extra debris tiers drawn at full density, the rubble's rocks
and, at High, the rocks in the star's shadow map.

## Testbed

`Testbeds/AsteroidDebris` starts the default scenario (the player's ship next to a belt rock) with
the HUD hidden:

- `LTHEORY_DEBRIS_SHOT=ship|sun|rock|wide|core|pocket`: the ship with the star to one side, the ship
  against the star, the nearest big rock and its rubble, far back into the field, well inside the
  belt's band (out of the thickest of its dust), or in the nearest rubble pocket
  (`LTHEORY_DEBRIS_POCKET_AT`: how far from its centre, in its radii). The rubble's rocks, bodies,
  hits and damage, and the ship's shield and hull, are logged every 120 frames.
- `LTHEORY_DEBRIS_QUALITY=Off|Low|Medium|High` over the setting; `_YAW`, `_DIST` turn and move the
  view; `_FLY=<units/s>` flies the ship straight ahead.
- `LTHEORY_DEBRIS_AB=<frames>`: from frame 300 the debris goes off and on in turns, and each phase's
  average frame and GPU time is logged (`[AsteroidDebris] gpu`): the cost with and without, in one
  run.
