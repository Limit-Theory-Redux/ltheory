# Ships as one body

A ship is one continuous body in its faction's [language](hull-skin.md). `ShipBodies` builds it, nose at
z = −1, mirrored in x; `ShipHull` finishes it with its exhausts, mount sockets and far level. Big working
ships have their own generator ([Big ships](ship-generators.md#big-ships-the-freighter-generator)), on the same surface.

## Families

| Family | Form |
|---|---|
| Dart | a slender fuselage between swept wings, its nose long |
| Twin | two long hulls joined by one wing, over it, under it or level, a cabin between or before them |
| Manta | one wing for a hull, its body swelling out of its middle, with booms or drives out on it |
| Lance | a long wedge under terraced decks, its drives in one broad stern |
| Barge | a cab of one of five shapes, a spine and its cargo held along or under it, the drives behind a shield |
| Claw | a deep hull with arms reaching forward round what it takes hold of |
| Blades | long blades set round one axis, a drive at the root of each |
| Pod | a round core with little more than its drives and its arms |

## The rules

`Config/Gen/Rulesets/Ships/ShipBodies` holds them, read by `RuleEvaluator`:

- `kinds`: each ship kind's length of detail in metres, its drives, whether it has a canopy or crew decks,
  how often it is each family, the chances of its `extras` (a halo, a hood, a spear, lamps, a dish), and `build`,
  what its family's settings are scaled by (a bomber is stockier than a fighter). A kind with `cargo` (the
  hauler) carries it in plain sight whatever its family: round a barge's spine, between a twin's hulls, down a
  lance's flanks. The kind and the form are part of the draw (`HullCommon.saltOf`), so no kind and no faction copies
  another's design of the same seed. `likes` weighs the families by form and `forms` lays a form's own ranges over
  a family's, which gives each faction an outline of its own;
- `likes`: how much more or less a form likes a family;
- `families`: each family's settings.

Drives sit on a thrust frame that runs into the hull, so a small one behind a broad stern is still held.

Its mounts stand in pairs mirrored about x = 0. The hull's box need not be: a dish or a halo's strut on one side
moves the box's middle, so its armament (`ArmamentRecipeDefs`) has the mounts' discovery mirror about x = 0 too.

## Test and look

- `HullBodyTest`: every kind in every style, over seeds, is finite, the same twice, within its triangle
  bounds, has its drives and mounts, and its seeds differ in silhouette; every family builds in every form; every
  armed kind finds a mount for each of its sockets, as its armament does.
- `LTHEORY_SHIP_BODY=<Family>` builds every ship as one family.
- `Testbeds/ShipGenerators` with `LTHEORY_GALLERY_STYLES=1` shows every kind in every style;
  `Testbeds/HullCloseups` shoots each kind from near.
