# Weapons and engine plumes

How ships fight and how their drives look: the weapon definitions, the effects
weapons draw (projectiles, beams, muzzle flashes, impacts), what a hit does to a
ship, what each hull style fits, the engine plumes, and the testbeds to look at
all of it.

## Weapon definitions

A weapon is a `WeaponDefinition` (`script/Shared/Types/WeaponDefinition.lua`)
registered in `WeaponRegistry` by `script/Shared/Definitions/WeaponDefs.lua`
(ids in `Enums.Weapon.Type`). It holds:

| Field | What it is |
| --- | --- |
| `name`, `category` | Display name; turret or bay. |
| `range` | Reach in game units (authored in metres, converted once with `ScaleConfig`). |
| `damage` / `damagePerSecond` | A shot's damage, or a beam's per second. |
| `cooldown`, `interShotGap` | Seconds between a mount's shots, and between the mounts of a volley. |
| `capacitorCost`, `capacitorGroup` | What a shot draws from the ship's capacitor, and its kind of weapon (laser or plasma). |
| `mountSizeClass`, `combatRole` | The smallest mount it fits (`sm` < `m` < `l` < `xl`) and its role (line, heavy, point defence, missile, capital heavy). |
| `accuracy`, `tracking` | Spread and jitter; turret traverse rate and aim tolerance. |
| `firePolicy`, `capacityPolicy` | Volley or sequence fire by hull size, and how a battery spends its capacitor. |
| `ai` | Whether its battery fires by itself, and the range it picks targets in. |
| `effect` | The `ProjectileDefinition` or `BeamDefinition` it fires. |
| `laserProfileId`, `laserProfile` | For lasers: the wavelength profile that sets the beam's colour and damage. |

Variants are rolled from a base weapon by `WeaponGenerator`
(`script/Shared/Content/WeaponGenerator.lua`): burst lasers, fast bolts, fast
plasma, rockets, guided missiles, torpedoes and long-charge lasers, each a
deterministic identity in `ProceduralCatalog`.

### Effects

- **Projectiles** (`ProjectileDefs.lua`): speed, lifetime, scale, an optional
  `guidance` (missiles), optional `shieldMultiplier`/`hullMultiplier` (an ion
  bolt hits shields three times as hard, and armor and hulls at a third), and a
  `visual`:
  its `style` (`Enums.Weapon.ProjectileStyle`), colours, head and tail sizes, a
  `muzzleFlash`, a `firingLight` and its `impact` presets for hull and shield.
- **Beams** (`BeamDefs.lua`): tick interval, sway, a `duration`, a `visual` with
  its `style` (`Enums.Weapon.BeamStyle`) and width (from a gun of `GunSize`'s reference), and `impact` presets on the
  beam itself. A laser's visual is its laser profile's presentation.

| Kind | Effect | Look |
| --- | --- | --- |
| Lasers (red, green, blue, violet), XL long-charge laser | Beam | Coherent beam (`effect/beam_draw`) |
| Particle beam | Beam | Hairline core, two helical strands, motes streaming to the target (`effect/beam_particle_draw`) |
| Arc projector | Beam (point defence) | Forked lightning re-struck many times a second (`effect/beam_arc_draw`) |
| Laser bolt, fast bolt | Projectile | Bolt: hot needle, short sharp streak |
| Plasma, fast plasma | Projectile | Plasma: churning glob, fraying wake |
| Railgun | Projectile | Slug: white-hot metal in one long clean line |
| Flak, autocannon | Projectile | Tracer: flickering ember, thin streak |
| Ion cannon | Projectile | Ion: crackling orb with arcs |
| Disruptor | Projectile | Wave: spinning segmented ring, rippling wake |
| Rockets, guided missiles, swarm missiles | Guided projectile | Missile: motor fire that opens wide, a trail of dust |
| Torpedoes | Guided projectile | Torpedo: missile look with a pulsing warhead |

### Drawing

- **Shots in flight**: shots are no entities. `ProjectileSystem` keeps each one
  as a record (`newShot`: what it does, how it looks, its light) while the
  shot field (`ShotField`, Rust) flies it; its light joins the point lights
  through `LightManager:addLightSource`. `ProjectileRenderSystem`
  (`script/Modules/Constructs/Systems/ProjectileRenderSystem.lua`) draws every
  shot (`ProjectileSystem:allShots`) from one render entity, in one instanced draw:
  a glowing head and a streak along its flight covering a few hundredths of a
  second of it, never longer than the shot has flown (`effect/shot.glsl`). Its
  light is worked out per pixel round a segment in space
  (`include/glow_capsule.glsl`), so it looks right from behind too. Shots keep a
  few pixels on screen far off, where their detail is left out, and are not drawn
  beyond 100 km. Guided shots leave a trail of motor dust, lit by the star,
  that widens evenly as each grain flies on (`effect/smoke_trail.glsl`), kept after the shot is gone and drawn
  premultiplied in the alpha pass so it can darken. It comes in behind the missile and fades out toward where it
  began; its pieces give way to one another where they overlap, so no seam shows from any side. `LTHEORY_PROJECTILE_DEBUG=1` logs the shots in flight once a
  second.
- **Muzzle flashes**: firing adds what that weapon lets out
  (`ProjectileRenderSystem:addMuzzleFlash`, `muzzleFlash` in `effect/shot.glsl`): a gun
  a wide fan of powder gas, a rail gun a needle of plasma and drops of metal, a plasma
  gun a puff, an ion gun arcs, a disruptor rings, a missile its launch charge, a laser
  only its lens's flare. It follows its mount for its short life; the firing light
  lights the hull.
- **In vacuum**: nothing in these looks leans on air. Gas flies straight on from where
  it was let out, opens evenly and thins, so there are no shock diamonds, no billows and
  no wakes; a streak is what a shot crossed while the eye looked, and leaves less light
  where it passed close to the eye.
- **Beams**: `BeamEntity` picks its fragment shader by the visual's style and
  passes the time. They share `include/beam.glsl`: light round a segment, like the
  shots', with fine structure left out where a pixel cannot show it. However thin, a beam is drawn a
  pixel or so wide and keeps nearly half its light, so it is seen from far off; the fewer pixels it
  covers, the more of its core takes its own colour, so its weapon is told by it from any distance.
- **The gun's size**: a visual's widths are authored for a gun of one size, and `Shared/Helpers/GunSize.lua`
  fits them to the gun that fires: a beam is as much thinner as its gun is smaller (`GunSize.beam`), and
  thicker by the square root for a larger one. A shot, its smoke, and the reach of shots', beams' and firing guns'
  lights shrink by the square root and never grow (`GunSize.glow`), but a ball or ring of plasma (`grows` in its
  visual) does grow with a capital gun (`GunSize.shot`). Missiles don't. Hits shrink likewise, to half
  at the least, on a hull and on a shield (`GunSize.hit`), and are larger the more damage they do. As a rule what
  shows of a shot is no wider than its gun's ring. A muzzle flash is as large as its turret. A mining laser
  counts as a gun of a twentieth of its ship's radius (`GunSize.emitterOf`), and is wider the stronger its model,
  up to about the Mk III.
- **Impacts**: `ImpactEffectEntity` throws off what was hit, out of its surface
  (`HullSide`) and at its speed: a small `VacuumBlast` of the preset's `kind`, energy
  (metal boiled off in a jet), kinetic (a flash and molten drops), shield (thin plasma;
  the bubble shows the hit), ion (glowing gas and arcs, `effect/ion_arcs.glsl`) or blast
  (a warhead). What struck a rock throws off dust and chips the star lights. Debris that runs into a ship is far
  slower than a shot: a rock breaks into cold chips and dust, a wreck's piece into glowing shards, that
  splash out along the shield or the plates, with hardly a flash. A shot starts with a flash
  (`effect/impact_flash.glsl`), a point of glare over in a tenth of a second and never smaller than a
  few pixels, so a pilot sees far shots land without the hull round them being lit.
  A burst dims once it covers much of the screen, and a hit on the ship the
  camera follows bursts a little smaller and brighter and lights the hull far less
  (`Shared/Helpers/ImpactGlare.lua`): hits next to the camera do not blind.
- **Point lights**: the lights of shots, beams, muzzle flashes, hits and explosions light a surface up
  to a limit, however near it is (`PointLightComponent:setLimited`, `light/point.glsl`): a hit lights
  the plates round it and never burns the ship white. As it fades, or shares its target with others
  (`ImpactLightBudget`), its limit goes down with it (`setDim`). A target shows three hits' lights at
  once; a much heavier hit takes the lightest one's place, so a torpedo is seen under laser fire. Lights
  put in place (gates, chambers, docks, fires, storms) have no limit.
- **Shields**: `ShieldSystem` lights the shield bubble round the hull where it
  is hit (`effect/shield_draw.glsl`): a wave runs out from the hit through a hexagonal lattice,
  cell by cell, wider for a harder hit, and loads the panels round it (large groups of cells)
  faintly. The hit that breaks it lights the whole bubble, whose panels then fail one after
  another from there to its far side. A shield that is down recharges only once its ship
  has not been hit for a few seconds, wherever the hits land (`ShieldSystem:struck`): it stays down
  under fire instead of breaking again and again. Where neither a hit nor the rim gives any
  light, a pixel stops before the lattice. The nearer the eye is to a bubble, the
  less of it lights (`ImpactGlare.bubbleDim`), and a hit's patch dims once it
  covers much of the screen (`ImpactGlare.patchDim`). Debris a ship runs into
  strikes the bubble too, where its way in meets the shell (`ShieldSystem:shellAt`),
  or the hull's plates once the shield is down (`DebrisImpact`). `ImpactGlareTest` holds the
  player's ship under a hail of hits and checks that the picture stays near
  its brightness without them. While a ship's travel drive charges, its whole bubble shows faintly and draws in
  toward the hull (`ShieldSystem:drawIn`), as far as the charge; it stays there until the drive lets go. Shots
  stop at it where it is.
- **Explosions**: `Shared/Helpers/VacuumBlast.lua` draws every one, from its age alone: hot gas,
  marched (`effect/vacuum_blast.glsl`), and solid pieces
  (`include/flying_piece.glsl`, `effect/blast_pieces.glsl`): from near by a tumbling stone broken into flat
  faces, a torn plate of metal or a drop of melt, with a lit and a dark side; small or fast the streak its
  disc leaves while the eye sees one frame, worked out exactly. Its kinds (`VacuumBlast.Kind`: ship, station, breach,
  warhead and the impacts') say how hot it starts, how much of it freezes out as dust, its
  gas's colour, whether it is thrown as a jet and what flies out of it. In vacuum nothing
  rises, slows or is pushed aside, and there is no shock front: all of it flies straight
  at the speed it was given (with the ship it came from), so the gas thins with the square
  of its age and cools, opaque and white-hot at first, then glowing in its own colour,
  then dust in the star's light; the pieces cool by what they radiate, small ones first.
  The gas is read from the space fog's noise volume (`RenderCoreSystem:fogNoise`), so
  none is drawn while that is being baked. `ExplosionEffectEntity` is one with its light.

A shot never hits the ship that fired it (`Shot.sourceShip`):
its mounts sit inside the ship's own bounds.

### Aiming

Turrets aim at points on a target's hull, not at its centre. A hull's
`TargetSurface` (its mesh's triangles by area, made once per mesh by
`WeaponSystem:targetSurfaceOf` and freed with the mesh) is what the points are
drawn from. Each battery has an `AimField`
(`engine/lib/phx/src/physics/aim_field.rs`), and the engine moves and aims the
turrets of all batteries in two calls a frame (`gun_batteries.rs`):

- `AimField.PlaceGuns` puts every turret where its ship moved, turned as its
  component says.
- `AimField.AimGuns` aims every mount that has a target, over a few threads
  when there are many. The result doesn't depend on how many.

`WeaponCombatSystem:update` therefore takes all batteries whose turn it is
through one step before the next: they choose their targets and triggers
(`AIWeaponSystem`), fill their entries (`WeaponTrackingSystem:prepare`), are
aimed together, and then each takes its answers (`WeaponTrackingSystem:update`)
and fires. A battery's guns are kept as an array of `GunRow` (`GunRows`): what a
gun and its weapon are is written once, its target and that one's track each
turn. A mount that turns, loads or is out of reach gets no solution, only that
it waits.

For each mount:

- A shot weapon's aim (`AimField:aim` does it for one) picks a triangle
  facing the mount (kept while the mount's view of the target turns less than about 25 degrees), places
  the point on it, solves the intercept of the target's track
  (`Intercept::solve`), applies the weapon's spread and jitter, turns the turret
  toward the result at its traverse rate within its limits, and sets the mount
  body's rotation.
- A beam gets only the point (`AimField:point`); the script aims it itself
  (`BeamAimHelper`). A mount that aims at a missile in flight, which has no
  body, is aimed by the script too.

Each mount takes the next seed of the battery's target-point stream, in mount
order, so a battery's picks repeat from run to run. Aiming by hand
(`WeaponTrackingSystem:updateManual`) stays in the script.

## What a hit does

A hit takes a ship's or station's shield first, then its armor, then its hull:
each layer takes what it can and passes on the rest. `DamageChain.deal`
(`script/Shared/Helpers/DamageChain.lua`) does this, and everything that deals
damage goes through it: projectiles, beams, a star's heat, rocks and wreckage,
and the fights of virtual ships.

| Layer | Held by | Comes back |
| --- | --- | --- |
| Shield | `DefenseComponent` | by itself, a while after the last hit (`ShieldSystem`) |
| Armor | `DefenseComponent`, given by the ship's [plates](fitting.md#armor) | only by repair (`repairArmor`): in a dock, or by a [repair module](fitting.md#repair-modules) |
| Hull | `HealthComponent` | by repair; at 0 the ship is destroyed |

What the hull loses wears one of the ship's modules too, the one nearest to where the hit strikes (`at`), or a
random one when it strikes nowhere in particular ([Wear and repair](fitting.md#wear-and-repair)).

- A shot, or a beam on its target, fired from inside a shield's bubble goes past
  the shield, to the armor.
- `shieldMultiplier` counts for what the shield takes, `hullMultiplier` for the
  armor and the hull.
- `DamageChain.deal` returns what each layer took. Who hit whom
  (`DamageEvents`, with the shield's part of the damage), sparks and lights are
  the caller's.
- A hit knocks charge out of a travel drive that charges or runs, less when the
  shield takes it ([flight](flight.md#hits-on-the-drive)).
- Warships have armor, a quarter of what they take past their shield
  ([Armor](fitting.md#armor)). A ship without plates (`getMaxArmor()` 0), as fighters,
  working ships and stations are built, has a shield and a hull only.
- A new way to hurt a ship calls `DamageChain.deal` rather than setting the hull,
  and says where it strikes when it does so at a place.

`Constructs/DamageChainTest` hits a ship in each of these ways and checks that
the layers go in order.

## What each style fits

`ArmamentRecipeDefs` builds a ship kind's armament (`ArmedShipBuilder` recipe):
mounts from the hull's sockets, the weapons on them and the capacitor: one pool all its weapons draw
on, by the capacitors in its slots ([Ship modules](fitting.md)). It recharges slower on a ship short of
power, and not at all while the ship boosts, which draws on it too ([Power](power.md#boost)).
Each hull style (`HullStyleDefs`) has a doctrine there: the guns its fighters
roll (by shares, per design: every ship of a design gets the same), its
bombers' launchers, its drones' guns and its frigates' point defence, heavy and
line mounts. `ArmedShipBuilder:weaponNamesOf` names a recipe's weapons by mount
role without building the ship (the Shipyard lists a design's guns with it).

| Style | Fighters | Bombers | Drones | Frigates (PD / heavy / line) |
| --- | --- | --- | --- | --- |
| Industrial | burst laser, railgun, autocannon, fast bolt | rockets | autocannon | autocannon / fast plasma / burst laser |
| Ancient | burst laser, fast bolt, ion cannon | swarm | fast bolt | fast bolt / particle beam / burst laser |
| Alien | ion cannon, arc projector, fast bolt | swarm | arc projector | arc projector / disruptor / ion cannon |
| Crystalline | fast bolt, railgun, autocannon, ion cannon | rockets | flak | flak / torpedo / railgun |

A hull without a style fights as an industrial one.
`ArmamentRecipes.armFightersWith` and `armHeaviesWith` fit every style's
fighters or frigates' heavy mounts with one weapon, for testbeds.

## Point defence and large ships

A gun on a point defence mount deals a quarter of its damage to a large ship
(size class `large` or `capital`: destroyers and up, and the big working ships),
to its shield, armor and hull alike. It fires light rounds, fast and nearly free of
energy, made for missiles and small craft. Without this the guns with the most
damage a second would be a warship's best against the largest ships as well, and
a destroyer, with four pairs of them, would beat a cruiser.

- It goes by the mount's role (`MountRole`), not by the weapon: a fighter's
  autocannon or fast bolt sits on a line mount and hits everything in full.
- `Config.weapons.damageToLarge` holds the share by role. `SizeDamage.shareOn`
  applies it where a shot or a beam strikes, before the damage goes down the
  `DamageChain`.
- Stations are not of a large size class, so they take all of it.
- A virtual ship with point defence fights by its pairs of guns (`Config.game.battles.farPairs`), and its point
  defence counts nothing against a large ship.

## What point defence aims at

Under the weapon AI, a gun on a point defence mount picks what it can really
hurt, on every ship and station.

- **The rule:** how long this one gun would need to bring the target down alone:
  what is left of its shield, armor and hull, by the gun's damage a second against each
  and the share a large ship takes. Over
  `Config.weapons.mostSecondsToKill` (300 s) it is no target
  (`CombatPower.canKill`, `LightGuns`).
- With the guns there are, a whole frigate is one (265 s at most), a whole
  destroyer isn't (over 1000 s). A large ship becomes one when it is
  nearly lost: about the last tenth of a cruiser's hull.
- Of those it can hurt it takes missiles first, then small ships, then medium
  ones (`Config.weapons.targetPriorityByRole`, `sizeMatchByRole`; read in
  `WeaponSystem:chooseBestTarget`).
- It doesn't follow the ship its own ship is ordered to attack; the other guns
  do. With no target it can hurt in reach, it holds.
- Guns aimed by hand, or with the weapon AI off, fire at what they are aimed at,
  whatever its size.
- The time is judged once for all mounts of a battery with the same weapon, when
  it chooses its targets (`WeaponBattery:findLightTargets`).
- A fleet's strength counts these guns only against the ships they would pick
  (`CombatPower.strength`, [battles.md](battles.md)).

## Engine plumes

`EngineExhaustSystem` (`script/Modules/Constructs/Systems/EngineExhaustSystem.lua`)
draws a plume out of every nozzle of every ship with flight controls, all of them
in one instanced draw in the additive pass.

- **Placement**: a hull generator marks its nozzles with
  `HullBuilder:exhaust(x, y, z, radius)` (its exhaust going +z); the hull's
  generator record keeps them (`exhausts`). A plume starts at its nozzle and
  runs back along the ship's tail, as wide as the nozzle there and opening evenly: with
  no air to hold it the gas flies straight on, thinning with the square of its width,
  and no shock diamonds stand in it. Each type opens by its own angle (`OPENING`).
- **Thrust**: without forward thrust (`ControlInput`) a plume is a faint glow at the
  nozzle, 1.5 nozzle radii long; at full thrust it is 26 long and at 70 % of its
  brightness; boosted 48 long, at full brightness, with a white-hot core far down it.
  It follows the controls within moments. Under the travel drive, which takes no
  thrust, it burns low. Burnt hulks and ships asleep show none; plumes too small on
  screen are skipped before any other work.
- **Type**: a hull style names its drives' plume in `plumes` (a kind's own over
  the style's `default`): its type (`Enums.PlumeType`), a length and width
  against the standard, and optionally a colour (else the hull material's engine
  colour). `effect/engine_plume_draw.glsl` draws it, each ship in its own
  flicker phase. It samples the plume along each pixel's ray, crowded where the
  ray passes nearest the axis (`include/gas_column.glsl`): 4 samples far away,
  9 where it fills the view. Its brightest channel stays under a fixed peak, so a
  core keeps its drive's colour. A capital ship's, whose
  nozzles are wide, is a share of that length (`plumeLength`), so it stays shorter than the ship.
- **Flare**: a nozzle seen from behind has a small lens flare in the drive's
  colour, brighter with the throttle (`effect/engine_flare.glsl`).

Fires on burning hulls and the air venting from breaches (`FireSystem`,
`effect/fire_plume_draw.glsl`) are jets out of the hull, not flames: they burn on what is
aboard, leave yellow-hot, open and cool to smoke the star lights, with embers flying
straight out in them; leaking air freezes into a mist. They are sampled the same way, their gas read from the
space fog's noise volume (`RenderCoreSystem:fogNoise`), all in one instanced draw.

| Type | Look | Fitted by |
| --- | --- | --- |
| Chemical | White-hot at the nozzle, a faint streaked fan | Industrial haulers, miners, frigates |
| Afterburner | Short, wide, sooty jet cooling from white to red | Industrial fighters, bombers, drones |
| Ion | Long, clean, nearly parallel beam | Ancient fighters, bombers, drones; Crystalline ships |
| Fusion | Blinding gold thread in a sheath drawn along a magnetic nozzle's field lines | Ancient haulers, miners, frigates |
| Bio | Grown plasma spat out in gulps that swell as they fly | Alien ships |
| Pulse | Hollow violet charges let off one after another, opening | Crystalline frigates |

## The Weapon System testbed

`Testbeds/WeaponSystem` (`script/Config/Scenarios/WeaponTestbed.lua`) has an
armed capital ship fire at drones that orbit above it, where its deck guns can
shoot past its own hull. Two of the drones are the same gunship, one of them with
armor: the log says how long each drone lasted from its first hit, so the armor's
worth can be read off. F6 holds the capital's guns, R
brings the drones back.

## The Arsenal testbed

`Testbeds/Arsenal` (`script/States/App/Tests/Testbeds/Arsenal.lua`) is a still
range in the battle testbed's scene for looking at one thing at a time. Its
ships hold still (kinematic) and cannot be lost unless asked, so a capture
frames the same thing every run.

```bash
cargo run --release -- Testbeds/Arsenal
```

- `LTHEORY_ARSENAL_SHOW=weapons` (default): a line of trading guild shooters,
  each with one weapon (fighters with the small and medium ones, a bomber,
  frigates with the heavy ones), firing at two shielded marauder frigates 5 km
  off.
- `LTHEORY_ARSENAL_SHOW=plumes`: a row of ships under full thrust, one of each
  drive.
- `LTHEORY_ARSENAL_SHOW=drones`: carriers (`LTHEORY_ARSENAL_CARRIERS`, faction
  type names) launching their drones at fighters.

The camera: `LTHEORY_ARSENAL_FOCUS` (a ship's number or `target`),
`LTHEORY_ARSENAL_CAMERA` (metres), `LTHEORY_ARSENAL_PITCH`, `LTHEORY_ARSENAL_YAW`;
`LTHEORY_ARSENAL_CYCLE` moves it through the ships shown every so many seconds
(`LTHEORY_ARSENAL_YAW_STEP` turns it each step); `LTHEORY_BATTLE_FOLLOW=Drone`
follows a drone. The clock: `LTHEORY_ARSENAL_SLOWMO` slows the simulation (0
freezes it with every shot in flight where it is) after
`LTHEORY_ARSENAL_WARMUP` seconds at full speed. `LTHEORY_ARSENAL_TARGET_HULL`
gives the targets a hull that can be lost, to watch ships die and a drone bay's
whole cycle.

`Testbeds/Battle` arms every fighter with one weapon with
`LTHEORY_BATTLE_WEAPON` (an `Enums.Weapon.Type` name).
