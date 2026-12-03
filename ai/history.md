# History: Design and Plan

Design decisions and the plan for Limit Theory Redux's universe history: the coarse civilization
model that runs at new-game time, and what it should become in the live game. How the code works
today is in [`doc/script/history.md`](../doc/script/history.md). This file covers the decisions
behind it and the steps still to come.

---

## 1. Design decisions

The user's answers to the history module's open questions (2026-12-02), recorded as decisions.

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

The model (`Shared/History`, `CivModel`) is plain data, deterministic from its seed, and runs 2,000
years over a 200-system galaxy in about a second in the game's Lua. That is well inside the budget of
five minutes on an M1 Air for thousands of years.

### 2.1 Two scales, connected both ways

A star system keeps **holdings**: each faction present (at most four) with its stations, its people
and the ships it keeps there. The owner, the rival and whether a system is contested follow from the
holdings.

- **Galaxy into systems:** a war sends fleets into the shared border systems, which become contested.
  Battles are fought where both sides are present. A takeover shifts a share of the loser's stations
  each year; it is not a flip of one owner. A system changes hands once the attacker holds more
  stations than the owner.
- **Systems into galaxy:** a station founded in a neighbour's system strains relations, and shared
  systems count as borders. Wrecked stations add to a war's weariness. A cut-off local branch can
  break away as a faction of its own. Every system event is in the chronicle.

### 2.2 Decisions 1, 2 and 4, as far as this PR takes them

- **Civilized space by rule:** a system's hardness to settle grows with how poor, how dangerous and how
  far it is. `GenConfig.historySettleDifficulty` (or a scenario's) scales it. At the default, about
  three quarters of a standard galaxy is civilized after 2,000 years; at 2, about a third.
- **Reproducible start:** a seed gives the same history, the same chronicle line for line, and the
  same seeded start system.
- **Cradles:** each faction records the system it rose in, and the traits its cradle gave it (hardy,
  garden, martial, insular, prospector). The traits bend how it settles, fights, spreads and
  researches.
- **Remnants, recorded only:** ruins of stations left behind, wreckage of stations destroyed in wars,
  and battlefields where ships were lost, each with its cause and the factions involved.
- **Seeding:** a new game's start system takes the factions present there in the history, with their
  names, stations, ships and relations, wars included.

---

## 3. Plan: history as the factions' strategic layer

Decisions 2 and 3: the model keeps running in the live game, as each faction's strategic mind. The
live economy and combat are its tactics.

**Shape.** The same projective scheme as the spell historian (`doc/script/history.md`, "Processes"):

1. **Restrict:** on a slow tick (a game day, say), read the live state into the model's slow
   quantities.
   - Each faction's credits, stations and fleets in the systems that are live.
   - Its losses since the last tick.
   - The player's actions and standing: contracts done for or against it, ships destroyed,
     stations supplied or raided.
2. **Step:** advance the model by the tick, with every process as now. Offscreen systems stay at the
   aggregate tier: the model's holdings are their state, and nothing in them is simulated in detail.
3. **Lift:** turn the model's decisions into live projects (`doc/script/projects.md`) for the factions
   present:
   - expansion (`Investment` settling or founding a foothold) → a colony or station project;
   - war and peace (`Diplomacy`) → relation changes, Fleet and Secure projects at the fronts;
   - fleet funding (`Investment`'s fleet) → standing Fleet projects;
   - treaties → baselines.

   A project that fails in the live game feeds back at the next restrict.

**Variation.** The start is the seed's alone. After it, the model draws from a second RNG stream
seeded from the game seed and game time, so a save replays the same way. Live input (the player's
acts, live battles' outcomes) changes what it decides, so two games from one seed drift apart through
what happens in them.

**What it needs first:**
- A mapping from live factions to model factions. Seeding records it as `LayoutFaction.history`.
- The model saved with the game.
- A restrict for each slow quantity, with its bounds.
- A lift for each decision kind.
- Rates checked against the live economy at the live tick's step, as the historian checks them now.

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

1. ✅ The coarse civilization model, its chronicle and annals (#469).
2. ✅ The galaxy generator, and the history run on the game's galaxy (#478).
3. ✅ The timelapse on the loading screen (#486).
4. ✅ **This PR (#490):**
   - several factions per system, with both scales connected;
   - the seeded start system with its factions and relations;
   - contested systems in the timelapse;
   - the settling difficulty setting;
   - cradles and origin traits;
   - remnants recorded.
5. In-game explanations of a faction's origin: a Narrator line from its cradle and traits, in the
   faction's info.
6. Placing remnants in the start system: derelicts and wreck fields from its `remnants`.
7. The model saved with the game, and the live-faction mapping kept.
8. The strategic layer: restrict, a slow tick, lift as projects, the game-time RNG stream (section 3).
   Planned in detail in [`strategic-endpoints.md`](strategic-endpoints.md).
9. Remnants placed in every system as it is visited, and archives and research caches once research
   exists.
10. A New Game setting for the settling difficulty, and how much of the galaxy the player knows at
    the start (decision 1).
