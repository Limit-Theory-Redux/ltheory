# Radio

Ships and stations near the player's ship speak over the radio about what happens to them: a freighter asks
for a berth and the station answers, a trader under fire calls for help, a warship breaks off. Every call
comes from a real event and from the ship or station it happened to; nothing is made up to fill the silence.
Only marauders lie: a [lure](factions.md#lures) is a call for help from a ship that isn't there.

- `Modules/Comms/Systems/RadioSystem.lua`: which calls are spoken, and when.
- `Modules/Comms/Managers/RadioVoice.lua`: how a call is worded.
- `Config/Gen/Radio/RadioLines.lua`: the kinds of call and their lines.
- `Config.game.radio`: the limits and ranges.

## The calls

| Kind | When | Channel | Priority |
|---|---|---|---|
| `dockRequest` | a ship asks a station for a port (`DockRequested`) | traffic | 1 |
| `dockCleared`, `dockWait` | the station's answer, a moment later: a berth is free, or all are taken | traffic | 1 |
| `departure` | a ship left its port (`Undocked`) | traffic | 1 |
| `engaged` | the first hit on a warship | open | 2 |
| `retreating` | a captain breaks off a fight for the state of the hull (`Retreating`) | open | 2 |
| `attacked` | the first hit on any other ship, or on a station | distress | 3 |
| `pirateHit` | the same for marauders, who call their own: their base, or a ship not out to fight | open | 3 |
| `raided` | a raider closes in on the ship (`RaidBegun`) | distress | 3 |
| `robbed`, `saved` | the raid's end (`RaidEnded`): the cargo is gone, or thanks to whoever saved the ship | distress | 4 |
| `depotRaided`, `depotRobbed` | the same for a building depot | distress | 3, 4 |
| `stationRaided`, `stationRobbed` | raiders hold a station up (`StationRaidBegun`), and it gave them goods (`StationRaidEnded`); beaten off, it thanks whoever did it (`saved`) | distress | 3, 4 |
| `battle` | the first report of a battle (`BattleReports`, [battles.md](battles.md)) | distress | 2 |
| `lure` | marauders call falsely for help ([lures](factions.md#lures)) | distress | 3 |
| `trap` | and what they say once the player has come | open | 3 |
| `demand` | a victor asks a beaten ship for its cargo, credits or the ship ([surrender](surrender.md)) | open | 4 |
| `yields`, `refused` | and what its captain says to that | open | 4, 3 |
| `threat` | a hostile captain hits the player's ship | open | 3 |
| `frontHere`, `frontFar`, `frontChoice` | a dockmaster tells of a war front, and what a choice there means as the player comes near | hail | 2 |
| `savedBefore`, `robbedBefore` | a captain meets who saved or robbed them again ([people](people.md#deeds)) | open | 2 |
| `guideFly` … `guideSold` | a dockmaster to the player ([below](#dockmasters)) | hail | 2 |

The player's own ship doesn't speak. A station answers its request all the same.

## Who is heard

Each channel carries so far (`rangeM`): traffic 50 km, open calls between ships 25 km. A distress call
carries `distressReach` of the system's reach, as a distress signal does. A call from out of range is dropped
when it happens and when its turn comes. Only a ship with a commander or a station speaks, so a drone never
does.

## How many

A busy system has far more to say than anyone can read, so the calls wait in a short queue and the most
urgent, longest waiting one is spoken first.

- `perMinute` calls a minute, `burst` of them one after the other. The last one there is room for is kept for
  priorities 2 and up, so traffic never delays a call for help.
- A ship speaks again after `senderS`, or at once with something more urgent.
- A station and the ships that dock there make `stationPerMinute` calls a minute. A ship asks only while
  there is room for the answer too.
- After a call from a fight, or a hit on the player, traffic keeps quiet for `fightQuietS`.
- A call that waits longer than `staleS` is dropped: nobody asks for a berth they already have.

An event costs one distance, whatever the number of ships. Another hit on the same ship isn't looked at
before `hitLookS` have passed. A tick walks the queue (`maxQueue` at most) twice a second.

## The words

A line is put together from the parts of its kind, one entry drawn from each. An entry may be for one
**manner** of speaking, or for some faction types. A captain's manner comes from the trait that stands out
most over other people's: aggression makes them brash, caution nervous, discipline formal; without one they
speak plainly. `{other}`, `{cargo}` and `{pickup}` in an entry are filled in with whom the call is to or about
and what the ship's job brings or fetches there; whoever asks for a call can name more (`names`), and give the
sender another name and standing than its own (`name`, `stance`), as a lure does. An entry that names what the call
hasn't got isn't drawn.

What was said in the last `noRepeat` calls isn't said again while there is something else to say. The draw goes
by the sender and the call's number, so the same events give the same words.

To add a line, add an entry. Keep one in each part that anyone can say, and where `{other}` may be the player's
ship, which can have no name, one without it (`nameless`: said only then). To add a kind of call, add its row to `RadioLines` and `ask` for
it where its event is heard:

```lua
RadioSystem:ask { kind = "departure", sender = ship, other = station, station = station }
```

The last `keep` calls are in `RadioSystem.calls`, newest last, each with its sender, its words and when it was
made. They aren't saved.

## Dockmasters

Each station has a dockmaster (`Dockmasters`): a name of its people and a voice, not a simulated person. The name
comes from the station, so it is the same whenever it is asked for, and another once the station has passed to
another realm.

One calls the player as each mission of the [guided start](missions.md#the-guided-start) is given, once, and after
the first ore they sell. The mission's own station speaks, else the nearest that isn't hostile. What is said is
looked up at that moment (`Dockmasters.reason`): what the station is short of and why (`ShortageSystem`), else whom
its realm is at war with, else only what it buys. The hunt's call names the last ship the pirate robbed, when it
robbed one. The thanks name who waits for the metal the ore becomes: a building site that misses it, else a
station short of it; a haul open to them is offered beside the player's other missions.

These calls are hails (`DockmasterLines`): heard anywhere in the system. They wait while a fight is on (`calm`),
for up to `staleS` seconds.

## On the HUD

`HudFeeds` hands the last few calls to the HUD as its `comms` feed ([HUD feeds](hud-feeds.md)), and the
`comms-log` element shows them under the zone line, a line each: who speaks, in the colour of how they stand
to the player, and the words; for a distress call how far off it was too. Settings > Interface > Radio Calls
(`GameState.ui.hudRadio`) shows all of them, only priorities 2 and up ("important"), or none.

## Tests

`Comms/RadioCallsTest` checks, in a bare world without a game, a fight near and one out of range, a docking, the
limits at a busy station and with 1500 ships hit at once, and that the same events give the same words:

```sh
cargo run -p ltr -- Comms/RadioCallsTest
```

`UI/CommsLogTest` checks the HUD feed: what it holds of the calls, for how long, and what each setting shows.

```sh
cargo run -p ltr -- UI/CommsLogTest
```
