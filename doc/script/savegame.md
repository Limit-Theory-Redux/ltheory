# Saved games

A save holds what play changed; everything the game can make again from a few inputs is made again
on load. The world generated from the seed (the galaxy's star system, its bodies) is regenerated; a
ship's hull (mesh, rigid body, render, turrets) is rebuilt from its seed and design; what play
changed on top (the ship's position, hull damage, hold, crew, the economy, the history) is read
from the save and laid over it.

The code:

| Where | What |
|---|---|
| `engine/lib/phx/src/system/save/` | The file container (`container.rs`), the value codec (`codec.rs`), the `SaveFile` Lua module (`lua.rs`, `raw.rs`) |
| `script/Core/Save/` | The game layer: `SaveGame` (save, read, restore, sections, generators), `SaveSchema` (what components save), `SaveTypes` (field types), `SaveMigrations`, `SaveArchetypes`, `SaveKeys`, `EntitySerializer`, `SaveContext` |
| `script/Modules/<Module>/Save.lua` | Each module's declarations: its components' schemas, its sections, its archetypes |
| `script/States/GameSave.lua` | The game's own sections (seed, scenario, galaxy), the player's ship, the save slots on disk |
| `script/States/App/LTheoryRedux.lua` | Save, load, quicksave (F6), quickload (F9), autosave |

Saves are kept in `<user folder>/saves/*.ltrsave`: named saves (`save-<date>`), `quicksave`, and
the rotating `autosave-1..3` (every `Config.game.save.autosaveMinutes` minutes of play, written in
the background).

## How a save is made and loaded

Saving (`SaveGame.save(path, options)`):

1. Every entity is given a reference (`SaveContext`): an index 1..n for the entities the save holds,
   in creation order, or a key for the entities a load makes again itself (`SaveKeys`).
2. `EntitySerializer` writes the entities (their archetypes and recipes) and one section per
   component kind; each module's sections (`SaveGame.section`) write their state.
3. `SaveFile.write` (Rust) encodes each section's Lua data, compresses it, checksums it and writes
   the file atomically (to `<path>.tmp`, flushed, then renamed). With `async`, compression and the
   write run on a background thread; the main thread only collects and encodes.

`EntitySerializer` also writes a part of the world on its own (`save(ctx, registry, part)`): only
the part's entities, with names standing for the few outside it that it refers to, and none of the
generated world's keys. A context whose `byKey` holds those names loads it into another world
(`FarAssets`, the player's ships and stations in the systems they are not in; `LeftWrecks`, the wrecks
there).

Loading is two steps, because the world is regenerated, not read:

1. `SaveGame.read(path)` reads and checks the file, and `SaveGame.check(save)` says whether this game
   can load it at all (see the upgrade rules); a save it can't load is refused before the running
   game is touched. The game reads its `game` and `galaxy` sections,
   begins a world (`SaveGame.begin`), generates it from the seed exactly as a new game does, and
   keys what it generated (`SaveGame.markGenerated`).
2. `SaveGame.restore(save)` migrates every section to the running code's versions, loads the
   sections that come before the entities (`order < 0`: clocks, the history, ore fields that rebuild
   keyed rocks), recreates the saved entities (archetype builds, then components kind by kind), runs
   the components' `afterLoad` and the archetypes' `finish`, then loads the other sections. It
   returns a report of everything it skipped, migrated or dropped, which is logged.

## Saving and loading without stopping the game

Neither a save nor a load stops the frames. Each runs as a task of the game's `FrameScheduler`
(`Shared/Tools/FrameScheduler`), a coroutine that does a slice of work each frame within a budget
(`SaveGame.FRAME_BUDGET_MS`) and yields at its checkpoints (`ctx:step`, `FrameScheduler:checkpoint`)
so the frame is drawn. What needs no Lua state runs on Rust threads.

- **The world holds still** (`GameState:HoldSim`) while a save captures it and while a load builds
  it: the frame's simulation stages (PreSim, Sim, PostSim) are not delivered, input and rendering
  are. A capture spread over frames is then still one moment's world, and nothing simulates a
  half-built one.
- **The scene holds still too** (`GameState:HoldScene`) while a load or a new game builds it: the
  frame's render stages reach only the application (which draws the loading screen) and what runs
  whatever the scene (a subscriber with `runsWithoutScene`, the music), so no scene system (cameras,
  plumes, shields, fires) runs on a scene that has no camera or player yet.
- **Work under way** that a save can't keep half done is waited for: a module names it with
  `SaveGame.before(fn)`, called before the capture (a new station's hull:
  [construction](construction.md)).
- **Saving** (`SaveGame.startSave`, `LimitTheoryRedux:saveGame`): the capture (the components'
  records, the sections) and the encoding of each section to bytes run in slices; then the world
  runs on while a background thread compresses, checksums and writes the file (atomically). The HUD
  says "Saving … please don't close the game" until it is written; quitting meanwhile waits for it.
  `SaveGame.save` (`saveGame` with `now`) saves within one frame instead and holds nothing still, so
  it never pauses, whatever coroutine calls it (`FrameScheduler:atOnce`).
- **Loading** (`LimitTheoryRedux:loadGame`): a background thread reads, checks and inflates the file
  (`SaveFile.readAsync`), its sections decode one at a time, and `SaveGame.check` decides whether it
  loads, all while the running game goes on. Only then does the running game end, the loading
  screen (`UI/HmGui/Pages/LoadingGame`) show, and the world build: the generation, the entities, the
  components, in slices, with the progress and what it does on the screen. Behind it, the save's own
  galaxy turns, drawn as New Game's preview draws it, each system its history left held ringed in
  its faction's colour.
- **Lua workers** (`TaskQueue`) are not used: they run their own Lua states, which can't reach the
  registry the capture reads and the restore writes, and their results would come back through
  payload conversion.

- **The star system's bodies** (`SolarSystemVisualizer:materialize`), most of a load's time, are
  generated a frame's slice at a time: in a task, `GenUtil.ShaderToTexCube` generates a body's
  surface through a `TexGenJob` (`render/gpu/gen.rs`), `GenUtil.STEP_SECONDS` of GPU work a frame,
  and the loading screen counts the bodies as they go. New Game from the menu
  (`LimitTheoryRedux:newGame`) builds its world the same way, behind the same loading screen with
  the new galaxy behind it, and its history's timelapse and [end screen](history.md#the-end-screen).

A step that has no checkpoints of its own runs whole within one frame; give long loops a
`FrameScheduler:checkpoint()` (a no-op outside a task).

## Rules: what to save

- **Save what play changes; rebuild what can be derived.** Meshes, rigid bodies, render handles,
  caches, indexes, navigation plans, effects, and anything on the engine's clock are not saved.
- **Every component class is declared**, in its module's `Save.lua`: either with
  `SaveSchema.component` (it is saved) or with `SaveSchema.transient` (it is not; `entity = true`
  when an entity that has it is not saved at all: projectiles, effects, a hull's turrets, the hull a
  wreck shows). An undeclared component is not saved; `SaveSchema.undeclared(Registry)` lists them
  for audits.
- **An entity is saved** when it has an archetype or a declared component that is not `incidental`
  (a name, a seed, a transform or a parent link alone don't make an entity worth saving), and no
  component that makes it transient.
- **Entities with engine resources have an archetype** (`SaveArchetypes.define`, marked with
  `SaveArchetypes.mark` where the entity is made). Its recipe holds the inputs of the build (seed,
  kind, design, the body's state), never what play changes: that is in the components, which overlay
  what the build made.
- **Entities a load makes again itself are keyed** (`SaveKeys.assign`, or `SaveGame.markGenerated`
  for the generated world). They are not saved, but references to them are written as their key and
  their declared components are laid over them; a keyed entity destroyed in play is destroyed again
  on load.
- **Entity references** are always written through the field types (`entity`, `entityId`,
  `{ list = "entity" }`, `{ idMap = T }`, `{ set = true }`, `SaveTypes.plainWith`) or `ctx:refOf` /
  `ctx:idOf`, never as raw ids: ids change on every load.
- **Item ids** are written as item names (`item`, `{ itemMap = T }`): ids are numbered in
  registration order, which changes as items are added.
- **Map keys** are written in a fixed order (numbers, then strings, then booleans), so a world
  saves to the same bytes however its tables were filled. Data is plain: nil, booleans, numbers,
  strings, and tables of them without cycles. A function, a cdata or a cycle fails the save with the
  path to it (`cannot save a cdata at value.economy.agents`).
- **Times** in a component are on the clock their system keeps, and that clock is saved too
  (`economy.clock`, `factions.clock`). Times on the engine's clock (`Engine:getTime()`) don't survive a
  session; such components are transient, or reset their times in `afterLoad`.
- **Random generators** whose sequence matters are registered with `SaveGame.rng(name, get)`: the
  `rng` section saves their state, and a loaded game draws the same numbers.

## Rules: adding things

### A component

```lua
-- script/Modules/<Module>/Save.lua
SaveSchema.component(Components.Defense, {
    version = 1,
    fields = {
        _currentHealth = "number",
        _maxShield = { type = "number", default = 0 },
        _target = "entity",
    },
})
```

- `fields` names the component's own fields with their types. On load the component comes from
  `create` (by default the class's constructor with no arguments; give one when the constructor needs
  arguments) or is the one its entity's archetype built, and each saved field is set on it.
- Use `save = function(cmp, ctx) return record end` and `load = function(cmp, record, ctx)` instead of
  `fields` when the component's shape is not a set of fields (a table keyed by handles, a cdata
  bitmask).
- `afterLoad = function(cmp, entity, ctx)` runs once every entity and component is in place: reset
  work in flight, rebuild an index.
- `order` sorts the kinds a load sets (lower first): a component that refers to others' data loads
  after it (an inventory after its item stacks).
- `id` keeps the kind id when the class is renamed (it defaults to the class name).

### A field

- **Added:** declare it. Old saves don't have it: it gets its `default`, or keeps what `create` gave
  it. No version bump, no migration.
- **Removed:** take it out of the schema. Old saves' values are dropped and reported. No migration.
- **Renamed, retyped, split, moved, or its meaning changed:** bump the schema's `version` and register
  a migration from the old version.

### A migration

```lua
SaveMigrations.register("DefenseComponent", 1, function(rec, ctx)
    rec._maxArmor, rec._currentArmor, rec._armor = rec._armor, rec._armor, nil -- v1 -> v2: `_armor` split
    return rec
end)
```

- A migration reads the data of version `from` and returns that of `from + 1` (nil drops it). A load
  runs every step from the saved version to the current one; a component record is migrated one
  record at a time, a section as a whole.
- `ctx:warn(...)` adds to the load's report.
- Never edit a migration once released: saves made with it in place exist.
- Add the old shape to a fixture (`res/test/save/`) and a check to `Save/SaveMigrationTest` when the
  migration is not trivial.

### A section

```lua
SaveGame.section {
    id = "economy.clock", version = 1, order = -100,
    save = function(ctx) return { time = Marketplace.time } end,     -- nil leaves it out
    load = function(data, ctx) Marketplace.time = data.time end,
}
```

For a subsystem's state that is not in components. `order` below 0 loads before the entities (what
the entities' data is relative to, or what rebuilds keyed entities), at or above 0 after them.
Section ids starting with `ecs.` belong to the entities.

State kept outside the entities outlives its game: the next one, new or loaded, would find it. Set it
back to what a new game starts with in `SaveGame.onBegin(id, reset)`, which runs whenever a game begins
(`SaveGame.begin`, not a jump to another system). Register it where the state is kept, not in `Save.lua`:
the save declarations are only loaded with the first save or load.

### An archetype

```lua
SaveArchetypes.define("spawner.station", {
    version = 1,
    save = function(entity, ctx) return { kind = ..., seed = ..., body = SavedBody.capture(entity) } end,
    build = function(recipe, ctx) return constructs:createStation(...).root end,
    finish = function(entity, recipe, ctx) ... end, -- optional, after every component is loaded
})
SaveArchetypes.mark(entity, "spawner.station")          -- where the entity is made
```

Recipes are versioned and migrated like components (kind id `archetype.<name>`). A station's recipe
(`spawner.station`) is at version 2: version 2 added `base = { type, hostSeed, archetype, fingerprint }`
for a station built into a rock (`doc/script/asteroid-bases.md`), and its migration from version 1
keeps the recipe as it was, a station that is no base.

What a build needs of the loaded components goes into `finish`: a station's turrets and drones are its
owner's, so they are given to it there (`SpawnerSystem:defendStation`, which a new station gets them from too).

## Upgrade rules

Saves outlive the game that made them. These rules hold for every change, and the tests below hold
the game to them.

### The promises

1. **A save from any earlier release loads in any later one.** Data only ever moves forward through
   migrations, one version at a time (v1 → v2 → … → current), each a small registered step; never a
   rewrite that replaces the old shape in one go, and never an edit to a released step.
2. **A save a game can't fully read is refused cleanly, or loaded without what it can't read, never
   loaded wrongly.** Every section and component kind is either *required* (a game that can't read it
   refuses the whole save, before the running game is torn down, and says why) or *optional* (a game
   that can't read it skips it, reports it and loads the rest). Nothing a game
   does not understand is ever loaded as if it did, and a save is never written over in place: a
   save is written to `<path>.tmp` and renamed when complete.
3. **Content names are forever.** Items, recipes, ship kinds and station kinds are saved by name; a
   renamed one gets an alias, a removed one is reported where a save names it, a name is never
   reused for different content.
4. **The format can change.** The header says which reader versions can read the file, and every
   section says how it is compressed and how its value is encoded, so either can change for new
   saves while old saves keep loading.

### What a game does with a save it doesn't fully know

| In the save | Required | Optional |
|---|---|---|
| A section or component kind this game doesn't have | refused | skipped, reported |
| A kind saved by a newer schema version | refused | skipped, reported |
| A kind whose migrations have a gap | refused | skipped, reported |
| A section that is damaged (checksum, decode), or compressed or encoded in a way this game doesn't know | refused | skipped, reported |
| An archetype this game doesn't have, or at a version it can't migrate | the save is refused, with the reason | |
| A ship or station kind gone since | — | the entity is dropped, reported |
| An item, recipe or kind name gone since | — | the data naming it is dropped, reported |
| A container this reader is too old for (the header's oldest reader is newer than it) | the file is refused, with the reason | |
| A mod the save was made with and that is not here | — | its kinds (optional) are skipped, reported |

What a game skips is not written back by its next save: until there is a released game whose saves
a newer one must hand back intact, a save holds only what the game that wrote it knows.

Which to choose:

- **Required** is the default for a section (`SaveGame.section`): a subsystem's state that the game
  can't do without (the game section, the galaxy, the history, the spawner's books, clocks).
  Declare `optional = true` for state the game is right without (books, statistics, caches worth
  keeping, a mod's state).
- **Optional** is the default for a component kind (`SaveSchema.component`): an entity without it is
  still a consistent entity. Declare `required = true` for a component the entity is wrong without.
- A mod's kinds are always optional, and their ids start with `mod.<mod id>.`.

### Changing what a kind stores

- **Add a field:** declare it with its default. No version bump.
- **Remove a field:** delete it from the schema. No version bump; old values are dropped, reported.
- **Rename, retype, split, merge, move a field, or change what it means:** bump the kind's version
  and register a migration from the old version (`SaveMigrations.register(kind, from, fn)`).
- **Rename a kind** (a component class or a section): there is no support for it yet. Keep its id (a
  component schema's `id` field keeps it when the class is renamed). A migration between kinds, or
  one that reads another section, is added when the first real one needs it.
- **Remove a kind:** delete its declaration. Its data in old saves is skipped and reported. Never
  reuse its id.
- **Make an optional kind required, or the other way:** a new version of the kind, with a migration
  (even an identity one), so that older games see the change for what it is.

### Changing content

- **Rename an item, recipe, ship kind, station kind or asteroid base type (`baseType`):** add
  `SaveContent.alias(kind, old, new)` next to its definition, and keep it forever.
- **Remove one:** nothing to do; saves that name it report it and drop what needed it. Never give
  the name to something else.
- **Add a mod:** `SaveContent.registerMod(id, version)`; the save's content manifest (the optional
  `content` section) records it, and a load reports mods and content added or gone since.

### Changing the format

- **The value encoding or the compression:** add a new encoding or compression id (section flags,
  bits 0..8), write new saves with it, and keep reading the old ids forever. A reader that meets an
  id it doesn't know treats the section as unreadable (refused if required).
- **The container (header, table):** bump `FORMAT_VERSION`. If readers of the previous version can
  still read the new files (the change only adds what they pass over), keep the header's oldest
  reader at the previous version; otherwise set it to the new one, and older games refuse the files
  with "made by a newer game".

### Fixtures: every old save stays tested

`res/test/save/` keeps saves made by earlier generations of the save system and its schemas. They
are never rewritten or deleted:

- `cargo test` reads every fixture with today's reader: the container, every checksum, every
  section's value (`every_fixture_save_still_reads`).
- `Save/SaveFixturesTest` loads every game fixture (`game-*.ltrsave`) through the game's own load
  path and plays it on; `Save/SaveMigrationTest` loads the schema fixture (`migration-v1`).

Add a fixture whenever a release changes what saves hold (a new kind version, a new format): a game
save with `LTHEORY_SAVE_FIXTURE=game-<name> ltr Save/GameSaveTest`, and a line in
`res/test/save/README.md` saying what made it.

## Format

All integers are little-endian. A file is:

```text
offset 0    header        64 bytes
offset 64   info          info_size bytes: one codec value (a map), not compressed
            section table table_size bytes
            section data  each section's stored bytes, at the offsets the table gives
```

Header:

| Offset | Size | Field |
|---|---|---|
| 0 | 8 | magic `LTRSAVE\x1a` |
| 8 | 2 | container format version (1) |
| 10 | 2 | header size (64) |
| 12 | 4 | flags (0) |
| 16 | 8 | the game's seed (u64) |
| 24 | 8 | creation time, Unix milliseconds (i64) |
| 32 | 4 | info size |
| 36 | 4 | info CRC-32 |
| 40 | 4 | section count |
| 44 | 4 | table size |
| 48 | 4 | table CRC-32 |
| 52 | 2 | the oldest container format version that can read the file (0 in files from before the field: the format version itself) |
| 54 | 6 | reserved (0) |
| 60 | 4 | header CRC-32 of bytes 0..60 |

The info block holds what a list of saves shows: `game`, `version` (the scripts' game version),
`build` (the engine's), `name`, `scenario`, `system`, `playTime`, `credits`, `sections`. A list reads
the header and the info block only (`SaveFile.readHead`).

A section table entry:

| Size | Field |
|---|---|
| 2 | id length n |
| n | id (UTF-8): `game`, `galaxy`, `history`, `rng`, `ecs.entities`, `ecs.c.<kind>`, ... |
| 4 | the section's schema version |
| 4 | flags: bits 0..4, compression (0 none, 1 raw deflate); bits 4..8, value encoding (0 the tagged codec below); bit 8, required (a reader that can't read the section must refuse the save) |
| 8 | offset of the stored bytes from the start of the file |
| 8 | stored size |
| 8 | raw size (after inflating) |
| 4 | CRC-32 of the stored bytes |
| 4 | CRC-32 of the raw bytes |

Each section's raw bytes are one codec value. The codec is tagged:

| Tag | Value | Followed by |
|---|---|---|
| 0x00 | nil | |
| 0x01 / 0x02 | false / true | |
| 0x03 | integer | zigzag LEB128 varint (integers exact in an f64, not -0) |
| 0x04 | number | 8-byte f64 |
| 0x05 | string | varint length, bytes; strings up to 128 bytes are numbered in order of first appearance |
| 0x06 | string reference | varint number of an earlier string |
| 0x07 | array | varint count n, n values (Lua keys 1..n) |
| 0x08 | map | varint count n, n key-value pairs, keys in canonical order |

Decoders refuse nesting deeper than 128, counts larger than the bytes left, unknown tags, references
to strings not yet seen, nil or NaN keys, and trailing bytes.

The ECS sections:

- `ecs.entities`: `{ count, archetypes = { [index] = name }, recipes = { [index] = recipe },
  archetypeVersions = { name = version }, keyed = { names = { key = name }, destroyed = { key } } }`
- `ecs.c.<kind>` (version: the kind's schema version): `{ count, refs = { ref, ... }, columns = {
  field = { value, ... } } }`: row i is the component of the entity `refs[i]`, its fields in the
  columns. A reference is an index (a saved entity) or a key (a keyed entity).

- `content`: the content and mods the save was made with (item, recipe, ship and station kind names).

See the upgrade rules above for how each of these changes.

## Tests

The `cargo test` entries run with the engine's tests (and so in CI). The `Save/*` entries are game
states that need a window: nothing automated runs them, so run them (`ltr Save/<name>`) after
changing a schema, a migration, an archetype or the serializer.

- `cargo test -p phx --lib save`: the codec, the container (round trip, a damaged section fails
  alone, truncation at every length, header damage, a lying size), and the Lua module (round trip,
  determinism, large tables, errors with paths, async writes).
- `Save/SaveRoundTripTest`: a large synthetic world (`LTHEORY_SAVE_SHIPS`, 2000 ships by default)
  saved, loaded into a fresh registry and saved again: every section the same bytes; references,
  archetypes, keyed overlays, destroyed keyed entities and generators checked; damaged files.
- `Save/SaveMigrationTest`: the fixture `res/test/save/migration-v1.ltrsave`, made under older
  schemas, loaded into today's.
- `Save/SaveCompatibilityTest`: a save that needs what this game lacks is refused before anything
  changes; a newer game's optional data is skipped and reported, and this game's next save leaves it
  out; renamed and removed content; the module designs of one game after another.
- `Save/SaveFixturesTest`: every game fixture in `res/test/save/` loaded through the game and run.
- `Save/AsteroidBaseSaveTest`: asteroid bases spawned into the real game, saved and loaded through its
  own path: a base keeps its type, its rock, its ports and its place; a version 1 station recipe loads
  as a station that is no base; no field rock within a base's clearance; a ship in a cave loads
  outside the rock; a den located only within its stealth's share of a station's range; then its
  collision's contact cost, its frame time with traffic, and its death as a dark hulk.
- `Save/FittingSaveTest`: ships' modules and the game's module designs through a save, older saves, and
  modules that can't come back ([Ship modules](fitting.md#a-ships-modules-in-a-save)).
- `Save/GameSaveTest`: the real game (the Galaxy scenario with its history and economy) saved and
  loaded through its own path; every section the same after the load (the same bytes, but for
  rigid bodies' rotations, which the physics engine normalizes and may give back a float's last digit
  off); the loaded game runs on. `LTHEORY_SAVE_SHIPS=1500` runs it with 1,500 more ships.
- `tools/savegame/savedump.py <file>` prints a save's header, info, sections and checksums, or one
  section as JSON (`--section ecs.entities`), reading the format independently of the engine.
