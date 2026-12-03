# Saved games: design

How Limit Theory Redux saves and loads a game, why it is built this way, and what is still to come.
The format and the rules for adding components, fields and migrations are in
[`doc/script/savegame.md`](../doc/script/savegame.md).

---

## 1. Decisions

1. **Save what play changed, regenerate the rest.** A save stores the seed, the scenario and New
   Game's settings, and the world is generated again from them on load; ship and station hulls are
   rebuilt from their seeds and designs (archetypes). Only what play changed is read from the file.
   Saves stay small (a few hundred KB for a full star system's economy), and no mesh, body or
   texture format is frozen into them.
2. **One versioning scheme for everything a save holds.** Every saved thing is a *kind* with a
   stable id and an integer schema version: component kinds (`DefenseComponent`), sections
   (`economy.clock`, `history`), archetype recipes (`archetype.spawner.ship`). Data is stored
   self-describing (field names with values), so adding or removing a field needs no migration;
   renaming, retyping or moving one does. Migrations step one version at a time and chain. What a
   load can't take (a kind the game no longer has, one from a newer version, one with a gap in its
   migrations, a damaged section) is skipped and reported, never loaded wrongly, never a crash.
3. **Declared next to the owner.** Each module declares its components' schemas, its sections and
   its archetypes in `Modules/<Module>/Save.lua`. Every component class is either saved or declared
   transient (with the reason), so a new component is a conscious decision, and an audit
   (`SaveSchema.undeclared`) lists the ones nobody decided on.
4. **References by save index or by key, never by id.** Entity ids come from a counter and change on
   every load. A save writes an index for each saved entity (in creation order, so a reloaded world
   numbers its entities the same way) and a stable key for each entity the load makes again itself:
   the generated world ("g<n>" in creation order after `SaveGame.begin`) and what systems rebuild
   from their own sections (ore fields' rocks, "ore:<field>:<rock>"). Keyed entities' components
   are saved too and laid over the rebuilt ones, so a mined-out rock stays mined out.
5. **Determinism as the round-trip test.** Map keys are written in one canonical order, entities in
   creation order and rows in reference order, so a world saves to the same bytes however its tables
   were filled. A world that is saved, loaded and saved again must give the same bytes in every
   section; the tests check exactly that, and a failing section names the first differing path. The
   one allowance: a rigid body's rotation goes through the physics engine's normalization and may
   come back a float's last digit off, so the game test compares that within 1e-6.
6. **Work in flight is not saved; standing state is.** An agent's job, its navigation order, its
   claims on markets, a docking glide, a jump in progress, a mining run's laser are plans against the
   live physics world. On load agents look for work again from what they carry and where they are;
   their kind, standing orders, trips and earnings are kept. This avoids serializing the navigation
   world and the order entities, which would tie saves to the planner's internals.

7. **Every save loads in every later game; a newer save fails cleanly in an older one.** Migrations
   chain one version at a time and are never edited once released. Each section and component kind
   is required or optional: an older game refuses a save whose required parts it can't read, before
   tearing down the running game and with the reasons (`SaveGame.check`), and loads the rest of
   one whose optional parts it can't read, keeping those parts and writing them back with their
   entity references remapped (`SaveOrphans`, `save.remap`), so the newer game finds them intact.
   Content is saved by name, with aliases for renames and reports for what is gone; the header
   names the oldest reader, and each section its compression and encoding, so the format can change.
   Saves from every generation are kept as fixtures and loaded by every test run
   ([`doc/script/savegame.md`](../doc/script/savegame.md#upgrade-rules)).

8. **Neither a save nor a load stops the frames.** The world holds still (`GameState:HoldSim`) while
   a save captures it and while a load builds it, and the work runs as `FrameScheduler` tasks in
   slices of each frame; reading, inflating, compressing and writing run on Rust threads. Lua
   workers don't fit: their Lua states can't reach the registry. The loading screen shows the
   save's galaxy and the load's progress; the HUD shows a save until it is written.

## 2. Rust and Lua

| Rust (`engine/lib/phx/src/system/save/`) | Lua (`script/Core/Save/`, `Modules/*/Save.lua`) |
|---|---|
| The container: header, info, section table, CRC-32s, raw deflate per section | What is saved: schemas, sections, archetypes, keys |
| The value codec (tagged, varints, interned strings, canonical key order) | Field types (entities, items, positions, teams) |
| Walking Lua tables on the Lua stack (raw C API) to encode, building them to decode | Migrations and the load report |
| Compression and writes on a background thread, polled from Lua | Entity recreation and overlay, `afterLoad`, `finish` |
| Atomic writes (`.tmp`, fsync, rename), reading only the head for listings | Slots, autosave, menus |

The `SaveFile` module is registered with mlua rather than generated by `luajit-ffi-gen`: a save is
built from Lua tables, and the FFI can't take a table. Encoding through the raw C API (`lua_next`,
`lua_rawgeti`) holds no mlua references (an earlier version holding `Value`s per element ran out of
mlua's reference stack on the first real save) and costs no interpreter time per value, which
matters with the JIT off on macOS ARM64.

No Lua worker is used: workers have their own Lua states and can't see the registry, so the part
that could move off the main thread is the encoding's output, compression and the write, which Rust
does on a native thread. The main thread's share is collecting the sections from the components and
encoding them.

## 3. Numbers

Measured on an M1 Air (release build, JIT off), while other game runs shared the machine:

| Test | Entities | Save (main thread, then background) | File (raw) | Load |
|---|---|---|---|---|
| `Save/SaveRoundTripTest`, 2,000 synthetic ships | 8,302 | collect 69 ms, encode 10 ms; compress 5 ms, write 9 ms | 0.33 MB (0.81 MB) | 91 ms: read and decode 8 ms, restore 83 ms |
| `Save/GameSaveTest`, Galaxy scenario, seed 7 | 432 | 25 ms in all | 0.10 MB | 49 ms |
| `Save/GameSaveTest`, 1,500 more ships | 6,055 (1,532 ships) | collect 235 ms, encode 46 ms; compress 12 ms, write 8 ms | 0.41 MB | 2.3 to 3.1 s: hull rebuilds 2.1 to 2.9 s, sleeping again 0.2 s, components 0.16 s, decode 29 ms |

Through the frame loop (`Save/GameSaveTest`, asynchronous save and load): a save's longest frame
is 48 ms for the Galaxy game and 204 ms with 1,500 more ships, the rest of the capture spread over
frames and the write in the background. Most of a load is the star system's generation, about 0.6 s of GPU
time per planet or moon surface (35 to 45 s in all), which New Game pays too. Run in a task (a load,
New Game from the menu), each surface is generated a slice of each frame at a time (`TexGenJob`,
`GenUtil.STEP_SECONDS`), so the loading screen keeps drawing.

A load at scale is spent rebuilding hulls (ship mesh, convex decomposition and turrets, from the
generators' caches): about what spawning those ships cost when the game began. The rest of the
load (decoding, migrating and setting 6,000 entities' components) takes a tenth of a second.

Before the save system, `Registry:add` and `remove` cost time in proportion to the store's size (a
counting length metamethod on the dense arrays): building the synthetic world took 2.3 s and
loading it 2.2 s. With the fix, 0.06 s and 0.09 s.

## 4. The strategic AI's runtime endpoints

The strategic-AI plan (signals the live game feeds to the history model, and the model state the AI
keeps) uses the same scheme: each signal and each piece of model state is a kind with an id
(`ai.signals.<name>`, `ai.model.<name>`) and a version, declared where it is defined, as a section
(`SaveGame.section`) or, when it lives on entities, a component schema. Derived state (scores,
caches, aggregates rebuilt from signals) is not saved. Changes go through `SaveMigrations` like any
other kind.

## 5. Not done yet / next

- **Docking in progress.** Ships and the player load undocked beside their port; restoring a docked
  ship needs the docking system's own state saved (its port, the phase, the glide).
- **Scenarios with their own setup** (testbeds) can't be saved: their setup spawns things a load
  would spawn again. A scenario could declare its own archetypes to change that.
- **Weapon state** (capacitor charge, cooldowns, a projectile in flight) is not kept; weapons load
  charged.
- **The player's camera and map state** are not kept.
- **A screenshot in the info block** for the load list.
- **Several star systems.** The game runs one star system at a time; when it runs several (or
  remembers the ones left), each system's state becomes a section of its own, keyed by system id,
  and only the current one's entities are rebuilt.
