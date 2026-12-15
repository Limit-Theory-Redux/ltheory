# Colonies

People are meant to live on planets, and stations to be their ports (#782). The `Colonies` module
(`script/Modules/Colonies`) holds what of that is in the game so far: the colonies' orbital ports.

## Orbital ports

A colony station is its planet's port: the station ships dock at for the colony below. Docking, the
market and the job board are those of any station, and the port's market speaks for the colony. A
port is named after its planet: the planet's own name, else the system's with the planet's number by
its orbit ("Zyzound II Highport", a second port there "Zyzound II Highport B").

`ColonyPortSystem` ties each port to the surface, where it can be seen:

- **Space elevator.** Over a world with ground, `SpawnerSystem.populate` places the port in a low
  orbit over the equator (`PORT_RADII`, 1.35 planet radii, at its planned angle), inside any ring (a
  ring's inner edge is at least 1.7 radii out). A cable
  with two rails runs from an anchor on the ground straight up to the port, banded along its length.
  Climbers ride up one rail and down the other, spread along the cable.
- **Shuttle lanes.** A giant has no ground to anchor in, so there the port stays where its station
  was planned. Shuttles fly between it and landing sites on the surface
  round the point under it, down and back, slowing at either end.

Which tie a port gets is the planet's for now (ground or none). Once colonies are records on
planets with a size (#782, step 1), a large colony gets an elevator and a small one shuttles.

The parts are meshes in the port's hull material, each at a body of its own outside the physics
world, so nothing collides with them. Nothing of the tie is saved: it is drawn from the port and its
planet, and `onPreSim` ties every colony station of the spawner's that is not yet tied, so a loaded or
revisited system's ports are tied again. A colony station that is farther than 1.6 radii from its
planet (one placed before the ports were) gets shuttles. The system's parts go with the spawner's
scene (`SpawnerSystem:clear`).

## Testing

`Economy/ColonyPortTest` starts the Galaxy scenario (jumping to a system with colonies when the
start has none) and checks:

- every colony station is a port, named after its planet;
- an elevator's port orbits low, the elevator stands on the ground and runs straight up to the port,
  and its climbers ride between the two;
- a shuttle port's shuttles fly between it and the surface;
- ports trade like any station;
- the climbers and shuttles move;
- a port's tie is drawn again from the port and its planet alone.

With `LTHEORY_PORT_SHOTS=<dir>` it saves a view of each kind of port.
