# Navigation orders

An order tells a ship where to go. The issuer (a script, an AI, a designer's tool) gives a ship an order with `Nav.order`, reads the order's status and progress while it runs, and releases it when it has ended. The module is `Modules/Navigation`; `local Nav = require("Modules.Navigation")`. To start using it, read the [navigation guide](guide.md): setup, use cases with the tests that run them, and pitfalls. This page is the contract. The navigation terms are in the [glossary](glossary.md).

An order is an entity of its own, linked to its ship by the ship's id. The order system writes a ship's `ControlInputComponent` only while orders own the ship's controls; the ship the player pilots, or one an AI has claimed, is owned by someone else and its orders wait ([control ownership](#control-ownership)).

## Using orders

```lua
Nav.attach(physics)                          -- once, with the physics world the ships are in
local order = Nav.order(ship, Nav.Orders.MoveTo { target = planet, facing = { target = enemy } })
-- later
if Nav.status(order) == Enums.NavOrderStatus.Done then Nav.release(order) end
```

| Call | Contract |
|---|---|
| `Nav.attach(physics)` | Creates the navigation world over `physics`, which steers the ships that have orders. The bodies of those ships must stay in `physics` while their orders run. There is one world at a time. |
| `Nav.detach()` | Cancels the orders that have not ended and destroys the world. Call it before the ships' bodies leave `physics`. |
| `Nav.order(ship, spec)` | Gives the ship an order behind the orders it has, and returns the order entity. The ship needs a rigid body. |
| `Nav.claim(ship)`, `Nav.unclaim(ship)` | Takes the ship's controls for the caller, who then writes the input directly, and gives them back ([control ownership](#control-ownership)). Claiming a claimed ship, or unclaiming one that is not claimed, is an error. |
| `Nav.controlOwner(ship)` | Who owns the ship's control input: an `Enums.ControlOwner` value. |
| `Nav.cancel(order)` | Asks for the order to end as `Cancelled`; the system ends it at its next update. |
| `Nav.retarget(order, target, frame, arriveFacing)` | Changes the target of a MoveTo, its `frame` (see [Kinds of order](#kinds-of-order)) and its [arrival facing](#arrival-facing), each left out being removed; the path is planned again. For a Seek, `target` is its new point (a `Position`, no `frame`). |
| `Nav.status(order)`, `Nav.failure(order)`, `Nav.progress(order)` | The order's status, the reason it failed (`nil` until it has), and its progress. |
| `Nav.route(order, out)` | The path the order has left to fly, as `Position`s now; fills `out` (a new table when `nil`) and returns it. Empty when there is none. |
| `Nav.routeFlown(order, out)` | The path the ship has flown under the order's current plan: where it was when the plan was asked for, then the corners it has passed. Fills `out` like `Nav.route`; empty when there is none. |
| `Nav.routeLine(order, out)`, `Nav.routeFlownLine(order, out)` | The same two paths as the lines they are flown along, for a map to draw: the arcs and drive turns in place of the bare corners. |
| `Nav.release(order)` | Destroys an order that has ended. It is an error to release one that has not. |
| `Nav.cancelAndRelease(order)` | Gives an order up: destroyed at once when it has ended, else cancelled and destroyed at the order system's next update. The issuer forgets it. |
| `Nav.complete(order)` | Ends an order `Done` that something other than the navigation world flew: a virtual ship's mover ([Presence](../presence.md)) when the ship has arrived. It sends the flight's arrival event first, as a flown arrival does. |
| `Nav.estimate(from, to, flightProfile, costProfile)` | What a flight would cost, without moving anything ([estimates](#estimates)). Runs on the calling thread. |
| `Nav.estimateMany(from, targets, flightProfile, costProfile)`, `Nav.takeEstimates(request)`, `Nav.discardEstimates(request)` | The same for many targets on a worker: the first returns a request id, the second the results in the targets' order, `nil` until they have come (and once only), the third drops a request nobody waits for. |
| `Nav.neighbours(ship, radius, filter)` | The entities near a ship ([neighbours](#neighbours)). |
| `Nav.update(dt)` | One update of the order system, for an app that steps the simulation itself. A game that runs frames gets the update at `PreSim`, and must not call this too. |

### Kinds of order

| Spec | The ship |
|---|---|
| `Nav.Orders.MoveTo { target, approach, frame, facing, arriveFacing }` | Flies to `target`, an entity or a `Position`. For an entity it stops where its [approach](#approach-specs) says: `approach` names a spec, and without it the target's kind decides. For a point it stops within `NavConfig.pointArrivalM` of it, and an `approach` for a point is an error. With a `frame`, an entity with a rigid body, the point rides it: the order keeps the point's offset from the frame's centre, as it was when the order was given (or retargeted), and the offset is translation only, so the point does not turn with the body. A `frame` for an entity target is an error. If the frame is destroyed, or loses its body, the order ends `Failed` with `TargetLost`. It ends `Done` at the point, or, with an [arrival facing](#arrival-facing), once it has turned to it. |
| `Nav.Orders.Patrol { points, loop, facing }` | Flies to each point in turn, as a MoveTo to a point. Without `loop` it ends `Done` at the last point; with it, it goes back to the first and never ends. `progress.waypointIndex` is the point it flies to. |
| `Nav.Orders.Seek { target, passSpeed, facing }` | Flies through `target`, a `Position`, at top speed, braking only as far as `passSpeed` (game units a second; no braking when `nil`), with no plan: for maneuvers, whose point the issuer moves with `Nav.retarget`. It never ends by itself: cancel it. |
| `Nav.Orders.Hold { facing }` | Stays where it was when the order began, and brings the ship back if it drifts. It never ends by itself: cancel it. `Nav.Orders.Hold()` has no facing. |
| `Nav.Orders.Orbit { target, altitude, normal, facing }` | Circles `target`, an entity with a rigid body, anticlockwise about `normal`, at a radius of `altitude` target radii from its centre. `altitude` must be more than 1; when it is `nil`, the ship's [radii for the target's kind](#approach-specs) decide, or `NavConfig.genericOrbitRadii` for a target of no kind. The circle is never closer than the [least gap](#stop-distance). It never ends by itself: cancel it. See [Orbit and Follow](#orbit-and-follow). |
| `Nav.Orders.Follow { target, offset, facing }` | Keeps a slot at `offset`, a `Vec3d` of metres (right, up, forward) along the leader's level axes (its nose, with the system's up; see [Follow](../../engine/nav.md)), flying predictively and matching the slot's velocity. `target` is an entity with a rigid body. It never ends by itself: cancel it. See [Orbit and Follow](#orbit-and-follow). |

Every spec also takes `priority`, a level of `Nav.Priority` (`Routine`, `Urgent`, `Combat`; `Routine` when `nil`). See [Queue and status](#queue-and-status).

A MoveTo flies the path of the [system planner](system-planner.md#consumers): in normal flight while the plan is out (a drive that runs already, as in a ship back in the scene under way, brakes toward the goal meanwhile), then the plan's corners with the travel drive on its drive legs, then the approach (`PlanFlight`, see [ship flight control](../flight.md#writers)). The plan is made again when something it was made under changes: see [Replanning](#replanning).

A MoveTo to an entity doesn't lead a moving target. A target the plan doesn't ride (a ship) that moves far makes the plan again.

### Approach specs

An `ApproachSpec` says where a ship stops at an entity. It is data, like a cost profile: the ids are in `Enums.ApproachSpec`, the defaults in `Shared/Definitions/ApproachSpecDefs.lua`, and a spec is checked when it is made (a bad one is an error, not a default). `approach` takes an id, a table of fields for an inline spec (without an `id`), or a spec.

![A StandOff approach stops on a circle around the target; a Point approach stops at a point fixed to the target's axes](../../images/navigation/approach-specs.svg)

| Kind | Fields | The ship stops |
|---|---|---|
| `StandOff` | `radii` or `gapM`, exactly one | At the [stop distance](#stop-distance) from the target's centre, on the side it comes from: `radii` target radii, or a gap of `gapM` metres between the hulls. |
| `Point` | `offsetRadii = { right, up, forward }` | At the offset from the target's centre, in target radii along the target's own axes, within `NavConfig.pointArrivalM`. The point is worked out from the target's position and rotation at every update, so it travels with the target. |

The kind of a target is told by a marker component: planet, moon, asteroid or space station. The spec a ship follows to an entity is the first of these:

1. the spec the order names;
2. a spec at the radii the ship's [flight profile](../flight.md#flight-profiles) has for the target's kind (`approachRadii`);
3. the default of the kind, at `NavConfig.approachRadii`: a `StandOff` for a planet, a moon and an asteroid, and a `Point` that many radii ahead of a station (`forward`);
4. for any other entity (a ship), the generic `StandOff` of a gap of `NavConfig.genericGapM` from the hull.

A profile's radii keep the form of the kind's default, so a station stays a `Point`.

#### Stop distance

For a `StandOff` and for an Orbit, `PlanFlight.standOff` gives the distance from the target's centre to the ship's. With the target's radius `R` and the ship's radius `r` (their bodies' bounding radii):

| Given as | Stop distance |
|---|---|
| radii (a default, a profile's own, a named spec, an Orbit) | `max(radii × R, R + r + approachGapRadii × r)` |
| `gapM` | `R + r + gap` |

The second term of the first row is the **least gap**: a distance in target radii leaves at least the profile's `approachGapRadii` ship radii between the hulls, so a ship of any size stays off a small target. A `gapM` is already a distance between the hulls and has no least value. A `Point` is an exact place on the target and has none either.

The ship has arrived within `NavConfig.arrivalShare` of the gap between the hulls at the stop distance (`PlanFlight.arrivalRadius`), so a ship that coasts in after its order is done stops short of the target. The engine counts an agent arrived within at least [two of its radii](../../engine/nav.md#behaviours). A profile whose least gap is that many ship radii or fewer therefore guarantees no space between the hulls where the least gap decides the stop, and [avoidance](../../engine/nav.md#obstacle-avoidance) keeps at most the space the goal leaves.

A stop can lie inside the [safe sphere](system-planner.md#input) of a planet, a moon or a station, when the radii are below the planner's `Config.game.autoPilot.safeRadiusFactor` of that kind. For a `StandOff` or an Orbit the planner [cuts that body's safe radius](system-planner.md#algorithm) for the plan, so the ship passes closer to it. A station's `Point` on or inside its safe sphere can leave the planner without a usable plan, and the ship then flies straight to it with no detours.

A turn of the target does not make the order plan again: a `Point` moves with it, and the ship follows it in the final approach.

For a `StandOff`, the plan goes to the target's centre, and its last leg stops the stand-off distance short, on its own line to the centre ([goal with a stand-off](system-planner.md#goal-with-a-stand-off)). The last leg therefore points at the target, on the line the final approach steers along, and the ship does not turn when the plan ends, even after a detour.

Ships that fly a MoveTo to the same entity don't share its stand-off point. Coming in from about the same side, they would all stop at one point and meet there. Each has its own place beside the stand-off point (`ApproachPlaces`). Ships ordered together take the places of a grid across their mean approach: its columns go across the approach and its rows up it (up is `NavConfig.systemUp`), and the ships fill them in the order they lie, so none crosses another's path to its place. A ship that comes alone holds the centre, the stand-off point itself. A ship ordered later takes the free place nearest the centre on a grid across its own approach, of those the one most away from where the others come in from. Neighbouring places are `NavConfig.approachSpread` ship radii apart, and no less than the arrival radius, since a ship may stop anywhere inside it. In a group of unlike sizes, the grid is as wide as the largest ship's step, so that it overlaps none of its neighbours. A ship keeps its place until its order ends, is suspended or is given another target, so no place shifts when another ship arrives, leaves or joins. The place of an ended order counts as free.

### Orbit and Follow

Orbit and Follow keep the ship with a body that moves, so they never end by themselves. They have two phases, and the order moves between them:

```mermaid
stateDiagram-v2
    [*] --> Flying: the order begins
    state Flying {
        [*] --> Planning
        Planning --> Plan: plan arrived
        Plan --> Approach: last corner passed
    }
    Flying --> Tracking: arrived at the circle or in range of the slot
    Tracking --> Flying: slot more than 2 x joinRange away (Follow)
    Tracking --> [*]: cancelled, or the target is gone
```

While it flies, the order is a MoveTo to the point where tracking begins: the plan, its corners with the travel drive on the long legs, then the final approach, flown by the same code as a MoveTo (`PlanFlight`). The goal of an Orbit is the target's centre with the orbit radius as the distance to stop at. The goal of a Follow is the slot, which moves with the leader: the plan is refreshed (see [Replanning](#replanning)) only when the slot has moved more than `joinRange`, or a share of the follower's distance to it if that is more, from where the plan ends, so a leader that cruises on doesn't make the follower plan every frame, and the follower flies its plan meanwhile.

While it tracks, the order stops flying a plan: the navigation world holds the Orbit or Follow behaviour of the ship, which steers it onto the circle or the slot as the body moves, and the drive is released. `progress.distanceLeft` is then the distance from the circle or the slot, and `eta` is 0. The status is `Active`.

- **Orbit radius.** The [stop distance](#stop-distance) of a `StandOff` with `radii = altitude`, since the ship goes to that distance first: `max(altitude × R, R + r + approachGapRadii × r)`. The order holds no altitude when it names none; each update takes it from the ship's profile and the target's kind.
- **Orbit plane.** With a `normal` the ship circles about it. Without one, it circles in the plane that holds the target's centre and the ship's position and velocity relative to the target, taken when the final approach ends and kept from then on. When these are along one line (a ship that arrives head-on), the plane is the one that holds the radius and the ship's up axis. The order records the normal it chose (`getChosenNormal`).
- **Follow range.** `joinRange` is the shortest leg the travel drive flies (`PlanFlight.driveMinLength` of the follower's flight profile: its top speed times `NavConfig.driveMinLegTimeS`, about 53 game units for the standard ship). A follower whose slot is within it tracks at once, with no plan; the slot is nearer than the drive's shortest leg, so a plan could not use the drive. Beyond it, the follower plans to the slot and joins when it is within `joinRange`. A tracking follower whose slot is then more than `NavConfig.followLeaveFactor` (2) × `joinRange` away goes back to planning; the gap between 1 and that many times keeps a follower at the edge from switching every frame.

A target or leader that is destroyed ends the order `Failed` with `TargetLost`, in either phase. While its body is out of the physics world but it isn't destroyed, the ship doesn't track it: it flies to where it was last, and tracks again once the body is back. Orbit and Follow take `facing` like the other orders; a ship with a facing flies without the drive.

### Facing

`facing = { target }`, with an entity or a `Position`, makes the ship hold its nose toward the target while the order runs, whatever the order flies to. The entity is followed as it moves, and when it is destroyed the order ends `Failed` with `TargetLost`. The facing is a separate goal: with none, the nose follows the course.

The nose goes to the facing whenever the ship is not accelerating harder than its side thrusters can steer: then the main thruster has to point along the acceleration, and the facing waits until the ship cruises or brakes. A ship with a facing flies without the travel drive, since the drive thrusts along the nose; the plan for it has no drive leg. A facing point closer than the ship's own radius gives no facing (the nose keeps the course).

A MoveTo ends, and a Patrol goes on to its next point, once the ship is at the point with its nose within `NavConfig.facingToleranceDeg` of the facing and its turn over: it turns no more than the facing itself sweeps round it. A ship that arrives before it has finished the turn, as a big one does, holds the point while it turns. Facing an entity that circles the ship faster than it turns, it holds until the order is cancelled.

### Arrival facing

`arriveFacing` says how a MoveTo leaves the ship where it ends. Without it the ship is left as it arrives.

It has exactly one of these, and may have an `up`:

| Field | The nose points |
|---|---|
| `lookAt` | At an entity, followed as it moves, or a `Position`. It need not be the order's target. |
| `direction` | Along a `Vec3d` in world axes (+y up). |
| `relativeDirection` | Along a `Vec3d` in the target entity's own axes (right, up, forward), so it turns with the target. The order's target must be an entity. |

`up` is a `Vec3d` the ship's up rolls toward, about the nose: in the target's axes with `relativeDirection`, else in world axes. Without it, or when it is nearly along the nose's direction, the roll is left alone.

```lua
Nav.Orders.MoveTo { target = station, arriveFacing = { lookAt = station } }
Nav.Orders.MoveTo { target = pad, arriveFacing = { relativeDirection = Vec3d(0, 0, -1), up = Vec3d(0, 1, 0) } }
```

A MoveTo that stops at a point (a point target, or a [`Point` approach](#approach-specs)) is flown so that the ship ends already aligned: the plan goes to the [approach gate](system-planner.md#approach-gate), rounds a corner there and runs straight along the wanted direction to the stop. A `StandOff` stop is not: its last leg already points at the target. The turn at the stop remains for what the gate can't cover: a `StandOff` with a facing elsewhere, a ship too near the stop, a facing that moved after the plan was made, and a flight with no usable plan.

A ship that has arrived and has still to turn leaves the travel drive if it is on it, brakes to a stop just ahead, and turns; the order ends `Done` once the nose, and the up, are within `ArrivalFacing.ALIGN_DEG` of their directions. A faced entity that is destroyed, or a faced point inside the ship, leaves nothing to turn to: the order ends as it arrived, not `Failed`. An order with a `facing` ignores `arriveFacing`.

## Queue and status

A ship's orders are in its `OrderQueue`, ordered by priority: an order goes behind the orders of its priority or a higher one, and before the lower ones, so within a level they are in the order they were given. Only the first one, the head, runs; the others are `Queued` and wait. When the head ends, the next one begins. An order that is given with a higher priority than the head becomes the head, and displaces the one that was running (see below). A ship with an order is an agent of the navigation world; when its queue empties, the agent is removed, nobody owns the controls any more, so the control input is cleared and the travel drive is told to disengage, and the ship drifts.

```mermaid
stateDiagram-v2
    [*] --> Queued: Nav.order
    Queued --> Planning: head of the queue, plan requested
    Planning --> Active: plan arrived
    Active --> Planning: target or cost profile changed
    Planning --> Suspended: displaced by a higher priority
    Active --> Suspended: displaced by a higher priority
    Suspended --> Planning: head of the queue again
    Suspended --> Ended: cancelled
    Queued --> Active: Hold begins
    Queued --> Ended: cancelled
    Planning --> Ended: arrived, cancelled or failed
    Active --> Ended: arrived, cancelled or failed
    Ended --> [*]: Nav.release
```

`Ended` stands for one of three statuses: `Done` (arrived), `Failed` and `Cancelled`. Of the two reasons an order fails (`Nav.failure`), `TargetLost` is a MoveTo whose target entity has been destroyed, and `ShipLost` an order whose ship entity or body is gone. Cancelling a queued order ends it without it ever having begun.

A `Suspended` order is one that had begun and was displaced. The system drops its plan, stops tracking and tells the travel drive to disengage; what the order itself holds stays (a Patrol's point, an Orbit's chosen plane, the target, the facing). When it is the head again it resumes: it begins as new, from where the ship is, so a goal order plans again and a Hold holds where the ship is then, not where it began. Cancelling a suspended order ends it `Cancelled` and it never resumes. Because a Hold is displaced by a higher priority, it no longer blocks the orders behind it.

`Nav.setNoseOnCourse(ship, on)` makes the ship's nose hold its course (or its facing) at all times, as an aircraft flies, so it carves its turns instead of sliding through them with its nose on the acceleration; `false` gives the default back. It stays with the ship (`NoseOnCourseComponent`): every agent the ship gets for its orders flies that way, as with the speed limit below. Battle tactics fly by it ([Battle AI](../battle-ai.md)).

While the travel drive is active, a ship's orders fly it nose on course in the same way, whether or not it is set. The drive moves the ship along its nose with the thrusters off, so there is no braking or sliding to point the nose for: aimed at the acceleration, it would turn to face backwards at a corner of more than a right angle before turning to the new leg. The same holds while a ship flies a corner's arc, under the drive or not: there the acceleration stays near the size at which the nose changes over to it, so the nose would swing between the course and the thrust.

`Nav.setMaxSpeed(ship, speed)` holds a ship's orders to `speed` (game units per second) at most, whatever its flight profile allows, until it is set again; `nil` lifts it. It is combined with the caps a flight sets itself (a plan's corner speed, `Shared/Helpers/NavSpeedCaps.lua`), the lower of the two counting. A formation's leader keeps its wing's pace by it ([Formations](../formations.md)).

`Nav.setBoost(ship, level)` has a ship that orders fly boost, from 0 to 1, until it is set again. It does nothing to a ship whose controls are somebody else's, and boost ends when they change hands. Ships in a fight use it ([Battle AI](../battle-ai.md#boost)).

`Nav.progress(order)` has `distanceLeft` (game units to the stand-off point or point), `eta` (seconds: while the corners are flown, the plan's timeline, which counts the jump out and every zone; on the approach, the braking law in the zone the ship is in, except for a ship with an autopilot, the player's, whose ETA is an [estimate](#estimates) along the line to its stop through every zone the line crosses, taken twice a second and counted down between), `nextWaypoint` (the `Position` the ship flies to now: the plan's next corner while it flies the corners, and the goal itself while it flies the approach or the plan is out; `nil` for Orbit and Follow) and, for a Patrol, `waypointIndex`. The system writes them while the order is the head, and they are `nil` before that.

`Nav.route(order, out)` lists the path the order has left, for a map or a readout to draw. While the ship flies the corners of a plan, it is the corners not yet passed, then the goal; each corner is read as a position now, so a corner that rides on a moving body moves with it. While the plan is out and on the final approach it is the goal alone. It is empty for an order that has not begun or has ended, for an order that is not the head, and for an Orbit or Follow that tracks its target. The list changes with the flight, so a caller reads it again each frame, into the table it keeps.

`Nav.routeFlown(order, out)` is the other half, the path behind the ship: the position where the ship was when the current plan was asked for, then the plan's corners it has passed (all of them once the corners are done), each read as a position now. It is empty whenever `Nav.route` is, and also for a flight that began within range of its goal, which asked for no plan. It is the path under the current plan, not a record of the flight: a new plan, made after a retarget or a refresh, starts it again from where the ship was then.

A map draws `Nav.routeLine` and `Nav.routeFlownLine` (`Shared/Helpers/PlanLine.lua`), which follow the curves at the corners. A corner the drive is released before is drawn as its arc. A corner the drive is kept at is drawn as the planner's model of the turn: it leaves the first leg a lead (`speed / drag`) before the corner and passes inside it; the ship itself ends the turn slightly outside the second leg, which the line doesn't show. The lines have many points, so the next waypoint is still read from `Nav.route`, whose first point it is.

An order is also suspended when the ship's controls go to someone other than orders (below), whether or not it is the head: a begun order becomes `Suspended` with the same event, and leaves the world with the ship's agent. An order that had not begun stays `Queued`. When orders own the controls again, the head resumes as above.

A ship's flight limits can change while it flies an order: an engine is damaged or short of [power](../power.md), its hold fills up ([Ship modules](../fitting.md#what-a-ship-gets-from-its-modules)). An agent keeps the limits it was made with. When one of them has moved by more than 2% (`FlightProfileComponent:getRevision`), the ship gets a new agent and its flight starts over from where it is, with a new plan (`NavAgents.outdated`):

- **once the limits have lasted**: they have stayed as they are for `settledS`. A weak reactor feeds the engines less and more every few seconds, and a new plan for each of those would cost more than it gains. Limits that come back to the agent's own are no reason;
- **at once, when one of them is higher by more than `gained`**: planned with the thrust of a moment without power, a ship would fly slower than it can.
- **at once, when it starts or stops to boost** (`Nav.setBoost`): the agent's top speed is what its thrust gives.

All of them wait while the travel drive is running or charging, or the ship is on an arc, as [any other new plan](#replanning) does. Until then the ship flies on by the old limits. With less thrust than those it still stops in time: braking is planned on a tenth of it. Both numbers are in `NavConfig.changedLimits`. The order itself goes on: it is not suspended, and keeps its place in the queue.

## Control ownership

One of three owners writes a ship's control input; the strongest that wants it wins:

| Owner | `Enums.ControlOwner` | Takes the controls when |
|---|---|---|
| Manual input | `Manual` | the player's controller pilots the ship (always, while it is the player's ship) |
| A claim | `Claim` | the caller has done `Nav.claim(ship)` |
| Orders | `Orders` | the ship has an order |

The owner is kept in a `ControlOwnerComponent` on the ship and is decided when what a writer wants changes, not every frame. When the owner changes, the input is reset once: the axes are zeroed, the drive's speed cap is lifted and the travel drive is told to disengage. A new owner that wants the drive requests it again. A writer that is not the owner must not write the ship's input; the order system never does, and it takes the ship's agent out of the world while another owner has the ship. A claimer writes the six axes (and the drive requests) itself each frame, as the player controller does. See [ship flight control](../flight.md#control-ownership).

`Nav.order` on a claimed or piloted ship queues the order and waits; the order begins when orders own the ship.

### The player's autopilot

The player's ship is flown by orders like any other, through `AutoPilotSystem` (`Modules/Constructs/Systems/`). `engage(ship, target, frame)` gives the ship a MoveTo of `Urgent` priority and takes manual input's want for the ship away, so orders own it; with an order already flying, it `Nav.retarget`s that order, or cancels it and gives a new one when either flies to a port (a retarget keeps the order's approach). A point target with a `frame` entity (a point on a belt, which moves with its planet) keeps its offset from that entity's body. The order flies to the point itself (a stand-off of 0), and to an entity's stand-off point. A star is the exception: its stand-off would lie in its heat ([stars](../stars.md#heat)), so the autopilot flies to a point `NavConfig.starStandOff.warnRadii` times the heat's warning radius out, on the line from the star to the ship, and no nearer the centre than `starStandOff.radii` times the star's radius. A ship already in the heat flies out to it. In a system of several stars, a point that lies in another star's heat is turned about the target star to the nearest place outside it. To a station with a free [docking port](../docking.md) that fits the ship, it flies to that port's approach point with the nose along the way in, and does not dock. To any other station, and to an asteroid, it stops at the stand-off with an [arrival facing](#arrival-facing) on the target, so the ship ends with its nose on it; NPC mining flights do the same.

`engagePlace(ship, place)` flies to a thing that is not an entity with a body the whole way (`AutoPilotPlaces`): a rock of a belt or ring, which is an entry of its field's data and an entity only near the player, or a wreck, whose hulk is built only while it is seen. The order is a MoveTo of the point where a ship would stop at such a target (an asteroid's `approachRadii`; `genericGapM` from a wreck), on the side the ship comes from, with a ring's planet as the frame. The point does not change as the rock becomes an entity or stops being one, so the flight needs no new plan; `AutoPilotComponent:getTargetEntity` gives the entity while there is one. A place that is gone (a rock cleared from its field) ends the flight, with a notice. One without a frame that drifts is aimed at again once it has moved 2% of the ship's distance from it.

The order ends as any order does. `AutoPilotSystem` notices it once a frame, gives manual input its want back (the ownership reset zeroes the axes and stops the drive) and releases the order. A manual takeover (see [ship flight control](../flight.md#writers)) calls `disengage`: the order is cancelled and manual input owns the ship at once, so the player's keys act in the same frame; the order system ends the cancelled order at its next update. `Nav.attach` the scene's physics world before engaging, and `Nav.detach` it when the scene goes, which cancels the autopilot's order with the others.

## Estimates

`Nav.estimate` answers "what would it cost to fly there" for AI that chooses between destinations. It plans no waypoints and moves nothing:

```lua
local e = Nav.estimate(ship, planet)             -- { reachable, time, distance, risk }
local request = Nav.estimateMany(ship, candidates)
-- later, once per frame until it is not nil
local estimates = Nav.takeEstimates(request)     -- one result per candidate, in order
```

`from` is a ship or a `Position` (a point needs `flightProfile`), `to` an entity or a `Position`. `flightProfile` and `costProfile` default to the ship's own. An entity `to` is flown to where a MoveTo with no named approach stops (`OrderGoals` is the maths both use): the [approach](#approach-specs) of the flight profile, with the `from` ship's radius. A point `from` has no hull, so its `r` is 0: the profile's radii apply, and the least gap adds nothing. A point `to` is flown to within `pointArrivalM`.

| Result | Meaning |
|---|---|
| `reachable` | `false` when the start or the goal is inside a body's hull (a star, planet, moon or station) or the target entity is gone. `time`, `distance` and `risk` are then `nil`. |
| `time` | Seconds until the ship is within the arrival radius of the goal. |
| `distance` | The path's length in game units: the straight line times `NavConfig.estimateDetourFactor`. |
| `risk` | The cost zones' weighted cost times the length of the straight line inside each, summed (game-unit lengths): the planner's cost of crossing, which a caller weighs against `time`. 0 with no zones. A zone that holds an endpoint counts. |

**Model.** `time` is `TravelDriveMath.travelTime` of the lengthened distance, with the drive when the `from` ship has a travel drive, autopilot drive is enabled and the flight is longer than the shortest drive leg (`PlanFlight.driveMinLength` of the ship's flight profile, as a MoveTo decides), and at top speed otherwise. Where the line passes through a body's drive zone with the drive on, the body's cap (`TravelDriveMath.bodyCap`) slows the drive: the delay is integrated over the stretches inside the zones' influence (`NavEstimate`'s `zoneDelay`) and added to `time`. A body the line runs into, or passes closer than a plan would, is flown round as a plan does: along the tangents to the sphere the planner passes it at (a little over its safe radius) and the arc between them, whose extra length counts in the delay. The delay beside a body is integrated the finer the nearer to it, for one passed close by as for one in the way, so the time doesn't jump as the line clears it; so is the start of a flight that leaves a body close behind. A flight also pays its jump out (`TravelDriveMath.jumpOutDelay`): the charge left (all of `chargeRequired` from idle, the rest while it charges) at top speed, then the climb, which doubles the speed every `driveDoubleS` seconds of the ship's flight profile, until it meets the braking law or the open-space cap. Along the way that climb is one more limit, which grows evenly with the distance flown (`TravelDriveMath.climbLimit`), so where a body holds the ship lower anyway it costs nothing on top. A drive that is still climbing pays the rest of it, and one at the law's speed pays none. Where the start is near a station, the ship flies out of the space where no drive runs before it charges, and where the goal is, it flies the last stretch at top speed (`FlightProfileHelper.stationGap`); a station merely passed costs nothing. The job planner times its agents the same way, every ship from a standing start with its drive's open-space cap. It is not the plan's time: the plan's route and timeline are not computed, so a flight with a detour round a cost zone, or one the drive can't take, is estimated short.

**Course.** `NavEstimate.course` gives the same flight as a course over time (`FlightCourse`): where on the way the ship is, how fast, and what its drive does. Its stretches follow the limits above, and it lasts exactly the estimated time. It can start with the drive running, at the speed the ship has. Virtual ships fly by it ([presence](../presence.md#how-a-virtual-ship-flies)).

**Inputs are positions now.** The scene (bodies, cost zones) and the targets are taken where they are when the estimate is asked for. A target that moves, or a body that orbits across the line, is not led: the estimate is for the flight as if everything stood still. The line is straight, so `risk` ignores the detour a plan would make around a zone.

**Cost.** The calling thread builds the input from a [planner snapshot](system-planner.md#consumers) and the targets, which is plain numbers (`EstimateRequest`). `Nav.estimate` runs the kernel (`NavEstimate`, pure numbers) there; `Nav.estimateMany` sends it to the `NavEstimate` worker (`NavEstimateClient`, one worker, started on first use), so scoring many destinations doesn't block the frame. The batch gives the same numbers as the single form.

**Accuracy.** The detour factor is the planned path's length over the straight distance, measured in the planner sandbox scenarios (`ScenarioMetrics` logs the ratio of each plan). Those systems are sparse; a crowded one plans longer detours, and the factor then needs raising. The `OrdersEstimate` scenario logs a flight's estimated time against the time flown.

## Neighbours

`Nav.neighbours(ship, radius, filter)` lists the entities within `radius` game units of a ship, nearest first, as `{ entity, distance }` rows. `distance` is from the ship's position to the other body's surface, in game units. It reads the physics world's query index, the same one the avoidance senses through, so what a ship avoids and what an AI sees as near are one set. It needs the world attached (`Nav.attach`) and a ship with a rigid body.

- The ship is not its own neighbour. An entity whose body has several colliders is listed once, at its nearest collider. A body that has no entity is not listed.
- `filter(entity, distance)` is optional; the rows it returns `false` for are left out.
- The query runs on the calling thread, once per call. A caller that asks for many ships in a frame keeps within its own budget.

## Replanning

A plan is made for a goal, a cost profile and a set of cost zones, with the ship at rest where it was asked for. A flight plans again when one of them changes, and also on a timer, because the world moves under a plan. There are two ways to swap the plan:

- **Drop.** The goal is another one: a `Nav.retarget` or a Patrol's next point. The old plan ends at a place nobody wants, so it is dropped, and a request that is out with it; the ship flies toward the goal in normal flight while the new plan is made.
- **Refresh.** The ship keeps flying the old plan while a new one is made on the worker, and the new one replaces it when it arrives. The reasons are a **drift**, the ship's cost profile, the cost zones, a stall, a corner and the timer. A drift is a goal that moves and has gone far from where the plan ends: a Follow's slot that moved more than its range, or a MoveTo's target that is not a body the plan rides (a ship) and has moved more than that range. The range is `NavConfig.goalDriftShare` of the ship's distance to the goal, and at least `joinRange` for a Follow ([Orbit and Follow](#orbit-and-follow)) or the goal's arrival radius for a MoveTo. A drift is never a drop: a goal that moves fast would drop each plan before its reply came, and the ship would never get one.

```mermaid
flowchart TD
    G{{"goal is another one"}} --> Drop["drop the plan, fly toward the goal, plan again"]
    D{{"goal drifted from where the plan ends"}} --> Ask
    P{{"cost profile changed"}} --> Ask
    Z{{"cost zones changed"}} --> Ask
    S{{"stalled"}} --> Ask
    C{{"corner passed"}} --> Quiet
    T{{"timer: replanPeriodS"}} --> Quiet
    Ask["announce the swap"] --> Due
    Quiet["no announcement"] --> Due
    Due{"on an arc, or the drive running?"} -->|yes| Wait["wait: the reason stays due"]
    Due -->|no| Req["ask the worker; keep flying the old plan"]
    Req --> Reply{"reply"}
    Reply -->|"a corner was passed meanwhile"| Stale["drop the reply; ask again when due"]
    Reply -->|"no usable plan"| Keep["drop the reply; keep the old plan"]
    Reply -->|"usable, and the ship is not on an arc"| Swap["fly the new plan"]
```

- **When a refresh is asked for.** Not while the ship is on an arc, and not while the travel drive is running or charging: the planner times a path from a ship at rest, so a plan asked for under a drive run would place the bodies late and cut the run short. The reasons stay due and the request goes out when the ship is clear. A request is also not sent when the ship is already within range of the goal.
- **When it is taken.** A reply replaces the plan once the ship is off an arc. A reply is dropped as stale if the ship passed a corner since it was asked for, because the new plan's first corner would then be behind the ship; the reason stays due. A reply with no usable plan is dropped with a warning, and the old plan is flown on. A goal change or the end of the order drops a request that is out, and so does a change of profile or zones, which asks again. A drift keeps it: the reply is taken, and when the goal has drifted from where that request was made, another refresh follows.
- **A refresh after each corner.** After a sharp corner is passed or an arc is flown, never in the middle of an arc.
- **The timer.** The `replanPeriodS` of the ship's [rate class](#update-rate-classes), and the first refresh is offset by a share of it taken from the order's id (`Stagger.of`), so the requests of many orders spread over frames. A plan that flies straight (no plan was usable) is not refreshed by the timer.
- **Zones.** `CostZones.signature` folds the zones' ids, path costs, radii and tags into one number. An order compares it with the one its plan was made under, so a change to any zone asks every flying order for a refresh, near the zone or not.
- **Announcement.** The swap sends `NavOrderReplanned` for a goal change, a drift, a stall, a profile change or a zone change, and not for the timer or a corner. The stall also sends `NavOrderBlocked` ([Events](#events)). While the first plan is still out, the ship has no plan to keep flying: a change of profile or zones asks for it again, and a drift waits for its reply, which is then refreshed.

## Update-rate classes

How often a ship's avoidance runs, and how often its plan is checked, follows what is around it: often near stations and in traffic, seldom in empty space. A ship that has an agent in the navigation world has a *rate class* (`Enums.NavRateClass`: `High`, `Normal`, `Low`; `NavRateComponent` holds it), and `NavConfig.rateClasses` gives each class two periods in seconds:

| Class | `avoidancePeriodS` | `replanPeriodS` |
|---|---|---|
| High | 0 (every step) | 0.5 |
| Normal | 0.02 | 1 |
| Low | 0.05 | 2 |

Only avoidance and its sensing run at the class rate ([update rate](../../engine/nav.md#update-rate)); the steering of the order, the controller and the arrival test run at every step. The class sets the agent's avoidance period when it changes, and the replan period is read when a plan is asked for. A ship that has not been judged yet has the Normal replan period.

`NavRateSystem`, run by `NavOrderSystem` after the zones, judges a ship by the first of these that holds:

1. **A rate zone.** A ship inside a zone entity that has a `NavRateClassComponent` has its class. Inside several, it has the highest rate of them. The component is how a designer marks a station, a gate or a point of interest.
2. **Traffic.** At least `NavConfig.trafficShips` other ships (entities with a `ControlInputComponent`) within `NavConfig.trafficRadiusM`: High. The ships are found with the same physics query as [`Nav.neighbours`](#neighbours).
3. **Empty space.** No body of any kind within the ship's sensing range (`NavWorld:sensingRange`, the range avoidance senses by): Low.
4. Otherwise Normal.

A ship is judged when it first has an agent, then every `NavConfig.rateJudgePeriodS`, the first of the later judgings put off by a share of it taken from the ship's id so that ships are not all judged in one frame, and at once when it enters or leaves a zone (the same check that sends the zone events). A change of class sets the new avoidance period and refreshes the agent, so a ship that was Low and meets a rock is not left on the long period until its next run. The class is dropped with the agent.

An agent keeps the detour its last avoidance run found until the next run, so goal changes call `NavWorld:refresh`: a new order, a new plan, a new leg of a plan. A caller that steers an agent itself (a test, the sandbox) does the same when it sends the agent somewhere else, as a goal set again at every frame does not.

The classes judge by where the ship is, not by what it does. A class for ships in combat, an AI's choice of class and the autopilot's class are not made.

## Events

The events an AI listens to are announced on the event bus, unscoped. An order's events carry the order's entity id as the payload:

| Event | The order |
|---|---|
| `Event.NavOrderDone` | has arrived |
| `Event.NavOrderFailed` | has failed; ask `Nav.failure` why |
| `Event.NavOrderCancelled` | was cancelled |
| `Event.NavOrderSuspended` | was displaced by an order of a higher priority |
| `Event.NavOrderResumed` | is the head again and runs once more |
| `Event.NavOrderArrived` | has reached its goal: each point of a Patrol, the end of a MoveTo (just before `NavOrderDone`), and the ship joining the circle of an Orbit or the slot of a Follow |
| `Event.NavOrderReplanned` | is flown on a new path because what the old one was made under changed in flight: its goal (a `Nav.retarget`, a target that drifted, a Follow's slot that moved), the ship's cost profile, the cost zones, or the ship stalled. Not the first plan, nor the plan after a resume, nor the path to a Patrol's next point, nor a refresh the [timer or a corner](#replanning) asked for |
| `Event.NavOrderBlocked` | is stalled: the ship is no closer to what it flies to, see below |

A zone's events carry a table `{ ship = id, zone = id }`:

| Event | The ship |
|---|---|
| `Event.NavZoneEntered` | is inside a zone it was not inside at the last update |
| `Event.NavZoneLeft` | is outside a zone it was inside, or the zone is gone |

The events are delivered at `FrameStage.PostSim`, so they arrive in the frame loop, not inside the call that changed the order. The order's components stay readable until it is released. A subscriber compares the payload with the ids of the orders it issued.

**Blocked.** A stall is a flight that has come no closer than `NavConfig.blockedProgressM` to what it flies to in `NavConfig.blockedWindowS` seconds (`ProgressWatch`, the rule the navigation sandbox calls a deadlock). What the distance is measured to is the corner the ship flies to on a planned path, and the goal on the final approach. The event is sent once per stall; the order goes on, and progress re-arms the watch, so a ship that frees itself and sticks again is reported again. Only a flight to a goal is watched, not a Hold or an Orbit or Follow that has joined.

**Zones.** The events cover the sphere zones of the system and the ships that have orders (a claimed or suspended ship included): a ship is watched from its first order until its last one ends. The first check announces `NavZoneEntered` for the zones the ship is already inside; when its orders end the watch is dropped with no `NavZoneLeft`. The zone is its sphere: a zone with a parent that has a body is centred on it, and any other zone is at its position. A planet's gravity well can reach past its zone's sphere (the well covers the orbits of its moons), and the event follows the sphere. Events within one update come in the order of the zones' ids.

## Lifetime

The issuer releases an order. The system never destroys one, so a finished order's status stays readable to whoever holds it; an order that is not released stays in the registry. Destroying a ship destroys its queue but not its orders: they fail with `ShipLost` and then wait for their issuer's release.

## Values

`Config/Navigation/NavConfig.lua` holds what orders fly by, authored in metres and converted to game units on use: `pointArrivalM`, the distance from a point at which a ship has arrived, `approachRadii`, the [approach](#approach-specs) of each kind of target in target radii, `genericOrbitRadii`, the radius of an Orbit with no altitude about a target of no kind, and `genericGapM`, the gap between the hulls of the default approach of such a target. A ship's own radii and its least gap are in its [flight profile](../flight.md#flight-profiles). `estimateDetourFactor` is how much longer than the straight line an [estimate](#estimates) takes a flight to be. `blockedProgressM` and `blockedWindowS` are the [stall](#events) rule. `goalDriftShare` is the drift of a target in [replanning](#replanning). `rateClasses`, `rateJudgePeriodS`, `trafficRadiusM` and `trafficShips` are the [update-rate classes](#update-rate-classes): the periods of each class, how often a ship is judged, and the radius and the count of ships that make traffic dense. `arrivalShare` is the share of the gap between the hulls at the stop distance within which a ship has arrived. `driveMinLegTimeS` is the time at top speed that gives the shortest leg the travel drive is used on (and a follower's `joinRange`), and `followLeaveFactor` is the multiple of that range at which a tracking follower goes back to planning. `avoidance` (`horizonS`, `clearanceRadii`, `aimFactor`) is the [avoidance tuning](../../engine/nav.md#tuning) of the navigation world: `Nav.attach` applies it.
