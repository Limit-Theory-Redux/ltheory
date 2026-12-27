# Battles

When fleets meet in the player's system, the game says so: there is a battle, these are its sides, this is
how strong each is and who is winning. The maps show it as crossed swords, as far as someone could have told
the player. Nothing is staged: a battle is what the ships are already doing, and finding it gives no ship an
order.

- `Shared/Combat/BattleSides.lua`: who fights whom, from the single fights.
- `Shared/Combat/CombatPower.lua`: how strong ships are, and how a fight stands.
- `Modules/Factions/Systems/BattleSystem.lua`: the battles that go on (all of them).
- `Modules/Player/Managers/BattleReports.lua`: what the player knows of them.
- `Modules/Player/Managers/FleetOdds.lua`: how the player's ships compare with an enemy before a fight.
- `Modules/Map/MapBattles.lua`: what the maps show.
- `Modules/Map/MapBattleWindow.lua`: both sides on the Command screen: beside the mark, and in a window.
- `Config.game.battles`: the limits, times and ranges.

## What a battle is

A **fight** is an armed ship within `engageM` of the armed ship it is after (`CombatAgent.target`), or a hit
in the last `hitS` seconds. The hits bring in the player's guns and a station's. A raider and its unarmed prey
are no fight.

Ships that fight each other, directly or through others, are one group, and groups of the same factions
within `joinM` of each other are joined. Which fleet, wing or project a ship came with doesn't matter.

A group is a **battle** from `minShips` ships, with `minSide` on each of its two main sides. It then stays one,
however few are left, until nobody has fought for `calmS`. A battle keeps its number while most of its ships
stay in it. There is no upper limit to its size. `BattleBegun` and `BattleEnded` (`WorldEvents`) tell of it.

## The sides

A ship flies for its faction, a vassal's for its liege, the player's ships and faction for the player, and a
ship of nobody for itself. The two that fight each other most begin the two main sides. Every other joins the
side whose enemies it fights or is hostile to. One that is against both sides stands alone.

## Strength

A ship brings two things: the damage a second its weapons deal, and how much it can still take (hull, armor,
shield, and what the shield recharges while it is under fire). Both are read from the ship as it is, so a hurt or
badly armed ship counts for less.

A side's strength is

    sqrt(damage a second × share of the shots that hit × what it can still take)

each summed over the side first. This is Lanchester's square law for ships that can choose whom they shoot at:
the product decides who wins, so its root grows evenly with the number of ships. Twice the ships are twice as
strong, and a frigate can be compared with a wing of fighters. The share that hits depends on the enemies'
sizes, as small ships are hard to hit (`CombatPower.hitOn`). A large ship with a narrow hull is hit less too
(`hitNarrow`): from the range large ships fight at, heavy bolts scatter wider than a destroyer is.

A ship's point defence counts only against the enemies it would pick: those one of its guns can bring down in reasonable
time (`CombatPower.canKill`, [weapons.md](weapons.md)), by how much of the enemy they are.

The **balance** is the first main side's part of the two squares. How it **stands** (even, ahead, far ahead)
goes by the balance and by how it moved in the last `trendS`: a side that is even but losing ground is behind.

Ships that are after an enemy in the battle but still farther than `engageM` are counted as arriving. Ships
lost are counted for their side.

## What the player knows

| How | What they get |
|---|---|
| a ship of theirs is in it, or their sensor identifies most of it | the strengths, live |
| their sensor makes out what most of its ships are | a guess, live |
| a station or ship within `witnessM`, not a marauder and not their enemy, tells of it | a guess and its age |
| none of these | nothing: no mark |

"Most" is `seenShare` of the strength. A guess is a range, off by up to `guess` either way. A witness tells
again after `reportS`. The first report also comes over the radio when the witness is near enough. When the
player's own sight of it ends, the panel says how long ago that was, until a witness tells more. When nobody
tells more, the mark fades and is forgotten after `forgetS`. So a fight between two marauder bands far
from everyone stays unknown until the player finds it.

A report also keeps how the balance went each time it was told, and what the ships the player saw in it are. What
its ships are like (`BattleReports:detail`: kinds, hulls, shields, damage a second) is read only while someone looks
at it. All of it needs the player's own sight; from a guess they get the kinds their sensor makes out, and from a
witness nothing more than the strengths.

## Before a fight

`FleetOdds` compares ships of the player's with an enemy they could be sent at. It is the sum an admiral does for
theirs, with the same ranges (`Config.game.admirals`): the target and the enemies within `placeM` of it that would
fight for it, against the ships as they are. A station counts with its guns and the part of its hull they last for.

- What a ship or station of the player's has within `sightM`, or their sensor identifies, counts as it is.
- What their sensor only classes makes the sum a guess, with the same error as a battle's.
- What nobody made out is left out. When that is the target itself, the strength is unknown.

For ships sent into a battle it adds the side they would help. The answer is one of five words, from clear loss to
clear win, by the same limits as a battle's standing. It is a comparison of strengths, not a promise: help that is
on its way, or that nobody saw, doesn't count.

## On the maps

- **The map**: crossed swords where it is, in every mode. Selected, the panel shows both sides with their
  strengths, a bar of the balance, who is ahead, and how old the report is. The autopilot flies there.
- **Command**: under each battle's swords a plate with both sides' names and strengths and the balance, the
  player's or the friendlier side at the left; a guess shows its middle with a "~". A click on it opens the window,
  as does the button in the battle's card.
- **The window**: the strengths and who is ahead, how the balance went, shields and hulls, damage a second, ships,
  losses and help on its way, the kinds of ship on each side, and the player's own ships, which a click picks. Its
  buttons show the battle on the map, pick the player's ships in it and send others. When the battle ends it stays
  as it was last known, until it is closed (the cross, or Escape).
- **Before a fight**: pointing at an enemy or a battle with ships picked tells how they compare. The menu's attack
  rows and a drag onto an enemy say the same in a word, and a wing's card has its strength.
- **Command, Threat**: also the ships, those arriving and lost on each side, how the balance moved in the last
  minute, and the player's ships in it. The legend counts the battles.
- **Sending ships**: while the player sees an enemy of theirs in the battle, the panel's button orders the
  ships picked, or else all their armed ships, to attack the one nearest its middle.
- **The galaxy, Security**: systems within two jumps where fleets at war are, by the history, with roughly how
  many ships each has.

## Cost

A look at every fighting ship's target every `tickS`, `lookPerFrame` ships a frame, and the sums only for
ships in a fight. A ship's weapons are added up once, when it is new to a fight, for about `newPerFrame` ships a
frame. What share of the shots at a side's enemies lands is reckoned once for all its ships
(`CombatPower.strength`). Witnesses are looked for only when a battle has no recent report. A comparison before
a fight is kept for a second, and the ships near a target come from the contact index.

## Checks

`Factions/BattlesTest`: the sums alone, and a battle in the running game from its beginning to its end: what the player
knows of it at each step, what the window reads, and how their ships compare with one of its sides.
