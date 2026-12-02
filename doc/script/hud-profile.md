# HUD profile

The HUD profile says which [HUD elements](hud-elements.md) show and where. It
lives in `hud.toml`, next to `user.ini` in the game's data folder, so the player
can read it and share it.
`script/UI/HmGui/Components/Hud/HudProfile.lua` reads and writes it.

## The file

```toml
format = "ltr-hud-profile"
version = 1
name = "Limited"
preset = "limited"
reference = [1920, 1080]
mode = "roaming"
order = ["roaming"]

[modes.roaming]
name = "Roaming"
items = [
  { element = "speed-tape", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
]
```

- **The modes:** `modes` holds the HUD's modes, `order` their order and `mode`
  the one shown.
- **An item:** each mode lists its elements as items. An item has the element's
  id and its place (an anchor, a point on the 1920 x 1080 reference, a size and a
  text size; see [HUD elements](hud-elements.md)). An element that follows things
  in space has no place.
- **Opacity** is kept but not drawn: HmGui can't fade a whole element's layer yet.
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

A profile starts from a preset. The built-in ones are Off (no elements),
Limited (the default) and Full. Which elements pop up and which always show,
per mode, is not in the profile yet, so Limited and Full hold the same elements.

Settings > HUD picks the preset, kept in user.ini as `GameState.ui.hudPreset`.
The tab's Reset goes back to Limited.

## Reading and writing

- **The pick wins.** `hud.toml` is used while it came from the picked preset. A
  different pick starts the profile over from that preset.
- **No file:** the picked preset is used. Leaving Settings, or Save, writes the
  file.
- **A broken file** (not TOML, another format or version, no usable mode): a
  warning is logged and Limited is used. On the next save its text goes to
  `hud_backup.toml` before the file is replaced.
- **Elements the game doesn't know** are left out with a warning. Numbers are
  kept within their ranges.

Nothing in the file stops the game.

```lua
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")

local item = HudProfile.item("zone-line")   -- nil while the mode shown doesn't list it
local place = item and HudProfile.placeOf(item)
HudProfile.save()                             -- writes hud.toml if it doesn't hold the profile in use
```

The In_Game view shows each flight element while the profile's mode lists it,
at the profile's place.

## Checks

The `HudProfileTest` app checks:
- that every preset survives writing and reading unchanged;
- that checking a profile leaves out unknown elements and keeps numbers in range;
- that the pick wins, a missing file gets written, and a broken one is replaced.

The `TomlTest` app checks the TOML itself.

Test apps have data folders of their own, so the test never touches the game's
`hud.toml`.
