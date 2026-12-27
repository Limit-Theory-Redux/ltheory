# Leaders, officers and careers

The people who run a faction decide what it does, and what they did decides who runs it. The rules are plain
data and numbers in `Shared/History`, so the history steps them for every faction of the galaxy, and the live game
can go by the same ones.

## Careers

`Careers` holds the posts (leader, admiral, governor, captain, mate, hand) and how one fills them:

- **A record** is a person's experience by field (war, trade, industry) and the **trust** in them.
- **Who gets a post** (`pick`, `score`): the best by their fit for it, the trust in them and their loyalty. The
  one who picks weighs these by their own character (`Character`).
- **How a goal ends** (`settle`) moves the trust in the one who had charge of it: reached and held raise it, failed
  lowers it. Under a limit they are relieved (`relieved`), sooner under a harsh leader than under a fair one.
- **Experience tells** (`edge`): it adds to the strength of the ships an officer leads, less with each year.

## Strategy

`CivStrategyProcess` is a process of the history like the others: on the same steps, saved with the model, its chances
drawn from its subjects' own streams.

- **Goals.** At war a leader sets at most two goals (`faction.plan.goals`) among the systems the faction holds or
  borders: to hold one of its own an enemy fleet came into, or to take one of the enemy's that is worth it for the
  odds. A bold leader takes worse odds. They think once a year, and at once when a war or a goal begins or ends,
  or when enough news of losses comes in from the live game ([strategy.md](strategy.md#signals)).
- **Officers.** Each goal has an officer (`faction.officers`, at most five), whose experience is an edge in the
  battles there. They may fall in battle.
- **War.** Tension gives the reason for a war. Whether to start it is up to the two leaders (`willing`), by the
  odds, the wars they are already in and their character. One who declines is asked again after a year.
- **The leader's safety.** A leader lives in the safest place the faction holds (`faction.seat`), with a larger
  garrison; the better guarded, the rarer an assassination succeeds. When the seat falls they flee or are killed.
  Nothing else protects them.
- **Succession.** Without an heir the best officer follows, or an outsider when there is none.

## In the live game

`OfficerSystem` (`Modules/Factions/Systems`) keeps the history's leaders and officers and the people of the system
the player is in as one: the same name, character, record and fate in both.

- **At home.** Each faction with a station in the system has a governor living at one; a leader lives where their
  faction has its seat. The target panel names them. A careful governor spends more on guards, a bold one less
  (`guardShift`), and they learn from the projects done under them.
- **In command.** A war fleet that comes in is led by the officer the history gave the system to, from its largest
  ship ([admirals](factions.md#admirals)). One sent to take the system asks for less than one sent to hold it.
  Whoever takes the fleet over in the game goes into the history as an officer, in charge of that goal: a fighter
  pilot can rise to admiral, and be met again elsewhere.
- **Relief.** An officer whose goals failed too often loses the fleet to the best of its captains and stays the
  captain of their ship.
- **Learning.** The crew of a ship that destroys another gains experience of war, its captain the most.
- **Hiring.** A new ship is manned by the best of the faction's free people, as its leader weighs them (`pick`).
- **Death.** Each person aboard a ship or station that is destroyed may die (`Config.game.people.deathChance`), the
  same for everyone, a leader and the player's crews too. The history has the dead as dead: another leader
  follows, another officer gets the goal. Someone who worked for themselves leaves what they own to an heir.
- In the live system only the live game decides who dies in battle.

Not yet: people move between posts without flying there; captains and admirals who leave the system without a place
in the history are forgotten.

## In a realm's service

A captain can serve a realm for pay, the player and the independent captains by the same rules (`Commissions`,
`Config.game.commissions`). A commission is a [project](projects.md) of the realm's leader, open until the captain
resigns or is discharged, so what they are owed is paid from the realm's own account. What it can't pay it owes.

| Rank | Asks for | Has |
|---|---|---|
| Pilot | the realm's trust above the limit at which any officer is relieved | orders, and pay for each one carried out |
| Wing leader | experience of war `wingAt`, trust `wingTrust` | ships of the fleet lent to them: `wing`, from `squadronAt` on a squadron |
| Admiral | experience of war `admiralAt`, and clearly the best score of the fleet's captains (`AdmiralSystem:compete`) | the fleet of the system |

- **Trust** goes the way of any officer's (`Careers`): an order carried out raises it, one failed or refused lowers it,
  and an enemy destroyed raises it (`Careers.earn`). Under the limit each further failure costs a rank, a pilot's the
  commission. Nothing else is lost by it.
- **Pay** is by rank for an order (`pay`), and `killShare` of the worth of each enemy ship destroyed. Raiders are no
  enemy of the realm in this: they have their bounties.
- **Lent ships** stay the realm's (`ServiceComponent` says who leads them and whose orders they take). A leader gets
  them out of the fleet, never its admiral's ship and never more than half of the fleet, and gets others for those
  lost while the fleet has any. They go back when the rank, the service or the fleet's stay here ends.
- **Independent captains** in an armed ship take service with a realm at war here, one every `signUpS` and `perRealm`
  at most, the bold ones. They are its members meanwhile, leave with the war, and stay behind when its fleet goes home.

### The player

`PlayerCommission` is the player's side of it.

- **Joining** is on a station's [Factions screen](docked-screens.md), with a standing of `standing`, not wanted there,
  one realm at a time. Resigning is free, at any time. Without a commission nothing changes for the player.
- **Whose enemies.** The realm's enemies are theirs, and the player's ships are targets of its enemies
  (`FactionManager:setService`, `sideOf`), without a change to any relation. It ends with the service.
- **Orders** are the admiral's plan as a [mission](missions.md#the-first-missions) (`CommissionMissions`): "Admiral
  Orsa: defend Teyl Yard". One against the enemy comes at once and takes the place of any other, one of peace waits
  `restS` after the last. An order is failed after `orderS`, refused by dropping it, and not given again while the
  admiral's plan stays the same. It is lifted for nothing when the plan changes.
- **The lent wing** is in the player's fleet ([player.md](player.md#the-fleet)): it follows, fights and has its groups
  like ships of their own, but can't be sold, swapped, renamed or given work.
- **Admiral.** The player tells the fleet what to do (`directFleet`): the digit of an empty group, held, opens its
  wheel with attack, defend, hold and patrol. The plan stands until they give another. Its captains carry it out as
  they would any admiral's, and the history has the player as its officer in the system, whom it neither kills nor
  sends elsewhere (`CivFigure.player`).
- **Ships.** A realm's shipyard sells a wing leader frigates and its admiral battleships as well, at any standing
  (`ShipTrust.rankKinds`).
- **A faction of their own** swears to the realm as the player joins, if it is sworn to no one (the screen says so
  above the button); one sworn to another realm can't. Declaring independence ends the service and costs trust.
- **Other systems.** The service goes on wherever the player is. Where the realm has no fleet they are on leave. On
  leaving, the lent ships and the fleet's command stay behind, and the player has them again when they are back; an
  order against the enemy they fly away from has failed.
- **Death** ends it at any rank (`onPlayerDied`), and whoever the player goes on as starts without any trust. A
  captain who served a realm leaves its service and the post they had in it (`onPlayerWentOn`).
- The realm, the rank, the pay owed, the order and what each realm thinks of the player are saved
  (`player.commission`).

## Cost

A step is a pass over the factions; a leader's thought is a pass over the systems they hold and the links of those.
Only a faction whose year is up, or whose wars or goals changed, thinks.

## Tests

`Strategy/StrategyModelTest` steps the same start by a year, a tick and a tenth of a tick (`stepping`).
`Strategy/CareersTest` checks the rules above on a small galaxy, `Factions/OfficersTest` the officers in the live
game. `Factions/CommissionTest` takes the player through a career in a realm, from joining to being discharged, with a
save and a load and a trip to another system on the way (`LTHEORY_COMMISSION_SHOTS=<dir>` for pictures).
