# Items, Ore, Trade and Production

The item list of the game, as it exists in the code today, in one place: what an item is, every
item that is defined, which of them can be mined, which can be traded, and the production chains
that turn one into another. It is meant to be edited: the tables are the design surface, and the
Status sections say how much of each is actually wired up.

Status summary (2026-11): it all runs. 70 items with permanent ids; every belt and ring has a
composition and mining reads it; a rock knows what it holds; stations hold stock, price it by how
short they are, run the production chains against it, and trade with the player on a docked screen;
every station has an order book where prices are whatever
someone will pay, and the player can take the best order or place one of their own; the player has
a hold, a mining laser, credits, a hangar at every station and lines they can rent there; NPC
workers are the hands the factory floors run on. Legacy's economy is deleted. Since 0.2.0 the
equipment is no longer decoration: weapons go in a hull's mounts, modules in its slots, some of
them fire on a key, and a hull itself is a thing you buy and switch into at a station (section 8).
What is missing is listed in the last section — chiefly NPC traders that actually haul, and
saving.

## 1. Where it lives

**The game's data is in `res/data/`**, as TOML files a person can edit and any tool can read:

| File | What it holds |
|------|---------------|
| `res/data/items.toml` | every item: id, name, group, mass, base price |
| `res/data/recipes.toml` | every recipe: id, class, duration, inputs and outputs by item name |
| `res/data/modules.toml` | every weapon and module: the item it is, its slot and size, its effects and ability |
| `res/data/ores.toml` | what the asteroids hold: the compositions the rulesets give their belts and rings, and the fallback |
| `res/data/loot.toml` | what a destroyed ship leaves, by its role: salvage, goods, modules, each with a chance and a range |

Each file's header explains its fields. The loaders (`script/Shared/Definitions/ItemDefs.lua`,
`ProductionDefs.lua`, `FittingDefs.lua`, `script/Shared/Data/OreData.lua`) check every entry when the
game starts, and a mistake stops it with the file, the line and what is wrong:

    res/data/recipes.toml:140: recipe 10 (Iron Refinery): inputs, entry 2 names no item 'Iron Or' (names are as in items.toml)

Unknown fields are refused too, so a misspelt key is not silently ignored. For balancing:

    luajit tools/data-check.lua                 # check the files against each other
    luajit tools/data-check.lua --csv recipes   # a spreadsheet: costs, values, margins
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

To add an item, recipe or module: add a block to the file with the next free id (each file ends
by saying which, and `data-check` prints them), name things as `items.toml` does, and run
`data-check`. The hulls are still Lua (`Shared/Definitions/HullDefs.lua`): their weapon sockets
are geometry, not balance.

| What | File |
|------|------|
| Item type (`mass`, `startEquilibriumPrice`) | `script/Shared/Types/ItemDefinition.lua` |
| Item group type | `script/Shared/Types/ItemGroup.lua` |
| Item registry (`Items.RawMaterials.Siderite`, `Items:getDefinition(id)`) | `script/Shared/Registries/Items.lua` |
| **The item list** | `res/data/items.toml`, loaded by `script/Shared/Definitions/ItemDefs.lua` |
| Asteroid/ring composition (which ore a rock holds) | `res/data/ores.toml`, named by `script/Config/Gen/Rulesets/*.lua` (`composition`) |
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
| **The hulls and the fittings** | `script/Shared/Definitions/HullDefs.lua`; `res/data/modules.toml` loaded by `FittingDefs.lua` (section 8) |
| Mining and trade tuning | `Config.game.mining`, `Config.game.trade`, `Config.game.production`, `Config.game.factory`, `Config.game.cargo`, `Config.game.fitting` |

### Item definition

```toml
[[item]]
id = 6
name = "Siderite"
group = "Raw Materials"
mass = 6
price = 30
```

- **`id` is written by hand and is permanent.** It is the only part of an item that may end up in
  saved data, so it is never changed and never reused: a new item takes the next free number (the
  last line of `items.toml` says which), and a removed item leaves its number unused. The registry
  asserts that every item has an id and that no two share one, so a mistake fails at load instead of
  quietly turning someone's cargo into something else. Ids 1–51 are the numbers the old
  registration-order scheme had given out, so nothing shifted when they were written down.
- **Two names.** `name` is the lookup key with the spaces taken out (`Items.RawMaterials.Siderite`,
  `def.name == "Siderite"`); `displayName` is the name as written (`"Siderite"`) and is what the UI
  and the logs show. Rewording an item is therefore free — only the id matters.
- `Items:getByName(name)` finds an item by either spelling (`"Siderite"` or `"Siderite"`), which is
  how config and save data should name one.
- `startEquilibriumPrice` is the market's starting equilibrium price. Items without one
  (only `Credit`) are not priced.

## 2. The item list

Price is `startEquilibriumPrice`.

### Virtual

| Item | Mass | Price |
|------|------|-------|
| Credit | 0 | — |

### Data

| Item | Mass | Price |
|------|------|-------|
| Volatile Circuit | 1 | 50 |
| Encrypted Field Array | 1 | 75 |
| Quantum Entangler | 3 | 430 |

### Raw Materials (mined)

| Item | Mass | Price |
|------|------|-------|
| Desoxene | 4 | 20 |
| Siderite | 6 | 30 |
| Pyrite | 7 | 35 |
| Bauxite | 4 | 25 |
| Beronite | 4 | 40 |
| Moralite | 7 | 100 |
| Chondrite | 6 | 28 |

### Refined Materials

| Item | Mass | Price |
|------|------|-------|
| Iron | 5 | 50 |
| Copper | 5 | 70 |
| Aluminium | 3 | 55 |
| Silver | 5 | 150 |
| Gold | 6 | 200 |
| Platinum | 8 | 250 |
| Steel | 7 | 150 |
| Micronite | 5 | 165 |
| Glassiron | 11 | 250 |
| Polymer Composite | 3 | 70 |
| Thorium | 9 | 300 |
| Silicon | 2 | 55 |
| Carbon | 2 | 60 |
| Beryllium | 2 | 65 |
| Lithium | 1 | 70 |
| Boron | 2 | 50 |
| Hydrocarbons | 6 | 55 |

### Gases

| Item | Mass | Price |
|------|------|-------|
| Hydrogen | 1 | 25 |
| Helium | 1 | 10 |
| Nitrogen | 1 | 12 |
| Oxygen | 1 | 30 |

### Consumables

| Item | Mass | Price |
|------|------|-------|
| Biomass | 4 | 60 |
| Ice | 5 | 20 |
| Water | 4 | 25 |

### Equipment (ship modules)

| Item | Mass | Price |
|------|------|-------|
| Cogitator Core | 110 | 2600 |
| Oracle's Eye | 80 | 2500 |
| CMT-20 Drive | 600 | 7200 |
| Riftwing Impeller | 1500 | 4000 |
| Ember Repeater | 100 | 2800 |
| Starbolt Turret | 120 | 3600 |
| Hornet Launcher | 90 | 3200 |
| Ember Battery | 1000 | 3000 |
| Sunspear Array | 1200 | 14000 |
| Thunderhead Cannon | 2500 | 9000 |
| Hornet Battery | 800 | 2500 |
| Aegis Cell | 120 | 1500 |
| Drakescale Plating | 400 | 900 |
| Vault Pod | 250 | 1100 |
| Wingbeat Thruster | 150 | 1400 |
| Ward Surge | 90 | 1800 |
| Wyrmfire Burner | 180 | 2200 |
| Shield Projector | 200 | 2600 |
| Mining Laser Mk I | 160 | 1700 |
| Lodestar Scanner | 70 | 2000 |
| Tradewind Datalink | 60 | 3400 |

Every one of these is a *fitting* as well as a good: see section 8. The weapon prices follow the
mount size classes — a medium turret costs a few thousand, an L or XL bay weapon a multiple of
that — so a hull with heavy mounts is worth flying to.

### Constructs (hulls and stations)

| Item | Mass | Price |
|------|------|-------|
| Imp Hull | 15000 | 24000 |
| Harpy Hull | 32000 | 30000 |
| Griffin Hull | 75000 | 70000 |
| Manticore Hull | 102500 | 100000 |
| Hydra Hull | 237250 | 200000 |
| Leviathan Hull | 518000 | 500000 |
| Starbase Fabricator | 1550000 | 1000000 |
| Refinery Outpost Kit | 2000 | 450000 |
| Manufacturing Outpost Kit | 2000 | 650000 |

The first four hulls are flyable (`Shared/Definitions/HullDefs.lua`): buy one, and a station's
shipyard will put you in it. Large and Very Large are still goods only. The two kits (Drydock
recipes 48 and 49) and the Small Space Station deploy the player's own outposts (section 6).

### Waste

| Item | Mass | Price |
|------|------|-------|
| Waste | 1 | 5 |
| Radioactive Waste | 10 | 30 |
| Anodised Sludge | 9 | 15 |

### Miscellaneous

| Item | Mass | Price |
|------|------|-------|
| Energy Cell | 1 | 20 |
| Radioactive Isotopes | 13 | 600 |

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
Silicate 0.45 / Iron 0.35 / Carboniferous 0.1 / Aluminium 0.1.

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

A miner's hold carries the ore's id and display name (`npc.cargo.itemId`, `npc.cargo.item`), but
selling still only logs a line (`Jobs/Mining.lua`, `SellCargo`) because stations hold no stock. The
player cannot mine at all.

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
| People, ships, builders | `Managers/Demand.lua`: each station's people use water, air, food, power, plastics and metal goods (aluminium, iron, copper, steel) and grow or leave with supply; NPC ships draw fuel and spares when they dock and wear out fittings; the system now and then expands a station out of a bill of materials |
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

Classes: **Powerplant** (Legacy's P0), **Refinery** (P1), **Factory** (P2), **Drydock** (P3),
**Misc** (P4). "Energy" in the inputs is the **Energy Cell** item.

| Class | Recipe | Inputs | Outputs | Seconds |
|-------|--------|--------|---------|---------|
| Powerplant | Solar Energy Array | -- | Energy Cell x10 | 8 |
| Powerplant | Nuclear Reactor | Radioactive Isotopes x6 | Energy Cell x240, Radioactive Waste x8 | 20 |
| Powerplant | Fusion Reactor | Water x572 | Energy Cell x1000, Radioactive Waste x1 | 40 |
| Powerplant | Waste Recycler | Waste x14 | Energy Cell x5 | 4 |
| Refinery | Water Melter | Energy Cell x3, Ice x15 | Water x20 | 6 |
| Refinery | Silicon Refinery | Energy Cell x1, Desoxene x2 | Silicon x1, Waste x6 | 12 |
| Refinery | Carbon Refinery | Energy Cell x1, Chondrite x1 | Carbon x1, Waste x3 | 13 |
| Refinery | Beryllium Refinery | Energy Cell x1, Beronite x1 | Beryllium x1, Waste x7 | 22 |
| Refinery | Aluminium Refinery | Energy Cell x1, Bauxite x1 | Aluminium x1, Waste x5 | 15 |
| Refinery | Iron Refinery | Energy Cell x1, Siderite x1 | Iron x1, Waste x4 | 14 |
| Refinery | Copper Refinery | Energy Cell x2, Pyrite x3 | Copper x2, Anodised Sludge x1, Waste x7 | 16 |
| Refinery | Thorium Refinery | Energy Cell x2, Moralite x2 | Thorium x1, Radioactive Waste x2, Waste x5 | 20 |
| Refinery | Hydrocarbon Refinery | Energy Cell x1, Biomass x1 | Hydrocarbons x1, Waste x15 | 14 |
| Factory | Water Electrolyser | Energy Cell x1, Water x1 | Hydrogen x2, Oxygen x1 | 5 |
| Factory | Steel Foundry | Energy Cell x1, Iron x1, Carbon x1 | Steel x1, Waste x4 | 13 |
| Factory | Silver Recovery Plant | Energy Cell x4, Anodised Sludge x3 | Silver x1, Waste x6 | 18 |
| Factory | Gold Recovery Plant | Energy Cell x5, Anodised Sludge x4 | Gold x1, Waste x7 | 21 |
| Factory | Platinum Recovery Plant | Energy Cell x7, Anodised Sludge x5 | Platinum x1, Waste x9 | 25 |
| Factory | Isotope Factory | Energy Cell x1, Thorium x2 | Radioactive Isotopes x1, Radioactive Waste x7, Waste x3 | 11 |
| Factory | Plastics Factory | Energy Cell x1, Hydrocarbons x1 | Polymer Composite x1, Waste x8 | 9 |
| Factory | Quantum Entangler Factory | Energy Cell x1, Polymer Composite x1, Gold x1, Silicon x1 | Quantum Entangler x1, Waste x2 | 11 |
| Factory | Micronite Factory | Energy Cell x1, Silicon x1, Aluminium x1 | Micronite x1, Waste x3 | 13 |
| Factory | Glassiron Factory | Energy Cell x2, Silicon x1, Iron x1, Beryllium x1 | Glassiron x1, Waste x3 | 17 |
| Factory | Oracle's Eye Factory | Energy Cell x2, Glassiron x3, Micronite x2, Steel x2, Quantum Entangler x2 | Oracle's Eye x1, Waste x55 | 450 |
| Factory | Cogitator Core Factory | Energy Cell x2, Glassiron x2, Micronite x2, Steel x2, Silicon x2, Quantum Entangler x2 | Cogitator Core x1, Waste x70 | 360 |
| Factory | CMT-20 Drive Factory | Energy Cell x2, Glassiron x12, Micronite x2, Steel x2, Quantum Entangler x2, Thorium x2 | CMT-20 Drive x1, Waste x55 | 900 |
| Factory | Ember Repeater Weapon Factory | Energy Cell x2, Glassiron x3, Micronite x2, Steel x2, Quantum Entangler x2 | Ember Repeater x1, Waste x40 | 790 |
| Drydock | Imp Hull Drydock | Energy Cell x4, Glassiron x21, Micronite x3, Steel x5, Gold x1, Platinum x1, Quantum Entangler x1, Thorium x1, Oracle's Eye x1, Cogitator Core x1, CMT-20 Drive x1 | Imp Hull x1, Waste x725 | 1800 |
| Drydock | Space Station Fabricator | Energy Cell x716, Glassiron x2046, Micronite x369, Steel x809, Gold x116, Platinum x19, Quantum Entangler x18, Oracle's Eye x1, Cogitator Core x1, Thorium x1 | Starbase Fabricator x1, Waste x9750 | 14400 |

Only one weapon (Ember Repeater), one engine (Thruster) and one hull (Solo) have a recipe; the rest of
the Equipment and Constructs items are sold but not buildable. Legacy's "Piracy" recipe (energy in,
credits out) was not ported: pirates earn by raiding.

### Feedstock items

The chain needs five items between the ores and the built goods that the registry did not have at
first: **Silicon**, **Carbon**, **Chondrite** (carbonaceous chondrite), **Beryllium** and
**Hydrocarbons**; **Lithium** and **Boron** came along with them as Legacy fillers. All seven are in
the tables above now (ids 52–58), with Legacy's masses and energy densities. Legacy's "Petroleum"
is this registry's **Hydrocarbons**: it is biomass cracked into fuel and plastics feedstock, and the
name says so.

Legacy tiered its items T0–T8 (energy, information, raw inanimate, raw animate, processed
elemental, processed constructed, ship component, ship hull, station), which the registry's groups
mostly mirror. Those Legacy files are gone now; the recipes above are the port.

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
  Outpost** any Factory or Drydock recipe, four lines each, with no fee and no crew to share; a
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

Two salvage items are recycled at a refinery into basic materials:

| Recipe | In | Out |
|--------|----|-----|
| Scrap Recycler (53) | Hull Scrap x20, Energy Cell x5 | Iron x5, Aluminium x3, Copper x1, Waste x4 |
| Electronics Recycler (54) | Salvaged Electronics x6, Energy Cell x5 | Copper x4, Silicon x3, Gold x1, Waste x2 |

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
  **Familiar Core**; a drydock puts the core, more iridium, steel, a pulse turret and a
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
| The hulls that can be flown | `script/Shared/Definitions/HullDefs.lua` -> `Shared/Registries/Hulls.lua` |
| The parts that go in them | `res/data/modules.toml` -> `Shared/Definitions/FittingDefs.lua` -> `Shared/Registries/Fittings.lua` |
| Working a fit out and applying it | `script/Modules/Constructs/Systems/ShipFittingSystem.lua` |
| Modules that fire on a key | `script/Modules/Constructs/Systems/AbilitySystem.lua` |
| The ships the player owns, and their fits | `Modules/Constructs/Managers/PlayerFleet.lua` |
| The screen you refit on | `script/UI/HmGui/Views/Gameplay/Station.lua` (the Refit tab) |

**A hull** decides three things: its weapon mounts (how many, and what size class each takes), how
many module slots it has, and the hull and shield it starts from.

| Hull | Mounts | Slots | Hull | Shield | Price |
|------|--------|-------|------|--------|-------|
| Imp | 2xM | 3 | 420 | 80 | 24000 |
| Harpy | 2xM 2xS | 4 | 700 | 160 | 30000 |
| Griffin | 2xL 2xS | 5 | 1200 | 300 | 70000 |
| Manticore | 2xL 2xM | 6 | 2200 | 600 | 100000 |
| Hydra | 4xL | 7 | 4200 | 1100 | 200000 |
| Leviathan | 2xXL 2xL | 8 | 9500 | 2600 | 500000 |

**A fitting** is either a weapon, which goes in a mount of its own size class or larger, or a
module, which goes in a slot. A module either changes a stat or does something on command:

- *Passive*: Aegis Cell, Drakescale Plating, Vault Pod, Wingbeat Thruster, Oracle's Eye, Ship
  Computer, CMT-20 Drive, Impeller, Tradewind Datalink. They add to a stat and then scale it, in
  that order, so two of a thing stack sensibly.
- *Active*: Ward Surge, Wyrmfire Burner, Shield Projector, Lodestar Scanner — on the action bar,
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

**Refitting** happens docked, out of that station's hangar, for free: the Refit tab lists the mounts
and slots, and what in the hangar will go in them. A part fitted comes out of the hangar; a part
removed goes back into it.

**A fit belongs to its ship, not to the player.** The player owns a *fleet*
(`Modules/Constructs/Managers/PlayerFleet.lua`): each ship has an id, a hull, a name, its own guns
and modules, and the station it is parked at. Taking a different ship out gives you that ship's fit,
not the one you were flying with — so a Compact rigged for mining and a Compact rigged to fight are
two ships, and switching between them costs nothing but the walk across the hangar.

- **Commissioning**: a hull is a good until you fit it out. "Fit out and fly" spends the hull item
  from the hangar and makes a ship with *nothing* in it; the ship you were flying stays at that
  station, fitted as it is.
- **Flying another**: the refit screen lists your ships parked here, each with its hull and its fit.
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
hangar and rentable factory lines at every station, the deletion of Legacy's economy, and
(0.2.0) fittings, modules with abilities and buyable hulls — every part has a recipe, so the
whole catalogue can be bought or built.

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
- [ ] **Saving.** The hold, the wallet, every station's stock and every production line's progress
      are the state a saved game needs (see item ids, section 1).
- [ ] **Balance.** `Config.game.trade` and `Config.game.production` were set by eye: the target
      value, the spread, the import rate and `timeScale` decide whether trading is worth the flying.
