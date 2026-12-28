# Formations

The `Formations` module (`script/Modules/Formations`): ships that fly together on a leader, in a
shape. Patrol wings use it ([Factions](factions.md)); any code can make a formation.

## A formation

A formation is an entity (`FormationComponent`) with a shape and its ships in slot order: the first
leads, flies its own orders, and is never told where to go by the formation. Each other ship
(`FormationMemberComponent`) holds its slot with a navigation Follow order on the leader.

Shapes are data (`Shared/Definitions/FormationDefs.lua`): a function from the n-th wingman to its
slot in spacings (right, up, forward) along the leader's level axes. There are a wedge, a line
abreast, a column, an echelon, a diamond, and the places beside a large ship's bow from which its wing goes through
the wormhole it opens (`Vanguard`, [Travel](travel-and-weather.md#a-ships-own-wormhole)); a new shape is an entry
there. The spacing is
`spacingRadii` (6) bounding radii of the formation's ships: of the two largest, the next one's counting
double. So ships of one size keep six radii apart, and the escorts of a battleship stay close enough to be seen
as its escort, clear of its hull.

```lua
local wing = FormationSystem:create("Wedge", { leader, second, third })
Nav.order(leader, Nav.Orders.Patrol { points = route, loop = true })
FormationSystem:join(wing, fourth)       -- or join(wing, ship, slot)
FormationSystem:leave(second)
FormationSystem:isWingman(third)         -- true: its flight is the formation's
```

## Keeping it

`FormationSystem` tends every formation each `intervalS` (0.25 s):

- a member that is gone is dropped, and when the leader is gone the next ship leads;
- when the wing changed (a member, the leader, the shape) or a wingman's Follow has ended, the
  slots are given out again, as Follow orders with the slot's offset in metres;
- the leader is held to `paceShare` (0.5) of the slowest member's top speed (`Nav.setMaxSpeed`), so
  the outer slots have speed to spare in turns; the cap goes when it stops leading. A `paceShare` of 0
  leaves the leader unpaced: the wing that follows the player's ship (`AgentCommands`) keeps up as it
  can.

A wingman's Follow is a Routine order: an order of higher priority (a fight) takes over the ship, and
the Follow holds the slot again when it ends. How a wingman flies its slot (predictively, in the
leader's level frame) is the [Follow behaviour](../engine/nav.md).

## Under the travel drive

A wing uses the travel drive as one (`Modules/Navigation/Systems/WingDrive.lua`, called by `NavOrderSystem`). The
wing is the leader and every ship that keeps a slot by it with a Routine Follow order and has come near it: a
formation's wingmen, an escort beside its ward, the player's fleet, a convoy. An escort of a wingman is of the wing its
ward is of. A ship that pursues another follows it with a higher priority and is no part of its wing.

Only ships that fly for the leader's owner hold the leader back: their own, and escorts they have hired
(`EscortHire`). A stranger's ship, one that guards somebody else's hauler for instance, is not waited for. It comes
along while its drive is a match for the wing's, and otherwise flies after it with its own.

1. **Wait.** A leader that flies by orders charges once its ships are in place, at the latest `PLACE_WAIT_S` after it
   first wants to. It doesn't wait for a ship under fire, nor when it is under fire itself. The player's ship charges
   as soon as the player says so.
2. **Charge.** All charge together. The leader's jump is held until every drive it waits for is full, at most
   `CHARGE_WAIT_S` longer than its own needs. A ship that isn't ready within `LATE_S` of the jump stays behind. A
   leader that flies by orders also holds it, at most `PLACE_WAIT_S`, while a ship it waits for has fallen out of its
   place since: the slots go with the leader when it turns, and the drive would carry ships that changed
   sides through each other.
3. **Fly.** The leader's drive carries the others (`TravelDriveSystem`, `carried`): they fly at its velocity, each
   held on its slot. It builds up speed as the slowest ship's drive does and is no faster than that one
   (`TravelDriveComponent:getPace`). The drive's bar on the HUD tells the player when a wingmate sets the speed.
4. **Stop.** They drop out with the leader, before a station too, wherever their own drives would stop. Their
   arrival nudges ships near them aside, but not each other.

Hits that empty the leader's drive stop the wing. Hits that empty another ship's drop out that ship alone: it falls
behind and flies after the wing with its own drive.

A ship whose own drive runs as it comes onto its slot by a leader under way joins the wing then: one that has caught up,
or one that comes back from far off together with its leader.

The time a leader's plan gives a flight counts its own drive, not a slower wing's. Wings far from the camera keep
their places beside their leader ([presence](presence.md#how-a-virtual-ship-flies)). `Navigation/WingDriveTest`
checks all of this.

## What keeps a wing tight

Measured in `Testbeds/Formation` (a leader on a looping patrol of 16 points and four wingmen in a
wedge; the log gives each wingman's distance from its slot in spacings):

- slots in the leader's level frame: a leader banking into a turn at several radians a second no
  longer flings the side slots up and down;
- prediction, and a gentle approach: the wingmen settle instead of swinging across their slots;
- a leader at half its top speed, on a route of many points: a sharp corner at top speed changes the
  leader's velocity faster than any wingman can follow.

`LTHEORY_FORMATION_SHAPE`, `LTHEORY_FORMATION_WINGMEN`, `LTHEORY_FORMATION_LOOP` (a larger loop, flown under the drive), `LTHEORY_FORMATION_SPACING`,
`LTHEORY_FORMATION_PACE` and `LTHEORY_FORMATION_TRACE` set the testbed up and trace one wingman.
