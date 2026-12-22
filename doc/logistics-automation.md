# Logistics automation

The end game moves the player from running lines by hand to running a
network. Hired staff keep low and mid tier goods in stock at the player's
own stations, so the player can spend their time building ships, modules
and weapons for the fleet.

## Decisions

| Question | Decision |
| --- | --- |
| What gets made | Hybrid. The build queue pulls through the recipe chain, and learned buffers keep a healthy stock. |
| Raw supply | The player's own crews first, then the market. |
| How it unlocks | Both. The **Logistics** research project unlocks the roles; staff are then hired per station. |
| Scope | Everything except final assembly. The network makes refined goods, components and sub-assemblies. The player presses Build on the ship, module or weapon. Hullworks recipes and recipes that make Equipment are never automated. |
| Buffers | Learned from use: recent hourly consumption × a few hours, with a floor. |
| Lines | The player's own stations only (no fees, no blueprints needed). |
| Station roles | Optional. Refinery, Factory and Shipyard roles, each with a bonus. |
| Hauling | Automation spans stations only once **Pooled Storage** is researched. Before that, each station plans for itself. |
| Queue | One-off orders plus standing orders ("keep N in stock"). |
| Market budget | Ask above a threshold. Small buys happen on their own; larger ones wait in an approval list. |
| Interface | A new **Logistics** tab at the player's own stations. Alerts only for stalls and losses. |
| Staff | Quartermaster, Foremen, Crew chiefs, Security chief. |

## Staff

- **Foreman** (phase 1): runs a number of a station's free lines. Lines the
  player runs by hand are never touched.
- **Quartermaster** (phase 3): one per network. Buys what the network is
  still short of after a grace period, within the budget threshold.
- **Crew chief** (phase 4): sends the station's miners, harvesters and
  salvagers after the raw material that is shortest and available in held
  systems.
- **Security chief** (phase 5): escorts and guards for the network's crews
  and stations; reports losses.

Staff are hired in the Logistics tab at the station they work at, for a
signing fee, and draw an hourly wage. If wages cannot be paid, staff stop
working until they can be, and the tab says so.

## The planner

The planner runs per network about once a minute. A network is one station
before Pooled Storage, and every station sharing the pool after it.

1. **Demand.** Items below their buffer target, plus (phase 2) the build
   queue and standing orders broken down through recipes to raw materials.
   The target is about `recent use per hour × hours`, at least a floor, for
   any item the network has used recently.
2. **Lines.** Free Foreman-run lines are given to the most urgent demand,
   earliest stage first (refining before manufacturing). A recipe whose
   inputs are short pulls that shortfall into demand for its inputs, so the
   chain fills from the bottom.
3. **Raws** (phase 4). Crew chiefs direct miners, harvesters and salvagers.
4. **Market** (phase 3). The Quartermaster buys what is still short. Buys
   over the threshold go to an approval list, with a STALLED alert.
5. **Reasons.** Each stalled item gets a one-line reason, e.g. "Griffin Hull
   waits on Superconductor Coil ← Polymer ← no gas crew".

### Learned use

Every input a line takes at a station counts as use of that item there,
whether the line is the player's or a Foreman's. Use is kept as a rolling
rate per hour (an exponential average over a few hours of game time), so it
follows what the player is building now and forgets what they stopped
building. An item with no recent use has no target, so Foremen never fill
storage with things nobody needs.

## Phases

1. **Logistics project and Foremen.** Lines run on their own toward learned
   buffers at one station (or across the pool once Pooled Storage is
   researched). The Logistics tab shows staff, stock against target, the
   lines Foremen run, and why anything is stalled.
2. **Build queue.** One-off orders, standing orders, and the
   bill-of-materials breakdown into demand.
3. **Network Quartermaster.** Planning across Pooled Storage, market buys
   and the approval list.
4. **Crew chiefs.** Raw supply from the player's own crews.
5. **Security chief.** Escorts for the crews, ambushes off-screen, and the
   loss report.
6. **Staff skills and station roles.** Experience, and the Refinery,
   Factory and Shipyard role bonuses.

## Settled in phase 1

- Staff are hired in the Logistics tab, not the Crew tab: they belong to
  the station's industry, not its ships.
- Wages are hourly, paid from the wallet as game time passes. Staff gain
  rank with the hours they work (phase 6).
- Surplus is not sold on its own. A Quartermaster may sell surplus later.
- A station's staff go with it if the station is ever lost. Outposts cannot
  be lost yet (only their defences can), so this waits for the Security
  chief.
- Nothing the player owns waits for them to come back. Every outpost's
  lines and Foremen run every frame wherever the player is; crews homed in
  other systems work a cycle at a time from their system's own belts; an
  outpost's market keeps trading with its system's miners and traders. There
  is no catch-up for player-owned structures.

## Phase 2: orders

- **Kit orders** are placed in the Logistics tab (NEW ORDER) for a ship,
  module or weapon the station's lines build, with a count. The inputs of
  its recipe times the count are kept on top of the learned stock and pulled
  back through the chain like any shortfall. Kits are served in the order
  they were placed. When everything is in storage the order reads Ready and
  BUILD puts the runs on one of the player's own lines; the order is then
  done.
- **Standing orders** keep at least N of a good in stock, used or not. One
  per good; placing another replaces it.
- With Pooled Storage, the orders of every station in the pool count
  toward the shared targets.
- An order whose input no Foreman can make says why: "yours to build"
  (another ship, module or weapon), "no line here makes it", or "none in
  storage" for raw materials.

## Phase 3: the Quartermaster

- One to a network (a station, or every station sharing Pooled Storage),
  hired in the Logistics tab (QUARTERMASTER) for a signing fee and a wage.
- After each plan it looks at what the network wants that nobody of the
  player's can make: raw materials, goods no line there makes, a ship or
  module a kit needs, or anything at all when no Foreman is hired. Once an
  item has been short for the grace period (5 minutes) it buys the
  shortfall from the NPC stations of its own system, cheapest ask first, and
  has it delivered to storage.
- A buy that costs up to the player's threshold goes ahead. A dearer one
  waits in the approval list with a STALLED alert; APPROVE buys at the prices
  of the moment, REFUSE stops it asking about that item for half an hour.
- Live stations sell off their order books, like any NPC buyer. A system
  not in the scene sells off its stations' shelves as the background economy
  keeps them, so a buy there empties those shelves.
- **Reach.** It buys within 2 jumps (config `courier.maxJumps`), choosing
  by landed price: each station's ask plus a courier fee of 6% of it per
  jump. What it buys in its own system is in storage at once; from further
  off a courier brings it, 3 minutes of game time a jump (ON THE WAY in the
  tab). Goods on the way count as in hand, so nothing is bought twice.
- **Surplus.** With SELLING SURPLUS on (off by default), each round it sells
  what is over twice an item's target, or over 50 of what has none, to the
  stations of its own system that bid for it, never below 80% of the base
  price, paying the system's sales tax. Ships, modules and weapons are never
  surplus.
- **Trade Network** (research, after the Logistics Office): the
  Quartermaster also sells to stations within courier reach (not the
  system in the scene, whose docks trade live). Every buyer is ranked by
  what a unit fetches: its bid less the courier's fee a jump; the best
  first, never under the price floor. Remote sales go by courier
  (`outbound`, saved): the buyer stocks them and pays (less sales tax)
  when they land, a while a jump. What is on its way counts against what
  the buyer still wants.

## Phase 4: Crew chiefs

- One per station, hired in the Logistics tab (CREWS), for the miners and
  harvesters homed there.
- After each plan it sends each crew after a raw material the network is
  short of that the crew can bring in where it works: a miner its system's
  belt ores, a harvester the gas and vents of any system it can go to
  (below) and the salvage of its danger level.
  The shortest first, and crews of a kind shared out among the items.
- A crew it directs deposits at its home station (its own Sell order is
  kept and given back when nothing is wanted, or when the chief is let go).
  Live, a miner seeks rocks of that ore first; off-screen, its cycles bring
  in that ore.
- Own crews first: the Quartermaster waits four times its grace period
  before buying an item crews have been sent after.

### Harvesters travel

- A system's gas fields and radiation vents are known from anywhere
  (`ExplorationData.survey`: the same seed the system is built from).
- A harvester whose home has no gas field, or not what its Crew chief sent
  it after, works the nearest system within `forces.harvester.maxJumps` (2)
  that has, rerouted each payday. The trip out and back
  (`travelPerJump` a jump each way) is added to every cycle; it still
  deposits or sells at home. While away it isn't flown in its home system.

## Phase 5: the Security chief

- **Ambushes.** Off-screen, every work cycle of a miner, harvester or
  trader may be ambushed by pirates, by the danger of the system it works
  (`forces.ambush`: none in safe space, about one ambush in 5 hours of work
  in the most dangerous). An ambushed crew is lost with its cargo unless an
  escort beats the pirates off. Live, crews face the pirates that are
  there. Rolls are keyed to the unit and its cycle count, so settling more
  or less often does not change the outcome. Losses are alerts.
- **The Security chief**, one per station (Logistics tab, SECURITY), sends
  the warships homed there (mercenaries and drones; not those flying with
  the player) with the crews homed there, the most dangerous work first,
  each warship with one crew (`ward`). The posture sets how many go: all,
  half (the default) or none (all keep their own orders, guarding the
  station). It reassigns after each plan, and when hired or the posture
  changes.
- An escorted crew's ambush is beaten off with `1 - (1 - escortCover)^n`
  (n escorts; 75% for one). An escort is lost in 10% of the fights it wins.
- Live, an escort flies around its crew's ship; once that crew is gone or
  out of the scene, it falls back to its own order.
- **The report**: the station's losses (off-screen and live) and ambushes
  beaten off, the last ten. Only stations with a Security chief keep one.
- Outposts themselves are still never attacked off-screen; station guards
  matter where the player is.

## Phase 6: skills and station roles

- **Rank.** Each staff at a station gains experience in game hours while
  actually working: Foremen while one of their lines runs, a paid
  Quartermaster, a Crew chief with crews sent out, a Security chief with
  escorts out. Unpaid staff learn nothing. Ranks: Green, Trained (2 h),
  Seasoned (6 h), Veteran (15 h), Master (40 h). Experience goes with the
  staff: dismissing them (the last Foreman, for Foremen) starts again.
- Each rank above Green:
  - Foremen: their lines run 5% faster.
  - Quartermaster: the courier fee a jump 10% less, for buys and remote
    sales across its network.
  - Crew chief: crews it sent bring in 6% more a cycle off-screen.
  - Security chief: each escort 4% likelier to beat off an ambush (at most
    95%).
- **Station roles.** An own station may be a Refinery, Factory or Shipyard
  (Hullworks recipes): every line of that class there runs 25% faster,
  whoever runs it. The first role is free; changing it costs 25,000. Set in
  the Logistics tab (FOREMEN).
- The staff panels show each one's rank and the hours to the next.
