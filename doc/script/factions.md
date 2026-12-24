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
  `teamOf`; `enlist` gives a ship or station its faction's weapons team.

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
  nearest `maxHelpers` patrols of its faction within `helpM`, that engage no one, defend it. It runs from
  an enemy's fire as well. One on its way into a port keeps to it, a miner leaves its rock and sells what it has,
  and a player's direct order stands.
- **What a defender does.** `FactionManager:attackersOf(ship)` names whom it fights: the weapons take
  the attacker as a target (`WeaponCombatSystem.setDefence`), `CombatAgentSystem` engages it, a carrier's
  drones too. A raider only turns its guns on it. An armed ship on other work fires as it flies.
- **No crime.** A defender's fire is none (`FactionManager:defends`, `LawSystem:isCrime`), sours no
  factions and starts no second fight: a fight has one side that started it. The player's own return fire
  counts as a defender's.
- **Whoever hits the player gets no free pass.** An attacker the player's ships fire back at fires at them
  in turn, until `calmS` after their last hit on it, even if strays started the fight. It began it, so its
  fire stays a crime. Between other ships the attacker does not answer.
- **The end.** `calmS` after the attacker's last hit on any of the defenders, or once it is `giveUpM` from
  all of them. Fights are not saved.

A station does not defend itself this way: an attack on one makes the attacker wanted.

A hit costs a few table lookups; the fights are walked every `tickS`, and nothing is done per ship.
`Factions/SelfDefenceTest` checks it in a Galaxy game.

## Raids

`RaidSystem` keeps the raids under way in the scene. A raid begins once the raider is within `alarmM` of its
prey (`RaidBegun`), and ends (`RaidEnded`) in one of five ways:

| Outcome | What happened |
|---|---|
| `robbed` | the raider stayed close for `raidS` and has the cargo |
| `drivenOff` | a guard came within twice the `raidRange` of the raider, which leaves its prey alone for `pirateCooldownS` |
| `destroyed` | the raider is gone |
| `escaped` | the raider hasn't been near its prey for `lostS` |
| `lost` | the prey is gone |

- **The prey defends itself before a shot falls** (`SelfDefenceSystem:threaten`): it runs and calls the
  patrols near it, as a ship under fire does. It runs on its thrusters: with a raider this close there is no time
  to charge the travel drive. So a fighter catches a hauler, and only help in time saves the cargo.
- **A guard** is a ship on a fighting job of a faction hostile to the raider's, or the player's ship if it is
  armed.
- **Who saved the ship** is the guard, or whoever hit the raider last before it was destroyed. For the player
  it raises the standing with the ship's realm by `StandingDefs.rescueGain`, at most once in `thanksS` for the
  same ship, and the crew remembers it (`Rescued`).
- The ship says over the [radio](radio.md) that a raider is closing in, and how it ended. A mark in the flight
  view shows where a ship is that called.

Raids between virtual ships far from the player have no chase: the raider takes the cargo once it has stayed
close, or a guard drives it off.

`Factions/RaidTest` checks the three ends that matter: nobody comes and the cargo is lost, a patrol comes, and
the player does.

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
  - **Raid**: the nearest unarmed agent of a hostile faction out of port, a laden one first, is
    followed; staying within `raidRange` for `raidS` takes `raidShare` of its cargo into the raider's
    hold, raises the threat at the victim's stations and sends the raider off for `pirateCooldownS`.
    See [Raids](#raids). The raider sells the loot at its faction's
    **den**, a black market by the marauders' gathering place (`SpawnerSystem`), as any trade: the
    den's fence (`FenceComponent`, `FenceSystem`) bids for each item traded on the system's markets
    at a share of its start price, out of part of its balance and up to a stock cap, and asks for
    all it holds at a higher share. The fence pays from its own account, so a raid makes no
    credits; a raider whose faction has no den keeps its loot.
- The ships patrolling one station fly its route as a **wing** ([Formations](formations.md)): the
  largest hull leads (a capital ship before a frigate before a fighter), and among hulls of one size
  the ship whose captain is most senior (patrol experience counting double); it flies the route of
  16 points, and later guards take the first slot behind a smaller hull or a less senior captain. A
  [battle group](projects.md#battle-groups) flies as a wing of its own. An engagement is a Combat
  order, which takes a wingman out of its slot; it takes its slot again when the fight ends. A
  wingman whose leader leaves leads in its place.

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
- **Every ship is one of the history's.** The war fleet a faction has in the system (its ships past what its
  stations need, `Seeder`) is there whole: battleships, frigates, bombers and fighters by their share of its
  worth (`WarFleetDefs`). There is no limit to its size.
- **The fleets meet** when the player comes in (`deploy`): of two at war, the one without a station here, or
  else the larger, attacks the enemy's station nearest it from `fleetRange`, in wings of `wingSize`; the other
  fleet defends that station. That is a [battle](battles.md) from its first shots.
- The enemy sends **strike wings** through the gate, taken from the ships it has in the system behind it: each
  takes `waveShare` of what it can spare there (its stations keep `garrisonShare` of what they call for). The
  first comes `firstWaveS` after the player arrives, then one each `waveIntervalS` (give or take
  `waveJitter`). With fewer than `leastWave` to spare none comes. A wing comes out a few mouth radii in front
  of the gate and attacks the defenders' station nearest it; its ships are not economic agents.
- When the history sends more ships to a fleet here, they come through the same gate (`reinforce`).
- **Ships lost are lost.** One destroyed by an enemy at war, or by the player, leaves its faction's fleet in the
  history (`war.shipLost`); the ships still here are what the faction holds here, for when the player leaves
  and comes back.
- The defenders answer as to any attack: hits make hotspots and threat, and the Secure, Guard and
  Destroy projects send their ships. They also go on a **war footing** (`SpawnedFaction.warFooting`):
  their [battle group](projects.md#battle-groups) needs no defense budget, and a one-time war chest
  pays for its ships.
- The enemy's sub-factions that joined its war on a defender (`relation.joined` in the history) send
  every other wave in its stead, in turn, while they have ships to spare.
- Each wave is a `WarStrike` world event; the HUD shows it as a card.

The fronts are not saved: entering a system again (a load too) finds them anew. A loaded game has the ships
that were there.

`Testbeds/WarFront` jumps a Galaxy game to the nearest front and checks the wing comes and fights, and that
no ship appears or is lost but as the history has it.
