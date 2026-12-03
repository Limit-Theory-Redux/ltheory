# History: simulating years with the game's own rules

A star system's economy, its people, factions, colonies and assets should be able to run for years
to centuries: to see whether the economy holds, starves or seizes up, and to seed a universe with a
history before the player arrives. The game's own systems must decide what happens, so a long run
shows what the real rules do, not what an imitation of them does.

The flown economy is far too slow for that: with every ship virtual and coarse steps it runs at
about a hundred times real time, a simulated year in some eighty hours. No single clock reaches
centuries. History combines three things instead: the real systems at coarse fidelity for short
spells, a projection of their slow quantities over long steps between spells, and processes for
what only happens over years (births, deaths, foundings, collapses).

## Timescales

What changes, and how fast:

| Scale | What | How history runs it |
|---|---|---|
| Seconds to minutes | flights, docking, trades, production cycles, fights | the real systems, in a spell |
| Hours to days | stocks, prices, fleets bought and lost, projects | measured in a spell, projected between |
| Months to years | credits piling up or running out, fleet sizes, prices drifting | projected |
| Years to centuries | people born and dying, colonies growing or abandoned, factions founded, merged or collapsing, stations built or decaying | processes, at their own events |

The fast scales settle within hours of a change (the 8-hour runs show stocks and prices settling
within one or two), so between spells the system can be advanced on its slow quantities alone.
This is projective integration: run the detailed simulator briefly, estimate how its slow
quantities change, step them forward a long way, and start the detailed simulator again from there.

## Fidelity tiers

A star system runs at one of three tiers, chosen by what needs it:

1. **Scene**: ships flown with physics, near the player. As now.
2. **Virtual**: every ship as data (`DormantShipSystem`), the game's planner, markets, production,
   projects and combat by rates deciding everything, on a coarse step (seconds, not 0.05 s). A
   history spell runs here.
3. **Aggregate**: no agents at all; only the slow quantities (below) and the processes act on them.
   Between spells, and for systems nobody is in.

A system moves between tiers by restricting (reading its slow quantities from the entities) and
lifting (writing them back: stocks, credits, ships spawned or removed). The same two operations make
a spell's start and end, and later let a system the player enters come alive from its aggregate.

## Slow quantities

The state history projects and the processes change, per system:

- each station's stock of each item, credits, and market references (prices);
- each owner's credits and fleet by kind (haulers, miners, fighters...);
- ore fields' amounts;
- the people: by faction and role, their ages and wealth (later: each named person);
- the factions: treasuries, relations, territory (later: who exists);
- colonies: population and its needs (later);
- assets: stations and their condition (later).

## Processes

Everything history does between spells is a **process** (`Modules/History/Processes`): a class
registered with the `Historian`, each one about one thing, so new kinds of change are added without
touching the rest. A process has these parts, any of them empty:

- `restrict(state)`: read its quantities from the entities into the state.
- `measure(before, after, seconds)`: take its rates from the spell just run (stock flows, credits
  earned and spent), averaged with the spells before.
- `safeStep(state)`: the longest step its quantities stay valid over (a station's credits or a
  rock's ore running out), so the historian shortens the step and a crisis is met by a spell.
- `project(state, seconds)`: step its quantities forward over the step, within their bounds.
- `events(state, from, to, historian)`: what happens at moments rather than as flows (a ship worn
  out, later a person born or a colony founded), drawn with the historian's seeded RNG and logged.
- `lift(state)`: write the new quantities into the entities. Processes lift in the order they are
  registered, so one that acts on what others lifted is registered after them.

The economy's processes:

| Process | Quantities | Notes |
|---|---|---|
| `Credits` | every account's balance (a station's with what its bids hold) | a step is bounded by a faction's credits (treasury and stations) running out; a station keeps at least a share of its balance over a step, since its cash swings within hours |
| `Ore` | every rock's ore | bounded by its most; a step by a rock being mined out |
| `Stock` | every station's stock of every item | bounded by a share over the most the station has held; without it credits would move for goods that never moved. A shipyard's hull rate leaves out the hulls sold, so the hulls it builds pile up for the fleet process |
| `ShipWear` | ships | a ship wears out over a step with the chance its life gives |
| `Loss` | ships | ships of each kind lost at the rate the spells lose them (raids, fights), at most half a kind a step |
| `Fleet` | the factions' fleets | registered last: the factions buy, by the spawner's own rule (`SpawnerSystem:buyShips`), the ships the step would have bought, from the credits and hulls the others lifted |

People, factions, colonies and assets come later as processes of their own; a process that has no
fast part (aging, say) needs no spell at all.

## The historian

The historian runs a system's history for a span (`run(system, years)`):

1. **Spell**: run the virtual tier for `spellS` (an hour or two), after a short settling time.
2. **Measure**: each process takes its rates from the spell.
3. **Project**: step the slow quantities forward, at most `stepS` (days to years), shortening the
   step where a quantity would cross a bound (a station's credits reaching zero, a stock running
   out) so a crisis is met by a spell rather than jumped over.
4. **Events**: each process draws its events over the step.
5. **Lift** the new state into the entities and go back to 1.

The span's history (yearly summaries and every event) is saved with the system, and the system is
left at its final state.

## Accuracy

Accuracy is checked, not assumed:

- **Spells against the scene**: the virtual tier at a coarse step against flown runs (the 8-hour
  band of `Testbeds/EconomySim` runs): trips, uptime, credits, fleet. Today the virtual tier makes
  about half the flown trips; that gap is closed first.
- **Projection against spells**: a month projected in long steps against the same month run as
  back-to-back spells; the step and spell length are chosen where they agree within the band.
- **Seeds**: several seeds and several runs of each, so a result is a range, not one run.
- **Edge cases**: anything a long run finds (a colony starving in year 40) is replayed with the
  real systems from the state just before it.

## Speed

Each spell costs about a minute at a hundred times real time. With yearly steps, a thousand years
take about a thousand spells, some sixteen hours; with decade steps once the system is steady,
under two. Spells of systems that don't trade with each other can run one after another in one
process, and a universe's history is many such runs.

## The civilization model

A history at generation has a budget: at most five minutes on an M1 Air for thousands of years. The
live economy, even with spells and long steps, is far too slow for that. So a history runs a coarse
model of its own, `Shared/History` (`CivModel`). It is plain data, with no entities or engine calls,
so it runs on any Lua state, a worker included. It is deterministic from its seed.

- **Systems:** their links, owner, population, stations (production capacity, up to a limit set by
  habitability), credits and habitability.
- **Factions:** treasury, fleet, research, era, aggression, and the wars they are in.
- **Relations:** tension, war, weariness and the last treaty, for each pair of factions.

Its processes (`Shared/History/Civ`) step it a year at a time, each about one thing:

| Process | What it does |
|---|---|
| `Economy` | Stations earn their net and pay tax, scaled by era, manning and war; people grow toward what the stations support. |
| `Investment` | A faction keeps the fleet its stations call for and replaces attrition. Past a reserve, it builds stations where there is room, settles unowned neighbours, and lets a treasury past ten years of tax flow back into its systems. |
| `Diplomacy` | Tension builds along shared borders. Wars wear down fleets and take border systems; weariness ends a war in a treaty. |
| `Events` | Eras reached by research, secession of far systems, the collapse of a broke faction, plague. |

Every turning point goes into the model's chronicle. Its rates (`CivRates`) are calibrated from the
detailed economy's 24-hour runs; each rate keeps the measurement it comes from.
`Testbeds/Chronicle` runs it and reports the time. 2,000 years take, in the game's Lua:

| Systems | Time |
|---|---|
| 3 | 0.01 s |
| 100 | 0.29 s |
| 1,000 | 3.75 s |

The spell-and-jump historian (`Modules/History`) remains the tool that checks the model's short-term
rates against the live game.

### Seeding a new universe

A new game runs the history before the spawner populates the star system: `Genesis` runs
`GenConfig.historyYears` (2,000 by default) over a galaxy of `historySystems` (200) from the game's
seed. `Shared.History.Seeder` then turns the history's most developed system into the system's
planned economy (`EconomyLayoutComponent`):

- **Stations:** the layout's station kinds are scaled by that system's stations against the measured
  nine. A young system has fewer stations; a developed one has more, placed round the same planets
  at further angles.
- **Ships:** scaled by its faction's fleet a station, with half again in fighters while it is at war.
- **Credits:** its faction starts with up to two days of the system's tax, by how full the history
  left its treasury. A history's treasury holds years of tax; a live one spends as it earns.

The chronicle and what the system took from the history are kept (`Genesis.last`) for the game to
show. The model is deterministic from the seed: faction pairs are keyed by number and walked in
order, since LuaJIT hashes strings with a random seed. A seed always gives the same history.
Scenarios set `historyYears = 0` to play the planned economy as it is; the economy and player
testbeds do unless `LTHEORY_GENESIS_YEARS` asks for a history.

### The timelapse

New Game shows the history as its loading view. `Genesis` runs the history through
`Shared.History.Recorder`, which keeps a frame every `historyTimelapseEvery` years (5): each
system's owner, the capitals, each system's stations and the wars on. `UI/HistoryTimelapse` plays
the frames over `historyTimelapseSeconds` (30) on a `GalaxyMap` of the game's galaxy. Systems take
their owner's colour, blended between frames; capitals are ringed and war fronts drawn red. The
year, the leading faction's era (from the annals), the largest factions and a ticker of the notable
events go round the map. A click, Space, Enter or Escape skips to the present, and a second one
ends it.

`LTheoryRedux:startGame` builds the galaxy, the star system, the player's ship and the history, then
plays the timelapse while the game is paused and its handlers wait. The stations, the player's
controller, the maps and the scenario (`finishStartGame`) follow when it is done. It plays only for
a galaxy scenario started from New Game or `LTR_AUTOSTART`, with `historyTimelapse` on; test
states and captures start straight away, unless `LTHEORY_CAPTURE_TIMELAPSE=<seconds>` asks a
capture for it. `Testbeds/HistoryTimelapse` plays it on its own.

## Steps to build

1. A headless historian app: the virtual tier with a coarse step and no drawing, at the fastest
   speed the planner allows.
2. The virtual tier matched to flown runs (trips, uptime) within their band.
3. Restrict and lift for the economy's quantities; the projection with bound-shortened steps.
4. The economy processes, the history log, and the checks above.
5. Later processes: people's births and deaths, colonies, factions, assets.
