# News: how the galaxy's stories are written

What happens in the galaxy is told the way a newspaper tells it: a headline, a first sentence with the whole
story in it, then details, a quote, what came before, and how things stand. No text is stored and no language model
is used. A small program chooses what to say from the facts and puts sentences together that people wrote.

Code: `script/Shared/News`. It reads a `CivModel` ([history](history.md)) and plain tables, never entities, so it
runs without a game. `script/Modules/News` feeds it from the running game (`NewsSystem`, `NewsFacts`), holds what the
player heard (`NewsDesk`) and saves it. The numbers are in `script/Shared/Definitions/NewsDefs.lua`.

| File | What it does |
|---|---|
| `Past.lua` | an index of the history: whose event is which, wars with their ends, who held what |
| `Sheets.lua` | an event into a sheet of facts |
| `Desks.lua`, `Desks/` | what each kind of event is told with: angles, headlines, sentences |
| `Causes.lua` | why an event happened, as facts and as a sentence |
| `Clauses.lua` | sentences several desks share: losses, sizes, earlier wars, quotes |
| `Quotes.lua` | what people say, by the moment and their character |
| `Phrases.lua` | words that lean to one side |
| `Writer.lua` | a sheet into an article |
| `Documentary.lua`, `Documentary/` | the longer pieces about the past |
| `Words.lua` | numbers, years, lists and names |
| `PastNews.lua` | what the history wrote since the last look, as stories |
| `NewsList.lua` | the stories: ranked, told, kept, let go |
| `Archive.lua` | which documentaries came, and when the next one may |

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
   A realm's paper keeps one title ("The Varn Courier", `NameCulture.paperOf`).

A wording is chosen by when it was last used (`memory`, shared by all articles), the one longest ago first. The
choices are kept as numbers (`picks`), so a saved article is its sheet and its picks and reads the same again.

A sentence stands only when its fact does. What the history does not know is not guessed: a shortage without a known
cause says so.

To add a wording, add a line to its list. To add a kind of event, add a desk and, for the running game, a sheet.

## Why it happened

A sheet has the reason the history wrote down for its event (`cause`, from [`CivEvent.why`](history.md#every-event-says-why)).
`Causes.lua` has one sentence for each, and the writer puts it first among the details, unless the angle tells it already.

## Whose paper it is

A paper belongs to a realm or to nobody (`NewsPaper.realm`). A realm's paper tells the same facts with its own words
(`Phrases`: "wins", "seizes" or "takes"), puts the enemy's losses first and quotes its own side only.

## Quotes

A leader or an admiral speaks by their first trait and the moment: an attack, a defence, a victory, a loss, a treaty.
A line claims a mood and nothing else, because the game knows no more. The dead don't speak. Each
voice has a paragraph of its own.

## From the history

Every `LookS` seconds of play `PastNews.collect` reads the entries the history wrote since the last look, and those of
this year that grew (`CivEvent.grew`: a fight that goes on is one entry). Events of one war are one story, and so are
an event and what it led to, or who leads a realm. How a war began is told first; of the rest the one
worth most (`NewsDefs.worthOf`) is told, as the next chapter, and the others are in its sheet. Only what happened within `Reach` jumps of the player, or is about them, becomes a story. The past
from before the game began is no news.

## From the running game

What the history doesn't write down comes from `WorldEvents` at once: shortages, robberies, convoys, strikes, new
stations and the player's ships lost elsewhere. `NewsFacts.of` turns each into plain facts, with names and the
history's ids, because entities are others after a load. Battles, lost stations and deeds are history entries
(`LiveEntries`), and so is good the player did (`goodDeed`, `LiveDeeds`). `Desks/Live.lua` has the words for all.

A shortage is only known while the player is in its system: the history's own stocks move too slowly for one to begin
during play.

## The list

`NewsList` holds stories, not events. A story has a key (a war, a station and a good, a convoy), and the next event
with that key is its next chapter: it is on top again and unheard, and the headline before is kept.

- **Order.** Worth, less for each jump, twice as much about the player, half after ten hours, less once read.
- **Travel.** News needs `JumpS` for each jump. A station tells the `AtDock` best that have arrived, each once. The
  article is written then, by the station's own realm's paper if the story is about that realm.
- **Limit.** Beyond `Kept` the story that ranks last goes. One that goes on (`open`: a war, a shortage) stays, unless
  all do; then the oldest goes. What is lost here is only small: wars and rulers stay in the history.

On docking the lines go to the docked screen's NEWS feed (`DockedScreen.tell`), without the message in the top strip.

## The page

The page News of the game menu's Universe tab (`Modules/Map/Screens/NewsPage.lua`) shows what the player heard and
never more. `NewsFront.lay` decides what stands where:

- **The big place** (`News/NewsReader.lua`) opens with the best big story that was not read. Without one the day is
  quiet, and a documentary that waits takes it. The story counts as read after `Front.readS`, one that is clicked at once.
- **The list** (`News/NewsRows.lua`) has every unread story and the best of those read lately, then the last
  documentaries. The rest is under EARLIER, and the messages of the docked screen under YOUR MESSAGES. The order is made
  when the page opens or a new story is heard, so reading moves nothing.
- **The picture** (`News/NewsPicture.lua`) is the map itself. The page turns the map's camera so that the place lies in
  the part of the screen that stays bright, and gives the map its own view back when it is left. A war as a whole has no
  place; the map then shows the seat of the realm it came to.
- **For you** (`Modules/News/Managers/NewsForYou.lua`) says only facts: whose it was, which of the player's ships are there, what
  they have on board, whether their course leads there. It names no profit.

The number on the tab is the stories heard and not read. The tab opens on News while there are any, else on the page used
last. Articles are written while the page is open, each once.

## When a documentary comes

At most one every `Documentary.everyS` of play, not while one waits to be read, and only on a quiet day: no big story
(`Big`) waits to be heard or was heard a short while ago. Subjects within reach count more. The last `kept` can be read
again; of older ones only the subject is known, so none is told twice.

A documentary needs a subject with enough to say (`Documentary.next`). A small galaxy, or one with a short history, may
have none; then none comes. The next search is as far off as after a documentary: the history hardly moves during play,
so a sooner one would find the same.

## Cost

Nothing runs per frame. A look and a search are one task of the `FrameScheduler` that pauses between stories and
subjects. The first index of a long history (`Past.index`) is made the same way when a game begins; what is reported
before it is ready waits.

## Saving

The section `news` (optional: a game without it starts with no news) keeps each story's sheet and picks, when each
wording was last used, the documentaries' subjects, and the last event that was read.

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

`News/NewsListTest` lets a history play on for 40 years and checks the stories, the visits, the limit, saving and
loading, the documentaries' schedule and the length of the search's slices, and what `NewsFacts` makes of stations and
ships.

`News/NewsTextTest` runs a history of its own and writes its events for three papers each. It looks for gaps and
broken grammar, for names and years that are not in the facts, and for texts that change when written again. Documentaries of all four kinds go through
the same checks.

`News/UniverseTabTest` draws the tab without a game and checks what it writes: Finds has all the Codex had, reading counts
the number down and moves nothing, every text stays inside its panel at three window sizes and can be scrolled to its end,
and the map has its own view back afterwards.

`News/NewsGameTest` plays them in the running game: the history's years go by fast, the player docks, a documentary
comes, and the game is saved with a full list and loaded, and once more from a save without news. With
`LTHEORY_NEWS_SHOTS=<folder>` it takes pictures, and it logs what the news add to a save.
