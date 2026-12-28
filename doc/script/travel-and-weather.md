# Travel and weather

Travel between places is something you see happen, and space between the stations has weather:
ion storms that slow and push ships, blind their sensors and change which routes captains take.

## Why it looks as it does

The story every effect and text about the travel drive follows:

- **The gas.** The space between the planets holds a little gas, a few atoms in a cubic centimetre. The
  drive's field gathers it along the way and squeezes it until it glows, hardest at the nose.
- **The shape.** The field is made by the hull and lies close along it, so the gas flows along the hull.
- **The shield.** In normal flight it is a wide bubble that stops shots well clear of the hull. At the drive's
  speed a bubble would plough into far too much gas, so the field presses it flat onto the hull, where it glows
  as a skin; at the drop out it springs back. It protects the ship the same either way, but on the hull it keeps
  shots less far off, so a hit shakes the drive's field too and knocks charge out of it.
- **The colours.** Gas just struck is white-blue. It cools as it streams back, through violet and rose to a
  deep red, and goes out: that is the trail. What the gas is made of differs from ship to ship, and so its tint.
- **Charging and dropping out.** The field builds up round the ship and draws the gas in; once it is
  gone nothing holds the gas, which drifts apart.

The thin gas, its glow where something fast strikes it and its colours as it cools are real. The field is invented,
and with it how much there is to see: ungathered, the gas is far too thin.

## The travel drive's moments

The travel drive (`TravelDriveSystem`, `Config.game.travelDrive`) goes idle → charging → active →
decelerating → idle. Every ship charges it for `chargeRequired` seconds. Then the ship builds up speed, doubling it again and
again in the time its flight profile gives (`driveDoubleS`, longer for a heavier ship), so a hop within a place gains
little and a long way much. Switched off at speed it snaps out, braking to its own top speed in `snapOutS`; the
autopilot's braking law brings a ship onto its goal over a few seconds, slow enough to keep turning
onto it, and releases the drive at the end. Near a station no drive runs or charges: a ship drops out
a short flight before it, and leaves it the same way. Hits knock charge out of a drive, and one that is empty
stops; see [flight](flight.md). The changes that matter to the eye are reported to `JumpEvents`
(`Shared/Helpers/JumpEvents.lua`), a list of listeners told at once:

| Moment | When | Reported by |
|---|---|---|
| `spool` | idle → charging (the ship asked for its drive) | `TravelDriveSystem` |
| `depart` | charging → active: the jump out | `TravelDriveSystem`; a virtual ship as its drive would start on its leg |
| `arrive` | active → decelerating: the drop out | `TravelDriveSystem`; a virtual ship as its drive would stop |
| `abort` | a charge cancelled before it engaged | `TravelDriveSystem` |
| `resume` | a ship goes virtual, or comes back into the scene, with its drive running | `DormantShipSystem` |

A virtual ship (`DormantShipSystem`) has no drive running; its jumps are reported as if it did,
marked `virtual`, so the same listeners serve every ship.

### Seen from outside: `JumpEffectSystem`

Every ship, the player's too (`Config.render.travelFx`):

- **spool-up**: its engines glow faintly behind it as the charge fills (its gas gathers round it
  meanwhile, below);
- **jump out** and **arrival**: from far off, a faint line of light the way it shot away or came in. Where
  the ship is near enough to show its gas, the line gives way to it.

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

- while the drive charges it gathers round the ship as a soft, roiling cocoon, about a hull radius off
  it, growing with the charge;
- at the jump the cocoon collapses (`collapseS`) into a sheath whose shape is the hull's own: the
  hull's distance field sets how far the gas lies off its surface, thin at the nose (so its tip is
  the nose's shape) and thickening down the hull and past the stern into the wake; it lifts a
  little off the surface, so the hull stays readable through it. The gas hangs in a few broad, soft
  veils of billowing smoke one outside the other, torn into sheets with dark gaps between them that stream back round the
  hull as in a wind tunnel; the outermost has a clean edge, brightest at the nose, where the ship runs
  into the gas. Its light is dim, blue to indigo with patches of violet and grey-teal
  (`include/drive_gas.glsl`; every ship's gas has a kind of its own), and it billows, gently at the
  nose and more down the hull; past the stern it stays open and draws in slowly to the trail (`volume.wake`);
- a shield that is up doesn't change that shape: under the drive it lies on the hull like a skin, which
  glows white-blue where the gas meets it, and goes dark as it fails (`ShieldSystem:raised`);
- hits that knock charge out of the drive (`TravelDriveComponent:getShake`) make the gas gutter unevenly, and
  white-blue arcs jump over its front (`arcs`), on every ship near enough to show its gas. From the cockpit it
  gutters half as deep;
- its size sets how full it is, on a log scale of the ship's radius (`volume.sizeSmall` ..
  `sizeLarge`): a small ship's sheath is thin and its wake long, thin and fast; a big ship's fuller,
  with heavy billows and a wider, shorter, slower wake;
- it is drawn at `volume.density` of its shape's thickness, and fades out quadratically toward the
  bounds it is marched in, so it is never cut off where they end;
- at the jump the ship bursts through its cocoon, whose smoke stays where it was as a volume of its own
  (`leaveCocoon`): it comes out as the ship's own collapses, is drawn out after the ship (`drawnOut`),
  widens, tears and cools from blue through violet to a dull rose, gone by `leftS`;
- at the drop out the ship is held back and its gas is not: it runs on past the ship and ahead of it
  (`runsOn`), the wake overtaking the hull, while it widens, tears and cools the same way (`outS`).
  Gas let go of no longer streams back: its billows are carried along with it.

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

Nothing else is drawn on the hull. Only the ships with their drive on (from `JumpEvents`) and those burning in a
planet's air (`AirBurnSystem`, below) are looked at.

### Flying fast through a planet's air: `AirBurnSystem`

A ship far faster than sound squeezes the air before it until it glows. `AirBurnSystem` works out how hot
(`Config.render.airBurn`), and it is only a look: nothing slows or harms the ship.

- The heat at a blunt nose goes with the square root of (the air's density / the nose's radius) times the cube of
  the speed ([Sutton and Graves](https://ntrs.nasa.gov/citations/19720003329)), and the nose grows hot until it
  shines as much away. So the glow begins by itself high up and grows as the air thickens; without air, or at
  rest over the ground, there is none. A bigger ship, blunter, heats up less.
- The density falls with the height by the planet's own `air` and the thickness of its atmosphere.
- Ships without the drive are far slower than a real entry, so their speed counts `flightSpeed` times: a boost
  through thick air burns, cruising does not.
- The colours (`include/air_burn.glsl`) follow the heat: dull red, orange, white, and blue-white to violet
  where the air is torn into ions, cooling through pink to red in the wake.

The two ways to fly burn differently:

- without the drive the air strikes the hull. A thin layer glows on what faces the way the ship *moves* (not the
  way it points: a ship sliding sideways burns along its side), tears off in tongues and closes into a wake. The
  hull heats up over `heatS`, and glows on for a while after (`coolS`);
- under the drive the front of the ship's gas catches the air first. The gas burns along its front, far hotter, the
  hull stays cool, and a straight, thin streak glows behind the ship as a meteor's does (`streakS` seconds of
  its way, in `effect/drive_path.glsl`), going out over `streakOutS` once the drive lets go.

It is drawn by the march that draws the drives' gas (`light/travel_volume.glsl`), with its limits: the same hull
fields, at most as many ships, none smaller than `minPixels`. A ship without gas is marched only in a cylinder along
its way, from just ahead of it to the end of its wake. From the cockpit the burning air streams over the rim of
the view and leaves the middle clear to aim (`ownBurn`); however hot it burns, it is about as bright. Every
`lookS` seconds the system looks which ships are in some body's air; only those are worked on each frame.

### The traces a drive leaves: `DriveTraceSystem`

Along the way a ship flies under its drive, from where the drive engaged to where it dropped out,
the space it cut through glows faintly for minutes (`Config.game.travelDrive.traces`: `lifeS`, at
most `max`, the oldest giving way). A trace is a path: a plain record, not an entity, of straight
stretches between the points where the ship's way bent (by `bendDeg`; at most `maxPoints`), its far
end following the ship while it is under way. Each point keeps when the ship was there, so every place
on a trail is as old as it should be, and a direction across the way, carried from point to point
without a twist, so the pattern runs on through the bends. A virtual ship's jumps leave traces too.
`DriveTraceSystem:near(pos, range)` finds the paths passing near a point: intel that a ship passed
there, its ends where it jumped and arrived.

`TravelSheathSystem` draws the stretches near the eye (`sheath.paths`: within `maxDistance` of the
ship's radii, at most `maxDraws`, the nearest first) at the end of the alpha pass (after see-through
meshes such as a planet's rings, which would otherwise paint over them), added to the picture, one
quad each (`vertex/billboard/drive_path.glsl`, `fragment/effect/drive_path.glsl`). Near the eye and far
off a trail is one and the same effect:

- it is billowing smoke, with a handful of broad, soft threads winding round each other
  in it while it is fresh. Nothing stirs it or holds it: every part flies straight out from the path,
  so the whole pattern widens in proportion to its age, thins, breaks up and cools, from white-blue
  through the colours of its kind to a deep red, and goes out;
- there is no marching: each thread is a line with a soft round profile, and where a pixel's ray
  passes nearest it, and the light the ray gathers there, are worked out exactly, from outside and
  from within the trail alike. A ray that can't meet a thread's glow skips it;
- a thread thinner than a pixel is drawn a pixel wide and as much dimmer, and whatever varies along the
  trail faster than a pixel shows, or than the eye flies past it in a frame, gives way to its mean, so
  nothing shimmers and a ship riding along sees straight streams of light;
- a ray down the trail's length would gather the light of all of it in one point, where it runs off out of
  sight: the trail fades toward there instead;
- two stretches meet in the plane halfway between their directions, so a bend shows no seam;
- its pattern is measured from where the drive engaged, so a place on it always shows the same one;
- it takes up the light of a local dust cloud (`NebulaCloudSystem`) it runs through, sampled at its ends
  and middle;
- its depth is worked out per pixel, so hulls and rocks stand in it.

### The arrival's shockwave: `JumpShockwaveSystem`

A flown ship dropping out of its drive pushes the ships within `shockwave.radius` of its radius
away, more the nearer they are, as a force spread over `shockwave.time`. It is a nudge: a ship is given at most
`shockwave.most` of its own top speed, however large the one that arrives, and ships that arrive together push it
once. A ship heavier than the one that arrives is given as much less speed. Their flight answers it as any
push (they rock, their pilots steer back).

The player's camera jolts when the eye is near: hardly for a fighter, clearly for a ship of a kilometre
(`shockwave.shake`, times the speed effects setting). Of ships that arrive together, the one felt most counts.

One neighbour query per arrival (`Nav.neighbours`), so its cost is per jump. A virtual ship's arrival is far from
everyone and pushes nothing.

### Seen from the cockpit and close behind: `SpeedFeelSystem`

Under the drive space bends round the way the ship flies, the stars still showing
(`filter/traveldrive.glsl`, `Config.render.speedFeel`): from the cockpit the edges of the view
ripple gently, the middle, where the player aims, lying still; behind the ship the stars waver through refractive waves flowing outward along a tube, gently
(`thirdPerson.warp` of the warp's strength), and only a hint of the radial blur is left
(`thirdPerson.travelBlur`), so the ship and its gas stay sharp and the view never becomes a tunnel. The space dust rushing past the eye takes the drive's colours as it takes over
(`dust.travel`), and is left out under the drive (`travel.left`, `firstPerson.dust`): the looks
above stand for it. The picture also shimmers round the ship while the drive spools up
(`travelBend`).

From the cockpit the ship's own gas is seen from inside (`ownGas` in `light/travel_volume.glsl`,
`TravelSheathSystem:ownGas`). The pilot sits above the hull, over most of the gas the shader marches
round it, so that would show as no more than a haze along the bottom of the view. Instead:
- the gas parts before the nose and streams past on every side, in five open bowls one outside the
  other, of the same smoke, colours and seed as the ship shows from outside;
- a ray crosses each bowl once, at a place worked out exactly: five reads of the smoke instead of a
  march of up to `maxSteps`, and no grain;
- it shows only round the rim of the view, faintest while the drive charges: the player steers and aims
  over the rest, with thin marks that bright smoke would drown;
- a shield that is up makes the innermost hotter;
- they lie loose while the drive charges, are drawn in as it fills, and fly off as it drops out;
- its brightness is `volume.cockpit`, times the player's Speed Effects settings (none with the travel drive's off).

## Ships through a gate

A gate's wormhole opens as the player's ship comes near it (`GateEntrySystem`), and for every other ship that goes
through where the player can see it. `GatePassageSystem` flies those ships for the few seconds that takes:

- **Out.** A ship on a jump order flies to the gate as before. Once it is in front of the mouth it glides onto a
  lane through it, nose first, and sinks into the wormhole. Only when all of it is through does it go on as a record
  or into the history. Called back before that, it stops; called back half through, it goes through and comes out.
- **In.** A ship that arrives by a gate slides out of its mouth to the place it was put, where it is let go of: the
  player's ships back from elsewhere, the wing behind the player's own jump, a faction's reinforcements, hunters and
  hired builders.
- **Lanes.** The middle and six round it. Ships of a group take different lanes, and in one lane they follow each
  other with room between. A wide ship takes the whole mouth.
- **When not.** A gate too far off to see, a ship too large for the mouth or one that sleeps: the ship is simply gone,
  or there. A ship that finds no way in for a minute goes that way too.
- **Drones.** A carrier's drones come aboard as it sinks in.
- **Destroyed on the way.** It goes nowhere: its wreck drifts back out of the mouth and stays in this system.
- **Never stuck.** The way through runs by the clock, whatever a ship's mass and engines: at least 0.55 of its lengths
  a second, so two seconds at most, after a glide of nine at most. One that finds the mouth busy for a minute goes as
  it would unseen. When nobody takes a ship that is through (the history has no room for it at that moment), it comes
  back out after six seconds and goes as it would unseen.

**The cut.** What is past the mouth's plane isn't there, so a ship never sticks out behind the gate. `HullCut` holds
the plane of each ship that is half through. The two hull shaders drop every pixel beyond it (`include/hull_cut`),
the shadow pass presses the hull's far part flat onto it, and engine plumes end there. All of a ship's parts,
its turrets, moving parts and cargo included, use one of those two shaders. Along the cut runs a thin, uneven line of
the travel drive's gas. Uncut ships only test one number.

**From behind.** The wormhole leads one way. Seen from behind, an open one is a dim disc of mist that bends the stars
round its rim (`effect/gate_back`), and hides the ships in front of it.

## A ship's own wormhole

A ship large enough can open a wormhole without a gate (`OwnWormholeSystem:open`): its drive bends space ahead of its
bow until that tears open, and holds the way open. Same gas and colours as round a travel drive and in a gate, but
nothing built holds it: its rim is thick and torn, it breathes, streams of gas tie it to the ship, and it falls shut
once the ship lets go of it. Dreadnoughts have a drive for it (`wormholeDrive` in `ShipKindDefs`), and
expedition ships a slow one.

| Phase (`OwnWormhole`) | Seconds | What shows |
|---|---|---|
| `gather` | 60 | Gas streams off the hull to one place a ship's length ahead of the bow, where the stars begin to swing aside. The place goes where the ship points |
| `tear` | 3 | It tears open, unevenly, and stands still from here on |
| `open` | until it is let go of | Ships go through |
| `close` | 4 | The rim draws in, one last glow. Never on a ship that is half through |
| `trace` | 150 | A torn ring of gas that drifts apart and cools from blue to rose |

**The jump** (`WormholeDriveSystem`, `Config.game.wormholeDrive`; the ship's `WormholeDriveComponent`):

- It leads to a system next door on the galaxy map, without a gate. A full charge takes `chargeS` (180 s), and each
  jump takes one of its own. Only the last `gatherS` (60 s) show: that is the `gather` phase.
- The ship charges nowhere within `stationM` (30 km) of a station's hull, nor within `bodyRadii` (3) radii of a
  planet's, moon's or star's surface. Coming that near while it charges breaks it off.
- Hits knock charge out as they do of a travel drive (`TravelDriveMath.chargeLost`): damage worth `hitShare` of the
  hull empties a full one. The gas that has gathered thins with it. A star's heat takes none.
- It can be broken off until the wormhole tears open; the charge is lost. The travel drive stays off meanwhile.
- The ship may move while it charges. If it is not in front of the open wormhole after `giveUpS` (60 s), that falls
  shut and the charge is gone.
- **The fleet goes first.** With the gas the wing the ship leads takes its places on both sides of the bow (the shape
  `Vanguard`). Once the wormhole is open they go in, small ships first, in groups of `group`; the ship itself follows
  as the last. A ship goes in only from its place there: from astern its way would lead through the hull ahead of it.
  Whoever is not there after `fleetS` goes on together with the ship. Wing members farther off than `fleetM` (30 km)
  stay.
- From the bridge the eye comes down to the ship's axis on the way in (`PlayerController:eyeToAxis`) and goes back to
  its place once the ship is out at the far end: the opening is hardly wider than the ship, and from there the eye
  would pass over its edge.
- If the player's ship then does not go (it is destroyed, or flies past), the HUD says how many ships went ahead. They
  arrive on their own after a jump's time (`FarAssets.jumpS`) and stay there with their order to follow. Recall on the
  map brings them back, or the player comes to them. They follow again as soon as they are in the same system.
- A faction's ship that the history can't take while a year is being worked out comes back out of the wormhole and keeps
  its order. It is never left unseen.
- **The far end** is a wormhole too, `exitAsideM` (60 km) beside the gate to the system they come from, or further
  along where a station or body is too near. The player's ship comes out straight ahead, with those that went first
  waiting on both sides. For others it gathers for `exitGatherS` first, and falls shut when nobody else comes.
  Every ship has a place of its own round it (`placeAt`), also those that come later, clear of what comes out after
  them. One that left asleep is woken first, and none starts its work or its travel drive before it is out.

The player starts and stops it on the map: select a system next door or the gate to it, then use its button or its
menu. The travel drive's key breaks it off as well, and the action line shows the charge. A captain does the same on a
jump order (`AgentCommands`), whoever gave it: they fly clear of what is too near, then hold where the ship comes to rest
and charge. Ships of the same owner near it with the same order go with it and not through the gate. Where nobody would
see it, the ships are gone once the charge is full. A save keeps the charge, and the wormhole gathers again from that.

**Size.** 1.4 times the ship's width, and at least wide enough for its corners.

**Going through.** `OwnWormholeSystem:send` hands a ship to `GatePassageSystem`, which takes such a wormhole as it
takes a gate: same lanes, same cut, same disc of mist from behind. Only faster: each ship's travel drive gathers its gas on the
way in, it bursts out of that and leaps through. The largest takes six seconds from bow to stern.

**How it is drawn**, by its size on the screen:

- From near: the tunnel shows through it (`LaneScene:openIn`, with a rough edge). There is no star at its end, as
  nobody knows yet what lies there. Its gas is marched at a share of the resolution (`light/wormhole_gas`,
  `include/wormhole_gas`), then `light/wormhole_opening` puts it over the lit picture and bends what lies behind:
  what stands at the angle b from its middle shows at θ where b = θ − E² / θ. Bending adds no light.
- From further off: a disc of the tunnel's mist in the same pass, in place of the tunnel.
- From far off: a point of light with a slow swell, from any distance.
- Behind the eye: nothing.

The tunnel covers what stands right behind the opening, so the picture there can't be read. A planet or a station behind
it is therefore bent less the nearer to the edge, and goes on to the rim without a gap. Round one without a back the sky
is bent the same way, so that no bright place behind it is drawn out to a ring.

Volumetric Quality sets the gas's resolution and steps. On Low only the sky is bent, not what stands before it.

### Natural wormholes

A wormhole nobody made (`OwnWormholeSystem:addNatural`) is the same opening, with the same gas and the same tunnel,
moved on and drawn by the same code. No ship holds it, so no streams tie its gas to a hull. What sets it apart
(`OwnWormhole.nature`, a `NaturalWormhole`):

- **It has no back.** Nothing pushes it open from one side, so the way in shows from both (`OwnWormhole:frameFrom`). The
  tunnel turns to the eye as that passes the opening's plane, where it is seen from its edge. Its gas stays as it is.
- **Its light is blue and white** (`pale`) instead of blue, violet and rose.
- **Stable.** Stays for good. It has come to rest (`calm`): its rim is narrower, softer and more even, it hardly
  breathes and its gas churns slowly.
- **Unstable.** Gathers for 8 s, tears open in 3 s, settles within a minute, stands open for its time (`left`) and falls shut
  as a ship's does, never on a ship half through. How long it still has shows (`NaturalWormhole:trouble`): stretches of
  its rim go and gas breaks outward in others (`fray`), about as much from ten minutes to three as from three to one.
  Near the end it glows up in slow surges, seconds long.

The game has both kinds (`GateManager:tendNatural` keeps one open at each way without a gate): see "Wild space".

## Wild space

The history settles a part of the galaxy only ([ways](history.md)). The rest stays wild: such a system has its bodies
and rocks, but no station and no faction (`Seeder`), and often no gate leads there. What crosses the gaps:

**Unstable wormholes** (`PassingWormholeSystem`, `Config.game.passingWormholes`). Now and then one opens at the edge of
the player's system, to one 4 to 14 jumps away in another cluster, about every other time a wild one. It stands open for
35 to 55 minutes, takes small and medium ships both ways, and warns before it closes. It never closes on a ship half
through. No route goes over it. It is a record of plain data, saved, and both its ends are gates of the galaxy while it
lasts (`GalaxyGates:addPassing`). The realm that holds the system may learn from it, as may one whose broker the player
sells a look at it to. New Game can leave them out ("Unstable wormholes").

**New gates** (`GateMendSystem`, `Config.game.mendGate`). Anyone can open a way: a derelict pair is mended with goods
given out of a ship's hold beside it, in as many trips as it takes. A pair where none ever stood takes more goods, an
expedition ship of the owner's near, and time to build. Then the way is open at both ends for everyone. What was brought
is kept with the way, so it waits while its builder is away. A `MendGate` project shows how far it is.

**Expeditions** (`ExpeditionSystem`, `Config.game.expeditions`):

- Realms go on spreading while the game runs, by the history's own choice of work (`CivSpreadProcess:best`). Each saves
  a share for it by its systems. When there is the money, a need and a way, a ship with an escort charges at the edge of
  its system, jumps, and builds an outpost, then the gates. By the end of a history every way within an era's reach is
  open, so a realm in the running game dares ways `stretch` times as hard.
- An expedition is a record, saved, and goes on wherever the player is. Its ships are there to see, guard or shoot at
  while they charge in the player's system. Without its ship it comes to nothing, and its way is as it was. So it does
  when somebody else took the system first.
- The player does the same with an expedition ship of their own. It opens a wormhole to a system next door like a
  dreadnought, only slower: 5 to 30 minutes, the longer the harder the way.
- A jump to a place with no gate can go wrong: the ship comes out far off its way, its drive takes harm and charges
  longer until it docks, or up to a quarter of its cargo is lost. It is never lost itself.
- **Nobody is stranded.** From a system without a way out any ship of the player's goes home by a slow jump to the
  nearest working gate (`homeward`), with the ships near it.


## Space weather: ion storms

`Modules/Weather` (`Config.game.weather`). `WeatherSystem` keeps a few storms (`storms`) in the
open space between pairs of the system's stations, clear of every station and of each other. A
storm lives `lifeS`, grows in and dies down over `rampS`, and the sky stays clear of it for
`clearS` before the next forms elsewhere. A new scene starts with its storms part way through their
lives, and none of these reaches the place where the player comes into it, so a game never starts in
one. `LTHEORY_NO_WEATHER=1` turns the weather off for a run.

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

- `Testbeds/JumpDrive` (`LTHEORY_JUMP_SHOT=depart|arrive|leave|approach|cruise|fleet|player|station|storm`;
  see its header for the camera, view and hull switches): the moments and the
  storms on real drives in the default scenario, for screenshots. The `arrive` shot logs how far
  the shockwave pushes the two bystanders (`[JumpDrive] push`): away from the arrival in the
  arriving ship's radii, and the fastest they moved. The `station` shot flies the player's ship straight at a
  station and logs how fast it is where the drive has to stop (`[JumpDrive] station`).
- `Testbeds/DriveThrottle` (`LTHEORY_THROTTLE_SHOTS`): the player's drive throttle on the wheel,
  its speeds and the chase camera's zoom meanwhile (see [flight](flight.md#writers)), and who has the
  wheel once the drive stops (the weapon groups while steering, the camera with the cursor freed),
  with a HUD screenshot at full and at half throttle.
- `Testbeds/GatePassage` (`LTHEORY_PASSAGE_SHOTS`): a frigate out through the home system's gate and back, seen half
  through from every side, and a wing that comes out; checks that nothing is left of it afterwards.
- `Testbeds/NaturalWormhole` (`LTHEORY_WORMHOLE_SHOTS`, `LTHEORY_WORMHOLE_VIEWS`): a stable one from far off to right
  before it, from the side and behind, with a ship and before a planet; an unstable one as it tears open, with less and
  less time left, and as it falls shut; a few of them on Low
- `Testbeds/OwnWormhole` (`LTHEORY_WORMHOLE_SHOTS`, `LTHEORY_WORMHOLE_KIND`): a dreadnought opens its own wormhole for a
  small fleet: every phase, from near and far and from every side, the fleet and the dreadnought going through; then
  some of it again on the lowest Volumetric Quality. Checks each step.
- `Travel/OwnWormholeJumpTest` (`LTHEORY_JUMP_SHOTS`): the player flies a dreadnought with a small fleet: refused by a
  station, a hit on the charge, breaking off, a save while it charges, then the jump, the fleet first. After that its
  captain takes it back on a jump order, with a frigate that is astern as the wormhole opens, and both come out of a
  wormhole there.
- `Travel/WildSpaceTest`: unstable wormholes, expeditions, new gates and the way home, on a generated galaxy with its
  history and without a scene.
- `Weather/WeatherTest`: the storms' queries, path cost and lightning.
