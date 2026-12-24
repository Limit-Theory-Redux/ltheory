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

- **spool-up**: its engines glow faintly behind it as the charge fills (its gas gathers round it
  meanwhile, below);
- **jump out**: the faint wake it shoots away along, left hanging;
- **under way**: nothing of its own; its glowing gas (below) is the look;
- **arrival**: a faint streak collapsing in behind it.

There are no flashes: the ship's own glowing gas (below) is the moment.

Per-ship cost: none for ships that aren't jumping. The ships spooling up are kept in
a set from the events (never found by a walk of all ships); the moments are short-lived records in a
fixed pool (`maxEffects`, the oldest give way). One render entity draws them in the additive pass,
one quad each (`vertex/billboard/jumpfx_draw.glsl`, `fragment/effect/jumpfx_draw.glsl`), at most
`maxDraws` a frame, nearest first. Far away an effect stays a point of light at least
`minAngularSize` of its distance across, so a virtual ship's jumps across the system still show; one
smaller than a tenth of that, or beyond `maxDistance`, is skipped first.

### The ship's glowing gas: `TravelSheathSystem`

From the moment its drive spools up a flown ship is wrapped in glowing gas
(`Config.render.travelFx.sheath`):

- while the drive charges it gathers round the ship as a soft, roiling cocoon, a few hull radii off
  it, growing with the charge;
- at the jump the cocoon collapses (`collapseS`) into a sheath whose shape is the hull's own: the
  hull's distance field sets how far the gas lies off its surface, thin at the nose (so its tip is
  the nose's shape) and thickening down the hull and past the stern into the wake; it lifts a
  little off the surface, so the hull stays readable through it. Its wisps stream back round the
  hull as in a wind tunnel, in patches of the drive's colours (`include/travel_palette.glsl`) over
  a deep blue-violet; its edge billows all along, gently at the nose and more down the wake, behind
  the hull its axis wanders, and past its end a sparse wake of its densest wisps trails off
  (`volume.residual`);
- its size sets how full it is, on a log scale of the ship's radius (`volume.sizeSmall` ..
  `sizeLarge`): a small ship's sheath is thin and its wake long, thin and fast; a big ship's fuller,
  with heavy billows and a wider, shorter, slower wake;
- it is drawn at `volume.density` of its shape's thickness, and fades out quadratically toward the
  bounds it is marched in, so it is never cut off where they end;
- at the drop out the gas slows down with the ship and comes to rest round it, loosening, tearing
  into wisps and thinning out (`outS`).

The gas is a volume, marched per pixel at a share of the resolution after the scene is drawn and
put over it with a depth-aware upsample (`RenderCoreSystem:travelVolumesPass`,
`fragment/light/travel_volume.glsl`). How it is drawn is a quality preset
(`volume.qualities`: `low`, `medium`, `high`, chosen by the Volumetric Quality setting; `volume.quality`
for a setting it has none of, as Ultra: marched at the full resolution the gas costs tens of ms a frame
where it fills the screen; `LTHEORY_GAS_QUALITY` overrides both for a run): the share of the resolution, the most steps a ray takes, a step's length, how far a step
through empty space goes, whether each frame marches only half the pixels (a checkerboard, keeping
the rest from the frame before), and how many ships have gas and how small on screen one may be.
The cost stays down without changing the picture:

- the ships' gas shares one space: a ray first finds the stretch it crosses of each ship's cylinder,
  then is marched once through them all, each step taking the gas of every cylinder it is in, so
  where ships' gas overlaps it mixes as one, whatever their order; between the cylinders it jumps
  ahead;
- only the pixels whose ray crosses a cylinder round a ship's gas are marched, in steps of a share
  of its hull radius, longer outside the gas's shape (never across a gap between its wisps), and a
  ray stops once the gas hides what lies behind it;
- the ships largest on screen come first; a small one takes fewer steps, and one smaller than
  `minPixels` has none;
- the noise is a 64^3 texture of lattice values (four fields in its channels), smooth noise in one
  filtered read;
- the hull fields share one 3D texture (`Shared/Helpers/HullFieldAtlas.lua`, 8 slots), whose one
  read gives a field's distance and normal; it is sent to the GPU again only when a slot changes.

Each hull has a distance field (`Shared/Helpers/HullField.lua`): a coarse grid
round its mesh, baked from the mesh itself, so any hull the generators build works. The engine bakes
it (`render/hull_field.rs`, under a millisecond to about one for a ship's hull) when the ship
generator makes the hull, once for a design, whose ships all share it; a hull whose mesh changed is
baked again the next time its gas is drawn. The field keeps the gas out of the hull, bends the flow of its wisps along the surface, and
sets them swirling where the flow leaves the hull's edges and behind its stern.

Beneath the gas the hull's own meshes are drawn again a little outside themselves
(`vertex/travel_sheath.glsl`, `fragment/effect/travel_sheath.glsl`) with fine lanes of coloured
motes racing nose to tail, at `volume.lanes` of their strength once the gas is a spear; at the drop
out they break into grains that drift off the hull and go out one by one. Only the ships with their
drive on (from `JumpEvents`) are looked at, the nearest `maxSheaths` drawn, one draw per hull mesh.

### The traces a drive leaves: `DriveTraceSystem`

Along the line a ship flies under its drive, from where the drive engaged to where it dropped out,
the space it cut through glows faintly for minutes (`Config.game.travelDrive.traces`: `lifeS`, at
most `max`, the oldest giving way). A trace is a path: a plain record, not an entity, aged at
PreSim, its far end following the ship while it is under way. A virtual ship's jumps leave them too.
`DriveTraceSystem:near(pos, range)` finds the paths passing near a point, with how long ago each was
left: intel that a ship passed there, its ends where it jumped and arrived.

The trails nearest the eye (within `paths.near` of their ship's radii, `maxTrails` of them by the
quality: none on `low`) are gas in a volume pass of their own, before the ships' gas and
`trailResolution` times coarser than it (soft gas without fine detail; the same depth-aware
upsample), the trails in it sharing one space so trails crossing mix: each its stretch of
`nearWindow` radii round its point nearest the eye, a soft tube round the line marched in at most
`nearSteps`, its filaments from the noise texture in the path's own frame; they hand
over to the ribbons below toward `near`. The trails and the ships' gas are put over the picture in
one pass (`fragment/light/drive_gas_apply.glsl`): the trails, soft, with a tent of four filtered
reads, the ships' gas with the depth-aware upsample. `high` has two trail volumes, `medium` one,
`low` none.

`TravelSheathSystem` draws the other paths near the eye (`sheath.paths`) at the end of the alpha pass
(after see-through meshes such as a planet's rings, which would otherwise paint over them), added to
the picture, one quad
each (`vertex/billboard/drive_path.glsl`, `fragment/effect/drive_path.glsl`): a soft ribbon facing
the eye all along its length, placed at the path's point nearest the eye and reaching `window` of
the ship's radii each way. On it the gas glows in filaments drawn out along the way it was laid
(`filament` radii wide, `drawnOut` times as long): warped value noise in the path's own frame,
measured from where the drive engaged, so a place on it always shows the same ones, broken into
wisps and clumps, white-hot where thickest. It behaves as gas in vacuum: nothing stirs it or holds
it, so there are no eddies; every part flies straight out from the path at a steady speed (`width`,
widening by `spread` over its life) and the whole pattern widens with it, keeping its shape; its wisps
erode into ever sparser threads and it fades out. In the drive's
colours in empty space, it brightens and takes the colour of a local dust cloud
(`NebulaCloudSystem`) it runs through, sampled at its ends and middle. Each noise scale gives way to
its mean once its cells are smaller than a pixel, and a far ribbon stays `minWidth` of its distance
across, so it never shimmers. Its depth is worked out per pixel (the ribbon reaches from beside
the eye far out along the path), its newest end is the ship's place as it is drawn (a frame under
the drive is a long way), and seen along its length it glows more, as gas looked through.

### The arrival's shockwave: `JumpShockwaveSystem`

A flown ship dropping out of its drive pushes the ships within `shockwave.radius` of its radius
away, harder the nearer they are, as a force spread over `shockwave.time`; their flight answers it
as any shove (they rock, their pilots steer back). The player's camera jolts when the eye is near.
One neighbour query per arrival (`Nav.neighbours`), so its cost is per jump. A virtual ship's
arrival is far from everyone and pushes nothing.

### Seen from the cockpit and close behind: `SpeedFeelSystem`

Under the drive space bends round the way the ship flies, the stars still showing
(`filter/traveldrive.glsl`, `Config.render.speedFeel`): from the cockpit the sheath is seen from
inside, coloured motes streaming out along the edges of the view (the middle clear) through gently
rippling glass, faint ribbons of colour sliding past at the sides; behind the ship the stars waver
through refractive waves flowing outward along a tube, gently (`thirdPerson.warp` of the warp's
strength), and only a hint of the radial blur is left (`thirdPerson.travelBlur`), so the ship and
its gas stay sharp and the view never becomes a tunnel. The space dust rushing past the eye takes the drive's colours as it takes over
(`dust.travel`), and is left out under the drive (`travel.left`, `firstPerson.dust`): the looks
above stand for it. The picture also shimmers round the ship while the drive spools up
(`travelBend`), and blinks as the drive drops out.

## Space weather: ion storms

`Modules/Weather` (`Config.game.weather`). `WeatherSystem` keeps a few storms (`storms`) in the
open space between pairs of the system's stations, clear of every station and of each other. A
storm lives `lifeS`, grows in and dies down over `rampS`, and the sky stays clear of it for
`clearS` before the next forms elsewhere. A new scene starts with its storms part way through their
lives. `LTHEORY_NO_WEATHER=1` turns the weather off for a run.

A storm is a sphere zone (`ZoneEntity`, tag `storm`) with a `Storm` component and a `PathCost`.

### What a storm looks like

Thin charged gas that glows by itself. Its shape and colours come from its seed (`StormShape`, drawn by
the ruleset `Config/Gen/Rulesets/Shared/IonStorms`), after what such gas is known to do:

- charge turns it round its axis and rolls it up: a disc with spiral arms, a rope of two columns wound
  round each other, or an eye with a wall round it;
- where gas sweeps into gas it piles up in fronts, sharp on one side and trailing off on the other;
- most of its gas lies in dense round lumps along the arms, creased where they meet;
- its currents pinch into glowing cords that run along the arms;
- thin gas glows with the square of its density, a dense lump with the starlight that reaches it: bright in
  a skin on the star's side, dim behind, and it hides the lumps farther off;
- it is not as hot everywhere: broad regions of it glow in different colours of its palette;
- it has no surface: it thins out.

`StormVolumes` bakes each storm once into a volume (`gen/storm.glsl`, spread over a few frames), which
turns as a whole. The space fog reads it (`include/storm.glsl`, `include/storm_gas.glsl`): `light/fog_fill.glsl` per froxel, so the
composite and every translucent shader (`include/fog.glsl`) see it at their own depth, and
`light/fog_detail.glsl` per pixel, with the detail finer than the bake.

### Its lightning

`StormLightningSystem` draws the discharges, `BoltShape` grows their channels: jagged at every size,
branching at 43 ± 12 degrees every few steps, as sparks in thin gas are seen to.

- A strike runs through the storm along its arms every `strikeEveryS` and lights the gas round its own
  channel, not the whole storm. That light comes and goes too fast to be blended over the frames as the
  gas is, so it is added to each frame whole (`include/strike.glsl`): per pixel by `light/fog_strike.glsl`,
  and by `light/fog_segment.glsl` for what is drawn over the picture later.
- Round an eye inside a storm a spark a few kilometres long goes off every `sparkEveryS`. A hull in a
  strong field draws one at its tips, so near a ship or a station it goes to the nose, a wing's end or a
  mast; with the shield up it lands on the shield and spreads over it. It does no damage.

### What it does

What a storm does, and where it is asked (never per ship per frame):

| Effect | Where |
|---|---|
| The planner flies round it unless the way round is much longer | its `PathCost`, set once at full severity (a cost that changed would make every ship plan again) |
| A travel drive inside it reaches at most `driveCap` of its speed and is pushed sideways, round the storm, by up to `deflect` of its thrust | `TravelDriveSystem`, for drives that are on |
| A virtual ship's leg through it takes longer, as a flown ship's would | `DormantShipSystem`, once when the leg starts (`slowdownAlong`) |
| Sensors and the HUD: torn rows, split colours, static, the lightning's wash over the picture | `RenderCoreSystem:interference` (`filter/interference.glsl`) after the UI composite, so the HUD is in it; strength from `interferenceAt(eye)` |
| Captains weigh a route through it as a risk: `risk` × the storm's severity × how deep the route cuts into it, more for the cautious | `JobPlanner` (`stormAlong`, beside the danger of hotspots), from the `storms` of `JobSnapshot` |
| A station near it bids up to `premium` more for its inputs, to draw haulers through | `MarketMakerSystem:repost` (`premiumAt`) |

So a storm on a trade lane shows in the economy twice: the haulers' plans route round it or skip
the job (fewer deliveries, the station's stock runs down and its bids rise), and the station's
premium pays them for the risk.

## Testing

- `Testbeds/JumpDrive` (`LTHEORY_JUMP_SHOT=depart|arrive|leave|approach|cruise|fleet|player|storm`;
  see its header for the camera, view and hull switches): the moments and the
  storms on real drives in the default scenario, for screenshots. The `arrive` shot logs how far
  the shockwave pushes the two bystanders (`[JumpDrive] push`): away from the arrival in the
  arriving ship's radii, and the fastest they moved.
- `Testbeds/DriveThrottle` (`LTHEORY_THROTTLE_SHOTS`): the player's drive throttle on the wheel,
  its speeds and the chase camera's zoom meanwhile (see [flight](flight.md#writers)), and who has the
  wheel once the drive stops (the weapon groups while steering, the camera with the cursor freed),
  with a HUD screenshot at full and at half throttle.
- `Weather/WeatherTest`: the storms' queries, path cost and lightning.
