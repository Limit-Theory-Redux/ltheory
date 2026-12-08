# Debugging and verification tooling that already exists

An index of the tools this repository ships for finding out what the engine and the game are
actually doing: render validation, deterministic frame capture, the 216 `LTHEORY_*` environment
switches, the Lua test states, the save inspector, the Lua-kernel test harness, logging and the
profilers. Nearly all of it works and nearly none of it is discoverable — nothing links to it from
the root `README.md` or from `doc/README.md`.

Written 2026-12-08 against `upstream/main` at **`b3f77cb20`** (merge of #523). Companion docs:
`verification-gaps.md` (what CI covers and what it doesn't — not repeated here) and
[`tools/render_validation/README.md`](../tools/render_validation/README.md), which is the
authoritative reference for the render-validation scripts and is deliberately **not** duplicated
below.

**Method.** Every invocation and every `file:line` below was verified by reading the code that
consumes it — the flag parser, the `os.getenv` call, the `std::env::var` call — at `b3f77cb20`.
The game was **not run**: this was produced under a no-execution constraint, so nothing here
reports an observed frame, image or exit status except where it says *measured*. The only
executable used was `luajit`. §11 lists what that leaves unverified.

---

## 0. Thirty-second index

| I want to… | Do this |
|---|---|
| Run one game/test state | `./bin/ltr <StateName>` from the repo root (§1) |
| Make a GPU validation error fail the run | `LTHEORY_WGPU_FATAL=1` (§4) — the single most useful variable for QA |
| Capture a deterministic frame | `LTHEORY_CAPTURE=/abs/path/out.png` (§3) — it is a **path**, not a flag |
| Check a render change didn't move pixels | `python tools/render_validation/compare.py wgpu` (§2) |
| Compare against an earlier build, not the committed baseline | `compare.py wgpu --reference <dir>` (§2) |
| Run the whole render suite | `python tools/render_validation/run_all.py wgpu` (§2) |
| Run a state unattended, windowed but not stealing focus | `LTHEORY_BACKGROUND=1` (§4) |
| A/B a render feature on and off | `LTHEORY_NO_FOG=1`, `LTHEORY_NO_AO=1`, … (§4) |
| See where Lua time goes | `LTHEORY_JIT_PROFILE=prof.txt` (§7) |
| See where GPU time goes | `LTHEORY_GPU_LOG=5` (§7), or Ctrl+Shift+F3 in-game |
| Inspect a save file | `python3 tools/savegame/savedump.py <file.ltrsave>` (§6) |
| Unit-test Lua **without** the engine | the `nav` kernel harness (§8) — the only way |
| Syntax-check all Lua without a GPU | `luajit -bl <file> /dev/null` (§9) |
| Run engine tests that need a GPU adapter | `cargo test -p phx wgpu -- --ignored --test-threads=1` (§9) |
| Turn up log detail | `RUST_LOG=trace` (§7) |

---

## 1. Running a state

`ltr`'s positional argument is the **app name**; `--entry-point` defaults to `./script/Main.lua`
(`engine/bin/ltr/src/main.rs:45-69`). Both of these are the same run, and the short form is the
one to use:

```sh
./bin/ltr MenuSmokeTest                        # macOS/Linux
./bin/ltr -e ./script/Main.lua MenuSmokeTest    # what the validation scripts spell out
bin/ltr.exe MenuSmokeTest                       # Windows
```

`Main.lua:112-115` rewrites `/` to `.` and then tries `States.App.<name>` before
`States.App.Tests.<name>` — which is why `./bin/ltr Rendering/Downsample`,
`./bin/ltr Testbeds/WeaponSystem` and `./bin/ltr Map/MapCaptureTest` all work. With no argument
the state is `LTheoryRedux`, the game (`Main.lua:29`). **Run from the repository root**:
`package.path` and every asset path in `Main.lua` are relative.

### Where the binary is

`build.sh` wipes and repopulates `bin/` at the end of every build, copying `ltr` plus the `phx`
dynamic library out of `target/release` (or `target/debug` with `--debug`):

| Platform | `bin/` contents |
|---|---|
| macOS | `ltr`, `libphx.dylib` (+ `Limit Theory Redux.app` with `--bundle`) |
| Linux | `ltr`, `libphx.so` |
| Windows | `ltr.exe`, `phx.dll` |

**Trap:** the render-validation scripts do *not* use `bin/`. `launch.exe()`
(`tools/render_validation/launch.py:23-37`) defaults to `<CARGO_TARGET_DIR|target>/debug/ltr`.
It now prints `render_validation: running <path>` on stderr, and warns
`… is newer than the debug build used here; set LTHEORY_EXE to measure it` when a fresher release
build sits beside the debug one — so timings taken from a debug build are at least announced.
Override with `LTHEORY_EXE=/abs/path/to/bin/ltr`.

### Flags

| Flag | Meaning |
|---|---|
| `-e, --entry-point <lua>` | entry script, default `./script/Main.lua` |
| `-c, --console-log` | console logging, default **on** |
| `-n, --no-color` | drop ANSI colour |
| `-l, --log-dir <dir>` | also write a daily rolling log file, prefix `ltr` |
| `--present-mode vsync\|no-vsync` | force the swap interval, overriding `Window:setPresentMode` — for A/B'ing benchmarks without editing scripts |
| `--stats-server <port>` | **only exists in a build with `--features stats-server`** (§7) |

### Exit codes

`engine/bin/ltr/README.md` §"Exit code", confirmed against the code:

| Code | Cause |
|---|---|
| `0` | window closed, or `Application:quit()` / `Engine:exit()` |
| `n` | `Application:quit(n)` / `Engine:exitWithCode(n)`; the first non-zero request wins |
| `1` | a Lua error reached `Core.Call` — including an unknown app name |

`Core.Call` (`script/Init.lua:202`) wraps the callback in `xpcall` and on failure calls
`Engine:exitWithCode(Core.ExitCode.Failure)`. The engine then runs no more frames but still calls
the app's exit handler and shuts down normally, so **the log file keeps its tail**. An engine-side
panic exits `1` immediately with no orderly shutdown — so a truncated log distinguishes the two.
`Core.ExitCode = { Success = 0, Failure = 1 }` (`script/Init.lua:197`).

> **`Log.Error` is an assertion, not a log level.** `script/Core/Util/Log.lua:29-37` logs the
> message and then calls `error(...)` at `:36`. A single `Log.Error` anywhere in a run therefore
> propagates to `Core.Call` and ends the process with exit code 1. `Log.Warn` does not.

---

## 2. Render validation (`tools/render_validation/`)

Read [`tools/render_validation/README.md`](../tools/render_validation/README.md) first — it
documents the scripts, the baseline provenance, the per-scene capture variants and the hot-reload
probe properly. Below is only the shape of the directory and the parts that are easy to get wrong.

Every script sets `LTHEORY_WGPU_FATAL=1` for you (`launch.py:40-45`), takes a backend argument that
must be `wgpu` (it labels artifacts; anything else is rejected rather than silently mislabelled),
writes logs under `target/render_validation/`, and starts `ltr` in its own process group so a
timeout kills the whole tree on every platform (`launch.py:48-72`).

| Script | What it does |
|---|---|
| `run_all.py <backend>` | the 13 `*_supervisor.py` + `capture.py` + `compare.py`, one summary line, exit 0 only if all pass. **Does not** include `auto_exposure_test.py` or `hot_reload_probe.py` |
| `capture.py` | deterministic scene screenshots (§3) |
| `compare.py` | pixel diff of captures against a reference |
| `launch.py` | shared library, not a runnable |
| `indexed_*_supervisor.py` (10) | launch one `script/States/App/Rendering/Indexed*` scene, parse its `[…Probe]` pixel-readback line out of the log and assert on the values: batching, blending, clipping, cull winding, depth, geometry, material blocks, MRT, post-process, textures |
| `downsample_supervisor.py` | `Rendering/Downsample`: linear vs nearest vs upscaled centre samples |
| `ui_composite_supervisor.py` | `Rendering/UiComposite`: the pixel inside and outside the composited rect |
| `gradient_supervisor.py` | `Rendering/Gradient` — **asserts nothing.** It forwards the run's exit code and prints the last 80 log lines (`gradient_supervisor.py` tail). With `GRADIENT_STATS=1` it adds `--stats-server 8777`, which needs the cargo feature (§7) |
| `auto_exposure_test.py` | the `AutoExposure` scene vs `baseline/auto_exposure.json` |
| `hot_reload_probe.py` | edits `res/shader/fragment/material/planet.glsl` under a running `PlanetScene` and checks four captures against each other (~2 min); restores the shader even on failure |

`indexed_geometry_supervisor.py` takes an optional second argument, the stage name (default
`baseline`), passed through as `INDEXED_GEOMETRY_STAGE` and used in the log filename. Five scenes
under `States/App/Rendering/` have no supervisor: `Clear`, `ProbePaths`, `ProbeRead`, `Upscale`,
`ViewportScissor` — they are launchable by hand like any other state.

### Supervisor exit codes

Uniform across the probe supervisors (read from each file's tail):

| Code | Meaning |
|---|---|
| `0` | probe line found and every acceptance predicate held |
| `2` | the run exited non-zero, the probe line is missing, or (most supervisors) the log contains `ERROR`/`panic` |
| `3` | the probe line parsed but a value is out of range — the interesting failure |
| `124` | timeout; the process group was killed |

Per-scene timeouts default to 20 s, each with its own override:
`INDEXED_MRT_TIMEOUT_SECONDS`, `DOWNSAMPLE_TIMEOUT_SECONDS`, `UI_COMPOSITE_TIMEOUT_SECONDS`, …
`capture.py` uses `CAPTURE_TIMEOUT_SECONDS`, default 300.

### `compare.py`: thresholds, and `baseline/` vs `--reference`

```sh
python tools/render_validation/compare.py wgpu [scene...] \
    [--max-rmse 2.0] [--pixel-threshold 8] [--max-bad-pct 1.0] [--reference <dir>]
```

Defaults confirmed at `compare.py:61-66`: `--max-rmse 2.0`, `--pixel-threshold 8`,
`--max-bad-pct 1.0`, `--reference` = `tools/render_validation/baseline`. Per image it reports RMSE
(0–255 over RGB), max absolute channel diff, and the share of pixels whose worst channel exceeds
`--pixel-threshold`; it exits 1 if RMSE or bad-pixel share is over budget, or an image is missing
or a different size. Heatmaps land in
`target/render_validation/captures/<backend>/diff/<scene>.png`. Needs Pillow.

**When `--reference` is the right comparison.** The committed `baseline/` is a *cross-machine*
reference, and most of it was recorded on Windows with the former OpenGL backend (the README lists
the five scenes re-recorded under wgpu on an RTX 3070). Captures legitimately differ by driver, GPU
and platform, so on a different machine a baseline diff tells you about your driver, not about your
change.

- **`baseline/`** — "does this scene still look like the reference picture?", on a machine whose
  baselines were recorded, or when a gross diff is the signal you want.
- **`--reference <ref>/captures/wgpu`** — "did *my change* move any pixel?", which is the usual
  review question. Build the pre-change commit in a separate worktree, run `capture.py` there with
  its own `LTHEORY_VALIDATION_ARTIFACT_DIR`, then compare. Both sides then share one driver, one
  GPU and one platform, so a non-zero RMSE is attributable to the diff.

`capture.py --baseline [scene...]` re-blesses `baseline/` from the current wgpu captures; with
scene names it blesses only those and their `_f<n>` frames.

---

## 3. Deterministic frame capture

The capture path is `script/States/Application.lua:32-45` (the documenting comment), `:187-193`
(the reads) and `:437-537` (the tick and the save). Under `LTHEORY_CAPTURE` the engine switches to
a fixed 60 Hz delta time (`engine/lib/phx/src/engine/event_bus/frame_timer.rs:9`) and a fixed
window size, saves the backbuffer after frame N, logs a `CAPTURE …` stats line and quits.

> **`LTHEORY_CAPTURE` is a path, not a boolean.** `self.capturePath = os.getenv('LTHEORY_CAPTURE')`
> (`Application.lua:187`) is handed unchanged to `tex:save(path)` (`:531`). `LTHEORY_CAPTURE=1`
> therefore turns capture mode on *and* writes a file named `1` in the working directory. Capture
> mode is "the variable is set at all"; the value is where the PNG goes.

| Variable | Effect | Read at |
|---|---|---|
| `LTHEORY_CAPTURE=<out.png>` | enable capture mode; save path | `Application.lua:187` |
| `LTHEORY_CAPTURE_FRAME=<n>` | frame to capture, default `120` | `:189` |
| `LTHEORY_CAPTURE_EXTRA_FRAMES=a,b,…` | also save `<out>_f<a>.png`, … in the same run | `:192` |
| `LTHEORY_CAPTURE_SIZE=<w>x<h>` | window size, default `1280x720`; re-requested until frame 10 because a size set before the OS window exists can be lost | `:43`, `:439-445` |
| `LTHEORY_CAPTURE_GC_FRAME=<g>` | full Lua GC (twice, so finalizers run) at frame `g` | `:190`, `:472-476` |
| `LTHEORY_CAPTURE_SEED=<n>` | scene/menu seed | `LTheoryRedux.lua:246,273`, `Tests/PlanetScene.lua:47` |
| `LTHEORY_CAPTURE_VIEW=<v>` | main-menu view (`LTheoryRedux.lua:229`); in `PlanetScene` the same name instead carries `yaw;pitch;dist` (`PlanetScene.lua:56`) |  |
| `LTHEORY_CAPTURE_SUN=1` | `PlanetScene`: yaw measured from the sun | `PlanetScene.lua:54` |
| `LTHEORY_CAPTURE_RING=1` | `PlanetScene`: force a planet ring | `PlanetScene.lua:55` |

**All of the `LTHEORY_CAPTURE_*` scene options are read only when `LTHEORY_CAPTURE` is also set** —
each site is an `os.getenv('LTHEORY_CAPTURE') and os.getenv('LTHEORY_CAPTURE_…')` conjunction. Set
them alone and nothing happens.

Log lines to grep for afterwards: `CAPTURE frame=… fps=… draw_calls=… bound=producer|consumer …`
(`Application.lua:510`, the line `capture.py` parses into the `.json`), `CAPTURE_CULL` (`:535`,
submitted/culled/visible per saved frame), `CAPTURE_GC` (`:476`), `CAPTURE_SIZE:` (`:443`, the
window never reached the requested size) and `CAPTURE_SKIPPED` (`:523`) — the last meaning the
window was minimised, so nothing was saved and the runner reports a missing image rather than
diffing a 1×1.

`bound=producer` means the render thread was idle ≥15% of the frame, i.e. Lua/main thread is the
bottleneck; `consumer` means the renderer is.

Interactive screenshots are separate and **no longer land in the working directory**: F12 writes
`<player data dir>/screenshots/YYYY-MM-DD NN.png` (`script/Render/ScreenCap.lua:3-5`, 24), where
the data dir is `Directory.GetPrefPath('LimitTheoryRedux', 'LimitTheoryRedux')` —
`directories::ProjectDirs::data_dir()` in `engine/lib/phx/src/system/directory.rs:64-72`, chosen
because the game's own folder may be read-only. The exact path is printed as
`Screenshot saved to <…>`.

---

## 4. `LTHEORY_*` environment variables

**Measured** at `b3f77cb20`:

```sh
git grep -ohE 'LTHEORY_[A-Z_]+' -- script engine | sort -u | wc -l    # 216
```

| Measure | Count |
|---|---|
| Distinct names appearing in `script/` + `engine/` | **216** |
| Of those, read through a direct `os.getenv` / `std::env::var(_os)` | 213 |
| …plus one read through a helper (`LTHEORY_ASTEROID_ROCK` via `envPair`, `Testbeds/AsteroidGallery.lua:75,342`) | 214 |
| Named only in a comment, with **no reader anywhere**: `LTHEORY_GL_CHECK` | 1 |
| Not a variable at all — the glob `LTHEORY_NO_*` written in a comment (`RenderCoreSystem.lua:98`) | 1 |
| Also mentioned somewhere in `doc/` | 83 |
| Read by code but mentioned nowhere in `doc/` | 133 |
| Mentioned in `doc/` with no reader in code | 3 |

**How to discover the rest.** Two routes, both greps:

```sh
grep -rn 'LTHEORY_' doc/                                  # 26 doc files, 83 of the names
git grep -l 'LTHEORY_' -- script/States/App/Tests         # the testbeds that define the other 133
```

Almost every variable is read in the one scenario or tool that uses it, and that file's header
comment documents it with a ready-to-paste command line — so the reliable move is to read the top
of the state you are about to run. `doc/script/` has grown real pages for whole families
(`space-lighting.md`, `map.md`, `savegame.md`, `galaxy.md`, `asteroids.md`, `asteroid-debris.md`,
`battle-ai.md`, `cameras.md`, `economy-model.md`, `economy-sim.md`, `formations.md`, `history.md`,
`nebula-clouds.md`, `presence.md`, `ring-dust-shafts.md`, `ship-generators.md`, `star-shadows.md`,
`travel-and-weather.md`, `weapons.md`, `docked-screens.md`, `nav/navigation-sandbox.md`).

### Scenario-parameter families (not listed individually)

Sizes, seeds, hours, camera angles and CSV output paths for one testbed each. Counts of distinct
names per prefix, measured:

`GALAXY` 18 · `JUMP` 13 · `GALLERY` 13 · `DEBRIS` 13 · `ECONOMY` 12 · `ASTEROID` 12 ·
`ARSENAL` 12 · `CHRONICLE` 10 · `BATTLE` 10 · `MODEL` 8 · `FOG` 8 · `TIMELAPSE` 6 · `SAVE` 6 ·
`FORMATION` 6 · `BENCH` 5 · `TRACE` 4 · `NEWGAME` 3 · `WARP` 2 · `ORDERS` 2 · `MAP` 2 · `GAS` 2 ·
`DESTRUCTION` 2 · `CINEMATIC` 2, plus singletons (`BELT_WORKERS`, `DOCKED_SHOTS`,
`EFFECT_QUALITY`, `EXPLOSION_LOOP`, `GENESIS_YEARS`, `NAV_UPDATE_PERIOD_S`, `PLAYER_SHOT`,
`PROJECTILE_DEBUG`, `SHEATH_STYLE`, `STEER_TABLE`, `TEARDOWN_FRAMES`, `TEXGEN_SIZE`,
`THINK_INLINE`).

### The ones that matter for debugging and QA

| Variable | What it actually does | Read at |
|---|---|---|
| `LTHEORY_WGPU_FATAL=1` | the first wgpu validation/device error **panics** instead of being logged and swallowed. Any non-empty value other than `0` counts. Every validation script sets it | `command_executor_wgpu.rs:218`; `launch.py:40-45` |
| `LTHEORY_WGPU_DIAG=<list>` | comma-separated switches: `wait` (block until every submission finished), `framewait` (block each frame at `SwapBuffers`), `passsubmit` (submit at the end of every render pass), `nobgcache` (new bind group per resolve, no content cache), `check` (before every scene-mesh draw that binds a material block, copy the view/draw/material blocks and the mesh vertices on the GPU and compare them with the bytes the CPU uploaded; a difference logs `CHECK MISMATCH`). For differences that come and go between runs | `command_executor_wgpu/diag.rs:5-54` |
| `LTHEORY_WGPU_DUMP=<frame>` | dump the first colour attachment and the depth attachment of **every pass** of that frame, raw, as `f<frame>_<n>_<label>_<w>x<h>_<format>.raw`. Two dumps of the same frame from different runs localise the first pass whose output differs | `diag.rs:16-18,47` |
| `LTHEORY_WGPU_DUMP_DIR=<dir>` | where those land; default `.` | `diag.rs:338` |
| `LTHEORY_BACKGROUND` (set at all) | "a run nobody watches": the window opens **without taking focus or coming to the front**, and the engine never asks for focus — the cursor is only grabbed, hidden or moved while focused. It does **not** mean headless; a window is still created. In the game state it also takes the `LTHEORY_MUTE` branch below | `engine/engine.rs:60-64`, `:38-40`; `LTheoryRedux.lua:190` |
| `LTHEORY_MUTE` (set at all) | more than muting. In `LTheoryRedux` it sets `self.testRun = true` and zeroes the volumes — and `testRun` is what suppresses `InitFiles:writeUserInits()` at shutdown (`LTheoryRedux.lua:1802`), so **the run does not overwrite the player's `user.ini`**. Only this state honours it | `LTheoryRedux.lua:190-191,1802` |
| `LTHEORY_NO_FOG`, `LTHEORY_NO_AO`, `LTHEORY_NO_GODRAYS`, `LTHEORY_NO_CLOUDS`, `LTHEORY_NO_SHADOWS` | turn one space-lighting effect off for a run without editing `Config/Render/SpaceLightConfig.lua` — built for A/B captures. **Checked as `os.getenv(…) == nil`**, so *any* value disables the effect, `0` included | `Modules/Rendering/Systems/RenderCoreSystem.lua:99-103`; documented in `doc/script/space-lighting.md:6-8` |
| `LTHEORY_NO_WEATHER` | same shape: disables the weather system | `Modules/Weather/Systems/WeatherSystem.lua:41` |
| `LTHEORY_NO_DORMANCY` | same shape: disables ship dormancy | `Modules/Presence/Systems/DormantShipSystem.lua:61`; `doc/script/presence.md:139` |
| `LTHEORY_GPU_TIMING=0` | turns GPU timestamp queries **off** (on by default where the device supports them). Anything other than the literal `0` leaves them on | `render/thread/gpu_timing.rs:226` |
| `LTHEORY_GPU_LOG=<seconds>` | every N seconds log a `GpuTimingLog:` line — ms a frame, busy ms, and the 8 heaviest passes. Must be `> 0`; logs "no GPU timings" once if timing is unavailable | `Shared/Tools/GpuTimingLog.lua:12-13` |
| `LTHEORY_OVERLAY=1` | force the render-info overlay visible **including in capture mode**, where it is otherwise hidden so captures stay comparable. Exactly `'1'` | `Shared/Tools/RenderInfoOverlay.lua:48`; gate at `Application.lua:418-424` |
| `LTHEORY_JIT_PROFILE=<file>` | LuaJIT's sampling profiler (`jit.p`); report written when the app quits | `Application.lua:77-86` |
| `LTHEORY_JIT_PROFILE_FROM=<n>` | start only from frame `n` (default 0) — skips load and warm-up | `Application.lua:84` |
| `LTHEORY_JIT_PROFILE_MODE=<opts>` | `jit.p` option string, default `Fm1` (functions with module, ≥1% shown) | `Application.lua:85` |
| `LTHEORY_PROFILE_SUBSCRIBERS` (set at all) | time every event subscriber (each system's PreSim/Sim/PostSim/render handler) and log the costliest 22 every 5 s, in ms/frame, with a total. Intended pairing: `Testbeds/EconomyGame` with `LTHEORY_ECONOMY_SHIPS` | `Shared/Tools/SubscriberProfile.lua:1-11` |
| `LTHEORY_PHOTO=<frame>[:<actions>]` | `Cameras/PhotoCaptureTest`: open photo mode at that game frame, then run comma-separated actions one per frame — a `PhotoModeSystem:act` name (`Grade`, `Letterbox`, `DepthOfField`, `HiResShot`, …) or one of the test's own (`FocusCenter`, `ZoomIn`/`ZoomOut`, `Orbit:<yaw>;<pitch>;<dolly>`, `Stats`, `~<n>` to wait n frames). Also starts the default scenario at once | `Tests/Cameras/PhotoCaptureTest.lua:5-18,34` |
| `LTHEORY_CINEMATIC_GAME=<frame>` / `LTHEORY_CINEMATIC=1` | start the cinematic camera at a game frame / film the main menu's attract mode under `LTHEORY_CAPTURE`. `Testbeds/Battle` also reads `LTHEORY_CINEMATIC`, there as exactly `"1"` | `PhotoCaptureTest.lua:37,46`; `Testbeds/Battle.lua:152` |
| `LTHEORY_MAP="<frame>:<actions>;…"` | `Map/MapCaptureTest`: scripted in-game-map views, frames counted from the game's first input, e.g. `"20:open,galaxy,mode=2;80:flat=1;140:mode=4"`. The map steps its clock by 1/60 s a frame there, so fades and flights land on the same frames at any frame rate | `Tests/Map/MapCaptureTest.lua:7-9,43` |
| `LTHEORY_MAP_STATS=<n>` | every n frames, log the map's CPU time per frame and the renderer's | `MapCaptureTest.lua:10,21` |
| `LTHEORY_SAVE_*` | the save tests' knobs — `SEED`, `YEARS`, `SHIPS`, `FRAMES`, `FIXTURE`, `WRITE_FIXTURE` (§6) | `Tests/Save/*.lua` headers |
| `LTHEORY_VALIDATION_ARTIFACT_DIR` | where validation scripts write logs and captures; default `target/render_validation`. Essential for the two-worktree `--reference` comparison (§2) | every `*_supervisor.py`, `capture.py`, `compare.py` |
| `LTHEORY_EXE` | the `ltr` binary the validation scripts launch | `launch.py:23-37` |

Non-`LTHEORY_` variables in the same role: `RUST_LOG` (§7), `WGPU_BACKEND`
(`vulkan`/`metal`/`dx12`, overrides the platform's native API — `window/wgpu_render.rs`),
`CARGO_TARGET_DIR`, `GRADIENT_STATS`, `INDEXED_GEOMETRY_STAGE` and the per-supervisor
`*_TIMEOUT_SECONDS`.

### Names that look real and are not

- **`LTHEORY_GL_CHECK`** — referenced only in a comment (`Tests/TexKinds.lua:5`) and in
  `doc/engine/render-api-v2.md:1343`. `git grep GL_CHECK` finds **no reader** in `script/` or
  `engine/`; it belonged to the removed OpenGL backend. It is nonetheless one of the 216 names the
  census command returns, which is worth knowing about the census command.
- **`LTHEORY_WGPU`**, **`LTHEORY_RT_PROF`**, **`LTHEORY_AUTOEXPOSE`** — the exact set of names that
  appear under `doc/` and nowhere in the code (`render-api-v2.md`, `wgpu-migration-gaps.md`,
  `parallel-recording.md`). Migration-era switches; nothing reads them now.

---

## 5. The test states (`script/States/App/Tests/`)

**Measured** at `b3f77cb20`:

| Count | What |
|---|---|
| 147 | `.lua` files under `script/States/App/Tests/` |
| 173 | `.lua` files under `script/States/App/` in total |
| 68 | call `self:quit` |
| 43 | reference `Core.ExitCode` |
| **42** | reference `Core.ExitCode.Failure` — i.e. can fail rather than merely finish |

```sh
grep -rl 'ExitCode.Failure' script/States/App/Tests | sort   # the 42
```

A state that never passes an argument to `self:quit()` always exits `0` — those are demos, not
tests. But `Core.Call` means **a crash fails the run too** (§1), so even a demo state is a smoke
test for "does this path still execute", and any `Log.Error` on the way is an assertion.

### General-purpose smoke tests

| State | What it exercises |
|---|---|
| `MenuSmokeTest` | boots the real game, opens every menu screen and Settings tab, starts a new game with its HUD, the pause menu, Controls and game-over, then starts **and regenerates** every scenario in `Config/Scenarios`. Prints `MenuSmokeTest: passed`; the last `MenuSmokeTest: checking` line names the screen that threw. Uses its own settings folder, so it never touches the player's `user.ini` |
| `Core/NewGameTest` | starts a new game exactly as the main menu's New Game does (`GameState.startGame` → `newGame` as a task behind the loading screen) and checks no frame of world generation takes long, the loading screen counts the bodies, and the game comes up with its system, ship and stations. `LTHEORY_NEWGAME_SEED` (7), `LTHEORY_NEWGAME_FRAMES` (120), `LTHEORY_NEWGAME_TIMELAPSE=1` |
| `Core/SceneTeardownTest` | runs the Galaxy scenario, returns to the main menu, and checks the teardown left **nothing** — no entity made during the game still in the registry, nothing for `sweepGame`'s last sweep; lists offenders by component. `LTHEORY_TEARDOWN_FRAMES` (600). The leak test |
| `Economy/EconomyDemoTest` | the whole economy demo: docking, trade runs, markets, production cycles, and credit conservation across escrow |
| `Navigation/DemoTest` | the navigation demo: orders begin and finish, bodies reached, maps draw, and a global rule that no bounding spheres touch |
| `NavigationSandbox` | every nav scenario in turn (`NavigationSandbox/<Name>` for one); fails on a collision, a deadlock or a ship that misses its deadline. Explicitly "runs … with nobody at the window" |
| `Save/GameSaveTest` | saves a running game and loads it back through the game's own path, then checks re-saving gives the same bytes in every section (§6) |
| `SensorSetupsTest` | sensor configurations |
| `Testbeds/*` | `DockedScreens`, `PlayerDocking`, `PlayerFleet`, `PlayerSecurity`, `WeaponSystem`, `EconomyGame`, `EconomyCentury`, `Battle`, `JumpDrive`, `FogScenes`, `AsteroidGallery`, … Each header carries its own `LTHEORY_BACKGROUND=1 ./bin/ltr <state>` line and its own variables |

Narrower failing tests cluster by area, and are the right targets after touching one:
`Core/` (entity handles, kind markers), `Save/` (five, §6), `Physics/` (queries, gravity wells,
belt and rock flight), `Navigation/` (approach, estimates, events, orders, rate classes, zone
components, cost profiles), `Constructs/` (flight control, autopilot, drive turning, steering
feel), `Gen/` (rule conditions, texgen jobs), `Spatial/OrbitTest`, `Cameras/ChaseCameraTest`,
`History/NameCultureTest`, `UI/` (screen projection, component state), `Weather/WeatherTest`.

### Every one of them needs a GPU and a window

Only two headers say so (`MenuSmokeTest.lua:26`, `SensorSetupsTest.lua:24`), but it is a property
of the engine, not of those two tests: `Engine::new` creates a window unconditionally before a
surface-backed renderer. `LTHEORY_BACKGROUND` makes a run unobtrusive — no focus steal — but not
headless. `verification-gaps.md` §2 has the detail on why a headless mode is a refactor rather
than a flag; don't plan a CI job around one.

---

## 6. Saves: the inspector, the fixtures and the five tests

A self-contained verification story that nothing links to.

**`tools/savegame/savedump.py`** prints what a save holds — header, info block, section table — and
**checks every checksum on the way**; `--section <id>` dumps one section as JSON. It implements
the format in `doc/script/savegame.md` *independently of the engine's reader*
(`engine/lib/phx/src/system/save/`), so a disagreement between the two is itself the finding.
Pure Python 3, no GPU, 153 lines.

```sh
python3 tools/savegame/savedump.py <file.ltrsave>
python3 tools/savegame/savedump.py <file.ltrsave> --section ecs.entities
```

**The fixtures** are in `res/test/save/` (`README.md`, `migration-v1.ltrsave`,
`game-format1-galaxy.ltrsave`) — one per generation of the save system. Its README is explicit that
they are never rewritten: a change that breaks one breaks the promise that every earlier save loads
in every later game. They are checked from both sides:

| Check | Where | Needs a GPU? |
|---|---|---|
| `every_fixture_save_still_reads` | `engine/lib/phx/src/system/save/container.rs:693`, a plain `#[test]` — container, checksums and every section's value | **No** — CI runs it |
| `Save/SaveMigrationTest` | `migration-v1.ltrsave`: a component two schema versions behind migrated step by step, a field added since taking its default, one removed and reported, unknown kinds and migration gaps skipped. `LTHEORY_SAVE_WRITE_FIXTURE=1` rewrites the fixture | Yes |
| `Save/SaveFixturesTest` | every `game-*.ltrsave` through the game's own load path, then runs on; `LTHEORY_SAVE_FRAMES` (300) | Yes |
| `Save/GameSaveTest` | round-trip of a real running game, re-save byte-compared section by section, with a tolerance only for rigid-body rotations (normalised to floats by the physics engine). `LTHEORY_SAVE_SEED` (7), `_YEARS` (300), `_SHIPS` (0), `_FIXTURE` | Yes |
| `Save/SaveRoundTripTest` | a large synthetic world (`LTHEORY_SAVE_SHIPS`, 2000) saved, reloaded into a fresh registry, re-saved byte-identical; entity references, archetype rebuild, generated-world overlay, RNG continuation — **and damaged files**: a flipped byte, a truncation, a non-save | Yes |
| `Save/SaveCompatibilityTest` | forward and backward: a save needing what this build lacks is refused by `SaveGame.check` *before anything changes*; a newer build's optional data is skipped and reported; renamed content loads through its alias | Yes |

Interactive: **F6** quicksave, **F9** quickload (`GeneralActions.lua`, wired at
`LTheoryRedux.lua:1519-1520`).

---

## 7. Logging, profiling and live inspection

### Logging

| Layer | API |
|---|---|
| Lua | `Log.Trace/Debug/Info/Warn/Error(fmt, …)` — `script/Core/Util/Log.lua`. Prefixes every message with `[lua] `, so `grep '\[lua\]'` cleanly splits game from engine. **`Log.Error` raises** (§1) |
| Rust | `tracing`: `trace!/debug!/info!/warn!/error!`, re-exported from `engine/lib/phx/src/logging.rs` |
| Bridge | `Logger.Trace/…/Error` (`engine/lib/phx/src/system/logger.rs`) |

`RUST_LOG` selects the filter in standard `tracing` syntax, including per-target forms
(`RUST_LOG=info,phx::render=trace`). With `RUST_LOG` unset the default is
**`debug,symphonia=error,naga=warn`** (`logging.rs:44-45`) — the code comment beside it says
`info`, but the string is `debug`.

`--log-dir <dir>` adds a daily rolling file with the prefix `ltr`, written through a non-blocking
appender with ANSI colour stripped (`logging.rs:51-58`), so the file is greppable even when the
console is coloured. Console output drops the timestamp and target. Because a Lua failure shuts
down in order (§1), the file log of a failed test run is complete through the error and its
traceback; a truncated one means an engine panic.

### In-game keys

`script/States/ApplicationBindings.lua` and `script/Input/ActionBindings/GeneralActions.lua`,
handled in `Application.lua:268-275`, `:412-424`, `:561-583`:

| Key | Effect |
|---|---|
| **F10** | toggle the frame profiler (`Profiler.Enable/Disable`), applied at a main-thread safe point |
| **Ctrl+Shift+F3** | render-info overlay (either Ctrl, either Shift) |
| **F12** | screenshot → player data dir (§3) |
| **K** | `GameState.debug.metricsEnabled` · **U** physics wireframes |
| **F11** | fullscreen · **P** pause · **Alt+Q** / **Ctrl+W** quit |
| **F5** reload shaders · **F6** quicksave · **F9** quickload | wired in `LTheoryRedux` only (`LTheoryRedux.lua:1519-1520,1592`), not in other states |

Shader hot reload runs regardless of the key: `ShaderHotReload:init/update`
(`script/Render/ShaderHotReload.lua`) watches shader files via the Rust `ShaderWatcher` and reloads
affected shaders plus every live `Material` that draws with them. Compile failures surface in the
`ShaderErrorOverlay` banner (dismiss with Esc or a click), not only in the log.

### Scoped profiler

`Profiler.Begin(name)` / `End()` / `SetValue(name, int)` / `LoopMarker()` / `Backtrace()` /
`IsEnabled()` / `RequestToggle()` / `PendingToggle()`
(`engine/lib/phx/script/meta/Profiler.lua`). `Application` already brackets its stages and calls
`LoopMarker()` once a frame (`Application.lua:434`) — without that marker every scope's total stays
0, so a hand-rolled profiling loop needs it too.

Lua-side helpers: `Shared/Tools/QuickProfiler.lua` (named start/stop timer, optional moving
average, constructed disabled so leaving one in costs nothing), `Shared/Tools/SubscriberProfile.lua`
(§4), `Shared/Tools/FrameScheduler.lua` (budgeted work-spreading across frames; its `budgetMs` is
the one place to tune main-thread catch-up cost).

### JIT profile

```sh
LTHEORY_JIT_PROFILE=prof.txt LTHEORY_JIT_PROFILE_FROM=600 ./bin/ltr Benchmark
```

`jit.p` starts at the given frame and stops in `Application:quit` (`Application.lua:69-74`) — so a
run killed with SIGKILL, including a validation timeout, produces nothing.

### Stats server (`doc/STAT_SERVER.md`)

Not in a default build. `stats-server` is an opt-in cargo feature of both `ltr` and `phx`
(`engine/lib/phx/Cargo.toml`: `default = []`), and the `--stats-server` CLI flag is itself
`#[cfg(feature = "stats-server")]` (`main.rs:61`) — so in a stock build the flag does not exist and
the argument is rejected. With the feature the server starts **automatically** on port 8777; the
flag only changes the port.

```sh
cargo run -p ltr --features stats-server -- --stats-server 9000
```

Endpoints (`engine/lib/phx/src/render/thread/stats_server.rs:176,186,200,227,262`): `/` (dashboard
HTML), `/stats.json`, `/memory.json`, `/profile.json`, `/profile/toggle` (the same safe-point toggle
as F10). `/memory.json` is fed by `script/Modules/Profiling/MemoryReporter.lua`, which walks the
ECS once a second and pushes a per-category census — entities by class, rigid bodies, renders,
transforms, meshes, plus the Lua heap from `collectgarbage('count')` — into the Rust store
(`engine/lib/phx/src/system/memory_report.rs`, compiled unconditionally:
`system/mod.rs:10` has no `cfg`). A rising category is the leak signature one RSS number cannot
show. Its byte figures are declared per-object **estimates**, so read the counts, not the totals.
Wired into `LTheoryRedux` only (`LTheoryRedux.lua:1656`).

Caveat: `doc/STAT_SERVER.md:45-61,204-206` describes an `immediate` cargo feature,
`command_executor_gl.rs` and `renderer_immediate.rs`. **None of the three exists** at this revision
— there is one backend, wgpu. The rest of that document matches the code.

### Frame timing without a dashboard

The `CAPTURE` log line (§3) is the cheapest honest frame-time measurement in the repo: wall-clock
ms/frame and fps over the second half of a fixed-dt run, median render-thread exec/present/wait,
commands and draw calls per frame, vertices, GPU ms and the top GPU passes, plus the
producer/consumer verdict. `capture.py` parses it into `captures/<backend>/<scene>.json`; the
`baseline/*.json` files are the same shape and informational only (`compare.py` does not assert on
them).

---

## 8. Testing Lua without the engine: the `nav` kernel harness

The only way in this repository to execute game Lua under a test runner, with no window, no GPU and
no engine globals. It is documented in `engine/lib/nav/README.md` §"Testing Lua kernels" and
nowhere else.

The `nav` crate is pure navigation algorithms — no FFI, no engine types — so its dev-dependencies
can include `mlua` (vendored LuaJIT) and its tests can stand up a Lua state of their own.
`engine/lib/nav/tests/common/mod.rs` is the harness:

| API | Does |
|---|---|
| `KernelVm::new(extra_dir)` | a LuaJIT state whose `require` resolves modules under `script/` (and under `extra_dir`, for fixtures) |
| `vm.require("Shared.Helpers.X")` | loads a kernel module, returns its table |
| `vm.buffer(&[f64])` / `vm.read_buffer(&buf, n)` | `double[?]` cdata across the boundary — the layout the kernels use |

The sharp edge is deliberate: **`_G` is locked before the kernel loads** (`mod.rs:31-39`) — a
metatable makes reading an undefined global or writing a new one raise. A kernel that reaches for
`Config`, `Renderer`, `Log` or any other engine global therefore *fails its test* rather than
silently depending on the engine. That is what makes "performance-sensitive Lua written as pure
kernels under `script/Shared/Helpers/`" an enforceable convention rather than a wish.

Two test targets use it:

- `tests/kernel_harness.rs` — self-tests of the harness against fixture kernels in
  `tests/fixtures/KernelFixtures/`, including a fixture that reads a global and must fail. Read
  this first; it is the pattern to copy.
- `tests/system_planner/` (`main.rs` plus `arrival.rs`, `drive.rs`, `legs.rs`, `random.rs`,
  `stand_off.rs`, `well.rs`, `zones.rs`) — a substantial suite over
  `script/Shared/Helpers/SystemPlanner.lua`, judged by **a Rust oracle of the orbits**: a plan the
  kernel reports as `Ok` must keep clear of every body's safe sphere at the time the ship is there.

Also window-free in the same crate: `tests/flight.rs` (agents flown through a simple ship model),
`tests/step_length.rs`, and `cargo bench -p nav --bench step`. Both test directories are
cargo-auto-discovered integration targets, so they are named after their file or directory —
`--test kernel_harness`, `--test system_planner`. To add a kernel test: `mod common;` in a new file
under `tests/`, `require` the kernel by module name, call it with buffers.

**Not verified by running.** `mlua` builds LuaJIT from source, so the first `cargo test -p nav` is a
long compile; I did not perform it.

---

## 9. Other checks that need no GPU and no window

**Lua syntax, whole tree.** `luajit -bl <file> <out>` lists bytecode and exits non-zero on a parse
error; `/dev/null` as the output discards the listing.

```sh
find script engine/lib/phx/script -name '*.lua' -print0 \
  | xargs -0 -n1 -P4 -I{} sh -c 'luajit -bl "{}" /dev/null >/dev/null 2>&1 || echo "FAIL {}"'
```

*Measured* 2026-12-08 at `b3f77cb20` with LuaJIT 2.1.1795877850: **1626 files, 0 failures**, a few
seconds. (1626 is `script/` + `engine/lib/phx/script/`; the repository tracks 1654 `.lua` files in
all, the rest under `tools/`, `res/` and the nav fixtures.) It catches leftover conflict markers and
syntax damage from a bad merge — two merge defects nothing else in the project catches — and
nothing semantic. `verification-gaps.md` §1 and §3 cover the limits.

**Rust tests.** `cargo test` / `cargo clippy -- -D warnings`, which is what CI runs via
`./build.sh --run-tests` (release) or `--debug --run-tests`.

**GPU-gated engine tests** are `#[ignore]`d rather than absent, and the executor's own note gives
the invocation (`command_executor_wgpu.rs:665-666`):

```sh
cargo test -p phx wgpu -- --ignored --test-threads=1
```

They build a headless `wgpu` executor with no surface and skip when no adapter is available, so
they need a GPU but **not** a window or the game. The set is `command_executor_wgpu.rs:719,826,877,941`
and `command_executor_wgpu/gpu_timing.rs:214`. Separately,
`engine/lib/phx/src/physics/physics/scale_tests.rs:237,266,305,525` holds four `#[ignore]`d report
tests — `cargo test -p phx scale -- --ignored --nocapture`, the last marked for `--release`.

**Proc-macro output.** `./expand.sh <path::to::module>` runs `cargo expand -p phx <module>` and
writes `expand.rs` (gitignored). The argument is a Rust module path, not a file — the script's own
example is `./expand.sh input::device`. Needs `cargo-expand`. This is how to read what
`luajit-ffi-gen`'s `#[luajit_ffi]` actually generated when a Lua binding does not behave as
expected.

**Formatting.** `./format.sh` is `cargo +nightly fmt`; CI gates on `cargo +nightly fmt --check`.
Nightly is required (`rustfmt.toml` uses the unstable `imports_granularity` and `group_imports`)
even though `rust-toolchain.toml` pins stable for builds.

**Editor/LSP.** `.luarc.json` gives lua-language-server the LuaJIT runtime, the generated engine API
stubs (`engine/lib/phx/script/meta`) and the project's five `package.path` patterns — so `Renderer`,
`Window`, `Log` and friends resolve instead of showing as undefined globals. Two prebuilt VS Code
multi-root workspaces live in `.workspaces/` (`script.code-workspace`, `engine.code-workspace`)
with the Lua settings and extension recommendations already set. Neither is mentioned in the README.

---

## 10. Root scripts and `tools/`, and when to reach for each

| Script | What it does | Reach for it when |
|---|---|---|
| `build.sh` | builds and repopulates `bin/`. Flags: `--debug` (debug profile, `target/debug`), `--run-tests` (adds `cargo clippy -- -D warnings` then `cargo test --no-fail-fast`), `--bundle` (macOS `.app` via `utils.sh`), `-h/--help`. On Windows it resolves `LIBCLANG_PATH` from the usual LLVM install dirs or exits with instructions | always — the ordinary build. `--run-tests` reproduces CI exactly |
| `utils.sh` | sourced by `build.sh`; defines `create_app_bundle`, which assembles `bin/Limit Theory Redux.app`, rsyncs `res/`, `script/` and the engine's Lua, copies the binary and `strip`s it | never directly |
| `format.sh` | `cargo +nightly fmt` | before a PR (§9) |
| `expand.sh` | `cargo expand -p phx <module> > expand.rs` | reading generated FFI/proc-macro output (§9) |
| `draw_rects.py` | matplotlib viewer for a whitespace-separated `<type> <x> <y> <w> <h>` per line file, colouring `Group`/`Rect`/`Image`/`Text`; `python draw_rects.py <file>` | plotting HmGui widget boxes. **Orphaned:** `git grep draw_rects` returns nothing, nothing in the tree writes that format, and the current widget dump (`ui/hmgui/widget.rs:494`, item names from `:24-34`: `Container/<layout>`, `Text/<text>`, `Rect`, `Image`, `TextView`, `Shape`) is multi-line and says `Container`, not `Group`. Usable, but you must produce the file yourself |
| `tools/savegame/savedump.py` | independent save-file reader and checksum checker | inspecting or diffing a `.ltrsave` (§6) |
| `tools/ui-icons/make_map_icons.py` | renders `game-map-icons.svg` into `res/tex2d/map-icon/<name>.png` (128×128, white with the shape in alpha, tinted at runtime by `Gui:setImageColor`) | asset pipeline, not debugging; see its `README.md` |
| `tools/release-signer/` | Rust tool signing release archives with ML-DSA-65 (FIPS 204) alongside minisign; `keygen` / `sign` / `verify`, driven by `.github/workflows/release.yaml`, public key `game-release.mldsa.pub` | release engineering only; the launcher requires both signatures |

---

## 11. What is not verified here

- **Nothing was executed except `luajit`.** The *measured* claims are the Lua syntax sweep (§9) and
  the `LTHEORY_*` / test-state / doc-coverage censuses (§4, §5). Every other command is transcribed
  from the parser, `os.getenv` or `std::env::var` call that consumes it, with the location given, so
  each is re-checkable by reading one line.
- No capture, supervisor, test state, `savedump.py` run or `cargo test` invocation in this document
  has been observed to pass or fail here. Exit-code tables are read from the scripts' own tails and
  from `engine/bin/ltr/README.md`, not from runs.
- `cargo test -p nav`, `--test system_planner`, `--test kernel_harness` and
  `cargo bench -p nav --bench step` are read from the crate layout and `engine/lib/nav/README.md`;
  not run. `mlua` vendors LuaJIT, so the first build is long.
- Whether a `--features stats-server` build still compiles was not checked — the feature wiring was
  read, not built. That `doc/STAT_SERVER.md` has three stale symbols (§7) is weak evidence the path
  is not exercised often.
- The screenshot directory is given as the mechanism (`ProjectDirs::data_dir()` for
  `LimitTheoryRedux`), not as a literal path per platform: that resolution was not observed. The
  run prints it as `Screenshot saved to <…>`.
- The in-game key bindings are read from the binding tables and their handlers, not pressed.
- The variable census counts **names**, not behaviours. 133 of the 216 are undocumented scenario
  parameters whose semantics I read only for the ones listed in §4; the rest are named by family.
- This document is written against `upstream/main` `b3f77cb20`, which does not yet contain
  `ai/README.md`, `ai/verification-gaps.md` or `ai/agent-coordination.md`; the relative links to
  them assume they land in the same change as this file.
