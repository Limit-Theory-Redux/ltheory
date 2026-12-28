# HUD elements

The in-flight HUD is made of **elements**: the speed tape, your ship's panel,
the travel drive's bar under your ship (it fills as the drive charges and
brightens as it fills, with TRAVEL DRIVE CHARGING on it, then TRAVEL DRIVE
ACTIVE, and the drive's speed under it while you fly it; the piece of charge a
hit knocks out lights up and falls away from it; within about ten seconds of
where a station ahead stops the drive it says how far that is, and asked for
too near a station it says so; while a slower ship of your wing sets the
drive's speed it says that; nothing about the drive blinks), the autopilot's line, the zone line, the camera label, the
aiming reticle (the flight's cursor, the gun pip, the target's brackets and its
leads; `Hud/Aim/AimReticle.lua`), the capacitor that weapons, boost and a cloak draw on (while a cloak runs, its
segments are double violet lines, amber when it is low, and a crossed-out eye with the seconds left takes the place
of its name, over the percentage), the missile warning
under the reticle (a red triangle and LOCK DETECTED, blinking while a guided
missile closes in on your ship, nothing while none does), the weapon groups
(`Hud/Aim/WeaponGroupsRow.lua`), the action line beside the reticle (what the player can do now, see
[the player](player.md#the-action-line); `Hud/Aim/ActionLine.lua`), and the sensor's parts (the radar, the target
panel, the contacts in your view, the target's brackets, the edge glow and the
edge markers). Each element:
- draws from the [HUD feeds](hud-feeds.md) alone,
- is placed on its own,
- is a UI Router component, so its state can be edited like any other's (see
  "Editable state" in `script/UI/HmGui/README.md`).

`script/UI/HmGui/Components/Hud/HudElement.lua` has the interface. The built-in
elements are defined in `Components/Hud/Elements/`; mods add element types of
their own (see [HUD mods](hud-mods.md)).

## An element

An element type is defined once. Its definition is the declaration of the
elements made from it: what the player reads about it, where it sits, and the
fields an editor shows.

```lua
local HudElement = require("UI.HmGui.Components.Hud.HudElement")

HudElement.define {
    id = "speed-tape", name = "Speed tape", kind = "speed",
    about = "Your speed, on a tape round the reticle.", -- a line for the player
    reads = { "flight" },          -- the feeds it draws from
    anchor = "ret",                -- what its place is measured from
    home = { 960, 540 },           -- where it sits by default, on a 1920 x 1080 screen
    box = { -490, -214, -344, 206 }, -- where it draws round its home at size 1
    text = true,                   -- it has text of its own
    news = { "speed", "drive" },   -- the HUD feeds' events that give it news
    fields = {},                   -- its own options (HudOptions), set per mode in Edit HUD
    new = function(options)
        local element = {}
        function element:update(feeds, dt) --[[ take this frame's feeds ]] end
        function element:draw(view) --[[ draw at view's place ]] end
        return element
    end,
}
```

An element that follows things in space (labels, markers, brackets) has the
anchor `"world"` and no home: it has no place of its own.

`define` puts the fields every element has in front of the element's own
`fields`, with the ranges `hud.toml` keeps (`HudElement.LIMITS`):
- `show`: always, popup or hidden (see below);
- for an element with a place: `anchor`, `x` and `y`, its `size`, or for a
  line of text its `text` size, and its turn: `rotate`, `tiltBack` and
  `turnIn`;
- `opacity`, how much it shows at most.

An element type's own `fields` are its options
(`Components/Hud/HudOptions.lua`): each with a `key`, a `name`, a `type`
(`boolean`; `number` with `min`, `max` and `step`; `choice` with its `choices`;
`color`, "#rrggbb" in a file and a Color in its state) and a `default`.
`hud.toml` keeps them in the element's items, per mode, and the layout
editor's inspector sets them. `define` refuses an option whose key is one of
the fields every element has.

`kind` groups element types in the layout editor's Add and Replace lists:
Replace offers the types of the same kind. A mod's element gets only the feeds
in its `reads`; for the game's own, `reads` and `text` describe the element.

A mod's element type has the id `<mod>.<element>` and `mod` in its declaration.
`HudElement.undefine(id)` takes a type away again, when its mod is turned off.

`HudElement.declaration(id)` gives a type's declaration, and
`HudElement.field(declaration, key)` one of its fields. Settings > HUD and the
[HUD layout editor](hud-layout-editor.md) take their choices and which sliders
are on from them.

`HudElement.create(id, args)` makes an element: a component whose id is its
type's and whose state holds those fields, at its default place and shown
always until they are set. `args.options` go to `new`: they are for the code
that makes the element (the radar's focus key), not for the player. The
element's `render` calls its `draw` with where and how it draws
(`HudElement.viewOf`); `HudElement.placeOf(element)` is its place now.

## Places

A place is an anchor and a point on the 1920 x 1080 reference, plus a size, a
text size and a turn:

```lua
{ anchor = "bc", x = 960, y = 978, size = 1, text = 1, rotate = 0, tiltBack = 0, turnIn = 0 }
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
  - A line of text has no size of its own: its declaration says
    `sizedBy = "text"`, and its text size is how big it draws. The others are
    sized by their size (`sizedBy = "size"`, the default).
  - `drawScale(s)`, when a declaration has it, gives the window pixels per
    reference pixel the element draws at, for one that keeps to limits of its
    own (the lines of text keep their text between 70 % and 130 %).
- **Box**: where the element draws at its home at size 1, as left, top, right
  and bottom in reference pixels from its home. `HudElement.boxOf(declaration,
  place, s, W, H)` gives it in window pixels at a place, grown by its size. The
  [HUD layout editor](hud-layout-editor.md) draws the frames and takes the
  clicks from it. Measure a new element's box from a capture.
- `HudElement.unresolve(anchor, x, y, s, W, H)` turns a window point back into a
  place's point measured from `anchor`.
- **Turn**: `rotate` turns the element clockwise, `tiltBack` tips its top away
  and `turnIn` takes its right side away, in degrees (-180 to 180, -60 to 60
  and -60 to 60). It turns round the middle of its box (its point without
  one), seen from 1100 reference pixels away. The element draws as it would
  upright: its `render` draws it inside a full-window container that HmGui
  turns (`HudElement.turned`, `Gui:setRotation`, `Gui:setTilt`), and
  `view.turn` is that turn (`HudTurn.of`), nil while it's upright. Its box,
  place and size stay upright; only its drawing and the mouse follow the turn.
  A clipping container inside a turned element clips to the upright rect
  round where it shows, so what it holds can spill past its turned edges. An
  element that follows things in space has no turn.

Where each element goes comes from the HUD profile (below).

## When it shows

An element shows **always**, as a **popup** or is **hidden**
(`HudElement.SHOWS`). `HudElement.presence(element, show, feeds, popupTime, dt)`
works out how much it shows, from 0 to 1, and keeps that in `element.shown`:

- **Always** is 1 and **hidden** 0. While the cursor is free, an element whose
  declaration has `marks` (it marks what the cursor picks) always shows
  (`HudProfile.showing`).
- **A popup** shows while it has news, and for the popup time after. News is
  one of the element's `news` events (see [HUD feeds](hud-feeds.md)), or its own
  `hasNews()` if it has one: the radar has news while it's focused or a cloak runs, the
  capacitor while it isn't full, so while the ship boosts too, and while a cloak runs on it.
  - It fades in over `HudElement.FADE_IN` seconds (0.25) and out over
    `FADE_OUT` (1.2) once the popup time has passed.
  - New news brings it back from where it was.
  - `dt` is the time on the feeds' clock, so a popup waits while the game is
    paused.

`HudElement.newsAge(element, feeds)` is how old its latest news is: 0 while it
has news of its own.

**How an element fades.** It draws at `view.alpha`, how much it shows times its
opacity. HmGui can't fade a whole layer, so each element puts the alpha
into its own colours. The engine fades outlined text's outline and halo with
its colour, and the sensor's painter and holograms take an alpha of their own.

## A host

A view adds elements as components. An element draws at `scale` (window pixels
per reference pixel; `HudElement.scale` by default), while `visible` says so and
it shows (`element.shown` times its opacity above 0):

```lua
local tape = HudElement.create("speed-tape", { visible = function() return hudShown end })
view:addContent(tape)
local elements = { tape }
-- every frame
HudProfile.keep(elements)
tape:update(HudFeeds, dt)
HudElement.presence(tape, tape.state.show(), HudFeeds, GameState.ui.hudPopupTime, feedsDt)
```

`HudProfile.keep(elements, modeId)` sets the elements' fields from a mode's
items in the [HUD profile](hud-profile.md) (the mode in use by default), and
hides an element the mode doesn't list. It sets them again only when the
profile, the mode or an item changed, so it can run every frame.

The In_Game view hosts the flight elements this way and the sensor's through
`UIComponent.SensorHud`, which keeps them the same way; the HUD layout editor
hosts its own, kept on the mode it edits.

## Checks

The `HudElementTest` app checks:
- the place maths: anchors on 16:9 and 21:9, and moves from the default place;
- that every built-in element has its declaration, makes a component with its
  id and fields, and takes empty feeds; that the capacitor has news while it
  isn't full or a cloak runs on it; the missile warning is among them;
- that elements follow the profile's mode: its items, an edit, another mode, a
  mode without them.

The `HudLayoutEditorTest` app checks the boxes and `unresolve` (see the
[HUD layout editor](hud-layout-editor.md)).

The `HudPopupTest` app checks the HUD feeds' events, from feeds and sensor
pictures it makes up, and how much an element shows for each show and news age.
