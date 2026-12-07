# HUD holograms

The in-flight HUD shows ships and stations as holograms: see-through light
that glows where the surface is seen edge-on, with its feature edges as lines,
a soft glow and scan lines. Two panels use them:

- **Your ship's panel**, at the bottom left (`UIComponent.ShipPanel`,
  `script/UI/HmGui/Components/Hud/ShipPanel.lua`): your ship side on, nose up,
  its shield as the ring round it and its shield and hull as numbers under
  it.
- **The sensor's target panel**, at the bottom right (`UIComponent.SensorHud`,
  see [Sensors](sensors.md)): from T3, the target ship side on, nose up,
  turning to show how it lies relative to you once a full scan (T4) reads it;
  a station from the front right, a little from above.

## How they look

The look both panels share is in `script/UI/HmGui/Styles/HologramStyle.lua`:

| | |
|---|---|
| Colour | the hull's: blue from 100 % to 51 %, yellow from 50 % to 26 %, red from 25 % to 1 %, nothing at 0 %; grey for a wreck or a lost contact's memory |
| Shield ring (Field + Arc) | a faint circle, and over it an arc as long as the shield is strong, lit evenly either side of the top, with a soft glow along it that fades at its ends; a dashed circle with no shield left |
| A hit | the hologram flashes and flickers for a moment: bands slip sideways, the colours split |

Your ship's hologram leans into a turn, as far as the turn is quick, and
holds the lean while the turn lasts. Its hull number blinks below 25 %.

## When your ship's panel shows

Settings > HUD has the choice (`GameState.ui.hudShipPanel`, kept in
user.ini):

- **Popup** (the default): hidden until your shield or hull drops (a hit),
  then shown for the popup time (`GameState.ui.hudPopupTime`, 5 s by default)
  after the last hit, fading in and out.
- **Always on**.

The In_Game view feeds the panel every frame from the player's ship: its
meshes (`RenderComp`), its hull (`Core.Health`), its shield (`Defense`) and
how fast it turns (from its rotation since the frame before):

```lua
local panel = UIComponent.ShipPanel {
    visible = function() return hudShown end,
    mode = function() return GameState.ui.hudShipPanel end,
    popupTime = function() return GameState.ui.hudPopupTime end,
}
-- every frame, before rendering
panel:update({ meshes = meshes, shield = 0.8, hull = 1, turn = { 0, 0.4, 0 } }, dt)
```

## The hologram renderer

`script/Render/Hologram.lua` draws meshes into a texture of their own, which
a panel shows with `Gui:image`. The texture holds light over transparency
(the colour at full strength, its brightness as alpha), so the hologram adds
to what is behind it.

```lua
local Hologram = require("Render.Hologram")
local holo = Hologram.Create()
-- in a HUD component's render, outside any render pass
if holo:draw(meshes, sizeInPixels, { view = "side", rim = band.rim, fill = band.fill }) then
    Gui:image(holo:texture())
end
```

- `draw` records two render passes: the faces (a Fresnel rim, front and back
  added up, no depth) and the edge lines into a half-float texture
  (`vertex/hologram`, `fragment/ui/hologram`), then the glow, scan lines and
  a hit's burst into the texture the panel shows
  (`fragment/ui/hologram_post`). It must not be called while a pass is open;
  a component's `render`, during the UI router's update, is outside one.
- Views: `"side"` looks along the axis the wings span (the wider one across
  the mesh, x or y: generated ships differ), a little from the other one,
  nose (-z) up; `"quarter"` looks from the front right, a little from above,
  +y up. `rotation` (a 3x3 rotation, row-major) turns the meshes about their
  middle first: the lean, or the target's attitude.
- The first draw of a mesh works out its middle (where its surface area is
  centred), its reach and its feature edges (where two faces meet at more
  than `edgeAngle` degrees, or an edge has one face) and keeps them with the
  mesh. A generated fighter takes a few milliseconds.
- `holo:project(x, y, z)` gives where a point of the meshes is on the
  hologram, as fractions of the texture: for labels that point at parts.

The options of a view (`HologramView`) are listed at the top of the file.
