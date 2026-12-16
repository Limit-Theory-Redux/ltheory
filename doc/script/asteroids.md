# Asteroids

How asteroid meshes are made, coloured, given ore and turned: procedural rocks rolled from a seed,
and field profiles that let a ruleset decide what a belt or ring is made of.

The config is `script/Config/Gen/ProcAsteroidConfig.lua` (`Config.gen.asteroids` and
`Config.gen.asteroidProfiles`); every number below is a default there.

## One pool

`AsteroidMeshPool` hands out the rocks of every belt, ring and ore field, and of the rocks that
become entities near the player: procedural meshes from `Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh`,
whose shape family, composition, surface and ore veins are rolled from the seed. A field draws from
its profile's palette (`beltSet`); rocks that belong to no field draw from the Default profile's
(`variantSet`). A variant that fails to generate is left out of the palette.

A few scenes that need one plain rock (the physics and sensor testbeds, mining debris, the
navigation demo) still use the older single-density meshes (`Core.ECS.Mesh.CelestialObjects.AsteroidMesh`,
cached in `res/mesh/asteroid`), through `AsteroidMeshPool:get` and `getFromSeed`.

## Shape families

A rock's spec comes from `AsteroidProcMesh.roll(seed, opts)`: the size class (small, medium, large,
from its radius: below 0.8, from 2.5), then the shape family (archetype) by the weights of that size
class, then a composition by the archetype's weights, then everything else from the seed. Each
archetype is a recipe (`shapes.<name>`) that fills the shape: lobes (turned ellipsoids joined with a
smooth union), planar cuts, chips, strata, caves, rubble, craters, boulders and noise.

| Archetype | Shape |
|---|---|
| `chunk` | A broken block, the original game's look: one lobe cut by deep planes and chipped edges. Leads at every size |
| `crag` | A ridged mass of several lobes with caves (capsule tunnels) and sharp ridges. Grows with size |
| `slab` | A broken plate: a chunk's faces on a body much thinner than it is wide, sometimes with bedding ledges (strata) |
| `rubble` | A loose aggregate: a core with lumps of every size stuck on |
| `binary` | A contact binary: two bodies resting on each other at a neck, often bent, sometimes with a third lump |
| `elongated` | A chain of lumps along a bent spine: bananas, potatoes and dog bones |
| `cratered` | A blocky body whose outline is bitten by basins as wide as half the rock |
| `shard` | A fragment: deep cleavage faces, chipped edges, cracks |
| `metallic` | Dense and smooth (always M-type): a dog bone (two heads on a thick neck) or a lumpy pebble |

The weights per size class are `archetypeWeights`: small rocks lean to chunks, shards and slabs, large
ones to crags and cratered bodies. `big` (the size class, 0..1) makes large bodies less deformed and
more cratered; `detail` scales chips and strata per size class (0.35 for small rocks, where they read
as noise).

### From spec to mesh

`AsteroidProcMesh.generate(spec, lodRanges, cacheDir)` writes the spec into a density shader
(`res/shader/fragment/sdf/asteroid_proc.glsl`) and renders it into a 3D texture
(`TexGen.Volume`). The shader applies, in order: a domain warp, the lobes, a deformation fbm, ridges
(crag), caves, rubble, planar cuts, chips, strata, craters, boulders, fractures and bumps. The volume
becomes a distance field (`SDF.FromTex3D`), the field a mesh (`toMesh`, surface nets), and the mesh
gets ambient occlusion baked into its vertices (`computeOcclusion`, in `uv.x`). Every mesh is scaled
to a bounding radius of 1 (`radius`), so an instance's scale is its radius, as the sphere colliders
assume.

Each LOD is its own grid: `lodResolutions = { 144, 64, 43, 28, 19, 13, 8, 6 }`. The nearest is fine
enough for chips and caves up close; the rest match the legacy meshes' grids, so a belt of mostly
distant rocks draws no more vertices than the legacy one.

### Carved caves

`roll(seed, { carve = true })` (or a table that overrides any field of `Config.gen.asteroids.carve`)
gives the rock a cave a base can sit in and ships can fly into, `spec.shape.carve`:

- **Mouth.** Where the lobes reach farthest along a direction that points away from where two lobes
  overlap the most (a neck or crease makes a poor door), jittered by the seed, pulled under the cut
  planes. A rock of one lobe faces anywhere.
- **Chamber.** An ellipsoid at the point deepest in the noiseless rock (lobes, cuts, crater bowls),
  drawn a little toward the lobes' centre. The archetype's own caves (a crag's) are left out where
  they would run into it. It is as large as the depth there holds after the wall and the surface
  noise (`chamberR`).
- **Tunnel.** A polyline of 3–5 capsules (`capsules`) of radius `tunnelR`: from outside the mouth
  straight in under it, then bent sideways (`bend`) to the chamber's centre.
- **Light shafts.** 0–3 thin capsules (`shafts`, `shaftR`) from the chamber out to the surface, never
  toward the mouth. With the tunnel, at most eight capsules.
- **Flared mouth.** Natural openings (collapse pits on comets, lunar and Martian skylights, eroded cave
  entrances) widen outward, have irregular outlines and broken, blocky rims. The mouth is a funnel round
  its axis, from the tunnel's radius `flareDepth` tunnel radii under the surface to `flare` (1.9–2.7)
  tunnel radii at the rim. Its depth is measured from the rock's own surface (the density before the
  cave), so it opens wherever the tunnel meets it. Toward the rim its outline wanders round the axis
  (`outline`) and steps out by voronoi blocks and lumps (`rimBlocks`): ledges and small overhangs. The
  throat under it wanders too. Boulders the funnel would undercut are left out.

The density shader carves the cave **last**, after the craters, boulders and bumps, in unwarped
coordinates, and its wall noise (`noise`, `noiseFreq`) only widens it: nothing refills it, and the
tunnel's core line is clear by construction. A rock without a cave skips the block, and its uniforms
stay zero.

The cave is rolled on a random stream of its own, after the rest of the shape: a plain rock's spec
and fingerprint (its disk cache) are the same whether the generator can carve or not, and a carved
rock differs from its plain twin only by the cave (and the archetype caves it fills). The cave sits
in `spec.shape`, so the fingerprint and the disk cache cover it.

**Fallbacks.** A tunnel whose path past the mouth comes closer to the noiseless surface than its
radius, wall and the surface noise allow (it would break out of the rock) is rolled again, up to
`rerolls` (3) times. Then the cave becomes a shallow hangar `dent`, where the rock behind its floor is
thick enough: the same broken funnel, shallow and wide (`dent`), its axis tilted so the hollow is
lopsided, with no tunnel or chamber behind it. Else there is none.
`carve.mode` records which: `"tunnel"`, `"dent"` or `"none"`, with `carve.rerolls`.

**The cave's frame.** `generate` returns it in the mesh's own coordinates (`stats.cave`, through the
same recentring and scale as the vertices; `AsteroidProcMesh.caveFrame(spec, xform)` makes it from a
spec and its xform): `mode`, `rerolls`, `mouth`, `axis` (outward, unit), `path` (outside the mouth
to the chamber's centre), `radius` (the tunnel's; its walls are only wider), `rimRadius` (the mouth
funnel's at the surface), `chamber` (`centre`,
`radii`, `rotation`) and `shafts` (`from`, `to`, `radius`). A cached mesh gives the same frame.

`Tests/Gen/AsteroidCaveTest` rolls every archetype with a cave over six seeds: each generates; rays
along the path at the 64³ LOD meet no rock; at least 80 % of rays out from a tunnel's chamber meet
rock; the fingerprints are deterministic, a carved roll's differs from the plain one, and the plain
one's matches its golden value. It logs how many caves fell back.

## Surface and albedo

The material is `AsteroidProc` (`res/shader/fragment/material/asteroid_proc.glsl`; belts use
`asteroid_proc_instanced.glsl`); both share `res/shader/include/asteroid_surface.glsl`. The rock
texture is blended triplanar, with regolith, flecks and, for icy bodies, ice patches by composition:

| Composition | Rock | Extra |
|---|---|---|
| C, carbonaceous | Dark grey | Thick regolith |
| S, silicate | Tan | Some regolith |
| M, metallic | Grey | Little regolith; reflective |
| D, icy primitive | Dark red-brown crust | Ice patches |

The albedos are kept near real asteroids' (C ~0.05–0.1, S ~0.15–0.25, M ~0.2), so rocks read dark
against the sky rather than as bright props. Each variant jitters its composition's tints by
`jitter` and scales its brightness by `albedo` (0.70–0.88); a field profile's `albedo` scales them
again. The rock texture's own brightness is divided by its average, so the composition decides how
bright a rock is, not the texture.

Up close the fragment shader adds detail (relief from noise, used as a bump in screen space); with
distance it fades out (`near`, from the derivative of the position), so far rocks cost no more than
plain ones.

## Field profiles and rulesets

A field profile (`Config.gen.asteroidProfiles`) says what a belt or ring is made of. Every field is
optional and falls back to `Default`'s:

| Field | Meaning |
|---|---|
| `archetypes` | Shape-family weights per size class |
| `materials` | Weights of the compositions C/S/M/D, times each archetype's own |
| `albedo` | Times every surface's brightness |
| `sizes` | Rock radius (metres, converted to game units): `min`, `max`, and `power` (larger skews small) |
| `detail` | Chips and strata per size class |
| `ore` | Ore along the field: `regions` per turn, `regionFloor`, `richness` range; `mix` replaces the field's composition |
| `palette` | Mesh variants per size class the field draws from (`Default`: 8, 8, 6) |

The profiles defined now:

| Profile | Character |
|---|---|
| `Default` | Every archetype and composition, the size class weights |
| `MetalRich` | Chunks, shards and metallic bodies; mostly M and S; iron, copper, some thorium |
| `Icy` | Rubble and crags; mostly D and C, a little darker; silicate and beryllium |
| `Rubble` | Loose aggregates and crags, few clean faces; many small rocks |

A ruleset decides a field's profile with the `profile` aspect of `asteroidBelts` or `asteroidRings`,
a rule like any other: `Fixed` to a name, or `Weighted` between names, whose weights conditions may
override by name. `UniverseManager` evaluates it when it creates the belt and puts the profile on the
belt entity (`AsteroidProfile` component); without one a field uses `Default`.
`StandardSolarSystem` gives belts `Default` 0.6, `MetalRich` 0.2, `Rubble` 0.2, and rings `Default`
0.5, `Icy` 0.5; `SinglePlanetWithBelt` fixes its ring to `Default`.

`SolarSystemVisualizer` builds each belt and ring from its profile: the palette
(`AsteroidMeshPool:beltSet(profile, seed)`), the rock sizes, and the ore along it. A palette is a set
of variants per size class, each `{ lodMesh, veins, sizeClass, spec }`. `AsteroidVariantSet:pick`
picks a variant for a rock by its size class and by an ore-compatible composition (iron in an M or S
rock, not in an icy one).

## Ore and veins

`AsteroidOre` decides which ore a rock carries and how it shows:

- **Along a belt** (`assignBelt`): each ore of the belt's composition, or of the profile's `mix`,
  swells and fades in `regions` along the belt (a smooth noise over the circle), keeping
  `regionFloor` of its share between them. So mining finds iron-rich stretches and silicate ones.
  Richness follows its own regions. The composition is the ruleset's `composition` rule (`ByType`)
  for the field's type, `Rocky` or `Icy` (`UniverseManager/AsteroidFieldGenerator.lua`): a ring's
  type is the planet's `asteroidRings.aspects.type` roll, a belt's its `asteroidBelts.aspects.type`,
  rolled with the belt's own orbit. Whether a planet has a ring at all is `asteroidRings.count`, a
  chance (or a number of rings) drawn with an RNG of its own, so a planet without one keeps its moons
  where they are: in the standard rulesets most gas and ice giants have one and few other worlds do. An ore without a look (water ice, the gases) shows no veins.
- **Outside a belt** (`forComposition`): by the rock's composition (`ore.byComposition`).

The veins are fractures filled with mineral, as real ones are (`AsteroidProcMesh.veins`):

1. **Crack sets.** Each rock has 2–3 sets, each a direction with 3–7 roughly parallel cracks. A
   crack's plane keeps away from the rock's broad faces (`faceClearance`), so no vein runs along a
   face as a band.
2. **Paths.** Each crack bends smoothly (two sines of random phase), and rarely steps aside en
   echelon, eased in over a couple of segments. Its thickness walks between thin and thick and
   tapers at the ends; most veins are hairlines, a few are thicker.
3. **Bake.** The cracks are swept into sheets and baked into a 64³ RG16F volume per mesh
   (`res/shader/fragment/sdf/asteroid_veins.glsl`). It holds the signed distance across the nearest
   sheet in half-thicknesses (linear through thin sheets, so it survives trilinear filtering) and the
   plain distance to it.

The surface shader reads the volume where the surface cuts a sheet (`asOre` in
`asteroid_surface.glsl`):

- The lookup point is noise-warped, so veins meander below their baked path.
- A broad noise field makes each vein swell to full strength in some patches and pinch out into the
  rock in others.
- The edge blends into the rock rather than stopping at a line.
- Around the vein lies the ore's oxidation stain (rust round iron, malachite green round copper).
- In the vein, the ore mineral mixes with pale gangue, more gangue in poorer rock.
- Metallic ores shine (`Material_Metal`).
- A vein cut at a grazing angle fades out (`asVeinCut`).

The vein colours per ore are `ore.looks` (speck, gangue, stain); the instanced shader holds the same
tables as constants, indexed by `index`.

The points where veins break the surface are the rock's mining spots (`veinsFor(...).spots`, handed
to `EconomySetup.equipAsteroid`).

### Mining belts and rings

The rocks of a belt or ring that become entities near the player (`AsteroidFieldSystem`) are
mineable (`ore.mineableBelts`): each holds its ore, as much as its size and richness give
(`AsteroidFieldSystem.fullOf`: `ore.unitsPerMetre` per metre of radius), and grows back to full in
`ore.regrowSeconds` once mined. Such a rock carries a `FieldRock` (its field and its index in the
field's data):

- **Depletion stays.** When the rock's entity goes (the player left), what is left in it is kept on
  its entry in the field's data (`left`, `leftAt`). When it is made again, it holds that, grown back
  for the time it was away (`AsteroidFieldSystem.leftOf`).
- **Saves.** The entity is never saved (`FieldRock` is a transient entity). What was mined is saved
  with its field, by the field's seed: the `celestial.fieldOre` section (`AsteroidFieldSystem:minedOf`,
  `setMined`).
- **The player's to mine.** The economy's miners keep to the ore fields: the job board and the
  projects' "can it be mined" leave out a `FieldRock`, since one exists only while the player is near.

`Tests/Player/RingOreTest` mines a ring rock, leaves and comes back, and checks the save data and
the job board.

## Spin

Every rock turns about its own axis (`AsteroidSpinSystem`, `Spin` component). The axis is random; the
period is log-uniform per size class (`spin.periodMinutes`: small 1.5–8 min, medium 4–25, large
12–90). The rotation is closed form, the base rotation times the axis-angle of rate × time, so
nothing integrates and nothing drifts. Every period is quantised to divide `cycleSeconds` (86400), so
the GPU's float clock (time modulo the cycle) and the physics' agree indefinitely.

- Belt rocks turn on the GPU: the instanced vertex shader (`wvp_instanced_asteroid.glsl`) reads each
  rock's axis and rate from its data texture and rotates by the shared clock.
- A rock that becomes an entity near the player gets a `Spin` that its field system drives
  (`Spin.driven`, `AsteroidFieldSystem:updatePositions`), so its collider turns exactly as its drawn
  rock did. `AsteroidSpinSystem:update` turns the others.

## Performance and caching

- **Meshes.** The procedural meshes are shared by every belt and ring: up to `pool.perArchetype` (3)
  per archetype and size class, built when a field's palette first needs one. A generated mesh is
  saved to `cache/asteroid_proc/` in the player's data folder (`Config.paths.files`; the game's own
  folder may be read-only), keyed by the spec's fingerprint, with an `.xform`
  sidecar (its placement in the vein volume). Later runs load it. Bump `cacheVersion` after changing
  the generator, so stale meshes are made again. The first use of a profile generates its ~22 meshes
  (~0.3 s each). The vein volumes are baked when a variant is first used, not cached.
- **Belts.** Belts draw instanced: one `InstanceField` (the Rust culler) per variant group, each
  rock's position, scale, rotation, spin, ore and richness in a static RGBA32F data texture (5 texels
  a rock). Draw calls grow with the palette, not with the rock count.
- **Measured** (`Tests/Benchmark`, a 100k-rock ring, M1 Air, before the veins): legacy 28.4 ms a
  frame, procedural 35.5 ms. The procedural belt draws fewer vertices than the legacy one, in 167 draw
  calls against 35.

Round the camera inside a field, small rocks, gravel and dust made from the field's own small
variants fill the space between its rocks: [Asteroid debris](asteroid-debris.md).

## Testbeds

- **`Testbeds/AsteroidGallery`**: the procedural rocks, studio-lit (the star as key behind and
  above the camera, cool fill, warm rim, two soft bounces), as the ship generators testbed is. Views
  (`LTHEORY_ASTEROID_VIEW`):
  - `grid`: a row per archetype, a column per seed (small, small, medium, medium, large, large).
  - `turntable`: one rock from six sides.
  - `close`: one rock filling the frame.
  - `ores`: one rock in each of the six ores (silicate, iron, copper, aluminium, beryllium, thorium).
  - `palette`: a field profile's palette (`LTHEORY_ASTEROID_PROFILE`).
  - `belt`: the grid inside a small belt of that profile, drawn by the belt renderer (numpad Enter
    turns it on and off).

  Other variables: `LTHEORY_ASTEROID_ROCK=<row>,<col>`, `_SEED`, `_COLUMNS`, `_ORE=<item>`,
  `_CAM=<yaw,pitch>`, `_KEY=<x,y,z>` (key light direction), `_FILL=<fill,rim>` (0 turns them off),
  `_SKY` (nebula brightness), `_VEINDEBUG=1` (red: near a vein, blue: inside one),
  `_CARVE=1` (every rock large with a carved cave; the close-up looks into its mouth) and
  `_TOUR=<dir>` (saves a turntable and a close-up of every rock, then quits).
