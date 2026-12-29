# Battle AI: plan

How ships fight: which maneuvers they fly, chosen by what they are and what they carry. This is the
plan the work follows; the sections are marked as they are built.

## What there is

A ship on a fighting job (`CombatAgentSystem`) picks a hostile (spread over the enemy); when it has a
doctrine, `CombatTacticsSystem` flies it. Every 0.35 s (the ships staggered) the doctrine's
behaviour tree picks a maneuver, flown as a Seek order through the maneuver's point. Armed small
hulls dogfight, free dogfighters form wings of up to four, bombers make runs on larger ships, and
armed medium and larger hulls hold range as gunships. What a doctrine asks for is measured in what the ship can do
(below), and a ship boosts out of trouble and back into reach on what its capacitor can spare. A captain's traits and
morale shift how each fights, and a ship that broke off patches its hull and modules out of fire and comes back. A
captain loses a ship that [cloaks](fitting.md#cloaks), until it comes close enough to find it again. A ship's turrets aim
and fire on their own, on the captain's target first (`WeaponCombatSystem`). Phases 1–5 below are built;
the Capital and Evader doctrines, choosing a doctrine by weapon role, and running the tactics on a
worker are still open.

## Layers

| Layer | Decides | How often | Where |
|---|---|---|---|
| Strategy | fight or not, whom ([targets](#targets)), retreat | every 2 s | `CombatAgentSystem` (captain) |
| Tactics | the maneuver now (attack run, extend, evade, hold range...) | every 0.25–0.5 s, staggered | `CombatTacticsSystem` |
| Maneuver | where to fly and where to point the nose | when the maneuver changes or its point is spent | a Seek order through a point, with a facing, its point moved in place (`Nav.retarget`); the nose on the course (`Nav.setNoseOnCourse`) and the speed it is flown at (`Nav.setMaxSpeed`, `Nav.setBoost`) |
| Guns | aim and fire, on the captain's target first | every frame | `WeaponCombatSystem` |

The tactics layer never steers: it gives navigation a point and a facing, and changes them when the
maneuver says so. Navigation already flies to a moving point with the nose on another target
(`facing`), so an attack run is "fly through a point past the target, nose on the target", and an
extension is "fly to a point far out, nose ahead".

## Doctrines

A doctrine is how a kind of ship fights: a behaviour tree (data, `CombatDoctrineDefs`) over a few
maneuvers, with parameters. A ship's doctrine is its kind's own when it has one (a bomber's, kept as
its `DoctrineComponent` from fight to fight), else it comes from its hull size: an armed small hull
dogfights, a medium or larger one fights as a gunship, and an unarmed ship has none
(`CombatTacticsSystem:doctrineOf`). A captain's traits shift the parameters (aggression, caution).

| Doctrine | Ships | Fights by |
|---|---|---|
| Dogfighter | armed small hulls | attack runs through a point past the target, overshoot and extend, turn back for the next run, the tactical maneuvers below; jink when hit; break off when its hull is low |
| Wingman | a dogfighter flying in a lead's wing | covers its lead (goes for an enemy on the lead's tail), brackets the lead's target from the other side while the lead makes its run, else holds its slot beside and behind the lead |
| Bomber | ship kinds with a bomber's doctrine | stand off, line up on a large target, run in straight to release range, egress straight out past it, come round for another pass; prefers large targets |
| Gunship | armed medium and larger hulls | holds a range from the target, a share of its guns' reach (`holdReach`, between `holdMin` and `holdMax` of it), turning in when too far and backing off when too near; never closes like a fighter. It circles with its nose on the target, or with its side to it when more of its guns bear that way |

### Measures

A doctrine and its maneuvers say how far and how long in what the ship that flies them can do, so one doctrine suits a
fighter and a corvette, and a change of the flight profiles needs none of the doctrines. `FightFit` turns them into
metres and seconds for a ship, from its `FlightProfile` and its guns, when its fight starts and now and then after.

| Measure | Unit | Comes from |
|---|---|---|
| Speeds (`speedShare`, `passSpeedShare`) | the ship's top speed | `maxSpeed` |
| Distances (`runR`, `breakR`, `standoffR`...) | turning radii: of its tightest turn at its combat speed | speed over `pilotTurnRate` |
| Times (`evadeT`, `minManeuverT`, a maneuver's `turns`) | half turns: how long it takes to come about | 180° at `pilotTurnRate`, and half of `turnBuildS` and `turnEaseS` |
| A gunship's range (`holdReach`) | how far its guns reach | the battery's `longestRange` |

All distances to a target are from hull to hull, so a run ends as far from a cruiser's side as from a fighter's; a wide
hull ends it a little farther out still, and the way out is bent to clear it. For guns that reach 30 km:

| Ship | Fights at | Turning radius | Half turn | Its runs, or its range |
|---|---|---|---|---|
| Fighter | 170 m/s | 0.22 km | 4.8 s | run from 0.9 km, break at 0.15 km |
| Bomber | 180 m/s | 0.23 km | 4.8 s | turn away at 3 km, come back from 5.7 km |
| Corvette | 145 m/s | 0.38 km | 9.7 s | run from 1.5 km, break at 0.26 km |
| Frigate | 102 m/s | 0.39 km | 14 s | hold 9 km (5 to 16) |
| Destroyer | 85 m/s | 0.49 km | 21 s | the same |
| Cruiser | 68 m/s | 0.65 km | 34 s | the same |
| Battleship | 51 m/s | 0.97 km | 66 s | the same |
| Dreadnought | 43 m/s | 1.2 km | 97 s | the same |

A maneuver is kept for at least `minManeuverT`, so a heavy ship stays with what it does for as long as it takes to do
it. A jink aims well aside for long enough to get there: a fighter ends one about 170 m off its path, turned by 80°. A
bomber is back for its next run in about 35 s.

A ship fights a little below its top speed, where it turns tighter. It uses all of it to break off, and to catch up
with a target farther than `farR`. A wingman flies at its lead's speed once it is in its slot, faster to get there.

### Boost

A ship boosts (`CombatTacticsSystem:tendBoost`) on what its capacitor holds, the pool its weapons fire from too
([Power](power.md#boost)):

- **to get away**: breaking off, extending or egressing after a run, a break turn or a Split-S with an enemy on its
  tail;
- **to close a long gap**: when what it flies to is farther than `boostR`, or a gunship's target far outside its range.

Its captain keeps a **reserve** for the guns: about half of the pool, more with caution, less with aggression. Breaking
off it may use more of that, closing a gap less. It starts to boost with a bit more than the reserve and stops at it. An
experienced captain (by the wars, patrols, raids and bounties of their career) waits until the nose has come round, as
boost only pushes ahead; a rookie boosts at once and wastes part of it on a wider turn.

Boost ends with the maneuver that had use for it, with the fight (`release`, also when the ship goes virtual), and when
somebody else takes the controls ([ControlOwnerSystem](flight.md)); the tactics never touch the boost of a ship that
orders don't fly. A ship without a capacitor doesn't boost: its reactor would have to feed that. The player's own boost
follows none of this.

Which way a gunship circles comes from its guns (`GunBearing`): each gun but the light ones counts with its damage
a second for the lines of fire its arc and its own hull leave clear, ahead and to the side the target will be on.
Most large hulls have masses before their guns and show their side; a hull with a clear foredeck keeps its nose on
the target. It is worked out once, when a ship first circles.

Planned: a Capital doctrine for large hulls (long range, staying with its escorts), an
Evader doctrine for unarmed ships (fleeing to a friendly station or patrol), and choosing by the
weapons' roles (`MountRole`) rather than the size alone.

## Targets

`CombatAgentSystem:chooseEnemy` takes the hostile that *seems* nearest among those within `guardRange`: its distance,
times

- how many others engage it already (`crowding`), so a group spreads over the enemy;
- the captain's own lean;
- a quarter for the sizes its doctrine prefers (a bomber's large ships);
- down to about half for one nearly finished, by the hull, armor and shield it has left;
- half for one that hit the ship, or the ward it escorts, within the last seconds (`BattleSystem:hasHit`);
- up to three times for one the ship's guns do little to: light guns that couldn't bring it down in reasonable time
  don't count (`CombatPower.canKill`), and part of the shots pass a narrow hull (`CombatPower.hitOn`).

All of it is what a pilot sees of a contact; whom a hostile is about to go for isn't known. A ship that a
[cloak](fitting.md#cloaks) hides from the captain can't be taken at all, however near it seems, and is let go
(`CloakedTargets`). The weighing is in `TargetWeight`.

A ship in a fight looks again every `lookAgainS`, and at once when its target is destroyed. It goes for another only
when that one seems clearly nearer (`switchAt`), so it doesn't jump between two much alike. A target it was ordered on,
a raider's prey, an attacker it defends itself against and a wingman's (its lead's) aren't reconsidered, and neither is
any by a ship that breaks off.

## Tactical maneuvers

Named maneuvers (`ManeuverDefs`), each a few legs: a point in the ship's own axes where the leg
starts (right, up, forward) or the target, how many of the ship's half turns it lasts, and whether the nose
stays on the target. A maneuver runs to its end once picked (only a retreat cuts in) and flies as a
Seek order, at speed:

| Maneuver | When (dogfighter) | Legs |
|---|---|---|
| Break turn (either side) | an enemy on the tail | hard across its line of fire, then round to face it |
| Split-S | an enemy on the tail | half roll and dive, out the way it came |
| Immelmann | just past a head-on pass | half loop up, back toward the enemy |
| High yo-yo | closing fast on a target that faces away | climb out of its plane, drop back in behind it |

Group maneuvers (pincer, bracket, a wingman's cover) belong to the wings (phase 4).

### Breaking off

A captain breaks off at a share of what the ship's hull and armor take together (`ShipFit.leftOf`): the doctrine's
`retreatHull`, more for a cautious captain and at low morale, less for an aggressive one (`BreakOff`). So a
warship with [plates](fitting.md#armor) leaves a fight as battered as one whose hull alone takes as much. A plate that
breaks makes a ship no better off, and one taken out no longer counts.

Out of fire the crew patches the hull, up to 80% (`patch`). The ship returns by its hull alone, as its crew mends no
armor and a [repair module](fitting.md#repair-modules) only slowly: at 1.8 times the share of its hull it had left when
it broke off, or at that 80%. No captain breaks off with more than 60% of the hull left, so each can return without
turning away again at once.

## Behaviour trees

A small runtime (`Shared/Tools/BehaviourTree`): selector, sequence, condition and action nodes,
built once per doctrine from its definition and shared by every ship that uses it. A ship keeps only
its state (the running node, a maneuver's point and timers) in a component (`CombatTacticsComponent`),
so a thousand ships share a handful of trees. Conditions read a per-tick blackboard the system fills
once per ship (distance and bearing to the target, closing speed, what is left of its hull and armor, its armor or hull
being hit lately, the target's size class). Actions start or keep a maneuver.

The dogfighter's tree, as an example:

```
selector
  sequence: hull low      -> retreat (to the nearest friendly station or away)
  sequence: hit lately    -> evade (jink: a point off the current path, a short time)
  sequence: too close / overshot -> extend (fly out ahead to run distance)
  sequence: lined up      -> attack run (through a point past the target, nose on it)
  turn in   (come round toward the target at speed)
```

## Performance

- Tactics tick staggered over ships (0.25–0.5 s each), not per frame; most ticks keep the maneuver.
- A maneuver sets its nav order once and retargets it (`Nav.retarget`) when its point is spent,
  instead of cancelling and ordering again (each new order plans).
- The blackboard reads what is already there (the target record, the body, health); no queries.
- A doctrine's measures for a ship are worked out once a fight and every few seconds, into a table it keeps.
- A ship in a fight looks at the enemies in range once in `lookAgainS`; only those near enough to be chosen are
  weighed, and its guns are added up twice a minute at most.
- A ship that starts or stops boosting gets a new agent in the navigation world, as with any change of its thrust.
- Trees are shared; per ship only a few numbers. Later the tactics can run on a worker like the
  captains' job choice (`JobPlanner`), since they only read a snapshot.

## Phases

1. **Built.** Tactics system (`CombatTacticsSystem`, `CombatTacticsComponent`), behaviour tree
   runtime (`Shared/Tools/BehaviourTree`), dogfighter doctrine (attack run, extend, turn in, evade when
   hit, retreat when the hull is low); the battle testbed shows the maneuvers per side.
2. **Built.** Doctrine by hull size (small hulls dogfight, larger ones fight as gunships); the
   gunship doctrine (hold range circling the target, back off, close, retreat); a Frigate ship kind
   (medium layered hull, lasers, plasma, point defence; `ArmamentRecipeDefs`) that the battle
   testbed fields behind the fighters. Weapon roles don't choose the doctrine.
3. **Built.** Bomber doctrine (`bombRun` straight in, nose on, `egress` inside release range out
   to stand-off, then the next run; defends against one on its tail, retreats at low hull) and a
   Bomber kind (solo hull, a pair of M rocket launchers, a light capacitor; its doctrine named by its
   kind). A doctrine may prefer target sizes: bombers pick medium and larger ships first. The battle
   testbed fields bombers (`LTHEORY_BATTLE_BOMBERS`).
4. **Built.** Every 3 s the free dogfighters of a side form wings within 3 km: a lead and up to three
   wingmen (a lead short of wingmen takes on the nearest free one; the free ones left pair up). The
   lead fights by its doctrine and notes an enemy on its tail; its wingmen fly the Wingman doctrine on
   the lead's target: they cover the lead (attack the enemy on its tail), bracket the lead's target
   during the lead's run (a pincer: two from either side, the third from above), and else hold slots
   beside and behind the lead (the third above and behind). A wingman whose lead is gone is free
   again.
5. **Built.** People are born with traits (`TraitDefs`: aggression, caution, discipline). A captain's
   traits and morale shift the doctrine: aggressive captains start runs from wider angles and stay in
   longer, cautious ones jink sooner and break off earlier, low morale breaks off earlier still, an
   undisciplined wingman leaves its slot to hunt. Caution and aggression also set how much charge is kept for the guns. A crew whose ship destroyed another has a Victory
   (morale up); being attacked wears morale down, so long fights thin out.

## Tests

- `Factions/FightFitTest`: what every doctrine comes to for the flight profiles in the game.
- `Factions/CombatBoostTest`: a fighter that breaks off boosts away and stops at its reserve; who ends its boost.
- `Factions/BreakOffTest`: when captains break off, return and give up, by what is left of the hull and the armor.
- `Factions/TargetChoiceTest`: whom a ship goes for, and when it leaves a target for another.
- `Testbeds/Battle` and `Testbeds/WarshipDuels`: whole fights, to watch and to measure.
