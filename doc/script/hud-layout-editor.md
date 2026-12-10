# HUD layout editor

Settings > HUD > **Edit HUD** opens the HUD layout editor on the mode picked in
the mode dropdown. It sets where the mode's [elements](hud-elements.md) sit on
the screen, how big they draw and how they are turned, adds mods' elements to
it and sets their options. Its changes go into the
[HUD profile](hud-profile.md) like the elements table's: Settings' Back offers
to undo them, and leaving Settings or Save writes `hud.toml`.

## Using it

- **The screen:** the mode's elements with a place, over black. They draw from
  made-up feeds (`Components/Hud/HudSample.lua`): a speed, your ship with a
  generated fighter, the travel drive and the autopilot at work, a zone, the
  camera's name, and a sensor picture of a few contacts with a target. Nothing
  depends on a flight, so the HUD looks the same every time.
  - Popups show at full.
  - An element hidden in the mode is dimmed, in a grey dashed frame marked
    HIDDEN HERE, and can still be placed.
  - Elements that follow things in space (brackets, markers, the edge glow)
    have no place and aren't in the editor: the elements table sets when they
    show.
- **Where it sits:** like CSS places a box, measured from the element's
  anchor, in 1080p pixels that scale with the screen:
  - anchored to an edge or a corner, the gap from the screen's edge to the
    element's (Left, Right, Top, Bottom), as `right: 60px; bottom: 50px`;
  - anchored to a centre line or the reticle, how far the element's point is
    right of or below it (Centre, Middle). 0 is where the element is made to
    sit: the speed tape at Centre 0, Middle 0 is round the reticle.
  A gap is negative past the edge. On every screen size the numbers stay the
  same (a line of text's frame keeps its text size's limits, so its gaps can
  differ a little at 4K or 720p).
- **Picking:** each element has a faint frame. Click one, or its row in the
  left panel, to pick it: a dashed blue frame with four corner handles, a round
  rotate handle above it, its name, and blue dimension lines with its gaps (or
  its distance from a centre line). On a centre line its place is its point, a
  blue cross: the speed tape's is the reticle, beside the tape. Escape lets go
  of it; with nothing picked, it closes the editor as Done does. While the
  editor is open Escape is only the editor's: in game it doesn't also go back
  from Settings.
- **Moving:** drag the element. While Snap is on (the default), it snaps to the
  screen's centre lines, its margin and the edges and middles of the other
  elements, with a yellow line for each and a readout of where it sits
  ("right 60 · bottom 50"). Without a snap its gaps stay whole pixels. Hold
  Shift for no snap. Arrow keys move it a pixel (Shift: ten).
- **Sizing:** drag a corner. The element keeps its gaps to the edges it's
  anchored to, as in CSS: a panel anchored bottom right grows up and to the
  left. On a centre line it grows round its point. In steps of 5 % (Shift:
  1 %), from 50 % to 200 % (`hud.toml` keeps 25 % to 400 %). A line of text
  gets a text size instead.
- **Turning:** drag the round handle to rotate the element round its middle,
  or press `[` and `]` to rotate it 5° (Shift: 1°). Alt+drag the element to
  tilt it in perspective: up and down tips its top away or towards you, left
  and right turns a side away. Both drags go in 5° steps while Snap is on
  (Shift: whole degrees). Rotation goes from -180° to 180°, tilt and turn from
  -60° to 60°. The handle sits above the frame, or below it when above is off
  the window.
  - A turned element's frame, corners and handle turn with it, and the mouse
    finds it where it shows. Its gaps, the dimension lines and its size stay
    measured on its upright box, shown as a faint dashed frame; a move snaps
    by the box round it as it shows.
- **The left panel:** the mode being edited, Undo and Redo (Ctrl+Z, Ctrl+Y, not
  while dragging; one step per drag, key press or change), Snap, the
  elements with a shape for when each shows
  (a dot always, a half dot popup, a ring hidden; a mod's marked MOD),
  **+ Add element**, Cancel and Done. The button at its top right, or Tab,
  hides the panels.
- **Add element** opens a list of every element with a place, grouped by kind,
  each as a card with a live preview. A click adds it to the mode being edited
  at its default place, shown always, and picks it; other modes don't change.
  The game's own elements are in every mode already, so the list is for mods'
  elements turned on in Settings > HUD > Elements (see [HUD mods](hud-mods.md)).
  Those the mode lists, and mods' elements that are off or failed to load, are
  dimmed and can't be picked; their tool tips say why.
- **The inspector** (right, for the element picked): when it shows in the mode;
  its place, with a small screen to pick the anchor it's measured from and its
  two numbers, named by the side they're measured from (type one to move it
  there); **Same place in every mode**; its size and text size (50 % to
  200 %) and opacity (10 % to 100 %); its angle (Rotate, Tilt and Turn, in
  degrees); its own options; Reset place, which also puts it upright (and
  Reset options); **Replace...** and **Remove**. A mod's element names its mod
  and version under what it is.
  - Size, text size, opacity and the angles each have a slider and a box to
    type the value in, in percent or degrees (the `%` or `°` optional). Enter
    or a click elsewhere sets it, snapped to the slider's ends, as one step to
    undo; Escape drops it.
  - Options come from the element's declaration, each with the control for its
    type: a checkbox for on or off, a slider within its range and step for a
    number, a button per choice, and swatches for a colour (its default, the
    HUD's colours, and the one it has). They're kept per mode, like the place.
  - Replace... lists the elements of the same kind; a click puts that one where
    the picked one draws (its box centred on the old one's, at its size and
    text size, turned as it is, shown and as opaque as it, its options at their
    defaults). A mod's element is taken out of the mode; one of the game's own
    is hidden. One of the game's own that the mode hides is listed too:
    picking it shows it again there, its options as they were.
  - Remove takes a mod's element out of the mode (Add brings it back). The
    game's own stay in every mode: Hidden keeps one from drawing.
  - Picking another anchor keeps the element where it is. At 16:9 an anchor
    doesn't move it: it matters on wider or narrower screens.
  - Same place in every mode is on at first while the element sits in the same
    place in every mode that lists it. While it's on, a change of place goes to
    every mode; turning it on gives every mode this one's place. Nothing about
    it is kept in `hud.toml`.
- **While dragging** both panels fade to 30 %.
- **Done** goes back to Settings > HUD. **Cancel** first puts the profile back
  as it was when the editor opened. Escape, or a click on the screen, closes
  the Add or Replace list.

## How it's built

- `Components/Hud/HudLayout.lua`: the editing, without drawing. Boxes, picking,
  the offsets from the anchor (`offsets`, `setOffset`), moves with snapping,
  sizes that keep the gaps (`fixedPoint`), turns (`setTurn`, `rotateBy`, the
  rotate handle and rotate and tilt drags), the links between modes, and Undo
  and Redo as profile snapshots. It takes the screen to edit on, so a test can
  give a fixed one.
- `Components/Hud/HudLayoutSnap.lua`: what a moved element snaps to, and the
  guides that show it.
- `Views/MainMenu/HudLayoutEditor.lua`: the screen. It draws the elements (its
  own, kept on the mode it edits with `HudProfile.keep`), the frames and the
  guides in window pixels, takes the mouse and the keys, and
  holds the editor's state. `press`, `moveTo` and `release` drive a drag
  without a mouse, and `escape` does what Escape does, for tests and scripted
  captures (`press(x, y, true)` is a tilt, as with Alt held).
- `Components/Hud/HudTurn.lua`: the turn HmGui draws an element with
  (`Gui:setRotation`, `Gui:setTilt`), in Lua, so the editor can put frames and
  handles where an element shows and find the mouse on it.
- `Views/MainMenu/HudLayoutPanels.lua`: the left panel and the inspector, in
  design pixels (MenuStyle), pinned to the window's edges. The inspector takes
  the element's name, its line for the player, the show choices and which of
  Size and Text are on from its declaration (`HudElement.field`).
  `HudLayoutOptions.lua` draws its options; `HudPanelKit.lua` holds what the
  panels draw with (labels, buttons, checkboxes, sliders, the panel itself).
- `Views/MainMenu/HudElementPicker.lua`: the Add and Replace lists. A preview
  draws an element at its default place as it draws in flight, inside a
  container scaled down (`Gui:setScale`) and moved so its box sits in the card.
- Adding, removing and replacing go through `HudLayout` (`add`, `remove`,
  `replace`, `setOption`, `resetOptions`: each one step to undo) to
  `Components/Hud/HudProfileItems.lua`, which changes the profile.
- Settings adds the editor to its view after its screen, so it covers the
  whole window while open. The editor reads its keys as it draws, after the
  game's input in the same frame; Settings' `back` (Escape in game) does
  nothing while the editor is open, so one press does one thing.

An element's frame is its `box` (see [HUD elements](hud-elements.md)). Give a
new element with a place a box, measured from a capture, or it can't be picked,
and its gaps are measured to its point.

`hud.toml` keeps the place as its anchor and point (see
[HUD profile](hud-profile.md)); the gaps are worked out from the point and the
box, so a box measured again later doesn't move an element.

## Checks

The `HudLayoutEditorTest` app checks, without drawing:
- the boxes, grown by size or text size, and points measured back from each
  anchor;
- the offsets of each element at its default place, the same at 4K and on a
  wide screen; a typed gap, a negative one, and an offset from a centre line;
  sizes that keep the gaps, or grow round the point on a centre line;
- `HudProfile.setPlace` and `setOpacity`, kept in range, in one mode;
- picking, corners, moves with and without snap (another element's edge, the
  centre line, the margin), nudges, and sizes in steps and within the limits;
- turns: angles kept whole and in range, turned corners, hits and the rotate
  handle, rotate and tilt drags, `[` `]`, and a turned element's corner sizing
  it;
- linked and unlinked places, a new anchor on a wide screen, Reset place;
- values typed beside the sliders: percent or degrees, snapped to the
  slider's ends, set on the element they were typed for;
- Undo, Redo and Cancel; the editor's press, drag, tilt, rotate, Done and
  Cancel; and a place and its turn kept in `hud.toml`.

The `HudModsTest` app checks Add, Remove (not of the game's own elements) and
Replace in the editor, what the Add list says about each element, an option's
slider drag as one step to undo, Reset options, and Cancel.

`MenuSmokeTest` opens the editor, drags and sizes an element, hides the panels
and cancels; then, with the example mod on, opens the Add list, adds its
element, shows its options and opens the Replace list.
