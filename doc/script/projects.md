# Projects: design

A **project** is a goal someone has set themselves, the way they mean to reach it, and what happens
when it is reached. The same structure serves the player and the AI, a single captain automating
their own work and a faction delegating work down its ranks: a project that cannot be done in one
step is broken into smaller projects, until the smallest are things a ship can simply go and do.

This follows the community design thread (Flatfingers, BFett, 0111narwhalz, IllustrisJack): a project
is *a type, a target, a condition and what comes next*; a **project manager** watches conditions and
carries out consequences; decomposition picks among ways to reach a goal ("mine ore, buy ore or steal
ore") by cost and character; and the first version is a fixed set of project types defined as data,
like items and recipes, not a scripting language. A node editor or a task language can come later on
the same structure.

## What exists to build on

- **Atomic work** already exists: a captain's jobs (`EconomyAgentSystem`): trade, mine, salvage,
  patrol, sweep, defense, escort, raid, park. These are the leaves projects end in.
- **Contracts with pay** exist: the job board posts offers (freight fees, patrol and sweep pay,
  escorts) that any fitting captain may take, paid from the poster's account.
- **Planning** exists: captains choose jobs by score in a worker (`JobPlanner`), weighing travel,
  profit and danger.
- **Escrow and accounts** exist (`AccountManager`), with a ledger per category.

What is missing is the layer above: someone wanting an outcome (a station supplied, a fleet built, an
area secured, a rival weakened), working out the steps, paying for them, and following them through.

## The parts

### A project

A project (`ProjectComponent`, an entity of its own) holds:

| Field | Meaning |
|---|---|
| `kind` | A `ProjectDefs` id: what is wanted (below) |
| `owner` | Who wants it (a person, or a faction through its leader); pays for it |
| `target` | What it is about: a station, an item and quantity, a place, a ship, a faction |
| `condition` | When it is done (a predicate, below), and when it has failed (`failIf`, a deadline) |
| `method` | The way chosen to reach it (one of its kind's methods), once planned |
| `children` | The sub-projects the method made, in order or side by side |
| `budget` | What the owner set aside for it; escrowed, spent by its children and contracts |
| `next` | A project to start when this one is done (a loop: "then do it again", or the next step of a plan) |
| `takers` | Who may take its contracts: `own` (the owner's ships only), `allied` (the owner's faction and its allies), `anyone` (any captain not hostile to the owner; the default) |
| `status` | planning, active, waiting (on children), done, failed, cancelled |

### Project kinds (`ProjectDefs`)

Data, like recipes. Each kind names its target, its done-condition and its **methods**: the ways to
reach it, each with what it needs and what it costs. The first set:

| Kind | Target | Done when | Methods (cost estimate) |
|---|---|---|---|
| **Supply** | station, item, quantity | the station holds the quantity | buy and haul (market price + freight), mine (if the item is mined; ore value + time), produce (if a station of the owner makes it: inputs) |
| **Acquire** | item, quantity, delivered to an owner's hold or station | the quantity is held | as Supply (it is Supply to the owner's place) |
| **Build ship** | a hull and role, at a shipyard | the ship exists, crewed | order at a shipyard (the hull plus its modules and guns); or Supply its parts to the owner's shipyard |
| **Fleet** | a role and a count | never by itself: it keeps the count (standing) | Build ship, one at a time |
| **Battle group** | a station and a group (`BattleGroupDefs`) | never by itself: it keeps the group (standing) | muster: assign the owner's free ships of its kinds, Build ship for the rest, one at a time |
| **Secure** | an area (a station or a hotspot) | its danger below a level for a while | own fighters (assign), hire (post a sweep / defense contract) |
| **Escort** | a ship and its route | the ship arrives (a ship with no captain's job, the player's: a set time) | own fighter, hire (escort contract) |
| **Rescue** | a ship under attack | nobody attacks it any more | hire (a rescue contract, paid to whoever saved it) |
| **Destroy** | a ship or a station | it is gone, or taken over ([surrender](surrender.md)) | own fighters, hire (a destroy contract with an escrowed bounty) |
| **Explore** | a region | it has been seen | own scout, hire |
| **Build station** | the station's site | it is a working station | build with drones: Supply its goods, the owner's drones build ([construction](construction.md)) |
| **Expand station** | a station and a recipe | the module is a size larger, or added | as Build station, the goods gathered beside the station |
| **Hire ship** | a station or a site, and a job (`Contractors.Jobs`) | the work is over | send a ship: one from outside comes, works, is paid as it does and leaves; one lost is replaced ([construction](construction.md#hired-ships)) |
| **Commission** | a captain, their rank and what they are owed | never by itself: until they resign or are discharged (standing) | serve: carry out the admiral's orders for the owner's pay ([careers](careers.md#in-a-realms-service)) |
| **Photo** | station, subject (`PhotoSubjectDefs`), the thing when it is one | a picture is handed in | post a photo contract |

Steal (raid for cargo) is a method of Acquire open only to owners whose character allows it (the
marauders, and captains with low lawfulness, once traits have it).

### Decomposition

A project in `planning` asks its kind's methods for a plan: each method says whether it can be used
now (its needs met: a shipyard exists, the owner has fighters, the item is mined somewhere) and what
it would cost (credits and time, from the same numbers the job planner uses). The owner picks the
cheapest usable method, leaning by character (a cautious owner prefers hiring to risking its own
ships; an aggressive one the reverse). The method then makes its children:

- **sub-projects** (Build ship makes Supply projects for missing parts), planned the same way,
  depth first;
- or **leaves**: a **contract** on the job board (taken by any captain the project's `takers` allows,
  paid from the project's escrow on completion) or an **assignment** of one of the owner's own ships
  to a job.

A method that turns out impossible (its contract unfilled past a deadline, its ships lost) fails its
child; the parent then tries its next-cheapest method, and fails itself when none is left. This is
the "I can't do this now because I need X; here is how I get X" of the thread, kept depth first with
unexplored branches left unplanned.

### The project manager (`ProjectSystem`)

Watches conditions and runs consequences, so nothing polls by hand:

- A **condition** is a data predicate over the world (`ProjectConditions`): `StockAtLeast(station,
  item, n)`, `Exists(entity)`, `Gone(entity)`, `After(time)`, `Calm(station or spot, level, forS)`,
  `Seen(target)`, `Escortable(entity)`, `Saved(target)`, combined with `All`, `Any` and `Not`.
- A **consequence** runs when a condition turns: release escrow to whoever earned it, refund the rest
  to the owner, mark the project done or failed, wake its parent, start its `next`.
- Events the world already sends (a ship destroyed, docked, a sale) can turn conditions at once
  (`DamageEvents`, docking phases, the ledger), so a "destroy" bounty pays the moment its target dies.
- Every credit move of a project names it (`AccountNote.project`: the escrow put in, paid out or
  given back), and `ProjectManager:onPaid(listener)` hears each payment out of a project's escrow
  (to a contractor, or spent on ships), which the player's project reports book.

### Who makes projects

- **Factions** (first): a faction looks at its needs every so often and keeps one project per need:
  a Fleet project to keep its defense fleet at what its budget pays for (replacing today's fixed rule
  in `SpawnerSystem`), Supply projects for its stations' inputs that run short (today's freight fees
  become the contracts of those projects), Secure projects for its hotspots (today's sweeps and
  defense jobs become their contracts).
- **Captains**: an independent captain with savings of `saveShips` times a ship's price, fewer than
  `maxShips` ships and none on order sets a Build ship project for another of the kind it flies
  (`CaptainProjectSystem`): it grows into a small company, its new ships beside the shipyard, crewed
  by its employees. Its standing project ("earn a living") is still what the job
  planner does now; a captain with savings may set a Build ship project to grow into a small company.
- **The player** (later, with BFett's Projects screen): the same kinds, chosen from drop-down lists
  (kind, target, condition, method, next), the player's ships assigned or work posted as contracts.

**Photo** projects come from `PhotoProjectSystem`: 30 s after the player's ship appears and every 10
minutes then, one station the player knows that is not hostile commissions a picture, at most two open a
station and no subject twice. The fee is 400 times the subject's rarity, at most a fifth of the station's
money (none under 100). It lapses after an hour, or when its client or subject is gone. See
[photo commissions](missions.md#photo-commissions).

## Steps

1. `ProjectDefs` (the kinds above as data), `ProjectComponent`, and `ProjectSystem` with conditions,
   consequences, escrow and `next`; a debug listing of projects in the economy sim summary. Done
   (`Economy/ProjectsTest` checks the manager).
2. Decomposition for **Supply** (a haul contract on the job board: a fee a unit delivered to the
   station's bid, out of the escrow, at most `ProjectMethods.feeCap` (a share of the item's start price,
   more at a lawless station), for
   the captains `takers` allows) and **Build ship** (order at a shipyard out of the escrow, through the
   spawner's shipyard hook; when no hull is to be had within `orderWaitS`, a Supply sub-project for
   each part a hull takes at the shipyard, ended once a hull is on hand and the hull bought). Done.
   The order pays the hull plus the modules and guns of the owner's design the ship is built on, at
   the yard's market as the player does at the Shipyard (`ShipPrices`), priced once when the design
   is drawn; the budget counts a rough figure for them (`estimate`), and the order tops the escrow up
   from the owner when the design's cost more. A warship comes only from a shipyard that sells it to the
   owner (`ShipTrust`, [law](law.md#reputation-l2)). A save keeps an order's start (`orderSince`), its
   design and its parts' price.
3. Stations open **Supply** projects for inputs they run short of (instead of freight fees,
   `MarketMakerSystem`), and factions keep a standing **Fleet** project at what their defense budget
   pays for (instead of the spawner buying defense fighters), ordering one Build ship at a time. Done:
   in a 2 h economy sim about 140 projects open, most finish, the rest are given up after 30 minutes,
   and the fleet's fighters are bought through projects.
**Acquire** (the owner's station holds an item it gets in) runs as Supply does, with one more own
method, **Steal**, for an owner whose character allows it (a marauder, or caution under
`stealCaution`): its raiders hunt haulers carrying the item first, and what they take of it goes to
the project's station for the contract's fee (`payStolen`). **Explore** (a region seen) posts a
scouting contract (`Scout`): whoever its takers allow that reaches the region first is paid what the
escrow holds, the player included; NPC captains don't seek such contracts out yet.

Methods with the owner's own ships (`ownMethods`): **Produce** (Supply: the owner's station makes the
item and the owner's ships carry it: a haul contract kept to own ships, paid on routes from that
station only), **Mine** (Supply: the owner's miners mine it: the contract pays on mining runs to the
station, own ships only) and **OwnFighters** (Secure: the contract kept to the owner's armed ships).
Each gives way to hiring after `ownGiveUpS` with no progress. A cautious owner (its person's caution
over 0.5) tries the hiring methods first (`ProjectMethods.ordered`).

### Battle groups

A battle group is a logical fleet: ships of several hull sizes that work together, assigned to one standing
**BattleGroup** project (`ProjectDefs`) with a station as its base. Its makeup is data
(`Shared/Definitions/BattleGroupDefs.lua`); the line group is a battleship, a destroyer, a frigate and two fighters,
the cruiser group a cruiser, a corvette and a fighter. Its one method, **MusterGroup**, at the project's pace:

- counts the group's ships by kind: the owner's ships whose captains are assigned to the project
  (`EconomyAgentComponent.projectId`);
- assigns the owner's free ships (assigned to no open project, in no admiral's fleet) of the kinds it is
  short of;
- puts its ships in the fleet of the owner's [admiral](factions.md#admirals);
- orders one ship at a time of the first kind still short (a Build ship sub-project funded by the
  owner); a ship bought for it starts assigned to it (`keepsShips`).

It posts no contract, and doesn't move the ships: the admiral orders them, at anchor by the station or on
patrol [in peace](factions.md#in-peace), as one wing of their own, the largest hull leading. The project fails
when its station is gone; when it ends, its ships leave the admiral's fleet, and their captains are free and
think again (`ProjectMethods.disband`). One project, a few counts each step, and no planning per ship keep it
cheap at any number of ships.

Larger hulls take more of the shipyard: a ship kind is built from a hull of its class (`hullClass`: a corvette a
compact hull, a frigate a medium one, a destroyer a large one, a cruiser a heavy one, a battleship and a dreadnought a
very large one, the light kinds a solo hull), each made by its own drydock and priced at the shipyard's ask. A kind's
defense `upkeep` is in fighters' (a corvette 2, a frigate 4, a destroyer 6, a cruiser 8, a battleship 10, a
dreadnought 25). A faction keeps a battle group (`SpawnerSystem:keepBattleGroup`, the largest of `battleGroups` it can
pay for) at its naval base (its shipyard, else its largest station) while its defense budget pays the group's upkeep
(22 fighters' for the line group, 11 for the cruiser group); the rest of the budget keeps [patrols](spawning.md)
beside it. It gives the group up when the budget falls under half of that, and a cruiser group for a line group once
it can pay for one. A young economy's factions earn far less (a fraction of a fighter to a few), so in peace groups
come only with the wealth of a large economy. In a game with a history the rich realms' groups are their [home
fleets](history.md#home-fleets), paid for by the realm; a faction with one here keeps no other. A faction at war on a
[front](factions.md#war-fronts) in the system keeps one whatever it earns (its war footing), and a one-time war chest
pays for the group's ships.

`Testbeds/BattleGroup` has a faction keep a line group (its budget taken as paying for it, the
shipyard kept stocked), checks that the group musters, lies at anchor and goes on patrol as one wing the
battleship leads, and saves two screenshots (`LTHEORY_GROUP_SHOTS`).

4. **Secure**, **Guard**, **Escort** and **Destroy** on the same structure, taking over the security
   jobs' posting (`SecurityProjectSystem` opens them, the job board lists their contracts). Done:
   - a station whose threat is at least `minThreat` opens a Secure project (a share of what it
     earns), whose contract is a patrol paid by threat; a danger hotspot, a Secure project of whom it
     hurt, whose contract is a sweep, or a defense while an attacker was seen there just now; each is
     done once calm for `calmS`, given up after `giveUpS`; the captains of the owner's faction take
     them (`anyone` not hostile to the owner, the player included);
   - a station told to hire no guards (`SecurityProjectSystem:setHiring`, the player's switch on their
     own station's page) opens no Secure project and is passed over for the Guard one;
   - each faction keeps a standing Guard project at its best earning station, its guards posted while
     no Secure project covers the station, its escrow topped up from the station;
   - a laden unarmed ship heading through danger opens an Escort project, funded by the ship, done
     once it is past the leg an escort covers; any captain not hostile may take it. A trade convoy opens
     one for its cargo ships ([convoys](convoys.md)), for as long as its target's `duration`;
   - an unarmed ship under attack opens a Rescue project (`RescueProjectSystem`, [factions](factions.md#rescues)),
     paid to whoever saves it, not for the time served;
   - an attacker seen at a hotspot gets a Destroy project from whom it hurt: a bounty paid, when the
     attacker is gone, to the ships that hit it in its last minute, split by their damage
     (`DamageEvents`), as far as `takers` allows;
   - an offender a realm wants gets an owner-keyed Destroy project on the ship it flies, funded by the
     realm with the bounty (doc/script/law.md, bounties and hunters).

   A security job is paid out of its project's escrow when it ends, or by the project's owner when
   the project has ended first.
5. The player's Projects screen (drop-down lists), and captains' own projects. The player's side is in:
   operations of tasks built and run on the docked Projects screen (`PlayerOperations`,
   [docked station screens](docked-screens.md#projects)), each step a project of the player's.
   Independent captains set their own Build ship projects (`CaptainProjectSystem`, see "Who makes
   projects").

A module that brings project kinds of its own adds their methods from its own files
(`ProjectMethods.register`), under the names the kinds list.

## Not now

A task language (the thread's Values/Steps/STOP programs) or a node editor: the structure above
(kinds with methods, conditions, consequences, `next`) is what they would edit, so either can be
added on top later without changing how projects run.
