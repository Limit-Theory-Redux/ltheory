# Signal sites: what is there at a signal

A signal (`doc/script/discovery.md`) tells of something: ruins, a station's wreckage, a battle
fought long ago, a hidden cache. The `Sites` module (`script/Modules/Sites`) puts that there: wrecks
in the hull styles of the factions that lost them, a station broken up, canisters, to fly to,
look at and salvage.

## A site's spec

A signal with a site carries its spec (`Signal.site`, saved with the signal; optional): its `age` in
years, the `amount` lost, and its `sides`, each a faction's `name` and the hull `style`
(`HullStyleDefs`) its live faction kind builds in. `SignalSystem` writes it from the history when it
places a remnant or a founding site; a signal without one (a cache, an older save's) gets the
defaults of its kind. `SiteSystem:specOf` fills the rest in: a seed from the site's key (the same
layout on every visit), its spread (`sizeM`) by kind, the ship kinds each side lost. A den's signal names only
who broke it: `specOf` puts the pirates before them, in the marauders' style.

The site of a battle the history remembers ([Discovery](discovery.md), *Battle sites of the past*) also has
the signal's `legend` and how many ships each side lost (its sides' `amount`), so its wrecks are shared
between the sides as the history has it. Each ship lost there keeps a log
(`WreckLogComponent.history`) with its captain's last entry, read by flying up to it. It is made from the
legend each time the site is, so nothing more of it is saved. The wreck is another entity each time: the entry's
own number (`history.key`) tells whether it was read before.

## Generators

`SiteGenerators` turns a spec into a list of pieces, from its seed alone, one generator per kind of
signal (registered with `SiteGenerators.register`; a kind without one has no site):

| Kind | Pieces |
| --- | --- |
| `battlefield` | Both sides' losses, each side's line a third of the way out: fighters, bombers and a frigate, whole hulks and hulls broken up. The more was lost the more there are; the older, the fewer left and the more of them broken and drifted. |
| `wreckage` | A station of the first side broken up and scattered, most of it gone, with one to three of its ships and one or two of its enemy's. |
| `ruins`, `cradle` | A station left behind: its pieces barely drifted apart, its lights out and its hull weathered, some pieces gone; a hauler or two. |
| `haven` | A pirates' den that was broken: their station (`Den`) torn open but still seen to be one, its small pieces adrift, one to four of their fighters round it and at times a ship of who broke it. The more the history says was there, the more fighters. |
| `capital` | A capital lost in a war: its colony, left as ruins are, with haulers. |
| `fleet` | What was left of a fleet: one side's ships in a long column, most of them whole. |
| `cache` | Sealed canisters round a gutted hauler. The site's spec may say how its hull was left (`hull`): a game's first find is a larger one that still shows what it was. |

A piece is a ship's whole hull (`hulk`), a ship's hull broken up (`broken`), a station's hull broken
up (`station`) or a `canister`; each has its style, its hull's seed, its place and turn from the
site's middle, what share of its pieces is left, how far they drifted, and its cargo, in a set order.

### What a site holds: the site ruleset

The generators lay a site out; what it holds comes from the site ruleset
(`Config/Gen/Rulesets/Sites/StandardSites.lua`, `Rulesets.Sites.Standard`). Its rules are drawn by
`RuleEvaluator` with the site's own RNG, so the same site holds the same on every visit.

- **Context.** The rules read the site's spec: its `age`, the `amount` lost and its `sizeM`
  (`Condition.Context`). A broken station's rules also read its `station` kind.
- **Per kind** (`kinds`):
  - a battlefield's `losses` (more for a bigger loss), the share `left` (less the older it is), the
    site's own side's share and the chance a ship is `broken`;
  - wreckage's, a den's and ruins' `station` kind and the share of it `left`, the ships or haulers left round it;
  - a den's `spread`, how far its pieces drifted, and the share of them that came `loose` and drifted further;
  - a cache's `canisters` and how many kinds of goods the first holds. `cradle` takes the ruins' rules.
- **Shared:**
  - the `goods` a hold or a cache may have, by weight;
  - the chance a lost ship's hold was kept (`holdKept`, smaller the older the site is);
  - a broken station's radius by its kind (`stationRadiusM`).
- **Layout stays in the generators:** where each piece is, how it is turned, and how far a broken
  hull's pieces drift with the years.

## Making and taking down

`SiteSystem` checks once a second how far the camera is from each site of the live system's signals.
Within `enterM` (40 km) of its spread the site is made, over frames in a `FrameScheduler` task (no
frame is held up: the hull builds and `HullCutter` yield at checkpoints):

- a hulk is a wreck (`WreckSystem:wreck`, `found`: its cargo as the site has it, no parts rolled,
  lost as long ago as the site is old, so cold);
- a broken hull is a wreck with a debris field: the hull is built (`ShipGenerator:hull`;
  `StationGenerator:hull` for a station, with no lights and fully weathered), broken up
  (`DebrisFieldSystem:breakUp`) at its place, its break set as long ago as the site is old and its
  pieces' drift scaled (a ruin's barely move or turn). It shows the share of its pieces its scrap left;
- a canister is a lasting one (`CanisterSystem:place`), taken by flying to it.

Each is marked `SitePiece` (its site and index), which keeps it out of saves: the site is made again
from its spec. Past `leaveM` (60 km) the pieces are taken down. While the site is made, its record
is kept up to date each check: for each piece, its scrap and each cargo slot's units left; a wreck
salvaged empty or broken (`WreckGone`, "emptied" or "broken") is gone for good. A site made again
skips the gone pieces and fills the others from the record, so the player finds it as they left it.

The record of a lasting signal's site is in the atlas (`Atlas:siteOf(system, place)`), saved in the
discovery section's atlas as each system's optional `sites`: a save from before them has none, and
its sites are made whole. A transient signal's site keeps its record while the signal lasts.

Far from every site, a check costs a distance per signal with a site.

## Tests

- `Discovery/SiteTest`: a signal of each kind put far apart in a game with discovery on; at each, the
  site is made with the pieces its kind has and no frame's site work over its bound; a wreck salvaged
  empty and a canister partly taken stay so when the ship leaves (taken down) and comes back (made
  again where they were); the records load the same from the atlas's data; far from every site a
  check costs only its distances. `LTHEORY_SITE_SHOTS=<dir>` saves a screenshot of each site.
