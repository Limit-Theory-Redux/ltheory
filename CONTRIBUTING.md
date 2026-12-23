# Contributions

We discuss all features, fixes etc. to be contributed on Discord.

## Licensing Information

By contributing to Meridian, you agree to the following licensing structure:

- **Original Limit Theory Content**: All content derived from Josh Parnell's original Limit Theory project remains under [The Unlicense](./UNLICENSE-ORIGINAL.txt), effectively placing it in the public domain.

- **New Contributions**: New content and substantial modifications you create are dual-licensed under the [Apache License 2.0](./LICENSE-APACHE-2.0) and [MIT License](./LICENSE-MIT). By submitting your contribution, you explicitly grant the project the right to distribute your work under both of these licenses.

- **Mixed Content**: When modifying existing Unlicensed content from the original project, those specific portions remain under The Unlicense.

- **Exceptions**: Different licenses may only be used in the following specific cases:
  1. External third-party code that you have permission to include but cannot relicense (must include proper license headers)
  2. Specific creative content such as music or artwork (must use appropriate license files or headers)
  3. All exceptions must be explicitly documented in the file or directory and approved by project maintainers

For complete details about our licensing approach, please refer to the [NOTICE](./NOTICE) file.

## Discussing Gamedesign

Discussions regarding game design are held in the ltheory-crafting channel:

**Open on:**
\
\
<a href="https://discord.com/channels/695088786702336000/1021252323663691826" style="display: block;">
<img style="height: 36px; display: block;" src="https://assets-global.website-files.com/6257adef93867e50d84d30e2/636e0b5061df29d55a92d945_full_logo_blurple_RGB.svg"/>
</a>

## Discussing Gamesystems

Discussions regarding game systems / programming are held in the programming-discussion channel:

**Open on:**
\
\
<a href="https://discord.com/channels/695088786702336000/1021816893629272174" style="display: block;">
<img style="height: 36px; display: block;" src="https://assets-global.website-files.com/6257adef93867e50d84d30e2/636e0b5061df29d55a92d945_full_logo_blurple_RGB.svg"/>
</a>

## Documentation

It's highly recommended you document what you are doing in code. For more generalized documentation & design, see the in-repo documentation starting at [doc/README.md](doc/README.md).

# Getting Started

In this file we´ll go over the whole process of getting started & the workflow of Meridian development.

## Prerequisites

To build Meridian, you'll need a few standard developer tools. All of them are available to download for free.

### Windows

To work on any of the Lua scripts, the following tools are required:

- Git: https://git-scm.com/downloads

You may want to install a GUI for Git, such as GitHub for Desktop: https://desktop.github.com/

#### Optional dependencies

Optionally, if you would like to made changes to the libphx engine, you will also need:

- Visual Studio Community: https://visualstudio.microsoft.com/vs/
- Rust: https://www.rust-lang.org/tools/install (use rustup-init.exe, then type 1 and press Enter in the terminal window)

Rust can also be installed using [winget](https://learn.microsoft.com/en-us/windows/package-manager/winget/) if you're on Windows 10 1709 or later:

- `winget install Rustlang.Rustup`

### macOS

Users on macOS will need to install Git, Xcode, Rust and LLVM.

First, install Xcode using the Mac App store: https://apps.apple.com/us/app/xcode/id497799835

To install the remaining dependencies, we recommend first installing the Homebrew package manager if you haven't already: https://brew.sh/

Once Homebrew is installed, open a **Terminal** window and run the following one-liner:

- `brew install git rust llvm`

### Linux

You should install Git, Cargo, Rust, GCC and LLVM using your distro's package manager. ALSA and udev development libraries are also required.

For example, if using Ubuntu 22.04, open a terminal and install the following packages:

- `sudo apt install -y git build-essential libasound2-dev libudev-dev cargo llvm-dev`

Arch: `sudo pacman -Syu --needed base-devel llvm glibc`

# Setting up

With the above prerequisites installed, let's get the `libphx` engine set up and ready to run a Lua application. First, open a terminal window (**Git Bash** on Windows).

## Check out the Repository

Use `cd` to change directories to the place where you want to download Meridian.

- `cd <path where you want to put the Meridian source>` (for example: `~/Desktop` for the desktop)

Now, you can download the repository:

- `git clone https://github.com/modulated/limit_theory_redux.git`

GitHub's **Download ZIP** also builds, but `git pull` can't update it, and crash reports from it say `git unknown`.

## Set up libphx

Next, we will need to get the engine ready to run Lua applications. There are two options, downloading a precompiled binary package, or compiling libphx manually.

### Option 1: Using precompiled binaries

1. Download the latest binary release by going to the `latest` release on GitHub, and downloading the right `dev-binaries` package for your platform: https://github.com/modulated/limit_theory_redux/releases/tag/latest
   - Windows users should download `dev-binaries-windows.zip`, we recommend other users to skip to [Compiling libphx manually](#option-2-compiling-libphx-manually).
2. Navigate to the directory of the checked-out repository (e.g. `~/Desktop/limit_theory_redux` if you cloned to the desktop).
3. Create a new folder named `bin` if it does not exist already.
4. Extract the contents of the zip file downloaded in step 1 into `bin`. The `bin` directory should now contain a number of libraries and executable files, including `meridian`.

Once you've completed these steps, you can skip straight to [Running a Lua App](#running-a-lua-app)

### Option 2: Compiling libphx manually

> As mentioned in [Prerequisites](#prerequisites), the additional optional dependencies are required to compile libphx manually.

Meridian is a Rust application, and therefore utilises the `cargo` toolchain for building. We also have a helper script `build.sh` written in Bash to do some of the heavy lifting. If you're on Windows, you'll need to use the Git Bash terminal (included when installing Git itself), it likely won't work from cmd.exe.

From a terminal in the directory of the checked-out repository, run:

- `./build.sh`

On Windows without Git Bash, `build.ps1` does the same from PowerShell and takes the same flags:

- `.\build.ps1` (or `powershell -ExecutionPolicy Bypass -File .\build.ps1` if Windows refuses to run scripts)

This will build the engine code and place it in the `bin` directory. `build.sh` is a helper script that does two things: runs `cargo build` then copies the binaries out of the `target` directory into `bin`. It takes these flags:

- `--debug`: disable optimizations for the engine and incorporate debug symbols (dependencies stay optimized).
- `--fast`: an optimized build that compiles much faster than the default, by using thin LTO and parallel code generation. It runs nearly as fast as the default build; use it for play-testing, and the default for anything you ship.
- `--profile-server`: a `--fast` build with the live stats/profiler server compiled in (it starts with the game at `http://127.0.0.1:8777`, or pass `--stats-server <port>`).
- `--run-tests`: also run clippy and the unit tests. Optimized builds test in the `ci-test` profile (optimized, without LTO), so tests don't repeat the slow shipping build.
- `--bundle`: on macOS, also assemble `bin/Meridian.app`, signed ad hoc.
- `--universal`: on macOS, build both `aarch64-apple-darwin` and `x86_64-apple-darwin` targets (requires `rustup target add aarch64-apple-darwin x86_64-apple-darwin`) and combine `meridian` and `libphx.dylib` into universal binaries with `lipo`. Combine with `--bundle` to package a universal `Meridian.app`.

## Running a Lua App

If the compilation is successful, you now have `bin/meridian` (or `bin/meridian.exe` on Windows), which is the main executable. This program launches a Lua script. The intention is for Meridian (and all mods) to be broken into many Lua scripts, which would then implement the gameplay, using script functions exposed by the underlying engine.

To launch the default script ('Meridian'), you can run the launcher directly from a terminal / command prompt:

- Windows: `./bin/meridian.exe`
- macOS/Linux: `./bin/meridian`

To launch a specific script, add its name to the end:

- Windows: `./bin/meridian.exe <script name without extension>` (i.e. `./bin/meridian.exe MenuSmokeTest`)
- macOS/Linux: `./bin/meridian <script name without extension>` (i.e. `./bin/meridian MenuSmokeTest`)

All top-level scripts are in the `script/States/App` directory.

### Scenarios

New Game offers two: the **Sandbox**, and **Custom** (the sandbox with its common settings picked in the menu: home system, galaxy size, pirate activity, home danger, starting ship and credits). They are the game's only scenarios (`script/Config/Scenarios`; the list and what a scenario can do are in its `__init__.lua`).

To start straight into one, skipping the menu: `LTR_AUTOSTART=1 LTR_SCENARIO=Sandbox ./bin/meridian.exe` (Windows) or `./bin/meridian` (macOS/Linux).

### Testbeds

The developer scenarios (the Weapon Testbed, the Explosion Showcase, the Sensor Testbed, the Planet and Moon showcases) are not part of the game: New Game, saves and `LTR_SCENARIO` do not know them. Their launch script starts them:

- macOS/Linux: `tools/testbeds/run.sh <testbed>`
- Windows: `tools\testbeds\run.ps1 <testbed>`

where `<testbed>` is `weapons`, `explosion`, `sensors`, `planet` or `moon` (no argument lists them). Each runs its launch state in `script/States/App/Tests` with the first binary it finds (`bin/`, then `target/release-fast`, `release`, `debug`; `MERIDIAN_BIN` overrides it). `LTR_SEED=<seed>` in front picks another seed; options after the testbed go to the engine (e.g. `--headless`).

### Menu smoke test

After changing the UI or anything the menus use (settings, `GameState`, the renderer), run:

- Windows: `./bin/meridian.exe MenuSmokeTest`
- macOS/Linux: `./bin/meridian MenuSmokeTest`

It starts the game, opens every menu screen (each Settings tab, the HUD, the pause menu, the Controls screen and the game over screen) for a few frames, starts every scenario from the main menu and regenerates it once (B), and exits with code 0 and `MenuSmokeTest: passed`. A screen that throws a script error stops it with exit code 1; the last `MenuSmokeTest: checking` line in the log names the screen. It uses its own settings folder, so your settings are left alone. It needs a GPU and a window, so CI does not run it.

## Quickly iterate on engine changes

As we use the `cargo` ecosystem, if you're iterating on engine code, it might be easier to simply run:

- `cargo run`

This will essentially run `cargo build && ./target/debug/meridian` in one step. You can pass `--profile release-fast` to `cargo run` for an optimized build that compiles quickly, or `--release` for the full shipping optimizations (much slower to compile). If you'd like to launch with a specific script, you can pass it as an argument to `cargo run`:

- `cargo run -- <script name without extension>`

### Build profiles

| Profile | Command | Use |
|---|---|---|
| `dev` | `cargo build` | Engine code unoptimized with full debug info; dependencies optimized. |
| `release-fast` | `cargo build --profile release-fast` | Optimized, thin LTO, incremental. Local play-testing and profiling. |
| `release` | `cargo build --release` | Fat LTO, one codegen unit, stripped. What CI ships. |
| `ci-test` | `cargo test --profile ci-test` | Optimized tests and clippy without LTO (`./build.sh --run-tests`). |

### Faster builds

- **Windows:** Windows Defender scanning slows builds a lot: put the repository on a [Dev Drive](https://learn.microsoft.com/en-us/windows/dev-drive/), or exclude its `target` folder from real-time protection. (Linking with `rust-lld` breaks LuaJIT's lookup of C runtime functions, so Windows keeps MSVC's linker.)
- **Linux:** `rust-lld` is already the default linker on x86_64. [mold](https://github.com/rui314/mold) is a little faster again if you want it locally (`mold -run cargo build`).
- **macOS:** Apple's linker is already fast. Builds target macOS 11 or later (`MACOSX_DEPLOYMENT_TARGET` in `build.sh`).

### CPU-specific builds

Release builds target a baseline x86-64 CPU so they run everywhere. You can build for your own CPU, which can make the game itself a little faster (the physics engine uses SIMD); it does not make compiling faster. Only use such a build on your own machine:

- `RUSTFLAGS="-C target-cpu=native" cargo build --profile release-fast`

Changing `RUSTFLAGS` rebuilds every crate, so set it the same way each time (for example, in your shell profile) or builds will keep starting from scratch.

## Tuning the economy

`luajit tools/economy-sim.lua` runs the game's economy headless — the real
config, the item and production registries and the real market, trade and
production systems, with stations posting orders, miners, and an optional
trader, prospector and crafter — and reports the books, production, where the
goods came from and what an hour of mining, hauling or manufacturing pays. `--seeds 8` shows the spread across systems. Use it rather than the game
to set anything in `Config.game.{trade,production,mining,cargo}`; see
[doc/items.md](doc/items.md).

## Units

**One game unit is 10 km**, not a metre (`globalScale = 0.0001` in
`script/Config/Gen/UniverseScaleConfig.lua`). For scale: a ship is about 0.02
units across, a big asteroid about 5 units, and 1 AU is about 15 million units.

- Write a distance in the unit you mean, with `script/Shared/Units.lua`:
  `Units.km(450)`, `Units.m(500)`, `Units.au(0.2)`. Don't write a bare number
  and leave the reader to guess. Convert back with `Units.toKm`/`Units.toM`.
  To show a distance to the player, use `UniverseScaleConfig:formatDistance`.
- `tools/ci/config_check.py` (run by the pre-push hook and CI) rejects a
  distance-named setting in `GameConfig.lua` (radius, range, distance,
  clearance, reach, standoff, spacing, offset) written as a bare number. A
  setting with such a name that isn't a distance carries a tag in its comment:
  `[radii]`, `[ratio]`, `[jumps]` or `[screen]`. The same script fails on a
  setting that nothing reads.
- 64-bit integers from the engine (seeds from `rng:get64()`, entity ids,
  GUIDs) are boxed LuaJIT cdata, typed `uint64`/`int64`, not Lua numbers.
  `+ - * %` work on them; `math.floor`, `math.sin` and `string.format("%d")`
  don't, so call `tonumber` first. The type checker flags passing one where a
  number is needed.

## Lints

`./build.sh --run-tests` runs `cargo clippy -- -D warnings`, so a clippy warning fails CI. Beyond clippy's default groups, the workspace enables a set of correctness lints (pointer casts that can change type or alignment, hash-map iteration order, leftover `todo!`/`dbg!`, lock and resource misuse, and more): see `[workspace.lints]` in the root `Cargo.toml`, which also lists the lints left out and why. Every crate inherits them with `[lints] workspace = true`, except `meridian`, which keeps a copy (its `Cargo.toml` explains why): change both together.

To silence a lint at one place, use `#[allow(clippy::name)]` with a comment on why it is right there.

## Formatting

Engine code uses `cargo +nightly fmt` to format its code. If you get a linting error in CI, you'll need to run this first to ensure your changes are formatted correctly. The script `./format.sh` is provided for convenience. Stable `cargo fmt` is not enough: CI checks with nightly rustfmt, which orders imports differently. Install it with `rustup toolchain install nightly --component rustfmt`.

## Git hooks

`.githooks/pre-push` runs CI's checks scoped to what changed before a push leaves your machine: nightly rustfmt, `cargo clippy --profile ci-test`, and `cargo test --profile ci-test` when engine Rust files change; `cargo fmt --check`, `cargo clippy --locked --all-targets -- -D warnings`, and `cargo test --locked` in `tools/crash-relay` when crash-relay files change; Lua static and type analysis alongside `tools/ci/save_schema.py`, `tools/ci/config_check.py`, `tools/ci/resource_check.py`, `tools/code-check.lua`, and `tools/ci/run_lua_tests.py` when Lua, resources, or checker files change; `tools/data-check.lua`, `tools/data-rename.lua`, and the headless simulation smoke checks when game data, Lua scripts, or simulation tools change; `tools/ci/workflow_pin_check.py` and `tools/ci/workflow_hardening_check.py` when workflows change; and `tools/` syntax and Python unit tests when `tools/` changes. Turn it on once per clone:

```
git config core.hooksPath .githooks
```

`git push --no-verify` skips it, in an emergency only.
