--[[----------------------------------------------------------------------------
  test-sensors-and-signatures: headless domain tests for Sensors & Signatures:
    - Modules.Sensors.SensorModel
    - Modules.Sensors.SensorPicture
    - Modules.Sensors.SensorTuning
    - Modules.Sensors.Systems.SensorSystem
    - Modules.Sensors.MeridianSensors
    - Modules.Sensors.PirateIntel

  Usage:
      luajit tools/test-sensors-and-signatures.lua
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]test%-sensors%-and%-signatures%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path

local HeadlessCombat = require("lib.headless-combat")
local combat = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
local HeadlessEnv = combat.HeadlessEnv --[[@as HeadlessEnv]]

-- Stub engine SensorField spatial evaluator for headless LuaJIT runs
HeadlessEnv.setGlobal("SensorField", {
    Create = function()
        local count = 0
        return {
            clear = function() count = 0 end,
            add = function()
                local idx = count
                count = count + 1
                return idx
            end,
            evaluate = function() end,
            isBlocked = function() return false end,
            getEm = function() return 1 end,
            getHeat = function() return 1 end,
            getLight = function() return 1 end,
            getBy = function() return 0 end,
            getRocks = function() return 0 end,
            getPlanetsBehind = function() return 0 end,
        }
    end,
})

-- Stub UI/Input modules required by MeridianSensors that need no renderer
local pulsePressed = false
local scanPressed = false
HeadlessEnv.setPreload("Modules.UI.Systems.WorldLabelRenderSystem", function()
    return { register = function() end, unregister = function() end, clear = function() end, pulse = function() end }
end)
HeadlessEnv.setPreload("Input.ActionBindings.GeneralActions", function()
    return {
        SensorPulse = {
            update = function() end,
            isPressed = function()
                local v = pulsePressed
                pulsePressed = false
                return v
            end,
        },
        SensorScan = {
            update = function() end,
            isPressed = function()
                local v = scanPressed
                scanPressed = false
                return v
            end,
        },
    }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFlightSystem", function()
    return { getSpeed = function() return 0 end }
end)

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorPicture = require("Modules.Sensors.SensorPicture")
local SensorTuning = require("Modules.Sensors.SensorTuning")
local SensorComponents = require("Modules.Sensors.Components")
local SensorSystem = require("Modules.Sensors.Systems.SensorSystem")
local MeridianSensors = require("Modules.Sensors.MeridianSensors")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
local PirateIntel = require("Modules.Sensors.PirateIntel")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Factions = require("Modules.NPC.Factions")

local passed, failed = 0, 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        print("  FAIL  " .. msg)
    end
end

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-4)
end

-- ============================================================================
print("Test 1: SensorModel passive tiers, clutter, cloak, active scan & pulse")
-- ============================================================================
do
    local state = SensorModel.newState(SensorModel.copyDials(SensorModel.hulls.frigate))
    ---@type SensorObject
    local target = {
        kind = "ship",
        label = "Ship",
        name = "Corsair",
        radius = 20, -- 20 m ship
        mw = 50,
        hot = 0.2,
        activity = "thrust",
        pos = { x = 0, y = 0, z = 40000 }, -- 40 km
    }
    state.objects = { target }

    -- At 40 km: detected (T1)
    local res40 = SensorModel.evaluate(state)
    check(res40[target].tier >= 1, string.format("frigate detects 50MW ship at 40km (tier=%d)", res40[target].tier))

    -- At 8 km: classed (T2)
    target.pos.z = 8000
    local res8 = SensorModel.evaluate(state)
    check(res8[target].tier >= 2, string.format("frigate classes 20m ship at 8km (tier=%d)", res8[target].tier))

    -- At 1.5 km: identified by sight (T3)
    target.pos.z = 1500
    local res15 = SensorModel.evaluate(state)
    check(res15[target].tier >= 3, string.format("frigate identifies 20m ship at 1.5km (tier=%d)", res15[target].tier))

    -- Radiation clutter degrades SNR compared to open space
    target.pos.z = 25000
    local openP = SensorModel.passive(state, target)
    local radState = SensorModel.newState(SensorModel.copyDials(SensorModel.hulls.frigate))
    radState.surroundings = "radiation"
    radState.objects = { target }
    local radP = SensorModel.passive(radState, target)
    check(radP.snr < openP.snr, string.format("radiation clutter lowers SNR (%.2f < %.2f)", radP.snr, openP.snr))

    -- Cloak reduces reflected signal and hides light
    local uncloakedLight = SensorModel.passive(state, target).lightSnr
    target.activity = "cloak"
    local cloakedLight = SensorModel.passive(state, target).lightSnr
    check(cloakedLight < uncloakedLight, "cloaking reduces light signature")
    target.activity = "thrust"

    -- Active scan advances tier read over scanTime
    target.pos.z = 1500
    state.target = target
    state.scanning = true
    local evalBefore = SensorModel.evaluate(state)
    SensorModel.step(state, evalBefore, state.dials.scanTime + 0.5)
    check((state.reads[target] or 0) >= 3,
        string.format("active scan reads T3+ after scanTime (read=%d)", state.reads[target] or 0))
    check(state.heat > 0, string.format("active scanning builds own sensor heat (%.3f)", state.heat))

    -- Pulse creates echo and counts listeners
    state.scanning = false
    SensorModel.firePulse(state)
    check(state.echoes[target] ~= nil and state.echoes[target] > 0, "firePulse registers echo on target")
    check(state.pulseHeardBy >= 1, "firePulse counts ships within earshot")
    check(SensorModel.heardWithin(state.dials.power) > 0, "heardWithin returns positive distance")

    -- Object heat steps up during thrust and cools when idle
    local h0 = target.hot or 0
    target.activity = "thrust"
    SensorModel.stepObjectHeat(target, 2.0)
    local h1 = target.hot or 0
    target.activity = "idle"
    SensorModel.stepObjectHeat(target, 2.0)
    local h2 = target.hot or 0
    check(h1 > h0 and h2 < h1, string.format("stepObjectHeat rises under thrust and cools when idle (%.2f->%.2f->%.2f)", h0, h1, h2))

    -- Forget clears echoes/reads/memory
    SensorModel.forget(state, target)
    check(state.echoes[target] == nil and state.reads[target] == nil and state.memory[target] == nil,
        "SensorModel.forget clears echoes, reads, and memory")
end

-- ============================================================================
print("Test 2: SensorTuning dial stepping, clamping, slider positions, logBar")
-- ============================================================================
do
    check(#SensorTuning.dials >= 6, "SensorTuning defines all 6 sensor dials")
    local sensSpec = SensorTuning.dials[1] -- log dial
    local heatSpec = SensorTuning.dials[3] -- toggle dial
    local scanSpec = SensorTuning.dials[5] -- linear dial

    local upSens = SensorTuning.step(sensSpec, 1.0, 1) --[[@as number]]
    local downSens = SensorTuning.step(sensSpec, upSens, -1) --[[@as number]]
    check(upSens > 1.0 and approx(downSens, 1.0, 1e-4), "log dial step up/down is symmetric")
    local maxSens = SensorTuning.step(sensSpec, sensSpec.max or 10, 5) --[[@as number]]
    check(approx(maxSens, sensSpec.max or 10, 1e-6), "log dial clamps at max")

    check(SensorTuning.step(heatSpec, false, 1) == true, "toggle dial flips false -> true")
    check(SensorTuning.position(heatSpec, true) == 1 and SensorTuning.position(heatSpec, false) == 0,
        "toggle dial position returns 1/0")

    local upScan = SensorTuning.step(scanSpec, 3.0, 1) --[[@as number]]
    check(approx(upScan, 3.5, 1e-6), "linear dial steps by spec.step")
    local posScan = SensorTuning.position(scanSpec, scanSpec.min or 0.5)
    check(approx(posScan, 0.0, 1e-6), "slider position at min is 0.0")
    check(approx(SensorTuning.logBar(100, 0, 4), 0.5, 1e-6), "logBar(100, 0, 4) == 0.5")
    check(SensorTuning.logBar(0, 0, 4) == 0, "logBar handles non-positive values safely")
end

-- ============================================================================
print("Test 3: SensorSystem ECS update and SensorPicture build + ghost memory")
-- ============================================================================
do
    local observer = combat.makeMockShip({ name = "Observer", pos = { x = 0, y = 0, z = 0 }, radius = 0.005 })
    local sensorComp = SensorComponents.Sensor(SensorModel.copyDials(SensorModel.hulls.frigate))
    observer:add(sensorComp)

    local contact = combat.makeMockShip({ name = "Bandit", pos = { x = 0, y = 0, z = 0.5 }, radius = 0.002 })
    local sigComp = SensorComponents.SensorSignature({ kind = "ship", label = "Ship", name = "Bandit", mw = 50, radius = 20 })
    contact:add(sigComp)

    -- Update SensorSystem so observer evaluates contact at 0.5 GU (5 km)
    SensorSystem:update(0.5)
    local fwd = Vec3f(0, 0, 1)
    local right = Vec3f(1, 0, 0)
    local up = Vec3f(0, 1, 0)

    local pic = SensorPicture.build(sensorComp, fwd, right, up)
    check(#pic.objects >= 1, string.format("SensorPicture reports %d contact(s)", #pic.objects))
    local found = nil
    for _, c in ipairs(pic.objects) do
        if c.object.name == "Bandit" then found = c end
    end
    check(found ~= nil and found.reading.tier >= 2, "Bandit at 5km is detected and classed in SensorPicture")
    check(found ~= nil and approx(found.bearing, 0, 1e-3) and approx(found.elevation, 0, 1e-3),
        "Bandit directly ahead has 0 bearing and 0 elevation")

    -- Reuse pooled `out` table
    local pic2 = SensorPicture.build(sensorComp, fwd, right, up, pic)
    check(pic2 == pic, "SensorPicture.build reuses provided out table in place")

    -- Move contact far away (1000 GU = 10,000 km) so it becomes a ghost
    local rbComp = assert(contact:get(combat.PhysicsComponents.RigidBody))
    rbComp:getRigidBody():setPos(Position(0, 0, 1000))
    SensorSystem:update(0.5)
    local picGhost = SensorPicture.build(sensorComp, fwd, right, up)
    local ghostFound = nil
    for _, c in ipairs(picGhost.objects) do
        if c.object.name == "Bandit" then ghostFound = c end
    end
    check(ghostFound ~= nil and ghostFound.ghost == true and ghostFound.known >= 2,
        "lost previously classed contact appears as ghost in SensorPicture")

    combat.Registry:destroyEntity(observer, Enums.Registry.EntityDestroyMode.DestroyChildren)
    combat.Registry:destroyEntity(contact, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

-- ============================================================================
print("Test 4: MeridianSensors reset/init and PirateIntel trails & leads")
-- ============================================================================
do
    MeridianSensors:reset()
    check(MeridianSensors.lastPicture == nil and MeridianSensors.lastShipId == nil,
        "MeridianSensors:reset clears cached picture and ship id")

    -- PirateIntel trails, leads, and bought tips
    PirateIntel:reset()
    PlayerWallet:reset()
    PlayerWallet:add(100000, "test")

    local hideoutEntity = combat.makeMockShip({ name = "Hideout", pos = { x = 50, y = 0, z = 0 } })
    local hideoutDock = {
        key = "sys1:hideout_a",
        label = "Black Maw",
        hideout = true,
        revealed = false,
        entity = hideoutEntity,
        position = Position(50, 0, 0),
    }
    local pirateShip = combat.makeMockShip({ name = "Raider", pos = { x = 10, y = 0, z = 0 } })
    local pirateBody = pirateShip:get(combat.PhysicsComponents.RigidBody):getRigidBody()
    local playerShip = combat.makeMockShip({ name = "Player", pos = { x = 10.1, y = 0, z = 0 } })

    local mockGame = combat.makeMockGame({ seed = 77, simTime = 100, playerShip = playerShip })
    local extGame = mockGame --[[@as Meridian]]
    local mockNpcs = {
        places = { docks = { hideoutDock } },
        records = {
            {
                dead = false,
                faction = Factions.Pirate,
                role = "pirateMerchant",
                body = pirateBody,
                pilot = { docked = false, getActivity = function() return "Hauling plunder" end },
            },
        },
    }
    extGame.npcs = mockNpcs --[[@as NpcSystem]]
    ---@param _self Meridian
    ---@param _stat string
    ---@param fb number
    ---@return number
    extGame.fitStat = function(_self, _stat, fb) return fb end
    extGame.currentHostility = function() return "Lawless", 5 end

    check(PirateIntel.hiddenHideout(mockGame --[[@as Meridian]]) == hideoutDock,
        "PirateIntel.hiddenHideout finds unrevealed hideout")

    -- Drop an ion crumb and verify visibility + expiry
    PirateIntel:update(mockGame --[[@as Meridian]], 1.0)
    check(#PirateIntel.crumbs == 1, "PirateIntel:update drops ion crumb for active pirate hauler")
    local vis = PirateIntel:visibleCrumbs(mockGame --[[@as Meridian]], Position(10.1, 0, 0))
    check(#vis == 1, "visibleCrumbs detects nearby ion trail")

    mockGame.simTime = 100 + Config.game.sensors.trails.life + 10
    PirateIntel.dropTimer = 999
    PirateIntel:update(mockGame --[[@as Meridian]], 0.1)
    check(#PirateIntel.crumbs == 0, "expired ion crumbs are pruned")

    -- Add lead, narrow it, verify contacts, and buy tip
    PirateIntel:addLead(mockGame --[[@as Meridian]], hideoutDock --[[@as StationDock]], 20.0, "scan")
    check(PirateIntel.leads[hideoutDock.key] ~= nil and approx(PirateIntel.leads[hideoutDock.key].sigma, 20.0, 1e-6),
        "addLead stores hideout uncertainty sphere")
    PirateIntel:addLead(mockGame --[[@as Meridian]], hideoutDock --[[@as StationDock]], 30.0, "worse")
    check(approx(PirateIntel.leads[hideoutDock.key].sigma, 20.0, 1e-6),
        "wider lead does not overwrite narrower lead")
    PirateIntel:addLead(mockGame --[[@as Meridian]], hideoutDock --[[@as StationDock]], 10.0, "better")
    check(approx(PirateIntel.leads[hideoutDock.key].sigma, 10.0, 1e-6),
        "narrower lead tightens uncertainty sphere")

    local contacts = PirateIntel:contacts(mockGame --[[@as Meridian]])
    check(#contacts == 1 and contacts[1].hideoutLead == true, "PirateIntel:contacts exposes active hideout lead")

    local bought, tipMsg = PirateIntel:buyTip(mockGame --[[@as Meridian]], nil)
    check(bought == true and tipMsg ~= "", "PirateIntel:buyTip succeeds in high-hostility system")

    PirateIntel:clearLead(hideoutDock.key)
    check(#PirateIntel:contacts(mockGame --[[@as Meridian]]) == 0, "clearLead removes hideout lead contact")

    combat.Registry:destroyEntity(hideoutEntity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    combat.Registry:destroyEntity(pirateShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
    combat.Registry:destroyEntity(playerShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

-- ============================================================================
print("Test 5: MeridianSensors live surroundings, cloaked pulse break, and scan emissions")
-- ============================================================================
do
    MeridianSensors:reset()
    SignalTracker:reset()

    local playerShip = combat.makeMockShip({ name = "Player", pos = { x = 0, y = 0, z = 0 }, radius = 0.005 })
    local playerRb = assert(playerShip:get(combat.PhysicsComponents.RigidBody)):getRigidBody()
    local playerRbExt = playerRb --[[@as { getBoundingRadiusCompound?: fun(): number }]]
    if not playerRbExt.getBoundingRadiusCompound then
        playerRbExt.getBoundingRadiusCompound = function() return 0.005 end
    end
    local hostileShip = combat.makeMockShip({ name = "Pirate", pos = { x = 1, y = 0, z = 0 }, radius = 0.003 })
    local hostileRb = assert(hostileShip:get(combat.PhysicsComponents.RigidBody)):getRigidBody()

    local pushedActions = {} ---@type NpcAction[]
    local setCloakCalls = {} ---@type boolean[]
    local notifications = {} ---@type string[]
    local mockHud = {
        update = function() end,
        setFocused = function() end,
    }
    MeridianSensors.hud = mockHud --[[@as UIComponentSensorHud]]
    MeridianSensors.managedByScenario = false

    local mockGame = combat.makeMockGame({ seed = 91, simTime = 50, playerShip = playerShip })
    local extGame = mockGame --[[@as Meridian]]
    extGame.cloak = { charge = Config.game.cloak.maxCharge, active = false }
    extGame.shipPosition = function()
        return playerRb:getPos()
    end
    ---@param self Meridian
    ---@param active boolean
    extGame.setCloak = function(self, active)
        if active and MeridianSensors:isCloakLocked() then return end
        setCloakCalls[#setCloakCalls + 1] = active
        self.cloak.active = active
    end
    ---@param _self Meridian
    ---@param msg string
    extGame.notify = function(_self, msg)
        notifications[#notifications + 1] = msg
    end
    ---@param _self Meridian
    ---@param _stat string
    ---@param fb number
    ---@return number
    extGame.fitStat = function(_self, _stat, fb) return fb end
    local mockNpcs = {
        records = {
            {
                dead = false,
                faction = Factions.Pirate,
                body = hostileRb,
                pilot = {
                    stats = { detectRange = 10 },
                    ---@param _self { stats: { detectRange: number } }
                    ---@param action NpcAction
                    pushAction = function(_self, action)
                        pushedActions[#pushedActions + 1] = action
                    end,
                },
            },
        },
        mapEntries = function() return {} end,
        isFighting = function() return false end,
    }
    extGame.npcs = mockNpcs --[[@as NpcSystem]]

    local savedZones = ResourceZones.zones
    local savedSites = SalvageSites.sites

    ---@type SalvageSite
    local testSite = {
        archetype = "wreck",
        archetypeLabel = "Ship Wreckage",
        tier = 1,
        name = "Test Wreck",
        position = { x = 0, y = 0, z = 0 },
        cleared = false,
        discovered = true,
        loudness = 0.5,
        seed = 1,
        key = "1:1",
        hulks = {},
        caches = {},
    }
    ---@type ResourceZone
    local testGasZone = {
        id = 1,
        key = "1:1",
        systemId = 1,
        seed = 1,
        kind = "gas",
        name = "Test Nebula",
        typeName = "Ion Cloud",
        baseSeed = 1,
        gen = 1,
        primaryItem = "Hydrogen",
        color = { 0.4, 0.7, 1.0 },
        position = { x = 0, y = 0, z = 0 },
        baseRadius = 10,
        radius = 10,
        currentRadius = 10,
        targetRadius = 10,
        gasStage = 0,
        harvestPulse = 0,
        coreRadius = 3,
        capacity = 100,
        remaining = 100,
        discovered = true,
        loudness = 0.5,
    }
    ---@type ResourceZone
    local testRadZone = {
        id = 2,
        key = "1:2",
        systemId = 1,
        seed = 2,
        kind = "radiation",
        name = "Test Radiation",
        typeName = "Pulsar Vent",
        baseSeed = 2,
        gen = 1,
        primaryItem = "Flux",
        color = { 1.0, 0.5, 0.2 },
        position = { x = 0, y = 0, z = 0 },
        baseRadius = 5,
        radius = 5,
        currentRadius = 5,
        targetRadius = 5,
        gasStage = 0,
        harvestPulse = 0,
        coreRadius = 1,
        capacity = 100,
        remaining = 100,
        discovered = true,
        loudness = 0.8,
    }

    -- 1. Open space -> "open"
    ResourceZones.zones = {}
    SalvageSites.sites = {}
    MeridianSensors:update(extGame, 0.1)
    local sensor = assert(playerShip:get(SensorComponents.Sensor))
    check(sensor:getSurroundings() == "open", "clear space sets sensor surroundings to open")

    -- 2. Salvage site proximity -> "debris"
    SalvageSites.sites = { testSite }
    MeridianSensors:update(extGame, 0.1)
    check(sensor:getSurroundings() == "debris", "salvage site proximity sets surroundings to debris")

    -- 3. Gas zone overrides debris -> "nebula"
    ResourceZones.zones = { testGasZone }
    MeridianSensors:update(extGame, 0.1)
    check(sensor:getSurroundings() == "nebula", "gas zone sets surroundings to nebula and overrides debris")

    -- 4. Radiation zone overrides nebula and debris -> "radiation"
    ResourceZones.zones = { testGasZone, testRadZone }
    MeridianSensors:update(extGame, 0.1)
    check(sensor:getSurroundings() == "radiation", "radiation zone overrides nebula and debris")

    -- 5. Leaving all zones returns to "open"
    playerRb:setPos(Position(500, 0, 0))
    MeridianSensors:update(extGame, 0.1)
    check(sensor:getSurroundings() == "open", "leaving hazard zones returns surroundings to open")

    -- 6. Scenario override guard preserves surroundings
    sensor:setSurroundings("nebula")
    MeridianSensors.managedByScenario = true
    MeridianSensors:update(extGame, 0.1)
    check(sensor:getSurroundings() == "nebula", "managedByScenario preserves scenario-controlled surroundings")
    MeridianSensors.managedByScenario = false

    -- 7. Active scan emission priority overrides cloak suppression
    playerRb:setPos(Position(0, 0, 0))
    ResourceZones.zones = {}
    SalvageSites.sites = {}
    extGame.cloak.active = true
    SignalTracker.scanning = false
    MeridianSensors:update(extGame, 0.1)
    local baseOwnMw = assert(MeridianSensors.baseDials).ownMw
    check(approx(sensor:getDials().ownMw, baseOwnMw * 0.08, 1e-4),
        "cloaked non-scanning ship uses 0.08x ownMw")
    SignalTracker.scanning = true
    MeridianSensors:update(extGame, 0.1)
    check(approx(sensor:getDials().ownMw, baseOwnMw * 3.5, 1e-4),
        "active scanning while cloaked raises ownMw to 3.5x")
    SignalTracker.scanning = false

    -- 8. Cloaked SensorPulse disengages cloak before alert, locks re-cloak, and triggers hostile Attack
    extGame.cloak.active = true
    pulsePressed = true
    MeridianSensors:handleInput(extGame, 0.1)
    check(extGame.cloak.active == false and #setCloakCalls == 1 and setCloakCalls[1] == false,
        "cloaked SensorPulse calls setCloak(false) and disengages cloak")
    check(#pushedActions == 1,
        string.format("nearby hostile pushes Attack action after cloaked pulse (count=%d)", #pushedActions))
    check(MeridianSensors:isCloakLocked(),
        "cloaked pulse engages brief cloak lockout window")
    extGame:setCloak(true)
    check(extGame.cloak.active == false,
        "re-cloak is blocked while pulse cloak lockout is active")
    check(#notifications > 0 and notifications[#notifications]:find("Cloak broken", 1, true) ~= nil,
        "pulse notification reflects actual cloak break")

    -- 9. Pulse exposure timer clears on dock and on reset
    extGame.docked = {
        entity = playerShip,
        key = "sys1:station",
        label = "Station",
        position = Position(0, 0, 0),
        radius = 1,
        faction = Factions.Player,
    }
    MeridianSensors:update(extGame, 0.1)
    check(not MeridianSensors:isCloakLocked(), "docking clears pulse exposure timer")
    extGame.docked = nil

    MeridianSensors.pulseExposureTimer = 2.0
    MeridianSensors:reset()
    check(MeridianSensors.pulseExposureTimer == 0 and not MeridianSensors:isCloakLocked(),
        "MeridianSensors:reset clears pulseExposureTimer")

    ResourceZones.zones = savedZones
    SalvageSites.sites = savedSites
    SignalTracker:reset()
    combat.Registry:destroyEntity(hostileShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
    combat.Registry:destroyEntity(playerShip, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

print(string.format("\ntest-sensors-and-signatures: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
