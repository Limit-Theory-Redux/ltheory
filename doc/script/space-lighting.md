# Space lighting: rings, haze, god rays and ambient light

How a star system is lit beyond the direct starlight on each surface: planetary rings, the space haze, the light shafts round the star, and the ambient light of the nebula and the planets. The render passes behind them are in [the renderer guide](../engine/renderer.md#space-lighting-passes).

Settings live in `script/Config/Render/SpaceLightConfig.lua` (`Config.render.spaceLight`). For a single run, these environment variables each turn one effect off without touching the config (for A/B captures):
- `LTHEORY_NO_FOG=1`
- `LTHEORY_NO_AO=1`
- `LTHEORY_NO_GODRAYS=1`

## Planetary rings

A ring is a flat annulus (`Primitive.Ring`) in its planet's equatorial plane, tilted with the planet. `SolarSystemVisualizer` builds it and gives it the `PlanetRing` material:
- inner and outer radius;
- a seed;
- a thickness of 4% of its width;
- the planet's radius, for its shadow.

`res/shader/fragment/material/planetring.glsl` shades it as a thin layer of particles.

- **Structure.** The ring is an optical depth across its radius, worked out in `include/planet_ring.glsl`:
  - broad zones that thin toward the planet;
  - a fractal of fine ringlets;
  - a main division with a narrow ringlet in it;
  - ten narrow gaps;
  - a sharp outer edge with a narrow outer ringlet.

  Octaves finer than a pixel fade to their mean, so far bands don't shimmer. All per-ring randomness comes from an integer hash of the seed's bits, not from `sin`-based `noise()`, which drivers folded differently from one draw to the next and made the gaps jump. A faint variation along the orbit turns with the ring's Keplerian speed.
- **Light.**
  - **Lit side:** single scattering through the layer, which reflects the light.
  - **Far side:** the light is transmitted, so thin parts glow and dense parts stay dark.
  - **Phase function:** dusty, thin parts scatter forward, so they brighten when you look toward the star through them.
  - **Unlit-side glow:** a soft glow stands in for light scattered many times inside the ring.
  - **Ambient:** the nebula's irradiance on the face toward the eye. It is lifted 2.5×, the same as ships and rocks, so a dense band seen from its unlit side is dark but not black.
- **The planet's shadow on the ring.** Each fragment casts a ray toward the star and tests it against the planet's sphere. The penumbra widens with distance behind the planet and reddens, as light through an atmosphere would. The planet's day side also lights the ring a little (planetshine).
- **The ring's shadow on the planet.** `material/planet` includes the same `planet_ring` structure. Each surface point casts a ray toward the star, finds where it crosses the ring plane, and dims the light by the ring's optical depth there. So the bands the ring lays across the planet match its own gaps. `PlanetMaterials.planetRing` gives the planet the ring's normal, radii and seed.
- **Up close.** Within 40 thicknesses the ring becomes a volume. The view ray is marched through the slab, with the same optical depth spread over a gaussian vertical profile. Its single scattering adds up to the flat model's, so you can't see the switch between the two.
- **Fog.** The ring is drawn after the composite, so it looks the space fog up at its own depth (`applyFog`, `include/fog.glsl`). It sits in the same haze, clouds and storms as its planet.

## The space haze

The haze of the original Limit Theory: far things sink into the nebula behind them. Something seen through it fades toward a blurred mip of the backdrop in its direction: where the nebula is dark the haze is dark, and where it glows the haze glows. The backdrop itself stays sharp. Near things stay crisp, and at a planet's distance the haze covers a good part of it.

- **The medium.** It is `spaceFogDensity` (extinction per world unit) times the haze's strength. The fog's noise volume (four octaves of smooth noise) thickens and thins it into nebula wisps in world space:
  - `fog.cellScale`: 6000 units per cell of its coarsest octave;
  - `fog.wispContrast`: how strong the wisps are.

  Where the eye sits in the noise is worked out on the CPU in double precision, so the wisps stay put as the camera moves.
- **Strength.** Settings > Graphics > Space Haze (`GameState.render.spaceHaze`, 0–2, default `spaceLight.haze` = 1) scales the medium. `RenderCoreSystem` hands it to the shaders each frame with `Renderer:setSpaceHaze`.
- **One medium.** The haze is held in the space fog's froxel grid with the local clouds and the ion storms, filled and lit once per frame; the passes are in [the renderer guide](../engine/renderer.md#the-space-fog). Noise finer than a froxel across gives its mean. Each frame samples another depth in each slice and blends it with the previous frame's grid, so the wisps along the view rays average out instead of banding.
- **Its light.** The haze scatters two kinds of light toward the eye:
  - The star's glow: a forward phase function (Henyey-Greenstein g = 0.6, plus a quarter isotropic), tinted by the nebula round the star (`spaceFogGlowLight`). Planets and moons shadow it, and so do ships, rocks and stations through the star's shadow map, so the haze carries their shafts.
  - The nebula's overall colour (`spaceFogColor`), until the haze has veiled `spaceFogMax` (0.9) of what lies behind it. A far planet keeps at least a tenth of itself: still a shape.
- **What it veils.** Every surface takes the fog at its own depth: the composite for opaque things, `applyFog` for rings and atmospheres, `applyFogLight` for plumes, beams and shields. The local clouds' light stands out of the haze unveiled. The storms' is veiled by it only as far as a surface is.
- **The backdrop** is the nebula itself, so the haze doesn't hide it. A share of it (`spaceSkyHaze`) is softened into its blurred mip, the clouds and storms in front of it dim it, and it gets the star's glow in the haze, so the shafts show against it.

## God rays

These are screen-space shafts from the star past whatever stands in front of it. They only run while the star is within half a screen of the view and in front of the camera. `include/godrays.glsl`'s `godRayFade` fades them out as the star leaves.

1. **March** (`light/godray_march`, a quarter of the resolution on each axis): each texel steps 48 taps along the screen line toward the star. Each step covers `reach` (95%) of the way.
   - A tap adds the scene's light only where nothing nearer than the star stands: the star's disc, its corona, the lit haze round it, and a ring's dust in front of it.
   - The tap is weighted by how close to the star it is seen (`glowPower`, a power of the cosine to it) and falls off by `decay` per tap.
   - A planet, rock, ship or station gives nothing, so its shadow streaks away from the star past its edges.
   - The march starts at a per-texel random offset (interleaved gradient noise), so its steps show as fine grain rather than bands.
2. **Apply** (`light/godray_apply`): the rays are upsampled with a tent over the 3x3 texels round each pixel (four bilinear taps), which averages the march's grain away, and added to the HDR scene before bloom, times `strength` (0.8). Their colour is already the star's: the march gathers the scene's own pixels round it.
   - The rays add the scene round the star on top of that same scene, so near the star they lift its own glow by up to `strength` × `sourceCap`. Kept under 1 × white, the star reads as a bright disc with a modest glow. Much above it, the glow within several disc radii clips to a white blob, the wider the bigger the star looks.

Two guards keep a single bad pixel from spreading:
- **`sourceCap`:** a tap counts at most 1 per channel (white, as the tone mapping shows it), so neither the disc's light past white (the bloom spreads that) nor one very bright pixel can flood the rays.
- **NaN guard:** a tap that isn't a number is skipped (`c == c` fails for NaN), and the apply pass never adds a NaN or an infinity to the scene. Every pixel's march runs toward the star, so one bad texel near it would otherwise reach almost the whole screen, and bloom would then spread it further.

## Ambient light

- **The nebula's light.** `light/global` lights diffuse surfaces with the nebula's irradiance (`irMap`), lifted 2.5× (`ambientScale`). On its own it leaves a face turned from the star almost black. Metals reflect the environment map.
- **One radiance model.** The light passes read the albedo and write radiance; the composite takes it as it is. What a surface scatters is its albedo times the light. What it reflects (the sky, the star's highlight) is in its specular colour (`specularColor`, `include/deferred.glsl`):
  - a metal (`Material_Metal`) reflects in its own colour, F0 near 1;
  - a dielectric reflects light as it comes, white, F0 about 0.04: rock (`Material_Diffuse`), ice, and paint (`Material_Paint`).
  - White is an albedo of 1 (`whiteAlbedo`), the scale a dielectric writes: a hull's paint ends up the albedo its colour says. The metal materials' 3 × 2π output scale is no white, so a dielectric's reflection must not take it: it would be nearly 19 times its paint's own light.
  - A hull writes `Material_Paint` where its coat covers the metal and `Material_Metal` where scratches cut through to bare metal (`shiphull`).
  - So painted hulls show their colour with a satin sheen, and the bare metal shows in its scratches.
  - Each material's lanes (`ambient`, `starSpecular` in `SpaceLightConfig`) set how much of each term it takes.
- **The clouds' light.** The local nebula clouds and the ion storms glow, but the nebula's maps hold only the backdrop, not them. So `light/global` also takes their light from the fog's froxel grid (`cloudLight`):
  - It reads the media `light/fog_fill` put in the froxel at the surface, in those either side of it across the screen, and in those just in front of it and behind it. In front and behind count alike, so the side a ship is seen from doesn't change its light: behind a hull's sunlit side lies its own shadow, behind its dark side the sunlit medium. RenderCoreSystem fills the grid before the lighting pass for this.
  - It takes each froxel's light as it shines every way: `fog_fill` also stores the share of its light that is alike in every direction (its dust's scattering without the forward lobe, in the haze atlas's alpha). So a hull is no brighter for being seen toward the star.
  - Their glow, added up over `cloudReach` and less what their own gas and dust hide of it, lights the surface the same from every side. It shows in what the surface scatters and in what it reflects.
  - A hull inside or beside a glowing cloud takes on its colour, its dark side too, and one silhouetted against a cloud gets the cloud's light. In open space it adds nothing.
  - Each material's `cloud` lane sets its share; `LTHEORY_NO_CLOUD_LIGHT=1` turns it off for A/B captures (`Testbeds/LightScenes`, shot `fighter-cloud`).
- **Ambient occlusion** keeps that lift out of creases and contact points, so forms read without flattening the dark.
  - `light/ssao` works at a quarter of the resolution on each axis: 12 taps in the hemisphere round each normal, compared with the depth buffer.
  - Its radius is at most 30 km (`radius`) and at most 8% of the point's distance from the eye (`radiusPerDistance`), so up close it stays at a ship's scale.
  - An occluder much farther than the radius counts less, so a ship in front of a distant rock doesn't darken the rock.
  - Direct starlight isn't occluded here; its shadows come from the bodies.
- **Planetshine.** `CelestialLightingSystem` hands the directional light the planets and moons nearest the camera, each with its centre, radius and albedo.
  - `light/directional` shadows the starlight by each body's sphere, with a penumbra that widens behind it.
  - It adds the light each body's sunlit side throws back. That light falls off with the solid angle the body fills, follows the Lambert sphere's phase law, and wraps round a surface by the body's apparent size. A big planet close by lights even a face turned partly away from it.
