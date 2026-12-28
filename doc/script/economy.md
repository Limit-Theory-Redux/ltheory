# Economy

The economy is the `Economy` module (`script/Modules/Economy`): markets at stations, production at
stations, regrowing yields on asteroids, and AI ships that trade and mine. Ships fly with
[navigation orders](nav/navigation.md) and dock with [docking](docking.md). Everything runs on the
simulated clock: the systems subscribe to `PreSim`, whose time stops while the game is paused and
speeds up with the time acceleration.

`EconomyDemo` (`script/States/App/EconomyDemo.lua`) runs it to watch; `Tests/Economy/EconomyDemoTest`
runs the demo and checks its work; `Tests/Economy/MarketplaceTest` stresses one market with random
orders and prints its price development.

## The parts

| Part | Where | What it does |
|---|---|---|
| `MarketplaceComponent` | a station | Open bids and asks (order entities) and the price state of each item: trade history, emergent price, shifting equilibrium, pull timeout, conditions. |
| `InventoryComponent` | a station, a ship | Item stacks by item id, with an optional mass capacity. Changed through `InventoryManager`. |
| `PlayerBankAccount` | a station, a ship, a player | Credits. `AccountManager:accountOf(entity)` is the entity's own account, or its `Ownership` owner's. |
| `ProductionComponent` | a station | Production modules, one line each: a type of `Shared/Definitions/ProductionModuleDefs.lua` and a size, running a recipe of `Shared/Definitions/RecipeDefs.lua`. |
| `MarketMakerComponent` | a station | Makes the station keep bids for its recipes' inputs and asks for their outputs. |
| `YieldComponent` | an asteroid | A deposit that regrows: its `QuantityComponent` is what is left. |
| `EconomyAgentComponent` | a ship | A trader or a miner, its job and its state. |

`EconomySetup` gives entities their part: `equipStation(station, definition, name)` with a station
template of `Shared/Definitions/StationEconomyDefs.lua` (its modules, credits and stock), `equipAsteroid(asteroid, item, quantity, regrow)`,
and `equipAgent(ship, { role, capacity, credits | owner, name })`.

## Markets

`MarketplaceSystem` matches each market's orders every one to three seconds and settles the trades.

- **Escrow.** `postAsk` takes the goods out of the issuer's inventory, and the room they leave stays
  reserved for them, so they fit when they come back; `postBid` takes quantity times price out of
  the issuer's account, or its owner's (`AccountManager:payerOf`), and the order records which. An
  order that is cancelled (`cancelOrder`, `cancelOrdersOf`), expires or whose issuer is gone gives
  back what is left: the goods to the issuer, the credits to the account that paid them, which
  outlives a destroyed ship.
- **Matching.** Per item, the highest bids meet the lowest asks while the bid is at least the ask. A
  trade is at the middle of the two prices: the seller gets it, the buyer gets the goods and the
  difference to its bid back. Orders of one issuer don't trade with each other; contraband orders
  don't trade on a market.
- **Tax.** A trader that is not the market's station pays it a share of each trade, buying or selling
  (`levyTax`): the market's `tax`, else `defaultTaxPercent` (2 %), doubled (`foreignTaxFactor`) for a
  trader of another faction, as far as its account holds it.
- **Harbour fees.** `HarbourSystem` charges a docked ship's owner a `dockingFee` when it docks and
  `berthPerHour` while it stays, paid to the station, `foreignFactor` times as much for a ship of
  another faction. The player's goods in a station's warehouse cost a fee too (doc/script/player.md).
- **One trader.** A holder's own orders don't trade with each other. `Traders:treatAsOne` adds a rule for
  two holders that are one trader (`areOne`), as the player's ship and warehouse are.
- **At once.** `buyNow` and `sellNow` post an order and match it in the same call, then take back
  what didn't fill: what a docked ship uses.
- **Prices.** Each trade enters the market's history; the market price is then recomputed from the
  book and the history (the original emergent price model): a base price (the history once it holds
  `priceDiscoveryPeriod` trades, else the best prices), moved by the ratio of demand to supply, pulled
  toward the item's start price and the market's shifting equilibrium, clamped to a band around the
  history, with noise that lessens as the market matures. A trade far from the shifting equilibrium
  starts a pull timeout, during which the pull is off. `getSuggestedBidPrice`/`getSuggestedAskPrice`
  and `quote(market, item, exclude)` read the state. The price of a good with no open order goes back to its
  start price over about `quietRelaxS`, so an order taken back doesn't leave the price where it had it.

## Stations

A station's production is a set of modules. Each is of a type (`ProductionModuleDefs`: a smelter, a
foundry, an assembly hall, a drydock, a settlement, ...), runs one recipe its type can run, and has a size
from 1 to its type's `maxSize`. Every recipe is run by exactly one type. Size multiplies a cycle's inputs,
outputs and income at the same duration, so a size-3 smelter makes what three of size 1 make, as one
line. It multiplies the power it draws too (`power`, waiting and running), which is only heard of the station
([Sensors](sensors.md#ships-and-stations)). A station kind (`StationEconomyDefs`) is a template: the modules, credits and stock a station
starts with; after that the station is what its modules are. Saves keep each module's type, size and
recipe by key (`Economy.Production` version 4). Older saves migrate: a version-1 line loads as a module
of size 1 of the type that runs its recipe; a version-2 fabricator gains the hub intermediates' modules;
a version-3 shipyard gains the drydocks of the larger hull classes, at its solo drydock's size.
`Economy/StationModulesTest` checks the types, the templates, sizes and saves.

`ProductionSystem` starts a line's cycle when the inventory holds the recipe's inputs (times the
module's size) and has room for its outputs, and after the recipe's duration adds the outputs and pays
the recipe's `income`, both times its size, the economy's only source of new credits (a colony's
earnings). A line idles while the station already
holds `stockCapCycles` cycles' worth of every one of its outputs (its asks on its own market
included; a cycle's worth is what all its lines make of the item), so a plant nobody buys from stops
piling up stock, and a station with several recipes keeps making what runs short. A line that waits
(stocked, starved or blocked) looks at its inventory and market again only every `waitCheckS` (1 s of
simulated time) and counts the time between under what it waits for, so waiting lines cost a frame
almost nothing (`Economy/ProductionWaitTest` checks that they make as much as when they looked every
step). It also regrows yields.

### Production tiers

The recipes (`RecipeDefs`, after Bart Stewart's chains, scaled to the game's fleets) make a chain of
tiers; a station kind (`StationEconomyDefs`) starts with modules for one stage:

| Station | Makes | From |
|---|---|---|
| Power Plant | energy cells | (solar) |
| Refinery | iron | iron ore |
| Ore Works | silicon, aluminum | silicate ore, aluminum ore |
| Foundry | steel | iron |
| Fabricator | glassiron, transparent aluminum, circuitry, structural alloy | silicon, iron, aluminum, steel |
| Parts Factory | ship computers, sensors, thrusters | circuitry, structural alloy, glassiron, transparent aluminum, steel |
| Shipyard | Solo ship hulls | the parts, structural alloy, steel, glassiron, transparent aluminum |
| Colony, Outpost | income | steel, energy |

Circuitry and structural alloy are the **hub intermediates**: every ship part and the hull take one or both,
so a fabricator short of silicon or steel slows computers, sensors, thrusters and hulls together. They have
no start price of their own: a market's start price for a made item comes from its cheapest recipe's inputs
(`StartPrices`), which `Economy/RecipeChainTest` logs and checks every stage against.

Some stations also run a sideline (`optional` in `RecipeDefs`) on the ores no field of the chain is
placed for, which the player mines from the belts' rocks:

| Station | Sideline | Makes | From |
|---|---|---|---|
| Power Plant | Thorium Reactor | energy cells | thorium ore |
| Refinery | Copper Refinery | copper | copper ore, energy |
| Ore Works | Beryl Refinery | aluminum, silicon | beryllium ore, energy |
| Colony | Colony Wiring | income | copper, energy |

A sideline runs on what is brought to it: its station bids for its inputs only from what the bids of
its other lines leave of its budget, never asks for them by contract (a Supply project), and the
planner doesn't count on it (`EconomyPlanner` leaves it out of the chain's rates). Idle, it doesn't
count against the station's uptime.

Each stage makes about a fifth more than its inputs cost at the start prices. `Economy/RecipeChainTest` checks the
chain's content: every input is mined, salvaged or made, every stage pays at the start prices, everything made is used
or an end product, and every recipe runs at some station kind. A system plans a shipyard and the tiers it builds from
when its ruleset's `productionTiers` says so (or it has the stations for them anyway: `EconomyPlanner`); its ore
fields then hold silicate and aluminum ore too. The factions of a system with a shipyard buy their ships' hulls from
it at its asking price, a hull of the kind's class (`SpawnerSystem:buyHull`), and the hulls are used up: a lost ship
is a drain on the whole chain, not on credits. A kind's `hullClass` (`ShipKindDefs`, `Shared/Economy/HullClasses`) is
its one hull value: the hull it is built from, and the size its ships are built at and their icon shows
(`HullClasses:sizeOf`): light ships a solo hull, a corvette a compact one, a frigate a medium one, a destroyer,
freighter, tanker or mining barge a large one, a cruiser a heavy one, and a battleship, container ship or bulk
freighter a very large one. Each class has its own drydock recipe at the shipyard, a compact, medium, large, heavy and
very large hull's about two, three, five, seven and nine times a solo hull's bill. The larger ones are sidelines
(`optional`): built from what the solo hulls, which every light ship takes, leave of the yard's budget, and the
planner doesn't count on them. A class's weight is its hull's start price in solo hulls. Without a shipyard, or while
the shipyard has no hull of the class built, a light ship costs a fixed sum (`shipCost`), gone from the economy: a
ship from outside. Without that, a shipyard starved of ore could never get the miners that bring it
(`Economy/FleetBuyingTest`). A big ship comes from the shipyard only, where the system has one.

The rules a station prices and buys by are plain functions of its lines, stock and credits
(`Shared/Economy/MarketRules`), so the fast simulation of a system ([system-sim.md](system-sim.md))
runs the same ones. `MarketMakerSystem` reposts a station's orders every few seconds: it takes them back (their escrow
returns), then bids for each input up to a stock target and asks for all it holds of each output.
A line that idles on unsold output (`ProductionSystem:isStocked`) gets no inputs bought for it until
the station sells (more input would only tie its credits up in stock); the station's other lines (a
colony's upkeep, which makes nothing to sell) keep buying theirs.
The target is what the lines consume or make over `stockCycles` cycles; an input's target also
covers what the lines consume over `resupplyS` seconds, since a miner or hauler takes minutes to
bring it and brings only what is bid for. A price is the market's
shifting equilibrium for the item, bounded to a range around the start price, times a factor: a bid
pays more the emptier the stock is, an ask asks more the less the station has. The equilibrium only
follows trades, so prices find their level through what is traded without running away on the
station's own quotes. A station that can't pay for every bid scales them down alike.
An input's bid stays under what its line's cycle is worth (`bidCeilings`), and an output's ask over
what its inputs cost the station (`costOf`; nothing for a line with no inputs). Neither that floor nor
the markup of a scarce stock lifts an ask above `downstreamShare` (0.9) of the best bid for the item at
another station, the most the chain downstream pays, though it stays at the glut price or more. Without
that cap, a station short of inputs bid them up, its floor rose above the next station's ceiling, and
the goods sat while both starved; with it, the station sells at what the chain pays, and its reference
price, and with that what its own lines may bid, follows.
A station in lawless space adds a risk premium, more to its asks than to its bids, so the spread widens
(`Lawlessness.premiums`: up to `askPremium` and `bidPremium` at full lawlessness), and offers more
freight. The limits above hold for the raised prices too, and the market maker keeps the part of the
premium that is in each price (`MarketMakerComponent:getRisk`): the trade panel shows it as "Risk premium
+6 %". It has no amount beside it, since the price already holds it. See [law](law.md) for the level.

## Agents

An agent (`EconomyAgentComponent`) has no fixed role. Its ship's equipment decides the jobs it can do,
and each time it is free `EconomyAgentSystem` chooses the best of them by profit per second:

| Job | Needs | Pays |
|---|---|---|
| Sale | cargo | what the best-paying station within reach bids for it |
| Trade | a hold | the margin between a station's ask and another's bid, plus a haul contract's fee (see [projects](projects.md)) |
| Mining | a mining laser | the bid for the ore at a station |
| Patrol | weapons | what a security project's contract pays (see [factions](factions.md), [projects](projects.md)) |
| Raid | weapons, a marauder faction | what its faction's den pays for the loot, out of the fence's own account (see [factions](factions.md)) |

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> DockingToBuy: trade
    Idle --> FlyingToMine: mining
    Idle --> DockingToSell: sale or park
    Idle --> Fighting: patrol or raid
    Idle --> Waiting: no job
    Waiting --> Idle
    DockingToBuy --> Buying: docked
    Buying --> Undocking: bought
    FlyingToMine --> Mining: arrived
    Mining --> DockingToSell: hold full or rock empty
    Undocking --> DockingToSell
    DockingToSell --> Selling: docked
    Selling --> Idle
    Fighting --> Idle: job ends
    Idle --> FlyingHome: a raider without a port at home
    FlyingHome --> Waiting: beside its home
```

- **The job board.** `JobBoardSystem` gathers the system's work every `refreshS` seconds: trade
  routes, mining runs, the bids an agent with cargo can sell to, and security jobs at threatened
  stations. An agent weighs the most profitable of them for itself (its place, hold and credits),
  timed with `Nav.estimate`, and doesn't deal at stations of factions hostile to its own.
- **Claims.** A job holds the quantities it plans to buy, sell and mine, and its patrol slot, against
  the other agents' plans at once, so agents planning in the same update don't take one lot; at most
  `maxMinersPerAsteroid` miners work a rock. What is left is the board's unfilled work, which the
  spawner buys ships for.
- **Flights.** Docking legs use `DockingSystem:requestDock`; a ship docked elsewhere undocks first. A
  miner flies a `MoveTo` with a stand-off of `mineGapM` from the rock and hands over to
  `MiningSystem`; a fighting job hands the ship to `CombatAgentSystem` for its length. A leg that
  hasn't ended after `maxLegS`, its waits for a port and its retries included, is given up with its
  job; a ship with nothing to do docks at the nearest station to wait, and keeps looking for work on
  the way.
- **Trades** happen docked, after `serviceS`, at once, within `priceSlack` of the planned price.
  What didn't sell is sold by the next job. Earnings are kept per kind of job.
- **Big ships** (a radius of `DockingSystem.berthShipM`, 100 m, or more: the freighters) dock only at large
  berths (doc/script/docking.md), so the planner gives one no job at a station whose berths can't take it, and
  parks it only at a free berth. Its trades count the time the station's drones take to move the cargo at
  both ends (`berthRate`). It trades in bulk only: a load of more than a light hold's mass (`bulkMinMass`, a
  hauler's 600), or of `bulkFill` (30%) of its hold if that is less, or one that fills the room it has left.
  Spot trade stays with the haulers, and a big ship with no bulk work parks; factions buy one only for work
  a light hold can't carry (doc/script/spawning.md). It sells what it carries wherever a berth takes it.
- **Supply contracts.** A station short of an input (its stock below `freightBelow`, a quarter, of its
  target) opens a Supply project (doc/script/projects.md): it sets aside what delivery fees for the
  missing units would cost (`freightFeeShare` of the bid at an empty stock, less as it fills, all
  within `freightBudgetShare` of its balance), and the project posts a haul contract: a fee a unit
  delivered on top of the bid, paid out of the project's escrow to the captains it lets take it, under
  `contract` in the ledger. The project is done when the stock is back at half its target, and given
  up (its escrow back to the station) after 30 minutes. The board adds the fee to every route to that
  station's bid, so a route the spread alone wouldn't pay opens when `bid + fee > ask`.

### Why a ship does what it does

`AgentReasons.of(ship)` says in words what a ship does and why; the Command screen shows it of the player's
([map.md](map.md#command)). The reason is the one the captain decided by, and there is none when it isn't known:

- **waiting**: what the captain noted as it began to wait (`EconomyAgentComponent.why`, a code and the station it is
  about): no work it may take pays, no free port, a station whose ports are too small, a leg given up, a failed
  docking. "No work" is told by what bounds the choice: a hold full of goods nobody buys, the project it is
  assigned to (and whether anyone sells what that wants), or its standing orders;
- **working**: the prices its job was chosen by, a hold filled by mining or salvage, a contract's pay;
- **ordered**: "your order"; **fighting**: whom, and the task it is on.

A captain only notes a code; the words are made when they are shown. A long reason to wait has a short form beside it
("no buyer") for the narrow list.

## Price history

`PriceHistorySystem` samples every market's mid price of each item it trades (halfway between the
best bid and the best ask, or the one there is) on the economy clock, for charts: every two minutes
into a fine tier that keeps a day, and every hour into a coarse tier that keeps 30 days. `read`
gives a market's prices of an item over a span in even buckets, from the coarse tier where the fine
one doesn't reach back; `span(range)` shortens a range to what the history holds while it is younger;
`priceSince` is the price a span ago. Markets that are gone are dropped, and so is an item a market
has had no price for in a whole tier; sampling starts once the markets post their first orders. It
is saved (`economy.priceHistory`), so charts survive a load: each item's run of samples from its
first price to its last, by item name, in half credits (orders are priced in whole credits, so a mid
price is a whole or a half one, and a whole number is a short one in the save).
`Save/PriceHistorySaveTest` checks the round trip.

## Shortages

`ShortageSystem` tells when a station runs short of an input its lines need, and when it has enough again
(`ShortageBegan`, `ShortageEnded`: [missions.md](missions.md)). It goes by the station's store against the stock it
keeps (`MarketRules.targetOf`), because prices move only a few percent. A store counts as low below `shortAt` of that
stock and as filled again from `enoughAt` (`ShortageConfig`).

Stores run low all the time as ships come and go, and some stand low as a rule. So one has to stay low for
`afterS`, and has to be `usual` full as a rule, unless a loss is known to have emptied it. The mean that says
what the rule is follows the store while it isn't low, and counts once it was watched for `usualS`. In the
[fast simulation](system-sim.md) of a system with the whole chain that comes to about one shortage an hour. Without the
two conditions it would be about ten times as many.

The system remembers what was lost for `causeS`: goods raiders took from the station, a hauler on its way there, a
convoy that was bringing them, a station that made them. A shortage of the same goods soon after names it as its
`cause`. What is not known is left out. The rules are plain numbers in `Shared/Economy/Shortages`; each
station's stores are looked at once in `everyS`, one station a step, and what is known of them is saved with the station
(`ShortageComponent`). `Economy/ShortagesTest` checks both.

## The money circle

A station's sales, income and market tax go into its own account, and a realm pays for its ships and
fighters out of its own. Two rules keep the credits going round:

- A realm's station pays the realm what it holds above its starting money, bit by bit
  (`SpawnerSystem:paySurplus`, `surplusPerMinute`; `EconomySetup.startCredits`). It is no earning of the
  realm's, so its defense budget still counts what its ships sell.
- A realm or a captain keeps `reservePerShip` for each working (unarmed) ship before it pays for another
  ship or fighter (`SpawnerSystem:shipMoneyOf`): an order for one takes only what is left over, and waits
  for the rest. A home fleet's order brings its own war money, and the player keeps nothing back.

## The ledger

Credit moves name a category (`AccountManager:deposit`, `withdraw`, `transfer`): `income` (a
recipe's), `sales` and `purchases` (booked at settlement, out of escrow), `taxes`, `harbour`, `storage`
(a warehouse's fee), `patrol`, `freight`, `ships`, `wages`, `loot` and `surplus` (what a station pays its
realm). Moves into and out of escrow name none. The ledger adds each
to its owner and category until it is taken (`takeLedger`, by `EconomySampler`), and sales and
income feed each owner's earning rate (`earningRate`, averaged over half an hour), which prices what
a station can afford. A book kept for an owner (`keepBook`, the player's) also keeps its latest
moves, with what they were for when the caller says (`AccountNote`; doc/script/player.md): a
trade's item and quantity, the other party, the ship or post that made the move for its owner
(`actor`: the trader, the ship paying a harbour fee, the post paying wages) and the project it was
for (`project`). `watch(owner, listener)` hears each move of a kept book as it is booked.

## Thinking

A captain whose ship needs work (an idle agent, or one on its way to dock and wait) doesn't choose
on the spot. The captains that need work think together every `thinkPeriodS` (0.5 s):
`JobSnapshot` takes what they think from, in flat arrays of numbers (the job board's bids, trade
routes, mining runs and patrols; the stations and rocks; the agents' claims; the factions'
hostilities; the navigation scene; each thinking ship's position, flight numbers, hold, cargo,
credits and equipment), and `JobPlanner` chooses each one's job by profit per second, the claims of
the earlier ones counting for the later ones. Its flight times are the scene's navigation
estimates (`NavEstimate`), as `Nav.estimate` gives them.

`JobPlanner` is pure: it runs on a worker thread (`Shared/Economy/JobPlannerWorker.lua`), so the
thinking costs the frame only the snapshot, and the answers are applied when they come, a frame or
a few later. With `LTHEORY_THINK_INLINE` it runs on the main thread instead, spread over frames by
the `FrameScheduler` (`Shared/Tools/FrameScheduler.lua`): one budget a frame for main-thread work
that may take longer than a frame. An answer whose stations or rock are gone since is dropped, and
its captain thinks again; one for a ship that is parking takes it out of the dock queue at once.

## Finding rocks

`Prospecting` has the rules by which a ship finds ore, the same for whoever flies it
(`Config.game.mining.prospect`):

- **Pulse** (`pulse`): hears the rocks with ore within its reach. It tells each one's likely ore, right for
  `sureOre` of them, and its signal's strength in one to three bars. The answer goes by the rock's key, so
  pulsing again tells no more. A wrong one may be any ore, one nobody here buys too: captains leave such a
  rock alone, and it is there for whoever flies close enough to read it.
- **Close scan** (`scan`): the rock the ship's nose points at, near by, is read after `holdS`: its ore, units
  and veins. Anywhere on the rock counts as pointing at it (`rockAhead`). The reading is kept up to date
  while the ship stays on it.

What they learn goes to `RockKnowledge`, for the player or for a faction. A rock is known by a key that is the
same after a load and on a revisit, whether it is an entity at the time or not: an ore field's rocks are made
from a seed its system's plan names (`EconomyPlanner`). A record says what was read and when: others mine
there, and ore grows back. The player's records are kept per star system; a faction's are the live system's,
its best `factionRocks`: half of the room is for big rocks (three bars), which only a large ship can use up,
and half for small ones. The player's own ships find for the player and use what the
player found (`Prospecting.knowerOf`); ships of no faction share their finds as if they were one. All of it is
saved (`economy.rocks`).

The player starts with no rock known. A faction asked for the first time (`Prospecting.knownTo`) has a scan of
the ore field rocks nearest its stations, `startRocks` of each ore: it has lived there for years.

A captain finds ore by the same calls. The job board's mining offers say who buys which ore; the snapshot
gives the planner the rocks each thinking captain's side knows (`JobPlanner.Layout.Known`), with the units it
reckons with (`expectedUnits`: what a scan read and what has grown back since, or the least a signal stands
for). Then:

1. A scanned rock counts in full. One known by its signal counts for `sureOre` of its worth, as it may hold
   another ore.
2. A place to look from (`searchPlaces`) counts as a run from there for `searchShare` of its worth. So a
   captain goes looking when the rocks it knows are poor, far or taken. It flies there, pulses and thinks
   again; its side doesn't look from there again for `searchAgainS`. A captain assigned to a project looks for
   the ore its contract wants. The places are four over each ore field, and rocks of the belts and rings its
   side knows nothing of (below). Captains know where the fields are, the player's too, whatever the player's
   own map shows.
3. At a rock it only heard of, the run starts with a close scan (`MiningSystem:scanFirst`), the laser waiting.
   If it reads another ore than it came for, the run ends and the captain thinks again. So it does when its
   side has read another ore there while it was on its way.
4. Leaving a rock, the captain notes what is left in it (`look`).

Industry ships don't search: small ships find rocks for them. `Tests/Player/RockKnowledgeTest` and
`Tests/Economy/CaptainSearchTest` check all this.

**Belts and rings.** A belt or ring holds up to 100,000 rocks as data, and only those near the player are
entities (`AsteroidFieldSystem`). Captains find and mine them by the same rules:

- A captain looks at rocks it can see from afar: the largest `bandRocks` unknown ones in each of the
  `bandStretches` stretches nearest a station, for each ore. Which ore a stretch holds most of is on every map
  (`BandOre`).
- A pulse hears a rock whether it is an entity or not (`AsteroidFieldSystem.eachWithin` looks only at the
  angles round the field that are in reach).
- The job board lists the belt and ring rocks a faction has found (`Prospecting.foundInBands`), so at most
  `factionRocks` a faction. Where only numbers go (the snapshot, the claims) such a rock is a number below 0
  (`RockKnowledge:idOf`).
- A captain that sets out for one holds it (`EconomyAgentSystem:holdRock`): it is an entity until the captain
  leaves it, wherever the player is, so the flight, the scan and the run are those of any other rock, and go on
  when the player comes or goes. There are never more of these than ships at work on them. What was taken stays
  with the field's data.

`Tests/Economy/BeltMinerTest` checks this with the player far, near and leaving.

## Mining

`MiningSystem` runs a miner's run at its rock (`MiningComponent` on the ship, from `begin` to
`finish`):

- The ship's controls are claimed and its body made kinematic. It glides onto a circle just off the
  rock's surface (`clearance`, `shipRadii`: near enough that the largest ship's laser reaches), at the
  latitude of the deposit's main ore spot, and flies round it at `circleSpeed` with its nose on the rock.
- A deposit (`YieldComponent`) has ore spots: directions in the rock's own axes. The laser (a beam that
  does no damage, `MiningLaserDefs`) plays on the spot that faces the ship most, moving to another point
  near it every few seconds; the captain holds the trigger while the spot faces the ship.
- The run ends when the hold is full, its quantity is taken, the rock is empty or gone, or time is up;
  the body and controls go back to the ship's orders. A run that took nothing makes the miner leave
  that rock alone for `badRockS`.

**One laser rule.** Captains and the player work the laser by the same rule and the stats of the ship's
`MiningLaserComponent` (its model's in `LaserDesigns`, times how many it fires):
- while the trigger is held the capacitor empties, in `burnS`; once empty it refills in `rechargeS`
  before the laser fires again (`MiningSystem:power`), slower on a ship short of power
  ([Power](power.md));
- a firing laser takes ore from the rock it hits within its reach at its rate times how near a vein it
  hits (`cut`, `veinShare`: all of it within `Config.game.mining.veinCos` of a spot, `veinFloor` away
  from them).

They differ in who aims: a laser fired by hand (`beginManual`, the player's) is a run that flies nothing
and claims nothing. It fires along the ship's nose, follows whatever mineable rock it is on (`oreHit`),
and ends when the hold is full or it is finished. A captain circles the rock, waits for a vein to
face it, and a part of its shots end over a hollow of the rock without meeting it, so it takes less than a pilot
who hangs still over a vein does.

What a captain's run takes on average (`expectedRate`) is the laser's best (`sustainedRate`: its rate
less the refills) times the share of it that flown runs have taken so far (`observedShare`). The planner
counts on it for each ship's own laser, and ships far from the camera mine at it.

`MiningEffectsSystem` shows it: the laser flickers, its beam wider on a larger ship and with a stronger
laser, though no wider than the Mk III's for its strength (`WIDEST`); glowing drops of melt, chips of
stone and a thin plume of vapour and dust stream out of the spot (`RockSpray`); chips of ore break off
it and drift into the miner; a deposit's rock shrinks to `minRockScale` of its size as it is mined out,
grows back as it regrows, and tumbles slowly.

`Testbeds/Mining` is a light scene to watch it in: an ore field, a refinery and three miners, no
player ship, the orbit camera on the miner that starts mining first (Left and Right pick another).
The laser fires round its spot until its capacitor is empty, then recharges while the ship
circles and moves on to the spot that faces it. `Economy/MiningLaserRuleTest` runs it in the same field:
a laser held on a vein by hand, captains with two lasers, large industry ships, and captains far from the
camera.

### Industry ships

An industry ship (`ShipKindDefs.IndustryShip`) mines and refines. It runs the miner's job and
`MiningSystem` run, with its `MiningLaserComponent`'s `count` of lasers: a run takes ore that many times
as fast. Its refinery (`OnboardRefineryComponent`) runs `OnboardRecipes`: each `RecipeDefs` recipe that
makes one material from one ore, without the energy cells a station needs.

- **Planning.** For an industry ship the planner pairs each rock with the bids for the material its ore
  makes, not the ore's. A run lasts `refineRunS`, and the flight to the buyer and the refining overlap:
  the job takes the longer of them. It sets out with an empty hold and sells what it holds first.
- **Batches.** When the run ends, all the ore in the hold becomes one batch: an end time,
  `doneAt` = now + ore × a unit's seconds ÷ lines (`OnboardRefining`). Nothing runs each frame: the ore
  becomes the material the first time the ship's cargo is looked at after `doneAt`, at the sale. A ship
  that docks before then waits at its berth. The snapshot counts a batch's ore as its material. The batch
  is saved with its end time on the economy's clock; jobs are not, and after a load the captain sells
  the material once the batch is done.
- **Feeding.** While an industry ship mines, the board lists it as a buyer of its ore (a bid marked
  `feed`), at `feedShare` of what a unit is worth refined at its buyer's price, never below the best
  station bid for the ore, for the room in its hold. The board's pairing of rocks with bids makes that
  a mining run for any miner. Haulers' trades and salvage leave it out. A feeder flies to `handOverGapM`
  off the ship's hull (no port) and hands the ore over, paid by the ship's owner (nothing changes hands
  between ships of one owner). The bid leaves the board when the run ends, the ship docks or it is lost.
  A feeder on its way then ends its job and keeps the ore for its next job.
- **Cost.** One step for each batch, one bid for each mining industry ship at each board rebuild, and
  for each industry ship in the planner, rocks × the bids for their materials. Other ships plan as
  before.

- **Building.** Its drone bay (`dronebay-m-builder` in its loadout) holds unarmed builder drones: they build
  at its owner's sites it is in reach of, whatever else it does, and at the site it is hired for
  ([construction](construction.md#hired-ships)).

`Economy/IndustryShipTest` checks the recipes, the planner, a batch, its save record and feeding.

## Salvage

A lost ship leaves a wreck (`WreckSystem`) with scrap in its hull (its kind's `scrap`), the cargo it
carried and the ship parts that came through its loss (a computer, sensor or thruster). The job board
offers each item left in every wreck to the stations that bid for it (`JobBoardSystem:getSalvage`): a
foundry melts scrap into iron (`ScrapSmelter`) and a shipyard's drydock builds hulls from the parts, so
the ships a fight destroys go back into the chain. A captain whose ship has a mining laser weighs a
salvage run like a mining run (`JobPlanner`): it flies to where the wreck drifts now, cuts the item
into its hold at `salvageRate` (`EconomyAgentSystem`) until its load, a full hold or none of it left,
and sells it. A wreck salvaged empty is gone. The run works on the wreck's data, so it goes on where
nobody sees it; in view, its laser plays on the hulk or the debris field's largest piece. The player
salvages by hand (`PlayerSalvageSystem`, `doc/script/presence.md`).

## Interdependence and services (proposal, undecided)

Nothing in the economy yet makes factions need each other: any agent trades anywhere, and a ship that
can't fly on has nobody to come for it. So a war or an embargo costs a faction only the stations it
loses, and a faction that serves others would have no customers. This section collects what is
proposed to change that (#780). Nothing in it is decided: each part gets a plan the project agrees
on before any of it is built.

What is settled:

- **No fuel.** Ships burn none: flight and the travel drive stay free, and distance costs a ship
  time, which the planner weighs (a job's profit a second; a route twice as long takes twice the
  ships for the same trade). Fuel for jumps between systems is left open until ships jump between
  systems on their own; today they cross by gates.
- **Wear is a look.** A hull's age and upkeep (`HullMaterials.wearOf`: its owner's faction kind,
  varied per hull) show on it as weathering and patches; they change nothing in play. A ship
  disabled in a fight is another matter, below.

The economy's sinks today are what play uses up: munitions, the part of a wreck salvage leaves behind,
and lost ships.

### Proposal: towing, rescue and abandoning ship

From the community's proposal of that name (Discord, "Towing, rescue and abandoning ship"), the
direction #780 follows:

- **A disabled ship calls a tow.** The owner's own tug comes free; otherwise the call is a contract
  for NPC towing firms or players, paid by distance and mass, and dearer the more dangerous the
  rescue and the lower the caller's standing with the firm. A tow runs in real time.
- **NPC ships call too**, and their calls become tow or repair jobs; a player's tugs can take them on
  a standing order.
- **Abandoning ship.** The pilot respawns at the last dock, the crew take pods, and the hull stays as
  a derelict its owner keeps a claim on.
- **Lures.** A raider can fake a call where help is far away, never in secure space; one caught is
  flagged a pirate, and its own tows then come only with an armed escort, at a much higher price.
- **Towing and service factions.** Towing, repair and recovery as a faction's specialisation, often a
  sub-faction inside a realm ([factions](factions.md#allegiance-and-governed-space)), selling to
  everyone at peace with it; war cuts its services to the enemy.
- **Tractor beam** (from the modules proposal): whether a beam can hold a ship depends on the beam's
  rating against the ship's mass, its shields, and whether its drives fight back.

Open questions (from the proposal and its thread): whether NPC firms wait until no hostile is on
sensors; how a player hops to another owned ship; how long a yard holds a ship whose tow went unpaid;
how long an abandoned ship stays its owner's; capture by disabling a ship until its crew abandon it;
whether the pirate flag follows the ship or its owner and how it ends; and when the game is over (no
assets left that could buy a ship).
