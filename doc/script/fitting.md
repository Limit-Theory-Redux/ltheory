# Ship modules and slots

Ships and stations are built from modules: a reactor, engines, thrusters, a shield generator, a
capacitor, a sensor array, cargo pods and so on. Each module sits in a slot on its hull. Players see
"modules"; the code is in `script/Modules/Fitting`, since `script/Modules` is the ECS's own folder
([Modules](modules.md)).

Every ship and station is given its slots when it is built, and a ship its default loadout: the
modules it starts with. The player sees them docked, on the Loadout screen. A ship flies, shields
itself, senses and mines by [what its modules come to](#what-a-ship-gets-from-its-modules), as far as its
reactor feeds them ([Power](power.md)), and what they draw is what others hear of it
([Sensors](sensors.md#ships-and-stations)). A station has [modules](#a-stations-modules) too, which only
its signature goes by.

## The data

Five definition tables under `script/Shared/Definitions/`; the first four are checked once:

- `ModuleTypeDefs` (`FittingData`): the module **types**, by id, and the stats each type's modules
  carry. Each type also says, for the player, what it does (`about`) and what a ship can't do without
  one (`without`); `planned` marks a type that does nothing for its ship yet, and the Loadout screen
  says so. Take it off with the change that makes the type work. The weapon mounts' slot types in
  `SlotDefs` have the same three.
- `ModuleDesignDefs` (`FittingData`): the **designs** modules are built from, every number a module
  starts with, in catalogue order. They are the ones a new game starts with; from then on
  [each game has its own](#a-games-designs).
- `SlotDefs` (`FittingData`): the **slot types** (what each takes), the slot type of each weapon
  mount role, each blueprint's internal slots, and the rules for a hull's length step and slot sizes.
- `LoadoutDefs` (`Loadouts`): the **default loadouts**, below.
- `BareHullDefs`: what a hull can do without a working module for it.

`PowerDefs` says in which order a reactor feeds them ([Power](power.md)).

A new starting design is one more entry in `ModuleDesignDefs`:

```lua
{ id = "shield-sm", type = "shield-generator", size = "sm",   -- id never reused: saves name it
    maker = "Orrin Dynamics", archetype = "Aegis shield", revision = 1.0, year = 140,
    health = 100, power = { idle = 1, full = 8 }, heat = 6, mass = 500, volume = 2.5,
    stats = { maxShield = 500, regen = 25 },                  -- every stat its type names, and no other
    traits = {} },
```

`type` is a `ModuleTypeDefs` id and `size` is `sm`, `m`, `l` or `xl`. `power` is the MW drawn idle
and fully working, `heat` what it gives off fully working ([Heat](power.md#heat)), `mass` in kg and
`volume` in m3. A design may also have a `priceFactor` ([What a design costs](#what-a-design-costs)).

A stat's kind is `number` (at least 0), `flag` or `text`. An engine's thrust and a set of thrusters'
forces are what the whole ship gets with one in every slot for them, in newtons; their torques are in
flight profile units. So is an engine's `power`: what a ship with one in every engine slot draws for them
all.

`FittingData` stops the game with a list of every problem when the data doesn't check: an unknown
type, a missing or extra stat, a bad size, an id used twice, a slot type that takes nothing that
exists, a module type no slot takes, a price factor of 0. `FittingData.build(types, designs, slots)` checks any such
tables, so tests can try broken data.

## Designing a module

Every type comes in every size, but the cloak (`sm` and `m`), the mining laser (up to `l`) and the drone bay (from
`m` up). From `m` up there are at least two designs of each type and size, by different makers, and none is better
than another in every number: `Fitting/FittingTest` checks all of this. The numbers follow two rules of thumb.

**A size up**, from the design of the same type a size smaller:

| Number | `sm` to `m` | `m` to `l` | `l` to `xl` |
|---|---|---|---|
| mass and volume | x4 | x4 | x4 |
| health | x3 | x4 | x4 |
| power and heat | x3 | x4, or x2 to x3 where what it gives grows less | the same |
| price of the plain design (`ShipPrices`, by itself) | x2 | x2.5 | x2.4 |

- Drone bays double their mass a size, as a ship's modules have to stay well under its mass
  ([Mass](#mass)). The largest armor weighs nearly four times the one below for two and a half times the armor, so
  that much armor costs a ship some of its agility.
- Armor goes by the hulls it is made for ([Armor](#armor)): about x6 from `sm` to `m` and from `m` to `l`.
- What a module gives grows less than its mass does, so a large ship pays for its size: shields and armor x2.5
  from `l` to `xl`, capacitors x2.1, repair x1.7, sensors x1.5, drones x2. A cargo pod's room grows with the mass,
  a relay's range x2.7 to x3 a size.
- A heat sink's cooling grows as heat does, so on every size of hull the sink of that size carries off about half of
  what the ship gives off flying flat out. What it adds to the recharge is a share, a few hundredths more a size.
- What a module gives never shrinks: the plain design of a size gives at least what the plain one a size smaller
  does, in every number. A slot takes a smaller module too, lighter and cheaper, so nobody would fit a larger one
  that gives less.
- A repair module of size `xl` mends about a tenth of a battleship's modules in a fight of four minutes, and all of
  them in about 40 minutes: a help between fights, not in one.

**A second design** of a type and size does one of two things. It trades one thing for another, at the same price:

- half as much again of one number for two thirds of another (a shield that is back sooner but holds less, thrusters
  that turn better and brake worse, a drone bay that builds faster and carries fewer); or
- more of what it gives for about twice the power and heat (a sensor that hears farther, a relay that reaches
  farther, a computer that scans sooner, a repair module that mends faster).

Or it gives less, for a lighter module or a smaller ship (reactors, armor, cargo pods, the shields of working
ships), or more, for a heavier one, and costs so much less or more.

The cargo pods of size `l` come in more steps, as a big working ship's have to add up to its hold. One that holds
more weighs more and costs more, which `Fitting/FittingTest` checks as well. The Lattice pod holds almost what the
Stack pod does at 70% of its weight, but breaks sooner. Armor of size `l` comes in three weights,
for the three kinds of warship that carry it.

It goes after the ones of its type and size: the first of them is what a slot gets by default
([Default loadouts](#default-loadouts)). The plain one has the plain id (`shield-xl`), the other says what it is for
(`shield-xl-quick`).

### What a design costs

A module costs what its type and size do (`BASE_PRICES` times `SIZE_FACTOR` in `ShipPrices`) times its design's
`priceFactor`, moved by the market. Without one the factor is 1: the plain designs, and those that trade one thing
for another. A mining laser costs what its model does.

The rule of thumb: **the factor is what the design gives over what the plain one of its type and size gives**, to
the nearest 0.05. It goes by the numbers a module is bought for, averaged: an engine's thrust, a drone bay's drones,
a shield's strength and recharge. The Palisade shield holds 6,500 instead of 15,000 and recharges 120 instead of 250,
so it costs 0.45 of what the Bulwark shield does. Weight, power and health don't count, as they go with what it
gives. Three things bend the rule:

- No design costs as much as the plain one a size up. So the large cargo pods go by what a size up costs, 2.4 times
  as much for four times the room: the Silo pod holds 2.6 times what the Barge pod does, and costs 1.85 times as much.
- A set of thrusters goes by its push and its turning, half each, and turning counts for twice the plain one's at
  most: a dreadnought's turns six times as hard, as its hull needs that.
- Of two designs that come to the same factor, the one that gives more gets the next step.

`Fitting/FittingTest` checks that no design costs as much as one that gives more. It compares cloaks only when they
hide the same part. Every factor is a starting value, to tune.

## A game's designs

The module types, the slot rules and the default loadouts are the rules of the game, the same in every
one. The designs are part of the world: a new game copies `ModuleDesignDefs`, then adds designs and
changes them as it runs, and its save holds the ones it added or changed (the `fitting.designs` section,
[Saved games](savegame.md)).

```lua
FittingData.get().designs["shield-sm"]     -- a design of the running game, by its id
FittingData.starting().designs["shield-sm"] -- as every game starts with it; not to be changed
ModuleDesigns.put(design)                  -- adds one, or changes the one of its id: nil, or the problems
```

- Everything names a design by its **id**, for good. A design keeps its type and size: one of another
  size is another design.
- A design that is added goes to the end of the catalogue, so it is no slot's default while a starting
  one fits. None is ever taken out: one that nobody makes any more still flies in old ships.
- A module keeps the numbers it was built with when its game changes its design, its price factor too: it sells for a
  share of what it was worth when it was bought.
- A starting design that its game changes without giving it a price factor keeps the one it starts with, as do those
  of a save from before designs had one. For the full price it has to say `priceFactor = 1`.
- When another game begins, new or loaded, the designs are the starting ones again
  (`SaveGame.onBegin`), and a load then puts the save's own over them. A save from before they were saved
  keeps the starting ones.
- **Changing a starting design reaches every game, older saves too**, as a change of any definition does.
  Only a game that changed that design itself keeps its own. So ships of an older save fly like their class
  after a balance change, which is measured by the starting designs. A new starting design is in older saves
  when they load; one that is taken out is gone from them, and their modules of it with it.
- A **new stat** needs a migration of `fitting.designs`, to give the designs a save holds one. A saved design
  that doesn't check is reported, and the starting one of its id stays.

## Modules

`ShipModule.create(design)` builds a module from a design: a plain table that copies the design's
numbers, which from then on are its own (wear, damage, upgrades). `ShipModule.name` gives its name,
for example "Orrin Dynamics Aegis shield v1.0"; `ShipModule.condition` its health from 0 to 1.

## The rules

`FitRules` holds the rules, all driven by `SlotDefs`:

- **Fit.** A module fits a slot whose type takes its module type, and whose size is its own or
  larger. A weapon fits a mount whose type takes its family (laser, plasma or missile).
- **Slot types.** Each takes one kind of module: a shield slot a shield generator, a cargo slot a
  cargo pod. The **free** slot takes any that isn't the ship's own machinery (reactor, thrusters,
  engine), so every ship has room for one thing its kind wasn't built for. `production` and `service`
  are a station's own; no module type goes in them yet.
- **No doubling up.** A free slot refuses a shield generator or a plate on a hull that has a slot of its own for it,
  as a second one would double what the ship withstands. So on a warship it takes neither, on a bomber or a working
  ship with a shield slot it takes a plate, and on a fighter or the player's first ship, which have no slot for
  either, one of the two. The slot type names the module types this counts for (`unlessOwn`), `SlotLayout` marks the
  slots of a hull that has its own (`refuses`), and `FitRules.fits` goes by that, so the store, dragging, buying and
  the default loadouts do too.
- **Mount types.** A weapon mount's slot type comes from its role: missile mounts are `missile`,
  the rest `energy`. `ballistic` takes nothing yet.
- **Length step** (`sizeClass`; not a ship's [size tier](ship-generators.md#sizes)). 0 for a hull
  about 20 m long, one more for each doubling of its length:
  `max(0, round(log2(length / 20 m)))`. Its length is its bounding sphere's diameter. Fighters and
  drones (30–36 m) are at step 1, bombers and haulers (50 m) at 1, corvettes (100 m) at 2, frigates (180 m) at 3,
  destroyers (350 m) at 4, cruisers (750 m) at 5, battleships (2 km) at 7,
  dreadnoughts (4 km) at 8.
- **Internal slots.** The slots reserved on its kind of hull (a ship's reactor and maneuvering
  thrusters, a station's reactor), then the ones its **blueprint** has (`internal.byBlueprint`, by ship
  kind, or `Player`): one for each module of its default loadout, and a free one. A hull without a
  blueprint there (a station, a drone, a test's hull) has two for each step instead, and at least
  three in all, of its kind of hull's `further` types in turn. A slot may be empty.
- **Slot sizes.** A hull's engine and internal slots are `sm` at step 0 and 1, `m` at 2 and 3, `l`
  at 4 and 5, `xl` from 6.

## Slots on a hull

`SlotLayout` builds a hull's slots from what its generator made, and `ShipGenerator` and
`StationGenerator` add them to the entity as a `Slots` component (`ShipGenerator:slotsOf` gives a
design's, fitted, without a ship, as the Shipyard shows them):

- a **mount** slot for each weapon socket (`mount.<socket>`), at the socket's size, typed by its role
  (which it keeps, `role`, so a design's weapons can be named by it);
- for a ship, an **engine** slot for each nozzle its generator marked (`engine.<n>`), at the nozzle.
  A hull with no nozzles (legacy and organic hulls) gets one engine slot at the stern centre, so
  every ship can be given thrust. Stations have no engine slots;
- its **internal** slots (`internal.<n>`), the reserved ones first, spread along the hull from the
  stern forward.

Positions are in the hull mesh's space; ids are unique on a hull. The slots themselves are not saved:
they are rebuilt with their hull. The modules in them are ([below](#a-ships-modules-in-a-save)), by the
slot's id, so a new internal slot of a blueprint goes after the ones it has: one put between them would
shift the ids of the rest.

## Default loadouts

A ship is built with modules in its slots (`Loadouts.fit`, from `ShipGenerator`), by the loadout its
config names (`config.loadout`): a ship kind's name (`ShipKindDefs`) for the ships the spawner
builds, `Player` for the player's ship. Every slot of a type that takes one module type (the
reactor, maneuvering thruster and engine slots) gets the first design of that type at the slot's
size, or the largest smaller one, unless the loadout names another for the slot type; then the
loadout's internal modules go, in order, each into an empty slot of its own type, or the free slot when
there is none. Weapon mounts are left to the ship's weapons.

```lua
Frigate = {
    internal = { "shield-m", "capacitor-m", "dronebay-m", "sensor-m", "computer-m", "armor-m" },
    reactor = "reactor-m",       -- optional: a design for a slot type, in place of its default
},
```

`Loadouts.get()` stops the game when a loadout names a design no game starts with, a design for a slot
type that doesn't take it, or an internal module its blueprint has no slot for.

## What a ship gets from its modules

`StatFold.of(slots)` adds the modules up, each by its health: at half its health a module gives half of
what it is built for, a broken one nothing, nor one that is off or has no power. One short of power gives
less of what its power does ([Power](power.md#how-it-reaches-the-ship)). It changes nothing itself.

| Modules | Give | By |
|---|---|---|
| engines | forward thrust and top speed, with the travel drive too, and boost | averaged over the engine slots |
| maneuvering thrusters | reverse, sideways and vertical thrust; pitch, yaw and roll | their one slot |
| shield generators | the shield and its recharge | sum |
| armor plating | the [armor](#armor) | sum |
| capacitors | the one pool that the ship's weapons and its [boost](power.md#boost) draw on, and its recharge | sum |
| heat sinks | [cooling](power.md#heat-sinks), off the heat the modules give off, and a faster recharge of that pool | sum; the recharge as a share of the capacitors' |
| cargo pods | room in the hold, on top of the hull's own | sum |
| sensor arrays | the sensor's dials | the most sensitive |
| computers | the time to scan a contact | the fastest |
| drone bays | the drones it carries | sum, with the first one's drones and timing |
| mining lasers | how many fire, and the model | count, the first one's model |
| comms relays | [how far the ship reaches](#what-a-comms-relay-reaches) by radio | the farthest, never less than the hull's transmitter |
| repair modules | the health they [restore in flight](#repair-modules) | sum |

Engines average so that a design's number of nozzles doesn't change how its kind flies. A cloak gives the ship no
number: it [hides it](#cloaks) while it runs. The reactor feeds them all ([Power](power.md)).

**The hold.** A ship kind's `capacity` (`ShipKindDefs`) is the size of its hold as built. The hull of a
light ship or a warship has room of its own beside its pods: a hauler's two hold 300 of its 600, a
dreadnought's 750 of its 1,000. A big working ship's hull has none, so its pods add up to its `capacity` and
a broken one takes its part of the hold with it: change one of the two and the other has to follow. There
are five pods of size `l` to do it with, the Barge, Deep, Lattice, Stack and Silo pod (2,400, 3,000, 4,800,
5,000 and 6,250). A loadout that needs another size gets a new design: a pod that changes would also change
the hold of every ship of an older save that has it. What a hold takes is up to the kind as well, whatever
pods are in it: anything, or the item groups and items its `accepts` names (a tanker's gases and liquid
water).

`ShipFit` puts the result on the ship. **With its default loadout of the starting designs, a ship is
exactly its class**: it flies by its class's flight profile (`FlightProfileDefs`), and those designs give
the numbers the profiles have. From there `FittedFlight` moves each number by what its modules give now
against what that loadout gives (`Loadouts.classStats`), so a ship built after its game improved an engine
is faster than its class. A bare hull still does something (`BareHullDefs`): a tenth of its thrust, a fifth of its
turning, and what can be seen by eye. `ShipFit.lacksToFly` says whether a ship limps like that for want of a
reactor or an engine, and at what share of its speed.

```lua
ShipFit.fit(ship, "internal.3", module)          -- false and why when it doesn't fit
ShipFit.unfit(ship, "internal.3")                -- the module that was in it
ShipFit.setHealth(ship, "engine.1", 0)           -- to a health of its own
ShipFit.repairModules(ship, 0.2)                 -- a fifth of its whole health back for each module
ShipFit.repairModules(ship, 0.2, 0.8)            -- the same, but none past 80%
ShipFit.mendModules(ship, 100)                   -- 100 points of health, to one module after the other
ShipFit.switch(ship, "internal.3", false)        -- off, or on again
ShipFit.swapLasers(ship, "MkII")                 -- a new mining laser in every mining slot
```

`swapLasers` takes any model of `LaserDesigns`, so also a laser the player found. That one has no design of its own
in the catalogue: it is built as the first mining laser there, with its own maker, name, year and model.

`ShipFit.try(ship, id, module)` works out what such a change would come to, power included, on a copy of the
ship's slots: the ship stays as it is.

Each of them folds the ship again, `mendModules` once it is [worth it](#repair-modules), as does a change of the
power its modules get, so nothing is worked out per frame. Only what changed since the last fold is written, so
a number set by hand (a test's shield) stays until its own modules change. A shield or a capacitor that changes
keeps its charge, up to what it holds now, and armor what is left of it ([Armor](#armor)); a new ship's are full. An
autopilot already under way starts its order over when a flight limit has moved by more than 2% and stays there, or
rises by much ([navigation](nav/navigation.md)).

A ship built without a loadout (a drone, a test's hull) isn't folded: it keeps its class's profile, and
takes no modules.

### What a comms relay reaches

Every hull has a transmitter that reaches 10 km (`BareHullDefs.comms`). A comms relay reaches farther, by its
`range` and its health, while it runs; the farthest one counts. `CommsReach.of(ship)` says how far, in metres, and
two things go by it:

- **Help.** An unarmed ship under fire calls the patrols of its faction within its own reach
  ([factions](factions.md)). Only the caller's reach counts: a patrol hears farther than it speaks.
- **Shared contacts.** The player's own ships tell them what they hear while each reaches the other, so the
  weaker of the two radios counts (`CommsReach.between`; [Sensors](sensors.md#what-your-other-ships-hear)).

A relay works at full power for as long as it is in use for either (`CommsReach.use`), and idles else. So a ship
that calls or shares is heard by it ([Power](power.md)).

Haulers and miners are built with the small relay, in their free slot. Measured over a few hours of the default
game's trade, 6% of the freighters under way, 4% of the haulers and 3% of the miners have a free patrol of their
own within 40 km, and hardly any more have one farther out: patrols stay near their stations. From the 30 km
of the small relay nearly all of those can be called, from 10 km fewer than half of them.

## Armor

A plate gives a ship armor: what gets past the shield takes that before the hull
([What a hit does](weapons.md#what-a-hit-does)). As only what the hull loses wears modules, a warship's are safe
until its plates are gone. Armor never comes back by itself, only by repair: in a dock ([Repairs](docking.md#repairs)),
or in flight by a [repair module](#repair-modules), which destroyers and larger warships are built with.

A warship's default plates are a quarter of what it takes past its shield, its hull (`hullHealth`,
`ShipKindDefs`) the rest. So without them it is lighter and quicker to turn, and lost a quarter sooner. Each
kind has a plate for its weight. Fighters, bombers and working ships have none, but their free slot takes one
([No doubling up](#the-rules)):

| Warship | Plate | Armor | Hull |
|---|---|---|---|
| Corvette | `armor-m-light` | 750 | 2,250 |
| Frigate | `armor-m` | 2,500 | 7,500 |
| Destroyer | `armor-l-light` | 5,500 | 16,500 |
| Cruiser | `armor-l-mid` | 9,500 | 28,500 |
| Battleship | `armor-l` | 15,000 | 45,000 |
| Dreadnought | 2 of `armor-xl-light` | 37,500 | 112,500 |

`Fitting/StatFoldTest` checks the quarter, so a change of one of the two numbers asks for one of the other.

**A plate's health and the armor are two things.** The plate is a module: its health says how much armor it can hold,
and is worn by hits on the hull and mended as any module's. The armor is what is left of that (`DefenseComponent`),
taken by hits and restored by repair:

- A plate at half its health holds half its armor. What the ship had above that is lost.
- Mended, it has the room again, but not the armor: that is repaired apart, by a dock or a repair module. A crew that
  patches modules restores none.
- The armor left is spread evenly over a ship's plates. One taken out takes its part along, and a new one is whole
  and adds its own, so no change of plates mends another.
- A plate sells for what is left of its armor too ([Refitting](player.md#refitting)).

What is measured as a share of a ship's strength (a hit on its [travel drive](flight.md#hits-on-the-drive), the price
and the time of a repair) counts its hull and the plates its kind is built with (`ShipFit.strengthOf`), whatever
plates it has now.

What a captain goes by is what is left of the hull and the armor together, with the plates the ship has now
(`ShipFit.leftOf`): when to [break off](battle-ai.md#breaking-off), and when to
[give up](surrender.md#who-gives-up).

## Cloaks

A cloak hides one part of what sensors hear of a ship ([its spectrum](sensors.md)), and the design that is fitted
fixes which part. What it doesn't cover still shows.

| Hides | `center` | Designs | Good for |
|---|---|---|---|
| Reflected light | 14.6 | Veil (`sm`), Shroud and Gauze (`m`) | a big hull near a star: it is heard farthest by the light it reflects. A small one is not, but it can't be identified by sight any more |
| Hull glow | 12.95 | Ash (`sm`), Cinder (`m`) | a fighter that flies hard: its glow is then what is heard farthest |
| Power hum | 9 | Hush (`sm`), Muffle (`m`) | a frigate, or a bigger ship far from any star; a scan and a pulse are here too, and their echo is a tenth |

- **`center`** is the middle of what it hides, a power of ten on the frequency axis, and **`band`** how much of the
  axis that takes, 0 to 1. `CloakMask` silences that stretch in the ship's signature (`FittedSignature`), whatever
  gives it off. A damaged cloak, or one that is short of power, hides a narrower stretch. Several cloaks hide a
  stretch each. The card on the Loadout screen names the part (`CloakDefs.parts`) and says where it is.
- **It runs on the capacitor**, the one pool of charge that the ship's weapons and its [boost](power.md#boost) use
  too. **`lasts`** is how many seconds a full one keeps it going, on every hull; two cloaks at once take twice as
  much. The pool doesn't recharge meanwhile. From the reactor a cloak draws the same whether it runs or not
  (`power.idle` and `power.full` are equal), so no ship is heard from farther off because it cloaks.
- **It stops** when the pool is empty, when one of the ship's guns fires, and when no cloak or no capacitor works any
  more. It stays off until the pilot switches it on again. A mining laser doesn't end it, nor do the radio, the
  transponder or docking, which all work as they always do.
- **It can't start again for `pauseS` seconds** (12) after it stopped, whatever stopped it, the pilot's key too. The
  pool is full again in a few seconds, so without the pause a ship that doesn't fire could stay hidden nearly all the
  time. Pressed meanwhile, the key says how many seconds are left.

```lua
CloakSystem:toggle(ship)            -- on, or off; returns why it can't (`CloakRefusal`): "resting", say
CloakSystem:of(ship.id)             -- the running cloak, or nil
CloakSystem:secondsLeft(ship)       -- on what the pool holds now
CloakSystem:pauseLeft(ship)         -- seconds until it can start again after it stopped
```

**On the HUD**, a running cloak shows on the capacitor: its segments turn into double violet lines, and a crossed-out
eye with the seconds left stands over the percentage. On the radar, a filled violet ring is how close AI ships still
find the ship (`foundWithin`).

Which cloaks run isn't saved, nor their pause: after a load they are off, and can start. Today only the player has
one to switch.

**AI ships** don't use their sensors to pick a target, so a rule stands in for them, in one place
(`CloakedTargets`): a hunter finds a cloaked ship only from within a share (`findShare`, a fifth) of how far off a
frigate would still hear it, but always from within `leastM`. So a cloak that hides what is loudest helps most, and
one that hides something else helps little. One that can't find the ship any more holds on to it for `holdS` seconds,
and so does everyone after the cloak is switched on. Who asks it:

| Who | What happens |
|---|---|
| Captains (`CombatAgentSystem`), also those ordered to attack that one ship | they drop it and go back to their patrol; they take it up again when they find it |
| Every gun that aims by itself, of ships, stations and drones | it is no target |
| Drones (`DroneSystem`) | their carrier no longer sends them at it |
| Guided missiles in flight (`ProjectileSystem`) | they stop steering for good and fly straight on; they still strike what is in their way |

The figures that aren't a design's are in `CloakDefs`. `Fitting/CloakTest` checks all of this, and logs how far off
each kind of ship is heard with each design.

## Wear and repair

What reaches a ship's hull, past its shield and its armor ([What a hit does](weapons.md#what-a-hit-does)),
wears one of its modules as well (`ModuleDamage.strike`):

- the working module **nearest to where it strikes**. The places are those of the slots, so a hit at the
  stern wears an engine or what lies next to it;
- a **random** one, the larger the likelier, for what strikes nowhere in particular: a star's heat, and the
  fights of virtual ships.

A hit that costs the hull a tenth of its strength costs the ship a twentieth of its modules (`share`, 0.5), all of
it taken from that one: on a ship of twelve modules, 60% of its health. It is counted in shares of a module's own
health. So a few hits at the same place break it, a small one is no easier to break than the huge engines beside
it, and a ship is destroyed about when half its modules are. A module's `health` says how much there is to mend,
not how soon it breaks. A broken one is passed by: the next hit there wears the one beside it. What is left of the
hit that breaks one is lost. The numbers are in `ModuleDamageDefs`.

A worn module gives [less by its health](#what-a-ship-gets-from-its-modules). At 0 it is **offline**: it gives
nothing and draws no power, but still weighs what it did. The ship is folded a moment after a hit (`foldS`), so
a beam held on it doesn't fold it every step, and at the next step when a module breaks
(`ModuleHealthSystem`).

Modules are mended in three ways, broken ones too. The first two mend them all at once by a share of their health
(`ShipFit.repairModules(ship, share, most)`, as the debug menu's repair does), which leaves the hull and the armor
alone, and returns the health the modules got back and what they have when whole, so that a price can be put on it:

- **A dock** makes modules whole. Ships that lie docked get theirs mended 1% each second, for nothing (`mendPerS`).
- **A crew** patches them along with the hull, 3% each second and up to 80%, while its ship keeps out of a fight it
  broke off, or rests at a raider's camp (`CombatTacticsSystem:patch`). The ship goes back in once its hull is well
  enough, so its modules may have less than 80% by then. A ship that never breaks off patches nothing.
- A **[repair module](#repair-modules)** mends one after the other, slowly, at any time in flight.

On a ship that has both, the crew and the repair module add up. While the crew patches, it does nearly all of the
work: it gives every module 3% a second, the repair module far less in all, and to one at a time. What only the repair
module does is mend past 80%, mend while the ship fights, and mend armor.

Where a ship goes, its modules' health goes with it: into a save (below), through a gate with its convoy
(`ShipFit.wearOf` and `setWear`), and to its wreck when it is destroyed (`WreckComponent:getModules`: each
slot's module as a save has it). What a station pays for a module that is taken out goes by its health
([Refitting](player.md#refitting)), as does what a shipyard pays for the modules of a used ship, and a laser the
player found stays as worn as it comes out ([Mining](player.md#mining)).

Only the modules of a ship built with a loadout wear: hits on a drone or a station wear none.

### Repair modules

A repair module mends its ship's modules and armor in flight, up to whole, in a fight too. It restores its design's
`rate` in points of health a second, whatever it mends: one point is as much armor. So all the
armor of a destroyer takes it 11 minutes, a battleship's half an hour. All it costs is
[power](power.md#what-a-module-draws), so it mends slower on a ship that is short of it. The hull it can't mend: that
takes a dock ([Repairs](docking.md#repairs)). `RepairSystem` runs them, `ModuleDamageDefs.repair` has the numbers.

**The order** (`MendingOrder`):

1. Its own ship's modules, each to half its health (`firstTo`), so that a ship soon has something of everything.
2. The same modules until each is whole.
3. Its ship's armor. In a fight the next hit takes it again, and a working module is worth more.
4. The other ships of the same owner, in the same way, the most worn first (by their modules and armor together). They
   have to be within `rangeM`, 5 km from hull to hull: escorts and the nearest places of a formation are in reach.

In steps 1 and 2 the modules go by their type (`order`): the repair module itself, as it mends as fast as it is
whole; then the reactor, the shield generator, the engines and the thrusters, which keep the ship alive and
flying; then the capacitor, the sensor array and the computer; then the rest. Of one type, the most worn goes first.

- At half its health a repair module mends half as fast. A broken one, or one that is off, mends nothing, so not
  itself either: that takes another one, aboard or on a ship close by, or a dock.
- Several on a ship add up. Ships that reach the same one mend it together.
- While it mends, its ship hums louder and glows more, so it can be heard from farther off, under a
  [cloak](#cloaks) too. From the capacitor, which a cloak runs on, it takes nothing.
- Ships that lie docked neither mend nor are mended this way: the dock does that. Nor do drones and stations, which
  have no loadout.
- A [virtual ship](presence.md)'s work on, and reach other ships there.

Each ship that has one has its turn every `everyS`, spread over the steps (`Stagger`): it mends what its modules
earned since the last one and looks whether there is more to do. Ships without a repair module cost nothing.

A mended ship isn't folded each turn, as a turn gives a module little. What the ship has follows once its modules got
back 5% of a module's health together (`foldShare`), whoever mended it, and at once when a broken module works again or
one is mended to its half or its whole. So it is never more than that behind, and has it all once a module is done.

## A ship's modules in a save

A save holds what is in each of a ship's slots (`SavedFit`, the `Slots` component's schema in
`Modules/Fitting/Save.lua`): the module's design by its id, its health, and what it no longer shares with
its design (`ShipModule.record`), and whether it is switched off, or that the slot is empty. A load builds the ship with its default
loadout, puts these in its slots and folds it, before the components that hold what the modules gave (its
shield, its armor, its hold, its mining lasers) are loaded.

- A module **whose design is gone, or that its slot doesn't take any more**, is reported, and the slot
  keeps what the default loadout puts there. So does a slot the save doesn't know. The shield, the hold
  and the lasers then move by the difference, as with any change of a module.
- A **second shield or plate** in a free slot that now leaves it to the ship's own slot stays, and works
  (`FitRules.accepts`): the player has paid for it. It can be sold, but no other goes in its place.
- A module follows its design where it shares its numbers. When a later build changes a starting design, or
  a migration one the save holds, the ships of it change with it: they fly as their class does there, and
  their shield, their armor and their hold move by what their modules give more or less.
- The armor keeps the share that was left of it, when the plates hold more or less than they did. In a **save from
  before plates gave armor**, each warship gets the plate its kind has now in place of the one it had, as worn, and
  its armor whole; its hull gets the strength of its kind (`Modules/Spawning/Save.lua`), as damaged as it was. One
  whose plate was taken out has no armor.
- A **save from before modules were saved** has ships with their default loadouts, and the mining laser
  they had.
- Each module's **serial number** is saved with it, and the last one given out with the game
  (`fitting.serials`), so a module made after a load gets a number of its own. In a save without them, modules
  are numbered as they load.
- Drones and other hulls without a loadout have nothing to save, and a station's modules are the same each time
  it is built.

## A station's modules

Every station and asteroid base is built with the `Station` loadout (`StationFit`, from `StationGenerator` and
`AsteroidBaseConstruct`): the reactor its size has, and a shield generator, a sensor array, a computer and a
comms relay in its free slots, as far as they fit. The last three always work, the shield generator while the
shield recharges. They have a power budget of their own (`SlotsComponent:getPower`), and say what a sensor hears
of the station. Nothing else goes by them: its shield's strength and its guns are its spawner's, and what it
produces is its production's. Its modules' serial numbers go by its hull's seed, so it sounds the same each time
it is built.

## Mass

A ship weighs its hull, its modules and its cargo (an item's mass is in kilograms). A class's `mass` is a
ship as built with an empty hold, so its hull is what is left after its modules, and has to stay well
above zero: its modules weigh at most four fifths of its class's mass. Every nozzle has an engine of its own,
so that counts for the design with the most of them: the most the kind's rules draw
([ship bodies](ship-bodies.md)), and the pods some families add. Broken modules weigh what whole ones do.
That holds for ships as built. One refitted with heavier modules weighs more, and nothing stops it but how it then
flies: with the heaviest module in every slot a battleship weighs about 1.7 times what it did.

The drag is a force of the hull's shape: more mass doesn't raise it. So a heavier ship speeds up, slows
down and turns more slowly and slides further, but reaches the same top speed. The travel drive's response
is its own, so a load barely changes how long a trip takes.

`ShipLoadSystem` gives a ship its new mass at the next simulation step after its hold has changed
(`InventoryComponent:touch`); changes under a thousandth of its mass wait until they add up.

## Seeing it

- Docked, the **Loadout** screen shows the player's ship from above as a hologram, with a pin on
  each weapon mount and engine, and lists every slot by section (hardpoints, engines, systems) with
  its module's size pips and health; the tiles under it show the ship's power and mass, and the card
  the selected module's numbers and what its kind does ([Docked screens](docked-screens.md)). Its store
  sells the modules to refit that ship, or another of the player's docked at the same station
  ([Refitting](player.md#refitting)).
- `Fitting/FittingTest` checks the data and its texts, broken data, that every type has its sizes and a choice
  from `m` up, that a larger plain design gives no less than a smaller one, that designs cost by what they
  give, the designs of two games one after the other, the rules, the loadouts, and the slots and modules of
  every style's ship kinds, a drone, a station and a legacy hull.
- `Fitting/StatFoldTest` checks that every style's ship kinds fold to their flight profiles, that the pods of
  the big ones make up their holds at every size they are built at, that a warship's plates are a quarter of
  what it takes past its shield, and what damage, a module taken out, a plate worn, mended and replaced, a heat sink,
  cargo and a found mining laser do to a ship.
- `Save/FittingSaveTest` checks that ships keep changed, damaged and missing modules through a save, what
  modules that can't come back fall back to, switched off ones, what modules cost, the armor left, older saves, and
  two games one after the other. `Save/SaveFixturesTest` checks the hulls and the armor of the warships in the saves
  kept from older builds.
- `Fitting/ModuleSpectraTest` checks what modules give off, and that they are numbered
  ([Sensors](sensors.md#ships-and-stations)).
- `Fitting/PowerBudgetTest` checks how ships share their reactor's output ([Power](power.md)).
- `Fitting/ModuleDamageTest` hits a ship from all sides, with a shot and with a beam, the larger warships all
  over, and a miner at a mining laser the player found, and checks which module
  wears and by how much, what half a module and a broken one still give, that a mended drone bay builds its lost
  drones again, that a crew patches modules to 80% and a dock makes them whole, and that the wear goes through a
  convoy's jump, to a wreck and through a save.
- `Fitting/CommsRelayTest` checks who comes when a ship with a working, a broken or no relay calls for help, and
  when the player sees what another ship of theirs hears.
- `Fitting/RepairModuleTest` checks what a destroyer's repair module mends and in which order, on its own ship and on
  others beside it, how much armor it gives back when a plate is worn, broken, swapped or taken out, and what it does worn, broken, off, docked and short of power. It logs how long each loadout with
  one takes to mend all its modules, and what a turn costs.
- `Fitting/RefitTest` checks refitting a docked ship from the station's store, a shot-up plate and a battleship with
  the largest modules among them.
- `Testbeds/WarshipDuels` fights warships of neighbouring classes and logs what each has left of its hull, armor and
  shield, and how long the fights take.
- `Player/PlayerLoadoutTest` checks the player's ship and a spawned ship carry their loadouts in a
  running game.
- `LTHEORY_GALLERY_SLOTS=1 Testbeds/ShipGenerators` marks each hull's slots and gives each row's
  length step, length and slot counts: mounts as squares, engines as triangles (hollow without a
  nozzle), internal slots as diamonds (the reactor's red, the thrusters' green). With
  `LTHEORY_GALLERY_STYLES=1`, each ship kind shows at its size in the game.
