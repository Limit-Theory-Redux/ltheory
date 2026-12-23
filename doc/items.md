# Items, Ore, Trade and Production

An architecture and schema guide to the game's economy and data files: where the live TOML tables
live, which Lua loaders validate them, how permanent IDs work, and how mining, markets, production,
fittings, hulls, and saving fit together. **The live numbers live in `res/data/*.toml`** — edit
those files (or export spreadsheets with `luajit tools/data-check.lua --csv`) rather than keeping
duplicate tables in Markdown.

Status summary: it all runs. Items, recipes, modules, and flyable hulls use permanent IDs loaded
from `res/data/*.toml` and validated on startup; every belt, ring, and moon has a composition and
mining reads it; a rock knows what it holds; stations hold stock, price it by how short they are,
run the production chains against it, and trade with the player on a docked screen; every station
has an order book where prices are whatever someone will pay, and the player can take the best
order or place one of their own; the player has a hold, a mining laser, credits, a hangar at every
station and lines they can rent there; NPC workers are the hands the factory floors run on. Legacy's
economy is deleted. Equipment is functional: weapons go in a hull's mounts, modules in its slots,
some of them fire on a key, and flyable hulls (`res/data/hulls.toml`) are items you buy, fit out,
and switch between at a station (section 8). Game state is saved and loaded through
`script/Shared/Save/SaveGame.lua` (schema-checked in CI by `tools/ci/save_schema.py`). Remaining
open gaps are listed in section 9.

## 1. Where it lives

**The game's data is in `res/data/`**, as 14 TOML files a person can edit and any tool can read:

| File | Lua loader | What it holds |
|------|------------|---------------|
| `res/data/comms.toml` | `script/Shared/Data/CommsData.lua` | procedural comms, encounter chatter, bounty dossiers, and salvage incident logs |
| `res/data/hulls.toml` | `script/Shared/Definitions/HullDefs.lua` | flyable ship hulls: permanent id, class, role, item, slots, cargo capacity, bonuses, stats, capacitor, and mirrored weapon sockets |
| `res/data/items.toml` | `script/Shared/Definitions/ItemDefs.lua` | every item: permanent id, name, group, mass, optional volume, base price, and description |
| `res/data/loot.toml` | `script/Shared/Data/LootData.lua` | what a destroyed ship leaves, by NPC role: salvage, goods, and modules, each with a chance and quantity range |
| `res/data/missions.toml` | `script/Shared/Data/BalanceData.lua` | bounties and station contracts tuning (`Config.game.bounties`, `Config.game.contracts`) |
| `res/data/modules.toml` | `script/Shared/Definitions/FittingDefs.lua` | every weapon, mounted tool, and module: permanent id, item, slot, size/class, stat effects, abilities, and black-market/faction-gear metadata |
| `res/data/npcs.toml` | `script/Shared/Data/BalanceData.lua` | system security/hostility tiers and NPC ship roles (`Config.game.hostility`, `Config.game.npc`) |
| `res/data/ores.toml` | `script/Shared/Data/OreData.lua` | what asteroids and moons hold: compositions (`[composition.*]`) named by rulesets, `[fallback]`, and ore `[rarity]` tiers |
| `res/data/polity_doctrines.toml` | `script/Modules/NPC/PolityDoctrines.lua` | procedural polity lore archetypes (realms, pirate clans, merchants' guild), voice tags, border-war modifiers, and contract weights |
| `res/data/professions.toml` | `script/Modules/Progression/ProfessionTracks.lua` | profession progression tracks, XP thresholds, and passive rank perks |
| `res/data/recipes.toml` | `script/Shared/Definitions/ProductionDefs.lua` | every production recipe: permanent id, name, class, duration, and inputs/outputs by item name |
| `res/data/salvage.toml` | `script/Shared/Data/ExplorationData.lua` | salvage site archetypes, detection/streaming ranges, and hostility-gated wreck loot pools |
| `res/data/weapons.toml` | `script/Shared/Data/WeaponClassData.lua` | 5-class weapon combat model: range bands, tracking, shield/armor multipliers, and guided/anti-swarm traits |
| `res/data/zones.toml` | `script/Shared/Data/ExplorationData.lua` | resource zones (gas fields and pulsar/radiation anomalies), scan/respawn settings, and hostility-gated yields |

Each file's header explains its fields. The Lua loaders check every entry when the game starts, and
a mistake stops it with the file, the line and what is wrong:

    res/data/recipes.toml:140: recipe 10 (Iron Refinery): inputs, entry 2 names no item 'Iron Or' (names are as in items.toml)

Unknown fields are refused too, so a misspelt key is not silently ignored. For validation and
live balance spreadsheets:

    luajit tools/data-check.lua                 # check the data files against each other
    luajit tools/data-check.lua --csv items     # live item catalogue as CSV
    luajit tools/data-check.lua --csv recipes   # every recipe's inputs, outputs, cost, value, and margin
    luajit tools/data-check.lua --csv modules   # live fittings (weapons, tools, modules) as CSV
    luajit tools/economy-sim.lua --recipes      # every recipe's margin at base prices

To rename an item or module, change its `name` in `items.toml` or `modules.toml` (keep the
id), then carry the new name through everything that still says the old one -- recipes, ores,
loot, salvage, zones, the module's `item`, the Lua and its `Items.<Key>` keys, the docs:

    luajit tools/data-rename.lua                # the renames since the last commit, and where
    luajit tools/data-rename.lua --apply        # rewrite them all to the new names
    luajit tools/data-rename.lua --since main   # ...or since another commit

The **Data Check** workflow runs `data-check` and `data-rename --check` on every push and pull
request that touches `res/data` or the scripts, edits on github.com included; a mistake shows as
an error on its file and line.

To add an item, recipe, module, or hull: add a block to the corresponding TOML file with the next
free permanent id (each file ends by noting the next free id, and `data-check` prints them for
items, recipes, and modules), reference item names exactly as in `items.toml`, and run
`luajit tools/data-check.lua`. Flyable hulls live in `res/data/hulls.toml` and are loaded and
validated by `script/Shared/Definitions/HullDefs.lua` (including their mirrored weapon sockets,
slots, stats, and capacitor).

| What | File |
|------|------|
| Item type (`mass`, `volume`, `startEquilibriumPrice`) | `script/Shared/Types/ItemDefinition.lua` |
| Item group type | `script/Shared/Types/ItemGroup.lua` |
| Item registry (`Items.Ore.Siderite`, `Items:getDefinition(id)`) | `script/Shared/Registries/Items.lua` |
| **The item list** | `res/data/items.toml`, loaded by `script/Shared/Definitions/ItemDefs.lua` |
| Asteroid/ring/moon composition (which ore a rock holds) | `res/data/ores.toml`, loaded by `script/Shared/Data/OreData.lua` and named by `script/Config/Gen/Rulesets/*.lua` (`composition`) |
| Asteroid entity carrying an item + quantity | `script/Modules/CelestialObjects/Systems/AsteroidFieldSystem.lua` |
| Mineable rocks, yields and regrowth | `script/Modules/NPC/Managers/MiningField.lua`, `Config.game.mining` |
| Miner job (mine, dock, sell) | `script/Modules/NPC/Jobs/Mining.lua`, `Actions/MineAt.lua` |
| Player credits (bounties, repairs) | `script/Modules/Economy/Managers/PlayerWallet.lua`, `Config.game.economy` |
| **The production recipes** | `res/data/recipes.toml`, loaded by `script/Shared/Definitions/ProductionDefs.lua`; `Shared/Registries/Productions.lua`, `Shared/Types/ProductionDefinition.lua` |
| **The market**: order books, matching, escrow, fees | `script/Modules/Economy/Systems/MarketSystem.lua`, `Components/OrderBookComponent.lua` |
| What a station reckons things are worth, its stock and imports | `script/Modules/Economy/Systems/StationTradeSystem.lua` |
| What is known of other systems' markets | `script/Modules/Economy/Managers/MarketIntel.lua` |
| Stations making things | `script/Modules/Economy/Systems/ProductionSystem.lua`, `Components/ProductionComponent.lua` |
| A store of goods (stations, the hold) | `script/Modules/Economy/Components/StockComponent.lua` |
| The player's hold | `script/Modules/Economy/Managers/PlayerCargo.lua` |
| The docked station screen | `script/UI/HmGui/Views/Gameplay/Station.lua` |
| The player's hangar and rented lines | `script/Modules/Economy/Managers/PlayerFactories.lua` |
| A station's crew | `script/Modules/Economy/Components/WorkforceComponent.lua`, `Modules/NPC/Jobs/Work.lua` |
| **The hulls and the fittings** | `res/data/hulls.toml` loaded by `script/Shared/Definitions/HullDefs.lua`; `res/data/modules.toml` loaded by `script/Shared/Definitions/FittingDefs.lua` (section 8) |
| **Save and load persistence** | `script/Shared/Save/SaveGame.lua`, schema-locked by `tools/ci/save_schema.py` against `script/Shared/Save/schema.lock` |
| Mining and trade tuning | `Config.game.mining`, `Config.game.trade`, `Config.game.production`, `Config.game.factory`, `Config.game.cargo`, `Config.game.fitting` |

### Item definition

```toml
[[item]]
id = 6
name = "Siderite"
group = "Ore"
mass = 6
volume = 3.3
price = 30
description = "Dense iron-carbonate rock streaked with rust-colored veins. The mainstay ore of frontier smelters, yielding bulk iron for hulls and steel."
```

- **`id` is written by hand and is permanent.** It is the only part of an item that may end up in
  saved data, so it is never changed and never reused: a new item takes the next free number (the
  last line of `items.toml` says which), and a removed item leaves its number unused. The registry
  asserts that every item has an id and that no two share one, so a mistake fails at load instead of
  quietly turning someone's cargo into something else. Ids 1–51 are the numbers the old
  registration-order scheme had given out, so nothing shifted when they were written down.
- **Two names.** `name` is the lookup key with non-alphanumeric characters removed
  (`Items.Ore.Siderite`, `Items.Data.QuantumEntangler`); `displayName` is the name as written
  (`"Quantum Entangler"`) and is what the UI and the logs show. Rewording an item is therefore
  safe for saves — only the id is stored — though references in other TOML files and Lua must be
  updated (use `luajit tools/data-rename.lua`).
- `Items:getByName(name)` finds an item by either spelling (`"Quantum Entangler"` or
  `"QuantumEntangler"`), which is how config and data files reference items.
- `mass` (tonnes per unit) affects ship flight, turn, and warp speed; `volume` (m³ per unit,
  optional, defaults to `mass`) is what it occupies in holds and station storage.
- `price` (`startEquilibriumPrice`) is the market's starting equilibrium price. Items without one
  (such as `Credit`) are not priced. `description` is optional tooltip text.

## 2. The item list

The authoritative item catalogue lives in **`res/data/items.toml`** (loaded by
`script/Shared/Definitions/ItemDefs.lua`). Do not duplicate per-item mass, volume, or price tables
in documentation; inspect the live values directly:

```sh
luajit tools/data-check.lua --csv items     # id, name, group, mass, price
luajit tools/data-check.lua --csv modules   # fittings mapped to their items
```

`ItemDefs.lua` registers item groups in the order their first `[[item]]` appears in
`res/data/items.toml` and exposes them on `Items.<GroupKey>.<ItemKey>`:

| Group | Role in the economy |
|-------|---------------------|
| `Currency` | `Credit` (unpriced virtual currency, `mass = 0`) |
| `Data` | Lightweight electronic/computing components and research/intel items |
| `Ore` | Mined raw ores from asteroid belts, planetary rings, and moons (`res/data/ores.toml`) |
| `Refined Materials` | Smelted metals, alloys, and chemical feedstocks produced by Refinery and Factory lines |
| `Gases` | Harvested or electrolysed gases (e.g. Hydrogen, Helium, Nitrogen, Oxygen) |
| `Consumable` | Life-support, agricultural, fuel, and station-demand goods (Ice, Water, Biomass, Energy Cell, etc.) |
| `Module` | Ship modules (passive, active, auxiliary, keystone, faction/black-market gear); each maps to an entry in `res/data/modules.toml` (section 8) |
| `Weapon` | Ship weapons and mounted tools (lasers, railguns, missiles, mining/salvage tools); each maps to an entry in `res/data/modules.toml` (section 8) |
| `Ship Hull` | Flyable ship hull items; each corresponds to a `[[hull]]` entry in `res/data/hulls.toml` (section 8) |
| `Constructs` | Deployable outpost kits (`Refinery Outpost Kit`, `Manufacturing Outpost Kit`) and station fabricators (section 6) |
| `Waste` | Industrial and radioactive byproducts of refining and manufacturing (recycled or vented) |
| `Freight` | Dedicated bulk freight/contract cargo items |
| `Contraband` | Illicit goods traded through pirate hideouts and smuggler runs |
| `Raw Materials` | Unrefined salvage, exotic harvests, and non-ore raw inputs |
| `Components` | Intermediate sub-assemblies feeding ship modules, weapons, drones, and hulls |

## 3. Mined ore

Two halves, and they now agree: the generator says what a field is made of, and mining reads it.

**a) What a field is made of (generator, live).** Each belt and ring is given a `composition` by its
ruleset: a list of item ids with weights, per field type (rocky or icy), stored on the entity as a
`Composition` component. The field's type comes from its own `type` rule and is in the generation
context as `beltType`/`ringType`, which is what the composition's `ByType` rule looks up
(`parentKey`). `StandardSolarSystem` rings:

| Field type | Composition (weights sum to 1) |
|------------|--------------------------------|
| Rocky ring | Desoxene 0.45, Siderite 0.28, Chondrite 0.12, Bauxite 0.1, Beronite 0.05 |
| Icy ring | Ice 0.55, Desoxene 0.2, Hydrogen 0.1, Chondrite 0.05, Helium 0.05, Nitrogen 0.03, Oxygen 0.02 |

Its belts: rocky Silicate 0.5 / Iron 0.4 / Carboniferous 0.1; icy Ice 0.65 / Hydrogen 0.15 /
Helium 0.1 / Carboniferous 0.05 / Silicate 0.05. `SinglePlanetWithBelt` and `PlanetShowcase` use
Silicate 0.45 / Iron 0.35 / Carboniferous 0.1 / Aluminum 0.1.

**b) What a rock holds (gameplay, live).** `Shared/Helpers/AsteroidOre.lua` is the one place that
decides it, so every part of the game agrees:

- the ore follows from the field's composition and the asteroid's **own seed**, so asking twice
  gives the same answer and nothing has to be stored;
- `MiningField:build` uses it for the rocks the NPC miners work (`rock.item`, `rock.itemId`), and
  registers itself as the live yield source, so a rock being stripped reports what is **left**;
- `AsteroidFieldSystem` gives every rock it spawns near the player `Item` and `Quantity`
  components from it, refreshed as the miners work, so **the rock itself can be asked what it
  holds** — `AsteroidOre.ofEntity(entity)` returns the item and the units, and
  `AsteroidOre.describeEntity(entity)` says it in words ("Siderite x1240", "Siderite, spent").
  This is the hook a prospecting scanner reads;
- a planet's ring is materialized as a child belt entity, so the composition lookup walks up to
  the parent that holds it.

Nothing shows the ore in the HUD yet: the rocks carry it, and reading it is the scanner's job.

The `[fallback]` of `res/data/ores.toml` is used for a field the generator gave no composition (it is
logged at debug level when that happens):

| Ore | Weight | Share |
|-----|--------|-------|
| Desoxene | 5 | 28.1% |
| Siderite | 4 | 22.5% |
| Bauxite | 3 | 16.9% |
| Chondrite | 2.5 | 14.0% |
| Pyrite | 2 | 11.2% |
| Beronite | 1 | 5.6% |
| Moralite | 0.3 | 1.7% |

Other `Config.game.mining` knobs: `rocksPerBelt = 24`, `unitsPerScale = 0.004` (a rock's size sets
its unit count), `regrowPerSecond = 0.02`, `timePerUnit = 3.0` s to mine one unit, `sellTime = 8.0`
s docked to sell the hold.

## 4. Trade: the market

Every station has an **order book**, and what a thing is worth there is what someone will pay for
it. Nothing has a price of its own any more.

- **A station posts orders** (`MarketSystem:refreshStation`, every `market.refreshInterval`): a bid
  for everything it deals in until it holds all it wants, and an offer of whatever it has beyond
  the reserve it keeps back (`reserveShare`). Both sit `stationMargin` either side of its own
  *valuation* — `StationTradeSystem:basePrice`, the item's base value scaled by how far its shelves
  are from its target. So a station drowning in ore bids next to nothing for more and offers it
  cheap; one that has run out of energy cells bids over the odds. The valuation is the station's
  opinion, not the price: the price is the book's.
- **The player trades two ways.** At the market: take the best orders standing, for whatever they
  are asking. Or with a **limit order**: name a price and wait. Credits are escrowed for a buy
  order and the goods taken for a sell order, both returned if it is cancelled or lapses
  (`orderLifetime`). Placing one costs a broker's fee (`brokerFee`), and a sale pays tax
  (`salesTax`), which are the two reasons not to place orders carelessly. Undercut the best ask by
  a credit and you are first in line.
- **A trade happens at the resting order's price**, oldest first at the same price, so undercutting
  works and a big market order walks up the book instead of clearing it at the first price.
- **Orders are backed by goods that are there.** The market trades out of the player's **storage**
  at that station, not the ship's hold; the Storage tab moves goods between the two.
- **Nothing is stranded.** Whatever nobody bids for, the station takes as scrap at `scrapFactor`
  of its valuation. A scrap sale is not a market price and is kept out of the book's history.

**Reading other markets.** Only the system you are in is simulated, so other books cannot be read
live — what can be read is what was last seen of them. Every station's book is written down when
you are there (`Modules/Economy/Managers/MarketIntel.lua`), and the station screen's **Nearby** tab
shows those notes for systems within `market.remoteJumps` jumps (3), with their age and the best
spreads they imply: buy here at this price, sell there at that one. The range is a config number so
a ship module can raise it later (`MarketIntel:setRange`).

**What moves the stock behind the orders:**

| Source | What it does |
|--------|--------------|
| The station's own production | makes its outputs, eats its inputs (section 5) |
| NPC miners | `Jobs/Mining.lua` unloads a full hold into the station it docks at, which becomes an offer |
| The player | every fill on the book, and scrap sales |
| Gate haulers | `Managers/Freight.lua`: a trader jumping in brings what the system cannot make and a station is short of, out of the neighbouring system's spare first; one leaving takes a station's surplus to a neighbour with room for it, or on to the markets beyond (which take a limited amount of each good and work through it over hours) |
| People, ships, builders | `Managers/Demand.lua`: each station's people use water, air, food, power, plastics and metal goods (aluminum, iron, copper, steel) and grow or leave with supply; NPC ships draw fuel and spares when they dock and wear out fittings; the system now and then expands a station out of a bill of materials |
| Other systems | `Managers/GalaxyEconomy.lua` runs the same economy on plain-data ledgers for every system the player is not in: lines, people, building, and miners and haulers as flows |

**The player's side:** `PlayerCargo` is the ship's hold, kept beside the wallet rather than on the
ship (which is destroyed and rebuilt on undocking, on a jump and on a respawn); its capacity is a
mass, so ore fills it and data cubes do not. Mining (E held) takes a unit at a time out of the
nearest rock in reach, from the same yield the NPC miners work. Credits are `PlayerWallet`.

The order-book `MarketplaceSystem` that came with the ECS port is **gone**, along with its order
entities, price and marketplace components and its test state: there is one market model now.

## 5. Production (crafting)

The recipes are `res/data/recipes.toml`, in the `Productions` registry, and
`Modules/Economy/Systems/ProductionSystem.lua` runs them: a line takes its inputs out of the
station's stock when it starts, counts down its duration (compressed by
`Config.game.production.timeScale`) and puts the outputs in when it finishes. Nothing is made out
of nothing, so a refinery with no ore waits for a miner. Each station gets a powerplant (mostly a
solar array, which needs no fuel) plus a refinery or a factory or two from its seed, and one
station in a system may also build hulls.

**A line needs hands.** Every station has a `Workforce`: its own standing crew
(`production.stationCrew`) plus the workers docked there right now. A line claims
`production.workersPerLine` of them or stands idle showing "no crew" on the docked screen.
Workers are an NPC role with a job of their own (`Modules/NPC/Jobs/Work.lua`): fly in, dock, work a
shift, undock, go somewhere else. A Secure system spawns four of them and a Lawless one none, so
lawless space has idle factories — and shooting a system's worker shuttles down slows its industry.
The station's own lines claim the crew first; the player's rented lines (below) take what is left.

**Legacy's quantities were rebalanced.** As ported, almost every recipe destroyed value: the Iron
Refinery ate 5 energy cells and 7 iron ore (310 credits at equilibrium) to make one iron (50), and
the reactors made energy out of almost nothing. `luajit tools/economy-sim.lua --recipes` showed it
and `--rebalance` fixed it: input counts are scaled so a run is worth about 1.4 times what it eats,
with a handful of built goods repriced where a single unit of an ingredient already cost more than
the product (Steel 70 → 150, Glassiron 90 → 250, Quantum Entangler 100 → 430, Oracle's Eye 400 → 2,500,
and so on). Every recipe now pays for its inputs and the station's cut.

### Recipe schema and production classes

The authoritative recipe list lives in **`res/data/recipes.toml`** (loaded and validated by
`script/Shared/Definitions/ProductionDefs.lua`). Export the live table with input costs, output
values, and margins at base prices using:

```sh
luajit tools/data-check.lua --csv recipes   # id, name, class, duration, inputs, outputs, cost, value, margin
luajit tools/economy-sim.lua --recipes      # margin summary at base prices
```

Each `[[recipe]]` entry defines:

- `id` — permanent integer ID (stations and leased player lines record recipes by ID; never reuse or
  renumber).
- `name` — unique display name.
- `class` — production class determining which station trades and outpost specialisations can run
  the recipe.
- `duration` — base seconds for one run, divided at runtime by `Config.game.production.timeScale`.
- `inputs` / `outputs` — arrays of `{ item = "<name>", count = <integer >= 1> }` referencing exact
  item names from `res/data/items.toml`. "Energy" in inputs is the **Energy Cell** item.

| Class | Role in the chain |
|-------|-------------------|
| `Powerplant` | Generates `Energy Cell`s (e.g. solar arrays, reactors, waste recyclers) to power every other line |
| `Refinery` | Smelts raw ores, ice, biomass, and salvage into refined metals, water, gases, and feedstocks |
| `Factory` | Turns refined materials and feedstocks into alloys, electronics, components, ship modules, and weapons |
| `Hullworks` | Assembles flyable ship hulls, combat drones, outpost kits, and station fabricators |
| `Misc` | Reserved class for non-standard or auxiliary recipes |

`tools/data-check.lua` enforces cross-file integrity across the chain: every craftable module and
flyable hull has a recipe (excluding black-market/fence-only gear), and every recipe input can be
obtained either by mining/harvesting or from another recipe. Legacy's "Piracy" recipe (energy in,
credits out) was not ported: pirates earn by raiding.

### Feedstock items

The chain needs five items between the ores and the built goods that the registry did not have at
first: **Silicon**, **Carbon**, **Chondrite** (carbonaceous chondrite), **Beryllium** and
**Hydrocarbons**; **Lithium** and **Boron** came along with them as Legacy fillers. All seven are
defined in `res/data/items.toml` (ids 52–58), with Legacy's masses and energy densities. Legacy's
"Petroleum" is this registry's **Hydrocarbons**: it is biomass cracked into fuel and plastics
feedstock, and the name says so.

Legacy tiered its items T0–T8 (energy, information, raw inanimate, raw animate, processed
elemental, processed constructed, ship component, ship hull, station), which the registry's groups
mostly mirror. Those Legacy files are gone now; `res/data/recipes.toml` holds the live chains.

## 6. The player's own industry

Docked, the **Factory** tab shows the station's own lines and what it will rent out, and the
**Storage** tab what the player keeps there (the **Hangar** tab: their ships and hulls). `Modules/Economy/Managers/PlayerFactories.lua` holds
both, beside the wallet and the hold, because stations are destroyed and rebuilt when a system is
generated again; everything is keyed by `system id:station index`, which is stable.

- **Storage at every station** used, `factory.hangarCapacity` of mass (25,000 t against the ship's
  2,400). The Storage tab moves goods either way between it and the ship, sells from it, and
  salvages what will not sell for parts (right-click a row: `Managers/ItemSalvage.lua`). Hulls wait
  in berths beside it, as many as are needed, shown on the Hangar tab.
- **Renting a line.** A station rents out `factory.rentableLines` of them, for
  `factory.rentChoices` recipes of the trades its own floor knows — *not* the ones it is running
  itself, because a renter fighting the station for the same ore buys dear and sells cheap. A
  recipe that needs no inputs (a solar array) is never rented out.
- **The cut.** Holding a lease is free; the station takes `factory.rentShare` of what each finished
  run is worth (at least `factory.rentMinFee`). If the credits are not there when a run finishes,
  the station keeps the goods and the lease lapses.
- **Inputs and outputs** are the hangar's: a line eats from it and fills it back up, so it stalls
  with "needs Siderite x4" or "hangar full" rather than quietly spending money.
- **Crew is shared** with the station, its own lines first, so a rented line can read "no crew".
- **While you are away** a lease keeps working: the time is credited when you come back to the
  system, up to `factory.offlineCatchUpMax` (an hour) of it.

What it pays: `--crafter` in the sim rents the best line at a station, buys its inputs there and
sells the output back, which is the worst case — about 130 credits an hour. The gain is in sourcing
the inputs yourself (ore you mined, goods bought where they are cheap), where a refined good is
worth roughly twice the ore it came from.

### Outposts: stations of your own

`Modules/Economy/Managers/PlayerStations.lua`, configured by `Config.game.outposts`. An outpost is
deployed from a kit, picked from the overview's right-click menu on a planet or an asteroid belt
("Deploy ..."): the autopilot flies to the nearest free slot and the kit is spent there. The kit
comes out of the hold, or out of a hangar at a station in the same system (the Small Space
Station, at 1,550,000 t, only ever travels that way).

- **Where.** `orbitSlots` slots on the ring the generated stations sit on around each planet
  (offset half a step from their angles), and `beltSlots` along each belt. A slot within
  `minSpacing` of a station, an outpost or a gate is taken.
- **What kind.** A **Refinery Outpost** runs any Refinery or Powerplant recipe, a **Manufacturing
  Outpost** any Factory or Hullworks recipe, four lines each, with no fee and no crew to share; a
  **Trading Post** (the Small Space Station) has no lines.
- **Storage** is the hangar, as at any station, filed under the outpost's key `p:<id>`.
- **The market** is the owner's orders and nothing else: the outpost posts none of its own and
  buys no scrap. The owner pays no broker fee and no sales tax there. NPCs whose faction is not
  hostile to the player dock and trade: a miner sells its hold into the owner's bids, at their
  price, down to `minerMinPrice` of the ore's base price (it picks the outpost only if the bids
  cover its whole hold, and takes anything left to the next station); a trader buys the
  cheapest listings up to `traderMaxMarkup` of base, spending up to `traderBudget` a visit. The
  sales tax an NPC pays on a sale there is the owner's; the Factory tab shows what it has earned.

- **Defences** (`outposts.defense`): an armed platform beside the outpost, in the player's
  colours, that engages every faction the player is hostile to (pirates, and anyone the player
  has turned on) and pays the player the bounty on the outlaws it kills, without moving any
  standing. The outpost itself cannot be destroyed; the platform can. Its hull and shields show
  on the Factory tab, where it is repaired at the hull rate or, once shot down, rebuilt for
  `rebuildCost`.

### Salvage: what wrecks leave

A ship destroyed by anyone leaves a **cargo canister** where it died, filled by its role's table in
`res/data/loot.toml` (each drop rolled on its own chance; modules and weapons are items, so a
wreck's gear drops as the fitting items it is). Canisters glow amber and are labelled with what is
in them; they last `loot.lifetime` seconds (`Config.game.loot`). Within `tractorRange` the
player's ship draws a canister in (faster as it gets close) and at `collectRange` empties it into
the hold. What does not fit stays in the canister, with a "Hold full" warning every
`fullWarningInterval` seconds while the ship is by it; make room and the rest comes in. The
player's own drones and hires leave nothing. `LootSystem` (`Modules/Economy/Systems`) runs it.

Salvage items (such as `Hull Scrap` and `Salvaged Electronics`) are recycled at a refinery into
basic materials via dedicated Refinery recipes in `res/data/recipes.toml` (inspect live inputs and
outputs with `luajit tools/data-check.lua --csv recipes`).

### Forces: drones and mercenaries

`Modules/Economy/Managers/PlayerForces.lua`, configured by `Config.game.forces`; commanded from the
**Forces** tab, which shows when docked at one of your outposts. Each unit has a home outpost (up
to `maxPerOutpost` each) and an order: **guard** (fly around the outpost) or **patrol** (the round
of all your outposts in the system). They fly as NPC gunships of your side
(`npc.roles.drone`, `npc.roles.hiredMercenary`), attack whatever you are hostile to, and pay you
the bounty on outlaws they kill. They are flown only while you are in their system, and saved
with the game, hull and shields as last seen.

- **Combat drones** are built, not hired: launch one from the outpost's hangar, recall it back
  into the hangar. No upkeep; destroyed is gone. The chain is deliberately hard: **Iridite**
  (a trace in the standard systems' rocky belts and rings, none in the small ones) is refined
  into **Iridium**, which with infolytic chips, radioactive isotopes and a ship computer makes a
  **Familiar Core**; a hullworks puts the core, more iridium, steel, a pulse turret and a
  sensor together into a **Assault Drone** (recipes 50–52, about 52,000 credits of goods).
- **Mercenaries** are hired for `mercenary.hireCost` and paid `mercenary.wagePerHour` for every
  hour of game time, wherever you are. When the wages cannot be paid, they leave.

Outposts, with the state of their defences, are saved with the game, and built again from their
records whenever the player comes back to the system.

## 7. Tuning it without running the game

`tools/economy-sim.lua` runs this economy headless: it loads the real
`Config.game`, the real item and production registries and the real
`StationTradeSystem` and `ProductionSystem`, then steps a model of a system —
stations making and trading, miners bringing ore in, optionally a trader
hauling between stations and a prospector mining and selling. A simulated day
takes about a second, so the numbers in `Config.game.{trade,production,mining,cargo}`
can be tuned by running it rather than by flying around. The actors trade on
the real order books: the trader works the spreads between stations, the
prospector sells its ore into the best bid it can find, and the crafter rents
a line, buys its inputs off the book and sells the output back.

```sh
luajit tools/economy-sim.lua                                   # a two-day run
luajit tools/economy-sim.lua --seeds 8 --prospector --trader    # the spread over eight systems
luajit tools/economy-sim.lua --set trade.spread=0.2 --hours 12  # try a setting
luajit tools/economy-sim.lua --csv /tmp/economy.csv             # the hourly series
luajit tools/economy-sim.lua --help
```

What it reports: runs per production line (and which lines **starved**, never
completing a run), each station's stock with the best bid and ask on its book,
each watched item's traded price range, where every unit came from
(produced, imported, mined, hauled), and the income of the trader and the
prospector in credits an hour. `--seeds N` runs several systems and prints the
spread, which matters: income swings by more than ten times depending on
whether a system's refineries happen to want what its belts hold.

Four things it already caught, all fixed:

- a solar array completed a run every 0.4 s and buried a station in 43,000
  energy cells, so a line now stops when its outputs are piled past
  `production.stockCeiling` times the target (waste is vented instead, or a
  full bin would stop the floor);
- imports were supplying 21,000 units of ore against the miners' nothing, so
  `trade.importPerSecond` came down from 0.5 to 0.02 — a trickle, not a
  supplier (it is now `trade.importShare`, a share of the target: the same
  worth of anything, not the same units);
- stations were handed ship-part factories whose inputs no one in the system
  makes, so recipes above `production.maxLineInputValue` are not assigned, and
  refineries now prefer an ore the local belts hold
  (`production.localRefineryChance`);
- a prospector could dump the same ore on one station for ever at 20,000
  credits an hour, so a station stops buying a thing at `trade.buyCeiling`
  times its target, and mining slowed to the NPC rate (3 s a unit).

The model's shortcuts: a miner is a delivery every so often (its hold, its
mining rate and its time docked are the real config values, plus `--trip`
seconds of flying), the trader buys while the margin lasts and sells at the
next station, and the prospector mines a full hold and sells it where it pays
best. Nothing about prices, stock, production or imports is modelled: that is
the game's own code.

## 8. Fitting: what a ship carries

A ship is a **hull** with **fittings** in it. Both are items, so both are bought, built or looted
like anything else, and the whole of the above economy is what supplies them.

| What | File |
|------|------|
| The hulls that can be flown | `res/data/hulls.toml` -> `script/Shared/Definitions/HullDefs.lua` -> `Shared/Registries/Hulls.lua` |
| The parts that go in them | `res/data/modules.toml` -> `script/Shared/Definitions/FittingDefs.lua` -> `Shared/Registries/Fittings.lua` |
| Working a fit out and applying it | `script/Modules/Constructs/Systems/ShipFittingSystem.lua` |
| Modules that fire on a key | `script/Modules/Constructs/Systems/AbilitySystem.lua` |
| The ships the player owns, and their fits | `Modules/Constructs/Managers/PlayerFleet.lua` |
| The screen you refit on | `script/UI/HmGui/Views/Gameplay/Station.lua` (the Fitting tab: `StationTabs/Fitting.lua`) |

**A hull** is defined in **`res/data/hulls.toml`** and loaded by
`script/Shared/Definitions/HullDefs.lua` into `Shared/Registries/Hulls.lua`. Rather than copying
hull stats into Markdown, inspect `res/data/hulls.toml` directly for the live roster and balance
numbers. Each `[[hull]]` entry follows this schema:

- `id` — permanent integer ID (saved games record which hull each ship in the fleet flies; never
  change or reuse).
- `name`, `class`, `role`, `description` — display metadata and hull size class: `S`
  (frigate/corvette), `M` (cruiser/destroyer), `L` (battleship/freighter), or `C` (capital).
- `item` — exact name of the matching `Ship Hull` item in `res/data/items.toml` (validated at load).
- `moduleSlots`, `auxiliarySlots`, `keystoneSlots` — module slot counts (`auxiliarySlots` and
  `keystoneSlots` are optional).
- `cargoCapacity`, `bonuses`, `lanceFrame`, `planetFrame` — optional hold capacity override,
  hull-specific stat multipliers (e.g. `miningRate`, `scanRange`, `warpSpool`), and extractor frame
  flags.
- `scale`, `stats`, `capacitor` — visual scale, baseline combat stats (`maxHealth`, `maxShield`,
  `shieldRegen`, optional `armor`), and capacitor pool (`maxCharge`, `chargeRate`).
- `sockets` — mirrored weapon-mount pairs (each entry spawns a left/right pair), validated against
  `Enums.Weapon` (`pairId`, `zone`, `surfaceBand`, `mountSizeClass`, `mountRole`, `z`, `xFactor`).

**A fitting** is either a weapon, which goes in a mount of its own size class or larger, or a
module, which goes in a slot. A module either changes a stat or does something on command:

- *Passive*: Aegis Cell, Gravewrought Plating, Vault Pod, Wingbeat Thruster, Oracle's Eye, Ship
  Computer, CMT-20 Drive, Impeller, Tradewind Datalink. They add to a stat and then scale it, in
  that order, so two of a thing stack sensibly.
- *Active*: Last Light, Emberwake Burner, Shield Projector, Lodestar Scanner — on the action bar,
  each with its own cooldown. A module that cannot do anything (a full shield, an undamaged hull)
  refuses and costs no cooldown.
- *Tool*: the Mining Laser Mk I goes on a weapon **mount** (S or larger), because it is aimed, but it
  is never a gun: its mount is left out of the ship's weapon battery. On the action bar it toggles:
  it mines the rock targeted for mining (the overview's *Target for mining* on an asteroid), or the
  nearest in reach, in cycles (`tool.cycle` seconds, shortened by the `miningRate` stat), putting
  `tool.units` of ore in the hold at the end of each and starting the next on its own, until it is
  stopped, the rock is empty or out of reach, or the hold is full. Without one, a rock is just a
  rock. With no rock in reach, it cuts the surface of a moon the ship is down by: each moon holds
  one deposit (`Config.game.moons`), an icy moon water ice or a frozen gas, a rocky one an ore
  (`res/data/ores.toml` `[composition.moon_icy]`, `[composition.moon_rocky]`), which grows back
  slowly. The overview's *Mine* and *Target for mining* work on a moon too.

**The action bar** (bottom centre, keys 1-8, `Config.game.actionBar.slots`) holds what the ship
can do on command: tools on mounts and active modules. Each ship keeps its own arrangement; what is
newly fitted takes the first free slot, and with the cursor free (the overview open) a slot can be
clicked to use it or dragged onto another to swap them. A slot shows its key, what is in it, a bar
filling for the mining cycle or the cooldown, and the seconds left.

Two of them change what the player can *know* rather than what the ship can do:

- The **Tradewind Datalink** adds 2 to `marketReach`, the jumps out whose order books can still be
  read. The base is `Config.game.market.remoteJumps` (3), so one datalink sees 5 jumps and two see
  7; the Intel tab's heading follows it. This is the module-upgradeable market reach the order book
  was built for.
- The **Lodestar Scanner** is prospecting. A rock is "an unsurveyed rock" until the scanner reads it
  — the HUD will not name the ore, though you can still mine it blind — and the scanner reads at
  2.5x the laser's reach, so it finds rocks before you are in cutting range. A unit in the hold
  identifies the rock too: cut it and you have seen what comes out. What is read stays read for
  that rock.

**Refitting** happens docked, out of that station's hangar, for free: the Fitting tab
draws the ship from above with its mounts and slots around it, and lists along the bottom the parts
in the hangar that go in the chosen one. Selecting a part shows what it would change, before and
after, in the figures either side of the ship (`StationTabs/FitPreview.lua`, from
`ShipFittingSystem:computeStats` with the part in place); nothing moves until it is fitted. A part
fitted comes out of the hangar; a part removed goes back into it; Undo takes back the last swap.

**A fit belongs to its ship, not to the player.** The player owns a *fleet*
(`Modules/Constructs/Managers/PlayerFleet.lua`): each ship has an id, a hull, a name, its own guns
and modules, and the station it is parked at. Taking a different ship out gives you that ship's fit,
not the one you were flying with — so a Compact rigged for mining and a Compact rigged to fight are
two ships, and switching between them costs nothing but the walk across the hangar.

- **Commissioning**: a hull is a good until you fit it out. "Fit out and fly" spends the hull item
  from the hangar and makes a ship with *nothing* in it; the ship you were flying stays at that
  station, fitted as it is.
- **Flying another**: the Hangar tab lists your ships parked here, each with its hull and its fit.
  One button takes it; the one you arrived in stays behind.
- **Stripping**: one button per ship empties its mounts and slots into this station's hangar — the
  ship you are in, or any of yours parked here. A part the hangar has no room for stays on the ship
  rather than vanishing from both.
- **Breaking up**: an empty ship can be broken up, which puts the bare hull back as an item to
  sell. A ship with anything still in it refuses, and so does the one you are flying, so nothing is
  ever sold out from under its own modules.

Only the mounts with a gun in them shoot: a turret has to name a weapon it can resolve, so an empty
mount is left out of the ship's weapon battery and neither tracks nor fires. A ship with nothing
fitted flies unarmed.

## 9. Gaps and implementation order

Done: the item registry with permanent ids, the feedstock items, ore from each field's own
composition, rocks that know what they hold, station stock and prices, production with a crew of
NPC workers, rebalanced recipes, the player's hold, player mining, the docked station screen, a
hangar and rentable factory lines at every station, the deletion of Legacy's economy, fittings and
modules with abilities, data-driven flyable hulls loaded from `res/data/hulls.toml`, and full game
saving and loading (`script/Shared/Save/SaveGame.lua`, persisting player state, wallet, cargo,
fleet, factories, orders, market intel, stations, outposts, forces, and galaxy economy across its
versioned sections, with layout fingerprints enforced in CI by `tools/ci/save_schema.py` against
`script/Shared/Save/schema.lock`).

- [ ] **Biomass has no source.** The Hydrocarbon Refinery (and so plastics, and so chips) runs on
      imports alone. It wants a farm or a station recipe, or a mineable source.
- [ ] **NPC traders should haul goods**, not wait 6–12 s at a stop: buy where a thing is cheap,
      sell where it is dear, which is what would make prices differ between stations for a reason.
      `Jobs/Transport.lua` and `StationTradeSystem` already have the pieces.
- [ ] **Workers are only hands.** A worker shuttle's cargo is irrelevant, it is never paid, and a
      station does not hire. Pay, wages and a labour market would make the crew a real cost.
- [ ] **Prospecting stops at the rock.** A rock's ore is hidden until a Lodestar Scanner reads it,
      but a belt's *composition* is still public on the system map, so a prospector can tell which
      belt is worth sweeping without owning a scanner. Whether that is a feature or a hole is a
      design call; a surveyed-rock marker in the world would also help more than a HUD line.
- [ ] **Balance.** `Config.game.trade` and `Config.game.production` were set by eye: the target
      value, the spread, the import rate and `timeScale` decide whether trading is worth the flying.
