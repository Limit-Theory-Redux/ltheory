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
4. bloom (`bloom`), then the anamorphic streaks (`streak`);
5. FXAA and sharpening (`fxaa`, `sharpen`): the sharpening spares strong edges, so it does not undo the FXAA;
6. the HDR colour grade (`colorgrade`), still before the tonemap;
7. the tonemap (`tonemap`);
8. the travel-drive and interference effects, dither, vignette, radial blur and film grain.

## Looks

| Look | What it is |
|---|---|
| Realistic | The scene's own colour: the Neutral grade, no tint or lift, a little lens |
| Limit Theory Redux | The game's own look: the configs as they are |
| Limit Theory | The original Limit Theory's painterly look, as Josh Parnell made it: soft glows, a violet mist, grain |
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
- it may not set a player setting's field: `tonemap.exposure` (Brightness), `bloom.enable`, `fxaa.enable`,
  `film.enable` (Film Grain), `autoExposure.localExposure.enable` (Local Exposure) and `spaceLight.haze` (Space
  Haze);
- it may not set a field that sizes render targets: `autoExposure.grid` and `autoExposure.bands`;
- a list (a colour, a curve's points) is one value: a look replaces it whole.

To add a look, add it to `Enums.Looks` and to `Config.render.looks` (`order`, `names` and `presets`, and an alias
if it wants a short name).

### Photo mode

Photo mode's look (RenderCoreSystem's `photoFx`, see [cameras](cameras.md#photo-mode)) goes on top of the game's. It
starts from the game's look: its colour grade and LUT, saturation, contrast, temperature, vignette, aberration, split tone and
glow are the look's, and its shadows, midtones and highlights move the look's lift, gamma and gain. Its Look row (and
the Look key while it is open) switches the game's look under it; the grade and those sliders then start from the new
look. When photo mode closes, the game's own look is back.

## Colour LUTs

`tonemap.lut` grades the finished colour with a lookup table, last in the tonemap pass, on the display value (after
the curve, the split tone and gamma). `file` names `res/lut/<file>.png`; `""` is none and costs nothing. `strength`
blends it in, 0 to 1.

A LUT is 32³ entries, stored as a PNG strip 32 wide and 1024 tall: slice blue from the top, red across, green down.
`res/lut/identity.png` changes nothing. `ColorTables` (`Modules/Rendering/Managers`) loads a file once into a 3D
texture; a file that is missing, damaged or the wrong shape logs a warning and grades nothing.

In photo mode the LUT is a pass of its own (`filter/lut`) instead, after the darkened corners and the lens flares and
before the film grain, and may be any of the choice (`Config.render.photo.tables`, then the player's own files).
The choice starts with the scene's colour grades (`Config.render.photo.grades`, `Enums.ColorGrades`): these are no
LUTs but the grade pass's own (`filter/colorgrade`), on the scene's light before the curve, and leave the game look's
LUT over them. Photo mode opens with the game look's own grade.

The grades are a few numbers each in `tools/lut/make_lut.py` (tints, saturation per band, contrast, a power on
lightness, a lifted black point, all in Oklab), baked by running it. As in a cinema's chain, where the grade lies over
a film stock, all but `violetdust` and `deepspace` start from a real film: a preset of
[t3mujinpack](https://github.com/t3mujin/t3mujinpack) (MIT, `res/lut/LICENSE.txt`), whose curves in CIE Lab are in
`tools/lut/films.json` and applied by `tools/lut/film.py`. The black and white film's preset mixes X, Y and Z first.

A film pushes strong colours past what the screen shows. Cut off at 0, such a channel draws a line across a smooth sky:
on the display's scale it falls ever faster just before it stops. So `make_lut.py` eases it: below a small share of the
brightest channel (`EASE`) it goes on at the slope it has there and levels out above 0. The other channels stay as they
are.

| LUT | What it does | Film |
|---|---|---|
| `violetdust` | Muted colour, the blacks lifted into a violet-grey mist, soft contrast: the Limit Theory look's | – |
| `limittheory` | Violet shadows against golden light | Kodak Portra 400 VC |
| `tealhaze` | Green-teal shadows and mid-tones, pale light, a little mist | Fuji Pro 400H |
| `ember` | The cinematic split: teal shadows, orange light, more contrast | CineStill 50D |
| `bleach` | Steel, a bleach bypass: most colour gone, hard contrast, cold | Kodak Ektachrome 100 GX |
| `fadedfilm` | An old print gone yellow: bleached colour, the blacks a dull green-grey | Agfa Vista 200 |
| `deepspace` | Sunk mid-tones, a blue-black void, clean white light: the Deep Space look's | – |
| `voidviolet` | `violetdust` gone dark: violet blacks crushed, violet-red mid-tones sunk | Fuji Velvia 100 |
| `abyss` | Near black and near monochrome, steel blue, only the brightest light survives | Kodak Elite Chrome 400 |
| `grim` | A dirty war: brown greys, hard contrast, sunk mid-tones | Kodak Kodachrome 64 |
| `softportrait` | A film for faces: low contrast, open shadows, a rosy warmth, gently muted | Kodak Portra 400 |
| `vividslide` | A landscape reversal film: deep blacks, hard contrast, the strongest colour, violet in the dark | Fuji Velvia 50 |
| `blueslide` | A cold reversal film: blue shade far into the mid-tones, clean cool whites | Kodak Ektachrome 100 G |
| `silver` | The reporters' black and white film, a trace of a warm print | Kodak Tri-X 400 |
| `twocolour` | The early process of two dyes: everything between orange-red and blue-green | Kodak Kodachrome 25 |
| `sungold` | A ship close to its star: blinding gold light, cold and nearly colourless shade | Kodak Gold 200 |
| `whitestation` | Clean and clinical: bright, even, cool white, what colour there is faint | Fuji Astia 100F |
| `oldfreighter` | A worn working ship: green dark that stays readable, dull yellow-green lamps | CineStill 800T |
| `cinemanight` | Cinema film for lamp light, as it is | CineStill 800T |
| `oldslide` | The magazines' slide film, as it is | Kodak Kodachrome 200 |

What a look adds to its film, its tints above all, is set by eye. A film's preset is a photographer's match of it, not
its maker's own data.

A grade made in another tool on a capture can replace one: run its LUT over `identity.png` and save the result under
the LUT's name.

## Film grain

`film.grain` lays film grain over the finished picture (`filter/film.glsl`), strongest in the mid-tones and new every
frame; PhotoConfig's `grainSize` is its size. 0 is none and costs nothing. A look may set it, and photo mode's grain
starts from it. The player's Film Grain setting (Settings → Graphics, `film.enable`) turns every look's grain off; photo
mode's own grain still works. The noise comes from an integer hash: a `fract` or sine hash of the screen's coordinates
loses its precision across the screen and weaves a regular pattern into the grain.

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

### Streaks

`streak` (`RenderCoreSystem:streak`, `filter/streak_*`; off with the bloom): the line an anamorphic lens draws through a small, very
bright light, added after the bloom and before the tone curve. It is taken from the picture, so any light bright enough
gets one: an engine, a hit, a flash of lightning.
- `streak_pre` keeps, at a quarter of the frame's size, what is brighter than `threshold` once exposed. A pixel whose
  surroundings are as bright (two rings of eight looks) gives none: a lit hull, a planet or a fireball doesn't streak.
  A tall light gives its streak from its middle, so it is a line and not a bar. The threshold rises with the brightness
  setting, so the UI never streaks;
- `streak_down` halves the width level by level until the light is spread over the whole frame, `streak_up` adds the levels
  up again, so a streak falls off as one over the distance;
- `streak` adds them, `coating`'s share of them in the lens coating's colour, never brighter than `limit`.

The Realistic look has them fainter. Stars and explosions have a flare of their own on top, drawn in the same lens
after the tone curve (`LensFlareSystem`, `filter/lensflare`: see [Stars](stars.md)).

### Bloom

`bloom`, in `filter/bloomcomposite.glsl`, over three rounds of a wider blur at a quarter of the resolution
(`radius` taps). It adds Josh's two blooms:
- `spread`: how much of the blur's colour spreads into the dark parts of the frame;
- `haze`: a geometric average with the blur where it is dark, a soft haze that keeps detail;
- `glow`: the HDR glow round bright light, the blur weighted by its luminance to the power 1.5 and added over
  the three rounds. `glowTint` pulls its hue toward a colour, by the tint's fourth value. It is 0 but in the
  Limit Theory look.

### Dreamy grittiness

The original's frames are grittier than ours and still soft: on a reference shot the owner chose, the fine detail
(the mean of a Laplacian) is several times ours, while the light around stars and lit hulls blooms wide. Over Josh's
values the look adds, as picked by the owner from captures of stronger and weaker sets:
- a stronger split tone (`strength` 1.25) and HDR glow (`glow` 0.6, `glowTint` 0.15), and Josh's `haze` and
  `spread` blooms at 0.25: big soft glows in the light's own colour and a haze over the dark;
- `keepHue` 0.75: a lit hull keeps most of its colour as it rolls off to white;
- the `violetdust` LUT at 0.75: muted colour and a violet-grey mist in the blacks;
- sharpening (`sharpen.strength` 1.0) and film grain (`film.grain` 0.04): crisp edges under fine grain;
- a vignette of 0.35.

With them the frames' fine detail is about 1.5 to 4.5 times the look's without, still under the reference's.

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
