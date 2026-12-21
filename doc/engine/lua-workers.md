# Lua Workers (TaskQueue): What They Can Do and Where They Fit

Status: analysis; step plan A is implemented (profiler scopes, the Rust `TargetSurface`, the cached
tracking config, the JIT back on), as are the worker plumbing fixes (step plan B, step 2).
The question was whether the TaskQueue's Lua workers make sense anywhere in the active code. The
answer: **in one place (procedural ship/station mesh generation)**. Everything else that costs time is either GPU work,
needs live game state, runs every frame, or is better done in Rust (with rayon where it is
data-parallel). Frame-time numbers come from `parallel-recording.md` (release, i7-6700K/GTX 1070).
Numbers marked *(est.)* are estimates from reading the code and were not measured.

## 1. How the worker system works today

**Structure.**
- `Engine` owns one `TaskQueue` (`engine/lib/phx/src/engine/engine.rs:28,175`). Lua reaches it as the
  global `TaskQueue` (`script/Main.lua:15`).
- A worker is N OS threads (`LTR-<name>`, `worker_instance.rs:290`) that share one unbounded crossbeam
  input channel and one output channel (`worker.rs:49-68`). That gives a fixed pool per worker type. A
  task goes to whichever instance is free, so instances cannot hold per-task state (no affinity).
  Ordering of results is not guaranteed with more than one instance.
- Engine (Rust) workers: only `Echo` exists (`worker_id.rs:431-437`, `task_queue.rs:33`). Adding a Rust
  worker means a new `WorkerId` variant plus a `Worker::new_native(name, n, Fn(IN)->OUT)`
  (`worker.rs:86-129`). Its IN/OUT can be any `Send` type, so it needs no `Payload`.
- Lua workers: `startWorker(name, scriptPath, n)` (`task_queue.rs`, thread body `lua_worker_body` in
  `lua_worker.rs`). Each instance creates a fresh LuaJIT state, runs the script and calls its global
  `Run` once per task, under `xpcall`: an error comes back as an error `TaskResult` with a traceback
  and the instance keeps running. The scripts start with `require('Init')`
  (`script/States/App/Tests/Workers/TestWorkerFunction.lua:4`), which loads all of `Core.*`, the
  structure and util namespaces and the libphx cdefs. So each instance has a startup cost *(est.
  tens of ms)* and is meant to live for the whole session.

**Data passing.**
- Only `Payload` values cross the boundary (`payload/payload.rs:5-36`): scalars, strings, typed
  arrays, and `PayloadTable`, an ordered string-keyed map (`payload_table.rs`). `Payload::Lua` (a
  VM-local cache index) is rejected in both directions (`TaskQueue::send_task`, `TaskQueue::task_result`).
- Send path: `PayloadConverter:valueToPayload` (`script/Core/Util/PayloadConverter.lua`) makes one
  FFI call per scalar or table field. Every number is sent as `F64` (LuaJIT has one number type). A
  sequence of booleans, numbers or strings becomes a typed array, copied twice: Lua table →
  `ffi.new` → Rust `Vec`; a mixed sequence is rejected. The Payload is moved through the channel,
  boxed, and handed to `Run` as an integer pointer (`run_task` in `lua_worker.rs`).
  `WorkerFunction.Create` (`script/Core/Util/WorkerFunction.lua`) hands that pointer to the Lua GC,
  converts it into a Lua value, calls the user function, converts the result back and returns a raw
  pointer that Rust re-boxes. A `Run` written without `WorkerFunction` must free its input itself.
- Receive path: `nextTaskResult` (never blocks) or `waitTaskResult(worker, ms)` → `TaskResult` →
  `payloadToValue`. Arrays are read in bulk through the element address (`Payload_Get*ArrayAddr`), with
  no per-element FFI calls or callbacks; the cost left is building the Lua table.

**What a worker may call.** `libphx.lib = ffi.C` (`engine/lib/phx/script/libphx.lua:253`), so a
worker can call the whole engine FFI. Which calls are thread-safe:
- Safe: pure value and object APIs, used on objects the worker owns. That covers `RNG`,
  `Vec*`/`Quat`/`Matrix` math, CPU-side `Mesh` building (`addVertex`, `addQuad`, `computeNormals`; the
  GPU resource is created lazily on first draw, `render/mesh.rs:168-201`), `SDF` from data, and
  `Log`. `Profiler` is safe too (`Mutex`, `system/profiler.rs:68`) but mixes the worker's scopes into
  the main thread's.
- Unsafe: anything that touches `Engine`, `Window`, `Input`, `Renderer`, `TexGen`, textures and
  shaders, the physics world, `EventBus` or HmGui. Fonts use `static mut FT` (`render/font.rs:138`).
- Objects cannot be handed back. `Mesh` wraps `Rf` = `Rc<RefCell<…>>` (`rf.rs:16`) and is `!Send`.
  `Mesh::new` takes its cache uuid from wall-clock nanoseconds (`mesh.rs:216-224`), so two threads can
  get the same uuid.

**Current users.** In active code, `script/Shared/Save/SaveGame.lua` (`ensureSaveWorker`,
`saveAsync`, `pollAsync`, `flushAsync`, `stopWorker`) runs a single-instance `SaveWorker` via
`TaskQueue` (`script/Shared/Save/SaveWorker.lua`, using `WorkerFunction.Create(processSave)`) to
offload save compression, CRC32, and atomic disk writes off the main thread. The worker test states
in `script/States/App/Tests/Workers/` (`WorkerTest.lua`, `WorkerBench.lua`, `SaveWorkerTest.lua`)
and `script/States/App/Workers/Echo.lua` also exercise `TaskQueue`.

**Limitations.**
1. Dropping the queue joins every instance. A worker stuck in a long task blocks shutdown
   (`worker_instance.rs`).
2. Integers cross as `F64` (exact up to 2^53), and only a sequence (`1..n` with no other keys) becomes
   an array; any other table is sent as a `PayloadTable`.

The plumbing bugs this analysis first found are fixed: `nextTaskResult` no longer blocks, the worker
tests point at `Tests/Workers/`, `startWorker` returns `nil` on failure and `sendTask` checks it, a Lua
error or a `nil` return in `Run` comes back as a result instead of ending the instance,
`tasks_in_progress` saturates instead of underflowing, and array results no longer leak callback
slots.

**Summary.** Lua workers are a coarse-grained job channel. They fit tasks that run for 10 ms or more,
are pure Lua, start from a small input such as a seed, and return a modest result. They cannot see
game state, cannot touch the GPU, and cannot return engine objects.

## 2. Candidate workloads, ranked

Ranked by (time saved × frequency) against cost and risk. "Frame" means it affects steady-state frame
time; "hitch" means a one-off stall at load or spawn.

| # | Workload (where) | Cost | Data in / out | Pure, deterministic? | Best fit | User-visible effect |
|---|---|---|---|---|---|---|
| 1 | **WeaponSystem testbed gameplay Lua**: per-mount target-point sampling `WeaponTrackingSystem.lua:500-531` → `getTargetPoint` `:417-441` → `WeaponSystem:sampleTargetPoint` `WeaponSystem.lua:142-212`; per-mount `getTrackingConfig` merge `WeaponTrackingSystem.lua:84-103` | **16.4-17 ms/frame Lua + 1.2-1.4 ms GC** (measured, whole testbed). Main suspect *(est.)*: ~26 mounts (13 socket pairs, `Testbeds/WeaponSystem.lua:47-330`) × a full scan of every target triangle (thousands per capital hull, ×2-3 passes) with a new `facingCandidates` table and a new `RNG` per call | Needs live bodies, tracks and surfaces | Deterministic, but tied to game state; results are needed in the same frame (`mount.body:setRot`) | **Neither workers nor threads. Fix the algorithm, then move to Rust if still hot** | Frame: up to ~10+ ms (est.) |
| 2 | **Belt cull** `AsteroidBeltRenderer.lua:339-475` | 2.9-3.5 ms/frame (measured, Benchmark) | 100k instances per frame | Pure | **Rust + optional rayon split** (plan D1 in `parallel-recording.md` §4.3, already scheduled) | Frame headroom (GPU-bound today) |
| 3 | **Procedural ship/station meshes**: `ShipGenerator.lua` and `StationGenerator.lua` → `script/Shared/Gen/Models/ShipModels.lua`, `script/Shared/Gen/Models/StationModels.lua`, and `script/Shared/Gen/Models/MeshBuilder.lua`, `CapitalHullGenerator.lua`, plus `HullMountDiscovery:discover` `:459` and `WeaponSystem:buildTargetSurface` `WeaponSystem.lua:102-135` | Unmeasured. *(est.)* 10-100+ ms per hull: procedural geometry assembly in Lua, then a per-vertex FFI scan (mitigated in part by variant mesh caching in `ShipGenerator.lua` / `StationGenerator.lua`). Runs at game start (stations, ships) and **at runtime on uncached testbed respawns** (`Testbeds/WeaponSystem.lua:1094-1146`) | In: seed, type, hull index (bytes). Out: vertex and index arrays (~0.2-2 MB *(est.)*) plus sockets | Pure given the seed, deterministic, no GPU | **Lua worker** (porting the procedural model builders to Rust costs too much), once a mesh handoff exists (§3) | Hitch: removes spawn and respawn stalls; overlaps load |
| 4 | **Belt generation**: `generateBeltAsteroids` `AsteroidBeltRenderer.lua:60-104` and the static-texture build `:110-150` (an `RNG.Create`, `Quat`, `Matrix` per asteroid) | *(est.)* 1-3 µs per asteroid → 20-60 ms for a 20k game belt (`SolarSystemVisualizer.lua:308`), 100-300 ms for Benchmark's 100k (`Benchmark.lua:41`) | In: params. Out: SoA floats (16 per asteroid) | Pure, deterministic per seed | **Rust** inside `InstanceField.Create` (D1), rayon over chunks if needed. A Lua worker would pay the array-return cost and still feed Rust | Load hitch |
| 5 | **Starfield** `Shared/Generation/Starfield.lua` (30-45k stars, `GenConfig.lua:30`; ~15 FFI calls plus several cdata allocations per star) | *(est.)* 20-60 ms at skybox creation (`Meridian.lua:385-399`) | In: an RNG state shared with the nebula stream. Out: a mesh (~4 vertices per star, ~1.5 MB) | Pure, but depends on the order of the shared RNG stream | **Rust** `Starfield.Generate(seed, count)`, which reseeds deliberately (a one-time visual change) | Load hitch |
| 6 | Asteroid LOD meshes `Core/ECS/Mesh/CelestialObjects/AsteroidMesh.lua:38-47` | GPU density (`TexGen.Volume`) plus Rust SDF meshing; **cached on disk** (`AsteroidMeshPool.lua:47-90`) | – | The CPU part (`SDF:toMesh`, `computeOcclusion`) is pure Rust | Leave it; a rayon split per LOD only if first-run time matters | First run only |
| 7 | Planet cube (~365 ms), nebula, IR map `Nebula1.lua`, `GenUtil.ShaderToTexCube` | **GPU** | – | Uses the GPU | Not workers. Optimise on the GPU (G1) or spread over frames | Load hitch |
| 8 | Universe/system generation `UniverseManager.lua:43-215` | Dozens of entities *(est. ≤ a few ms)*; creates ECS entities (game state) | – | Logic is pure, but its output *is* the registry | No | None |
| 9 | Economy and AI | **Active** in `script/States/App/Meridian.lua` (`ProductionSystem`, `MarketSystem`, and `Modules.NPC`, including `Wanted`, `Reputation`, `Polities`, `Factions`) | Tightly coupled to live simulation/ECS state | Coarse ticks, stateful | Keep on the main thread today; future: Rust, or snapshot-based worker jobs if tick cost grows | Keeps simulation state consistent without marshalling overhead |
| 10 | Pathfinding/autopilot `AutoPilotSystem.lua:136` | Direct steering, no search | – | – | No | None |
| 11 | Save/load `script/Shared/Save/SaveGame.lua` + `SaveWorker.lua` | **Active** (`Meridian.lua` loads `SaveGame`; `SaveGame.saveAsync` captures and encodes state on the main thread and dispatches disk writes to `SaveWorker`) | In: path + encoded `metaBytes`/`raw` `U8Array` payloads. Out: `{ ok, problem, path }` | Pure file I/O once encoded | **Already on `TaskQueue`** (`SaveWorker.lua`, 1 instance, polled via `SaveGame.pollAsync` / flushed via `SaveGame.flushAsync`) | Avoids main-thread disk-write hitches on save |
| 12 | Planet terrain chunks (the "landable planets" plan; no such doc is in this repo) | Future, per-chunk meshing with heavy noise | In: chunk key and seed. Out: vertex buffers | Pure | **Rust workers** (rayon or a dedicated pool), output written straight into GPU-upload buffers. Lua workers are wrong here: the marshalling cost and no shared noise code | Streaming without frame drops |
| – | SolarSystemPlayable gameplay Lua | 0.74 ms/frame (measured) | – | – | Nothing worth offloading | – |

## 3. Recommendation

**Where Lua workers make sense:** only for coarse, seed-driven procedural generation that is already
written in Lua and too large to port. Ship, station and hull generation (#3) is the one such case in
active code. Universe logic is too cheap, nebula and planet generation are GPU work, and belt and
starfield generation are small loops that belong in Rust.

**Where Rust is better:**
- The WeaponSystem hot path (#1). It is per-frame, tied to game state and needed in the same frame.
  Fix the algorithm first; move it to a Rust `TargetSurface` if it is still hot. This is L1 from
  `parallel-recording.md`.
- The belt cull and belt generation (#2, #4): Rust `InstanceField`, plus rayon for the cull (D1).
- The starfield (#5) and future terrain chunks (#12): Rust functions, with rayon for terrain.
- For any new data-parallel Rust job, use rayon or `Worker::new_native` with typed `Send` IN/OUT, not
  `Payload`.

**What not to do:**
- No per-frame tasks. Each round trip costs a channel hop, conversion of the payload in both VMs, a
  boxed allocation, and up to a frame of latency. For anything under ~1 ms of work the overhead
  exceeds the gain.
- Do not call `waitTaskResult` on the main thread except where a stall is intended; poll
  `nextTaskResult` (it never blocks) once per frame instead.
- No jobs that need ECS entities, rigid bodies, the physics world, the renderer or `TexGen`.
- Do not return very large results as Lua tables: decoding is bulk, but building the table still
  costs per element. Do not pass `Mesh` or other `Rf` objects between threads.
- Do not start workers on demand (VM plus `Init` per instance). Start them once at boot, sized
  `min(2, cores-2)`.

### Step plan A: WeaponSystem hot path (biggest win, no threads)

1. **(S, done)** Confirm the suspects. Every Lua event handler is now its own profiler scope
   (`Lua.<Subscriber>.<Event>`, in `ffi_ext/EventBus.lua`: the subscriber's class name and the event),
   and each step of the sim loop has one (`Sim.*` in `Meridian:onStateSim`), so the frame's Lua
   cost is split per system in `/profile.json` without a build flag.
2. **(S, done)** `buildTargetSurface` no longer walks the mesh in Lua: it builds a Rust
   `TargetSurface` (`engine/lib/phx/src/render/target_surface.rs`), which holds the triangles, their
   normals and a cumulative-area CDF. A sample is one facing pass plus a binary search, with no Lua
   tables, no candidate list and no `RNG` object (the seed drives a SplitMix64 stream in Rust).
   Deterministic per seed, but not the same points as the old Lua sampler.
3. **(S, done)** `getTrackingConfig` is cached per turret (weak-keyed, invalidated when the weapon or
   a fitted module table changes), instead of six table walks and a fresh table per mount per frame.
4. **(M, done)** The sampling itself is the Rust call in step 2 (`TargetSurface:sample(seed, time,
   view, minFacingDot, amp, freq, out)`), which writes its result into one reused FFI buffer. Still
   open: a batched per-battery line-of-sight call, and re-profiling the Lawless combat scene to
   record the new numbers in `parallel-recording.md`.
5. **(S, done)** The JIT is on everywhere again, macOS ARM64 included (`script/Init.lua`), with
   `MERIDIAN_JIT=0` to turn it off.

### Step plan B: worker-based ship generation (only if the measurement justifies it)

1. **(S)** Measure first. `ShipGenerator.lua:41ff` already has `Gen.Ship*` profiler scopes; add scopes
   for `HullMountDiscovery:discover` and `buildTargetSurface`. Continue only if a spawn costs more
   than ~20 ms.
2. **(S, done)** Fix the plumbing: a non-blocking `next_task_result` (`try_recv`); NULL checks in
   `ffi_ext/TaskQueue.lua` `startWorker`/`sendTask`; `xpcall` around `Run` so that a failure comes
   back as a `TaskResult` error and the thread survives; the stale test paths; bulk array access
   (`Payload_Get*ArrayAddr`) instead of `ForEach` callbacks.
3. **(M)** Add a `Send` mesh payload (`Payload::MeshData { vertices: Vec<Vertex>, indices: Vec<u32> }`)
   and `Mesh.FromPayload` on the main thread. Only plain `Vec`s cross threads, never `Rf`.
4. **(M)** Add the worker script `script/Workers/ShipGen.lua`: `require('Init')` plus the Legacy
   generator modules, `Run({seed, type, hull}) → {mesh, sockets, surfaceCDF}`. Doing surface and mount
   preprocessing in the worker as well removes the second per-vertex scan on the main thread.
5. **(S)** Add `ConstructManager:createTargetAsync`. The testbed's 3-4 s respawn delay
   (`targetRespawnDelay`) hides the latency; at game start, send all station and ship jobs before
   planet and nebula GPU generation so the two overlap.
6. **(S)** Determinism gate: for 50 seeds, a hash of the worker-generated vertices must equal the
   main-thread result, and a test must exercise the worker restart/error path.
