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
in the history are forgotten; nobody quits or changes sides.

## Cost

A step is a pass over the factions; a leader's thought is a pass over the systems they hold and the links of those.
Only a faction whose year is up, or whose wars or goals changed, thinks.

## Tests

`Strategy/StrategyModelTest` steps the same start by a year, a tick and a tenth of a tick (`stepping`).
`Strategy/CareersTest` checks the rules above on a small galaxy, `Factions/OfficersTest` the officers in the live
game.
