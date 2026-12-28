--[=[
CloakTest: checks what a running cloak hides, what it costs and who loses the ship, with armed ships that fly and
fire as they do in the game, without drawing.

- Every design silences its own stretch of the ship's spectrum and nothing else: the light the hull reflects, the
  glow of its heat, or the hum of its modules, which muffles the echo of a scan as well. The loadout's card says
  which, and where.
- The capacitor pays: a full one lasts as long as the design says, it doesn't recharge meanwhile, and two cloaks
  take twice as much. Boost and a cloak share it.
- A cloak stops when the capacitor is empty and when the ship fires, and stays off; a second press switches it off.
- After each of those it can't start again for a while, though the capacitor is full long before; then it does.
- It doesn't start without a cloak, with a broken one or one that is switched off, or without a capacitor that
  works; one that breaks while it runs stops, a damaged one hides less.
- AI ships: a captain, its guns and a missile in flight lose a cloaked ship after a few seconds, but from close by
  they keep it, and find it again; once the cloak is off they all do.
- No ship is heard from farther off because it cloaks. In a star's light a battleship is heard from far less far with
  the light it reflects hidden, and a frigate that flies from less far with its hum hidden.

It logs, for each ship kind and design, how far off the ship is heard and how close a hunter has to come.

Launch: ltr Fitting/CloakTest
Logs "CloakTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]=]

local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local CameraEntity = require("Modules.Cameras.Entities").Camera
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
local CloakedTargets = require("Modules.Constructs.Managers.CloakedTargets")
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local Constructs = require("Modules.Constructs.Components")
local CloakSystem = require("Modules.Constructs.Systems.CloakSystem")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local ShipFlightSystem = require("Modules.Constructs.Systems.ShipFlightSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local Nav = require("Modules.Navigation")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local CombatAgentSystem = require("Modules.Factions.Systems.CombatAgentSystem")
local Fitting = require("Modules.Fitting")
local FittingData = require("Modules.Fitting.FittingData")
local FitRules = require("Modules.Fitting.FitRules")
local ShipModule = require("Modules.Fitting.ShipModule")
local CloakMask = require("Modules.Sensors.CloakMask")
local HullSignatures = require("Modules.Sensors.HullSignatures")
local SensorModel = require("Modules.Sensors.SensorModel")
local SensorSurroundings = require("Modules.Sensors.SensorSurroundings")
local Spectrum = require("Modules.Sensors.Spectrum")
local StarLight = require("Modules.Sensors.StarLight")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local CloakDefs = require("Shared.Definitions.CloakDefs")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local ProjectileRegistry = require("Shared.Registries.ProjectileRegistry")
local LoadoutCard = require("UI.HmGui.Views.Gameplay.Docked.LoadoutCard")

---@class CloakTest: Application
local CloakTest = Subclass("CloakTest", Application)

local ShipFit, ShipPower = Fitting.ShipFit, Fitting.ShipPower
local SEED, STEP_S = 5791, 1 / 60
-- Seconds a time may be off by: a few steps.
local SLACK_S = 0.05
-- The longest a flight waits for something, in seconds.
local LIMIT_S = 60
-- What each design hides, by the part's id.
local PARTS = {
    ["cloak-sm"] = "light", ["cloak-sm-heat"] = "heat", ["cloak-sm-hum"] = "hum", ["cloak-m"] = "light",
    ["cloak-m-narrow"] = "light", ["cloak-m-heat"] = "heat", ["cloak-m-hum"] = "hum",
}

function CloakTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failures[#self.failures + 1] = string.format(what, ...)
    end
end

local function near(a, b, slack) return math.abs(a - b) <= (slack or 1e-6 * math.max(math.abs(b), 1)) end

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

-- Ships -----------------------------------------------------------------------------------------------------

---@class CloakTestShip
---@field entity Entity
---@field handle table
---@field input ControlInputComponent
---@field body RigidBody
---@field power ShipPower
---@field capacitor WeaponCapacitorComponent
---@field battery WeaponBattery

---An armed ship of a kind as the game builds it.
---@param kindName string
---@param options { at: Position|nil, ai: boolean|nil }|nil
---@return CloakTestShip
function CloakTest:build(kindName, options)
    options = options or {}
    local kind = ShipKinds[kindName]
    local config = { generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName),
        hull = HullClasses:sizeOf(kindName), position = options.at or Position(0, 0, 0), loadout = kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"] }
    config.scale = SpawnerSystem.scaleOf(config, SEED)
    local construction = ArmedShipBuilder:build(ArmamentRecipes[kind.armament or "Fighter"](SEED, config),
        { constructManager = self.constructs, shipConfig = config })
    local ship = { handle = construction.shipHandle, capacitor = construction.capacitor }
    ship.battery = self.combat:addBattery(WeaponBattery(construction, { name = kindName, aiActive = options.ai == true,
        team = options.ai and "CloakTestHunter" or "CloakTestShip" }))
    ship.entity, ship.body = ship.handle.root, ship.handle.rigidBody
    ship.input = ship.entity:get(Constructs.ControlInput) or ship.entity:add(Constructs.ControlInput())
    ship.power = ShipPower.of(ship.entity)
    if not ship.entity:get(Constructs.Targetable) then
        ship.entity:add(Constructs.Targetable("CloakTestShip", "small"))
    end
    return ship
end

---@param ship CloakTestShip
function CloakTest:remove(ship)
    CloakSystem:stop(ship.entity)
    self.combat:removeBattery(ship.battery)
    self.constructs:destroy(ship.handle)
end

---One simulation step, in the game's order.
function CloakTest:step()
    CloakSystem:update(STEP_S)
    self.powers:update(STEP_S)
    ShipFlightSystem:update(STEP_S)
    self.combat:preUpdate(STEP_S)
    self.world:update(STEP_S)
    self.combat:update(STEP_S)
    self.combat:postUpdate(STEP_S)
end

---Lets the world run until `done` says so.
---@param done fun(seconds: number): boolean|nil Asked after every step
---@return number seconds How long that took; `math.huge` when it never came
function CloakTest:run(done)
    for i = 1, LIMIT_S / STEP_S do
        self:step()
        if done(i * STEP_S) then return i * STEP_S end
    end
    return math.huge
end

---@param seconds number
function CloakTest:runFor(seconds)
    self:run(function(t) return t >= seconds - STEP_S / 2 end)
end

---Lets the pause pass after a ship's cloak stopped, and a step more.
---@param ship CloakTestShip
function CloakTest:rest(ship)
    self:runFor(CloakSystem:pauseLeft(ship.entity) + STEP_S)
end

---Fills a ship's pool to a share of its size.
---@param ship CloakTestShip
---@param share number 0 to 1
local function fill(ship, share)
    for _, bank in ipairs(ship.capacitor:getBanks()) do bank.charge = share * bank.maxCharge end
end

---@param ship CloakTestShip
---@return boolean
local function isOn(ship) return CloakSystem:of(ship.entity.id) ~= nil end

---@param id string
---@return ModuleDesign
local function design(id) return assert(FittingData.get().designs[id], id) end

---Fits a design into the first slot that takes it, but for the ones already used.
---@param ship CloakTestShip
---@param id string
---@param used table<string, boolean>|nil
---@return string slotId
local function fit(ship, id, used)
    local data, slots = FittingData.get(), ship.entity:get(Fitting.Components.Slots)
    local module = ShipModule.create(design(id))
    for _, slot in ipairs(slots:getSlots()) do
        if slot.type == "free" and FitRules.fits(data, slot, module) and not (used and used[slot.id]) then
            assert(ShipFit.fit(ship.entity, slot.id, module))
            return slot.id
        end
    end
    error("no slot takes " .. id)
end

---@param ship CloakTestShip
---@param moduleType string
---@param health number 0 to 1
local function damage(ship, moduleType, health)
    local slots = ship.entity:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == moduleType then
            ShipFit.setHealth(ship.entity, slot.id, health * module.health.max)
        end
    end
end

---What a ship gives off in the light of a star like ours.
---@param ship CloakTestShip
---@return SensorObject
local function signatureOf(ship)
    local object = { kind = "ship", radius = ScaleConfig:toRealMeters(ship.body:getBoundingRadiusCompound(),
        "starSystem") }
    HullSignatures.of(ship.entity):update(object, StarLight.SUN)
    return object
end

-- What is checked -------------------------------------------------------------------------------------------

---@param id string A cloak's
---@return string kind The smallest armed kind whose hull takes it
local function hullFor(id) return design(id).size == "sm" and "Fighter" or "Frigate" end

function CloakTest:checkMasks()
    for _, id in ipairs(FittingData.get().designOrder) do
        local stats = design(id).type == "cloak" and design(id).stats
        if stats then
            local ship = self:build(hullFor(id))
            fit(ship, id)
            fill(ship, 1) -- so that nothing recharges in one of the two only
            self:runFor(0.5)
            local before = signatureOf(ship)
            self:check(CloakSystem:start(ship.entity) == nil and isOn(ship), "%s runs", id)
            self:runFor(0.5)
            local after = signatureOf(ship)
            local from, to = CloakMask.reach(stats.center, stats.band)
            local heard, kept, silent, total, louder = 0, true, 0, 0, 0
            for i = 1, Spectrum.BINS do
                local at = Spectrum.decadeOf(i)
                if at >= from and at < to then
                    heard, silent, total = heard + after.spectrum[i], silent + before.spectrum[i], total + 1
                elseif after.spectrum[i] < before.spectrum[i] * 0.999 then
                    kept = false
                end
                if after.spectrum[i] > before.spectrum[i] * 1.02 then louder = louder + 1 end
            end
            self:check(heard == 0 and silent > 0 and total >= 5,
                "%s silences its stretch: %.4f left of %.4f in %d bins", id, heard, silent, total)
            self:check(kept, "%s hides nothing else", id)
            self:check(louder == 0, "%s makes the ship no louder: it is in %d bins", id, louder)
            self:check(CloakMask.partOf(stats.center).id == PARTS[id], "%s hides the %s", id, tostring(PARTS[id]))
            -- What its own sensor shouts, at the place of a scan, no cloak hides.
            after.shout = 5
            HullSignatures.of(ship.entity):update(after, StarLight.SUN)
            local shout = after.spectrum[Spectrum.binOf(SensorSurroundings.ping)]
            self:check(shout > 0, "%s hides no scan of its own: %.4f", id, shout)
            local echo = SensorModel.reflects(after) / SensorModel.reflects(before)
            self:check(near(echo, PARTS[id] == "hum" and SensorModel.constants.cloakReflects or 1),
                "%s leaves %.2f of a scan's echo", id, echo)
            self:remove(ship)
        end
    end
end

function CloakTest:checkPool()
    local ship = self:build("Fighter")
    fit(ship, "cloak-sm")
    self:runFor(0.5)
    local lasts = design("cloak-sm").stats.lasts
    fill(ship, 1)
    CloakSystem:start(ship.entity)
    self:check(near(CloakSystem:secondsLeft(ship.entity), lasts), "a full pool lasts %.1f s: %.2f", lasts,
        CloakSystem:secondsLeft(ship.entity))
    self:runFor(lasts / 3)
    self:check(near(ship.capacitor:getChargeShare(), 2 / 3, 2e-3), "a third of it on, two thirds are left: %.3f",
        ship.capacitor:getChargeShare())
    local stopped = self:run(function() return not isOn(ship) end)
    self:check(near(stopped, lasts * 2 / 3, SLACK_S), "it stops when the pool is empty: after %.2f s", stopped)
    self:runFor(3)
    self:check(not isOn(ship) and ship.capacitor:getChargeShare() > 0.9,
        "it stays off, and the pool recharges: %.2f", ship.capacitor:getChargeShare())
    self:check(CloakSystem:start(ship.entity) == "resting" and not isOn(ship), "but it can't start again yet")

    -- Boost draws on the same pool.
    self:rest(ship)
    fill(ship, 1)
    CloakSystem:start(ship.entity)
    ship.input:setThrustForward(1)
    ship.input:setBoost(1)
    stopped = self:run(function() return not isOn(ship) end)
    ship.input:setBoost(0)
    self:check(stopped < lasts / 3, "boosting, it stops sooner: after %.1f s", stopped)

    -- An empty pool starts none; pressed again, a cloak that runs stops.
    self:rest(ship)
    fill(ship, 0)
    self:check(CloakSystem:start(ship.entity) == "empty" and not isOn(ship), "an empty pool starts none")
    fill(ship, 1)
    self:check(CloakSystem:toggle(ship.entity) == nil and isOn(ship), "the key switches it on")
    self:check(CloakSystem:toggle(ship.entity) == nil and not isOn(ship), "and off")
    self:runFor(STEP_S)
    self:check(#CloakMask.of(ship.entity:get(Fitting.Components.Slots)) == 0, "which hides nothing any more")
    self:remove(ship)
end

---A cloak that was switched off by hand, with charge left, waits as long as any other before it runs again.
function CloakTest:checkPause()
    local ship, pause = self:build("Fighter"), CloakDefs.pauseS
    fit(ship, "cloak-sm")
    self:runFor(0.5)
    fill(ship, 1)
    self:check(CloakSystem:pauseLeft(ship.entity) == 0, "a cloak that never ran needn't wait")
    CloakSystem:start(ship.entity)
    self:runFor(1)
    CloakSystem:toggle(ship.entity)
    self:check(near(CloakSystem:pauseLeft(ship.entity), pause), "switched off, it rests for %.1f s: %.2f", pause,
        CloakSystem:pauseLeft(ship.entity))
    self:check(CloakSystem:toggle(ship.entity) == "resting" and not isOn(ship), "the key doesn't start it at once")
    self:runFor(pause - 1)
    self:check(CloakSystem:toggle(ship.entity) == "resting" and not isOn(ship), "nor a second before the pause is over")
    self:check(near(CloakSystem:pauseLeft(ship.entity), 1, SLACK_S), "it says how long that takes: %.2f s",
        CloakSystem:pauseLeft(ship.entity))
    self:rest(ship)
    self:check(CloakSystem:toggle(ship.entity) == nil and isOn(ship), "and then the key starts it again")
    self:remove(ship)
end

---Two cloaks in one hull: both parts are silent, for twice the charge.
function CloakTest:checkTwo()
    local ship = self:build("Fighter")
    local slots = ship.entity:get(Fitting.Components.Slots)
    fit(ship, "cloak-sm")
    -- A hull of its size has one free slot: the second goes in by hand, where a sensor was.
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type == "sensor-array" then
            slots:setModule(slot.id, ShipModule.create(design("cloak-sm-heat")))
        end
    end
    ShipFit.refresh(ship.entity)
    self:runFor(0.5)
    fill(ship, 1)
    CloakSystem:start(ship.entity)
    self:runFor(STEP_S)
    self:check(#CloakMask.of(slots) == 2, "two cloaks hide two stretches: %d", #CloakMask.of(slots))
    self:check(near(CloakSystem:secondsLeft(ship.entity), 15, 0.1), "for half as long: %.1f s",
        CloakSystem:secondsLeft(ship.entity))
    self:remove(ship)
end

function CloakTest:checkFire()
    local ship = self:build("Fighter")
    fit(ship, "cloak-sm")
    self:runFor(1)
    fill(ship, 1)
    CloakSystem:start(ship.entity)
    self:runFor(1)
    self:check(isOn(ship), "it runs until the ship fires")
    ship.battery:setManualAim({ origin = ship.body:getPos(), dir = ship.body:getRot():getForward(), depth = 1,
        leads = {}, strength = 0, cone = 0 })
    ship.battery:setTriggerHeld(true)
    local stopped = self:run(function() return not isOn(ship) end)
    self:check(stopped < 3, "its first shot stops it: after %.2f s", stopped)
    ship.battery:setTriggerHeld(false)
    self:runFor(1)
    self:check(not isOn(ship) and CloakSystem:start(ship.entity) == "resting", "and it stays off")
    self:remove(ship)
end

function CloakTest:checkBroken()
    local ship = self:build("Fighter")
    self:check(CloakSystem:start(ship.entity) == "none", "a ship without a cloak can't")
    local slotId = fit(ship, "cloak-sm")
    self:runFor(0.5)
    damage(ship, "cloak", 0)
    self:check(CloakSystem:start(ship.entity) == "down", "nor with a broken one")
    damage(ship, "cloak", 0.5)
    self:check(CloakSystem:start(ship.entity) == nil, "a damaged one runs")
    self:runFor(STEP_S)
    local slots = ship.entity:get(Fitting.Components.Slots)
    local half = CloakMask.of(slots)[1]
    damage(ship, "cloak", 1)
    self:runFor(STEP_S)
    local whole = CloakMask.of(slots)[1]
    self:check(half and whole and near((half.last - half.first + 1) / (whole.last - whole.first + 1), 0.5, 0.2),
        "and hides half as much")
    damage(ship, "cloak", 0)
    self:runFor(STEP_S)
    self:check(not isOn(ship), "one that breaks stops")
    damage(ship, "cloak", 1)
    self:runFor(1)
    self:check(not isOn(ship) and CloakSystem:start(ship.entity) == "resting", "and stays off once it is mended")

    self:rest(ship)
    CloakSystem:start(ship.entity)
    ShipFit.switch(ship.entity, slotId, false)
    self:runFor(STEP_S)
    self:check(not isOn(ship) and CloakSystem:start(ship.entity) == "down", "one that is switched off stops")
    ShipFit.switch(ship.entity, slotId, true)
    self:run(function() return ship.power:runs(slotId) end)
    self:rest(ship)
    self:check(CloakSystem:start(ship.entity) == nil, "back on, it runs again")
    damage(ship, "capacitor", 0)
    self:runFor(STEP_S)
    self:check(not isOn(ship) and CloakSystem:start(ship.entity) == "capacitor", "without a capacitor it stops")
    self:remove(ship)
end

---How far off a frigate hears a ship with a design, and how close a hunter has to come once it cloaks.
---@param ship CloakTestShip
---@param id string
---@param thrust number
---@return number open metres
---@return number heard metres, cloaked
function CloakTest:hearCloaked(ship, id, thrust)
    CloakSystem:stop(ship.entity)
    self:rest(ship)
    ship.input:setThrustForward(thrust)
    self:runFor(3)
    fill(ship, 1)
    self:runFor(0.1) -- its capacitor hums until its guns' next turn, which finds it full
    local open = SensorModel.spectrumHeardWithin(signatureOf(ship).spectrum)
    CloakSystem:start(ship.entity)
    self:runFor(CloakDefs.lookS * 2)
    local cloak = CloakSystem:of(ship.entity.id)
    local found = ScaleConfig:toRealMeters(cloak.foundWithin, "starSystem")
    -- No star shines in this world, so the cloak's own look has no light in it.
    local dark = SensorModel.spectrumHeardWithin(cloak.object.spectrum)
    self:check(near(found, math.max(CloakDefs.leastM, dark * CloakDefs.findShare), 1),
        "%s: found within a share of what is heard: %.0f m of %.0f", id, found, dark)
    local heard = SensorModel.spectrumHeardWithin(signatureOf(ship).spectrum)
    self:check(heard <= open * 1.02, "%s: heard from no farther off: %.0f m, %.0f without", id, heard, open)
    return open, heard
end

---The numbers behind who finds whom, for each kind and part, at rest and flying.
function CloakTest:checkFound()
    local km = 1000
    for _, kind in ipairs({ "Fighter", "Frigate", "Battleship" }) do
        for _, id in ipairs(FittingData.get().designOrder) do
            local fits = hullFor(id) == kind or kind == "Battleship" and design(id).size == "m"
            if design(id).type == "cloak" and fits then
                local ship = self:build(kind)
                fit(ship, id)
                local restOpen, rest = self:hearCloaked(ship, id, 0)
                local open, heard = self:hearCloaked(ship, id, 1)
                Log.Info("CloakTest: %-10s %-15s at rest %5.1f km, %5.1f cloaked; flying %5.1f km, %5.1f cloaked", kind,
                    id, restOpen / km, rest / km, open / km, heard / km)
                if kind == "Frigate" and PARTS[id] == "hum" or kind == "Battleship" and PARTS[id] == "light" then
                    self:check(heard < open * 0.9, "flying, a %s hides by its %s: %.0f m, %.0f without", kind,
                        PARTS[id], heard, open)
                end
                self:remove(ship)
            end
        end
    end
end

---Whether a hunter's guns have the ship among their targets.
---@param hunter CloakTestShip
---@param ship CloakTestShip
---@return boolean
local function gunsSee(hunter, ship)
    for _, record in ipairs(hunter.battery.targetCandidates) do
        if record.id == ship.entity.id then return true end
    end
    return false
end

---@param ship CloakTestShip
---@param at Position
local function place(ship, at)
    ship.body:setPos(at)
    ship.body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    ContactIndex:invalidate()
end

-- How far off the missile starts, in metres: at 16 km/s it is still on its way when the ship is lost.
local MISSILE_M = 200000

---A missile of the hunter's that homes on a ship, from the side, past where the ship is.
---@param hunter CloakTestShip
---@param ship CloakTestShip
---@param distance number Game units
---@return table record
local function launchAt(hunter, ship, distance)
    local def = ProjectileRegistry:get(Enums.Weapon.Projectile.SwarmMissile)
    local p = ship.body:getPos()
    local record = ProjectileSystem:newShot({ source = hunter.entity, sourceShip = hunter.entity,
        position = Position(p.x, p.y + distance, p.z), velocity = Vec3f(0, -metres(10), 0), damage = 0, lifetime = 60,
        guidance = def.guidance, visual = def.visual, targetEntity = ship.entity })
    table.insert(hunter.battery.projectiles, record)
    ProjectileSystem:launch(hunter.battery, record)
    return record
end

function CloakTest:checkHunters()
    local ship, hunter = self:build("Fighter"), self:build("Fighter", { at = Position(metres(12000), 0, 0), ai = true })
    fit(ship, "cloak-sm-heat")
    local Task = Enums.CombatTask
    local agent = hunter.entity:add(Factions.CombatAgent(Task.Patrol, { Position(0, 0, 0), Position(1, 0, 0) }))
    -- The hunter's guns and captain take the ship as an enemy that shot at it.
    FactionManager:setDefences({}, { [hunter.entity.id] = { [ship.entity.id] = true } })
    local now = 0
    local function decide()
        now = now + 2
        ContactIndex:invalidate()
        CombatAgentSystem:decide(hunter.entity, agent, now)
        return agent.target == ship.entity.id
    end
    -- Neither flies nor fires: only what they aim at counts.
    hunter.battery.control:setActive(false)
    self:runFor(0.5)
    self:check(decide() and gunsSee(hunter, ship), "a hunter 12 km off is after the ship, its guns too")

    fill(ship, 1)
    CloakSystem:start(ship.entity)
    local missile = launchAt(hunter, ship, metres(MISSILE_M))
    self:runFor(CloakDefs.holdS - 1)
    self:check(decide(), "a moment after it cloaks the captain still has it")
    self:check(gunsSee(hunter, ship), "and so have the guns")
    self:check(ProjectileSystem:steers(missile), "and a missile in flight")
    self:runFor(1.5)
    self:check(not decide() and not gunsSee(hunter, ship), "a few seconds later they have lost it")
    self:check(missile.slot ~= nil and not ProjectileSystem:steers(missile)
        and next(ProjectileSystem:homingOn(ship.entity.id)) == nil, "and the missile has, and flies straight on")
    agent.forcedTarget = ship.entity.id
    self:check(not decide(), "one ordered to attack it loses it as well")

    local cloak = CloakSystem:of(ship.entity.id)
    local close = cloak.foundWithin * 0.8
    place(hunter, Position(close, 0, 0))
    place(ship, Position(0, 0, 0))
    self:runFor(0.5)
    self:check(decide() and gunsSee(hunter, ship), "from %.1f km it finds the ship again",
        ScaleConfig:toRealMeters(close, "starSystem") / 1000)
    place(hunter, Position(metres(12000), 0, 0))
    self:runFor(CloakDefs.holdS - 1)
    self:check(decide(), "and holds on to it for a moment once it is away")
    self:runFor(1.5)
    self:check(not decide() and not gunsSee(hunter, ship), "then loses it again")
    self:check(not CloakedTargets.hidesFrom(hunter.entity, ship.entity), "a ship without a cloak is never hidden")
    CloakSystem:stop(ship.entity)
    self:runFor(0.5)
    self:check(decide() and gunsSee(hunter, ship), "with the cloak off they have it at once")

    FactionManager:setDefences({}, {})
    CombatAgentSystem:release(hunter.entity)
    self:remove(hunter)
    self:remove(ship)
end

---What the loadout's card says of a cloak.
function CloakTest:checkCard()
    local said = {}
    for _, row in ipairs(LoadoutCard.moduleStats(ShipModule.create(design("cloak-m-heat")), FittingData.get())) do
        said[row[1]] = row[2]
    end
    self:check(said.Hides == "Hull glow" and said.Where ~= nil and said.Lasts == "30 s",
        "the card says what a cloak hides: %s, %s, %s", tostring(said.Hides), tostring(said.Where),
        tostring(said.Lasts))
    self:check(said.Power == nil or said.Power == "0.6 MW", "and one power, on or off: %s", tostring(said.Power))
    Log.Info("CloakTest: the card: %s, %s, %s", tostring(said.Hides), tostring(said.Where), tostring(said.Lasts))
end

function CloakTest:onInit()
    self.passed, self.failures = 0, {}
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    self.constructs = ConstructManager(Registry, self.world)
    self.combat = WeaponCombatSystem(self.world)
    self.powers = Fitting.Systems.ShipPower
    Nav.attach(self.world) -- a captain that has nobody to hunt orders its patrol
    -- The weapons ask how far off the camera is.
    CameraManager:registerCamera("CloakTest", CameraEntity())
    CameraManager:setActiveCamera("CloakTest")
    -- One that stops with an error leaves the others their turn.
    for _, name in ipairs({ "checkMasks", "checkPool", "checkPause", "checkTwo", "checkFire", "checkBroken",
        "checkFound", "checkHunters", "checkCard" }) do
        local done, problem = pcall(self[name], self)
        self:check(done, "%s stopped: %s", name, tostring(problem))
    end
    for _, failure in ipairs(self.failures) do Log.Warn("CloakTest: FAILED: %s", failure) end

    Log.Info("CloakTest: %d checks passed, %d failed", self.passed, #self.failures)
    if #self.failures > 0 then
        error("CloakTest: " .. #self.failures .. " failed\n" .. table.concat(self.failures, "\n"))
    end
    self:quit()
end

function CloakTest:onRender(_) end

return CloakTest
