# Stations as one body

A station is one continuous body in its faction's [language](hull-skin.md): a family of form drawn by its
kind and its style, varied by its seed. `StationBodies` builds it, `StationHull` finishes it with its
docks, mounts, moving parts and far level.

## Families

| Family | Form |
|---|---|
| Spindle | a blade tower through turning wheels on swept spokes, a still dock ring above them |
| Star | broad arms out of one disc, flat in the system's plane |
| Yard | a rib cage round a slipway on one long keel, with a command tower |
| Works | one heavy works, its plan a cross: one hull or two framed together, tanks in its own frame at one end, piers out to both sides at the other, radiators off one flank and its plant off the other |
| Saucer | a great dome over a stack of dishes on one stem, hangars round the rim; with long thin arms off it, a small high hub |
| Crescent | one great arc, its horns round a sheltered harbour |
| Spine | a long spine through turning drums, no two alike, a dock fork at one end, its power far off at the other |
| Monolith | one to three terraced masses foot to foot; round their waist a ring, an open arc, a square frame or two wharves; obelisks out on causeways |
| Shards | long crystals grown out of one heart, a slender dock ring round them |
| Druse | straight crystals with short points fanned out of one root; only on [asteroid bases](asteroid-bases.md) |
| Rig | a broad deck, blunt at both ends, low blocks of works on both faces, a command tower through one end, piers off its edges |
| Stack | halls one after another on a trunk, some hung off it to a side, piers where it is widest, a large port at its head |
| Bloom | petals opening round a heart that hangs over a long root |
| Depot | a slim hub on a mast, open racks of crates out from its rims, a ring at either end for a large ship's nose; only the [building depot](construction.md#the-depot) |

A yard's slipway is empty: a ship is there only when one is being built.

## What stands outside: plants

A station makes its goods inside: a parts factory, a fabricator or an electronics works is a hull like any other, with no
open frame on it. Only what is truly huge, runs hot, or cannot be kept inside stands outside, as one module
(`Bodies/Plants`, `plants` in the ruleset, with its own seeded settings):

| Kind | Outside | As in |
| --- | --- | --- |
| Refinery | long tanks clasped to a slim mast, their pipes along it | tank farms, propellant depots |
| Foundry | the hot end: a closed vessel in cooled staves, a ring main round its shoulder, a narrow glowing throat, radiators at its foot | blast and arc furnaces |
| Ore works | a hopper with bars over its mouth, the turning drum mill behind it | drum mills |
| Power plant | the reactor at the end of a mast, a shield behind it, radiators that taper out toward it to stay in the shield's shadow | SP-100 and JIMO designs |
| Shipyard | an empty slip of slender ribs, on a hull that is not a `Yard` | the open rib dock |

A new module follows the same rule: it looks like the machine it is, is joined to the hull by something that could carry
it, and is sized to the station.

So a kind is not always told from its outline. What else tells it:

- its families' proportions (`kinds`);
- its sides: a station that makes things has rows of great cargo doors between plating (`doors` in `bays`,
  `BodyParts.side`), others have decks of windows;
- its docks, lights, paint and holograms.

A form builds its modules in its own shapes (`plantsOf`, laid over `plants`): a refinery's tanks are capsules or balls
(industrial), long cut crystals (crystalline), pods (organic) or stepped drums (ancient), and an ore hopper has eight or
twelve sides, six, none or four.

A plant lies out from its station, level with the system's plane, as often as it hangs below it (`beside` in the
ruleset): at the end of an arm, behind a saucer's rim, in an obelisk's place, on a boom past a crystal's ring.

A station floats: it has no underside to stand on, so a family builds as much below its middle as above.

A `Yard` is its own slip (`has`), and a colony has no plant: its towns and gardens say it. A family may name
where its plant stands (`body.plantAt`, the flank of `Works`, the stern of `Spine`); without that it hangs under the body.

A body that reaches past its radius is scaled down to it when finished. `StationBodies:metreOf` measures that on the
plain shape first, so docks and surface detail keep their size in metres.

## The rules

`Config/Gen/Rulesets/Stations/StationBodies` holds them, read by `RuleEvaluator`:

- `kinds`: how often each station kind is built as each family, no one of them most of the time;
- `likes`: how much more or less a form likes a family (Shards are crystalline, Blooms organic);
- `families`: each family's settings, as ranges, counts, chances and weighted choices;
- `forms`: a form's own settings for a family, laid over everyone's;
- `bays`: the surface a production module shows, so a station's look says what it runs.

Docks are placed by the family. A ship comes straight in at a dock's mouth from the ring round the station
(`StationBodies.RING`), whichever way the mouth looks, so a dock is dropped when the hull or a large berth's space
stands in that line. Where fewer than three are left, a shorter clear lane is enough.

## What moves

Every station has moving parts (`Bodies/Movers`, `movers` and `moversOf` in the ruleset), each a mesh about its
own pivot that `StationMotionSystem` turns, swings or runs along a rail:

- a wheel or a drum turns about its own axis, for gravity. Nothing that is not round about its axis turns so;
- what turns stands clear of the still hull: a family places its plant, dishes and guns off its rings' way
  (`body.plantUnder` keeps a hung plant below one);
- a sensor turns and dishes swing slowly;
- cranes swing over what they serve, and gantries run on rails.

- a building depot's racks fold up along its mast (`fold`), as a deployable mast's arms do, and its crates come and go
  in steps (`load`): "[The depot](construction.md#the-depot)".

A station's parts come to rest once it is dead.

## Detail and distance

Plates, windows and trenches are sized in metres. A station larger than 2 km in radius has coarser ones, by its size,
so a great yard costs about what a small works does.

`StationHull` builds the body twice from the same draw: in full, and as plain shape with its windows as lit runs. The
plain one is the far level, taken when the station is under 80 pixels in radius, and the collision shape.

## Mounts

A family places its guns in mirrored pairs, each on a plinth whose flat top the mounts' discovery can find. They
stand well apart, since discovery refuses a pair in a crowd, and where nothing of the hull
is over them. A pad is never less than 0.04 of the finished hull's radius (`body.pad`, in a family's own units), so on
a slender part it reaches farther than its plinth: keep that much between a gun and what turns past it. A pair that finds no place is left out (`skipUnfit`, `ArmamentRecipes.Station`), the others kept.

## Test and look

- `StationBodyTest`: every kind and family in every form is finite, the same twice, within its triangle
  bounds, has docks with a clear way in, rings that turn through nothing, and mounts its armament finds, and its
  seeds look farther apart than grown stations' do. A depot, unarmed, has its four docks and racks that fold up clear
  of each other.
- `LTHEORY_STATION_BODY=<Family>` builds every station as one family; `0` uses the older
  [grown stations](station-generators.md) instead.
- `Testbeds/StationGallery` lays one kind out over seeds and styles. The kind `Depot` stands there fuller from column to
  column, or unfolds (`LTHEORY_GALLERY_UNFOLD=1`).
