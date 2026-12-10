# Orbits

A body that orbits its parent carries an `OrbitComponent` (Spatial module). `OrbitalSystem` (CelestialObjects module) sets it up, advances it, predicts from it and moves the bodies.

## The orbit model

A Kepler ellipse in the parent's frame, given by its orbital elements, with the parent at a focus.
The reference plane is the system's x–z plane, with y up. Angles are in radians.

| Field | Meaning |
|---|---|
| `orbitRadius` | The semi-major axis, in game units. A radius of 0 or less is not an orbit. |
| `eccentricity` | 0 for a circle, up to below 1. |
| `inclination` | Tilt of the orbit plane against the reference plane. |
| `node` | Longitude of the ascending node: where the orbit rises through the reference plane, from +x toward +z. |
| `periapsis` | Argument of periapsis: the angle from the ascending node to the periapsis, in the orbit plane. |
| `phase` | The mean anomaly: the share of the orbit since periapsis, as an angle. |
| `angularSpeed` | The mean motion, radians per second; the phase advances by `angularSpeed * dt`. |

The eccentric anomaly `E` solves Kepler's equation `E − e sin E = phase`, and the offset from the parent is `a (cos E − e) · p + a √(1 − e²) sin E · q`, where `p` points to the periapsis and `q` a quarter turn ahead of it (`OrbitMath.axes`). With node, periapsis and eccentricity zero this is the circle `r · (cos φ, sin φ · sin i, sin φ · cos i)`: the phase runs from +x toward +z, and the plane is tilted about the x axis.

![The orbit phase measured from +x toward +z, and the plane tilted about the x axis by the inclination](../images/orbits/orbit-offset.svg)

The component computes it for any time: `offsetAt(t)` and `relativeVelocityAt(t)` take `t` in seconds from now (negative for the past), assuming the orbit keeps its speed. The component holds no reference to its parent.

The formula lives in `Shared/Helpers/OrbitMath.lua` (`offsetAt` and `velocityAt`, taking the radius, phase, angular speed, inclination and time, then the node, periapsis and eccentricity, which default to zero), and the component calls it. Code that has no entities, such as the [system planner](nav/system-planner.md) and the sandbox's circling obstacles, calls it too. The generator places bodies with it (`PositionCalculator.orbitalPosition`), and the map draws each orbit as its ellipse (`OrbitMath.ellipse`).

## Setting up

`collectOrbiters(root)` walks the hierarchy from `root`, parents before children, and for every body with an orbit sets:

- the angular speed `0.5 / sqrt(radius)`. This is a reduced Kepler-like rule, so that the travel drive can catch planets;
- for a body generated from orbital elements (planets and moons, `OrbitComponent:setElements`), nothing else: the elements put it on its orbit where the generator placed it;
- for any other body, a circle through where it is: the phase from its current position relative to its parent, so the first update doesn't jump, and the inclination from its `InclinationComponent`, which is in degrees.

It also returns the followers: rings and belts that have a parent but no orbit.

Setting an orbit up also marks it as running (`OrbitComponent:isRunning()`). Predictions need this: a body whose orbit was not set up is taken as not moving, and `OrbitalSystem:runningOrbit(entity)` gives the orbit only for a body that moves. An app whose scene does not run its orbits (a static scene) does not call `collectOrbiters`, so that predictions, velocities and the [planner's](nav/system-planner.md) snapshot take its bodies as fixed where they stand. Orbit data that was set up but is not advanced would predict a motion the scene does not have.

## Predicting

- `predictPos(entity, t)`: the body's parent's predicted position plus its own offset, through the `Core.Parent` chain. A body without an orbit stays where it is.
- `velocity(entity, t)`: the parent's velocity plus the body's velocity relative to it, so a moon's velocity includes its planet's. Zero for a body without an orbit.

Both read the orbit data, never the parent's rigid body. A rigid body moved with a kinematic target (below) reaches its position only when the physics step runs, so reading it would trail by a frame.

## Moving the bodies

`update(orbiters, dt, followers)` advances every phase, then moves each body to `predictPos(body, 0)`, so a child moves with the position its parent has this frame. It moves the body's rigid body with a kinematic target (spinning planets and moons on their axis, with the rotation period in hours), and sets its transform. A follower is put on its parent's predicted position.

The rigid body moves over the next physics step, so the app calls `update` and then steps the physics world with the same `dt`. Physics then sees each body's velocity: contacts push dynamic bodies, and `RigidBody:getVelocity()` reports the motion (the average over the last step, which differs from `velocity(entity, 0)` by a part of the order of `(angularSpeed · dt)²`). See [Physics](../engine/physics.md#kinematic-bodies).

Code that tracks a moving body reads the body's velocity from its rigid body.
