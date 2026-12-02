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

- **Systems:** their links, habitability and credits, and their **holdings**: each faction present
  there, with its stations (production capacity, up to a limit set by habitability), its people and
  the ships it keeps there. At most four factions hold a part of a system at once. Who controls the
  system, its rival and whether it is contested all follow from its holdings.
- **Factions:** treasury, fleet, research, era, aggression, and the wars they are in.
- **Relations:** tension, war, weariness and the last treaty, for each pair of factions.

Its processes (`Shared/History/Civ`) step it a year at a time, each about one thing. The first three
work at the galaxy's scale, the next three at the systems':

| Process | What it does |
|---|---|
| `Economy` | Each holding's stations earn their net and pay their faction's tax, scaled by era, manning and war (an enemy in the system or next door); its people grow toward what its stations support. |
| `Investment` | A faction keeps the fleet its stations call for and replaces attrition. Past a reserve, it builds stations where its people are and there is room, settles unowned neighbours within its reach, and founds footholds in neighbours' systems. A treasury past ten years of tax flows back into its systems. |
| `Diplomacy` | Tension builds along shared borders: links between two factions' systems, and more for each system both hold stations in. Past a threshold they go to war; weariness ends a war in a treaty, sooner for a side that has lost half of what it went to war with. |
| `Deployment` | Fleets: at peace, spread over a faction's holdings by stations. At war, most go to the front: its own systems an enemy fleet came into, then the least defended enemy systems next to its own. |
| `Conflict` | Battles, system by system, wherever two factions at war are both present: each loses ships to the other's strength there. The side well ahead takes a share of the other's stations and people there each year; a side merely ahead raids. |
| `Control` | Tallies each system: it passes to the faction that holds the most stations, a conquest when taken from an enemy. An owner that loses its capital moves it, or falls apart. |
| `Events` | Eras reached by research, secession of far systems and of cut-off local branches, the collapse of a broke faction, plague. |
| `People`, `Stats` | Rulers' lives, successions and coups; a census every 25 years for the annals. |

Every turning point goes into the model's chronicle. Its rates (`CivRates`) are calibrated from the
detailed economy's 24-hour runs; each rate keeps the measurement it comes from.

### Two scales: systems and the galaxy

The galaxy's history and its systems' histories are the same history, connected both ways through the
holdings.

**From the galaxy into the systems.** Galactic events act on holdings. A war sends a faction's fleet
into the shared border systems: an enemy's systems next to its own, and its own systems the enemy
came into. There, a fleet in another's system is a holding of ships alone, and the system becomes
contested: its rival (the strongest faction present after its owner) weighs 40% of its owner or
more, counting stations and, at half a station's share, ships. A takeover is a shift of holdings, not
a flip of the owner. The stronger side takes a share of the other's stations and people a year, by how
far ahead it is, and a fifth of the stations are lost in the fighting. The system changes hands only
when the attacker holds more stations than its owner (by a tenth). A treaty ends the fighting, and
what each side holds stays as it is: an occupier's stations remain a minority in the system.

**From the systems into the galaxy.** A system's events roll up into its factions, their relations and
the chronicle:

| System event | Rolls up into |
|---|---|
| A station founded in another's system (`foothold`) | The founder's spending; tension with the owner, which may lead to war. |
| Stations wrecked (`raid`) or a faction driven out (`seizure`) | The factions' stations, tax and fleets; the war's weariness. |
| A system changing hands (`conquest`, or `dominance` without a war) | Each faction's territory and borders; a lost capital moves, or the faction collapses. |
| A local branch breaking away (`schism`, outcome `branch`) | A new faction, with its share of the treasury and fleet, and tension with its parent. |

Only the first of each kind that tells something is recorded: a war's first wrecked station in a
system, a seizure of a whole station or more. The chronicle stays readable that way.

`Testbeds/Chronicle` runs the model and reports the time, and the CPU time of each process. It also
reports the civilized share, the remnants and the origins. It checks the holdings (only living
factions, at most four a system, no faction twice, each owner holding stations where it rules), every
faction's cradle, and the remnants' references. `LTHEORY_CHRONICLE_DIFFICULTY` sets the settling
difficulty. 2,000 years take, in the game's Lua:

| Systems | Time | Shared systems at the end | Contested |
|---|---|---|---|
| 200 (disc) | 1.3 s | 41 | 26 |
| 200 (`StandardGalaxy`) | 0.9 s | 15 | 11 |
| 1,000 (disc) | 8.2 s | 217 | 98 |

A new game's galaxy has 80 to 120 systems: its history takes 0.4 to 0.7 s. About one start system in
four holds several factions (7 of the first 30 seeds; seed 2's two are at war).
`LTHEORY_CHRONICLE_STARTS=1-30` surveys new games: for each seed, the galaxy and history a new game
makes, and what its start system is seeded with.

The spell-and-jump historian (`Modules/History`) remains the tool that checks the model's short-term
rates against the live game.

### Civilized and uncivilized space

How far civilization spreads follows from a rule, not a quota. A system's hardness to settle is
(1 - habitability) × (1 + danger) × its distance from the settler's system, measured against the
galaxy's mean link. Ruins are half as hard. A faction settles the easiest unowned neighbour of its
systems whose hardness, times the settling difficulty, is within reach (0.75), and pays more for a
harder one. Systems beyond every faction's reach stay uncivilized.

The settling difficulty is `GenConfig.historySettleDifficulty` (1 by default); a scenario's
`historySettleDifficulty` overrides it. On a 200-system `StandardGalaxy`, after 2,000 years:

| Difficulty | 0.5 | 1 | 1.5 | 2 |
|---|---|---|---|---|
| Civilized systems | 91% | 77% | 67% | 37% |

The history is deterministic from the seed: two runs give the same chronicle, line for line.

### Cradles and origins

Every faction records its cradle (`CivFaction.cradle`), the system it rose in: a founder's first
capital, or the system a breakaway broke away in. It also records the traits that cradle gave it
(`CivFaction.origin`, `CivModel.Origin`), which bend what it does:

| Origin | From a cradle that is | Effect |
|---|---|---|
| hardy | harsh (habitability under 0.45) | Settles at 0.7 of the difficulty. |
| garden | rich (0.8 or more) | Aggression -0.1. |
| martial | dangerous (danger 0.5 or more) | Aggression +0.15. |
| insular | poorly linked (two links or fewer) | Half the footholds abroad. |
| prospector | rich in rare resources (0.75) or metals (0.9) | 1.3 times the research. |

### Remnants

The model keeps what its history leaves behind (`CivModel.remnants`, `CivRemnant`), as data only; the
live game places none of it yet:

- **ruins:** stations a faction left in a system, because it was driven out, fell or collapsed, with
  the event that caused it. Ruins are marked `resettled` once someone settles among them.
- **wreckage:** stations destroyed in a war, by raids or in a takeover, per system, faction and war.
- **battlefield:** ships lost in a system's battles of a war, with both sides.

A remnant grows while its cause goes on: one war's raids on one system make one wreck field.

What comes next, the model as the factions' strategic layer in the live game and what the history
leaves to discover, is designed in [`ai/history.md`](../../ai/history.md).

### Seeding a new universe

A new game runs the history before the spawner populates the star system: `Genesis` runs
`GenConfig.historyYears` (2,000 by default) over the game's galaxy from the game's seed (or, in a
scenario without a galaxy, a stand-in of `historySystems` systems). `Shared.History.Seeder` then lifts
the history's present into the system's planned economy (`EconomyLayoutComponent`). The system is the
galaxy's start system, the history's system of the same id; without a galaxy, the history's most
developed system stands in.

- **Factions:** each faction present in the system becomes one of its factions, with the history's
  name and the live kind its polity reads as (a Throne a kingdom, a Syndicate a trading guild).
  A system no faction holds is settled by the factions of its nearest held systems, each with a
  foothold. The marauders and independents stay as planned.
- **Stations:** the layout's station kinds are scaled by the system's held stations against the
  measured nine. A young system has fewer stations; a developed one has more, placed round the same
  planets at further angles. They are dealt to the factions by their holdings, so the largest holds
  the chain's core.
- **Ships:** haulers and miners by each faction's live stations, as far as its fleet there fills them.
  Its ships past what its stations need (a war fleet) are fighters. A faction present with ships alone
  gathers them at a place of its own.
- **Relations:** from the history's: at war, hostile (disposition -0.8, baseline -0.6); at peace,
  from friendly (0.4) without tension to cool (-0.3) at the tension of a war, and at most wary (0.1)
  within thirty years of a treaty. The spawner sets them between the factions it makes.
- **Credits:** each faction starts with up to two days of its tax here, by how full the history left
  its treasury. A history's treasury holds years of tax; a live one spends as it earns.

The chronicle and what the system took from the history are kept (`Genesis.last`) for the game to
show; the Galaxy scenario's overlay lists the system's factions and their wars. The model is deterministic from the seed: faction pairs are keyed by number and walked in
order, since LuaJIT hashes strings with a random seed. A seed always gives the same history.
Scenarios set `historyYears = 0` to play the planned economy as it is; the economy and player
testbeds do unless `LTHEORY_GENESIS_YEARS` asks for a history.

### The timelapse

New Game shows the history as its loading view. `Genesis` runs the history through
`Shared.History.Recorder`, which keeps a frame every `historyTimelapseEvery` years (5): each system's
owner, its rival and whether it is contested, the capitals, each system's stations and the wars on.
`UI/HistoryTimelapse` plays the frames over `historyTimelapseSeconds` (30) on a `GalaxyMap` of the
game's galaxy. Systems take their owner's colour, blended between frames. A contested system is
ringed wide in its rival's colour, and the legend counts them. Capitals are ringed and war fronts
drawn red. The year, the leading faction's era (from the annals), the largest factions and a ticker of
the notable events go round the map. A click, Space, Enter or Escape skips to the present, and a
second one ends it.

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
