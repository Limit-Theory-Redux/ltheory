# Docked station screens

When the player's ship docks, the view glides out to a camera that circles the station (the
[station view](cameras.md#station-view)), with a small menu at the left:

- the station's name, its owner and how the owner stands to the player, and what it is where its name
  doesn't say it;
- what is known of it (`StationInfo`): what it makes, what it needs and doesn't make with the shortest
  first, a colony's people and when it was settled, and when the owner's faction was founded and by whom
  (from the history). A line with nothing to say is left out;
- at a station of the player's, how it works: its modules, each with its size and whether it runs, is
  stocked up, is short of goods or has no room; its stock, the largest first; its guns, drones and the
  ships on patrol at it, and what it sets aside for guards;
- the tracked mission's step, while there is one and the mission tracker is on;
- **Open station**: the docked screens, on the one used last;
- a few screens directly: those the rail's list marks `quick` and this station has something for
  (Loadout, Contracts, Commodities at a market, Finances at a station of the player's, Shipyard where
  ships are sold);
- at a station of the player's, **Extend station**, which opens the Projects screen on that task, and
  whether it hires guards out of its takings;
- **Undock**, with the warning beside it when there is one (below).

At the right are the ships in the station's ports, read off the ports twice a second: the player's
first, then by name, each with its kind where its name doesn't say it, its owner's faction, and whether
it is arriving or leaving. A long list scrolls with the wheel. The missions' and discoveries' cards wait
until a screen is open (the missions') or the ship flies again.

The mouse, the up and down keys and Enter, or a gamepad's D-pad and A pick an entry (A undocks only
from the Undock entry while the menu shows); the mouse beside the menu turns the camera and the wheel
zooms. **Back** in the rail, or Escape, closes the screens again. With
Settings > Interface > Station view off, the screens show as soon as the ship is docked and stay
until it leaves.

The docked station screens fill the window in place of the flight HUD. They follow the docked
layouts' frame:

- **The rail**, on the left: the station's name and owner, the player's credits (with the change since
  docking), the screens by section (Ship; Occupation with Contracts, the jobs the player does; Market
  with Finances, the money moving) and the Back and Undock buttons. A **warning** stands over Undock
  (`UndockWarning`) while the ship the player flies has no reactor, or no engine, that works: which of the
  two, and what is left of its top speed. The ship can still undock.
- **The top strip**: an alert when the market runs short of an item, the market's prices with their
  change over the latest trades (as many as fit beside the rest), and short messages (an order
  placed, filled, expired or cancelled). While docked the game's notices (`InGame:notice`: a fleet
  ship's answer to an order, a save written) show here too, and so do the missions' cards, as their
  heading ("NEW MISSION: ..."): a card would cover the screen's heads. The discoveries' cards wait
  until the screens are closed. A message shows for 9 seconds, waits
  while the mouse is on it and closes with its cross; **News** opens the feed of the session's
  messages, the newest first, with how long ago each came (the button counts the unread ones).
- **The chosen screen**, in the rest.

Built: every screen but the Scanner database, which the rail lists dimmed (picking it says it is
not built yet). J (or F) still undocks, as in
flight, but not while a text field is typed in: then the letters are the field's.

## The commodity exchange

The station's market by item group:

- **Groups**: the item groups the station trades (or the ship carries something of), with how many
  items in each. A dot marks a group with an item in short supply, in high demand or volatile.
- **Items**: each item of the group with its latest trades as a small line, its best bid and ask, the
  change over those trades, and the balance of demand and supply with the market's conditions (low
  supply, high demand, volatile, high supply, low demand). Under the name: what the ship holds, what the
  player's warehouse here holds, and a delivery contract's fee when a Supply project pays one for
  delivering the item here.
- **The chosen item**: its last trade price, bid and ask, conditions, start price, and a chart of the
  latest trades (price line, last and start price, traded quantities).
- **Order book**: the market's asks (offers) and bids (requests) for the item, with each trader, the
  station's own order marked "(station)" and the player's "You", and bars for the depth from the best
  price. Clicking an offer sets the form to buy at its price; clicking a request, to sell at its price.
- **Create order**: an order at a limit price, starting from the best price on the other side (Bid,
  Mid and Ask set it to those, the steps move it by about 1%). What meets the limit trades at once,
  each trade halfway between the two prices as the market settles; the rest waits in the book. The
  form shows what fills now and what would rest, how long the rest waits (Cancel after: 1 hour, 6
  hours, a day, or until it fills or is cancelled), the total, the market tax, any contract fees and the
  account after, and why less can trade than asked (the player's credits at the limit, the hold's
  room, what the store sold from holds). A sale is out of the hold or, with **Take from**, out of the
  player's warehouse here while it has some.
- **My orders**: the player's orders, the newest first: what each has traded, its limit and where it
  stands (placed, partly filled, filled, cancelled, expired), when an open one ends, with a button to
  cancel an open one and one to clear the ended ones. A message tells when a waiting order fills or expires.

The chosen item also says what the player paid for what they have of it (on average) and how the
station's bid compares; the Cargo hold screen's transfer panel has the same.

The figures come from `PlayerTrade` (see [the player in the economy](player.md)): `rows` for the
table, `detail` for the chosen item, `estimate` for the form, `place`, `orders` and `cancel` for the
orders, so the form's estimate and the order are worked out the same way.

## Projects

Two views under one tab strip: **Builder**, where the player builds and starts operations, and
**Running**, where everything that runs is followed. The data and the runs are `PlayerOperations`'
(see [the player in the economy](player.md#operations)); the projects are the project manager's own
([projects](projects.md)).

**Builder**, left to right, in BFett's layout:

- **Templates**: the player's library, tabbed: Tasks and Projects (operations). Show narrows it to
  those in use or not, Sort puts those in use first, last or A to Z. ACTIVE marks one in use (a task
  that is a step of a running project, a running project) and stays while it is: the builder is a
  book of what is on or off, and the live movement is on Running. Each row keeps its size whether the
  mark shows or not. The tab's tools: + Create task, Copy, Delete (not while a project uses the task),
  or + New project, Copy, Delete (not while it runs).
- **Combine**: the chosen chain, slots 1 to 8 and more: a tick box, the number (lit where its run is
  now), the task, and on the chosen slot the arrows that move it. + Add task puts the task chosen under
  Templates after the chosen slot; − Remove task takes out the ticked ones (or the chosen one); Form
  project turns a new chain (+ New project) into a project of the library, and on a formed project
  makes a new one from its chain. Then: once, or again from a task, for ever or 3 or 5 rounds. A ↺
  marks where the chain comes round to; →n or ■ marks a task with its own next. Start and Stop, and on
  a running project where its run is.
- **Task details**: its kind, its target (station, item and how many more for Supply; station for
  Secure and Guard; a hostile ship for a bounty; a role, and for Fleet how many, for Build ship and
  Fleet; for Build station its kind and what it is built beside, or the spot chosen on the map, for Extend station
  which one and the module; for Escort, the minutes escorts fly with
  the ship the player flies), when it is
  done in words and in the project manager's terms, how (its kind's methods, tried in order), who may
  take its contracts (own ships, allied, anyone), whether it runs always or only if not done yet (its
  turn is skipped when its done condition already holds), and, shown as a step of the chosen project,
  its Then (the next task, another task, or stop) and for a task going back its Loop (for ever, or until
  it has run 3 or 5 times), which of the player's ships it takes, the money it
  puts in each run, and when it gives up. A Build or Extend station task shows what it costs, item by item, in
  place of the last four: goods, haulage, a hired construction ship, a building depot, a permit, and the
  money the station opens with.
- **Ships / Fleets**: the player's ships (all, assigned, unassigned). A ship working for a project
  shows the project as a header, its steps under it on Show tasks (the one running now lit), and
  Edit (the project in Combine), See it running and Remove (a second click confirms: the ship leaves
  the project, which goes on). An idle ship has Assign project: every task of the chosen project takes
  the ship, and the project starts if it isn't running (`PlayerOperations:assignOperation`).

A project's name is its first step's. A picker opens its list of choices over the screen, under the
field, or over it when there is more room there; a long list scrolls with the wheel, and a click
outside the list closes it. Numbers change with steps either side.

**Funds** is the projects' money: what is set aside in pools and the free credits, the net profit of
what runs and what came back to the player; each running project's pool (put in, sent by other
projects, earned by its ships, spent by its steps, the net, paid back to the player, the latest
round, what it holds), projects waiting with money sent to them, and the latest ended runs. On the
right, the chosen project's money: the funds put in at its start, what it keeps, its income rules (a
share of each round's net profit to the player or another project), and a transfer between the
player and the pools. The rail shows how much of the credits is in pools. Combine shows a project's
money in a line, with a button to it here.

**Running** lists the projects in a table: presets for the player's open projects (Mine), everyone's
open ones, the player's that need attention (failed, out of money for their contract, or still
finding a way), industry, security and the player's ended ones; kind chips to filter; grouping by
operation, owner, kind or none; sorting by project, kind, status, held or spent (a header's second
click turns it round, a third drops it); the wheel or the arrows to scroll; a project's sub-projects
under it. Each line has its kind, its operation and step (the player's) or owner, its status, its
progress (a Supply step of the player's counts what came in since it started), and what its escrow
holds and has paid out. The drawer shows the chosen project: Stop, Add funds (500 into its escrow)
and Open in builder for the player's, and a button to the step its run is on now; its money, its
progress, its contract on the job board, when it is done and when it gives up; its breakdown; and its
operation's log.

## Cargo hold, Fleets, Contracts and Shipyard

- **Cargo hold**: the ship's hold, the player's warehouse at the station (`PlayerWarehouse`) and a
  transfer panel between them. The hold and the warehouse each show how full they are by mass and a
  row a stack: the item's code tile, its name, group and mass, a delivery contract's fee here (an
  amber chip), how many and their worth at this station's bid; the wheel scrolls a long list. The
  warehouse's foot says what storing costs a unit and for all of it an hour, and what is owed. Clicking
  a row picks the stack; dragging it onto the other side's panel, which lights up, moves all of it there,
  or as much as fits. The transfer panel takes a quantity of it (the steps, Max or the slider):
  **Move to warehouse** or **Move to cargo hold** moves it to the other side, as much as has room there
  (out of the warehouse once what is owed is paid); **Sell on the exchange** sells into the station's
  bids at the best one's price (`PlayerTrade:sell`), as much as they take; the rest stays where it was.
  A picked stack that moves whole stays picked, on its new side. Under it: what a unit weighs, what the
  player paid on average against the bid here, the bid, a delivery contract's fee, the stack's worth,
  what the sale comes to after tax, and the best bid in the system with its station
  (`PlayerIntel:market`).
  **Order on Commodities** opens the item on the exchange, set to sell it out of the same store at a
  limit price.
- **Fleets**: the player's ships (`PlayerFleet:ships`), in a list and a panel for the selected ship.
  The list: four tiles (the ships as their hull size icons in their standing orders' colour, what they
  earned split by ship, what they are doing now by work and on the player's direct orders, the lowest
  hull); a row a ship with its hull size icon, name, kind and orders, what it is doing as a glyph in
  its work's colour (cyan on a direct order, amber when its orders need equipment it lacks) over two
  short lines, hull and hold as bars, its fleet groups, and what it earned with a sparkline of its
  last jobs; and the fleet groups at the foot as the HUD's group strip shows them, a cell a digit with
  a dot a ship and what they do; a click on a cell lists only that group. The panel: the ship's crew
  as figures, what it is doing (Resume while on a direct order), **Fly this ship** while it is docked
  where the player is (`PlayerShipSwap`, doc/script/player.md), its standing orders as five glyph
  buttons (any work, trade, mine, security, escort), its fleet groups as ten digits, what its last
  eight jobs earned as bars, and its hull, hold and project. Its name is a text field: what the player
  types renames the ship (`PlayerFleet:rename`). An order the ship lacks the equipment
  for, read from what it carries (Mine a mining laser, Security and Escort weapons), asks first in a
  popup that says what it needs: Order anyway gives it (its captain waits for work it can do), and an
  unarmed ship can't escort.
- **Contracts**: the contracts the player's ship may take (`PlayerContracts:open`), best paying first,
  with who posted each and how it pays the player, as many as fit under the panels above them (the
  wheel scrolls the rest). Above them, the contract taken, and **Hire an escort** for the ship the
  player flies (`PlayerContracts:escortMe`): for how many minutes, the money put in and who may take
  it (anyone, or the player's own ships); while it is open, how long is left, what it holds and has
  paid out, and Cancel (what it holds comes back).
- **Shipyard** (`Shipyard`, `ShipyardCard`, `ShipyardSell`), in tabs. **Light ships** (hauler, miner,
  fighter), **Escort ships** (bomber, corvette, frigate) and **Warships** (destroyer, cruiser,
  battleship): the ships
  the station sells (`PlayerShipyard:offers`) side by side, a card each: the hull of the design it
  is built on as the hologram, from above and as the HUD shows it (`LoadoutStage.design`), with its
  hull size icon, name, hull, profile and which of the kind's designs it is; the standing orders it
  has the equipment for, lit; its hold, hull and crew as bars against the other ships offered, with
  a tick at the player's own ship's; its hull and parts with their prices (they scroll when the card
  has no room for them all); and its price, a bar of the hull's share against the parts', Buy, and
  what it is for or why it can't be bought: a warship the realm doesn't sell the player yet has a lock and
  says which standing it takes and what theirs is. Buy asks once (Confirm, Cancel), and the ship bought is
  selected on the Fleets screen. Over the cards: the hulls in stock, with a way to a Build ship
  project when there are none, and the player's credits. **Sell yours**, at a shipyard only: the
  player's ships in a list, each with what the yard pays for it and whether it is docked here or
  what it is doing; and for the one picked its hologram, its hull's health, the price item by item
  (`PlayerShipSales.saleOf`), what becomes of its cargo and crew, and Sell, which asks once. A ship
  away has a button that orders it to dock here instead; a line says why a ship can't be sold (away,
  too large for the ports, no room in the player's hold for its cargo, more than the yard has). Over
  the panels: the yard's credits and the player's.

- **Ship overview** (`PlayerShipInfo:summary`), in three columns, as the game menu's Ship tab shows
  the ship; read only but for its name. **The ship**: its name, a text field that renames it as on
  Fleets; the Loadout screen's hologram from above with a pin on each weapon
  mount and engine, and the HUD's side view small in its corner (`LoadoutStage.plan`); its condition
  as segmented bars (hull, with a button to have it mended and its price while it is damaged
  ([Repairs](docking.md#repairs)), shield or none fitted, the capacitor with its charge and rate, and the
  afterburner's fuel); and four tiles: top speed, mass (its modules and cargo included), travel
  drive, and power (what the fitted modules draw at full work against the reactors' output, with the Loadout
  screen's bar, `LoadoutTiles.powerBar`; amber when they draw more). **The hold**: how full it is by mass, a
  bar split by good in its item group's colour, and a row a good with its share of the hold and this
  station's bid, green when it is the best bid the player knows (`PlayerIntel:market`), amber with the
  better bid and where; the foot adds up what the hold sells for here and at the best bids known, and
  opens Commodities and Cargo hold. **The loadout**: the slots by section as the Loadout screen lists
  them (`Loadout.rows`): each weapon with the weapon group that fires it and a line for the groups,
  each module with its maker, health and size, the capacitor with its charge, the travel drive and the
  hold; Refit opens Loadout. A loadout row and its pin light together.
- **Loadout** (`Loadout`, with a file for each part): the slots of the ship the player flies, or of
  another of theirs docked here, what is in them ([Ship modules and slots](fitting.md)), and refitting
  them from the station's store ([Refitting](player.md#refitting)). Weapons can't be changed yet.
  - The **switcher** (`LoadoutShips`): the ship's hull size icon, name, kind and size, with arrows that
    step through the player's ships docked here and a list of them under it. A visit starts with the
    ship flown, and goes back to it when the ship shown leaves. Beside it, the ship's shields, hull and
    armor.
  - The **stage** (`LoadoutStage`): the ship from above as the HUD's hologram on a faint grid, the
    HUD's side view of it small in the corner, and over the left side every slot by section: hardpoints
    (the mounts, with the weapon on each, and the mining lasers), engines and systems, each with its
    module, size pips and health. The list scrolls when a ship has more slots than it has room for.
    Each weapon mount and engine has a **pin** on the hologram (`LoadoutPins`). Pins that crowd are pushed
    apart, each with a line back to its slot, and a ship with more than eight gets smaller ones. The
    row under the mouse, or else the selected one, has a line to its pin.
  - The **tiles** (`LoadoutTiles`), which read the ship's `PlayerShipSummary`. **Power**: a bar of what
    the modules draw at full work, a block a module in its group's colour, with a white mark at the
    reactors' output, a dotted one at what they draw idle, and red past the output. **Mass**: what the
    ship weighs, with bars of its thrust (m/s²) and its turning (°/s) at that mass, a full bar a third
    past the nimblest kinds of ship (`PlayerShipInfo:nimblest`). While a module is on offer, or about to be
    taken out, they show the ship after it, with how much each number moves, in green or red. Another tile is
    an entry in the file's `TILES`.
  - The **card** (`LoadoutCard`): a module's maker, revision, year, health, power, heat, mass, space and
    stats; a weapon's mount; an empty slot's size. Under them what its kind does, and what the ship
    can't do without one (`about` and `without` in `ModuleTypeDefs`, and in `SlotDefs` for a weapon
    mount), or, for an empty slot of several kinds, what it takes. A module on offer shows there with the
    ship's other numbers it changes (`LoadoutPlan`), where it goes, what comes out, the bill, and Buy and
    fit; when it can't be done the button is dim, with why. A fitted module has Take out, which shows the ship
    without it before Sell it or Keep it.
  - The **store** (`LoadoutStore`): the modules the station sells, with maker, size and price, and before them the
    old mining lasers the player found (`LaserDesigns`), as "yours", with the health left in a worn one, or "in
    use" on a ship; narrowed by a group's chip, or to what fits the slot picked until Show all, with a line on
    what a free slot leaves to the ship's other slots. A click puts one
    on offer: the slots it fits light up, and it goes to the one picked, else an empty one, else one it can
    replace (`LoadoutPick`). Another lit slot can be picked instead. Or it is dragged: over a lit slot the screen
    shows what it does there, and dropped on it, it is bought (`LoadoutDrag`).
- **Factions** (`FactionManager`, `TerritoryManager`, `PlayerFaction`, `PlayerCommission`): the factions as realms, each
  sub-faction under its liege with its loyalty, each with its kind, stations, ships, what it governs
  here and its levy, its stance toward the player (or the player's faction), the player's standing
  and legal status with its realm ([law.md](law.md)) and its wars. **Your faction**: the charter
  (its fee, the governor here and its levy, a button) or, once chartered, the liege, loyalty, the
  levy of earnings and the levy paid, the standing toward the liege, and what declaring independence
  would bring (war or a cold split, a button). Either way a line on the [service](careers.md#the-player) of the realm
  here, to join or resign. And the relations of the station owner's faction, -1
  to 1. Each faction's colonies here and their people, and a **Colonies** panel (`ColonyInfo`): each
  colony's planet, size, people, owner, port and needs. The factions, the colonies (three at a time)
  and the relations show as many as fit, and the wheel scrolls the rest; a long faction name is cut
  at its column's edge.
- **Finances** has two views. **Overview** (`PlayerFinancesSystem`): four tiles (credits with the
  change this session, the goods in the hold and warehouses at the best bids known, what the open
  orders hold, and the net worth, their sum with the money in the player's stations, with its change over
  7 days); the net worth over the last
  30 days (or
  since the book began); this period's income and expenses by category, each bar with a tick at the
  period before's, and the result (a period is an hour, `periodS`); and the recent transactions, the
  newest first. Once the player has a station, their stations are listed beside the transactions
  (`PlayerStations`): what each earns an hour and holds, with buttons that take 1,000 or 10,000 out of its
  account or put them in; one in another system shows where it is and what it held when the player left.
  Each ship's earnings are on Fleets. **Project reports** (`PlayerReportsSystem`,
  doc/script/player.md): on the left the player's projects (operations, and projects made outside
  one) or contracts, sorted by name, result or ships, each with its ships, a red dot while it is under
  threat (a ship attacked or lost within a day) and its result today. In the middle the picked one:
  its state, the day it reports on (one of the last 8 game days) and **Add funds** (from the free
  credits into the operation's pool or the project's escrow); tiles of its funds (and how long they
  last at its rate of the last three days; for a contract, what it paid), the progress of the work
  it runs now, its result that day and its fleet (ready or damaged); its result each day (income up,
  expenses down; a click picks the day); and its log, filtered by money in, money out or hostilities
  and by faction, a page at a time. On the right the day's income statement: each line with the day
  before, the change and the 8 days' total, and the result.
- **Global market** (`PlayerIntel:market`, `PriceHistorySystem`): one item across the system's
  markets, picked on top with the time range of its chart (24 hours to 30 days) and its average
  price. The stations that trade it, the nearest first: distance, bid and ask (the best of each
  green), the change over a day with its line, the balance of demand and supply, and a button that
  plots a course there; a click on the station the player is at opens the item on Commodities. Beside
  them each station's mid price over the range (or over the time the history has, while it is
  younger), and the best trade: where to buy, where to sell, the margin a unit and what a run with
  the hold's free room earns, on a line of the stations. **Plot buy course** and **Plot sell course**
  plot the course to either station, the selling one's first while the ship carries the item; at the
  station the player is at they are **Buy here** and **Sell here**, which open Commodities. The course
  is what the autopilot flies once the ship is out of the port (`PlayerDockingSystem:setCourse`, saved
  with the game). There is one at a time: plotting another takes its place, and the button of the one
  plotted, lit, clears it. At a station that turns the player away (`Reputation:refusal`,
  [law](law.md)) the course buttons are dim: a click plots nothing and says why. Under them the price map: each item of a group at each station, the nearest
  first, coloured from cheaper (blue) to pricier (orange) than the item's average; a click on a cell
  charts its item.
- **Data & intel** (`PlayerIntel:stations`, `:hotspots`): the markets by distance, with owner,
  threat and items traded, and the danger hotspots, the most dangerous first. With discovery on, only
  the stations the player knows. Between them the intel broker of the station's faction
  (`IntelBrokerPanel`): each piece of intel the player holds, how the faction sees it, and TRACK or
  DECRYPT, and SELL with the price ([intel](intel.md)).
- **Cartographic Agency** (`CartographicAgency`, data from `Cartographics`): the exploration data
  the player can sell, by kind, with SELL ALL; charts to buy (the system's bodies, its stations, the
  outlines of the systems next to the known ones); the player's first discoveries. With discovery
  off it says so (`doc/script/discovery.md`).

`Testbeds/DockedScreens` docks at the shipyard, buys two ships and some cargo, opens each built
screen in turn and checks it draws and reads what it should (`LTHEORY_DOCKED_SHOTS=<dir>` saves a
screenshot of each). Before Project reports it has the hauler of its Guard operation pay a harbour
fee, the operation's project pay a contractor and the yard hit the hauler, and checks that the
operation's report books the funds, both expenses and the attack, and that the day's result adds
them up. On the Cargo hold it moves goods to the warehouse and back, and sells some from each. The
exchange is drawn twice: buying, then selling out of the warehouse. On the Loadout screen it buys a cargo pod
for the docked fighter with the card's own buttons, takes it out and sells it. On the Global market it plots
the course to where a good in the hold sells best, and at the end it undocks and checks that the
autopilot flies there.

## The code

`script/UI/HmGui/Views/Gameplay/Docked/`:

| File | What it holds |
|---|---|
| `DockedScreen.lua` | The frame: the rail, the top strip with its messages, and which screen shows. `update` follows the docking (a new visit per docking), `draw` draws it. |
| `StationMenu.lua` | What stands beside the station while the screens are closed: its menu and facts, and the ships in its ports. |
| `Commodities.lua` | The commodity exchange: its groups, items, charts, order book and the player's orders. |
| `CommoditiesOrder.lua` | The exchange's order form. |
| `Projects.lua` | The Projects screen: the Builder / Running tabs, and how each view opens the other. |
| `ProjectsBuilder.lua` | Builder: the library, the operation and the task editor. |
| `ProjectsRunning.lua` | Running: the table and the drawer. |
| `ProjectsLook.lua` | What the Projects views share: kind labels, status chips, the clock, fields, the picker and the stepper. |
| `Finances.lua` | The Finances screen: its Overview and Project reports tabs, and the Overview. |
| `FinancesReports.lua` | Project reports: the list, the picked report's head, funding, tiles and log. |
| `FinancesReportParts.lua` | Project reports' charts: the progress ring, the result each day and the income statement. |
| `FinancesText.lua` | What money is called: the categories' names, and the words of a move or a report's log entry. |
| `CargoHold.lua`, `Fleets.lua`, `Contracts.lua`, `Shipyard.lua` | The Cargo hold, Fleets, Contracts and Shipyard screens. |
| `ShipyardCard.lua`, `ShipyardSell.lua` | A ship the Shipyard offers, as a card; and its Sell yours tab. |
| `GlobalMarket.lua`, `GlobalMarketCharts.lua` | The Global market screen, and its charts: prices by station over time, the best trade's route and the price map. |
| `TextField.lua` | A text the player can type over, and whether one is typed in now. |
| `ShipName.lua` | The name of one of the player's ships as a text field that renames it, for Fleets and the Ship overview. |
| `DockedCache.lua` | Slow reads (lists that walk the economy, and checks built on them) kept for a quarter second, and emptied the frame after a click. |
| `Style.lua` | The palette and type, and the pieces the screens are drawn from: chamfered panels, panel heads, column heads, lists that scroll, chips, buttons, value boxes, sliders, the currency mark, money, masses, line charts, balance bars and placeholders. |

The In_Game view (`Views/Gameplay/InGame.lua`) calls `DockedScreen.update` every frame and, while
docked, draws the screens when `DockedScreen.isOpen()` and the station's menu when not; it hides the
flight HUD meanwhile. World labels and the aim marker, which draw
after the GUI, are hidden too.

The screens are raw HmGui, drawn every frame (immediate mode), since their lists change with the
market. Sizes are design pixels of a 1920 x 1080 screen; the frame scales them to fit the window.
The UI Scale setting can shrink them (more room), but not enlarge them, since the screens fill that
area. A screen whose content needs more room than it has, as HmGui measured it the frame before,
shrinks until it fits, so nothing runs off the window; the whole frame shrinks with it, so a screen
should fit, and `DockedScreen.fits()` says whether the last frame did (the DockedScreens testbed
checks every screen). A list that can run longer than the screen has room for goes between
`Style.beginList` and `Style.endList`: it takes the height the rest of the screen leaves and asks for
none, shows the rows that fit, and the wheel (or the arrows in its foot) scrolls the rest. A list
or popup that should cover the screen rather than push it aside goes on a layer of its own
(`Gui:beginLayerBelow`, `Gui:beginLayerAtPos`), as the pickers' lists do. A clickable piece begins
its container, asks `Style.hover()` whether the mouse was over it in the last frame, and acts when
`Style.pressed()` says the left button went down this frame; `Style.button` does both.

Drawing reads, it doesn't change state. A read that walks the economy (stations and their bids,
every agent, every project, the market's rows, the intel lists) goes through
`DockedCache.get(key, compute, ...)`: the value is kept for 0.25 s, and the cache empties the frame
after any click, so a change the player makes shows at once. The key names everything the value
depends on (`"wanted:" .. stationId`). Names come from `EntityName.of(entity, fallback)`, an empty list's
line from `Style.placeholder`.

### Text the player types

A `TextField` shows a text with a pencil after it. A click puts the cursor in it; Enter or a click
elsewhere hands what was typed to `commit`, and Escape drops it. Make each field once
(`TextField.new`, with the `most` characters it takes: typing stops there and a longer paste is cut)
and draw it every frame with the `key` of what the text belongs to: when that changes under the
player's typing (the ship is lost), what was typed is dropped. `TextField.isTyping`
says whether one has the keyboard, and the game's `capturesText` reads it: docking and undocking, the
menus, photo mode and every other key of the game on a letter wait until the field lets go. A new key
that acts while docked checks `capturesText` too.

### Adding a screen

Write a module with a `draw(ctx)` function that fills the content area, and give its rail entry that
function in `SECTIONS` (`DockedScreen.lua`). `ctx` carries the station, its name, the market's rows
(read a few times a second), `notify(text)` for a message, `refresh()` to read the market again
at once, and `width`, the content area's width in design pixels (to size a column that takes what the
fixed ones leave, and cut its text off there rather than widen the screen). `width` is taken at the
scale the layout asks for, before any shrink to fit, so a column sized from it doesn't grow as the
frame shrinks. `DockedScreen.show(name)` opens a built screen by its
rail name. `quick` on a rail entry, a function of the station, puts the screen in the station's menu
too where it returns true.

What a screen needs is the sum of its widgets' minimums: a widget's fixed size if it has one, else
its content's. A bare `Gui:rect()` (or shape) with no fixed size asks for 20 pixels a side, which
adds up across a row of bars or spacers; `Style.rect`, `Style.fill` and `Style.gap` ask for nothing
along a side that stretches. Fixed widths in a row, with their borders, must add up to no more than
the row has, or the screen shrinks to fit them; a border sits outside a fixed size and takes at least
one screen pixel, so below full scale it takes more than its width (`Style.borderSize`). A column
that takes what the fixed ones leave can ask for none the same way (`Gui:setFixedWidth(0)` and
stretch), so a long name is cut at its edge; `Style.cutText` is such a text.
