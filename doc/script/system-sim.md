# Fast system simulation

`Shared/Sim/SystemSim` runs a star system's economy without the game: no entities, no flight, no
frames. It steps from one event to the next (a ship arrives, a line ends its cycle, a station thinks
again), so an hour of a system takes a fraction of a second and days of it a few seconds. It stands
between the game, which knows every metre, and the history ([history.md](history.md)), which knows a
system as a few numbers a year.

```lua
local sim = SystemSim(SystemSim.specOf(layout, seed)) -- an EconomyPlanner's layout
sim:run(24 * 3600)
sim:summary() -- trips, mined, credits, ships, the lines' running time
sim:fills()   -- how well stocked it is with each of the history's goods
```

## What is the same as in the game

- the stations, their lines, starting stock and credits, from the same plan (`EconomyPlanner`);
- what stations bid, ask and pay for supply: `Shared/Economy/MarketRules`, the code the game runs;
- taxes, harbour and berth fees, fuel-free flight, mining yields and ships' holds;
- the money circuit: stations, faction treasuries, ships their crews own, fighters' upkeep, ships
  bought from the work left undone, what stations pay their faction and what a faction keeps back for its
  working ships ([the money circle](economy.md#the-money-circle)). Every credit is accounted for.

## What is simpler

- **Flight is a time.** A leg takes a mean time by whether it stays near a planet, goes between
  planets or to an ore field (`legS`, `nearShare`, `fieldLegS`), measured from recorded games.
- **Losses are a rate** (`lossPerHour`), none unless asked for. There are no fights, raids or
  escorts, so it can't say how a war goes.
- **Left out:** security contracts and bounties, the pirates' own trade, the premium lawless space puts on
  prices and delivery fees ([law](law.md#the-price-of-risk-l9)), and wages and provisions (both off in the
  game by default).

## How far to trust it

Set side by side with recordings of the game's economy, an hour from the same plan comes out alike:
hauls, ore sold, credits of stations and the time lines run all lie within the spread between the
recordings or next to it. Ore dug is on the low side, and it keeps somewhat more haulers. Over a day
it stays level where an older recording saw stations grow richer; that recording was made with other
prices, so the long run is less certain than the hour.

Use it to compare one setup with another (a missing ore, a lost refinery, more haulers), not to
forecast a single number. To check it against the game as it is now, run `Testbeds/EconomySim` with
`LTHEORY_ECONOMY_FAST=1`, which logs both next to each other. `Economy/SystemSimTest` holds its
accounts, its repeatability and what shortages and losses do.
