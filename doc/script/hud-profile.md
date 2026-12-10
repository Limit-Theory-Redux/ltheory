# HUD profile

The HUD profile says which [HUD elements](hud-elements.md) show, when and where. It
lives in `hud.toml`, next to `user.ini` in the game's data folder, so the player
can read it and share it.
`script/UI/HmGui/Components/Hud/HudProfile.lua` reads and writes it.

## The file

```toml
format = "ltr-hud-profile"
version = 1
name = "Limited"
preset = "limited"
changed = false
mode = "roaming"
order = ["roaming"]

[modes.roaming]
name = "Roaming"
items = [
  { element = "speed-tape", show = "popup", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
]
```

- **The modes:** `modes` holds the HUD's modes, `order` their order and `mode`
  the one shown.
- **An item:** each mode lists its elements as items. An item has the element's
  id and its place (an anchor, a point on the 1920 x 1080 reference, a size and a
  text size; see [HUD elements](hud-elements.md)). An element that follows things
  in space has no place.
- **When it shows:** an item's `show` is `"always"`, `"popup"` (while it has
  news, and the popup time after) or `"hidden"`. See
  [HUD elements](hud-elements.md) for how a popup fades.
- **Opacity** is how much the element shows at most, from 0 to 1.
- **Changed:** `changed` is true once the player has changed the profile from
  its preset.
- **The text:** keys are written in a fixed order (the profile's own, then the
  rest sorted) and each mode's items one to a line, so a file read and written
  again is the same text.
- **The TOML:** the engine reads and writes it (`Toml`,
  `engine/lib/phx/src/engine/payload/payload_toml.rs`), and the file through
  `File`, so the HUD needs no Lua `io`. `Toml.Decode` and `Toml.Encode`
  (`engine/lib/phx/script/ffi_ext/Toml.lua`) take and give Lua tables. It
  reads TOML 1.0 as people write it by hand (comments, any string or number
  form, dotted keys, `[[...]]` tables), but no dates or times. It's plain
  data; nothing in the file runs.

## Presets

A profile starts from a preset. Each preset lists every element, at its
default place:

| Preset | Shows |
|---|---|
| Off | every element hidden |
| Limited (the default) | little on screen: the speed tape, your ship, the travel drive and autopilot line, the zone, the radar, the target panel and the contacts in view pop up; the camera label, the edge glow and the target brackets always show; the edge markers are hidden |
| Full | every element, always |

## Settings > HUD

- **The preset:** the tab picks it, kept in user.ini as `GameState.ui.hudPreset`.
- **The popup time:** how long a popup stays after its news
  (`GameState.ui.hudPopupTime`, 5 s by default).
- **The elements:** a row for each, with its news and a switch for when it
  shows. A change marks the profile changed ("Limited, with your changes").
- **Back and Reset:** Back's undo puts the profile back as it was when the tab
  opened. Reset goes back to Limited and the default popup time, and drops the
  changes.

The sensor's elements show only in the Sensor Testbed: the game's own HUD
hosts the flight elements.

## Reading and writing

- **The file wins at start.** When the game reads `hud.toml`, its preset becomes
  the pick, so a lost or reset user.ini doesn't throw the profile away. Picking
  another preset after that starts the profile over from it.
- **No file:** the picked preset is used. Leaving Settings, or Save, writes the
  file.
- **A broken file** (not TOML, another format, no usable mode): a warning is
  logged and the picked preset is used. On the next save its text goes to
  `hud_backup.toml` before the file is replaced. A file that can't be read as
  text, or that a newer game made (a version newer than the game's), is used
  the same way but never replaced: move it away to save the HUD again.
- **Elements the game doesn't know** are left out with a warning, and so is a
  second item for the same element. Numbers are kept within their ranges.
- **What a file leaves out** comes from its preset: an item without a show (or
  with one the game doesn't know), and the elements a mode doesn't list. The
  file itself is written only when the profile changes, so a hand-edited one
  keeps its comments and layout until then.

Nothing in the file stops the game.

```lua
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")

local item = HudProfile.item("zone-line")   -- nil while the mode shown doesn't list it
local place = item and HudProfile.placeOf(item)
local show = HudProfile.show("radar")       -- "always", "popup" or "hidden"
HudProfile.setShow("radar", "always")       -- changes the profile
HudProfile.save()                           -- writes hud.toml if it doesn't hold the profile in use
```

`HudProfile.snapshot()`, `differsFrom(snapshot)` and `restore(snapshot)` keep and
put back the profile as it was. `HudProfile.reset()` starts it over from its
preset.

The In_Game view shows each flight element as the profile's mode says, at its
place and opacity, and `UIComponent.SensorHud` the sensor's.

## Checks

The `HudProfileTest` app checks:
- that every preset survives writing and reading unchanged, lists every
  element at its default place, and shows each as the table above says;
- that checking a profile leaves out unknown elements and repeats, keeps numbers
  in range, and fills in what a file leaves out from its preset;
- that the file wins when it's read and a later pick starts over, a missing
  file gets written, a valid one isn't rewritten, a broken one is replaced, and
  one that isn't text is not;
- that a changed show is kept and saved, a snapshot puts the profile back, and a
  reset drops the changes.

The `TomlTest` app checks the TOML itself.

Test apps have data folders of their own, so the test never touches the game's
`hud.toml`.
