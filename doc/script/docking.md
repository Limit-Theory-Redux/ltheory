# Docking

The `Docking` module (`script/Modules/Docking`) docks ships at stations: a ship takes a port, flies to
it, glides in, stays with the station while docked, and glides out again.

- **Ports.** A station's `DockingPortsComponent` (every `SpaceStationEntity` has one) holds its ports,
  spread around its equator: each has the place a docked ship sits (`offsetRadii`, just outside the
  hull) and an approach point further out (`approachRadii`), both in station radii along the station's
  own axes. The approach point is straight out of the port, which need not look out from the station's middle.
  A docked ship's back points along `upRadii`, or the station's up without one.
  A port is held by one ship from its request until it has left.
- **Closed ports.** `DockingPortsComponent:setOpen(false)` closes all ports of a station: `getPorts` lists none, so
  no ship can ask for one. `getBuiltPorts` still lists them. A station being built whose goods go to a depot has
  its own closed ([construction](construction.md#the-depot)).
- **Phases.** A docking ship has a `DockingComponent` with its station, port and phase
  (`Enums.DockingPhase`):
  1. `Approaching`: a navigation `MoveTo` to the station with a `StandOff` of `approachGapM` (1.5 km)
     off its hull. A loose stand-off is what navigation arrives at reliably; the precise part is the
     glide's. To a large berth the `MoveTo` has a `Point` approach on the berth's axis instead (below).
  2. `Entering`: the order is done; `DockingSystem` claims the ship's controls (`Nav.claim`), makes its
     body kinematic and glides it along a traffic path: out or in to the approach ring (the ports'
     approach points' distance), round the ring to the port's own, and straight into the port. On the way
     round its nose turns to the port, so it flies in nose first; in the port it turns round within
     `turnRoundS`, its nose out for the way it leaves (`glideFacing`). A large berth's path has no arc
     (below): the ship turns its nose out on the way and backs in.
  3. `Docked`: the ship is held in the port as the station moves and turns.
  4. `Leaving`: the ship glides back to the approach point; then its body is dynamic again, its
     controls go back to its orders (`Nav.unclaim`), the port is freed and the component removed.
  5. `Failed`: the flight to the approach point failed or the station is gone. `release` ends it.
- **Use.** `DockingSystem:requestDock(ship, station, evict, preempt)` (false when no port is free),
  `undock(ship)`, `phaseOf(ship)`, `isDocked(ship)`, `release(ship)`, `countPorts(station, radiusM)`
  (the ports that take a ship that large; a small ship's when nil), `canTake(ship, station)`.
- **Yielding.** `setYieldRule(rule)` names the docked ships that give their port up. A request with
  `evict` at a station whose ports are all held sends one such ship on its way and takes its port
  (at once for a virtual ship, which leaves at once; on a later request for one that glides out).
  The economy's rule is a ship whose captain has no job, which only waits there for work: traders
  and the player evict, a ship that comes to wait does not. The ship the player has picked on the
  Shipyard's Sell tab keeps its port while they are docked there, ordered in to be sold
  (`AgentCommands:keepsPort`); any other ship ordered in gives way.
- **Priority.** A request with `preempt` at a station whose ports are all held takes the port of
  the ship farthest off among those still on their way to it (`bumpApproaching`): that ship's docking
  ends, and it asks again later. The player's requests preempt.
- **Timing.** The system runs at `PreSim`, before the frame's physics step. A glide takes its path's
  length at `glideSpeed`, within `minGlideS` and `maxGlideS`, eased in and out, and the turn round in a port
  on top: `glideSpeed` (the ship's own top speed, for a slower ship) is the
  glide's average speed, and its peak is 1.5 times that (more when `maxGlideS` cuts a long path
  short). A held or gliding ship's kinematic target leads the station by its velocity over the
  step, so it keeps its place on a moving station.
- **Collisions.** A held or gliding ship is kinematic and out of collisions, so docking traffic
  passes through other ships; neither physics nor navigation sees it as an obstacle. At an ordinary
  station that is all; a station with traffic control keeps its glides apart (below).

## Repairs

Every station mends the hull and the armor of a ship docked there (`ShipRepair`, the numbers in `RepairConfig`).

- **The price** is worked out when the work begins. For the whole ship, its hull and the plates its kind is built
  with (`ShipFit.strengthOf`), it is half the alloy and steel of its drydock recipe, and labour of a quarter of that
  metal's start price, times 1 + the station's lawlessness (`LawlessnessSystem:levelOf`). A point of armor costs
  what a point of the hull does.
- **The metal** comes from the station's stock (what it has up for sale is part of it) at its asking price. What it
  lacks comes from the player's hold and their warehouse there, for the ship they fly, at no cost; the rest from
  outside, at `ConstructionConfig.importFactor` times its start price, which the station pays on.
- **The work** takes 1 % of that a second, the hull first and then the armor. It is billed and uses up the metal as
  it goes, so a ship that leaves half-way has paid for what was mended. It ends when the owner's credits run out. An
  owner pays nothing at a station whose account is their own, but for metal from outside.
- **The player** starts it with the button on the Ship overview's hull line, or on Fleets for another of their ships
  that is docked (`RepairButton`), and can end it there. Nothing forces a repair.
- **Captains** of anyone else have a ship with less than 80 % of its hull and armor left mended when it docks, if
  the owner can pay for all of it, and stay in port until it is done. This is decided on the `Docked` event.
- **Home fleets**: a ship at anchor by its base is mended there by the same rule, without a port, until its group
  sails (`HomeFleetSystem`).
- Modules are not part of it. `Tests/Docking/ShipRepairTest` checks the rules.

## Large berths

Ships of `berthShipM` (100 m in radius) or more, the big working ships and capital ships, don't use the
ordinary ports: those sit just outside the hull, where a hull hundreds of metres long would pass through the
station. Every ordinary station has two large berths instead (`DockingPortsComponent:setBerths`), as X4's
stations have docks for large ships apart from their pads.

- **Where.** A berth runs out from the hull along the station's up axis (1100 m long, for ships up to 550 m in
  radius) or its down axis (700 m long, ships up to 350 m). It starts where the hull's mesh ends on that side,
  clear of the moving parts as far as they reach turning (`StationGenerator`), not at the bounding sphere, so
  a ship docks against the hull. Berths come after the other ports, so those keep their numbers.
- **Which ships.** `fits` sends a ship of `berthShipM` or more to a berth up to half the berth's length
  (`maxShipRadiusM`), and a smaller one to the other ports. Of the free berths it takes the one that fits it
  most closely, and of those that fit it as well, one in the cave of a station built into a rock before one
  outside it (`outer`), then the nearest. A ship that fits no port of a station is refused (`canTake` false): the economy's agent drops
  that job, not waiting for a port that will never take it. An asteroid base has no berths, and its cave
  berths take only ships that fit the tunnel.
- **The place.** By the ship's size (`portPlace`): the ship docks on the berth's axis, nose out, its stern
  `berthGapM` (40 m) off the hull, and its approach ring lies `berthApproachM` (600 m) past the berth's far
  end.
- **The way in.** The ship flies to a point on the axis (`berthPoint`): `berthArrivalRadii` (2) of its own
  radii past the ring, and at least `berthPointMinRadii` (1.15) station radii from the centre, as a ring
  can lie inside a large station's safe sphere. The player's autopilot flies to the same point. Navigation
  calls a flight done within 2 ship radii of its point, with the ship still moving, so the glide may start
  well off the axis, but outside the ring. It goes straight to the axis at the ring, then along it into the
  berth: inside the ring the ship stays in the hologram.
- **Holograms.** `BerthGuideSystem` draws the berths in thin lines (`HoloLines`, `vertex/guide_line.glsl` and
  `effect/berth_guide.glsl`), which keep a clean width at any distance, and its lights a length of a pixel and a
  half on the screen from any side, weaker by as much as they grew, so they don't flicker. What a berth shows
  depends on the player's ship:
  - The berth it's on its way into: the whole guide, in green. A frame at the ship's stern and one at its bow with
    the edges between them and a mark each 100 m, then only the frame's corners every 300 m along the approach,
    wider and fainter outward, and a light running in toward the hull. The lane is fitted to the ship (`fit`): its
    body's width and height with a quarter's room, and its length. It fades as the ship lines up and closes in, and
    leaves the middle of the view clear. Docked and on the way out, the berth's marker is green.
  - A free berth: a small marker where the hull ends, cyan, or amber when it's too short for the ship.
  - A free berth, for a small ship, which can't use it: faint lights at the marker's corners.
  - A berth another ship flies to: as a free one, but dim. One it holds: nothing.
  - Frames take the station's form ([Hull surfaces](hull-skin.md)): an octagon, a hexagon, lobes or a square.
  - One render entity draws them all in the additive pass. They fade out between 15 and 25 km from the camera and are
    skipped beyond, so their cost is per station near the camera, not per ship.
  - `Testbeds/BerthHolograms` takes pictures of them from a freighter, an industry ship and a small ship.
- **Cargo.** A trade at a berth waits for the station's drones to move the cargo, its mass over
  `EconomyAgentSystem.berthRate` (60 a second), on top of the service time. Meanwhile `startTransfer` marks
  the ship, and `StationDroneSystem` flies six of the station's drones, four times a bay drone's size, between
  the bay nearest the berth and the ship's side: with a crate on the way out while the ship loads, on the
  way back while it unloads. Only near the camera, as for the other drones.
- **Planning.** `JobSnapshot` gives the planner each station's berths (`bigReach`: the largest big ship a
  port takes, and a free port takes) and each ship's size, so a big ship plans no job at a station that can't
  take it and parks only at a free berth (doc/script/economy.md, Big ships).

## Traffic control and paths

A station whose `DockingPortsComponent` has `traffic` (an asteroid base: `doc/script/asteroid-bases.md`)
docks ships along paths, by size, one glide at a time. Ordinary stations keep the glides above; their
code path is unchanged.

- **Ports by size.** A port's `maxShipRadiusM` is the largest ship (its body's bounding radius) it
  takes. A request takes the free port that fits the ship most closely, so a small ship takes a small
  berth (in the cave) while one is free and leaves the large ones (outside it) to large ships. Of ports
  that fit equally, it takes the one nearest the ship. A ship
  that no port takes is refused; one that fits a port that is held waits for it.
- **Holding slots.** Every ship that asks, with a port or without, flies a `MoveTo` with a `Point`
  approach to a holding slot of its own: slots on a ring round the mouth's axis, past the planner's
  safe sphere round the base (the base is a station obstacle to it), as far apart as twice the largest
  ship the base takes and more. A ship gets the free slot nearest it, so ships that come side by side do
  not cross each other's ways. Ships hold there as ordinary bodies, so physics and navigation keep
  them off the rock and off one another. A ship without a port takes one as one frees, in the order
  ships asked; it never takes a held one.
- **The lane.** One ship glides at a base at a time: it holds the lane from the start of its glide in
  or out until it is docked or gone. When the lane is free, a docked ship that asked to leave goes
  first (in the order they asked); else the first ship at its slot with a port glides in. `undock`
  of a ship at such a station only asks: it leaves when the lane is its. A virtual ship needs no lane:
  it docks as soon as it has a port and has reached its slot, and leaves at once.
- **Where a flight starts.** A port lies inside its station's hull, and a flight from inside a hull reaches
  nothing by its estimate. So `startOf` gives a ship in a port the place past the hull it flies from: captains
  plan from it while docked, and a virtual ship is there when it leaves.
- **Paths.** A port's `pathRadii` are its way in: from its gate (outside the cave's mouth, or beside an
  outer berth) through the mouth and the tunnel to the chamber's middle. Its `approachRadii` is where
  the glide leaves the holding level, on a straight line in to the gate; `exitRadii` is past it, where
  a launch ends. Glides in and out are one smooth curve through these points (`Shared/Helpers/DockPath.lua`:
  a centripetal Catmull-Rom spline, which neither overshoots nor loops), sampled by arc length.
- **Speed.** Each sample has a speed limit: `caveSpeedM.outside` out on the line (never more than the ship's own top speed), `crawl` from
  `crawlLeadM` before the gate to the first point past the mouth, `tunnel` inside (crawl for a dent),
  and a limit that eases the ship into its berth and out of it at `berthAccelM`. The ship speeds up and
  slows down at `caveAccelM` at most between them; a launch leaves its exit at `exit` speed and flies on
  with it. A glide takes `maxCaveGlideS` at most.
- **Orientation.** Each sample has a frame (the curve's tangent and an up carried back from the berth),
  so the ship banks with the curve; a glide in turns from the ship's own orientation onto the curve over
  its first leg and into its berth facing (nose back along its way in, the station's up) over its last.
  A launch starts from that facing.
- **Clamps.** A berth's clamp (a station part) closes on a ship that has come to rest and lets go
  before it leaves: a launch waits `clampS` in the berth first.
- **Near and far.** A ship within `animateRangeM` of the camera moves between samples, turns between
  their orientations and burns its engines as hard as it flies fast (idle at rest and docked); a
  farther one steps from sample to sample on the same timing. Either way a glide is a kinematic body
  following precomputed samples, as cheap as a station glide.
- **Effects.** `DockingEffectsSystem` (at `PreRender`, near the camera only) swings the clamps and runs
  the cave's guide lights: a few point lights, pooled per base, lighting up in a run ahead of a ship
  gliding through the tunnel.

`Docking/CaveDockingTest` docks fighters, haulers and frigates at bases with tunnels and dents and a
crowd of small ships at one base, and checks the lane, the berths' room, every glide sample's clearance
off the rock and the kit, and that no two ships come within their radii.
