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
| Bastion | an industrial capital ship: slabs of armour over a dark inner hull, a heavy bow, waist and stern |
| Rampart | an ancient capital ship: stepped plates along a keel, open between them |
| Talon | a crystalline capital ship: long smooth blades that meet at a sharp or forked bow |
| Carapace | an organic capital ship: overlapping shells round a long body |

Corvettes, destroyers, cruisers, battleships and dreadnoughts share the last four families, each form mostly its own.
Their armour lies in a few large, calm masses with the machinery in the gaps between them, and small windows and
hangar mouths give their size away. A dreadnought also shows its reactors (`reactors` of its kind,
`CapitalParts.reactor`): armoured vessels with coils and a lit slit, in the room its family has for them: between a
Bastion's masses, in a Rampart's nave, round a Talon's core, in a Carapace's belly. Some Bastions have a hangar under
them: it slopes out of the hull past the mass it is on, runs up into it aft, and its raked mouth opens ahead into a
lit deck. It is a look: nothing flies in or out of it. Each class has proportions of its own (`shapes` of its kind),
so none is another one scaled:

- a **corvette** is short and lean and mostly drives, with fins or drive pods, few decks and no hangar;
- a **destroyer** is long and narrow, its many light turrets with a clear view to both sides, and has no hangar;
- a **cruiser** is broad, with a high command deck; a Bastion one always has a hangar.

Their turrets follow the hull (`ArmamentRecipes.Capital`): a place whose view the hull takes stays empty.
The capacitor they fire from grows with the ship and with its guns, a heavy pair's share the largest.

## The rules

`Config/Gen/Rulesets/Ships/ShipBodies` holds them, read by `RuleEvaluator`:

- `kinds`: each ship kind's length of detail in metres, its drives, whether it has a canopy or crew decks, how often
  it is each family, the chances of its `extras` (a halo, a hood, a spear, lamps, a dish), and `build`, what its
  family's settings are scaled by (a bomber is stockier than a fighter). A kind with `cargo` (the hauler) carries it
  in plain sight whatever its family: round a barge's spine, between a twin's hulls, down a lance's flanks. The kind
  and the form are part of the draw (`HullCommon.saltOf`), so no kind and no faction copies another's design of the
  same seed. `shapes` are a kind's own ranges for a family, over the family's and the form's, and `guns` how much
  larger against its hull its turrets' plinths are than a battleship's. `likes` weighs the families by form and
  `forms` lays a form's own ranges over a family's, which gives each faction an outline of its own;
- `likes`: how much more or less a form likes a family;
- `families`: each family's settings.

Drives sit on a thrust frame that runs into the hull, so a small one behind a broad stern is still held.

Its mounts stand in pairs mirrored about x = 0. The hull's box need not be: a dish or a halo's strut on one side
moves the box's middle, so its armament (`ArmamentRecipeDefs`) has the mounts' discovery mirror about x = 0 too.
A capital ship's family says where each role's guns go (`ShipShape.guns`), and each gun stands on a plinth of the
hull's own, sized by its role.

## Test and look

- `HullBodyTest`: every kind in every style, over seeds, is finite, the same twice, within its triangle
  bounds, has its drives and mounts, and its seeds differ in silhouette; every family builds in every form; every
  armed kind finds a mount for each of its sockets, as its armament does (a capital ship for three in four); every
  ship is as long as its kind's [size tier](ship-generators.md#sizes) says.
- `Testbeds/WarshipDuels` has each warship fight the next larger class, a corvette a pair of fighters and a destroyer
  five, and checks that both sides hit and the larger ship of a duel comes out ahead.
- `Testbeds/ShipTiers` lines the warships up before a shipyard, a fighter to a dreadnought, then flies the
  dreadnought and flies a fighter into it.
- `LTHEORY_SHIP_BODY=<Family>` builds every ship as one family.
- `Testbeds/ShipGenerators` with `LTHEORY_GALLERY_STYLES=1` shows every kind in every style;
  `Testbeds/HullCloseups` shoots each kind from near.
