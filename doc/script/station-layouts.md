# Station layouts: stations in modules

A modular station is laid out before any of it is built: its topology first, as a graph, then its geometry. The
layout (`StationLayout`) is plain data, and a builder makes a hull from it. So a station can be long, L-shaped, a
cross, a wheel or a yard by what it does, and every module it shows is one it runs.

It is opt-in: `LTHEORY_STATION_LAYOUT=1` lays every station out in modules, in a family of its own, and
`LTHEORY_STATION_LAYOUT=<family>` lays every one out in that family. Without it stations are grown from grammars
([Station generators](station-generators.md)). The blocks are stand-ins: plain shapes of the right size, to judge the
silhouettes by before the modules' parts are designed.

## Stages

Each stage draws on its own random stream, so a change to one does not move what the others draw.

1. **Program.** The station's production modules (`StationEconomyDefs`, by `HullStyleDefs.stationEconomyParams`)
   become typed blocks, a module of size n as n of them. What they need is added: crew quarters, and radiators for the
   heat they give off.
2. **Topology.** A shape family is drawn by the kind's weights, each leaned on by the style. The family's spines are
   drawn as a tree: which way each goes, how long, what it carries (bays, power, or a bare spoke) and what stands at
   its tip (a dock, a hall, a second core, a ring or a cap).
3. **Skeleton.** The tree is set in space and scaled to the station's radius. Docks keep their size in metres, as the
   ships do, and each has a lane kept clear. When spines or lanes cross, the skeleton is drawn again.
4. **Assignment.** Every block gets a place along a spine that touches nothing and stands in no lane, the largest first.
   Stores fill the bays up to the family's share, and the rest stay open for growth. Then the blocks are moved about
   for a fixed number of steps (Metropolis search): a move that scores better is kept, a worse one only by chance, less
   and less as the search cools. The best placement seen is the one built.

When the blocks do not fit, they shrink a step and are placed again. Stores are left out before a module is: what a
station runs always has a place.

## What a placement pays for

| Score | Pays for |
|---|---|
| `access` | the way from a block to the nearest dock |
| `flow` | work out of the order of its recipe between the intake dock and the shipping dock |
| `support` | heavy blocks far out along the spines |
| `hazard` | crew near a reactor or a smelter |
| `heat`, `crew` | hot work far from the radiators, crew far from the core |
| `silhouette`, `empty` | blocks off the main spines, a main spine left empty |
| `balance` | the centre of mass off the core, by the family's and the style's taste for symmetry |

Overlaps and blocked lanes are never scored: such a place is not taken at all.

## The ruleset

`Config/Gen/Rulesets/Stations/StationLayouts.lua` holds all of it: the block of each production module type, the
support blocks, the families, the kinds' weights, the styles' changes, the frame's sizes, the search and the scores.
Lengths there are shares of the station's radius.

- **A new module type** needs an entry in `modules`: its `shape`, its half sizes, and its tags.
- **A new family** is an entry in `families` with its spines, and a weight in the `kinds` that may take it.
- **A new shape** is a function in `StationBlocks` that fills the box it is given.

A `flat` block, such as a radiator, lies in the system's plane on every spine, so it is edge-on to the star.

## Tests

`Gen/StationLayoutTest` lays out every kind in every form over several seeds and checks each layout from its boxes
rather than from the planner's word: the same twice, everything the station runs placed, nothing touching, lanes clear,
every node joined to the core. It then builds every family in every form and checks the hull: no vertex in a lane and a
port for each dock. `Testbeds/StationGallery` shows one kind in every style, for the eye.
