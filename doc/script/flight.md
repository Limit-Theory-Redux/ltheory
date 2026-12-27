# Ship flight control

Every ship flies from one data path: whoever steers it writes a `ControlInputComponent` on the ship, and the actuation systems turn that component into forces. The player, an autopilot and AI are all writers; no actuation system reads an input device.

## Control input

`ControlInputComponent` (`script/Modules/Constructs/Components/`) holds:

| Field | Range | Meaning |
|---|---|---|
| `thrustForward`, `thrustRight`, `thrustUp` | `ControlAxis`, [-1, 1] | Fraction of the ship's profile thrust along its axes |
| `pitch`, `yaw`, `roll` | `ControlAxis`, [-1, 1] | Fraction of the ship's profile torque about its axes |
| `turnGain` | (0, 1], or nil | The share of the torque the turning axes were worked out for (`ShipFlightSystem:turnGain`), so the travel drive's start or stop doesn't jolt a turn; nil is the share the ship has as they act |
| `boost` | [0, 1] | Forward thrust is multiplied by `1 + boostGain·boost` (the flight profile's: twice the thrust and the top speed at full boost), as far as the ship's capacitor feeds it ([Power](power.md#boost)) |
| `driveRequest` | `Enums.TravelDriveRequest` | `Engage` or `Disengage` the travel drive; `None` when nothing is pending |
| `driveSpeedCap` | multiplier ≥ 1, or nil | Highest drive multiplier the ship asks for; nil is no cap |
| `driveThrottle` | (0, 1], or nil | The pilot's share of the drive's speed on a log scale: the drive approaches its cap raised to this power; nil is full |

Axes are levels: the writer sets them every frame (`clearAxes()` zeroes them). The drive request is an edge: `TravelDriveSystem` clears it once it has applied it. A writer that has no manual input this frame clears the axes, so a ship never keeps flying on stale input.

## Control ownership

Whoever writes a ship's input must own it. `ControlOwnerSystem` decides, per ship, from what the writers want: manual input (the player's controller pilots the ship) over a claim (`Nav.claim`: an AI writes the input itself) over navigation orders. The owner is kept in a `ControlOwnerComponent` and recomputed when a writer starts or stops wanting the ship, not once per frame, because event subscribers have no order inside a stage and a per-frame decider could run after the new owner had written. When the owner changes, the input is reset once: axes zeroed, the drive's speed cap and throttle lifted, the travel drive told to disengage.

```mermaid
flowchart TD
    W["A writer starts or stops wanting the ship"] --> O{"Strongest that wants it"}
    O -->|"the player pilots it"| M["Manual"]
    O -->|"claimed"| C["Claim"]
    O -->|"has orders"| R["Orders"]
    O -->|"nobody"| N["None: the ship drifts"]
    M --> X{"Owner changed?"}
    C --> X
    R --> X
    N --> X
    X -->|"yes"| Z["Reset the input once"]
```

The order system writes only while it is the owner: a ship with another owner leaves the navigation world, and its begun orders are suspended ([navigation orders](nav/navigation.md#control-ownership)). The player's autopilot is an order: the controls pass from manual input to orders while it flies, and back when it ends or the player takes them.

## Flight profiles

A ship's flight limits are data, not configuration: a `FlightProfile` (`Shared/Types/FlightProfile.lua`) per ship class, registered in `FlightProfileRegistry` by an `Enums.FlightProfile` id from `Shared/Definitions/FlightProfileDefs.lua`. The profile also says where the ship stops at a target ([approach specs](nav/navigation.md#approach-specs)). The ship holds its profile in a `FlightProfileComponent`; the flight systems read the limits from it and fail loudly on a ship that flies without one.

| Field | Unit | Meaning |
|---|---|---|
| `mass` | kg | Body mass |
| `linearDrag`, `angularDrag` | 1/s | Damping of velocity and spin; `1 / linearDrag` is the ship's response time (below) |
| `thrustForward`, `thrustRight`, `thrustUp` | force, game units | Largest force along each ship axis; these are the effective limits, with no further gain applied |
| `thrustReverse` | force, game units; `thrustForward` when absent | Largest force astern: the maneuvering thrusters', where forward thrust is the engines' |
| `torquePitch`, `torqueYaw`, `torqueRoll` | torque, game units | Largest torque about each ship axis |
| `maxSpeed` | game units/s | Speed that full forward thrust settles at |
| `pilotTurnRate` | deg/s | Pitch and yaw rate of full steering: a player's (see [player](player.md#flying)) and an order's ([actuation](#actuation)) |
| `pilotRollRate` | deg/s | Roll rate of a full roll input: a player's (see [player](player.md#flying)) and an order's ([actuation](#actuation)) |
| `turnBuildS`, `turnEaseS`, `rollBuildS` | s | How long a turn takes to build up to 90% of the rate asked for and to ease out to 10% of it, and a roll to build up (it eases out in `turnEaseS`) |
| `boostGain` | share | What full boost adds to the forward thrust, and so to the top speed |
| `driveSpeed` | game units/s | The speed the travel drive's open-space cap multiplies (`FlightProfileHelper.driveOpenCap`), so that a lower `maxSpeed` leaves long trips as long as they were |
| `driveDoubleS` | s | How long the travel drive takes to double the ship's speed, again and again, as it builds it up ([below](#actuation)) |
| `approachGapRadii` | ship radii, above zero | The [least gap](nav/navigation.md#stop-distance) between the hulls at a stop given in target radii |
| `approachRadii` | target radii, each above 1; optional | The ship's own radii for any of `planet`, `moon`, `asteroid` and `station`, in place of `NavConfig.approachRadii` |

Definitions are authored in real metres and compressed to game units once. The forward thrust is derived as `maxSpeed · mass · linearDrag`, so full thrust against the drag settles at `maxSpeed`. The response time, `1 / linearDrag`, is how long the ship takes to cover most (63%) of a change of speed: a ship cut loose from full speed coasts `maxSpeed / linearDrag`, and one that changes course drifts on for about as long. A heavier ship has a longer one at the same top speed, so its acceleration is lower. Under the travel drive every ship has the drive's response time instead ([below](#actuation)), so a ponderous ship answers its drive as a light one does; it takes longer to build up its speed (`driveDoubleS`), and to turn onto its course. The steering torque during a travel drive is a flight-model gain in `ShipFlightSystem`, not profile data.

| Profile | Ships | Top speed | Response time | Full steering | Builds up, eases out | Full roll | Drive doubles in |
|---|---|---|---|---|---|---|---|
| `Solo` | the player's fighter, fighters, bombers | 200 m/s | 1 s | 45°/s | 0.9 s, 0.7 s | 75°/s | 1 s |
| `Drone` | drones | 240 m/s | 1 s | 140°/s | 0.25 s, 0.13 s | 72°/s | 1 s |
| `Freighter` | haulers, miners | 150 m/s | 2 s | 26°/s | 1.5 s, 1.2 s | 42°/s | 1.5 s |
| `Warship` | frigates | 120 m/s | 4 s | 15°/s | 2.4 s, 2 s | 24°/s | 2 s |
| `Corvette` | corvettes | 170 m/s | 2.5 s | 22°/s | 1.7 s, 1.4 s | 35°/s | 1.5 s |
| `Destroyer` | destroyers | 100 m/s | 5 s | 10°/s | 3.1 s, 2.6 s | 16°/s | 2.3 s |
| `Cruiser` | cruisers | 80 m/s | 7 s | 6°/s | 4.1 s, 3.4 s | 10°/s | 2.7 s |
| `Capital` | battleships | 60 m/s | 10 s | 3°/s | 6 s, 5 s | 5°/s | 3 s |
| `Dreadnought` | dreadnoughts | 50 m/s | 13 s | 2°/s | 8 s, 6.5 s | 3°/s | 3.5 s |
| `Bulk` | big working ships | 60 m/s | 8 s | 6°/s | 4 s, 3.2 s | 10°/s | 3 s |

The Ship Sizes scenario (`script/Config/Scenarios/ShipSizes.lua`) flies them by hand: the player starts in front of a station in a fighter, and B swaps the ship for the next, a hauler, a frigate, a freighter, a battleship and the fighter again, each with its kind's hull, profile and weapons (`LimitTheoryRedux:replacePlayerShipByKind`). The overlay has the ship's top speed, response time and turn. The left and right arrow keys make the turning slower and quicker in steps (rate and times together, 60% to 200%). A battleship lies still on the way to the station and another passes the start slowly, to judge size by. The new ship lies still where the last one was, or at the nearest spot with room for its hull. `Constructs/ShipSizesTest` presses through them.

A ship gets its profile by passing `flightProfile` in the config of `ShipGenerator` (and so of `ConstructManager:createShip`): the generator adds the component and applies the profile to the rigid body through `FlightProfileHelper.applyToRigidBody`. That sets the mass, the drag, no friction, no sleeping and the soft-CCD distance (one frame of travel at `maxSpeed`). Hull size stays in `Config.game.shipHulls`.

A profile in `FlightProfileDefs` is a ship as it is built, with sound modules and an empty hold. What it is fitted and loaded with now, and the power its engines and thrusters get ([Power](power.md)), moves its limits from there ([Ship modules](fitting.md#what-a-ship-gets-from-its-modules)): `FlightProfileComponent:getProfile` then gives a profile of the ship's own, in place of its class's (`getClass`). An autopilot plans with the weaker of forward and reverse thrust (`FlightProfileHelper.steeredThrust`), since it brakes with what it speeds up with. Its forward axis is a share of that; `NavAgentHelper.writeAxes` makes it the share of the engines' own thrust ahead, and of the thrusters' astern.

## Writers

- `PlayerController:update(dt)` reads `ShipActions` and writes the player ship's component. Chase and first person steer by the flight cursor's position on screen (it stays where the mouse put it), under the travel drive too, which leaves the ship `travelDrive.turnShare` of its turn rate (`driveTurnShare`). It writes only while manual input owns the ship (not while the autopilot flies); while input is blocked or the camera is not a piloting one, the axes are cleared, all but the thrust that holds the [set speed](#set-speed). The travel-drive key engages an idle drive and stops a running one; firing stops it. Fire counts only for a press that starts while the ship has the controls (`latchFire`): a button held since a menu, a map, the docked view, the free cursor or a pause had them does nothing until it is released, so the click that closes a screen is no shot and does not call off the autopilot.
  - **The drive's throttle**: while the drive charges or runs, the drive speed binding (`ShipActions.DriveSpeed`: the mouse wheel, or Page Up / Page Down held) moves the throttle, 5% a notch down to 10%, and the chase camera's zoom leaves the wheel alone meanwhile (`wheelTaken`). Otherwise, while the player steers a ship with more than one weapon group, the wheel picks the group the trigger fires ([weapon groups](player.md#weapon-groups)); with the cursor freed it zooms the chase camera (`PlayerController:takeWheel`). The wheel needs no modifier: the drive's own flight has no other use for it, and Ctrl and Shift are flight keys. The throttle is a share of the drive's cap on a log scale (the drive approaches `cap ^ throttle`), so each notch is the same factor of speed near a planet and in open space; it stays when the drive stops and applies to the next run. The HUD shows it under the drive's text, with the top speed it gives here (`TravelDriveSystem:targetMultOf`), bright for a moment after a change.
- The flight of a MoveTo order (`PlanFlight`), which the player's autopilot is, runs as an agent of the navigation world with sensing on for every collision group, so the ship steers around the collidable bodies near it (the target body too: the stand-off point lies outside its hull). While the travel drive runs the ship has no lateral thrust and turns at a tenth of its torque, so avoidance acts only in normal flight; a body in the way of a drive flight is avoided by the plan instead. On beginning, the flight requests a path plan from the system planner (see [system planner](nav/system-planner.md#consumers)): in normal flight while it is out, then the plan's corners (the drive on its drive legs, off on arcs; the drive stays on through a gentle detour corner the planner keeps the run through, where the ship has no arc: it turns its nose to the new leg a lead before the corner, `speed / Config.game.travelDrive.drag`, and its velocity, which follows the nose through the drive's drag, meets the leg, see [system planner](nav/system-planner.md#consumers)), then the stand-off approach below. The drive is engaged, on a leg and in the approach, only once the ship is lined up (`PlanFlight.linedUp`): when it can finish turning to the point it flies to, at its profile's `pilotTurnRate`, while the drive charges. The drive thrusts along the nose and steers with a tenth of the torque, so a ship that jumped out half turned would fly off to the side. Without a usable plan (a target that moves faster than the ship can fly before it reaches the target's gravity well has none; the well carries the ship, so a planet whose stand-off point is inside its well is planned) it flies the stand-off approach from the start, drive included, with no detours. It tracks the target (without a lead for a moving one), sets a goal on the line from the ship to the target at a stand-off distance from the target's centre, steps the `NavWorld`, and `NavOrderSystem` copies the six axes into the ship's component. The order is done when the `NavWorld` reports the goal reached; the stand-off distance and the arrival radius, a share of the gap between the hulls at that distance, come from the approach ([stop distance](nav/navigation.md#stop-distance)), so a ship that coasts in after the order is done stops short of the target. In the final approach it requests the idle drive when more than `PlanFlight.driveMinLength` is left to the stand-off point, and sets `driveSpeedCap` from a braking law: the wanted speed is the distance to the stand-off point divided by a braking time, so the cap is `distance / (brakingTime · maxSpeed)`, limited by the zone's cap. The braking time is 4 times the sum of the drive multiplier's lag (`1 / rampDownSpeed`) and the velocity's lag (`1 / drag`, the drive's), 6 s for every ship; at that margin the loop from distance to speed has real roots, so the ship decays onto the stand-off point without overshooting, and a margin of 2 oscillates. Below a drive multiplier of 2 the drive is released and the `NavWorld` flies the rest at normal speed. The ETA comes from the same law: a cruise at the zone's cap while the law wants more, then an exponential decay, then the flight at `maxSpeed`. Because the drive multiplier and the velocity lag the falling cap, the distance decays faster than `1 / brakingTime`; the ETA uses the rate that solves `r = 1 / (T · (1 - r·τ₁) · (1 - r·τ₂))`. The ETA uses the zone cap at the ship's position and leaves out the drive's charging and ramp-up time, so it runs short. While the corners of a plan are flown, the ETA is the plan's goal time minus the plan's age: the time the planner gives the ship to come within the arrival radius, with the charge and the ramp-up in it. The goal rides on the target's body (`setArriveRelative`), so it has the body's velocity and the ship comes to rest relative to the body, and before each step the flight gives the `NavWorld` the velocity the ship's gravity well carries it at (`NavAgentHelper.setFrameFromWell`). The ship is then steered relative to the well, so it can arrive at a planet whose orbital speed is above its top speed; the speed the flight reads for its braking is the speed relative to the well too. While the order flies, the ship's body must stay in the physics world.
- `NavOrderSystem` (Navigation module) flies the ships that have orders, at `PreSim` too: every ship with an order is an agent of one shared `NavWorld`, and the system writes each one's control input from the world's axes, with the drive requests of the flight code above (`PlanFlight`). It writes the input only of ships that orders own, that is, no ship the player pilots by hand and none an AI has claimed ([navigation orders](nav/navigation.md)).
- `AutoPilotSystem` is the player's autopilot: a MoveTo order of `Urgent` priority given to the player's ship. Engaging it (the map's Navigate key) gives the ship the order and hands the controls from manual input to orders; engaging again while it flies gives the order the new target. When the order ends (arrival, or a failure), the controls go back to the player, and the ownership reset zeroes the axes and stops the drive. Taking the controls by hand cancels the order and hands them back at once: any of the thrust, roll, boost, travel-drive or fire keys does it, and the stop key while the ship holds a set speed (the cursor does not), unless input is blocked, as it is while the map is open. Navigate again starts the flight again. `PlayerController` writes the player's input only while manual input owns the ship. The autopilot's readers (`getProgress`, `getRoute`, `isPlanning`) feed the HUD line (target, distance, ETA, the next waypoint and the corners left, or "planning…" while the path is out) and the maps (the remaining route as a polyline, TARGET, NEXT at the next corner, and the distance and ETA left). The 2D and the 3D map draw it through one `RouteOverlayRenderSystem`, each with its own world-to-screen mapping (the 2D map's top-down one, the 3D map's view and projection); a leg with an end behind the 3D map's camera is cut where it leaves the view. In the flight view the same system draws a diamond with "NEXT" and the distance at the route's first point, and nothing when that point is behind the camera or off screen (there is no edge arrow). Every world-to-screen projection (the labels, the 3D map's selection and labels, the marker) goes through `ScreenProjection` in `Shared/Helpers`: a view and a projection matrix over points taken relative to an origin in f64. The HUD refreshes its numbers four times a second, and each readout has a column of fixed width, so a changing number does not move the rest of the line.

## Set speed

With the Throttle setting (Settings > Interface) on **Hold speed**, the default, the player's ship has a set speed and keeps it with no key held. **Hold to thrust** flies from the held key alone: the thrust axis is the key's value and nothing below applies.
The comma key switches between the two in flight; switched to Hold speed, the ship keeps the speed
it has.

`SetSpeed` (`Modules/Constructs/Managers/`) holds the set speed as a share of the profile's `maxSpeed`, -1 (backwards, at the same top speed) to 1, and `PlayerController` writes the forward thrust it gives:

- **Holding it.** With linear drag, thrust `share` settles the ship at `share` of its top speed. The thrust is that of the ship's forward speed (relative to its gravity well's body) plus the gap to the set speed over `setSpeedResponseS`, within what the engines give; this brakes with reverse thrust when the ship is faster. Only the player's input changes: `ShipFlightSystem` and AI ships are as they are.
- **Changing it.** W and S (the left stick) move the set speed while held, by the ship's own acceleration away from zero and twice that towards it, so a ship at full thrust does not run past it. While a key is held the thrust is never weaker than the key asks, so the ship answers as fast as in Hold to thrust. The set speed stops at zero on the way through, the ship braking to rest, until the key is let go. A stick within `setSpeedDeadZone` of rest moves nothing.
- **Stop.** The backquote key sets it to zero; a gamepad's stick stops at zero by itself.
- **Boost** adds full thrust in the set speed's direction (forward at zero) and leaves the set speed, so the ship eases back to it once boost is let go. Held with nothing left to [feed it](power.md#boost), it still flies at full thrust, so at its top speed. Strafing stays on held keys.
- **The travel drive** ignores thrust while it is active; the keys still move the set speed, which the ship takes up again when the drive is off.
- **Kept and lost.** It stays across camera modes and while the map is open. It is zero in a new or loaded game, after a change of ship, and once anything else has had the controls (the autopilot, a docking). Taking the controls from the autopilot by key starts it at the ship's speed, and so does coming out of a gate, up to the ship's top speed. A destroyed ship holds no speed.
- **On the HUD** the speed tape has a mark at it, amber with "REV" when it is backwards.

The rates and the response are in `Config.game.playerFlight`. `Constructs/FlightControlTest` checks the throttle against the flight model, and `Testbeds/SetSpeed` (`LTHEORY_SET_SPEED_SHOTS`) flies it through the player's controller in the game.

## Actuation

A frame writes control input at `PreSim` and actuates it at `Sim`. The writers (`PlayerController:update(dt)`, which writes only while manual input owns the ship, and `NavOrderSystem`, which writes the ships that orders own, the autopilot's among them) run in the app's `PreSim` handler. The app's `Sim` handler then moves the bodies (orbits, asteroid follow), applies the gravity wells' carry force (`GravityWellSystem:update(dt, substeps)`), runs `TravelDriveSystem:update(dt, substeps)`, then `ShipFlightSystem:update(dt)`, then the physics step. The `Sim` handler calls them in this order because `EventBus:subscribe` gives no ordering inside a stage, and the bodies must have moved before the ships are actuated. Both actuation systems process every ship that has the components they need.

```mermaid
flowchart TD
    subgraph PreSim
        PC["PlayerController:update<br/>writes the manual axes<br/>while manual input owns the ship"] --> CI["ControlInputComponent"]
        NO["NavOrderSystem<br/>writes the axes of the ships<br/>that orders own"] --> CI
    end
    subgraph Sim
        OR["Orbits and asteroid follow:<br/>move the bodies"] --> GW["GravityWellSystem:update<br/>carry force"]
        GW --> TD["TravelDriveSystem:update"]
        TD --> SF["ShipFlightSystem:update"]
        SF --> PH["Physics step"]
    end
    CI -.-> TD
    CI -.-> SF
```

- `ShipFlightSystem` clamps the axes and applies forces and torques. While the travel drive is active it ignores thrust and boost, because the drive provides the forward force, and applies a tenth of the torque. The spin an axis settles at grows in proportion to it, up to the torque against the angular drag at the hull's inertia (`RigidBody:getInertiaLocal`); `ShipFlightSystem:maxTurnRates` gives that rate for a full pitch, yaw and roll axis. For the small hulls it is thousands of degrees a second, so the torque mostly sets how quickly a turn builds: the player's steering asks for a share of the profile's `pilotTurnRate` instead, and `NavAgentHelper.writeAxes` holds the axes of a ship that orders fly to the ones that give that rate, and `pilotRollRate` for its roll. Both start and stop a turn in the profile's time (`turnBuildS`, `turnEaseS`): the player's steering by swinging after the mouse (`SteeringResponse.follow`, critically damped: a small turn takes as long as a full one, starts gently and doesn't run past), an order's from the ship's spin and the error left, so that it starts easing out in time to stop on its heading. A turn nobody steers any more (an order that ended) eases out the same way: `ShipFlightSystem` holds it against the angular drag, which alone would stop any hull at once. A spin more than `ShipFlightSystem.EASED_RATES` times the ship's own full rate, as a hard collision gives, is left to that drag in both cases. Under the travel drive an order steers with the full pitch and yaw axes. That steering has to turn the nose faster than the braking law closes on the goal, or the ship flies past it, and the larger the hull, the more torque that takes: in `FlightProfileDefs`, a `turn` of at least about 12 times the square of the hull's radius in kilometres. `Navigation/DriveTripTest` flies every profile to a goal off its side.
- `TravelDriveSystem` runs the drive's states: idle, charging, active, decelerating. An engage request starts charging an idle drive; after `chargeRequired` seconds the drive is active. A disengage request moves a charging or active drive to decelerating. While active, the multiplier approaches `min(zone limit, driveSpeedCap)`: upward geometrically, doubling every `driveDoubleS` seconds of the ship's profile whatever the target (`TravelDriveMath.rise`), downward exponentially with time constant `1 / rampDownSpeed`. Decelerating from above ×4 (the player switching it off), it brakes the ship down to `maxSpeed` in `snapOutS`, hardest first (`TravelDriveMath.snapOutSpeed`), then goes idle once it is down to that speed (a step or two later for a very fast ship, whose last braking single precision leaves short); from lower (the autopilot's release at the end of its braking law) it goes idle at once. All ramps are functions of elapsed time, so the result does not depend on the frame rate.
  - **The drive's drag**: under an active drive the ship's velocity follows its nose with `Config.game.travelDrive.drag` (1/s) instead of the profile's `linearDrag`: a response time of 1 s for every ship. The body keeps its own drag, which its gravity well's carry counts on; the drive's force makes up the difference, on the velocity less what the well carries. The planner, the zone limit and the estimates use the same number.
  - **After the release** the drive's drag goes on until the ship is down to its `maxSpeed` (`TravelDriveMath.settleTime`, about a second at the end of the autopilot's braking, where the ship still flies at about three times that). With its own drag alone a battleship would coast past its goal. A profile whose drag is no lower than the drive's needs none of this, and boost in normal flight is not held back.
- `ShipFlightSystem` also takes what boost costs from the ship's capacitor, and tells the ship's power how hard the engines and thrusters work ([Power](power.md)).

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Charging: engage request
    Charging --> Active: charged for chargeRequired seconds
    Charging --> Decelerating: disengage request, or a station near
    Active --> Decelerating: disengage request, a station near, or no charge left
    Decelerating --> Idle: after snapOutS seconds, at once from x4 or below
```

The zone limit is `GravityWellSystem:getMaxDriveSpeedAt`, evaluated at the position of each ship and for the way its nose points, so every ship has its own limit. See [Zones and gravity wells](zones.md).

**Near a station no drive runs.** Within `stationStretchS` seconds of a station's hull at the ship's top speed (`FlightProfileHelper.stationGap`), an engage request does nothing and a drive that charges or runs moves to decelerating, whoever flies the ship. On its way to a station a ship has braked to its top speed by then, so every ship flies the last stretch in about the same time, and one that leaves a station flies that far before it charges. Where a player asks for the drive too near a station, the HUD says so (`PlayerController:getDriveRefusedAt`). Routes go round these spaces (see [system planner](nav/system-planner.md#stations-and-the-drive)), and estimates count the slow stretches.

A leader and the ships on its slots use the drive as one: see [formations](formations.md#under-the-travel-drive).

### Hits on the drive

A hit knocks charge out of a drive that charges or runs (`TravelDriveSystem:onHit`, told by `DamageEvents`). The reactor fills it again all the time, in `chargeRequired` seconds from empty.

- **How much:** damage to the hull of `driveStrength` (`ShipKindDefs`; `travelDrive.hitShare` of the hull's strength for a kind without its own) empties a full drive (`TravelDriveMath.chargeLost`). What the shield takes counts `shieldHitShare` of that.
- **While it charges**, hits make it take longer. Enough of them hold the ship: it doesn't get away until its attackers stop, miss or are driven off.
- **While it runs**, the charge left sets how fast it can go: that share of the full multiplier on a log scale (`TravelDriveMath.chargedMultiplier`), as the throttle does. An empty drive stops.
- **What shows it:** the piece of the bar a hit costs lights up and falls away, and the ship's gas flickers and sparks (`travel-and-weather.md`).
- **A star's heat** strikes nothing and costs no charge. Hits far from the camera cost none either, as no drive runs there.

| Fighters that hold it | Leaving a station | In the open |
|---|---|---|
| Miner | 2 | 2 |
| Hauler | 2 | 3 |
| Freighter | about 4 | about 8 |
| Bulk freighter | about 10 | far more |

The ships' shields (a module of each one's loadout, `ModuleDesignDefs`) and their `driveStrength` come from this table, with a fighter's average fire from afar: 18 damage a second at a small or a narrow ship, up to 30 at a wide one.
