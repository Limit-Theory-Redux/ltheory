# Seeds and determinism

A game's seed fixes the universe it generates: the galaxy, its star systems, their bodies, the
stations and the ships at the start. It also fixes the random choices the game's systems make while
it runs, such as a captain's tactics, a trader's next job, market prices and spawned ships' names.
Given the same inputs at the same simulated times, a game plays out the same way.

## Random numbers in the simulation

A system that draws random numbers while the game runs takes a generator from `SimRandom`
(`script/Shared/Helpers/SimRandom.lua`), named after itself, and keeps it:

```lua
self.rng = require("Shared.Helpers.SimRandom").get("MiningSystem")
```

When a game starts (`LimitTheoryRedux:startGame`, for a new game and a load), `SimRandom.seedFrom`
reseeds every generator from the game's seed and its name. Each generator has its own stream, so a
system that draws more or less leaves the others' draws unchanged.

Don't seed a simulation generator from the clock (`RNG.FromTime`) or use `math.random`: either makes
two games with the same seed differ. The clock is fine for what doesn't touch the simulation, such
as picking a new game's seed or the music.

## What still varies

Some of the game still depends on the machine and the moment:

- **The frame's time.** The simulation advances by each frame's time, so a slow frame is a larger
  step. It is measured once, where the frame starts, and every stage of the frame moves things by it
  (`FrameTimer`, `engine/lib/phx/src/engine/event_bus/frame_timer.rs`). An application can fix the step with `Application.fixedSimStepS` (the benchmark tour does
  with `LTHEORY_TOUR_FIXED_STEP=1`).
- **Worker threads.** Navigation plans, captains' job planning and travel estimates run on worker
  threads. Their answers arrive after however many frames the thread took, and a ship acts on them
  from that frame on.
- **Time budgets.** Work spread over frames (`FrameScheduler`) gets a few milliseconds of wall time
  a frame, so a faster machine finishes it in fewer frames.
- **Table order.** LuaJIT's string hashing differs between runs, so `pairs` over a table keyed by
  strings visits it in a different order. Code whose results depend on the order (what it draws,
  what it makes first) must sort the keys first.

The [benchmark tour](benchmark-tour.md) checks how far two runs stay the same: compare two of its
reports and it names the first second at which they differ.
