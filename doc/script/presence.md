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

### What looks at the scene

Nearness is measured to the active camera (`Modules/Presence/Sight.lua`). While a camera looks from elsewhere than the
player's ship (the map's, `MapView:useWorldCamera`), that ship is looked from too: a fight round it goes on in the
scene, not by rates. The ship the camera goes along with is as far as the camera keeps from it, however fast it flies
(`Sight.goAlong`). Such a camera can leave entities out: they are no nearer for it, so a ship the player must not see
stays virtual however close the camera comes.

A ship kept as data stays a contact: the [contact index](contacts.md) takes its position from its
virtual body.

The two drives:

| Drive | While materialized | Used by |
|---|---|---|
| `virtual` | The virtual body moves on; the construct (kinematic) is placed on it | Wrecks |
| `physical` | The construct flies; its body is copied into the virtual one, so it dematerializes where it is | Ships (planned) |

## Damage and death

A hull that is hit (`DamageEvents`) gets a `HullDamageComponent` (`HullDamageSystem`): its share of
health lost and when it was last hit. The hull material draws it (`shiphull.glsl`, `drawUser[1]`):
scorch patches spread as the damage grows; past a third of it, breaches open in the worst of them,
dark holes with rims glowing hot that flare at each hit; past 45%, 70% and 88% a breach vents
atmosphere and sparks (`FireSystem` plumes in their vent style). Only hit hulls are tracked, vents
only near the camera and at most `maxVents` in all; a repaired hull closes them and looks whole again.

When its health runs out, whoever sees it die (`WeaponCombatSystem`) starts its death
(`DestructionSystem`), in stages by its size class:

1. **Last seconds** (half a second for a fighter, up to four for a capital ship or station):
   secondary explosions at points round its hull, each a jet out of it that flares its breaches; fires break out.
2. **Final blast**: a brief white flash whose light reaches three times the fireball's (the hulls
   round it light up), and the hull's fuel, air and vaporised metal flung out (`VacuumBlast`, more
   for a hold of gas), its fire about three and a half hull radii wide (shorter and dimmer the smaller the hull is
   for its size class: `Config.weapons.deathExplosion` holds the largest hull's of each), a spray of shrapnel
   (`DebrisSystem`) and a kick to the camera if it is close.
3. **How it ends**: it breaks into a debris field (more often for small craft), or its hull stays,
   burnt out, burning a while or dark. A station burns out; it does not break up.

The spawner takes a dead ship out of the scene only once its death is over (`isDying`).

## Debris fields

A hull that breaks up is cut into pieces of its own mesh (`HullCutter`: cells round seed points
spread over the hull, each triangle to its nearest; each piece closed with a fan over its torn edge,
tagged as a cut face the hull material draws as the hull's insides, glowing along the break). The
pieces are made once per hull design, count and seed, and shared. They are cut while the hull dies, a little each
frame (`DebrisFieldSystem:prepare`), and its final blast waits for them for up to three seconds.

The pieces fly out from where they were on the hull, slowing as they spread, and tumble on; they
are burnt from the break, so their embers and cut faces cool from glowing to dark. A piece's place
is a function of the time since the break (`DebrisFieldSystem:place`), so nothing is simulated while
a field is out of view and it is built again exactly where it would be. The field's middle follows
its wreck's virtual body.

The pieces hit the player's ship, and it pushes them aside (`DebrisContactSystem`,
`Config.game.wreckDebris`):

- **Hits**: every step, the ship's path is swept past each piece of the fields near it, against
  where the piece's path has it, so a hit counts at any speed (at travel speed a body would pass
  through a piece in one step). Above a closing speed, the piece's energy is damage: small and
  capped (wreckage scrapes, it is not a weapon), to the shield first, with sparks. A blast's
  shrapnel hits the same way, at a lower cap, and is gone in the hit.
- **Pushing**: only the few pieces nearest the ship are in physics (`DebrisFieldSystem:loosen`), each
  moving as its path had it, so the ship pushes them and they knock against it. A piece the ship
  hits is knocked away along the hit. Past the reach, a piece is let go (`settle`): it drifts on
  from where it was pushed to, as fast and turning as it was, slowing as the pieces do. Its path
  starts there, so it is never pulled back to the one it had. A wreck's largest piece is its body
  and is never pushed.
- **Cost**: a field away from the ship costs one distance check a step, and a piece of a near
  field one sweep. The bodies are the pieces' own, there are at most `bodies` of them, and nothing
  is allocated per step. Only the player's ship has pieces round it.

Bounded for a crowded system: at most `maxChunks` pieces are built at once (a field built past that
gets its largest pieces), taken-down pieces wait in a pool for the next field of the same design
(`maxPooled`), fields come and go with their wreck's presence (out of view past
`dematerializeRange`), and a system keeps at most `WreckSystem.maxWrecks` wrecks (the oldest go).

## Wrecks

A ship whose hull is destroyed is taken out of the scene by the spawner once its death is over: its
jobs end, its weapons and construct go, its crew lose their post (`CrewSystem`: `ShipLost`, then
free for another). It leaves a wreck (`Modules/Salvage`): a `WreckComponent` with the kind and hull
design it was (or the debris field it broke into), the scrap its hull yields (`ShipKindDefs`
`scrap`), the cargo it carried with the ship parts that came through (a computer, sensor or
thruster, more often from a hull left whole), its modules with the health they had left
([Wear and repair](fitting.md#wear-and-repair)) and its integrity (`wreckIntegrity`). Its virtual body
drifts on from the ship's last motion, slowed by `WreckSystem.drag`.

Seen, a wreck is materialized as a hulk: the ship's hull without weapons or crew, kinematic, out of
the weapons' targeting; or, if it broke up, as its debris field. A hull may take some frames to
build: it is not started again meanwhile, and taken down if its wreck is gone when it is done.
Shots that hit a hulk wear the wreck's integrity, which stays with the wreck when the hulk is taken down. A wreck is gone when it
breaks up (no integrity left) or is salvaged empty.

### Wrecks left behind

A jump tears down the system the player leaves. Its wrecks are first written into a record of it
(`LeftWrecks:leave`), as a save writes them, and come back when the player does (`LeftWrecks:enter`):
where they lay, with their cargo, scrap and log. The log's factions are found again by name; the ships
and stations it names are gone. The wrecks at a signal's site are its site's, which makes them itself.

Kept are at most `perSystem` (40) wrecks a system, the emptiest going first and of equally empty ones
the oldest, and `inAll` (400) in all, those of the system left longest ago going first. The records are
the save's optional `salvage.leftWrecks` section; a save without it has none. While the player is away
the wrecks lie still: nobody salvages them, and they do not drift. Drifting canisters are not kept.

Neither a save nor a record holds a debris field, only the seed its hull broke up by
(`WreckComponent.brokeSeed`). When such a wreck comes into view, its field is made again from it over a
few frames (`WreckSystem:breakAgain`), cold and drifted apart, with the share of its pieces salvage has
left. A wreck saved without the seed comes back as a whole hulk.

## Salvage

A salvage job on the job board for ships with a mining laser (the salvage tool): fly to where a
wreck drifts, cut what it holds into the hold, sell it to a station that bids for it: scrap to a
station that recycles it (a foundry's Scrap Smelter turns scrap into iron), cargo and parts to
whoever buys them (a shipyard's drydock builds hulls from computers, sensors and thrusters). Each
item left in a wreck is an offer of its own (`JobBoardSystem`). Salvage works on the wreck's data,
so it runs the same whether the wreck is in view or not (`doc/script/economy.md`, Salvage); in view,
the salvager's laser plays on the hulk or the field's largest piece, and a debris field loses its
smallest pieces as its salvage goes. A wreck salvaged empty is gone.

The player salvages too (`PlayerSalvageSystem`): by a wreck in view (within `reachM` past both
hulls) the HUD shows what it holds; holding the salvage key (V) cuts into it, the most valuable item
first and the scrap last, into the hold while there is room, to sell at a station's market.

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
  its target is disabled and its render hidden. Its well comes back with the drag the ship has by then: it
  may have loaded meanwhile (`Presence/VirtualWingTest`).
- **Flight**: a virtual ship flies four kinds of head order, and no others. `move` flies a MoveTo (a
  job's leg or a docking's approach) straight at the order's goal (`OrderHandlers`' MoveTo goal), at the
  speeds a flown ship has on the way ([below](#how-a-virtual-ship-flies)), and ends it done on arrival
  (`Nav.complete`, which sends the flight's arrival event as a flown arrival does); `moveAlong` flies
  a Follow and a Patrol (below); a Hold keeps it where it is. The order's status stays as it was
  (Active) while the mover flies it. A ship whose head order is another kind (an Orbit, a Seek) isn't
  made virtual, and a virtual one given such an order comes back into the scene to fly it. The mover
  is coarser than the navigation world: a leg flies straight, through a planet in its
  way (its time is that of the way round, and one that starts or ends inside a body is timed from over it,
  `NavEstimate.outside`), a Follow closes
  on the leader and keeps the place it then has beside it rather than its slot, and the facing goal is not kept. Navigation treats a
  virtual ship it flies to as a moving point, not a body to ride on. What the mover decides is a
  **leg**: a straight line from where the ship is until an end time (the arrival, or
  the follow gap); the ship is moved along it every frame, so it moves smoothly on the map and comes
  back into the scene where its leg has it, at the speed it has there. The decisions (the goal, a leader's
  or patrol point's position, a fight) are taken every `decideEvery` frames (16), in turn by id, and at
  once when a leg ends, so an arrival is never late. A waiting ship's leg moves with its station.
- **Docking**: a virtual ship docks at once on arrival and leaves its port at once, with no glide;
  in port it is placed by the port, held, as a docked ship is.
- **Mining**: a virtual ship's run takes ore at the rate flown runs take it (`MiningSystem:expectedRate`;
  virtual runs don't teach it), with no circle or laser.
- **Waiting**: one that waits with no order waits by the nearest station, moving with it.
- **Power**: its modules draw [power](power.md) for what it does (`VirtualWork`), so the Command map and
  the sensors have it as loud as it would be in the scene. At each decision its engines are asked for all
  they can on a MoveTo, a Patrol or the way after a leader, for as much as the leader's beside it, and for
  nothing while it waits or is in port; in a fight its engines and its capacitor work. A run's mining laser
  works while it takes ore, and shields recharge as in the scene (`Presence/VirtualWorkTest`).
- **Fighting**: fighting ships go virtual too, mid-fight as well, when their whole fight (both ends of
  every target and ward) is far from the camera: one flying maneuvers trades them for a Follow on its
  target (`CombatAgentSystem:fightVirtual`), and takes them up again when it comes back. A virtual ship
  flies a Follow order toward its leader or target (a raider its prey, an escort its ward, a wingman
  its leader), `followGap` short of it and up to `chaseFactor` times its speed (a leader's in the scene,
  watched by the camera, as well as a virtual one's), and a Patrol order through its points (round to the
  first for a loop, done at the last point otherwise). A Follow's
  own speed is timed again when the way left has grown to several times the one it was timed
  for, as when a leader has left its wing behind, and within a moment's flight of the goal the ship is
  put there (`Presence/VirtualWingTest`) and moves with its leader from then on
  ([below](#how-a-virtual-ship-flies)). A virtual
  raider holds up virtual prey as data (the raid is data already). An armed virtual ship fights a
  hostile armed target within `fightRange` by rates: its pairs of guns
  (`Config.game.battles.farPairs`), point defence only against ships that aren't large, or its kind's
  `virtualDps` (`ShipKindDefs`) when it has no point defence,
  times the share of the shots that hit such a target (`CombatPower.hitOn`: small ones are harder to hit, and so
  is a large ship with a narrow hull), times its luck (drawn once)
  and a draw each decision, so a fleet's losses spread over the fight as they do in the scene. The
  damage takes the target's shield down first, holding off its recharge, then its armor and its hull
  ([what a hit does](weapons.md#what-a-hit-does)), reported as hits are (`DamageEvents`), so the target
  dies and leaves its wreck as a shot-down ship does, and bounties pay as for hits. A fighting ship and its target or ward are decided together, so neither
  flips in and out of the scene: both are in the scene while either is within `sleepRange` of the
  camera, else both may be virtual; one that fights a ship that can't be virtual (a station, the
  player's) stays in the scene. A ship in the scene that follows or circles a virtual one brings it
  into the scene (`OrderHandlers`). The rates
  are calibrated against fights in the scene: `Testbeds/Battle` with `LTHEORY_BATTLE_TWIN=1` fights the
  same battle in the scene and far off at once and logs both, each by its own clock.
- **Coming back into view**: a virtual ship within `showRange` (80 km) of the camera stays drawn, a dot
  or a speck at that distance moving along its leg, so a fleet the camera approaches doesn't pop in;
  farther off it is hidden. The ships a check wakes come back `wakesPerFrame` a frame, the nearest
  first, so a battle the camera reaches doesn't come back in one frame; each takes up its fight from
  the hull, armor and shield the rates left it, where its leg had it.
- **Back in the scene** where it is, when the camera comes within `wakeRange`, when a raider picks it
  as prey or an escort takes it as its ward; its order then flies on from there, a docked one is
  held in its port, a mining one glides onto its circle. It comes back moving as the mover moved it
  (or at rest), with its controls at rest and its travel drive as it is on its way: charging or running, or idle
  for a ship with no order.

`LTHEORY_NO_DORMANCY=1` turns it off.

### How a virtual ship flies

A virtual ship is where a flown one would be: it charges its drive, builds up speed, is fast in the open, slows near
a planet or a star, brakes, and flies the last stretch to a station at its normal speed. A player beside a cargo ship
keeps up with it though it goes virtual on the way, and a group with some of its ships virtual stays together.

- **The course** (`Shared/Helpers/FlightCourse.lua`): how far along the way the ship is, and how fast, at any time.
  `NavEstimate.course` makes it from the limits the estimate adds its time up from ([the
  model](nav/navigation.md#estimates)), and it takes exactly the estimated time. Each limit grows or falls evenly with
  the way, so a course is a few stretches, each with one formula: the ship's place costs one exponential a frame.
- **Between decisions** (`Modules/Presence/FarFlight.lua`): the ship's place on its line to the goal is read off its
  course. At each decision the line is aimed at the goal's place then. The ship starts with the motion of the station
  it leaves and has that of its goal's when it arrives. The course is kept until it is over, the ship has another goal,
  or the goal has moved well off.
- **Into the virtual state and back**: a course can start at any speed, with the drive idle, charging or running, so a ship
  that goes virtual on its way starts its course where, and as fast as, it is. One that comes back has the speed and the
  drive its course has there, and its order flies on from that. A ship that goes to and fro arrives when it would have
  anyway.
- **Its drive**: at each decision the ship's drive is set to what it does on the way then: off, charging or running.
  Hits take charge from it as they do in the scene, and it makes that good at the same rate; what is still missing when
  the ship comes back is missing there too. A virtual ship isn't slowed or stopped by it, though: raiders hold it up by
  the sum of their guns alone (`HoldUp:isHeld`). A jump ends, with an arrival for whoever listens (`JumpEvents`), once
  the drive is off, a follower's as well.
- **With a leader**: a follower that is near its leader, or goes virtual under its drive, keeps its place beside it,
  whatever that one does, the leader virtual or not, and closes up to `followGap` from it. One that flies after its
  leader does the same from within a second of the leader's flight on: under the drive its leader is millions of
  kilometres on before a leg to where it is now ends, so a chase by legs alone would never catch it in the long steps of
  sped-up time. Back in the scene with their drives running, they are a wing again
  ([formations](formations.md#under-the-travel-drive)).

`Presence/FarFlightTest` flies pairs of ships side by side, one of them virtual for all or a part of the way, and an
escort beside a cargo ship. It also hits a virtual ship's drive, and has
followers keep up with their leader and catch up with it, in long steps too, counting their arrivals.

### Steps

1. Dormant ships, as above. Still to do: `VirtualShipComponent` and a `ship` materializer that takes
   the construct itself down (the hull builders building onto an existing entity), so a virtual ship
   also costs no turrets or registry entities.
2. Virtual flight: done (as above). Legs fly the estimate's course, in its time; a flown leg can take a little
   longer.
3. Virtual docking and mining: done (as above).
4. Virtual combat by rates: done (as above).
5. Tuning: ranges, spreading, the frame budget at 1-2k ships.

### Checks

- A ship that materializes and dematerializes a hundred times ends where its order takes it, with its
  hull and cargo as they were.
- The economy sim (no camera: everything virtual) gives the same trade, mining and fleet numbers
  within noise as with ships flown, at a fraction of the frame time.
- Wrecks: a wreck seen and left again folds back to data with its integrity (verified: as the camera
  tours the stations, hulks are built within `materializeRange` and taken down beyond
  `dematerializeRange`).
