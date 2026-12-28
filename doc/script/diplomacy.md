# Diplomacy

Realms have leaders, and leaders have reasons. Diplomacy reads both from the history (`history.md`) and
lets two parties agree on something. The player and the realms of the history use the same functions.

## Reasons

`Shared/Diplomacy/Standing` reads what two parties are to each other: how strong they are, whom they
border, whom they fear, what they lack that the other makes, and what lies behind them. A **party** is a
faction's id, or `Standing.ALONE` for the player without a faction of their own.

`Standing.reasons(model, me, you)` gives the reasons a faction thinks well or badly of a party, each with
a weight. Nothing is drawn: the same facts give the same reasons. `Standing.mood` sums them up in a word
(friendly, neutral, cold, at war, sworn). `Told` has the words: a reason's sentence, its one to three
marks, "four times as strong".

| Reason | From |
|---|---|
| Need | `Needs`: a good they lack and the other's systems make to spare |
| Trade | the value that passes between them (`Needs.tie`) |
| Border | the tension between them, an old war, leaders who are rivals |
| Enemies | the other fights, or trades with, whom they are at war with or fear |
| Deeds | what the player did for or to them (`model.player.standing`) |

## The player in the history

The player's faction is a faction of the model (`CivFaction.player`, `Shared/Diplomacy/PlayerParty`), founded there when
they charter it. Leaders weigh it, border it and fear it, the Realms map shows the systems it governs, and battles and
wars it is in are news under its name. What it has comes from the running game each tick
(`Modules/Diplomacy/PlayerRealm`): armed ships and stations here and elsewhere, money, liege, and which factions here
fight the player. A station of the player's counts as one of the history's.

Nothing decides for it: `CivModel:territory`'s list of the living leaves it out, so no process spends, settles, swears
or rebels for it, and its leader (the person the player is) never dies there of age. When the player goes on as someone
else, that person leads it; when nothing was handed on, the faction is gone. A system the player comes back to is not
seeded with the stations the history knows of them: those are brought back as they were (`FarAssets`).

## Agreements

`Shared/Diplomacy/Accords` keeps what two parties agreed on (`model.accords`, saved with the history): a **truce** (nobody
shoots; it can become peace) or **trade rights** (traders of both sides pay the home tax). Every pair of parties can have
one of each kind, the player included.

Time is told in **spans**: an hour of play while the game runs, a few years of the history before. Trade rights run 10,
a truce 2. When trade rights run out they go on if both sides want them to (a realm weighs them again, the player says so
in the talk); either side can end them a span ahead with no word broken. When a truce runs out there is peace if both
want it, else the war goes on. What was agreed on by the player alone moves with them into the faction they found
(`Accords.move`), and is over when somebody else goes on in their place (`Accords.forget`).

A party's **word** is how many agreements it kept and broke. Breaking one is remembered by everyone for 20 spans, less
each span, and belongs to the leader who broke it: their successor starts anew.

An agreement is an event of the history (`accord`) with the reason that weighed most in it (`Weigh.cause`), so the
chronicle and the news tell of it. The player without a faction is in no chronicle: their agreements are no news.

## Would they sign?

`Weigh.answer(model, deal, me)` is what a leader says to a deal: agreements for both, and what either gives. Every reason
has a weight and words; the deal is signed when they add up to nothing or more and none stands in the way. Nothing is
drawn, so the answer shown is the answer that comes, and the player is weighed as any realm is.

- **yes**;
- **almost**: one more thing would do, and which (`missing`): each is weighed before it is offered;
- **no**, with the reason that stands most in the way, and whether anything given would change it.

Leaders who keep things to themselves hide one reason; the talk says that they do.

## Leaders who ask

While the game is played, `CivAccordProcess` looks at a few pairs of realms each step, those at war (a truce) and
neighbours at peace (trade rights). A leader who likes a deal enough asks for it, with money on top when the other wants
some; at most one agreement comes of a step. Nobody asks again for 20 spans after a no.

### Offers to the player

One of them at a time comes to the player, by the same reasons: a truce from an enemy, trade rights from a realm with a
station in the system the player is in. It is told in a notice, stands on the flight's action line for a moment
(`OfferCalls`: the answer key agrees, and held it opens [the talk](#the-talk)), and waits on the page Realms, whose tab
shows a number for it, until it lapses. "Don't ask me again" holds for that realm until the player lets it ask.

## In the running game

`Modules/Diplomacy/Managers/Diplomacy` carries it out, and `DiplomacySystem` looks after it every few seconds, never per
ship or frame:

- a **truce** is held fire between the weapons' teams of both sides (`FactionManager:setPeace`); an offence of the
  player's side against the realm, or a ship of it they destroy, breaks it;
- **trade rights** are the home tax at the other's markets, warehouses included;
- **money** changes hands at once; **goods** the player promises become a contract of theirs: they pay for the goods and
  the way, haulers bring them. What is not there in time is paid for instead; calling the haulers off breaks the word;
- a deal reaches a leader **in person** (docked at their seat) or **over the radio**: a truce from anywhere, anything
  else where a station of theirs is in the system;
- while the history steps a year, what the player does waits (`Diplomacy.when`).

### The talk

`Modules/Map/Screens/TalkScreen` is a window in the middle of the dimmed map: what the two have, a deal put together
from agreements and gifts, the leader's answer to it as it stands with its ways out as buttons, the reasons in their
eyes, the player's word and how it reaches them. A way out the player can't pay for says so. It is opened from the
page Realms, a realm's card on the map, the Factions screen of a station and an offer on the action line
(`RealmsPage.open`).

The leader speaks at the top and in the answer (`Shared/Diplomacy/Voice`). Each line stands for the reason that weighs
most, so it never says more than the reasons do; a bold or ruthless leader says it bluntly. A reason they keep to
themselves stays unsaid. Over the leader is the station they live at (`Modules/Diplomacy/Managers/SeatPicture`): in the
player's system the largest one of theirs, elsewhere one made in their realm's style. Making one takes some seconds, so
it starts when the realm's page is shown; the picture fades in once it is there, and the last few are kept.

## The page Realms

`Modules/Map/Screens/RealmsPage` is a page of the Universe tab (`UniverseScreen`). On the left every
living realm with its emblem (`emblems.md`), the nearest first, with filters. On the right the picked one: the
map turned to where its leader lives, who they are, how they stand toward the player and why, whether they would agree to
a truce or trade rights, how large they are next to the player, what they lack and fear, what their word is worth, what
happened between them, and whom they are with. It is read from the history once a minute of play (`RealmFacts`), and at
once when something here changes it.
