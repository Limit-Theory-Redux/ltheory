# Discovery and exploration

The player starts knowing little, and what they know grows as they fly, scan, survey, examine and
buy data. The map, the flight HUD, the docked screens and the missions show only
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
| `entity` | the entity's id | the live system's stars, planets, moons, stations, zones without a carrier, signals |
| `field` | the ore field's index | ore fields |
| `system` | the galaxy system's id | star systems of the galaxy |
| `legend` | the legend's id | the stories of the history's legends the player has heard ([History](history.md)) |

Ships are not discovered for good: they are contacts, shown within contact range of the ship
the player flies or one of their fleet (`ContactRange`, a fraction of the system's reach).

A record holds its level, when and how it was learned (`start`, `passive`, `scan`, `resolve`,
`survey`, `docked`, `bought`, `told`), whether the player was the first to find it, what of it was
sold, and, while only heard, its search area (`fuzz`: an offset from the true place and a radius).
`learn` only raises a level (a detection at the same level may narrow the search area) and reports
`Discovered` (`space`, `key`, `entity`, `what`, `level`, `how`, `first`) when it does.

Entity ids are made anew each time a system is built, so a record by entity id lasts only while its
system is live: the atlas (below) keeps it across visits.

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
  Located from anywhere in its system, and a [big sight](big-sights.md) Detected from anywhere in it.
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
a scan's result. The strip shows while a scan charges or a signal is resolved, and for the HUD's popup time after a count
changed, the scan is ready again or another thing is being surveyed, then fades (`PanelNews`); freeing the cursor
brings it back.

## The atlas

`Atlas` (a manager, one per game) keeps what the player knows of each galaxy system across visits.
A system's lasting things are keyed by what its generation gives them again on every visit:

| Thing | Atlas key |
|---|---|
| star, planet, moon | its kind and the order it was made in: `planet#3` |
| station | its kind and generation seed: `station:Trade:12345` (a den, one a system: `station:Den`) |
| lasting signal | the order it was placed in (`Signal.place`): `signal#2` |
| ore field | its index: `field#1` |
| zone the generation made | the order it was made in: `zone#1` |

While a system is live, its atlas records are the very tables `Knowledge` keeps by entity id: a
record made there is taken into the atlas as it is made (`adopt`). Entering a system (`enter`, from
`DiscoverySystem:takeUpSystem`) keys its things and lays the atlas's records over the new entities;
leaving it (`Knowledge:leaveSystem`) drops only the entity ids. A transient signal (a distress
call) and a ship are not kept.

Per system the atlas also keeps the visits (a load is not one), whether the system scan ran there,
whether the player owns a star chart of it, the keys of the things counted in it (bodies, stations,
lasting signals, fields, as last seen there) and the signals examined there. A signal placed again
on a revisit is placed examined (`SignalSystem:place`), so it pays out once.

| State | Meaning |
|---|---|
| unvisited | never entered (a star chart may be owned: "Charted") |
| visited | entered |
| scanned | entered, and the system scan ran there |
| surveyed | everything counted is surveyed or better |

**Progress** (`progressOf`) is the share of the counted things known: a located one counts half, a
surveyed or mapped one whole. The tag (`tagOf`) reads "Unexplored", "Charted", "Explored 64%" or
"Surveyed"; with discovery off there is none.

**Star charts.** A cartographic agency sells star charts of the unvisited systems linked to the live
one (`starcharts`). A chart (`Atlas:chart`) teaches where the system lies, and on arrival its bodies
and stations, located (`bought`).

**Shown.** The map draws a ring round each system (`doc/script/map.md`, *Exploration*), and tags the
hovered and the selected system; the flight HUD's discovery strip ends in the live system's tag, how
many of its things are known and a bar.

## A system as last seen

As the player leaves a system, `SystemMemory` writes down how it looked to them (`capture`) into its
atlas entry (`seen`): the time, and of each thing they had located or own its key, name, place, size,
level and kind (a body's type and orbit, a surveyed station's faction, a gate's far end and state), and
the belts. What they had only detected, zones and passing signals are left out. With discovery off it is
all there. Every visit writes it anew. The map shows it ([map.md](map.md), *A system you left*).

`SystemMemory:find` finds a thing of it again in the live system, by its atlas key; a station built
while the player was there has no key and is found by its name.

A wreck counts as seen once it was within contact range of the player's ship (`WreckSystem:noteSeen`).
All the wrecks of a system are kept up to a limit ([presence.md](presence.md), *Wrecks left behind*);
the map shows the seen ones.

## Signals

A signal (`Signal` component) is something to find in the open, with a kind, a place, a radius and
strength, and what it holds (credits, a log, the place of another). `SignalSystem` places them once
per game, from the seed and the history:

- **Remnants** the history left in the live system: ruins near a planet, wreckage and battlefields
  in the open, with credits and a log. The more was lost the more credits, fewer the older it is; a
  battlefield pays `battlefieldCredits` at most (the legends' ruleset), so that a trail's end pays more;
- **a founding site**, where the history began, when it began here;
- **hidden caches**, some of which a ruin's log points at; about one in five has an old mining laser too;
- **a beacon**, most of the time;
- **the game's first find** (`DiscoveryDefs.FirstFind`), in the system it began in: a gutted hauler near the ore
  field nearest the ship's start (`SignalSystem:chooseFirstFind`, saved), with an old mining laser that still
  works. The guided start leads to it ([An old call](missions.md#the-guided-start)).

Which laser, how old and where are drawn from the finds' ruleset (`Rulesets.Finds.Standard`), each by a
generator of its own, so nothing else that is placed changes with them. Examining the signal makes the laser
the player's ([Lasers](player.md#mining)).

A ship lost in the system calls for help: a **distress** signal that ends after a while
(`DISTRESS_S`). Marauders send false ones (`lure`, [factions](factions.md#lures)). Mapping a signal
examines it: its credits are paid, its log is read and the place it points at is told. Reports `Examined`. The lasting signals are placed again on every visit, in the
same order; the atlas keeps which were examined.

A remnant, a founding site or a cache is also a place: what it describes is there to fly to and
salvage (the wrecks of a battle, a station's wreckage or ruins, sealed canisters). Its signal carries
the site's spec (`Signal.site`: its age, how much was lost and who lost it), and `SiteSystem` makes it
as the player comes near: [Signal sites](sites.md).

### Battle sites of the past

A battlefield is a plain signal, except where the history remembers the battle (its *legends*,
[History](history.md)). `LegendSignals` then makes the signal the battle's:

- it is called what the legend is, "The Fall of Vuweis Prime, 2311", and carries the legend's id
  (`Signal.legend`, saved, optional);
- its log tells the war, the battle, the losses, who led and where the trail goes on, in the losing side's
  voice, a line each; the card that shows it grows with its lines and stays longer;
- its strength fades with the years, toward `leastStrength` (the legends' ruleset);
- its [site](sites.md) has the wrecks of both sides in the share each lost. Flying up to one reads its
  captain's last entry.

**The trail.** A war's remembered battles point on to each other, and the last to what the war left to
find: an **old capital** (`capital`: a dead colony), a **lost fleet** (`fleet`: one side's hulls in their
column) or a **cache** of the losers', each with its own log, credits and site. `LegendTrail` follows it:

- in the same system, the place points at the next one (`holds.pointsAt`), which is told at once;
- in another, examining the place leaves a **lead** in the atlas (`Atlas:lead`: by system and legend, and the
  system it was told in; saved, optional) and teaches where that system lies (Located, `told`). On arrival
  the place it leads to is told (Detected). *Follow the trail* ([Missions](missions.md)) leads from system
  to system, and a place told of off its way is offered as *Find it*. The lead goes once the place is
  examined;
- the map's History mode shows what the past left only in systems the player knows, or has a lead to
  ([Map](map.md)).

A battle takes the place its battlefield had among the system's signals, so the placement indices of the other
signals, and of older saves, stay as they are. The trails' ends are placed after all others, in the order of
their legends, each with its legend's own RNG. A save's own signals stay until the system is entered again.

## Selling data: the Cartographic Agency

Every record the player gathered themself (`passive`, `scan`, `resolve`, `survey`, `docked`) is
worth its kind's price at its level, less what was already sold of it, more for a first discovery
(`FirstBonus`): a signal, which no one else knows of, or anything surveyed in a system no one ever
held. Data gathered in other systems sells too (the atlas keeps it). The docked **Cartographic
Agency** screen sells it all (`DataSold`), buys charts (the system's bodies located, or its stations
surveyed, the outlines of the systems linked to the known ones, or star charts of the unvisited
systems linked to this one) and lists the player's first discoveries.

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

The module's `Save.lua` saves the signals as entities (with their placement index) and the
knowledge as the `discovery` section: the mode, the records (an entity by save reference, a field by
index, a system by id), the last scan, whether the signals were placed, and the atlas (each system's
visits, scan, chart, counted keys, records by key, examined signals, and, as optional fields, what is
left of the signals' sites, the leads to places there and how it was last seen). In a save from before
the memory, a system the player left opens on the map only once they have been there again. A save
without the section loads with discovery off. A record of something the load does not bring back (a storm) is dropped.
A save from before the atlas takes the live system's records into it as the game starts, and counts
the systems it arrived in as visited.

## Tests and the testbed

- `Discovery/DiscoveryTest`: the start knowledge, the rules, the labels; passive detection; a scan;
  resolving a heard thing; surveying and examining a signal (its credits); a save and load.
- `Discovery/AtlasTest`: a planet surveyed, a field located, the scan and a signal examined at home;
  away, the atlas keeps them by key, no record is left by a dead entity id, home's data still sells,
  star charts are bought; back home, the knowledge is on the new entities, the signal is still
  examined and pays nothing again, the progress is the same; and all of it through a save and load.
  `LTHEORY_ATLAS_SHOTS=<dir>` saves the flight HUD and the map's Exploration mode (rings, tags).
- `Travel/RememberedSystemTest`: two jumps from home, the map opens it with its bodies, a station and
  a wreck where they were, before and after a save and load; an atlas without the memory opens nothing;
  a course through both gates ends at the station; the wreck is there with its log and cargo; a station
  that is gone is told. It logs what the memory and the wrecks take in the save.
- `Discovery/BattleSiteTest`: in a Galaxy new game with a history, the systems with a remembered battle
  have its named signal and the others none; its log, strength, site and captains' entries tell the
  battle; flying up to a wreck and mapping the signal show their cards; and all of it through a save and
  load. `LTHEORY_BATTLESITE_SHOTS=<dir>` saves the site and both cards.
- `Discovery/BattleTrailTest`: a battlefield is examined, its lead noted and shown on the map, saved and
  loaded; in the system it leads to the place is told and offered; the trail is followed to its end, whose
  log, credits and site are there; and a trail that stays in one system is told at once.
  `LTHEORY_TRAIL_SHOTS=<dir>` saves the map and the ends.
- `Discovery/TrailMissionsTest`: examining offers to follow the trail; the mission goes on across jumps, away
  and back, through saves, to the trail's end.
- `Discovery/DiscoveryMissionsTest`: the query's gate and signal kind, the offers a find makes, an
  untaken offer lapsing out of range, a distress call going cold.
- `Testbeds/Discovery`: the default scenario knowing only home, with F4 (a ship lost nearby: a
  distress call) and R (move next to the nearest unmapped find). `LTHEORY_DISCOVERY_SHOTS=<dir>`
  runs a script that saves the flight view, the map, a scan, a survey and the Cartographic
  Agency; `Map/MapCaptureTest` with `LTHEORY_MAP_KNOWLEDGE=home` shows the galaxy's unknown stars.

## Not now

Other star systems' bodies before arriving (only one system is live: a star chart teaches them on
arrival); sensors on the player's ship (the Sensor Testbed's tiers); scanning probes and planetary detail;
selling data to factions with their own prices.
