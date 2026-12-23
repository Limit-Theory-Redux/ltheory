# Co-op: implementation plan

Up to 10 players share one galaxy. One player hosts; the others join over
the internet. Every star system that has a player in it runs in full: the
NPCs, physics, combat, mining and markets. Every other system keeps running
on the background economy, as it does today.

This document records the decisions made, what the current code assumes,
the architecture, and the order of work. Nothing here is built yet.

## Decisions

| Topic | Decision |
|---|---|
| Players | At most 10 in a world (`Config.game.coop.maxPlayers = 10`). |
| Who simulates | The host's game is the authority. Guests send inputs and requests and draw what the host sends back. A headless dedicated server comes later, from the same code. |
| Live systems | Every system with at least one undocked player runs in full (up to 10 at once). If every player in a system is docked, it drops to a cheap 1–2 Hz economy-only mode (pausing physics and NPCs) until someone undocks. |
| Transport | Direct UDP: the host shares an IP and port, or a VPN such as Tailscale is used. No Steam (see [Transport](#transport)). |
| Saves | The host's save holds the world and every player's character. |
| Splitting off | A guest can turn their latest copy of the host's world into a single-player save, with their own character as the player. Other players' founded factions convert into autonomous NPC polities. This is one-way for that save. |
| Rejoining | A guest who split off can still join the host's world again. The host's stored copy of the character is used, and progress made solo stays in the solo save. |
| Ownership | Per player: wallet, cargo, fleet, reputation, standings, career, recipes, holdings, contracts. Shared: the world (markets, polities, resources, salvage, NPCs). |
| Time | No pause and no time acceleration in a co-op game. Menus do not stop time. Single player keeps both. |
| Damage between players | A host setting, off by default. When on, the crime and standing rules apply to shooting a player. |
| Death | Single-life per player, as in single player: respawn at the home station, with the wreck holding the loot. The world carries on. |
| Player factions | Any player can found their own faction, and players can join another player's faction. |
| Contracts and bounties | They belong to whoever accepts them. The holder can share one with their group: progress from any member counts, and the reward is split evenly. |
| Joining | A player appears docked where they last left (a first join picks a start station). |
| Threat scaling | A system with more players spawns more pirates, and bounty targets bring more escorts, up to a cap. Peaceful systems are unchanged. |
| Trade between players | Mail: credits or items sent to a player's home station. A trade window when both players are docked at the same station. |
| Host quits | The session ends for everyone. Each guest is offered the split-off from their latest copy of the world. There is no host migration. |

## What the current code assumes

These assumptions set the size of the work:

- **One player & global `Meridian.*` locator.**
  - `playerShip` appears 292 times in 56 files, almost always as `Meridian.playerShip` or `self.playerShip`.
  - Over 50 module call sites also reach `Meridian.world`, `Meridian.simTime`, `Meridian.course`, and `Meridian.notify` directly as a global service locator.
  - The player's state is spread over module singletons: `PlayerWallet`, `PlayerCargo`, `PlayerFleet`, `Reputation`, `ProfessionTracks`, `PlayerBlueprints`, `PlayerFactories`, `PlayerStations`, `PlayerForces`, `PlayerFaction`, Infamy, Renown, Academy, `ShipInsurance`, `SystemSurveyLog`, and others.
- **One live system.**
  - `currentSystemId` appears in 53 files.
  - Managers such as ResourceZones, SalvageSites, UnstableAnomalies, AsteroidFields, BountyBoard and ContractBoard hold the live system's state as module tables, and drop it with `clear()` or `enterSystem()` on a jump.
  - `GalaxyEconomy:dropSystem` and `seedGalaxy` hand exactly one system back and forth between the background economy and the live simulation.
  - `Polities:tick` skips one system, the one being played (`self.currentId`).
- **One ECS registry.** `Registry.Instance` is a single global, and `Entity:add()`, `Entity:get()`, `Entity:remove()`, `Entity:isValid()`, and `Entity.Create()` in `script/Core/ECS/Registry.lua` all hardcode `Registry.Instance`. Two systems' entities in one registry would be updated, targeted and drawn together; `Entity` needs an explicit `self._registry` back-pointer so instances route to their owning context.
- **One physics world.** `Meridian.world = Physics.Create()`. Separate worlds are possible: the PlanetScene test creates its own.
- **Every system sits at the origin.** Two live systems would overlap if they shared a physics world or registry. Each needs its own.
- **The frame step varies.** `Meridian:onStateSim` advances `simTime` and steps Rapier by the frame's `dt`. Networking needs a fixed tick.
- **Fixed generation from seeds.** The galaxy, systems, planets, moons, belts and the asteroids in them are all built from seeds. A guest can build every static thing locally, so only what changes has to be sent.
- **Time acceleration and pause are built in** (the F key, and the pause menu stops the simulation).
- **The save is one player's.** `SaveGame.capture` writes 43 sections mixing world state and the one player's state.

## Architecture

### Roles

- **Host:** runs the authoritative world. It plays as a local player as well, with no network in between for itself.
- **Guest:** builds the static galaxy locally from the seed, keeps a replicated copy of its own system only, uses lightweight prediction for manual flight (and host-authoritative interpolation for autopilot/warp), and sends inputs and requests.
- **Dedicated server (later):** the host's code with no local player, started from the existing headless mode.

The host and guests run the same game. Which code paths are active depends on the role.

### Transport

Steam is out. The Steamworks SDK and Valve's relay network are for games
released on Steam. Valve's open-source GameNetworkingSockets works without
Steam, but has no relays or NAT traversal.

**Plan:**
- **Library:** the `renet` Rust crate over UDP, from `engine/lib/phx`. It provides connection management, encryption and authentication tokens (the netcode protocol), and both reliable and unreliable channels.
- **Lua access:** exposed to Lua through `luajit-ffi-gen` like other engine APIs.
- **Hosting:** the host listens on a configurable port (default 27900). UPnP port mapping (the `igd-next` crate) is tried automatically, and the lobby shows whether it worked. The documentation points players to Tailscale or ZeroTier when the port cannot be opened.
- **Joining:** by `address:port`, plus an optional world password.
- **Channels:**
  - `input`: unreliable, sequenced. Guest to host, once per tick.
  - `snapshot`: unreliable. Host to guest, entity states, delta-compressed against the last acknowledged snapshot.
  - `events`: reliable, ordered. Spawns, despawns, weapon fire, hits, explosions, notifications, chat.
  - `rpc`: reliable, ordered. Requests and replies: dock, buy, sell, fit, accept contract, mail.
  - `bulk`: reliable, chunked. World snapshots for joining and for guests' backup copies.
- **Handshake:**
  1. The guest sends the game version and a line-ending-normalized (`\r\n` → `\n`) content hash (scripts plus `res/data`). A mismatch is refused, with the reason shown (with a dev override flag for local testing).
  2. The guest sends its private `secretAuthToken`: a random 128-bit key made on first launch and kept in the user's settings folder. The host maps `secretAuthToken -> publicPlayerId` and never shares `secretAuthToken` in player lists or guest backup saves, preventing impersonation.
  3. The host checks the password and the 10-player limit, then sends the world header: seed, settings, `simTime` and the public player list.

### Fixed tick

- **Simulation:** the host steps the simulation at a fixed 30 Hz (`Config.game.coop.tickRate`), with an accumulator, instead of using the frame's `dt`.
- **Render interpolation:** `RigidBody` transforms and the chase camera store `prevPos`/`prevRot` and interpolate by `alpha = accumulator / FIXED_DT` each render frame so 30 Hz simulation feels smooth on 120–144 Hz monitors.
- **Single player:** uses the same fixed step and interpolation. This prevents two code paths, and is done first, before any networking.
- **Snapshots:** sent to guests at 20 Hz (`snapshotRate`). Nearby entities are in every snapshot; far ones less often.

### Several live systems: `SystemContext`

This is the largest refactor, and it comes before any networking. A
`SystemContext` holds everything that today exists once for "the" system:

- The system's ID and its seed.
- Its own `Registry` instance (with `Entity._registry` back-pointers so `entity:get()`/`add()`/`remove()` route to the entity's owning context instead of global `Registry.Instance`) and its own `Physics` world.
- Its `NpcSystem`, including its `MiningField`.
- The per-system state of every manager that currently keeps it in module tables:
  - ResourceZones' zones;
  - SalvageSites' sites, ship wrecks and anything vanishing;
  - UnstableAnomalies;
  - AsteroidFields and the spawned rocks of AsteroidFieldSystem;
  - Attrition orders;
  - the BountyBoard and ContractBoard state that belongs to a system;
  - MarketEvents for the system;
  - the system's stations and their docks.
- The players currently in it.

The world-level state stays single:
- the galaxy;
- GalaxyEconomy (the ledgers of the systems that aren't live);
- Polities;
- the persisted tables of the managers (`persisted`, `stowed`, the battle list);
- the players' records.

**How managers change:**
- Each manager with per-system state gets a `context` argument, or keeps that state in `ctx.state[ManagerName]`.
- `enterSystem` and `clear` become `openSystem(ctx)` and `closeSystem(ctx)`.
- Code that reads "the current system" reads `ctx.systemId`.
- Code that reads "the player's position", such as asteroid and site streaming, sensor ranges, discovery and NPC spawn radii, reads the set of player ships in the context. Streaming uses the union of their ranges.

**When a system goes live or idle:**
- **Going live:** the first player is arriving (jump, gate, wormhole, join or respawn). The host builds the context: it takes the system's ledger from GalaxyEconomy (`dropSystem` for that ID), populates NPCs and opens the managers. This is what the jump path does today, per system.
- **Going idle:** the last player has left. Managers write their persisted state, the context hands its stations back to GalaxyEconomy (`seedGalaxy` for that ID), and the context is destroyed.
- **Background updates:** GalaxyEconomy and `Polities:tick` skip every live system, not just one (`currentId` becomes a set).

**Stepping:** every context steps on each tick, one after another. Two
contexts share no entities, so later they can step in parallel on the Rust
side (physics, steering and sensors already live there).

**Performance:**
- Ten full systems is the worst case, and all Lua AI/economy/GC shares a single LuaJIT VM. A milestone in phase 5 measures both average tick time and **p99 tick / Lua GC pause** against the 33.3 ms (30 Hz) budget.
- The levers are already known: NPC steering, sensors, asteroid grids and light transforms are in Rust, and per-system timers exist.
- **Cheap docked mode:** when every player in a live system is docked, the context drops to a 1–2 Hz economy-only tick (pausing physics and NPCs) until someone undocks.

### Players

A `Player` record replaces the singletons. It holds:
- identity: `publicPlayerId` (mapped host-side from private `secretAuthToken`), pilot name and the faction the player belongs to;
- the active ship entity and the context it is in;
- the docked station;
- wallet, cargo, fleet, reputation and its calm timers, professions, recipes, factories, stations, forces, faction, infamy and renown, academy, insurance, survey log, personal contracts and bounties, home station, and last dock.

**How the code changes:**
- `Meridian.playerShip`, global `Meridian.*` lookups, and the singletons are replaced by lookups by player/context.
- **Host:**
  - Gameplay code runs for one player, `game:player(id)`. A function that used `self.playerShip` takes a player.
  - Events that need a player, such as a kill or a contract step, name the player who caused them.
- **Guest:** keeps one local `Player`, the one the UI draws.
- **Order of work:** this is done one module at a time while the game stays single-player, so each step can be played and checked. The untyped parameter check (`tools/ci/untyped_params.py`) and types for `Player` keep it honest.

### Replication

**Built locally by each guest from seeds, never sent:**
- the galaxy, system layout, planets, moons, belts and asteroid data;
- hull meshes, from the hull spec and seed;
- station models.

**Sent on spawn:**
- the entity's kind, network ID, generation parameters (hull, seed and fit for a ship; archetype and seed for a salvage hulk), faction and owner.

**Sent in snapshots:**
- position, rotation and velocity using `f64`-safe encoding (full `f64` or celestial-anchored coordinates on spawn/keyframes, with compact delta offsets per tick so precision holds at multi-million-km distances and high warp multipliers);
- health, shield and capacitor for entities a guest has targeted or that are near it;
- state flags such as docked, warping, cloaked or firing.

**Sent as events:**
- weapon fire (mount, aim and seed): guests run the existing projectile and beam visuals from the event;
- hits, explosions and deaths;
- loot drops and salvage changes;
- zone depletion;
- notifications and log lines addressed to a player;
- chat.

**Network IDs:**
- A host-side counter, so engine entity IDs never cross the network.
- Each guest maps network IDs to its local entities.

**Who receives what:**
- A guest receives only its own system.
- Within it, snapshot frequency falls off with distance, and anything outside sensor range is left out entirely. Hidden signals stay hidden during live play, so the scanning game holds.

**The guest's own ship (hybrid prediction):**
- **Manual flight:** lightweight kinematic prediction from the guest's inputs with smooth error blending toward host snapshots (no full Rapier world rewind/replay).
- **Autopilot / Orbit / Warp:** guest sends high-level orders (`orbit`, `warpTo`, `dock`); the host runs Autopilot/TravelDrive authoritatively and the guest smoothly interpolates its ship along the host's snapshots.
- **NPCs and other players:** drawn about 100 ms behind, interpolated.

**Combat:**
- The guest sends what it intends to fire. The host decides hits, as it does today (the hit-roll RNG is already on the simulating side).
- The guest plays its own muzzle effects at once, so firing feels immediate.

**Docked screens and other UI:**
- These become requests and replies over `rpc`: market, fitting, contracts, industry, the faction screens, mail and trade.
- While a guest is docked, the host pushes that station's market and board state to them, and updates it when it changes.
- Every request is checked on the host (including graceful rejection/partial fills if another player buys the same market lot first), which also stops a modified client from cheating.

**Bandwidth estimate:** 200 entities in a system, at ~32–48 bytes on delta/keyframes, at 20 Hz with delta compression and falloff by distance comes to roughly 40–80 KB/s per guest, or under 750 KB/s of upload for a host with nine guests. Phase 8 measures it.

### Saves

**The host's save:**
- `world`: every section that isn't per player, as today.
- `players[publicPlayerId]`: each character's sections, which move out of the top level (with `secretAuthToken` kept host-only in a separate auth map).
- The schema version goes up once, for the new layout.
- Offline players' holdings keep running, because the world keeps running: factories and outposts already work this way when the player is elsewhere.
- An offline player's ships stay docked where they were.

**Backup copies for guests (trusted-friends model):**
- Sent on a **staggered 10-minute timer** and on **clean host quit** (not on every dock/jump, avoiding upload spikes).
- Contains a compressed copy of the world and players for clean split-offs, with all `secretAuthToken` entries stripped.
- The guest keeps the latest copy for that world, under the world's ID.

**Splitting off:**
- Available any time from the guest's menu, and offered automatically when the host quits or the connection is lost.
- It makes a new single-player save from the latest copy: the world, plus the guest's character as the player.
- **Other players' factions:** converted into **autonomous NPC polities** (keeping their claimed systems, patrols, and outposts alive as rivals or allies). Unaligned players' standalone outposts and factories become abandoned salvageable structures.
- **One-way:** that save never syncs back to the host.

**Rejoining after a split:**
- The guest connects to the host's world as before and gets the host's stored character.
- Their single-player save is untouched.
- Because the host's copy always wins, nothing can be duplicated across the two.

### Sessions

- **Host:** "Host co-op" from a loaded or new world sets the port, password and damage-between-players setting.
- **Guest:** "Join" takes an address and a password.
- **Joining:**
  1. The guest receives the world header and builds the static galaxy.
  2. It receives its character and its current system's state.
  3. It arrives docked at its last dock.
- **A guest disconnects (combat-aware linger):**
  - **Docked:** the character is simply stored.
  - **Mid-jump:** the jump completes and the character is stored docked at the destination station.
  - **In space, in combat** (damaged or fired within the last 30 s): drops out of warp immediately and coasts for 30 s (`Config.game.coop.lingerSeconds`), so leaving does not escape a fight; if destroyed, it counts as a normal death, otherwise stored docked at last dock.
  - **In space, out of combat:** safely removed immediately and stored docked at the last dock.
- **The host quits:** guests see "The host ended the session" and are offered the split-off from their latest copy.

## Gameplay in co-op

### Time
- **No pause:** opening any menu leaves the world running. The pause menu becomes a menu that doesn't pause in co-op.
- **No time acceleration:** the F key does nothing in co-op.
- **Mechanics that relied on fast-forward:** the waits for production, research and repairs are already in game time. Check whether any is too long without acceleration, and list them for tuning.

### Damage between players
- **Off (the default):** shots pass through other players' ships, and area damage skips them.
- **On:** a player hit counts as an attack on that player. It sets the attacker Wanted in lawful space by the same rules as attacking an NPC of a neutral faction. A player kill drops the victim's wreck and loot as usual.

### Death
- The same single-life rules as single player, per player: respawn at the home station, and the wreck holds the loot.
- The world carries on for everyone else.

### Factions
- **Founding:** `PlayerFaction` becomes one record per player-founded faction, so any player can found one.
- **Membership:** players can join one: an invite, then acceptance. A faction has a founder and members; to start with, only the founder can claim systems, set doctrine and take research.
- **Polities:** a player faction is a polity as now, so `Polities` gains several player polities instead of one fixed `PLAYER_POLITY_ID`.
- **The Black Flag:** the pirate path works the same way, so several players can each have one, or share one.

### Groups, contracts and bounties
- **Groups:** players form a group by invite (at most 10, everyone in it). A group is for sharing and for each other's markers on the HUD and map.
- **Sharing a contract or bounty:** the holder can share it with their group.
  - Progress from any member counts toward it.
  - The reward and the standing gain are split evenly among the members who are in the group when it completes.
- **Unshared:** stays the holder's alone.

### Threat scaling
- **Pirates:** for a system with `n` players, the pirate role counts are multiplied by `1 + scale * (n - 1)`, with a cap (`Config.game.coop.threatScale`, `threatCap`).
- **Bounty targets:** escorts scale the same way.
- **Peaceful systems:** hostility 0 is unchanged.

### Trade between players
- **Mail:**
  - From any station, a player can send credits or items to another player.
  - What is sent arrives in the recipient's home station hangar after a short delivery delay (`Config.game.coop.mailDelay`).
  - Items are taken from the sender's hangar at the station they are docked at.
  - The recipient sees a log line and a mail entry.
- **Trade window:**
  - When two players are docked at the same station, one can invite the other.
  - Both put in items (from that station's hangars) and credits.
  - The window stays open until both confirm the same contents; any change undoes both confirmations.
  - The host swaps both sides in one step.
- **Jettisoned cargo:** works as now, so anyone can scoop it.

### Chat
Text chat goes over `events`, in two channels: all players and the group.

## Order of work

Each phase ends with something that can be played. Phases 0 and 1 need no
networking, so single player benefits and stays playable throughout.

0. **Fixed tick & render interpolation.**
   - Step the simulation at 30 Hz with an accumulator; add `prevPos`/`prevRot` interpolation on `RigidBody` transforms and the chase camera.
   - Done when single player looks and plays identically at 60–144 Hz.
1. **Players and system contexts.**
   - Add `Entity._registry` back-pointers so `Entity` methods route to their owning `Registry` instance.
   - Make the `Player` record and move the singletons (plus `Meridian.*` global lookups) into it.
   - Make `SystemContext` with its own `Registry` and `Physics`, and move the managers' per-system state into it (including cheap 1–2 Hz docked-only mode).
   - Turn the single-system steps (GalaxyEconomy drop and seed, `Polities` current ID) into steps over a set of live systems.
   - Done when a debug option keeps two systems live in single player, with the second one's NPCs and economy running while the player is in the first. Lint, type checks and the economy sim still pass.
2. **Transport and sessions.**
   - Integrate `renet` and expose it through the FFI.
   - Build the host, join and lobby screens, the handshake (version, line-ending-normalized content hash, `secretAuthToken -> publicPlayerId`, password, limit), chat, and a test transport that runs in one process over loopback.
   - Done when two copies of the game connect and chat.
3. **Flying together.**
   - Replicate ships in one system: spawn and despawn, `f64`-safe delta snapshots, interpolation, lightweight manual-flight prediction, and host-authoritative autopilot/warp.
   - Done when two players fly in the same system and see each other and the NPCs move smoothly, at 150 ms of simulated latency and 2% packet loss.
4. **Fighting and working together.**
   - Weapon events, hits, deaths and respawn.
   - Mining (belts, moons, planets), gas and radiation zones, salvage, loot, and NPC threat scaling.
   - Damage between players and its host setting.
5. **Stations and different systems.**
   - Docking, plus requests and replies for the market, fitting, industry, contracts and faction screens.
   - Jumps, gates, warp and wormholes with each player in their own system. Contexts go live, drop to cheap docked mode, and go idle as players come and go.
   - Done when the performance milestone passes: 10 players in 10 systems hold 30 Hz (including p99 tick & Lua GC pause budget) on the target host machine.
6. **Per-player play.**
   - Factions with membership, groups, shared contracts and bounties, mail, and the trade window.
7. **Saves.**
   - The host's save with player sections (keeping `secretAuthToken` host-only); staggered guest backup copies.
   - Split-off (converting other players' factions into autonomous NPC polities) and rejoining after a split.
   - Combat-aware disconnect/linger rules; the host quitting.
8. **Hardening.**
   - A bandwidth and performance pass at 10 players.
   - Bot guests: headless clients that fly, fight, mine, dock and trade.
   - Soak tests with simulated latency and loss.
   - A security pass: every request checked on the host, and rate limits.
9. **Dedicated server.**
   - Host code with no local player, started from the headless mode, with a config file for the port, password and world.

## Testing

- **Loopback:** a transport in the same process, so the host and guests run in one test.
- **Bot guests:** headless guests driven by scripts, from the headless mode, to fill a world to 10 players without 10 people.
- **Bad networks:** settings for added latency, jitter and packet loss, on the test transport and as a debug option in game.
- **A replication check:** after a scripted session, compare the host's and a guest's view of every entity within the guest's range.
- **Existing checks:** the economy and combat sims keep passing at every phase.

## Risks

- **Size of the player and system refactor.** About 350+ places assume one player, one system, or global `Registry.Instance` / `Meridian.*`. This is most of the work in phases 0 and 1, and it changes code everyone is working in. Do it module by module, with the game playable after each step.
- **Host performance & LuaJIT GC.** Ten full undocked systems at once share one LuaJIT VM and could cause GC mark/sweep spikes beyond 33.3 ms. Cheap docked mode mitigates idle systems; Phase 5 tracks p99 tick and GC pauses explicitly.
- **Host upload.** Nine guests' snapshots (~40–80 KB/s each) plus staggered backup copies could strain slower home uplinks. Backup copies are compressed and staggered on a 10-minute cadence rather than burst-sent on every dock/jump.
- **NAT.** Direct UDP with no relay means some hosts cannot open a port. UPnP, clear error text and the VPN advice are the mitigations; a relay server is possible later.
- **Time acceleration removed.** Some waits may feel long in co-op. Phase 4 lists them for tuning.

## Smaller defaults chosen in this plan (review)

- Default port 27900; UPnP tried automatically.
- Snapshots at 20 Hz on a 30 Hz tick (`f64`-safe delta encoding); guests draw other ships 100 ms behind.
- Docked-only systems drop to cheap 1–2 Hz economy-only mode until someone undocks.
- Combat-aware disconnect: 30 s linger (dropping out of warp) only if in combat within the last 30 s; otherwise safely docked (mid-jump completes to destination).
- Backup copies (with auth tokens stripped) sent on a staggered 10-minute timer and on clean host quit.
- On split-off, other players' founded factions become autonomous NPC polities; unaligned standalone structures become abandoned salvage.
- Only a faction's founder can claim systems, set doctrine and take research.
- A shared contract's reward is split among the group members at completion.
- Mail arrives at the recipient's home station after a short delay.
- Chat channels: all players, and the group.
