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

## Cost

A step is a pass over the factions; a leader's thought is a pass over the systems they hold and the links of those.
Only a faction whose year is up, or whose wars or goals changed, thinks.

## Tests

`Strategy/StrategyModelTest` steps the same start by a year, a tick and a tenth of a tick (`stepping`).
`Strategy/CareersTest` checks the rules above on a small galaxy.
