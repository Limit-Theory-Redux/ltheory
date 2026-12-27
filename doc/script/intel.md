# Intel: what the player learns, sold or followed

A lost ship's log and a fleet seen from the cockpit are worth something to someone. The player gathers
such pieces of intel as they fly, and at each station can sell them to its faction's data broker, or
keep them and follow the lead they hold. Nothing is written for it: every piece copies what the game
recorded or what is there.

Code: `script/Modules/Intel` (`IntelStore` the pieces, `IntelSources` where they come from,
`IntelBroker` prices, sales and leads, `IntelText` how they read, `IntelSystem` the events and the slow
clock), `script/Modules/Salvage/Managers/WreckLogs.lua`, `script/Shared/Definitions/IntelDefs.lua`
(every number below), `script/UI/HmGui/Views/Gameplay/Docked/IntelBrokerPanel.lua`.

## A piece

All intel is one kind of plain record (`IntelPiece`): what it is about (`what`: a loss, a fleet, a
battle, a station; whose, where, when), how it was learned (`how`: `box`, `log`, `sighting`), whether it
is encrypted (`locked`), and to whom it was sold. It holds names, never entities: the ships, factions and
wrecks of a system are other entities after a load or a return. `key` names what it is about for good,
so the same loss is one piece, and a black box takes the place of the log read before it.

The store keeps the `Kept` most worth keeping and forgets sightings that are old news. What was sold to
whom it keeps by key apart from the pieces, so a loss forgotten and learned again does not sell twice. It
is saved whole (`player.intel`, `Modules/Intel/Save.lua`).

## Where it comes from

| Source | When | Piece |
|---|---|---|
| A wreck's log | the player's ship reaches the wreck (`Examined`) or scans it in full (`Scanned`, [sensors](sensors.md)) | a loss, `log` |
| A black box | the player's first cut into the wreck (`Salvaged`) | the same loss, `box` |
| A fleet | `fleetMin` warships of a faction together, seen | a fleet, `sighting` |
| A battle | warships of two hostile factions together where ships were just attacked, seen | a battle, `sighting` |
| A station of an enemy's, or that turns the player away | the player surveys it (`Discovered`) | a station, `sighting` |

**Black boxes.** A share of the wrecks that have a log (`BoxChance`, drawn from the hull's design and the
loss: the ship's name and when it died) still hold their ship's black box; the salvage line names it. The
box of a faction's warship is encrypted and its log is locked in it (`WreckLogs.isLocked`, kept with the
log, so it stays locked when that faction can't be found any more); a ship of the player's own faction
locks none. Reaching the wreck tells nothing and gives no lead, a full scan says only that there is an
encrypted black box, and the box shows only whose ship it was. A broker decrypts it for a fee, a share of the hull's price; then
it reads like any other. The box is no item: goods of a kind are alike, and each box holds one log.

**Sightings.** `IntelSystem` looks every `tickS` at the warships within contact range of the player's
ship, the ones the map shows (`DiscoveryDefs.ContactRange`). The same fleet seen again within `renewS`
is the same piece, brought up to date. The player's own ships are no news, and a docked
ship sees none: news is not to be had by waiting in port.

A log from the history (`log.history`) is never locked, does not grow old and is rarer than any other. It
goes by its entry's number, so the same entry found in another wreck, or on another visit, is the same
piece. The other losses go by the ship's name and the time it was lost (`WreckLogs.keyOf`), which the
wrecks of a system left and entered again keep.

## What a broker pays

Each station of a faction has its broker; an independent one has none, and the player's own faction
buys nothing from them. The price is a product of facts:

- **Worth**: a share of the start prices of the hulls it tells of and of the cargo lost with them.
- **Care**: how much the buyer cares. Its own lost ship: fully. The ships of others: the more the worse
  the two stand (`FactionManager:relation`); its enemy as the killer counts for less than as the
  victim. What its own ships did or suffered in a battle, or where its own fleet is, it knows: no sale.
- **Freshness**: the worth halves every `HalfLifeS`, minutes for a fleet, hours for a station.
- **Rarity**: a black box over a log read in passing, each sale to another faction less of a secret,
  and an encrypted box half, except to the faction whose code it is.

A piece sells once to a faction, and the credits come out of the station's account
(`AccountManager:payUpTo`): a station that cannot pay does not buy.

## Selling or following

A loss whose wreck is still in the system, with a buyer for its cargo or its killer to hunt, can be
followed: TRACK takes up the wreck's lead (`WreckMissions`, [missions](missions.md)) and tracks it. The
piece and the lead go by the same key, so they find each other again after the player has left the system
and come back. Once a piece is sold, its lead is the buyer's: it closes, and neither the piece nor the
wreck gives it again.

## Tests

`Player/IntelTradeTest`: a locked log and an open one scanned, a black box salvaged, decrypted and sold (the station pays, once), a hauler's
log kept, followed, saved, loaded and sold, a fleet and a battle sighted, a sighting that ages.
`LTHEORY_INTEL_SHOTS=<dir>` saves the broker's screen before and after the sale and empty.

## Not now

Buyers acting on what they bought (a salvager sent to the wreck, a patrol to the fleet); AI captains
selling what they see; intel for the player to buy, which could bring the map of a system they have left
up to date (`SystemMemory`); a black market, and laws on whose secrets may be sold.
