# Construction

Stations are built, and grow, in the world: out of goods bought from the economy and brought by
whoever takes the job, put together by drones. The `Construction` module (`script/Modules/Construction`)
runs it; its numbers are in `Config/Economy/ConstructionConfig.lua`.

## What is built

| Building | Founded by | Stands as | Becomes |
|---|---|---|---|
| A new station | `ConstructionSites.found` | a site: the station's hull, drawn as a hologram, with a depot beside it | a working station of its kind |
| An extension | `ConstructionSites.expand` | an entity of its own without a body, beside the station it extends | a module a size larger, or a new module, up to the type's `maxSize` and `maxModules` a station |

Both carry a `ConstructionSite`: what it becomes, the goods it takes, and how much is built. An owner
builds one thing at a time in a system, and only with the credits for all of it. The factions and the
player build by the same rules and through the same functions; `ConstructionSites.quote` says what a
building would cost an owner now and what keeps it from starting.

A site keeps its distance to stations, sites, planets, moons, gates and ore fields (`isClear`), and stands neither
where ships are warned of the star's heat nor more than `edgeShare` farther out than the system's outermost planet,
gate, station or field (`isWithin`). `placeBeside` finds the nearest such place round a station, a planet
(`placeRadii` of its radii out) or an ore or gas field (outside it). A site can also be given a `position` of its own:
as near to a planet as the outermost ring stations are built on round it, it is in that planet's space (`planetAt`),
whose realm asks for its permit; elsewhere it is in the system's.

A new station's hull takes several frames to make, and so does its depot's. Until the station's stands
nothing is paid and there is no site: then the credits are taken and the site is there within one frame,
or, if its owner can't build it any more, the hull goes and nothing was paid. A jump and a save wait for
a hull that is being made (`ConstructionSites.settle`), so neither meets half a station.

## The depot

A new station's goods are brought to a **building depot** beside it (`Depots`), a small station of its own with a
market and docks: small ports, and two large berths for ships up to `depot.berthLengthM` long. While there is a
depot the site's own docks are closed (`DockingPortsComponent:setOpen`), so nobody docks at the unfinished hull.

- It stands `depot.gapM` off the site's hull; by a large station farther, outside `depot.clearRadii` of its radii,
  where ships fly round it. Site and depot share an axis, and the large berths lie along it: a ship in one points
  past the site, and none crosses the space between the two.
- **A hired ship brings it** for `depot.credits`, part of the price of the station, paid when it opens. The ship that
  will build the station brings it along; with drones of the owner's own in reach one comes just for that, and leaves.
- It unfolds in `depot.unfoldS` once the ship is there. Until it is open nothing is ordered.
- **Its look** is its own in every faction's form (`Depot` in [station bodies](station-bodies.md)): a slim hub with four
  docks, a mast through it whose ends take the large ships, and open racks out from the hub's rims. The racks lie along
  the mast while it is folded and swing out one after another (`DepotComponent:getUnfolded`, `StationMotionSystem`).
  The crates in them are the goods that aren't built in yet: none in an empty depot, every rack full once
  `depot.fullShare` of all the site's goods, by mass, lies there (`Depots.fill`, each step of the site).
- The site buys at the depot's market in its own name (`ConstructionSites.marketOf`), and the goods are the site's:
  they are in its inventory and go where it goes. The player docks at the depot and sells there as at any market.
- Drones carry the goods from the depot to the hull.
- **When its site ends**, finished, given up or destroyed, it closes and folds up in `depot.unfoldS`: ships in its docks
  leave, and what the player stores there moves to the site. The ship at work there takes it along; without one, or
  when that is lost, another comes for it (job `fetch`), at no further cost.
- **Raiders rob it** by the rules they hold ships up by ([factions](factions.md#raids)): they take part of the goods
  that lie there and aren't built in (`ConstructionSites.looseOf`), at most every `depot.robbedS`. They never shoot at
  it, and leave one alone that has `RaiderConfig.depotGuards` guards near. The site orders what is gone again.
- **One that is destroyed**, which raiders never do, leaves `depot.driftShare` of those
  goods adrift in canisters; the rest burns. What is built in stays. The site waits, and as soon as its owner can pay
  `depot.credits` a ship is hired that brings another, which stands on another side, clear of the first one's hulk.
- The site of a save from before there were depots goes on without one: it opens its own docks and takes its goods
  itself.

An extension has none: its station's docks take the goods.

## Whose space

A new station stands in the space of the faction that governs its planet, or the system
(`TerritoryManager`). Its own realm's stations need no leave, nor does anything in unclaimed space, and
marauders ask nobody. Any other owner needs a **permit**: the realm's standing of them has to be
`permit.level` (the player's by [reputation](law.md), a faction's by its relation), and it pays the
realm `permit.fee` once the site stands. The fee isn't given back when the site is given up. Extending
a station needs no permit.

## Goods

What a building takes is its **bill**: each module's `kit` (`ProductionModuleDefs`) times its size,
and for a new station the frame the modules are mounted in, by its kind's radius (`framePerKm`).

- **Goods made in the system** are bid for: on the depot's market in the site's name, or, for an extension, on
  its station's market in the extension's name, so the station's own stock and money stay apart. The bid
  is `bidFactor` times the market's reference price, posted again every `stepS`. Haulers see it on the
  job board as any other, and the player can sell to it.
- **Each good still missing** is a Supply project ([projects](projects.md)), whose haul contract pays a
  fee a unit on top of the price.
- **Goods nobody in the system makes** come from outside at `importFactor` times their start price, as
  a ship does in a system without a shipyard.

The goods wait in the building's inventory until it is finished.

### Late goods

Haulers skip a trip that earns too little (`EconomyAgentSystem.minProfit`), and the last unit or two of a good
always do. So a site bids more for a good that keeps it waiting (`LateGoods`), in `late.steps` steps: one each
`late.afterS` the good doesn't come, or, once `late.endShare` of all goods is there, one at once and one each
`late.endAfterS`. The full raise is `late.share` of the usual bid, and `late.trip` credits shared over the units
missing. It is the same for every owner, and for extensions.

- **It never costs more than was said.** The most it can come to is part of the building's budget, and a site
  raises a bid only out of what it has over all the goods it still has to buy. Its owner isn't asked for it,
  unless prices later rise past the whole reserve, and what isn't used comes back.
- **A delivery doesn't take a step back,** so a hauler on its way finds the bid it set out for.
- **Holding goods back for it doesn't pay.** `late.trip` is paid once a good, in however many loads it comes, and
  the share is less than the contract's fee on the same unit.
- Goods from outside, and those that come while the owner is in another system, have their usual price.

## Work

The drones aboard the bays of the owner's stations and ships within `drone.reachM` build: each puts
`drone.massPerS` of the goods on hand in place, never more than has come. A bay that fights, or has
drones out, builds nothing meanwhile. Gun drones of stations and carriers build, and so do the unarmed
builders of an industry ship ([economy](economy.md#industry-ships)): one of the owner's that mines in
reach builds as it does, and one that works elsewhere isn't called away for it.

Work is counted, not flown, so it goes on far from the camera
too; near it, `StationDroneSystem` shows the drones carrying crates from the depot, the bays, or a hired
ship, to the hull.

### Hired ships

An owner with no bay in reach hires a **construction ship** with the site, an industry ship
(`crew.ship`) with its own drones. A site whose goods have lain there for `crew.afterS` with no drone to
build them, its owner's stations lost, hires one too, if its owner can pay it. The hire is a project of
its own under the building's, `HireShip` ([projects](projects.md)), the same for the factions and the
player.

- **It comes** into the system by the nearest shipyard that isn't its hirer's enemy; with none, as a ship
  bought there does: by the first station of its hirer's faction, or of the system; with no station,
  out of a gate. To a new station's site it flies to a spot by the depot's place, on the axis of its large berths
  (`Depots.spotFor`). At an extension it parks off the hull (`ParkingSpot`): `hired.gapM` from hull to hull, clear
  of the ports' ways in, of other stations, sites and planets, and of the spots of other hired ships. The spot is
  on the side the ship comes from, so its straight way there never comes nearer the hull than the spot, and
  stopping short of it, by up to two of its radii, only leaves more room.
- **It works**: there its drones build at that site (`ConstructionSites.hiredAt`). It brings the depot first if the site
  waits for one. It docks at a large berth of the depot, or of the station that is extended; with none free it works
  from its spot.
- **It leaves** through the nearest gate once its project has ended, finished or called off, with the depot if there
  is one, once that has folded up.

It is an independent's ship: its captain owns it, so its hirer can't order, sell or keep it, and it is on
none of the player's ship lists. On its way it can be attacked as any other ship. One hired by marauders
flies as theirs.

Its pay for a whole site is `crew.share` of the goods' start prices, held in the `HireShip` project's escrow
and paid as the work is done, in instalments of `hired.payShare`. What is left goes back to the building's
project. A ship lost costs only what it had built, and another comes `hired.againS` later; when the owner has
a bay in reach by then, the hire is called off instead. A building its owner calls off pays no instalment
that is not full yet.

`Contractors` runs the ships, and the project's method, `SendShip`, sends and pays them. A ship's
`ContractorComponent` names its project, which says whose it is, for what and where. Neither knows what is
built: a further job is an entry of `Contractors.Jobs`, with the ship that does it, whether its work still goes on,
and, where it needs them, where it stops, where it docks and what it does each step. The jobs are `build`, `depot`
(bring a depot, for an owner whose own drones build, or in place of one that was destroyed) and `fetch`. The project
of a ship that has a depot with it says so (`target.brings`) until that is open and paid for.

## Money

The owner's project (`BuildStation`, `ExpandStation`) holds the building's budget
(`ConstructionSites.budgetOf`): the goods with a reserve for rising prices and late goods, the haulers' fees, and for a
new station the working capital its kind starts with, paid the moment it opens. A hired ship's pay comes out of it too; a permit is
paid from the owner's account. The project's method, `BuildWithDrones`, pays the
goods' share to the site's account, which bids with it. If prices rise past the reserve, the owner tops
it up as far as it can. The market tax its depot takes from who sells there goes to the site's account too
(`Depots.collect`). What is left when it is finished goes back.

## Ends

- **Finished**: with all goods there and built in, they are used up and the site becomes a station
  (`SpawnerSystem:commissionSite`): its modules, market making, guns, shield and drones. `StationBuilt`
  is reported.
- **Given up**: when its project ends early, or nothing has come or been built for `giveUpS`. The
  credits go back to the owner. A new station's goods are left adrift in a canister; an extension's stay
  with its station.
- **Destroyed**: a site has `siteHullShare` of a station's hull and no guns or shield. Its goods burn, its
  credits go back, and its project fails.
- **The game ends**, or what a faction the history doesn't know is building is left behind with its system: its
  credits go back to its owner, its project is cancelled, and the log names the goods lost.

## While the player is away

A jump tears the system down, but what is being built there is kept in its records (`FarAssets`, see
[player](player.md)): the player's sites and extensions, with their depot, goods, credits and project, and the
new stations and extensions of the factions the history knows. A hired ship on its way or at work goes
with its site, its project, crew and hull as they are. A folded depot is not kept. A site's bids and haul contracts
end first and their credits come back to it
(`packUp`).

When the player is back, the site stands where it was and has moved on by the time passed (`advance`):

- its depot, if it still waited for one, was there and open `hired.flightS` and `depot.unfoldS` after they left, and
  nothing came before that;
- its drones built as fast as when the player left, in what was there; a hired ship that was on its way
  is at its spot, and built from `hired.flightS` after they left;
- the goods made in the system came at a rate that brings a whole site's in `awaySupplyS`, paid at what
  the site bids, and their haulers with them;
- the rest came from outside at once.

One that had time to be finished is finished at the next step, by the same path as any other: a
faction's then is one of its stations, and the history counts it as such at its next tick. A site whose faction
holds nothing in the system any more is gone.

A faction's stations are made anew from the history, so its extension goes on at the one of the same kind nearest to
where the extended one stood (`ConstructionSites.stationFor`): the same one, unless the count of stations there has
changed. A hired ship flies there if it stands elsewhere. With none of that kind left, the extension is given up.
Once finished, a faction's extension lasts until the player leaves: the history knows how many stations a faction
has, not how large they are.

## Who builds

- **The live history** ([strategy](strategy.md)): a faction whose holding in the system has grown founds a
  station, or extends one when it can't pay for a whole one or may not build there.
- **The player**, with a *Build station* task on the Projects screen
  ([docked screens](docked-screens.md#projects)): they choose a kind (`ConstructionSites.kinds`: any but a
  den or a colony's port) and what it is built beside, or a free spot, chosen on the map
  ([map](map.md#command)). An *Extend station* task takes a station of theirs
  and a module (`ConstructionSites.extensions`: one it has a size larger, or a new one of a recipe those
  kinds run). The task shows what it costs, and what is in the way.

## Saves

A site's hull is the archetype `spawner.site`, built again from its kind, seed and owner's style, and its depot's
`spawner.depot`, from its seed and that style; the `ConstructionSite`, the `Depot`, a hired ship's `Contractor`, inventory, account, orders and projects are saved components
([savegame](savegame.md)). An extension is saved as it is. What is being built in other systems is in
the section `player.farAssets`.

## Not there yet

- Station module kits as items of their own, made at a kit yard: a module's `kit` lists the goods a
  kit would be made of.
- A construction ship of one's own to buy.
- A hull that grows piece by piece: the hologram lights up from one end to the
  other as it is built.
- Module slots and a reactor budget: `maxModules` is the limit.
- An industry planner that chooses what the system lacks: a new station is of a kind its owner runs.

## Tests

- `Testbeds/BuildingDepot`: pictures of a depot at a site, folded, open and in use, with its construction ship.
- `Economy/ConstructionTest`: founding, the depot, goods, drones, credits, extensions, giving up and loss, stepped by hand.
- `Economy/ConstructionSceneTest`: a living system's haulers supply a site until it is a working station.
- `Player/PlayerStationTest`: the player's outpost from the task to the working station: the permit, the
  hired ship (lost on its way, then at work, paid and gone), a jump away and back, a save and a load, money in and out, the guard switch, an extension and
  its first earnings; raiders who rob it and others who are beaten off; its takings while the player is away; what the
  history and the admirals make of it; and a faction's site kept over the jump.
- `Save/GameSaveTest`: a site and an extension under way are saved, loaded and go on.
