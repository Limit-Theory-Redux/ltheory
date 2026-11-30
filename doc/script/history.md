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

Everything history does between spells is a **process**: a class registered with the history
system, each one about one thing, so new kinds of change are added without touching the rest. A
process has three parts, any of them empty:

- `rates(state, spell)`: how its quantities change per second, measured from the spell just run
  (stock flows, credits earned and spent, ships bought and lost). The projection integrates them.
- `events(state, from, to, rng)`: what happens at moments rather than as flows (a person born or
  dying, a colony founded, a faction collapsing, a station built), drawn with the system's seeded
  RNG, each logged to the system's history.
- `lift(state, world)` and `restrict(world, state)`: how its quantities are written to the entities
  and read back.

The first processes are the economy's (stocks, credits, prices, fleets, ore regrowth), measured from
spells. People, factions, colonies and assets come later as processes of their own; a process that
has no fast part (aging, say) needs no spell at all.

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

## Steps to build

1. A headless historian app: the virtual tier with a coarse step and no drawing, at the fastest
   speed the planner allows.
2. The virtual tier matched to flown runs (trips, uptime) within their band.
3. Restrict and lift for the economy's quantities; the projection with bound-shortened steps.
4. The economy processes, the history log, and the checks above.
5. Later processes: people's births and deaths, colonies, factions, assets.
