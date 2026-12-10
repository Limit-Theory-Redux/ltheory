# Docking

The `Docking` module (`script/Modules/Docking`) docks ships at stations: a ship takes a port, flies to
it, glides in, stays with the station while docked, and glides out again.

- **Ports.** A station's `DockingPortsComponent` (every `SpaceStationEntity` has one) holds its ports,
  spread around its equator: each has the place a docked ship sits (`offsetRadii`, just outside the
  hull) and an approach point further out (`approachRadii`), both in station radii along the station's
  own axes. A port is held by one ship from its request until it has left.
- **Phases.** A docking ship has a `DockingComponent` with its station, port and phase
  (`Enums.DockingPhase`):
  1. `Approaching`: a navigation `MoveTo` to the station with a `StandOff` of `approachGapM` (1.5 km)
     off its hull. A loose stand-off is what navigation arrives at reliably; the precise part is the
     glide's.
  2. `Entering`: the order is done; `DockingSystem` claims the ship's controls (`Nav.claim`), makes its
     body kinematic and glides it along a traffic path: out or in to the approach ring (the ports'
     approach points' distance), round the ring to the port's side, and into the port, turning its
     nose out of the port.
  3. `Docked`: the ship is held in the port as the station moves and turns.
  4. `Leaving`: the ship glides back to the approach point; then its body is dynamic again, its
     controls go back to its orders (`Nav.unclaim`), the port is freed and the component removed.
  5. `Failed`: the flight to the approach point failed or the station is gone. `release` ends it.
- **Use.** `DockingSystem:requestDock(ship, station, evict, preempt)` (false when no port is free),
  `undock(ship)`, `phaseOf(ship)`, `isDocked(ship)`, `release(ship)`, `countPorts(station)`.
- **Yielding.** `setYieldRule(rule)` names the docked ships that give their port up. A request with
  `evict` at a station whose ports are all held sends one such ship on its way and takes its port
  (at once for a virtual ship, which leaves at once; on a later request for one that glides out).
  The economy's rule is a ship whose captain has no job, which only waits there for work: traders
  and the player evict, a ship that comes to wait does not.
- **Priority.** A request with `preempt` at a station whose ports are all held takes the port of
  the ship farthest off among those still on their way to it (`bumpApproaching`): that ship's docking
  ends, and it asks again later. The player's requests preempt.
- **Timing.** The system runs at `PreSim`, before the frame's physics step. A glide takes its path's
  length at `glideSpeed`, within `minGlideS` and `maxGlideS`, eased in and out: `glideSpeed` is the
  glide's average speed, and its peak is 1.5 times that (more when `maxGlideS` cuts a long path
  short). A held or gliding ship's kinematic target leads the station by its velocity over the
  step, so it keeps its place on a moving station.
- **Collisions.** A held or gliding ship is kinematic and out of collisions, so docking traffic
  passes through other ships; neither physics nor navigation sees it as an obstacle.
