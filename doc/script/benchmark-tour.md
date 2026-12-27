# Benchmark tour

`Perf/Tour` is a benchmark that plays the game hands-off through its heaviest places, in about ten
minutes, and writes a report of how smoothly each part ran and what it used. Run it to compare
machines, settings or branches, or to find what makes the game stutter or grow in memory.

```sh
cargo run --release -p ltr -- Perf/Tour
```

`Perf/Showcase` flies the same places as one continuous journey, the way a player would: the
autopilot takes the ship from each place to the next on the travel drive. It takes several times
as long and writes the same report, each trip a leg of its own (`to-belt`, `to-cloud`...), so what
streams in and wakes up on the way shows too. Run the tour to measure and compare; run the
showcase to watch the game, or to find what a long flight brings.

Leave the window alone while either runs: it flies the ship itself, and the frame times are only a
player's while the window is in front (`LTHEORY_BACKGROUND` throttles presenting).

At the top of the window, the run shows how long it has run and, from the second run of a seed on,
how long it should take in all (`Benchmark 1:23 of ~10:05`), and under that the leg it is on
(`Leg 2/11: Asteroid belt`). The battle adds the ships each side still has, counting down as they
blow up (`Leg 4/11: Battle (48 vs 48)`), then that the tour blew up the rest at once (`finale: all
blown up`), and the planet leg the view it is on (`Leg 8/11: Planet (low)`). The total adds up each
leg's time in the last run of the same kind and seed, kept in `tour/times-<kind>-<seed>.txt` in the
game's files folder, so it holds for the same machine and settings.

In the bottom-right corner, the [performance panel](perf-panel.md) shows the run's figures as it
goes, whatever the settings: frames a second and a graph of the last five seconds, the leg's median,
95%, 99% and worst frame, the threads' and the GPU's time a frame, the GPU's heaviest passes, the
memory over the run with a tick at each leg's start, and the leg's hitches. Its drawing is part of
every frame the report times.

## The legs

The tour starts a New Game from the main menu and runs these legs in turn. A leg that starts
somewhere else has the ship put at its start; in the showcase the autopilot flies it there.

| Leg | What it does |
|---|---|
| `start` | New Game's loading, from the menu to the first frame of play |
| `belt` | flies along an asteroid belt's band into a rubble pocket and through it (40 s) |
| `cloud` | flies through the densest part of a dust cloud, turning, so the fog fills the view (25 s) |
| `battle` | out of the clouds' fog, two fleets fight through a sphere 10 km across, each side scattered through its half, and the ship flies in from just outside it; from 5 s on a ship is blown up every half second, then at 25 s all those left at once (30 s) |
| `crowd` | adds a few hundred ships round a station and flies in from 45 km, where ships wake as it comes (35 s) |
| `jump` | from 100 km before the nearest gate, the autopilot flies through it into the next system |
| `storm` | flies through an ion storm (one is formed when the system has none) (25 s) |
| `planets` | the nearest planet with terrain (one with a sea first), from three views: closing in from 4 to 3 radii out on its lit side, then a twentieth of its radius up (about 300 km on an Earth-sized one) at 2 km/s, the horizon's curve ahead, then 300 m over its highest ground or its sea at 120 m/s, looking ahead to the horizon; where the near views fly, the sun stands 25 degrees over the horizon (30 s) |
| `saveload` | saves the game and loads it again |
| `map` | opens the galaxy map, shows the whole galaxy, then the system, and closes it |
| `shipyard` | from 5 km outside its docking reach, the autopilot flies to a shipyard and docks, then each docked screen is shown. The picture behind a docked screen stands still once the station view's camera has settled, so these stops measure the screens and not the scene behind them; captures from versions that drew the scene there can't be compared with them |

The simulation runs on each frame's own time, as in play, so the ship flies at the same speed at
any frame rate and a flight leg takes the same time on any machine; only the loading, the jump's
system build and the save and load depend on how fast the machine is.

A planet moves along its orbit at many kilometres a second and spins, and nothing carries a ship
near it along, so the `planets` leg holds the ship's velocity in the planet's own frame: a view
stays over the same ground, whatever the orbit. The low view's height comes from the ground's
heights round its way, read from the GPU while the far view runs; if they have not arrived by
then, it flies over the highest the ground can be, and the report says so.

In the showcase, a leg starts where its trip ended; when the trip didn't get there, the ship is put
at the leg's start, and the report says so. A leg that can't run in the system it is in (no belt,
no cloud) is skipped (with its trip), and the report says why. A leg that runs past its time limit
is cut short and the run goes on; it exits with a failure code when a leg failed or was cut short.

The legs are in `script/States/App/Tests/Perf/Tour/`: `Flights.lua` (belt, cloud, battle, crowd,
storm), `PlanetFlight.lua` (planets), `Stops.lua` (start, jump, saveload, map, shipyard) and
`Trip.lua` (putting the ship at a leg's start, and the showcase's trips; to a start that moves
with a body, the autopilot flies to it as it moves). A leg is a table with an `entry` (where it
starts), a `start`, a `sim` step, a `frame` step and a `finish`; `Flights.lua` describes the shape.
`Perf/Showcase.lua` is the tour with the trips on (`tourKind.continuous`).

## The report

The report is Markdown, written to `tour/tour-<seed>-<time>.md` in the game's files folder
(`tour/showcase-<seed>-<time>.md` for the showcase, or `LTHEORY_TOUR_REPORT`); its summary also
goes to the log. For each leg it gives:

- its frames: how many, the median, 95th and 99th percentile and the worst frame time;
- the render thread's time a frame, its draw calls, the GPU's time and the main thread's wait;
- the GPU's heaviest render passes (the passes of one label summed), each with its time a frame
  and its share of the GPU's frame;
- its hitches (from the hitch recorder, `HitchRecorder`) and what caused them: the system or
  marked section that took most of the frame, or else the part of the frame that did (all systems at
  once, the wait for the render thread, the time outside the event loop);
- the memory at its start and end, after a full collection: the process's (what a task manager
  shows), the Lua heap's, the entity count and the renderer's textures and meshes;
- the world at its end: ships (and how many are virtual), stations, wrecks, debris, asteroids
  spawned as bodies;
- what its frames cost, from a [cost capture](cost-capture.md) taken partway through: each system on
  the main thread, each render pass and material on the GPU. Legs of loading and saving have none.
  The heaviest passes above are timed while they overlap; the capture times each by itself.

Then the whole tour's frames, its memory from start to end, the memory before the save and after the
load (a leak shows here), every hitch, and, in a fixed-step run, the checksums (below).

The tour measures the memory between legs, in a frame of its own: one leg's end and the next one's
beginning. That frame, and any hitch in it, is the tour's and is left out. The next leg sets itself
up between that frame and the next (the battle's fleets spawned, the ship put at the leg's start),
outside every frame's time; a leg that took 0.1 s or more to set up says how long. Its first frame,
the new place drawn for the first time, counts as the leg's, and so does its hitch when arriving is
slow.

The process's memory comes from `ProcessMemory.ResidentBytes()`: the working set on Windows, and the
resident set on Linux and macOS. Other platforms report it as 0.

## The digest

With `LTHEORY_TOUR_DIGEST=1` the tour also writes the run condensed into JSON, beside the report (its
name with `.json` for `.md`), or at the path `LTHEORY_TOUR_DIGEST` gives. It is for comparing runs and
for tools, a language model among them, to work from: every run has the same fields, legs are listed
by name, figures are rounded, and a run digested twice gives the same text but for its date.

```sh
LTHEORY_TOUR_DIGEST=1 LTHEORY_TOUR_LABEL="before the fix" cargo run --release -p ltr -- Perf/Tour
```

- `run`: what was run. `setup` holds what must match for two runs to be compared (seed, step, legs,
  battle and crowd sizes, window, VSync, graphics settings, whether it ran in the background);
  `build` the game's version, debug or release and the git commit it runs from; `machine` the GPU's
  adapter and driver and the CPU; `label` the text `LTHEORY_TOUR_LABEL` gives.
- `summary`: the whole tour's frames, the seconds lost over the 60 fps budget (`budgetMs`; a frame's
  time over it, summed), the hitch count and the legs that failed or were cut short.
- `findings`: the problems, worst first, each with a `severity`, a `kind`, its leg, its `impact` in
  `unit` and a sentence with the figures: legs that failed (`leg-failed`), legs that ran slow and
  what bound them (`slow-leg`), the longest frames (`stall`), time the game spent loading or
  building instead of running (`held`), what a neutral leg left behind (`leftover`), the hitch
  causes that cost the most (`hitch-cause`), and memory that grew (`memory-growth`, `native-growth`:
  the process's growth beyond the Lua heap's and the textures').
- `legs`: for each leg, its frames (median, percentiles, frames over 33, 100 and 1000 ms, seconds
  lost); `threads`, the time a frame of the main thread's own work, the render thread's and the
  GPU's, and which `bound` it; its heaviest GPU passes; its `slowStretches` (when, how long, how much
  was lost, the hitch causes in them); its hitches by cause; `heldS`, its seconds without the
  simulation running; its memory at its start and end and the change; the world at its end. A
  skipped leg has the same fields, null.
- `memory`, `hitchCauses`, `worstHitches`: the memory over the tour, the hitch causes over every
  leg, and the ten longest hitches.

A `neutral` leg (the save and load, the map) should leave the world as it found it; what it leaves
beyond that is a `leftover` finding. The thresholds the findings use are at the top of
`Tour/Findings.lua`; the digest is built in `Tour/Digest.lua`, and its `run` in `Tour/RunInfo.lua`.

## The same tour in every run

The tour fixes what it can, so that two runs can be compared figure by figure:

- the galaxy: the seed (`LTHEORY_TOUR_SEED`, 7 by default) and New Game's settings as the game
  ships them, whatever the player last chose, with a Busy economy and a 100-year history;
- the systems' random choices, which come from the game's seed (`SimRandom`, see
  [Seeds and determinism](determinism.md));
- the ship's path: it is put at each leg's start and its velocity held, not flown by the controls.

The showcase's trips are not held: the autopilot flies them, and its plans come from a worker
thread, ready at a frame that depends on the machine. So two showcase runs can part on a trip and
arrive at a place a little apart: compare runs of the tour.

Two runs still part: work that runs on worker threads, or within a frame's time budget, lands on
frames that depend on the machine and the moment (see [Seeds and determinism](determinism.md)). So
the tour runs on the frames' own times, as in play, and is compared figure by figure, not frame by
frame.

For work on determinism, `LTHEORY_TOUR_FIXED_STEP=1` runs the simulation at a fixed 1/60 s a frame
(`Application.fixedSimStepS`): a slow machine runs the tour in slow motion rather than differently,
and a fast one faster than real time. Every second of simulated time the report then takes a
checksum of every body's position and every hull's health. Pass an earlier fixed-step report as
`LTHEORY_TOUR_COMPARE=<path>`, and the new report names the first checksum where the two runs
differ: from there on they are no longer the same run. Compare runs with the same graphics
settings: the asteroid detail decides how many rocks near the ship are bodies.

## Settings

| Variable | Default | |
|---|---|---|
| `LTHEORY_TOUR_SEED` | 7 | the galaxy's seed |
| `LTHEORY_TOUR_LEGS` | all | only these legs, by name, comma-separated (`start` always runs; in the showcase, each with its trip) |
| `LTHEORY_TOUR_SHIPS` | 40 | fighters a side in the battle |
| `LTHEORY_TOUR_CROWD` | 300 | ships added round the crowded station |
| `LTHEORY_TOUR_REPORT` | | the report's file |
| `LTHEORY_TOUR_FIXED_STEP` | | `1`: a fixed step of 1/60 s, with checksums |
| `LTHEORY_TOUR_COMPARE` | | an earlier fixed-step report to compare checksums with |
| `LTHEORY_TOUR_DIGEST` | | `1`: the digest beside the report; a path: the digest there |
| `LTHEORY_TOUR_LABEL` | | the digest's label for the run |
| `LTHEORY_TOUR_COSTS` | | `0`: no cost captures |

The game's own switches work in the tour too, for a harder run or to see what one feature costs:
`LTHEORY_FOG_QUALITY=ultra`, `LTHEORY_NO_DORMANCY=1`, or an `LTHEORY_NO_*` switch (see
[Many ships, always smooth](scale.md) for the measuring tools).
