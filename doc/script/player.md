# The player in the economy

The human player takes part in the economy as any other owner does: an account, a ship they own with
a hold, markets they trade at, contracts they may take and projects they can set. The `Player` module
(`script/Modules/Player`) holds this; the main game (`LTheoryRedux`) starts it with the player's ship.

## The player

`PlayerManager:begin(ship)` makes a player entity with an account of `Config.game.player.startCredits`
and makes them the owner of the ship they fly (`Economy.Ownership`), with a hold of `holdCapacity`.
What the ship earns or spends goes through the ship's ownership to the player's account
(`AccountManager:accountOf`). The player is independent, with no faction, so only marauders are
hostile to them. A swapped ship (`replacePlayerShip`) is given to the player the same way, and the
player goes with the ship when a game ends.

## Docking

`PlayerDockingSystem` finds, every quarter second, the station the player could dock at: the nearest
with docking ports whose hull is within `dockRangeRadii` of its radius. The HUD then shows the dock
key and the station's name.

- **Dock** (F): asks `DockingSystem` for a free port. The docking's navigation order flies the ship to
  the port's approach point and the glide takes it in, as for an AI ship; the player's manual input
  lets go of the ship meanwhile, as for the autopilot. The flight keys during the approach call it off.
- **Docked**: the ship is held in its port; the cursor is freed and the ship's keys rest, and the HUD
  shows the station's market.
- **Undock** (J, or F again): the ship glides out, and once it is clear the player flies it again.

## Flying

- **Chase camera**: the cursor's place on screen steers (its offset from the centre is the turn
  rate). The system cursor is hidden and kept in the window, recentred when the mode starts, and the
  HUD draws the aim marker there in the same frame as the view (`PlayerController:aimMarker`), as
  legacy did; a faint line from the centre shows how hard the ship turns.
- **Mouse motion**: the engine sums a frame's raw mouse motion into the delta axes
  (`MouseState::update_raw_delta`), so first-person aim, drive steering and the orbit and free
  cameras see the whole movement, at any frame rate. Cursor moves don't add to it: each comes with
  raw motion too. The orbit and free cameras' sensitivities are radians a point of motion (the free
  camera's times the Mouse Sensitivity setting).

## Trading

`PlayerTrade` lists the docked station's market (`rows`: each item's best ask and its quantity, the
best bid, a haul contract's fee for delivering it there, and what the ship holds) and buys and sells
at once at the best prices (`MarketplaceSystem:buyNow`/`sellNow`). A sale into a bid that a Supply
project's haul contract covers earns the contract's fee a unit on top, out of the project's escrow
(`ProjectMethods.payHaul`), as an AI hauler's sale does.

## Contracts and projects

`PlayerContracts` is what a Projects screen reads and calls:

- `open()`: the open contracts the player's ship may take (each project's `takers`), best paying
  first. A haul pays when the player sells the item to the station's bid; a bounty when the player's
  ship hit the target last before it was destroyed (`DamageEvents`). Patrols, sweeps and escorts are
  listed but only NPC captains take them for now.
- `create(spec)`: a project of a `ProjectDefs` kind owned by the player, with its budget out of the
  player's account and who may take its contracts (`own`, `allied` or `anyone`).
- `own()` and `cancel(project)`: the player's projects, and calling one off (its escrow comes back).

## Testing

`Testbeds/PlayerDocking` runs the main game with its economy, puts the ship by the first station,
docks there, buys and sells, undocks, and checks each step.
