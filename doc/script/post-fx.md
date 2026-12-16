# Post-processing and the game's looks

The picture goes through a chain of post-processing passes after the scene is drawn. Which values those passes
use is the player's **look**: Realistic, Limit Theory Redux (the default) or Limit Theory. This page explains the
chain, the looks and how to add or change one.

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

The player picks one in Settings → Graphics → Look (`GameState.render.look`, kept in user.ini) or steps through
them with the Look key, `.` (`GeneralActions.CycleLook`). For captures, `LTHEORY_LOOK` picks one and wins over the
setting: `realistic`, `redux` or `lt` (the short names are `Config.render.looks.aliases`).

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
- a list (a colour, a curve's points) is one value: a look replaces it whole.

To add a look, add it to `Enums.Looks` and to `Config.render.looks` (`order`, `names` and `presets`, and an alias
if it wants a short name).

### Photo mode

Photo mode's look (RenderCoreSystem's `photoFx`, see [cameras](cameras.md#photo-mode)) goes on top of the game's.
It starts from the game's look: its colour grade, saturation, contrast, temperature, vignette and aberration are
the look's. Its Look row (and the Look key while it is open) switches the game's look under it; the grade and those
sliders then start from the new look. When photo mode closes, the game's own look is back.
