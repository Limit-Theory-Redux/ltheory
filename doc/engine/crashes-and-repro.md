# Crashes, logs and reproducing a run

## Crash reports

A crash writes one report a run to `crash/crash-YYYYmmdd-HHMMSS.txt` (next to
`log/`; the time is UTC, as in the report and the log lines), and the console
says where. It holds:

- the build (version, git, build time) and the OS;
- the error;
- **Repro**: a command that starts the same game again, e.g.
  `LTR_AUTOSTART=1 LTR_SEED=9115519868236009547 LTR_SCENARIO=Sandbox ./target/debug/meridian`;
- facts the game set about the run (`seed`, `scenario`, `game` new or loaded,
  the `system` after a jump, the loading stage being `building`);
- **In progress**: breadcrumbs, outermost first (what was being made when it
  failed, e.g. `ship physics: type 2, hull 3, seed 123...`);
- the Lua traceback;
- for an engine panic, its message and the engine's own backtrace frames (std,
  core and the panic machinery left out). A build without symbols (release)
  leaves the backtrace out: its frames only carry the names of nearby exported
  functions;
- the last 300 log lines, without colour codes.

From Lua: `Core.FFI.Engine.SetCrashFact(key, value)` ("" removes it), and
`Repro.during(what, fn)` (`Shared/Tools/Repro.lua`) for a breadcrumb around a
call. A breadcrumb is popped when the call returns; one whose call raised an
error that something caught stays until the next pop.

## Crash upload

On the next launch after a crash, `engine/lib/phx/src/crash_upload.rs` uploads
pending `crash/crash-*.txt` files on a background thread (up to 10 reports per
launch, oldest first, scrubbed of home directories and usernames, and truncated
at 200 KB) unless the player turns off **Settings > Interface > Send Crash
Reports**.

- The engine starts the upload before any script runs, so a game that dies
  while starting up still sends its reports. It reads the setting itself, from
  `sendCrashReports` in the `[privacy]` section of `user.ini`. Headless runs
  send nothing.
- A game that ends while the upload is still going (for example one that dies
  while starting up) waits up to 10 s for it at exit. Whatever has not been sent
  by then goes on the next launch.
- One info log line says what happened, e.g. `Crash upload: sending 2 report(s) in the background`, then `Crash upload: 2 sent, 0 refused,
  0 left for the next launch`, `Crash upload: no reports waiting` or `Crash
  upload: turned off in settings, nothing sent`.

- Sent reports (HTTP 2xx) move to `crash/sent/`.
- Refused reports (HTTP 400, 401, or 413) move to `crash/rejected/`.
- Transient failures (offline, relay down, rate limited) leave the file in
  `crash/` to retry on the next launch.
- `crash/`, `crash/sent/` and `crash/rejected/` each keep their newest 50
  reports; older ones are deleted at launch and when a report is written, with
  uploads on or off.

The relay endpoint and bearer key come from `MERIDIAN_CRASH_URL` and `MERIDIAN_CRASH_KEY`
at runtime, falling back to the same environment variables at build time (baked
into release builds). When neither is set, nothing is uploaded. See
`tools/crash-relay/README.md` for relay setup, API details, and issue grouping.

## Engine errors

A panic in engine code no longer calls into Lua from the panic hook (the VM
may be part-way through the FFI call that panicked). The hook logs it and
records it for the report; the panic unwinds to that FFI function's wrapper
(`luajit-ffi-gen`, `internal::ffi_panicked`), which then calls the game's
`HandleEngineError` — the Lua traceback, the crash report — and ends the run.
The game does not carry on after one: an FFI function that panicked has no
value to return (a `Box`, a reference), so carrying on is not sound in
general. Places that can recover do so where the panic happens
(`catch_panic_quietly`, e.g. a failed convex decomposition becomes a convex
hull). A panic on another thread (render, audio, workers) is reported from the
hook itself.

## Reproducing a run

| Variable | |
|---|---|
| `LTR_AUTOSTART=1` | straight into a game, past the menu |
| `LTR_SCENARIO=<id>` | its scenario, `Sandbox` or `Custom` (default: the Sandbox). A testbed's repro runs its launch state instead (`... ./meridian Testbeds/WeaponSystem`) |
| `LTR_SEED=<decimal>` | its seed, the full 64 bits (`tonumber` would round past 2^53) |
| `LTR_PROBE=<file.lua>` | the file returns `function(game, dt)`, run each sim frame: a test or diagnosis script's look at the game (`Engine:exit()` ends the run) |
| `LTR_PLANET_TYPE=<type>` | the Planet Showcase's planet type (an `Enums.Gen.PlanetTypes` value, e.g. `Rocky`), for looking at or capturing one type |
| `LTR_PLANET_RES=<pixels>` | the face size of the Planet Showcase's planet, moon and sky maps (e.g. `256`): small ones generate fast on a software renderer |

## Headless

`meridian --headless [--frames N]` runs the game with no window and no GPU:
the renderer drops every draw (shaders are still reflected on the CPU, so
scripts' uniform blocks work), there is no audio device needed, and frames
run back to back. With `LTR_AUTOSTART`/`LTR_SEED`/`LTR_PROBE` it reaches a
game in seconds, where a software-rendered window (Xvfb + lavapipe) takes
minutes. `--frames N` stops after N frames; `Engine:isHeadless()` tells a
script.

## Logs

- The log is written to `log/` by default (`--log-dir ""` for none), as well
  as the console.
- `log/` and `crash/` are in the working directory. The macOS app keeps them
  with its settings and saves instead, in
  `~/Library/Application Support/Meridian.Meridian/`: writing inside the app
  would break its signature.
- Colour codes only go to a terminal (not with `--no-color`, `NO_COLOR` set,
  or output piped to a file).
- A message repeated more than 5 times in 10 s is held back, and a line says
  how many times it came (numbers in it don't make it a new message).
