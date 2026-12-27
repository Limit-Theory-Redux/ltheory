# Hull surfaces: one body, one language per faction

Stations, ships, gates, big ships, turrets and asteroid bases are built as single bodies whose detail
belongs to them, not as boxes laid on a hull. Three things do it:

- **A dominant form.** Each hull is one *family* of shape (a wedge, a crescent, a ring), chosen and
  varied by its seed: [stations](station-bodies.md), [ships](ship-bodies.md), [gates](gate-bodies.md).
- **A modelled surface** (`HullSkin`): the form is a cross-section swept along a path, and each of its
  faces is divided into rows along it.
- **A language** (`Config/Gen/Rulesets/Hulls/HullLanguages`): how a faction's style makes each row.

## The surface

`HullSkin` sweeps sections (`sweep`), turns them about an axis (`turn`), carries them along a beam
(`beam`) or a body along z (`drum`). A face is a list of rows, each a share of its width and a kind:

| Kind | What it is |
|---|---|
| `plate` | plates of mixed length with gaps between them, a few with hatches |
| `step` | armour stepped up off the plating in long runs, plated itself |
| `windows`, `slits`, `pores` | decks lit in runs, tall slits, glowing pores |
| `trench` | a sunk channel of pipes, housings and frames |
| `glass` | glazing between frames, lit behind |
| `fins`, `ribs` | radiators, frames across a sunk band |
| `doors` | great cargo doors in groups, plating between them |
| `bays` | hangar mouths between piers along a flank, dark behind their frames, a few lit from within |
| `terrace`, `scales` | set-back slabs, overlapping scales |
| `line` | a light line in a groove |
| `plain` | the bare face |

Detail is sized in metres and the form in the hull's own units (`metre` of them to a metre), so a small
hull and a large one carry detail of one size. The detail is geometry: its faces are tagged
`HullBuilder.Fitted`, and the hull shader draws no plates of its own over them and no metal texture (its small
riveted plates would lie over the modelled ones as a maze), only their tone, sheen, fine seams and lights.

Many copies of one thing need less detail on each: `HullSkin:larger` builds them with larger plates, as
thin as before (a tanker's dozens of tanks).

## The languages

A builder says what a surface is; the language says how the form makes it. So a faction's stations,
ships and gates belong together, and a new form is one entry in `HullLanguages`.

| Form | Factions | Reads as |
|---|---|---|
| industrial | Trading Guild, independents | bolted together to work: chamfered boxes, short mixed plates, frames |
| crystalline | Marauders | cut and polished: ridges, long plates, light lines, glass |
| organic | Tribal Union | grown: round, scaled, ribbed, pores that glow |
| ancient | Empire | raised to last: square, terraced, broad slabs, tall slits of light |

`finish` (0 rough, 1 elegant) sets how mixed the plates are and how much clutter stands on them. The same
entry shapes the frames of its holograms (`guide`, see [Docking](docking.md)).

## Levels of detail

A hull is built twice: whole, and its shape alone (`skin.plainOnly`), with the same draws, so the two line
up. The shape is the far level and the collision shape. Its plates are drawn by the shader, as broad as the
modelled ones, and a band of windows is its lit runs, each one strip as bright as its panes are together. `lodPx` says at what radius on screen, in pixels,
the far level takes over (`RenderComponent:setLods`): where the seams are under a pixel. A big ship has a
third level, its envelope, which it collides as.
