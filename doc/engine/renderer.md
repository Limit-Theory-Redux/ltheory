# Renderer: contributor guide

The renderer runs on wgpu (Vulkan, Metal or DX12, the platform's native API).
This page is the entry point: how a draw gets from Lua to the GPU, who owns
what, and how to add things. Details live in
[render-thread.md](render-thread.md) (threading, fences, startup and shutdown),
[shader-system.md](shader-system.md) (shaders, `#group`, hot reload) and
[batch-rendering.md](batch-rendering.md) (scene list, instancing).

## From Lua to the GPU

```
Main thread                                  Render thread               GPU
───────────                                  ─────────────               ───
Lua: materials, scene, passes, Imm
  │  FFI (engine/lib/phx/script/ffi_gen, ffi_ext)
  ▼
Renderer front end (render/gpu/)
  records PassCmds, writes uniform and
  vertex staging rings, owns resource ids
  │  RenderCommand over a bounded channel
  ▼                                          WgpuCommandExecutor
                                             (render/thread/
                                              command_executor_wgpu/)
                                             owns every wgpu object,
                                             encodes passes, submits ──► queue
```

| What | Created by | Written by | Reaches the GPU | Freed |
|---|---|---|---|---|
| Mesh, texture, shader | Lua (`Mesh.*`, `Tex2D.Create`, `Cache.Shader`) | Lua via methods | `Create*`/`Update*` commands | when the Lua object is collected: its `ResourceHandle` queues a destroy, sent once per frame |
| `ViewBlock` (group 0) | `beginPass` | engine (`Renderer:setCamera`, pass size) | uniform ring, per pass | ring slot reused 3 frames later |
| `MaterialParams` + textures (group 1) | `Material` | Lua: `mat:params()` fields, `mat:setTexture` | `mat:commit()` (one write) | with the `Material` |
| `DrawBlock` (group 2) | `SceneList`, per drawn mesh | engine (transform), `perDraw` callback (`drawUser`) | uniform ring, per draw | ring slot reused 3 frames later |
| Custom `Params` (group 2) | `pass:alloc(T)` | Lua, before the next draw | uniform ring, per draw | ring slot reused 3 frames later |
| Pass inputs (group 3) | `pass:setInputs` | Lua | bound at the next draw | end of pass |
| Bind group | `Renderer:createBindGroup` | `BindGroupDesc` | at creation | when the returned object is collected |

Ring memory is per frame slot (`MAX_FRAMES_IN_FLIGHT` = 3): the executor
waits for the GPU to finish a slot's previous frame before reusing it.

## Two levels of API

**Game objects** use material instances and the scene: no passes, no bind
groups.

```lua
-- A material type (Shared/Definitions/MaterialDefs.lua): shader, state,
-- MaterialParams defaults, textures, optional perDraw.
MaterialType {
    name     = "DebugColor",
    shader   = { "wvp", "material/solidcolor" },
    state    = { blend = BlendMode.Disabled },
    defaults = { color = Vec3f(1.0, 0.0, 1.0) },
}

-- An instance per object; parameters are written, then committed once.
local material = Materials.DebugColor:instance()
local p = material:params()
p.color.x, p.color.y, p.color.z = 0.2, 0.8, 0.3
material:commit()            -- never per frame, never inside an open pass

entity:add(RenderComp({ { mesh = Primitive.IcoSphere(5), material = material } }))
```

The render system collects visible meshes into a `SceneList`, fills each
mesh's `DrawBlock` (`mWorld`, `mWorldIT`, `drawScale`, and `drawUser` through
the type's `perDraw(entity, user)`), sorts by material and draws them in the
scene passes. The shaders include the shared blocks
(`res/shader/vertex/wvp.glsl` reads `mWorld`, `mProj`, `mView`):

```glsl
#include fragment
#include deferred

#group 1
layout(std140) uniform MaterialParams {
  vec3 color;
};

void main() {
  setAlbedo(color);
  ...
}
```

**Renderer and effect code** uses explicit passes, pipelines and per-draw
parameter blocks:

```lua
-- once
local shader   = Cache.Shader("fullscreen_ndc", "filter/blur")
local Params   = shader:blockType("Params")          -- LuaJIT struct, std140 layout from the shader
local passDesc = RenderPassDesc.Create("Post.blur")
passDesc:color(0, target:view(), LoadOp.Clear, 0, 0, 0, 1)

-- every frame
local pass = Renderer:beginPass(passDesc)
pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
pass:setInputs(src:mipView(0), Samplers.LinearClamp) -- group 3
local p = pass:alloc(Params)                         -- group 2, zeroed
p.size.x, p.size.y = src:getSize().x, src:getSize().y
p.radius = 8
pass:drawFullscreen()
pass:finish()
```

```glsl
#group 2
layout(std140) uniform Params {
    vec2 dir;
    vec2 size;
    int radius;
    float variance;
};
#group 3
uniform sampler2D src;
```

## Rules

- **Every uniform lives in a `#group` block.** A shader that reads a uniform
  outside one fails to compile, naming it. There is no `shader:setFloat`.
- **Groups:** 0 view (per pass), 1 material, 2 draw (`DrawBlock` or a custom
  block from `pass:alloc`), 3 pass inputs. Up to 4 blocks and 3/5/2/7 samplers
  per group, at most 16 in one shader's groups together (`render/gpu/layout.rs`).
- **std140**: block types come from the shader (`shader:blockType(name)`), so
  Lua never restates offsets. `ViewBlock` and `DrawBlock` have Rust mirrors
  (`render/gpu/view_block.rs`, `draw_block.rs`) checked against the reflected
  block when a shader is created and in `layout_parity` tests.
- **Pointers:** a `pass:alloc` pointer is valid until the next draw is
  recorded: fill it, then draw. `material:params()` stays valid until the
  material's shader is reloaded with a different block layout (the material
  refreshes it).
- **Passes** do not nest. A `RenderPass` handle records only into its own pass;
  using it after `finish` is an error naming both passes. `Renderer:currentPass()`
  returns a handle that can record but not finish.
- **No state stacks** except `ClipRect`: pipelines carry blend, cull and depth
  state; passes carry targets and load ops. The scissor of a draw is the
  `ClipRect` stack's rectangle within the pass's own `pass:setScissor`
  rectangle (`clearScissor` drops it; a new pass starts without one).
- **Resource writes** (texture uploads, `material:commit`) go outside open
  passes.
- **Pipelines made ahead:** a pipeline drawn for the first time compiles its shaders, and the frame
  waits for it. `RenderCoreSystem:warm` has the scene's made on threads of their own while the menu
  shows. A frame that had to make one itself reports it (`Renderer:takeLatePipeline`), with the formats
  it draws to; `Render/PipelineManifest` keeps those in `pipelines_late.txt`, and the next run has them
  made ahead too (`Renderer:warmPipelineFor`). `res/pipelines.txt` and `res/pipelines_late.txt` ship the
  lists of runs through the game, for the first run: copy the user's files there after adding shaders.
- **Data textures** read only with `texelFetch` should be created with
  `TexUsage.Data` (`Tex2D.Create(w, h, TexFormat.RGBA32F, { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })`):
  32-bit floats then keep full precision on adapters that cannot filter them.

## Waiting

| Call | Waits for |
|---|---|
| `Renderer:sync()` | the render thread has executed everything sent before (not the GPU) |
| `Renderer:gpuFinish()` | the GPU has finished everything recorded so far; finished async reads are delivered |
| `ticket:ready()` | never waits: true once an async read is done |
| `ticket:wait(Renderer)` | blocks until the async read is done (deterministic captures only) |
| frame end | at most 3 frames in flight (`PacingFence`, from the GPU's completion) |

None of these belong in per-frame rendering except the automatic frame pacing.

## Scene depth

The scene's depth buffer holds the near plane's distance over the distance
ahead of the eye (`include/scene_depth`): 1 at the near plane, 0 infinitely
far. That is linear across the screen, so the rasteriser interpolates it, and
in a 32-bit float it is about as precise next to the ship as at a far planet.

- **Nearer is greater.** Pipelines that draw into it test with
  `Pipelines.SceneDepthFunc` (the states in `Render/Pipelines` and every
  material do), and a pass that clears it clears it to
  `Pipelines.SceneDepthClear`.
- **A vertex shader** ends with `VS_END`, or calls `sceneDepth` (a surface) or
  `sceneBackdrop` (infinitely far) itself.
- **A surface's fragment shader writes no `gl_FragDepth`.** Writing it, or a
  `discard`, keeps the GPU from throwing hidden surfaces out before they are
  shaded: every layer of a hull then costs its full shading. Only a volume that
  finds its own place along the ray writes it, with `sceneDepthAt`.
- The linear distance the effects read is another buffer (`zBufferL`,
  `setDepth`). The star's shadow map and the map's own layers keep the usual
  depth: nearer is smaller, cleared to 1.

## The star's shadow pass

`RenderCoreSystem:starShadows` runs before the deferred lighting and renders the shadow casters `buildPassLists` collected into the star's shadow map. What casts, and how the map is read, is in [The star's shadow map](../script/star-shadows.md).

- **Targets.** The atlas is an R32F colour target, one square of `size` texels per cascade side by side, with a Depth32F attachment, both cleared each frame. It is created again when `size` changes. Colour is cleared to 1e30 ("nothing in the way") and depth to 1.
- **Pass.** One pass (`Lighting.shadows`) for all cascades. `pass:setViewport` selects each cascade's square.
- **Shaders.** `vertex/shadow` with `light/shadow_depth`, pipeline state opaque with no face culling, depth test and write on.
- **Per caster.** A `DrawBlock` from `pass:alloc` carries the caster's camera-relative world matrix and the cascade's light-space frame. Each mesh is drawn with `drawMesh`. The vertex shader projects orthographically onto the cascade and writes the distance along the light, which the fragment stores.
- **The frame.** The light-space frame and the cascades (`shadowFrame`) are packed into `light/directional`'s `Params` (`shadowR`, `shadowU`, `shadowF`, `shadowCascades`, `shadowInfo`), and the atlas is bound as its `texShadow` input. With no casters, or the map off, `shadowFrame` is nil and the light binds a 1×1 stand-in (`shadowView`). That stand-in is created before any pass opens, because a resource write inside an open pass isn't allowed.

## Adding things

- **A material parameter:** add the member to the shader's `MaterialParams`
  block, give it a default in the `MaterialType`, write it via
  `material:params()` and `commit()`. Hot reload copies existing members by
  name.
- **A material texture:** declare `uniform sampler2D name;` under `#group 1`,
  list it in the type's `textures` (or `material:setTexture(name, tex)`).
- **A per-object value that changes per frame:** use `drawUser` from the
  type's `perDraw(entity, user)` callback rather than a material parameter.
- **A render pass:** a `RenderPassDesc` with its attachments and load ops,
  `beginPass`, pipeline, inputs, draws, `finish` (see `RenderCoreSystem`).

## The space fog

The haze, the local dust clouds and the ion storms are one participating
medium, held in a froxel grid: froxels across the screen, slices along the
view rays (`res/shader/include/fog_grid.glsl`). Each frame, after the lighting
pass, `RenderCoreSystem:fogGrid` fills it and accumulates it from the eye, then
binds the result for every later pass with `Renderer:setFogGrid` (group 0,
after `envMap` and `irMap`). How the media look is in
[Space lighting](../script/space-lighting.md#the-space-haze) and
[Local dust clouds](../script/nebula-clouds.md).

A shader never deals with the media itself. It looks up the fog at its own
fragment (`#include fog` after `fragment`), one lookup at its distance:

| Drawn with | Call |
|---|---|
| Opaque, deferred | nothing: the lighting composite fogs it |
| `BlendMode.Alpha` (atmospheres, rings) | `c = applyFog(c, pos)` |
| `BlendMode.Additive` (plumes, beams, shields) | `c = applyFogLight(c, pos)` |
| `BlendMode.PreMultAlpha` (fire, smoke) | `outColor = applyFogPremult(outColor, pos)` |

`pos` is the vertex shaders' camera-relative world position. A 1x1 grid that
holds no fog (`noFogGrid`) is bound at the start of each frame and whenever the
fog is off, so the calls are always safe and cost one fetch then.

**The grid.** The quality's `grid` froxels across the screen (`fog.qualities`:
160 at high, the default, 128 at medium, 96 at low;
`RenderCoreSystem:fogQuality`, or
`LTHEORY_FOG_QUALITY` for a run), as many down as the
screen's aspect gives, and 64 slices by distance from the eye, exponential (thin
near the eye, thick far away) out to 2e5 units. Each atlas holds a slice per 2D
tile, 8 tiles across and 8 down (`fogGridTilesX`, `fogGridTilesY`; Lua mirrors
them as `FOG_TILES_X`, `FOG_TILES_Y`). `fogAtlases` makes the atlases and their
pass descriptors, and makes them again when the screen's aspect changes them.

| Pass | Shader | Targets | What it does |
|---|---|---|---|
| `Fog.noise` | `gen/fog_noise` | `fogNoise` (128³ RGBA8, a slice per pass) | Once per run, a FrameScheduler task over the first frames (8 slices a frame, behind the menu or a loading screen; the fog is off until it is done): a tiling noise volume (smooth, ridged, billowed and a second smooth fBm), then its mips |
| `Fog.dustCloud` | `gen/dust_cloud`, `gen/dust_cloud_mip`, `gen/dust_cloud_light` | the dust clouds' volumes (R16F with 4 levels and RG16F, a slab along z for each of 4 clouds, a slice per pass) | As a cloud comes near: its density, the coarser levels and how the star's light reaches into it, a FrameScheduler task (16 slices a frame); its light alone again where the star has moved as seen from it (`DustCloudVolumes`) |
| `Fog.storm` | `gen/storm`, `gen/dust_cloud_mip` | the ion storms' volume (RG16F with 4 levels, a slab along z for each of 4 storms, a slice per pass) | As a storm forms: its gas and the glowing cords in it, and the coarser levels, a FrameScheduler task (8 slices a frame); once, as a storm only turns (`StormVolumes`) |
| `Fog.fill` | `light/fog_fill` | `media`, `haze` (RGBA16F, one of two pairs) | Per froxel: the clouds' and storms' light and everyone's extinction, the haze's own extinction and its share lit by the star and by the nebula. `light/global` reads this frame's `media`, and the share of it alike every way (`haze`'s alpha), for the clouds' light on surfaces, so the grid is filled before the `Lighting` pass |
| `Fog.segment` | `light/fog_segment` | `segment`, `segmentHaze` | Accumulated within each row of tiles (8 slices), with the light a storm's discharge gives its gas at the qualities without `Fog.strike` |
| `Fog.integrate` | `light/fog_integrate` | `fog` (RGBA16F) | The rows chained from the eye; the haze lit per view ray. `fog` is what `setFogGrid` binds. While `Fog.strike` runs, this and `Fog.segment` run once more after the composite, with that light, for the translucent things drawn later (`accumulateFog`) |
| `Fog.detail` | `light/fog_detail` | its own `march` target (the quality's `detailScale` per axis; with `detailSparse` half that, one pixel of each 2x2 a frame) | Per pixel, the clouds' and storms' detail the grid can't hold (marched at the pixel's size and at the froxel's, the difference; the clouds' light dimmed colour by colour), with the distance it lies at (`dist`, R32F) |
| `Fog.detailResolve` | `light/fog_detail_resolve` | the detail's history (RGBA16F, one of two, at `detailScale`) | The detail blended with the frames before (reprojected at its distance, kept within this frame's 3x3 neighbourhood; marched sparsely, the three pixels of each 2x2 not marched keep their history): what the composite reads |
| `Fog.strike`, `Fog.strikeApply` | `light/fog_strike`, `light/fog_strike_apply` | `strike` (RGBA16F, the size of `march`), then the picture | Only while a storm's discharge flashes, at the qualities with a detail march, after the composite: its light on the gas, marched without jitter and never blended over the frames, then added to the picture with an upsample by depth |

- **Inputs.** `light/fog_fill`'s `Params` carry the star's light and direction,
  where the eye sits in the noise volume at the haze's and the blobs' scales
  (`packNoiseOrigin`, in double precision on the CPU, so the noise stays put as
  the camera flies), the
  planets and moons (`packOccluders`), the star's shadow map (`packShadow`,
  `texShadow` input), the dust clouds (`setDustClouds`, `DustCloudVolumes:pack`:
  their boxes, axes and ways to the star, at most 4), the blobs of gas and dust
  (`setNebulaBlobs`: camera-relative, `blobPos`, `blobRadii`, `blobColor`,
  `blobGlow`, at most 16) and the storms (`setStorms`, `StormVolumes:pack`: their boxes, axes and
  colours, at most 4, and the channel of the discharge that flashes now; their volume is the pass's
  group 1, `StormVolumes:bind`). std140 arrays
  are float lanes, 4 per `vec4`. The noise volume is the fourth input
  (`fogNoise`, `LinearMipRepeat`): it is read in its cells (it repeats every 8)
  at the mip of the froxel's size, so noise finer than a froxel gives its mean.
- **History.** The `media` and `haze` atlases come in two pairs that swap each
  frame. The fill samples each froxel at a different depth in its slice every
  frame (`grid.z`, golden-ratio steps, offset per froxel by interleaved gradient
  noise so that neighbours never sample alike and no patch of a cloud brightens
  and dims as one) and blends it with the other pair: the
  same point in space where the previous frame's grid had it (`packFogHistory`:
  that frame's view-projection rows and the eye's move since). It keeps
  `fog.history` (0.85) of it, drops the history when the eye jumps more than
  `fog.historyCut`, and drops a history sample that isn't a number. At a
  quality with `halfRate`, the even and the odd slices take turns (`grid.w`):
  a slice left alone this frame keeps its reprojected history.
- **Detail.** Froxels hold the nebulae and storms only as finely as a froxel.
  `Fog.detail` marches them along each pixel's ray (the quality's `detail` steps
  through the clouds' and blobs' span and 4 more than that through the storms',
  each placed where they hold the most, up to the surface)
  with their noise at the pixel's size and at the froxel's, under the same light,
  and keeps the difference: light to add and a transmittance ratio. What stands
  in front of them hides their detail as it hides them (the grid's transmittance
  there against the haze's alone); the haze veils a storm no more than a surface.
  Past the grid's far end the march is all of them. The nebula, dust and storm
  functions are shared with the fill (`include/nebula.glsl`,
  `include/dust_cloud.glsl`, `include/storm.glsl`). Each pixel marches at its own offset along the steps
  (interleaved gradient noise), moved on each frame by the golden ratio;
  `Fog.detailResolve` blends each frame with the ones before (`fog.detailHistory`,
  0.9, of the reprojected history, clamped to the min and max of this frame's
  3x3 neighbourhood), so a still view converges to a smooth one within a few
  frames and a turning one doesn't smear. The history is dropped with the
  grid's (an eye jump, the fog switched off) and when the resolution changes.
- **The composite.** A surface takes `c * a + rgb` from the grid at its depth,
  then the detail (upsampled by depth, as joint bilateral over 4x4 texels with a
  tent 1.5 texels out). The
  backdrop is taken the same way, at the grid's far end (`fogBackdrop`, which lets red light
  through dust more than blue).
  Translucents take the grid alone.
- **The haze's share.** The grid's alpha holds what the clouds and storms let
  through. How much shows through the haze goes by the distance alone
  (`include/haze_depth.glsl`), and `fogAt` multiplies it in at the point itself:
  every ship, rock, planet, atmosphere, plume and beam fades by the same formula, and a
  planet, which the haze veils less, takes it out again exactly (`spaceBodyFog`).

The dust of the planets' rings round the eye is one more medium in
the same grid ([Light shafts through ring dust](../script/ring-dust-shafts.md)).
`RenderCoreSystem:setDustFields` takes at most two rings each frame;
`fogGrid` packs them into `fog_fill`'s `Params` (`dustOrigin`, `dustAxis`,
`dustFieldCount`, `shaftDust`, `dustAmbient`, `dustReach`, `dustPhaseMax`), next to the star's
shadow map frame (`shadowCascades[3]`, `shadowInfo.x` the cascade count). The
dust is lit by the froxel's star visibility, so the shadow map's casters carve
shafts into it with no pass of their own.

Past the shadow map's reach that dust thins out, and the grid ends at
`fogGridFar`. So every ring also has its dust drawn from afar, in
`Fog.detail`. `RenderCoreSystem:setDustBands` takes the rings
(`AsteroidFieldSystem:dustBands`: at most `dustBands.maxBands`, those nearest
the eye for their size first), and `packDustBands` writes them into
`fog_detail`'s `Params`:
- `bandOrigin`, `bandAxis`: where each band lies;
- `bandLook.x`: its extinction where densest, so that a ray straight across
  the band's plane meets an optical depth of `depth` at density 0.5;
- `bandLook.y`: 1 where the grid holds this ring's dust round the eye;
- `bandCount`, `bandSteps`, `bandReach`, `bandAmbient`, `bandPhaseMax`,
  `bandMaxDepth`.

Each band is marched in `bandSteps` jittered steps through the slab within three
sigmas of its plane (`include/field_band`'s profile), lit as the grid lights
its dust (the same phase lobe and the bodies' shadows). The result adds to the
detail's light and dims what lies behind, by at most `maxDepth`, so a band seen
edge-on is a glowing line, not a wall. Where the grid holds a field's dust, the
band starts at 0.8 x the outermost cascade and ramps in as the grid's dust
thins out (0.8 to 1.5 x), so leaving a ring never switches its dust off.

Things drawn by a render function (texture-fetch instanced belt and ring
rocks) cast into the shadow map through the `RenderComponent`'s `shadowFn`:
`starShadows` calls it once per cascade with the open shadow pass (its viewport
already on the cascade's square), the cascade, and the frame. The function
binds its own pipeline (`vertex/shadow_instanced` with `light/shadow_depth`)
and draws with `pass:drawInstancedIndices`. Render functions run after the
cascade's scene casters, and each cascade sets the scene casters' pipeline
again before its own.

## Space lighting passes

`RenderCoreSystem:deferredLighting` lights the G-buffer in this order. What each effect looks like is in [Space lighting](../script/space-lighting.md).

| Pass | Shader | Target | What it does |
|---|---|---|---|
| `Lighting.ao` | `light/ssao` | `dsBuffer1` (¼ resolution per axis) | The share of the sky each point sees, for the ambient light |
| `Lighting` | `light/global` | `buffer2` (cleared) | The nebula's ambient light, times the AO upsampled by depth (`include/ssao_upsample`) |
| `Lighting` | `light/directional` | `buffer2`, added | The star: occluder spheres' shadows and planetshine |
| `Lighting` | `light/point` | `buffer2`, added | Stations, engines, weapons: one instanced draw, a quad a light |
| `Fog.*` | `light/fog_fill`, `fog_segment`, `fog_integrate` | the froxel grid | The haze, dust clouds and storms, lit and accumulated from the eye (see [The space fog](#the-space-fog)) |
| `Lighting.composite` | `light/composite` | `buffer1` | Albedo × lighting, then through the fog grid at each pixel's depth; the backdrop's terms from the grid's `sky` at the pixel itself |

After the alpha pass come the god rays, still before bloom:

| Pass | Shader | Target | What it does |
|---|---|---|---|
| `GodRays.march` | `light/godray_march` | `dsBuffer1` | The unblocked light round the star, marched toward it on screen |
| `GodRays.apply` | `light/godray_apply` | `buffer0`, added | The rays upsampled, faded off screen, never NaN or infinity |

The god rays are skipped on the CPU unless the star is in front of the camera and within half a screen of the view (`CameraManager:projectDirection`).

The view block carries what every shader needs for this lighting:
- `skyBrightness` (the `w` of `ubo_eye`, `Renderer:setSkyBrightness`): every shader that reads the light of `envMap`
  or `irMap` multiplies it by this, linear;
- `starDir`, with the haze's strength in its `w` (`Renderer:setSpaceHaze`);
- the star's light colour (`Renderer:setStarLight`).

Materials drawn after the composite (rings, atmospheres, effects) fog themselves from the grid (see [The space fog](#the-space-fog)). `dsBuffer1` holds the ambient occlusion until the lighting pass has read it, then the god rays; both downsampled buffers belong to bloom after that.

## Render resolution

`GameState.render.superSampleRate` ("Render Resolution" in the settings, kept in user.ini) is the scene's size over the window's on each axis.

- **Above 1** (2 or 4) is supersampling: the scene is drawn larger and brought down before the post filters.
- **Below 1** (down to `Config.render.general.leastRenderRate`) the scene and its post filters run at that share of the window (`RenderCoreSystem:renderSize`), and `present` scales the finished picture up with `filter/upscale`: a cubic over twelve texels, turned and stretched along the edge that runs there, held within the four nearest texels. The UI is drawn over it at the window's size, so text stays sharp.
- A hi-res shot is drawn at its own scale of the window, whatever the rate.

## Auto exposure

The scene is exposed between the scene passes and the post-processing, like a camera's sensor gain: what comes
after (bloom, FXAA, the colour grade, the tonemap's own `exposure`) sees an exposed image, and the HUD, drawn to
the window after `RenderCoreSystem:render`, is never exposed. `Modules/Rendering/Managers/ExposureManager` runs
four small passes after the god rays and depth of field, one before the lighting's composite, and a sixth for the local exposure (shared layout in
`include/exposure.glsl`):

| Pass | Shader | Target | What it does |
|---|---|---|---|
| `Exposure.meter` | `filter/exposure_meter` | 64 cells across, `RGBA32F` | Per cell: the log2 luminance of `buffer0` (4 × 4 bilinear taps) on surfaces and on the backdrop (by `zBufferL`, as `light/composite` tells them apart), and the share of each, weighted toward the middle of the view |
| `Exposure.white` | `filter/exposure_white` | the meter's grid, `R32F` | Per cell: how much of it is white ground, from the G-buffer (before the lighting's composite). Drawn only while a planet's ground is in view (`groundInView`) |
| `Exposure.histogram` | `filter/exposure_histogram` | 65 × bands, `RGBA32F` | A 64-bin log2 histogram of the cells, per band of rows: everything in view, and the surfaces alone, each with its log2 luminance summed (a bin meters at its own mean, not its centre); the last column holds the totals |
| `Exposure.reduce` | `filter/exposure_reduce` | 65 × 1, `RGBA32F` | The bands summed into one row: each pass's loop stays short, the work spread over many pixels |
| `Exposure.adapt` | `filter/exposure_adapt` | 2 × 1, `RGBA32F`, two by turns | The metered level, the EV it asks for, and the exposure adapted toward it from the frame before |
| `Exposure.local` | `filter/exposure_local` | the meter's grid, `RGBA32F`, two by turns | Per cell: the EV its surfaces and its backdrop are exposed by off the frame's, from each layer's luminance blurred over 5 × 5 cells, and each layer's weight |

`UI.Composite` (`ui/composite`) reads the state texel and the local exposure: it scales each pixel by
`exp2(ev + local)`, `local` taken from the four cells round it of the pixel's own layer (surface or backdrop, by
`zBufferL`), and applies the night look.
Nothing is read back to the CPU.

How the EV is chosen (`Config.render.postFx.autoExposure`):
- The meter takes the mean log2 luminance of the surfaces (the backdrop at `skyWeight`) without the darkest `lowCut`
  and brightest `highCut`, and asks for `key - mean`.
- A meter takes black ground (a lava world's crust) for grey ground in a dim light: it is brightened up to `blackDrop` EV
  less, by its share of the surfaces, so it stays black and its lava keeps its colour.
- A meter takes snow for grey ground under more light. White ground (snow, ice, salt) in view adds up to `whiteLift` EV,
  by its share of the surfaces, as a photographer overexposes snow, until the highlights are `whiteHeadroom` EV over the
  key: past that sunlit slopes lose their shapes. The ground says how white or black it is in the G-buffer
  (`include/ground_white.glsl`, which the terrain's kept picture holds in 8 bits), so clouds, sand and hulls are
  exposed as before.
- The brightest `highlightShare` of everything in view, backdrop included, caps it at `headroom` EV over the key. A
  day side next to the night side, or a twilight sky over dark ground, is exposed for the bright part; the dark part
  stays dark, as in a photo from orbit. A brightening takes them to the key at most: it makes a dark view
  readable without making its brightest part (a night sky's glow) look like day.
- Only surfaces move the exposure: it blends from 0 EV to the capped meter's as the share of the view on surfaces
  goes from `coverageLo` to `coverageHi`. Space (the backdrop, the stars, glows over them, ships and their
  explosions in a small part of the view) keeps the tonemap's own exposure: the black of space is no dark scene,
  and a fireball in it no bright one.
- In space the view is brightened by `spaceEvMax` at most: a dark rock up close would take the sky up with it, and
  space would look different near it and far from it. A planet lifts that limit to `evMax` as its disc's radius goes
  from `groundLo` to `groundHi` heights of the view (`groundInView`).
- Of a brightening the eye manages all while the surfaces in view are bright enough for the cones
  (`photopicLuminance` cd/m^2 and over: a dusk, a shadowed valley), down to `darkAdaptation` of it once they are as
  dim as `dimLuminance` (a night stays darker than a day); the night look comes in only as dim. Scene luminance is
  put in cd/m^2 by `luminance` (the Sun's light 1.5 is 128 klx over the air). The backdrop is left out of it: a
  night sky's glow lights no ground. A night side's ground sits near 3 cd/m^2, so the ramp starts above it (CIE
  191:2010 has the cones seeing fully from 5).
- The local exposure (`localExposure`), after the bilateral grid's base layer (Chen, Paris & Durand 2007) and
  Unreal Engine's local exposure, with the depth buffer's surface/backdrop split as its range: a cell's base
  sitting more than `headroom` EV off the metered level has the excess scaled by `highlightContrast` above it and
  `shadowContrast` below it, at most `maxDrop` EV darker and `maxLift` brighter. The backdrop is only darkened, it
  fades out with the coverage as the meter does, and it follows the view over `tau` seconds. The highlights cap
  the exposure that much later, and that much of the brightening skips `darkAdaptation`: a twilight sky over dark
  ground is exposed for the ground while the sky by the star stays about as bright as without it. A view whose
  bases all sit within the headroom (a high star, snow, a world from orbit) is exposed as by one exposure.
- The exposure goes only a share of the way asked for, so the picture stays calm as bright and dark things pass
  through the view: `strength` in space, `groundStrength` once a planet fills the view, times the player's
  Settings > Graphics > Automatic exposure (0% keeps the tonemap's own).
- The result is clamped to `evMin`..`evMax`, and the scene's compensation is added. It adapts with time constant
  `tauBright` toward a brighter view and the longer `tauDark` toward a darker one.
- The night look (the Purkinje shift): as the adapted level goes from `nightLo` to `nightHi` EV, dim pixels take the
  rods' luminance (blue brighter, red darker) in `nightTint`, without colour; pixels bright enough for the cones
  (`coneLo`..`coneHi`) keep theirs.

Switches: it is on (`autoExposure.enable`; the local exposure `autoExposure.localExposure.enable`, the player's
Settings > Graphics > Local Exposure), and a look may set its values (`Config.render.looks`; a look switch
exposes the next frame at once). `LTHEORY_AUTO_EXPOSURE=0` turns it off for a run, and captures (`LTHEORY_CAPTURE`)
have it off unless `LTHEORY_AUTO_EXPOSURE=1`. `ExposureManager:setCompensation(ev)` sets a scene's bias;
`ExposureManager:holdBrightening(share)` keeps it from brightening a view that a faint glowing body fills;
`ExposureManager:reset()` exposes the next frame at once (a cut); a gap of half a second and several presented
frames without the scene does the same (a single long frame does not, and one frame adapts by at most a quarter
of a second). `RenderCoreSystem:adaptToStar` is not applied while it is on: the star's disc is a surface, and
the meter darkens for it. Diagnostics: `LTHEORY_EXPOSURE_LOG=<seconds>` logs the state,
`LTHEORY_EXPOSURE_AB=<frames>` turns it on and off by turns and logs the GPU frame time of each (with
`LTHEORY_EXPOSURE_AB_LOCAL=1` only the local exposure), `LTHEORY_LOCAL_EXPOSURE=0|1` sets the local exposure off
or on for a run.

## Backends and shader compilers

Windows runs on Vulkan where the driver offers it, else on DX12. For DX12, wgpu turns the shaders into HLSL, which a
compiler of Microsoft's compiles at every start (the pipeline cache on disk is Vulkan's only):

- **DXC**, the current one, is what the game needs. wgpu loads `dxcompiler.dll` from the folder of `ltr.exe`.
  `./build.sh --dxc` puts Microsoft's release of it in `bin`, as CI and releases do (`add_dxc` in `utils.sh` has the
  version). To run from `target`, copy it to `ltr.exe` there.
- **FXC**, the old one that comes with Windows, is wgpu's fallback. It rejects some of the game's shaders and takes
  minutes over the planets' ones.

The log names the compiler in use with `RUST_LOG=wgpu_hal::dx12=debug`.

A pipeline that cannot be made, for instance because the device's compiler rejects its shader, is logged with the
shader's name, and its draws are skipped until the shader is reloaded (`VariantBuild::create`).

## Debugging

- `LTHEORY_WGPU_FATAL=1` makes the first wgpu error panic (the
  validation scripts set it); otherwise errors are logged.
  A draw whose shader has a uniform block that nothing bound (a pass that forgot
  `setMaterial`) reads zeros: it is logged once, and panics under the same switch.
- `LTHEORY_WGPU_DIAG`, `LTHEORY_WGPU_DUMP` (`command_executor_wgpu/diag.rs`):
  per-pass waits and dumps. `WGPU_BACKEND=vulkan|metal|dx12` picks the API.
- Ctrl+Shift+F3: render info overlay (backend, adapter, frame and GPU times).
- A failed shader compile keeps the last working program and shows the error
  overlay; the log names the shader and the naga error.

## Tests

```sh
cargo test -p phx --lib                                     # unit tests (headless renderer)
cargo test -p phx --lib -- --ignored --test-threads=1      # GPU tests (needs an adapter)
cargo test -p luajit-ffi-gen                                # FFI generator
python tools/render_validation/run_all.py wgpu              # supervisors, captures, compare
python tools/render_validation/hot_reload_probe.py wgpu
python tools/render_validation/auto_exposure_test.py wgpu
```

Captures differ between drivers and platforms: compare a change against
captures of the previous commit built on the same machine
(`tools/render_validation/README.md`).
