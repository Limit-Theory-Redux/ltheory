# Local dust clouds

Dust that gathers beside planets and in belts, lit by the star. A ship can fly into it.

- **Where they are:** the rules in `script/Config/Gen/Rulesets/Shared/NebulaClouds.lua`.
- **How each kind lies:** `script/Config/Gen/NebulaCloudConfig.lua` (`Config.gen.nebulaClouds`).
- **How they are drawn:** `Config.render.spaceLight.dustClouds` in `script/Config/Render/SpaceLightConfig.lua`.
- `LTHEORY_NO_CLOUDS=1` leaves them out of the fog for a run.

## What a cloud is

A cloud is an entity with a `NebulaCloudComponent` (`CelestialEntities.NebulaCloud`): a position and a shape (`DustCloudShape`). The shape is a soft body in the cloud's own axes (x along its orbit, y across the orbit's plane, z toward the body it orbits) and its own unit (`size`):
- `body`: its radii, with no edge: the dust thins out as a gaussian;
- `bow`: how far its ends bend toward the body it orbits;
- `taper`: 0 a cigar, 1 a trail that widens and thins out behind a dense head;
- `shear`: how far the orbit's shear has drawn its threads out along it;
- `depth`: how much dust it holds;
- `seed`: where in the noise it lies.

The axes turn with the orbit, so the same side of a cloud always faces its star.

## Placement

`SolarSystemVisualizer` calls `NebulaCloudSystem:populate(physicsWorld)` once it has materialized a system's planets and belts. A planet clears the dust near it, so no cloud sits round a planet. The rules (`RuleEvaluator`, an RNG seeded by the planet's or belt's seed, so the same system always has the same clouds) put clouds where dust stays, or is made anew:

| Kind | Where | Rules | What is seen there |
|---|---|---|---|
| `trojan` | A planet's Lagrange points L4 and L5, 60 degrees ahead of it and behind it on its orbit | `trojan` (a chance by the planet's type: a gas giant most often), `points`, `size` (14–30 planet radii), `stretch`, `trail` (some are drawn out into a comet-like trail) | The Kordylewski clouds of the Earth-Moon system, Jupiter's Trojans |
| `wake` | 14–24 degrees behind a planet that is no giant | `wake`, `wakeAngle`, `wakeSize` | The cloud that trails the Earth in its ring of dust |
| `collision` | In a star's belt, 1–4 of them | `collisions`, `collisionSize` (kilometres) | The trail of an asteroid collision (P/2010 A2): straight, narrow, parallel streaks |
| `trail` | Round a dense field ([dense places](dense-places.md)) | the dense places' `trail` (kilometres) | What a moon that broke up left along its orbit: long, narrow and bowed. The field's own entity is the cloud |

**Orbit.** A planet's cloud is a child of the planet's parent and has the planet's orbit, its phase turned by the angle, so the orbits keep it in place as the planet goes round. A planet without an orbit gets its clouds placed by turning its place about the parent's vertical axis, and they stay there. A collision's trail stays where it is in its belt, as the belt's rocks do.

**Clear zone.** No planet's cloud comes nearer a planet or moon than `clearRadii` (40) of its radii: a cloud that would is shrunk to the room left, and left out if that leaves less than `minScale` (0.35) of it.

**Clean-up.** The registry reuses entity ids, so `populate` first drops every record whose entity is no longer a cloud, or that belongs to another physics world. Clouds from a torn-down scene never stand in for the new scene's. `NebulaCloudSystem:clear` forgets the records; the entities go with their scene, as children of the star system.

`Tests/Rendering/NebulaPlacementTest` checks the placement in a running system (`LTHEORY_NEBULA_SCENARIO`, `LTHEORY_NEBULA_SEED`): every cloud at its angle from its planet round the planet's parent, at the planet's distance from it, clear of every planet and moon (a collision's trail inside its belt), and still there after the orbits have run.

## How the dust lies

`gen/dust_cloud` works out a cloud's density from what maps of dust in space show:
- **Every size counts alike.** The logarithm of the density varies about as much at every size (a power spectrum near k^-2.9, as in Planck's and WISE's maps of interstellar dust), so octaves of equal strength are summed and raised to a power. That gives broad faint stretches and few dense places, with no puffs and no surface.
- **Threads.** Dust gathers into filaments that thin out from their middle as 1 / (1 + (r / r0)²). A thread runs where two independent noise fields cross zero together, which is a curve.
- **Shear.** An orbit's inner side runs faster than its outer side, so everything is drawn out along it: a little in a trojan cloud, a lot in a collision's trail (parallel streaks).

## How it is lit

Nothing in a cloud glows. `include/dust_cloud` works out what a real cloud of grains would send toward the eye:
- **A grain** sends on about 0.6 of the light that meets it, mostly onward (Henyey-Greenstein, g 0.6), and stops blue light more than red (0.75, 1 and 1.32 of the extinction in red, green and blue).
- **The scale.** Its light is `0.6 × phase / 4` of what a white surface facing the star would show, so dust and hulls are lit by one star. A cloud is bright only toward the star, dim and brown from its side, and dark against what lies behind it where it is thick.
- **The star's light** is dimmed by the dust between the grain and the star, the planets' shadows and the star's shadow map. The way to the star is the cloud's own, not the eye's.
- **Light scattered again** reaches deeper and comes from all round. Three further orders each count for less, are less forward and less stopped, and there is only as much of them as there is dust round the point: `0.31 × (1 - exp(-1.2 τ))`, with τ the mean optical depth round it. The factors were fitted to photons followed through such clouds one by one, and agree with them within about a tenth (a fifth in the thickest, seen toward the star).

`thickness` says how much a cloud's typical middle stops over the cloud's size. The look follows from it: there is no brightness to set.

## Drawing

Every frame `CelestialLightingSystem` asks `NebulaCloudSystem:cloudsNear(eye, star, maxReaches)` for the clouds round the camera and hands them to `RenderCoreSystem:setDustClouds`.

**Baked.** `DustCloudVolumes` keeps two volumes with a slab for each of four clouds, those that look largest from the eye:
- the density (`gen/dust_cloud`, 240 × 80 × 160 texels in the box round the cloud, three coarser levels from `gen/dust_cloud_mip`);
- the light (`gen/dust_cloud_light`, 72 × 32 × 56): how much dust lies between each place and the star, and round it.

A cloud is baked over about twenty frames as it gets a slab, then faded in; one that loses its slab is faded out first. The star stands still as seen from a cloud on its orbit, so the light is baked once, and again only where the star has moved by a degree.

**In the fog's grid.** The clouds are part of the space fog: `light/fog_fill` reads them at every froxel of its grid, beside the haze and the ion storms ([the renderer guide](../engine/renderer.md#the-space-fog) has the passes): one read of the density, one of the light, and one a little toward the star for the near side of a wisp against its lee. The grid accumulates the froxels from the eye. A cloud's light is not veiled by the haze in front of it.

**Per pixel.** The grid holds a cloud as finely as a froxel (160 across the screen at high quality) and stops all colours alike. For opaque things and the backdrop, `light/fog_detail` marches the clouds along each pixel's ray, twice over: as the grid holds them, and with three octaves finer than the bake (each fades out as its cell nears a pixel's size, so nothing aliases) and each colour stopped at its own rate. The composite adds the difference. Past the grid's far end, which holds nothing, the march is the whole cloud. `light/fog_detail_resolve` averages it over the frames.

**Through surfaces.** Everything takes the fog at its own depth: the lighting composite for the opaque scene, and each translucent shader for itself (`applyFog`). A planet and its atmosphere and ring therefore sit in a cloud together, and a cloud in front of them veils all three alike. Translucents see the grid's softer version.

**Blobs.** The fog also takes soft ellipsoids (`RenderCoreSystem:setNebulaBlobs`, `include/nebula`), worked out at each froxel from the fog's noise: glowing gas for a wormhole's lane, and dust, lit as the clouds' is, for the rubble pockets of asteroid fields.

**The detail's resolution and cost.** The Volumetric Quality setting (Settings > Graphics; `UserSettings.volumeQualities`) picks one of `Config.render.spaceLight.fog.qualities`; `LTHEORY_FOG_QUALITY` overrides it for a run. Each gives the grid's size and the detail's: `detail` steps per pixel at one pixel per `detailScale` of the screen's across.
- With `detailSparse` the detail is kept at `detailScale` but marched at half that per axis: each frame one pixel of every 2x2 is marched through its own ray, a different one each frame, and the resolve keeps the other three from the frames before (reprojected, clamped to what the march holds round the block). In four frames every pixel has been marched, so a still or slowly turning view has the full detail for a quarter of the march. Ultra keeps it at the screen's own resolution, marched at half (the march High had before); High and Medium at half, marched at a quarter.
- Where the view moves the detail across the screen by more than a pixel between frames, the resolve keeps less of the frames before (down to half of `detailHistory` at a few pixels), so flying through a cloud doesn't smear it.
- The steps go where the dust is. The span through the clouds is mostly thin or empty, so it is cut into 16 pieces, what each holds is read once (the baked density at a coarse level), and the steps are shared out by that times the piece's length, a little going to an empty piece too so nothing is skipped outright. From inside a cloud the pieces start at the eye and lengthen with the square of their count, and nearer pieces get more steps, as a pixel there covers more of the cloud. Each step counts for the length it stands for, so the march adds up as an even one would. A storm's gas is guided the same way, with four steps more.

`Tests/Rendering/VolumeProbe` measures it: it puts the ship before the nearest cloud and storm, from outside and inside (and turning), and logs the frame's GPU time at the quality, at it with the detail marched densely at a quarter of the resolution (the old way), and without the detail, with screenshots (`LTHEORY_VOLUME_SHOTS`). Inside a cloud the detail costs several times what it does from outside; the PRs that change it give the measured figures.

**The backdrop behind them.** The system's own nebula, behind every cloud, is a cubemap generated once per system: [skies.md](skies.md). The classic one (`Shared/Generation/Nebula1`, `gen/nebula`, `Config.gen.nebulaRes` texels along each face's side; 2048: its gas is smooth, and at 3072, about a texel a pixel at 2560 pixels across a 90 degree view, it looks the same) is stored as `RG11B10F` (three packed floats, no alpha: half the memory of `RGBA16F`, with no banding in its gradients; adapters that can't render to it keep it as `RGBA16F`), about 130 MB with its mips, as is the irradiance map below. Its gas is a product along each ray, so the nearer half of the samples, which is smooth across the sky, is baked first at half the resolution and multiplied in. The irradiance map made from it (`TexCube:genIRMap`) is at most 2048 a side however large the backdrop is: shaders read it at fixed mip levels, whose look was tuned at that size.
