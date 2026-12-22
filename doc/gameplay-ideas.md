# Gameplay: play styles, what is there, and where to take them

A review of the ways to play Meridian, how complete each is in the
code, what it lacks, and ideas taken from other games. Ratings run ●○○○○
(barely there) to ●●●●● (complete). The plan at the end is the order the work
is being done in.

## Bounty hunter ●●●●○

**There:** a station's bounty board posts named pirates by difficulty --
Petty, Scoundrel, Rogue, Notorious, Marauder, Kingpin -- tougher, bigger and
better escorted up the list (`Config.game.bounties`). A contract builds its
target where it lurks; the HUD's radial guides point the way. A hurt target
runs for a gate and can be chased through it; a contract runs on a time limit
and its target stays within two jumps of the board that posted it (it wanders
on while the player is elsewhere). The kill gives a voucher -- credits,
security standing, commendations -- cashed on docking at any station not a
pirate's, lost with the ship. The wreck drops Mk II fittings; commendations
buy them at the requisitions. A target that gets away or kills the player
comes back a tier up (a nemesis); renown (from Bloodhound) sends revenge hunters.

Out of earshot a target is only its last sighting, which ages (stations,
patrols and gunfire report it); in earshot it is a signal to scan down
(doc/script/sensors.md). A pulse finds it faster, but it hears the pulse and
goes quiet.

**Missing:** the targets fight like any pirate (a tier adds hull and escorts,
no tactics).

**Ideas:**
- Signature abilities by tier: a cloak, decoys, calling for help, a
  reinforcement wave at half hull (Monster Hunter: each hunt its own fight).
- A wanted poster: a line of story; a bonus for bringing one in disabled
  (Elite's and Cowboy Bebop's bounties).

## Hauler and trader ●●●○○

**There:** a real order-book market (`MarketSystem`): stations post buy and
sell orders from what their lines need and hold; the player takes the market
or places limit orders (broker's fee, sales tax). What was last seen of other
markets within reach (`MarketIntel`, the Nearby tab's best spreads, with their
age). The other systems' economies run in the background (`GalaxyEconomy`), so
prices move. NPC traders and miners move goods and prices. Cargo by mass; a
hangar at every station used.

**Since added:** station contracts (the Contracts tab, `ContractBoard`):
courier runs of sealed cargo against a deposit, up to two jumps away, and
procurement of what a station's lines use, on deadlines, for credits and
standing; on the HUD, the HUD's guides and the galaxy map. Market events
(`MarketEvents`): a refinery fire, a mining boom, a supply crisis, pirate
raids -- for twenty minutes or so a system's stations value a few goods at
up to two and a half times (or under half) the usual, posted as news and
listed on the Nearby tab. Price history (`PriceHistory`): every station's
price for every good, a sample a minute for the last ninety, charted on the
market tab (PRICE HISTORY), with the events moving it.

**Missing:**
- Events move prices, but the stations' stock does not answer them yet (a
  fire does not empty the shelves; NPC traders do not chase a spike).
- No risk on the lanes: a loaded ship is no more interesting to pirates.
- No hauler's progression to speak of (big holds against fast runners), no
  way to see a market without having been there.

**Ideas:**
- A station requests board: courier runs, procurement ("buy and deliver"),
  passengers or data, with deadlines and collateral.
- Market events: a refinery fire, a mining boom, a famine -- a few minutes of
  shortage or glut, posted as news (X4, Elite's system states).
- Price history, kept and graphed, so a spike reads as one.
- Lane risk: pirates go for loaded haulers (more cargo value, more interest),
  which is what escorts are for.
- A market-scanner module reaching further (`MarketIntel:setRange` is there).

## Miner ●●●○○

**There:** the mining laser on a weapon mount, in cycles (a Mk II, faster);
the survey scanner reads what a rock holds; rocks have ores and yields that
run out; ores vary by system; NPC miners compete and stock the stations;
pirates lurk in the belts; mining outposts deploy on a belt.

**Missing:** the loop is target, cycle, haul, sell -- few decisions; no rare
ore worth a trip; no mining hulls or ore holds; mining at scale is hauling.

**Ideas:**
- Rare deposits only a survey shows, sometimes guarded.
- Tuning the laser to an ore for yield, or overloading it for speed at the cost
  of heat (EVE's crystals; Deep Rock's weak points).
- Belts that deplete and refill, NPC miners racing the player.
- Hired haulers collecting from an outpost (the forces system can carry them).
- Mining contracts: "deliver N of an ore", rare ores at a premium. (Done:
  the Contracts tab; an ore this system lacks pays the rare premium.)

## Industrialist ●●●○○

**There:** the EVE-like factory screen -- blueprints, materials against the
hangar, runs; lines to rent at stations (the station takes a cut); the
player's own outposts with free lines and their own market that NPCs trade
on; a workforce (no hands, no running lines); work done while away; 59
recipes in a supply chain.

**Missing:** no blueprint progression (everything known from the start), no
research or quality; set and forget, no logistics puzzle; industry makes
nothing better than the base kit, so it does not feed combat.

**Ideas:**
- Blueprint research: material and time efficiency (EVE).
- Industry contracts: a station orders products (the requests board again).
- Reverse-engineering a Mk II prize into a blueprint -- bounties feed industry
  (Starsector's blueprint drops).
- Outpost upgrades: lines, storage, defences, visible growth (X4 stations).

## Mercenary and escort ●●○○○

**There:** mercenaries hired and drones launched guard or patrol the
player's outposts (wages, damage kept across jumps); NPC guards escort pirate
merchants.

**Since added:** escort contracts: a named trader runs to another station or
out through a gate, keeping pace with the player (at warp speed too) and
waiting while they are away; pirates ambush it on the way and hold it up
until beaten off. Paid on arrival; lost with the trader or by leaving the
system.

**Missing:** no defence of a station or outpost, no belt to clear; escorts
stay within one system.

**Ideas:**
- Escort contracts: a named trader or convoy runs a route, possibly over
  systems; pay on arrival, less for losses; pirates ambush at gates and belts
  (Freelancer; Elite's wing missions). NPC trader runs, gate exits, guard
  behaviour and contracts that last across systems are all there already.
- Defence contracts: hold a station or outpost against waves for some minutes.
- Security work: patrol routes, inspections, a rank with security (Elite's
  faction work; X4's police licence).

## Outlaw ●●●○○

**There:** hail a targeted cargo ship (H) and demand its cargo: it gives in,
runs or fights by how outmatched it is. What is taken from a lawful ship is
hot for half an hour; no market buys it. Crimes heat up the system they
happen in (`Wanted`): one star and security shoots on sight and stations
fine you on docking, three and they refuse you and send hunters; heat cools
with time, faster away. Security scans holds and confiscates hot goods and
contraband. In contested and lawless systems a station may secretly be a
pirate hideout, found by coming close, by earning the pirates' trust, or by
following its ion trails and leads and scanning the suspects
(crimes raise it). It docks the wanted, and has a fence (hot goods at 60%,
contraband bought and sold, a bribe that clears every record) and a job
board: raids on traders, hits on security captains, smuggling contraband
into lawful space.

Stolen goods are hot per unit, with the hold or hangar they are in: honest
goods of the same kind are never held back, and moved goods stay hot. A
smuggler's hold (40 t, or 250 t on a large hull; sold by the fences) hides
that much from a scan, the goods worth most a tonne first.

**Missing:** boarding a disabled ship; contraband prices that vary by
system; the player's own bounty on the boards, with NPC hunters.

## Flying in gravity wells

Every star, planet and moon has a well (`GravityWellSystem`, tuned in
`Config.game.gravityWells`). Gravity and interdiction act on the player's
ship only, and NPCs never warp. What the player gets in a well:

- **A gentle pull** toward the body: a share of the ship's own forward thrust
  (moon 10%, planet 22%, star 35% at the surface, never over 40%). It falls
  with the square of the distance and fades out just above the surface, so a
  ship left alone settles into a low hover instead of falling in. The HUD
  shows how hard it pulls.
- **Hold position** (Backspace): cancels the pull, so the ship hangs where it
  is and moves with the body. This is for mining, scanning or waiting over a
  planet.
- **A slower drive:** the speed caps were already there. The charge time also
  grows with depth (up to 1.8x at a moon, 2.6x at a planet, 3.5x at a star).
- **Interdiction:** a hostile armed ship that can see you within 30 km stops
  the drive from charging or pulls you out of warp. This only works while you
  are at least a quarter of the way down a well, so climb out first or fight.
- **Sensor masking:** deep in a well, NPCs detect you at up to 55% shorter
  range. Ships deep in a well are also harder to pick out on the player's
  sensors, because the well adds to their background noise.
- **Reading a well:** a HUD status line gives the well, its depth, the drive
  cap and charge time here, the pull, and how far ahead open space begins.
  The system map rings each well's edge in blue and its interdiction depth
  in red. Crossing an edge plays a low tone, deep in a well a slow thrum
  sounds, and the edges of the view darken with depth.
- **Hazards:** a star still burns ships near it (`StarHazard`). Radiation
  anomalies are harmless in their outer band, and only their core drains
  shields, so every rare resource can be harvested without damage. The core
  is only for a better yield.

## Styles not there yet

- **Pirate / outlaw:** now there (see above).
- **Explorer:** signals found by scanning and pulsing (`SignalTracker`), survey
  scanner, gas clouds, radiation anomalies, salvage sites (`ResourceZones`,
  `SalvageSites`), unstable anomalies analysed for their stability and far
  side are in; deeper charting & jump-drive-only systems remain future work.
- **Salvager:** wrecks, derelicts, abandoned station ruins, encrypted caches,
  and the Tractor Beam Mk I tool are in; an autonomous NPC salvager role and
  blueprint-fragment reconstruction remain future work.
- **Smuggler:** contraband, scans at security stations, fat margins in
  lawless space (Escape Velocity, Freelancer).
- **Passengers:** VIPs and refugees on a deadline; cabin modules (Elite).
- **Fleet and station tycoon:** the forces and outposts are the start of an
  X4-style empire: hired ships trading and mining on their own for the player.

## Economy & NPC Simulation — Next-Tier Ideas (Medium Effort)

**Recently wired in:**
- Real inter-station NPC cargo hauling (`Think.lua` + `Transport.lua`): traders
  pick profitable or `Attrition`-urgent routes, remove stock at the source, carry
  it in `npc.manifest`, and deliver at the destination (including player outposts).
- Archetype-matched station industry & scale (`ProductionSystem:assign`,
  `WorldAndScene`, `PlayerFactories`): larger structures run more lines, keep
  larger standing crews, and rent more player factory bays (`tradeHub` 7–8 lines
  / 5 rentable, `shipyard` 7–8 lines with 2 hullworks / 6 rentable, `refinery`
  6–7 lines / 4 rentable, `hideout` 6 lines / 3 rentable, `outpost` 3–4 lines /
  3 rentable).
- Profit- & demand-driven station crafting (`ProductionSystem` + `GalaxyEconomy`):
  idle lines evaluate live local margin, `Attrition` rebuild orders, internal
  supply-chain input urgency, and shelf fill ratios; unprofitable well-stocked
  lines pause without wasting Workforce; active candidates claim crew & shared
  inputs in priority order; major structures (`tradeHub`, `shipyard`, `hideout`)
  include a **Flex Assembly Bay** that dynamically re-tools toward high-margin
  or `Attrition`-demanded recipes.
- Closed crafting loops: `Bio-Synthesis Vat` (Nitrogen -> Biomass) and
  `Proton Condensate Isotope Enrichment` (Helium -> Proton Condensate), plus `zones.toml`
  harvested gases/exotics verified in `tools/data-check.lua`.
- Reactive NPC behavior: lawful haulers & miners broadcast distress calls that
  pull nearby Security/Mercenary interceptors; miners prioritize high-demand ores
  and high-paying docks; marauding pirates prioritize loaded cargo ships.
- World-driven `MarketEvents` (real `Attrition` losses -> raids, full silos ->
  boom; fires slow affected factories; events boost relevant NPC traffic) and
  cross-gate regional trade flow in `GalaxyEconomy`.

**Medium-effort ideas to build next:**
- **Player-owned autonomous traders & miners:** Extend `PlayerForces` and
  `Think.lua` (which already dispatches player patrol ships via `npc.assignment`)
  with `mine` and `trade` assignments so player-owned ships haul ore/goods
  between stations, player factories, and player outposts on their own.
- **Dynamic system security & hostility drift:** *(Started: realms and clans
  hold systems with a control that drifts with raids, purges and the
  player's kills, and sets the hostility; see doc/script/factions.md.)* Track sustained pirate losses
  vs. unchecked raids per system so heavy player/security patrols gradually
  stabilize a Contested system toward Guarded, while neglected lanes degrade
  toward Lawless — dynamically shifting traffic, prices, and hideout activity.
- **Competing regional factions & corporations:** *(Started: procedural
  realms and pirate clans with territory and per-faction standing; still to
  come: treasuries, realm rivalries, liveries.)* Expand `Factions.lua` beyond
  the 4 static teams (`player`, `security`, `trader`, `pirate`) into named
  regional corporations/factions with treasuries, station ownership, trade
  rivalries, border skirmishes, and faction-specific ship liveries/contracts.
- **Autonomous NPC salvagers:** Add a `salvager` role in `res/data/npcs.toml`
  with a `Salvaging` job that visits post-battle wrecks and `SalvageSites`,
  strips components, and feeds `Hull Scrap` / `Salvaged Electronics` back into
  station markets and rebuild orders.

## The plan

1. A contract framework (from the bounty board's: saved, timed, across
   systems, on the HUD and the maps, a payout) with **courier and procurement
   contracts**.
2. **Escort contracts** on it.
3. **Mining contracts** on it.
4. **Market events**, and **price history** kept per item and station and
   graphed on the market screen.
5. **The outlaw path** (its design to be agreed first).

Then, by value for the work: signature abilities for the bounty tiers,
blueprint research and reverse-engineering Mk II prizes, player-owned autonomous
traders/miners, dynamic system security drift, and competing regional factions.
