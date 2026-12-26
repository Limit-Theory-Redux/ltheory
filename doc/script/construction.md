# Construction

Stations are built, and grow, in the world: out of goods bought from the economy and brought by
whoever takes the job, put together by drones. The `Construction` module (`script/Modules/Construction`)
runs it; its numbers are in `Config/Economy/ConstructionConfig.lua`.

## What is built

| Building | Founded by | Stands as | Becomes |
|---|---|---|---|
| A new station | `ConstructionSites.found` | a site: the station's hull, drawn as a hologram, with ports to dock at | a working station of its kind |
| An extension | `ConstructionSites.expand` | an entity of its own without a body, beside the station it extends | a module a size larger, or a new module, up to the type's `maxSize` and `maxModules` a station |

Both carry a `ConstructionSite`: what it becomes, the goods it takes, and how much is built. An owner
builds one thing at a time in a system, and only with the credits for all of it.

A site keeps its distance to stations, sites, planets and ore fields (`isClear`); `placeBeside` finds
the nearest clear place round a station.

## Goods

What a building takes is its **bill**: each module's `kit` (`ProductionModuleDefs`) times its size,
and for a new station the frame the modules are mounted in, by its kind's radius (`framePerKm`).

- **Goods made in the system** are bid for: on the site's own market, or, for an extension, on its
  station's market in the extension's name, so the station's own stock and money stay apart. The bid
  is `bidFactor` times the market's reference price, posted again every `stepS`. Haulers see it on the
  job board as any other, and the player can sell to it.
- **Each good still missing** is a Supply project ([projects](projects.md)), whose haul contract pays a
  fee a unit on top of the price.
- **Goods nobody in the system makes** come from outside at `importFactor` times their start price, as
  a ship does in a system without a shipyard.

The goods wait in the building's inventory until it is finished.

## Work

The drones aboard the bays of the owner's stations and carriers within `drone.reachM` build: each puts
`drone.massPerS` of the goods on hand in place, never more than has come. A bay that fights, or has
drones out, builds nothing meanwhile. Work is counted, not flown, so it goes on far from the camera
too; near it, `StationDroneSystem` shows the drones carrying crates from the bays to the hull.

## Money

The owner's project (`BuildStation`, `ExpandStation`) holds the building's budget
(`ConstructionSites.budgetOf`): the goods with a reserve for rising prices, the haulers' fees, and for a
new station the working capital its kind starts with. The project's method, `BuildWithDrones`, pays the
goods' share to the site's account, which bids with it. If prices rise past the reserve, the owner tops
it up as far as it can. What is left when it is finished goes back.

## Ends

- **Finished**: with all goods there and built in, they are used up and the site becomes a station
  (`SpawnerSystem:commissionSite`): its modules, market making, guns, shield and drones. `StationBuilt`
  is reported.
- **Given up**: when its project ends early, or nothing has come or been built for `giveUpS`. The
  credits go back to the owner. A new station's goods are left adrift in a canister; an extension's stay
  with its station.
- **Destroyed**: a site has `siteHullShare` of a station's hull and no guns or shield. Its goods burn, its
  credits go back, and its project fails.
- **Left behind**: when the scene ends, as when the player leaves the system, a site goes with it: its
  credits go back to its owner, its project is cancelled, and the log names the goods lost.

## Who builds

The live history ([strategy](strategy.md)): a faction whose holding in the system has grown founds a
station, or extends one when it can't pay for a whole one.

## Saves

A site's hull is the archetype `spawner.site`, built again from its kind, seed and owner's style; the
`ConstructionSite`, inventory, account, orders and projects are saved components
([savegame](savegame.md)). An extension is saved as it is.

## Not there yet

- Station module kits as items of their own, made at a kit yard: a module's `kit` lists the goods a
  kit would be made of.
- A constructor ship, and a hull that grows piece by piece: the hologram lights up from one end to the
  other as it is built.
- Module slots and a reactor budget: `maxModules` is the limit.
- The player founding stations, with permits inside claims: the player supplies sites and is paid for it.
- An industry planner that chooses what the system lacks: a new station is of a kind its owner runs.

## Tests

- `Economy/ConstructionTest`: founding, goods, drones, credits, extensions, giving up and loss, stepped by hand.
- `Economy/ConstructionSceneTest`: a living system's haulers supply a site until it is a working station.
- `Save/GameSaveTest`: a site and an extension under way are saved, loaded and go on.
