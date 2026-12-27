# News: how the galaxy's stories are written

What happens in the galaxy is told the way a newspaper tells it: a headline, a first sentence with the whole
story in it, then details, a quote, what came before, and how things stand. No text is stored and no language model
is used. A small program chooses what to say from the facts and puts sentences together that people wrote.

Code: `script/Shared/News`. It reads a `CivModel` ([history](history.md)) and plain tables, never entities, so it
runs without a game.

| File | What it does |
|---|---|
| `Past.lua` | an index of the history: whose event is which, wars with their ends, who held what |
| `Sheets.lua` | an event into a sheet of facts |
| `Desks.lua`, `Desks/` | what each kind of event is told with: angles, headlines, sentences |
| `Clauses.lua` | sentences several desks share: losses, sizes, earlier wars, quotes |
| `Quotes.lua` | what people say, by the moment and their character |
| `Phrases.lua` | words that lean to one side |
| `Writer.lua` | a sheet into an article |
| `Documentary.lua`, `Documentary/` | the longer pieces about the past |
| `Words.lua` | numbers, years, lists and names |

## What a story is made of

`Sheets.event` turns a history event into a `NewsSheet`: the realms (`A` acts, `B` it happens to), the people, the
place, the war with its losses so far, the wars before it, and the other events of the same story. `Sheets.live`
does the same for something of the running game that has no entry in the history. Everything later reads the sheet
alone, so an article still tells what was true on its day when the galaxy has moved on.

`Past.index` is kept with the model and only grows with its events. Looking up a place, a realm or a war costs
what that one has, not what the galaxy has.

A story tells what was known on its day. What happened later in the same war is left out of the sheet, so a declaration
of war has no losses and no conquests yet: those are stories of their own.

## The text program

`Writer.write(sheet, paper, memory, saved)`:

1. **The angle.** A desk lists its angles with a condition and a worth: "the fourth war in a century", "over food",
   "the leader was killed". Of those that are true the best one is taken; one told lately is worth a little less.
2. **Headline and first sentence** come from the angle. A headline that is too long is not used.
3. **The parts** (`details`, `quote`, `background`, `other`, `next`) are clauses. Two short ones about the same realm
   become one sentence, and a realm that opened the sentence before is "It".
4. **Names** are full once and short after. Two Syndicates, or two people of one family, keep their own names.

A wording is chosen by when it was last used (`memory`, shared by all articles), the one longest ago first. The
choices are kept as numbers (`picks`), so a saved article is its sheet and its picks and reads the same again.

A sentence stands only when its fact does. What the history does not know is not guessed: a shortage without a known
cause says so.

To add a wording, add a line to its list. To add a kind of event, add a desk and, for the running game, a sheet.

## Whose paper it is

A paper belongs to a realm or to nobody (`NewsPaper.realm`). A realm's paper tells the same facts with its own words
(`Phrases`: "wins", "seizes" or "takes"), puts the enemy's losses first and quotes its own side only.

## Quotes

A leader or an admiral speaks by their first trait and the moment: an attack, a defence, a victory, a loss, a treaty.
A line claims a mood and nothing else, because the game knows no more. The dead don't speak. Each
voice has a paragraph of its own.

## News from the running game

`Desks/Live.lua` tells battles, strikes, lost stations, shortages, convoys, robberies, new stations and the player's
deeds. Battles, lost stations and deeds are history entries (`LiveEntries`); the rest come from `WorldEvents`.

## Documentaries

`Documentary.write(model, subject, upTo, turn)` tells a longer piece in chapters: a feud of two realms, a realm that is
gone, a life, or a place. `Documentary/Find.lua` looks for subjects and scores them, `Documentary/<Kind>.lua` tells one
kind, and `Documentary/Wordings/<Kind>.lua` holds its sentences. A wording may stand on a fact
(`{ when = "fact", ... }`).

The text comes from the history up to event `upTo` and from `turn`, how many of its kind were told before; the same
three give the same words, so only they are saved. The last chapter alone reads the galaxy as it is today.

`Documentary.next` takes the best subject not told yet and counts a kind or an arc told lately for less. The search
goes through the whole history, so it calls `pause` between subjects, and whoever runs it can spread it over frames.

## Tests

`News/NewsTextTest` runs a history of its own and writes its events for three papers each. It looks for gaps and
broken grammar, for names and years that are not in the facts, and for texts that change when written again. Documentaries of all four kinds go through
the same checks.
