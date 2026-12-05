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
    about = "Your speed, on a tape round the reticle.", -- a line for the player
    reads = { "flight" },          -- the feeds it draws from
    anchor = "ret",                -- what its place is measured from
    home = { 960, 540 },           -- where it sits by default, on a 1920 x 1080 screen
    box = { -490, -214, -344, 206 }, -- where it draws round its home at size 1
    text = true,                   -- it has text, so it takes a text size
    news = { "speed", "drive" },   -- the HUD feeds' events that give it news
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
  - What it draws at its default place has to sit at its home's point on this
    window (`view.x - view.dx`, `view.y - view.dy`), on every window size and at
    every UI Scale; otherwise its place drifts and the editor's frame misses
    it. The lines of text pad their containers to that point.
- **Size and text size** (`view.size`, `view.textSize`) are numbers the element
  draws at, not a scaling of what it drew. So lines stay sharp, and text can keep
  its size while the element grows.
  - An element grows round its place's point: what it draws at its home stays
    there.
  - A line of text has no size of its own: its manifest says
    `sizedBy = "text"`, and its text size is how big it draws. The others are
    sized by their size (`sizedBy = "size"`, the default).
  - `drawScale(s)`, when a manifest has it, gives the window pixels per
    reference pixel the element draws at, for one that keeps to limits of its
    own (the lines of text keep their text between 70 % and 130 %).
- **Box**: where the element draws at its home at size 1, as left, top, right
  and bottom in reference pixels from its home. `HudElement.boxOf(manifest,
  place, s, W, H)` gives it in window pixels at a place, grown by its size. The
  [HUD layout editor](hud-layout-editor.md) draws the frames and takes the
  clicks from it. Measure a new element's box from a capture.
- `HudElement.unresolve(anchor, x, y, s, W, H)` turns a window point back into a
  place's point measured from `anchor`.

Where each element goes comes from its host (below).

## When it shows

An element shows **always**, as a **popup** or is **hidden**
(`HudElement.SHOWS`). `HudElement.presence(element, show, feeds, popupTime, dt)`
works out how much it shows, from 0 to 1, and keeps that in `element.shown`:

- **Always** is 1 and **hidden** 0.
- **A popup** shows while it has news, and for the popup time after. News is
  one of the element's `news` events (see [HUD feeds](hud-feeds.md)), or its own
  `hasNews()` if it has one: the radar has news while it's focused.
  - It fades in over `HudElement.FADE_IN` seconds (0.25) and out over
    `FADE_OUT` (1.2) once the popup time has passed.
  - New news brings it back from where it was.
  - `dt` is the time on the feeds' clock, so a popup waits while the game is
    paused.

`HudElement.newsAge(element, feeds)` is how old its latest news is: 0 while it
has news of its own.

**How an element fades.** It draws at `view.alpha`, how much it shows times the
place's opacity. HmGui can't fade a whole layer, so each element puts the alpha
into its own colours. The engine fades outlined text's outline and halo with
its colour, and the sensor's painter and holograms take an alpha of their own.

## A host

A view shows elements through `HudElement.component`. It renders an element at
its place and at `element.shown` times `opacity`, not at all while that is 0,
and only while `visible` says so:

```lua
local tape = HudElement.create("speed-tape")
view:addContent(HudElement.component(tape, {
    scale = function() return Window:height() / 1080 * GameState.ui.hudScale end,
    visible = function() return hudShown end,
    opacity = function() return 1 end,
}))
-- every frame
tape:update(HudFeeds, dt)
HudElement.presence(tape, "popup", HudFeeds, GameState.ui.hudPopupTime, feedsDt)
```

The In_Game view hosts the flight elements this way, and
`UIComponent.SensorHud` the sensor's. Each shows as the
[HUD profile](hud-profile.md) says, at its place and opacity.

## Checks

The `HudElementTest` app checks:
- the place maths: anchors on 16:9 and 21:9, and moves from the default place;
- that every built-in element has its manifest and takes empty feeds.

The `HudLayoutEditorTest` app checks the boxes and `unresolve` (see the
[HUD layout editor](hud-layout-editor.md)).

The `HudPopupTest` app checks the HUD feeds' events, from feeds and sensor
pictures it makes up, and how much an element shows for each show and news age.
