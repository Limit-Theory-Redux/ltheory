# Factions

The `Factions` module (`script/Modules/Factions`): organisations of players that own ships and
stations, their relations, the threat at their stations, and the fighting their ships do.

## Membership and relations

- A **faction** is an entity (`FactionEntity`): its name and kind (`Enums.FactionType`, named like
  "Vexa Corporation" or "Kingdom of Vexa"), its colour, its weapons team (`faction:<id>`), its
  relations and its treasury (a `PlayerBankAccount`).
- A **player** belongs to a faction through its `FactionMembershipComponent`. A ship or a station
  belongs to its owner's faction (its `OwnershipComponent`); the spawner makes each faction a leader
  player that owns what the faction spawns and pays for it.
- **Relations** are per pair of factions, the same both ways: a disposition from -1 to 1 and a
  baseline it drifts back to (`FactionSystem.driftPerSecond`). Two factions are hostile at or below
  `Config.game.dispoHostileThreshold`. Marauders' baseline with everyone is -1.
- `FactionManager` creates factions and members and answers `factionOf`, `relation`, `isHostile`,
  `teamOf`; `enlist` gives a ship or station its faction's weapons team. `sideOf` is the faction whose enemies an
  entity's are: its own, or the one the independent player serves (`setService`).

## Allegiance and governed space

The [history](history.md#allegiance) gives factions a liege and a loyalty, and each system a governor.
`Seeder.seed` carries them into the live system and `SpawnerSystem.populate` puts them in place:

- A faction sworn to another carries an `AllegianceComponent`: its liege's live faction when the liege
  holds anything in the system, else only its name, and its loyalty (0..1).
- A sub-faction and its liege at peace start from a disposition its loyalty gives
  (`Seeder.disposition`): wary at no loyalty, close at full loyalty.
- A faction, those sworn to it and those sworn to the same liege are one **realm**
  (`FactionManager:sameRealm`). A realm's traders pay its markets the domestic tax; traders of
  another realm pay `foreignTaxFactor` times it.
- `TerritoryManager` keeps who governs the system's space (the history's owner of the system, when it
  is here) and each planet's (the faction with the most stations placed at the planet, when that is
  another). A station placed at a planet is in that planet's space; any other place is in the
  system's.
- The governor takes a **levy** of the market taxes paid in its space, at peace with the station's
  faction and not of its own markets: a share by its kind of state, as in the history (`CivRates.levy`:
  empires 30 %, kingdoms 25 %, corporations 20 %, trading guilds 15 %, unions 10 %).

The allegiances and the territory are saved; loyalty does not yet move in the live game. The
player's own faction swears to its governor the same way ([player](player.md#the-players-faction)).

Where the player sees it:

- the docked **Factions** screen lists the factions as realms, each sub-faction under its liege with
  its loyalty, what each governs here and its levy, and the player's own faction
  ([docked screens](docked-screens.md));
- the map's **Realms** mode draws the realms across the galaxy and, in the player's system, who governs
  the system and each planet ([map](map.md#modes));
- the history's timelapse shows the realms as they grew and broke apart (R,
  [history](history.md#the-timelapse)).

`Strategy/LiveAllegianceTest` checks it in a Galaxy game, `Map/RealmsMapTest` the map's mode and
`Player/PlayerFactionTest` the player's faction and its screen.

## What changes relations

- **Hits.** The beam and projectile code report each hit (`Shared/Helpers/DamageEvents`), resolving a
  turret to its ship. A faction whose member is hit by another faction's weapons turns against it
  (`hitPenalty`, at most once per `hitCooldownS` per pair).
- **Raids** turn the victim's faction against the raider's (`CombatAgentSystem.raidPenalty`).
- **A liege takes its sub-factions' side.** A hit on a sworn faction's member also turns its liege
  against the attacker, by `FactionSystem.liegeShare` of the penalty.

The weapons engage by the factions' hostility: `FactionSystem` gives `WeaponCombatSystem` the rule
`FactionManager:teamsHostile`, so allied and neutral factions' ships don't fire at each other, while a
team that is no faction's is an enemy of every other team as before.

## Self-defence

A ship under fire defends itself, whatever the factions' relations (`SelfDefenceSystem`). It goes ship by
ship: the teams (`teamsHostile`, `teamsEngage`) say nothing of it, and the rest of the ship's faction stays
out of it until the attacker is an enemy or wanted (law.md).

- **The grace is the law's.** The hits that are no assault (`toleranceHits` within `toleranceS`, by the
  victim's realm) provoke no one. One more starts a fight. A marauder's ship forgives nothing.
- **Who defends.** The armed ones among the ship itself, its wing, and the escorts of it or of the ship it
  escorts. The ship the player flies is one of them, but its guns stay the player's: it takes no target
  by itself.
- **An unarmed ship runs** (a `Combat` order over its work, which goes on after) and calls for help: the
  nearest `maxHelpers` patrols of its faction that its radio reaches
  ([comms relays](fitting.md#what-a-comms-relay-reaches)) and that engage no one defend it, out of the scene or
  in it. It runs from an enemy's fire as well. One on its way into a port keeps to it, a miner leaves its
  rock and sells what it has, and a player's direct order stands.
- **What a defender does.** `FactionManager:attackersOf(ship)` names whom it fights: the weapons take
  the attacker as a target (`WeaponCombatSystem.setDefence`), `CombatAgentSystem` engages it, a carrier's
  drones too. An armed ship on other work fires as it flies. A raider goes by its own rules ([Raiders](#raiders)).
- **No crime.** A defender's fire is none (`FactionManager:defends`, `LawSystem:isCrime`), sours no
  factions and starts no second fight: a fight has one side that started it. The player's own return fire
  counts as a defender's.
- **Whoever hits the player gets no free pass.** An attacker the player's ships fire back at fires at them
  in turn, until `calmS` after their last hit on it, even if strays started the fight. It began it, so its
  fire stays a crime. Between other ships the attacker does not answer.
- **The end.** `calmS` after the attacker's last hit on any of the defenders, or once it is `giveUpM` from
  all of them. Fights are not saved.

- **Enemies** fight without any of this; only the unarmed one defends itself. A pirate realm in its own
  space keeps its peace with those not at war with it ([law](law.md#pirate-realms-l10)), so there the ship hit
  first defends itself, armed or not.

A station does not defend itself this way: an attack on one makes the attacker wanted.

A hit costs a few table lookups; the fights are walked every `tickS`, and nothing is done per ship.
`Factions/SelfDefenceTest` checks it in a Galaxy game.

## Raids

`RaidSystem` keeps the raids under way in the scene. A raid begins once the raider is within `alarmM` of its
prey (`RaidBegun`), and ends (`RaidEnded`) in one of five ways:

| Outcome | What happened |
|---|---|
| `robbed` | the raiders [held it up](#the-hold-up) for `raidS` and have cargo |
| `drivenOff` | a guard came within twice the `raidRange` of the raider, which leaves its prey alone for `pirateCooldownS`, or the raider was shot at |
| `destroyed` | the raider is gone |
| `escaped` | its travel drive took the prey away, it made port, or no raider has been near it for `lostS` |
| `lost` | the prey is gone |

- **The prey defends itself before a shot falls** (`SelfDefenceSystem:threaten`): it runs and calls the
  patrols near it, as a ship under fire does. It runs on its thrusters until the first hit, and charges its travel
  drive then. Too near a station for the drive it flies out first, or into a port there when that is nearer
  (`HoldUp.refugeOf`). Several raiders are one danger: it runs from all of them by one order.
- **A guard** is a ship on a fighting job of a faction hostile to the raider's, or the player's ship if it is
  armed.
- **Who saved the ship** is the guard, or whoever hit the raider last before it was destroyed: the player or
  another captain. The ship's realm thinks better of the player, or its faction of the captain's, by
  `StandingDefs.rescueGain`, at most once in `thanksS` for the same ship, and the crew remembers who it was
  (`Rescued`).
- **A building depot** ([construction](construction.md#the-depot)) is prey too, next after ships with cargo
  (`CombatAgentSystem:findDepot`): one with goods to take and fewer than `depotGuards` guards within `guardsM`. It
  can't run, but it calls the patrols near it, and a guard drives the raider off as from a ship.
- The ship says over the [radio](radio.md) that a raider is closing in, and how it ended. A mark in the flight
  view shows where a ship is that called.

### The hold-up

A raider wants the cargo, not a wreck, and a travel drive takes a ship away within seconds. Hits
[knock charge out of it](flight.md#hits-on-the-drive), so raiders hold a ship by their fire (`HoldUp`):

- **Whom they can hold** is a sum (`TravelDriveMath.heldBy`): their damage a second against the ship's shield, the
  strength of its drive, and the time it is under fire before the drive may charge. A lone fighter only delays a
  ship with a working drive. Raiders count those of their faction within `joinM` that are free or after a ship too,
  and pick only prey they can hold together: a miner before a hauler, a damaged ship before a sound one, or a
  building depot, which has no drive. One joins the others in what they are after already.
- **They gather** beside it, each at its own place, and strike once enough are there, `matesS` after the first, or
  as soon as its drive charges.
- **They shoot to stop the drive**: at the shield, and past it only while the drive is charged to `leaveCharge` or
  more, or runs. They fire in bursts (`HoldUp:bursts`) that come to the damage a second the sum counts on: beside
  a ship that flies straight on nearly every shot hits, and one fighter alone would hold a hauler. The budget is
  all theirs together, so that the others make up for one that turns or misses. They hold fire at a hull below
  `spareHull`, at a ship under truce, and once it gave up cargo.
- **It ends** after `raidS` with a drive all but empty: the ship gives up part of its cargo. With its drive filling
  it doesn't, and once the drive has taken it out of their reach they all let it go.

The player's own ships run by the same rules, and so does a ship the player attacks.

Raids between virtual ships far from the player have no chase and no hits: the raiders take the cargo once they
have stayed close, if the same sum says that they hold the ship; else they let it go.

`Factions/RaidTest` checks one raider and three, in the scene and far from the player, a hauler beside a station,
and that a patrol, or the player, drives a raider off.

## Raids on stations

`StationRaidSystem` has marauders hold a station up: they rob it and leave. They never shoot at it, and no raid
destroys one; only a war does that. The rule is one for every station that works, the player's and the others'. The
numbers are `StationRaidConfig`'s.

**Which station.** While no raid is under way, one station is weighed every `weighS` against the bands that have
ships free (`ConvoyRaiders.freeBands`), by the loot times the odds, as chiefs weigh convoys
([convoys](convoys.md)). Once all were weighed, the raid worth most sets out. A station is raided once in `everyS`
at most, a system once in `restS`, and none comes in the first `graceS` after the player arrives or before the guide's
first fight. A realm the station holds a pass of spares it.

**What it can lose.** `share` of each of its goods at most, the dearest first, and no more than the raiders' holds take
(`StationRaids.lootOf`). What it offers on its own market counts; its credits don't. The goods lie in the raiders'
holds: whoever destroys them can take them back.

| Stage | What happens |
|---|---|
| `gather` | the raiders fly to a place off the station, out of reach of its guns |
| `holdup` | they lie there and fight whoever comes armed; the station calls for help (`StationRaidBegun`) and its guards go out to them. Once nobody has stood up to them for `holdS`, the station gives in |
| `load` | its guns and drones are still, and the raiders come in, load and go. A fight near them ends that, and so does a hit on the station by anyone else: the guns fire again at once, and they are back at `holdup` |
| `leave` | they have `leaveS` to get away before its guns fire again; a hit on the station by anyone else ends that at once |

It ends (`StationRaidEnded`) `robbed`, `beatenOff` when fewer than `raidersLeast` are left or more ships stand against
them than they are, or `givenUp` when they had no success in `mostS`.

- **They never fire at the station**, not even back at it (`WeaponControlComponent:setSpared`).
- **Guards decide it**, not guns: a station's guns reach everything near its docks, so raiders stay out of their reach.
  The ships on patrol at a station and those ordered to guard it are its guards (`StationRaids.guardsOf`). A threatened
  station hires them from its takings ([threat](#threat-and-fighting-jobs)), the player's as well. A chief sends two
  more than there are guards, or as many as it takes to carry the loot, `raidersMost` at most.
- **Help counts** whoever it is. The one who hit them last is thanked as for a ship they saved.
- **A robbery** costs the band what robbing a ship does: the station's faction likes it less, the law of the place holds
  it a theft, and the history records it.
- The player is told of raids on their own stations by a notice; anyone near hears the [radio](radio.md).

While the player is in another system, their stations there are raided by the same numbers, reckoned when they are paid
([stations away](player.md)).

`Player/PlayerStationTest` checks one that robs and one that is beaten off.

## Raiders

`RaiderSystem` says where marauders' raiders live and where they wait; the numbers are `RaiderConfig`'s. A
raider's day is a round trip: from home to a place, a wait there, and home again.

**Places.** Nothing stops a ship under its travel drive, so a raider waits where ships come out of it: over an
ore field, on a gate's axis, or `laneEndM` off a station, where its guards do not reach. One list serves all
raiders and is made again every `placesS`. A place is worth the ships at work round it, less for the guards near
it. A captain that looks for a raid takes the place with the most going on for the time the way there costs, and
rather one where others wait, as they hold a ship up only together; no more than `perPlace` go to one
(`JobPlanner`).

**The wait.** The raider circles its place for up to `waitS`, from when it gets there, and goes for unarmed ships
within `reachM` of it that it can [hold up](#the-hold-up) with those near it, laden ones first. Once it has taken
cargo, or its time is up and it is after nobody, it goes home.

**Home** is the nearest station of its own faction: a den, or a pirate realm's stations. It sells its loot there
like any trader, docks if a port is free, and else waits `holdM` off the hull. It rests about `restS`, while its
crew patches the hull, then looks for its next raid. A ship that comes to trade still gets a resting raider's
port. A raider whose faction has no station goes from place to place, and rests where it is after a robbery.

**Fights.**

| What happens | What the raider does |
|---|---|
| a guard, or the player in an armed ship, comes near | leaves its prey alone for `pirateCooldownS` |
| one ship shoots at it | fights back (`CombatAgentSystem:raidTarget`) |
| two or more enemies are near, and more than its own side has there | flees home |
| its hull is below the share its doctrine and its captain's character break off at | flees home |
| a station shoots at it | flees home |

**An attack on the base** brings its raiders out: a hit on a home, or on a ship of its faction within `defendM` of
it, calls out all that rest there, until `defendS` after the last hit. Then they go home again. Those out on a
raid stay out. Over the [radio](radio.md) marauders that are hit call their own, not whoever is in range.

While the [guided start](missions.md#the-guided-start) leads the player and their first fight is still to come,
no raider picks a place with the player's ship in reach.

Far from the player all this goes on as data, with the same jobs. A save keeps where a raider waits and until
when, that it is on its way home, and its rest.

`Factions/RaiderDayTest` follows one raider through its day, far and near, over a save and a load in each part.

## Rescues

An unarmed captain's ship under attack pays for help (`RescueProjectSystem`): when a raid on it begins, or the
first fight in which it is fired on (`HelpCalled`), it opens a [Rescue project](projects.md) for `share` of its
cargo's worth, as far as its owner can pay. The contract is on the job board at once, the same for everyone:

- **Security captains** take it as they take an escort (job kind `rescue`): up to `rescueSlots` of them, also
  ones on guard at a station, fly to the ship and fight beside it.
- **The player** answers the call with a key while it is fresh ([Calls](player.md#calls)), or tracks it on the
  Contracts screen. It is a mission until the rescue ends.

Who follows the contract is one of the ship's defenders, so their fire at its attacker is no crime. The ship is
saved when its raider is driven off or destroyed, or once nobody has attacked it for `calmS`. The money goes to
whoever did it: the guard the raider broke off from, else the last to hit the attacker, else the nearest rescuer
beside the ship. With none of them the ship got away by itself and keeps its money. The rescue fails when the
cargo is taken, the ship is lost, or after `giveUpS`.

The player's own ships don't open rescues, so nobody spends the player's money for them.

## Lures

Not every call for help is true. Marauders set a trap where space is dangerous (`LureSystem`): one of their ships
flies to a danger spot as bait, up to `maxWing` others wait `wingM` away, and the bait calls for help over the
radio as a ship that isn't there. Its distress signal is offered to the player like any other
([Discovery](discovery.md)), but can be surveyed from within `springM` only. Once the player's ship is that near, or fires at it, the signal is gone, its
mission goes cold, and they all attack, until the player got away or `sprungS` are over.

They are the marauders' own captains with orders anyone can give (`AgentCommands`: hold there and hold fire,
attack), and go back to their work after, but for one that got another order meanwhile. Their guns take the
player's ship because they attack it (`SelfDefenceSystem:assail`), so the player's return fire is no crime.

The rules keep it fair:

- never in the first hour of a game (`graceS`), and one in `everyS` in a star system at most;
- only at a spot with `minDanger`, with no patrol within `patrolM`;
- the call always gives itself away: its lines are its own ([Radio](radio.md)) and it names a port that is on no
  map (`Config/Gen/Radio/LureNames.lua`), or has trouble with its registry;
- the player's sensors are not fooled: a ship they have classed shows as the hostile it is.

Lures are for the player only: other captains don't answer distress signals. The lure under way and when each
system had its last are saved.

`Missions/RescueTest` checks rescues and lures in one Galaxy game, with a save and load while both are under way.

## Threat and fighting jobs

- `ThreatSystem` keeps a threat per station: it rises when a ship of the station's faction is hit
  within `radius` of it or raided there, and halves every `halfLifeS`. A hit a shield stops counts too.
- Security jobs are the contracts of security projects ([projects](projects.md), step 4): a station
  with a threat of `minThreat` or more opens a **Secure** project funded with `securityShare`, a
  quarter, of what it earns (`AccountManager:earningRate`) over `stationBudgetS`, so a station that
  earns little can afford little protection; its contract is a patrol paid by threat, for as many
  ships as the threat calls for. Hotspots get Secure projects of whom they hurt (sweeps and
  defenses), each faction a standing **Guard** project, laden ships in danger **Escort** projects,
  and attackers **Destroy** bounties. Marauders' armed ships see **raid jobs** while there is
  unarmed hostile traffic.
- No ship has a fixed role: an armed ship's AI weighs these jobs against trade and mining (see
  [economy](economy.md#agents)). While it is on one, `CombatAgentSystem` flies it:
  - **Patrol**: round its station; a ship of a hostile faction within `guardRange` is followed close,
    and the weapons do the rest.
  - **Raid**: at the place it lies in wait at, the nearest unarmed agent of a hostile faction out of
    port, a laden one first, is followed; staying within `raidRange` for `raidS` takes `raidShare` of its
    cargo into the raider's hold, raises the threat at the victim's stations and sends the raider home.
    See [Raids](#raids) and [Raiders](#raiders). The raider sells the loot at its faction's
    **den**, a black market by the marauders' gathering place (`SpawnerSystem`), as any trade: the
    den's fence (`FenceComponent`, `FenceSystem`) bids for each item traded on the system's markets
    at a share of its start price, out of part of its balance and up to a stock cap, and asks for
    all it holds at a higher share. The fence pays from its own account, so a raid makes no
    credits; a raider whose faction has no den keeps its loot.
- The ships patrolling one station fly its route as a **wing** ([Formations](formations.md)): the
  largest hull leads by its size tier (a battleship before a destroyer before a fighter), and in one tier
  the ship whose captain is most senior (patrol experience counting double); it flies the route of
  16 points, and later guards take the first slot behind a smaller hull or a less senior captain. An engagement
  is a Combat order, which takes a wingman out of its slot; it takes its slot again when the fight ends.
  A wingman whose leader leaves leads in its place.

So raids make threat, threat makes paid security work, and the factions buy fighters for it.

The plan for danger beyond the stations, the kinds of security job and the factions' own fleets is in
[security](security.md).

`Testbeds/Factions` shows it: a trading guild with haulers and fighters, marauders near its lane.

## War fronts

The [history](history.md) says who is at war. The system the player is in is on a **front** where a
faction holding stations there is at war with the owner of a linked system, a gate between them.
`WarFrontSystem` finds the fronts each time the player enters a system, after its factions and gates
are in the scene (`materializeGates`), and fights them live:

- The enemy is the neighbour's owner. Its live faction is the one already here when it holds stations
  in the system; otherwise it is made as a **visitor** (`SpawnedFaction.visiting`) that keeps no fleet
  of its own here. Its relations to the factions here are the history's (`Seeder.disposition`), so
  war is hostility and the weapons, `CombatAgentSystem` and the threat board need nothing more.
- **Every ship is one of the history's.** The war fleet a faction has in the system (its ships past what its stations
  need, `Seeder`) is there whole: every kind of warship from the battleship down, bombers and fighters by their share
  of its worth (`WarFleetDefs`), a share too small for a ship going to the next smaller kind. There is no limit to its
  size.
- **Each fleet has an [admiral](#admirals)**, who decides where it fights. One without a station here stands
  `fleetRange` from its enemy's nearest when the player comes in (`deploy`); the others are at home.
- An enemy next door **with no fleet here** strikes through the gate on its own (`sendWave`), with ships it has
  in the system behind it: a wing takes `waveShare` of what it can spare there (its stations keep
  `garrisonShare` of what they call for). The first comes `firstWaveS` after the player arrives, then one each
  `waveIntervalS` (give or take `waveJitter`). With fewer than `leastWave` to spare none comes. A wing comes out
  a few mouth radii in front of the gate, and is a fleet with an admiral from then on.
- **A wing comes ship by ship** (`arriveEveryS` apart), so that no frame makes them all. Each ship moves in the
  history and in the scene at once: when the player saves or jumps meanwhile, those still to come are next door.
  The admiral decides, and the strike is told of, when the last one is here.
- A fleet's [battle groups](#in-peace) at home next door stay there: they are none of the ships to spare.
- One **with a fleet here** sends more when its admiral calls (`callHelp`), from the system next door with the
  most to spare, through its gate; a call is heard once in the same interval. Defenders can call too.
- When the history sends more ships to a fleet here, they come through the front's gate (`reinforce`).
- A fleet that **withdraws** goes out through the gate and is the history's again, in the system behind it
  (`departed`): no ship of it is lost. It regroups for `regroupS`, in which none of its faction's come.
- **Ships lost are lost.** One destroyed by an enemy at war, or by the player, leaves its faction's fleet in the
  history (`war.shipLost`); the ships still here are what the faction holds here, for when the player leaves
  and comes back.
- The defenders answer as to any attack: hits make hotspots and threat, and the Secure, Guard and
  Destroy projects send their ships. They also go on a **war footing** (`SpawnedFaction.warFooting`):
  their [battle group](projects.md#battle-groups) needs no defense budget, and a one-time war chest
  pays for its ships. One with a [home fleet](history.md#home-fleets) here has its groups.
- The enemy's sub-factions that joined its war on a defender (`relation.joined` in the history) strike in
  turn with it, each while it has ships to spare and no fleet here.
- Each wave is a `WarStrike` world event; the HUD shows it as a card.
- `Fronts` finds the fronts of other systems by the same rule, from the history alone, and says what a side's law
  brings a player who shoots at it. The guided start leads to one with it ([missions](missions.md)).

The fronts are not saved: entering a system again (a load too) finds them anew. A loaded game has the ships
that were there, and their admirals.

`Testbeds/WarFront` jumps a Galaxy game to the nearest front and checks the wing comes and fights under its
admiral, that a ship ordered out is in the system behind the gate, and that no ship appears or is lost but as
the history has it.

### Admirals

A war fleet is led by a **person** of its faction, as the player leads theirs: one of its captains, in the
leader's pay, who flies a ship of the fleet (`AdmiralComponent` on the person, the crew role "Admiral",
`AdmiralSystem`). They have no way of their own to move ships: they give the captains the
[direct orders](player.md) a player gives, through the same `FleetOrders`, and call for ships as the war front
allows.

- **Who leads**: the captain with the most experience of war, then the one with the largest ship. Experience
  ("war", `CareerComponent`) comes from the ships a captain's ship destroys, by their hulls' worth, so a fighter
  pilot can rise to lead the fleet. An admiral whose ship is destroyed survives as every crew does
  ([people.md](people.md)) and the next captain takes over.
- **Captains in the realm's service** ([careers.md](careers.md#in-a-realms-service)) fly in the fleet too, one with
  lent ships as a wing of its own. The player among them is asked, not ordered (`orderFor`), and can come to lead the
  fleet: then its plan is theirs (`direct`, `follow`).
- **How a plan came out** (`tellEnd`): what they attacked is gone or what they defended is safe, or lost. The world
  event `FleetOrderEnded` says so.
- **What they know** (`look`): enemy ships within `sightM` of a wing of theirs or a station of their faction,
  remembered for `memoryS` where they were last seen; the enemy's stations; and for one nobody has looked at, the
  enemy's fleet here by the news (the history's), spread over its stations.
- **What they decide** (`AdmiralPlan`, every `thinkS`; plain data, no entities), from the strengths battles are
  weighed by (`CombatPower`, [battles.md](battles.md)):

| Plan | When | Order |
|---|---|---|
| withdraw | the fight they are in is worse than `quitOdds` and there is a system to go to; or no enemy is left and they have no station here. Never from the naval base of theirs | jump |
| defend | an enemy is near a station of theirs: the most valuable such | guard |
| attack | the enemy station, or fleet in the open, of the most worth for its odds and distance, at `acceptOdds` or better | assault |
| hold | else: at their most valuable station, or the gate they came through | guard |
| anchor, patrol | with battle groups at home here and no enemy ([in peace](#in-peace)) | hold in their berths, guard |

- When they lack the strength for what they want, they call for help.
- **Character**: a bold admiral (aggression over caution, high morale) takes worse odds and stays longer. The
  longer one holds, the less they ask for, so a stand-off ends.
- Marauders are not their business: security ships see to those.
- **Stations of sworn factions** are theirs to watch too, the player's as any other's: a fleet of the liege sees from
  them, defends them when an enemy is near, for `swornValue` of what one of its own is worth, and calls at them on
  patrol. They are no reason to stay when nothing of their own is here. The stations of a player at war with a faction
  are its admirals' targets. Only so is a station of the player's destroyed: raiders rob it
  ([raids on stations](#raids-on-stations)).

#### In peace

The battle groups at home in the system (`HomeFleetSystem`: a realm's [home fleet](history.md#home-fleets), or
the [group](projects.md#battle-groups) a faction's defense budget pays for) are in the fleet of the same admiral,
each a wing of its own that its largest ship leads. While no enemy is known of (`AdmiralBase`):

- They lie **at anchor** by the naval base, the faction's shipyard here or else its largest station: in open space
  beside it, each in its berth, which moves with the base on its orbit, holding their fire. When an enemy comes the
  admiral decides as in any war.
- After `anchorS` the last group goes **on patrol** (a bold admiral sends it sooner, a careful one later): to the
  faction's stations and those of factions sworn to it by their distance, one of several close together and `patrolStops` at most, to the nearest gate,
  and home. It stays `lookS` at each. Where there are two groups the first stays at anchor.
- An admiral keeps their post when a war begins: the history gives them its goal here (`CivStrategyProcess:enlist`), and
  remembers who leads a home fleet (`CivHolding.admiral`), who is there again when the player comes back.

The map names the naval base and says what its groups do; the target panel tells of a group's leading ship which one it
leads. `Testbeds/HomeFleetPatrol` checks all of it.

#### Cost

An admiral thinks as a task spread over frames, one admiral at a time, and orders go out a wing a frame. The
command (its ships, plan and target) is saved; what they have seen is found again. The admirals are of the
system the player is in: a crew that leaves it is not kept, and which wars a faction wages, and with how many
ships, is still the history's.

`Factions/AdmiralTest` checks the decisions without a game.
