# HUD mods

A mod can add HUD element types of its own: a folder with a manifest and a Lua
file per element. The player turns each one on in Settings > HUD > Elements,
then adds it to a mode, places it and sets its options in the
[HUD layout editor](hud-layout-editor.md), like the game's own
[elements](hud-elements.md).

Mods are off by default. A mod runs its own code in the game: it can break the
HUD or the game, and turning one on first shows a disclaimer that says so. The
code runs inside a fence that keeps an honest mod in its lane (no files, no
`require`, only the feeds it asks for, its first error turns it off); the fence
is not a vault against a hostile mod, and a mod can still hang or slow the
game.

## A mod's folder

Mods live in `mods/` next to user.ini (Settings > HUD > Elements shows the
path). The game copies the example mod (`res/mods/example/`) into it once, off
like any other; one deleted stays deleted. The example is a complete mod, with
a README for players who want to make their own:

```
mods/
  example/
    README.md                             how to try it and make your own
    mod.toml                              name, author, version (all optional)
    hud/elements/
      bar-speedometer/
        element.toml                      the manifest: its declaration
        element.lua                       its code
      shield-ring/
        ...
```

An element's id is `<mod>.<element>`, both folder names: lowercase letters,
digits and dashes (`example.bar-speedometer`). `hud.toml` keeps it in a mode's
items like any element. The game skips linked folders (symlinks and
junctions): copy a mod into `mods/` rather than linking it there.

## The manifest

`element.toml` declares the element as a built-in's declaration does (see
[HUD elements](hud-elements.md)):

```toml
name = "Bar speedometer"
kind = "speed"                 # Edit HUD's Add and Replace group by it
about = "Your speed as a bar, left of the reticle."
feeds = 1                      # the HUD feeds' version it's written for
reads = ["flight"]             # the feeds it gets
news = ["speed"]               # the events that pop it up
anchor = "mc"                  # a screen anchor, not "world"
home = [700, 540]              # its default point on a 1920 x 1080 screen
box = [-60, -190, 60, 190]     # where it draws round that point at size 1
sizedBy = "size"               # or "text": a line of text, sized by its text size
text = true                    # it draws text of its own (optional; describes it)

[[options]]
key = "width"
name = "Width"
type = "number"                # boolean, number, choice or color
min = 8
max = 32
step = 1
default = 18
```

Up to 8 options, each a `boolean`, a `number` (with `min`, `max` and an
optional `step`), a `choice` (with `choices`: strings or numbers, or
`{ value = ..., name = "..." }`) or a `color` ("#rrggbb" or "#rrggbbaa"), with
a `default` it can take (a number's within its range). Edit HUD's inspector
shows the control for each; the element's state holds the value (a colour as a
Color). See `Components/Hud/HudOptions.lua`.

## The code

`element.lua` returns the code that makes one element:

```lua
return {
    new = function()
        local element = { speed = 0 }
        function element:update(feeds, dt)   -- each frame, before it draws (optional)
            if feeds.flight then self.speed = feeds.flight.speed end
        end
        function element:draw(view, p)       -- p: its painter
            local color = self.state.color()
            p.rect(color, -9, -180, 18, 320)
            p.text(string.format("%d m/s", self.speed), 0, 176, 18, color, "center")
        end
        return element
    end,
}
```

- **The painter** (`p`) takes places and sizes in reference pixels round the
  element's home at size 1, as the manifest's `box` has them. It moves them to
  the element's place, scales them by its size and the window, and fades them
  by how much it shows. It has lines, polylines, rects, circles, rings, arcs,
  triangles, text and the HUD's icons; `Components/Hud/HudModKit.lua` lists
  them. Colours are Colors: an option's, one of `Colors` (`hud`, `cyan`,
  `pale`, `white`, `dim`, `warning`, `danger`, `good`, ...) or
  `Color(r, g, b, a)`.
- **The state:** `self.state` holds the element's fields, the options among
  them (`self.state.width()`).
- **The feeds:** only those the manifest `reads`, read-only, with `feeds.time`
  and `feeds:since(event)` for the events the manifest has as `news` (any
  other is `math.huge`: never). See [HUD feeds](hud-feeds.md) for what each
  holds; a feed is missing while nothing gives it (no ship flown), so check
  for one before reading it. `hasNews()`, when an element has it, gives a
  popup news of its own.
- **The globals:** Lua's basics (`pairs`, `type`, `tostring`, `pcall`, ...),
  copies of `math`, `string` and `table`, `Color`, `Colors`, `log(format, ...)`
  and `print`. Nothing else: no files, no `require`, `os`, `io`, `ffi`,
  `debug` or the game's globals. The file is loaded as text, never as compiled
  Lua. See `Components/Hud/HudModSandbox.lua`.

The HUD feeds may change before 1.0. `HudMods.FEEDS_VERSION` (now 1) counts the
changes a mod would notice; an element whose `feeds` is newer than the game's
isn't loaded.

## When it goes wrong

Settings > HUD > Elements lists every element found, with why one can't be
turned on:
- a manifest that's missing something or can't be read says what, and which
  file;
- code that doesn't load says the file and line of its error;
- the first error an element raises while it runs is logged and turns it off,
  with the error on its row.

It stays off until the player presses Reload, which reads the mods folder
again: new mods, and changed or fixed files. A mode keeps the items of a mod's
element that isn't on, without drawing them, so turning it on again shows it
where it was (see [HUD profile](hud-profile.md)).

Which elements are on is kept in `mods.toml` next to user.ini:

```toml
format = "ltr-mods"
version = 1
exampleCopied = true          # the example mod was copied once
on = ["example.bar-speedometer"]
```

A `mods.toml` that can't be read turns every mod off, with a warning in the
log, and is left as it is: fix it and press Reload. Switching a mod on or off
first keeps it as `mods_backup.toml`; one that isn't text is never replaced.

## How it's built

- `Components/Hud/HudMods.lua`: finds the mods' elements, checks their
  manifests, turns them on and off (`setOn`, kept in `mods.toml`) and defines
  them as element types (`HudElement.define`, `undefine`). `generation()`
  moves on each change, for what has to follow.
- `Components/Hud/HudModSandbox.lua`: runs `element.lua` fenced in, and wraps
  its element so each call is caught and the feeds it gets are read-only.
- `Components/Hud/HudModKit.lua`: the painter and the colours.
- `Components/Hud/HudModHost.lua`: the in-flight host, an element for each
  mod's element that's on, kept on the mode in use like the built-ins.
- `Views/MainMenu/SettingsHudElements.lua`: the Elements page and the
  disclaimer.

## Checks

The `HudModsTest` app makes a mods folder next to user.ini with the example and
mods that break on purpose, and checks, without drawing: finding them, the
manifest and load errors with file and line, the fence (no `io`, only the feeds
read, read-only, only the news events' clocks, the first error turning an
element off), options in range, read back and kept in `hud.toml`, adding,
removing and replacing in a mode and in the layout editor (a hidden built-in
back too), items kept while a mod is off, the example copied once into a new
mods folder, and a broken `mods.toml` left alone.

`MenuSmokeTest` opens the Elements page with the example mod and its
disclaimer, adds its element in the layout editor, and draws it in a new game.
