# Surrender and capture

A badly beaten captain can give up instead of dying (`SurrenderSystem`). There are three actions, the same for
the player and every captain:

| Action | Who | What happens |
|---|---|---|
| **demand** (`demand`) | the victor | asks a beaten ship for what it has to give |
| **give up** (`giveUp`) | the beaten ship | stops, holds its fire and hands it over |
| **take over** (`capture`) | the victor | takes a ship given up, from within `boardM` |

The player does all three with the [Calls](player.md#calls) key. The rules' numbers are data:
`Rulesets.Combat.Surrender`.

## What is asked for

`termsFor` decides by how beaten the ship is:

- at `shipHull` of its hull and armor together (`ShipFit.leftOf`) or less, the ship;
- above that its cargo;
- with an empty hold a share of its owner's credits, between `payMin` and `payMax`; the ship when they have less.

The ship the player flies is never asked for, only cargo or credits: a player without a ship has no way to go on.

## Who gives up

A captain gives up what is asked for when they are afraid enough (`fearOf`, against `yields`). Fear is counted in
points:

- the share of the hull and the armor lost, 0 to 100;
- the odds: `perShip` for each armed ship more on the other side within `oddsM`, or fewer, up to `oddsMost`;
- `unarmed`, for a ship without weapons;
- how the captain is (`RadioVoice.manner`), and whom the ship belongs to.

At `lastHull` or less a captain may give up the ship unasked, at a higher fear. Only captains who choose their work
give up (`EconomyAgentComponent`): bounty hunters and the ships of a war fleet ([admirals](factions.md#admirals))
fight on.

## Who demands

- **The player**, of their target, once their side hit it in the last `hitS`.
- **Marauders**, of any ship they shot down to `demandHull` of its hull and armor, the player's included. They hold their
  fire until the answer.

A captain answers after `answerS`; the player has `playerAnswerS`. Silence is a refusal, and so is firing on,
whatever the shots hit; the player has `triggerS` to let go of the trigger. Marauders ask a ship once, then not for
`spareS`; the player may ask again after `againS`.

## The truce

From giving up until it is over, a ship is under truce (`FactionManager:setTruce`). Its team is `TRUCE_TEAM`, no
one's enemy, so no guns pick it and its own are silent. The fights it was in end, orders to attack it are lifted,
and raiders look for other prey.

- **Cargo or credits**: the ship stops, drops the cargo in a canister or pays, and has `leaveS` to get away. A
  marauder flies to the canister and takes it; the player picks it up.
- **The ship**: it waits `waitS` for the victor to come. Left alone, it is free.

The victor who keeps firing, past a few stray hits (`strayHits`, after `settleS`), breaks the truce: it is an
assault between enemies too, and that ship gives up to its owner no more for `faithlessS`. The player who fires
on under truce breaks it as well.

A jump ends every truce: the ship flown, and the fleet ships that jump along or stay behind, are on their own
teams again.

## A ship taken over

- It is the victor's owner's. Its crew stay aboard and work for them; a captain who owned the ship becomes an
  employee. Its job, contract and orders end.
- The player's prize follows them in the [fleet](player.md#the-fleet).
- A bounty on the ship goes to whoever took it.
- It keeps the look its builders gave it, also in a save (`SpawnerSystem:keepStyle`).

## What it does not do

A surrender or a capture changes the ship, its captain and crew, who owns it, the law's books and the relations of
the two sides. No other captain grows stronger, gains a rank or remembers it. Others only leave the ship alone
while its truce lasts.

## The law

What was taken is a crime ([law](law.md)): theft for cargo or credits, piracy for the ship. It is none against an
enemy, in self-defence, or when a realm here wants the ship's owner. This is settled when the ship gives up,
since the truce ends the fight. A crime also costs the goodwill of the ship's faction and counts as a
[threat](factions.md#threat-and-fighting-jobs), as a raid does.

## Cost and saves

A hit costs a few table lookups, and a beaten ship is looked at once in `lookS`. Only the surrenders under way are
walked, once in `tickS`. The ones with a truce are saved, with who broke one (`factions.surrender`); a demand not
answered yet lapses.

`Factions/SurrenderTest` checks it in one Galaxy game, with a save and load while a ship waits to be taken over.
`Factions/BreakOffTest` checks that a warship's armor counts as its hull does.
