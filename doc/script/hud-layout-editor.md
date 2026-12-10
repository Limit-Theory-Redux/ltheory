# HUD layout editor

Settings > HUD > **Edit HUD** opens the HUD layout editor on the mode picked in
the mode dropdown. It sets where the mode's [elements](hud-elements.md) sit on
the screen and how big they draw. Its changes go into the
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
  left panel, to pick it: a dashed blue frame with four corner handles, its
  name, and blue dimension lines with its gaps (or its distance from a centre
  line). Escape lets go of it; with nothing picked, it closes the editor as
  Done does. While the editor is open Escape is only the editor's: in game it
  doesn't also go back from Settings.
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
- **The left panel:** the mode being edited, Undo and Redo (Ctrl+Z, Ctrl+Y, not
  while dragging; one step per drag, arrow key press or change), Snap, the
  elements with a shape for when each shows
  (a dot always, a half dot popup, a ring hidden), Cancel and Done. The button
  at its top right, or Tab, hides the panels.
- **The inspector** (right, for the element picked): when it shows in the mode;
  its place, with a small screen to pick the anchor it's measured from and its
  two numbers, named by the side they're measured from (type one to move it
  there); **Same place in every mode**; its size, text size and opacity (10 %
  to 100 %); and Reset place.
  - Picking another anchor keeps the element where it is. At 16:9 an anchor
    doesn't move it: it matters on wider or narrower screens.
  - Same place in every mode is on at first while the element sits in the same
    place in every mode that lists it. While it's on, a change of place goes to
    every mode; turning it on gives every mode this one's place. Nothing about
    it is kept in `hud.toml`.
- **While dragging** both panels fade to 30 %.
- **Done** goes back to Settings > HUD. **Cancel** first puts the profile back
  as it was when the editor opened.

## How it's built

- `Components/Hud/HudLayout.lua`: the editing, without drawing. Boxes, picking,
  the offsets from the anchor (`offsets`, `setOffset`), moves with snapping,
  sizes that keep the gaps (`fixedPoint`), the links between modes, and Undo
  and Redo as profile snapshots. It takes the screen to edit on, so a test can give a
  fixed one.
- `Views/MainMenu/HudLayoutEditor.lua`: the screen. It draws the elements (its
  own, kept on the mode it edits with `HudProfile.keep`), the frames and the
  guides in window pixels, takes the mouse and the keys, and
  holds the editor's state. `press`, `moveTo` and `release` drive a drag
  without a mouse, and `escape` does what Escape does, for tests and scripted
  captures.
- `Views/MainMenu/HudLayoutPanels.lua`: the left panel and the inspector, in
  design pixels (MenuStyle), pinned to the window's edges. The inspector takes
  the element's name, its line for the player, the show choices and which of
  Size and Text are on from its declaration (`HudElement.field`).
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
- linked and unlinked places, a new anchor on a wide screen, Reset place;
- Undo, Redo and Cancel; the editor's press, drag, Done and Cancel; and a place
  kept in `hud.toml`.

`MenuSmokeTest` opens the editor, drags and sizes an element, hides the panels
and cancels.
