# The Black Flag: a pirate faction of your own

The second way to found a faction. The lawful charter wins systems with
contracts, trade, relief and stakes (`doc/sovereignty-influence.md`); the
Black Flag wins them with fear. Both run on the same influence shares and
the same claim, so a pirate's territory sits on the same map, contest and
border war as everyone else's.

## Infamy

`Modules/NPC/Infamy.lua`, `Config.game.infamy`. The player's name among
the pirates: it only grows (a career, not a standing).

| Earned by | Hook | Amount |
|---|---|---|
| Crimes | `Wanted:crime`: each heat it raises | `perHeat` 1.0 (a kill 35, a security kill 50, a cargo demand 25) |
| Fencing | the hideout fence, per 1000 cr | `per1kFenced` 4 |
| Pirate jobs | a smuggling run or a hideout's contract (`ContractBoard:finish`) | `job` 25 |

Ranks: Drifter, Cutthroat (100), Raider (300), Captain (700), Scourge
(1500), Dread Admiral (3000). Reaching one is announced. The founding
wizard shows the rank and the next. Infamy is one of two ladders; see
*Two names* below for its mirror, the hunters' Renown.

## Raising the Black Flag

On the Factions tab, *Your Faction*, the wizard has two paths: **Lawful
charter** and **Black Flag**. The Black Flag needs:

- Infamy rank **Captain** (`blackFlag = 4`).
- **A den:** one of your outposts in a contested or lawless system that is
  no realm's capital. It becomes your capital.
- **120k cr** for arms and crews (the charter is 250k).

On founding:

- Your polity is registered as a **clan** (`Factions.Pirate`); it keeps
  that kind across saves.
- **Every realm turns hostile:** standing with each drops below the hostile
  threshold. Their stations and patrols treat you as an enemy.
- Your own ships are always friendly (`Reputation:get` of your polity is
  the maximum), so the raiders spawned in your systems are yours.

## Taking systems by fear

`Influence.terrorizes()` is true once you fly the Black Flag, or, before
founding, once your infamy reaches Raider (`terrorFrom = 3`) and you have
not chartered a realm. While it holds:

- **Every ship you shoot down** moves share to you in that system
  (`terror` 0.02, a security ship `terrorSecurity` 0.03) instead of
  shifting it between realms and clans.
- **Every cargo surrendered** to your demand (hail, H) moves `plunder` 0.03.

These go through `Polities:gain`, so resistance, spill to neighbours,
goodwill before founding and the claim all work as for the lawful path.
The claim notice reads *TRIBUTE OFFER*.

## Holding them

- A system you hold is **lawless** under your colours (owner kind clan),
  and the pirates spawned there are yours.
- The realms next door **patrol** it (`patrol` pressure from realm
  neighbours, as they do any clan's system), and rival clans raid it in
  campaigns. Your share there only grows from what you do, and fades by
  `decay` when you are away.
- Its stations pay **tribute** (the lawful path's tariffs, renamed).

## Taking other clans' turf

`Modules/NPC/PirateLord.lua`, numbers in `Config.game.pirateLord`.

- **Storming a hideout.** Dock at a rival clan's revealed hideout. Once you
  are a terror (`Influence.terrorizes`, a Raider or a Black Flag), the
  Fence tab offers **STORM HIDEOUT**. When you undock, the clan's warlord
  (`storm.bossHealth`/`bossShield` times a pirate's stats) and
  `storm.guards` guards come out at the dock.
  - Kill them all and the hideout is yours. `storm.share` of the system
    moves from the clan to you (and counts toward its `taken`). You lose
    `storm.standing` with the clan and gain `storm.infamy` infamy. The
    dock flies your flag from then on.
  - Jump out of the system and the assault is off.
- **What a seized hideout gives you:**
  - It is a **den**: it can seat a Black Flag, so you need no outpost.
  - It builds influence like an outpost.
  - It pays tribute like one in a system you hold.
  - It is **your fence**.
- **Your own fence.** At a seized hideout, or at any outpost once you fly
  the Black Flag, the Fence tab is yours (*YOUR FENCE*). It pays
  `fence.rate` of base for stolen goods (a clan's pays 0.6) and
  `fence.contrabandSell` for contraband, and sells contraband at
  `fence.contrabandBuy`.

## Plunder

Every `plunder.every` seconds, a Black Flag's raiders bring hot goods home
to your den's storage. The den is a seized hideout in your capital, else
your capital's outpost, else any outpost or hideout.

- Each system you hold is worth `plunder.perSystem` credits of
  `plunder.goods`, plus `plunder.perBorder` for each neighbouring realm
  system.
- The goods are hot (`StolenGoods.mark`), so fence them before they cool.
- The Factions tab shows the running total.

## The price on your head

Once you are a terror, the realms put `infamy.perPoint` credits on each
infamy point. From rank `fame.huntedFrom` (Raider) up, the nearest realm
sends **bounty hunters**:

- They come every `hunters.interval` seconds, `perRank` sooner each rank
  higher, but never more often than every `minInterval`.
- A squad is `squad` ships, plus one for each rank higher, up to
  `maxSquad`. Each ship is `healthPerRank` sturdier per rank.
- They spawn `distance` out and attack at once.
- They never come into a system you hold, which is a reason to hold
  territory.

The Factions tab shows the bounty, the hideouts you hold and your plunder.

## Two names: Renown and Infamy

`Modules/NPC/Ladder.lua`. The pirate's Infamy and the bounty hunter's
Renown (`Modules/NPC/Renown.lua`, `Config.game.renown`) are the same
ladder. They have six ranks at the same marks (`Config.game.fame.at`: 0,
100, 300, 700, 1500, 3000) and different names. Alike rungs do alike
things; past that, each side's perks are its own.

| Rank | Infamy | Renown | At this rung, on both |
|---|---|---|---|
| 1 | Drifter | Freelancer | |
| 2 | Cutthroat | Tracker | |
| 3 | Raider | Bloodhound | the other side hunts you (`fame.huntedFrom`), with a price on your head (`perPoint` a point) |
| 4 | Captain | Headhunter | the big step: the Black Flag, or a realm vouches for you |
| 5 | Scourge | Manhunter | |
| 6 | Dread Admiral | Reaper | |

Renown is earned by:

| Earned by | Hook | Amount |
|---|---|---|
| Vouchers cashed | `BountyBoard:cash`: each tier | `perTier` 15 |
| Hostile pirates' bounties | `Meridian:onCombatKill` | `perKill` 3 |
| Realm contracts | `ContractBoard:finish` (a lawful issuer) | `job` 25 |

What Renown gives:

- **Payouts.** Bounties pay `payoutPerRank` (8%) more for each rank. This
  replaces the old Bounty Hunter profession track.
- **Hunted from rank 3.** The clans' revenge hunts
  (`Meridian:updateRevenge`) start at Bloodhound. The target is tier 2 at
  rank 3 and one tier higher for each rank after that. This replaces the
  old notoriety counter. The Bounties tab shows the clans' price on your
  head.
- **Deputy from rank 4.** From Headhunter (`deputyFrom`), the lawful
  charter costs `deputyDiscount` (50%) less.
- **The Black Flag.** While you fly it, Renown stops growing and no realm
  cashes your vouchers.

Both ladders appear in the Career tab, under *Your name*. Two titles were
renamed so that no name means two things: the bounty tier "Warlord" is now
"Marauder", and the clans' fourth gear rank "Captain" is now "Bloodsworn".
