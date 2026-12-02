# Local nebula and dust clouds

Soft clouds of gas and dust that hang beside some planets. They are thicker patches of the space haze: lit by the star, shaded on their far side, broken into wisps and lanes. A ship can fly into one.

- **Generation settings:** `script/Config/Gen/NebulaCloudConfig.lua` (`Config.gen.nebulaClouds`).
- **Look settings:** `Config.render.spaceLight.nebulaClouds` in `script/Config/Render/SpaceLightConfig.lua`.
- `LTHEORY_NO_CLOUDS=1` leaves them out of the fog for a run.

## What a cloud is

A cloud is an entity with a `NebulaCloudComponent` (`CelestialEntities.NebulaCloud`): a position, a density, and a list of blobs. Each blob is a soft ellipsoid (`NebulaBlob`) with:
- an offset from the cloud's centre;
- radii, axis-aligned in world space;
- a density relative to the cloud's. A negative density *carves* the other blobs, cutting lanes and holes;
- a tint.

The cloud's density is `density` (2.5) times the space haze's density at a blob's centre. So a cloud is translucent, not a wall. The component also keeps a bounding radius round its additive blobs, used for culling and for the trigger.

## Placement

`SolarSystemVisualizer` calls `NebulaCloudSystem:populate(physicsWorld)` once it has materialized a system's planets.

**Which planets.** Each planet without a cloud gets one with probability `chancePerPlanet` (0.6). The roll comes from an RNG seeded by the planet's seed, so the same system always has the same clouds.

**Sizes.** All sizes are in the planet's radii, so a cloud looks the same whatever the system's scale:
- **Centre:** 2.5–6 radii from the planet's, in a random direction, with the height squashed to 30% so clouds stay near the planet's plane.
- **Cloud radius:** 2.5–5 planet radii.
- **Additive blobs:** 7–11, within 55% of the cloud's radius from its centre, each 35–70% of the cloud's size across its long axis.
- **Carving blobs:** 2–4, within 45% of the cloud's radius, and smaller (20–45%).
- **Shape:** each blob has one long axis and two shorter ones, at 35–80% of it.
- **Tint:** each cloud picks one of four (cool emission, warm dust, pale gas, magenta) and varies it per blob.

**Triggers.** Each cloud gets a sphere trigger (`Trigger.CreateSphere`) in the physics world, the size of its bounding radius. `NebulaCloudSystem:isInside(rb)` takes the bodies that trigger holds (Rapier's broad phase) and checks the cloud's density where the body is. `NebulaCloudSystem:densityAt(pos)` gives the density of all clouds at a point.

**Clean-up.** The registry reuses entity ids, so `populate` first drops every record whose entity is no longer a cloud, or that belongs to another physics world. Clouds from a torn-down scene never stand in for the new scene's. `NebulaCloudSystem:clear` removes the triggers and the entities.

## Drawing

Every frame `CelestialLightingSystem` asks `NebulaCloudSystem:blobsNear(eye, maxBlobs, maxDistance)` for the blobs nearest the camera and hands them to `RenderCoreSystem:setNebulaBlobs`:
- at most `maxBlobs` (16, the shader's array size);
- within `maxDistance` (200,000 units) of a cloud's edge;
- camera-relative.

**Choosing the blobs.**
1. The additive blobs nearest by the distance to their surface go in first.
2. Then the carving blobs of the clouds those belong to. Up to a quarter of the slots are kept for carving blobs, so a cloud keeps its lanes and holes.
3. Any slots left go to further additive blobs.
4. The list ends sorted near to far, the order the fog pass composites them in.

**The march.** `light/volfog` marches the blobs per pixel, alongside the haze. Each additive blob the view ray crosses is sampled `steps` (6) times across its own interval, up to the surface's depth. At each sample:
- **Density:** `(1 - r²)²` inside the ellipsoid, times what the carving blobs leave there.
- **Wisps:** three octaves of value noise, at a quarter, a tenth and a twenty-fifth of the haze's finest cell. The finer two are warped by the coarse one, so the smooth shells break into filaments and knots. `wispiness` (0.8) sets how much.
- **Starlight:** dimmed by the planets' shadows, and by the blob's own dust between the sample and the star (`selfShadow`, 0.8). That is what makes the far side dark. A third of the light falls off four times slower, standing in for light scattered many times inside the dust.
- **Scattering:** the starlight scatters with a forward lobe (Henyey-Greenstein g = 0.4, plus a constant floor), times `scatter`. The nebula's own light adds `ambient` (0.6).
- **Colour:** times the blob's tint.

The clouds' light and transmittance join the haze's into the one `c * a + rgb` the composite applies to each surface:
1. The haze fades the surface toward its colour.
2. The clouds in front dim that and add their light.

So a coloured cloud doesn't pull the global haze toward its tint. A cloud stands out of the haze unveiled: it *is* the haze, thickened.

**Through atmospheres.** A planet's atmosphere is drawn after the composite and puts the haze on itself, so it would show unveiled through a cloud in front of it. The fog pass therefore also writes the clouds alone to a second target. The atmosphere reads it at its pixel after its own haze, so a planet and its atmosphere sit in the cloud together. That target is at a quarter of the resolution on each axis, so the atmosphere's rim can show a faint step inside a cloud.
