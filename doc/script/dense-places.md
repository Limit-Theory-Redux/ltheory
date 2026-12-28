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
  Missions mark that field at the ore rock nearest the mine (`OreField.mark`): from the mine itself a pulse
  reaches none.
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

## Flying in one

- **No travel drive.** `DenseFieldLayout.driveOff` gives the spheres a field's drives are off in, a ring of them
  about its flat shape, so a ship above it is out sooner than one flying across. `GravityWellSystem` reads them with
  the stations: a drive in one stops and doesn't charge, one that flies toward it is slowed onto its edge, and the
  HUD says "ROCKS AHEAD". It holds for every ship.
- **Rocks hurt.** The big rocks near the player are bodies; one the player's ship meets at more than 80 m/s hurts it
  by its speed, to the shield first, as [rubble](asteroid-debris.md) does. Slower, it only pushes.
- **Debris and rubble.** The field's knots are rubble pockets (`AsteroidPockets`), and its big rocks have debris
  round them like a belt's.
- **The lane is free of all of it.** Neither rocks, rubble nor debris lie in it. What was swept out lies along its
  edge (`Config.render.asteroidDebris.lane`), so it reads as a clear way through the dust without any lamp.
- **The map** shows a dense field with its name, its extent as a dashed ring, and its lane's width. One with a lane
  is charted, any other shows once the player's ship is near. The autopilot flies to the lane's mouth, outside the
  field, where the drive still runs.

AI ships feel no rubble, and only near the player are the field's rocks solid for them.

## Games and saves

`GenConfig.spaceVersion` is the version a system is laid out by. A new game takes the config's; it is saved with
the game's other generation settings (`GameState.gen`). A save without one has 0, and all its systems, also those
not seen yet, are laid out as they were.

A dense field is saved as its spec (`spawner.denseFields`) and laid out again from it. An ore field's spec holds
its `keepOut` and `lane`.

## Tests

`Economy/DensePlacesTest` checks the plans of 200 seeds, the places in a stand-in scene, a field's rocks, where
drives stop, and that its lane is free of rubble.
