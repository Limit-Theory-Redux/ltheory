# Drones

Drones are small crewless craft that a carrier launches at hostile ships near it
and takes back aboard when the fight is over. They live in `script/Modules/Drones`.

## Pieces

| Piece | Where | What it does |
| --- | --- | --- |
| `DroneKindDefs` | `Shared/Definitions` | The kinds of drone: hull size and strength, armament, flight profile, how close they orbit and escort. |
| `DroneBayComponent` | `Modules/Drones/Components` | On a carrier: the drones aboard and out, its engage range, launch, recall and rebuild timings, the hostiles it engages. |
| `DroneComponent` | `Modules/Drones/Components` | On a drone: its carrier, its slot, its state (escort, engage, return), its target and navigation order. |
| `DroneSystem` | `Modules/Drones/Systems` | Runs the bays and flies the drones, at PreSim. |
| `DroneHull` | `Shared/Generation/Hulls/Generators` | The hull generator (`"drone"`): a lofted faceted body, stub fins, one nozzle, a pair of small gun sockets. |
| `HullStyleDefs` kinds' `Drone` | `Shared/Definitions` | Each style's drone design and its plume. |
| `ArmamentRecipes.Drone` | `Shared/Definitions/ArmamentRecipeDefs.lua` | Two small guns from the style's doctrine (`drone`). |

A ship's drone bay is a module in its loadout (`LoadoutDefs`; a frigate's holds
four strike drones, a battleship's eight), which `ShipFit` gives the ship as its
bay when it is built ([Ship modules](fitting.md)). A bay that is lost or broken
launches no more; the drones in flight stay out until they are recalled. One
that is switched off or without power keeps its drones and launches and builds
none; one short of power builds slower ([Power](power.md)).

A kind without an armament (`Builder`, the industry ship's) never launches: its drones only build
([construction](construction.md#work)), which is counted, and drawn near the camera without bodies.
All drones aboard build, the strike drones too.

A worn bay has room for fewer drones ([Wear and repair](fitting.md#wear-and-repair)): those it can't hold any
more are lost. Once it is mended it builds them again, as it does the ones lost in a fight.

## Behaviour

- **Bay**: every second (staggered per carrier) the bay scans the targets once
  for hostiles within its range of the carrier and keeps the nearest three. With
  any, it launches a drone every `launchS` until all are out (once their hull
  is made, over frames from the bay's first scan near the camera); with none for
  `quietS`, its drones return. A drone lost is rebuilt after `rebuildS`. Drones out when the
  player leaves the system are taken aboard.
- **Drone**: thinks every half second (staggered) and never scans: it takes its
  pick among its bay's targets by its slot, so the drones spread over them. It
  flies navigation orders: a `Follow` slot round the carrier while it escorts,
  an `Orbit` round its target with its nose on it while it engages (its turrets
  track and fire by themselves, `WeaponBattery`), a `MoveTo` back to the carrier,
  where it is taken aboard. A drone that strays past the leash breaks off.
- **Loss**: a destroyed drone breaks up (the death effects of
  `WeaponCombatSystem`) and is taken away a second later. A lost carrier leaves
  its drones to finish their fight; then they go dark.
- **Surrender and jumps**: a carrier that gives up launches nothing and calls its
  drones back, their guns at rest; taken over, they are its new owner's. A jump
  takes the drones that are out aboard.

## Strength

A carrier's drones count in what it brings to a fight (`BattleSystem.dronesOf`):
the guns of those aboard and out, and their hulls, which draw fire off it.

## Scale

Drones only exist in flight near the camera and only in a fight: a carrier that
goes virtual (`DormantShipSystem`) takes its drones aboard at once, and a quiet
bay recalls them. A drone has no crew, economy, job or wreck. The only scan is
one per bay per second; the drones' flight is the navigation world's.
