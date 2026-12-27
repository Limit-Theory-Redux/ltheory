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
| `economy.between` | seller's faction, buyer's faction (value: credits) | a `Traded` between two factions |
| `economy.raided` | system (value: its cargo's worth) | a `ShipLost` to the marauders |
| `war.shipLost` | faction, system | a `ShipLost` to an enemy at war or to the player, with its hull's worth: it leaves the faction's fleet |
| `war.homeShipLost` | faction, system | the same of a ship of its [home fleet](history.md#home-fleets), which stands for itself |
| `player.shipKill` | faction, system | a `ShipLost` the player's ship killed |
| `player.stationKill` | faction, system | a `StationLost` the player's ship last hit |
| `player.stationBuilt` | the space's realm, system | a `StationBuilt` of the player's, extensions apart |
| `player.stationLost` | attacker's faction, system | a `StationLost` of the player's |

A faction the history does not know (the marauders, the player) is 0.

Losses are also **news** to the leaders of both sides (`CivStrategyProcess:news`): once enough came in, they think
again at that tick rather than when their year is up, and set the goals of their fleets by what the live game left of
them. The officer in charge there gains experience by what their side destroyed.

## A tick

Every `tickS` (600) seconds of simulated time, or `urgentTickS` (120) after the last once a station or
`urgentLosses` ships were lost, the live history takes a snapshot: each linked
faction's stations and ships in the system, the folded signals, and the model years the tick covers
(one year is `yearS`: a year of simulated time, so the calendar runs in real time). `Mind.tick` then:

1. **Restricts** the model to the live facts. The live game is the authority on what exists where
   it runs: each faction's holding in the system is its live stations and ships, in the history's
   units (a live station stands for what the faction held there when the system was seeded, over
   the stations it was seeded with). Ships lost raise their factions' tension and weariness; a
   battle (`battleLosses` or more in a tick) and every lost station go into the chronicle, and so
   do the player's kills, which cost their standing with the victim (`model.player`). Those of a year between
   the same ones in a system are one entry with a number, marked with the time of play it was written at
   ([history.md](history.md), "What play writes"). A fight that cost
   ships enough becomes a legend, the player's after them ([history.md](history.md), "The player's
   deeds"). Trade pays its
   tax into the treasuries, and takes tension off the two factions that trade. Raids, crimes and
   cleared raiders move the system's `order` and `piracy` (`raidOrder`, `clearedPiracy` and so on): each
   closes a share of the gap, whatever the tick's length, so leaving at once counts them too. Ships lost to
   pirates add to its piracy too (`piracyPerRaid`), which makes its trade dearer to carry. The stations'
   stocks set its prices (below).
2. **Steps** every process by the tick's years: the history comes out alike at any step
   ([history.md](history.md), "At any step"), so a war breaks out and a battle moves in the tick it
   happens. The step runs as a `FrameScheduler` task, pausing between processes and every few
   hundred systems, so it does not stall a frame.
3. **Lifts** what the tick decided for the live system into decisions, and puts the live holdings
   back: the model changes a live system only through the live game. A holding's growth is carried
   from tick to tick until it comes to a whole live station or ship.

| Decision | When | Applied as |
|---|---|---|
| `expand` | a faction's stations there grew | a station of a kind it runs, one that makes what it is shortest of if it has such a kind, founded beside the first of its own with room for one, or, for want of room, credits or a permit, a module of one a size larger: built out of goods ([construction](construction.md)); one building a faction at a time |
| `fleet` | its fleet there grew | `BuildShip` projects at a shipyard (at most three a tick): fighters at war, haulers at peace; for one at war without a station here, ships through its front's gate |
| `raid` | a raid, seizure or conquest there | a war front's strike through the gate (`WarFrontSystem:sendWave`) |
| `war`, `peace` | a pair there went to war or made peace | their relations, as the history has them now (`Seeder.disposition`) |
| `convoy` | a leader wants one sent between it and a system next door (`Shared/Strategy/ConvoyChoice`) | a trade convoy ([convoys.md](convoys.md)) |

At most `directivesPerTick` apply a tick; the rest are dropped, and the history decides again as
it grows. The live history logs each one (`directives`), applied or not, and why.

### Shortages and prices

The history's market has six coarse goods; the live economy has dozens of items. `Shared/Strategy/LiveMarket`
puts each item under one of the six and measures how well stocked the live system's stations are with
each: what they hold (their asks included) over what they would like to, by worth.

Live stations hardly ever hold all they would like to, so the level says little: it is the **change**
that counts. The first measure after arriving goes with the prices the history had; from then on a
good's price there moves as its stock does, by the history's own price law (`CivMarketProcess.answer`).
So a shipyard starved by a blockade, a refinery lost or a convoy brought in by the player shows in
the history's prices, in what factions need, and from there in whom they covet, attack and settle by
([history.md](history.md#what-a-faction-needs)).

A good that runs shorter than it has since the player arrived also strains relations at once
(`tensionPerShortage`) with the neighbours who have it to spare: a session is too short for the
yearly build-up to tell.

### What a real-time year leaves to the tick

At this pace a session moves what grows by the year (people, stations, treasuries, a ruler's age) by next to
nothing, and the galaxy the player sees is the one their game began with, changed by what happened since. What
changes it within a session does not hang on the year's length:

- **facts** weigh the moment they happen: a ship lost is so much tension or weariness, so an incident can bring
  a war and a bloody battle can end one;
- **deployment** gives every fleet its place anew each tick, so a faction at war sends ships to its front, and
  replaces those lost there out of its fleet, within ticks. The fleet itself regrows only by the year: a war
  uses it up;
- **admirals** ([factions.md](factions.md#admirals)) lead the fleets in the live system by the second.

`LTHEORY_STRATEGY_YEAR_S` runs it faster, to watch a history go on.

## Jumps, saves and the map

- **A jump.** Leaving a system writes its last facts in (a tick of no time) before its stations go;
  arriving links the new system once its factions are made. The new system is seeded from the
  history as it is now (`Genesis:seedSystem`), so a system left at war comes back at war.
- **A save.** The history saves as before (`history`), now with its market and the player's
  standing; the chronicle's index is rebuilt. `strategy.clock` keeps the live system's growth
  carried, the prices and stocks its market is measured from, the ticks run and the time since the last; the facts of a tick not yet run are not kept.
- **The map.** A system's overview shows its market (the goods furthest from their usual price) and
  its chronicle (the last few events there).

## Tests

- `Strategy/PlayerLegendTest`: a win of the player's in a Galaxy game becomes a named site there.
- `Strategy/StrategyModelTest` (no game): signals, a tick's rules, what play writes and joins, a year's decisions, the market's
  prices and trade, determinism, and the cost of a tick and a year at 500, 2,000 and 5,000 systems.
- `Strategy/NeedsTest` (no game): what factions need and covet, trade's ties, wars over goods, and how
  live stocks, trade and raids reach the history.
- `Strategy/LiveHistoryTest`: in a Galaxy game, with the clock fast (`LTHEORY_STRATEGY_TICK_S`,
  `LTHEORY_STRATEGY_YEAR_S` set it too): the link, the ticks, losses and the player's kills into the
  history, the directives, a save's round trip, a jump away and back, and the map's overview
  (a screenshot with `LTHEORY_STRATEGY_SHOTS`).
