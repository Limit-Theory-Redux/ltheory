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

## The page Realms

`Modules/Map/Screens/RealmsPage` is a page of the Universe tab (`UniverseScreen`). On the left every
living realm with its emblem (`emblems.md`), the nearest first, with filters. On the right the picked one: the map turned to where its
leader lives, who they are, how they stand toward the player and why, how large they are next to the
player, what they lack and fear, what happened between them, and whom they are with. It is read from the
history once a minute of play (`RealmFacts`) and changes nothing.
