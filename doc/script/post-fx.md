# Post-processing and the game's looks

The picture goes through a chain of post-processing passes after the scene is drawn. Which values those passes
use is the player's **look**: Realistic, Limit Theory Redux (the default), Limit Theory or Deep Space. This page
explains the chain, the looks and how to add or change one.

Settings live in `script/Config/Render/PostFxConfig.lua` (`Config.render.postFx`), the looks in
`script/Config/Render/LookConfig.lua` (`Config.render.looks`). The passes run in `RenderCoreSystem:render`
(`script/Modules/Rendering/Systems/RenderCoreSystem.lua`) and their shaders are in `res/shader/fragment/filter/`.
The render passes before them are in [the renderer guide](../engine/renderer.md).

## The chain

In order, on the HDR scene:
1. panini projection;
2. downsample;
3. chromatic aberration (`aberration`);
4. bloom (`bloom`);
5. FXAA and sharpening (`fxaa`, `sharpen`);
6. the HDR colour grade (`colorgrade`), still before the tonemap;
7. the tonemap (`tonemap`);
8. the travel-drive and interference effects, dither, vignette, radial blur and film grain.

## Looks

| Look | What it is |
|---|---|
| Realistic | The scene's own colour: the Neutral grade, no tint or lift, a little lens |
| Limit Theory Redux | The game's own look: the configs as they are |
| Limit Theory | The original Limit Theory's painterly look, as Josh Parnell made it |
| Deep Space | Darker and grimmer: the original's curve, graded low key and cold by the `deepspace` LUT |

The player picks one in Settings → Graphics → Look (`GameState.render.look`, kept in user.ini) or steps through
them with the Look key, `.` (`GeneralActions.CycleLook`). For captures, `LTHEORY_LOOK` picks one and wins over the
setting: `realistic`, `redux`, `lt` or `deep` (the short names are `Config.render.looks.aliases`).

### How a look works

A look holds only what it changes, in the shape of the configs it changes:
- `postFx` over `Config.render.postFx`;
- `spaceLight` over `Config.render.spaceLight`.

`Shared/Rendering/Looks.lua` writes the look's values into those config tables, which the post chain and the
lights read every frame. Before the first switch it reads the configs' own value of every field some look sets,
and every switch puts all of those back before it writes the new look's. So a look always starts from the values
in PostFxConfig and SpaceLightConfig, and the Limit Theory Redux look, which sets nothing, is exactly them.

Switching costs nothing per frame and rebuilds no pipeline: the tonemapper and the colour grade are uniforms of
their passes, like every other value a look sets.

The rules for a look's fields (`Looks` warns and skips a field that breaks them):
- it may set only fields the config files have, so that switching can put them back;
- it may not set a player setting's field: `tonemap.exposure` (Brightness), `bloom.enable`, `fxaa.enable` and
  `spaceLight.haze` (Space Haze);
- it may not set a field that sizes render targets: `autoExposure.grid` and `autoExposure.bands`;
- a list (a colour, a curve's points) is one value: a look replaces it whole.

To add a look, add it to `Enums.Looks` and to `Config.render.looks` (`order`, `names` and `presets`, and an alias
if it wants a short name).

### Photo mode

Photo mode's look (RenderCoreSystem's `photoFx`, see [cameras](cameras.md#photo-mode)) goes on top of the game's. It
starts from the game's look: its colour grade, saturation, contrast, temperature, vignette, aberration, split tone and
glow are the look's, and its shadows, midtones and highlights move the look's lift, gamma and gain. Its Look row (and
the Look key while it is open) switches the game's look under it; the grade and those sliders then start from the new
look. When photo mode closes, the game's own look is back.

## The Limit Theory look

The original Limit Theory was not photoreal. Its frames read as paintings: dark space with a deep, saturated nebula
hue in the shadows, highlights that roll off to white instead of clipping, a blue-to-warm split tone across the
screen, and a soft glow round bright light. The Limit Theory look brings that back.

### Where it comes from

Josh Parnell's 2019 shaders are in the git history (commit `4f6c91c35`): `filter/tonemap`, `filter/bloomcomposite`,
`filter/bloom2`, `filter/colorgrade` and the bezier LUTs of `Gen/ColorLUT.lua`. The Limit Theory look takes back his
curve, his grade, his glow and his vignette (its strength and hardness, before the curve), and leaves out the colour
fringes over the whole frame.

What he wrote about the look, in the forum archive:
- the colour grade, varying across the screen:
  [Week of October 19, 2014](https://limit-theory-redux.github.io/forum-archive-public/t/3717/) and
  [Week of November 23, 2014](https://limit-theory-redux.github.io/forum-archive-public/t/3875/);
- a grade for every system, made procedurally:
  [May 5, 2017](https://limit-theory-redux.github.io/forum-archive-public/t/6050/);
- the HDR glow and the tonemap:
  [Week of October 13, 2013](https://limit-theory-redux.github.io/forum-archive-public/t/1534/) and
  [Week of April 20, 2014](https://limit-theory-redux.github.io/forum-archive-public/t/2790/).

### The tonemap curve

The look sets `tonemap.mode = Enums.Tonemappers.LimitTheory` (mode 13 in `filter/tonemap.glsl`); its curve's
values are `tonemap.limitTheory`.

The curve works on the gamma-encoded value g: `1 - exp(-k * g^(power + g))`. Shadows stay close to plain sRGB, so
the nebula's hue survives in them, and highlights roll off to white. `k = 2.3` and `power = 1.25` are Josh's.

Two settings go before it:
- `scale` multiplies the exposed scene;
- `black` is a black point, `x * x^toe / (x^toe + black^toe)`. It sinks the space haze's grey veil toward black,
  as the original's frames were: their darkest pixels are near black, where the haze left Redux's at a grey floor.
  With `toe = 1` (`x^2 / (x + black)`) a bright value loses about `black`; a higher toe leaves it nearly whole and
  sinks the shadows harder.

One setting goes after it: `keepHue`. Per channel, the shoulder turns a bright colour white, so a lit hull or an
engine flare loses its colour. `keepHue` blends in the curve applied to the brightest channel alone, the others
scaled with it, which keeps the hue: 0 is per channel, 1 keeps it whole.

### The split tone

`tonemap.splitTone`, after the curve, for any tonemapper; off but in the Limit Theory look. On the display value,
each channel goes through a quartic bezier with its ends fixed at 0 and 1. Its three inner control points (`points`,
one red-green-blue triple each) are those at the screen's bottom-left corner. They move by `across` toward the right
edge, by `up` toward the top and by `diagonal` times `sqrt(u v)`. An identity curve has the points 0.25, 0.5 and
0.75.

Josh's points give:
- blue, lifted shadows, more at the bottom of the screen;
- an S-curve on red;
- highlights that turn warmer toward the top right.

`strength` blends it in: 0 is none, 1 is his.

#### Every system its own mood

`tonemap.splitTone.perSystem.amplitude`. When a system's sky is made (`script/Shared/Generation/Skybox.lua`),
`RenderCoreSystem:setSystemGrade` moves every control point by a Gaussian of this size, clamped to 2.5 of them. The
Gaussians come from the system's seed, so a system always looks the same and two systems differ a little. It shows
wherever the split tone is on: in the Limit Theory look.

### Bloom

`bloom`, in `filter/bloomcomposite.glsl`, over three rounds of a wider blur at a quarter of the resolution
(`radius` taps). It adds Josh's two blooms:
- `spread`: how much of the blur's colour spreads into the dark parts of the frame;
- `haze`: a geometric average with the blur where it is dark, a soft haze that keeps detail;
- `glow`: the HDR glow round bright light, the blur weighted by its luminance to the power 1.5 and added over
  the three rounds. `glowTint` pulls its hue toward a colour, by the tint's fourth value. It is 0 but in the
  Limit Theory look.

### The vignette before the curve

The look sets `vignette.beforeCurve`: the tonemap darkens the corners on the HDR light, before its curve, in place of
the vignette pass after it, as the original did. A light near a corner bright enough still shows through and blooms,
where the pass after the curve caps it. Photo mode's vignette slider works on either.

### Fitting to the original

The settings were fitted to 100 of the original's published shots. The shots are copyrighted: use them only as
a reference, and never commit them. Their measurements:

| Measure | Median | 10th–90th percentile |
|---|---|---|
| mean luma (0–255) | 33 | 23–50 |
| 1st percentile | 4 | |
| median luma | 27 | |
| 99.9th percentile | 218 | |
| clipped pixels | 0.11% | |
| HSV saturation | 0.58 | |
| shadow chroma | 0.61 | |
| mid-tone chroma | 0.49 | |
| highlight chroma | 0.26 | |
| hue in its best 60° band | 95% | |
| vignette | 0.78 | |

A star's glow on those shots:
- a white core out to 2–4% of the screen's height;
- half of its peak at 6–10%;
- the background reached at 20–30%.

The tonemap's `scale` and `black` and the look's `colorgrade.saturation` came from a search over captures of the
same scenes (game start, a station, a nebula, a planet, the ship gallery), scored against the spread above.

To compare a capture with the reference, capture fixed scenes with `LTHEORY_CAPTURE`, `LTHEORY_CAPTURE_FRAME`,
`LTHEORY_CAPTURE_SIZE` and `LTHEORY_CAPTURE_SEED`, then measure them the same way.

### Exposure

Exposure is applied before the curve and is not part of the fit. Under the LimitTheory curve, a scene value of 0.18
(before the colour grade's `preExposure` and the tonemap's `exposure`, 1.2 each) comes out at about 61 of 255, and
white (250 of 255) is reached about 3.4 stops above it.
