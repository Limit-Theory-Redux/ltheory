# Many ships, always smooth

A star system should hold 500 to 2,000 ships, in a galaxy of up to thousands of systems, and the game
should feel smooth all the time while it does: near the player's ship, and later in an RTS view
where the whole system is on screen and its fleets are commanded at once. This page sets out the rules the simulation and rendering follow to
get there, what the game has today, what it costs, what other games with huge unit counts do, and
the work planned from it.

## The rules

1. **Thin out decisions, never motion.** An AI or economy decision that lands a few frames late is
   invisible, so decisions may be spread over frames, staggered, queued or sent to a worker. A
   ship's motion on screen may not step: whatever rate a ship is simulated at, it is drawn where it
   is at this frame's time.
2. **Motion as a function of time.** A ship nobody is fighting flies a planned path (segments with
   known start and end times), and where it is at any moment is a formula, not the sum of per-frame
   steps. It costs nothing between the path's events and is exact at any frame rate, so it can be
   evaluated for every ship every frame, on the GPU if need be.
3. **Fidelity changes without a jump.** A ship that goes from its path to full physics starts from
   the path's exact position, velocity and heading at that moment; one that goes back gets a path
   fitted to its current state. Separate thresholds for the two directions keep a ship at the edge
   from going back and forth.
4. **Attention follows the screen, not the distance to the player's ship.** What a ship is worth
   simulating and drawing in detail is how big and how important it is on screen, and whether a
   fight involves it. A budget hands out full detail by that rank: there is no fixed radius where
   quality drops (X4's out-of-sector stutter is what that looks like).
5. **The same rules at every level.** A coarse fight uses the same weapon definitions and damage
   rates as a close one, in bigger steps; its outcome is checked against the detailed fight's.
6. **Spikes stay out of the frame.** Spawning, mesh building and garbage collection run under the
   frame budget (`FrameScheduler`) or on workers (`TaskQueue`). Performance is judged by the
   frame-time spread (95th and 99th percentiles, hitches), not by averages. The Lua garbage collector
   never runs by itself: `GcPacer` steps it once a frame, within a share of the frame's time that has an
   upper limit however much garbage a load left. Only a game that keeps allocating more than that share
   collects gets a larger one, so that the heap stays bounded, and the log says so. Code that steps it elsewhere uses `GC.Step`, which stops
   it again before anything allocates.

## One system live, the galaxy in numbers

A galaxy has up to thousands of systems, each with its fleets, trade and wars, and the player is in
one of them. Per-ship simulation, even at its cheapest, cannot run thousands of systems at once, so
the galaxy runs in two tiers (`strategy.md`, `history.md`):

- **The live system** is entities: ships, stations, captains, physics. The rules above are for it,
  and its 500 to 2,000 ships are this page's target.
- **Every other system** is the history's: each faction's holdings, fleets and market there as
  numbers, stepped a model year at a time (a year is 8 game hours) by processes that cost a few
  operations per system, good and link. Thousands of systems cost milliseconds a year, and the
  model is plain data, so it runs on any Lua state, a worker's included.

The tiers meet at the live system: arriving seeds it from the history as it is then
(`Genesis:seedSystem`), every tick (600 s) its facts go into the history and the history's decisions
come back as directives, and leaving writes its last facts in. The rules carry over:

- **The same rules in both tiers** (rule 5): a fleet's strength, a battle's losses and a route's
  trade in the history follow from the same definitions as the live game's, and are checked against
  what live systems produce, so a system plays out alike whether the player is in it or not.
- **Numbers, not ship records**, outside the live system: a fleet is counts by kind. A ship keeps its
  own identity there only when something needs it (the player's ships, a mission's target, a named
  captain).
- **Any step size, the same history.** The model runs in years when it builds the past before a
  game (thousands of years in minutes), but while the game is played the other systems must move on
  in steps as fine as the game needs (minutes, say, not necessarily seconds): a war front advancing,
  a convoy arriving, prices drifting, not one lump every model year. Every process steps by any
  fraction of a year and comes out the same at any step: amounts change by rate times step, a chance a year becomes the
  chance of the step (`1 - (1 - p) ^ step`), and what takes time (a fleet's travel, a siege) is a
  scheduled end time, not a count of steps. Today only the market (`continuous`) steps by fractions.
- **Work where something happens.** Fine steps for thousands of systems are affordable only if a
  quiet system costs nothing between its events: each system keeps the time of its next event (an
  arrival, a decision due, a battle's next round) in a time-ordered queue, a step handles the events
  that are due, and rates (production, prices) are evaluated at the time they are read instead of
  being added up every step.
- **The player's assets everywhere.** The player keeps dealing with what they own in other systems
  (giving fleets orders, running stations, trading, seeing how things stand) without being there. So
  their ships, stations and fleets keep their identity in the coarse tier, take orders there that it
  carries out (move, patrol, trade, build), and report back. What the player knows of a far system
  may travel over data links and be as old as the transmission takes: their view of it is the last
  report with its time, and an order arrives after the delay. The coarse tier keeps the truth; the
  delay only shapes what the player sees and when their orders land.
- **Spikes out of the frame**: a model year runs as a scheduler task now, paused between processes
  and every few hundred systems; with thousands of systems it moves to a worker whole, with the live
  system's facts going in and its decisions coming back as messages.
- **Arrivals without a hitch**: seeding a system builds its stations and ships under the frame budget,
  the far ones as data first (presence), so the jump's arrival is the only place it may cost time.

An RTS view of another system, or of two at once, would make each of them live, so new live-tier
code keeps its state per system rather than global, leaving room for more than one live system if
the budget allows it.

## What there is today

- **Presence** (`presence.md`): a far ship is data, not a physics construct. `DormantShipSystem`
  flies its head order straight, at the speeds a flown ship has on the way, and steps the virtual ships in turn, a
  share of them each frame along straight legs, so a virtual ship within `showRange` of the camera
  is drawn (a dot there) and moves smoothly. Fights nobody watches go virtual too and are fought by
  rates (`DormantShipSystem:fight`), shield first, calibrated against the same battle in the scene
  (`Testbeds/Battle`, `LTHEORY_BATTLE_TWIN=1`); a fight the camera reaches comes back a few ships a
  frame, nearest first, from the hull and shields the rates left (rule 5).
- **Workers** (`workers.md`, `doc/engine/lua-workers.md`): the captains' job planning
  (`JobPlannerWorker`), navigation estimates (`NavEstimateWorker`), system planning and hull
  generation run off the main thread.
- **`FrameScheduler`**: coroutine work under one per-frame budget (`checkpoint`).
- **Asteroid belts** (`asteroids.md`, `render/instance_field.rs`): tens of thousands of rocks,
  culled by chunk in Rust (in parallel), a level of detail picked per rock by its size on screen,
  and one instanced draw per level. This is the shape ships' far rendering should take.
- **Ships** go through the scene list (`render/gpu/scene_list.rs`): culled and sorted in Rust, but
  one draw per mesh per ship. The ships of one hull design (a faction builds a kind of ship in
  `designsPerKind` designs) already share its mesh, collision shape and sockets (`ShipGenerator`
  builds a design once while a ship of it is alive), so drawing them instanced needs no new meshes.
- **Far bodies are dots** (`Config.render.farDots`, `SceneList:setDots`): a ship, station or rock
  whose bounding sphere covers a pixel or two gets no transform and no scene items; `addBodies`
  keeps it as a dot of its footprint, lit by the star, and the alpha pass draws the frame's dots in
  one batch. A body becomes a dot below one radius in pixels and turns back above a larger one, so
  one at the threshold doesn't flicker.
- **Bodies fade, not pop** (`Config.render.fade`, `SceneList:setFade`): the scene list keeps each
  body's presence from frame to frame (by its rigid body). A body that appears (built, woken) fades in,
  and a switch between its mesh and its dot cross-fades the two over the fade's time: the mesh's
  share goes to the shaders as `drawScale.y`, where the opaque materials drop that share of their
  pixels by a still screen-space dither (`include/fade.glsl`, no blending or sorting, the G-buffer
  intact), and the dot's to its alpha. While the game is paused or in slow motion (photo mode) the fades run by
  the clock (`RenderCoreSystem:viewTime`). A dot has the body's size, so a body suddenly near (a jump, a teleport)
  shows as its mesh at once rather than fading out of a large flat square. A body behind the eye keeps its
  presence, so turning round
  shows what was there; one not seen for a frame is gone, and fades in if it comes back. An entity
  that takes the place of something already drawn shows at once (`RenderComponent:appearAtOnce`,
  `SceneList:showNow`): a field's rock turned into a body, a ship's wreck.
  An asteroid field's rocks switch level of detail the same way, without state: a rock just above a
  level's threshold (`Config.render.belt.lodBlend`) is listed in both levels with complementary fade
  codes in its index's top bits (`InstanceField:setLodBlend`), and the shader keeps each mesh's share of
  the pixels by the same dither, so each pixel comes from one of the two.
- **Measuring**: `LTHEORY_PROFILE_SUBSCRIBERS` (Lua time per system and section, `SubscriberProfile`),
  `LTHEORY_GPU_LOG` (GPU time per pass, `GpuTimingLog`) and `LTHEORY_FRAME_LOG` (frame-time
  percentiles and hitches, `FrameTimeLog`), all in seconds between reports. `LTHEORY_HITCH_LOG=25`
  (`HitchRecorder`) names what made a single frame long: each frame over that many milliseconds and
  over twice the median is logged with the systems that took the most, the sections they mark, what
  they allocated, the event loop's time outside them, the wait for the render thread, what the Lua
  compiler did (`JitWatch`: the traces it compiled, and whether it had just dropped all its code, after
  which every system runs slower for a while), how much of the frame the main thread had a processor
  and, on Linux, how fast that core ran (`CpuClock`: a power-saving governor makes everything slow at
  once), and the render thread's own times in the frames after it. `LTHEORY_GC_LOG=1` (`GcPacer`) logs every cycle of the Lua
  garbage collector: the heap before and after, its time, its longest slice of a frame and its longest
  single step. The [benchmark tour](benchmark-tour.md) (`Perf/Tour`)
  runs the game through its heaviest places and reports each part's frames, hitches and memory.

## Where the time goes

Measured with the tools above, the shape of the cost holds whatever the machine; the milliseconds
don't (numbers from one machine belong in a PR or an issue, next to how they were taken):

- **Far ships** cost bookkeeping, not motion: moving the virtual ones, their captains' economy and
  their orders, a few microseconds each. Decisions taken all at once (the dormancy check, the
  captains' job snapshot) made spikes until they were spread over frames (#633).
- **Ships near the camera** cost drawing and labels: scene lists, transforms, effects. Bodies that
  can't reach a shadow cascade are no longer collected as casters (#633).
- **A fight near the camera** is the hardest part of many ships: its weapons are Lua per turret
  (turret tracking, firing), far more than its physics or flight. Shots in flight are one batch in
  Rust (`ShotField`, step 10). Step 10 below.
- **The history** is cheap per model year and runs within the frame scheduler's budget; its work is
  stepping at any size (step 8), not raw cost.
- **Frame-time spread** grows faster than the median as ships are added: the slow frames are what a
  player feels, so steps are judged by p95, p99 and hitches.
- **Background mode** (`LTHEORY_BACKGROUND`) throttles the hidden window's presentation: its frame
  times are not the player's, and the GPU's share needs a run with the window shown.

## What other games do

What their developers have written, and what it means here. Where a source is a community account
rather than the developer's, it says so.

### Motion and update rates

- **EVE Online** runs each system's space simulation (Destiny) at one tick a second, in pre-tick,
  evolve and post-tick phases ([Drakes of Destiny 1](https://www.eveonline.com/article/fixing-lag-drakes-of-destiny-part-1-1)).
  The same deterministic simulation runs on the server and on every client for the objects near it,
  a tick or two apart, and ships move by commands (approach, orbit, keep at range, align, warp), so
  clients draw smooth motion between ticks ([Facing Destiny](https://eveonline.com/article/facing-destiny)).
  One second was kept to hold network traffic down in big fights
  ([The Power of Pretty](https://www.eveonline.com/news/view/paint-your-ship-red-and-make-it-faster)).
- **Supreme Commander** simulates at a fixed 10 Hz (a tick must finish within 100 ms) and draws at
  the frame rate, placing units between ticks
  ([Synchronous RTS engines](https://www.gamedeveloper.com/design/opinion-synchronous-rts-engines-and-a-tale-of-desyncs)).
- **Planetary Annihilation** simulates at 10 Hz and makes every value a curve over time (linear,
  step or pulse keyframes from an object's birth to its death); a keyframe is written only when the
  value changes, so a unit doing nothing new costs nothing, and any moment can be drawn from the
  curves alone ([The Tech of Planetary Annihilation: ChronoCam](https://www.forrestthewoods.com/blog/tech_of_planetary_annihilation_chrono_cam/)).
- **Total War: Warhammer II** keeps logic and display apart: logic works out what comes next while
  the display draws the present
  ([Designing Warhammer II for massive battles](https://www.gamedeveloper.com/design/designing-i-total-war-warhammer-ii-i-to-handle-tons-of-units-and-massive-battles)).
- **Factorio** moving robots keep their intention (where they go, when they get there) and are
  drawn interpolated, with a real update every 20 ticks while moving and every 60 while still: 10-25%
  faster on robot-heavy saves ([FFF #421](https://factorio.com/blog/post/fff-421)).
- Ours: rules 1 and 2 are these games' common ground. Paths written only when they change (PA's
  keyframes) and evaluated per frame are smoother than a 10 Hz or 1 Hz tick, and need no network.

### Not touching what doesn't change

- **Factorio** keeps an active list (an intrusive linked list): an idle machine leaves the update
  loop and wakes on an event; idle roboports went from about 1 ms to 0.025 ms a tick
  ([FFF #204](https://www.factorio.com/blog/post/fff-204), [FFF #421](https://factorio.com/blog/post/fff-421)).
  A belt is one transport line storing the gaps between its items, so only the gaps at its ends
  change: item movement got 50 to 100 times faster ([FFF #176](https://cf-www.factorio.com/blog/post/fff-176)).
- **RimWorld** runs things every tick, every 250 (rare) or every 2,000 (long), each staggered by its
  id so a kind's work spreads over the ticks
  ([HugsLib tick scheduling](https://github.com/UnlimitedHugs/RimworldHugsLib/wiki/Custom-Tick-Scheduling),
  [RimWorld wiki: ticks](https://rimworldwiki.com/wiki/Ticks)).
- **Stellaris** moved its late-game cost (population jobs) to on-demand recalculation and, in 4.0, to
  population groups whose output is computed once per planet
  ([dev diary 170](https://admin-forum.paradoxplaza.com/forum/developer-diary/stellaris-dev-diary-170-performance-and-other-technical-issues.1335134/latest),
  [PCGamesN on 4.0](https://www.pcgamesn.com/stellaris/4-0-population-rework)).
- Ours: captains and orders decide on events from a time-ordered queue (rule 1), staggered by id
  where a check must repeat. Many ships doing one thing together (a convoy, a patrol wing) can be
  one simulated group whose members are drawn from its path.

### Where the time actually goes

- **EVE** found physics under 10% of Destiny's time: working out which clients hear about which
  objects, and serializing it, was the cost. Building those lists once per bubble instead of per
  observer, and serializing once, fixed it; after that inventory and damage were the largest costs.
  A lower physics rate and multithreading were rejected as levers
  ([Drakes of Destiny 2](https://www.eveonline.com/article/fixing-lag-drakes-of-destiny-part-2-1)).
- **Factorio** found its update loop bound by memory, not computation: running trains, power and
  belts in parallel was slower than in series (cache traffic from writes), and threading the power
  network cut 0.5 ms to 0.39 ms for 15% CPU instead of 0.5%. Read-only work (preparing the render)
  threads well ([FFF #215](https://factorio.com/blog/post/fff-215), [FFF #421](https://factorio.com/blog/post/fff-421)).
- **Dyson Sphere Program** staged its logic frame over worker threads with work stealing and cheap
  stage handovers (about 6.5 µs), taking it from 22 ms to 11.7 ms
  ([GPUOpen: DSP multithreading](https://gpuopen.com/learn/dyson-sphere-program-new-multithreading/)).
- Ours: measure before moving work. Here too the far ships' cost is bookkeeping (looking up a
  captain's ship, tables per order), not the motion; workers take read-only snapshots and send back
  answers, as the job planner does.

### Detail levels and fights nobody watches

- **Assassin's Creed Unity** drew crowds of up to 10,000 with at most 40 full AIs and 120 detailed
  models, swapping pooled cheap and detailed NPCs, the crowd running a simplified brain
  ([GDC 2015: Massive Crowd on Assassin's Creed Unity](https://www.gdcvault.com/play/1022141/Massive-Crowd-on-Assassin-s)).
  **Kingdom Come: Deliverance 2** keeps its AI level of detail out of the scripts' sight, so behaviour
  is written once ([GDC: Supporting Thousands of NPCs](https://gdcvault.com/play/1035718/Supporting-Thousands-of-NPCs-in)).
- **X4: Foundations** runs ships outside the player's surroundings in a simplified low-attention
  mode; a forum moderator explains that in high attention each turret group picks its own target,
  which is why the same fight can come out differently in the two modes
  ([Steam discussion](https://steamcommunity.com/app/392160/discussions/0/603017124189846200)).
- **Starsector** resolves fights the player doesn't fly with a separate turn-based abstraction
  ([Automatically resolving combat](https://fractalsoftworks.com/2011/11/09/automatically-resolving-combat)).
- Aggregate (Lanchester-type) combat models match a detailed simulation only when their rates are
  calibrated against it ([RAND MR-189](https://www.rand.org/pubs/monograph_reports/MR189.html),
  [National Research Council](https://nap.nationalacademies.org/read/5869/chapter/19)).
- Ours: a budget of full-detail ships ranked by what is on screen (rule 4), the level hidden from
  the captains' code, and coarse fights calibrated against detailed ones in tests (rule 5), never a
  separate model with its own rules.

### Overload

- **EVE**'s Time Dilation slows the game clock so the server's work stays bounded; a 1,600-ship
  fight ran at roughly 5% to 60% speed through its phases
  ([Introducing TiDi](https://eveonline.com/article/introducing-time-dilation-tidi)).
- Ours: the last resort (plan, step 9). In single player it reads as slow motion, not lag.

### Drawing many

- **Mass battle games** (Ultimate Epic Battle Simulator and similar) don't document their methods;
  the common account is baked vertex animation plus GPU instancing and little per-unit CPU work
  ([Unity forum](https://discussions.unity.com/t/how-does-uebs-get-a-million-troops-on-the-field-simultaneously/661025),
  [Unity: rendering at scale](https://unity.com/blog/rendering-at-scale-efficient-strategies-for-massive-object-counts)).
  Ships are rigid, so instancing alone fits them.
- **Ascent: The Space Game** keeps its buildings as data and merges the visible ones into a handful
  of meshes, taking a 52,474-building colony from about 15 to 60 fps
  ([52,000 buildings at 60 fps](https://gamedeveloper.com/design/52-000-buildings-60-frames-per-second)).
- **Total War: Three Kingdoms** picks a unit's level of detail by its triangles' size on screen
  ([Intel: instancing in Three Kingdoms](https://www.intel.com/content/dam/develop/external/us/en/documents/instancing-and-oit-in-total-war-three-kingdoms.pdf)).
- **GPU-driven rendering**: a compute pass culls the instances and writes the draw arguments, and
  the draws read them without the CPU
  ([Vulkan multi-draw indirect sample](https://docs.vulkan.org/samples/latest/samples/performance/multi_draw_indirect/README.html),
  [Bevy's GPU culling on wgpu](https://github.com/bevyengine/bevy/pull/12673/commits)).
- **Impostors**: far objects drawn as pre-rendered views on a quad
  ([octahedral impostors](https://smailikhappy.github.io/posts/Octahedral_imposters/)).
- **GPU simulation** of simple agents (flocking on a uniform grid) reaches hundreds of thousands
  ([GPU boids](https://otaviopeixoto1.github.io/portfolio/GPUBoids)); it suits simple behaviour,
  not the captains' decisions.

### What the engines do, and what each GPU API allows

- **Bevy 0.16**, on wgpu, keeps every transform in one GPU buffer, re-uploads a material only when it
  changes, and draws from a handful of lists; on Vulkan and DX12 the GPU culls and decides the draw
  count. On Metal, its platform table gives GPU transforms but neither multi-draw nor GPU culling,
  and bindless only with lower limits ([Bevy 0.16](https://bevy.org/news/bevy-0-16/)).
- **wgpu on Metal**: `MULTI_DRAW_INDIRECT_COUNT` is DX12 and Vulkan only, and the Metal backend runs
  `multi_draw_*_indirect` as a loop of single indirect draws on the CPU; `INDIRECT_FIRST_INSTANCE` is
  supported ([wgpu `Features`](https://docs.rs/wgpu-types/latest/wgpu_types/struct.Features.html),
  [wgpu-hal Metal commands](https://docs.rs/crate/wgpu-hal/29.0.1/source/src/metal/command.rs)).
- **Unreal Mass** gives each entity a significance (0 to 3) that picks its simulation rate, its
  representation (full actor, cheap actor, instanced mesh or none) and its network detail apart from
  each other, with distances and a cap of entities per level
  ([Unreal: Mass Gameplay](https://dev.epicgames.com/documentation/en-us/unreal-engine/overview-of-mass-gameplay-in-unreal-engine)).
- **Octahedral impostors** blend the three nearest pre-rendered views, so turning one doesn't pop.
- Ours: the game runs on Windows (DX12, Vulkan), Linux (Vulkan) and macOS (Metal), so the base path
  is one every backend has: one instanced draw per hull design and level of detail, culled on the
  CPU in Rust the way belts are (`InstanceField`), from instance data kept in a GPU buffer and
  updated only where it changed. That is a few dozen to a hundred or so draws for the whole system.
  Faster paths are picked per adapter by its features, never assumed: where
  `MULTI_DRAW_INDIRECT_COUNT` exists (DX12, Vulkan) a GPU culling pass can write the draws and their
  count; on Metal the same pass feeds one indirect draw per bucket. Simulation and representation
  levels are picked apart, as Mass does (rule 4).

### Frame pacing

- A time budget per frame for AI and navigation work keeps it from taking the frame: Havok's
  navigation starts around 3 ms ([Havok: asynchronous navigation](https://www.havok.com/blog/asynchronous-navigation-processing/)).
- Lua's incremental collector is tuned by its pause and step multiplier, and `collectgarbage("step")`
  runs a step on demand ([Lua 5.1 manual](https://www.lua.org/manual/5.1/manual.html#2.10)), so
  collection can be given a slice of each frame instead of arriving as a hitch.
- Ours: `FrameScheduler`'s budget for main-thread work; reused tables in per-frame code; the frame
  log's hitch count as the check, and the hitch log to name each hitch's cause.

## The plan

In order; each step is measured with the logs above, by its frame-time spread.

1. **Measure** GPU time, draw calls and frame-time percentiles at 0 and 500 ships, and with a fight
   near the camera.
2. **Instanced ships**: the scene list draws the ships of one design in one instanced draw.
3. **Far ships as dots or impostors** through an `InstanceField`-like path in Rust (cull, pick the
   level by size on screen, one draw per level).
4. **Paths for far ships** (rule 2), evaluated per frame (later in the vertex shader), with the
   handover of rule 3, replacing the stepped mover. Done for the straight legs of `DormantShipSystem`
   (`presence.md`): moved every frame, decided every few frames and at a leg's end.
5. **Decisions off the frame**: captains and orders decide on events from a time-ordered queue,
   staggered, or under the scheduler's budget; each captain's ship cached instead of looked up
   every frame; no per-order tables built every frame.
6. **Coarse fights** for fights not seen up close: formula hits per weapon cycle from the same
   definitions, checked against detailed fights (rule 5). Done for virtual ships
   (`DormantShipSystem:fight`, calibrated with `Testbeds/Battle`'s twin).
7. **GPU culling**, for thousands of ships on screen in the RTS view, if CPU culling (step 3) is
   measured short: a compute pass writing indirect draws, with a GPU-chosen draw count where the
   adapter has it (DX12, Vulkan) and one indirect draw per bucket where it doesn't (Metal).
8. **The history at any step**: every process steps by fractions of a year and gives the same
   history at any step, quiet systems wait on their next event, the model runs on a worker, and its
   fleets, battles and trade are checked against live systems (the rules of both tiers, above).
   The design, built in this order:
   - **The check first.** `Strategy/StrategyModelTest` (`stepping`) runs one start on by a year, a
     tick (1/48 year) and a tenth of a tick, and compares the histories: the share of systems with
     the same owner, and the factions, stations, fleets, people, treasuries, wars declared and events
     (`LTHEORY_STRATEGY_STEP_YEARS` sets the span, `LTHEORY_STRATEGY_STEP_SEED` the seed). Done, with
     the next three ([history.md](history.md), "At any step").
   - **Chance as hazard.** A chance event (a colony, a foothold, a secession, a branch, a plague, a
     ruler's death or murder) draws against `chance × years` each step today, so the random numbers
     are spent by the step count and two step sizes part ways at the first draw. Instead, each subject
     (a faction, a ruler, the galaxy for plagues) keeps a hazard sum and a threshold drawn from a
     random stream of its own (the model's seed, the subject, the kind of event): a step adds the
     event's rate times its years to the sum, and the event happens when the sum passes the
     threshold, which is then drawn again. The same seed gives the same events at any step, within
     the step; what an event picks at random (a name, a system) comes from the same stream.
   - **Rates in closed form.** Every amount that changes over time (earnings and tax, people,
     research, fleets' upkeep and losses, tension and weariness, a battle's losses and takes, the
     market) changes by its rate times the step, in the closed form where there is one (a growth
     toward a target by `1 - exp(-k·dt)`, a decay by `exp(-k·dt)`), so two half steps come to one
     whole step when nothing else changes.
   - **Thresholds where they are crossed.** A decision that follows from an amount passing a line (a
     war at `warAt`, a treaty at `peaceAt`, an era at its research, a collapse after `collapseYears`
     broke, a station once the treasury pays for it, a system changing hands) is checked after every
     step: a fine step finds it within the step, a year's step at the year's end.
   - **The live history steps every process every tick**, not the rest a whole year once one is
     due, so a war breaks out and a battle moves in the tick it happens, and the live system's
     directives come a few at a time. The genesis keeps stepping by years, its budget. Done (`Mind.step`).
   - **On a worker**, once a tick's cost asks for it: the model lives on a worker (`TaskQueue`), a
     tick sends the folded signals and the live holdings and gets back the directives and a digest
     for the map and the chronicle, and a save asks the worker for the model. Measured first: a tick
     steps every process once, whatever its years, so it costs what a year's step costs, a share of a
     frame for a galaxy of a new game and a few frames' worth at 5,000 systems
     (`StrategyModelTest`), spread over frames by the scheduler, once every `tickS` of game time.
   - **Quiet systems wait**, on the same terms: a system with no war in or next to it, its people
     and market settled, is left out of the per-system loops and stepped over its whole wait when
     something reaches it (its own clock).
   - **The player's assets far away** keep their identity in the coarse tier: each a record (hull,
     system, cargo, orders), not a share of a holding. First, done: what the player owns in a system
     they leave is kept in that system's record and comes back when they return (`FarAssets`,
     [player.md](player.md)). Done too: a ship earns away at the rate its own books show (net of
     purchases and wages, over its time at work), paid into the player's account as the clock runs.
     Losses too: at the live economy's measured rate, more where the history says the system is
     fought over. The views show them: the map's Assets panel lists each other system's assets,
     and the flight HUD counts them and tells of a loss. Orders too: a far ship flies to another
     system on an order that reaches it by data link, a delay a jump between it and the player;
     RECALL brings a system's ships to the player. Orders (fly to a system, trade between two,
     mine, patrol, guard) run by the coarse rules: travel by the links' lengths at its speed, trade by
     the market, losses by the conflict rules where it is. With a data-link delay, an order reaches
     the asset, and its report the player, after the distance's delay.
9. **Slowing simulation time evenly**, only if a fight is ever past the budget with all of the above.
10. **Fights in batches**: projectiles and turret aiming stepped in Rust over arrays (positions,
    velocities, lifetimes; each turret's lead and slew), with Lua told of hits and kills as events,
    not visiting each shot and turret every frame. Shots are done: every battery's shots in flight are
    one `ShotField` (movement, guidance, the sweep against the frame's contacts, lifetimes), and Lua
    handles only the hits and expiries it reports (shields, damage, impacts) and places each shot's
    body. Turret aiming is next; then shots without entities, drawn from the field's arrays.
