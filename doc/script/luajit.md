# Writing Lua the JIT can compile

The game's Lua runs on LuaJIT. Where LuaJIT's trace compiler works, hot code runs compiled; where it can't
compile something, it falls back to its interpreter. This page lists what stops it in this codebase, and how to
find more.

## Where the JIT is on

On every platform. `LTHEORY_JIT=0` turns it off (see `script/Init.lua`), to compare against the interpreter or to
rule out a JIT bug. On macOS on Apple Silicon the JIT needs LuaJIT 210.7.5 or later: older versions put machine code
next to the interpreter, where macOS leaves no free memory, and every trace failed to allocate.

Both modes must work. Write code that's correct interpreted and compiles well.

## Why one bad function matters

LuaJIT compiles *traces*: the path one hot loop or function takes, including the functions it calls. When
recording a trace hits something it can't compile, the trace aborts. After enough aborts at one place LuaJIT
**blacklists** that function. From then on every trace that calls the blacklisted function aborts too.

An abort is also an exception: LuaJIT throws out of the recorder, the way `error` does. On Apple Silicon the system's
unwinder takes hundreds of times longer for that than LuaJIT's own, so `.cargo/config.toml` builds LuaJIT there with
`LUAJIT_UNWIND_INTERNAL`. Without it every abort, and every error a `pcall` catches, costs a noticeable part of a frame,
charged to whatever happened to run. An existing target folder keeps its LuaJIT when the flag changes: run
`cargo clean -p mlua-sys` (with `--release` for a release build) once.

So a small helper that fails to compile can switch off the JIT for everything that calls it. The worst case found
so far was the global `type` (`Core/LuaExtensions/TypeEx.lua`). It called `getmetatable` on every value, and
LuaJIT can't compile `getmetatable` on cdata. Once `type` was blacklisted, every trace through `Registry`,
`Component` and `tostring` aborted. Fixing that one function took the 200-fighter Battle from slower than
interpreted to clearly faster.

Keep the helpers that everything calls trace-friendly: `type`, `tostring`, `Entity:get`, `Registry`, the math
types.

## Patterns to avoid on hot paths

- **`getmetatable(x)` on cdata** (FFI values such as `Vec3f`) doesn't compile ("bad argument type"). Check
  `rawtype(x) == "table"` first.
- **A tail call in a small helper** (`return f(x)`). LuaJIT counts every tail call of a trace, also those to C functions
  and constructors, toward its loop limit (`loopUnroll`, 15) and never starts over within the trace. A dozen vector
  and component helpers in one trace reach it: "loop unroll limit reached". Write `return (f(x))`: with the
  parentheses it is an ordinary call, cut to one value. The generated bindings do so. It matters in helpers that
  everything calls, not everywhere.
- **A small function that ends in a call to C** (`return math.min(a, b)`, `return Color(...)`, an engine method). When
  its caller runs interpreted, LuaJIT starts a trace at the function itself, and the return from the C call is already
  outside it: "leaving loop in root trace", each time, until the function is blacklisted. The parentheses solve this
  too. A tail call to a Lua function is fine.
- **A closure made per call** (`function ... end` inside a hot function, an inline `table.sort` comparator) is
  bytecode `FNEW`, which doesn't compile. Define the function once, at file level.
- **A closure anywhere in a function**, when it uses the function's arguments or locals: every return after them is
  bytecode `UCLO`, which doesn't compile either, even if the closure is never made. Put the rare branch that makes it
  in a function of its own.
- **An iterator made of a closure.** Return a file-level function and a state table for the `for` loop, as
  `Registry:view` does.
- **A table with keys below 1 beside its list** ("mixed sparse/dense table"). Use two tables.
- **A loop that always breaks on its first pass** (`for _ in pairs(t) do found = true break end`) never compiles on
  its own, so the caller's trace keeps aborting ("leaving loop in root trace"). Use `next(t) ~= nil`. The same goes for
  a loop over a table that is mostly empty: ask `next` first.
- **Nested loops of two or three rounds each** (the cells round a point) make a trace for each way through them. One
  loop that counts all the cells makes far fewer.
- **`debug.getinfo`, `ffi.string` and string building** don't compile or are slow. Keep them on rare branches
  (errors, logging).
- **Varargs (`...`)** are partly unsupported (`VARG`). Give hot functions fixed parameters.
- **C functions returning a struct by value** don't compile ("unsupported C function type"). Bindings return copy
  structs through an out parameter: a method returning its own type with `#[bind(out_param = true)]` gets a Lua
  wrapper that allocates the result (`Quat.FromEuler(...)` stays as it is).
- **Engine objects with a finalizer** (`Core.ManagedObject`, `ffi.gc`) made per frame cost a Rust allocation, a
  free, and an entry in LuaJIT's finalizer table each. Small math values belong in copy structs, not boxed objects.

Aborts like "leaving loop in root trace", "inner loop in root trace" and "loop unroll limit reached" are normal
in moderation. LuaJIT then starts its trace at the loop instead. They matter when they repeat at one function
thousands of times.

## Many bodies in one call

A system that asks the same of every body it knows keeps a list of their components, made again only when
`Registry:changesOf` says that one came or went, and reads the bodies together:

```lua
list:reserve(count)                      -- RigidBody.List(), kept by the system
for i = 1, count do list.bodies[i - 1] = members[i].rigidBody:getRigidBody() end
local motions = list:readMotions(count)  -- x, y, z, vx, vy, vz, radius; or readPositions for the places alone
```

Finding the components costs more than the calls it saves, so a list that is made each frame gains little. The
list holds plain pointers: fill it right before each read, and never read it again later. `ContactIndex`,
`GravityWellSystem` and `NavZoneSystem` read this way; `SceneList:addBodies` and `AimField.AimGuns` do the same for
drawing and for guns.

## The few of many

Most of a system's ships are asleep (`presence.md`). A loop that needs only those with a second component takes a kept
list, and one over all of a type that needs little of each takes the components as they are kept:

```lua
local count, ships, drives = Registry:listOf(Constructs.TravelDrive, Constructs.ControlInput)
local defenses, n, byId = Registry:arraysOf(Constructs.Defense)
```

`listOf` makes its list again only when a component of either type came or went, so it pays for types that rarely do;
`RigidBody`, `Transform` and `PointLight` change with every blast. `arraysOf` gives the store itself: gather what the
loop will destroy or remove, and do that after it.

What is worked out from components and remembered (`FactionManager:factionOf`) asks `Registry:changesOf` too. A setter
that changes such a component where it is tells the registry (`Registry:noteChange`), or the old answer stays.

## Finding what doesn't compile

`LTHEORY_JITV=<file>` logs every trace LuaJIT compiles or aborts (`jit.v`). Group the aborts by reason and place:

```bash
grep "^\[TRACE ---" jv.txt | sed -E 's/^\[TRACE --- [^ ]+ -- (.*) at ([^ \]]+)\]$/\1 @ \2/' \
  | sort | uniq -c | sort -rn | head -20
grep "blacklisted at" jv.txt | sed -E 's/.*blacklisted at //' | sort | uniq -c | sort -rn | head
```

The second list names blacklisted functions. Fix those first: they take every trace that calls them down with
them.

A line `[TRACE flush]` means LuaJIT dropped all its code: its memory (`maxMCode` in `Config/JIT.lua`) or its number of
traces (`maxTrace`) was used up, and everything hot compiles again within the next frames. More than one after loading
is a stutter each. A jump drops it on purpose, in the lane (`LimitTheoryRedux:leaveSystem`): compiled code keeps the
functions it was made from alive, and with them what they hold, so a left system's objects would stay with it.

A healthy run compiles traces in the thousands, and no hot helper shows up as blacklisted. Compare the
`LTHEORY_PROFILE_SUBSCRIBERS=1` Lua cost per frame with the JIT on and off; with the JIT on it should be lower.
