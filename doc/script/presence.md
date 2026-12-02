# Presence: data until seen

A star system with one or two thousand ships can't keep every one as a physics construct with
turrets, a flight controller and a navigation order. Most of them are far from the camera, where
nothing needs their hull, their collision shape or their turrets' aim. Presence keeps such entities
as data and builds their construct only where they are seen.

## The pieces

- `PresenceComponent` (`Modules/Presence`): the entity's materializer `kind`, whether it is
  `materialized`, and its `drive`: which body is the truth while it is materialized.
- `VirtualBodyComponent`: where it is and how it moves without a physics body (position, velocity,
  rotation, drag).
- `PresenceSystem`: every frame it moves the virtual bodies; every `checkS` it materializes the
  entities within `materializeRange` of the active camera and dematerializes those beyond
  `dematerializeRange`. The gap between the two keeps an entity at the edge from going in and out.
  A run without a camera (the headless economy sim) keeps everything virtual.
- A **materializer** per kind, registered with `PresenceSystem:register(kind, { materialize,
  dematerialize })`: it builds the construct where the virtual body is and returns its body, and
  takes it down again. The entity itself stays.

The two drives:

| Drive | While materialized | Used by |
|---|---|---|
| `virtual` | The virtual body moves on; the construct (kinematic) is placed on it | Wrecks |
| `physical` | The construct flies; its body is copied into the virtual one, so it dematerializes where it is | Ships (planned) |

## Wrecks

A ship whose hull is destroyed is taken out of the scene by the spawner a moment later (its death
explosion is taken from its body first): its jobs end, its weapons and construct go, its crew lose
their post (`CrewSystem`: `ShipLost`, then free for another). It leaves a wreck (`Modules/Salvage`):
a `WreckComponent` with the kind and hull design it was, the scrap its hull yields (`ShipKindDefs`
`scrap`), the cargo it carried and its integrity (`wreckIntegrity`). Its virtual body drifts on
from the ship's last motion, slowed by `WreckSystem.drag`.

Seen, a wreck is materialized as a hulk: the ship's hull without weapons or crew, kinematic, out of
the weapons' targeting. Shots that hit it wear the wreck's integrity, which stays with the wreck
when the hulk is taken down. A wreck is gone when it breaks up (no integrity left) or is salvaged
empty.

## Salvage

A salvage job on the job board for ships with a mining laser (the salvage tool): fly to where a
wreck drifts, cut its scrap into the hold, sell it to a station that recycles it (a foundry's Scrap
Smelter turns scrap into iron). Salvage works on the wreck's data, so it runs the same whether the
wreck is a hulk or not (`doc/script/economy.md`, Salvage). A wreck salvaged empty is gone. Still to
come: the laser's beam on a seen hulk while it is salvaged, and the cargo left in a wreck.

## Planned: virtual ships

Ships get the same treatment, with a `physical` drive: a virtual ship has no hull, turrets, collision
shape or flight controller; what it does is resolved over time instead of flown. This is the
attention level that legacy had and never filled in (`economy-legacy.md`), and the way to 1-2k ships:
only what is seen pays for physics, aim and rendering.

### What a virtual ship is

The ship entity stays (its id, crew, agent components, cargo, ledger and faction are untouched); only
its construct goes. It keeps:

- `VirtualBodyComponent`: position, velocity, rotation (its nose), drag.
- `PresenceComponent` (kind `ship`, drive `physical`): whether it is materialized.
- A `VirtualShipComponent` (new): what building the construct again needs (kind, hull design seed
  and generation, hull scale, weapon loadout), and what the construct held that must outlive it: hull
  health, shield charge, capacitor charge, fires, the turrets' cooldowns are dropped (not worth
  keeping).

### Materializing and dematerializing

- **Materialize** (camera within `materializeRange`, as wrecks now): build the hull, turrets and
  weapon battery from `VirtualShipComponent` where the virtual body is, with its velocity and
  rotation; set hull health and shield from it; give the navigation order back to the flight systems
  (the order entity survives; its agent slot is created again); register the battery with the
  weapons; re-attach the crew post's components to the new construct.
- **Dematerialize** (beyond `dematerializeRange`, never while in a fight the camera can see, never
  while docking's glide or a mining run's circle is under way: those finish first): copy the body
  into the virtual body (`physical` drive), store hull health and shield, remove battery, turrets and
  construct; the navigation order is kept, its agent slot freed.
- Both are cheap enough to do a few a frame: `PresenceSystem` spreads them (`FrameScheduler`), the
  nearest first.

### What each system does with a virtual ship

| System | Materialized | Virtual |
|---|---|---|
| Navigation | flies the order (agents, plans, drive) | moves the virtual body along the order's route at its estimated speed (`NavEstimate`): straight legs, the travel drive's ramps, no steering; arrival when the estimate's time is up |
| Docking | glides into a port | docks at once on arrival (a free port is still held), undocks at once |
| Economy | stages as now | the same stages: buy, sell, mine (a mining run's yield by rate and time, no circle or beam) |
| Combat | weapons fire, tactics fly | fights resolved by rates: each side's damage a second from its armament and its target's defense; hits, shields and losses as now (death leaves a wreck as now); fleeing by the same rules |
| Crews, provisions | as now | as now (data already) |
| Rendering, labels | as now | nothing (the system map shows the virtual body) |

### Virtual ships now (dormant constructs)

A ship's entity is its construct's root (its crew, agent, cargo and ledger are on it), so taking the
construct down needs the hull builders to build onto a living entity, which they don't yet. Until
they do, a virtual ship keeps its construct but leaves the scene: `DormantShipSystem` makes an
economic ship virtual (`DormantComponent`) more than `sleepRange` from the camera (any, with no
camera), unless it is fighting, someone's target or ward, or gliding in or out of a port.

- **Out of the scene**: its body leaves the physics world, its `ControlInput` and `GravityWell` come
  off (so the flight, drive, gravity and navigation systems pass it by; it keeps its `TravelDrive`,
  which its legs' estimates and its captain's planning count), its battery leaves the weapons' run,
  its target is disabled and its render hidden.
- **Flight**: a virtual ship flies four kinds of head order, and no others. `move` flies a MoveTo (a
  job's leg or a docking's approach) straight at the order's goal (`OrderHandlers`' MoveTo goal), at
  the leg's length over the navigation estimate's time (`Nav.estimate`), and ends it done on arrival
  (`Nav.complete`, which sends the flight's arrival event as a flown arrival does); `moveAlong` flies
  a Follow and a Patrol (below); a Hold keeps it where it is. The order's status stays as it was
  (Active) while the mover flies it. A ship whose head order is another kind (an Orbit, a Seek) isn't
  made virtual, and a virtual one given such an order comes back into the scene to fly it. The mover
  is coarser than the navigation world: a leg flies straight at its estimated speed, a Follow closes
  on the leader rather than holding the slot, and the facing goal is not kept. Navigation treats a
  virtual ship it flies to as a moving point, not a body to ride on.
- **Docking**: a virtual ship docks at once on arrival and leaves its port at once, with no glide;
  in port it is placed by the port, held, as a docked ship is.
- **Mining**: a virtual ship's run takes ore at the rate flown runs take it (`MiningSystem:expectedRate`;
  virtual runs don't teach it), with no circle or laser.
- **Waiting**: one that waits with no order waits by the nearest station, moving with it.
- **Fighting**: fighting ships go virtual too (not while flying maneuvers). A virtual ship flies a
  Follow order toward its leader or target (a raider its prey, an escort its ward, a wingman its
  leader), `followGap` short of it and up to `chaseFactor` times its speed, and a Patrol order
  through its points (round to the first for a loop, done at the last point otherwise). A virtual
  raider holds up virtual prey as data (the raid is data already). An
  armed virtual ship fights a hostile armed target within `fightRange` by its kind's `virtualDps`
  (`ShipKindDefs`), reported as hits are (`DamageEvents`), so the target dies and leaves its wreck as a
  shot-down ship does, and bounties pay as for hits. A fighting ship and its target or ward are
  decided together, so neither flips in and out of the scene: both are in the scene while either is
  within `sleepRange` of the camera, else both may be virtual; one that fights a ship that can't be
  virtual (a station, the player's) stays in the scene. A ship in the scene that follows or circles a
  virtual one brings it into the scene (`OrderHandlers`).
- **Back in the scene** where it is, when the camera comes within `wakeRange`, when a raider picks it
  as prey or an escort takes it as its ward; its order then flies on from there, a docked one is
  held in its port, a mining one glides onto its circle. It comes back moving as the mover moved it
  (or at rest), with its controls at rest and its travel drive idle.

`LTHEORY_NO_DORMANCY=1` turns it off.

### Steps

1. Dormant ships, as above. Still to do: `VirtualShipComponent` and a `ship` materializer that takes
   the construct itself down (the hull builders building onto an existing entity), so a virtual ship
   also costs no turrets or registry entities.
2. Virtual flight: done (as above). Legs fly at the estimate's time, where flown legs take longer,
   so virtual trips are somewhat shorter than flown ones.
3. Virtual docking and mining: done (as above).
4. Virtual combat by rates: done (as above). Shields are not counted in virtual fights yet.
5. Tuning: ranges, spreading, the frame budget at 1-2k ships.

### Checks

- A ship that materializes and dematerializes a hundred times ends where its order takes it, with its
  hull and cargo as they were.
- The economy sim (no camera: everything virtual) gives the same trade, mining and fleet numbers
  within noise as with ships flown, at a fraction of the frame time.
- Wrecks: a wreck seen and left again folds back to data with its integrity (verified: as the camera
  tours the stations, hulks are built within `materializeRange` and taken down beyond
  `dematerializeRange`).
