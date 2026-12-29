# HUD feeds

The HUD draws from **feeds**: plain tables that hold what the player's ship
knows this frame. `script/Modules/UI/HudFeeds.lua` fills them from the ECS. A
HUD element ([HUD elements](hud-elements.md)) reads only the feeds, never the ECS. So an element can show the
data its own way, but never more of it than the feed holds, and it keeps
working when the game systems behind it change.

| Feed | What it holds | Nil while |
|---|---|---|
| `flight` | speed, top speed, top speed at full boost, top speed with the travel drive (capped by the gravity well), whether the travel drive is on | no ship |
| `ship` | the ship's meshes (for its hologram), shield, armor and hull (0 to 1; 0 for a shield or armor it doesn't have), how fast it turns about its own axes | no ship, or no meshes |
| `navigation` | travel drive state and charge; the gravity zone and its travel cap; the autopilot's target, whether it is still planning, its ETA, the distance to the target, the distance to the route's next corner and how many corners follow; the docking's phase (`none` while the player flies) | no ship |
| `view` | the camera mode and its name, whether the player flies the ship, whether the camera is on the ship (flying it, or the orbit camera following it), whether marks have names (Settings > Interface), which things the free cursor names itself | no ship |
| `sensor` | the sensor picture (`SensorPictureData`, see [Sensors](sensors.md)), with how close other ships still find this one while its cloak runs | no ship, no sensor, or no rigid body |
| `places` | the stars, planets, moons, stations and gates the player knows, at any distance: kind, name, position, distance, size, and whether the sensor marks it itself (`HudPlaces`) | no ship |
| `aim` | the flight's cursor and dead zone, the nose, where the guns point, the Aim Assist setting, the target (name, distance, shield, hull, picked or found by the assist), the lead of each kind of weapon and its assist weight, a missile lock, the mining laser's aim (`PlayerAim`, see [the player](player.md)) | no ship |
| `weapons` | the capacitor's charge (0 to 1; none without a capacitor), the seconds it lasts a cloak that runs (none while none does), the weapon groups (each one's kind, its weapons' icons, whether it fires, the mining laser's charge while it is on) and the picked one (`PlayerWeaponGroups:feed`); whether the trigger is held is the aim feed's | no ship, or neither a capacitor nor weapon groups |
| `comms` | the radio's calls of the last seconds ([Radio](radio.md)), as many as Settings > Interface > Radio Calls shows: who speaks, how they stand to the player, the words, and a distress call's distance | nobody spoke lately, or the setting is off |
| `action` | what the player can do now or is doing, one thing at a time: the thing, one value, its key and verb, how far it has come (`PlayerActions:current`, see [the player](player.md#the-action-line)) | no ship, or nothing to do or tell |
| `missiles` | the guided missiles in flight that still steer and close in on the ship (`ProjectileSystem:homingOn`): how many, and the seconds until the nearest hits at the speed it closes in | no ship, or no such missile |

The field lists are the `---@class Hud*Feed` annotations at the top of
`HudFeeds.lua`.

## Refreshing

`HudFeeds:setPlayer(player)` says whose ship the feeds follow. From then on,
every feed refreshes once a frame before rendering (the `PreRender` event),
after every simulation stage. So the feeds hold the state that frame renders.
The sensor system updates after the simulation step (`PostSim`, see
[Sensors](sensors.md)), so the sensor picture never lags it.
- The feeds are game data: they keep refreshing whether or not a HUD is on
  screen. The pause menu, the map or any other screen over the HUD doesn't
  stop them.
- While the game is paused they refresh with a time step of 0.
- `HudFeeds:setPlayer(nil)` stops the refresh and empties them.

The In_Game view hands its player on with its own `setPlayer`, then draws
from the feeds:

```lua
local HudFeeds = require("Modules.UI.HudFeeds")

HudFeeds:setPlayer(player)              -- once, when the ship comes or goes

-- anywhere that draws, every frame
if HudFeeds.flight then                 -- nil: no ship
    speedTape:update(HudFeeds.flight, dt)
    shipPanel:update(HudFeeds.ship, dt)
end
```

The sensor's elements (`UIComponent.SensorHud`) draw from the sensor feed the
same way: `sensorHud:update(HudFeeds.sensor, dt)`.

Each refresh builds new tables. Read them; don't change them, because other
elements read the same tables.

## Events

Beside the feeds, each refresh notes **events**: what just happened. They tell
a HUD element that pops up when it has news (see [HUD elements](hud-elements.md)).

| Event | When |
|---|---|
| `hit` | the shield, the armor or the hull dropped |
| `speed` | the speed moved by a step (`HudFeeds.SPEED_STEP` of the top speed), again with each step while it keeps changing |
| `drive` | the travel drive charges, travels or slows down, or the autopilot flies; once more as either stops, and when the player asks for the drive too near a station |
| `zone` | the ship entered another gravity zone |
| `camera` | the camera mode changed |
| `contact` | the sensor, or another ship of the player's, hears something it didn't |
| `tier` | something is known better (a tier from 2 up that it hadn't had) |
| `target` | a new target, heard or not |
| `scan` | the sensor scans |
| `pulse` | the sensor sent a pulse |
| `fire` | the trigger is held on the ship's weapons |
| `missile` | a guided missile closes in on the ship (at every refresh while one does) |
| `group` | another weapon group was picked |
| `radio` | someone near spoke over the radio |

- **The clock:** `HudFeeds.events` holds the time each event last happened,
  on the feeds' clock `HudFeeds.time`. The clock counts simulated seconds, so it
  stands still while the game is paused.
- **How long ago:** `HudFeeds:since(name)` gives the seconds since an event, and
  `math.huge` if it hasn't happened.
- **An event that lasts** (a scan, the travel drive at work) happens again at
  every refresh while it lasts.
- **A first value is no event:** a new ship or the first refresh sets no
  events. The sensor's picture is different: what it hears, knows and targets
  is news the first time too.

```lua
if HudFeeds:since("hit") < 5 then --[[ hit in the last 5 s ]] end
```

## Rules

- Anything new for the HUD to show starts as a feed field, filled in
  `HudFeeds.lua`. Then elements can draw it.
- A feed holds only what the player may know: the sensor picture, not the
  objects behind it.
- Developer tools that no player sees, such as the sensor tuning panel, may
  read the game directly.
