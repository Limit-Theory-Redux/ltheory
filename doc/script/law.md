# Law and crime

Law is left to the factions: a realm wants its space safe, for its own sake and for its trade. It
keeps books of who broke its law, with fines and bounties, apart from its standing with each and from
the relations between factions. Plan: issue #884 (steps L1–L10); this page grows with each step.

**Done: L1, the offence feed and the books; L2, reputation that matters; L3, police and fines; L4,
bounties and hunters; L7, lawlessness in the history; L8, live lawlessness; L9, risk prices;
L10, pirate realms.**

## Two axes

- **Standing** (reputation): one number per (player, faction), −1..1, long-lived. It lives in the
  history's model (`model.player.standing`), which the live history already moves with kills.
- **Legal status**: per (offender, realm), a `fine` owed and a `bounty` on the offender's head, in the
  law's books (`LawLedger`).
- Faction-to-faction **relations** stay as they are, for combat between factions.

A crime moves the legal status, and the standing with the realm.

## The law is data

`Rulesets.Law.Standard` (`Config/Gen/Rulesets/Law/StandardLaw.lua`) is drawn by `RuleEvaluator`, with
the context's `kind` set to the realm's kind of state (`Enums.FactionType` name). `LawLedger.lawFor(kind)`
draws it once per kind:

- `crimes`: assault, murder, station attack, station destroyed, theft (a raid, or a
  [demand](surrender.md)), piracy (a ship taken over), contraband and false distress. Each has a
  fine, a bounty and a standing loss, times the kind's `strictness`.
- `enforces`: "realm" (its own and its sworn factions' ships and stations, and independents in the space
  it governs), "stations" (its own stations, and its ships within its witness range of one), or
  "none".
- `payoffFactor`, `decayPerDay`, the stray-shot tolerance (`toleranceHits` in `toleranceS`), the witness
  range (`witnessM`) and `reportDelayS`, the fine's grace (`fineGraceS`), and the wanted and hunted
  thresholds.

Empires and kingdoms are strict, unions middling, corporations and guilds lax and only at their own
stations. Marauders, and space nobody governs, enforce nothing. A pirate realm ("Freehold") is marauders
that hold space, and enforces its law in it ([below](#pirate-realms-l10)).

## Offences (`LawSystem`)

`LawSystem` listens to `DamageEvents` (hits), `WorldEvents` (`ShipLost`, `StationLost`) and raids
(`CombatAgentSystem:raid` calls `onRaid`).

- **The offender** is the attacking ship's owner:
  - "player" for the player's own ship and their fleet's;
  - "faction:<history id>" for a faction's ships;
  - "live:<id>" for a captain with no lasting name, or a faction the history doesn't know. These rows
    are kept only while the system is live.
- **Jurisdiction** is the victim's realm: its faction's liege, or the faction itself. For an independent
  victim it is the faction governing the space (`TerritoryManager:governorOf`).
- **No crime** when the two sides are already enemies (`FactionManager:isHostile` of their factions),
  except for marauders: they are outlaws everywhere, so their raids and kills fill the books. A fight
  that began as a crime stays one when the hits turn the sides hostile: the watch keeps it, by attacker
  and victim id, for `LawLedger.MEMORY_S` after its last hit, and keeps nothing of fights between
  enemies.
- **Tolerance**: a few stray hits within `toleranceS` are forgiven (friendly fire, a crossing line of
  fire). One more is an assault, or a station attack, reported once per window.
- **Witnesses**: at the offence, one `ContactIndex` query finds the realm's ships and stations within
  `witnessM` of the victim. The victim counts too, while it lives.
  - The report goes in after `reportDelayS`.
  - If every witness is dead by then, nothing is written: killing the witnesses works.
  - An offence nobody saw is never written.
- **Surrender** ([surrender.md](surrender.md)): whether taking from a ship that gave up is a crime is settled
  when it gives up. It is none when a realm here wants the ship's owner (`isWanted`). A ship taken over can't
  report it itself, so piracy needs another witness. Firing on a ship under truce is an assault, between
  enemies too.
- **Self-defence** is none: a ship under fire, and those that stand by it, may fire at the attacker
  (factions.md), the player's own ship included. They do so past the same tolerance.
- **Cost**: a hit between enemies, most hits of a battle, costs two table lookups (is the pair watched)
  and the walk up to both factions, and makes nothing. A crime's hits cost a lookup of the realm and
  its law, and count in a table the pair keeps. One query per offence. Nothing per ship per frame.

## The books (`LawLedger`)

The books are plain data with no entities, in shared code, and tested headless (`Factions/LawLedgerTest`).

- **Rows** are keyed by offender and realm. Each holds `fine`, `fineAt`, `bounty`, `lastOffence`,
  `lastSeen { system, at }`, `knownHulls` (the last 4 ship names), `offences` and `flags`
  (`protectedUntil`: a pirate realm's pass).
- **Where they live**:
  - a row with a lasting key, in a realm the history knows (by history faction id), goes into
    `model.player.ledger`, saved with the history's section (`Save/LawSaveTest`);
  - other rows go into `LawSystem.localLedger`, which a new world or a jump clears.
- **Fines and bounties**:
  - a fine unpaid past `fineGraceS` becomes a bounty;
  - a bounty decays by `decayPerDay` each day without an offence, once a day has passed since the last.
    A row with nothing owed goes.
- **Status** (`LawLedger.status`): clean, fined, wanted (a bounty past `wantedBounty`) or hunted (past
  `huntedBounty`).
- **Paying** (`LawLedger.pay`): a fine in the realm; a bounty at 1× in the realm or `payoffFactor`× outside.
- **Standing**: a written crime lowers the player's standing with the realm by the crime's cost, and by
  half of that with the realm's liege.
- **Telling**: every written offence is an `Offence` world event (offender ship, owner key, realm, crime,
  fine and bounty).
- **Clocks**: times are economy seconds (`MarketplaceSystem:now()`), saved and continuous across jumps.

## Reputation (L2)

`Reputation` (`Modules/Factions/Managers/Reputation.lua`) reads the player's standing with a realm as
a level. The levels are data, in `StandingDefs`:

| Level | Standing | Market tax | Docking |
|---|---|---|---|
| Hostile | below −0.6 | ×2 | refused |
| Unfriendly | −0.6 to −0.2 | ×1.5 | yes |
| Neutral | −0.2 to 0.2 | ×1 | yes |
| Friendly | 0.2 to 0.6 | ×0.75 | yes |
| Allied | 0.6 and up | ×0.5 | yes |

- **The realm** is a station's faction's liege, or its faction. Its standing is kept by history faction
  id. A realm the history doesn't know has no standing: it reads as Neutral and asks for none.
- **Prices** (owner's answer 8):
  - The market tax changes for the player and their fleet only: `MarketplaceSystem:standingPercentFor`
    is levied with the tax. Market prices stay the same for everyone.
  - The order form shows it as a line of its own beside the market tax, for example "Standing markup
    +1.0 % (Unfriendly)" or "Standing discount -0.5 % (Friendly)".
- **Docking** (owner's answer 9):
  - A station refuses the player at Hostile, or while they are wanted or hunted in its realm
    (`Reputation:refusal`).
  - The HUD line gives the reason, and a card tells it at most every 30 s.
  - A black market (a den's fence) turns no one away.
  - The Global market plots no course to a station that refuses the player, and says why.
- **The player's own stations** (theirs, or a chartered player's faction's) never refuse them and add no
  standing markup, whatever the player's standing with the liege.
- **The player's fleet**: the planner's snapshot marks each station that turns the player away
  (`Refuses`) and each ship of theirs (`Flag.Player`). `JobPlanner`'s `closedTo` then keeps their ships
  from planning trades there. The stations are looked up only when the player has ships thinking.
- **Contracts**: security work (patrol, sweep, escort), and a haul or recovery worth `valuableHaul` in
  fees on the units it still wants, need Friendly standing with the issuer's realm
  (`Reputation:mayServe`).
  - The units are the contract's own, so the answer is the same for every ship. A sale is judged on the
    units wanted before it, so filling a valuable haul in one sale doesn't get around the standing.
  - It is checked in `ProjectMethods.mayTake` for the player's ships. So the contract is left out of
    `PlayerContracts:open`, and also pays no fee at a sale or in the order form's estimate.
  - Security work already taken is paid out whatever the standing is by then.
  - The player's own contracts, and their faction's, ask for no standing.
  - The planner's snapshot marks such offers `Barred` (hauls, patrols, sweeps), as it marks stations
    `Refuses`, so the player's fleet doesn't plan them either.
- **Warships** (`ShipTrust`, the levels in `StandingDefs.shipLevel`): a realm sells them to those it trusts.
  - The player needs Neutral standing for a bomber or a corvette, Friendly for a frigate or a destroyer, and
    Allied for a cruiser or a battleship. Any other ship asks for none.
  - A shipyard sells for its own realm. In a system without one, where ships come from afar, the realm that
    holds the system decides. Unclaimed space and the player's own shipyards ask for nothing.
  - The Shipyard screen shows a ship the realm doesn't sell yet with the standing it takes, and a Build ship
    or Fleet task for one can't start. Ships owned stay, and so does an order that has begun, when the
    standing falls.
  - Any other owner buys no warship from an enemy of its faction.
- **Standing rises with paid work.** Every contract or bounty paid to the player
  (`ProjectManager:pay`, `payContract`) raises it by `gainStep` per `gainPer` credits, at most `gainMax`
  per payment, and the realm's liege by half as much. A whole contract finished (a bounty, a patrol, a
  sweep, an escort, a rescue, a scouting trip, a picture, the last of a wreck's cargo) raises it by at
  least `jobGain`, so some twenty small jobs make a Neutral realm Friendly. Goods paid by the unit (a
  haul) count their credits only, or selling one at a time would be twenty jobs. A bounty counts
  as the share of a job that the player's ships did of the damage, and a patrol cut short as none. Money that is the player's
  own (their projects, their faction's) earns none. Crimes lower it (L1), and so do kills (the live
  history).
- **The Factions screen** has a "Your standing" column: the level and the number, and the legal status
  (fined, wanted or hunted, with the sum).

`Player/ReputationTest` checks all of it in a Galaxy game.

## Lawlessness in the history (L7)

The law starts from the history. Each system has an `order` and a `piracy` there, and havens and
pirate realms ([history](history.md#order-and-piracy)):

- lawless space costs its holders output, makes trade through it dearer, and is harder to settle;
- factions pay for security where it pays back;
- havens rise in lawless space no one holds, become pirate realms that keep order inside and raid
  outside, and leave dens to find when they fall.

## Live lawlessness (L8)

The live system starts from the history's order and piracy, and writes back what happens in it.

- **From the history** (`Seeder`, `LawlessnessSystem:enter`), each time the player comes to a system:
  - Marauders by its piracy (`LawlessnessConfig.piratesAt`, `piratesLeast`, `piratesMost`), with a den to
    sell at: none in a quiet system. In a pirate realm's own system they are the realm's fighters.
  - Danger hotspots (`ThreatSystem`) at its busiest gates and on the lanes between its stations, as many
    and as dangerous as its piracy calls for. They halve like any danger. A load seeds none.
  - Each faction's defense budget: the share of its tax there that its history spends on the system's
    security, between `defenseFloor` and `defenseCap`.
  - The history's pirate realms are written into the books of the realms next to them, once each: they
    start wanted there. The player starts with a clean record.
- **A station's level** (`LawlessnessSystem:levelOf`, 0 to 1; the sum is `Lawlessness.level`):
  - It starts from the system's `piracy × (1 − order)`.
  - Threat at the station and danger round it raise it, up to `threatShare` of the way to lawless.
  - Patrols near it lower it, by up to `patrolShare`.
  - One pass over the stations every `passS`, a few a frame, one spatial query each. Reading a level is one
    table lookup.
- **Back to the history** ([strategy](strategy.md#signals)): raids, crimes and marauders destroyed
  (`law.raid`, `law.offence`, `law.cleared`) move the system's order and piracy on the live history's tick
  and as the player leaves. A player who clears a system leaves it more orderly. In a pirate realm's own
  space, destroying its ships lowers piracy but brings no order.
- **The map.** Its Security mode and the overview's Security section show the order and lawlessness of now,
  derived again each time the map opens (the player's system: the live level). The section tells the
  system's last lawless eras: "Fell to raiders in 1840, cleared by the Vuweis in 1910".
- **Saved**: order and piracy with the history, threat with the factions. Levels are reckoned again.

`Strategy/LawlessnessHandoffTest` checks it over three jumps, a save and a load.

## The price of risk (L9)

What a station's level costs, all in `Lawlessness` and `LawlessnessConfig`:

| what | at full lawlessness | read by |
| --- | --- | --- |
| the station's asks | +25 % (`askPremium`) | `MarketMakerSystem:repost`, each time it posts |
| its bids | +10 % (`bidPremium`) | the same |
| the fee of its haul contracts, and its cap | twice (`freightPremium`) | the same, and `ProjectMethods.feeCap` |
| the share a new crew asks | half as much again (`hazardPay`) | `PeopleManager:shareOf` |
| a faction's defense budget | 40 % of its earnings (`lossShare`), capped at 10 % | `SpawnerSystem:weighDefense` |

Premiums stay under the market maker's own limits ([economy](economy.md)), so a chain that can't pay for
the risk goes on trading at what it can pay. They follow the level: once patrols have cleared the raiders,
the threat halves every three minutes and the prices with it. Marauders keep no defense budget.

`Economy/RiskPricingTest` checks all of it.

## Pirate realms (L10)

A haven that grew into a state in the history ([history](history.md#order-and-piracy)) is, in the live game,
marauders that govern. `PirateRealmSystem` runs it while the player is in a system it holds; the sums are
`PirateRealmConfig`'s.

- **Tolls.** Its gates charge by their size; all others are free. A crossing costs the dearer of the link's
  two gates (`GalaxyGates:tollOf`), so coming and leaving cost the same, and it asks the history who holds
  each end at the time: a realm that rises while the game runs takes its toll at once. The [action line](player.md#the-action-line) says it as the ship nears the gate, and as it comes out of
  one, for going straight back; crossing pays it to
  the realm: to its leader when it is in
  the system, else into its treasury in the history. Who has less pays what they have: a gate strands no
  one. Only the ship the player flies pays; ships that follow it through and all other traffic cross free.
- **Protection.** On coming to its space without a pass, the player is hailed, and for a while one key pays
  over the radio ([calls](player.md#calls), `ProtectionCalls`). At any of its stations the Factions screen
  sells a pass too: `passFee` for `passS`, and paying again adds to it.
  - The pass is `flags.protectedUntil` in the holder's row of the realm's books, so it is saved, and runs on
    while they are away.
  - In its own space its raiders pass by a holder's ships (`PirateRealmSystem:spares`, one table lookup in
    `CombatAgentSystem`'s choice of prey), and let go of prey that has just paid. They demand nothing of
    them either ([surrender](surrender.md)), and lay no lures for them. Outside it they raid everyone.
  - Holder and realm, an independent player's ships among them, are at truce there while the pass runs
    (`FactionManager:setPeace`): neither's guns,
    stations or drones pick the other's ships, no other faction's admiral orders an attack on the other,
    and its raiders gather on no convoy of a holder's. Who shoots all the same is shot back at, and a realm
    that hunts a holder for its crimes keeps hunting.
  - The player may order their ships to attack or assault the realm all the same. The order ends their pass
    there, and their faction's, with no refund, and the truce with it (`PirateRealmSystem:endPlayerPass`),
    and says so (`PlayerFleet:passNote`). An order on any other side leaves the pass alone.
  - The other factions there buy theirs by the same rule, at the same price, when raids would cost them more.
- **Its law.** Every side is its enemy, yet in its own space it keeps the peace: attacks on its ships by
  independents and the player are crimes there (`keepsPeaceWith`), as are those on independents, with fines,
  bounties and hunters like any realm's. The states at odds with it are at war, and commit none. It keeps no
  books on its own raiders. It bans no goods. A ship its raiders or guns hit first may fire back, armed or
  not ([self-defence](factions.md#self-defence)), and that fire is no crime.

`Factions/PirateRealmTest` checks it over a gate there and back, a save and a load.

## Police and fines (L3)

An offender a realm wants (a bounty past `wantedBounty`) is **hunted**: the realm's ships treat that
owner's ships as enemies, whatever the factions' relations.

- **An owner-level override.** `LawSystem` makes `FactionManager.hunts` from the books when a row changes
  (and every `tickS`): each wanted offender's weapons' teams, hunted by the realm's factions in the
  system (the realm and those sworn to it, but never the offender's own faction). `teamsHostile` reads it
  first, one table lookup per team pair, inside the weapons' per-frame memo.
- **The player's teams.** An independent player's ships have teams of their own so the hunt can single
  them out: `PLAYER_TEAM` for the ship they fly, `PLAYER_FLEET_TEAM` for the rest. The flown ship is a
  target (it gets a `Targetable` as a chartered player's ship does), but only of those hunting the
  player; the fleet's ships stay an independent's (marauders' enemies). A chartered player's ships fly
  their faction's team. A load gives the player's ships their teams, as targets and as shooters, once it
  is known who the player is (`FactionManager:enlistAll`).
- **Enemy or target.** `teamsHostile` says who is an enemy, which is what a ship in the line of fire is
  asked (marauders shoot past the player's ship, a neutral realm holds its fire); `teamsEngage` says whom
  a weapon picks as its target, and spares the player's ship but from its hunters. That ship's missiles
  have a team of their own (`PLAYER_SHOT_TEAM`), any faction's point defense takes them, and its drones
  fly for the fleet's.
- **Patrols and guards engage through the code they already run.** `CombatAgentSystem` picks and keeps
  enemies by `FactionManager:engages` (a faction's enemy, or an owner it hunts); a target no longer an
  enemy is let go at its next decision, so a paid bounty stops the chase. Far ships (`DormantShipSystem`)
  ask the same.
- **No crime in the chase.** A hunter's hits on the hunted are no crime (`LawSystem:isCrime`) and don't
  sour the two factions (`FactionSystem:onHit`), so a paid bounty ends it; the hunted firing back is a
  crime. Fire between ships of one owner or one faction never is.
- **Paying.** A fine is paid at the realm's stations, which hail the player on docking: "X hails you:
  you owe it 300 cr". Everything owed there (a fine, a bounty short of wanted) is settled at its sum. A
  bounty is paid off at a station outside the realm at the realm's `payoffFactor`. The docked Factions
  screen lists what can be settled at the station, each with a button (`duesAt`, `settle`); the credits
  go to the station's owner and are booked as "fines".
- **Notices.** A card "WANTED" when a realm starts hunting the player, and a line high on the HUD while
  it lasts: "Wanted by the Heivrei Syndicate (1,800)".

`Factions/PoliceResponseTest` checks it in a Galaxy game: a guild's patrol leaves the player alone,
a fine for hitting its hauler, a bounty for destroying it, the patrol engaging, and the pay-off that
ends it.
`Factions/LawTeamsTest` checks who is whose enemy and target, the teams after a load, and a chartered
player whose liege hunts them.

## Bounties and hunters (L4)

A bounty is money on an offender's head, paid to those who destroy the ship it flies. Past
`huntedBounty` the realm also sends hunters after the player.

- **Owner-keyed bounties.** `SecurityProjectSystem` opens a Destroy project for each offender a realm
  here wants (`LawSystem:wantedHere`): the player, a pirate captain, a raiding faction. Its target is
  the ship the offender flies here: the player's own ship, else the ship whose offence made it wanted,
  as long as that lives. The realm's leader funds it with the bounty and tops it up as the bounty grows,
  but never sets more aside than stays in the account, which also buys the realm's ships. What is set
  aside stays when the bounty decays, so an old bounty can pay more than is still on the head. It has no time limit and moves to the offender's new ship when the offender
  changes ships; a target just destroyed stays until its bounty is paid. It ends, the escrow going back, when the
  bounty is paid off, decays or is given up, or when the offender is no longer here. The job board
  shows it like any bounty, so captains and the player take it; the player isn't shown the one on
  themself.
- **Pay by damage share.** Every Destroy project's target, a hotspot attacker's too, has its hits
  counted (`SecurityProjectSystem:sharesOf`): the damage each ship did in the last `shareS` (60 s) before
  the kill. The escrow is split by those shares among the ships that may take it; the player gets a card
  with their share. An offender's bounty is then claimed: it ends in the books (`LawSystem:claim`).
- **Hunters** (`HunterSystem`). A realm that hunts the player keeps a record of its hunt: in the
  history's books (`model.player.hunts`, saved with them), or the system's for a realm the history
  doesn't know.
  - A wave (`HunterWaveDefs`: two fighters, then a frigate with a corvette, every third a heavier wing)
    musters at the realm's capital for `musterS`. Then it travels toward where the player was last seen,
    `jumpS` a jump.
  - In the player's system it comes out of the gate it came through, as one wing of the realm's own
    designs, its weapons on the player's ship. The realm's leader owns it; a realm with no faction here
    visits, as a war front's enemy does. A card says "Its hunters have entered the system".
  - When the player jumps away from it, its survivors follow through the same gate `followS` later. In a
    system without the player it waits until the player is seen again (a new offence) or comes back.
  - A wing lost to the last ship: the next wave musters after `waveIntervalS`, also when the player
    jumps away at once.
  - Until it reaches the player's system, a hunt is a few numbers, checked every `tickS`.
- **Ending a hunt.** Paying the bounty off (outside the realm, at `payoffFactor`), or its decay below
  `huntedBounty`, calls the wing off: it stops chasing and stays a plain patrol of the realm's, which the
  cleared hunt (L3) no longer turns on the player. The realm also **gives up** once the hunters it lost
  are worth more (`HunterWaveDefs.worth`) than the bounty it began for. Then it forgives the bounty, with
  the offences its witnesses have yet to report, and calls the wing off.

`Factions/BountyHuntersTest` checks it in a Galaxy game:
- killing a realm's ships raises the bounty past `huntedBounty`;
- hunters of its designs come out of a gate, close in, and follow the player through a gate;
- a save mid-hunt keeps the hunt and its wing;
- paying off outside the realm calls them off;
- a pirate's bounty is split between the player and a patrol by their damage.

## Next steps

- L5–L6: contraband and scans.
