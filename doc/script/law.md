# Law and crime

Law is left to the factions: a realm wants its space safe, for its own sake and for its trade. It
keeps books of who broke its law, with fines and bounties, apart from its standing with each and from
the relations between factions. Plan: issue #884 (steps L1–L10); this page grows with each step.

**Done: L1, the offence feed and the books; L7, lawlessness in the history.**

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

- `crimes`: assault, murder, station attack, station destroyed, theft (a raid), contraband and false
  distress. Each has a fine, a bounty and a standing loss, times the kind's `strictness`.
- `enforces`: "realm" (its own and its sworn factions' ships and stations, and independents in the space
  it governs), "stations" (its own stations, and its ships within its witness range of one), or
  "none".
- `payoffFactor`, `decayPerDay`, the stray-shot tolerance (`toleranceHits` in `toleranceS`), the witness
  range (`witnessM`) and `reportDelayS`, the fine's grace (`fineGraceS`), and the wanted and hunted
  thresholds.

Empires and kingdoms are strict, unions middling, corporations and guilds lax and only at their own
stations. Marauders, and space nobody governs, enforce nothing.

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
- **Cost**: a hit between enemies, most hits of a battle, costs two table lookups (is the pair watched)
  and the walk up to both factions, and makes nothing. A crime's hits cost a lookup of the realm and
  its law, and count in a table the pair keeps. One query per offence. Nothing per ship per frame.

## The books (`LawLedger`)

The books are plain data with no entities, in shared code, and tested headless (`Factions/LawLedgerTest`).

- **Rows** are keyed by offender and realm. Each holds `fine`, `fineAt`, `bounty`, `lastOffence`,
  `lastSeen { system, at }`, `knownHulls` (the last 4 ship names), `offences` and `flags` (for later
  steps).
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

## Lawlessness in the history (L7)

The law starts from the history. Each system has an `order` and a `piracy` there, and havens and
pirate realms ([history](history.md#order-and-piracy)):

- lawless space costs its holders output, makes trade through it dearer, and is harder to settle;
- factions pay for security where it pays back;
- havens rise in lawless space no one holds, become pirate realms that keep order inside and raid
  outside, and leave dens to find when they fall.

L8 hands this to the live game and back.

## Next steps

- L2: standing levels read in prices (a markup line), docking and contracts.
- L3: patrols engage the wanted; fines are hailed at docking.
- L4: bounties and hunters (#764).
- L8–L10: hand-off to the live game, risk prices, pirate realms.
- L5–L6: contraband and scans.
