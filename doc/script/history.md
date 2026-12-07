# History: a universe's past at generation

A new universe should start with a past: factions founded, grown, warring and fallen, and a star
system that shows it. A new game runs that history before the star system is populated, within a
budget of five minutes on an M1 Air for thousands of years. The live economy is far too slow for
that, so the history runs a coarse model of its own, calibrated against the live economy.

## The civilization model

The model is `Shared/History` (`CivModel`). It is plain data, with no entities or engine calls,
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

Every turning point goes into the model's chronicle.

### Calibration

The model's rates (`CivRates`) come from 24-hour `Testbeds/EconomySim` runs of the standard star
system (nine stations, one faction and the marauders), seed 1. Each rate keeps the daily
measurement it comes from, so a recalibration changes the measurement and the rate follows.
`Testbeds/Chronicle` runs it and reports the time. 2,000 years take, in the game's Lua:

| Systems | Time |
|---|---|
| 3 | 0.01 s |
| 100 | 0.29 s |
| 1,000 | 3.75 s |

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
Only New Game (from the menu or `LTR_AUTOSTART`) runs the history by default; a scenario may set its
own `historyYears` (0 plays the planned economy as it is). Test states start without one, and the
economy testbeds run one when `LTHEORY_GENESIS_YEARS` asks.
