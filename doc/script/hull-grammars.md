# Hull grammars

A hull grammar grows a hull from parts of a kit, joined at the sites the parts before them offer
(`script/Shared/Generation/Hulls/HullGrammar.lua`). The grammar is data in a ruleset, so a new station
or ship type is a new entry, not new generator code. A station of a kind that has a grammar
(`Rulesets.Stations.Standard.grammar`) is grown from it (`StationHull:grow`). The others are still
built as spire stations (doc/script/station-generators.md).

## A rule

A rule names a part and gives its settings, and says what grows on each of the part's sites:

```lua
{ part = "spine", length = range(0.6, 0.68), width = 0.02, pitch = range(0.07, 0.09),
  sites = {
    { site = "along", rule = { part = "arm", count = count(2, 3), sides = 2, lean = range(0.25, 0.5) } },
    { site = "tip", rule = { part = "cap", size = 0.03 } },
  } }
```

- **Settings** are plain values or ruleset rules (`Enums.Gen.Rule`), drawn through `RuleEvaluator` in
  the order of their names. Lengths are shares of the station's radius (`ctx.unit`, in metres). Sizes
  that must hold in metres whatever the hull's size, such as a cradle's mouth (`ctx.mouth`), are not
  settings.
- **Sites** are what a part offers to grow on, each by name:

| Kind | Copies | Facing |
|---|---|---|
| point | one | out along the site's z |
| ring | `count` at equal turns from `turn` | out from its middle, leaning `lean` toward its axis (a fork) |
| line | `count` at equal steps, on `sides` (1, or 2 mirrored) | across the line, leaning `lean` toward its end |

- **Every copy on a site is alike.** Count, sides, turn and lean are drawn once per site, and each copy
  grows from the same stream started again from one seed. Symmetry, rhythm and matching sets come from
  the rules, not from luck.
- **`cycle`** lists rules taken in turn round a ring or along a line: spines with arms between bare
  spines.

## Named rules and fractals

A grammar may hold named rules (`rules`). A rule with `use` grows a named rule in its place, its
lengths scaled by `scale`, unless it is already `depth` uses deep (4 by default). A rule that uses
itself grows a fractal, as an L-system does: a spine forking into smaller spines, which fork again.
Metre sizes stay the same at every depth. `Branching` is the example grammar (`StationGrammars`); a
test grows every station from it with `LTHEORY_STATION_GRAMMAR=Branching`.

## Reserved space

A part may reserve boxes (`ctx:reserve`), such as a docking corridor or a hangar's inside, in its own
frame. A site's set of copies is taken back as a whole, with what it reserved, if any of its geometry
reaches into a box reserved before it, or if a box it reserves holds geometry built before it. A
station therefore stays symmetric or loses the whole set, and its docks stay flyable. Grow what
reserves space before what might block it. Each cradle reserves its mouth and a straight run out from
it, three cradle depths long.

## Parts

A part is a function (`HullGrammar:register`) that builds along its own z in the frame the grammar
sets (`HullBuilder:framed`) and returns its sites. Vertices and ports marked inside a frame move with
it. The station parts (`HullGrammarParts.lua`) each build in their style's shapes:

| Part | Sites | Industrial | Ancient | Organic | Crystalline |
|---|---|---|---|---|---|
| hub | crown, keel, rim | chamfered two-tier drum | terraces with an inlay band | dome | faceted lens |
| needle | — | mast and strobe | mast and strobe | mast and strobe | glass mast and strobe |
| spine | along, tip, fork | box beam, ribbed | massive beam, inlay bands | bowed tapering stalk | shard, diamonds |
| arm | — | box strut, square cradle | heavy strut, square cradle | curved stalk, open pod | shard strut, cradle |
| cap | — | box | stepped box | pod | diamond |

The arm's cradle is a port (its mouth's half sizes recorded for the green guides) and reserves its way
in. The hub carries windows (body-tagged); spines and caps carry steady lights and beacons in rows.

## Station archetypes and detail

The station archetypes (`StationParts.lua`: core, wheel, pylon, radiator, stores, reactor, deck, boom)
build rough or elegant by the station's finish (below 0.4 rough, above 0.65 elegant enough for vanes).
A deck's grammar is marked `flat`, and `StationGenerator` lays such a station in its system's plane.
Only round rings turn: a ring needs a level floor for spin gravity.

They are built from the detail kit (`HullDetail.lua`) at three scales, as the reference stations are:

- **Masses**: chamfered slabs (`slab`, `module`), prisms and pods (`prism`), flat rings with stepped
  lips (`annulus`). How far a slab is chamfered follows the style (`CHAMFER`).
- **Plates**: raised plates of their own lengths with seams between, a rib or a bare recess now and
  then (`plates`).
- **Greebles**: vents, tanks, pipes and antennas gathered where parts join and work (`greebles` with
  `cluster`, `node`), with quiet runs between. Detail repeated evenly reads as made by a pattern.

Each style keeps its own shape language for a run's modules, joints and spars (`Shape`):

| Style | Modules | Joints | Spar | Tower |
|---|---|---|---|---|
| Ancient | plated slabs stepped at their ends | square nodes | square | slab with setbacks |
| Crystalline | hexagonal prisms pointed at their ends | crystals | hexagonal | faceted prisms to a point |
| Organic | fluted pods grown one into the next | none | tapering tendon | fluted spire, swelling bridge |
| other | plated chamfered slabs | nodes | square | slab with setbacks |

The test `StationLife` shows a station from a set view (`LTHEORY_STATION_VIEW`, `top` 55° off its
axis); `LTHEORY_STATION_FACE_SUN=1` turns a flat station to take the light at 45°, for portraits only.
`LTHEORY_STATION_FORM` picks a style for every station.
