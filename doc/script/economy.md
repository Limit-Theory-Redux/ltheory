# Economy

The economy is the `Economy` module (`script/Modules/Economy`): markets at stations, production at
stations, regrowing yields on asteroids, and AI ships that trade and mine. Ships fly with
[navigation orders](nav/navigation.md) and dock with [docking](docking.md). Everything runs on the
simulated clock: the systems subscribe to `PreSim`, whose time stops while the game is paused and
speeds up with the time acceleration.

`EconomyDemo` (`script/States/App/EconomyDemo.lua`) runs it to watch; `Tests/Economy/EconomyDemoTest`
runs the demo and checks its work; `Tests/Economy/MarketplaceTest` stresses one market with random
orders and prints its price development; `Tests/Economy/WearTest` checks ship wear and repairs
(see [Wear](#wear)).

## The parts

| Part | Where | What it does |
|---|---|---|
| `MarketplaceComponent` | a station | Open bids and asks (order entities) and the price state of each item: trade history, emergent price, shifting equilibrium, pull timeout, conditions. |
| `InventoryComponent` | a station, a ship | Item stacks by item id, with an optional mass capacity. Changed through `InventoryManager`. |
| `PlayerBankAccount` | a station, a ship, a player | Credits. `AccountManager:accountOf(entity)` is the entity's own account, or its `Ownership` owner's. |
| `ProductionComponent` | a station | Production lines, each running a recipe of `Shared/Definitions/RecipeDefs.lua`. |
| `MarketMakerComponent` | a station | Makes the station keep bids for its recipes' inputs and asks for their outputs. |
| `YieldComponent` | an asteroid | A deposit that regrows: its `QuantityComponent` is what is left. |
| `EconomyAgentComponent` | a ship | A trader or a miner, its job and its state. |

`EconomySetup` gives entities their part: `equipStation(station, definition, name)` with a definition
of `Shared/Definitions/StationEconomyDefs.lua`, `equipAsteroid(asteroid, item, quantity, regrow)`,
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
  another faction.
- **At once.** `buyNow` and `sellNow` post an order and match it in the same call, then take back
  what didn't fill: what a docked ship uses.
- **Prices.** Each trade enters the market's history; the market price is then recomputed from the
  book and the history (the original emergent price model): a base price (the history once it holds
  `priceDiscoveryPeriod` trades, else the best prices), moved by the ratio of demand to supply, pulled
  toward the item's start price and the market's shifting equilibrium, clamped to a band around the
  history, with noise that lessens as the market matures. A trade far from the shifting equilibrium
  starts a pull timeout, during which the pull is off. `getSuggestedBidPrice`/`getSuggestedAskPrice`
  and `quote(market, item, exclude)` read the state.

## Stations

`ProductionSystem` starts a line's cycle when the inventory holds the recipe's inputs and has room
for its outputs, and after the recipe's duration adds the outputs and pays the recipe's `income`, the
economy's only source of new credits (a colony's earnings). A line idles while the station already
holds `stockCapCycles` cycles' worth of every one of its outputs (its asks on its own market
included; a cycle's worth is what all its lines make of the item), so a plant nobody buys from stops
piling up stock, and a station with several recipes keeps making what runs short. It also regrows
yields.

### Production tiers

The recipes (`RecipeDefs`, after Bart Stewart's chains, scaled to the game's fleets) make a chain of
tiers; a station kind (`StationEconomyDefs`) runs one stage:

| Station | Makes | From |
|---|---|---|
| Power Plant | energy cells | (solar) |
| Refinery | iron | iron ore |
| Ore Works | silicon, aluminum | silicate ore, aluminum ore |
| Foundry | steel | iron |
| Fabricator | glassiron, transparent aluminum | silicon, iron, aluminum |
| Parts Factory | ship computers, sensors, thrusters | glassiron, transparent aluminum, steel |
| Shipyard | Solo ship hulls | the parts, steel, glassiron, transparent aluminum |
| Colony, Outpost | income | steel, energy |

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

Each stage makes about a fifth more than its inputs cost at the start prices. A system plans a
shipyard and the tiers it builds from when its ruleset's `productionTiers` says so (or it has the
stations for them anyway: `EconomyPlanner`); its ore fields then hold silicate and aluminum ore too.
The factions of a system with a shipyard buy their ships' hulls from it at its asking price
(`SpawnerSystem:buyHull`), and the hull is used up: a lost ship is a drain on the whole chain, not on
credits. Without a shipyard, a ship costs a fixed sum, gone from the economy.

`MarketMakerSystem` reposts a station's orders every few seconds: it takes them back (their escrow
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
  hasn't ended after `maxLegS` is given up with its job; a ship with nothing to do docks at the
  nearest station to wait, and keeps looking for work on the way.
- **Trades** happen docked, after `serviceS`, at once, within `priceSlack` of the planned price.
  What didn't sell is sold by the next job. Earnings are kept per kind of job.
- **Supply contracts.** A station short of an input (its stock below `freightBelow`, a quarter, of its
  target) opens a Supply project (doc/script/projects.md): it sets aside what delivery fees for the
  missing units would cost (`freightFeeShare` of the bid at an empty stock, less as it fills, all
  within `freightBudgetShare` of its balance), and the project posts a haul contract: a fee a unit
  delivered on top of the bid, paid out of the project's escrow to the captains it lets take it, under
  `contract` in the ledger. The project is done when the stock is back at half its target, and given
  up (its escrow back to the station) after 30 minutes. The board adds the fee to every route to that
  station's bid, so a route the spread alone wouldn't pay opens when `bid + fee > ask`.

## The ledger

Credit moves name a category (`AccountManager:deposit`, `withdraw`, `transfer`): `income` (a
recipe's), `sales` and `purchases` (booked at settlement, out of escrow), `taxes`, `harbour`, `patrol`,
`freight`, `ships`, `wages`, `loot` and `repair`. Moves into and out of escrow name none. The ledger adds each to its owner and category
until it is taken (`takeLedger`, by `EconomySampler`), and sales and income feed each owner's
earning rate (`earningRate`, averaged over half an hour), which prices what a station can afford.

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

## Mining

`MiningSystem` runs a miner's run at its rock (`MiningComponent` on the ship, from `begin` to
`finish`):

- The ship's controls are claimed and its body made kinematic. It glides onto a circle just off the
  rock's surface (`clearance`), at the latitude of the deposit's main ore spot, and flies round it at
  `circleSpeed` with its nose on the rock.
- A deposit (`YieldComponent`) has ore spots: directions in the rock's own axes. The laser (a beam that
  does no damage, `MiningLaserDefs`) plays on the spot that faces the ship most, and ore is taken only
  while it does, at `rate` units a second.
- The run ends when the hold is full, its quantity is taken, the rock is empty or gone, or time is up;
  the body and controls go back to the ship's orders. A run that took nothing makes the miner leave
  that rock alone for `badRockS`.

A laser fired by hand (`beginManual`, the player's) is a run that flies nothing and claims nothing:
it fires along the ship's nose while its capacitor has charge, as far as its reach, and takes ore from
the mineable rock it meets (`oreHit`), at its laser's rate times how near a vein it hits
(`veinShare`: all of it within `Config.game.mining.veinCos` of a spot, `veinFloor` away from them).
The capacitor empties in `burnS` of firing and, once empty, refills in `rechargeS` before the laser
fires again. The run follows the rock the laser is on, and ends when the hold is full or it is
finished. The laser's stats are the ship's `MiningLaserComponent`'s (`Config.game.mining.laser` by
default: 1.5 km, 1.2 units a second on a vein, 10 s of firing, 6 s to refill).

`MiningEffectsSystem` shows it: the laser flickers; sparks flash at the spot; chips of ore break off
it and drift into the miner; a deposit's rock shrinks to `minRockScale` of its size as it is mined
out, grows back as it regrows, and tumbles slowly.

`Testbeds/Mining` is a light scene to watch it in: an ore field, a refinery and three miners, no
player ship, the orbit camera on the miner that starts mining first (Left and Right pick another).
The laser fires in pulses round its spot until its capacitor is empty, then recharges while the ship
circles and moves on to the spot that faces it.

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

## Wear

Ships wear down, the first of the needs planned [below](#interdependence-and-services-planned). A
ship's condition (`ConditionComponent`, saved) runs from 1, as built, down to 0; a ship that never
wore has none. The numbers are `Config.game.wear`.

- **What wears a ship** (`WearSystem`), by event, never by frame: `hullShare` of each hit to its hull
  (as a share of the hull) stays as wear; each jump out of its travel drive wears it by `perJump`; an
  ion storm where it jumps out or drops out by up to `stormPerJump` more, by the storm's severity.
  Flown and virtual ships alike, from the damage and drive moments both report (`DamageEvents`,
  `JumpEvents`). Only ships with a travel drive wear; stations and drones don't, yet.
- **What wear does** (`Wear`): a worn ship's drive charges slower (at condition 0, `1 - chargeSlow` of
  a sound one's rate) and keeps less of its top speed (`1 - speedLoss`), for flown ships and virtual
  legs alike; its damage control in a fight (`CombatTacticsSystem:repair`)
  patches its hull only up to its condition, so a ship worn below the hull it waits for stays out of
  the fight. Nothing stops a worn ship: at 0 it still flies, slower.
- **Repairs** (`RepairSystem`): a docked ship under `repairBelow` is mended, fully at a shipyard and
  up to `stationCap` at any other station. A full repair takes `steelPerRepair` steel: the station's
  own first, at `labourFactor` times its asking price, then what others ask for it on the station's
  market, the labour on top. The steel is used up, the ship's owner pays the station (booked as
  `repair`), and the hull is mended with the condition. With no steel there, the ship stays worn, so
  a yard competes with its own drydock for steel and the parts chain gains a buyer.
- **Seen**: the docked Ship overview shows the ship's Integrity, Finances its Repairs.

Ships don't yet plan a stop at a yard: they are mended where they happen to dock. Tugs, tenders and
service factions are the next steps.

## Interdependence and services (planned)

Nothing in the economy yet makes factions need each other: any agent trades anywhere, wear doesn't
exist (a ship that broke off patches itself in combat, `CombatTacticsSystem:repair`), and a ship that
can't fly on has nobody to come for it. So a war or an embargo costs a faction only the stations it
loses, and a faction that serves others would have no customers. This section is the plan to change
that (#780), one step at a time.

Ships burn no fuel: flight and the travel drive stay free, and distance costs a ship time, which the
planner already weighs (a job's profit a second; a route twice as long takes twice the ships for the
same trade). Fuel for jumps between systems is left open until ships jump between systems on their
own; today they cross by gates. The economy's sinks are what play uses up: munitions, repairs, the
part of a wreck salvage leaves behind, and lost ships.

### Rules

- **Few needs, each readable.** Wear and recovery, each with one source the player can see (a yard
  that repairs, a ship that comes) and one sink (what wears a ship down).
- **Paid by events, never by frames.** A need grows when something happens (a jump, a hit, a storm),
  so a ship carries one number, its condition, and a system of thousands of ships pays nothing between
  events. The planner sees it as one more number a ship.
- **Short means worse, never stuck.** Running short makes a ship slower, its trips dearer and its
  owner poorer; it never leaves a ship or a fleet stuck forever (see Recovery).
- **Credits move, they don't vanish.** Repairs and tows are bought from someone: a yard, a service
  ship. The ledger books them as `repair` and `recovery`.
- **One model in both places.** The history keeps the same needs as rates per fleet and per year; the
  live game keeps them per ship.

### The needs

| Need | Source | Sink | Short of it |
|---|---|---|---|
| Wear | shipyards and repair yards, from steel and ship parts; tenders in the field, slower | drive jumps, damage taken, ion storms | a worn ship's drive charges slower and its speed and turning fall a little; combat patching only reaches its condition |
| Recovery | tugs of a service faction; the owner's own ships | a ship too worn to fly on, a wreck towed whole | a disabled ship drifts until helped; a wreck is only cut, not towed (worth less) |

- **Wear** ([built](#wear)). A ship's condition runs from 1 down. Repairs cost steel and ship parts by the wear taken
  away, bought at a yard; a yard's market bids for them like any line's inputs, so the parts chain
  gains a second buyer. Stations wear later, in their own step.
- **Recovery.** A ship too worn to fly on posts a distress contract: a tow to the nearest yard, paid by
  its owner. If nobody takes it within a limit, its owner pays an emergency fee and the ship is brought
  in, so nothing waits forever. Towing a wreck whole to a shipyard's drydock gives it the parts and
  scrap a cutting run would leave behind.

### Service ships and jobs

The ship's equipment decides its jobs, as for every agent: a tow clamp makes a tug, repair drones
(`Modules/Drones`) a tender. The job board gains two jobs beside the five of today:

| Job | Needs | Pays |
|---|---|---|
| Tow | a tow clamp | the contract's fee, or what the wreck brings at the yard |
| Repair | repair drones and parts | the contract's fee a unit of condition |

### Service factions

- **A specialisation.** A faction leans to a service by its origin and history: a union to yards, a
  prospector origin to salvage and recovery. It owns repair yards, tugs and tenders, and sells to
  everyone at peace with it.
- **Standing contracts.** A faction, or a governor for its realm, opens a Service project
  ([projects](projects.md)): "keep our fleet repaired", "recover our ships in this system", with an
  escrow per period. A service faction's ships take it. A contract that runs raises the two factions'
  standing; one broken (its target went unserved while the contractor could serve it) costs it.
- **Inside a realm** a service faction is often a sub-faction of its governor
  ([factions](factions.md#allegiance-and-governed-space)); outside one it is a contractor for hire.

### What it does to the game

- **War cuts services.** A faction at war refuses the enemy at its yards and drops its contracts, so
  the enemy's worn ships far from their own yards stay worn. A raid on a yard or its tugs becomes a war
  aim.
- **A governor protects what its realm needs.** Its security projects put its yards first.
- **Shortages travel.** No steel or parts means dear repairs, worn fleets and slower trade, each step
  visible in the markets.
- **History.** `MarketProcess` adds repair demand per fleet, and a faction's fleet strength is scaled
  by how much of its repair needs are met, so a faction cut off from its yards is measurably weaker.
- **The player** sees the ship's condition on the ship screen, repairs at yards, takes towing and
  repair jobs, and can found a service faction of its own ([player](player.md#the-players-faction)).

### Steps

Each step is one PR with its test:

1. **Wear** (done, [Wear](#wear)). Condition, its effects, repairs at stations and yards, combat
   patching capped by condition. Still to come: a planned stop at a yard for a worn ship.
2. **Service ships.** Tow clamps and repair drones; the Tow and Repair jobs; distress contracts.
3. **Service factions.** The specialisation, yards placed by the spawner, standing contracts and their
   effect on standing.
4. **War and protection.** Embargoes on services, raids on yards, the governor's protection.
5. **History.** Repair demand and the service share of fleet strength.
6. **Player.** The services at a docked station, towing and repair jobs, a service faction.

### Checks

- Each need has a source and a sink, and the economy soak (`Tests/Economy`) shows it balanced: the
  service factions earn and keep their stock, prices settle, and no ship stays disabled past the limit.
- A scripted shortage visibly hurts its faction: its yards gone, wear piles up and its ships slow.
- In the history, a war that cuts a faction's services lowers its fleet strength, by an amount the
  step's PR states.
