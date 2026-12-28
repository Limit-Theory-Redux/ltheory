--[=[
BoostChargeTest: checks what a ship's boost feeds on, with armed ships that fly and fire as they do in the game,
without drawing.

- Full boost runs every kind's full pool dry in the same time, whatever its size; less throttle takes less, and
  engines that add more thrust take more. The pool doesn't recharge meanwhile, and does at its full rate once
  boost is let go.
- Once the pool is empty the reactor feeds the boost, without a gap: the ship never slows, and is as hot and as
  loud as before. The pool stays empty until boost is let go.
- Boost that the pool feeds is no load on the reactor, and a shortage doesn't cut it; the ship still gives off the
  heat of it and is louder for it. A boost that the reactor feeds goes out with a shortage, and its sound with it,
  until a part of the pool is back.
- Guns and boost draw on one pool: firing while it boosts, a ship runs dry sooner; one that ran it dry can't fire
  while it boosts on; one that fired it empty boosts on its reactor.
- Fired without a pause and without boost, no kind's guns come near to emptying the pool it is built with.
- A ship without a capacitor, or with a broken one, boosts on its reactor.
- The HUD's gauge has news while a ship boosts, without a shot.

It logs how long each ship kind boosts on a full pool, how long until it is full again, and what that costs its
guns: their shots with the trigger held, with and without the boost key.

Launch: ltr Constructs/BoostChargeTest
Logs "BoostChargeTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local CameraEntity = require("Modules.Cameras.Entities").Camera
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local SoundSystem = require("Modules.Audio.Systems.SoundSystem")
local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
local BoostCharge = require("Modules.Constructs.Managers.BoostCharge")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local Constructs = require("Modules.Constructs.Components")
local ShipFlightSystem = require("Modules.Constructs.Systems.ShipFlightSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local Fitting = require("Modules.Fitting")
local HullSignatures = require("Modules.Sensors.HullSignatures")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local Boost = require("Shared.Definitions.PowerDefs").boost
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
require("UI.HmGui.Components.Hud.Elements.AimElements")

---@class BoostChargeTest: Application
local BoostChargeTest = Subclass("BoostChargeTest", Application)

local ShipFit, ShipHeat, ShipPower = Fitting.ShipFit, Fitting.ShipHeat, Fitting.ShipPower
local SEED, STEP_S = 5791, 1 / 60
-- Seconds a time may be off by: a few steps, for a pool that runs dry within one.
local SLACK_S = 0.05
-- The longest a flight waits for something, in seconds.
local LIMIT_S = 40
-- How long the guns fire to count their shots, and how long they rest before, in seconds.
local FIRE_S, REST_S = 20, 3
-- How long a ship boosts on after its pool ran dry, in seconds.
local ON_S = 10

function BoostChargeTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

local function near(a, b, slack) return math.abs(a - b) <= (slack or 1e-6 * math.max(math.abs(b), 1)) end

-- Ships -----------------------------------------------------------------------------------------------------

---@class BoostTestShip
---@field entity Entity
---@field handle table
---@field input ControlInputComponent
---@field body RigidBody
---@field power ShipPower
---@field capacitor WeaponCapacitorComponent|nil Nil for a kind without weapons
---@field battery WeaponBattery|nil
---@field aim table What its guns aim at: straight ahead

---A ship of a kind as the game builds it, its weapons fired by hand.
---@param kindName string
---@param loadout string|nil Its modules, when not its kind's
---@return BoostTestShip
function BoostChargeTest:build(kindName, loadout)
    local kind = ShipKinds[kindName]
    local config = { generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName),
        hull = HullClasses:sizeOf(kindName), position = Position(0, 0, 0), loadout = loadout or kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"] }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    local ship = { aim = { depth = 1, leads = {}, strength = 0, cone = 0 } }
    if kind.armed then
        local construction = ArmedShipBuilder:build(ArmamentRecipes[kind.armament or "Fighter"](SEED, config),
            { constructManager = self.constructs, shipConfig = config })
        ship.handle, ship.capacitor = construction.shipHandle, construction.capacitor
        ship.battery = self.combat:addBattery(WeaponBattery(construction, { name = kindName, aiActive = false }))
    else
        ship.handle = self.constructs:createShip({ seed = SEED, shipType = Enums.ShipType.Fighter, config = config })
    end
    ship.entity, ship.body = ship.handle.root, ship.handle.rigidBody
    ship.input = ship.entity:get(Constructs.ControlInput) or ship.entity:add(Constructs.ControlInput())
    ship.power = ShipPower.of(ship.entity)
    return ship
end

---@param ship BoostTestShip
function BoostChargeTest:remove(ship)
    if ship.battery then self.combat:removeBattery(ship.battery) end
    self.constructs:destroy(ship.handle)
end

---One simulation step, in the game's order.
---@param ship BoostTestShip
function BoostChargeTest:step(ship)
    if ship.battery then
        ship.aim.origin, ship.aim.dir = ship.body:getPos(), ship.body:getRot():getForward()
        ship.battery:setManualAim(ship.aim)
    end
    self.powers:update(STEP_S)
    ShipFlightSystem:update(STEP_S)
    self.combat:preUpdate(STEP_S)
    self.world:update(STEP_S)
    self.combat:update(STEP_S)
    self.combat:postUpdate(STEP_S)
end

---Flies a ship until `done` says so.
---@param ship BoostTestShip
---@param work { throttle: number|nil, boost: number|nil, fire: boolean|nil } Full throttle by default
---@param done fun(seconds: number): boolean|nil Asked after every step
---@return number seconds How long that took; `math.huge` when it never came
function BoostChargeTest:fly(ship, work, done)
    ship.input:setThrustForward(work.throttle or 1)
    ship.input:setBoost(work.boost or 0)
    if ship.battery then ship.battery:setTriggerHeld(work.fire == true) end
    for i = 1, LIMIT_S / STEP_S do
        self:step(ship)
        if done(i * STEP_S) then return i * STEP_S end
    end
    return math.huge
end

---@param ship BoostTestShip
---@param work table As `fly`'s
---@param seconds number
function BoostChargeTest:flyFor(ship, work, seconds)
    self:fly(ship, work, function(t) return t >= seconds - STEP_S / 2 end)
end

---Fills a ship's pool to a share of its size.
---@param ship BoostTestShip
---@param share number 0 to 1
local function fill(ship, share)
    for _, bank in ipairs(ship.capacitor:getBanks()) do bank.charge = share * bank.maxCharge end
end

---The share of its pool a ship has.
---@param ship BoostTestShip
---@return number 0 to 1
local function charged(ship) return ship.capacitor:getChargeShare() end

---Whether a ship's boost ran on its reactor in its last step, and not on its pool.
---@param ship BoostTestShip
local function onReactor(ship)
    ---@diagnostic disable-next-line: invisible
    return ship.power.boost > 0
end

---Whether a ship got less boost than it asked for in its last step.
---@param ship BoostTestShip
local function falters(ship) return BoostCharge.shareOf(ship.entity) < 1 end

---@param ship BoostTestShip
---@return number
local function speedOf(ship) return ship.body:getVelocity():length() end

---How strong the boost of a ship sounds, were it the player's.
---@param ship BoostTestShip
---@return number 0 to 1
local function heard(ship)
    ---@diagnostic disable-next-line: invisible
    SoundSystem:readShip(ship.entity, ship.body)
    return SoundSystem.state.boost
end

---@param ship BoostTestShip
---@param moduleType string
---@return ShipModule[]
local function modulesOf(ship, moduleType)
    local slots, found = ship.entity:get(Fitting.Components.Slots), {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == moduleType then found[#found + 1] = module end
    end
    return found
end

-- What is checked -------------------------------------------------------------------------------------------

---Every kind's time on a full pool, logged; kinds without one go on for as long as their reactor feeds them.
function BoostChargeTest:checkKinds()
    local names = { "Player" }
    for name in pairs(ShipKinds) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local own = name == "Player"
        local kind = ShipKinds[own and "Fighter" or name]
        if HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or (own and "Fighter" or name)) then
            self:checkKind(name, self:build(own and "Fighter" or name, name))
        end
    end
end

---Boosts on after the pool ran dry, for `ON_S`.
---@param ship BoostTestShip
---@return number slowed The most it lost of its speed on the way
---@return number least The least share of its boost it got from its reactor
---@return number most The most its pool held, 0 to 1
function BoostChargeTest:boostOn(ship)
    local fastest, slowed, least, most = speedOf(ship), 0, 1, 0
    self:fly(ship, { boost = 1 }, function(t)
        local speed = speedOf(ship)
        fastest, slowed = math.max(fastest, speed), math.max(slowed, fastest - speed)
        least = math.min(least, onReactor(ship) and BoostCharge.shareOf(ship.entity) or 0)
        most = math.max(most, charged(ship))
        return t >= ON_S
    end)
    return slowed, least, most
end

---@param name string
---@param ship BoostTestShip
function BoostChargeTest:checkKind(name, ship)
    local gain = Constructs.FlightProfile.ProfileOf(ship.entity).boostGain
    if not ship.capacitor then
        local seconds = self:fly(ship, { boost = 1 }, function() return falters(ship) or not onReactor(ship) end)
        self:check(seconds == math.huge, "%s boosts on its reactor: for %.1f s", name, seconds)
        Log.Info("BoostChargeTest: KIND %-13s no pool, boosts on its reactor", name)
        self:remove(ship)
        return
    end
    local _, size = ship.capacitor:getPool()
    local lasts = self:fly(ship, { boost = 1 }, function() return onReactor(ship) end)
    self:check(near(lasts, Boost.poolS / gain, SLACK_S), "%s boosts %.1f s on a full pool: %.2f", name,
        Boost.poolS / gain, lasts)
    local slowed, least, most = self:boostOn(ship)
    self:check(slowed < 0.01 and least == 1 and most == 0, "%s boosts on: %.3f slower, %.2f of its boost, %.3f in its "
        .. "pool", name, slowed, least, most)
    local full = self:fly(ship, {}, function() return charged(ship) >= 1 end)
    self:check(full < math.huge, "%s gets its pool back", name)
    Log.Info("BoostChargeTest: KIND %-13s pool %5.1f, boosts %.1f s on it, full again after %.1f s", name, size, lasts,
        full)
    self:checkGuns(name, ship)
    self:remove(ship)
end

---What boost costs a ship's guns.
---@param name string
---@param ship BoostTestShip
function BoostChargeTest:checkGuns(name, ship)
    self:rest(ship)
    local alone, lowest = self:shotsIn(ship, 0, FIRE_S)
    self:rest(ship)
    local boosting = self:shotsIn(ship, 1, FIRE_S)
    self:rest(ship)
    local lasts = self:fly(ship, { boost = 1, fire = true }, function() return onReactor(ship) end)
    self:check(alone > 0 and boosting <= alone, "%s has no more shots for boosting: %d, %d without", name, boosting,
        alone)
    self:check(lowest > 0.5, "%s fires on without running dry: down to %.2f of its pool", name, lowest)
    Log.Info("BoostChargeTest: GUNS %-13s %4d shots in %d s, down to %.2f of the pool; %4d with boost held, on "
        .. "the pool for %.1f s", name, alone, FIRE_S, lowest, boosting, lasts)
end

function BoostChargeTest:checkDrain()
    local ship = self:build("Fighter")
    self:flyFor(ship, { boost = 1 }, 2)
    self:check(near(charged(ship), 1 - 2 / Boost.poolS, 1e-3), "two seconds of boost take a quarter: %.3f left",
        charged(ship))
    self:flyFor(ship, { boost = 1, throttle = -1 }, 1)
    self:check(near(charged(ship), 1 - 3 / Boost.poolS, 1e-3), "astern as much: %.3f left", charged(ship))
    self:flyFor(ship, { boost = 1, throttle = 0.5 }, 1)
    self:check(near(charged(ship), 1 - 3.5 / Boost.poolS, 1e-3), "at half throttle half: %.3f left", charged(ship))
    self:flyFor(ship, { boost = 0.5 }, 1)
    self:check(near(charged(ship), 1 - 4 / Boost.poolS, 1e-3), "and at half boost: %.3f left", charged(ship))
    -- Let go, it regains charge at the rate it always does.
    local charge = ship.capacitor:getPool()
    self:flyFor(ship, {}, 0.5)
    local rate = ship.capacitor:getBanks()[1].chargeRate
    self:check(near(ship.capacitor:getPool() - charge, 0.5 * rate, 1e-3 * rate), "let go, it recharges: %.2f in 0.5 s",
        ship.capacitor:getPool() - charge)
    -- Boost asked for with the engines at rest moves nothing and takes nothing.
    fill(ship, 0.5)
    self:flyFor(ship, { boost = 1, throttle = 0 }, 0.2)
    self:check(charged(ship) > 0.5, "with no throttle it takes nothing: %.3f", charged(ship))

    -- Engines that add more thrust.
    for _, engine in ipairs(modulesOf(ship, "engine")) do engine.stats.boost = 1.8 end
    ShipFit.refresh(ship.entity)
    fill(ship, 1)
    local lasts = self:fly(ship, { boost = 1 }, function() return onReactor(ship) end)
    self:check(near(lasts, Boost.poolS / 1.8, SLACK_S), "a boost of 1.8 lasts %.2f s: %.2f", Boost.poolS / 1.8, lasts)
    self:remove(ship)
end

---What feeds a boost that goes on past the end of the pool.
function BoostChargeTest:checkTakeover()
    local ship = self:build("Fighter")
    fill(ship, 0.02)
    self:flyFor(ship, { boost = 1 }, 0.1)
    self:check(not onReactor(ship), "a pool that is nearly empty still feeds it")
    local use, load = ship.power:getUse(), ship.power:getLoad()
    self:fly(ship, { boost = 1 }, function() return onReactor(ship) end)
    self:check(charged(ship) == 0, "the reactor takes over once the pool is empty: %.3f", charged(ship))
    self:check(ship.power:getLoad() > load + 1 and ship.power:getUse() >= use - 1e-6,
        "it draws on the reactor from then on (%.2f MW, %.2f before), as hard at work: %.2f MW, %.2f before",
        ship.power:getLoad(), load, ship.power:getUse(), use)
    local slowed, least, most = self:boostOn(ship)
    self:check(slowed < 0.01 and least == 1 and heard(ship) == 1,
        "nothing of it shows: %.3f slower, %.2f of its boost, %.2f heard", slowed, least, heard(ship))
    self:check(most == 0, "the pool stays empty meanwhile: %.3f", most)
    -- Let go for a moment, the pool has something again, and the next boost draws on it.
    self:flyFor(ship, {}, 0.5)
    local back = charged(ship)
    self:flyFor(ship, { boost = 1 }, 0.5)
    self:check(back > 0 and not onReactor(ship) and near(charged(ship), back - 0.5 / Boost.poolS, 1e-3),
        "pressed again it takes from the pool: %.3f left of %.3f", charged(ship), back)
    self:remove(ship)
end

---What a ship that flies flat out draws, works on and gives off.
---@param ship BoostTestShip
local function workOf(ship)
    local slots = ship.entity:get(Fitting.Components.Slots)
    return { load = ship.power:getLoad(), use = HullSignatures.drawOf(ship.entity), heat = ShipHeat.of(slots) }
end

---Damages a whole ship's reactor until it gives `output`.
---@param ship BoostTestShip
---@param output number MW
function BoostChargeTest:weaken(ship, output)
    for _, reactor in ipairs(modulesOf(ship, "reactor")) do
        reactor.health.current = reactor.health.max * output / reactor.stats.output
    end
    ShipFit.refresh(ship.entity)
end

function BoostChargeTest:checkPower()
    local ship = self:build("Fighter")
    self:flyFor(ship, {}, 0.5)
    local flying = workOf(ship)
    local speed = speedOf(ship)
    self:flyFor(ship, { boost = 1 }, 0.5)
    local boosting = workOf(ship)
    self:check(speedOf(ship) > speed, "it speeds up")
    self:check(near(boosting.load, flying.load), "boost on the pool draws no reactor power: %.2f MW, %.2f without",
        boosting.load, flying.load)
    self:check(boosting.use > flying.use * 1.2, "the ship is louder for it: %.2f MW at work, %.2f without",
        boosting.use, flying.use)
    self:check(boosting.heat > flying.heat * 1.1, "and hotter: %.2f, %.2f without", boosting.heat, flying.heat)

    -- With a reactor that no longer covers what its engines ask for, the pool still feeds a whole boost.
    self:weaken(ship, 0.9 * flying.load)
    self:flyFor(ship, { boost = 1 }, 0.5)
    local gain = Constructs.FlightProfile.ProfileOf(ship.entity).boostGain
    self:check(ship.power:getAsked() > ship.power:getOutput() and near(gain, 1) and not onReactor(ship),
        "short of power (%.1f of %.1f MW) it boosts as before: %.2f", ship.power:getAsked(), ship.power:getOutput(),
        gain)
    -- Once the pool is empty, a reactor that has too little left for boost cuts it out, and the pool gets that.
    self:weaken(ship, flying.load + 1)
    fill(ship, 0)
    self:flyFor(ship, { boost = 1 }, 0.5)
    self:check(onReactor(ship) and BoostCharge.shareOf(ship.entity) == 0 and heard(ship) == 0 and charged(ship) > 0,
        "on a reactor that is short boost goes out, and its sound: %.2f of it, %.2f heard, %.3f in the pool",
        BoostCharge.shareOf(ship.entity), heard(ship), charged(ship))
    self:fly(ship, { boost = 1 }, function() return not falters(ship) end)
    self:check(near(charged(ship), Boost.restartAt, 0.02) and not onReactor(ship) and heard(ship) == 1,
        "it goes on once a quarter of the pool is back: at %.3f", charged(ship))
    self:fly(ship, { boost = 1 }, function() return falters(ship) end)
    self:flyFor(ship, {}, 0.1)
    self:flyFor(ship, { boost = 1 }, 0.05)
    self:check(charged(ship) < Boost.restartAt and not falters(ship),
        "pressed again it goes on what is there: %.3f", charged(ship))
    self:remove(ship)
end

---Trains a ship's guns ahead, lets them cool down and fills its pool, so that every count starts alike.
---@param ship BoostTestShip
function BoostChargeTest:rest(ship)
    self:flyFor(ship, { fire = true }, REST_S)
    self:flyFor(ship, {}, REST_S)
    fill(ship, 1)
end

---Holds the trigger for `seconds`, with or without boost, and counts the shots.
---@param ship BoostTestShip
---@param boost number
---@param seconds number
---@return integer shots
---@return number lowest The least its pool held, 0 to 1
function BoostChargeTest:shotsIn(ship, boost, seconds)
    -- A shot starts its mount's cooldown, which jumps up.
    local shots, lowest, cooldowns = 0, 1, {}
    for _, mount in ipairs(ship.battery.turrets) do cooldowns[mount.mountId] = mount.component.cooldown or 0 end
    self:fly(ship, { boost = boost, fire = true }, function(t)
        for _, mount in ipairs(ship.battery.turrets) do
            local cooldown = mount.component.cooldown or 0
            if cooldown > cooldowns[mount.mountId] + 1e-6 then shots = shots + 1 end
            cooldowns[mount.mountId] = cooldown
        end
        lowest = math.min(lowest, charged(ship))
        return t >= seconds - STEP_S / 2
    end)
    return shots, lowest
end

function BoostChargeTest:checkShared()
    local ship = self:build("Fighter")
    self:rest(ship)
    local shots, lowest = self:shotsIn(ship, 0, 2)
    self:check(shots > 0 and lowest < 1, "its guns fire from the pool: %d shots, down to %.2f", shots, lowest)
    self:rest(ship)
    local dry = self:fly(ship, { boost = 1, fire = true }, function() return onReactor(ship) end)
    self:check(dry < Boost.poolS - 0.5, "one that fires runs dry sooner: after %.2f s", dry)

    -- Boosting on, it has nothing to fire on, until it lets go.
    self:rest(ship)
    fill(ship, 0)
    local still = self:shotsIn(ship, 1, 2)
    self:check(still == 0 and onReactor(ship) and not falters(ship),
        "with the pool dry its guns are still, and it boosts on its reactor: %d shots", still)
    shots = self:shotsIn(ship, 0, 2)
    self:check(shots > 0, "let go, they fire again: %d shots", shots)
    self:remove(ship)
end

function BoostChargeTest:checkWithout()
    local ship = self:build("Fighter")
    self:flyFor(ship, {}, 0.5)
    local flying = ship.power:getLoad()
    for _, capacitor in ipairs(modulesOf(ship, "capacitor")) do capacitor.health.current = 0 end
    ShipFit.refresh(ship.entity)
    self:flyFor(ship, { boost = 1 }, Boost.poolS + 2)
    self:check(onReactor(ship) and not falters(ship) and heard(ship) == 1,
        "with a broken capacitor it goes on boosting, and is heard to")
    self:check(ship.power:getLoad() > flying + 1, "on its reactor: %.2f MW, %.2f flying", ship.power:getLoad(), flying)
    self:remove(ship)
end

---The gauge shows with its news: when the pool isn't full.
function BoostChargeTest:checkGauge()
    local ship, gauge = self:build("Fighter"), HudElement.create("capacitor", {})
    local function shows()
        gauge:update({ weapons = { charge = charged(ship), groups = {}, picked = 1 } }, STEP_S)
        return gauge:hasNews()
    end
    self:flyFor(ship, {}, 0.5)
    local before = shows()
    self:flyFor(ship, { boost = 1 }, STEP_S)
    self:check(not before and shows(), "the HUD's gauge has news from the first step of boost, without a shot")
    self:remove(ship)
end

function BoostChargeTest:onInit()
    self.passed, self.failures = 0, {}
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    self.constructs = ConstructManager(Registry, self.world)
    self.combat = WeaponCombatSystem(self.world)
    self.powers = Fitting.Systems.ShipPower
    -- The weapons ask how far off the camera is.
    CameraManager:registerCamera("BoostChargeTest", CameraEntity())
    CameraManager:setActiveCamera("BoostChargeTest")
    self:checkDrain()
    self:checkTakeover()
    self:checkPower()
    self:checkShared()
    self:checkWithout()
    self:checkGauge()
    self:checkKinds()

    Log.Info("BoostChargeTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("BoostChargeTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

function BoostChargeTest:onRender(_) end

return BoostChargeTest
