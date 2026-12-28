# HUD profile

The HUD profile says which [HUD elements](hud-elements.md) show, when and where. It
lives in `hud.toml`, next to `user.ini` in the game's data folder, so the player
can read it and share it.
`script/UI/HmGui/Components/Hud/HudProfile.lua` reads and writes it, and
`HudProfileCheck.lua` beside it checks and tidies what it reads.

The profile holds the HUD's modes (Roaming, Travel, Combat...). Each mode says
what shows in it; the player switches between them in flight with the
[quick switcher](#the-quick-switcher), and the profile's
[rules](hud-rules.md) switch them by themselves.

## The file

```toml
format = "ltr-hud-profile"
version = 3
name = "Limited"
preset = "limited"
changed = false
mode = "roaming"
order = ["roaming", "travel"]

[modes.roaming]
name = "Roaming"
icon = "roaming"
switcher = true
items = [
  { element = "speed-tape", show = "popup", anchor = "ret", x = 960, y = 540, size = 1, text = 1, opacity = 1 },
  { element = "radar", show = "always", anchor = "bc", x = 960, y = 900, size = 1, rotate = 15, tiltBack = 30, opacity = 1 },
]

[modes.travel]
name = "Travel"
icon = "travel"
switcher = true
items = []
```

- **The modes:** `modes` holds the HUD's modes and `order` their order: at
  most 16 (`HudProfile.MAX_MODES`), at most 8 of them on the quick switcher
  (`MAX_SWITCHER`; with Auto, the number keys 1 to 9). A file with more keeps
  the first ones in `order`, and logs a warning for the rest.
- **A mode:** its `name`; its `icon`, one of the HUD mode icons (see
  `HudModeIcons.NAMES` and the [UI icons README](../../tools/ui-icons/README.md));
  `switcher`, whether it's on the quick switcher; and its elements as items.
- **The mode it starts in:** `mode`. Picking a mode while the rules are off
  (`setMode`: the quick switcher, or Settings' Start in) puts it in use and
  writes the file, so the game starts in the mode it was left in. The rules'
  switches, and a pick that holds while they are on, change only the mode in
  use: `mode` keeps the last pick, at a later save too.
- **The rules:** `auto`, `pickHolds`, `otherwise`, `conditions` and `rules`
  say when the HUD switches modes by itself; see [HUD rules](hud-rules.md).
- **An item:** the element's id and its place (an anchor, a point on the
  1920 x 1080 reference, a size, a text size and a turn in degrees: `rotate`,
  `tiltBack` and `turnIn`; see [HUD elements](hud-elements.md)). An element
  that follows things in space has no place. A turn of 0 isn't written, so
  an item without a turn is upright, and a file from before turns reads as it
  did. The element's options are kept in its item by key, once set away from
  their defaults (`width = 24`, `color = "#ff5c5c"`); a value an option can't
  take is left at its default, with a warning.
- **A mod's element:** an item whose element is `<mod>.<element>` (see
  [HUD mods](hud-mods.md)) is kept as it is while that mod isn't there or isn't
  on, and isn't drawn; turned on, it shows where it was. A mode lists a mod's
  element only once it's added in the layout editor.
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

### Adding a mode

Settings > HUD adds modes, renames them and deletes them (see below). In code:

```lua
local id = HudProfile.addMode("Mining", "mining", "scanning", true) -- "mining": a copy of Scanning, on the switcher
HudProfile.editMode(id, "Asteroids", "trade")  -- the id stays, so rules that show it keep working
HudProfile.whyKeepMode(id)                     -- nil, or why it can't be deleted
HudProfile.removeMode(id)
```

A new mode's id is made from its name (lowercase, `_` for the rest, a number
added when it's taken, never `auto`, `hidden` or `always`). Its elements
start as in the mode it copies, or all `"hidden"` or all `"always"` at their
default places. A name must be new to the profile (whatever the case) and at
most 40 bytes; a longer one in the file is cut at a whole character
(`modeNameProblem`). A mode can't be deleted while a rule shows it, while the
rules are on and Otherwise shows it, or when it's the only mode.

A mode can also be added by writing it into `hud.toml`: a new key in `modes`
with a name, an icon and its items (an empty list is enough). Add its id to
`order` to place it; a mode `order` doesn't list comes after the listed ones,
by id. The elements it doesn't list show as in the preset's first mode. Set
`changed = true` too, so the file reads as the player's own.

## Presets

A profile starts from a preset (`script/UI/HmGui/Components/Hud/HudPresets.lua`).
Each preset lists every element, at its default place, in each of its modes,
all on the quick switcher; the first mode is in use.

- **Off:** one mode, Off: every element hidden.
- **Full:** one mode, Full: every element, always.
- **Limited** (the default): five modes. Little shows while roaming (most
  elements pop up with their news), everything for a fight. Docking hides the
  speed tape: the docking flies the ship, so there is no speed to manage.

| Element | Roaming | Travel | Scanning | Combat | Docking |
|---|---|---|---|---|---|
| Speed tape | popup | always | popup | always | hidden |
| Your ship | popup | hidden | hidden | always | popup |
| Travel drive | popup | always | hidden | hidden | hidden |
| Autopilot | popup | always | hidden | hidden | hidden |
| Zone | popup | always | hidden | hidden | popup |
| Camera | always | always | always | always | always |
| Aiming reticle | always | always | always | always | always |
| Capacitor | popup | popup | always | always | hidden |
| Star heat | popup | popup | popup | popup | popup |
| Missile warning | always | always | always | always | always |
| Tilted radar | popup | popup | always | always | popup |
| Target panel | popup | hidden | always | always | always |
| Edge glow | always | always | always | always | always |
| Places in view | always | always | always | hidden | hidden |
| Contacts in view | always | hidden | always | always | hidden |
| Target brackets | always | hidden | always | always | always |
| Edge markers | hidden | hidden | always | always | hidden |

**Places in view** marks the stars, planets, moons, stations and gates the player knows, at any distance, with their
map icons, a star with a ring round it (its glare would drown an icon). Ships and what else the sensor hears are the
contacts' (see [sensors.md](sensors.md)), as long as the mode shows those: where it hides them, a station the sensor
hears keeps its icon here. Rocks get no mark. Its words are quiet: the nearest three have their name in faint words,
and what is near the middle of the view its name and distance in clear ones. What the free cursor names itself, under
it or selected ([player.md](player.md)), gets no second name here nor at a contact's mark. A place shows under the
name discovery gives it ([discovery.md](discovery.md)), a planet only clear of its star, a moon only clear of its
planet, and a station the sensor marks only once.

**While the cursor is free**, places, contacts and the target's brackets show in every mode, clearly: they are what
it points at (`HudProfile.showing`, for the elements whose declaration has `marks`). With the HUD off they stay off.

Settings > Interface > Show HUD Indicator Names turns the names at places and contacts off. `HudPlacesTest` checks
what is marked and named.

## Settings > HUD

The tab is rows like the other [settings](menus.md): the picked row's help at
the right, the page's buttons in its foot. Over everything stand the preset, the
popup time and the page switch: Modes and elements (below), Switching, for the
[rules](hud-rules.md), and Elements, for every element the HUD can draw and the
mods' switches (see [HUD mods](hud-mods.md)). The rows under them scroll.

- **The preset:** picked from its list alone, so an arrow key can't drop the
  HUD's changes; picking the one in use again starts over from it. Kept in
  user.ini as `GameState.ui.hudPreset`. A HUD with changes says so on the row.
- **The popup time:** how long a popup stays after its news
  (`GameState.ui.hudPopupTime`, 5 s by default).
- **The mode:** each mode with its icon and name, "IN USE" for the one the HUD
  is in, and in the list a ring for each: solid on the quick switcher, dashed
  off it. Picking a mode shows it in the element rows below ("IN COMBAT").
  Under it:
  - **Edit this mode** opens the mode's dialog
    (`Views/MainMenu/HudModeDialog.lua`): its name, its icon, whether it's on
    the quick switcher, and Delete (dimmed, with why, when the mode can't be
    deleted).
  - **Add a mode** opens the same dialog for a new mode, which also picks what
    it starts from: a copy of a mode (the one shown, at first), Nothing shown
    or Everything shown. Create shows the new mode. Off at 16 modes.
  - **On the quick switcher** puts the mode on the wheel or takes it off; off
    while the wheel holds 8 others.

  A player's mode is a mode like the others: the rules' "Then show" and
  Otherwise list it, and on the switcher it joins the wheel.
- **The elements:** a row for each, with its news and when it shows in the mode:
  Always, Popup or Hidden. A change marks the profile changed.
- **Edit HUD** (in the foot) opens the [HUD layout editor](hud-layout-editor.md)
  on the mode shown: where its elements sit on the screen and how big they draw,
  mods' elements added and their options. Its changes are kept like the rows'.
- **Import and Export** (in the foot) share modes, with their layouts and rules,
  as a file or as text; see [Sharing the HUD](hud-share.md). An import is kept
  like the rows' changes.
- **Back, Save and Reset:** as on the other settings tabs. Back's undo puts the
  profile back as it was when Settings opened or Save was last pressed. Reset
  HUD goes back to Limited and the default popup time, and drops the changes.

The game's own HUD hosts the flight elements and the sensor's. The sensor's
show while the player's ship has a sensor (see [Sensors](sensors.md)).

## The quick switcher

`script/UI/HmGui/Components/Hud/HudModeSwitcher.lua`, in flight while the
flight HUD shows (not while docked, where the docked screens replace it):

- **Hold X** (the HUD modes key: the action binding `GeneralActions.HudModes`,
  listed in Settings > Controls): a wheel of the
  modes on the switcher opens round the reticle. Move the mouse toward a mode and let go, or press its number while
  the wheel is open. Letting go in the middle keeps the mode.
- **Tap X** to go back to the mode before. Tapping again goes back the other
  way.
- **The game doesn't pause.** The ship still steers while the wheel is open.
- **The mode's name** pops up at the top of the screen when the mode changes,
  then fades.
- **Auto:** while the [rules](hud-rules.md) are on, the wheel's first slot is
  Auto, which hands the mode back to them.
- **One mode:** with fewer than two modes on the switcher (Off, Full), holding
  X shows the mode's name and no wheel.
- **Scale:** the wheel follows the UI Scale setting, as the HUD does.

The switcher's `update(dt, down, dx, dy, number)` takes the key, the mouse's
movement and a number key for one frame; `input()` reads them from the devices.

## Reading and writing

- **The file wins at start.** When the game reads `hud.toml`, its preset becomes
  the pick, so a lost or reset user.ini doesn't throw the profile away. Picking
  another preset after that starts the profile over from it.
- **No file:** the picked preset is used. Leaving Settings, Save, or switching
  modes by hand writes the file.
- **A broken file** (not TOML, another format, no usable mode): a warning is
  logged and the picked preset is used. On the next save its text goes to
  `hud_backup.toml` before the file is replaced. A file that can't be read as
  text, or that a newer game made (a version newer than the game's), is used
  the same way but never replaced: move it away to save the HUD again.
- **An older file** (version 1 or 2) takes a default that changed since, once: a show
  that is still the preset's former one becomes the preset's own
  (`HudPresets.formerShow`). Everything else stays as the player left it.
- **Elements the game doesn't know** are left out with a warning, and so is a
  second item for the same element. Numbers are kept within their ranges.
- **Two modes of one name** (in any case) are both kept, with a warning.
- **What a file leaves out** comes from its preset: an item without a show (or
  with one the game doesn't know), the elements a mode doesn't list, and a
  mode's name or icon (else its id and the default icon). A mode that isn't a
  table, or has no list of items, is left out with a warning; items written
  as a table instead of a list count as none, with a warning. The file itself
  is written only when the profile changes, so a hand-edited one keeps its
  comments and layout until then.

Nothing in the file stops the game.

```lua
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")

local item = HudProfile.item("zone-line")   -- in the mode in use; nil while it doesn't list it
local place = item and HudProfile.placeOf(item)
local show = HudProfile.show("radar")       -- "always", "popup" or "hidden"
HudProfile.setShow("radar", "always")       -- changes the profile
HudProfile.show("radar", "combat")          -- in another mode; setShow takes one too
HudProfile.setPlace("radar", { x = 900, size = 1.2 }, "combat") -- some of a place, kept in range
HudProfile.setOpacity("radar", 0.8, "combat")
HudProfile.setMode("combat")                -- puts a mode in use and writes hud.toml
HudProfile.back()                           -- the mode before
HudProfile.save()                           -- writes hud.toml if it doesn't hold the profile in use
```

- **Modes:** `modeIds()`, `mode(id)` (its name, icon, switcher and items),
  `modeInUse()`, `previousMode()`, `switcherModes()` and
  `setOnSwitcher(id, on)`. The mode before is kept only while the game runs.
- **Snapshots:** `snapshot()`, `differsFrom(snapshot)` and `restore(snapshot)`
  keep and put back the profile as it was, as `hud.toml` would hold it; a mode
  the rules put in use stays in use. `reset()` starts it over from its preset.
- **Checking a profile from elsewhere:** `decode(text, check)` and
  `validate(data, check)` check text or a table as `hud.toml` is checked. The
  optional `check` names it in the warnings (`from`), collects them (`notes`)
  and can keep them out of the log (`quiet`). `adopt(profile)` makes a checked
  profile the one in use, marked changed, keeping the preset picked; the next
  save writes it. `newModeId(profile, name)` gives a free id for a mode called
  `name`.

**Elements follow the profile.** `HudProfile.keep(elements, modeId)` sets HUD
elements' fields (when each shows, its place, size, text size, turn and
opacity) from a mode's items, the mode in use by default; an element the mode doesn't list is
hidden. It only sets them again when the profile, the mode or an item changed,
so hosts call it every frame: the In_Game view for the flight elements,
`UIComponent.SensorHud` for the sensor's, and the HUD layout editor for the
mode it edits (see [HUD elements](hud-elements.md)). Every setter marks the
profile changed, which is how `keep` knows; a new setter has to as well. Fields
set another way, such as a view's `applyOverrides` (which resets them all), stay
until the profile next changes, so don't override the fields of elements it keeps.

## Checks

The `HudProfileTest` app checks:
- that every preset survives writing and reading unchanged and lists every
  element at its default place;
- that checking a profile leaves out unknown elements and repeats, keeps numbers
  in range, and fills in what a file leaves out from its preset;
- that the file wins when it's read and a later pick starts over, a missing
  file gets written, a valid one isn't rewritten, a broken one is replaced, and
  one that isn't text is not;
- that a changed show is kept and saved, a snapshot puts the profile back, and a
  reset drops the changes.

The `HudModesTest` app checks:
- each preset's modes, their names and icons, and what each shows (the table
  above), and that every mode icon loads;
- that checking a profile keeps a mode added by hand and `switcher = false`,
  and fills in a mode's missing name and icon;
- that putting a mode in use writes `hud.toml`, which keeps it; going back; the
  switcher's modes; and shows set per mode;
- the quick switcher, frame by frame on a test profile: a tap goes back, a hold
  opens the wheel, letting go toward a mode or pressing its number picks it,
  the middle keeps the mode, and with one mode the name shows.

The `HudCustomModesTest` app checks:
- adding a mode: its id, its name's problems, its icon, what it starts from,
  and the limits on modes and on the quick switcher;
- that a renamed mode keeps its id and the rules that show it;
- when a mode can't be deleted, and where Otherwise and the mode in use go
  when it is;
- that a player's mode is written to `hud.toml` and read back, that a file with
  too many modes is cut to the limits, and that the wheel shows the mode;
- Settings' mode dialog: Create, OK, a name's problem, Delete refused and done.

The `TomlTest` app checks the TOML itself.

Test apps have data folders of their own, so the tests never touch the game's
`hud.toml`.
