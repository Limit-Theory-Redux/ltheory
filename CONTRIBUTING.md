# Contributions

We discuss all features, fixes etc. to be contributed on Discord.

## Licensing Information

By contributing to Limit Theory Redux, you agree to the following licensing structure:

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

It´s highly recommended you document what you are doing in code. For more generalized documentation & design we use a separately hosted [Wiki.js Instance](https://wiki.ltredux.org). For wiki editoral access contact [@IllustrisJack](https://github.com/IllustrisJack) directly or a maintainer. A backup repository of the wiki exists [here](https://github.com/Limit-Theory-Redux/wiki).

# Getting Started

In this file we´ll go over the whole process of getting started & the workflow of Limit Theory Redux development.

## Prerequisites

To build Limit Theory, you'll need a few standard developer tools. All of them are available to download for free.

### Windows

To work on any of the Lua scripts, the following tools are required:

- Git: https://git-scm.com/downloads

You may want to install a GUI for Git, such as GitHub for Desktop: https://desktop.github.com/

#### Optional dependencies

Optionally, if you would like to made changes to the libphx engine, you will also need:

- Visual Studio Community: https://visualstudio.microsoft.com/vs/
- LLVM: https://releases.llvm.org/download.html (download the latest Windows installer by going to the GitHub releases page, and downloading LLVM-xx.x.x-win64.exe)
- Rust: https://www.rust-lang.org/tools/install (use rustup-init.exe, then type 1 and press Enter in the terminal window)

Everything other than Visual Studio can be installed using [winget](https://learn.microsoft.com/en-us/windows/package-manager/winget/) if you're on Windows 10 1709 or later:

- `winget install LLVM.LLVM Rustlang.Rustup`

### macOS

Users on macOS will need to install Git, Xcode, Rust and LLVM.

First, install Xcode using the Mac App store: https://apps.apple.com/us/app/xcode/id497799835

To install the remaining dependencies, we recommend first installing the Homebrew package manager if you haven't already: https://brew.sh/

Once Homebrew is installed, open a **Terminal** window and run the following one-liner:

- `brew install git rust llvm`

### Linux

You should install Git, Cargo, Rust, GCC and LLVM using your distro's package manager. OpenGL, GLU and ALSA development libraries are also required.

For example, if using Ubuntu 22.04, open a terminal and install the following packages:

- `sudo apt install -y git build-essential libgl1-mesa-dev libglu1-mesa-dev libasound2-dev cargo llvm-dev`

Arch: `sudo pacman -Syu --needed base-devel llvm glibc`

# Setting up

With the above prerequisites installed, let's get the `libphx` engine set up and ready to run a Lua application. First, open a terminal window (**Git Bash** on Windows).

## Check out the Repository

Use `cd` to change directories to the place where you want to download LTR.

- `cd <path where you want to put the LTR source>` (for example: `~/Desktop` for the desktop)

Now, you can download the repository:

- `git clone https://github.com/Limit-Theory-Redux/ltheory.git`

## Set up libphx

Next, we will need to get the engine ready to run Lua applications. There are two options, downloading a precompiled binary package, or compiling libphx manually.

### Option 1: Using precompiled binaries

1. Download the latest binary release by going to the `latest` release on GitHub, and downloading the right `dev-binaries` package for your platform: https://github.com/Limit-Theory-Redux/ltheory/releases/tag/latest
   - Windows users should download `dev-binaries-windows.zip`, we recommend other users to skip to [Compiling libphx manually](#option-2-compiling-libphx-manually).
2. Navigate to the directory of the checked-out repository (e.g. `~/Desktop/ltheory` if you cloned to the desktop).
3. Create a new folder named `bin` if it does not exist already.
4. Extract the contents of the zip file downloaded in step 1 into `bin`. The `bin` directory should now contain a number of libraries and executable files, including `ltr`.

Once you've completed these steps, you can skip straight to [Running a Lua App](#running-a-lua-app)

### Option 2: Compiling libphx manually

> As mentioned in [Prerequisites](#prerequisites), the additional optional dependencies are required to compile libphx manually.

Limit Theory Redux is a Rust application, and therefore utilises the `cargo` toolchain for building. We also have a helper script `build.sh` written in Bash to do some of the heavy lifting. If you're on Windows, you'll need to use the Git Bash terminal (included when installing Git itself), it likely won't work from cmd.exe.

From a terminal in the directory of the checked-out repository, run:

- `./build.sh`

This will build the engine code and place it in the `bin` directory. `build.sh` is a helper script that does two things: runs `cargo build` then copies the binaries out of the `target` directory into `bin`. You can also run `./build.sh` with the `--debug` flag to disable optimizations and incorporate debug symbols, `--run-tests` to run unit tests, and `--licenses` to write the licenses of the libraries in the binaries to `bin/THIRD_PARTY_LICENSES.txt`, as releases do. On Windows, the first build also downloads the shader compiler the game needs on DX12 (30 MB; see [Backends and shader compilers](doc/engine/renderer.md#backends-and-shader-compilers)).

## Running a Lua App

If the compilation is successful, you now have `bin/ltr` (or `bin/ltr.exe` on Windows), which is the main executable. This program launches a Lua script. The intention is for Limit Theory (and all mods) to be broken into many Lua scripts, which would then implement the gameplay, using script functions exposed by the underlying engine.

To launch the default script ('LTheoryRedux'), you can run the launcher directly from a terminal / command prompt:

- Windows: `./bin/ltr.exe`
- macOS/Linux: `./bin/ltr`

To launch a specific script, add its name to the end:

- Windows: `./bin/ltr.exe <script name without extension>` (i.e. `./bin/ltr.exe PhysicsTest`)
- macOS/Linux: `./bin/ltr <script name without extension>` (i.e. `./bin/ltr PhysicsTest`)

All top-level scripts are in the `script/States/App` directory.

### Scenarios

New Game's Scenario list picks how a game starts: a star system (Single Planet With Belt, Standard Solar System, Binary, Trinary) or a test setup (the Weapon Testbed, the Sensor Testbed, the Ship, Station, Moon and Planet showcases, Ship Sizes, the Physics Test and the Camera Test). A scenario is a file in `script/Config/Scenarios` (the list and what a scenario can do are in its `__init__.lua`); the game builds it and runs it as a normal game, so the HUD, the cameras (C), the pause menu and the maps work in all of them.

To start straight into one, skipping the menu: `LTR_AUTOSTART=1 LTR_SCENARIO=<file name> ./bin/ltr.exe` (Windows) or `./bin/ltr` (macOS/Linux). The former test states (`Testbeds/WeaponSystem`, `PlanetTest`, `MoonTest`, `ShipTest`, `StationTest`, `PhysicsTest`, `CameraTest`, `SolarSystemPlayable`) are now shortcuts into their scenario: `./bin/ltr.exe PlanetTest` still works.

### Menu smoke test

After changing the UI or anything the menus use (settings, `GameState`, the renderer), run:

- Windows: `./bin/ltr.exe MenuSmokeTest`
- macOS/Linux: `./bin/ltr MenuSmokeTest`

It starts the game, opens every menu screen (each Settings tab, the HUD, the pause menu, Settings from the pause menu and the game over screen) for a few frames, starts every scenario from the main menu and regenerates it once (B), opens Settings > Keybinding in each scenario with keys of its own, and exits with code 0 and `MenuSmokeTest: passed`. A screen that throws a script error stops it with exit code 1; the last `MenuSmokeTest: checking` line in the log names the screen. It uses its own settings folder, so your settings are left alone. It needs a GPU and a window, so CI does not run it.

## Quickly iterate on engine changes

As we use the `cargo` ecosystem, if you're iterating on engine code, it might be easier to simply run:

- `cargo run`

This will essentially run `cargo build && ./target/debug/ltr` in one step. You can pass `--release` to `cargo run` to enable optimizations. If you'd like to launch with a specific script, you can pass it as an argument to `cargo run`:

- `cargo run -- <script name without extension>`

## Formatting

Engine code uses `cargo +nightly fmt` to format its code. If you get a linting error in CI, you'll need to run this first to ensure your changes are formatted correctly. The script `./format.sh` is provided for convenience.

## Checks in CI

Besides formatting, every pull request runs these checks. Run them locally before you push:

- **Clippy**: `cargo clippy --all-targets -- -D warnings`, run by `./build.sh --run-tests` on every platform, for pull requests and pushes to `main`. Any warning fails the build, in tests and benches too. Where a lint is wrong for one item, put `#[allow(clippy::<lint>)]` on that item with a comment saying why.
- **Spelling**: [typos](https://github.com/crate-ci/typos) checks code, comments and docs. Run `typos` to check and `typos -w` to fix. Words and short variable names it wrongly flags go in `_typos.toml`. Install it with `cargo install typos-cli` or from its releases.
- **Generated bindings**: building `phx` regenerates the Lua bindings in `engine/lib/phx/script/ffi_gen/` and `engine/lib/phx/script/meta/`. Commit them with the Rust change that caused them; the check fails when the build changes them.

A new push to a pull request cancels its runs that are still going, so only the latest commit is built. A cancelled run is not a failure: look at the newest one.
