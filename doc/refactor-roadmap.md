# Meridian Refactor Roadmap

Tracked list of the largest source files and modularization priorities (measured across `script/` and `engine/`, excluding third-party `script/jit/dis_*.lua` and `lfs_ffi.lua`).

## Largest Files & Recommended Refactors

| Lines | File | Status | Recommended Refactor |
|---:|---|---|---|
| **7,335 → 1,901** | `script/States/App/Meridian.lua` | Done | Split into 13 cohesive domain controllers + `Deps.lua` under `script/States/App/Meridian/` (`SaveAndLifecycle`, `HarvestingAndTools`, `DockingAndMarket`, `DebugAndFleet`, `OverviewAndAutopilot`, `TargetingAndCombat`, `SensorsAndHud`, `MissionsAndLaw`, `WorldAndScene`, `OutpostsAndForces`, `TravelAndJump`, `ShipVoiceHooks`, `UiOverlayCoordinator`). |
| **2,549 → 32** | `script/UI/HmGui/Views/Gameplay/StationTabs.lua` | Done | Extracted into 19 submodules under `script/UI/HmGui/Views/Gameplay/StationTabs/` (`Shared`, `Academy`, `Bounties`, `Career`, `Cartographics`, `Contracts`, `Crew`, `Equity`, `Factions`, `Fence`, `Fitting`, `Hangar`, `Industry`, `Logistics`, `Market`, `Nearby`, `Relief`, `Research`, `Storage`). |
| **2,558** | `engine/lib/phx/src/ui/hmgui/mod.rs` | Backlog | Separate container/layout state, FFI bindings, and rendering glue into submodules. |
| **1,969 → 156** | `script/Modules/Constructs/Systems/WeaponSystem.lua` | Done | Split into 4 submodules under `script/Modules/Constructs/Systems/WeaponSystem/` (`Ballistics`, `Capacitor`, `Targeting`, `Firing`). |
| **1,637** | `engine/lib/phx/src/ui/hmgui/gui.rs` | Backlog | Separate layout passes, input/focus resolution, and draw submission. |
| **1,819** | `script/Modules/Rendering/Systems/RenderCoreSystem.lua` | Backlog | Split post-processing/tonemap pipeline from scene pass orchestration. |
| **1,216 → 2,172** | `script/Config/General/GameConfig.lua` | Ongoing | Migrated hostility tiers, NPC roles (`res/data/npcs.toml`), bounties, and contracts (`res/data/missions.toml`) via `BalanceData.lua`. |
| **1,308** | `script/Modules/CelestialObjects/Systems/SystemMap.lua` | Backlog | Separate entity collection/projection from 2D drawing and mouse interaction. |

## Completed Refactors

- **`script/Legacy/` removal**: All 36 files migrated to `script/Shared/Gen/`, `script/Shared/Audio/`, `script/Core/Util/`, `script/Core/ECS/`, `script/Input/`, `script/Modules/Cameras/`, `script/Modules/Constructs/Effects/`, and `script/Render/`.
- **TOML data-driven exploration**: Salvage sites (`res/data/salvage.toml`), Gas & Pulsar resource zones (`res/data/zones.toml`), and ore security gating (`res/data/ores.toml`) moved out of `GameConfig.lua`.
