# The developer tools

With *Settings > Interface > Developer tools* on (or `LTR_DEV_TOOLS=1`), the pause menu has a Debug screen. It
puts what a test needs into the running game: ships, stations, goods, money, fights. The game stays paused while
it is open. Its lower edge says what was done last, or why it wasn't.

| Tab | What it does | Code (`script/Shared/Tools`) |
|---|---|---|
| Travel | Teleports, a jump to any system by name or to the nearest with a war, a black hole and so on, gate chains | `DevTools`, `DevWorld` |
| Ships | Any ship type, one, five or twenty of them, for any side | `DevSpawner`, `DevRealms` |
| Things | Stations, ore fields, wrecks, lost cargo | `DevThings` |
| Build and economy | Finishes what is being built, hulls for ships on order, a station's stock and credits | `DevBuild` |
| Events | Raids, a battle, a patrol, bounty hunters, every kind of signal, storms, the mission's next step | `DevEvents` |
| Me and my target | No damage, full charge, credits, goods, a realm's trust; what the target does and whose it is | `DevCheats`, `DevOrders` |
| World | The game's speed, the maps, a new system | `DevSwitches`, `DevCheats`, `DevWorld` |
| Display | Performance panel, renderer statistics, outlines, and what is drawn | `DevSwitches` |
| Files | Seed and place to copy, folders, a screenshot, scripts, memory | `DevWorld` |

The screen is a page of the [menus](menus.md): `Views/Gameplay/Debug.lua` with its rows in `DebugRows.lua`.

## No second way to make anything

The tools call what the game calls. A ship is made by `SpawnerSystem:spawnAgent`, a station by `spawnStation`,
an ore field by `spawnOreField`, a wreck by `WreckSystem:wreck`. So a test ship behaves as a real one does,
and a new type in `ShipKindDefs` or `StationEconomyDefs` is in the lists by itself.

The same holds for what the *Events* tab starts. A raid, a patrol and a battle are ships with the orders any commander
gives (`AgentCommands:issue`), in the mix the game itself sends: a war wing (`WarFleetDefs.compose`) for a battle and
for a raid on a station, a realm's patrol (`SpawnerSystem:patrolOf`), fighters for pirates. Pirates raid only ships,
so a raid on a station is another realm's. Bounty hunters come from the realm's own books, with their waits cut short.
A signal is made by `SignalSystem:make`, a storm by `WeatherSystem:formStorm`. A building site is finished by
`ConstructionSites.finish`, with all its goods. A ship made the player's changes hands as a captured one does
(`SurrenderSystem:handShip`).

## Teleports

A teleport puts the ship the player flies next to a thing, at a place or in front of a gate, at rest. Next to a star it
arrives outside the heat, as far off as the autopilot keeps. The map's right-click menu has the same for whatever is
under the cursor (its rows begin with *Dev:*).

What flew or held the ship ends first (`letGo` in `DevTools`): a docking, whose port is free again, the autopilot's
flight, a course or journey plotted, and the travel drive's run. So the ship stays where it is put, and the player has
the controls. While a jump or a load is under way nothing is moved: the menu's lower edge says why, and the map's rows
are greyed.

## Switches

A switch shows whether it is on. None is written to the player's settings or a save: `DevSwitches.reset` puts
everything back when the game ends, also when another one is loaded. The effects under *Display* change the
renderer's settings of this run (`RenderCoreSystem.settings`), the ones that `LTHEORY_NO_*` turns off at the start.

*No damage to me* and *Weapons and drive always charged* also show as a sign in flight, above the build number, so
that nobody forgets they are on (`DevSwitches.Signs`). No damage is one check where every hit starts
(`DamageChain.spares`), so it covers shield, armor, hull and modules, and goes with the player to another ship.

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

`DevSpawner.placesBy` puts things on a flat disc beside the player's ship or ahead of it. Each keeps its own radius of
free space, and all stay clear of every body in the system. When a side of the ship has no room for all, the next is
tried, and then all sides again further out. When none has, fewer are made and the lower edge says so; with no place
at all it names what is in the way. The log has the number of tries. Signals also keep clear of each other.

Each ship's hull is made first, over frames, also while the game is paused, so many large ones take a while.
Each gets a design of its own, unless *Different designs* is off.

## Testing

`Player/DebugSpawnTest` makes every ship type as the player's own and checks that it takes an order and is
there after a save and a load. It also checks twenty battleships for touching, an enemy that attacks, the
other sides, changing ships in open space, things and cheats.

`Player/DebugToolsTest` finishes a building site, starts every event, gives the target its orders, sets every
switch and puts them back, and jumps to a system by name.

`Player/DebugTravelTest` teleports the ship next to each kind of body, and out of a dock, a docking, an autopilot's
flight and a running travel drive, and checks that it stays there unhurt. It also checks that no damage follows a
change of ship, the signs, and that a teleport is refused during a jump.

With `LTHEORY_DEBUG_SHOTS=<folder>` the first two save a picture of each tab, the last one of the signs.
