# Writing Lua the JIT can compile

The game's Lua runs on LuaJIT. Where LuaJIT's trace compiler works, hot code runs compiled; where it can't
compile something, it falls back to its interpreter. This page lists what stops it in this codebase, and how to
find more.

## Where the JIT is on

On every platform. `MERIDIAN_JIT=0` turns it off (see `script/Init.lua`), to compare against the interpreter or to
rule out a JIT bug. On macOS on Apple Silicon the JIT needs LuaJIT 210.7.5 or later: older versions put machine code
next to the interpreter, where macOS leaves no free memory, and every trace failed to allocate.

Both modes must work. Write code that's correct interpreted and compiles well.

## Why one bad function matters

LuaJIT compiles *traces*: the path one hot loop or function takes, including the functions it calls. When
recording a trace hits something it can't compile, the trace aborts. After enough aborts at one place LuaJIT
**blacklists** that function. From then on every trace that calls the blacklisted function aborts too.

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
- **A closure made per call** (`function ... end` inside a hot function, an inline `table.sort` comparator) is
  bytecode `FNEW`, which doesn't compile. Define the function once, at file level.
- **A loop that always breaks on its first pass** (`for _ in pairs(t) do found = true break end`) never compiles on
  its own, so the caller's trace keeps aborting ("leaving loop in root trace"). Use `next(t) ~= nil`.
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

## Finding what doesn't compile

`LTHEORY_JITV=<file>` logs every trace LuaJIT compiles or aborts (`jit.v`). Group the aborts by reason and place:

```bash
grep "^\[TRACE ---" jv.txt | sed -E 's/^\[TRACE --- [^ ]+ -- (.*) at ([^ \]]+)\]$/\1 @ \2/' \
  | sort | uniq -c | sort -rn | head -20
grep "blacklisted at" jv.txt | sed -E 's/.*blacklisted at //' | sort | uniq -c | sort -rn | head
```

The second list names blacklisted functions. Fix those first: they take every trace that calls them down with
them.

A healthy run compiles traces in the thousands, and no hot helper shows up as blacklisted. To compare
per-frame Lua cost with the JIT on versus off (`MERIDIAN_JIT=0` in `script/Init.lua`), inspect the
built-in per-subscriber event profiler scopes (`Lua.<Subscriber>.<Event>` in
`engine/lib/phx/script/ffi_ext/EventBus.lua`, shown in the render info overlay / `Shared.Tools.LuaTimers`
and in profiler traces via F10 or `/profile.json`) alongside `LTHEORY_JITV=<file>` (`script/Main.lua`);
with the JIT on, the per-frame Lua cost should be lower.
