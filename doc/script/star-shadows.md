# The star's shadow map

Ships, rocks and stations shadow the star's light: a ship's wing shades its own hull, a station shades the ship docked beside it, a rock shades its neighbour. Planets and moons don't go through the map. They keep their analytic sphere shadows (see [Space lighting](space-lighting.md#ambient-light)), which reach any distance.

- **Settings:** `Config.render.spaceLight.shadows` in `script/Config/Render/SpaceLightConfig.lua`.
- `LTHEORY_NO_SHADOWS=1` turns the map off for a run, like the other `LTHEORY_NO_*` switches.

## What casts

`RenderCoreSystem:buildPassLists` walks the scene once per frame. Alongside the draw lists, it keeps every opaque rigid body up to `casterMaxRadius` (5 world units) across:
- its meshes (hull, turrets, thrusters);
- its camera-relative world matrix, copied per caster, because the scene's transform pointers don't outlive the next `addTransform`;
- its centre and radius.

Bigger bodies are planets and moons, which cast analytically.

Casters are collected whether or not they are on screen, so a ship behind the camera still shadows what is in view. Asteroid belt and ring rocks drawn through a render function (texture-fetch instancing) aren't on the scene list. Their field's `RenderComponent` carries a `shadowFn` that draws them into each cascade instead (see [Light shafts through ring and belt dust](ring-dust-shafts.md#belt-and-ring-rocks-as-shadow-casters)).

## The map

The star is a directional light, so its view is an orthographic box:
- `R` and `U` run across the light;
- `F` runs along it, from the star toward the scene;
- all of it relative to the camera (`include/star_shadow.glsl`).

The map is an atlas of square cascades, each centred on the eye:

| Cascade | Half extent | Texel at 2048 per side | For |
|---|---|---|---|
| near | 0.12 world units (1.2 km) | about 1.2 m | a ship and what touches it |
| far | 3 world units (30 km) | about 30 m | stations, rocks, ships round the player |
| outer | 40 world units (400 km) | about 390 m | whole field rocks (up to 7 km across) and their shafts |

**Holding still.** Each cascade's centre is snapped to whole texels in absolute (double-precision) coordinates, so shadows don't crawl or shimmer as the camera moves.

**Depth range.** Casters are kept within `depthRange` (150 units) either way along the light.

**What the map stores.** The distance along `F`, in world units, of the nearest caster: an R32F texture, with a Depth32F attachment that keeps the nearest.

**Which cascades a caster goes into.** Only those it overlaps, and only where it is more than a texel across. A ship far off doesn't fill the near cascade with sub-texel noise.

## The lookup

`light/directional`'s `starShadow` shades the star's light at each lit point. It is only tested where the star's light actually falls, so faces turned away and points in a planet's shadow skip it.

1. **Choose the cascade.** It takes the nearest cascade that holds the point, within 97% of its extent.
2. **Normal offset.** The point is pushed off its surface along the normal by `normalOffset` (1.5) texels, more on faces at a grazing angle to the light.
3. **Depth bias.** It is compared with `depthBias` (1.5) texels of slack, also scaled up with the slope. Together the two keep lit faces from shadowing themselves ("acne") without lifting shadows off their casters.
4. **Filter.** A 4×4 tent filter of 16 depth tests (`texelFetch`) softens the edge across about two texels.
5. **Fade.** Toward the outer cascade's rim the shadow fades out, so its edge never shows as a line.

## Cost

On an Apple M1 at 2560×1440:
- the shadow pass costs about as much as the ambient-occlusion pass, about 2% of the frame;
- with the lookups the frame is about 3% more expensive.

The pass is skipped entirely when nothing casts.
