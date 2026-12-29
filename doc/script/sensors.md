# Sensors

A ship's sensor system: what it makes of the objects around it. One system
with two modes:

- **Passive**: all round, always on, costs nothing. An object is heard (L1)
  once its loudest stretch of the axis beats the noise there, classed (L2) once it fills one
  resolution cell, and identified by sight (L3) once it fills five cells and
  its reflected light alone beats the noise.
- **Active**: the aimed scan reads L3 and then L4 from its echo (it takes the
  scan time per tier, the ship runs hotter by it and the target hears it); the
  all-round pulse finds whatever echoes back strongly enough, for a while, and
  every ship and station in earshot hears where you are. A bigger object
  echoes more, by (size / 20 m)², so a scan reads a 150 m ship from 7.5 times
  as far as a 20 m one, and an 8 m fighter only from 0.4 times as far. A scan
  that is let go falls back as fast as it came.

Every object comes down to three facts: its [spectrum](#spectra) (what it
gives off and the light it reflects), the share of a scan or a pulse it
reflects, and its size. A sensor has a few dials: sensitivity, resolution, the
response curve it hears a spectrum with, power and scan time. Hull presets: fighter, frigate, capital ship. Planets, asteroids, a
star's glare, nebulae, debris fields and radiation belts block or smear signals.

The code is in `script/Modules/Sensors/`. In a normal game the player's ship
has a sensor, and the star system's natural bodies and the ships and stations
near it have signatures, so the HUD shows them by itself; the Sensor Testbed
shows the whole model at work.

## Spectra

What a sensor can hear of an object is a spectrum: how strong it is along one
axis of frequency, 10⁰ to 10²¹ on a log scale, as a row of 128 bins, six to the
power of ten (`Spectrum.lua`). The axis has no unit, and no part of it a name.
Strengths are given at 10 km and fall with the square of the distance.

A sensor hears an object by the loudest stretch of the axis, nine bins or about
a power of ten and a half wide. In it, the signal (the object's spectrum, less
what is in the way, times the sensor's response curve and its sensitivity) is
summed against the noise in the same bins. What lies elsewhere on the axis
doesn't count, so an object's humps don't add up, and noise far from its signal
doesn't drown it.

The noise is the louder of the sensor's own, the same all along the axis, and
the background of space (`SensorModel.floor`), which is heard as signals are. So
more sensitivity makes a sensor hear farther until it hears that floor, at a
sensitivity of 10, and nothing fainter than the floor is ever heard. The best
array there is has 4.

The two response curves (`SensorModel.responses`) are the whole axis, and one
that is deaf from 10¹² to 10¹⁴, where things show by their heat. A sensor array
says which by its `heatBand` stat ([Ship modules](fitting.md)).

What is in the way takes a part of the axis:

| In the way | What gets through |
|---|---|
| a planet or a moon | nothing |
| an asteroid | 10¹⁴ and up |
| a star's glare (within 8 degrees of it) | below 10¹² |
| a nebula | below 10¹⁴ |

A planet, a moon or an asteroid hides only what it covers: it has to look at least as large as what is
behind it. So a rock doesn't hide a ship 4 km long that shows all round it, nor a moon the planet it passes.
And the glare hides only what lies wholly in it, not a ship so near that it fills more of the sky.

A scan and a pulse are at 10⁹, so only a planet or an asteroid stops them. What
is heard from 10¹⁴ up is light, which identifying something by sight (L3) takes.

### Natural bodies

A star, a planet, a moon and a belt rock get their spectrum from what the
generator made of them (`BodySignatures.lua`, and `BodySpectra.lua` for the
numbers):

| Body | Its spectrum |
|---|---|
| Star | a black body's hump at its temperature (the Sun's at 10^14.7), as strong as the root of the root of its luminosity |
| Planet, moon | the light of every star it reflects (the star's hump × its albedo × its light there), its own heat (a hump at its temperature), and with a magnetic field a hump at 10^5.5 |
| Belt rock | the same, with a dark rock's albedo and the temperature its star's light gives it |

But for the star's, all of it is light over the body's disc: 0.04 × (radius /
20 m)² × the light per area in solar constants, the law a ship's reflected light
goes by. So what a planet reflects falls with the square of its distance from the
star, and its heat with it. A frigate's sensor hears an Earth from some 1.2
million km, a moon like ours from 350,000 km, and a rock of 50 m in a belt at
2.5 AU from 4 km. The heat of a rock is most of it, so a sensor that is deaf to
heat hears it from a third as far. Far out in a system a planet reflects little:
at Neptune's distance from a Sun, its light alone identifies it (L3) from three
and a half of its radii, and a scan does from farther away.

A star's strength is not physical. The faintest of them, a brown dwarf, gives a
millionth of the Sun's light; by the root of the root it still is heard 100 AU
away by a ship without a sensor array. So wherever you are in a system, you hear
its star, unless a planet is in between.

The generator keeps a planet's albedo and a moon's (`CelestialComponents.Albedo`),
and a planet's temperature follows from it (`StarHeat.temperature`). Only planets
get a magnetic field; a moon with one would hum too.

### Ships and stations

What a ship or a station gives off is what its [modules](fitting.md) do.
`FittedSignature` adds it up, and is the only place that does:

- **its modules**: each as strong as the power it works on now (0.1 per MW,
  [Power](power.md)), from the reactor or, for a boost, from the capacitor, in a
  shape of its own (below). A module that is off gives off nothing;
- **its production**, on a station: each line draws its module's idle power
  while it waits and its full power while it runs, times its size (`power` in
  `ProductionModuleDefs`);
- **its heat**: its hull [glows](#how-a-hull-glows) with what its modules give off;
- **the light it reflects** of every star, by how far off the star is, as
  natural bodies do (`StarLight`). So far out in a system you have to come
  closer to identify a ship by sight;
- what its sensor shouts while it scans.

A [cloak](fitting.md#cloaks) that runs silences one stretch of what the modules, the glow and the light add up to:
which one, its design says. One that hides the place of a scan and a pulse (10^9) also leaves only a tenth of their
echo (`cloakReflects`). What the ship's own sensor shouts still shows.

What a ship does, as others read it, comes from its modules too: cloaked while a
cloak works, firing while a capacitor recharges (so after a boost too), thrusting while an engine works
at more than a tenth, else idle.

Each piece of equipment has its own **shape** (`ModuleSpectra`), which always adds
up to 1, so it says where a module is heard and never how loud:

1. a base made by hand for its type (`ModuleSpectrumDefs`): most of it hums at
   10⁹, within one stretch, so the modules of a hull are heard together. The rest
   is in a lump or two elsewhere, all below 10¹⁴, where light begins;
2. the **particle** the type runs on: every eighth bin is stronger, at places of
   the particle's own;
3. its **maker**'s ripple, a wave through all it makes of the type, which moves on
   with the design's revision;
4. its **own** ripple, a few percent, by its serial number.

So two modules of one design share their lines and their maker's ripple, give off
the same in all, and differ by a few percent from bin to bin. A sensor can't tell
who a ship is by that: identifying it takes sight or a scan.

A module gets its serial number when it is made, the next one of the game
(`ShipModule`), and keeps it in a save. A station's go by its hull's seed.

About 85% of what a hull draws is in the stretch it is heard by
(`SensorModel.hullHeardWithin`). A frigate's sensor hears that hum of the default loadouts from:

| Ship | At rest | Flying | Fighting |
|---|---|---|---|
| Fighter | 1.9 MW, 9 km | 7.2 MW, 18 km | 10 MW, 21 km |
| Hauler | 2.3 MW, 10 km | 9.1 MW, 20 km | |
| Freighter | 14 MW, 24 km | 78 MW, 58 km | |
| Corvette | 7.1 MW, 17 km | 26 MW, 33 km | 42 MW, 42 km |
| Frigate | 11 MW, 22 km | 27 MW, 34 km | 55 MW, 48 km |
| Destroyer | 35 MW, 38 km | 81 MW, 59 km | 152 MW, 80 km |
| Cruiser | 44 MW, 43 km | 115 MW, 70 km | 213 MW, 95 km |
| Battleship | 76 MW, 57 km | 331 MW, 119 km | 479 MW, 143 km |
| Dreadnought | 129 MW, 74 km | 447 MW, 138 km | 924 MW, 198 km |

`FittedSignature:update` looks at what the modules draw and adds up again only when
a part has moved by more than 1%. `SensorSignatureComponent` has it look once a
second, each hull at a moment of its own.

```lua
local HullSignatures = require("Modules.Sensors.HullSignatures")

ship:add(SensorComponents.SensorSignature { kind = "ship", label = "Frigate",
    fitted = HullSignatures.of(ship) }) -- nil for a hull built without modules
HullSignatures.drawOf(ship)             -- MW its modules work on now
HullSignatures.levelOf(ship, 15)        -- how hot it runs now, 0 to 1, with a radius of 15 m
```

### How a hull glows

The modules of a ship or a station give off [heat](power.md#heat) as they work, and its hull glows with it
(`HullGlow.lua`): a narrow hump on the axis below light, in the stretch that a star's glare hides.

- **How hot a hull runs** is a level from 0 to 1: its heat against what a hull of its size sheds, 45 for a
  radius of 15 m and more by the 0.8th power of the radius. A bigger hull runs cooler with the same heat.
- **How strong it glows** goes with the level in a straight line, up to 2 for a radius of 15 m, and more by
  the root of the radius. So of two hulls with the same heat the bigger one glows less.
- **Where it glows** climbs with the level from 10^12.5 to 10^13.4: a ship at rest glows at the low end, one
  that boosts nearer the high end. None of it reaches 10¹⁴, so a glow never identifies a ship (L3).
- **It follows** what the modules do over some 3 s, so a throttle or a trigger that comes and goes doesn't
  make it flicker. That is only how it is seen: the ship keeps no heat.

A sensor hears the loudest stretch alone, so a hull is heard by its glow or by its modules' hum, whichever is
louder there. A small ship at work is heard by its glow, a big one, whose hum is much louder, mostly by that:

| Heard by a frigate's sensor | at rest | flying flat out | boosting |
|---|---|---|---|
| Fighter, by its glow | 8 km | 20 km | 25 km |
| Frigate, by its glow | 14 km | 27 km | 33 km |
| Frigate, by all of it | 22 km | 34 km | 40 km |
| Battleship, by its glow | 24 km | 68 km | 87 km |
| Dreadnought, by its glow | 25 km | 68 km | 87 km |
| Dreadnought, by all of it | 74 km | 138 km | 167 km |

A dreadnought gives off more heat than a battleship, from a hull of twice the size: it runs cooler, and its glow
carries as far.

A [heat sink](power.md#heat-sinks) takes heat off what the modules give off, so the hull glows less, and the hum
stays as it is. That makes a small ship, which is heard by its glow, heard from less far. A bigger one is heard from
as far as before: it only looks cooler, on the radar and in the map's heat view. With a sink of its own size added:

| Heard by a frigate's sensor | at rest | flying flat out | boosting |
|---|---|---|---|
| Fighter, by its glow | not at all | 15 km | 21 km |
| Fighter, by all of it: without the sink | 9 km | 20 km | 25 km |
| Fighter, by all of it: with it | 9 km | 18 km | 21 km |
| Frigate, by its glow | not at all | 21 km | 28 km |
| Frigate, by all of it: with it or without | 22 km | 34 km | 40 km |
| Battleship, by its glow | not at all | 47 km | 71 km |
| Dreadnought, by its glow | not at all | 52 km | 75 km |

With a star behind it a ship's glow is lost in the glare, and its hum is what is left. A sensor that is deaf
from 10¹² to 10¹⁴ hears no glow at all.

### Stand-ins

What has no spectrum of its own, a wreck, an asteroid placed on its own or a hull
without modules, gets a stand-in (`PlaceholderSpectra.lua`) of three narrow
humps: its power draw at 10⁹ (0.1 per MW), its heat at 10¹³ (0.05 per MW, up to
four times that as it runs hot) and the light it reflects at 10^14.7, as if in
the Sun's light at 1 AU. They lie further apart than a stretch is wide, so the
strongest one alone counts. `SensorSignatureComponent:step` keeps a signature's
stand-in to what its ship does.

## In the game

While a game runs, `SensorSystem` updates after every simulation step
(`PostSim`), once physics has moved everything. The game turns it on when it
sets up a scenario (`SensorSystem:enable(game)`) and off when the scene goes
(`disable`).

- The player's ship gets a sensor whenever it has none: a new game, a load
  (sensors aren't saved, see `Save.lua`), a regenerate, a new ship.
  `SensorSystem:dialsFor(ship)` picks its dials: its sensor array's and its
  computer's ([Ship modules](fitting.md)), or the frigate's preset for a ship
  built without modules, with the game's scan from `Config.game.sensors`
  (below).
- That sensor targets what you target (Tab, or a click: `PlayerAim`), else the
  wreck you selected (`PlayerScan:target`), and lets go when you drop the
  target or it is gone. A sensor's target is an entity
  (`SensorComponent:setTargetEntity`): its object once the sensor has one, and
  until then it reads as no contact. A scenario can set the target itself
  instead (`picksSensorTarget`), as the Sensor Testbed does.
- A sensor works the model out once per its interval
  (`SensorComponent:setInterval`, 1 second by default), stepping it by the
  time since it last did, and at once for a requested pulse. Where its objects
  are follows every update in between, so contacts move smoothly on the HUD
  while their readings change at the sensor's pace.
- The signature table gives things their signatures by kind
  (`Enums.SensorSignatureKind`): star, planet, moon, station, ship and belt
  rock (belt rocks once they are spawned near the ship). An entry is a
  signature's arguments, or a function that makes them for each entity
  (`SensorSignatures.lua`). The game's table lists the
  [natural bodies](#natural-bodies): stars, planets, moons and belt rocks. A
  scenario can bring its own (`signatures`, see
  `script/Config/Scenarios/__init__.lua`), and then only what it lists has a
  signature.
- A star, a planet or a moon goes by the name discovery allows
  ([Discovery](discovery.md)), looked up once a second. Hearing one finds
  nothing out: discovery works apart from the sensor.
- Natural bodies take part in the model like anything else: a planet hides what
  is behind it and drowns what is in front of it, a rock hides a ship but for
  its light, and a ship near the star in your sky is lost in its glare.
  A planet's disc behind a ship cuts how far it is heard by a lot: a 30 MW one
  from 39 km to 13 km for a frigate's sensor, and from 27 km to 5 km for a
  fighter's (`BACKGROUND.planet` in `SensorSurroundings.lua`).
- With the game's table, `NearbySignatures` gives the ships and stations near
  the player's ship theirs: the nearest 64 ships and 16 stations within
  100 km, found again once a second, and takes it from those that left. A
  sensor compares every signature with every other, so a system's thousand
  ships never have one at once. What it gives off is what
  [its modules do](#ships-and-stations). Its standing is the player's stance to
  it (`PlayerStance`, which the map's colours use too), and hostile for a
  faction that hunts the player. A docked ship has none. Drones have none
  either, and a wreck has one only while it is selected.
- The HUD feeds refresh the sensor picture with their other feeds (see
  [HUD feeds](hud-feeds.md)), and the game's HUD draws the sensor's elements
  (below).

Pulses and focusing the radar are the Sensor Testbed's; normal play has one
sensor key, the scan's.

### What your other ships hear

The player's own ships tell them what they hear (`FleetContacts`), while each of the two reaches the other by radio
([comms relays](fitting.md#what-a-comms-relay-reaches)). Without relays that is 10 km.

- Each linked ship listens with its own sensor, by its own modules, to the nearest 24 ships and 8 stations round
  it. The ships take turns, each once every 2 seconds. A docked one doesn't listen, and one lent to the player
  shares nothing with them.
- What it makes out joins the player's sensor picture where their own sensor doesn't hear it, or knows less of it
  (`SensorPicture.addShared`). It has the tier the other ship has it at (`SensorContact.shared`), and radio waves on
  both sides of its icon or blob: on the radar, in the view, at the screen's edge, and in the
  [close look](map.md#the-close-look) of the map.
- The map doesn't go by radio: it shows the ships near any ship of the player's ([Discovery](discovery.md)). One near
  a ship that is out of reach shows there without the waves.
- It isn't the player's own reading: their scan can't read it, and as a target it shows as no contact in the
  target panel.
- It goes once the last ship that heard it listens again and doesn't: within 2 seconds, and within 3 for one that
  switches on a [cloak](fitting.md#cloaks). So nobody tells the player where a ship flies that they have lost
  themselves. It goes within a second once the ships are out of each other's reach.
- A ship far from the player's has nothing with a signature round it, so `FleetContacts` keeps signatures of its
  own for what the ships listen to. No other sensor hears those.

### Scanning ships and wrecks

Hold Z (`ShipActions.ScanView`) with a ship targeted or a wreck selected, or
with the free cursor on one, which picks it first. `PlayerScan` follows the key
and aims the sensor's scan:

- From afar it reads who it is: name, faction, hull, who flies it and what it
  does. From close by it goes on to the cargo, item by item, and a wreck's log:
  when it was lost, who it flew for, its job and who hit it. A log read is the
  player's to sell ([intel](intel.md)); one locked in the wreck's black box
  (`WreckLogs.isLocked`) shows as "black box, encrypted" and no more.
- The scan fills while the target is within `scanConeDeg` of the ship's nose
  with nothing in between (a broken-up wreck's own pieces don't count), and
  falls back while it is not. How far it reaches
  goes by the target's size and `scanGain`:

  | Hull | Who it is | Cargo and log |
  |---|---|---|
  | Solo (15 m) | 4.5 km | 450 m |
  | Medium (90 m) | 27 km | 2.7 km |

- What it read stays known: a `ScanRecord` on the ship or wreck, saved with the
  game, for as long as the thing is there. The target panel shows it without
  another scan. The cargo is as it was at the last read; one read in full is
  read again once a second while it is targeted within reach.
- The target hears a scan as it does in the model (ripples over the contact).
  Nothing reacts to it.

`ScanReads` gives what a scan reads, for the panel and any other code:

```lua
local ScanReads = require("Modules.Sensors.Managers.ScanReads")

local read = ScanReads.read(ship, ScanReads.Full)  -- what a scan would read now
local known = ScanReads.known(ship)                -- what the player's scans have read, or nil
-- known.level, known.who { name, kind, hull, faction, captain, work },
-- known.cargo { { item, units }, ... } the dearest first, known.log (a wreck's WreckLog, nil when
-- known.locked: it is encrypted in its black box), known.at
```

A read reports the world event `Scanned { by, entity, level }`.
`PlayerScan:action(ship)` is what the [action line](player.md#the-action-line)
shows of it. The key is the scan's while a scan can read something new of the
target. With a target out of reach it says so, unless a rock ahead has ore to
show; else a press turns the
[ore view](player.md#mining) on or off (`PlayerScanView`).

## Trying it: the Sensor Testbed

```sh
cargo run -p ltr -- Testbeds/Sensor
```

or pick **Sensor Testbed** under New Game. The player's ship carries a sensor
and a signature of its own (its modules', louder while it scans),
and takes its hull's size: 8 m for the fighter, 30 m for the frigate, 150 m
for the capital ship. Its inertia is set with its mass when the ship is built,
and resizing leaves it as it is, so it turns at every size as in the normal
game.
Around it is one setup at a time, each showing one thing; B builds the next
one around the ship, R the same one again. The star, the planet, the moon and
the belt rocks that come close have the signatures the game gives them. Every sensor here works its model out at every update, so
contacts, scans and pulses read at once. The sensor HUD (below) shows what the
sensor makes of it all; the text in the top left shows the setup's name, what
to try, the settings and the keys.

The ships and stations in it have the game's loadouts, at work
(`SensorTestbedFits.lua`): a flying fighter draws about 8 MW, a frigate (the
setups' freighter) whose shield recharges 50, a battleship (their capital ship)
570 and a station that produces 540. They reflect the Sun's light as at 1 AU, and
do the same for as long as you look, but for the ship of "Running hot" that takes
turns; a ship whose activity you change with 5 glows more or less over a few seconds.

| Setup | What it shows |
|---|---|
| Reference scene | The sensor mock's scene: a station, a freighter, a fighter parked next to an asteroid, a second asteroid and a cold wreck. |
| Fighter, frigate, capital ship | The same ships (class I, II, III and a station) at 1, 3, 10, 30 and 100 km: how far each hull hears, classes and identifies them. |
| Hull classes | A ship of each size tier, T1 to T7, each further off as it is bigger: their size icons. |
| Hiding | Fighters in the open, next to a rock, behind one, cloaked, running cold, firing (in the open and in the star's glare), in front of the planet and behind it. The tuning panel says why one is no contact. |
| Running hot | The same fighter at rest, flying and boosting, one that does each in turn, and a frigate and a capital ship that boost: a hull glows more, and further up the axis, the hotter it runs. The tuning panel shows it. |
| Passive against active | A nebula: listening only classes ships by their power draw, a scan identifies them, a pulse finds the cold wreck. |
| Resolution and merging | Five fighters 60 m apart at 15 km: one blob for a fighter's sensor, five for a frigate's, five classed for a capital ship's. |
| Being heard | Five frigates with sensors of their own, 20 to 400 km away; the text says which hear you, while you listen, scan or pulse. |

| Key | Action |
|---|---|
| X (hold) | Scan the target |
| Z | Pulse |
| Tab | Next target (nearest first) |
| ` (above Tab) | Focus the radar (below), or put it back |
| 1 2 3 | Hull: fighter, frigate, capital ship |
| 4 | Surroundings: open space, nebula, debris field, radiation belt |
| 5 | The target's activity, if it is a ship: idle, thrusting, boosting, firing, cloaked |
| 6 | Resolution rule: background in the cell, dims the target |
| 7 | Merge unresolved signals in one cell on or off |
| B | Next setup (rebuilt around the ship; clears what the sensor learned) |
| R | Start this setup again |
| 8 | Tuning panel (below) on or off |
| Up, Down | Tuning panel: pick a dial |
| Left, Right | Tuning panel: change the dial (hold to keep changing it) |
| Backspace | Tuning panel: put the hull's dial values back |

The setups are in `script/Config/Scenarios/SensorTestbedSetups.lua`: plain
tables of objects, each with its sensor values, its loadout and its place (distance and
bearing from the ship, or on the line to the planet or the star). Objects
smaller than a pixel or so at their distance get no mesh, only a signature,
until the ship comes close enough to see them. That mesh is a separate entity
next to the signature's, so the target panel keeps showing such an object's
wireframe rather than its hologram; objects close enough to have a mesh from
the start (the Reference scene's freighter and station, the near rows of the
hulls setup) show their hologram.

## The sensor HUD

`UIComponent.SensorHud` (`script/UI/HmGui/Components/Hud/SensorHud.lua`)
draws what a sensor shows with shapes, and words only where nothing else can
say it: a target's name and distance, and what a full scan read.

- **The radar**, at the bottom centre: a small disc tilted well away from
  you, your ship in the middle with its nose up, distance on a log scale (50 m
  at the centre, 100 km at the rim), and a faint wedge for about what's in
  your view. A contact's foot sits on the disc at its bearing, with a stick up
  to it when it's above your plane and a dashed one down when it's below. On
  the radar a contact is a dot: a ship's as big as its class, a station a ring
  round a dot, a planet a ring, a yellow blob while it's only heard. A rock
  isn't on it unless it is the target.
  Focused (`hud:toggleFocus()`, or `hud:setFocused(on)`), the radar grows
  and tilts toward top-down, with the middle ring's distance beside it, and
  its contacts show as their icons. A small button right of the rim shows the
  key that does it (`focusKey` when the HUD is made), lit while it's focused.
- **Your view**: each contact's icon where it is on the screen, unless it is
  already big there. Stars, planets and moons are marked as the places you know,
  heard or not (Places in view, [HUD profile](hud-profile.md)), and rocks not at
  all, unless one is the target. The four nearest
  classed ones have a word or two under them, small and faint: their class
  ("T3 ship"), or their name once they're identified. Near the middle of the
  view, where you look, the words are clear and the class stands under the name.
  They stay when the ship itself has grown too big for an icon. The target is in brackets with its icon, its
  distance under them and, once it's identified, its name over them. Off
  screen, the screen's edge glows toward contacts that are unknown (yellow,
  faintly) or hostile (red, brighter, with a quicker pulse): a thin line along
  the edge with a short glow into the screen. Glows that overlap don't add up
  past their colour. A chevron with its icon points to every other
  classed contact, and a white arrow with its distance points to the target.
- **The target panel**, at the bottom right: a hologram circle that fills in
  as the sensor learns more about the target. The circle is the target's
  health: no icon or standing colour inside it before L3. Static without a
  contact, a yellow blob at L1, fainter static at L2, and from L3 its
  hologram (see [HUD holograms](hud-holograms.md)) with its power draw
  (bars), what it's doing (an icon) and its shields (the ring's lit arc),
  brighter at L4 with what the full scan read beside it (its cargo and a
  wreck's log). Above the panel:
  the distance from L1; from L2 its icon in its standing colour and its class
  (a ship's size tier, "T3 SHIP", from L3 on with what it is, "TANKER, T4"; else its kind), with its standing and the
  distance under them; from L3 its name, with its class moving down beside
  the standing (a ship's faction in place of the standing word, in its
  colour), and under that who flies a ship and what it is doing ("Capt.
  Mira Voss · Steel to Aurora Colony"), over it for the leading ship of a
  battle group what it leads ("Cruiser group: 1 Cruiser, 1 Corvette,
  1 Fighter"). Those are looked up twice a second
  while the sensor identifies the ship and stay as last seen after that. Under
  the panel from L3, a ship's or a station's shield and
  hull as numbers, as on your ship's panel: the hull in its hologram's
  colour, blinking below 25 %. A ship shows side on, nose up, until a
  full scan (L4) reads how it lies; then it turns to show that relative to
  your ship, and holds it while what the sensor knows ages. A station shows
  from the front right, a little from above. Anything else, or an object
  without a mesh yet, shows a wireframe of its kind instead. A scan's
  progress runs round the rim, and its echo fills a meter under the panel
  with a notch where it reads L3 and one for L4; chevrons mean the echo is
  too weak to read more from here, and the progress is fainter while it falls
  back.

How a contact looks:

| | |
|---|---|
| Icon: what it is | a ship or wreck its hull's size icon (below); the rest the game map icons (`res/tex2d/map-icon`): a station, an asteroid, a planet, a star |
| Colour: whose side | yellow while it's only heard (L1: unknown, possibly a threat); from L2 on, when it's classed, its standing: green owned, cyan friendly, grey neutral and wrecks, red hostile |
| Radio waves on both sides: who hears it | [another ship of yours](#what-your-other-ships-hear), and not your own sensor, or not as well |

White is yours: your scan and pulse, the ring round your target on the radar,
the arrow toward it, your heat once you run hot. The HUD itself is blue. On the radar,
dashed rings show where the target would turn L2, L3 and L4 in open space (L1
is as far as the signal ring hears), and the ring round the disc bulges where
signals come from. A dashed ring shows how far your power draw is heard (a
white one further out while you scan or just after a pulse), a filled violet ring
how close others still find you while your [cloak](fitting.md#cloaks) runs, an arc round your
ship how hot it runs ([How a hull glows](#how-a-hull-glows)), longer as it runs
hotter and pulsing white from 60%, and ripples over a contact that it heard your
last pulse.

**Size icons** (BFett's and IllustrisJack's, from the Discord HUD
thread): a cluster of diamonds, one per [size tier](ship-generators.md#sizes), so the bigger the ship,
the more diamonds. They are packed edge to edge on a grid turned 45 degrees,
with a thin gap between them (at least two pixels, except on the smallest
icons, where a diamond keeps at least two pixels instead). The icon is the hull, not its
role: a scan tells what a ship does. The tier comes from the signature's
`sizeTier`; a ship without one gets the smallest tier of its
size class. The tiers fall in three size groups, which size the radar's dots and icons and pick
the target panel's wireframe. How much the sensor knows of a contact is its level, L1 to L4.

| Size tier | Icon | Size group |
|---|---|---|
| T1 | one diamond | small |
| T2 | a pair | medium |
| T3 | three, a chevron | medium |
| T4 | four, a diamond of four | large |
| T5 | five, a ring without its bottom one | large |
| T6 | six, a ring | large |
| T7 | seven, a ring with one in its middle | large |

The icons live in `HullIconDefs` (`Shared/Definitions`), which the docked Fleets screen draws too.
`SensorHudStyle.hullIcon` gives a contact's diamond count and size group, and
the painter draws the cluster with HmGui's shapes (`HudPainter.contactIcon`),
so it stays sharp at any size. The map icons are made from the game map icons' SVG by
`tools/ui-icons` (see its README); the HUD draws them as tinted images
(`Gui:setImageColor`).

### What the sensor remembers

A sensor keeps the best tier it has had of every object, whether it saw it or
a scan read it (`SensorState.memory`). What it knows stays when the object
fades: a fighter it identified stays a red fighter on the radar and in the
target panel, even once it is only heard. While it senses less than it knows,
the details are as last seen: its dot and icon fade, an arc round the dot
closes over two minutes as the knowledge ages, and the target panel greys the
shields, power and activity, and holds the shield and hull numbers as last
seen. Once the object is not heard at all, a ghost (a
dashed ring) stays where it was last seen, fading for a ship, and the target
panel shows the memory grey with scan lines. Objects it has classed don't
merge into anonymous blobs. A star, a planet or a moon out of earshot leaves no
ghost unless it is the target: it is still where it was.

The game's HUD (the In_Game view) hosts one and feeds it the sensor feed (a
`SensorPicture`, see [HUD feeds](hud-feeds.md)) every frame:

```lua
local hud = UIComponent.SensorHud {}
-- every frame, after the HUD feeds have refreshed
hud:update(HudFeeds.sensor, dt)
```

Each of its parts is a HUD element (see [HUD elements](hud-elements.md)) and
shows as the [HUD profile](hud-profile.md) says, at the place it gives. The
target panel has nothing to show without a target, and doesn't draw then. In
the Full preset they always show. In the Limited preset the radar shows in Scanning
and Combat; in Roaming the contacts in view always show, the radar and the
target panel pop up with news (something heard or known better that is no
natural body, a new target, a scan, a pulse), and the radar shows while it's focused. A scenario with keys of its own for it
gets it from the view (`InGame:sensorHud()`): the Sensor Testbed focuses the
radar with the key above Tab, and names that key on the radar's button
(`setFocusKey`).

A scenario shows its own HUD components by listing them in its `hud` field
(see `script/Config/Scenarios/__init__.lua`); the In_Game view draws them
with the game's HUD while the scenario runs.

## How it fits together

- `SensorModel.lua`: the maths, on plain tables. Units are metres, megawatts,
  seconds and degrees; positions are relative to the sensor. It holds no engine
  types, so it runs without a scene.
- `Spectrum.lua`: the axis, its shapes (humps, black bodies, curves), and
  hearing the loudest stretch of a row.
- `BodySpectra.lua` and `BodySignatures.lua`: the spectra of natural bodies from
  their numbers, and their signatures from the generator's entities.
- `FittedSignature.lua`: what a ship or a station gives off, added up from its
  modules, its production, its glow and its light.
- `ModuleSpectra.lua`: the shape of each module's spectrum, from
  `Shared/Definitions/ModuleSpectrumDefs.lua`.
- `HullSignatures.lua`: the fitted signature of an entity, the power it draws and
  how hot it runs.
- `StarLight.lua`: the light of the stars at a place.
- `HullGlow.lua`: how a hull glows with the heat its modules give off.
- `PlaceholderSpectra.lua`: the stand-in spectra.
- `SensorKinds.lua`: the kinds of object, what they reflect of a scan, and which
  are natural bodies.
- `SensorSurroundings.lua`: what is between a sensor and an object, and what
  shares its cell.
- `SensorText.lua`: distances, power draws and SNRs as the HUD and the tuning
  panel write them.
- `SensorTuning.lua`: the dials the tuning panel changes, with their ranges
  and steps.
- `SensorPicture.lua`: what a sensor shows, ready to draw: every object with
  its bearing, height and distance in the ship's frame and what the sensor
  remembers of it (lost ones where they were last seen), the target and its
  scan, how far the ship and its pulse are heard, and what the player's other
  ships hear (`addShared`).
- `Components/SensorSignatureComponent.lua`: on anything that can be sensed:
  kind, size (the entity's bounding radius unless given), its fitted signature,
  its spectrum or the power draw its stand-in goes by, activity, standing (the
  HUD shows it from L2), and what an L3 read (name, shields) and an L4 read show.
- `Components/ScanRecordComponent.lua`: on a ship or a wreck the player
  scanned: how much was read, its cargo then, and when.
- `Managers/ScanReads.lua`: what a scan reads of a ship or a wreck, and what
  is known of it.
- `Modules/Player/Managers/PlayerScan.lua`: the player's scan key.
- `Components/SensorComponent.lua`: on a ship: the dials, the entity it
  targets and the sensor's state (scan target and progress, reads, pulse
  echoes, the power its ship draws and how hot it runs), the last readings, and how often it works the model
  out.
- `NearbySignatures.lua`: the signatures of the ships and stations near the
  player's ship in a normal game.
- `FleetContacts.lua`: what the player's other ships hear, and which of them are linked with the player's.
- `SensorSignatures.lua`: the signature table by kind, and `sign`, which gives
  every entity of a kind the table lists its signature.
- `Systems/SensorSystem.lua`: runs in the game (see [In the game](#in-the-game)).
  `SensorSystem:update(dt)` places every signature relative to every sensor (in
  real metres), points each sensor's target at its target entity's object, and
  keeps where each contact was last seen; when a sensor is due, it fires a
  requested pulse, evaluates the model and moves the sensor's state on. It also
  keeps what others hear of the sensor's own ship: its power draw and its heat.

Giving an entity a signature and a ship a sensor:

```lua
local SensorComponents = require("Modules.Sensors.Components")
local SensorModel = require("Modules.Sensors.SensorModel")

station:add(SensorComponents.SensorSignature { kind = "station", label = "Station", mw = 500 })
freighter:add(SensorComponents.SensorSignature { kind = "ship", label = "Freighter", mw = 50,
    sizeTier = 2 })
ship:add(SensorComponents.Sensor(SensorModel.hulls.frigate))

-- the sensor system updates them after every simulation step
local sensor = ship:get(SensorComponents.Sensor)
for _, o in ipairs(sensor:getObjects()) do
    local reading = sensor:getReadings()[o] -- tier, why, count; nil until the model ran since o came
end
```

## Tuning

In the testbed, 8 shows the tuning panel
(`script/UI/HmGui/Components/Hud/SensorTuningPanel.lua`), at the bottom left.
It is a developer's view of the numbers behind the target's reading:

- Its [spectrum](#spectra) at the sensor, on log axes, with a tick for every
  power of ten: bright what the sensor hears, dim what it is deaf to or what
  something in the way takes. With it are the noise (amber) and the sensor's
  response curve (pale), and lit the stretch it hears the target by, with the
  SNR there.
- Noise: how much the background in the target's cell raises it, and what the
  background is (with the "dim" rule: how much of the signal counts).
- Cells: how many resolution cells the target fills, against the L2 and L3
  marks.
- Scan and pulse: the echo a scan would get, against the L3 and L4 marks, and
  a pulse's echo against "found" (SNR 1).
- The tiers the target has reached, and why.

Under them are the dials. Up and Down pick one, Left and Right change it,
Backspace puts the hull's values back; each slider has ticks where the
fighter, frigate and capital ship have it. The response curve is a choice of
two. Their ranges and steps are in
`script/Modules/Sensors/SensorTuning.lua`. Changes last until the next hull
key or setup.

The constants (`SensorModel.constants`) and hull presets are at the top of
`SensorModel.lua`; those of the spectra are at the top of `BodySpectra.lua`,
`HullGlow.lua` and `PlaceholderSpectra.lua`. They are tuned so a frigate against a 20 m ship
drawing 50 MW, in open space, hears it at 50 km (L1), classes it at 10 km (L2),
sees who it is at 2 km (L3) and reads it with a scan at 2 km (L3) and 200 m
(L4); a scan's distances grow in step with the target's size. The other values
are placeholders. In a game every ship's scan (`SensorSystem:dialsFor`) is `scanGain` (9) times as
strong, whoever flies it, so it reaches 3 times as far: without it, a scan would tell who a ship
is only where it can already be seen.

`SensorModelTest` checks the model against those distances (and a scan's for
other sizes), against reference readings of a fixed scene for every hull
and surrounding, what hides an object and what doesn't, and the spectra of natural bodies: how far the faintest star is
heard, how a planet's light falls with its distance from the star, and its
magnetic field at the low end:

```sh
cargo run -p ltr -- SensorModelTest
```

It exits 0 and logs `SensorModelTest: passed`. After changing a constant on
purpose, update the reference values in the test with it.

`Fitting/ModuleSpectraTest` checks the shapes of modules and what ships and stations add up to: two modules of
one make against each other and against another maker's, a ship with its systems at rest, at work and off, its
light by its distance from the star, a cloak, and a station that produces. It logs what each ship kind draws and
how far it is heard, and what a signature costs:

```sh
cargo run -p ltr -- Fitting/ModuleSpectraTest
```

`Fitting/ShipHeatTest` checks, in a bare world without a game, that a ship at work glows more and further up
the axis than one at rest, a bigger hull less than a small one with the same heat, that a ship flies,
recharges and draws power the same however hot it runs, and that a heat sink cools a ship by its health without
silencing it. It logs how far off each kind is heard, by its glow and by all of it, also with a sink of its size:

```sh
cargo run -p ltr -- Fitting/ShipHeatTest
```

`SensorTargetTest` checks, in a bare world without a game, that the player's ship's sensor targets what
the player targets (a thing it has no signature of too), lets go of a target that is gone, leaves a
scenario its own target, and that the target panel draws only while there is a target:

```sh
cargo run -p ltr -- SensorTargetTest
```

`ShipBriefTest` checks, in a bare world without a game, what the target panel tells of who flies a ship and
what it does (`ShipBrief`): a hauler, a miner, a salvager, a patrol, an escort and a pirate, and that it stays
as last seen once the ship is no longer identified:

```sh
cargo run -p ltr -- ShipBriefTest
```

`SensorNearbyTest` checks, in a game, that ships and stations near the player's ship are heard, classed
and identified by their distance with their name, size tier and stance, that they give off what their modules
draw, and that only the nearest have a signature:

```sh
cargo run -p ltr -- SensorNearbyTest
```

`Fitting/CommsRelayTest` checks, in a game, that what only another ship of the player's hears shows on their HUD
while the two reach each other, that it goes when they don't and when it cloaks, and that the player's scan can't
read it:

```sh
cargo run -p ltr -- Fitting/CommsRelayTest
```

`SensorBodiesTest` checks, in a game, that every star, planet, moon and belt rock near the ship has a
signature and goes by the name discovery allows, that the star is heard and marked wherever the ship is, and that a
planet and a moon are marked, classed from close by, identified in good starlight, and not heard from afar.
With `LTHEORY_BODIES_SHOT` set to a path, it saves pictures there of the tuning panel for each, and of the star's
mark from afar:

```sh
cargo run -p ltr -- SensorBodiesTest
```

`ShipScanTest` scans, in a game, a hauler from afar and from close by, turns away half way and has a
ship come in between, scans a wreck, and saves and loads:

```sh
cargo run -p ltr -- Tests/Player/ShipScanTest
```

`SensorSetupsTest` goes through every setup of the testbed with every hull and
checks the readings that make each one's point (and a pulse, a scan, who hears
you, and that a frigate classes every size tier and knows it):

```sh
cargo run -p ltr -- SensorSetupsTest
```

It exits 0 and logs `SensorSetupsTest: passed`. When a setup or the model
changes on purpose, update its expectations at the top of the test. It watches
from the orbit camera, where the mouse doesn't steer the ship, so every setup
is built facing the same way wherever the cursor is.
