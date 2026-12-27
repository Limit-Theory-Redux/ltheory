# Missions: design

A **mission** is something the player follows: a few steps in a row, tracked on the HUD and the
map, that ends complete, closed or gone cold. Missions are **emergent**: nothing is placed for them.
The world makes things happen (a hauler dies on a busy trade run, a station runs short, a faction
puts a bounty on a raider), and the mission system notices what concerns the player and offers to
follow it up. Because every world is generated, a mission never names an entity: it describes the
things it needs by their properties, finds them in whatever world it is in, and is only offered
when it finds them.

This follows the community discussion (IllustrisJack, BFett, Cornflakes, Gemberkoekje) and
Gemberkoekje's mock of how missions show (tutorials and leads, one tracked, violet marks, a gold end
card). It builds on [projects](projects.md): the job board's contracts are the world's paid work,
and a contract the player takes becomes a mission they track.

## Three things, kept apart

| | What it is | Who makes it |
|---|---|---|
| **Contract** | Paid work someone in the world needs done, paid from their escrow | Any project owner: factions, stations, captains, the player |
| **Project** | A goal and the plan to reach it, broken into contracts and own-ship jobs | Factions, captains, the player (Projects screen) |
| **Mission** | What the player follows: steps, a tracker, markers, an end | Tutorials (handed when they become relevant), leads (from what the player finds), and the contracts the player takes |

A contract exists because someone needs it; a mission exists because the player is following
something. A mission never creates world events: it only points at what the simulation made.

## Layers

```
world events  ->  records  ->  world query  ->  missions (sources, kinds, steps)  ->  HUD and map
```

### World events (`WorldEvents`)

The game has a frame-stage bus (`EventBus`) and a few helpers for one kind of happening
(`DamageEvents`, `JumpEvents`), but nothing tells a listener that a ship was lost, a wreck examined,
the player docked or a contract ended. `WorldEvents` is one listener table for the happenings of the
game, in the shape the helpers already use (`subscribe(kind, fn)` returns an unsubscribe function):

| Kind | Payload | Reported by |
|---|---|---|
| `ShipLost` | `ship`, `record` (its loss record, below) | `SpawnerSystem:removeShip` |
| `StationLost` | `station`, `faction` | `SpawnerSystem:loseStation` |
| `SiteLost` | `station`, `to` | `SpawnerSystem:loseStation` and `removeSite`: an unfinished station; `Depots`: its depot, whose site is `to` |
| `Scanned` | `by`, `entity`, `level` | `PlayerScan`, when a scan read more of a ship or a wreck than was known |
| `DepotRobbed` | `station`, `site`, `by`, `units` | `ConstructionSites.rob`: raiders took goods from the depot of `site` |
| `DepotLost` | `station`, `site` | `ConstructionSites.loseDepot`: it was destroyed |
| `StationBuilt` | `station`, `extension` | `ConstructionSites.finish` |
| `WreckMade` | `wreck`, `record` | `WreckSystem:wreck` |
| `WreckGone` | `wreck`, `why` ("emptied", "broken", "aged") | `WreckSystem:update` |
| `Examined` | `by`, `entity` (a wreck reached and looked at) | `PlayerSalvageSystem` |
| `Salvaged` | `by`, `entity`, `item`, `units` | `PlayerSalvageSystem` |
| `Docked`, `Undocked` | `ship`, `station` | `DockingSystem` phase changes |
| `DockRequested` | `ship`, `station`, `waits` (no port is free yet) | `DockingSystem:requestDock` |
| `Retreating` | `ship`, `from` (whom it fought) | `CombatTacticsSystem` |
| `RaidBegun`, `RaidEnded` | `ship`, the raider (`by`, `raider`), `outcome` and who saved it (`by`), what was taken (`cargo`, or `credits`) | `RaidSystem` |
| `ShipSaved` | `ship`, `by`: who drove its attacker off | `RaidSystem:thank` |
| `StationRaidEnded` | `station`, `outcome`, `by`, `units`, `worth`, what was taken (`cargo`) | `StationRaidSystem` |
| `HelpCalled` | `ship` (unarmed, now under attack), `by` | `SelfDefenceSystem` |
| `Surrendered` | `ship`, `by` (to whom), `what` ("cargo", "credits", "ship") | `SurrenderSystem:giveUp` |
| `Captured` | `ship`, `by` (the ship that took it over) | `SurrenderSystem:capture` |
| `Traded` | `buyer`, `seller`, `item`, `units`, `price` | `MarketplaceSystem:onSettle` |
| `ShortageBegan`, `ShortageEnded` | `station`, `item`, how full its store is (`fill`) and why, if known (`cause`); how long it was (`lasted`) | `ShortageSystem` ([economy](economy.md)) |
| `ConvoyEnded` | `faction`, `home`, `away`, `outcome` ("home", "lost", "broken"), `traded`, `cargo`, `lost`, `killer`, `raiders` | `ConvoySystem:ended` |
| `FarShipLost` | `name`, `system` (a ship of the player's lost elsewhere) | `FarAssets:risk` |
| `ContractTaken`, `ContractEnded` | `ship`, `project`, `kind`, `why` | `PlayerContracts` |
| `ProjectEnded` | `project`, `status` | `ProjectManager:finish` |
| `PhotoTaken` | `mission`, `score` (0 to 1), `path` | `PhotoMissions.judgeShot`, when a picture passes a commission |
| `ZoneEntered`, `ZoneLeft` | `ship`, `zone` | `NavZoneSystem` |
| `MissionEnded` | `mission`, `missionKind`, `outcome`, `tracked` | `MissionSystem:finish` |
| `PlayerDied` | `name`, `ship`, `by` (the attacker, if any) | `Succession`, once the ship's death is over |
| `PlayerWentOn` | `as` ("captain", "heir", "free", "newcomer"), `name`, `ship` | `Succession`, when the player sits in the next ship |
| `PlayerUsed` | `action` (a tutorial's key or screen; `mined` once the laser took ore) | the input and screen code |

Each kind is a row in `WorldEventKinds` with the fields its payload has, so a listener and a test
can check a payload. Reporting with no listeners does nothing beyond the payload the reporter built,
so a frequent reporter (a market's trades) asks `heard` first. Nothing is reported per frame.

### Records

What the world forgets has to be kept at the moment it happens. When a ship is lost,
`SpawnerSystem:removeShip` still knows its name, kind, owner and faction, what it carried, the job its
captain was on (kind, from where, to where, which item), its last attacker and that attacker's
faction; a moment later the job is ended and the attacker forgotten. A **loss record** captures them
(`LossRecord`, a plain table) and goes on the wreck as its log (`Salvage.WreckLog`, saved with the
wreck), so a wreck can tell what happened to it as long as it lies there. The record is world data,
not mission data: the salvage screen and the AI can read it too.

### World query

The heart of emergent missions: finding the right things in any world. A mission kind describes what
it needs as **roles** filled by **selectors**; the query layer binds them against the live world.

**Entity kinds** (`QueryKinds`) are adapters over the ECS: `ship`, `station`, `depot` (a station, a
building site or the depot beside one, with a station's properties: where a haul goes), `wreck`, `field` (an ore field), `zone` (a sphere of space: one riding on a body, a storm), `hotspot` (a danger spot),
`faction`, `body` (a star, planet or moon), `contract` (a project with a job board contract), `signal`
(something out in the open to find: `doc/script/discovery.md`), `legend` (what the history remembers:
[History](history.md)), `remnant` (what it left behind in a system: ruins, a broken haven, a battlefield). Each says
how to list its candidates cheaply (a registry view, `WreckSystem:getWrecks()`,
`ThreatSystem:getHotspots()`), how to key one and find it again by its key (an entity by its id, a
field by its index, a hotspot by its id: what a saved mission keeps), and which **properties** it
has, each a typed getter with a cost (cheap tests run first):

| Kind | Properties |
|---|---|
| `ship` | `position`, `name`, `faction`, `kind`, `armed`, `miner`, `jobKind`, `jobItem`, `jobFrom`, `jobTo`, `cargo`, `cargoValue`, `cargoTop`, `laden`, `hostileToPlayer`, `pirate`, `intact`, `inWait`, `waitLeftS`, `hostilesNear(range)` |
| `station` | `position`, `name`, `faction`, `realm`, `kind`, `threat`, `funds`, `hostileToPlayer`, `buys(item)`, `buysHeld`, `sells(item)` |
| `wreck` | `position`, `name`, `cargo`, `cargoValue`, `cargoTop`, `hasLog`, and from its log `shipName`, `victimFaction`, `killer`, `killerName`, `killerFaction`, `jobKind`, `jobItem`, `jobFrom`, `jobTo`, `lostCargo`, `carried`, `carriedTop`, `age` |
| `field` | `position`, `item`, `rocks`, `wanted` |
| `zone` | `position`, `radius`, `name`, `carrier`, `pathCost`, `storm`, `severity`, `holdsPlayer` |
| `hotspot` | `position`, `danger`, `faction`, `incidents` |
| `faction` | `name`, `isMarauders`, `hostileToPlayer` |
| `contract` | `contractKind`, `name`, `open`, `owner`, `pay`, `item`, `target`, `wreck`, `units`, `radius`, `position` |
| `body` | `position`, `name`, `type`, `planetType`, `starType`, `ringed` |
| `signal` | `position`, `name`, `type`, `radius`, `strength`, `transient`, `examined`, `timeLeft`, `legend` |
| `legend` | `id`, `name`, `type`, `system`, `systemName`, `year` |
| `remnant` | `id`, `name`, `story`, `type`, `system`, `systemName`, `signalKey` |

With discovery on, a station's, body's or signal's `name` is what the player knows of it ("an unknown
planet" until it is surveyed), so a mission's text never names what the player has not found.

A **selector** is data:

```lua
{
    kind = "station",
    where = { { "buys", item = { role = "wreck", prop = "cargoTop" }, atLeast = 1 },
              { "hostileToPlayer", is = false } },
    near = { role = "wreck" },          -- distance measured from another role (or "player")
    within = 200e3,                     -- metres
    order = "nearest",                  -- or "farthest", "key", "random", { by = prop, desc = true }
    known = "surveyed",                 -- only what the player knows this well (discovery)
}
```

`known` gates a station, body, zone, field or signal on the player's knowledge of it: `detected`,
`located`, `surveyed` or `mapped` (`Query.check` refuses another). With discovery off everything is
known, so the gate keeps all; a kind that discovery does not cover (a ship, a faction) ignores it.

A role picks one thing (`pick` above 1 is for `Query.select` alone: a list can't be referred to,
re-checked or saved).

- **Predicates** (`QueryPredicates`) test a property: `is`, `isNot`, `atLeast`, `atMost`, `oneOf`,
  `has`, `exists`, `hostileTo`, `friendlyTo`, plus `all`, `any` and `not` to combine them.
- **Values** can refer to another role's property (`{ role = "wreck", prop = "killerFaction" }`), so
  roles relate to each other: "a station that buys what the wreck carried", "the faction that
  killed it".
- **Orders** (`QueryOrders`) rank candidates. `random` is a seeded pick among the ones that pass, so
  the same world and the same events give the same mission.

**Binding** (`Query.bind(roles, context)`) fills the roles in dependency order. A role the source
gives (the wreck it heard of) is bound already and must match its selector. Required roles that
find nothing make the mission unavailable in this world, and it is not offered; optional ones leave
their steps out. A bound role keeps its selector, so the mission can **re-check** it: when its entity
is gone or no longer matches (the wreck was emptied, the station changed hands), the step that needs
it goes cold, or the role is bound again when the kind says it may (another station that buys the
cargo). A role marked `keep` is only checked for being gone: a wreck stays the lead's wreck after the
player empties it. One marked `tells` has the mission tell the player of its thing as it is offered: a
station then has a name for them and shows on the map. Only the roles the steps still to do need are re-checked.

**Cost**: candidates come from views and the systems' own lists, filtered by the cheapest predicates
first and by distance when there is a `within`; nothing scans the world per frame, and binding runs
when a source fires, re-checks on a slow clock (a few seconds) and on the events that concern a
bound entity.

The kinds, properties, predicates and orders are registries, so new ones are added in one place. They
are shaped so that mods could add to them later; nothing is opened to mods yet.

### Missions

A mission is an entity with a `MissionComponent`, like a project, so its references to the world
are saved and remapped with the game:

| Field | Meaning |
|---|---|
| `kind` | A `MissionDefs` id |
| `source` | `tutorial`, `lead`, `contract` or `discovery` |
| `bound` | The bound roles: name -> an entity's id, or another thing's key (a field, a hotspot) |
| `steps` | The steps, each a step kind with its arguments, in order |
| `current` | The step being done |
| `seed` | What its roles were bound with |
| `status` | `active`, `complete`, `closed`, `cold`, `skipped`, `dropped`, `failed`, `lapsed` |
| `farS` | How long an untaken offer has been out of range (its kind's `range`) |
| `causes` | For a lead: what made it (a loss record, a shortage, a bounty), each shown on the map |
| `keyId`, `keyName` | What it came from (a wreck, a contract, a tutorial id), so one thing makes one mission |
| `startedAt`, `endedAt` | Game clock |
| `title` | Its title as it last read while the things it names were there; it reads so once one is gone, and when it ended |

A loaded mission whose kind, or one of whose step kinds, the running build does not register ends
as `closed` when it loads: it could be neither run nor dropped.

**Mission kinds** (`MissionDefs`) are data, like project kinds: the roles they need (selectors), the
steps they make from them, their text (with the roles' names filled in) and, for a lead, which of
its steps stay hidden until the one before is done. A kind can add steps when one ends (a log read
names the raiders; a recovered black box names where they went), so leads branch on what the world
holds, not on a script.

A role that is gone ends the mission, unless the kind goes on without it (`roleLost`: it puts other steps in
place of those that need the role, `MissionManager:replaceSteps`). It is a role a step still to do needs, or one
the kind `needs` to its end: a hunt's target goes with its system when the player leaves, and no event tells of it.

A kind may also say which world events end it whatever its step (`ends`: a hunt's target taken over by another
ship), and keep in place what it promises (`upkeep`, called as it is offered and with each check of its roles: the
bounty on a pirate).

A step may be left out as the mission is made: when a role it is about did not bind, or when its `unless`
holds (a player who is there already is not told to go there). A line may name the player's keys:
`{key.Mine}` reads as whatever that action is bound to now.

A kind may give a **range**, `{ role, offer, graceS }`: while the player has not taken the mission
(tracked it or done a step), a mission whose role stays farther from the player's ship than `offer`
times the system's reach for `graceS` seconds lapses, quietly, without a card. The discovery offers
use it, so what the player flew away from stops offering itself.

**Step kinds** (`MissionSteps`) are the verbs, each with how it is checked, which world events
re-check it at once, what it marks on the HUD and the map, and its text:

| Step | Done when | Marks |
|---|---|---|
| `Reach` | the player is within a distance of a role | the role |
| `Approach` | the player flew some way nearer to a role than where the step began, or is there | the role |
| `Drive` | the player's travel drive runs, or the player is at a role already. Near a station, where no drive starts, its line says to fly away first, and how far | the role |
| `Examine` | the player examined a role (a wreck reached and looked at) | the role |
| `Dock` | docked at a role | the role |
| `Collect` | the player's hold has an item (from a role, or any) | the source |
| `Deliver` | sold an item at a role, out of the ship docked there or the player's warehouse there | the role |
| `Destroy` | a role is gone or taken over, the player's hit last or their fleet's capture; with `within`, a role farther off than that takes the mission back to the step before | the role |
| `Escort` | a role arrives, or a time on post passes, the player near it | the role |
| `Stand` | the player was within a distance of a role for a time in all; farther off than `leave` takes the mission back to the step before. A role that is lost ends it as the step says (`lost`) | the role |
| `Search` | a role inside an area is found (reached) | a dashed area, not the role |
| `Contract` | a taken contract ends (paid, lapsed, given up) | its own target |
| `Use` | the player used an action or opened a screen (tutorials) | the HUD element |
| `Survey` | the player knows a role to a level (`located`, `surveyed`, `mapped`) | the role, or its search area while only heard |
| `Scan` | the player scanned the system since the step began | none |
| `Resolve` | the player located a count of signals since the step began | none |
| `SellData` | the player sold exploration data (at a role, or anywhere) | the role |
| `Photograph` | a picture passed the commission ([photo commissions](#photo-commissions)) | the body or station, or the nearest storm that can be pictured |
| `HandIn` | docked at a role with the picture, which pays it | the role |
| `Witness` | the player watched a front's battle for a while, or shot down a ship of either side; out of its system it takes the mission back to the step before | the battle, else what the attacker is after |
| `Afford` | the player has the credits a way on takes, and what else it asks for | where it is to be had |
| `Go` | the player has gone it | the same |
| `Arrive` | the player is in a system of the galaxy (`system`, its id; `name` for the line) | the gate the player's journey there would start with; where every way they know is closed, nothing, and the line says so |

A bounty's `Reach` step is the one exception to its line above: with `endsOnCapture`, its target
taken over on the way ends the mission at once — complete when the player's fleet took it (the
bounty is paid to them), cold when another ship did. A wreck lead's `Reach` has no such flag: its
raider taken over, it looks for another ship of the killer's faction instead.

A step is checked on the mission system's slow clock and at once on the events it listens to. A
step whose role went cold ends its mission cold (a lead) or failed (a contract); a mission the player
drops is dropped.

**Sources** (`MissionSources`) are what offers missions. Each listens to world events, decides
whether what happened concerns the player, binds a kind's roles and offers the mission:

| Source | Listens to | Offers |
|---|---|---|
| `Contracts` | `ContractTaken`, the Contracts screen's Track | the contract as a mission |
| `Wrecks` | `Examined` | a lead from the wreck's log |
| `Guide` | what shows that one of its missions was done | the first missions of a new game, one at a time |
| `Tutorials` | `Docked`, `Examined`, `ContractTaken` (the first of each) | the tutorial for what the player just met |
| `Discoveries` | `Discovered` | charting the system (the first find), a signal to investigate, a body to survey, a place told by a find, a distress call to answer |
| `Front` | `BattleBegun`, `Docked`, `MissionEnded`, `PlayerUsed` | the way to a war front, once the guided start's fight is done |
| `Ways` | nothing: the guided start's end | the ways on |
| `Trails` | `Examined` | a war's trail, when it goes on in another system |

Each source keeps the keys it has offered (saved), so a wreck gives its lead once: its key is its log's
(the ship's name and when it was lost), as a wreck is another entity after the player has left its system
and come back. A lead that ended because they left is offered again there.

### The mission system

`MissionSystem` runs the active missions: checks the current step of each on its slow clock and on
events (it listens only to the kinds the current steps wait on), moves on when a step is done, re-checks bound roles, ends missions, and keeps one tracked
(the player picks it; when it ends, the next one takes over). It sends notices (a new mission, a step
done, an end) for the HUD, holding them back in a fight. Finished missions go to a done list with
their outcome.

## The first missions

1. **A taken contract** (`ContractMissions`). Patrol, sweep and escort contracts (taken on the
   Contracts screen) and haul, bounty, scout and recovery contracts (tracked from it with TRACK)
   show as missions: the contract is a role, its station or target others; a posted contract is
   reached and then served (its end is the contract's), a haul is collected, brought and sold, a
   bounty's target is reached and destroyed, a scout's region is reached. A contract whose project
   ends before it is taken closes its mission.
2. **A wreck's lead** (`WreckMissions`). Examining a wreck that kept its ship's log hands "The loss
   of <its ship>": take the cargo it still holds to the nearest friendly station that buys it
   (collect, dock, deliver), then hunt its killer (the nearest ship of the killer's faction, when
   that faction is hostile to the player). Each part is left out when the world has nothing for it;
   the steps after the first stay hidden until the one before is done. The lead names the loss as
   its cause.
   A log locked in the ship's black box gives no lead by itself: the player follows it once the box is
   decrypted, and selling the intel closes its lead ([intel](intel.md)).
3. **Escort a miner.** A miner of a friendly faction flying to its field or mining there is
   escortable; the danger of its run is the worse of its legs (to the rock, and on to its buyer).
   Its Escort project posts a contract as laden haulers' do.
4. **Find it** (`RecoverProjectSystem`). A loss whose cargo was worth at least 400 opens a Recover
   project for the ship's owner (the cargo's most valuable item, for the station the ship was
   taking it to): the contract names a region 20 km across round where it died, its centre off the
   wreck, and pays a share of the cargo's worth a unit as it is sold there. Tracked, its mission
   searches the region (a dashed ring; done when the wreck is reached), then collects, docks and
   delivers. It is given up after an hour.
5. **Tutorials** (`TutorialMissions`). Handed the first time a dock, a wreck examined or a contract
   taken happens: each step is an action to use or a screen to open (`PlayerUsed`: a docked
   screen, undock, salvage, the map, the Missions panel). No reward, no way to fail, skipped from
   the Missions panel; on by default, off in Settings > Interface > Tutorials. While the guided start
   leads, neither its docking nor a signal it leads to hands one.
6. **What the player finds** (`DiscoveryMissions`). A find offers what to do with it: chart the
   system after the first find (scan, then locate two signals), investigate a heard signal (pinpoint,
   then survey it), survey a located body (and sell the data at a known station's cartographic
   agency), find a place a find told of, answer a distress call before it fades. At most three run at
   once, not counting trails being followed and the way to the named place; each lapses when the player
   leaves it behind untaken (`range`). A distress call can be a marauders' [lure](factions.md#lures): the
   mission then goes cold as the trap springs.
7. **Save a ship** (`ContractRescue`). A ship under attack pays for help ([rescues](factions.md#rescues)):
   the player answers its call, or tracks the contract. Reach it, then drive its attacker off. Complete
   when the player saved it, closed when someone else did, failed when it was robbed or lost.
8. **Follow a trail** (`TrailMissions`, [Battle sites of the past](discovery.md)). Examining a place whose
   trail goes on in another system offers `FollowTrail`: arrive in that system, find the place told of,
   survey it; each survey adds the next leg, and the trail's end completes it. A place the player examined
   already is passed over. The legend it leads to and
   its place are roles, bound again leg by leg. Leaving a system before its place is surveyed puts the
   arrival back; it never lapses. Places on its way are not offered as *Find it* as well.
9. **The named place** (`NamedPlaceMissions`). The screen New Game ends on names one place to go and find
   ([The end screen](history.md#the-end-screen)). The game keeps it (saved), and offers `FindNamedPlace` once
   the guided start leads no more, or at once without one: arrive in its system, find it, survey it. It leads
   to that remnant's own signal, pays what the place holds, and a place on a war's trail goes on with
   `FollowTrail`. It takes nothing away from what the player follows. A system two factions contend for has
   nothing to find, a place examined already or settled in again is dropped, and one with no open way waits
   until there is one. Leaving the system before the survey puts the arrival back.
10. **The guided start** (`GuideMissions`). The first missions of a new game, [below](#the-guided-start).
11. **Orders** (`CommissionMissions`). What the admiral of the realm the player serves wants of them
    ([careers](careers.md#the-player)): fly to a place or an enemy, and stand there `guardS`, or until the enemy is
    gone. One kind for each plan of an admiral. Dropping one is refusing the order; `PlayerCommission` gives and
    lifts them. They pay what the realm pays its captains.
12. **The front** (`FrontMissions`). Once the guided start's fight is done, the way to the nearest war front of the
    history (`Fronts`), in the system or at most two gates away with an open way there, once in a game. A dockmaster
    tells of it by radio. The mission is done after a minute of watching the battle from within 25 km, by shooting
    down a ship of either side, or after ten minutes at a front where nobody fights. Its text says what each choice
    brings, by the law of either side: watching costs nothing, shooting at one lowers the standing with it and has it
    hunt the player, and each ship destroyed counts with its enemies as trust. No battle is made for it; without a war
    near by it isn't offered, and it closes with the war.
13. **The ways on** (`WayMissions`). As the guided start hands the player on, a second ship, the service of a realm and
    a station of the player's own are offered side by side, each once. Its first step (`Afford`) says what it costs
    here and now and what the player has, or what the realm still asks for; the second (`Go`) where to do it. One
    the player has gone already isn't offered, nor one the system has no place for.

Rewards are what the world pays (a contract's pay, a recovery's fee a unit, a market price);
tutorials pay nothing.

## The guided start

A new game gives its player six short missions near the start, one at a time (`GuideMissions` runs them,
`FirstMissions` says what they are). They are ordinary missions, with ordinary steps, bound in whatever
system the game starts in.

| Mission | Steps | Pay |
|---|---|---|
| **First flight** | fly toward the nearest ore field, engage the travel drive, reach the field | none |
| **What is out there** | scan the system; point the nose at a signal, when one is near enough | none |
| **An old call** | pinpoint a signal near an ore field, fly close and survey it | an old mining laser |
| **Ore for a station** | send a pulse, mine 20 units of the field's ore | none |
| **Bring it in** | fly to a station that buys the ore, dock, fit the old laser, sell | its market price |
| **A pirate nearby** | undock, find a pirate that flies alone, destroy it | a bounty |

The ore field to mine is the nearest whose ore a station of the system bids for, which may be another than
the first one flown to. The player is told of that station if they did not know it.

The old call is the game's first find ([Signals](discovery.md#signals)): a gutted hauler whose mining laser still
works. The player is told roughly where it is if their scan didn't hear it. Surveying it gives them the laser,
and fitting it is a step of the next docking while it waits to be fitted; a sale ends that mission with or
without it. With discovery off, or in a system without ore fields, there is no such mission.

The bounty is a contract like any other (`SecurityProjectSystem:postBounty`), paid from the account of the
station's owner. It runs out like any other, and is posted again as long as the mission goes on. The pirate is
one the world made: a fighter, whole, that lies in wait at its [place](factions.md#raiders)
(`CombatAgentSystem:liesInWait`), with no other enemy within 30 km as it is picked. One after its prey or on its
way is faster than a new ship can follow, so it is never picked. If somebody else shoots the pirate down or
takes it over, the player is sent after another. One that gets away is to be found again. A player who leaves
the system during the hunt, or before the ore is mined, gets the mission anew where they are, once there is a
pirate or a field for it.

Selling anything at any station does for **Bring it in**, wherever the ore was meant to go.

A dockmaster tells the player by radio what each mission is for ([radio](radio.md#dockmasters)), and thanks them for
the first ore sold.

**Nothing is forced.** The player may fly off, and the missions wait. One is done when its steps are, when the
player skips it, or when they did what it teaches on their own (they docked, they mined); a done one is not
given. One whose things the system lacks is passed over. SKIP on the Missions panel drops one, END GUIDE all
of them. Settings > Interface > Tutorials off takes the guide back, on again gives it back.

**While it leads, it leads alone** (`GuideMissions.isLeading`). `Discoveries` offers nothing, and the first
docking hands no tutorial. What answers something the player did still comes: a wreck's lead, a trail, a
contract taken or tracked, a call answered.

**It ends in the game.** Three ways on are offered side by side (`WayMissions.offer`). The best paid contract on the board that asks for no fight is tracked
(`ContractMissions.trackBest`). Without one, it is the nearest signal the player has heard.

**The fight can come later** (`waits`). Without a pirate that lies in wait alone, the guide hands the player
on all the same and leads no more. It looks again whenever the player docks, uses one of the ship's systems or
ends a mission, and offers the fight beside their other missions once there is a pirate for it.

What it remembers (`begun`, `handedOn`, `ended`, `done:<kind>`, `told:<kind>`) are keys its source has offered, so it is
saved with them. A save without them has no guide.

## Photo commissions

A station pays for a picture. `PhotoProjectSystem` opens a `Photo` project for it ([projects](projects.md)),
whose contract is on the job board; tracked from the Contracts screen it is a `PhotoCommission` mission:
`Photograph`, `Dock` at the client, `HandIn`. Only the player takes one; NPC planners know no `photo`
contract. A picture changes nothing in the world but the commission.

**Subjects** are data (`Shared/Definitions/PhotoSubjectDefs.lua`): a planet of each type (rarer types pay
more, by the rulesets' weights), a ringed giant, a black hole, a rare star, a station, an ion storm and a
battle of 20 ships or more. A body or station is one thing the player has located; a storm or a battle is any
that comes while the commission is open.

**Judging** has one code path, so the panel and the shutter cannot disagree: `PhotoScene` reads the camera
and the world and `PhotoJudge` judges a commission's subject. The shutter asks `PhotoMissions.judgeShot`, which
judges every running commission, so a picture counts for each it passes, tracked or not, and names them. Only the
verdict counts: there may be no file, for want of [room](cameras.md) or as the player took it for the contract only.
While photo mode is open with one, `PhotoMissions.aim` judges 4 times a second: the tracked commission; with
none tracked, the one whose subject is in the picture, else the oldest; and where the picture would not pass
for that one but would for another, the other, said to be not the tracked mission.

`PhotoContractRenderSystem` draws this over the picture in the tracker's style, under the photo panel. A card at the
top left has the subject and the client; every check with what the picture has and, while that is too little, what it
needs (`PhotoVerdict.checks`: also those after the one that fails it); the one thing to do next with its key, or how a
picture that passes would pay more (`PhotoAdvice`); what a picture taken now pays; the picture held; and for some
seconds how the last one did. The subject has a ring with its distance, green once a picture would pass, an arrow on
the screen's edge with its name while it is off the screen, and an arrow to its sunlit side while it shows its dark
one. The ring is placed anew each frame (`PhotoScene.follow`, `PhotoJudge.ringOf`), so it keeps to its subject between
two judgings. All of it hides with the panel but for how the last picture did.

Sizes and places are measured on the screen the picture is taken from (`ScreenProjection`, so through the
Panini projection when it is on), cut to the letterbox crop. A picture fails with its reason:

| Check | Fails when | It says |
|---|---|---|
| Frame | none of the subject's outline is inside the crop | not in the frame |
| Frame | less than half of it is, and it covers under 30% of the picture | cut off by the frame's edge |
| Size | it takes up less than the subject's `minFill` of the picture | too small |
| Hidden | under 60% of five lines of sight to it are open (worlds and stars, then every hull and rock) | hidden |
| Light | a world or station shows under a quarter of its lit side, or stands in a world's shadow | in shadow |
| Storm | the camera is inside it, or no storm has 30% of its severity | you are inside it, there is no storm |
| Battle | no ship fired or was hit in the last 5 simulated seconds (`BattleWatch`) | there is no battle |
| Battle | under 20 of its ships are in the frame, wider than 0.4% of its height, or in sight | too few ships, more than dots, hidden |

Ships within 5 km of one that fights are in its battle, and fights in reach of each other are one. Frozen
photo mode stops simulated time, so a battle frozen mid-fight stays one.

The score is fill x clear x light, each 0 to 1, the fill counted whole from the subject's `goodFill` up. The
best passing picture is kept in the mission (and saved with it) until it is handed in: taking another
replaces it only when it scores higher. A picture pays half the commission's fee and up to all of it by its
score. Once a picture is taken the commission no longer lapses with time, only with its client.

## HUD and map

As Gemberkoekje's mock, drawn immediately in the docked screens' style (`MissionRenderSystem`):

- **The tracker**, top right in flight, a box in the holo blue: the tracked mission's source and
  title, its step (with a violet diamond, the mark's) and the distance to its mark, a bar for a step
  done bit by bit, how many steps are still hidden, and the key to the Missions panel. Settings >
  Interface > Mission Tracker turns it and the flight marker off. It shows while it has news (another
  mission or step, a bar that moved on) and the HUD's popup time after, then fades (`PanelNews`); a tutorial's
  stays, and freeing the cursor brings it back. It is not drawn while docked: the station view's menu has
  the tracked mission's step as a line of its own.
- **The mark** (violet), in space and on the map: a diamond with the thing's name and distance, a
  flag on the screen's edge pointing at a mark off the screen, a dashed ring round an area to
  search. The map shows every active mission's mark, the tracked one brightest.
- **Cards**, top centre: a new mission, a step done and an end in the holo blue, like the ship's
  hologram and the HUD's other boxes; the end in gold when complete (another outcome names
  itself). One at a time, held while the player is in a fight; shown over the map too. Over the
  docked screens a card would cover their heads, so its heading is told in their top strip instead, with the step to do
  next.
  New missions waiting their turn share one card ("3 new missions").
  A long title or text goes on over more lines, up to a limit, and then ends in "…" (`MapStyle.wrap`): a box grows by
  a few lines, never over the view. The tracker and the Missions panel do the same with the step.
- **The Missions panel** (`MapMissions`), on the map at its left: Y opens the map with it (and
  closes it), or its button. Each active mission with its step, TRACK and DROP (SKIP for a
  tutorial), the tracked one first, the rest oldest first, then the missions that ended, newest
  first, with their outcome. A mission of the guided start has END GUIDE too. It stops above
  the legend; active missions past that scroll.

The tracker becomes a HUD element once the HUD rework's elements are in: it reads the mission
through `MissionHud`, which knows nothing of how it is drawn.

## Tests and the testbed

- `Missions/QueryTest`, `Missions/WorldEventsTest`: the world query and the events.
- `Missions/MissionsTest`: a mission driven through its steps, a save and load, its ends.
- `Discovery/DiscoveryMissionsTest`: the `known` gate, the signal kind, the offers a find makes, an
  untaken offer that lapses out of range, a distress call that goes cold.
- `Missions/NamedPlaceTest`: ruins and a broken pirate haven kept, offered once the guide leads no more, found
  and surveyed across a gate and through saves (`LTHEORY_PLACE_SHOTS`: a folder for pictures).
- `Discovery/TrailMissionsTest`: a trail offered, followed across systems and through saves to its end; no
  second mission for its places.
- `Missions/GuideTest`: the guided start of a new game played through, saved and loaded on the way; the
  old laser found, fitted and taken off; a pirate lost to another ship, a skipped mission, one done early, the Tutorials setting, END GUIDE, and a
  save without a guide.
- `Missions/FirstHourTest`: names in a people's tongue, a dockmaster's name and reasons, their lines (no scene).
- `Missions/MissionSourcesTest`: a loss opens a Recover project whose contract is tracked as a
  mission (its search, its pay a unit); examining the wreck hands a lead and the wreck tutorial;
  the tutorials setting; skipping.
- `Missions/RescueTest`: a call for help answered, paid and thanked for; one answered by a guard; one that
  comes too late; a lure and its tells; a save and load with a rescue and a lure under way.
- `Cameras/PhotoCommissionTest`: each way a picture passes or fails; commissions posted, tracked and
  photographed (a planet, a station, a staged battle, a storm); a save and load; the hand-in and a lapse; no room
  for pictures.
- `Testbeds/Missions`: the default scenario with keys that make what missions come from (F4 a laden
  ship lost nearby, F7 the nearest wreck examined, Page Up the best contract tracked or taken, R
  the ship moved to the tracked mark), for watching the HUD, the map and the panel. Not in New Game.

## Not now

Mods adding kinds, properties or mission kinds; written story missions; smuggling (needs contraband
rules), espionage, building stations; missions that watch other star systems (only
one is live; `Arrive` leads to another).
