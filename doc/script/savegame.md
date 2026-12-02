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

Loading is two steps, because the world is regenerated, not read:

1. `SaveGame.read(path)` reads and checks the file. The game reads its `game` and `galaxy` sections,
   begins a world (`SaveGame.begin`), generates it from the seed exactly as a new game does, and
   keys what it generated (`SaveGame.markGenerated`).
2. `SaveGame.restore(save)` migrates every section to the running code's versions, loads the
   sections that come before the entities (`order < 0`: clocks, the history, ore fields that rebuild
   keyed rocks), recreates the saved entities (archetype builds, then components kind by kind), runs
   the components' `afterLoad` and the archetypes' `finish`, then loads the other sections. It
   returns a report of everything it skipped, migrated or dropped, which is logged.

## Rules: what to save

- **Save what play changes; rebuild what can be derived.** Meshes, rigid bodies, render handles,
  caches, indexes, navigation plans, effects, and anything on the engine's clock are not saved.
- **Every component class is declared**, in its module's `Save.lua`: either with
  `SaveSchema.component` (it is saved) or with `SaveSchema.transient` (it is not; `entity = true`
  when an entity that has it is not saved at all: projectiles, effects, a hull's turrets). An
  undeclared component is not saved; `SaveSchema.undeclared(Registry)` lists them for audits.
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
    rec._currentShield, rec.shield = rec.shield, nil -- v1 -> v2: `shield` renamed
    return rec
end)
SaveMigrations.rename("OldKindId", "NewKindId")       -- a component class or section renamed
```

- A migration reads the data of version `from` and returns that of `from + 1` (nil drops it). A load
  runs every step from the saved version to the current one; a component record is migrated one
  record at a time, a section as a whole.
- `ctx:section(id)` gives another section's data (migrated first) for a migration that moves data
  between kinds; `ctx:warn(...)` adds to the load's report.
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

Recipes are versioned and migrated like components (kind id `archetype.<name>`).

## What happens to what a save does not know

- A section or component kind the game no longer has: skipped and reported.
- A kind saved by a newer schema version than the game's: skipped and reported (a newer game's save
  loads as far as this game understands it).
- A kind whose migrations have a gap: skipped and reported.
- A section whose checksum fails or that doesn't decode: skipped and reported; the rest loads.
- A file whose header, info block or section table is broken, that is truncated before its table,
  or that a newer container format wrote: not loaded, with the reason.
- A keyed entity the rebuilt world doesn't have (the generator changed): references to it are lost,
  reported; names that differ are reported too.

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
| 52 | 8 | reserved (0) |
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
| 4 | flags: bit 0, the stored bytes are raw deflate |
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

A change to the container or the codec bumps the container format version (`FORMAT_VERSION` in
`container.rs`); a newer one is refused. The data's shapes are versioned per section and per
component kind, as above.

## Tests

- `cargo test -p phx --lib save`: the codec, the container (round trip, a damaged section fails
  alone, truncation at every length, header damage, a lying size), and the Lua module (round trip,
  determinism, large tables, errors with paths, async writes).
- `Save/SaveRoundTripTest`: a large synthetic world (`LTHEORY_SAVE_SHIPS`, 2000 ships by default)
  saved, loaded into a fresh registry and saved again: every section the same bytes; references,
  archetypes, keyed overlays, destroyed keyed entities and generators checked; damaged files.
- `Save/SaveMigrationTest`: the fixture `res/test/save/migration-v1.ltrsave`, made under older
  schemas, loaded into today's (`LTHEORY_SAVE_WRITE_FIXTURE=1` writes it again).
- `Save/GameSaveTest`: the real game (the Galaxy scenario with its history and economy) saved and
  loaded through its own path; every section the same after the load (the same bytes, but for
  rigid bodies' rotations, which the physics engine normalizes and may give back a float's last digit
  off); the loaded game runs on. `LTHEORY_SAVE_SHIPS=1500` runs it with 1,500 more ships.
- `tools/savegame/savedump.py <file>` prints a save's header, info, sections and checksums, or one
  section as JSON (`--section ecs.entities`), reading the format independently of the engine.
