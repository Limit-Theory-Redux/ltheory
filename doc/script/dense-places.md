# Dense places: mines and dens in rocks, and a broken moon

Stations and ore fields stand in rocks, and a settled system has a place full of them near a station.
What a system has comes from its planned economy ([spawning](spawning.md)); the rules are
`Config/Gen/Rulesets/Shared/DensePlaces.lua`, and how the rocks are drawn is `Config.gen.denseFields`
(`Config/Gen/RockFieldConfig.lua`).

## What sits in a rock

`DensePlaces.plan` (`Modules/Spawning/Managers`) reads the plan and changes nothing of it. It draws from a
seed of its own, made from the first ore field's, so the same plan gives the same rocks on every visit.

- **The mine.** The system's first refinery (its first outpost without one) is built as a `miningOutpost`
  ([asteroid bases](asteroid-bases.md)) and runs as the station kind it is. The ore field its modules are fed
  from lies round it, clear of the base's traffic.
- **The den.** The first realm's den, else the marauders', is built as a `den`.
- **Loose rocks.** Some forty to fifty rocks of 30 to 500 m that yield nothing lie round each ore field and
  round the den.

At most one mine and one den are in rocks; every other station stands in the open.

## The dense places

Up to three in a system: nearly every system a realm holds has one, a wild one less often.

- The first lies 1,000 to 3,000 km from the station most ships pass (the first by the innermost planet that
  has one), further out from the planet than the station. The mine is in its middle, by that planet, with its
  ore field round it. A lane 1.5 km wide leads from the mine toward the station, free of rocks.
- The others lie by a planet, with neither station nor ore.
- Each keeps 300 km and more off planets, moons and stations; one that finds no room is left out, and the mine
  then stands where it was planned.

`DenseScene` works out where they are in the scene and hands `SpawnerSystem` the specs of the fields.

## A dense field

`DenseFieldLayout.build` lays a field out from its spec (`DenseFieldSpec`), plain data: some 5,500 rocks of more
than 24 m, about 80 km across and 20 km thick. Some twenty are hills of 0.6 to 1.7 km; nearly half of the rest
crowd in four to six knots 8 km across, a quarter is strung in veins from knot to knot, and the others thin out
toward the edge. No rock touches another or lies in the spec's free spheres (the mine's clearance, each ore
rock's room) or its lane.

`DenseFields.create` makes it an entity (`DenseFieldComponent`) at its own place. Its rocks are an
`AsteroidBeltData` of no width, so all that works on a belt's rocks works on them:

- **Drawn** as a belt is ([asteroids](asteroids.md)): one instanced draw per variant and level of detail, culled
  in boxes of a grid rather than sectors of an orbit. A rock less than a quarter of a pixel on screen is left
  out, and levels cross-fade, so the field comes up gradually as a ship nears it.
- **Made entities** near the player, a hundred at most at once, the nearest first. Among more rocks than one look
  makes, the next look comes sooner (`spawnInterval`).
- **Dust** left along the moon's orbit is a cloud of the `trail` kind ([nebula clouds](nebula-clouds.md)), some
  4,000 km long, lit by the star. It is what is seen of the place from the station.

The rocks yield nothing. The field gives off no light of its own.

## Games and saves

`GenConfig.spaceVersion` is the version a system is laid out by. A new game takes the config's; it is saved with
the game's other generation settings (`GameState.gen`). A save without one has 0, and all its systems, also those
not seen yet, are laid out as they were.

A dense field is saved as its spec (`spawner.denseFields`) and laid out again from it. An ore field's spec holds
its `keepOut` and `lane`.

## Tests

`Economy/DensePlacesTest` checks the plans of 200 seeds, the places in a stand-in scene, and a field's rocks.
