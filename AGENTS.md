# Repository Guide for Coding Agents

This file is the single source of truth for repository conventions, planning document ownership, and local CI, lint, and test commands.

## Repository Conventions

### Distances and Units
- **One game unit is 10 km**, not a metre (`globalScale = 0.0001` in `script/Config/Gen/UniverseScaleConfig.lua`).
- Always express distances with `script/Shared/Units.lua` (`Units.km(...)`, `Units.m(...)`, `Units.au(...)`), never as bare numbers. Convert back with `Units.toKm` / `Units.toM`, and format player-facing distances with `UniverseScaleConfig:formatDistance`.
- `tools/ci/config_check.py` rejects distance-named settings in `GameConfig.lua` (`radius`, `range`, `distance`, `clearance`, `reach`, `standoff`, `spacing`, `offset`) written as bare numbers unless tagged in a comment with `[radii]`, `[ratio]`, `[jumps]`, or `[screen]`. It also fails on unread settings.
- See `CONTRIBUTING.md` ("Units") for full details.

### LuaJIT 64-bit Integers (`uint64` / `int64`)
- 64-bit integers returned by the engine (seeds from `rng:get64()`, entity IDs, GUIDs) are boxed LuaJIT `cdata` (`uint64` / `int64`), not Lua numbers.
- Arithmetic operators (`+`, `-`, `*`, `%`) work on them, but `math.floor`, `math.sin`, and `string.format("%d")` do not—convert with `tonumber(...)` first.

### Save Layout Changes
- Any change to the serialized save layout must bump `SaveGame.SCHEMA` and update the schema lock file via:
  ```bash
  python3 tools/ci/save_schema.py --update
  ```

### Lua Type Ratchets and Preload Limits
- `tools/ci/lua_check.py` enforces strict zero-tolerance checks for `loose_tables`, `any_annotations`, `catchall_aliases`, `bare_functions`, and `no_unknown`, plus per-file ratchets for `untyped_params`, `explicit_unknown`, `exact_classes`, and `runtime_casts` (baselines live in `tools/ci/*.json`). For ratcheted checks, you may lower or keep existing counts, never raise them; refresh baselines after reducing findings with `--update-untyped-baseline`, `--update-explicit-unknown-baseline`, `--update-exact-class-baseline`, or `--update-cast-baseline`.
- Keep `.luarc.json` (`Lua.workspace.preloadFileSize` and `Lua.workspace.maxPreload`) in sync with `LUALS_PRELOAD_FILE_KB` and `LUALS_MAX_PRELOAD` in `tools/ci/lua_check.py`, which fails closed if files approach or exceed those limits.

### Rust Formatting and Lints
- Engine code uses **nightly** `rustfmt` (`cargo +nightly fmt` or `./format.sh`). Stable `cargo fmt` orders imports differently and will fail CI.
- `tools/crash-relay` is an isolated Cargo workspace formatted with stable `cargo fmt` (also handled by `./format.sh`).
- Workspace lints are defined in `[workspace.lints]` in the root `Cargo.toml` and inherited via `[lints] workspace = true` (mirrored in `engine/bin/meridian/Cargo.toml` and `tools/crash-relay/Cargo.toml`—update all three together).
- Silence individual lints with `#[allow(clippy::name)]` and an explanatory comment.

### Planning Document Ownership
- **`TODO.md`**: Tracks open work across gameplay, performance, engine robustness, rendering, tooling, Lua correctness, and architecture. Delete items when completed; add new open work here rather than creating separate plan files.
- **`doc/refactor-roadmap.md`**: Tracks large-file modularization priorities and completed structural refactors.

## Local CI, Lint, and Test Commands

Enable the repository's pre-push hook once per clone (`git push --no-verify` in emergencies only):
```bash
git config core.hooksPath .githooks
```

### Rust Engine (`.github/workflows/ci.yaml`, `.githooks/pre-push`)
```bash
cargo +nightly fmt --check
cargo clippy --profile ci-test --workspace --all-targets -- -D warnings
cargo test --profile ci-test --no-fail-fast
cargo clippy --profile ci-test -p phx -p meridian -p internal --all-targets --features stats-server -- -D warnings
```

### Crash Relay (`.github/workflows/crash-relay.yaml`, `.githooks/pre-push`)
```bash
cd tools/crash-relay
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
docker build .
```

### Lua Static Analysis, Tests, Config, Resource, and Save Schema Checks (`.github/workflows/lua-check.yaml`, `.github/workflows/resource-check.yaml`, `.githooks/pre-push`)
```bash
python3 tools/ci/run_lua_tests.py
python3 tools/headless-coverage.py --min-coverage 40.0
luajit tools/code-check.lua
luacheck script tools engine/lib/phx/script/ffi_ext --config .luacheckrc --no-color --codes
python3 tools/ci/lua_check.py --mode all --checklevel Warning --skip-luacheck
python3 tools/ci/config_check.py
python3 tools/ci/resource_check.py
python3 tools/ci/save_schema.py
```
Omit `--skip-luacheck` on `tools/ci/lua_check.py` to run `luacheck` and `lua-language-server` concurrently in a single command (pass `--skip-luacheck` when running `luacheck` separately or when `luacheck` is not installed locally). With `--mode all`, `--no-unknown-scope` defaults to `all`, matching pull-request CI and `.githooks/pre-push`:
```bash
python3 tools/ci/lua_check.py --mode all --checklevel Warning
```
Pass `--no-unknown-scope changed` (optionally with `--base-ref <ref>`) only for faster local iteration or manual `workflow_dispatch` runs.
To run the optional 30-iteration save-worker latency benchmark locally, pass `--bench`:
```bash
luajit tools/save-worker-test.lua --bench
```

### Game Data and Headless Simulation Checks (`.github/workflows/data-check.yaml`, `.githooks/pre-push`)
```bash
luajit tools/data-check.lua
luajit tools/data-rename.lua --since <base> --check
python3 tools/ci/config_check.py
```
Headless LuaJIT test suites and simulation smoke tests:
```bash
python3 tools/ci/run_lua_tests.py
luajit tools/bench-market-update.lua
luajit tools/economy-sim.lua --selftest
luajit tools/polity-sim.lua --hours 12 --galaxies 10
luajit tools/weapon-duel-sim.lua --hull M --trials 5
luajit tools/economy-sim.lua --hours 2 --prospector --trader --salvager --gas-miner --flux-harvester --outpost --equity --tariffs --events --lunar --hull-curve --quiet
```

### Python, JavaScript, and Workflow Checks (`.github/workflows/tools-check.yaml`, `.githooks/pre-push`)
Lint and typecheck Python scripts under `tools/` (configured in `pyproject.toml`):
```bash
ruff check tools/
mypy
```
Run Python unit tests under `tools/` (CI in `.github/workflows/tools-check.yaml` dynamically discovers and runs all `tools/**/test_*.py` files):
```bash
python3 tools/ci/test_lua_check.py
python3 tools/ci/test_config_check.py
python3 tools/ci/test_save_schema.py
python3 tools/ci/test_workflow_pin_check.py
python3 tools/ci/test_workflow_hardening_check.py
python3 tools/ci/test_build_version.py
python3 tools/ci/test_bump_version.py
python3 tools/ci/test_resource_check.py
python3 tools/ci/test_run_lua_tests.py
python3 tools/render_validation/test_supervisor_runner.py
python3 tools/test_data_editor.py
python3 tools/test_headless_coverage.py
```
Check GitHub Actions workflow pinning and hardening:
```bash
python3 tools/ci/workflow_pin_check.py
python3 tools/ci/workflow_hardening_check.py
```
Check Python and JavaScript syntax across `tools/`:
```bash
python3 -c '
import pathlib
for path in sorted(pathlib.Path("tools").rglob("*.py")):
    compile(path.read_text(encoding="utf-8"), str(path), "exec")
'
find tools -type f -name '*.js' -exec node --check {} +
```
