# Big sights

About one star system in eight has a comet: something large to see from across the system and to fly to. It is
extra. Nothing else in the system is moved, changed or left out for it, and a system without one does no work for
it in a frame.

## Which system, and where

`SightPlan.of(seed, star, orbits)` (`Modules/Sights/Managers`) works it out from the system's seed, the star's
place and the planets' orbits, by the rules in `Config/Gen/Rulesets/Shared/BigSights.lua` (`RuleEvaluator`). It
draws from seeds of its own, so the same galaxy has the same sights on every visit, and a game saved before there
were any has them too.

- `kind` picks one, or `none`: a system never has two. Every kind takes its share from `none`, the last of the list,
  so a new kind put in before it changes no system that has a sight already.
- **The comet** stands still in the widest gap between two planets' orbits (`farthestAU` at most from the star),
  15 to 25 degrees over or under the plane of the orbits. Its tails point away from the star, so they lead away from
  the planets, stations and lanes too.

`SightSystem:enter` makes it once the system's world has its save keys (`SaveGame.markGenerated`), in a game with a
galaxy. `SightSystem:clear` takes it away with the system.

## The comet

**The core** is one rock of the asteroid generator's ([asteroids](asteroids.md)), 4 to 6 km across, on a finer grid
than a belt's and with four levels of detail (`CometMaker`). Its ground is a comet's: broken blocks, little dust, and
veins of bright ice. It is solid, turns slowly and holds one ordinary ore, which a mining laser gets out as from any
rock; none grows back. The job board doesn't offer it to miners.

**The rest** is light the star throws on dust and gas (`CometRenderer`); no lamp is added.

| Part | Shader | How |
| --- | --- | --- |
| Coma, dust tail, gas tail | `light/comet_tails` | Worked out along the view ray, not marched: one pass over the lit picture |
| Jets, threads and the core's shadow | `light/comet_jets` | Marched at a share of the resolution, only within 1,500 core radii |

- The dust tail is a sheet in the comet's orbital plane after Finson and Probstein: a grain let go a time `tau` ago,
  which light pushes with `beta`, lies at `beta tau^2` along the tail and `k beta tau^3` across it. Outbursts and
  streaks are noise in `tau` and `beta`, so they lie as real ones do. The sheet has a thickness, so there is no
  edge where a ship flies through it.
- The gas tail runs straight away from the star in rays that wave a little.
- From close by, the eye looks through the tails and they fill the view, so they show less the nearer it is. In the
  head the jets take over.
- Dust hides the stars behind it by how thick it is, and shades itself.

A comet out of view draws nothing. The jets' resolution and steps follow the Volumetric Quality setting.

## Finding it

It is a thing to discover ([discovery](discovery.md)) of the kind `sight`: detected on arrival however far it is,
located by pointing the ship at it or by a scan, surveyed close by. No price or reward goes with it. Then

- the map shows it with its name, its core's width, its tails' length and that no drive runs by it;
- the HUD marks it among the places in view;
- Finds (the Universe tab) has a row "Sights".

A system the player left keeps it on the map as they last saw it.

## Flying there

Travel drives stop 60 km from the core and don't charge there, as in a dense field ([dense places](dense-places.md));
`SightComponent:getDriveOff` gives `GravityWellSystem` the place. It holds for every ship.

## Saves

The core is made again with the system and never saved whole. What is saved is laid over it by its key
(`sight:comet`): the ore that is left.
