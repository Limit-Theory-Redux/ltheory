# Light shafts through ring dust

Inside a planet's ring, the rocks throw shafts of shadow through the dust round them. They are seen from any side, not only toward the star. Four pieces make this work:
- dense fields of rocks;
- belt and ring rocks casting into the star's shadow map ([The star's shadow map](star-shadows.md));
- a third shadow cascade big enough to hold whole rocks;
- the rings' dust as one of the space fog's media, lit past that map.

The space haze alone is far too thin at ship and rock scale for a shadow to show in it.

## Rock counts

`Config.render.belt` (`script/Config/Render/BeltConfig.lua`) sets how many rocks a field gets when `SolarSystemVisualizer` builds it:
- **A ring:** its density × `ringMax`, between `ringMin` (5,000) and `ringMax` (100,000).
- **A belt:** its circumference × density × `beltPerUnit` (0.05), between `beltMin` (2,000) and `beltMax` (100,000).

At most `maxDrawnPerFrame` (20,000) rocks per field are drawn each frame. A benchmark can override that with `AsteroidBeltRenderer.setMaxDrawnPerFrame`.

## Belt and ring rocks as shadow casters

Field rocks are drawn by a render function (texture-fetch instancing in `AsteroidBeltRenderer`), not as scene meshes, so the scene's caster list never sees them.
- A `RenderComponent` can carry a `shadowFn` next to its `renderFn` (`setShadowFn` and `getShadowFn`).
- `RenderCoreSystem:buildPassLists` collects every visible entity's `shadowFn`.
- `starShadows` calls each one for every cascade, with the open shadow pass, the cascade, and the frame's cascades.

Both belt renderers return one: the single-mesh renderer, and the procedural one with a mesh per variant ([Asteroids](asteroids.md)).

**Choosing casters.** A rock's shadow can fall across the view even when the rock is off screen, so casters are picked apart from the view (`newShadowCasters`):
1. At generation, the field's rocks are bucketed by angle round its axis, in 720 buckets.
2. Once per frame, only the buckets that a sphere round the outermost cascade's box covers are walked. Their rocks inside that box become the frame's candidates. Rocks spawned as entities are left out, because they cast as scene meshes.
3. For each cascade, the candidates that overlap it and are more than a texel across are drawn.

**Drawing.** Each cascade takes one instanced draw per mesh variant (`drawShadowCasters`):
- a coarse LOD of the rock mesh;
- `vertex/shadow_instanced`, which takes each rock's transform from the field's static data texture.

That shader reads both layouts: 4 texels per rock (the single-mesh renderer) or 5 (the procedural one). The fifth texel holds the rock's spin axis and rate, which the shader applies with the same spin clock the rocks are drawn with, so a spinning rock's shadow turns with it.

## Three cascades

`shadows.cascades` lists up to three half extents round the eye:

| Cascade | Half extent | For |
|---|---|---|
| 1 | 0.12 units (1.2 km) | a ship and what touches it |
| 2 | 3 units (30 km) | stations and ships round the player |
| 3 | 40 units (400 km) | whole rocks (up to 7 km across) and their shafts |

`depthRange` grows to 150 units, so a rock well behind the eye still shades what lies in front of it.
- The atlas is one square per cascade.
- The directional light and the fog loop over however many cascades there are (`shadowInfo.x`).
- Each fades out at the last cascade's rim.

## The dust

Only the planets' rings have it. A ring's rocks keep grinding each other's ice to bright dust. A star's belt is clear between its rocks: they seldom meet, and the star's light and pull clear what they shed. The dust between the planets hides less than a ten-millionth of what lies behind it (an optical depth of about 7e-8 at the Earth), far too little to see beside a star. A belt's dust shows only where something has just made it: a collision's trail ([Local dust clouds](nebula-clouds.md)) and the haze of a rubble pocket ([Asteroid debris](asteroid-debris.md)).

Each frame, `AsteroidFieldSystem:dustFieldsNear(eye, 2, reach, true)` lists the rings whose band comes within the outermost cascade of the eye, nearest plane first, at most two. `CelestialLightingSystem` hands them to `RenderCoreSystem:setDustFields`.

Each ring is its origin relative to the eye, its plane's normal (its inclination), its band's mid radius and its half width. The dust is laid out like the rocks (`AsteroidBeltRenderer.generateBeltAsteroids`), in `fog_fill`'s `fieldDust`:
- a triangle across the band's width;
- a gaussian across its plane, with a sigma of 8% of the width.

`light/fog_fill` adds the dust to each froxel within reach as one more medium, next to the haze, the clouds and the storms.

- **Density:** `shaftDust` (0.015 per world unit where the ring is densest) times the profile above.
- **Starlight:** the share real grains send on (0.6 of what meets them, spread over the sphere: a quarter of it against a white surface facing the star), with a mild forward lobe (Henyey-Greenstein g = 0.3, averaging 1), capped at `dustPhaseMax` (1.5) times its mean, so looking toward the star through the dust doesn't blind the view or wash the rocks' silhouettes out. It is shaded by the froxel's star visibility: the planets' shadows times the shadow map. That is where the shafts come from.
- **Nebula light:** only `dustAmbient` (0.05) of it, so the dust in a rock's shade goes nearly dark.
- **Reach:** the dust thins out from 0.8 to 1.5 times the outermost cascade's extent from the eye. Past the shadow map it would turn a ring seen from afar into a wall.
- **From afar:** as it thins out, each ring's dust band takes over (`Config.render.spaceLight.dustBands`, drawn in `light/fog_detail`). The band has the same layout and light, but is far thinner: straight across its plane it hides `depth` (0.3) of what lies behind it at density 0.5, and never more than `maxDepth` (1.2) along any ray. A ring stays visible as a veil from any distance, edge-on as a glowing line, and flying out of it never switches its dust off. The renderer guide's fog section has the details.

The fog's history blends each froxel with the previous frame's, reprojected, which averages the shafts along each slice. They stay steady as the camera moves.

## What shows

- **Looking toward the star from a rock's shade:** rays fan out round the rock's outline.
- **From the side:** a big rock's shaft is a darker band across the dust. The ring's small rocks are about 10 units apart and mostly under a unit across, so their shafts are too thin and sparse to show across the view. A beam through a dark room needs a big occluder near the camera.

Set `shaftDust` to 0 to turn the dust off. Turning the shadow map off (`LTHEORY_NO_SHADOWS=1`) leaves the dust evenly lit.

## Cost

On an M1 Air at 1920×1080:
- the rocks in three cascades add about 1 ms of GPU time;
- the dust adds almost nothing, because `fog_fill` already samples the shadow map for each froxel.
