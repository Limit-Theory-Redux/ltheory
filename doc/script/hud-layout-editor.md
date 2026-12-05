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
- **Picking:** each element has a faint frame. Click one, or its row in the
  left panel, to pick it: a dashed blue frame with four corner handles and its
  name. Escape lets go of it.
- **Moving:** drag the element. While Snap is on (the default), it snaps to the
  screen's centre lines, its margin and the edges and middles of the other
  elements, with a yellow line for each and a readout of its point. Hold Shift
  for no snap. Arrow keys move it a pixel (Shift: ten).
- **Sizing:** drag a corner. The element grows round its home, in steps of 5 %
  (Shift: 1 %), from 50 % to 200 %. A line of text gets a text size instead.
- **The left panel:** the mode being edited, Undo and Redo (Ctrl+Z, Ctrl+Y; one
  step per drag or change), Snap, the elements with a shape for when each shows
  (a dot always, a half dot popup, a ring hidden), Cancel and Done. The button
  at its top right, or Tab, hides the panels.
- **The inspector** (right, for the element picked): when it shows in the mode;
  its place, with a small screen to pick the anchor it's measured from and its
  X and Y; **Same place in every mode**; its size, text size and opacity; and
  Reset place.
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
  moves with snapping, sizes, the links between modes, and Undo and Redo as
  profile snapshots. It takes the screen to edit on, so a test can give a
  fixed one.
- `Views/MainMenu/HudLayoutEditor.lua`: the screen. It draws the elements, the
  frames and the guides in window pixels, takes the mouse and the keys, and
  holds the editor's state. `press`, `moveTo` and `release` drive a drag
  without a mouse, for tests and scripted captures.
- `Views/MainMenu/HudLayoutPanels.lua`: the left panel and the inspector, in
  design pixels (MenuStyle), pinned to the window's edges.
- Settings adds the editor to its view after its screen, so it covers the
  whole window while open.

An element's frame is its `box` (see [HUD elements](hud-elements.md)). Give a
new element with a place a box, measured from a capture, or it can't be picked.

## Checks

The `HudLayoutEditorTest` app checks, without drawing:
- the boxes, grown by size or text size, and points measured back from each
  anchor;
- `HudProfile.setPlace` and `setOpacity`, kept in range, in one mode;
- picking, corners, moves with and without snap (another element's edge, the
  centre line, the margin), nudges, and sizes in steps and within the limits;
- linked and unlinked places, a new anchor on a wide screen, Reset place;
- Undo, Redo and Cancel; the editor's press, drag, Done and Cancel; and a place
  kept in `hud.toml`.

`MenuSmokeTest` opens the editor, drags and sizes an element, hides the panels
and cancels.
