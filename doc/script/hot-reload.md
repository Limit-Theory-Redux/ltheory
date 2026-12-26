# Lua hot reloading

For development: save a script while the game runs, and the running game uses it, with the world as it was. A
running game can also be driven from files, so that a test app or a few lines of Lua run in it without a new start.

Both are off by default, and a normal run loads none of it.

| Environment variable | What it does |
| --- | --- |
| `LTHEORY_RELOAD=1` | Saved scripts go into the running game. |
| `LTHEORY_DEV_DIR=<folder>` | The same, and the game runs the Lua files put into that folder. |

## Editing while the game runs

```sh
LTHEORY_RELOAD=1 ltr
```

Edit any `.lua` file under `script/` and save it. A line in the corner of the window says that it's in. A file with
an error is left out: the code from before keeps running, and a red banner shows the error until the file is saved
without it.

The log says the same, a line per file, for a script to wait for:

```
RELOAD ok file=./script/Shared/Foo.lua functions=1 (Foo.bar) values=1 (Foo.SPEED: 10 -> 25)
RELOAD failed file=./script/Shared/Foo.lua (the old code keeps running) error=...
RELOAD note file=./script/Shared/Foo.lua Foo: its constructor changed; objects that exist keep ...
RELOAD done batch=3 files=1 failed=0 ms=... walk_ms=...
```

A **note** names something in the edit that the running game can't take. Files saved together go in together.

### What takes effect

- Functions and methods, wherever they are held: in a class, as an `EventBus` callback, in a table of handlers, in
  another file's `local`, in a closure made while running (a view's `render`).
- Values that the file sets when it loads: constants, tables, `Config` and `Enums` entries, ruleset files,
  definitions in a registry. Only what the edit changed is written. What the game has changed since (a counter, a
  cache, a setting) stays.
- `local speed = Config.x.speed` at the top of another file, when `Config.x.speed` changes.
- The constructor of a system made when its file loads (`return FooSystem()`): the fields and subscriptions that the
  edit changes. The system keeps its other state.
- A worker's script and the modules it uses, from its next task on.
- New files, when something requires them.
- A HUD element's size, or anything else that its constructor gives it: the element is made again, in its place. Its
  new default place too, unless the player moved it.

### What doesn't

These get a note in the log:

- **Objects that exist** keep the fields their constructor gave them. Their methods are the new ones.
- **A function that made something the game still has** (a component's constructor, one that returns callbacks): what
  it made keeps the values it was made with. Making it again (opening the screen again, `Dev.runApp`) helps.
- **A closure** made while running keeps the old code when the new one needs a variable of its maker that it doesn't
  have. Making the object again (opening the screen again) helps. A HUD element that was made again gets no note.
- **A coroutine** that is under way finishes on the old code.
- **C types** (`ffi.cdef`, `CType.Struct`) can't be declared again.
- **Files that need a restart**: `Main.lua`, `Init.lua`, `Globals.lua`, `Config/Aliases.lua`, `Core/CFFI`,
  `Core/LuaExtensions`, `Class.lua`, `RequireAll.lua`, `Namespace.lua`, `ItemDefs.lua`, `MaterialDefs.lua`, the
  engine's `ffi` scripts and the reloader itself.

These don't, so keep them in mind:

- What was worked out from a value stays: a mesh made from a config entry, entities already made, a component
  whose fields have changed since.
- A value copied at load into another file's table, or by a system in its constructor, is the old one.

## Driving a running game from files

```sh
mkdir -p /tmp/ltr-dev
LTHEORY_DEV_DIR=/tmp/ltr-dev ltr DevIdle
```

`DevIdle` only waits. The game takes each `<name>.lua` in the folder, **deletes it**, runs it and writes
`<name>.out`: what it printed and returned, and a last line `-- ok <seconds> s` or `-- error <seconds> s`. Give it an
empty folder of its own: it refuses one inside the game's folder, and one that has `.lua` files when the game starts
(commands of `ltr_dev.py` don't count). `tools/dev/ltr_dev.py` writes the files and waits for the answers:

```sh
export LTHEORY_DEV_DIR=/tmp/ltr-dev
tools/dev/ltr_dev.py run Core/KindMarkersTest       # a test app: its log, its exit code
tools/dev/ltr_dev.py run Economy/FooTest --timeout 60 --env LTHEORY_FOO=1
tools/dev/ltr_dev.py eval -c 'return Dev.app()'     # Lua in the running game
tools/dev/ltr_dev.py eval probe.lua
tools/dev/ltr_dev.py reload                         # take saved scripts now, and say what came of it
tools/dev/ltr_dev.py screenshot shot.png
tools/dev/ltr_dev.py quit
```

`run` starts the app with **all scripts loaded again**, so nothing of the app before is left in Lua, and edits of any
file but the engine's bindings and the restart list above count. It saves what a start of the process costs: the
window, the renderer and its shaders. An app ends by `Engine:exit` or `Engine:exitWithCode`, by an error, or when its
time is up (exit code 124); the process goes on with `DevIdle`.

A command is a coroutine. It has everything global, and `Dev`:

| | |
| --- | --- |
| `Dev.runApp(name, { env, timeout, wait })` | Runs an app; returns its exit code and the lines it logged. |
| `Dev.stopApp()` | Ends the app. |
| `Dev.app()` | The running app's name, and the app. |
| `Dev.reload()` | Takes saved scripts now; returns what came of it. |
| `Dev.waitFor(check, seconds)` | Waits until `check()` is true, and returns its value. |
| `Dev.frames(n)`, `Dev.wait(seconds)` | Waits. |
| `Dev.screenshot(path)` | Saves the last frame's picture. |
| `Dev.quit(code)` | Ends the process. |

For example, two looks at a running app with an edit between them:

```lua
Dev.runApp("ShipTest", { wait = false })
Dev.wait(2)
Dev.screenshot("/tmp/before.png")
```

The game reads the files of that folder only, on this machine, and opens no port. Whoever can write to the folder can
run code in the game, so keep it a folder of your own.

### What is different from a new process

- The engine goes on: the time, the window, the workers, loaded shaders. An app that tests the start or the end of the
  process needs its own.
- Engine objects of an app before are freed by the collector when nothing holds them.
- Settings and saves are the ones of the process.
- Use a new process for timings, and once more before a merge.

## How it works

`Core/Reload/` has the parts:

1. `SourceRecord` keeps each script's text as it was loaded.
2. `LuaReload` looks at the files, a slice of them each frame, and takes a saved one once it has settled.
3. `HolderWalk` walks the Lua state and finds what holds the file's functions.
4. `Evaluate` runs the file's old text and its new one, both apart from the game: classes, subscriptions, writes to
   other modules and copies of `Config` are caught.
5. `Merge` compares the two with the live objects. What both texts agree on keeps its live state; what they differ on
   takes the new text's. Tables, classes and systems stay the tables they are.
6. `Prototypes` makes the closures that the game has made again from the new text's bytecode, on their own variables.
7. `DevHost` runs the commands and the apps.

A module can keep a function in `LuaReload.listeners`, which is called after each batch: `HudReload` makes HUD elements
again there.

Because both texts are run, code at the top of a file should only define things. A file that starts something in the
engine when it loads does so again on each edit.

`Core/LuaReloadTest` checks the cases above (`LTHEORY_RELOAD=1`), and `tools/dev/ltr_dev.py check` the running of apps.
