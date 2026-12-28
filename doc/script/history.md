# History: a universe's past, and its present

A new universe should start with a past: factions founded, grown, warring and fallen, and a star
system that shows it. A new game runs that history before the star system is populated, within a
budget of five minutes on an M1 Air for thousands of years. The live economy is far too slow for
that, so the history runs a coarse model of its own, calibrated against the live economy.

The history does not stop when the game starts. It is the galaxy's one record of every system, and
keeps running while the game is played, linked both ways to the system the player is in: see
[strategy.md](strategy.md).

## The civilization model

The model is `Shared/History` (`CivModel`). It is plain data, with no entities or engine calls,
so it runs on any Lua state, a worker included. It is deterministic from its seed.

- **Systems:** their links, habitability and credits, and their **holdings**: each faction present
  there, with its stations (production capacity, up to a limit set by habitability), its people and
  the ships it keeps there. At most four factions hold a part of a system at once. Who controls the
  system, its rival and whether it is contested all follow from its holdings. A system also has its
  habitable worlds and the colonies on them ([below](#colonies)).
- **Factions:** treasury, fleet, research, era, aggression, and the wars they are in.
- **Relations:** tension, war, weariness and the last treaty, for each pair of factions.

Its processes (`Shared/History/Civ`) step it a year at a time, each about one thing. The first three
work at the galaxy's scale, the next three at the systems':

| Process | What it does |
|---|---|
| `Economy` | Each holding's stations earn their net and pay their faction's tax, scaled by era, manning and war (an enemy in the system or next door); its people grow toward what its stations and colonies support. |
| `Investment` | A faction keeps the fleet its stations call for and replaces attrition. Past a reserve, it builds stations where its people are and there is room, settles unowned neighbours within its reach, founds footholds in neighbours' systems and colonies on free worlds. A treasury past ten years of tax flows back into its systems. |
| `Order` | Each system's order and piracy (below): order follows what its holder pays for security; piracy grows where order is low and trade is worth taking, and roams along the links (moved, not copied). Havens rise in lawless space no one holds and may become pirate realms. |
| `Diplomacy` | Tension builds along shared borders: links between two factions' systems, and more for each system both hold stations in. Past a threshold either leader may go to war, or neither ([careers.md](careers.md)); weariness ends a war in a treaty, sooner for a side that has lost half of what it went to war with. |
| `Strategy` | What the leaders and officers decide ([careers.md](careers.md)): the goals of a faction at war and who has charge of each, where its leader lives. |
| `HomeFleet` | From the game's start on: the battle groups a rich realm keeps at home, their upkeep and what they lost ([below](#home-fleets)). |
| `Deployment` | Fleets, but for the home fleets: at peace, spread over a faction's holdings by stations. At war, most go to the goals its leader set, the rest to its garrisons, more on the borders and where the leader lives. |
| `Conflict` | Battles, system by system, wherever two factions at war are both present: each loses ships to the other's strength there. The side well ahead takes a share of the other's stations and people there each year; a side merely ahead raids. |
| `Control` | Tallies each system: it passes to the faction that stands highest there by its stations and colonies, a conquest when taken from an enemy. An owner that loses its capital moves it, or falls apart. |
| `Events` | Eras reached by research, secession of far systems and of cut-off local branches, the collapse of a broke faction, plague. |
| `People`, `Stats` | Rulers' lives, successions and coups; a census every 25 years for the annals. |
| `Market` | Each system's goods: made, used, stocked, priced, and carried along the links (below). |

Every turning point goes into the model's chronicle.

A process may be **continuous** (`continuous = true`): it can step any span of years, not only a
whole one. The live history steps those every tick and the rest a year at a time;
`CivModel:run(years, step, skipContinuous)` leaves them out for a caller that steps them itself.
### At any step

The same start gives the same history stepped by a year, a tick or less ([scale.md](scale.md), step
8): `Strategy/StrategyModelTest` (`stepping`) runs one start on by a year, a tick (1/48 year) and a
tenth of a tick, and holds the histories to the same owners in nine systems of ten and their amounts
and counts within a tolerance. What makes it so:

- **Chance as hazard.** A chance event (a colony, a foothold, a secession, a branch breaking away, a
  plague, a ruler's death or murder) befalls its subject (a faction, a ruler, the galaxy for plagues)
  when the sum of its rate over time passes a threshold drawn from a random stream of the subject's
  and the kind's own (`CivModel:happens`), which is then drawn again. What an event picks at random
  (a name, a successor, a branch, a system) comes from the subject's stream (`CivModel:draw`). The
  streams are plain numbers on their subjects, seeded from `streamSeed`, so what befalls one faction
  doesn't hang on how often the others drew, and a save keeps them. The model's own generator makes
  the galaxy and its founders only.
- **Rates in closed form, calibrated by the year.** An amount a year's step changes by a law (a
  pair's tension decays and builds, people close a share of the gap to what their stations support,
  a battle takes or wrecks a share of the weaker's stations) changes over any span by the same law
  compounded: a step of a year gives what it always did, and twelve of a month give the same.
- **Allowances.** A holding builds a station a year at most: its allowance grows by the years it
  waits, so fine steps build what a year's step does.
- **Battles in parts.** A battle's sides wear each other down through the year, so a step longer
  than a month is fought in parts of a month at most (`battleStep`).
- **Thresholds every step.** A war at `warAt`, a treaty, an era, a collapse, a system changing hands:
  checked after every step, so a fine step finds them within the step and a year's at the year's end.
  That, and the order of the processes within a step, is what still parts a year's step from a fine
  one: a war a month sooner or later.

### The market

`CivMarketProcess` (continuous) is the galaxy's economy where no live economy runs. Six coarse goods
(ore, metals, fuel, food, goods, arms), each with a base price; each system has a stock and a price
of each, in flat arrays in `model.market` (system `id`'s good `g` at `(id - 1) * 6 + g`), so a step
makes no tables and costs a few operations per system, good and link.

- **Made:** ore, fuel, goods and arms by the system's stations (ore and fuel by its richness, arms
  doubled when contested); metals smelted from ore on hand; food by its people and habitability; and
  by its colonies the goods their own people use.
- **Used:** metals and fuel by its stations, food and goods by its people, fuel and arms by the
  ships kept there (arms tripled when contested).
- **Stock and price:** what is made less what is used, of which a share is lost each year (spoiled,
  worn, sold beyond the model). The price answers the stock against a buffer of a quarter-year's
  use, within 0.25 to 5 times the base. A good sells at its base where a system makes 1.25 times
  what it uses, and the outputs are tuned so that the galaxy as a whole does about that.
- **Prosperity:** the share of what its people and stations needed that the system had. It scales
  its stations' output (`CivEconomyProcess`, from 85 % to 103 %).
- **Trade:** along each link, a good goes from the cheaper end to the dearer while the gap pays for
  carrying it; each unit earns both systems a margin.
- **Convoys:** a live faction's trade convoy buys from and sells into a system's stock too
  ([convoys](convoys.md)), at the prices the same formula gives (`priceAt`, `stockAt`).

At 5,000 systems a market step takes about 11 ms on an M1 Air, whatever the span; a whole year of
every process, about 10 ms more (`Strategy/StrategyModelTest` measures both). The map's overview of
a system shows the goods furthest from their usual price.

### What a faction needs

The market is not only told, it is acted on. After each market step `Shared/History/Needs` surveys
what each faction runs short of (`faction.needs`, 0 to 1 a good): how dear a good is where its
stations are, less what it lacks everywhere, since what everyone lacks alike is nothing to take from
another.

- **War.** A faction covets a neighbour's systems by what they make to spare of what it needs
  (`Needs.covets`). Their tension builds faster by it (`DiplomacyProcess`, `covet`), a leader goes to
  war on worse odds for it (`StrategyProcess`, `wantOdds`), and one who declined is asked again once
  there is more to gain. A war for a good says so: "goes to war with ... over food" (the event's
  `outcome`, and its [reason](#every-event-says-why)).
- **Goals.** The systems that make what is needed are attacked first (`wantWorth`).
- **Peace.** Trade between two factions ties them (`Needs.tie`, the share of all their trade that is
  with each other) and slows their tension (`peaceOfTrade`). War cuts it: nothing is carried across a
  border between two at war, so both miss what the other sold them. A faction short of food and fuel
  tires of war sooner (`hungerWeariness`).
- **Settling.** New stations go first where there is more of what is lacking (`needSettles`).

About one war in six is over a good more than over anything else. `Strategy/NeedsTest` holds all of this.

### Every event says why

A war, a peace, an oath broken or given, a breakaway and a coup each have a reason (`Shared/History/Reasons`). The
process that decides writes the strongest one into the event at that moment: `why`, one short word, and `whyOf`, one id
whose kind goes by the word. Nothing is worked out later, nothing is drawn for it, and nothing decides differently.

| War | when | `whyOf` |
|---|---|---|
| `lost` | the other took a system in the last 100 years and still holds it | the event it was lost in |
| `word` | the other broke its oath or broke away in the last 60 years | that event |
| `free` | the attacker did so itself | that event |
| `good` | the attacker covets a good of the other's | the good; `outcome` names it |
| `grudge` | the two leaders are rivals | the other leader |
| `sworn` | an oath: to keep it, to be free of it, or to stand by a liege | the liege |
| `border` | none of these | the system their border runs through |

An old loss or a broken oath weighs less with the years, a good by how short it is. A peace has a beaten side (`systems`,
`ships`), a shortage (`hunger`), weariness, or the end of the war it was joined for. An oath broken names what took most
from the loyalty (`CivAllegianceProcess:target`), a coup what made it possible.

`Narrator` ends the event's line with it, from each side's view; the chronicle, the map and the docks tell that line. The
local history says what a neighbour's war is about while the reason stands (`Reasons.stands`): when the lost system has
come back, the war has lost its point. The [news](news.md) have sentences of their own. Events from before reasons were
kept have none and are told without one.

`History/ReasonsTest` checks over whole histories that every war's reason is true when it is written down.

### What play writes

The running game writes into the same record (`Shared/History/LiveEntries`, from `Mind`:
[strategy.md](strategy.md)): battles, stations lost, the player's kills. A war of small fights would fill it with
lines that say the same, so what happens again is one entry with a number: the same kind of thing between the same
ones, in the same system and the same year. The entry's `magnitude` adds up, a battle's `lost` keeps what each side
lost, and `times` counts the fights. The telling gives the number ("fight 4 times at", "destroys 3 stations of").
Nothing is left out for being small: a battle of `battleLosses` ships or more makes an entry, and a smaller one counts
in the entry its sides have that year.

A fight that became a [legend](#the-players-deeds) goes on in its entry (`legend`) until it is over. What comes after it
is another entry, so a battle with a name is told with its own losses.

Everything written while the game runs, by the history's own processes too, has the seconds of play it was
written at (`played`) and was last added to (`grew`). The past before the game has neither. An event that happened in no
one system (a war declared, a treaty, a new leader) has the system it is about in `near`: the capital of the
faction concerned, the one attacked or the one who sued for peace. `place` stays empty for those, as the
telling of a place's own past goes by it.

All of these fields are optional, so an older save's events stay as they are.

### The chronicle

`Shared.History.Chronicle` indexes the model's events by the system they happened at, newest first,
and `Chronicle.lines` tells them (`Narrator`). The index is rebuilt from the events, so it is not
saved. Events the live game writes (battles, lost stations, the player's deeds) go in beside the
history's own; the map's overview of a system shows its last few.

### Calibration

The model's rates (`CivRates`) come from 24-hour `Testbeds/EconomySim` runs of the standard star
system (nine stations, one faction and the marauders), seed 1. Each rate keeps the daily
measurement it comes from, so a recalibration changes the measurement and the rate follows.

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
makes (`LTHEORY_GALAXY=Small,3` for another size and dimensions), and what its start system is seeded with.
It ends with the starts that offer the most by themselves: stations to trade between, some piracy, and war
fleets of two sides in a system next door.

### Ways

Systems are joined by the galaxy's links, and a link is crossed through gates at both ends. Which links have gates, how
big and by whom, is the history's to say (`Shared/History/Ways`, `CivModel.ways`: one record a link, by its index), and
it is saved with the history. So a gate stays what it was built as, whoever holds the systems later, and a load brings
back the same gates. `Shared/Galaxy/GalaxyGates` shows the ways as gate records for navigation and the map, and brings
them up to date when `wayVersion` moves. `History/WaysTest` checks it.

How civilization spreads is a ruleset (`GenConfig.historySpread`, `CivModel.spread`, `Config/Gen/Rulesets/History`).

**`StandardSpread`**, new games: ways are opened one by one (`Civ/SpreadProcess`).

- **How hard a way is:** its length against the galaxy's mean link, more through a nebula (`nebula`) and across the gap
  between two clusters (`gap`). The system at its end adds to that: little life, danger and lawlessness make it harder,
  ruins half as hard (`Ways.difficulty`).
- **Who dares it:** a people builds gates from its second era on, up to `reach`, and `reachPerEra` more with each era.
- **What it costs:** a voyage, an outpost and a gate at both ends, times the difficulty, from a fund every realm puts a
  share of its tax into (`fund`) and spends on nothing else.
- **Stable wormholes** (`galaxy.md`) are open from the beginning and need no gates. Whoever lives near one settles
  through it with an outpost alone, and may learn from it, once, how gates are made (a find).
- **Far colonies,** behind a hard way (`farAway`), govern themselves, sworn to who founded them. Some breakaways stay on
  as vassals, a vassal behind its liege's only gate is more loyal, and small realms seek the shelter of a far stronger
  neighbour (`shelter*`): that is how one large empire can come about.
- **Fallen realms:** a gate no one holds at either end turns derelict. Mending it costs a share of a new one.
- **Pirates** build no gates. They gather in wild systems next to a rich one (`wildLure`), and a pirate realm gets one.
- What passes between systems, trade, borders, war and flight, passes over the ways that work (`system.open`).
- `liveliness` makes sure a game starts among at least `startSystems` connected, settled systems.

The running game goes on with the same work ([expeditions](travel-and-weather.md#wild-space)).

So life fills some regions and leaves others wild. On normal galaxies, at the default settings, a bit over half of the
systems are settled after 2,000 years, wild systems lie next to each other, and in some galaxies one realm with its
vassals holds most of what is settled.

**`OpenSpread`**, histories run without a `spread` and saves from before it: every link can be crossed while the history
runs. The gates are worked out once, when the game first asks: between every two civilized systems, and one way out of the start system in any case. A system settled later
joins its neighbours.

### Civilized and uncivilized space

How far civilization spreads follows from a rule, not a quota (for new games "Ways"). Under the open rule a system's hardness to settle is
(1 - habitability) × (1 + danger) × its distance from the settler's system, measured against the
galaxy's mean link. Ruins are half as hard. A faction settles the easiest unowned neighbour of its
systems whose hardness, times the settling difficulty, is within reach (0.75), and pays more for a
harder one. Systems beyond every faction's reach stay uncivilized.

The settling difficulty is `GenConfig.historySettleDifficulty` (1 by default). On a 200-system `StandardGalaxy`, after 2,000 years:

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

### Allegiance

Factions are all the same kind of thing. Governing and being a sub-faction are relations a faction
holds now, and any faction can hold either. A sub-faction records its liege (`CivFaction.liege`) and
how loyal it is to it (`CivFaction.loyalty`, 0 to 1); `CivModel:pledge` sets or clears both.

Sub-factions come from these events (`EventsProcess`):

- **Charter:** a faction that controls at least four systems now and then charters a sub-faction in
  one of its own systems away from its capital, the one where it holds the most stations. A third of
  its stations there become the new faction's. The new faction starts highly loyal (0.7 to 1), with
  the system as its cradle and its liege's naming culture.
- **A branch sworn to a governor:** a branch that breaks away in a system another faction governs
  swears to that governor if the two share an origin (a trait in common, or no traits either). Its
  loyalty starts between 0.4 and 0.8.
- **A loyal branch:** a branch with no governor of its origin stays sworn to the faction it came from
  about a third of the time, with loyalty between 0.5 and 0.9. The rest stand alone, as before.

A secession and the first factions stand alone. Outside factions are never absorbed by settling in
someone's space.

While a sub-faction is sworn, the borders it shares with its liege build tension only as far as it
is disloyal: `DiplomacyProcess` scales their tension by one minus its loyalty. A war between them
ends the allegiance, and so does the liege's fall.

Loyalty moves (`AllegianceProcess`, each year a tenth of the way toward a target). The target starts at
0.75 and goes:

- up or down by up to 0.1 with the standing toward the liege (the tension between them);
- up or down by up to 0.1 by the sub-faction's own temper, drawn when it swears;
- down by up to 0.25 as the bond fades, over the 400 years after it swore;
- down by up to 0.8 as the sub-faction outgrows its liege: nothing at 0.6 of its strength, all of it
  from twice its strength on;
- down by 0.15 while its treasury can't pay its upkeep;
- down by 0.1 for a different origin;
- down by 0.05 for each of the liege's wars, up to three.

What comes of it, in the chronicle as `allegiance` events:

- **independent:** under loyalty 0.35 a sub-faction may break away, the more likely the less loyal it
  is. If it has at least half its liege's strength, the tension between them is set to war's edge;
  otherwise the split is cold, at half of that.
- **switched:** under 0.45 it may go over to a neighbouring governor at peace with it, one of its
  origin or one stronger than its liege. It starts at loyalty 0.6 there, and the old liege resents it.
- **absorbed:** a weak independent faction of one system (under a fifth of the governor's strength)
  now and then (0.4 % a year) joins a neighbouring governor of its origin that it gets on with.
- **rise:** a sub-faction that comes to hold the most stations in a system its liege governs takes it
  in peace (`ControlProcess`'s dominance, told as a rise).

No faction swears to one of its own sub-factions, so lieges never form a ring.

**Levy.** A holding in a system another faction governs, at peace with it, pays the governor a levy out
of its station tax (`EconomyProcess`). The share depends on the governor's kind of state
(`CivRates.levy`, by `NameCulture.KindOfPolity`): empires take 30 %, kingdoms 25 %, corporations 20 %,
trading guilds 15 %, unions 10 %. Each faction keeps the share of its tax it paid away of late
(`levyShare`) and the levies it takes a year (`levyIn`). The levy costs loyalty: half the share paid
comes off the loyalty target.

**Wars.** When a faction goes to war (`DiplomacyProcess`), each of its sub-factions takes a stand:

- at loyalty 0.6 or more, with the enemy within its reach (in a system it holds stations in, or
  governing one next to it), it joins: it goes to war with the enemy, and that war is tied to the one it
  was joined for and ends in peace with it;
- under 0.3, when the enemy is the stronger, it goes over: it swears to the enemy and goes to war with
  its old liege;
- otherwise it stays out.

A war between a liege and its own sub-faction is theirs alone. Joins and defections are `allegiance`
events in the chronicle. A pirate realm swears to no one, and the live game's marauders stay outside it.

Governed space is computed, not stored. A system's governor is its owner (`ControlProcess`). A
faction's realm (`CivModel:realm`) is the systems it governs plus those its sub-factions govern, and
theirs in turn. The space round a planet belongs to the live game, since the history has no planets.
The live game carries the allegiances, the governors and the levy into the system the player is in,
and gives the player a faction of their own that swears to a governor the same way
([factions](factions.md#allegiance-and-governed-space)).

`Testbeds/Chronicle` checks every liege (a faction, not itself, standing while its sub-faction
does, not at war with it, no ring of lieges) and logs how many living factions hold one.

### Colonies

People live on a system's planets as well as on its stations. A system has `worlds`, the planets
people can live on: about three in the most habitable systems, none or one in the poorest, at most
`maxWorlds`. They are drawn from the system's own random stream, so adding them moved no other draw.
Each world after the first is less habitable than the one before.

A **colony** (`CivColony`) is a faction's on one world, one colony a world:

- **Founding:** settling a system founds the settler a colony on its best free world, or gives it
  the best colony left free there. Now and then a faction with means founds another on a free world
  of the system its people are most in (`colonyChance`, at a station's cost), told in the chronicle
  as a colony founded on a world of that system.
- **People:** a colony supports people by its world's habitability (`colonyPop` at the best). They
  are part of its faction's holding there: the holding's people grow toward what its stations and
  colonies support together, and a colony's people are its share of them (`CivModel:colonyPop`).
  Its size follows from them: an outpost, a settlement (`settlementPop`) or a city (`cityPop`).
  Only stations' crews man stations: colonies add people, not output. A colony's industry makes the
  goods its own people use, so its people weigh on the market only by their food.
- **Control:** each colony weighs as `colonyWeight` stations in who controls its system
  (`CivModel:standing`).
- **Changing hands:** a colony lives by its faction's stations in the system. A faction taking a
  system from an enemy, or driving it out, takes its colonies. A faction whose stations there are
  gone, or that leaves or falls, leaves its colonies free, and the next settler takes them.

A model saved before colonies gets them on load (`CivModel:ensureColonies`): each system its worlds,
and each faction holding stations there a colony, as settling would have given it.

`History/ColonyTest` checks these rules on a hand-made galaxy and over a whole history.

### Remnants

The model keeps what its history leaves behind (`CivModel.remnants`, `CivRemnant`). In the live
system, `SignalSystem` places them as signals to find, all but resettled ruins
([discovery](discovery.md#signals)):

- **ruins:** stations a faction left in a system, because it was driven out, fell or collapsed, with
  the event that caused it. Ruins are marked `resettled` once someone settles among them.
- **wreckage:** stations destroyed in a war, by raids or in a takeover, per system, faction and war.
- **battlefield:** ships lost in a system's battles of a war, with both sides.
- **haven:** a pirate haven's den, left when the haven fell; its faction is the one that broke it (or
  the pirate realm that held it). Found as a "Pirate den" signal.

A remnant grows while its cause goes on: one war's raids on one system make one wreck field. A
battlefield also keeps each side's losses (`lostA`, its `faction`'s, and `lostB`, its `other`'s).

What comes next, the model as the factions' strategic layer in the live game and what the history
leaves to discover, is designed in [`ai/history.md`](../../ai/history.md).

### Legends

What of a history is remembered by name is its legends (`CivModel.legends`, `Shared/History/Legends`).
They are made once, after the history has run and its annals are scored, from its events and remnants.
The pass changes neither and never draws from the model's own streams, so a seed's history is the same
with and without it. It is one walk over the events, figures and remnants.

- **Battles:** each battlefield that cost at least `minShips` is a legend, with its war, its sides (the
  losers first), what each lost, the winning and the losing admiral where the history knows them, and what
  came of it: the capital taken, a conquest, a seizure, a raid, or nothing (`Legends.Outcome`).
- **Notable** battles are named: those whose outcome the annals tell of, and those that cost at least
  `trailShare` (half) of what the war's costliest did, at most `maxPerWar` of one war.
- **The trail:** a war's notable battles point on to each other (`next`) in the order they were fought. The
  last points to what the war left to find, a legend of its own: the **old capital** where one was taken,
  else the **lost fleet** of the side that lost most in one battle (`fleetShips` or more), else a **cache**
  of the losers', a jump from where the war was lost.
- **Names** are templates by a legend's kind, a battle's outcome and the losing side's voice, drawn with
  an RNG of the legend's own (`Legends.rngOf`: the history's seed and the legend's id).
- **The telling** (`Shared/History/LegendTeller`) is made when a legend is found. A battle's site tells the
  war, the battle, the losses, who led and where the trail goes on, in the losing side's voice; the captains
  lost there each left a last entry in their own side's. Its words are the ruleset's too.

The settings and names are a ruleset, `Config/Gen/Rulesets/History/StandardLegends.lua`. Legends are kept
in id order and only ever added to; the save keeps them, and a save from before them gets them as it loads.
`Legends.at` finds a system's, `Legends.ofRemnant` a battlefield's.

#### Places named after legends

Systems and planets keep the galaxy's names. What lies in a system may bear a name of its past:

- a remembered battle's **site** is the legend's own (`doc/script/discovery.md`);
- the **ore field** nearest to it bears an admiral's name, the losing side's or the winner's, as the losers
  tell it (`Legends.fieldName`, the ruleset's `fields`). `NamedPlaces` names the fields as the system's
  signals are placed, battle by battle in the order of the legends; the name stays in the field's spec;
- the first **station** of a faction where it rose bears its founder's name, while the faction still has
  stations there. Each founding, schism or charter leaves a `cradle` legend for it (after the wars', so theirs
  keep their ids), and `Seeder.nameStations` puts its name on the plan; the station keeps what it is named for
  (`NamedFor`). A colony's port keeps its planet's name.

The player learns the story behind a name (`LegendLore`; `Knowledge`'s `legend` space, by legend id): by
examining a legend's site, by surveying the place, or at the dock of a faction it is about, which tells one
story not heard yet at each docking (a line in the docked top strip). The map's panel then says whom the place
is named for and what happened. Field names and what the player learnt are saved, both optional.

`History/PlaceLegendsTest` checks the galaxy's names against the history, and names, learning and saving in a
running game (`LTHEORY_PLACES_SHOTS=<dir>` for a screenshot).

#### Famous ships

Each admiral with a deed to their name had a **flagship**, a legend after all others
(`Shared/History/ShipLegends`). Its name is the ruleset's (`ships`): a virtue for a grand voice, a word of the
culture or the admiral's family for the others. Once the admirals of a name have fame enough (`shipFame`), their
faction gives it to a next ship now and then (`passOn`). Ships of one name of a faction are counted: "Vigilant
IV" is the fourth.

In the running game the first warship a faction of the history has in the live system, the largest of its war
fleet when it has one there, is its lead (`Flagships`, as `SpawnerSystem:spawnAgent` names it): one of the
faction's most famous names (`shipNames`) with the next numeral, named for the admiral who bore it last
(`NamedFor`). All other ships bear their kind's name. The lead is a legend too, so the numerals go on from it:
the same ship is there on another visit, and once it is lost the next warship takes another numeral. Its legends
are saved with the history.

`History/ShipLegendsTest` checks the numerals and deeds, and a live lead warship through a loss, a save and a
visit elsewhere.

#### The player's deeds

The running game adds to the legends (from `Mind`: [strategy.md](strategy.md)). A battle between two factions in the
live system that costs `minShips` ships is remembered by the names of the past's battles (`Shared/History/LiveLegends`).
What the player does (`Shared/History/LiveDeeds`) needs far less:

- **A fight they took part in** counts from `playerShips` ships lost, all sides together: theirs, a realm's and
  raiders without one. Ships lost near the player within ten minutes of each other are one fight, and it is theirs
  once they hit or were hit in it (`PlayerFights`). It is a deed, a crime where one of theirs was seen, or a
  defence against raiders, and is named so.
- **Good done at a station**: one saved from a raid, one founded, one brought at least half of what it had run
  out of, and an old trail followed to its end (`CivEvent` `goodDeed`; the event `built` for a new station).

`Modules/History/PlayerDeeds` gathers these from what the game reports and hands them over with the tick. Each is a
line of the chronicle and a story for the news. The strongest of an evening (`eveningS` of play) in a system gives
a place its name, "The Lone Captain's Stand" or "Free Company's Landing" (`deedWeight` weighs the rest against a
fight's ships), and a galaxy keeps `mostNames` of them: the weakest gives way, and the place is called as before
when it is next made. The field of the player's own fight holds no credits.

A fight goes on from tick to tick of the live history while ships are lost
in it, and what it costs after it became a legend adds to the legend's losses. The first tick without a loss
ends it. Fights under way are kept in the model (`fights`) and saved with it.

It is a legend like the others: when the system is entered again its battlefield is a signal where the fight was
(where most of the losers' ships were lost, `mark`), with the losers' telling and their captains' logs, the
nearest ore field takes its name, and stations tell of it. Its signals are placed after all others, so those
keep their placement indices.

`History/PlayerDeedsTest` checks the counting of fights and which deeds keep a name; `Strategy/PlayerLegendTest` plays a win past the threshold through a visit elsewhere and a save.

`History/LegendsTest` checks the rules on hand-made wars and over a whole history, and the telling; `Testbeds/Chronicle`
times the pass.

### Order and piracy

`OrderProcess` (`Shared/History/Civ/OrderProcess.lua`) gives each system two numbers, 0..1:

- **order:** how well its holder keeps the peace. It moves toward a target each year, closing
  `orderRate` of the gap.
  - The target is `heldBase`, plus the rest in the share of full security its owner pays for
    (`security` against `securityNeed`, which grows with its stations and its piracy).
  - It is lower where the system is contested or on a war front, and higher in a pirate realm's own
    space.
  - A system no one holds sinks toward none.
  - A lost holder, a new one or a secession knocks order down at once.
- **piracy:** how much raiding its traffic draws.
  - It grows where order is low and trade is worth taking: the system's `flow`, the value the market
    carries through it of late.
  - It falls where order is high, and drains away where there is nothing to take, so wild space no one
    trades through stays quiet.
  - A little of it roams to the linked systems each year; three times as much from a pirate realm's.

A system's **lawlessness** is `piracy × (1 − order)`, and it feeds back:

- Its stations make less and its people grow slower, by up to `lawlessOutput` (`Economy`).
- Its links cost more to carry goods along: the carry cost times up to `1 + lawlessCarry` (`Market`).
  Trade goes round it, and prices drift apart across it.
- It is harder to settle (`lawlessSettle`, `Investment`): a quarter again as hard at full lawlessness, as frontiers are lawless by nature.

**Security is an investment.** After its fleet, a faction pays for order in each system it governs, as
far as it pays back: up to what the system's lawlessness would cost the stations there, at its piracy,
and never more than full order costs. In all it spends between 1 and 10 % of its tax
(`securityFloor`, `securityCap`), so no faction goes bare or broke on it. A rich, quiet system pays little; a rich system beside pirate
space pays more; a poor one in lawless space may not be worth it.

**Lawless and cleared.** A system with stations, or ruins, falls into lawlessness past 0.5 (a `lawless`
event). It is cleared again under 0.15 (`cleared`, with the years it took).

**Havens and pirate realms.**

- A haven rises (`haven` "rose") where piracy stays at least `havenPiracy` for `havenYears` in a
  system no one holds, beside a held one (prey).
- After `realmYears` left alone, it may become a **pirate realm** (`haven` "realm"): a faction of the
  `Freehold` polity, marauders in the live game (`NameCulture.KindOfPolity`).
  - It holds the system and keeps its own space orderly (`freeholdOrder`).
  - It takes a toll on the trade through its systems in place of a levy; live, its gates and its passes do
    ([law](law.md#pirate-realms-l10)).
  - It sends its raiders out to its neighbours.
- A haven whose system is taken, or made orderly, falls (`haven` "fell") and leaves a `haven` remnant.

Cost: one pass over the systems and their links a year, and two numbers a system, saved with the
systems. `History/LawlessnessHistoryTest` checks all of it, and holds the process to a tenth of a
year's cost on a history of 3,000 years of 1,000 systems. What the live game makes of it is in
[law](law.md).

### Home fleets

A realm rich enough keeps battle groups (`BattleGroupDefs`) at home, part of its fleet that never goes to its
wars' fronts: a battleship with a destroyer, a frigate and two fighters (`Line`), a cruiser with a corvette
and a fighter (`Cruiser`), or two frigates and four fighters (`Squadron`).
They are what the player sees of its power in times of peace.

- **How many** is a matter of money: a quarter of what the realm takes in a year of peace pays for whole line groups,
  what is left for one squadron at most (`HomeFleets.afford`). A realm that can't pay for a line group keeps a cruiser
  group when it has `middleFrom` times what that costs, a poorer one a squadron, a small one none; pirate realms never
  do. They are at most 30 % of its fleet when they are set up, and a realm keeps those it has through a somewhat
  leaner time. A squadron it has stays one.
- **Where:** the first where its leader lives, the next where it has the most stations, one a system and a second
  only at the first. Only the faction that governs a system keeps one there.
- **What they cost:** a fighter's upkeep of the live game for each ship by its `upkeep` in fighters', out of the
  realm's treasury at every step, the same whether the player is there or not. The live faction's account
  doesn't pay for them.
- **What they lose:** a battle in the system costs them their share of the ships lost there, the lightest first.
  The realm's fleet is refilled as ever (`Investment`); a group takes what it is short of from it at
  `hullsPerHour`, the largest ship first.

In the live game the base mends their ships at anchor for the faction's credits ([Repairs](docking.md#repairs)).

They are the holding's `home`: the groups and the ships there are of them, by kind. A holding's `fleet` counts them.

**They begin with the game.** `Genesis` sets them up on the history's present (`CivHomeFleetProcess:begin`), before
the first system is seeded, so the history that led there is the same with and without them. A game saved before
there were any gets them as it loads: everywhere at once but in the system the player is in, whose own come when
the player has left it (`awaited`), so that no fleet appears beside them.

**In the live system** `HomeFleetSystem` has their ships, each marked with its group (`HomeFleetComponent`). They are built
with the system, ship for ship, by the faction's naval base (its shipyard, else its largest station), and its
admiral has them lie at anchor there and patrol ([factions](factions.md#in-peace)): one of the realm's officers
without another post, the same each time the player comes (`CivHolding.admiral`). The game says which there are: a
tick writes their count into the history, apart from the faction's other ships, which stand for the history's by a
ratio. A ship a group is short of is ordered at the shipyard, one at a time, with money of the realm's.

Cost: a pass over the factions and their holdings a step. `History/HomeFleetsHistoryTest` checks the model's side,
`Testbeds/HomeFleet` the game's.

### Seeding a new universe

A new game runs the history before the spawner populates the star system: `Genesis` runs
`GenConfig.historyYears` (2,000 by default) over the game's galaxy from the game's seed (or, in a
scenario without a galaxy, a stand-in of `historySystems` systems). New Game's galaxy step sets the
years (250 to 5,000) and how hard new systems are to settle (`historySettleDifficulty`, 50 to 200 %).
`Shared.History.Seeder` then lifts the history's present into the system's planned economy
(`EconomyLayoutComponent`). The system is the
galaxy's start system, the history's system of the same id; without a galaxy, the history's most
developed system stands in.

- **Factions:** each faction present in the system becomes one of its factions, with the history's
  name and the live kind its polity reads as (a Throne a kingdom, a Syndicate a trading guild; [names](names.md)).
  A system no faction holds is settled by the factions of its nearest held systems, each with a
  foothold. The independents stay as planned.
- **Raiders:** as many marauders as the system's piracy calls for (`Lawlessness.pirates`), none in a quiet
  one. In a pirate realm's own system they are the realm's own. Each faction's defense budget starts at
  the share of its tax there that it spends on the system's security ([law](law.md)).
- **Stations:** the layout's station kinds are scaled by the system's held stations against the
  measured nine. A young system has fewer stations; a developed one has more, placed round the same
  planets at further angles. They are dealt to the factions by their holdings, so the largest holds
  the chain's core.
- **Home fleet:** the battle groups a faction keeps there ([above](#home-fleets)), ship for ship.
- **Ships:** haulers and miners by each faction's live stations, as far as the rest of its fleet there fills
  them. Its ships past what its stations need are fighters, or at war a war fleet of every size of warship, all of
  them ([war fronts](factions.md#war-fronts)). A faction present with ships alone
  gathers them at a place of its own.
- **Relations:** from the history's: at war, hostile (disposition -0.8, baseline -0.6); at peace,
  from friendly (0.4) without tension to cool (-0.3) at the tension of a war, and at most wary (0.1)
  within thirty years of a treaty. A pirate realm is everyone's enemy.
  The spawner sets them between the factions it makes.
- **Credits:** each faction starts with up to two days of its tax here, by how full the history left
  its treasury. A history's treasury holds years of tax; a live one spends as it earns.
- **Colonies:** each colony there of a faction present is a port of that faction's, over the planet
  its world is, its market asking for what its size needs ([colonies](colonies.md#seeded-from-the-history)).

The chronicle and what the system took from the history are kept (`Genesis.last`) for the game to
show; the Galaxy scenario's overlay lists the system's factions and their wars. The model is deterministic from the seed: faction pairs are keyed by number and walked in
order, since LuaJIT hashes strings with a random seed. A seed always gives the same history.
Only New Game (from the menu or `LTR_AUTOSTART`) runs the history by default; a scenario may set its
own `historyYears` (0 plays the planned economy as it is). Test states start without one, and the
economy testbeds run one when `LTHEORY_GENESIS_YEARS` asks.

### The timelapse

New Game's loading screen is the history's timelapse, playing while the game is built. As soon as the
galaxy is generated, `LTheoryRedux:beginHistory` starts the history (`Genesis:begin`) as a task of its
own (`FrameScheduler`), beside the start's task that generates the star system's bodies: the two share
the frame's budget, and neither stalls a frame. `Shared.History.Recorder` takes a frame every
`historyTimelapseEvery` years (5; further apart in a history longer than the default, so the film has
no more frames) into a list the timelapse plays from as it fills: each system's owner,
its rival and whether it is contested, the capitals, each system's stations, the wars on and each
sworn faction's liege.
`buildScene` waits for the history to end (`Genesis:finish`) before it seeds the system
(`Genesis:seedFrom`) and the stations are placed.

`UI/HistoryTimelapse` plays the frames over `historyTimelapseSeconds` (30) on the galaxy in the map's
look: turning, hazy, its systems glowing in their owner's colour (blended between frames), a
territory's links in its colour, contested systems ringed in their rival's, capitals marked, war fronts
pulsing red. The map's panels go round it: the year and the leading faction's era over a timeline of
the whole history (how much of it is written, how much has played), the largest factions, and the
chronicle of the last decades' notable events. It never plays past the last frame written; until the
annals are compiled at the end, the chronicle tells the turning points by their kind. A drag turns and
tilts the galaxy; a click, Space, Enter, Escape or a gamepad's A or Start skips to the present. R turns
the realms on and off: each system in the colour of its holder's realm (the liege it is sworn to, and
that one's, as the frame records them), a sworn holder's system ringed in its own colour, the panel and
the names over the territories listing the realms and only their heads' capitals marked.

The loading page (`LoadingGame`) draws it in place of its still galaxy, under the page's own progress
panel. New Game from the menu and `LTR_AUTOSTART` start this way; test states and captures start straight
away, without one. `Testbeds/HistoryTimelapse` plays it on its own, its history written as it plays, and
captures it (`LTHEORY_TIMELAPSE_SHOTS`; `LTHEORY_TIMELAPSE_REALMS=1` with the realms on).

### The end screen

Played or skipped, the timelapse ends on the screen the player enters the game from (`UI/EnterScreen`). A
skip while the history is still being made comes to it once the history is.

- **The corner of the galaxy:** the timelapse's panels fade, the view moves in on the start system, and
  what lies more than `LocalHistory.REACH` links away dims.
- **The story** comes line by line beside it: the start system and its people, who holds it and since when,
  the neighbours and their wars, a few of the past's events and one place to go and find. Events and the
  place are marked on the map as their lines come. A press before the story is told tells the rest faster.
- **The prompt** ("PRESS SPACE TO ENTER", or A when the player last used a gamepad; `UI/PromptLine`) comes
  after the story, and only once the world is built; until then the build's progress stands there. One press of
  what skips the timelapse enters.
- **Into the game:** the screen goes black, the rest of the start is made behind it (`finishStartGame`),
  and the game comes up out of it once its frames run smoothly (`EnterScreen.arrive`), so a long first frame
  is not seen.

A run nobody watches (`LimitTheoryRedux.unattended`: `LTR_AUTOSTART`, `LTHEORY_MUTE` or
`LTHEORY_BACKGROUND`) enters by itself a few seconds after the prompt.

`Core/NewGameTest` checks it with `LTHEORY_NEWGAME_TIMELAPSE=1` (played while the system is generated),
`early` (skipped while the history is made) and `alone` (a run nobody watches). `LTHEORY_NEWGAME_SEED`, `_SIZE`,
`_DIMS` and `_YEARS` choose the galaxy, and `LTHEORY_NEWGAME_SHOTS` a folder for screenshots
(`LTHEORY_NEWGAME_WINDOWS`: in other window sizes too).

### The local history

The end screen's story is `Shared/History/LocalHistory`: `of` gathers it once, from what the finished
history recorded, and its `…Text` functions tell it. It reads the model and changes nothing, and a fact the
history doesn't have is left out.

- **The holder:** the frames say when the system last changed hands and who had it before; the event in
  that frame's span that gave it to its holder gives the exact year. Without such an event the year is told
  as "about".
- **The neighbours:** the factions with a system in reach, or stations in the start system, and the holder's
  enemies wherever they are; those at war with the holder first, then the nearest.
- **The events:** the annals' notable ones in reach that weigh the most, nearer ones more and a second one of
  a kind less, newest first. What
  the holder's and the neighbours' lines already say is not told again.
- **The place:** `LocalHistory.places` lists what is worth going to (ruins, a pirate den, a battlefield,
  wreckage, a contested system), and the one that weighs the most is told. The game keeps it, and leads the
  player there once the guided start is over ([the named place](missions.md#the-first-missions)).

`History/LocalHistoryTest` compares the stories of every system of a few galaxies with their histories.
