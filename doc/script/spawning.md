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

Which station kinds it plans comes from the ruleset's `industry` section
(`Config/Gen/Rulesets/IndustryDefaults.lua` for each rule a ruleset leaves out). The rules are evaluated
like the others, so a rule may carry a condition on the system (its resources, `Danger`, `Region`), and
the rules drawn for a station or a faction also on the faction's type (`FactionType`). Stations are dealt
round the factions in turn, so each station's owner is known before its kind is chosen.
By default the plan always trades:
- **The chain.** With four stations or more (`chain`) it has a power plant, a refinery, a foundry and a
  colony before any more.
- **The tiers.** In a system that builds ships (`productionTiers`, or `shipyardAt` stations) the `tiers`
  come next: a shipyard and what it builds from.
- **Further stations.** Each is the first of the `producers` that makes what the stations so far run
  shortest of, by their recipes' rates (ore aside: the miners bring it). When nothing runs short it is
  one of the `consumers`, drawn with its owner's type, that the stations after it then supply:
  corporations and empires favour foundries, tribal unions refineries, trading guilds and democratic
  unions colonies; kingdoms and the others draw a colony most often.
- **Small systems.** With fewer stations than the chain: a power plant (`firstSmall`) and outposts that
  live on its energy (`restSmall`).

**Station sizes.** Each station starts at `moduleSize` times its template's size: its modules' sizes (up to
their type's largest), its credits and its stock. By default that is twice in the galaxy's core
(`density` 0.7 or more), once or twice in its middle, and once elsewhere and in a system made outside a
galaxy. The sizes are drawn from a seed of their own, so they leave the places and ships as they were, and
the rates count each station at its size, so a system of mixed sizes is balanced as it is built.

The kind lists are Fixed by default, so they draw nothing. A further station's consumer draw is the only
kind pick that draws, so a changed pick can move the places after it. `Economy/IndustryRulesTest`
compares the plan with the planner before the rules, and logs how many seeds' layouts the owner's type
and the sizes change.

**Alternate recipes.** The `recipes` rules give, per recipe, the recipe a faction's modules run instead.
They can be conditioned on the faction's type (`FactionType`). Each faction draws them from its own seed
after the rest of the plan, and keeps them as `LayoutFaction.recipes`. `populate` hands them to the
faction's stations, whose modules run them (`ProductionModules.withAlternates`): an alternate must make
what the recipe makes. There are none by default.

Stations are dealt round the factions and placed round the planets, clear of the rings. A colony is its
planet's port: `populate` places it in a low orbit over the equator, tied to the
surface by shuttle lanes ([colonies](colonies.md)). A colony from the history goes to the planet
its world is, and its size sets its market's lines.

## Built into the scene

`SpawnerSystem` is the one place that spawns economy content. A scene attaches it (`attach(world,
constructs, { weaponCombat, onSpawned })`) and clears it after `Nav.detach` (`clear`).

- `spawnSite(spec)` puts the hull of a station to be built into the scene, `commissionSite` makes it a station
  and `removeSite` takes it away ([construction](construction.md)). `spawnStation` is the same two steps at
  once: `buildStationHull`, then `commissionStation`.
- `populate(planets, density)` builds the plan: factions with a leader each, stations (through
  `ConstructManager:createStation`, sized by a radius in metres), ore fields (`OreField`), and ships,
  their numbers scaled by `density`. The game calls it for every scenario with stations, with the
  New Game **Economy** setting (`Config.gen.economyDensities`: Off, Light, Normal, Busy).
- In a game laid out by `spaceVersion` 1 the first refinery and a den are built into rocks, and there are fields of
  rocks round them ([dense places](dense-places.md)); `spawnDenseField(spec)` makes one.
- Direct calls for scenarios, testbeds and debugging: `spawnFaction`, `spawnStation`,
  `spawnOreField`, `spawnAgent({ kind, position, owner })`, `spawnAgentsAround`.
- A ship is of a kind (`Shared/Definitions/ShipKindDefs.lua`): a hauler, a miner (a mining laser), a fighter (turrets,
  built through `ArmedShipBuilder` and run by the scene's weapons when it has them), a frigate, a larger warship
  (corvette, destroyer, cruiser, battleship or dreadnought, at the [size](ship-generators.md#sizes) its seed gives),
  or a big working ship (`big`: a freighter, container ship, bulk freighter, tanker or mining barge). It becomes an
  agent after the next physics step; its AI chooses its jobs by its equipment.
- **Big working ships** are built by the freighter generator ([ship generators](ship-generators.md)) at
  the size its seed gives (`SpawnerSystem.scaleOf`), not at their hull size's, and fly the Bulk flight
  profile: ten times a hauler's mass, slow and slow to turn. A tanker's hold takes gases and liquids only
  (`accepts`, `InventoryComponent:setAccepts`). They are kept off the player's lists (the shipyard, a Build
  ship or Fleet task). The tanker and the mining barge are not bought or seeded yet (`buys = false`):
  trade planning doesn't know yet what a hold takes, and a barge mines as a miner does.
- **Fleets.** Every `fleetIntervalS` each faction buys a ship for the unfilled work on the job board
  (trade: a hauler, mining: a miner) that is furthest over its own `fleetDemand`, of a kind it has fewer
  than `maxFleetPerKind` of: with its miners at the cap it buys haulers for trade. Trade counts its
  margins and mining the ore's whole price, so trade's threshold is the lower. It buys a hull its
  system's shipyard has built, at the yard's asking price; else (no shipyard, or no hull built) a ship
  from outside at `shipCost`, when its leader can pay. Fighters and corvettes come from the defense Fleet projects.
  Marauders buy fighters out of their loot while they have prey. Lost ships are replaced the same way.
  A faction that runs `bigAfterLight` haulers buys a big one instead (the largest first, at most
  `maxBigPerKind` of a kind) when the largest open trade on the board fills `bigFill` of its hold
  (`JobBoardSystem:largestTradeLoad`), else the hauler. One that runs as many miners buys an industry ship
  when a material whose ore its fields hold is bid for in at least a hauler's hold
  (`JobBoardSystem:largestRefineLoad`). A kind costs a shipyard hull of its class (`hullClass`,
  `buyHull`); in a system without a shipyard, `shipCost` times its class's weight (its hull's start price
  in solo hulls, `HullClasses`).
- **Patrols.** What a faction's defense budget pays for beside its battle group flies as fighters, one corvette in place
  of two of every four (`SpawnerSystem:patrolOf`), of the same worth and upkeep. So do the fighters a system is
  seeded with. Marauders have fighters only.
- **Leaving the scene.** A ship that goes, destroyed (`removeShip`) or sold (`PlayerShipSales`), goes
  through `ShipRemoval.takeOut`: its fight, its job and its docking end first, so its port is free
  again, then its weapons and its construct are destroyed. What becomes of its crew and its cargo is
  up to whoever takes it out.
- **History.** A ship counts in its faction's history fleet for its class's weight: a bulk freighter
  for as many haulers as its very large hull is worth in solo hulls (`LiveHistorySystem`).

## Names

Stations and civilian ships are called as their people name things, and by their kind: "Cold Harbour Refinery",
"Hauler Patient Heron" (`SpawnNames`). The kind stays in the name, so it says what the thing is wherever it is read. The
people are the owner's realm's (its [`NameCulture`](names.md)); an owner without a realm in the history is
called as the people of the system's holder are, and in a system nobody holds by a tongue of the system's own.
Large warships have names too ("Cruiser Tenacious"); small ones, that fly in groups, go by a number ("Fighter 3").
Without a history all do.

The name comes from the system and the thing's number, so a system has the same names each time it is made, and it
is given once in a system. The number stays the first name (`NameComponent:getFirstName`), by which a save keys a
station and a hull its wear. A game saved with numbers for names keeps them.
