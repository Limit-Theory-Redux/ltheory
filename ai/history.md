# History: Design and Plan

Design decisions and the plan for Limit Theory Redux's universe history: the coarse civilization
model that runs at new-game time, and what it should become in the live game. How the code works
today is in [`doc/script/history.md`](../doc/script/history.md). This file covers the decisions
behind it and the steps still to come.

---

## 1. Design decisions

The user's answers to the history module's open questions, recorded as decisions.

1. **Seen up front vs discovered.** The player or the configuration decides how much is known. There
   should be a rule-based balance of civilized and uncivilized space, controlled by how hard it is to
   colonize and civilize a new sector, not by a "percent civilized" knob.
2. **Reproducible vs varied.** Both. Start conditions are reproducible from the seed. Once the
   history is the live game's backbone, it varies.
3. **History drives the live factions' AI.** Yes, with a proper design and linking: the history is
   affected by in-game, runtime values, the player's changes and actions.
4. **Things to find in the past.** History, data, old research (once research exists), points of
   interest, remnants and more. Especially in-game explanations of why factions are how they are and
   why they use the technology they do (for example, their cradle world).

---

## 2. Where it stands

How the model works now is in [`doc/script/history.md`](../doc/script/history.md): the
civilization model and its two scales (galaxy and systems, connected through each system's
holdings), the settling rule behind civilized and uncivilized space, cradles and origin traits, the
remnants it records, how a new game's start system is seeded, and the timelapse. Decisions 1, 2 and
4 are as far along as that doc says; decision 3 is the plan below.

---

## 3. Plan: history as the factions' strategic layer

Decisions 2 and 3: the model keeps running in the live game as each faction's strategic mind, with
the live economy and combat as its tactics. Live state is restricted into the model on a slow tick,
the model steps, and its decisions are lifted back as live projects; after the seeded start, live
input and a game-time RNG stream make each game vary. The plan is
[`strategic-endpoints.md`](strategic-endpoints.md).

---

## 4. Plan: what history leaves to discover

Decision 4: the history should be found, not only read on a loading screen.

| Find | From the model | In the live game |
|---|---|---|
| Ruins | `remnants` of kind `ruins`: stations left behind, why, by whom | Derelict stations to salvage and explore; resettled ruins as old quarters of live stations |
| Wreckage, battlefields | `wreckage` and `battlefield` remnants, with the war | Wreck fields and debris at old fronts; salvage; logs from the war |
| Archives | The chronicle and annals, per faction | Readable at a faction's stations, told in its own voice (`Narrator`) |
| Old research | A faction's eras and discoveries (`Discovery` events) | Research caches in ruins of a fallen, advanced faction |
| Points of interest | Capitals lost, cradles, notable events' places | Markers and monuments; a fallen capital as a landmark |
| Explanations | Cradle and origin traits, the events that made a faction | "The Varn Compact rose on a harsh world, so it settles where others won't." A faction's tech and hull style read from its origin |

**Rules:**
- Placing is deterministic from the seed and the remnant, like the rest of generation.
- What a system shows comes from the remnants recorded there, so a system's finds agree with its
  history.
- A remnant's age (`year`, `last`) sets how much is left: old ruins are picked over.

---

## 5. Steps, in order

Done, as described in [`doc/script/history.md`](../doc/script/history.md):

1. ✅ The coarse civilization model, its chronicle and annals.
2. ✅ The history run on the game's galaxy.
3. ✅ The timelapse on the loading screen.
4. ✅ Several factions per system with both scales connected, the seeded start system's factions and
   relations, contested systems in the timelapse, the settling difficulty, cradles and origin
   traits, and remnants recorded.

Next:

5. In-game explanations of a faction's origin: a Narrator line from its cradle and traits, in the
   faction's info.
6. Placing remnants in the start system: derelicts and wreck fields from its `remnants`.
7. The model saved with the game, and the live-faction mapping kept.
8. The strategic layer (section 3, [`strategic-endpoints.md`](strategic-endpoints.md)).
9. Remnants placed in every system as it is visited, and archives and research caches once research
   exists.
10. A New Game setting for the settling difficulty, and how much of the galaxy the player knows at
    the start (decision 1).
