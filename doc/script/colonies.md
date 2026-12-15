# Colonies

People live on planets, and stations are their ports (#782). The history founds colonies on a
system's habitable worlds ([history](history.md#colonies)); the `Colonies` module
(`script/Modules/Colonies`) brings them into the game: the colonies' orbital ports, and what each
port knows of the colony below.

## Seeded from the history

When a game takes a system from its history (`Shared/History/Seeder`), each colony there of a faction
present becomes a port of that faction's: a colony station of its plan without a colony yet, else one
more colony station. The station's place carries the colony (`LayoutColony`: its world, people, size
and founding year). A system its neighbours settle has no colonies of its own.

`SpawnerSystem.populate` puts such a port over the planet its world is
(`ColonyPortSystem.planetForWorld`): the system's planets ranked by how well people live on their
type, Terran, Ocean and Rocky first, giants last (their people live in floating habitats). The port
gets the colony (`Colony` component, saved), and its market asks for what the colony needs:

| Size | People | Port's market |
|---|---|---|
| outpost | under 0.2 M | its colony line alone (no wiring); shuttles, too small for an elevator |
| settlement | from 0.2 M | as any colony station |
| city | from 1 M | a second colony line: twice the steel and energy it buys, and twice the income |

The production lines are saved with the station, so a loaded port keeps them.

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

Which tie a port gets is the planet's (ground or none) and its colony's: an outpost's port is placed
as planned, so it gets shuttles.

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
- a port's tie is drawn again from the port and its planet alone;
- the history's colonies in the system have their ports: one each, its faction's, over a planet of
  the system, its market running its size's lines.

With `LTHEORY_PORT_SHOTS=<dir>` it saves a view of each kind of port.
