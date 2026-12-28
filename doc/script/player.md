# The player in the economy

The human player takes part in the economy as any other owner does: an account, a ship they own with
a hold, markets they trade at, contracts they may take and projects they can set. The `Player` module
(`script/Modules/Player`) holds this; the main game (`LTheoryRedux`) starts it with the player's ship.

## The player

`PlayerManager:begin(ship)` makes a player entity with an account of `Config.game.player.startCredits`
and makes them the owner of the ship they fly (`Economy.Ownership`), with a hold of `holdCapacity`.
What the ship earns or spends goes through the ship's ownership to the player's account
(`AccountManager:accountOf`). The player is independent, with no faction, so only marauders are
hostile to them; [in a realm's service](careers.md#the-player) its enemies are too. A swapped ship (`replacePlayerShip`) is given to the player the same way, and the
player goes with the ship when a game ends.

**The player is a person** as every NPC is ([people.md](people.md)): the player entity carries a
`PersonComponent` (name, year of birth, home system, traits) and a `CareerComponent`. New Game has a field for
the name; left empty, the people of the start system name them, by their own naming rules
(`PlayerManager:beginLife`), and the empty field says so. A save from before the player was a person keeps its
name, "Captain", until the first death.

## Docking

`PlayerDockingSystem` finds, every quarter second, the station the player could dock at: the nearest
with docking ports whose hull is within `dockRangeRadii` of its radius. The HUD then shows the dock
key and the station's name.

- **Dock** (F): asks `DockingSystem` for a port, before the ships still flying to one (the farthest
  of them gives its port up and asks again later). The docking's navigation order flies the ship to
  the port's approach point and the glide takes it in, as for an AI ship; the player's manual input
  lets go of the ship meanwhile, as for the autopilot. The flight keys during the approach call it off.
- **Waiting**: when every port holds a docked ship, the ask waits. A docked ship that only waits for
  work is sent out for the player, and the ask is made again four times a second until a port is
  free; then the ship docks without another press. The HUD shows the wait; the undock key, or flying
  out of reach, calls it off.
- **Docked**: the ship is held in its port; the cursor is freed and the ship's keys rest. The view
  glides out to a camera that circles the station, with a menu that opens the
  [docked station screens](docked-screens.md); with the Station view setting off they show at once.
- **Undock** (J, or F again): the ship glides out, and once it is clear the player flies it again.
  A course plotted while docked (`plot`: the Global market's course buttons, or anything picked for the
  autopilot on the map) is flown instead: the autopilot comes on and takes the ship there once it is clear
  of the port, and is off until then. So is a journey to another system set on the map meanwhile
  (`GalaxyRoute`); the later of the two counts. The map shows the course as waiting, and its CANCEL or the
  autopilot's key calls it off.

## Flying

- **Chase camera and first person**: the flight's own cursor steers (its offset from the centre sets the turn rate).
  Mouse movement moves it across the screen (`PlayerController:moveCursor`, scaled by the Mouse
  Sensitivity setting); the system cursor is hidden and locked, so the cursor works whatever grab
  the platform allows (macOS has no confined cursor). It starts at the centre when the mode starts.
  The aiming reticle (a HUD element, see Aiming below) draws it in the same frame as the view
  (`PlayerController:aimMarker`); a faint line from the centre shows how hard the ship turns, and a
  faint dashed ring round the centre the dead zone, where the cursor doesn't turn it.
  It stays where the mouse put it, so the ship keeps turning toward it until the mouse brings it
  back. A small dot marks where the ship's nose points.
- **The free cursor** (right click, the gamepad's Select): the cursor lets go of the steering where
  the aim marker was (`PlayerController:freeCursor`), to point at things and use the HUD
  (`FlightPointer`). The ship holds its heading; thrust (or the [set speed](flight.md#set-speed)), strafe, the travel drive and the autopilot
  keep working, and the trigger rests. The marker gives way to the nose's dot, the HUD draws a
  small pointer, and a faint frame runs round the screen's edge. The object under the pointer gets
  thin brackets, its name as far as the player knows it, and its distance. A right click opens its
  menu (autopilot to it or cancel, dock when in reach, target or select it, and for an own ship
  [Fly this ship](#flying-another-of-your-ships) and its standing orders). A click on a ship, a drone or a station targets it. A click on anything else selects it:
  its brackets stay while flying, until Clear target (Backspace), until it is gone, or until the
  player has a target. A click on the mission tracker, the assets panel or the exploration strip does
  what its key does (Y, K, the system scan). A right click on empty space or on a world that fills
  the view, or Esc, steers again from the screen's middle, so the ship doesn't turn toward where the
  pointer was. The gamepad's right stick moves the pointer and South clicks.
  - **What it points at** (`FlightObjects`): ships, drones, stations, gates, wrecks, drifting cargo,
    located signals, rocks of ore fields, belts and rings, moons, planets and stars. Ships, drones,
    wrecks and cargo count within the picking range (`pickRangeM`), the rest at any distance at which
    they can be seen. As on the map, small things win over the disc of a world behind them, a belt's
    rocks give way to the other small things, and what a world hides can't be picked.
  - A ship or station goes by what the player knows (`ContactNames`, the aim's target too): a surveyed
    or identified one by its name, one the sensor has only classed by its class, else "Contact".
  - A belt's rocks are looked for in the field's data (`AsteroidFieldSystem.rockAlong`), entity or
    not, and only among those large enough to be seen from where the eye is.
  - `Tests/Player/FlightPointerTest` checks it on each kind.
- **Scanning** (hold Z): reads who the target ship or the selected wreck is, and from close by its
  cargo and log; with the free cursor on one, that one. See
  [Sensors](sensors.md#scanning-ships-and-wrecks).
- **The travel drive** changes nothing about the cursor or the stick: they steer as before, and the
  cursor stays where it is as the drive starts, runs and stops. The ship is a bit harder to steer: it
  has `travelDrive.turnShare` of its turn rate, and goes to that and back smoothly
  (`PlayerController:driveTurnShare`), as the drive charges and in the ship's own time once it stops.
  Charge that hits knock out doesn't make it easier to steer.
- **Steering response** (`Input/SteeringResponse.lua`), the same in every mode: no turn within a
  dead zone, then a curve that keeps small offsets gentle (the Steering Curve setting, a blend of
  linear and cubic) and the Steering Sensitivity setting's gain. The ship swings after that target
  in its own time (`SteeringResponse.follow`, with the flight profile's `turnBuildS` and
  `turnEaseS`): a turn starts gently, takes as long to build up whether it is small or full, runs on
  after letting go, and never overshoots. It is a share of a turn rate: full steering asks for the
  flight profile's `pilotTurnRate` (45°/s for the Solo fighter), under the travel drive a share of it,
  and `PlayerController:turnAxes` gives the ship the axes that turn it at that rate
  (`ShipFlightSystem:maxTurnRates`). The defaults and limits are `Config.game.playerFlight`;
  `Constructs/SteeringFeelTest` checks the response and logs the fighter's turn rates.
- **Roll** (Q/E, the triggers) is a rate too: a full roll input asks for the flight profile's
  `pilotRollRate` (75°/s for the Solo fighter, once round in about 5 s; down to 5°/s for a
  battleship) times the Roll Sensitivity setting. It builds up and eases off as
  the turns do, so a tap rolls the ship a few degrees at most and holding the key builds the roll up.
- **Mouse motion**: the engine sums a frame's raw mouse motion into the delta axes
  (`MouseState::update_raw_delta`), so the flight's cursor and the orbit and free
  cameras see the whole movement, at any frame rate. Cursor moves don't add to it: each comes with
  raw motion too. Steering counts it in full steerings (`SteeringResponse.mouseMovement`): 960
  across and 540 down from the centre to a full turn, the same in every window and on every screen,
  so neither resolution nor scale changes how the ship steers. A count moves the cursor as many
  pixels either way; where the window goes on past a full turn, so does the cursor. The unit is the platform's: the
  mouse's own counts on Windows and Linux, points after the system's pointer speed on macOS. The
  Mouse Sensitivity setting scales it, for a mouse with a high DPI down to a tenth. The orbit and
  free cameras' sensitivities are radians a point of motion (the free camera's times the Mouse
  Sensitivity setting).

## Aiming

The player's guns are turrets on gimbals (`PlayerArmament`); `PlayerAim` aims them each frame,
right after the controller has moved the cursor, and the player's battery fires the picked weapon
group (see [Weapon groups](#weapon-groups)) whenever the trigger is held, at a target or at nothing
(`WeaponBattery:setManualAim`, which makes it think every frame).

- **The aim ray** runs from the camera's eye through the flight's cursor (chase and first person),
  else along the nose. The guns converge on its point at the target's depth; with no target, on
  what the ray meets within their range (a rock, a hull); over empty space they fire parallel to the
  ray, so their shots run toward the cursor and never cross its line. Each turret turns toward that
  point at its own traverse rate within its arcs, and fires along where it points once it is
  within `fireToleranceDeg` of it (`WeaponTrackingSystem:updateManual`): the reticle's gun pip
  shows where that is. A turret whose arcs keep it further off than that holds its fire; a launcher
  with a locked missile still launches.
- **The ship's motion**: over empty space a hand-fired shot carries the ship's velocity (its turning
  apart), so the stream runs to the cursor however the ship flies or slides. With something solid
  under the cursor it carries none, and hits that point. The change takes `carryBlendS`. Beams and
  homing missiles are not affected. The AI's shots carry none of their ship's velocity.
- **Targets**: the middle mouse button (X on a controller) locks what is at the middle of the view, at
  the pointer while the cursor is free, of any kind the free cursor knows. It takes what lies within
  `lockConeDeg` of that line (`LockPick`): small things before belts' rocks and before worlds, the more
  in the middle first and, within a degree of each other, the nearer. Pressed again it takes the one
  behind, then the first again; with nothing there what is locked stays. What the weapons can't target
  is selected, as a click on it does. Tab (X held) picks the contact nearest the reticle (again: the next
  one near it), Backspace drops it. Without a picked target the assist takes the hostile contact
  whose lead lies nearest the aim ray within its cone.
- **The lead**: for each kind of weapon in the picked group, where the cursor is put for its shot to meet the
  target, on the target's motion track (`WeaponTrackingSystem:solveIntercept`, the AI's intercept solver). A projectile's
  lead depends on its speed; a beam's is the target itself; a missile's is its launch intercept.
- **Aim Assist** (Settings > Interface): its strength (0 off .. 1 full) and its cone. Within the
  cone a gun's aim is pulled from the ray's point to its lead (`PlayerAim.weightOf`): at full
  strength within half the cone it aims at the lead itself, fading to the player's own aim at the
  cone's edge. The cone is scaled per kind of weapon (`coneScale`: a beam's is narrower, a
  missile's wider).
- **Beams**: a beam takes the target only when its line passes the target; otherwise it is a free
  beam that lasts its duration along where its mount points and burns the first contact on its line
  (`BeamSystem:updateFreeBeam`).
- **Missiles**: a target kept within the seeker cone (`missile.seekerConeDeg` round the aim ray)
  for the lock time (`missile.lockS`, or the weapon's `guidance.lockTime`) is locked. A locked
  missile homes on it; one fired without a lock flies where it was aimed.
- **The mining laser**, fired by hand (R), points along the aim ray within `mining.gimbalDeg` of the
  nose, or with the assist on at the rock with ore in its cone (`MiningComponent.aimDirection`).

The numbers are `Config.game.playerAim`. `Tests/Player/AimAssistTest` checks the lead against the
intercept, that shots at a crossing ship miss with the assist off and hit on its lead or with the
assist full, free fire, assisted and free beams, the missile lock and the mining laser's gimbal
(`LTHEORY_AIM_SHOTS=<dir>` saves a screenshot of each phase).

### Weapon groups

The ship's weapons fire in groups (`PlayerWeaponGroups`), kept on the ship (`Player.WeaponGroups`)
and saved with it, the pick too. They follow what the ship carries: by default one group for the
direct-fire weapons (guns and beams), one for the missiles, and last the mining laser's, so a ship
with only guns has two. Each frame they are brought in step with the ship's mounts, by the mounts'
names: a new mount joins the first group of its kind, a mount gone leaves its group, and a group left
without mounts goes (the mining laser's stays).

- **Picking**: while the player steers, the mouse wheel picks the group (`ShipActions.WeaponGroup`):
  a notch down the next, up the one before, round the ends, one a turn at most every `turnGapS`
  (0.12 s), so a touchpad's burst of notches picks once. While the travel drive runs the wheel is its
  throttle, and with the cursor freed (the right button) it zooms the chase camera
  ([flight](flight.md#writers)). The digits stay the fleet's groups.
- **Firing**: the trigger fires the picked group alone: only its mounts get ready
  (`aim.firing`, read by `WeaponTrackingSystem:updateManual`), only its weapons lead and lock, and
  the gun pip is where its guns converge. With the mining laser's group picked the trigger holds the
  laser on and lets it go with the trigger; the mine key still turns it on and off.
- **The HUD**: the Weapon groups element, left of the radar, numbers the groups in circles, rings the
  picked one (lit and pulsing while it fires) with its weapons' icons under it, and lights the wheel
  beside them for a moment after a pick. While the mining laser is on an arc round its group is its charge,
  amber while it refills (`Hud/Aim/WeaponGroupsRow.lua`; the `weapons` feed, see
  [HUD feeds](hud-feeds.md)).

## Trading

`PlayerTrade` lists the docked station's market (`rows`: each item's best ask and its quantity, the
best bid, a haul contract's fee for delivering it there, what the ship and the player's warehouse there
hold, the market's conditions and recent trades) and shows one item in full (`detail`: its order book
and trades). It buys and sells at once at the best prices (`buy`/`sell`, through
`MarketplaceSystem:buyNow`/`sellNow`), and places orders at a limit price:

- `place(station, item, side, quantity, limit, ttl, from)` posts a bid out of the player's credits or an
  ask of their goods (`MarketplaceSystem:postBid`/`postAsk`). What meets the limit trades at once, at
  the middle of the two prices as every trade does; the rest waits in the market's book for
  `ttl` economy seconds (`PlayerTrade.orderTtl` when left out, `false` until it fills or is cancelled;
  the order form offers `PlayerTrade.orderTtls`), holding its credits or goods, and fills as other
  traders meet it. Goods it buys go into the ship's hold, wherever the ship is by then.
- A sale (`sell`, `place`, `estimate`) is out of the ship's hold, or out of the player's warehouse at the
  station when `from` is `"warehouse"`; what doesn't sell goes back to where it was.
- `estimate` works out what an order would come to now: what trades at once and what would wait,
  the market tax (`MarketplaceSystem:taxPercentFor`; the player has no faction, so it is twice the
  market's), contract fees, and what keeps the quantity down (credits, the hold's room, what the store
  sold from holds).
- `orders()` lists the player's orders with what each has traded and where it stands (open, partly
  filled, filled, cancelled, expired); `cancel` calls one off, giving back what is left of it, and
  `clearEnded` forgets the ended ones. A new player starts with none.
- `averagePaid(item)` is what the player paid a unit, on average, for what they have of an item in the
  hold and in warehouses: every trade the market settles (`MarketplaceSystem:onSettle`) with the
  player's ship as buyer adds to it, with the ship or a warehouse as seller takes its share off. Goods
  moved between the two keep it.

A sale into a bid that a Supply project's haul contract covers earns the contract's fee a unit on top,
out of the project's escrow (`ProjectMethods.payHaul`), as an AI hauler's sale does, and a recovery
contract's cargo earns its fee the same way (`payRecover`); for an order, on what it sells at once. The
player's ship does the delivering, also for goods sold out of a warehouse.

## Warehouses

The player can keep goods at a station (`PlayerWarehouse`): docked there, `store` moves an item from the
ship's hold into their warehouse and `take` moves it back, as much as there is and fits. The warehouse
is made when the first goods go in and is gone once it is empty and paid for. It holds `capacity` of mass
(25 t).

- **The entity.** A warehouse is an entity of its own (`WarehouseComponent`), a child of the player's,
  which owns it, with an inventory for the goods. The market takes it as any holder of goods: it posts
  asks itself, and its sales pay into the player's account. The player's ships, the one they fly and the
  rest, and their warehouses are one trader (`Traders:treatAsOne`): their orders never trade with each
  other, so the player can't sell to themself for a contract's fee.
- **The fee.** Storing costs `feePerUnitHour` a unit and hour at a station of the player's realm: their
  faction's, its liege's, or one of a faction sworn to the same liege (`FactionManager:sameRealm`, as for
  the market tax). Any other station asks `foreignFactor` times as much, so a player of no faction pays
  that everywhere. A station the player owns asks nothing. Goods out on a sell order count too.
  `PlayerWarehouseSystem` works it out every few seconds; it is paid to the station every `billS` of
  economy time (category `storage`), and before goods are taken out.
- **When the player can't pay**, what they have is paid and the rest stays owed. Until it is paid the
  goods can't be taken out, but they still sell there. The station takes none of them.
- **Jumps.** A jump destroys the station and keeps the warehouse, as it is the player's child. `leave`
  first cancels its orders there and notes the station's key in the atlas (`Atlas:keyOf`); `enter` finds
  the station by that key when the player is back. Meanwhile the fee goes on, paid to no one.
- **A station that isn't there any more.** A system's stations are made anew from its history on every
  arrival, so one may be gone, or have another name, on the player's return. The goods are then at
  another station (`rehouse`): of the same faction when there is one, else any with a market, and rather
  one that lets the player dock. A warehouse whose station a load doesn't bring back goes the same way.
  The player is told. A station destroyed while the player is in its system takes the goods with it, as
  does one that is gone with no other to take them.
- **A building site that goes.** One given up by its builders, or destroyed before it is finished, is no
  station yet: the goods stored there move to another station the same way (`onSiteLost`), at once.
- **When the station turns the player away** (doc/script/law.md, "Docking"), the goods stay and the fee
  goes on: the player gets at them once it lets them dock again.
- **Saving.** The warehouse is saved with the player's entity: its goods, its station and what is owed.

## The action line

What the player can do now, or is doing, is one short line beside the reticle, the same for every system
(`PlayerActions`, the HUD's Action line element): a thing and one value of it ("Iron Ore 400"), and under it one
key in a cap with one verb ("R mine"). A key to hold has a round cap. A thin line shows how far something under
way has come, and amber text says why it can't go on.

- **Sources**: docking, the radio, a gate's toll, salvage, going over to another own ship, the scan and mining
  (`PlayerDockingSystem`, `PlayerCalls`, `GateEntrySystem`, `PlayerSalvageSystem`, `ShipSwitch`, `PlayerScan`,
  `MiningGuide`), each with `action(ship)`, which gives its
  `PlayerAction` or nil. One under way goes before one
  offered; else the sources' order decides, so there is never more than one. A new system joins with
  `PlayerActions:addSource` rather than drawing a prompt of its own.
- **Learned keys**: once the player has done an action `learnedAfter` times (`PlayerUsed`), its key's hint goes
  and the thing stays. The counts are saved. A way out ("call off") always shows.

## Mining

The ship's mining laser is fired by hand (`PlayerMining`, `MiningSystem:beginManual`): the mine key
(R, the gamepad's D-pad right) turns it on and off, and with its weapon group picked the trigger holds it on
([Weapon groups](#weapon-groups)). While it is on it fires along the ship's nose, and the player flies
and aims the ship. It takes ore from the mineable rock it meets within its reach (an ore field's, or a belt's
or ring's: [Mining belts and rings](asteroids.md#mining-belts-and-rings)), the most where it hits one
of the deposit's veins, so aiming at a vein pays. Its capacitor empties as it fires and refills before
it fires again. A full hold turns it off.

**Prospecting** (`PlayerProspecting`): the prospect key (G, D-pad left) sends a pulse out from the ship, a ring
that sweeps out to its reach (`Config.game.mining.prospect`, 8 km). The rocks with ore it passed are then marked
on the HUD, the nearest two dozen, for a minute and a half: a diamond in the likely ore's colour (now and then a
wrong one), bigger the stronger its signal, an outline until the rock is scanned and filled after. The marks carry
no text: the action line tells of the one the ship points at. It pulses again after a few seconds.

**The close scan** needs no key: a rock the ship points at from within 1.2 km of its surface is read in
three seconds. What was found stays known and is saved; it is what the rock held then, and is read again when the
ship points at it. A rock that wasn't scanned can be mined. Captains find ore by the same rules
([Finding rocks](economy.md#finding-rocks)). With discovery off a pulse reads the rocks as a scan does.

**The scan view** (`PlayerScanView`, Z turns it on and off while there is
[nothing to scan](sensors.md#scanning-ships-and-wrecks)) shows where a scanned rock's ore is: while it is on,
the rock ahead within the laser's reach turns into a scanner's blue projection of itself with its veins as lines, on
its surface and where they lead down from there, bright where the laser takes its whole rate and faint where it takes
little. It tells by brightness alone, so it reads without telling colours apart. A rock that isn't scanned looks as always. How it is drawn:
[The scan look](asteroids.md#the-scan-look).

**What the HUD shows of it**: each fact has one place, and shows only while the player decides something by it.

| What | Where |
|---|---|
| the next thing to do, the rock's ore and units, the hold while cutting | the [action line](#the-action-line) (`MiningGuide`) |
| the laser's charge | an arc round its [weapon group](#weapon-groups) |
| whether the laser is on a vein | a big dot in its ring on the reticle |
| the finds, and with a full hold the station that pays the most for the ore | marks in the view (`MiningRenderSystem`) |

**Lasers** (`Config.game.mining.lasers`): the player's ship starts with the Mk I; the Mk II and Mk III reach
further, take more ore a second and hold a longer burn. Larger ships have room for larger ones: the Quarry (`m`)
and the Strip (`l`) take the most ore, from close by and in short burns; the Lance (`m`) and the Harpoon (`l`) take
less, from afar and in long ones. Docked, they are modules like any other ([Refitting](#refitting)). A ship built
without a mining laser is lent a Mk I when the player flies it; one whose laser was sold has none
(`ShipFit.minesFromSlots`).

**Old lasers** the player finds ([Signals](discovery.md#signals)) are designs of their own in the same list
(`LaserDesigns`), each with its maker, year and numbers, saved with the game. One is a single laser: any station
fits it for nothing ([Refitting](#refitting)), to one ship at a time and as that ship's only laser. Taken out or
replaced, or its ship sold, it is the player's again, as worn as it was (`condition`): it isn't mended until it is
on a ship once more ([Wear and repair](fitting.md#wear-and-repair)). It is gone with a ship that is lost or taken
from them.

**Selling**: iron, silicate and aluminum ore sell to the chain's refineries and ore works, and water
ice to colonies; copper, beryllium and thorium ore to their sidelines (doc/script/economy.md):
refineries, ore works and power plants.

## Refitting

Docked, the player changes the modules in a ship's slots ([Ship modules and slots](fitting.md)) from the
Loadout screen ([Docked screens](docked-screens.md)): the ship they fly, or another of theirs docked at the same
station. `PlayerRefit` does it:

- **The store** (`offers`): every station sells a module of every design the game has, but the drone's
  capacitor, at its market's prices: a module costs what it does in a new ship (`ShipPrices.modulePrice`), by its
  type, its size and [what its design gives](fitting.md#what-a-design-costs), a mining laser what its model does. The
  old lasers the player found are listed first, for nothing (`foundOf`).
- **One step** (`refit`): the module bought goes straight into the slot, by the rules of what fits where, and the
  station buys the one that comes out. A module can also be taken out and sold, which leaves the slot empty. The
  difference is paid between the player's account and the station owner's, booked under `equipment`.
- **Which slot** (`bestSlot`), when the player picks a module and no slot: an empty one it fits, else in place of a
  module of another design. A mining laser goes in place of one of another model first: a ship's lasers all work as
  its first one does (`StatFold`), so a better one beside the old would mine no better.
- **Selling back** (`worthOf`): `WORTH` (70%, to tune) of what the module costs there, by its health, and a plate also
  by the share of the ship's armor left, so a new one for a shot-up one is no cheap mend; a laser the player found
  isn't sold, but theirs again. The market counts for no more than `PlayerShipSales.MOST_FACTOR`, as
  when a ship is sold, so a module bought and sold back always loses credits.
- **Refused** (`blocker`): a module that doesn't fit the slot, or that the slot has already, whole; a shield or a
  plate for the free slot of a ship with a slot of its own for it ([the rules](fitting.md#the-rules)); a ship that
  isn't docked there, isn't the player's, or has its mining laser on; a player or a station that can't pay; a
  hold that would be too small for what it carries; and a laser the player found that is on a ship already, or
  another laser beside one.

The ship has the new module's numbers at once (`ShipFit`), and its modules are saved with it. Modules aren't
goods: they can't be carried, stored or traded on the exchange, and a station never runs out of them.
`Tests/Fitting/RefitTest` checks all of this.

## The fleet

`PlayerFleet` is the player's ships beyond the one they fly:

- **Buying**: a shipyard sells the player haulers, miners and fighters ready to fly, and its realm's
  warships at the standing they take ([law](law.md#reputation-l2))
  (`PlayerShipyard`: `Shelves`, `offers`, `buy`; `PlayerFleet:buy` goes through it) while it has a hull in
  stock; in a system with no shipyard every market sells them, from afar. Each kind is offered on the
  design the player's next ship of it is built on: their ships of a kind take its designs in turn
  (`designOf`, `SpawnerSystem:designsOf`), and the ship bought is built on that design's seed, so it
  is the ship shown. Its price is its hull's (the yard's asking price, or `shipCost` times its class's
  weight from afar) plus
  its parts' (`ShipPrices`): the guns on its mounts (the design's, the same on every ship of it) and
  the modules in its slots, its mining laser among them. A part is priced as other goods are
  (`ShipPrices.partPrice`): a base price by its type and size, for a module times its design's own
  factor ([What a design costs](fitting.md#what-a-design-costs)), moved by the station's market. Each
  part type follows one good, the item it is (a ship computer, sensor or thruster) or the hub
  intermediate it is mostly made of (circuitry, structural alloy), and its price moves as that good's
  asking price there does, with the same demand and supply modifiers (`marketFactor`). A Build ship
  project pays the same for the ship it orders, at the yard's market. The hull a kind is built from
  (`hullItemOf`, its hull class's) and what a part costs are one function each, so either can change
  on its own. The ship is crewed by the player's employees,
  owned by the player, and joins the economy as an AI captain's: what it earns goes to the player's
  account.
- **Repairs**: any station mends a docked ship when the player asks for it, theirs or another of the fleet
  ([docking](docking.md#repairs)).
- **Flying another ship** (`PlayerShipSwap`: `blocker`, `fly`): see "Flying another of your ships".
- **Selling** (`PlayerShipSales`: `saleOf`, `blocker`, `sell`): a shipyard buys any ship of the fleet
  that is docked there, but not the one the player flies. It pays what the ship would cost new at
  that yard (its hull's asking price and its parts at the station's market, `ShipPrices`), though no
  more than `MOST_FACTOR` times what each costs at the goods' start prices (a market's price stays
  where an order put it, the player's own too, also when it is taken back), less the
  share of its hull's price its hull is damaged by, less the share of each module's price that
  its health lacks, and a plate's armor (`moduleDamage`), less its wear: a share of the rest (`WEAR`, to
  tune), more than a yard's hull price moves when its last hull is sold, so a ship bought and sold
  back at once loses credits. The yard pays from its own account, booked under `ships`, and buys
  nothing it can't pay for. The ship's job ends (a contract it worked is given up) and it leaves the
  scene (`ShipRemoval`). Its hull goes into the yard's stock; its cargo into the hold of the ship the
  player flies, and a ship whose cargo doesn't fit there isn't sold; its crew stays employed on no
  ship, and the next ship the player buys hires them first.
- **Standing orders** (`setOrders`; `EconomyAgentComponent.Orders`): `any` work, `trade`
  (sales and trade routes), `mine` (mining, salvage, sales), `security` (patrols, sweeps, escorts), or
  `escort`: a fighter escorts the ship the player flies for as long as the orders stand, unpaid. The
  job planner keeps a captain to the kinds its orders allow.
- **Projects**: a project the player sets with `takers` own is worked by this fleet (and by the
  player): a Supply project's haul contract pays the player's own haulers out of its escrow.
- **Assignment** (`assign`, `assignedTo`; `EconomyAgentComponent.projectId`): a ship assigned to an
  open project takes that project's contracts only (the job planner's `Agent.Project` against each
  offer's `Project`), besides selling what it carries and parking; its standing orders, an escort's
  too, wait until the project ends. An independent's armed ship (the player's fighters too) takes
  the security contracts open to it as a faction's does.
- **The list** (`ships`): each ship's name, kind, activity, orders, earnings and cargo; its size
  tier (`HullClasses:tierOf`) and hull health, its hold by mass and what it holds most of, what its last
  jobs earned (`EconomyAgentComponent.payouts`), its captain's state, job and direct order, and what
  it carries for its orders (a mining laser, weapons). Docked, the Shipyard screen shows the
  offers and what the yard pays for each ship, and the Fleets screen the fleet (`docked-screens.md`).
- **Names** (`rename`): the player names any of these ships, and the one they fly, on the docked Fleets
  and Ship overview screens. A name is at most `NAME_LENGTH` characters, with spaces tidied
  (`EntityName.clean`); an empty one is refused. It is the ship's `NameComponent`, saved with it, so
  whatever names the ship (reports, the ledger, the map, its label) has the new name from then on;
  a line a report's log already holds keeps the old one. Its hull looks as worn as before: that comes
  from the ship's first name (`NameComponent:getFirstName`).
- **"You"**: `PlayerManager` labels the ship flown (`NameComponent:setLabel`), so `getName` gives "You" for it
  in lists, markers, reports and orders ("you" inside a sentence, `EntityName.within`), and its own name again
  once the player flies another. Its own screens show its given name, else "Your ship". The label is never
  saved. What is kept or passed on (a save, a loss or law record, a report's log) takes the name or the kind in
  plain words (`getTrueName`).
- **Groups** (`assignGroup`, `group`, `groupsOf`, `setInGroup`; `FleetGroupComponent`): ten groups,
  0 to 9, the classic way (`FleetGroupKeys`, the `ShipActions.FleetGroup0`-`9` bindings). Ctrl+digit
  makes group n the ships picked now (none picked: it empties the group), a digit picks group n, and
  the same digit twice within `DOUBLE_TAP_S` picks every one of the player's ships in the system. A
  ship may be in several groups; its groups are a bitmask on the ship, saved with it, so they last
  through a save and through the records of a system the player left (`FarAssets`). A ship sold,
  lost or gone from the system is simply no longer in any group's list. The keys work in flight (not
  while typing, and not while the HUD modes' wheel is held: it reads the digits then) and on the
  map's Command tab, where the digits are the groups and Shift+digit picks a command mode (the
  other tabs keep the digits for their views). The Fleets screen and Command's card of a ship show its
  groups as toggles. For the admiral of a realm's fleet the digit of an empty group, held, opens that fleet's wheel.
- **Lent ships** (`isLent`, `commands`): those a realm lends its [wing leader](careers.md#in-a-realms-service) take
  the player's direct orders and are in every list of the fleet, marked as lent. They are not the player's property
  (`owns`): no sale, no swap, no new name and no standing orders.
- **Wings** (`PlayerWings`): a group with a name; both are the same ten, so Ctrl+digit makes a wing too,
  called by its number until it is named. A wing made on the Command screen ([map.md](map.md#command))
  gets a name by what its ships are, which the player can type over, and stays when its last ship
  leaves; one never named goes with its ships. `create`, `move`, `join`, `renumber`, `rename` and
  `finish` also change the ships in other systems. Lists show a ship under its first wing. The names are
  saved (`player.fleets`), the HUD strip and the orders' answers use them.
- **Direct orders** (`command`, `commandOf`; `AgentCommands`, `EconomyAgentComponent.command`): on top
  of the standing orders, the player orders picked ships to **follow** them (a wedge led by the
  player's ship, unpaced, the Follow slots of `FormationSystem`; a follower more than 20 km behind,
  after the player's travel drive, leaves its slot and flies to the player on its own plan, drive and
  all, aimed again every 10 s, and takes its slot again within 4 km), to **hold** where they are (an armed
  ship patrols a 150 m circle round its spot, so it still fights, unless told to hold its fire;
  another flies back to its spot and holds there), to **move** to a point and hold there (a hold with a
  place, `FleetOrders.spots`: several ships stand round the point in rows across their way, each on its own
  spot, in the order they come in, moved out of planets, moons, stations and a star's heat; while a ship is more
  than 500 m off, `headingFor` gives the point and the lists say it is moving; on the map's Command
  tab), to **attack** the player's target (armed ships only, a hostile target: the `CombatAgent`'s `forcedTarget`, kept while it lives however far it flies; when it dies they resume
  their standing orders), to **assault** a hostile station or ship (armed ships only: a patrol 6 km round it, in
  wings of eight, that fights what defends it as well as the target, until that is gone; on the map's menu), to
  **guard** a ship (an escort of it), a station or a gate (a patrol round it): the
  player's target when it isn't hostile, else the player's ship (armed ships only), to **dock** at the
  player's target station, or the nearest one that isn't hostile and has a port free (a station that
  turns them away sends them to the next; docked, they stay until resumed), or to **resume** their
  standing orders. Convoys ([convoys](convoys.md)) use the same orders. An unarmed ship told to attack or guard says it can't. An order ends the ship's job first: its cargo
  stays aboard, and a contract job (a security contract, or a haul or recovery contract it was
  selling to) is given up, which the player is told. While the order stands the captain doesn't think
  of work (`EconomyAgentSystem:step` hands the ship to `AgentCommands` first, in the `Commanded`
  state), so the job planner never sees it, and an assignment to a project waits until it is lifted.
  A docked ship undocks first. The order stands through a save; when the player leaves the system
  every order but Follow is lifted and the ships fly their standing orders (see fleet jumps). The map's
  right-click menu gives the orders to the picked ships or the one selected. `FleetOrders` gives them to any
  owner's ships: a faction's admiral commands with the same ones ([factions.md](factions.md#admirals)).
- **Fleet jumps** (`FarAssets:carry`, `landCarried`, `gateToward`, `depart`): ships following the
  player within `FarAssets.carryM` (30 km) go through the player's jump with them: they are written
  as records as the old system goes, and come out of the far gate behind the player in a wedge, at
  its speed, still following. **Jump to** (the map's menu, a row for each linked system; the order
  "jump" with a system) sends ships without the player: each flies to the gate toward the next system
  on the route (else that edge of the system) and there goes on as a record in transit (`jumpS`, 180 s
  a jump), queued for `FarAssetsSystem` so no ship goes inside the economy's step. A dreadnought needs no
  gate: it opens [a wormhole of its own](travel-and-weather.md#a-ships-own-wormhole), and ships sent with
  it go through that (`queueOwn`); a fleet that follows the player's own dreadnought goes in before it and
  waits at the far end (`landFleet`). A ship is live again
  when it arrives where the player is, or one of that system's records elsewhere, on its standing
  orders. In transit it is saved with the far fleet.
- **Order wheel** (`FleetGroupKeys`, `FleetOrderWheel`, `orderSlots`): in flight, holding a group's
  digit (`FleetGroupKeys.HOLD_S`) opens a wheel of the orders round the reticle for that group, as the
  HUD mode wheel does; the mouse points, and letting go of the digit gives the order to that group only
  (in the middle, none). A tap only picks; a double tap and hold is the wheel for every ship. An order
  none of the ships can take now (Attack without a hostile target, Resume with no order standing) is
  dim and says why. The gamepad's Guide button (`SquadScramble`) holds the wheel for the picked ships,
  the right stick points; `SquadAttackTarget` (unbound by default) sends them at the player's target.
- **Answers** (`acknowledge`, `tell`, `feed`; the `fleet-strip` HUD element): every order is answered
  in one line from its lead ship ("Group 2, Fighter 4: engaging Marauder 3 (3 ships)", with any that
  can't or gave up a contract), shown as a notice and on the HUD's group strip, which lists each group,
  how many ships and what they do. An order that ends by itself is answered too (its target down, the
  ships docked). The strip is the `fleet` feed (`HudFeeds`), refreshed twice a second; it pops up with
  its news in the Limited preset and stays in its Combat mode.
- **Picking** (`select`, `selectGroup`, `selectAll`, `togglePicked`, `selected`, `isPicked`): the ships
  picked now are the ones Ctrl+digit makes a group and direct orders go to. On the Command tab a
  click on one of the player's ships picks it, a shift click adds it or takes it out, a box dragged
  over empty space picks the ships in it (with Shift, adds them), and a click on empty space picks
  none; the picked ships have a ring. The right-click menu on one of several picked ships gives
  standing orders to every one of them that can carry them out.

## Flying another of your ships

The player can go over to any ship of their own in the system, near or far, without a station (`ShipSwitch`). Ships a
realm lent them are not theirs to fly. **Fly this ship** is offered:

- **On the map and Command**: in the menu of one of the player's ships.
- **In flight**: in the free cursor's menu of the ship, and with the ship as the picked target by a key the action
  line names, held (F, the gamepad's North: the dock key, which is the station's while one is in reach). A short press
  does nothing.

Both ships have to be out of their ports, neither may be opening a wormhole or going through a gate, and the travel
drive of the ship flown has to be off (`PlayerShipSwap:spaceBlocker`: "docked", "jump", "travel", "wreck"). Else the
menu's row is greyed and says why, and so does the action line while the key is held. `PlayerShipSwap:flyInSpace` swaps
the two: a ship far off is brought into the scene first, the drive its captain had on stops, a journey plotted for the
ship left ends, and the ship left holds where it is. The open map stays as it is (`MapView:setPlayerShip`).

While the player is docked, the Fleets screen offers the same for one of their ships docked at the same station, and so
does the ship's menu on the map (`PlayerShipSwap:blocker` says why not: "undocked", "none", "away", "wreck"). A
[captured ship](surrender.md#a-ship-taken-over) is flown as any other and keeps the look it was built with.
`PlayerShipSwap:fly` swaps the two, and calls off a departure either of them had asked for.

- **The ship boarded** leaves the fleet: its captain's order, job, standing orders and project end with
  the crew, who stay on the player's books with no ship. A contract its captain worked is given up, and the
  notice says so. The player gets its controls (autopilot, flight
  control, sensors) and its weapons, fired by hand, and one in a port stays there until they undock. Its hold
  is its own: the size and the cargo stay with the ship.
- **The ship left** stays where it is as a fleet ship, with its hold and cargo, its weapons on their own
  AI. It is crewed again (the people just taken off the other ship first). In open space its captain is told to hold;
  in a port they get a dock order marked `moored`: the ship keeps its port where an ordered ship would give it up to traders, stays
  through the player's jumps, and earns nothing until ordered again (Resume, or any direct order). Left in
  another system it runs no risk of loss while it sits there; an order that sends it off ends that.
  A ship that never had a name gets one. The one New Game built flies in the fleet as a fighter.
- **What was about the ship flown follows the player**: the security contract they had taken, their
  ships' escort and Follow and Guard orders, their escort projects, and ships that gave up and wait to be
  taken over. Ownership, teams, the HUD, the
  map and the docked screens read the player's ship, so they follow by themselves. The picked target
  stays picked unless it is the ship boarded.

**How each ship is built** does not change with who flies it. The fleet keeps a ship in the spawner's
`agents`; the flown one's entry is held by `PlayerShipSwap` (`flown`), so it saves as what it was built
as (`spawner.ship`, or `player.ship` for the player's own build). A load builds it as a fleet ship and
`resume` boards it again; a `player.ship` record marked `parked` builds the player's own ship as a fleet
ship.

Ships load undocked, so after a load a moored ship flies into a port again, at the same station unless
every port there is taken.

## When your ship is lost

The player dies with the ship they fly, for good, and goes on as someone else in the same world
(`Succession`, `Config.game.succession`; the screen and the way into the next ship are
`States/App/LTheoryRedux/NextLife.lua`). The player entity stays, and with it everything it owns; the person on it
changes. There is no game over: loading a save (the quick load key, the pause menu) and the main menu stay open.

- **Watching.** For `watchS` seconds of the running world the camera stays on the ship as it breaks apart. No order,
  key or autopilot acts any more. Its loss is told as any other ship's: the attacker gets the kill, and what was lost
  goes into the log of the wreck.
- **The choice.** One line says who died, where and how ("Mira Voss died at Teyl, killed by raiders."), and under it
  stand at most `choices` people and *Load last save*. The world runs on, without a time limit. A choice whose captain
  is lost meanwhile goes, and the list is made again.
- **Going on.** The picture goes dark for `darkenS` seconds and the player sits in the next ship. The lost one is a
  wreck with its cargo and its log.

| Who | Offered | Ship and credits |
| --- | --- | --- |
| One of the player's **captains** | whenever they have one: those in this system first, then by experience | the ship they fly, where it is; everything stays |
| An **heir**: a new first name, the family's name | without a captain | a plain fighter, paid from the inheritance as far as it goes beyond `leastCredits`; everything else stays |
| A **free captain** of this system | without a captain, and with nothing owned but credits | their own ship (`freeKinds`) and up to `leastCredits` of what is on them |
| A **newcomer** | as the free captain | a plain fighter and `leastCredits` |

The heir and the newcomer start at the nearest station that lets them dock, or where a new game would start. A captain
in another system takes the player there: the system is built as a jump builds one, behind the loading screen
(`FarAssets:captains`, `awaited`). One between two systems arrives where they were heading.

**What ends with a life**, whoever goes on: bounties; open fines, paid as far as the credits go beyond
`leastCredits`; contracts taken, at no cost to anyone's trust. Captain and heir keep `standingKept` of the standing with
each realm, good or bad. A stranger inherits nothing: the credits go to the realm that holds the system, projects and
operations are called off, stored lasers and people without a ship go their own way, and the standing is gone. The
Codex, the map and the guided start stay as they are for everyone. Someone who dies during the guided start is helped,
once, to as many credits as a new game gives.

**Nothing is saved between two lives**, by hand or by itself. The lives that ended are kept
(`Succession.former`, saved as `player.lives`): name, birth, home, ship, place, how and by whom. The history gets a
line for each ("Mira Voss dies at Teyl"). `WorldEvents` reports `PlayerDied` and `PlayerWentOn`, and each life is a chapter
of [the player's story](story.md). No enemy remembers who the player was.

## What the player leaves in other systems

A jump tears down the system the player leaves (`LimitTheoryRedux:leaveSystem`), but not what they
own there. `FarAssets` first writes their ships (all but the one they fly) and stations, with their
parts, cargo and crews, into a record of that system, as a save writes the world
(`EntitySerializer` of that part alone). When the player comes back, everything returns after the
system is built (`FarAssets:enter`): where it was, with what it held and the orders it had. A station
they are building or extending goes on without them, and so does what the system's
factions are building, kept in a list of their own ([construction](construction.md#while-the-player-is-away)). While
the player is away it stays where it was, each ship goes on earning and may be lost, and each
station goes on earning and may be robbed. Each ship
and station is a record of its own (with its parts, cargo and crew), so each can take orders on its
own.

- **Earning away.** A ship earns at its own rate (`FarAssets:rateOf`): what its books show it made
  for the player (`EconomyAgentComponent`: earned less its crew's wage shares and its purchases) over
  its time at work since it `joined`. A ship with less than `minAge` of work is judged by the
  system's ships of its kind that have worked longer; an escort earns nothing. `FarAssetsSystem`
  pays the records' rates into the player's account (category `far fleet`) every `settleS` of game
  time. When the player is back, each ship's books get what it made away, counted before wages so its
  rate holds.
- **Losses away.** A far ship is lost at the rate the live economy loses its ships (`lossPerS`: ships
  lost a day over the fleet, from `CivRates.measured`), times the system's `danger` from the history:
  3 where the system is contested, 2 where no faction holds it. Each ship draws its hazard threshold
  when the player leaves and sums its hazard at every payment (none for a ship
  [moored](#flying-another-of-your-ships) in its port). Past the threshold, the ship earns no
  more, the loss waits in `FarAssets.losses` for the player's views (`takeLosses`), `FarShipLost` tells it, and the ship and
  its crew are gone when the player comes back.
- **Stations away.** A working station goes on trading into its own account (`FarStations`, kept in its
  record as `trade`). It makes what its modules make at start prices, less what they use, for the share of
  the time they ran before the player left, at most a tenth (`StationRaidConfig.awayUptime`). A station
  too new to tell gets that tenth. Raiders come at the risk a far ship has of being lost, once an hour at most, and only
  when a station without guards would be worth it to them, as in a
  [raid on a station here](factions.md#raids-on-stations). They take 30 % of what it made since they last came
  and of its goods, of these no more than their holds carry, and the player is told (`takeNotices`). Each ship that
  guarded the station when the player left saves a tenth of that (`guardsEnough`): with five guards half as much is
  lost as with none, however long the player is away, and with ten nothing. It is never destroyed. When the player is
  back, the station's account gets what it made, once: the record goes then.

- **References.** A record names the player and the ship they fly (`game:player`, `game:ship`), so
  ownership, wages and an escort's ward hold. A reference to anything else outside it (a station of
  the system, a ship it was following) is let go, as a save lets go of what it doesn't hold; the log
  counts them.
- **Orders away.** A far ship can be sent to another system (`FarAssets:order`); the map's RECALL
  sends a system's ships to the player's (`recall`). The order goes by data link through the gates
  and reaches the ship `linkS` seconds a jump after it is given (20 s a jump), counted on the routes
  the player knows. Then the ship flies there (`GalaxyRoute.plan`), `jumpS` seconds a jump (180 s:
  flying to the gate and the lane), earning nothing on the way and at a peaceful system's risk.
  It arrives in the player's system out of the gate from where it came (at the edge toward it
  without one). Elsewhere it joins that system's records. A station stays where it is. The HUD
  tells of each order carried out and each arrival (`takeNotices`).
- **Saving.** The records are saved as they are (`player.farAssets`), those on their way too. Their sections keep their
  versions, so they migrate as a save's do when they come back.
- **Testing.** `Core/SystemSwitchTest` buys a hauler with cargo aboard before the first jump. It
  checks that the ship waits in the home system's record while the player is away, and that the
  record goes through a save file. Back home, the ship is in the fleet again, where it was when they
  left, with its cargo, crew and owner. Given books of a ship that has earned a while, it pays
  the player while away and its books show it. A second ship bought with it, its threshold set to
  0 while away, is lost: it is gone on the return, and the loss is listed. With
  `LTHEORY_SWITCH_RECALL=1` the test instead recalls the ship while away (short delays) and checks
  that it arrives after the link's delay and the jump, out of the gate from home, with its cargo and
  crew. Goods in a warehouse at a home station, some of them on a sell order, are kept through both
  jumps and are at that station again, their fee having gone on.

## Stations of your own

A station the player founds ([construction](construction.md#who-builds)) works as any other: it trades out
of its own account, makes what its modules make and hires guards. `PlayerStations` is what the player does
with it:

- **Money.** `move(station, amount)` puts credits into its account or takes them out, for a station in the
  player's system: no more than the giver has free (an operation's pool stays whole). Its takings stay in
  its account until they are taken. The net worth counts what its account holds, in another system with what
  it made since the player left. The Finances screen lists the stations with what each holds and earns.
- **Guards.** A station hires guards out of its takings when it is threatened, and one of its faction's has
  standing guards ([projects](projects.md)). `setHiresGuards(station, false)` has it stop
  (`SecurityProjectSystem:setHiring`): its contracts end, and what they held goes back to it. The choice is
  saved with the station (`SpaceStation.noGuards`). `defence(station)` counts its guns, its drones, the ships
  on patrol at it and what it sets aside for guards.
- **Its own page** is the station's menu ([docked station screens](docked-screens.md)): its modules and what
  each does now, its stock and its guards, with Extend station and the guard switch.

`Player/PlayerStationTest` checks it.

## Your assets, anywhere

`PlayerAssets` is everything the player owns in the live system as one list: the ship they fly, the
fleet (`PlayerFleet`) and any station whose owner is the player. Each row has what the views show
(class, activity, orders, earnings, cargo, hull, distance from the player's ship) and the entity.
The list is rebuilt at most twice a second, so the HUD and the map can ask for it every frame.

- **Flight HUD** (`AssetsRenderSystem`): while the player owns anything beside their ship, a compact
  panel at the right under the mission tracker lists it: hull bar, name, distance, orders and
  activity. Under the rows, a line counts what they have in other systems (`FarAssets:counts`), and
  each ship lost there gets a red line for `alertS` seconds (the panel takes `FarAssets.losses`). It
  only reads.
- **The Command screen's list** (the Assets key, K; [map.md](map.md#command)): all of it in groups, with
  each ship's and wing's orders. `AssetAlerts` tells it which were hit in the last seconds.
- **The map's Assets panel** (`MapAssets`, its button under Missions on the Map tab): every
  asset with its hull, activity and distance; a click on a name selects it and flies the view there;
  a fleet ship's standing orders are toggles (any, trade, mine, patrol, escort; those its kit cannot
  carry out are dimmed); GO TO sends the autopilot. Under them, ELSEWHERE: a row for each other
  system the player has ships or stations in (`FarAssets:summary`), with the system's name, what is
  there, what it makes a minute, what it made since the player left, how many ships were lost, and
  RECALL (or, once ordered, when the order reaches them); then the ships on their way and when they
  arrive (`FarAssets:journeys`).
- **On the map** the player's own ships and stations are drawn in their own colour and named where
  there is room; own ships show wherever they are (other ships only in contact range), and their
  right-click menu gives standing orders besides the autopilot.

## Contracts and projects

`PlayerContracts` is what a Projects screen reads and calls:

- `open()`: the open contracts the player's ship may take (each project's `takers`), best paying
  first. A haul pays when the player sells the item to the station's bid; a bounty when the player's
  ship hit the target last before it was destroyed (`DamageEvents`); a rescue when the player saved the
  ship ([factions](factions.md#rescues)). A patrol, sweep or escort is
  taken with `accept` (one at a time; `current`, `abandon`): it holds the contract's slot, and
  `PlayerContractSystem` counts the time the player's ship is on post (a patrol within ten station
  radii, a sweep within its hotspot's reach, an escort by its ward; docked time doesn't count) and
  pays it when served (a patrol or sweep after its duration on post, an escort when the ward has
  arrived with the player by it), out of the project's escrow or by its owner when the project has
  ended. Unserved, it lapses after four times its duration (at least ten minutes). Secure contracts are
  open to any captain not hostile to their owner, the player included. `Testbeds/PlayerSecurity` takes
  and serves a patrol.
- `create(spec)`: a project of a `ProjectDefs` kind owned by the player, with its budget out of the
  player's account and who may take its contracts (`own`, `allied` or `anyone`).
- `own()` and `cancel(project)`: the player's projects, and calling one off (its escrow comes back).
- `escortMe(seconds, budget, takers)`: an Escort project for the ship the player flies; it fails when
  the ship is lost. `escortSpec` builds its spec, which an operation's Escort task uses too.

## Calls

What the player can say over the radio now is on the [action line](#the-action-line), with one key
(`ShipActions.Answer`, J, or South on a gamepad), whatever it is about. `PlayerCalls` asks its **sources** in their order, and the first that
has something to say is offered:

- someone demands the player's cargo or credits ([surrender](surrender.md)): the key gives in, silence refuses;
- a ship gave itself up to the player and is within `boardM`: the key takes it over, and it follows in the fleet;
- the player's target, hit by their side in the last `hitS`: the key demands what it has to give;
- a pirate realm hailed the player: for `offerS` after it, the key pays for its [protection](law.md#pirate-realms-l10);
- a ship calls for help and pays for it: the nearest one the player hears, for `offerS` after it called. The key
  takes the contract as the tracked mission. After that it is on the Contracts screen only.

A call that can also be talked over (`held`, with its `heldVerb`: "agree, hold to talk") is said when the key is let
go, and held for `ActionBinding.holdThreshold` the key does the other thing. A key that went down on one call never
answers another.

A feature that lets the player say something adds a source (`addSource(order, find)`), not a panel. In a port, or
on the way in or out, the line and the key are the port's.

## The player's faction

`PlayerFaction` gives the player a [faction](factions.md) of their own.

- **Charter.** At a station, for `charterFee` paid to it (`charter(station, name)`; `whyNot` says why
  the player can't). The faction is of the player's kind (`Enums.FactionType.Player`). The player
  is its member (`FactionMembershipComponent`), so their ships and stations are its own, and their
  weapons team becomes the faction's. A player has one faction.
- **Sworn to the governor.** Chartered in space another faction governs, at peace with it
  (`TerritoryManager`), it swears to the governor, as a sub-faction of the history does
  (`AllegianceComponent`, loyalty `startLoyalty`). It starts friendly with its liege. Its traders pay
  the realm's markets the domestic tax. Every `levyPeriodS` it pays the liege its levy
  (`TerritoryManager:levyOf`) of what the player earned since the last levy. The liege takes its
  side: whoever hits the player, the liege turns against too (`FactionSystem.liegeShare`).
- **Service.** Chartered by a player in a realm's service it swears to that realm (`swear`).
- **Independence.** `declareIndependence` follows the history's rule, and ends the service of the realm.
  A faction with at least
  `warRatio` of its liege's ships here goes to war with it; a weaker one splits coldly, at a cool
  disposition.
- **Notices.** The player is told of the charter, each levy paid, each war the liege enters (as taking
  their side when the enemy is theirs too; the liege's wars are looked at every `watchPeriodS`) and the
  independence: cards with the missions' (`MissionRenderSystem`), after any mission's.
- The faction goes with the player through a jump (`gameEntities`) and is saved (`player.faction`).
  In another system its liege is the live faction of the same name, when the liege holds stations
  there (`rebind`, starting from the disposition its loyalty gives); where it holds none, the faction
  is sworn by name only and pays no levy.

`Player/PlayerFactionTest` checks it in a Galaxy game.

## Finances

`AccountManager:keepBook` keeps an owner's book: what its moves add up to by category, never taken
as the ledger is, and its latest 60 moves (`movesOf`): when, the category, the amount, and what the
move was for when its caller says (an `AccountNote`: a trade's item and quantity, the other party; a
transfer names each side's party itself). Moves of one moment that are the same (the trades one order
settles at once) are one.

`PlayerFinancesSystem` keeps the player's book from the start. Every minute it samples their
balance, their net worth and what each category moved since the sample before (the latest four
hours), and every hour their net worth (the latest 30 days). `worth()` is credits, the hold and every
warehouse at the best bids the player knows of, and what the open orders hold (a bid's credits, an
ask's goods valued as the hold's) and what their stations' accounts hold, the samples' and the Finances screen's alike; `worthLine(span)` the
net worth over a span, `period(back)` what each category moved in the last hour (`periodS`) or the hour
before,
`moves()` the latest moves and `categories()` the book. It is saved (`player.finances`, a move's
item by name), so a load keeps the book, its moves and the samples; the session's start (the credits
tile's change) starts again. `Save/PlayerFinancesSaveTest` checks the round trip.

### Project reports

`PlayerReportsSystem` keeps a report of each of the player's undertakings, for the Finances screen's
Project reports ([docked station screens](docked-screens.md#cargo-hold-fleets-contracts-and-shipyard)):
one per operation, across all its runs and steps; one per project made outside an operation; and one
per contract the player took or was paid by. A report keeps the money of each game day (24 hours of
economy time, `dayOf`) by category for the last 8 days (`keepDays`), and a log of its latest 200
entries (`keepEntries`): money moves, funds put in or taken back, its ships attacked (one entry per
attacker every 5 minutes at most, `attackS`, adding up the damage) or lost, and notes (a run started,
a project done or failed, a contract taken or ended). Past 40 reports (`keepReports`) the oldest that
nothing runs for goes.

What a report books is what was spent, not what was set aside: the moves its ships make (it watches
the player's account, `AccountManager:watch`; a move names the ship that made it, and a ship counts
for the run it is assigned to) and what its projects pay contractors or spend on ships out of escrow
(`ProjectManager:onPaid`). Money put into escrow or given back is in the log as funds but not in the
result. A move that names its project goes to that project's report. `totals(report, day)` reads a
day's income, expenses and result; `fundsOf` what it holds (a project's escrow; an operation's pool
and the escrow of its running step); `addFunds` puts more in from the player's free credits;
`underThreat` whether a ship of it was attacked or lost within a day. Reports are saved
(`player.reports`); operations aren't yet, so after a load an operation's report keeps its days and
log but has no funds or run any more. `Save/PlayerReportsSaveTest` checks the round trip and that
damaged data is dropped or reported.

## The ship and the system

`PlayerShipInfo:summary(ship)` reads a ship of the player's, the one they fly by default, for the
Ship overview and Loadout screens (its class is the fleet kind for a ship of the fleet, flown
[or not](#flying-another-of-your-ships)): hull, flight numbers (how fast it speeds up and turns for the
mass it has now, too), defense, engines, the afterburner's
fuel against its tank, hold, its mounts (the hull's sockets, with the weapon its battery puts on
each and the weapon group that fires it), its weapon groups (`PlayerWeaponGroups.groupsOf`, read
without changing the ship, so a ship never flown shows the default groups), its capacitor and the
power its fitted modules supply and draw. `kindOf(ship)` says what the ship is in words.
`PlayerIntel` is what the player knows of the system, which so far is every market: `market()` (each
item's prices at every market, best bid and ask), `stations()` (by distance from the player's ship,
with threat) and `hotspots()` (`ThreatSystem`'s, the most dangerous first).

## Operations

`PlayerOperations` keeps the player's library and runs, for the docked Projects screen
([docked station screens](docked-screens.md#projects)):

- A **task** is a project spec the player keeps: a `ProjectDefs` kind, its target (a station, an item
  and how many more for Supply; a station for Secure and Guard; a hostile ship for Destroy), who may
  take its contracts, the money it puts in each run, and when it gives up. Build ship and Fleet run
  for the player too: the ships come beside the shipyard, crewed by the player's employees, into the
  player's fleet. Build station founds one beside a station, a planet or a field the player knows
  (`places`), or at a free spot chosen on the map (`buildAt`; the spot is only of use in its own system),
  through `ConstructionSites`, which says what it costs (`quoteOf`) and makes its project once
  the site stands; its run waits while the player is in another system. Extend station does the same with
  a module of a station of theirs (`operationAt` finds or makes the operation for one). Escort doesn't (its contracts cover NPC haulers' laden legs; the fleet's escort
  orders guard the player's ship); `problem(task)` says why a task can't start.
- An **operation** (a project, on the screen) is a named chain of tasks, run once or in a loop from a
  step. A new chain starts as a draft (`newDraft`), which can't run until `form` makes it an operation
  of the library (`form` on a formed one makes a copy).
- **The flow**: each step goes on with the one below it, unless it has its own next (`setNext`:
  another step, or "stop"); after the last, the operation's loop comes round from `loopFrom`. A step
  that goes back can do so a set number of times (`cycles`: the looping step then has run that many
  times, and it goes on below; `loopCycles` for the loop after the last). Change steps with
  `insertStep`, `removeSteps` and `swapSteps`, which keep each next pointing at the same step;
  `nextStep(run, i)` is where a run goes after step `i`. A task with `runIf = "notDone"` is skipped
  when its done condition already holds as its turn comes (`alreadyDone`, judged with
  `ProjectConditions`), at most once round the chain.
- **The player's ships on an operation**: `assignOperation(op, ship)` has every task of the operation
  name the ship (the running run's copies too, so it joins the step running now) and starts the
  operation when it isn't running; `unassignShip` takes it off again (it leaves the step's project; the
  run goes on). `shipsOf(op)` lists the ships its tasks name, `runOfShip(ship)` the run a ship works
  for now.
- A **run** starts an operation: each step becomes a project of the player's (`PlayerContracts:create`)
  with its money in held in escrow out of the player's account. When the step's project is done the
  next step starts; after the last, a loop starts again from its step; a step that fails or is called
  off ends the run (`stop` calls it off, its escrow back). A run keeps copies of the tasks as they were
  when it started, so the library can change while it runs, and a log of what happened.
- **Leaving the system** ends every open project of the player's but a building, which is kept with its
  system (`FarAssets`): what each still holds goes back to them, its run stops, and a notice names them
  (`callOffLeftBehind`).

### Money

Each run has a **pool** (BFett, on the economy mock): money set aside out of the player's account for
it. It opens with the operation's funds (`econOf(op).funds`, as far as the free credits go) and the
operation's reserve (what other operations sent it while it wasn't running). A step's escrow is drawn
from the pool first; what the step didn't spend comes back to it, what it spent is the run's cost.
What the run's ships earn while working on its step (their captains' booked earnings) is its income.
Each round, and at the end, the round's net profit (income less costs) is shared out by the
operation's income rules (`rules`: a share to "me" or to another operation), above the float it keeps
(`float`), so a share never eats into the project itself; money for an operation that isn't running
waits in its reserve. When the run ends (done, failed or stopped), what is left is the player's again.
`transfer(from, to, amount)` moves a lump sum between the player's free credits and the pools (or an
operation's reserve), no more than the source holds.

A pool is an earmark: the credits stay in the player's account (escrow refunds and the ships'
earnings go there as before), so no money is made or lost; `setAside()` is what the pools and reserves
hold, `freeCredits()` the rest.

`PlayerOperationsSystem` follows the runs every second (at PreSim, so not while paused). It also names
and measures any owner's project for listings (`projectName`, `ownerName`, `progress`,
`needsAttention`, `contractText`, `describeCondition`). A new player starts with an empty library;
`PlayerOperationsSystem` seeds it once with a Supply task and an operation (`seed`), so a library the
player empties stays empty. The screens only read and ask; they don't seed.

## Dropping and venting cargo

On the game menu's Ship tab (`doc/script/map.md`) every item in the hold can be dropped or vented, a
unit or all of it (`PlayerCargo`). A drop leaves the goods in a canister (`CanisterSystem`) thrown
clear of the ship to its side, drifting on as the ship moved and tumbling slowly; the player's ship
takes the goods back when it comes within 60 m of the canister, as much as its hold has room for,
once it has been farther from it than that. Cargo given up to a raider stays theirs while the truce
lasts.
A canister is gone after half an hour, and with its system. Venting destroys the goods. Neither
works docked.

## Testing

`Tests/Player/WarehouseTest` moves goods in and out of a warehouse in a small world, and checks its room,
the fee by whose station it is, its bill, a player who can't pay, sales out of the warehouse (at once
and by an order, and none to the player's own ship), a haul contract's fee and a mission's delivery for
them, the net worth, a system left and entered again, goods moved to another station when theirs is gone,
a lost station, and a save and a load.

`Tests/Player/SuccessionTest` has the player die in the guided start, with credits alone, with a captain here, with one
in another system, and with a station: it checks who is offered, that nothing is saved meanwhile, what each inherits,
the wreck with its cargo and log, and a save and a load after each (`LTHEORY_LIFE_SHOTS=<dir>`: the choice, the next
ship, the wreck's log).

`Tests/Player/PlayerMiningTest` points the ship at a rock with ore and checks the prompt, that the
laser takes ore while the player keeps the controls, more on a vein than off one, that an empty
capacitor stops it until it refills, that it follows the laser onto another rock, and that a full hold
turns it off. `Tests/Player/MiningTripTest` flies whole mining trips with the starting ship and logs how long each
part takes and what it earns. `Tests/Player/WeaponGroupsTest` checks the groups made from the fit and shown in the
HUD's feed, that the wheel picks round the ends and once a turn, that the trigger fires the picked
group's mounts alone and holds the mining laser with its group picked, and that the groups and the pick
last through a save and a load (`LTHEORY_WEAPON_GROUPS_SHOTS=<dir>`: the HUD row). `Testbeds/PlayerDocking` runs the main game with its economy, puts the ship by the first station,
docks there, buys and sells, undocks, and checks each step. `Tests/Player/BusyPortsTest` fills that
station's ports and checks that the player goes before ships still flying in, waits for a port while
every one holds a docked ship, docks once one frees, and that the undock key calls the wait off. `Testbeds/PlayerFleet` docks at the
shipyard, buys a hauler and a fighter, gives them trade and escort orders, sets an own-ships Supply
project, and checks that the hauler trades and the fighter escorts the player, then assigns the
fighter to a Guard project of the player's and checks that it guards the project's station. `Tests/Player/FleetCommandTest`
orders a trading hauler, an escorting fighter and a guard on contract to follow the player, and
checks that the contract given up is reported, that they form on the player's ship and keep apart
(also on the travel drive), that Hold keeps them within 500 m of their spots, and that Resume has
them working again within 10 s. `Tests/Player/FleetAttackTest`
has three fighters attack a marauder the player targets and checks that they engage it and no other,
that they resume when it dies, that an unarmed hauler says it can't, that a guarded station is
patrolled, and that Dock docks the group. `Tests/Player/FlyOwnShipTest` docks the player and a hauler
at the shipyard, takes the hauler and later the first ship back, flying in between, and checks that the
hold, the cargo, the weapons, the taken contract, the escorts and the fleet follow, with no captain or
order left on the ship boarded and no ship twice or gone, also after a save and a load
(`LTHEORY_OWNSHIPS_SHOTS=<dir>`: Fleets and Loadout). `Tests/Player/ShipRenameTest`
names a ship of the fleet and the one flown, and finds the names again after a save and a load.
`Tests/Player/FleetGroupsTest`
buys three ships, makes two groups that share one with Ctrl+1 and Ctrl+2, picks them again with the
digits and every ship with a double tap, checks the groups through a save and a load, a box on the
Command tab that picks the three for the menu, the digits still switching views on the other tabs,
and that a sold or lost ship leaves its groups. `Tests/Player/FleetCommandInputTest` checks that a tap
of a digit only picks, that holding it opens the wheel for that group, that the order the mouse
points at goes to that group only and is answered, that the strip shows both groups, and that letting
go in the middle or holding an empty group orders nothing (`LTHEORY_FLEET_SHOTS`: the wheel and strip).
`Tests/Player/FleetJumpTest` has two fighters and a hauler follow the player through a jump and checks
that they come out beside the player still following and take their slots, then orders them back to
the system the player came from and checks that they go on as records in transit at the gate, that a
save and a load mid-transit keep them, and that they are live there on their standing orders once the
player is back and their time is up.
