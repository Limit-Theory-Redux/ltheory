# Sharing the HUD

Settings > HUD's **Export** and **Import** buttons share a HUD as a file or as
text. An export holds some of the [HUD profile](hud-profile.md)'s modes, each
with its elements as the [layout editor](hud-layout-editor.md) and the
elements table set them, and if asked the [rules](hud-rules.md) that switch
between them. Importing adds them to your HUD, or replaces it.

- `script/UI/HmGui/Components/Hud/HudShare.lua` exports, reads and imports.
- `script/UI/HmGui/Views/MainMenu/HudExportDialog.lua` and
  `HudImportDialog.lua` are the dialogs; `HudShareDraw.lua` draws what they
  share (a mode's layout in miniature, choice buttons, scroll arrows).

## An export

An export is `hud.toml`'s format (see [the file](hud-profile.md#the-file)), so
any `hud.toml` can be imported as well:

```toml
format = "ltr-hud-profile"
version = 1
name = "Dogfight"
preset = "limited"
reference = [1920, 1080]
order = ["dogfight"]
auto = true
pickHolds = "situation"
otherwise = "dogfight"

[[conditions]]
name = "under_fire"
label = "under fire"
expr = "since(hit) < 3s"

[[rules]]
when = "under_fire"
mode = "dogfight"
hold = 2

[modes.dogfight]
name = "Dogfight"
icon = "combat"
switcher = true
items = [
  { element = "radar", show = "always", anchor = "mc", x = 960, y = 760, size = 1, text = 1, opacity = 1 },
]
```

- **The modes picked**, in the profile's order, each with every item: when it
  shows, its anchor and point on the 1920 x 1080 reference, its size, text
  size and opacity. Places are kept from their anchor, so they land in the
  same spot on any screen size.
- **With the switching:** the rules that show the modes picked, all the
  conditions, Otherwise when it's one of those modes, `auto` and `pickHolds`.
  Without it, those keys are left out.
- **Never:** `mode` (the mode in use) and `changed`.

## Export

The dialog has a **Name** (the file's, and the one whoever imports it sees; at
most 60 bytes), the **Modes** as cards showing each layout in miniature (filled
boxes show always, outlined ones are popups, hidden elements aren't drawn),
all picked at first, and a **Switching** checkbox with what it takes. Under
them, a few lines show the first mode as the file has them; they're left out
when the cards take three rows.

- **Save file** writes `<name>.toml` to the HUD folder: `hud/`, next to
  `hud.toml` in the game's data folder. The file name keeps the name's letters,
  digits, spaces, `-` and `_`; anything else becomes `_`. A file of that name is
  replaced; the status line says so before.
- **Copy as text** puts the export on the clipboard, to paste in a message or a
  post.

Either says where the export went, and the dialog stays open.

## Import

**From** lists where a HUD can come from:

- the `.toml` files in the HUD folder, each with what it holds (modes and
  rules), or "not a HUD this game can read";
- **Paste text**, which reads the clipboard's text;
- a `.toml` file dropped on the game window while the dialog is open.

The HUD picked is read the way `hud.toml` is (`HudProfile.validate`): what the
check leaves out (an element the game doesn't know, a rule for a mode the file
doesn't have) is listed under the choices and logged. Text that isn't TOML,
isn't a HUD, or is over 256 KB (`HudShare.MAX_TEXT`) can't be imported, and the
dialog says why.

**Take** says what happens to it:

- **Add to your HUD** (at first). Each of its modes:
  - **Replace** your mode of the same name (any case): it takes the imported
    elements and icon, and keeps its id, name and place on the quick switcher,
    so your rules still show it. Offered only when you have such a mode, and
    picked at first. When the HUD has two modes of one name, only the first
    (in its order) can replace yours; the other is new, and reading the HUD
    notes the repeated name.
  - **Add** it as a new mode, as "Combat 2" when the name is taken. Picked at
    first for a mode you don't have.
  - **Skip** it. Its rules then show your mode of that name, if you have one,
    and are dropped if not.

  Its switching:
  - **Add** (at first, when it has some): its rules go after yours. Its
    conditions join yours: one you have (same name, same rule) is kept once;
    one whose name you have with another rule is renamed (`under_fire_2`), and
    so is every use of it in its rules and conditions.
  - **Replace** yours: its rules and conditions, its Otherwise, `auto` and
    `pickHolds`.
  - **Skip** it.

  A HUD holds at most 16 modes; past that, Import is dimmed and says how many
  more to skip. It holds at most 7 rules and 8 conditions too: when adding its
  switching to yours would pass either, Import is dimmed and says how many
  that makes, to replace yours or skip it instead. Nothing is left out to make
  room. An added mode goes on the quick switcher while it has room (8 modes);
  the dialog says how many won't (`HudShare.offSwitcher`).
- **Replace your HUD:** its modes and name become yours. A HUD without
  switching keeps your rules for the modes it has. The mode in use stays when
  it has a mode of that id.

Import checks the result again and makes it the profile in use, marked changed
("Limited, with your changes"); the preset picked stays. Like the rest of
Settings, Back offers to undo it, and leaving Settings or Save writes
`hud.toml`.

## In code

```lua
local HudShare = require("UI.HmGui.Components.Hud.HudShare")

local text = HudShare.exportText("Dogfight", { "combat" }, true) -- modes by id; with the switching
local path = HudShare.save("Dogfight", { "combat" }, true)       -- in the HUD folder; nil if it couldn't

local import, problem = HudShare.read(text)        -- or readFile(path); nil and why
if import then
    local choices = HudShare.choices(import)       -- what Import does at first
    choices.modes.combat = "add"
    if not HudShare.problem(import, choices) then  -- the limits on modes, rules and conditions
        HudShare.import(import, choices)           -- false, and logged, when it can't
    end
end
```

- `HudShare.files()` lists the HUD folder's files, each read without logging.
- `HudRuleRows.rename(text, old, new)` renames a condition in a rule's text: whole
  names only, not inside quotes.
- The clipboard is the engine's: `Gui:clipboardText()` and
  `Gui:setClipboardText(text)` (`engine/lib/phx/src/ui/hmgui/gui.rs`). A dropped
  file comes from `Input:dragAndDrop():getDroppedFile()`. Both return C
  strings: `ffi.string` turns them into Lua strings.

## Checks

The `HudShareTest` app checks:
- an export: its file name, the modes picked with their places, the switching
  with and without, Otherwise only when its mode goes, and Save;
- the HUD folder's listing;
- reading: no text, too much text, text that isn't TOML or isn't a HUD, and
  the notes for what's left out;
- adding: replace, add with a free name, skip and where its rules go;
  conditions kept once or renamed with their uses; the preset kept; the limits
  on modes, rules and conditions, and the quick switcher's room; a file with
  two modes of one name;
- replacing the whole HUD, with and without switching, and the mode in use;
- `HudRuleRows.rename`;
- both dialogs: a name and a mode needed, Save, the file list, pasted text, a
  dropped file, an Import that doesn't fit, and Import.

It uses a data folder of its own and never touches the clipboard.
