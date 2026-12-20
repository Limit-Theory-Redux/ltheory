# HUD holograms

The in-flight HUD shows ships and stations as holograms: see-through light
that glows where the surface is seen edge-on, with its feature edges as lines,
a soft glow and scan lines. Two panels use them:

- **The target sensor readout**, at the bottom right during live Meridian flight
  (`script/UI/HmGui/Views/Gameplay/TargetSensorPanel.lua`): renders the target's
  3D hologram from T3 onward—a ship side on, nose up, turning to show how it
  lies relative to you once a full scan (T4) reads it; a station from the front
  right, a little from above—along with its shield ring and hit flash.
- **The sensor HUD's circular target panel**, at the bottom right
  (`UIComponent.SensorHud`, `script/UI/HmGui/Components/Hud/SensorHud.lua`, see
  [Sensors](sensors.md)): renders the same T3/T4 ship and station hologram
  progression inside its circular target display.

## How they look

The look both panels share is in `script/UI/HmGui/Styles/HologramStyle.lua`:

| | |
|---|---|
| Colour | the hull's: blue from 100 % to 51 %, yellow from 50 % to 26 %, red from 25 % to 1 %, nothing at 0 %; grey for a wreck or a lost contact's memory |
| Shield ring (Field + Arc) | a faint circle, and over it an arc as long as the shield is strong, lit evenly either side of the top, with a soft glow along it that fades at its ends; a dashed circle with no shield left |
| A hit | the hologram flashes and flickers for a moment: bands slip sideways, the colours split |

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
  middle first, such as the target's attitude.
- The first draw of a mesh works out its middle (where its surface area is
  centred), its reach and its feature edges (where two faces meet at more
  than `edgeAngle` degrees, or an edge has one face) and keeps them with the
  mesh. A generated fighter takes a few milliseconds.
- `holo:project(x, y, z)` gives where a point of the meshes is on the
  hologram, as fractions of the texture: for labels that point at parts.

The options of a view (`HologramView`) are listed at the top of the file.
