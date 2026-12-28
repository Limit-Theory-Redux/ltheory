# Emblems

Every faction of the history has an emblem of its own. It is computed from the faction's seed and from
facts about it; there are no picture files and nothing is saved. The same history gives the same emblems,
on every platform and after loading. The code is in `Shared/Generation/Emblems`.

## From facts to a picture

1. **Facts** (`EmblemFacts`): what the history knows of a faction when it rises. Its seed, its people, its kind of
   state, the star and how livable its first system is, what it lives from, the colour the maps give it,
   and whom it came out of. They stay as they are, so the emblem does too; only a very old realm gains
   lines in its rim.
2. **Recipe** (`EmblemRecipe`): numbers drawn from the rules (`Rulesets.Factions.Emblems`) with
   `RuleEvaluator`. Every rule draws from a stream of its own (the seed and the rule's name), so a new rule
   leaves what the others give.
3. **Layers** (`EmblemLayers`): the recipe as shapes in colours. A shape is a function that gives a point's
   distance from its edge (`EmblemShapes`), so it is sharp at every size. The signs are built from such
   shapes (`SkySigns`, `RuleSigns`, `WorldSigns`): each is a way of building with its numbers left open,
   never a finished symbol.
4. **Pixels** (`EmblemRaster`): one picture each for large, small and tiny. Small ones have heavier lines and
   fewer parts.

| Part | Comes from |
|---|---|
| Outline | the kind of state |
| Sign | the star, the home world, how they rule, or what they live from |
| Number of parts, their ends, weight of lines | the people; realms of one people share it |
| Second shape (ring of pieces, ground, wreath) | what they live from |
| Colour | the faction's colour on the maps |
| Rim | age |

## Who came out of whom

A realm that broke away can keep the sign of its parent, cut in two, in colours and an outline of its own. One
that stayed loyal can keep it whole, in a border of its own colour. How often is a rule (`keeps`); a sign is
handed down once. A sworn realm shows its liege's sign in a band across the top while it is sworn. Pirates
have torn plates with a sign painted over.

## What must not be

`EmblemRecipe.forbidden` refuses a draw that would read as a symbol of the real world, or whose sign does not
stand out from its field. `EmblemRecipe.unlike` compares two emblems by their colours and by how far their
signs cover each other. Factions get their emblems in the order they were founded, each unlike all before
it; one that is refused is drawn again with the next number.

## On the screen

`UI/Emblems` draws one: `Emblems.draw(model, graph, id, x, y, size)`. A worker (`EmblemWorker`) keeps the
recipes and makes the pictures, which share a few textures. Until a picture has come `draw` draws nothing and
returns false, and the faction's colour stands alone as it always does beside it. The page Realms
(`diplomacy.md`) and the map mode Realms (`map.md`) show them.

`States/App/Tests/Factions/EmblemTest` checks the rules above on a history and shows its emblems.

## Adding a sign

Write a function in one of the three sign files, `function Signs.name(m, hand)`, that returns a shape within a
circle of about 0.95. Give its numbers' ranges in `Rulesets/Factions/EmblemSigns` under the same name, and name it
in `StandardEmblems` (`sign`) where it can be drawn. Signs avoid people, animals and tools.
