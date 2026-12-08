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
| `WreckMade` | `wreck`, `record` | `WreckSystem:wreck` |
| `WreckGone` | `wreck`, `why` ("emptied", "broken", "aged") | `WreckSystem:update` |
| `Examined` | `by`, `entity` (a wreck reached and looked at) | `PlayerSalvageSystem` |
| `Salvaged` | `by`, `entity`, `item`, `units` | `PlayerSalvageSystem` |
| `Docked`, `Undocked` | `ship`, `station` | `DockingSystem` phase changes |
| `Traded` | `buyer`, `seller`, `item`, `units`, `price` | `MarketplaceSystem:onSettle` |
| `ContractTaken`, `ContractEnded` | `ship`, `project`, `kind`, `why` | `PlayerContracts` |
| `ProjectEnded` | `project`, `status` | `ProjectManager:finish` |
| `ZoneEntered`, `ZoneLeft` | `ship`, `zone` | `NavZoneSystem` |
| `PlayerUsed` | `action` (a tutorial's key or screen) | the input and screen code |

Each kind is a row in `WorldEventKinds` with the fields its payload has, so a listener and a test
can check a payload. Reporting is cheap (no listeners, no work), and nothing is reported per frame.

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

**Entity kinds** (`QueryKinds`) are adapters over the ECS: `ship`, `station`, `wreck`, `field` (an
ore field), `zone`, `hotspot` (a danger spot), `faction`, `body` (a star, planet or moon), `contract`
(a project with a job board contract). Each says how to list its candidates cheaply (a registry
view, `WreckSystem:getWrecks()`, `ThreatSystem:getHotspots()`), how to key one and find it again by
its key (an entity by its id, a field by its index, a hotspot by its id: what a saved mission keeps),
and which **properties** it has, each a typed getter:

| Kind | Some properties |
|---|---|
| `ship` | `position`, `faction`, `owner`, `role`, `cargo`, `cargoValue`, `job`, `armed`, `hostileToPlayer` |
| `station` | `position`, `faction`, `kind`, `buys(item)`, `sells(item)`, `threat`, `shortOf(item)` |
| `wreck` | `position`, `record` (and through it `victimFaction`, `killer`, `killerFaction`, `route`), `cargo`, `cargoValue`, `age` |
| `field` | `position`, `item`, `richness` |
| `hotspot` | `position`, `danger`, `faction`, `attackers` |
| `faction` | `relationToPlayer`, `isMarauders`, `stations` |
| `contract` | `contractKind`, `open`, `owner`, `pay`, `item`, `target`, `position` |

A **selector** is data:

```lua
{
    kind = "station",
    where = { { "buys", item = { role = "wreck", prop = "cargoTop" } },
              { "relationToPlayer", atLeast = 0 } },
    near = { role = "wreck" },          -- distance measured from another role (or "player")
    within = 200e3,                     -- metres
    order = "nearest",                  -- or "richest", "mostDangerous", "random"
    pick = 1,
}
```

- **Predicates** (`QueryPredicates`) test a property: `is`, `atLeast`, `atMost`, `oneOf`, `has`,
  `hostileTo`, `friendlyTo`, plus `all`, `any` and `not` to combine them.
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
player empties it. Only the roles the steps still to do need are re-checked.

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
| `source` | `tutorial`, `lead` or `contract` |
| `bound` | The bound roles: name -> an entity's id, or another thing's key (a field, a hotspot) |
| `steps` | The steps, each a step kind with its arguments, in order |
| `current` | The step being done |
| `seed` | What its roles were bound with |
| `status` | `active`, `complete`, `closed`, `cold`, `skipped`, `dropped`, `failed` |
| `causes` | For a lead: what made it (a loss record, a shortage, a bounty), each shown on the map |
| `keyId`, `keyName` | What it came from (a wreck, a contract, a tutorial id), so one thing makes one mission |
| `startedAt`, `endedAt` | Game clock |

**Mission kinds** (`MissionDefs`) are data, like project kinds: the roles they need (selectors), the
steps they make from them, their text (with the roles' names filled in) and, for a lead, which of
its steps stay hidden until the one before is done. A kind can add steps when one ends (a log read
names the raiders; a recovered black box names where they went), so leads branch on what the world
holds, not on a script.

**Step kinds** (`MissionSteps`) are the verbs, each with how it is checked, which world events
re-check it at once, what it marks on the HUD and the map, and its text:

| Step | Done when | Marks |
|---|---|---|
| `Reach` | the player is within a distance of a role | the role |
| `Examine` | the player examined a role (a wreck reached and looked at) | the role |
| `Dock` | docked at a role | the role |
| `Collect` | the player's hold has an item (from a role, or any) | the source |
| `Deliver` | sold or handed an item at a role | the role |
| `Destroy` | a role is gone, the player's hit last | the role |
| `Escort` | a role arrives, or a time on post passes, the player near it | the role |
| `Search` | a role inside an area is found (reached) | a dashed area, not the role |
| `Contract` | a taken contract ends (paid, lapsed, given up) | its own target |
| `Use` | the player used an action or opened a screen (tutorials) | the HUD element |

A step is checked on the mission system's slow clock and at once on the events it listens to. A
step whose role went cold ends its mission cold (a lead) or failed (a contract); a mission the player
drops is dropped.

**Sources** (`MissionSources`) are what offers missions. Each listens to world events, decides
whether what happened concerns the player, binds a kind's roles and offers the mission:

| Source | Listens to | Offers |
|---|---|---|
| `Contracts` | `ContractTaken`, the Contracts screen's Track | the contract as a mission |
| `Wrecks` | `Examined` | a lead from the wreck's log |
| `Tutorials` | `Docked`, `Examined`, `PlayerUsed`, the first contract | the tutorial for what the player just met |

Each source keeps the keys it has offered (saved), so a wreck gives its lead once.

### The mission system

`MissionSystem` runs the active missions: checks the current step of each on its slow clock and on
events, moves on when a step is done, re-checks bound roles, ends missions, and keeps one tracked
(the player picks it; when it ends, the next one takes over). It sends notices (a new mission, a step
done, an end) for the HUD, holding them back in a fight. Finished missions go to a done list with
their outcome.

## The first missions

1. **A taken contract.** Patrol, sweep and escort contracts (taken on the Contracts screen) and haul,
   bounty and scout contracts (tracked from it) show as missions: the contract's target is its role,
   its steps are going there and doing the work, and its end is the contract's.
2. **A wreck's lead.** Examining a wreck reads its log, and the lead follows what it holds: what it
   carried and for whom (recover the cargo and take it to a station that buys it, or back to its
   owner), and who killed it (the raiders' faction; a bounty on them if one is open). Each step is a
   role found in this world; a lead with nothing to follow is not offered.
3. **Escort a miner.** A miner of a friendly faction heading into danger opens an Escort project
   (as laden haulers do today); its contract goes to its field and back, and the player can take it.
4. **Find it.** A loss whose cargo was worth recovering opens a Recover project for its owner: the
   cargo (or the black box) is somewhere in an area round where the ship died; the contract pays for
   bringing it in. A `Search` step: the area is marked, the thing is not.
5. **Tutorials.** Handed when they first become relevant (the first dock, the first wreck reached,
   the first contract taken), each pointing at the HUD element or screen it is about; no reward, no
   way to fail, on by default and off in Settings.

Rewards are what the world pays (a contract's pay, a salvage fee from the cargo's owner, a market
price); tutorials pay nothing.

## HUD and map

As Gemberkoekje's mock: a tracker (the tracked mission, its step with its key, its progress), the
step's marker in space and on the map (violet; a dashed ring for a search area; a flag at the edge for
a step elsewhere), a card for a new mission that folds into the tracker, and a gold end card. The
map's missions are a layer over whatever mode is showing, with a Missions panel to pick the tracked
one. The tracker becomes a HUD element once the HUD rework's elements are in.

## Steps

1. `WorldEvents` with its kinds, reported from the hook points above, with a test that each fires.
2. Loss records: captured at `removeShip`, kept as the wreck's log, saved.
3. The world query: kinds, properties, predicates, orders, selectors and binding, with a test against
   a generated world (each kind finds its things; bindings relate roles; re-checks notice changes;
   the same seed binds the same).
4. `MissionComponent`, `MissionDefs`, the step kinds, `MissionSystem` and the save, with a test
   driving a mission through its steps on world events.
5. Taken contracts as missions.
6. Wreck leads.
7. Escort a miner, and Recover (find it).
8. Tutorials and the setting.
9. The tracker, markers, cards, the map layer and the Missions panel.
10. A missions testbed: the default scenario with tools to make the events missions listen to (a ship
    lost, a wreck examined), for watching missions come and go.

## Not now

Mods adding kinds, properties or mission kinds; written story missions; smuggling (needs contraband
rules), espionage and information as goods, building stations; missions in other star systems (only
one is live).
