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

**Light maps** (`CityLights`, `CityLightsWorker.lua`). Up close a settlement is the light of the lamps
along its streets, as astronauts photograph cities at night (NASA's Gateway to Astronaut Photography,
e.g. ISS070-E-105097, Chicago): a fine mesh of local streets, brighter sodium-lit avenues and
collectors through it, a white downtown, dark parks and yards, the built-up area fraying out into
suburbs and lone lights in the countryside. For every settlement a worker:

- reads its ground: its heights over its map, read back from the GPU (`PlanetHeight`, the one height
  function the terrain is drawn with, at about 100 m a texel), handed to the worker with its task;
- grows its streets as a road graph out of its centre (after Parish & Müller and Elinder): avenues
  outward along its highways and toward the denser ground, collectors off them, local streets off
  those and across each other, a segment at a time; a street ends where it would meet a road (or runs
  on across it, mostly in a gridded city), joins a crossing near its end, and never runs on top of a
  parallel road. Per culture the segments' lengths and turns differ: one regular grid in a sprawling
  city, a looser one in a compact city, a tangle in a dense one. Its edge is ragged, drawn out along
  its highways, and its streets thin out step by step over a broad band past it;
- on its ground: no street goes under the sea (each stops at the shore), none climbs more than its
  tier's grade (8% an avenue, 12% a collector, 16% a local street), avenues pick the gentlest way out,
  and slopes past 12% are built on ever more thinly, none past 30%. The land water and slopes take
  within its edge is made up past it where there is land (its people need about as much), so a
  coastal city runs along its shore and a city in the hills up its valleys;
- bakes the lamps along them (one every 35 m, avenues the brightest and sodium, local streets dimmer
  and whiter, all brighter downtown), the lights off the streets and the countryside's farms and
  hamlets into a map of its sodium and white light, about 40 m a texel (a power of two, 64–1024 a
  side), with each texel's nearest road.

The maps are packed into one atlas per world (each at a multiple of its size, so its mips stay its
own; past 2048 texels a side the smaller maps are made coarser), its mips generated, and handed to the
material once all have come. Its streets stay on disk as its plan (`CityLights.streets`): each one's
ends in its streets' frame (km), their ground's height and its tier, for what is to be built along
them up close.

**Placing them.** `ColonyPortSystem:light` runs when a colony's port is tied to its planet (so a loaded
or revisited system lights again): a world with a sea has its land surveyed first, its heights read
back from the GPU for each face of its cube (`PlanetHeight`, 32 texels a side, a few frames), then its
settlements and their highways are planned and handed to its material (`PlanetMaterials.settlements`)
and their light maps sent to be made. A giant has none.

**Drawing them** (`include/city_lights.glsl`, called from `fragment/material/planet.glsl`). The planet
material's `cityData` holds a row of five texels per settlement (centre, radius, decay, brightness,
kind, LED share, heading, culture, its map's place in the `cityLights` atlas and scale), then a row per
highway (its ends, width, brightness, and how far out of each end's city it is lit):

- **Up close:** a settlement's light map, sampled at the mip its pixel spans (so it neither shimmers
  nor blurs), once a pixel is under a tenth of the map's half-width.
- **From afar**, and until its map has come: a point of the same light (the map's total), dense at
  its centre and thinning out as exp(−d / decay) to a ragged edge, widened to the pixel and dimmed to
  match, so its light over the area stays the same as the view closes in.
- **Halo:** the air scatters a little of a settlement's light into a faint glow twice its radius, seen
  over the sea too, stronger through hazy air.
- **Highways:** thin lines winding gently about the great circle between their ends, widened to the
  pixel and dimmed to match: lit out of each city, nearly dark between but for the villages strung
  along them.
- **When:** on the night side only, on dry land, dimmed through clouds and ash.

Still to come: the terminator by the sunlight through the air (with the terrain's transmittance,
`sunThroughAir`); the map's nearest-road channel, for sharp streets below its texels; and bridges.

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

## In the UI

`ColonyInfo` reads each colony off its port: its owner, people and size, its planet, its port and
how it reaches the ground, its settlements on the planet and what its port's colony lines need, with
how many of each the port holds. The UI shows it in three places:

- the map's selection panel: a colony's port, or a surveyed planet, lists its colonies (owner in
  its colour, size and people, settlements, port, needs);
- the map's system overview: a Colonies section with each colony's planet, size and people;
- the docked Factions screen: each faction's colonies and people, and a Colonies panel with each
  colony's planet, size, people, owner, port and needs.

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
  colonies' people housed by them, their highways joining them all;
- every town's light map has come (within `LIGHT_FRAMES`), with light in it, its world's atlas made;
- every town's streets are kept, grown on its ground (their heights differ), none under the sea;
- the UI knows every colony (`ColonyInfo`), each with its planet, owner, people and needs, and the
  map's panel shows it on its planet; docked at a colony's port, the Factions screen opens.

With `LTHEORY_PORT_SHOTS=<dir>` it saves a view of each kind of port, and of a colony's largest settlement
on its planet's night side from high orbit, from 0.3, 0.05, 0.01 and 0.003 planet radii up; then the
map's system overview, the map with that colony's planet selected and the Factions screen at its port.
