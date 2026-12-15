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

## City lights

A world its colonies live on shows where their people live by their lights on its night side. The
design follows the research in the workspace report "Planet city rendering": from orbit a city is how
its light is spread, so the settlements come from the colonies' people, not from noise over the sphere.

**Settlements** (`Settlements.plan`). Each colony's people make:

- a capital with 0.45 of them, a second city with a third of the capital's, and towns below by rank
  (Zipf: the k-th town has 1/(k−1) of the second city's people), until all are housed or a colony has
  24 settlements (a world at most 96 records); an outpost is a single settlement;
- each as large as its people need at its culture's density (2,800, 7,000 or 13,500 people per km²:
  sprawling, compact, dense): built-up area (10⁶/density)·(people/10⁶)^0.85 km²;
- its density falling off from its centre as exp(−d / decay) (Clark's law), the decay length half its
  radius within 1–12 km (longer for sprawl, shorter for dense cultures);
- a large one's area split among centres of its own, one more for each 50 km², round its downtown.

The capital takes the best of a few places on dry land: low ground, by the sea, away from the other
colonies' capitals. Towns go round it within its hinterland (70 km for a million people, as the square
root of its people, 25–150 km), the larger ones further apart (15 km for a hundred thousand people, as
the square root, 8–60 km). A world smaller than Earth shrinks the hinterlands and spacings with it,
not the cities. The same colonies on the same world always give the same settlements.

**Highways** (`Settlements.roads`). Each settlement is offered a road to its four nearest; a road
costs its length, more for every rise and fall along it (`SLOPE_COST` per unit of height a radian) and
six times over where it crosses the sea (a bridge or causeway). The cheapest network joining them all
is built (Kruskal), then any other road whose way round by road costs more than 1.6 times its own.
A road is wider and brighter between larger places.

**Placing them.** `ColonyPortSystem:light` runs when a colony's port is tied to its planet (so a loaded
or revisited system lights again): a world with a sea has its land surveyed first, its heights read
back from the GPU for each face of its cube (`PlanetHeight`, 32 texels a side, a few frames), then its
settlements and their highways are planned and handed to its material (`PlanetMaterials.settlements`). A
giant has none.

**Drawing them** (`include/city_lights.glsl`, called from `fragment/material/planet.glsl`). The planet
material's `cityData` holds a row of four texels per settlement: centre and radius; decay, brightness,
kind, its LED share; its streets' heading, culture, street field (for the road graphs to come),
arterial spacing and lot size;
then a row per highway: its ends, width, brightness, and how far out of each end's city it is built up.
The shader adds each one's density where a pixel is within its reach:

- **No pops, no shimmer:** a pixel's footprint widens a settlement's decay and edge and dims it to
  match, so its light over the area stays the same: from afar a town is a faint point, a metropolis a
  bright patch, and neither swells nor flickers as the view closes in.
- **Shape:** a ragged edge (a broad noise warping its distance, as long as a pixel resolves it), and
  districts and blocks brighter and darker within it, each averaging to the density and faded in only
  once a pixel resolves it.
- **Halo:** the air scatters a few percent of a settlement's light into a glow twice its radius,
  seen over the sea too, stronger through hazy air.
- **Highways:** each winds gently about the great circle between its ends, a line of light widened to
  the pixel and dimmed to match. Out of each city it is lined with suburb, a strip narrowing away from
  it (the city's arms); between cities it is a faint line with villages strung along it.
- **Streets:** once a pixel is under a third of a settlement's arterial spacing (1.6 km in sprawl,
  1 km compact, 0.8 km dense), its streets fade in on a lattice turned to its heading: arterials,
  each lit a little differently, collectors between, lots lit at random; in a dense culture, avenues
  out of its centre and rings round it. Each line is averaged over the pixel exactly (a box filter)
  and the whole is a modulation averaging 1, so the settlement's light stays the same at any distance
  and nothing shimmers.
- **Colour:** sodium orange and warm LED white, mixed per colony and settlement, and up close by
  district, as their streets were refitted.
- **When:** on the night side only, on dry land, dimmed through clouds and ash.

Still to come: the terminator by the sunlight through the air (with the terrain's transmittance,
`sunThroughAir`); and a road graph per city, grown on a worker, for the view down to a few kilometres.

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
  the system, its market running its size's lines;
- each colony's planet has settlements its material lights (`cityData`): the capital the largest, the
  colonies' people housed by them.

With `LTHEORY_PORT_SHOTS=<dir>` it saves a view of each kind of port, and of a colony's largest settlement
on its planet's night side from high orbit, from 0.3, 0.05 and 0.01 planet radii up.
