# Trade convoys

Factions send guarded convoys through the gates to trade with the systems next door. The `Convoys`
module (`script/Modules/Convoys`) runs them; their numbers are in `Config/Economy/ConvoyConfig.lua`.

A convoy is made of what there is already: its ships are the faction's own, their captains fly on direct
orders (`AgentCommands`, [player](player.md)), its cargo is bought and sold on the markets, its escorts
are Escort projects ([projects](projects.md)) and its raiders are the marauders of the system. The player
can take an escort contract, fly along and trade at either end, or hold it up like any other ship.

## One convoy

`ConvoySystem` keeps a `Convoy` a convoy: plain data, saved as it is. In the player's system its ships are
in the scene, each with a `ConvoyMember` (which convoy, `cargo`, `guard` or `raider`, and its place in the
line). Elsewhere they are records in the convoy (`ConvoyShips.take` and `put`): kind, name, design, hull
and cargo.

| Stage | Where | What happens |
|---|---|---|
| `load` | scene | each cargo ship docks at one station and buys its share of the plan |
| `gather` | scene | they meet off the first ship's station |
| `outbound` | scene | they fly to the gate in a column, each guard with a cargo ship, and close up there |
| `crossing` | scene | the escorts are paid, then the ships go through one by one, the leading one last |
| `transit` | record | a jump's time (`jumpS`) |
| `trading` | record | it sells into the system's stock and loads for the way home (`tradeS`) |
| `inbound` | scene | out of the gate and to the stations |
| `unload` | scene | each cargo ship sells what it brought, at up to `maxStops` stations |

A convoy from the player's system goes through them from `load` and ends when it has unloaded at home. A
neighbour's starts as a record in `transit`, sells here, loads here, and ends at its home as a record. A
stage that takes too long goes on with the ships that are ready.

It steps every `tickS`, so a convoy costs nothing in the frames between, and it asks nothing of the ships
that needs the camera: they fly, dock and trade as others do when they are [dormant](presence.md).

## When one sets off

One at a time is due: `firstS` after the player comes into a system, then between `calmEveryS` and
`lawlessEveryS` after the last, sooner the more dangerous its way was. Any faction here that isn't a pirate
realm may send one to any neighbour whose gate works and whose holder it is not at war with, and any
neighbour's holder may send one here. They are looked at one at a time, at random, until one has a cargo
worth `minValue`.

**Danger**, 0 to 1, is the lawlessness of the worse end (`CivOrderProcess.lawlessness`) and what the threat
board sees between its station and the gate (`ThreatSystem:dangerAlong`). It sets how many cargo ships go,
how many guards fly with them, how many escorts are wanted and what they are paid, and how soon the next
one follows: a dangerous route has larger, better guarded convoys, and more of them.

A faction sends ships that have nothing else to do, never the player's or its war fleet's, and keeps some at home
(`keepHome`, `keepFighters`). With too few free, none goes.

## What it carries

`ConvoyMarkets` tells what is for sale and what is wanted at both ends in the same form, and `plan` picks
what earns the most for its mass, within the holds and the purse:

- **A live system**: its stations' asks and bids.
- **Any other system**: the history's market ([history](history.md#the-market)). Each of its goods stands
  for the items in `TradeGoodDefs`, one unit of it for `unitLot` times its base price in goods. A trade
  moves the system's stock, its price and its credits, so a convoy brings and takes what is there and no
  more: it buys until the price has risen by `drift` and sells until it has fallen by it.

The **purse** is a share of the sender's credits. In the scene it stays in the faction's account; at the
gate it goes along, and it comes back with the convoy. What a neighbour's convoy trades with comes from its
home system's credits and goes back to them.

## Escorts

A convoy hires at least `hireLeast` escorts, at most one a cargo ship, for each leg in the player's system. The pay
is `hireShare` of the cargo's value, up to twice that with danger, within `hirePay`. Any captain that may
take it can; the player needs the standing any escort work asks for ([law](law.md)), and is told of it only
with that. The escort is served when the convoy has closed up at its gate, or at the stations
when it came in: `ConvoyMember.underWay` and `arrived` answer `EconomyAgentSystem:escortable` and
`wardArrived` for its ships. A convoy that breaks up on the way pays nobody.

## Raiders

As a convoy worth `raidValue` sets off for the gate, or comes out of it, `ConvoyRaiders` looks for free
armed ships of marauders hostile to it: with at least `raidersLeast`, and as many as it has guards, they
gather `ambushM` in front of the gate. When it is within `strikeM` they attack its guards. Once no guard
is left they are let go, and hold its cargo ships up by the ordinary raid rules ([factions](factions.md)). They are
let go too when the convoy is through: its leading ship waits at the gate for the others, up to
`closeUpMostS`, and its guards fight them off meanwhile. Any other raider, and the player, finds it as it finds any ship.

Ships lost are lost: the next cargo ship leads, and a convoy without any is over. Its guards go back to
their own work. A ship that gives up ([surrender](surrender.md)), a guard or a raider too, is out of the
convoy from then on, whether it is taken over or let go; an escort hired for it is not paid.

## When the player leaves

The convoys in the system go on as records (`ConvoySystem:leave`): one that was loading or selling trades
with the history's market from then on, one on its way to a gate is in transit. One at the gate the player
goes through, or just gone through it, comes out behind the player after `followS`. A convoy that is
trading in a system when the player comes in is by its stations there.

A record that can't go on ends (`ConvoySystem:endFar`): its credits go to its home system, and the log
names what it had left to sell.

## Tests

- `Economy/ConvoyTest`: goods, trades with the history's market, the plan and its shares, a convoy's record
  out and home with no goods or credits made or lost, its section of a save, and how long an escort's job lasts.
- `Economy/ConvoySceneTest`: a convoy in a Galaxy game, out and home, with the player as its escort,
  raiders, a save and a load on the way, a neighbour's convoy whose leading ship gives up, and the player
  leaving.
