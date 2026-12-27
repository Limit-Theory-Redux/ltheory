# Inter-system travel: gates, transit and the systems left behind

How ships, the player's first, travel between the galaxy's star systems; how the transit between
two systems hides the building of the next one; how navigation and the AI use the gate network; and
what becomes of a system once the player has left it.

The galaxy already says that travel goes along its links (`doc/script/galaxy.md`), and the history
model and the strategic layer work on the whole galaxy (`ai/history.md`, `ai/strategic-endpoints.md`).
The live game plays one star system: it is built by `LimitTheoryRedux:startGame` and torn down by
`endGame`, and nothing moves between systems yet.

---

## 0. Decisions this plan follows

1. **Built gates.** Systems are joined by gates that factions build, own and run, one at each end of
   a galaxy link. A link without a working gate can't be travelled (section 2.5 for how that
   changes later).
2. **The transit takes time by the link's length.** A longer link is a longer crossing. The crossing
   is the loading screen: the next system is built while the player is in the lane, and no menu or
   black frame is shown.
3. **A system left behind is kept as a snapshot and caught up.** On return it is restored and moved
   on by the time away. Between visits, the galaxy's systems feed a coarse **live data stream** (their
   markets, traffic, security, holdings) that the map, the AI and the player read; the history model,
   as the factions' strategic layer, is part of it.
4. **Usable by navigation and the AI from the start.** The gate network is plain galaxy data with a
   route planner over it, and crossing a gate is a navigation order. The player's jump uses the same
   orders an AI ship uses.
5. **First deliverable: the player's jumps with the hidden loading** (section 9, steps 1 to 6). AI
   ships crossing systems, the data stream and cross-system trade follow.
6. **News travels along the links.** What the player knows of a far system is its digest as it was
   when the news left it: fresh for neighbours, older with each link away (section 6.4).
7. **Gates are open in the first deliverable.** Every active gate lets everyone through. Only a pirate
   realm's gates take a toll (`doc/script/law.md`), from the player; access, refusals and the AI's tolls
   come with AI traffic and the strategic layer (section 2.3).
8. **A save waits for the exit.** A save asked for in the lane is written when the crossing ends, so
   every save is in a system (section 7).
9. **The player's own ships cross with the player.** Wingmen and escorts in formation share the lane
   and come out together; other ships queue on their own (section 3.2).
10. **Crossing without a gate comes later.** A pathfinder's slow, risky crossing of an ungated link is
    a feature after the first deliverable, for building gates on the frontier (section 2.5).

---

## 1. The shape in one picture

```mermaid
flowchart LR
    subgraph Galaxy["Galaxy data (every system, plain Lua)"]
        GG[GalaxyGraph links] --> GN[Gate network: a gate record per link end]
        GN --> RP[Route planner kernel]
        DS[(System digests: the data stream)]
        SN[(Snapshots of visited systems)]
        TR[(Travellers between systems)]
    end
    subgraph Live["The live system (ECS)"]
        GE[Gate entities] --> JO[Jump order]
        NAV[Nav orders: Travel, Jump, MoveTo] --> JO
        AI[Economy agents, combat, missions, player] --> NAV
        LS[Live signals] --> DS
    end
    subgraph Transit["The lane (transit)"]
        LANE[Lane scene] --> BUILD[Next system built over frames]
    end
    RP --> NAV
    GN --> GE
    JO --> LANE
    BUILD --> Live
    SN --> BUILD
    DS --> AI
```

- **Galaxy data** holds what every system needs to be known without being loaded: the gate records,
  the system digests (the data stream), the snapshots of systems visited, and the ships between
  systems.
- **The live system** materializes its gates from the records, as presence materializes what is seen
  (`doc/script/presence.md`). Ships fly to gates with navigation orders and cross with a Jump order.
- **The lane** is the transit: a small scene of its own while the old system is torn down and the
  next one is built.

---

## 2. Gates

### 2.1 A gate record

Every galaxy link has two ends, and each end has a gate record in the galaxy data, saved with it:

| Field | Meaning |
|---|---|
| `link` | The link's id; `system` the system this end is in, `peer` the other end's record |
| `state` | `none`, `building`, `active`, `damaged`, `closed`, `derelict` |
| `owner` | The faction that runs it (none for a derelict or unbuilt end) |
| `access` | Who may cross: `open`, `allies`, `owner`; what a crossing costs is asked (`GalaxyGates:tollOf`) |
| `capacity` | Crossings a minute; the queue beyond it waits |
| `builtAt`, `history` | When and by whom it was built; the events that changed it since |

A link is travellable when both ends are `active` (or `damaged`, slower) and the traveller is let
through at both. The record is data, so the route planner, the strategic layer and the map use it in
every system, loaded or not.

### 2.2 Where a gate is

A gate stands at the edge of its system, in the direction of the linked system: the link's direction
from the galaxy positions, taken into the system's frame (its plane in a flat galaxy, its height too
in 3D), at a distance just outside the outermost body's travel-drive zone, with a small jitter from the
system's seed. It is worked out from the galaxy and system data alone (the system's reach, its bodies'
orbits from its ruleset), so every gate's position is known for systems never loaded: the route
planner and the gate-to-gate estimates need it. The gates of one system face their peers, so the map
shows a system's links leaving it the way they go.

### 2.3 The gate entity

In the live system each gate record with a state other than `none` is a station-class construct (a
gate archetype and a generator for its model: a ring, its mouth, the approach lights), placed at its
position, with its faction's colours, a targetable body and a hull that can be damaged. It runs:

- **a queue**: ships ask to cross (`GateSystem:requestCrossing`); a ship is given a slot, an approach
  point in front of the mouth and a time; at `capacity` the rest hold in a waiting pattern, as docking
  queues do (`doc/script/docking.md`);
- **access and tolls**: a ship the gate won't let through is refused with a reason; a toll is paid at
  the slot, booked under the ledger category `toll`. In the first deliverable every active gate is
  `open`, and only a pirate realm's has a toll; the record is there from the start, so turning more
  rules on later changes data;
- **the crossing**: a ship in its slot, lined up with the mouth, is taken by the gate. A flown ship
  leaves the scene into the lane (the player) or becomes a traveller (any other ship).

### 2.4 Seeding the gates at the start

The history model decides which links have gates when the game starts:

- links inside a faction's territory, and between territories at peace, have active gates built by
  the owner of the system at each end (the richer faction for a link between two);
- links into uncivilized space have none, and the frontier is where the gates stop;
- gates destroyed or abandoned in the history are `derelict` remnants (`CivModel.remnants`): to be
  found and repaired, the history's "discoverable past" (`ai/history.md` section 4);
- a war closes the gates between the two sides (`closed`), and a treaty opens them.

This needs gates in the history model: the Investment process pays for them, Diplomacy closes and
opens them, and Conflict damages them. Until then a plain rule stands in: a gate on every link where
both ends are civilized.

### 2.5 Links without a gate

In the first deliverable they can't be travelled, and the route planner leaves them out. After it, a
faction's Gate project (`doc/script/projects.md`) builds the near end, and a pathfinder ship crosses the
link without a gate (a long, slow, dangerous crossing) to build the far end. The strategic layer
directs which links to open. This keeps the frontier something to push, and the player can do it too.

### 2.6 How a gate is generated

Gates are generated as ships and stations are (`doc/script/ship-generators.md`,
`doc/script/station-generators.md`), so a faction's gates read as its civilisation's, beside its
ships and stations:

- **The builder and parts**: `HullBuilder` (lofts, panels, sockets, part tags) and `HullParts`
  (greebles, plates, vents, antennas, lights), so the details match.
- **The styles**: each `HullStyleDefs` style gains a `gates` section beside its `kinds` and
  `stations`, with the gate generator's id and params, and the style's `material` (the `ShipHull`
  shader: plating, paint, markings, windows, wear).
- **The rulesets**: the feature rules (`Config/Gen/ShipRulesets`) roll a gate design's markings,
  lights, lit windows in its control decks and wear.
- **The registry**: `HullGenerators` holds the gate generators (`gate`), picked by id. A gate design
  is cached per (generator, seed, params), as hulls are.

**What a gate is made of.** A ring round the mouth (the frame the ship flies through), the mouth's
emitters set round its inside edge, a control hub or decks to one side, the approach: lit guide
beacons out in front of the mouth, pairs of arcs curving round the way in on either side, which mark
the queue's slots, and machinery behind the ring (capacitors, radiators). Each style builds them of
its own shapes:

| Style | Ring, hub, approach |
|---|---|
| Industrial | a segmented octagonal box truss with drums at its joints, a boxy control block, beacon arcs of twin lattice rails |
| Crystalline | a faceted ring of diamond segments with an offset crown, a shard hub, beacon arcs of crystal chains |
| Alien | a grown, lobed torus banded with ribs, a pod on stalks for its hub, curved stalks along the approach |
| Ancient | a massive square, stepped arch banded with inlay, towers at its corners, beacon arcs of stone blocks |

**Its size** follows its capacity: a minor link's gate passes one ship at a time, a trunk route's
is wide enough for a capital ship or several abreast. The design's size class is a param, so a
faction's small and large gates are one family.

**What the generator marks.** As a station marks its docking bays, a gate marks:

- the **mouth**: its centre, axis and radius, which the Jump order's approach (`GateSlot`), the
  crossing and the mouth's effects (3.5) are placed by;
- the **slots**: the queue's waiting points along the approach;
- the **collision**: the ring and hub as convex parts (a compound shape), the mouth itself open, so
  ships fly through it and never into an invisible wall.

**Its state shows.** The same design is drawn by its gate record's state: `building` with scaffolds
and only part of the ring closed; `damaged` with segments missing, sparks and dark lights; `closed`
with the mouth shuttered (an iris or blast doors, by style); `derelict` dark, heavily worn, the
mouth dead. A derelict gate from the history is generated in the style of the faction that built it,
long gone or not, so an ancient gate in uncivilized space is a find. A gate that changes hands keeps
its builder's design and takes the new owner's paint and markings.

**Its mouth** is drawn with its own material, not the hull's (`GateGuideSystem`, `effect/gate_horizon`):
a working gate's event horizon across the ring, gas spiralling in toward its centre, a thin photon
ring inside the rim and the stars of the system it leads to lensed through it. It is drawn
additively, so it never hides what lies behind it, and fades near the eye, so a ship flying through
is not dazzled.

**Its approach is guided** (`effect/gate_guide`): a holographic frame at each of its beacons, and a
few chevrons between them pointing in. Bands of light run in toward the mouth. It shows the lane a
ship flies and leaves the gate itself in sight: no rails or rings join the frames. Only a working
gate is lit.

**Seen from far**, a gate is the system's edge marker: its approach lights and mouth glow as a point
that the HUD and the map label with the linked system's name.

`Testbeds/ShipGenerators` with `LTHEORY_GALLERY_GATES=<size>` shows every style's gates in a
gallery, a row per style and a column per state, and `LTHEORY_GALLERY_*` turns and zooms them as the
ship gallery does (`LTHEORY_GALLERY_SHOT=<path>` saves a screenshot and quits).

---

## 3. The transit: the lane

### 3.1 How long

A crossing takes `transitS = clamp(baseS + perLyS * linkLengthLy, minS, maxS)` of game time
(`Config.game.gates`; first values about 6 s for the shortest links and 20 s for the longest). The
rest of the galaxy moves on by that time. Time acceleration does not shorten what the player sees
below `minS`: the lane is the loading screen, and the next system must be ready at its end.

### 3.2 Its phases

| Phase | The player sees | Underneath |
|---|---|---|
| Approach | The gate ahead, its slot lit; the autopilot lines the ship up | The destination's data is prepared on a worker as soon as the crossing is asked for (3.3) |
| Spool | The gate's mouth opens, the ship's drive charges | The crossing is committed; the player can still abort until the mouth opens |
| Enter | The tunnel through the gate's ring, which passes the ship and the eye | The lane is drawn inside the ring; once the eye is through, the old system starts tearing down in slices |
| Lane | Inside the lane: its walls running past, the destination's star growing ahead, the drive's flames and dust streaks | The old system's snapshot taken and freed, the next system built over frames (3.3) |
| Exit | The next system through the destination gate's ring, which comes up and passes, the arrival streak and shockwave | The next system's scene released; distant work goes on after (3.4) |

During the lane the flight controls are off but the camera can be turned; the HUD shows the
destination, the time left and the route's next gate. The player's own ships flying in formation
with them (wingmen, escorts) take the player's slot with them, share the lane in formation and come
out together at the other end. Any other ship, a mission's convoy included, queues for a crossing
of its own.

**The transit overlay.** No loading screen: the lane is the picture, and over it a minimal overlay
in the game's UI language (the docked screens' and the loading screen's type and palette: Unageo
for words, Share Tech Mono for numbers, the blue hologram accent, hairlines):

- at the centre, fading in after the jump and out before the exit: the destination's name, large,
  with a short line under it (its cluster and region, who holds it, its star), then, one after
  another and fading through, a few facts from what the player knows of it (its digest's news:
  stations, traffic, danger, the age of the news);
- at the bottom, a thin progress line across the screen's width, with the time left in small
  numerals at its end: the crossing's time, or the build's progress if the build is behind it (the
  overrun, 3.3);
- nothing else: the HUD's other parts hide during the crossing and come back at the exit.

The same overlay shows while the plain jump of step 4 runs over the dark background, before the lane
exists.

### 3.3 Building the next system behind the lane

The lane draws almost nothing, so most of each frame can go to the next system. The work, in order:

1. **On the worker, before the jump**: the system's generation data (the universe rules, bodies,
   positions, names, the planned economy) from its galaxy record and seed, or the snapshot's decode
   for a system visited before. Started when the crossing is asked for, or earlier, when a route
   through the gate is set.
2. **Tear down the old system** in `FrameScheduler` slices after the snapshot is taken (section 6),
   before the next one's GPU work, so the memory peak is one system and the lane, never two systems.
3. **Build the next system** with the scene held (`GameState:HoldScene`), as a load does: the
   essential set first (the star, the arrival gate, the bodies and stations near it, the stations'
   hulls), then the rest. The frame budget is raised for the lane (`FrameScheduler.budgetMs`) and
   given back at the exit.
4. **Ready** when the essential set is built and at least `transitS` has passed. If the build overruns
   the transit, the lane stretches; after a few seconds more a quiet hint ("Stabilizing the lane")
   shows its progress. Nothing blocks a frame.

The measure of success is on the slowest machine we support (the M1 here): no frame of the crossing
over 50 ms (33 ms the aim), the essential set ready inside `transitS` for a typical system, and memory
back to where it was after a jump there and back.

### 3.4 After the exit

What the player can't see from the arrival gate keeps building, nearest first: far belts and rings,
the nebula's detail, distant stations' interiors. These are the steps a load already spreads
(`SolarSystemVisualizer:materialize`), reordered by distance from the arrival gate.

### 3.5 Effects

The drive's effects carry over (`doc/script/travel-and-weather.md`): the spool with its gas,
the speed feel, the arrival streak and shockwave. New ones:

- the gate's mouth opening: a ring of light whose inside bends the stars behind it;
- seen from outside, a ship crossing a gate: the flash at the mouth, as the jump out is now, and a
  ship arriving through one.

### 3.6 The lane scene

The crossing is a 3D scene of its own, not a picture (`LaneScene`): the player's ship, a real object seen
from its own cameras, under its travel drive (its flames and dust streaks; the gas round it is the tunnel's, as
the drive's own would hide the way ahead), flying through a wormhole. The bent light at its two ends is what a wormhole does to the sky seen through it
([James et al. 2015](https://arxiv.org/abs/1502.03809)); that paper also finds that the trip through a short
one looks like a mere zoom, so the tunnel between them is made up, for the sense of flying:

- **The way in** is a ring: the gate's own, or, from open space, a mouth that opens ahead and comes at the
  ship. A gate's opens once a ship comes near its front, whole and by itself, and stays open until the ship has
  left. The tunnel shows through it, and the old system round it in its own light, until the eye has passed.
  Seen from outside the tunnel stands still in the ring: its gas churns and turns slowly in place, and the lights on
  its walls are points. The rush comes up as the ship flies in, and draws them out. A stretch of tunnel begins where
  its bends leave the star in view to who looks straight in.
  Nothing cuts: only once the eye has passed is the old system torn down, unseen.
- **The tunnel** (`include/wormhole_tunnel`): walls of glowing gas, with the light of the sky the ship left and
  of stars drawn out along them, in long bends. How far the ship has flown only ever grows, and the walls are
  made from that, so they run past one way and never come round again, however long the crossing takes.
- **The next system ahead**: the far end is in view from the start, and shows what the ship will come out into:
  the next system's sky with its stars, thin mist, and its star, which shines in the lens as any star does
  (`LaneScene:drawFlare`). All of it is known before the system is built: the sky from the system's seed, the way it
  is looked at from where the arrival gate will stand, the star's kind and temperature from the galaxy. The sky is a
  small copy (`NextSky`, `Skybox.CreateSmall`), made over frames as the ship comes toward the gate; until it is there
  the far end holds mist alone. The far end bends a wide part of that sky together, as a wormhole's mouth does, so its
  gas and stars show though the opening is small. Before it the star's glow, in the mist and in the lens, keeps close
  to the star, or it would lie over the whole opening. At the arrival gate the sky unfolds to its own size, and the system
  itself takes its place there. The far end comes nearer all the time, ever more slowly, so it neither arrives early
  nor turns back. From outside, the same shows through a gate's ring.
  Where a bend of the tunnel lies across the way, the gas of its walls hides it (`tunnelClear`): first the star,
  which only shines straight, then the light of the mist round it.
- **The next system** shows once it is built and has been drawn once behind the walls: the star takes the real
  one's place, size and colour, the mist clears from it outward, and the far end is the arrival gate's ring with
  the system itself inside. From then on the star shines through it, and comes to its full light over the whole
  way out.
- **The way out**: the ring comes up and passes the eye at the speed the ship leaves the gate with. The lane's
  light gives way to the system's meanwhile (its first light goes out before the other's comes in, so no
  shadow or glow swings round), and the overlay is gone before.

**Its pacing never waits on the build.** The jump begins in the live system: from open space the
drive spools and the engines flare; through a gate there is no spool, since the gate is the drive. While the
next system is built the ship cruises, as long as the build takes; once it is built and the crossing has
lasted as long as its link asks, the way out follows in a fixed time. The progress line shows the build; the
picture only ever moves on. The player's camera modes (chase, first person, orbit) all work in the
lane, as anywhere.

It renders through the scene renderer: the walls (`effect/wormhole_lane`) on a shell round the eye, just
beyond the ship, which hides whatever system is behind it; the mist in the far end (`effect/wormhole_mist`)
over them. While the eye is inside, only the ship, its effects and these are drawn.
`Testbeds/WormholeLane` shows it without a game, and `Testbeds/Wormhole` the flat picture that stands in
where there is no ship.

---

## 4. Navigation

### 4.1 Two levels

- **In a system**, nothing changes: the system planner plans flights between bodies, and a gate is a
  station-like target with an approach.
- **Between systems**, a new pure kernel, `GalaxyRoutePlanner`, plans a route over the gate network:
  the list of systems with the gate to leave each by. It is plain numbers in and out, like the system
  planner, so it runs on a worker or in a test state.

### 4.2 The route planner

A shortest path (A*, with the straight-line transit time as its heuristic) over the links whose gates
let the traveller through. The cost of a step through a system is:

- the flight from the entry gate to the exit gate: a **gate-to-gate table** per system, worked out
  once from the gates' positions and the system's drive zones with the estimate's model
  (`TravelDriveMath`, `NavEstimate`'s zone delay), cached with the galaxy data;
- the crossing: `transitS` of the link, plus the gate queue's expected wait;
- tolls, weighted by the traveller's credits;
- risk: the system's danger and its hostiles from the data stream (section 6), weighted by the
  traveller's cost profile, as the system planner weighs cost zones.

Closed links, gates that refuse the traveller and systems the traveller's faction won't enter are
left out. The planner answers `{ reachable, systems, gates, time, risk, tolls }`, and plans a route
over 1,000 systems in a few milliseconds on a worker.

### 4.3 Orders

| Spec | The ship |
|---|---|
| `Nav.Orders.Jump { gate }` | Flies to the gate's slot (an approach of kind `GateSlot`), waits its turn in the queue, lines up with the mouth and is taken by the gate. Ends `Done` when the ship is out of the system (a traveller or in the lane), `Failed` with `Refused`, `GateClosed` or `TargetLost`. |
| `Nav.Orders.Travel { system, target, approach }` | Goes to `target` (an entity or a `Position`) in `system`: plans the route, then, in each system, a MoveTo to the exit gate and a Jump, and in the last a MoveTo to the target. Its progress is the route and the leg it is on. It replans when a gate on the route closes or the data stream's risk changes past a margin. |

A `MoveTo` whose target is in another system is an error, as now; the caller asks for a Travel. The
orders' events gain `Jumped` (left through a gate) and `Entered` (came out of one). An entity keeps the
system it is in (`SystemMember`, a system id, or the lane), so a target in another system is never
mistaken for one here.

### 4.4 Estimates

`Nav.estimateRoute(from, system, to)` answers what a Travel would cost, as `Nav.estimate` does in a
system: the estimate to the first exit gate, the route planner's time for the systems between, and the
estimate from the last entry gate to the target (from the gate-to-gate table and the target's position
in its system data). `Nav.estimateRouteMany` batches them on the worker, for the AI to score many
destinations at once.

### 4.5 The player

The galaxy map (zoomed out of the system map, `doc/script/map.md`) gets the route: a click on a system,
or on a station in it, plans a Travel; the route is drawn along the links, with each gate, the time
and the tolls, and the HUD shows the next gate. The autopilot flies it, the player can take the
controls between gates, and a gate's crossing always goes through the Jump order (its queue and
access apply to the player too).

What exists (`Modules/Travel/Managers/GalaxyRoute.lua`): a system selected on the map that is more
than one jump away is reached by the fewest jumps through systems the player knows (located or
better: they know where its gates are) and over no link they know to be closed (one of its gates
doesn't work, in a system they are in or have been to; `GalaxyRoute.journey`); the map draws that
route and its menu offers "Jump there: N jumps", or says that the gates on the way don't work. A
link they can't know about stays in the route; where its gate turns out closed, the journey takes
another way, if there is one. The autopilot flies through the first gate; each time the player comes out in the route's
next system it flies on to the gate of the one after, until the last. Cancelling the autopilot (N,
or the map's button) ends the journey; so does coming out anywhere off the route. A journey may lead on
to a station or another thing in its last system, as the player last saw it there (`GalaxyCourse`,
`doc/script/map.md`, *A system you left*).

The developer tools (`DevTools`) jump to any system without a gate: the map's menu on a selected
system ("Dev: Jump there (no gate)") and the debug screen's "Jump to nearest war front". Tested by
`Travel/RouteTest` and `Travel/RememberedSystemTest`.

---

## 5. The AI

### 5.1 Ships in the live system

AI ships use the same orders. An economy agent with a job in another system gets a Travel; a fleet
moved by its faction crosses gates in formation; a mission's courier or escort flies a route. Ships
that leave are seen going through the gate's mouth, and ships that arrive come out of one: traffic is
visible, and the gates are where it bunches.

### 5.2 Ships between systems: travellers

A ship that leaves the live system through a gate becomes a **traveller**: a record of the ship (as a
virtual ship keeps it now, `VirtualShipComponent` once it exists), its route, the leg it is on and when
it gets there. Travellers move by their route's times on the galaxy level, at no cost a frame. When a
traveller's route enters the live system, it is materialized at the entry gate when its time comes
and comes out of the mouth, then flies its leg like any ship. Only the ships that matter on their own
are kept as travellers (the player's ships, fleets, mission ships, the economy's ships while their job
crosses systems); the rest of the galaxy's traffic is flows in the data stream (section 6), not ships.

### 5.3 Economy

The job board and the job planner stay per system: the board's routes are within the live system. A
new job, the **long haul**, buys where the data stream says a good is cheap and sells where it says it
is dear, in another system: its time is `Nav.estimateRoute`, its profit the digests' prices less tolls,
and its claim is on the far market's digest (coarse, settled when the ship arrives). It is the first
cross-system job, and it ties the systems' prices together.

### 5.4 Factions and the strategic layer

Gates are the factions' assets. The strategic layer's signals gain the gates: `territory.traffic`
(already planned per link) from the crossings, `gate.state` and `gate.tolls`; its directives gain
**build a gate**, **repair a gate**, **close or open a gate to a faction**, **set a toll** and
**send a fleet along a route**. A war's front is its gates, and a blockade is a closed gate.

### 5.5 Combat

A gate is a defend point for security patrols and a target for raids; a fleet arriving through a
hostile gate comes out under its guns. Gate fights need no new combat systems, only the gate as a
target and as a patrol's post (`doc/script/battle-ai.md`).

---

## 6. Systems left behind and the live data stream

### 6.1 The snapshot

Leaving a system takes a snapshot of it with the save machinery (`SaveGame`'s sections and entity
records, without the parts made again from the seed), compressed, kept in memory and in the save,
keyed by the system's id and the time it was left. Arriving at a system visited before restores it
from its snapshot instead of populating it anew.

### 6.2 Catching up

On restore, the system is moved on by the time away, coarsely and from the same numbers the data
stream showed for it:

- the economy: stocks, prices and credits from the system's **coarse economy model**
  (`Shared/Economy/EconomyModel`, which already runs a system for decades in milliseconds), stepped
  over the time away from the snapshot's state;
- ships: virtual ships moved along their orders (as `DormantShipSystem` moves them), jobs finished at
  their estimated times, ships lost or bought by what the model says;
- holdings: stations built, lost or taken by the strategic layer's decisions for that system.

What the player saw in the data stream while away is then what they find on return.

### 6.3 The live data stream

Every system has a **digest**, a small record of numbers updated on a slow tick on a worker:

| Part | Holds |
|---|---|
| Market | Price and stock band of each good the system trades |
| Traffic | Crossings of each of its gates, by faction |
| Security | Threat, fights, losses |
| Holdings | Each faction's stations, ships and share |
| Events | The last notable events (from the history's recorder) |

Where a digest comes from:

- **the live system**: its signals (`ai/strategic-endpoints.md` section 3), folded into its digest;
- **visited systems**: their coarse economy model, stepped from the snapshot on the tick;
- **systems never visited**: the history model's present for the system, stepped as the strategic
  layer steps it; their markets from a coarse model seeded by their history and resources.

Who reads it: the galaxy map's modes (wealth, trade, danger), the route planner's risk, the long
haul's prices, missions, the strategic layer, and the player through the map and station screens.
The live system writes its digest too, so the stream is one picture of the whole galaxy at one rate.

### 6.4 News travels along the links

The stream is the galaxy's truth; what anyone knows of it is news. A digest reaches a system as news
along the gate network, a crossing's time and a relay delay (`Config.game.news.relayS`) per link, so
the player sees a far system's digest as it was when the news left it, with its age shown: fresh for
neighbours, older with every link away, and none from systems no working gate route reaches. Each
system keeps the latest news it has of every other (a digest and its time), updated on the slow tick
from its linked neighbours' news, so the cost is per link, not per pair of systems.

The AI reads news the same way: a long haul is planned on the prices its captain's system has heard,
and may arrive to a market that has moved on. The strategic layer reads its faction's news, gathered
from the systems the faction holds, so a faction is blind where it has no one. Traffic carries news
too: ships crossing a gate bring their origin's latest, so busy routes are better informed. Scouting,
relays and intel are where this leads later.

---

## 7. Saving

- **The galaxy section** gains the gate records, and the digests.
- **A snapshots section**: the visited systems' snapshots, as they are (already encoded bytes).
- **A travellers section**: the ships between systems.
- **The game section** keeps the system the player is in.

A save asked for in the lane is written at the exit: the save screen says it will be written on
arrival, and the save starts as the crossing ends (a few seconds), so a save is always in a system.
An autosave due in the lane waits for the exit too. An older save loads with the player in its system, its gates seeded by the
stand-in rule (2.4), and no snapshots. This needs the history model saved with the game (step 7 of
`ai/history.md`) before gates come from the history.

---

## 8. Principles

- **Data first.** Gates, routes, travellers and digests are plain data that run on workers; entities
  only for what is in the live system.
- **One system live.** Never two systems' scenes at once, so the memory and frame costs stay those of
  one system; the lane is the only in-between.
- **The same path for everyone.** The player's crossing and an AI's are the same Jump order through
  the same gate queue.
- **What you were told is what you find.** A system's catch-up starts from the numbers its digest
  showed.
- **Measured on the slowest machine.** Transit lengths and budgets are set from measurements on the M1.

---

## 9. Steps

The first deliverable is steps 1 to 6.

1. **Switch systems in a running game.** Split `startGame`/`endGame` into the game and its live
   system: `SystemSwitch` ends the live system (with its teardown sweep) and builds another, without
   the menu. Entities get `SystemMember`. `Tests/Core/SystemSwitchTest`: A to B to A, nothing left
   behind, memory back where it was, no frame over the budget.
2. **Gate data and gate entities.** The gate records with the stand-in seeding rule, their positions,
   the gate archetype, gates materialized in the live system, and the map showing them. The gate
   generator (2.6) with one style first (Industrial), its mouth, slots and compound collision, and
   `Testbeds/GateGenerators`; the other styles and the state variants follow in the same step's PRs.
3. **The route planner.** `GalaxyRoutePlanner` (pure kernel), the gate-to-gate tables,
   `Nav.estimateRoute`, and its tests in the nav crate's kernel harness, timed on 1,000 systems.
4. **The player's jump, plainly.** The Jump and Travel orders, the gate's queue and access, the
   galaxy map's route and the autopilot along it, crossing behind the plain loading screen.
5. **The lane.** The lane scene and effects, the worker's preparation, the raised budget, the
   essential set and readiness, the overrun; measured on the M1 (frame times, transit lengths).
   `Testbeds/GateJump` for captures of every phase.
6. **Snapshots and catch-up.** The snapshot on leaving, the restore on return, the economy's catch-up
   from the coarse model, and the save sections with their migration and fixtures.
7. AI ships crossing the live system's gates, and travellers.
8. The data stream: digests for every system, on the slow tick, and the news that carries them along the links.
9. The long haul, the first cross-system job.
10. Gates in the history model and the strategic layer's gate directives.
11. Building gates on frontier links, and repairing derelict ones.

---

## 10. Decided since

The open decisions of the first draft, settled (section 0, items 6 to 10):

| Question | Decision |
|---|---|
| News or live | News along the links, aging with distance (6.4) |
| Access in the first deliverable | Every gate open; the rules come later (2.3) |
| Saving in the lane | Written at the exit (7) |
| Who crosses with the player | The player's own ships in formation (3.2) |
| The pathfinder | A later feature, for building frontier gates (2.5) |
