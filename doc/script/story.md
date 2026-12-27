# Your story: what the player did, and its film

The page *Your story* of the game menu's Universe tab tells what the player did and what happened to them, a chapter
for each life, and plays it as a film on the galaxy's map. A game without a history has none.

| Part | File |
| --- | --- |
| Limits, kinds, the film's times | `Shared/Definitions/StoryDefs.lua` |
| The entries and the lives | `Shared/Story/StoryList.lua` |
| Their words | `Shared/Story/StoryWords.lua` |
| The recording of the map | `Shared/Story/PlayRecorder.lua` |
| The film | `Shared/Story/StoryFilm.lua` |
| What the running game puts in | `Modules/Player/Managers/PlayerStory.lua`, `Modules/Player/Systems/PlayerStorySystem.lua` |
| The page and the film's drawing | `Modules/Map/Screens/StoryPage.lua`, `Modules/Map/Screens/Story/StoryFilmView.lua` |

Everything under `Shared/Story` is plain data code and runs without a game. Time is the time played, in seconds.

## The entries

An entry holds facts, no text: its kind, when, in which life, where, and what the words need. `PlayerStory` hears of
most of them (`WorldEvents`); the first ship of each kind, the realm served, the rank and the player's own faction are
looked at every `LookS` seconds and compared with the last look.

- **Kept for good** (`big`): the first of everything, stations founded and lost, ships and captains lost, ships
  captured, ranks, finds, deaths, and fights with `BigFight` ships lost or more.
- **Joined**: the rest, when kind, place and what it was are the same (`join`): raiders shot down at one place are one
  entry with a number, and so are jobs of a kind, and small fights within a day of play (`joinS`). The entry moves to
  the time of the latest one.
- **The limit**: beyond `Entries` the oldest small ones go into a later one of the same life, kind and realm, and those
  without one are dropped. A big one always stays.

A save from before the story begins it on the day it is loaded, with one line that says so; nothing earlier is made up. A captain's death is told
with the ship they went down with.

## The recording

`PlayRecorder` compares the history's map with the last look: who holds each system, its stations, the wars, and the
system the player is in. It keeps only what changed, each time with the value from **before**. The map of any moment is
today's with the later changes taken back, so no picture of the whole map is ever kept, and a quiet hour costs nothing.
Beyond `Changes` the oldest changes of stations go first, then the oldest of any kind: the film then begins later.

While the history works out a year, spread over frames, the map is not looked at.

## The film

`StoryFilm` takes every change back and plays them again. Each entry is a step, and so is what changed at one look.
Quiet time between two steps is skipped. A step takes about `Film.step` seconds, more for an entry and less for new
stations; the whole takes `Film.least` to `Film.most` seconds, and when there are more steps than have time for
`Film.leastStep` each, neighbours are put together. Nothing is left out.

The picture shows the part of the galaxy the story is about, each system in its holder's colour, wars in red, the way
the player went and the latest entries by name. Systems the player doesn't know stay grey, without holder, links or
size.

## The words

`StoryWords.of` gives the headline, the line under it and the short name on the map. It says what happened, in the
second person, and never what the player thought or felt.

## The page

Left the map, turned to the entry picked, with the latest big entries of other places named; under it the film's button
and how far it is. Right the chapters, the latest first, each folded away by a click. While a save loads, its last three
entries stand under the bar (`PlayerStory:lines`, kept in the save's info).

## Saving

The optional save part `player.story`: the lives, the entries, what happened once already, the changes of the map, and
whom the player served at the last look.

## Tests

- `News/StoryTest`: the recording leads back to the map it began with, the film ends on today's, joining and the limit,
  the words of every kind, saving. Without a game.
- `News/UniverseTabTest`, part `story`: the page at three window sizes.
