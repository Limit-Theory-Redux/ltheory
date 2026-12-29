# Power

A ship's reactor feeds its modules ([Ship modules and slots](fitting.md)). What they draw goes with the
work they do; when they ask for more than the reactor gives, the least important ones get less first.
Players and other pilots fly by the same rules, and nobody on board chooses the order: it is the hull
design's.

As long as the load stays under the output, a ship does everything it can do without a budget.

## What a module draws

Every module has its power idle and at full work (`power = { idle, full }`, in MW). A module at work draws
its idle power plus a share of what is between the two, by how hard it works, from 0 to 1. The systems that
run the modules say how hard (`ShipPower.report`), each time they run:

| Modules | Work | Told by |
|---|---|---|
| engines | the forward throttle; all they can under the travel drive; [boost](#boost) on top | `ShipFlightSystem` |
| maneuvering thrusters | the hardest of astern, sideways, up or down, turning, and easing a turn out | `ShipFlightSystem` |
| shield generators | 1 while the shield recharges | `ShieldSystem` |
| capacitors | 1 while the pool has charge to regain and boost doesn't draw on it | `WeaponCombatSystem` |
| sensor arrays | 1 while they scan, and for a moment after a pulse | `SensorSystem` |
| computers | 1 while a scan is on | `SensorSystem` |
| drone bays | 1 while they build a lost drone; a bay of builders asks for nothing past its idle power | `DroneSystem` |
| mining lasers | 1 while they fire or refill | `MiningSystem` |
| comms relays | 1 while the ship calls for help, or shares contacts with the player's other ships | `SelfDefenceSystem`, `FleetContacts` |
| repair modules | 1 while they have something to mend, on their ship or one close by | `RepairSystem` |
| cloaks | 1 while they run; they draw no more for it, as the capacitor pays ([Cloaks](fitting.md#cloaks)) | `CloakSystem` |

The last level told holds until the next one. Armor, heat sinks and cargo pods draw no power.

**Engines draw as they push.** An engine's thrust is what the ship gets with one in every engine slot, so
that a design's number of nozzles doesn't change how its kind flies; its power is meant the same way, and
each of a hull's engines draws its part of it.

## Boost

Boost feeds on the ship's capacitor first, the one pool of charge that its weapons and its
[cloaks](fitting.md#cloaks) use too, and on its reactor once that is empty (`BoostCharge`, called by
`ShipFlightSystem:update(dt)`). So boost doesn't run out, but a ship that boosts away has less left to shoot with,
and nothing once its pool is empty, until it lets go.

- **What it takes from the pool** is a share of the full pool a second, so it lasts as long on every hull: `poolS`
  seconds at full throttle with nothing fired, for engines that add their own thrust once more (a boost of 1). It
  goes with the throttle and with how much thrust boost adds: a boost of 1.8 runs the pool dry 1.8 times as fast.
- **The reactor has no part in it** as long as the pool feeds the boost: it is no load, and no shortage cuts it.
- **Once the pool is empty** the reactor takes over in the same step, so the ship doesn't slow.
- **The pool doesn't recharge while the ship boosts**, whatever feeds that, and its capacitors draw their idle
  power. It does once boost is let go, or cut out by a shortage.
- **On the reactor** boost draws as many times an engine's working power as it adds thrust, on top: a boost of 1
  draws as much again. It comes late in the order of [the budget](#the-budget), so a reactor that has more
  important work than it can feed cuts it out, and the plume, the sound and the speed effects with it. It goes on
  once `restartAt` of the pool is back, or the shortage is over; or at once, on what the pool has, when boost is
  let go and pressed again.
- **The engines work as hard** whatever feeds them, so the ship is as hot and as loud, as `useOf` and `getUse` say.

The numbers are `PowerDefs.boost`. It costs any ship the same that asks for boost in its `ControlInput`: the
player's, and AI ships in a fight, which keep a reserve for their guns ([Battle AI](battle-ai.md#boost)). `WeaponCapacitorComponent:getChargeShare()` says how full the pool is.

A ship without a pool boosts on its reactor from the start: one that carries no weapons, or whose capacitor is
broken, off or taken out.

## Heat

A module gives off heat as it works: its `heat` at full power, and less in step with the power it works on. So
a module that idles, that is short of power or that is damaged gives off less, one that is off none, and
boost makes the engines hotter than full throttle does. A reactor stands for the whole power supply: it gives off
its heat by what the modules work on, as a share of its output, so a boost that the capacitor feeds makes a ship
as hot as one that the reactor does. A station's production gives it off by what its lines draw
(`ProductionModuleDefs`).

```lua
ShipHeat.of(slots)            -- what the modules in a hull's slots give off now, less what its heat sinks carry off
```

Nothing on board stores heat or goes by it: a ship can't overheat, and flies and fights the same however
hot it runs. What it does is show: sensors hear a hull that gives off much heat
[glow](sensors.md#how-a-hull-glows).

### Heat sinks

A heat sink draws no power and works by its health: at half of it, it does half, and a broken one nothing. It does
two things:

- **It carries off heat**: its `cooling` comes off what the modules give off together, down to nothing. So a ship
  with a sink of its size doesn't glow at rest and glows about half as much flying flat out; one that boosts or
  fights gives off more than the sink carries off. It takes nothing off the hum of the modules or the light the hull
  reflects, so it silences no ship: [how far off a ship is heard](sensors.md#how-a-hull-glows) changes for a small
  hull, which is heard by its glow, and not for a bigger one, which is heard by its hum.
- **It speeds up the recharge** of the ship's capacitors, by a share of it (`rechargeGain`). So it does nothing for
  a ship without a capacitor, or whose capacitor is broken, off or short of power.

| Size | Cooling | Recharge | The other design's |
|---|---|---|---|
| `sm` | 8 | +4% | |
| `m` | 24 | +5% | 16, +8% |
| `l` | 96 | +7% | 64, +11% |
| `xl` | 384 | +10% | 256, +15% |

Two sinks add up. A destroyer, a cruiser and a battleship are built with one of size `m`, small for them, and a
dreadnought with two.

## The states

`ShipPower:stateOf(slot)` gives a module's state:

- **off**: the pilot switched it off. It draws nothing and gives nothing.
- **offline**: it is broken, or the reactor doesn't even cover its idle draw.
- **resetting**: it was off or offline and starts up, for `resetS`. It draws its idle power and gives nothing.
- **idle** and **working**.

A module that isn't running still weighs what it does. A shield generator or a capacitor that stops loses
the charge it held; a drone bay keeps its drones, and launches and builds none, nor do its builders build
at a site.

## The budget

`ShipPower:getOutput()` is what the ship's reactors give, each by its health: half a reactor feeds half.
`getAsked()` is what the modules ask for, `getLoad()` what they draw. Idle draws come first. When what is
left doesn't cover the work asked for, the groups of modules are fed in order:

1. core systems: computer, maneuvering thrusters
2. sensors: sensor array, comms relay
3. shields: shield generator, cloak
4. engines
5. utility: drone bay, mining laser, repair module
6. the afterburner: what boost draws when no capacitor feeds it
7. capacitor recharge

The first groups get all they ask for, the one the power runs out at gets a part, and those after it
nothing. So the weapons recharge slower first; then boost cuts out, whole; then lost drones are built, damage is
mended and mining lasers refill slower; then the engines weaken, and with them the top speed; and then the shield
recharges slower. A reactor too weak for the idle draws leaves modules offline, from the last group on.

`PowerDefs` has the groups, the order and the timing, and `PowerOrders` checks them when the first ship is
built. A hull design with an order of its own has it in `orderByBlueprint`, by its blueprint (a ship kind,
or `Player`):

```lua
orderByBlueprint = {
    Hauler = { "core", "sensors", "engines", "shields", "utility", "afterburner", "capacitors" },
},
```

Haulers and miners have that one. They run from a fight, and their small reactor doesn't feed the engines, a
recharging shield and a scan at once: they keep their speed, and the shield recharges slower.

A shortage takes at once. It ends once the group could have had more for `recoverS`, and gives it what it
could have had all that time; and shares come in steps (`step`). So a ship at the edge of its output
doesn't change how it flies from frame to frame, which would have its autopilot start its order over each
time ([navigation](nav/navigation.md)).

## How it reaches the ship

`ShipPower` belongs to a ship's slots (`SlotsComponent:getPower`), for a ship built with a loadout; a hull
without one (a drone, a test's hull) has no budget. A [station](fitting.md#a-stations-modules) has one, which no
system balances: it says what the station draws. `ShipPowerSystem` balances it before each
simulation step, for the ships that fly, and folds the ship again when what a module can do has changed
(`ShipFit.refresh`). `StatFold` counts a module that doesn't run as giving nothing, and of a module short
of power only what its power does: a shield's recharge but not what it holds, a capacitor's recharge, an
engine's thrust, thrusters' thrust and turning, a sensor's active power, a scan's speed, a repair module's rate.

Balancing a ship whose modules ask for what they did costs next to nothing, and folding only happens on a
change. A ship that leaves the scene ([Presence](presence.md)) is left as it flies on, its engines at full
work and the rest idle, and no system balances it each step any more. The one that flies it as data tells its
power what it does when that changes ([virtual ships](presence.md#virtual-ships-now-dormant-constructs)), so it
still draws what it would where it is.

```lua
local power = ShipPower.of(ship)                 -- nil for a hull without a loadout
power:getLoad(), power:getOutput()               -- MW
power:stateOf("engine.1"), power:levelOf("engine.1"), power:drawOf("engine.1")
power:getUse(), power:useOf("engine.1")          -- the same, with the boost that the capacitor feeds
power:groupsNow()                                -- each group: asked, drawn, supply
ShipFit.switch(ship, "internal.3", false)        -- off; true for on. False and why for a module without power
```

What the pilot switched off is saved with the module ([Ship modules and slots](fitting.md)); resets and
shortages aren't. A module fitted in a slot is on, whatever the one before it was.

## Seeing it

- What a hull's modules work on is what others hear of it ([Sensors](sensors.md#ships-and-stations)).
- `Testbeds/Battle` shows the followed ship's power (`PowerPanel`): its load against its output, each group
  with what it asks for and gets, and each module's state and draw. Up and Down pick a module, P switches
  it. Its log says how loaded each kind of ship is, and how often it is short.
- Docked, the ship's overview shows its output against what all of its modules draw at full work.
- `Fitting/PowerBudgetTest` checks the budget on every style's ship kinds, and logs what each default
  loadout draws.
- `Fitting/ShipHeatTest` checks the heat modules give off and what a heat sink takes off it, and logs how hot each
  default loadout runs. `Fitting/StatFoldTest` checks what a sink adds to the recharge.
- The HUD's capacitor gauge shows the pool, and comes up while a ship boosts ([HUD elements](hud-elements.md)).
- `Constructs/BoostChargeTest` checks what boost takes from the pool and how the reactor takes over, and logs how
  long each ship kind boosts on a full one.
