# HUD elements

The in-flight HUD is made of **elements**: the speed tape, your ship's panel,
the travel drive and autopilot line, the zone line, the camera label, and the
sensor's parts (the radar, the target panel, the contacts in your view, the
target's brackets, the edge glow and the edge markers). Each element:
- draws from the [HUD feeds](hud-feeds.md) alone,
- is placed on its own,
- can stand in for any other element of its kind.

`script/UI/HmGui/Components/Hud/HudElement.lua` has the interface. The built-in
elements are defined in `Components/Hud/Elements/`.

## An element

An element is defined once, with a manifest and a constructor:

```lua
local HudElement = require("UI.HmGui.Components.Hud.HudElement")

HudElement.define {
    id = "speed-tape", name = "Speed tape", kind = "speed",
    reads = { "flight" },          -- the feeds it draws from
    anchor = "ret",                -- what its place is measured from
    home = { 960, 540 },           -- where it sits by default, on a 1920 x 1080 screen
    text = true,                   -- it has text, so it takes a text size
    options = {},                  -- what the player can choose
    new = function(options)
        local element = {}
        function element:update(feeds, dt) --[[ take this frame's feeds ]] end
        function element:render(view) --[[ draw at view's place ]] end
        return element
    end,
}
```

An element that follows things in space (labels, markers, brackets) has the
anchor `"world"` and no home: it has no place of its own.

## Places

A place is an anchor and a point on the 1920 x 1080 reference, plus a size and
a text size:

```lua
{ anchor = "bc", x = 960, y = 978, size = 1, text = 1 }
```

- **Anchors**: the nine points `tl`, `tc`, `tr`, `ml`, `mc`, `mr`, `bl`, `bc`, `br`,
  and `ret`, the reticle in the middle of the screen. The point keeps its
  distance from its anchor on a wider or narrower screen, so a radar placed from
  the bottom centre stays in the middle on 21:9.
- **How an element draws at its place**: as it always has, moved by the
  difference between its place and its default place.
  - `view.dx` and `view.dy` are that move, in window pixels. They are 0 at the
    default place.
  - `view.x` and `view.y` are the place's point in window pixels.
  - An element laid out by containers draws through `HudElement.shifted`, a
    full-window layer moved by the difference.
- **Size and text size** (`view.size`, `view.textSize`) are numbers the element
  draws at, not a scaling of what it drew. So lines stay sharp, and text can keep
  its size while the element grows.

Where each element goes comes from its host (below).

## A host

A view shows elements through `HudElement.component`. It renders an element at
its place, and only while `visible` says so:

```lua
local tape = HudElement.create("speed-tape")
view:addContent(HudElement.component(tape, {
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
    visible = function() return hudShown end,
}))
-- every frame
tape:update(HudFeeds, dt)
```

The In_Game view hosts the flight elements this way, each at the place the
[HUD profile](hud-profile.md) gives it, and only while the profile lists it.
`UIComponent.SensorHud` hosts the sensor's elements at their default places,
for the Sensor Testbed.

## Checks

The `HudElementTest` app checks:
- the place maths: anchors on 16:9 and 21:9, and moves from the default place;
- that every built-in element has its manifest and takes empty feeds.
