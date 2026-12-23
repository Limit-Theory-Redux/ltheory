# TODO

Everything still open for Meridian, in one place. Collected from the design docs under
`doc/engine/` and the `TODO`/`FIXME` comments in `engine/` and `script/` (except `script/jit/`
and `_outdated` tests). Each item was checked against the code; finished items are left out
(see [Done since the plans were written](#done-since-the-plans-were-written)).

When you finish an item, delete it here. When you find new work, add it here, not in a new plan doc.

## 1. Gameplay

In order: each step builds on the one before.

1. **Routes and waypoints.** Autopilot only flies to one target. Add a `NavigationComponent`
   (ordered waypoints, current leg, route state) and a `NavigationSystem` that feeds
   `AutoPilotSystem` one leg at a time. On `SystemMap`, shift-click appends a
   waypoint and the route is drawn with an ETA per leg. Add a `ClearRoute` binding. Pure Lua.
2. **Docking** (started). Still to do: docking ports and an approach path (ships now appear
   inside the station), and docking as a route waypoint.
3. **Travel between star systems.**
   - [ ] Naming systems' asteroid belts in the overview.
4. **Obstacle avoidance.** Autopilot flies straight lines and can fly through a planet. Expose
   `Physics::shape_cast`/`shape_overlap` (`engine/lib/phx/src/physics/physics.rs`) to Lua, then
   steer around bodies' bounding spheres. Optional: smooth routes with a 3D Catmull-Rom or
   Bézier curve.
5. **Save persistence gaps** (`script/Shared/Save/`). Persist NPC ships and mined-out rocks
   across saves (currently regenerated on load).
6. **Economy.** Stations hold stock, price it by scarcity, run the production chains against it
   and trade with the player on the docked station screen; the player has a hold, a mining laser
   and credits; NPC miners deliver their ore. Legacy's economy is deleted. The item list, the
   chains and what is left are in [doc/items.md](doc/items.md). Still to do:
   - [ ] NPC traders that haul goods between stations instead of waiting at a stop, trading on the
         order books (they are the other side of the player's orders).
   - [ ] Workers are only hands: never paid, never hired, their cargo irrelevant. Wages and a
         labour market would make a station's crew a real cost.
   - [ ] Ships the player can rename, and a fleet list away from the station screen (you can only
         see the ships parked where you are standing).
   - [ ] Biomass has no source, so the hydrocarbon chain runs on imports.
   - [ ] Balance: tune with `luajit tools/economy-sim.lua --seeds 8 --prospector --trader`
         (it runs the economy headless). Income swings more than tenfold between systems
         depending on whether the local refineries want the local ore; mining and hauling pay
         about 1,600 and 900 credits an hour in a median system.
   - [ ] **License Mastery (Material & Time Efficiency)** *(earmarked for a future pass)*: allow
         players to improve unlocked blueprint licenses through repeated crafting runs or
         dedicated station research, raising two independent mastery tracks per license —
         Material Efficiency (ME 0–10, reducing input material quantities up to ~15–20%, minimum 1
         unit per input, excluding rare capstone reagents like `Xeno Relics` if desired) and Time
         Efficiency (TE 0–10, reducing manufacturing/refining job duration up to ~25–30%) — to
         give industrialists long-term vertical progression on core hulls, intermediates, and
         consumables without bloating the recipe catalog with duplicate tiers.
7. **NPCs and combat** (started: `script/Modules/NPC/`). Security, trader and pirate ships
   by each system's hostility, flying jobs ported from Legacy (Patrolling, Marauding,
   Transport, Think; actions MoveTo, Wait, Attack, Flee, LeaveSystem); the player flies an
   armed gunship. Still to do:
   - [ ] Confirm the gunship recipe builds and the fights play well (untested at the time).
   - [ ] Manual fire for the player. Target lock exists (the overview's Target: every mount that
         can reach it takes it; Attack turns them on a ship that is not hostile), but the turrets
         still choose when to fire.
   - [ ] CriminalThink's black-market jobs (needs the economy).
   - [ ] Prospecting follow-ups: hide unsurveyed belt compositions on the system map, and add a
         world marker for surveyed rocks (see [doc/items.md](doc/items.md)).
   - [ ] Legacy's dust clouds (the streaking dust is upstream's SpeedFeelSystem, which
         replaced this fork's port of Legacy's flecks; the clouds need their texture pass and
         shader converted).
   - [ ] Reputation from more than kills and hits (escorting, trading) once there is more
         to do. The player can attack a neutral ship (the overview's Attack), which costs
         standing hit by hit; the guns hold fire and a dialog asks before the next kill could
         turn the faction hostile.
   - [ ] Credits only come from bounties, trading and mining sales; they go on hull repairs,
         factory leases, fittings, hulls and ship insurance. Fuel and ammunition are the obvious
         sinks still missing.
   - [ ] Jobs chosen by payout and threat, as Legacy's Think did, once there is an economy.
   - [ ] Respawn or a way back after the player's ship is destroyed (now: GAME OVER).
   - [ ] **Hunters scan the player down.** Ships that hunt the player now just appear next to them:
         security hunter waves at 3+ stars (`Meridian:updateWanted`), the pirates' bounty
         hunters and nemeses (`Meridian:updateRevenge`), siege defenders. Have them find the
         player first: a hunter enters the system and sweeps it with scan pulses that narrow on
         the player's signature (bigger and louder ships, warp and weapons fire show up sooner;
         cloak, sensor masking deep in wells, and holding still after a jump hide it), then warps
         to where it got a fix. Each sweep that touches the player plays "Caution: scanner
         activity detected." (`scanner_activity`, recorded, not played yet) and puts a bearing on
         the HUD, so the player has time to run, hide or set up. Use it for border-war invasion
         fleets too, once they come for the player.
8. **The Vesperate, remnant and rifts.** Gates burn a fuel made from remnant, remnant is mined
   from rifts in deep space, only a navigator can take a ship between stars without a gate, and
   things come out of the rifts. One pull request per step, each leaving the game playable:
   - [ ] **Second gate routes.** Add a link wherever closing one would cut systems off
         (`GalaxyGenerator`).
   - [ ] **Remnant goods.** Raw, Refined, Hallowed and Cut Remnant, Stillwater, Wolframite,
         Gatefire and Void Embers, with recipes, prices and a little raw remnant in wrecks.
   - [ ] **Resources.** The other new ores, gases and refined goods, each with a source and at
         least one use.
   - [ ] **Guns.** 16 new guns, each a variant of one of the eight weapon classes, with no
         special effects except on a few large and capital ones.
   - [ ] **Modules that change numbers** or reuse an ability the game has.
   - [ ] **Modules with new behaviour.** Those that need rifts, gates or navigators come with
         those systems instead.
   - [ ] **Small and medium hulls**, then **large hulls**. Pictures approved before each batch.
   - [ ] **Rifts.** Deep-space sites that never open near a star, planet or moon: small and poor
         in secure systems, rich in contested and lawless ones. Built on `UnstableAnomalies`.
   - [ ] **Rift Harrow.** Raking remnant, the rift waking, and closing it with the harrow in
         reverse. Raw remnant crumbles in gravity wells.
   - [ ] **Remnant economy.** NPC rift miners and remnant haulers, on screen and off.
   - [ ] **Gatefire.** Gates hold and burn fuel: Bright, Guttering, Ember, Dark, with the
         Vesperate's reserve keeping about a quarter of freight moving. Only once
         `economy-sim` shows a steady remnant supply.
   - [ ] **Tolls and the capital limit.** Tolls by hull size; a guttering gate refuses capitals;
         gate state on the map, the HUD and in routes.
   - [ ] **Fighting over fuel.** Fuel contracts, raids on remnant convoys, sabotage.
   - [ ] **The Vesperate.** Licensed navigators to lease; a capital jump needs the drive, a
         navigator and a Void Ember, which replaces the Helium-3 Singularity Core. A licensed
         navigator lost with the ship is replaced by insurance after a wait.
   - [ ] **Strays and Proctors.** Unlicensed navigators anyone but a lawful NPC faction can
         hire, lost for good with the ship, and the hunters who come for them.
   - [ ] **First entities**, then **the ones that hunt**. Rare, destroyable, weak in gravity wells.
   - [ ] **Capital hulls**, **human enemies**, **endgame entities**, then **names and lore**.

   Gear is found by its power: ordinary pieces are craftable and sold at stations, stronger ones
   come from ranks, bounties and wrecks, illicit ones only from pirate hideouts.

## 2. Performance

- [ ] **Stutter in the first 10 s of a new game** *(earmarked; performance work is on hold)*.
      Measured 2026-12-24 at `dc55c789d` on a Windows PC, two new games from the menu, 90 s each:
      worst frame about 150 ms on entering the game, 60-80 ms in the first 10 s, then mostly
      13-28 ms. Not known: how much of it is the garbage collector and how much is spawning,
      shader or texture work. Start with `HitchRecorder`, whose `gc step` mark tells them apart.
      What is known of the collector (`Application:onPostRender`, `script/States/Application.lua`):
      - "GC is behind the allocation rate" is logged once per new game, behind the loading screen,
        while the star system is built (heap peaks at 56-62 MB, 1.5-2.2x its margin, stepping
        24-35 ms a frame). It catches up before play (28-29 MB) and does not come back.
      - In play the heap stays at 26-46 MB, with 1-2 whole collection cycles a second, so the
        game allocates steadily; the hot paths listed below are the likely sources. No sign of a
        leak, but 90 s is too short to rule out a slow one.
      - Things to try: a full collect behind the loading screen just before it lifts, and fewer
        allocations while the system is built.
- [ ] **WeaponSystem Lua hot path follow-up:** add a batched per-battery line-of-sight call, and
      re-profile a Lawless combat scene to record the new numbers (`doc/engine/lua-workers.md`,
      step plan A; L1 in `doc/engine/parallel-recording.md`).
- [ ] **Worker-based ship generation**, only if a spawn measures over ~20 ms
      (`doc/engine/lua-workers.md`, step plan B, steps 1 and 3-6).
- [ ] **Earlier wgpu submit (P1):** submit after the last scene pass, not only at
      `SwapBuffers`, if GPU timing shows the GPU idling at the start of the frame.
- [ ] **Parallel wgpu pass encoding (R1):** deferred until render-thread CPU time exceeds ~70%
      of the frame (`doc/engine/parallel-recording.md` §5).
- [ ] **Mesh batching:** merge LOD meshes into one vertex and index buffer
      (`engine/lib/phx/src/render/lod_mesh.rs`); 16-bit indices where they fit.
- [ ] **HmGui:** skip layout and drawing of widgets outside the screen or a clipped container;
      reuse unchanged widgets instead of clearing all layers; fold stable IDs into widget hashes
      (`engine/lib/phx/src/ui/hmgui/gui.rs`, `engine/lib/phx/src/ui/hmgui/container.rs`,
      `engine/lib/phx/src/ui/hmgui/widget.rs`).
- [ ] **Text:** a texture per large text block costs memory
      (`engine/lib/phx/src/ui/hmgui/text/text_data.rs`); reuse persistent `Tex2D` on edit when
      size matches; optimize `Atlas::flush` dirty region (`engine/lib/phx/src/render/font.rs`).
- [ ] **Distribution sampling** is O(n); use the alias method (`script/Core/Util/Distribution.lua`).
- [ ] **glam `scalar-math`:** check whether SIMD can be turned on without breaking the Lua FFI
      struct layouts (introduce 4-byte-aligned FFI wrapper structs for `Vec4`/`Mat4`/`Quat`).
- [ ] **Rust hot-path allocations & locks:** index `Profiler` scopes by ID
      (`engine/lib/phx/src/system/profiler.rs`), share `EventBus` `Payload` via `Arc` and index
      entity-targeted subscribers + replace `Vec::insert(0)`
      (`engine/lib/phx/src/engine/event_bus/bus.rs`), replace `FrameTimer` `HashMap` with fixed
      array, and avoid dummy `PhysicsWorld` alloc in `RapierWrapper::replace`
      (`engine/lib/phx/src/physics/wrappers.rs`).
- [ ] **LuaJIT hot paths:** hoist per-frame `require(...)` calls and migrate `WeaponCombatSystem`
      / `CameraSystem` off `Registry:iterEntities` coroutines to `view`;
      cache view models/timers in `StationTabs` instead of rebuilding/sorting
      every frame; preallocate scratch tables in `EnginePlumeSystem`, `AsteroidFieldSystem`,
      `NpcSystem`, and `RenderCoreSystem`; cache `ffi.typeof` in
      `engine/lib/phx/script/ffi_gen/EventBus.lua` / `script/Core/Util/PayloadConverter.lua`.

## 3. Engine robustness

- [ ] **Harden FFI inputs & buffers.** Validate nullable pointers / enum discriminants in
      `luajit-ffi-gen` instead of taking `&T`/`&mut T`/`Box<T>`/Rust enums directly
      (`engine/lib/luajit-ffi-gen/src/impl_item/generate_rust.rs`,
      `engine/lib/luajit-ffi-gen/src/enum_item/generate_rust.rs`), and replace single-slot
      `thread_local!` buffer overwrites in `static_string!` / `gen_buffered_ret`.
- [ ] **Fewer `unwrap()`s and panics** in `phx`, worst first: `engine/lib/phx/src/physics/`
      (replace raw `NonNull` pointers with arena indices), `engine/lib/phx/src/render/`, and
      the panic hook in `engine/lib/phx/src/engine/engine.rs` (`process::exit(1)` skips log
      flush). Return `Result`s; `engine/lib/phx/src/render/mesh.rs` asks for an error enum.
- [ ] **Remove `#[allow(unsafe_code)]`** where marked `TODO: remove`:
      `engine/lib/phx/src/physics/rigid_body.rs`,
      `engine/lib/phx/src/render/mesh.rs` (`get_vertex` aliasing UB),
      `engine/lib/phx/src/render/gpu/render_pass.rs` (`RenderPass_Alloc` raw `*mut u8`
      use-after-flush), `engine/lib/phx/src/system/mem_pool.rs`,
      `engine/lib/phx/src/system/memory.rs`, `engine/lib/phx/src/error.rs`,
      `engine/lib/phx/src/engine/engine.rs`, `engine/lib/phx/src/engine/task_queue/lua_worker.rs`,
      `engine/lib/phx/src/ui/hmgui/mod.rs`, and the `luajit-ffi-gen` tests.
- [ ] **Bad indices return silent defaults** in input state
      (`engine/lib/phx/src/input/button_state.rs`, `engine/lib/phx/src/input/axis_state.rs`,
      `engine/lib/phx/src/input/devices/gamepad/state.rs`); decide on errors or warnings.
- [ ] **Hanging worker threads** have no handling
      (`engine/lib/phx/src/engine/task_queue/worker_instance.rs`).
- [ ] **Intersection & math bugs:** `box_cast`/`sphere_cast` use `f32`, `ShapeCache::evict_all` misses
      scaled caches; `Quat::angle_between` (`NaN` acos) & `to_euler`/`from_euler` order mismatch;
      `Box3::intersects_ray` `inf * 0.0 = NaN`; `Rng::get_int` endpoint bias; `Profiler::sort_by`
      non-transitive comparator; `File::close` doesn't close FD and `write_str` ignores partial writes
      (`engine/lib/phx/src/system/file.rs`).
- [ ] **EventBus:** clean up `frame_stage_requests`/`current_message_request` on Lua error.
- [ ] **Unimplemented window and touch events** in `engine/lib/phx/src/engine/main_loop.rs`
      (`ScaleFactorChanged` doesn't notify renderer, `Resized` `try_resize` can drop final resize).
- [ ] **Window position:** `Automatic` and `Centered` do not work (`engine/lib/phx/src/window/mod.rs`).
- [ ] **Input:** only one device per type except gamepads (`engine/lib/phx/src/input/mod.rs`).
- [ ] **Lua error handler** does not print locals (`script/Core/Util/ErrorHandler.lua`); `Core.Call`
      vararg formatting bug (`script/Init.lua`).
- [ ] **Lua FFI `Type` hacks** (`script/Core/CFFI/Type.lua`) and `PayloadConverter.Cache`
      unbounded leak (`script/Core/Util/PayloadConverter.lua`).
- [ ] **ECS `DeepClone`:** `DeepClone` aliases native `cdata` (`script/Core/ECS/Registry.lua`,
      `script/Core/Util/Clone.lua`).

## 4. Rendering (wgpu)

Left over from the wgpu port (`doc/engine/wgpu-migration-gaps.md`, "Left after S11", and
`doc/engine/render-api-v2.md`, "What is not covered").

- [ ] `Tex2D::deep_clone` (`CopyTexture2DFromFramebufferByResource`) is a logged no-op. Nothing
      active calls it.
- [ ] Depth textures cannot be read back.
- [ ] No multisampling; `MirrorClamp` behaves as clamp-to-edge; wireframe needs
      `POLYGON_MODE_LINE`.
- [ ] The 16F fallback for adapters without `FLOAT32_FILTERABLE`/`FLOAT32_BLENDABLE` has never
      been run.
- [ ] Effect shaders that write only `outColor` leave other MRT attachments undefined.
- [ ] Procedural shaders built on `fract(sin(x) * 4137)` (planet ring, nebulae)
      change with the compiler's `sin`; replace with an integer hash.
- [ ] The window renders to an offscreen backbuffer and blits at present: one extra full-screen
      copy per frame.
- [ ] The stats dashboard's per-category timing is not collected on wgpu (gap 17).
- [ ] Untested: a lost or outdated swapchain, resizing with a pass open, shader hot reload
      (`tools/render_validation/hot_reload_probe.py` not run), the `GenerateMips` grow path on
      cube and 3D textures.
- [ ] 3D layer attachments use the whole volume view (`depth_slice`,
      `doc/engine/render-api-v2.md` S2 notes).
- [ ] Text rendering works around a 1-pixel shift from `swash`/`zeno`
      (`engine/lib/phx/src/ui/hmgui/text/text_render.rs`,
      `engine/lib/phx/src/ui/hmgui/text/text_data.rs`).
- [ ] **wgpu format & cache robustness:** avoid forcing `R32F`/`RGBA32F` down when only
      `FLOAT32_FILTERABLE` is present (`engine/lib/phx/src/render/thread/command_executor_wgpu.rs`);
      add scene-reset cache eviction (`engine/lib/phx/src/render/thread/command_executor_wgpu.rs`);
      validate copy/readback bounds (`engine/lib/phx/src/render/thread/command_executor_wgpu/tex.rs`,
      `engine/lib/phx/src/render/thread/command_executor_wgpu/readback.rs`); guard `VertexRing`
      1 MiB overflow (`engine/lib/phx/src/render/gpu/uniform_ring.rs`); guard comment/array edge
      cases in GLSL adapter (`engine/lib/phx/src/render/thread/command_executor_wgpu/shader.rs`);
      prune `HmGui::data` and `HmGui::scaled_fonts` (`engine/lib/phx/src/ui/hmgui/gui.rs`); gate
      `Renderer::swap_buffers` unsafe FFI bypass (`engine/lib/phx/src/render/thread/renderer_ffi.rs`).
- [ ] UI font caching (`script/Render/Cache.lua`).

### Planet generator overhaul

Replace the planet and moon looks with one modular, realistic generator. The concepts are in the
"Planet visual overhaul concepts" artifact. One PR per step, each with before/after captures
(`PlanetScene`, `PlanetShowcase` ruleset) and the GPU timings from the capture log.

**Design**
- **Bake once, shade cheaply.** Everything that does not move is baked when a body materializes,
  in `gen/planetbake` (one generator, an `archetype` per family) driven by a per-type *recipe*
  (`script/Shared/Rendering/PlanetRecipes.lua`, PlanetBake.lua). Behind a loading screen the
  cube generation already hands frames back between slices (`TexGen.pause`). Still to do: a
  low-resolution cube first, swapped for the full one. Per body:
  - `surface`: RGBA8, albedo RGB (square root) plus A = sea (the glint).
  - `detail`: RGBA8, object-space normal RGB plus A = what glows.
  - `clouds`: R8 at half resolution; giants have none.
  - Memory at 1024 is about the same as the older single RGBA16F cube (8 bytes per texel).
- **Modules** (`res/shader/include/planetgen/*.glsl`): integer-hash gradient noise, fbm/ridged/
  domain warp, continents, eroded mountains and biomes (`noise`, `terrestrial`: done); craters
  (`craters`: done, 4 scales with rims, peaks and fresh ejecta), sea and shelf, biome ramps
  (height × latitude × moisture), ice caps, mineral mottling, emissive layers (lava, fissures,
  cities, biolight), giant bands with vortices. A recipe turns modules on and weights them.
  `gen/planetbake` archetypes: terrestrial (land and sea, a frozen sea for Icy), arid, cratered,
  lava, giant, and for the exotics carbon, crystal, shattered, living and city (`cells`, `exotic`).
- **Recipes** (done): one per planet type and one for moons, drawn from the body's RNG, all drawn
  with `PlanetBaked` (`material/planetbaked.glsl`); `PlanetScene` draws a type from its seed. An
  eyeball's climate is drawn from where its star stands, not baked.
  No compatibility with the old looks.
- **Runtime shader** (`material/planetbaked.glsl`, shared with moons):
  - Lighting: albedo plus baked normal, ocean GGX glint from the mask, Lommel–Seeliger blend when
    airless (done), and limb darkening for giants (done).
  - Clouds (done): a two-phase flow-map drift (no smearing; each phase reads a new longitude, so
    the weather changes slowly), with the shadow from one offset sample.
  - Giants (done): bands drift on two phases by latitude, with up to 3 live storm swirls passed
    as uniforms (`planetgen/giant`).
  - Atmosphere (`include/planetgen/air`, done for baked planets): single scattering with the
    planet's shadow, Rayleigh/Mie density and haze per type, lit by the same star as the ground;
    the light path is the analytic Chapman optical depth, not a nested loop.
- **Quality (Low / Med / High)** (done), the Texture Quality setting in `UserSettings`. All three settings scale together, and there
  is a cheap path for bodies under ~75 px on screen (4 air samples, no cloud shadow):

  | Setting | Bake res | Clouds | Atmosphere samples |
  | --- | --- | --- | --- |
  | Low | 256 | still (they only turn with it), no shadow | 4 |
  | Med | 512 | full | 8 |
  | High | 1024 | full | 16 |

- **Budgets:** under 1 ms GPU on a mid-range GPU (GTX 1660 class) at 1080p with a planet filling
  the screen at High. Low holds 60 fps on an iGPU. No frame over 4 ms of bake work. Both are
  checked from `CAPTURE gpu_ms`.
- **Moon colour follows deposits** (done, `PlanetRecipes.moon`): the recipe maps a moon's resources to mineral palettes, for
  example iron to ochre, copper to teal and ice to pale blue-grey. Lightness differs too, and the
  scanner still labels it.

**Steps**
- [ ] PG7 Performance: High is over budget (1.0-1.4 ms of planet on an RTX 2080 Ti at 1080p, so
      about 2.8 ms on a GTX 1660), mostly the air at 16 samples; Low and Medium are 0.5 and
      0.65-0.9 ms. Make High cheaper, then check the budgets on a mid-range GPU and an iGPU.

## 5. Build, CI and tooling

- [ ] **Generated-bindings drift check:** fail CI if building `phx` changes
      `engine/lib/phx/script/ffi_gen` or `engine/lib/phx/script/meta/`.
- [ ] **Duplicate font crates:** `parley` 0.13 and `swash` 0.2 need different `skrifa`,
      `read-fonts` and `font-types` versions. Unify when `swash` accepts `skrifa` 0.49.
- [ ] **Release CPU target:** decide whether shipped x86_64 builds should target `x86-64-v2`.
- [ ] **Tests for pure logic:** `engine/lib/phx/src/math/` (intersections, octree, frustum planes)
      and golden tests for the FFI generator's Lua output.
- [ ] **Generator TODOs:** enum `repr` from `#[repr(...)]`, copyable-type marking, the
      `OUT_DIR` workaround (`engine/lib/luajit-ffi-gen/src/`).
- [ ] **HmGui tests** are disabled on Windows and macOS (`engine/lib/phx/src/ui/hmgui/mod.rs`).
- [ ] **Split large files:** `engine/lib/phx/src/ui/hmgui/gui.rs`, the wgpu executor.

## 6. Lua & Gameplay Correctness

- [ ] **Multi-system load:** avoid building system 1 before jumping when loading a save in another
      system (`Meridian:loadGame` in `script/States/App/Meridian/SaveAndLifecycle.lua`).
- [ ] **Scene teardown & gate sync:** clear player/world refs in `Meridian:endGame`
      (`script/States/App/Meridian.lua`) and tear down `reputationListening` closures
      (`script/States/App/Meridian/SaveAndLifecycle.lua`); sync jump gate positions with orbiting
      planets/rings (`script/Modules/Navigation/Managers/JumpGateGenerator.lua`,
      `script/Modules/CelestialObjects/Systems/OrbitalSystem.lua`).
- [ ] **Settings & core Lua utils:** fix `IOEx` `io.mkdir` (`script/Core/LuaExtensions/IOEx.lua`)
      and `InitFiles:writeUserInits` (`script/Core/Util/InitFiles.lua`); throttle
      `MemoryReporter` logging (`script/Modules/Profiling/MemoryReporter.lua`).
- [ ] `PlanetaryRingMotionComponent` and `CloudMotionComponent` subscribe to events themselves;
      move that logic into a system (`script/Modules/CelestialObjects/Components/Simulation/`).

## 7. Architecture & Modularity

- [ ] **Modularize `ContractBoard`:** replace `offer.kind` `if/elseif` chains with a per-kind
      handler table.
- [ ] **Separate engine subsystems & `internal`/`luajit-ffi-gen` boundaries:** replace `Engine_*`
      raw pointer callbacks with scoped subsystem borrows (`engine/lib/phx/src/engine/engine.rs`,
      `engine/lib/phx/src/engine/main_loop.rs`), pass `#[repr(C)]` settings across `meridian` ->
      `phx`, and decouple `luajit-ffi-gen` from hardcoded `phx` paths/`COPY_TYPES`.
- [ ] **Decouple generators from `_G`/ECS/GPU for Lua workers:** emit plain vertex/index/data
      buffers from procedural generators and instantiate `Mesh`/`Tex2D`/ECS on the main thread;
      retire `Namespace.Inline` global pollution.

## Done since the plans were written

For reference, so these don't get re-added:

- OpenGL removed; wgpu is the only renderer, on the render thread (`doc/engine/render-thread.md`).
- Render API v2 steps S2-S11, the glyph atlas and GPU timing per pass (G1).
- Belt cull in Rust with rayon (`engine/lib/phx/src/render/instance_field.rs`, D1).
- Lua worker plumbing fixes (`doc/engine/lua-workers.md` step plan B, step 2).
- The black main-game background: `Meridian` no longer uses the Legacy `GameView` path.
- One audio crate: `rodio` removed, `kira` kept (PR #1).
- CI cancels superseded PR runs; release packages include `doc/` (PR #1).
