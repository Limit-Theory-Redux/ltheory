# Spawning

The `Spawning` module (`script/Modules/Spawning`) puts a star system's economy into a scene.

## Planned with the system

A ruleset's `economy` section (`Config/Gen/Rulesets/EconomyDefaults.lua` for a ruleset without one)
holds rules, evaluated like the bodies' with the system's seed: how many factions and of which
kinds, stations per faction, haulers, miners and fighters per faction, big haulers by a faction's
stations (`stationsPerBigHauler`, of a kind drawn by `bigHaulerKind`), ore fields, and whether
marauders come. `UniverseManager` has `EconomyPlanner` plan it when it makes the star system, from a
seed of its own drawn last (the bodies' draws stay as they were), and keeps the plan on the system
as an `EconomyLayoutComponent`.

The plan always trades: with four stations or more it has a power plant, a refinery, a foundry and
a colony before any more. Each further station makes what the stations so far run shortest of, by
their recipes' rates (ore aside: the miners bring it), or, when nothing runs short, is another
consumer, a colony most often, that the stations after it then supply. With fewer than four, a power
plant and outposts that live on its energy. Stations
are dealt round the factions and placed round the planets, clear of the rings. A colony is its
planet's port: `populate` places it in a low orbit over the equator, tied to the
surface by shuttle lanes ([colonies](colonies.md)). A colony from the history goes to the planet
its world is, and its size sets its market's lines.

## Built into the scene

`SpawnerSystem` is the one place that spawns economy content. A scene attaches it (`attach(world,
constructs, { weaponCombat, onSpawned })`) and clears it after `Nav.detach` (`clear`).

- `populate(planets, density)` builds the plan: factions with a leader each, stations (through
  `ConstructManager:createStation`, sized by a radius in metres), ore fields (`OreField`), and ships,
  their numbers scaled by `density`. The game calls it for every scenario with stations, with the
  New Game **Economy** setting (`Config.gen.economyDensities`: Off, Light, Normal, Busy).
- Direct calls for scenarios, testbeds and debugging: `spawnFaction`, `spawnStation`,
  `spawnOreField`, `spawnAgent({ kind, position, owner })`, `spawnAgentsAround`.
- A ship is of a kind (`Shared/Definitions/ShipKindDefs.lua`): a hauler, a miner (a mining laser), a
  fighter (turrets, built through `ArmedShipBuilder` and run by the scene's weapons when it has
  them), a frigate or a battleship (a large hull in its builder's frigate style, `style`), or a big working
  ship (`big`: a freighter, container ship, bulk freighter, tanker or mining barge). It becomes an agent
  after the next physics step; its AI chooses its jobs by its equipment.
- **Big working ships** are built by the freighter generator ([ship generators](ship-generators.md)) at
  the size its seed gives (`SpawnerSystem.scaleOf`), not at their hull size's, and fly the Bulk flight
  profile: ten times a hauler's mass, slow and slow to turn. A tanker's hold takes gases and liquids only
  (`accepts`, `InventoryComponent:setAccepts`). They are kept off the player's lists (the shipyard, a Build
  ship or Fleet task). The tanker and the mining barge are not bought or seeded yet (`buys = false`):
  trade planning doesn't know yet what a hold takes, and a barge mines as a miner does.
- **Fleets.** Every `fleetIntervalS` each faction buys the kind of ship the most valuable unfilled work
  on the job board calls for (trade: a hauler, mining: a miner, security: a fighter), when that work
  is worth `fleetDemand`, it has fewer than `maxFleetPerKind`, and its leader can pay `shipCost`.
  Marauders buy fighters out of their loot while they have prey. Lost ships are replaced the same way.
  A faction that runs `bigAfterLight` haulers buys a big one instead (the largest first, at most
  `maxBigPerKind` of a kind) when the largest open trade on the board fills `bigFill` of its hold
  (`JobBoardSystem:largestTradeLoad`), else the hauler. A kind costs its `hullCost` in shipyard hulls
  (`buyHull`), or as many times `shipCost`.
- **History.** A ship counts in its faction's history fleet for the hulls it took (`hullCost`): a bulk
  freighter for ten haulers (`LiveHistorySystem`).
