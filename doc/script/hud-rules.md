# HUD rules

The HUD rules switch the HUD's modes (see [HUD profile](hud-profile.md)) by
themselves: while docking the HUD goes to Docking, under fire to Combat, with
the travel drive at work to Travel, and back to Roaming when nothing is going
on. They read the [HUD feeds](hud-feeds.md), live in `hud.toml` with the
rest of the profile, and are edited in Settings > HUD > Switching.

```toml
auto = true
pickHolds = "situation"
otherwise = "roaming"

[[conditions]]
name = "under_fire"
label = "under fire"
expr = "since(hit) < 8s or locked_on or since(fire) < 8s"

[[conditions]]
name = "travelling"
label = "travelling"
expr = "drive.state in [charging, active, decelerating]"

[[conditions]]
name = "docking"
label = "docking"
expr = "dock.state != none"

[[rules]]
when = "docking"
mode = "docking"
hold = 0

[[rules]]
when = "under_fire"
mode = "combat"
hold = 0

[[rules]]
when = "travelling"
mode = "travel"
hold = 0
```

- **Rules** are tried from the top. The first that holds picks its `mode`;
  when none does, `otherwise`. A rule's `hold` (seconds, 0 to 60) keeps its
  mode that long after the rule stops holding, so the HUD doesn't flicker
  between modes.
- **Conditions** are named rules that other rules (and conditions) use by
  their `name`, a lowercase word that isn't already a word of the rules,
  something they read, a state's value or an event. The rules list in
  Settings shows the `label` (at most 40 bytes).
- **Limits:** at most 7 rules and 8 conditions, what Settings has room for;
  a file with more keeps the first ones, with a warning. A rule is at most
  400 characters.
- **`auto`** turns the rules on and off. With it off, or without a rule, the
  mode stays as the player picks it.
- **`pickHolds`**: how long a mode picked on the quick switcher holds while
  the rules are on. `"situation"`: until the rules would pick another mode
  than they did when it was picked. `"auto"`: until the player picks Auto.

The Limited preset has the three conditions and rules above; Off and Full have
one mode and no rules. A file without `conditions` or `rules` gets its
preset's. Scanning has no rule: it's picked by hand.

## The language

`script/UI/HmGui/Components/Hud/HudRules.lua` reads and checks rules.

```text
since(hit) < 8s or locked_on
drive.state in [charging, active, decelerating]
target.kind == station and target.distance < 10km
ship.hull < 30% and not autopilot.on
```

- **Words:** `and`, `or`, `not` (in that order of binding, loosest first),
  brackets, `true`, `false`.
- **Comparisons:** `==`, `!=`, `<`, `<=`, `>`, `>=`. A state (like
  `drive.state`) is only `==` or `!=` one of its values; `x in [a, b]` is one
  of several.
- **Numbers** can carry a unit: `%`, `s`, `ms`, `m`, `km`, `m/s`, `km/s`. A
  number in the wrong unit for what it's compared with is an error.
- **What rules read:** your ship (`ship.hull`, `ship.shield`), flight
  (`speed`, `camera`), navigation (`drive.state`, `drive.charge`,
  `autopilot.on`, `autopilot.eta`, `zone`, `dock.state`), the sensor
  (`target.*`, `contacts.*`, `scanning`, `heard_within`), your weapons
  (`weapons.firing`, `weapons.capacitor`) and `locked_on`, which holds while a
  guided missile that still steers closes in on your ship. `HudRules.VARS`
  lists them with their units and values; Settings shows the same list.
- **Events:** `since(name)` is the seconds since a HUD feeds event (`hit`,
  `drive`, `zone`, `target`, `mode`...; `HudRules.EVENTS`). A rule that reads
  `since(mode)` gets a warning: the rules' own switches set it, so such a rule
  can keep switching modes by itself.
- **No value:** without a target or a sensor, the sensor's variables have no
  value; without a capacitor, `weapons.capacitor` has none. A comparison with
  no value is false, and as a yes or no it counts as no. An event that never
  happened is infinitely long ago.
- **Not in the game yet:** the events `lock` and `scanned` never happen. A
  rule that reads them gets a
  warning, not an error, so the defaults can name them now.

`HudRules.compile(text, conditions)` gives the errors and warnings in plain
words, with a "Did you mean ...?" for a misspelt name or value. A rule in
`hud.toml` that doesn't read is kept, with a warning, and never holds until
it's fixed. A condition can't use itself, directly or through others.

The docking rule comes first and reads the docking, not the sensor: from the
moment the docking takes the controls until the ship is clear of the port
again and the player flies it, `dock.state` is `approaching`, `entering`,
`docked` or `leaving`, and the HUD shows Docking, under fire or not.

## At work

`script/UI/HmGui/Components/Hud/HudModeRules.lua` runs the rules every frame
in flight and puts the mode they pick in use. Its switches don't write
`hud.toml`, now or at a later save: the rules pick again when the game
starts. Each change of the
mode in use notes the feeds' `mode` event.

On the [quick switcher](hud-profile.md#the-quick-switcher), while the rules
are on, **Auto** is the wheel's first slot. Its hint says what the rules pick
right now; picking it hands the mode back to them. A bright line marks Auto
while the rules are in control, and a dotted one the mode in use. A mode
picked by hand holds as `pickHolds` says; tapping X still goes back to the
mode before.

## Settings > HUD > Switching

- **Switch modes by itself:** `auto`.
- **Rules:** a row per rule, the rule in words ("When under fire") and the
  mode it shows, with buttons to edit, move up or down, and remove it; the help
  at the right shows it in full. The words dim while the rules are off. Under
  them, **Add a rule**, then **Otherwise** (with the rules off: **Start in**,
  the mode in use).
- **Conditions:** a row per condition, its label and its rule.
- **Your pick holds:** `pickHolds`.

Editing opens a dialog (`script/UI/HmGui/Views/MainMenu/HudRuleDialog.lua`).
The rule shows twice, kept in step: as rows of choices (a thing to test, how,
and a value), for a rule that is a chain of up to four simple tests joined
by one word, and as text, for any rule. Under the text it says whether the rule reads, its
errors and warnings and, in a game, whether it holds right now. A rule has
the mode it shows and its hold; a condition has its name and label. Renaming
a condition renames it in the rules that use it (the name as a whole word,
not inside quotes or as part of a path), and a condition in use can't be
deleted. OK refuses a rule that doesn't read or is too long. At the right,
the list of what rules can read: click a name to add it to the text.

## Checks

The `HudRulesTest` app checks the language (rules that read, errors and
warnings, units, conditions that use themselves), answers for states built by
hand, running a list of rules with hold, the state built from HUD feeds, rules
as rows and in words, the presets' rules, checking a profile's rules, the
rules at work on a scratch profile (switching, picks by hand, Auto, off,
edited rules), the quick switcher's Auto slot, and the Settings dialog (OK,
Delete, renaming a condition). The `MenuSmokeTest` app opens the Switching page
and both dialogs.
