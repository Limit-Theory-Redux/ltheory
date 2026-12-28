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
- its optics and thickness (below);
- the planet's radius, for its shadow.

**Ring classes.** `AsteroidFieldGenerator.ring` draws how a ring takes the light from the ruleset's `asteroidRings.optics` (`Config/Gen/Rulesets/Shared/RingOptics.lua` without one), after the ring's other aspects. It sets a `RingOptics` component (class, optical depth, albedo) and a `Thickness`. The numbers follow the Solar System's rings:

| class | like | optical depth | albedo (icy / rocky) | thickness |
|---|---|---|---|---|
| dense | Saturn's A and B rings | 1.6..5 | 0.5..0.85 / 0.1..0.3 | 8..15 km |
| sheer | Saturn's C ring, the Cassini Division | 0.1..0.4 | 0.15..0.4 / 0.05..0.15 | 8..15 km |
| faint | Neptune's, Saturn's dusty rings | 1e-4..1e-2 | 0.3..0.6 / 0.03..0.1 | 15..50 km |

The optical depth is that of the ring's densest zones. Its structure thins it down to a twentieth in its other zones, ringlets and gaps. A giant's ring is dense a quarter of the time, sheer a quarter and faint half the time. A smaller world's ring is sheer or faint. Real rings are much thinner than these thicknesses: Saturn's main rings are some ten metres thick. The game's are thick enough to fly through, and thin enough to see as a sheet from close up. The belt's rocks fill the same slab, a gaussian of a quarter of the thickness (`AsteroidBeltData:getSigma`), and so do the fields' dust (`include/field_band`, `AsteroidFieldSystem.bandDensity`) and the debris round the eye. A star's belt keeps its spread of 8% of its width.

`res/shader/fragment/material/planetring.glsl` shades it as a thin layer of particles.

- **Structure.** The ring is an optical depth across its radius, worked out in `include/planet_ring.glsl`:
  - broad zones that thin toward the planet;
  - a fractal of fine ringlets;
  - a main division with a narrow ringlet in it;
  - ten narrow gaps;
  - a sharp outer edge with a narrow outer ringlet.

  Octaves finer than a pixel fade to their mean, so far bands don't shimmer. All per-ring randomness comes from an integer hash of the seed's bits, not from `sin`-based `noise()`, which drivers folded differently from one draw to the next and made the gaps jump. A faint variation along the orbit turns with the ring's Keplerian speed.
- **Light.** It uses the same convention as the planet's surface, where a Lambert surface is albedo × μ0 under the star's light. So a ring's brightness is directly comparable to its planet's day side.
  - **Lit side:** single scattering through the layer, I/F = ϖ P/4 · μ0/(μ0+μ) · (1 − exp(−τ(1/μ0 + 1/μ))). Here ϖ is the ring's albedo and P is its particles' phase, with a mean of 1 over the sphere.
  - **Far side:** the transmitted counterpart. Thin parts let the light through and dense parts stay dark.
  - **Phase function:** the rocks scatter like Lambert spheres: bright with the star behind the eye, dark looking toward it. The dust has two Henyey-Greenstein lobes, a sharp forward one (g 0.95) and a broad one (g 0.5), as Saturn's dusty rings do (Hedman & Stark 2015). Dust is all of a faint ring and the thin parts of a dense one. So a faint ring is barely there, except looking toward the star through it.
  - **Many scatterings:** a dense ring of bright rocks adds a near-Lambert term on its lit side, which makes a dense icy ring about as bright as its planet. On its unlit side, a soft glow comes through its middling parts.
  - **Ambient:** the nebula's irradiance on the face toward the eye. It is lifted 2.5×, the same as ships and rocks, so a dense band seen from its unlit side is dark but not black.
- **The planet's shadow on the ring.** Each fragment casts a ray toward the star and tests it against the planet's sphere. The penumbra widens with distance behind the planet and reddens, as light through an atmosphere would. The planet's day side also lights the ring a little (planetshine).
- **The ring's shadow on the planet.** `material/planet` includes the same `planet_ring` structure. Each surface point casts a ray toward the star and finds where it crosses the ring plane. So the bands the ring lays across the planet match its own gaps. `PlanetMaterials.planetRing` gives the planet the ring's normal, radii, seed and optics. What a band leaves is in `include/planet_ring_light`, the same for the ground, its rocks and grass and the clouds:
  - the star's light, by the ring's optical depth: next to none under a dense band, as under Saturn's B ring;
  - a little light scattered down through the ring, most from middling depths and bright particles;
  - 65% or more of the sky's light. That is more than a real sky over so broad a band would keep, so the ground there is dark but can be read. An airless world has no sky to light it, so its bands stay darker.
- **Up close.** Within 40 thicknesses the ring becomes a volume. The view ray is marched through the slab, with the same optical depth spread over a gaussian vertical profile. Its single scattering adds up to the flat model's, so you can't see the switch between the two.
- **Fog.** The ring is drawn after the composite, so it looks the space fog up at its own depth (`applyFog`, `include/fog.glsl`). It sits in the same haze, clouds and storms as its planet.

## The space haze

Thin gas fills a star system, in banks with clear space between, and the star lights it. It glows round the star and is dark on the far side; a bank is bright on its sunlit side and dark behind. It lies before everything, the sky too, and hides a share of it: near things stay crisp, far ones and the sky sink into it.

- **The medium.** It is `spaceFogDensity` (extinction per world unit) times the haze's strength. The fog's noise volume (four octaves of smooth noise) thickens and thins it in world space, at several sizes (`fog_fill`):
  - `fog.cellScale`: 6000 units per cell of the largest forms, `fog.wispContrast` how strong they are;
  - `hazeBanks`: banks of some thousands of kilometres, torn into billows of hundreds;
  - `hazeWisps`: wisps of tens of kilometres in its near part, with clear space between.

  Where the eye sits in the noise is worked out on the CPU in double precision, so the wisps stay put as the camera moves.
- **How much, how far off.** `include/haze_depth.glsl` is the one place that says so. Far off the medium is thin (`spaceFogBaseDensity`): it takes a fifth of a thing at 300 units (3,000 km) and half at 1,000. Near the eye it has a little more (`spaceNearHaze`, built up over `spaceNearReach`): 2 % at 10 km, 10 % at 50 km, 16 % at 100 km, 25 % at 400 km, so a field of rocks, a fleet or a line of stations has depth and a fight stays clear. It never hides more than `spaceFogMax` at the default strength. Its light ends at a distance (`spaceHazeReach`): lit all the way out, every line of sight would add up to the same brightness and no bank or gap would show. A planet's own ground and air do not take that near part: close to one its air is what veils it.
- **Strength.** Settings > Graphics > Space Haze (`GameState.render.spaceHaze`, 0–2, default `spaceLight.haze` = 1) scales the medium. `RenderCoreSystem` hands it to the shaders each frame with `Renderer:setSpaceHaze`. Behind the main menu it is a small share of the setting ([the menus](menus.md#behind-the-main-menu)).
- **One medium.** The haze is held in the space fog's froxel grid with the local clouds and the ion storms, filled and lit once per frame; the passes are in [the renderer guide](../engine/renderer.md#the-space-fog). Noise finer than a froxel across gives its mean. Each frame samples another depth in each slice and blends it with the previous frame's grid, so the wisps along the view rays average out instead of banding.
- **Its light.** The haze scatters two kinds of light toward the eye:
  - The star's glow, which leads (`spaceFogStarShare`): a forward phase function (Henyey-Greenstein g = 0.6, with a small part alike every way), tinted by the nebula round the star (`spaceFogGlowLight`). Planets and moons shadow it, and so do ships, rocks and stations through the star's shadow map, so the haze carries their shafts. The banks shade each other: `hazeShade` looks at how dense the haze is a little way toward the star.
  - A little of the nebula's overall colour (`spaceFogColor`, `spaceFogSkyShare` of it), leaning smoothly toward what the sky is like on that side and showing none of its shapes, dimmer deep in a bank.
- **Planets and moons** are veiled less: the haze takes at most three tenths of them at the default strength (`spaceBodyFogMax`, `spaceBodyFog`), on their surface in the composite and on their air. A planet is thousands of units away even when it fills much of the view, and its dark side has little light of its own: veiled as other things, it would take the sky's colour and look see-through. Dust and storms in front veil it as they do anything.
- **What it veils.** Every surface takes the fog at its own depth: the composite for opaque things, `applyFog` for rings and atmospheres, `applyFogLight` for plumes, beams and shields. The light of the clouds, the storms, the rings' dust and the dense fields' dust is dimmed by the haze in front of it as a surface is (`spaceHazeThrough`).
- **The backdrop** lies behind all of it and is taken as anything else is: what shows through the haze, the clouds and the storms (`fogBackdrop`), and their light on top. So no part of the sky shines through a bank at full strength.
- **The sky is lit by the star** (`spaceSkyLit`, `spaceLight.sky`): its gas is brighter near the star and takes the star's own colour close to it, and its relief is deepened, so lanes go black. Lit gas eases to a ceiling (`brightest`), so it never blows out. Settings > Graphics > Nebula contrast scales the relief.
- **Blasts and engines light it** (`light/haze_glow`, `spaceLight.hazeGlow`): each point light, and each burning engine, adds a glow to the haze round it, torn by noise and hidden by what stands in front. Settings > Graphics > Light in the haze scales it.
- **Dense fields have dust of their own** (`gravelDust` in `fog_fill`, `spaceLight.gravelDust`): torn clouds between the rocks, lit by the star in mostly its own colour and cut by the rocks' shadows. How thick it is goes with how many rocks the field has, so the few round a station raise none.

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

## Starlight on surfaces

The star's light is cast in the nebula's hue, as the original game cast its scene. The haze and the dust take all of it (`spaceLightTint` in `include/space_fog.glsl`); hulls, stations and rocks a fifth (`surfaceLightTint`), about as planets do, so a grey hull is grey in every system and a faction's paint can be told from another's.

## Ambient light

- **The nebula's light.** `light/global` lights diffuse surfaces with the nebula's irradiance (`irMap`), lifted 2.5× (`ambientScale`). On its own it leaves a face turned from the star almost black. Metals reflect the environment map.
- **One radiance model.** The light passes read the albedo and write radiance; the composite takes it as it is. What a surface scatters is its albedo times the light. What it reflects (the sky, the star's highlight) is in its specular colour (`specularColor`, `include/deferred.glsl`):
  - a metal (`Material_Metal`) reflects in its own colour, F0 near 1;
  - a dielectric reflects light as it comes, white, F0 about 0.04: rock (`Material_Diffuse`), ice, and paint (`Material_Paint`).
  - White is an albedo of 1 (`whiteAlbedo`), the scale a dielectric writes: a hull's paint ends up the albedo its colour says. The metal materials' 3 × 2π output scale is no white, so a dielectric's reflection must not take it: it would be nearly 19 times its paint's own light.
  - A hull writes `Material_Paint` where its coat covers the metal and `Material_Metal` where scratches cut through to bare metal (`shiphull`).
  - So painted hulls show their colour with a satin sheen, and the bare metal shows in its scratches.
  - Each material's lanes (`ambient`, `starSpecular` in `SpaceLightConfig`) set how much of each term it takes.
- **The clouds' light.** The local dust clouds scatter the star's light and the ion storms glow, but the nebula's maps hold only the backdrop, not them. So `light/global` also takes their light from the fog's froxel grid (`cloudLight`):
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
