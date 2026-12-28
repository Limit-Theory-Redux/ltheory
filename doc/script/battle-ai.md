# Battle AI: plan

How ships fight: which maneuvers they fly, chosen by what they are and what they carry. This is the
plan the work follows; the sections are marked as they are built.

## What there is

A ship on a fighting job (`CombatAgentSystem`) picks a hostile (spread over the enemy); when it has a
doctrine, `CombatTacticsSystem` flies it. Every 0.35 s (the ships staggered) the doctrine's
behaviour tree picks a maneuver, flown as a Seek order through the maneuver's point. Armed small
hulls dogfight, free dogfighters form wings of up to four, bombers make runs on larger ships, and
armed medium and larger hulls hold range as gunships. A captain's traits and morale shift how each
fights, and a ship that broke off patches its hull and modules out of fire and comes back. A ship's turrets aim
and fire on their own, on the captain's target first (`WeaponCombatSystem`). Phases 1–5 below are built;
the Capital and Evader doctrines, choosing a doctrine by weapon role, and running the tactics on a
worker are still open.

## Layers

| Layer | Decides | How often | Where |
|---|---|---|---|
| Strategy | fight or not, whom (target spread), retreat | every 2 s | `CombatAgentSystem` (captain) |
| Tactics | the maneuver now (attack run, extend, evade, hold range...) | every 0.25–0.5 s, staggered | `CombatTacticsSystem` |
| Maneuver | where to fly and where to point the nose | when the maneuver changes or its point is spent | a Seek order through a point, with a facing, its point moved in place (`Nav.retarget`); the nose on the course (`Nav.setNoseOnCourse`) and the doctrine's combat speed (`Nav.setMaxSpeed`) |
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
| Gunship | armed medium and larger hulls | holds a range from the target (`holdM`, between `holdMinM` and `holdMaxM`) at a slow combat speed, turning in when too far and backing off when too near; never closes like a fighter. It circles with its nose on the target, or with its side to it when more of its guns bear that way |

Which way a gunship circles comes from its guns (`GunBearing`): each gun but the light ones counts with its damage
a second for the lines of fire its arc and its own hull leave clear, ahead and to the side the target will be on.
Most large hulls have masses before their guns and show their side; a hull with a clear foredeck keeps its nose on
the target. It is worked out once, when a ship first circles.

Planned: a Capital doctrine for large hulls (long range, staying with its escorts), an
Evader doctrine for unarmed ships (fleeing to a friendly station or patrol), and choosing by the
weapons' roles (`MountRole`) rather than the size alone.

## Tactical maneuvers

Named maneuvers (`ManeuverDefs`), each a few legs: a point in the ship's own axes where the leg
starts (right, up, forward, scaled to a distance) or the target, a duration, and whether the nose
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
`retreatHull`, more for a cautious captain and at low morale, less for an aggressive one. So a warship with
[plates](fitting.md#armor) leaves a fight as battered as one whose hull alone takes as much. A plate that breaks
makes a ship no better off, and one taken out no longer counts.

Out of fire the crew patches the hull, up to 80% (`patch`). The ship returns by its hull alone, as its crew mends no
armor: at 1.8 times the share of its hull it had left when it broke off, or at that 80%. No captain breaks off with
more than 60% of the hull left, so each can return without turning away again at once.
`Factions/BreakOffTest` checks it.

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
   undisciplined wingman leaves its slot to hunt. A crew whose ship destroyed another has a Victory
   (morale up); being attacked wears morale down, so long fights thin out.
