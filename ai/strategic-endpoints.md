# Strategic endpoints: live data into the history model, and back

A plan for how the running game feeds the history model (`Shared/History`, `CivModel`), which then
becomes the factions' strategic mind, and how its decisions come back down into the live game. It
covers what is measured, how it travels, how it changes the model, how the model's decisions become
live goals, and how all of it stays extensible, tunable on the fly, and safe for saved games.

Plan only: nothing here is built yet. It builds on [`history.md`](history.md), section 3 ("history
as the factions' strategic layer"), and on how the history works today
([`doc/script/history.md`](../doc/script/history.md)).

---

## 0. Decisions this plan follows

From the user's answers on the history design:

1. **History is the factions' strategic backbone.** It drives faction AI, and it is linked both ways:
   runtime values and the player's actions change it, and it changes the runtime.
2. **Reproducible, then varied.** The start is reproducible from the seed; once the game is live,
   the history varies with what happens in it.
3. **Two scales, connected both ways.** The galaxy and each star system, with several factions in a
   system (#490).
4. **Civilized space emerges** from how hard settling is, or from a setting.
5. **History leaves things to find:** chronicles, data, old research, points of interest, and
   explanations such as a faction's cradle world.

And from the request for this plan:

6. **Endpoints are infinitely extensible and changeable on the fly.** New data sources, effects and
   model rules are added as data or as small registered pieces, never by editing the core; their
   weights can be tuned live.
7. **Saved games stay safe.** Every piece of saved strategic state is versioned, migrates forward,
   and survives a signal or effect that no longer exists.
8. **It scales.** 1–2k ships: nothing runs per ship per frame; the strategic layer costs a fixed,
   small share of the main thread.

---

## 1. The shape in one picture

```mermaid
flowchart LR
    subgraph Live["Live game (main thread, ECS)"]
        S1[Economy systems] -- emit --> SB
        S2[Combat, threat, presence] -- emit --> SB
        S3[Spawner, docking, projects] -- emit --> SB
        S4[Player managers] -- emit --> SB
        SB[(Signal buffers)]
        G[Gauge samplers] -- sample --> SB
        SB -- fold each tick --> OBS[Observation snapshot]
        DIR[Directive system] --> EFF[Effectors]
        EFF --> P[Projects, relations, posture, spawns]
        P -- outcome signals --> SB
    end
    subgraph Mind["Strategic mind (worker)"]
        R[Restrict: rules map observations into slow quantities]
        M[CivModel step: processes + agenda]
        L[Lift: decisions to directives]
        R --> M --> L
    end
    OBS -- payload --> R
    L -- payload --> DIR
```

Three parts:

1. **Signals.** Live systems publish facts as they happen (events and counters) or are sampled on a
   schedule (gauges). Facts land in small numeric buffers, keyed by integers. Nothing is computed per
   ship per frame.
2. **The strategic tick.** On a slow tick, the buffers fold into an **observation snapshot**: flat
   arrays, one window per signal. A worker holds the model, applies the **restrict rules** to the
   observations, steps the model, and turns its decisions into **directives**.
3. **Directives.** The main thread hands each directive to the **effector** registered for its kind,
   which makes live goals: projects, relation changes, faction AI posture. A directive's progress and
   outcome are themselves signals, so the model learns at the next tick whether it worked.

Everything named in bold above is a registry entry: data in `script/Config/Strategy/`, with code
registered by id where data isn't enough (section 6).

---

## 2. Principles

- **Strategy is slow, tactics are fast.** The live economy and combat systems stay as they are: they
  are the tactics. The strategic layer reads what they did, sums it, and changes their goals. It never
  steers a ship.
- **Aggregates, not entities.** The model sees "faction 3 lost 7 ships in system 41 this tick", never
  "ship 18822 was destroyed". Keys are faction, system, item and pair, all small integers.
- **Push for what happens, pull for what is.** Events and counters are pushed where they happen, at
  the place the code already handles them. Levels (stock, prices, station counts) are pulled by a
  sampler on a schedule.
- **One budget.** All sampling and folding on the main thread runs inside a fixed budget, spread over
  frames (`FrameScheduler`). The model's step runs on a worker.
- **Data first.** A signal, a rule, a decision kind and an effect are entries in tables. Code is
  registered once, by id, and the tables refer to it by id.
- **The model is the record.** Live facts change the model's state; the model's chronicle records
  what happened, the player included, so history keeps being written.
- **Nothing is lost silently.** An unknown signal, a failed rule, a directive kind that no longer
  exists: each is kept, defaulted or refunded, and logged with its reason.

---

## 3. Inventory: the runtime facts

Each row is one signal. **Kind**: `event` (a discrete fact, pushed), `counter` (an amount added up,
pushed), `gauge` (a level, sampled), `query` (asked by a rule on demand, from the snapshot).
**Keys** are what it is broken down by. **Source** is where it is published from, today's code.
Windows and rates are defaults; every one is config.

### 3.1 Economy

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `econ.ledger` | counter | faction, system, ledger category | `AccountManager:book` (one hook covers every credit movement: sales, purchases, taxes, wages, contracts, loot, projects) | sum per tick |
| `econ.trade.volume`, `econ.trade.value` | counter | system, item | `MarketplaceSystem:recordTrade` | sum per tick |
| `econ.price` | gauge | system, item | market quotes (`quote`), sampled | mean over the tick |
| `econ.stock` | gauge | faction, system, item | station inventories against their caps | last |
| `econ.production` | counter | faction, system, recipe | `ProductionSystem` cycle completed | sum |
| `econ.income` | counter | faction, system | recipe income paid (the economy's only new credits) | sum |
| `econ.shortage` | event | faction, system, item | a Supply project opened | count, max severity |
| `econ.contract` | event | owner faction, taker faction, kind, outcome | `ProjectManager:finish`, contract payments | count and value by outcome |
| `econ.project` | event | faction, kind, outcome | `ProjectManager:finish` | count, spent |
| `econ.treasury` | gauge | faction | sum of the faction's accounts (leader's treasury, stations) | last |

### 3.2 Security and combat

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `combat.damage` | counter | attacker faction, victim faction, system | `DamageEvents` (one listener, as ThreatSystem has) | sum |
| `combat.shipLost` | event | owner faction, killer faction, system, ship kind | `SpawnerSystem:removeShip`, wrecks | count, value |
| `combat.stationLost` | event | owner faction, killer faction, system | `SpawnerSystem:loseStation` | count, value |
| `combat.raid` | event | raider faction, victim faction, system | `ThreatSystem:reportRaid` | count, loot value |
| `threat.station` | gauge | faction, system | `ThreatSystem.threat` | max, mean |
| `threat.hotspot` | gauge | faction, system | `ThreatSystem` hotspots' danger | max |
| `security.coverage` | gauge | faction, system | open Guard/Secure projects and their slots filled | last |
| `security.bounty` | event | payer faction, payee faction, outcome | bounty payments (`Bounty.done`) | count, value |

### 3.3 Presence and fleets

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `fleet.ships` | gauge | faction, system, role | spawner's agents (live and virtual) | last |
| `fleet.virtual` | gauge | system | `DormantShipSystem:count`, by system | last |
| `fleet.built` | event | faction, system, role | ship purchases (`buyHull`, BuildShip projects) | count, value |
| `fleet.virtualFight` | counter | attacker, victim faction, system | `DormantShipSystem:fight` damage | sum |

### 3.4 Territory

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `territory.stations` | gauge | faction, system, station kind | spawner's stations | last |
| `territory.stationBuilt` | event | faction, system, kind | station spawned by a project | count |
| `territory.population` | gauge | faction, system | colonies (from people and colonies, once they exist) | last |
| `territory.traffic` | counter | system, link | jumps between systems (with #466's travel) | sum |

### 3.5 The player

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `player.trade` | counter | faction, system | the player's trades, by the station's faction | value |
| `player.contract` | event | faction, kind, outcome | the player's contracts taken and completed, and projects funded (`PlayerContracts`, `PlayerOperations`) | count, value |
| `player.hostile` | event | faction, system, target kind | ships and stations of a faction the player destroyed or raided | count, value |
| `player.aid` | event | faction, system, kind | supplies delivered, escorts flown, bounties earned for a faction | count, value |
| `player.presence` | gauge | system | where the player is (for "seen by" effects) | last |
| `player.standing` | query | faction | `FactionRelations` toward the player | – |

### 3.6 Discovery, and later research

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `discovery.system` | event | system, discoverer faction | a system first visited or scanned | once |
| `discovery.remnant` | event | system, remnant id | a remnant found (ruins, wreck field, archive) | once |
| `discovery.archive` | event | faction, archive id | an archive read | once |
| `research.progress` | counter | faction, field | research, once it exists | sum |
| `research.unlocked` | event | faction, tech | research, once it exists | once |

### 3.7 Directive feedback

| Signal | Kind | Keys | Source | Fold |
|---|---|---|---|---|
| `directive.outcome` | event | directive id, kind, faction, outcome | the directive system (section 5.4) | per directive |
| `directive.progress` | gauge | directive id | the project or goal behind it | last |

The inventory grows by adding rows to the registry (section 6); the tables above are the first set.

---

## 4. Endpoint shapes

### 4.1 A signal's definition

A signal is a table in `script/Config/Strategy/Signals/<domain>.lua`:

```lua
return {
    { id = "combat.shipLost", version = 2, kind = "event",
      keys = { "faction", "killer", "system", "shipKind" },
      fields = { value = { default = 0 } },          -- what each emit carries besides its keys
      fold = { count = "count", value = "sum" },     -- what the tick keeps of the window
      window = 1,                                    -- ticks kept; rules can read up to this many
      cardinality = { shipKind = 8 },                -- caps per key (others: their registries' size)
      owner = "Spawning",                            -- the module that publishes it
      doc = "A ship of `faction` was destroyed in `system`, by `killer` (0 for unknown)." },
}
```

- `id` is permanent: never reused, never changed in place. A rename is a new id with `renamedFrom`
  (section 7).
- `version` changes when the meaning, keys or fields change. Additive fields don't need a new
  version; they declare a default.
- `kind` decides how it travels (below). `fold` decides what survives the tick.
- Gauges add `sample = { everyS = 30, by = "system" }` and name their sampler (`sampler = "fleet.ships"`),
  a function registered in code by that id.
- Queries name a function (`query = "player.standing"`) that rules call with keys during restrict,
  reading the snapshot, never the live ECS (the step runs on a worker).

### 4.2 Publishing

One small module, `Modules/Strategy`, holds the buffers. Its publishing API:

```lua
Strategy.emit("combat.shipLost", faction, killer, system, kind, value)  -- event or counter
Strategy.sampler("fleet.ships", function(sink, systemId) ... end)       -- registered once, at load
```

- `emit` looks the signal up once per call site (`Strategy.handle("combat.shipLost")` at load gives a
  numeric handle; the call sites keep the handle), interns its keys to integers, and appends to the
  signal's buffer: parallel numeric arrays, preallocated, growing by doubling. No tables are made per
  emit, no strings are compared.
- A counter folds in place: `sum[keyIndex] += value`, so a damage tick from a beam costs an index and
  an add.
- Unknown signal ids are an error at load (in the handle lookup), not per emit.
- A disabled signal (config, or no rule reads it) gets a handle whose `emit` returns at once.

### 4.3 Sampling

`StrategySamplerSystem` runs at PreSim, inside a budget (`FrameScheduler`, default 0.2 ms a frame):

- Each gauge is due every `sample.everyS` simulated seconds, per its `by` key (per system, say). The
  sampler walks the due (gauge, key) pairs round-robin and stops when the budget is spent, so a
  galaxy with 200 systems and 30 gauges never samples in one frame.
- A sampler reads the ECS directly (stations, agents, quotes), but only the systems that are live. An
  off-screen system has no live state: the model's own holdings are its state (section 5.2).
- Samples land in the same buffers as emits, so the fold treats them alike.

### 4.4 The tick

The strategic tick (`StrategyTickSystem`) is simulated time, not frames:

- **Every `tickS` simulated seconds** (default 600 s: ten minutes of game time; config), it folds the
  buffers into the observation snapshot and hands it to the mind.
- **Time mapping.** The model steps in years. A tick steps the model by
  `tickS × modelYearsPerSecond` years (config; default one model year per eight hours of game time,
  so a long session moves history by a few years, not centuries). Rates the model uses per year are
  scaled by the same factor when a rule converts a live amount into a model quantity.
- **Fold.** Each signal's window advances; values older than `window` ticks drop out. The snapshot is
  flat arrays: per signal, the keys' indices and the folded values. It is a `Payload`, built with
  `FrameScheduler` checkpoints so a large one spreads over frames before it is sent.
- **Ordering.** A tick is in flight until its reply: the next tick's snapshot waits, and buffers keep
  filling meanwhile. A late reply delays the next tick; it never drops data.

### 4.5 Threads and workers

- **Main thread:** emits, sampling, folding, building the snapshot, applying directives. All of them
  read or write the ECS, which lives on the main thread.
- **The mind (a Lua worker, `StrategicMind`):** holds the model resident between ticks (no
  re-serialization per tick). It receives a snapshot, runs restrict, step and lift, and replies with
  directives plus a small **mirror**: the model state the UI and queries need (factions' treasuries,
  wars, holdings of live systems, the chronicle's new events).
- **Inline fallback:** `LTHEORY_STRATEGY_INLINE=1` runs the same code on the main thread as a
  `FrameScheduler` task, as the job planner does with `LTHEORY_THINK_INLINE`. Worker and inline give
  the same decisions (a test checks it).
- **Saving** asks the mind for its full state (a `Payload`) and waits for it at a tick boundary.

### 4.6 How it fits the ECS

`script/Modules/Strategy/`, laid out as the other modules:

- **Components:**
  - `StrategicIdentityComponent` on a live faction: its model faction id.
  - `StrategicSystemComponent` on the live universe of a system: its galaxy system id.
  - `DirectiveComponent` on a directive entity: id, kind, faction, target, status, the project or
    goal it made, its outcome. Directives are entities so that they are saved, listed and inspected
    like projects.
- **Systems:** `StrategySamplerSystem`, `StrategyTickSystem` (fold, send, receive),
  `DirectiveSystem` (apply, track, report outcomes).
- **Managers:** `SignalRegistry`, `RuleRegistry`, `DecisionRegistry`, `EffectRegistry`,
  `StrategyMapping` (identities, section 5.1), `StrategyStore` (save and load, section 7).
- **Shared (worker-safe, no ECS):** `Shared/Strategy/Restrict.lua`, `Lift.lua`, `Snapshot.lua`, and
  the model itself (`Shared/History`), which is already plain data.

### 4.7 Cost, by design

| Part | When | Where | Budget |
|---|---|---|---|
| Emits | as things happen | main | O(1), no allocation; under 0.1 ms a frame at 2k ships |
| Sampling | spread over frames | main | 0.2 ms a frame |
| Fold and snapshot | each tick, spread over frames | main | 2 ms in all, over a few frames |
| Restrict, step, lift | each tick | worker | 50 ms for 200 systems (the model does 2,000 years of 200 systems in about a second today) |
| Directives | each tick, spread | main | 0.5 ms a tick |

**Cardinality caps.** A signal's keys multiply: faction × system × item can be large. Per-item
signals are kept for live systems only, items cap at the registry's size, and a signal declares
`cardinality` caps; the fold logs and merges into an "other" key past a cap, never grows without
bound.

---

## 5. Into the model, and back

### 5.1 Who is who

- **Factions.** Seeding records which model faction each live faction came from
  (`LayoutFaction.history`). `StrategyMapping` keeps the pair both ways. A live faction with no model
  faction (one a scenario made) gets a new model faction at its first tick, founded where it lives.
- **Systems.** The live universe of a galaxy system carries its galaxy id; the model's systems are
  the galaxy's (`fromGalaxy`).
- **The player** is not a model faction. It is an **actor** the model knows: its standing with each
  faction, and its deeds, which the chronicle records under the player's name. A player who founds a
  faction (later) gets a model faction then.
- **Live and off-screen.** A system is **live** while its universe exists in the game. Live systems
  are measured; off-screen systems are the model's alone (the aggregate tier in
  `doc/script/history.md`).

### 5.2 Restrict: observations into the model

A **rule** maps signals to a model quantity:

```lua
{ id = "holdings.stations.live", version = 1,
  target = "holding.stations",          -- a model quantity, by path, per (system, faction)
  from = { "territory.stations" },      -- signals it reads
  when = "live",                        -- live systems only
  mode = "set",                         -- set | nudge | add
  expr = "sum(territory.stations[faction, system, *])",
  bounds = { 0, "model.maxStations(system)" } }

{ id = "war.weariness.losses", version = 1,
  target = "faction.weariness",
  from = { "combat.shipLost", "combat.stationLost" },
  mode = "add",
  expr = "0.02 * count(combat.shipLost[faction]) + 0.3 * count(combat.stationLost[faction])",
  weight = "tuning.weariness" }         -- a live-tunable weight (section 6.4)
```

- **Modes.** `set` makes the observed value the model's (authoritative live facts such as station
  counts). `nudge` moves the model toward the observation by a share a tick (`x += k · (obs − x)`),
  for noisy measures such as prices or treasuries. `add` adds an amount (losses, damage, the player's
  deeds).
- **Authority.** Per quantity and per system: in a live system the live state is authoritative for
  what exists there (stations, ships present); the model stays authoritative for what only it
  represents (relations, research, ambitions, off-screen systems).
- **Expressions.** A small, safe expression language over signal windows (sum, count, mean, max,
  last, ratios, clamps, the model's own read-only quantities), compiled once when the rule is loaded.
  A rule needing more registers a Lua function by id (`fn = "rules.tension.fromDamage"`), which gets
  the snapshot and the model, and returns changes.
- **Order.** Rules apply in a declared order (`after = { ... }`), then the model steps.

The first rules, as the history plan names them:
- **Holdings:** stations and ships per faction in live systems (`set`); population later.
- **Treasury:** a faction's net ledger flows, scaled to model credits (`add`), nudged toward its
  sampled treasury.
- **Tension:** damage and raids between two factions raise their pair's tension; trade and contracts
  between them lower it.
- **Weariness:** losses raise it; peace lowers it over time (the model's own process).
- **Economy health:** shortages, income and trade volume move a system's prosperity, which feeds
  `EconomyProcess` and `InvestmentProcess`.
- **Danger:** hotspots and threat move a system's danger, which feeds settling.
- **The player:** hostile acts lower the faction's standing toward the player and raise its
  aggression toward the player's allies; aid raises standing. Deeds are recorded as events with the
  player as an actor.
- **Directive outcomes:** a failed directive lowers the model's confidence in that kind of move there
  (section 5.4).

### 5.3 Step: the model decides

The model's processes run as today. One process is new: the **agenda**.

- Today a process acts at once inside the model ("faction 3 settles system 41"). In the live era, a
  decision about a **live** system becomes a **decision record** instead: `{ id, kind, faction,
  target, magnitude, reasons, expires }`. The model counts it as pending and does not apply it
  itself. Off-screen, decisions still apply directly, as now.
- **Reasons.** Every decision keeps the inputs that weighed most: the rules and signals behind them
  with their values ("tension 0.82 with faction 5, from 340 damage and 2 raids this week; treasury
  1.2M"). This is what the inspector shows (section 8.3).
- **Kinds** (each a registry entry, section 6): `expand` (a station in a system), `fortify` (guards
  and patrols), `fleet` (build ships), `war`, `peace`, `treaty`, `embargo`, `raid` (marauders),
  `supply` (a system's shortages), `relocate capital`, `explore`.

### 5.4 Lift: decisions into the live game

A decision about a live system becomes a **directive**, applied on the main thread by the effector
registered for its kind:

| Decision | Effector | Live result |
|---|---|---|
| `expand` | `effect.project` | a BuildStation project, funded from the faction's treasury |
| `fortify` | `effect.project` | Guard and Secure projects at the system's stations |
| `fleet` | `effect.project` | BuildShip projects at the faction's shipyards |
| `war`, `peace`, `treaty` | `effect.relations` | `FactionRelations` baselines, war state |
| `embargo` | `effect.posture` | market rules: the faction's stations stop trading with the target |
| `raid` | `effect.posture` | marauders' raid weight in the job planner |
| `supply` | `effect.project` | Supply projects |
| `explore` | `effect.project` | Explore projects |

- **Posture** is a small set of per-faction weights the live AI already reads or will read
  (aggression, raid weight, patrol density, trade openness), stored on the faction
  (`FactionPostureComponent`). The job planner and combat agents read the weights; they never read
  the model.
- **Lifecycle.** A directive is `issued` → `applied` (its project made) → `running` → `done`,
  `failed` or `expired`. Its outcome is the `directive.outcome` signal, which restrict reads at the
  next tick, so the model learns whether its move worked.
- **Money.** Directives spend through projects, whose escrow comes from the faction's live accounts;
  the model's treasury is nudged toward the live one, so the two never drift apart.
- **Limits.** Per faction and tick: a cap on new directives and on the treasury share they commit
  (config), so a model swing can't flood the live game with projects.
- **Off-screen and live.** A directive for a system that goes off-screen before it is done is handed
  back: the model applies it at the aggregate tier, and the live project is closed with its escrow
  returned. One that comes into view is lifted then.

### 5.5 The player in the history

The player's deeds enter the chronicle as events with the player as an actor, in the factions'
voices (`Narrator`): "Captain Arden broke the Veyl blockade at Tudruk." Standing is the model's,
saved with it. A faction remembers: past events with the player weigh into its decisions, decaying
over model years.

---

## 6. Extensibility

### 6.1 Registries

| Registry | Entries | Code by id |
|---|---|---|
| `SignalRegistry` | signal definitions | samplers, queries |
| `RuleRegistry` | restrict rules | rule functions |
| `DecisionRegistry` | decision kinds: their weights, preconditions, which process proposes them | proposers |
| `EffectRegistry` | effectors and the decision kinds they handle | effectors |

- Each entry has a namespaced id (`core/combat.shipLost`, `mymod/econ.smuggling`), a version and a
  doc line. The core's ids carry no prefix in its own files and are `core/` once loaded.
- Code is registered by id in Lua (`Strategy.registerSampler(id, fn)`), and the tables name it. A table
  can name code that a mod registers.
- **Validation at load.** Every entry is checked against its schema: keys known, fields typed,
  referenced ids registered, expressions compiled. A bad entry is rejected with its reason and the
  rest load; nothing half-loads.

### 6.2 Adding a source, an effect or a rule

- **A data source:** add the signal's table, call `Strategy.emit` at the place the fact happens (or
  register a sampler). No core change.
- **An effect:** register an effector for a decision kind; existing decisions use it as soon as the
  `EffectRegistry` entry names it.
- **A model rule:** add a restrict rule (data, or data naming a function).
- **A decision kind:** a `DecisionRegistry` entry with a proposer function that reads the model and
  returns candidate decisions with scores; the agenda picks among all proposers' candidates.

### 6.3 Mods

A mod brings a manifest listing its signal, rule, decision and effect files and the code it
registers. Mods load after the core, in a declared order; a mod may override a core entry's tunable
fields (weights, windows, rates) by id, but not replace its keys or meaning (that would be a new id).
Saves record which mods and versions their strategic state came from (section 7.4).

### 6.4 Changing things on the fly

**Layers**, each overriding the one before, per entry and field:

1. the core's defaults (`script/Config/Strategy/`);
2. mods;
3. the scenario or New Game settings;
4. the save's own overrides (a game tuned mid-play keeps its tuning);
5. live developer overrides (the inspector, or `Strategy.set("tuning.weariness", 0.03)` from the
   console).

**When changes apply:** at the next tick boundary. Weights, windows, rates and enable flags change
live. A change to a rule's expression recompiles it; if that fails, the old one stays and the error
is shown. **Reload** (`Strategy.reload()`, a dev key) re-reads the config files, validates them,
and swaps the registries at the tick boundary.

---

## 7. Versioning, migration and saved games

The strategic state must survive future game updates without breaking: later releases add, change
and remove signals, effects and model rules, and saved games and running campaigns keep working
through chained migrations.

There is one scheme for everything a save stores: the binary savegame system's (`feat/savegame`,
documented in `doc/script/savegame.md` and `ai/savegame.md` there). The strategic layer uses it as
any other module does:

- Every saved thing is a **kind**: a stable string id with an integer schema version, starting at 1
  and bumped when its stored shape changes. A component's kind id is its class name (stored in the
  section `ecs.c.<ComponentId>`); a section's is dotted (`ai.model.civ`, `ai.signals.combat.shipLost`).
- Kinds are declared next to the code that owns them, in `script/Modules/<Module>/Save.lua`:
  `SaveSchema.component(Cls, { version, fields, ... })` for a saved component,
  `SaveSchema.transient(Cls, { reason })` for one that is rebuilt (every component class is one or the
  other), `SaveGame.section { id, version, order, save, load, optional }` for whole subsystems
  (`order < 0` loads before the entities), and `SaveGame.rng(name, getter)` for a random generator's
  state. A section is required unless `optional = true`: a build that can't read a required section
  refuses the whole save, with a message, before the running game is torn down. Every strategic
  section is optional (7.3 says what happens without it), and no strategic component is `required`.
- Saved data is plain Lua: nil, booleans, numbers, strings and tables without cycles; no functions or
  cdata (raw bytes go in a string).
- Entity references are stored only through the scheme's field types (`entity`, `entityId`, lists,
  id maps) or `ctx:refOf` / `ctx:idOf`, and item ids through `item` / `itemMap`, so both are remapped
  on load.
- Records are self-describing (field names with values). Adding a field needs no migration (it gets
  its declared default); removing one needs none (the stored value is ignored and reported). A rename,
  a retype, a split or a change of meaning needs a migration.
- Migrations are one step per version, `SaveMigrations.register(kindId, fromVersion, fn(record, ctx))`,
  chained from the saved version up to the current one. `ctx` reaches other kinds' loaded data (to move
  a field between kinds) and the load report (`ctx:report(...)`).
- Unknown kinds, versions newer than the running code, and kinds with no migration path are skipped
  and listed in the load report, never a crash. Optional sections and component kinds the build
  doesn't know are kept and written back on the next save, their entity references remapped, so a
  newer kind survives a trip through an older build.
- The container (header, sections, a CRC32 per section, deflate) has its own format version, apart
  from the kinds' versions.

### 7.1 What the strategic layer saves

| Kind id | Shape | Stored | Rebuilt on load |
|---|---|---|---|
| `ai.model.civ` | section | the `CivModel`: systems, holdings, factions, figures, events, remnants, pair tensions, wars; its own format version | the per-system tallies (`tally`), the territory and influence caches |
| `ai.model.<process>` | section, one per model process (`ai.model.economy`, `ai.model.agenda`) | each process's own state | anything a process derives each step |
| `ai.signals.<signal id>` | section, one per signal (`ai.signals.combat.shipLost`), so each is skipped or migrated alone | its window: keys and folded values, its signal version | the interned key tables, the buffers' capacity |
| `DirectiveComponent` | component (`SaveSchema.component`) | id, kind, kind version, faction, target, status, project (`entity` fields, remapped on load), issued and expiry ticks, reasons | – |
| `StrategicIdentityComponent`, `FactionPostureComponent` | components | the model faction id; the posture weights | – |
| `ai.mapping` | section | live ↔ model faction pairs (live factions through `ctx:refOf`), the next model faction id | the reverse maps |
| `ai.model` (generator) | `SaveGame.rng` | the model stream's state | – |
| `ai.overrides` | section | the save's tuning layer (6.4), by entry id and field | – |
| `ai.registry` | section | the registry fingerprint, the mods and their versions, the tick and its time mapping | – |
| `ai.journal` | section, optional | the last N ticks' snapshots and directives (8.2) | – |

The signals' registry itself (definitions, rules, effects) is code and config, not saved: a save holds
only state, and the running game's registry decides what it means. Live work in flight (jobs,
navigation orders, claims) is not saved by any module: agents plan again on load. A directive is
strategic state, so it is saved, and its effector looks at it again on load (7.3).

### 7.2 Rules for change

These sit on top of the save scheme's per-kind versions:

- **Registry ids are forever.** A removed signal, rule, decision or effect leaves a **tombstone** in
  its registry: `{ id = ..., retired = "0.6", reason = "..." }`. Ids are never reused, so a save's
  `ai.signals.<id>` never means two things.
- **Renames** are a new id with `renamedFrom = "old.id"`. The save side is
  `SaveMigrations.rename(old, new)`; a rename that also reshapes the data adds a migration step on the
  new kind (`ctx` reaches other kinds' loaded data). Mods' overrides follow the alias.
- **Additive changes** (a new field) need no version bump: the field's default fills old records.
- **Breaking changes** bump the kind's version and register its step:
  `SaveMigrations.register("ai.signals.combat.shipLost", 1, function(data, ctx) ... end)`, returning
  the migrated data, or `nil` to drop it (reported).
- **The model** is several kinds (the model, each process), so a change in one process doesn't touch
  the rest.

### 7.3 Loading a save, step by step

1. The save system reads its container and runs each kind's migrations, oldest first. A kind it
   can't read (unknown, too new, no migration path) is skipped and reported.
2. **`ai.model.civ` skipped** (too new, or no path): the strategic layer starts fresh from the
   galaxy and the seed's history, and the load report says so. Nothing crashes, and the live game is
   unaffected.
3. **A signal the save has but the game doesn't** (retired, or a missing mod's): its kind is
   skipped and reported, and no rule reads it.
4. **A signal the game has but the save doesn't:** an empty window; rules reading it see their
   defaults, so a new signal ramps in over its window.
5. **A rule referring to a missing signal:** the rule is disabled for this game with a warning, and
   the quantity keeps its value.
6. **A directive of a kind that no longer exists:** cancelled at load; its project is closed and its
   escrow returned to the account that paid it (the payer rule of #456's `ProjectManager`).
7. **A decision kind whose effector is missing:** its directives stay issued (not applied) until an
   effector exists, and expire normally.
8. **Mods missing at load:** their signals as in 3, their directives as in 6.

### 7.4 Compatibility

- **Backward** (old save, new game): always loads, by migrations and defaults.
- **Forward** (new save, old game): what the old game can read loads; newer kinds are skipped and
  reported, not misread, and kept: saving again in the old game writes them back unchanged, so the
  newer game finds them again.
- **The fingerprint** (`ai.registry`) says exactly which strategic entries changed since the save.
- **Fixture saves.** Every release that changes a strategic kind keeps a small saved game in
  `script/States/App/Tests/Fixtures/Strategy/`, and a test loads each into the current game (section
  10).

### 7.5 Across releases

What keeps a campaign working through game updates:

- **Every release is a migration point.** A release that changes the strategic format, the model or
  a signal's, rule's, decision's or effect's version ships the migrations for it, and its fixture
  save. A fixture is never deleted, so a save from the first release loads in the latest, through
  every migration in turn.
- **Removal is gradual.** An entry to be removed is first marked `deprecated` (still loaded and
  working, a warning in the inspector) for at least one release, then retired to a tombstone. A
  retired signal's saved windows are skipped and reported; a retired effect's open directives are
  cancelled with their escrow returned (7.3).
- **Meaning changes are new ids.** Changing what a signal measures or what an effect does is a new id
  with `renamedFrom` and a migration that converts the old data where it can, or starts it empty
  where it can't. Rules that read the old id follow the alias.
- **Running campaigns.** A game loaded after an update runs its migrations once, at load; the next
  save is written in the current format. The model's state carries over; only what the update
  changed is converted, defaulted or skipped, each in the save system's load report with its
  reason.
- **Tuning survives.** A save's own overrides (6.4) are kept by id; an override of a retired entry
  is dropped with a note, one of a renamed entry follows the alias.
- **A release check.** A test fails when an entry's definition changed without a version bump (the
  registry fingerprint compared with the last release's) or a version bump has no migration and no
  fixture.

---

## 8. Determinism, replay and debugging

### 8.1 Reproducible start, varied live game

- **The start** is the seed's alone, as today: the galaxy, its history and the seeded start system.
- **Live:** the model draws from its own stream, seeded from the game seed and the tick number
  (`RNG(gameSeed, tick)`), never from the live game's RNGs. Given the same snapshots, the model makes
  the same decisions; the live game's own variation (the player, combat outcomes) reaches it only
  through the snapshots. So two games from one seed start alike and drift apart only through what
  happens in them.
- **Order.** Keys are integers and walked in order; no `pairs()` over string keys (LuaJIT seeds its
  string hash per run). Worker and inline runs give identical results.

### 8.2 Replay

- **The journal** keeps each tick's snapshot (compact: flat arrays, the folded values only), the
  overrides in effect, and the directives that came out. A config option keeps the last N ticks, or
  all.
- **Replay:** `Testbeds/StrategyReplay` loads a saved model and a journal and re-runs the ticks
  headless. It must reproduce the same directives; a difference points at nondeterminism.
- **What-if:** the replay can change one override or one tick's observation and show how the
  decisions change.

### 8.3 Inspecting a decision

- **Reasons** on every decision (section 5.3): the top contributing rules and signals with their
  values.
- **The strategy inspector:** an HmGui page in the dev tools: signals and their latest windows,
  rules and their last outputs, the model's factions and their agenda, directives and their status
  and reasons, and the live overrides to edit.
- **Trace:** `LTHEORY_STRATEGY_TRACE=1` logs every tick's restrict changes and decisions, with
  reasons, in a form a script can diff between two runs.

---

## 9. Performance

The budget is in section 4.7. How it holds at 1–2k ships:

- **No per-ship work in the strategic layer.** Sources emit where something happens (a trade, a hit,
  a loss), which is already work the game does; the emit adds an index and an add.
- **Damage is the hottest path:** beams report every damage tick (0.25 s), projectiles every hit. One
  `DamageEvents` listener folds into a counter keyed by (attacker faction, victim faction, system):
  three integer lookups and an add.
- **Samplers** work per system, not per ship: `fleet.ships` counts the spawner's agents per system
  once per `everyS`, inside the frame budget.
- **The snapshot** is built incrementally over frames before the tick boundary, so the tick itself
  only swaps buffers.
- **The model step** runs on the worker. The main thread waits for nothing; a slow step delays the
  next tick, not a frame.
- **Measured, not assumed:** `Testbeds/EconomyGame` with `LTHEORY_ECONOMY_SHIPS=2000` and the
  strategic layer on, with `SubscriberProfile` sections for emits, sampling and folding; a CI-style
  check fails if they pass their budgets.

---

## 10. Tests

- **Unit** (Lua tests under `States/App/Tests/Strategy/`):
  - registry validation: bad entries rejected with reasons, the rest loaded;
  - emit and fold: windows, caps, the "other" key;
  - expressions: each function, bounds, and a rule that fails to compile;
  - rules' modes (`set`, `nudge`, `add`) and authority;
  - migrations: each chain, with fixtures; renames; tombstones; skipped kinds reported.
- **Determinism:** the same snapshots give the same directives, worker and inline; replay of a
  journal reproduces its directives.
- **Integration** (testbeds that end on their own, like the economy tests):
  - a faction that loses stations in a live system gets more weariness and, past a level, sues for
    peace, which lifts to a relations change;
  - a shortage becomes a Supply project, which fills, and the outcome signal reaches the model;
  - the player's raids lower their standing with that faction and appear in its chronicle;
  - a directive whose system goes off-screen is handed back to the model, its escrow returned.
- **Saves:** a round trip of the strategic section; every fixture save loads; a save from a newer
  minor format loads with its unknown fields kept.
- **Performance:** the 2k-ship budget check (section 9).

---

## 11. Phased delivery

Each phase is a draft PR stacked on the one before, starting on `feat/history-holdings` (#490), so the
history PRs stay one stack. Each phase ends with its tests passing and is useful on its own.

| # | Branch | What | Done when |
|---|---|---|---|
| 1 | `feat/strategy-signals` | `Modules/Strategy` skeleton; `SignalRegistry` with schema validation; `emit`, counters, gauges, the sampler and its budget; the fold and snapshot; the first sources (ledger, trades, damage, losses, stations, fleets); the inspector's signals page | windows fill in EconomyGame within budget at 2k ships |
| 2 | `feat/strategy-mind` | `StrategyMapping` (identities); the model resident in the `StrategicMind` worker with the inline fallback; the tick; restrict rules (expressions, modes, authority); the journal; the inspector's model page | live losses and trades move the model's holdings, treasury and tension in a testbed; replay reproduces a run |
| 3 | `feat/strategy-save` | the strategic kinds of 7.1 in the binary savegame system (`SaveSchema.component`/`transient`, `SaveGame.section`, `SaveGame.rng`, `SaveMigrations.register`/`rename`, in `Modules/Strategy/Save.lua`, on `feat/savegame`): renames, tombstones, deprecation; fixture saves; the release check of 7.5. Stacked on `feat/savegame` | every rule in 7.3 and 7.5 has a passing test, and the fixture of each version loads |
| 4 | `feat/strategy-agenda` | the agenda process; decision records with reasons; `DecisionRegistry` and its proposers for the first kinds | decisions about live systems are recorded, with reasons, and not applied by the model |
| 5 | `feat/strategy-directives` | `DirectiveSystem`, `EffectRegistry`, the project, relations and posture effectors; `FactionPostureComponent` read by the job planner and combat agents; outcome signals; hand-back when a system goes off-screen | the integration tests of section 10 pass |
| 6 | `feat/strategy-player` | the player's signals, standing and deeds in the chronicle | the player's raids and aid change standing and appear in the chronicle |
| 7 | `feat/strategy-live-config` | override layers, `Strategy.set` and reload, mod manifests, namespacing | a weight changed live takes effect at the next tick; a mod adds a signal and a rule |
| 8 | `feat/strategy-discovery` | discovery signals with the remnants of `history.md` section 4; research signals once research exists | finding a remnant is recorded and changes the finder's standing with its faction's heirs |

Phases 1 and 2 are needed before any decision changes the game. Phase 3 should land before players
keep long games, since it fixes the saved format.

---

## 12. Open questions for the user

1. **Time mapping:** how many model years should a play session move? The plan's default is one
   model year per eight hours of game time.
2. **Live authority:** should live facts overrule the model in live systems (the plan's default), or
   blend with it?
3. **The player as a faction:** only an actor with standing (the plan), or a faction of their own
   once they own stations?
4. **Modding scope:** may mods replace core rules and effectors outright, or only add and tune (the
   plan)?
5. **Directive limits:** how hard may a faction's strategy push the live game in a tick (projects
   and treasury share)?
