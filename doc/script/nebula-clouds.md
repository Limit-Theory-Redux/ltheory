# Local nebula and dust clouds

Emission nebulae that hang beside some planets: glowing gas gathered into filaments and sheets, brightest along the rims that face the star, with dark lanes of dust through it. A ship can fly into one.

- **Generation settings:** `script/Config/Gen/NebulaCloudConfig.lua` (`Config.gen.nebulaClouds`).
- **Look settings:** `Config.render.spaceLight.nebulaClouds` in `script/Config/Render/SpaceLightConfig.lua`.
- `LTHEORY_NO_CLOUDS=1` leaves them out of the fog for a run.

## What a cloud is

A cloud is an entity with a `NebulaCloudComponent` (`CelestialEntities.NebulaCloud`): a position, a density, and a list of blobs. Each blob is a soft ellipsoid (`NebulaBlob`) with:
- an offset from the cloud's centre;
- radii, axis-aligned in world space;
- a density relative to the cloud's. A negative density *carves* the other blobs, cutting lanes and holes;
- two colours: the gas's glow where it lies shielded from the star (`color`, deep) and where the star's light ionizes it hard (`glow`, hot).

The cloud's density is `density` (2.5) times the space haze's density at a blob's centre. So a cloud is translucent, not a wall. The component also keeps a bounding radius round its additive blobs, used for culling and for the trigger.

## Placement

`SolarSystemVisualizer` calls `NebulaCloudSystem:populate(physicsWorld)` once it has materialized a system's planets.

**Where.** A planet clears the gas near it, so no cloud sits round a planet. What stays gathers at its Lagrange points L4 and L5, 60 degrees ahead of it and behind it on its orbit, where gas and dust can stay for good (the Kordylewski clouds of the Earth-Moon system, Jupiter's Trojan swarms). The rules in `Config/Gen/Rulesets/Shared/NebulaClouds` decide, by the planet's type (`RuleEvaluator`, an RNG seeded by the planet's seed, so the same system always has the same clouds):
- `trojan`: whether a planet has trojan clouds (a gas giant most often, a small hot world least);
- `points`: L4, L5 or both;
- `size`: a cloud's radius, 14–30 planet radii;
- `stretch`: how much longer it is along the orbit than across it (1.6–2.6).

**Orbit.** A cloud is a child of its planet's parent and has the planet's orbit, its phase turned by 60 degrees, so the orbits keep it at its point as the planet goes round. A planet without an orbit gets its clouds placed by turning its place about the parent's vertical axis, and they stay there.

**Clear zone.** No cloud comes nearer a planet or moon than `clearRadii` (40) of its radii: a cloud that would is shrunk to the room left, and left out if that leaves less than `minScale` (0.35) of it.

**Shape.** The blobs are spread along the orbit (`stretch` times the cloud's radius), less outward from the parent and least across the orbit's plane:
- **Additive blobs:** 9–12, within 55% of the cloud's radius from its centre along the orbit (times `stretch`), 45% outward and 25% across, each 35–70% of the cloud's size across its long axis.
- **Carving blobs:** 2–3, within 80% of the additive blobs' spread, and smaller (20–45%).
- **Shape:** each blob has one long axis and two shorter ones, at 15–55% of it: walls and sheets. A share of them (`pillars`, 0.3) are pillars instead: a column a little longer, 12–20% of it across.
- **Colours:** each cloud picks one of the `palettes` (a deep and a hot glow: hydrogen-alpha's red-pink with oxygen's teal, the same leaning teal, or a warmer one with sulphur's orange, all muted) and varies it per blob.

**Clean-up.** The registry reuses entity ids, so `populate` first drops every record whose entity is no longer a cloud, or that belongs to another physics world. Clouds from a torn-down scene never stand in for the new scene's. `NebulaCloudSystem:clear` forgets the records; the entities go with their scene, as children of the star system.

`Tests/Rendering/NebulaPlacementTest` checks the placement in a running system (`LTHEORY_NEBULA_SCENARIO`, `LTHEORY_NEBULA_SEED`): every cloud at 60 degrees from its planet round the planet's parent, at the planet's distance from it, clear of every planet and moon, and still there after the orbits have run.

## Drawing

Every frame `CelestialLightingSystem` asks `NebulaCloudSystem:blobsNear(eye, maxBlobs, maxDistance)` for the blobs nearest the camera and hands them to `RenderCoreSystem:setNebulaBlobs`:
- at most `maxBlobs` (16, the shader's array size);
- within `maxDistance` (200,000 units) of a cloud's edge;
- camera-relative.

**Choosing the blobs.**
1. The additive blobs nearest by the distance to their surface go in first.
2. Then the carving blobs of the clouds those belong to. Up to a quarter of the slots are kept for carving blobs, so a cloud keeps its lanes and holes.
3. Any slots left go to further additive blobs.
4. The list ends sorted near to far.

**In the fog's grid.** The clouds are part of the space fog: `light/fog_fill` works them out at every froxel of its grid, beside the haze and the ion storms ([the renderer guide](../engine/renderer.md#the-space-fog) has the passes). Their forms come from the fog's noise volume at two scales (`cellScales`: 5000 and 1200 units per cell); noise finer than a froxel gives its mean. At each froxel:
- **How much cloud:** `(1 - r²)²` inside each additive blob's ellipsoid, times what the carving blobs leave there. The large forms eat into it where it thins out, so a cloud's edge is ragged rather than round.
- **Gas:** gathered along the creases of ridged noise, warped by the large forms, into filaments and sheets. `wispiness` (0.8) sets how much.
- **Dust:** lanes where a second large field runs high, frayed by the fine one, with soft edges. `dust` (0.7) sets how much.
- **The star's light:** dimmed by the planets' shadows, by the star's shadow map, and by the cloud between the froxel and the star (`selfShadow`, 0.8): the blobs' depth toward the star, and a short probe toward it through the gas's own forms. So the near side of each filament is lit and its lee is not, which makes crisp rims.
- **Glow:** the gas glows by itself where the star's light ionizes it: dim where it is shielded, steeply brighter along the lit rims, and brightest where it is densest (with its density squared). Its colour runs from the deep glow to the hot one with the light it gets, in patches; `glow` (0.9) sets how bright.
- **Dust light:** the dust scatters a little of the star's light, forward (Henyey-Greenstein g = 0.4, plus a constant floor, times `scatter`), and of the nebula's own (`ambient`), in a muted shade of the cloud's colour.
- **Opacity:** glowing gas is thin (`gasOpacity`, 0.35); the dust dims what lies behind it far more (`dustOpacity`, 2.0).

The grid accumulates the froxels from the eye. A cloud's light is not veiled by the haze in front of it: a cloud stands out of the haze. Its gas and dust dim everything behind it, the haze's light included.

**Through surfaces.** Everything takes the fog at its own depth: the lighting composite for the opaque scene, and each translucent shader for itself (`applyFog`). A planet and its atmosphere and ring therefore sit in a cloud together, and a cloud in front of them veils all three alike. The grid holds a cloud as finely as a froxel (160 across the screen at high quality); the lighting composite adds the detail finer than that for opaque things and the backdrop (`light/fog_detail`: the gas marched per pixel, at another depth each frame, averaged over the frames by `light/fog_detail_resolve`), so filaments, rims and lanes are sharp there. Translucents see the grid's softer version.

**The detail's resolution and cost.** The Volumetric Quality setting (Settings > Graphics; `UserSettings.volumeQualities`) picks one of `Config.render.spaceLight.fog.qualities`; `LTHEORY_FOG_QUALITY` overrides it for a run. Each gives the grid's size and the detail's: `detail` steps per pixel at one pixel per `detailScale` of the screen's across.
- With `detailSparse` the detail is kept at `detailScale` but marched at half that per axis: each frame one pixel of every 2x2 is marched through its own ray, a different one each frame, and the resolve keeps the other three from the frames before (reprojected, clamped to what the march holds round the block). In four frames every pixel has been marched, so a still or slowly turning view has the full detail for a quarter of the march. Ultra keeps it at the screen's own resolution, marched at half (the march High had before); High and Medium at half, marched at a quarter.
- Where the view moves the detail across the screen by more than a pixel between frames, the resolve keeps less of the frames before (down to half of `detailHistory` at a few pixels), so flying through a cloud doesn't smear it.
- The steps go where the gas can be. The span the blobs cover is mostly thin or empty (between blobs, in carved hollows, in their faint shells), so it is cut into 16 pieces, the blobs' envelope (their profiles, no noise) is read at each, and the steps are shared out by envelope times length, a little going to an empty piece too so no gas is skipped outright. From inside a cloud the pieces start at the eye and lengthen with the square of their count, and nearer pieces get more steps, as a pixel there covers more of the cloud. Each step counts for the length it stands for, so the march adds up as an even one would. A storm's sphere is filled throughout, so its steps stay even (up to 8).
- The filaments have two finer octaves still, below the noise texture's (whose smallest forms come out blobby): analytic ridges (sines along rotated axes, folded into creases, twisted before folding), the second turned against the first and finer, each faded out as its cells near a pixel's size so neither aliases. Close up they fray into sharp threads; the grid and the shading probes never see them.

`Tests/Rendering/VolumeProbe` measures it: it puts the ship before the nearest cloud and storm, from outside and inside (and turning), and logs the frame's GPU time at the quality, at it with the detail marched densely at a quarter of the resolution (the old way), and without the detail, with screenshots (`LTHEORY_VOLUME_SHOTS`). Inside a cloud the detail costs several times what it does from outside; the PRs that change it give the measured figures.

**The backdrop behind them.** The system's own nebula, behind every cloud, is a cubemap generated once per system (`Shared/Generation/Nebula1`, `gen/nebula`), `Config.gen.nebulaRes` texels along each face's side (2048: its gas is smooth, and at 3072, about a texel a pixel at 2560 pixels across a 90 degree view, it looks the same). It is stored as `RG11B10F` (three packed floats, no alpha: half the memory of `RGBA16F`, with no banding in its gradients; adapters that can't render to it keep it as `RGBA16F`), about 130 MB with its mips, as is the irradiance map below. The irradiance map made from it (`TexCube:genIRMap`) is at most 2048 a side however large the backdrop is: shaders read it at fixed mip levels, whose look was tuned at that size.
