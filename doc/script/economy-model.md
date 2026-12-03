# The economy model

`Shared/Economy/EconomyModel.lua` is a coarse, data-only model of a star system's economy, for runs
of decades to a thousand years. `Testbeds/EconomyCentury` builds the game's system and its planned
economy, copies it into the model, runs it and quits. It answers questions the flown economy
(`Testbeds/EconomySim`) is too slow for: does the economy hold over centuries, or does it run out of
money, starve or seize up?

## What it copies from the game

- **Stations**: their recipes, stock, credits, output caps (`stockCapCycles`) and positions.
- **Owners**: each faction's treasury, haulers, miners and fighters; the marauders'; the independents'
  pooled. Only a faction with stations buys ships for work left undone.
- **Ore fields**: each ore's amount, regrowth and centre.

## How it steps

A step runs as passes of `passS` (two minutes), each:

1. **Production**: each line runs whole cycles as far as the pass, its inputs and its output cap
   allow (as `ProductionSystem`), and counts its time running, stocked up or starved.
2. **Prices**: each market's reference follows its trades and drifts back to the start price; bids
   and asks follow `MarketMakerSystem`'s rules (over the reference while short, under it in a glut,
   an output never under its inputs' cost), and a short input pays a freight fee on top.
3. **Mining and hauling**: miners and haulers are flows of runs and trips. Each takes the work that
   pays most for the time it takes (a trip's time from its stations' distance and docking), whole
   loads, trades clearing between the trader's and the station's price, with the trade tax and
   docking fees to the stations. Marauders take a share of cargo against the fighters.
4. **Fleets**: fighters' upkeep, harbour fees, ships wearing out and fighters lost in fights; every
   `fleetIntervalS` a faction buys a ship from a shipyard's hulls for the work left undone (as the
   job board's `unfilledValue` and the spawner's `fleetDemand`), a fighter for every three unarmed
   ships, and marauders a raider while prey outnumbers them.

It is deterministic from its start and its seed (`LTHEORY_MODEL_SEED`): trip times, raids and fleet
checks vary by `jitter`, so runs of one system spread as the flown economy's do.

## Fitting it to the game

The model's numbers (trip and run times, the legs' share, fleet demand, losses, fees) are fitted to
runs of the flown economy:

1. Run `Testbeds/EconomySim` several times for 8 simulated hours on a seed, with a CSV log
   (`LTHEORY_ECONOMY_LOG`, a sample every 10 minutes). Identical seeds vary (the planner's worker
   timing, systems seeded from the clock), so the runs make a band.
2. Run `Testbeds/EconomyCentury` with a sweep file (`LTHEORY_MODEL_SWEEP`, a line of numbers a run):
   every set runs from the game's same start into one CSV.
3. Score each set by how far its hourly station credits, trips, fleet and uptime fall from the band,
   and keep the best. Check it on another seed's band before trusting it.

Steps of one and two minutes agree; much longer passes do not (a station's lines run on what came in
during a pass), so long runs take two-minute passes: a thousand years take about four hours with
LuaJIT's compiler off, as the game runs on ARM64 Macs.

## Testing

```sh
LTHEORY_BACKGROUND=1 LTHEORY_MODEL_HOURS=8 LTHEORY_MODEL_STEP=120 LTHEORY_MODEL_REPORT=3600 \
    LTHEORY_MODEL_LOG=model.csv ./bin/ltr Testbeds/EconomyCentury
LTHEORY_BACKGROUND=1 LTHEORY_MODEL_YEARS=100 ./bin/ltr Testbeds/EconomyCentury
```

The end of a run logs every market (stock against target, bids and asks, uptime) and every owner.
