# Strategy: the live history

The history ([history.md](history.md)) is the galaxy's one record of every system: who holds it,
what it makes and trades, who is at war with whom, and what happened there. It does not stop when
the game starts. It keeps running while the game is played, and the system the player is in is
linked to it both ways:

- the live system's facts go **into the history** as they happen;
- the history **runs on**, for every system, at its own coarse scale;
- what the history decides for the live system comes **back into the live game** as directives.

Every system the player is not in is the history's alone, so thousands of them cost what its
processes cost (milliseconds a year), not what a live economy costs. The history is the central
point; what it does is in its processes, and other parts plug into it: the market (the galaxy's
economy), the chronicle (a system's story, told by the `Narrator`), and later a grand-strategy AI.

## The parts

| Part | Where | What |
|---|---|---|
| Signals | `Shared/Strategy/Signals` | Counters of the live game's facts, folded into the history each tick. |
| Mind | `Shared/Strategy/Mind` | The history's side of a tick: plain data in, decisions out, no entities. |
| Live history | `Modules/Strategy/Systems/LiveHistorySystem` | The game's side: links the live system, emits its facts, runs the ticks and applies the directives. |
| Clock | `Config/Economy/StrategyConfig` | The tick, the year, what a loss weighs, what a directive costs. |

## Signals

The live game's facts on their way into the history (`StrategySignals`). Each signal is a counter
keyed by up to three small integers (history faction and system ids), packed into one number, so an
emit makes no table and compares no string. A tick folds them: the windows, in key order, go to the
history and the counters start again.

| Signal | Keys | From |
|---|---|---|
| `combat.shipLost` | faction, killer's faction, system | `WorldEvents` `ShipLost` |
| `combat.stationLost` | faction, attacker's faction, system | `WorldEvents` `StationLost`, the last hit (`DamageEvents`) |
| `economy.traded` | faction, system (value: credits) | `WorldEvents` `Traded`, both sides |
| `law.raid` | victim's faction, system | cargo taken by a raider (`LawSystem:onRaid`), seen or not |
| `law.offence` | realm, system | `WorldEvents` `Offence`, thefts apart |
| `law.cleared` | killer's faction, system (value: raiders' worth) | marauders' ships and dens destroyed by others |
| `player.shipKill` | faction, system | a `ShipLost` the player's ship killed |
| `player.stationKill` | faction, system | a `StationLost` the player's ship last hit |

A faction the history does not know (the marauders, the player) is 0.

## A tick

Every `tickS` (600) seconds of simulated time, the live history takes a snapshot: each linked
faction's stations and ships in the system, the folded signals, and the model years the tick covers
(one year is `yearS`, 8 game hours). `Mind.tick` then:

1. **Restricts** the model to the live facts. The live game is the authority on what exists where
   it runs: each faction's holding in the system is its live stations and ships, in the history's
   units (a live station stands for what the faction held there when the system was seeded, over
   the stations it was seeded with). Ships lost raise their factions' tension and weariness; a
   battle (`battleLosses` or more in a tick) and every lost station go into the chronicle, and so
   do the player's kills, which cost their standing with the victim (`model.player`). Trade pays its
   tax into the treasuries. Raids, crimes and cleared raiders move the system's `order` and `piracy`
   (`raidOrder`, `clearedPiracy` and so on): each closes a share of the gap, whatever the tick's length, so
   leaving at once counts them too.
2. **Steps** every process by the tick's years: the history comes out alike at any step
   ([history.md](history.md), "At any step"), so a war breaks out and a battle moves in the tick it
   happens. The step runs as a `FrameScheduler` task, pausing between processes and every few
   hundred systems, so it does not stall a frame.
3. **Lifts** what the tick decided for the live system into decisions, and puts the live holdings
   back: the model changes a live system only through the live game. A holding's growth is carried
   from tick to tick until it comes to a whole live station or ship.

| Decision | When | Applied as |
|---|---|---|
| `expand` | a faction's stations there grew | a station of a kind it runs, beside one of its own, paid from its account (`stationCost`) |
| `fleet` | its fleet there grew | `BuildShip` projects at a shipyard (at most three a tick): fighters at war, haulers at peace |
| `raid` | a raid, seizure or conquest there | a war front's strike through the gate (`WarFrontSystem:sendWave`) |
| `war`, `peace` | a pair there went to war or made peace | their relations, as the history has them now (`Seeder.disposition`) |

At most `directivesPerTick` apply a tick; the rest are dropped, and the history decides again as
it grows. The live history logs each one (`directives`), applied or not, and why.

## Jumps, saves and the map

- **A jump.** Leaving a system writes its last facts in (a tick of no time) before its stations go;
  arriving links the new system once its factions are made. The new system is seeded from the
  history as it is now (`Genesis:seedSystem`), so a system left at war comes back at war.
- **A save.** The history saves as before (`history`), now with its market and the player's
  standing; the chronicle's index is rebuilt. `strategy.clock` keeps the live system's growth
  carried, the ticks run and the time since the last; the facts of a tick not yet run are not kept.
- **The map.** A system's overview shows its market (the goods furthest from their usual price) and
  its chronicle (the last few events there).

## Tests

- `Strategy/StrategyModelTest` (no game): signals, a tick's rules, a year's decisions, the market's
  prices and trade, determinism, and the cost of a tick and a year at 500, 2,000 and 5,000 systems.
- `Strategy/LiveHistoryTest`: in a Galaxy game, with the clock fast (`LTHEORY_STRATEGY_TICK_S`,
  `LTHEORY_STRATEGY_YEAR_S` set it too): the link, the ticks, losses and the player's kills into the
  history, the directives, a save's round trip, a jump away and back, and the map's overview
  (a screenshot with `LTHEORY_STRATEGY_SHOTS`).
