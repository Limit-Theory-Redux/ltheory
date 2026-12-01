# Travel and weather

Travel between places is something you see happen, and space between the stations has weather:
ion storms that slow and push ships, blind their sensors and change which routes captains take.

## The travel drive's moments

The travel drive (`TravelDriveSystem`, `Config.game.travelDrive`) goes idle → charging → active →
decelerating → idle. It snaps in: once charged, the ship whips up to the zone's cap in `1 / rampUpSpeed`
seconds. Switched off at speed it snaps out, braking to its own top speed in `snapOutS`; the
autopilot's braking law brings a ship onto its goal over a few seconds, slow enough to keep turning
onto it, and releases the drive at the end; see [flight](flight.md). The changes that matter to the eye are reported to `JumpEvents`
(`Shared/Helpers/JumpEvents.lua`), a list of listeners told at once:

| Moment | When | Reported by |
|---|---|---|
| `spool` | idle → charging (the ship asked for its drive) | `TravelDriveSystem` |
| `depart` | charging → active: the jump out | `TravelDriveSystem`; a virtual ship's leg long enough for the drive (`NavConfig.driveMinLegTimeS`) as it starts |
| `arrive` | active → decelerating: the drop out | `TravelDriveSystem`; that virtual leg's end |
| `abort` | a charge cancelled before it engaged | `TravelDriveSystem` |

A virtual ship (`DormantShipSystem`) has no drive running; its long legs are reported as if it did,
marked `virtual`, so the same listeners serve every ship.

### Seen from outside: `JumpEffectSystem`

Every ship, the player's too (`Config.render.travelFx`):

- **spool-up**: a glow gathers round the ship, a ring tightens on it as the charge fills, energy runs
  in along spokes, and its engines flare behind it;
- **jump out**: a white-hot flash with spikes and the wake it shoots away along;
- **under way**: a warp streak trails the ship, as long as the way it flies in `streakTimeS`;
- **arrival**: a flash and the streak collapsing in behind it (its sheath disintegrates, below).

Per-ship cost: none for ships that aren't jumping. The ships spooling up and under way are kept in
sets from the events (never found by a walk of all ships); the moments are short-lived records in a
fixed pool (`maxEffects`, the oldest give way). One render entity draws them in the additive pass,
one quad each (`vertex/billboard/jumpfx_draw.glsl`, `fragment/effect/jumpfx_draw.glsl`), at most
`maxDraws` a frame, nearest first. Far away an effect stays a point of light at least
`minAngularSize` of its distance across, so a virtual ship's jumps across the system still show; one
smaller than a tenth of that, or beyond `maxDistance`, is skipped first.

### Under way: `TravelSheathSystem`

A flown ship under its drive is wrapped in light streaming past its hull as in a wind tunnel
(`Config.render.travelFx.sheath`): its own hull meshes drawn again a little outside themselves
(`vertex/travel_sheath.glsl`), with lanes of coloured motes racing from nose to tail and a rippling
film along its outline (`fragment/effect/travel_sheath.glsl`); the lanes keep at least a pixel's
width, so they stay clean at any distance. The snap in bursts it on and drags it out behind the
ship; at the drop out it disintegrates into grains of its colours that drift off the hull and go
out one by one. Only the ships under way (from `JumpEvents`) are looked at, the nearest
`maxSheaths` drawn, one draw per hull mesh.

### The arrival's shockwave: `JumpShockwaveSystem`

A flown ship dropping out of its drive pushes the ships within `shockwave.radius` of its radius
away, harder the nearer they are, as a force spread over `shockwave.time`; their flight answers it
as any shove (they rock, their pilots steer back). The player's camera jolts when the eye is near.
One neighbour query per arrival (`Nav.neighbours`), so its cost is per jump. A virtual ship's
arrival is far from everyone and pushes nothing.

### Seen from the cockpit: `SpeedFeelSystem`

The space dust rushing past the eye (`Config.render.speedFeel.dust`) streams past in the drive's
colours as the drive takes over, each speck its own colour of the sheath's palette
(`include/travel_palette.glsl`) with a hot head, and a dense layer of fine motes joins it at travel
speed: a wind tunnel round the ship, pushed aside around it. Over the picture
(`filter/traveldrive.glsl`) it shimmers round the ship while the drive spools up, pulled in toward
it as the charge fills (`travelBend`), and blinks as the drive drops out.

## Space weather: ion storms

`Modules/Weather` (`Config.game.weather`). `WeatherSystem` keeps a few storms (`storms`) in the
open space between pairs of the system's stations, clear of every station and of each other. A
storm lives `lifeS`, grows in and dies down over `rampS`, and the sky stays clear of it for
`clearS` before the next forms elsewhere. A new scene starts with its storms part way through their
lives. `LTHEORY_NO_WEATHER=1` turns the weather off for a run.

A storm is a sphere zone (`ZoneEntity`, tag `storm`) with a `Storm` component and a `PathCost`; its
lightning is a point light that jumps to each strike and flashes twice.

What a storm does, and where it is asked (never per ship per frame):

| Effect | Where |
|---|---|
| The planner flies round it unless the way round is much longer | its `PathCost`, set once at full severity (a cost that changed would make every ship plan again) |
| A travel drive inside it reaches at most `driveCap` of its speed and is pushed sideways, round the storm, by up to `deflect` of its thrust | `TravelDriveSystem`, for drives that are on |
| A virtual ship's leg through it takes longer, as a flown ship's would | `DormantShipSystem`, once when the leg starts (`slowdownAlong`) |
| Sensors and the HUD: torn rows, split colours, static, the lightning's wash over the picture | `RenderCoreSystem:interference` (`filter/interference.glsl`) after the UI composite, so the HUD is in it; strength from `interferenceAt(eye)` |
| The look: billowing cloud in the storm's colour, lit by the star on its sunward side and by its lightning, hiding what lies behind it (planets, their atmospheres and rings, effects) | The space fog's froxel grid (`RenderCoreSystem:fogGrid`): `light/fog_fill.glsl` puts each storm's cloud and light into the froxels it covers, beside the haze and the nebula clouds; the composite and every translucent shader (`include/fog.glsl`) see it at their own depth. `WeatherSystem` hands them to `RenderCoreSystem.fogVolumes` |
| Captains weigh a route through it as a risk: `risk` × the storm's severity × how deep the route cuts into it, more for the cautious | `JobPlanner` (`stormAlong`, beside the danger of hotspots), from the `storms` of `JobSnapshot` |
| A station near it bids up to `premium` more for its inputs, to draw haulers through | `MarketMakerSystem:repost` (`premiumAt`) |

So a storm on a trade lane shows in the economy twice: the haulers' plans route round it or skip
the job (fewer deliveries, the station's stock runs down and its bids rise), and the station's
premium pays them for the risk.

## Testing

- `Testbeds/JumpDrive` (`LTHEORY_JUMP_SHOT=depart|arrive|player|storm`): the moments and the
  storms on real drives in the default scenario, for screenshots. The `arrive` shot logs how far
  the shockwave pushes the two bystanders (`[JumpDrive] push`): away from the arrival in the
  arriving ship's radii, and the fastest they moved.
- `Weather/WeatherTest`: the storms' queries, path cost and lightning.
