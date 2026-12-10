# Discovery and exploration

The player starts knowing little, and what they know grows as they fly, scan, survey, examine and
buy data. The map, the flight HUD, the world labels, the docked screens and the missions show only
what is known. Exploration is a loop the player can work at and be paid for: arrive, scan the
system, pinpoint what was heard, fly close to survey it, sell the data at a cartographic agency.

Code: `script/Modules/Discovery`, `script/Shared/Definitions/DiscoveryDefs.lua` (every number below),
`script/Modules/UI/Systems/DiscoveryRenderSystem.lua`, `script/Modules/Missions/Sources/DiscoveryMissions.lua`,
`script/UI/HmGui/Views/Gameplay/Docked/CartographicAgency.lua`.

## Knowledge

`Knowledge` (a manager, one per game) holds a record per known thing, keyed the way the world query
keys it:

| Space | Key | What |
|---|---|---|
| `entity` | the entity's id | stars, planets, moons, stations, zones without a carrier, signals |
| `field` | the ore field's index | ore fields |
| `system` | the galaxy system's id | star systems of the galaxy |

Ships are not discovered for good: they are contacts, shown within contact range of the player's
ship (`ContactRange`, a fraction of the system's reach).

A record holds its level, when and how it was learned (`start`, `passive`, `scan`, `resolve`,
`survey`, `docked`, `bought`, `told`), whether the player was the first to find it, what of it was
sold, and, while only heard, its search area (`fuzz`: an offset from the true place and a radius).
`learn` only raises a level (a detection at the same level may narrow the search area) and reports
`Discovered` (`space`, `key`, `entity`, `what`, `level`, `how`, `first`) when it does.

| Level | The player has | Shown as |
|---|---|---|
| Unknown | nothing | nothing |
| Detected | that something is there, within a search area | a fuzz ring and a cross, "an unknown signal" |
| Located | its kind and place | its mark and kind ("Planet", "Station") |
| Surveyed | its name, owner and details | its full panel and label |
| Mapped | close detail (a signal's contents) | sellable data, a signal's log and credits |

**Discovery off.** The mode `everything` is discovery off: every level reads as Mapped, every name
shows, and nothing is learned. It is the default for a game started from a scenario or testbed that
says nothing (`scenario.knowledge`); New Game asks (**Known Space**, `GameState.gen.startKnowledge`):

| Start | Known at the start |
|---|---|
| Homeworld (default) | the star, the home planet and its stations (Surveyed) |
| Home system | every body and station of the start system |
| Charted space | also the galaxy systems the home faction holds (charted) |
| Everything | discovery off |

## Finding things

`DiscoverySystem` runs on a slow clock (`TickS`), never per frame. Ranges are fractions of the
system's **reach** (the farthest body or belt from its star), so a system's size does not change how
discovery feels; a body's ranges also grow with its size against the system's median radius.

- **Passive.** Each thing within its kind's `passive` range of the player's ship is Detected, with a
  search area that shrinks the nearer it is (`fuzzAt`); within `locate` it is Located. The star is
  Located from anywhere in its system.
- **System scan (H).** Charges for `Scan.chargeS`, then pulses: every thing within `Scan.radius`
  reach is Detected (Located when very near), the star always Located, and the system's things are
  counted by kind. Then it cools down. Reports `SystemScanned`.
- **Resolve.** Pointing the ship's nose at a heard thing's search area (a cone widened by the area)
  within `Resolve.range` for `Resolve.holdS` seconds Locates it.
- **Survey.** Staying within a located thing's `survey` distance (in its own radii) for `surveyS`
  seconds Surveys it, and `mapS` more Maps it. Docking at a station Surveys it.
- **Bought and told.** A cartographic agency sells charts (below); an examined signal can tell where
  another is (Detected, `told`).

The HUD strip at the bottom left shows the scan's state, the counts and the survey or resolve
progress; cards tell a first discovery, a located signal, an examined one (its log and credits) and
a scan's result.

## Signals

A signal (`Signal` component) is something to find in the open, with a kind, a place, a radius and
strength, and what it holds (credits, a log, the place of another). `SignalSystem` places them once
per game, from the seed and the history:

- **Remnants** the history left in the live system: ruins near a planet, wreckage and battlefields
  in the open, with credits and a log;
- **a founding site**, where the history began, when it began here;
- **hidden caches**, some of which a ruin's log points at;
- **a beacon**, most of the time.

A ship lost in the system calls for help: a **distress** signal that ends after a while
(`DISTRESS_S`). Mapping a signal examines it: its credits are paid, its log is read and the place it
points at is told. Reports `Examined`.

## Selling data: the Cartographic Agency

Every record the player gathered themself (`passive`, `scan`, `resolve`, `survey`, `docked`) is
worth its kind's price at its level, less what was already sold of it, more for a first discovery
(`FirstBonus`): a signal, which no one else knows of, or anything surveyed in a system no one ever
held. The docked **Cartographic Agency** screen sells it all (`DataSold`), buys charts (the
system's bodies located, or its stations surveyed, or the outlines of the systems linked to the
known ones) and lists the player's first discoveries.

## Everywhere else

- **The map** shows what is known (`doc/script/map.md`, *What the player knows*).
- **World labels** name a thing once Surveyed and give its kind once Located.
- **Intel and contracts** list only known stations, and name an unknown target by its kind.
- **The world query** gates a role on knowledge (`known = "surveyed"`) and names things as known; a
  `signal` kind lists the signals (`doc/script/missions.md`).

## Missions

The `Discoveries` source offers missions from what the player finds (`Discovered`): chart the
system after the first find, investigate a heard signal, survey a located body and sell the data,
find a place a find told of, answer a distress call. At most three run at once. Each has a `range`:
untaken, it lapses quietly once its thing has stayed out of range a while, so what the player flew
away from stops offering itself.

## Saving

The module's `Save.lua` saves the signals as entities and the knowledge as the `discovery` section:
the mode, the records (an entity by save reference, a field by index, a system by id), the last
scan and whether the signals were placed. A save without the section loads with discovery off. A
record of something the load does not bring back (a storm) is dropped.

## Tests and the testbed

- `Discovery/DiscoveryTest`: the start knowledge, the rules, the labels; passive detection; a scan;
  resolving a heard thing; surveying and examining a signal (its credits); a save and load.
- `Discovery/DiscoveryMissionsTest`: the query's gate and signal kind, the offers a find makes, an
  untaken offer lapsing out of range, a distress call going cold.
- `Testbeds/Discovery`: the default scenario knowing only home, with F4 (a ship lost nearby: a
  distress call) and R (move next to the nearest unmapped find). `LTHEORY_DISCOVERY_SHOTS=<dir>`
  runs a script that saves the flight view, the map, a scan, a survey and the Cartographic
  Agency; `Map/MapCaptureTest` with `LTHEORY_MAP_KNOWLEDGE=home` shows the galaxy's unknown stars.

## Not now

Other star systems' bodies (only one system is live: the galaxy's systems are known as wholes);
sensors on the player's ship (the Sensor Testbed's tiers); scanning probes and planetary detail;
selling data to factions with their own prices.
