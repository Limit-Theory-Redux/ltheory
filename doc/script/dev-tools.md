# The developer tools

With *Settings > Interface > Developer tools* on (or `LTR_DEV_TOOLS=1`), the pause menu has a Debug screen. It
puts what a test needs into the running game: ships, stations, goods, money. The game stays paused while it is
open. Its lower edge says what was done last, or why it wasn't.

| Tab | What it does | Code (`script/Shared/Tools`) |
|---|---|---|
| Travel and render | Teleports, jumps and gate chains; renderer statistics, shaders, the system built again | `DevTools` |
| Ships | Any ship type, one, five or twenty of them, for any side | `DevSpawner`, `DevRealms` |
| Things | Stations, ore fields, wrecks, lost cargo | `DevThings` |
| Me and my target | No damage, repair, credits, goods, a realm's trust; what is done to the target | `DevCheats` |
| World | Everything in the system on the map | `DevCheats` |

The screen is a page of the [menus](menus.md): `Views/Gameplay/Debug.lua` with its rows in `DebugRows.lua`.

## No second way to make anything

The tools call what the game calls. A ship is made by `SpawnerSystem:spawnAgent`, a station by `spawnStation`,
an ore field by `spawnOreField`, a wreck by `WreckSystem:wreck`. So a test ship behaves as a real one does,
and a new type in `ShipKindDefs` or `StationEconomyDefs` is in the lists by itself.

## Whose a ship is

- **Mine:** the player's own, free. It is in the fleet and on the map, is saved, and holds where it appears
  until it gets an order. *Spawn and fly it* also puts the player aboard, in open space.
- **A friendly realm's:** of the realm here that trusts the player most and doesn't attack them. Without one,
  a realm the history knows comes to visit.
- **A neutral captain's:** an independent that looks for work.
- **A pirate's:** a marauder. It raids traders and fights the player's fleet, but leaves the ship the player
  flies alone until it is shot at. That is the game's own rule ([law](law.md)).
- **An enemy realm's:** it goes for the ship the player flies at once, as a hunter does
  (`HunterSystem:spawnHunter`). Its realm wants the player by the law's own books (`LawSystem:commit`), with a
  bounty too small to send hunters. A realm that is an enemy already is taken first, then one from elsewhere,
  so that the stations here stay open. The bounty is paid off as any other, or ended in *Me and my target*.

## Where they appear

`DevSpawner.placesBy` puts things on a flat disc beside the player's ship or ahead of it. Each keeps its own
radius of free space, and all stay clear of every body in the system. When a side of the ship has no room for
all, the next is tried. When none has, fewer are made and the lower edge says so.

Each ship's hull is made first, over frames, also while the game is paused, so many large ones take a while.
Each gets a design of its own, unless *Different designs* is off.

## Testing

`Player/DebugSpawnTest` makes every ship type as the player's own and checks that it takes an order and is
there after a save and a load. It also checks twenty battleships for touching, an enemy that attacks, the
other sides, changing ships in open space, and the other tabs. `LTHEORY_DEBUG_SHOTS=<folder>` saves a picture
of each tab.
