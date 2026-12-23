--[[----------------------------------------------------------------------------
  test-exploration-sites-and-hazards: headless LuaJIT domain test suite covering:
    1. Modules.Exploration.Managers.SalvageSites: system generation, discovery,
       hulk stripping cycles, cargo cache unlocking, and persistence round-trip.
    2. Modules.Exploration.Managers.UnstableAnomalies: system generation,
       discovery, analysis, stability decay & collapse timers, collapsed entry
       refusal, and save/restore.
    3. Modules.Exploration.Managers.ResourceZones: gas & radiation zone
       generation, discovery, active zone detection, harvesting & depletion
       stage contraction, and save/restore.
    4. Modules.Exploration.Managers.StarHazard: heatAt curve, keepOut clamping,
       shield drain before hull burn, and docked/god-mode bypass.
    5. Modules.Sensors.SignalTracker: observe, uncertainty sigma refinement via
       scans & pulses, triangulation, identification, and reset.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-exploration%-sites%-and%-hazards%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

local HeadlessEnv = require("lib.headless_env")
local Registry = env.Registry
local Entity = env.Entity
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = env.PhysicsComponents

-- Preload light FeedbackCue stub so exploration managers run cleanly headless
HeadlessEnv.setPreload("Shared.Audio.FeedbackCue", function()
    return { emit = function() end }
end)

local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
local UnstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local SignalTracker = require("Modules.Sensors.SignalTracker")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

local galaxy = GalaxyGenerator:generate(
    707,
    { position = Position(0, 0, 0), name = "ExploreHome" },
    ScaleConfig.universe,
    Config.game.galaxy
)

---@param ship Entity
---@param seed integer
---@return HeadlessMockGame
local function makeExploreGame(ship, seed)
    local game = env.makeMockGame({ playerShip = ship, seed = seed, currentSystemId = 1 })
    rawset(game, "galaxy", galaxy)
    rawset(game, "isTravelGame", function() return true end)
    ---@param _ HeadlessMockGame
    ---@param _key string
    ---@param defaultVal? number
    ---@return number
    rawset(game, "fitStat", function(_, _key, defaultVal) return defaultVal or 1 end)
    rawset(game, "currentHostility", function() return nil, 3 end)
    rawset(game, "releaseTarget", function() end)
    rawset(game, "spawnDrop", function() end)
    rawset(game, "sensorRange", function() return 500 end)
    ---@param self HeadlessMockGame
    ---@param gate { destination?: { id?: integer } }|nil
    rawset(game, "startJump", function(self, gate)
        rawset(self, "_jumpedTo", gate and gate.destination and gate.destination.id or nil)
    end)
    return game
end

local rng = HeadlessEnv.createRNG(707)
local _ = rng:getUniform()

--------------------------------------------------------------------------------
-- 1. SalvageSites: discovery, stripping cycles, cache unlocking, save/restore
--------------------------------------------------------------------------------
print("Test 1: SalvageSites discovery, stripping cycles, and cache unlocking")
do
    local ship = env.makeMockShip({ name = "SalvagerShip", pos = { x = 0, y = 0, z = 0 } })
    local game = makeExploreGame(ship, 711)
    HeadlessEnv.setGlobal("Meridian", game)
    PlayerCargo:reset()
    SalvageSites:reset()

    SalvageSites:enterSystem(game --[[@as Meridian]])
    check(#SalvageSites.sites >= 1,
        string.format("SalvageSites:enterSystem generated %d sites", #SalvageSites.sites))

    local site = SalvageSites.sites[1]
    check(site ~= nil and not site.discovered, "new salvage site starts undiscovered")

    if site then
        -- Discover site
        SalvageSites:discoverSite(site, game --[[@as Meridian]], false)
        check(site.discovered == true, "SalvageSites:discoverSite marks site discovered")

        -- Ensure site has a hulk and cache ready to exercise
        local hulk = site.hulks[1]
        check(hulk ~= nil and hulk.charges >= 1, "salvage site contains at least one strippable hulk")
        if hulk then
            hulk.site = site
            local startCharges = hulk.charges
            local ok = SalvageSites:salvageCycle(game --[[@as Meridian]], hulk, 1)
            check(ok and hulk.charges == startCharges - 1,
                string.format("salvageCycle decrements hulk charges (%d -> %d)", startCharges, hulk.charges))

            -- Strip remaining charges to deplete hulk
            while hulk.charges > 0 do
                SalvageSites:salvageCycle(game --[[@as Meridian]], hulk, 1)
            end
            check(hulk.charges == 0, "hulk reaches 0 charges after stripping all cycles")
            check(not SalvageSites:salvageCycle(game --[[@as Meridian]], hulk, 1),
                "salvageCycle refuses already-depleted hulk")
        end

        -- Open cargo cache
        local cache = site.caches[1]
        if cache then
            cache.site = site
            check(not cache.opened, "cargo cache starts locked/unopened")
            SalvageSites:openCache(cache, game --[[@as Meridian]])
            check(cache.opened == true, "openCache unlocks cargo cache and awards loot")
        end

        -- Save / restore persistence
        local saved = SalvageSites:save()
        SalvageSites:reset()
        check(next(SalvageSites.persisted) == nil, "SalvageSites:reset clears persisted state")
        SalvageSites:restore(saved)
        local restoredSite = SalvageSites.persisted[site.key] --[[@as { discovered?: boolean }|nil]]
        check(restoredSite ~= nil and restoredSite.discovered == true,
            "SalvageSites:restore recovers discovered site persistence")
    end

    SalvageSites:clear()
    HeadlessEnv.setGlobal("Meridian", nil)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 2. UnstableAnomalies: discovery, analysis, collapse timer, entry refusal
--------------------------------------------------------------------------------
print("Test 2: UnstableAnomalies signature detection, analysis, and collapse timers")
do
    local ship = env.makeMockShip({ name = "AnomalyExplorer", pos = { x = 0, y = 0, z = 0 } })
    local game = makeExploreGame(ship, 722)
    HeadlessEnv.setGlobal("Meridian", game)
    UnstableAnomalies:reset()

    UnstableAnomalies:enterSystem(game --[[@as Meridian]])
    check(#UnstableAnomalies.anomalies >= 1,
        string.format("UnstableAnomalies:enterSystem spawned %d anomaly(ies)", #UnstableAnomalies.anomalies))

    local anom = UnstableAnomalies.anomalies[1]
    if anom then
        check(not anom.discovered and not anom.analysed and not anom.collapsed,
            "fresh anomaly starts undiscovered, unanalysed, and uncollapsed")

        -- Discover & analyse
        UnstableAnomalies:discover(anom, game --[[@as Meridian]], false)
        check(anom.discovered == true, "UnstableAnomalies:discover charts anomaly")

        local readout = UnstableAnomalies:analyse(anom, game --[[@as Meridian]])
        check(anom.analysed == true and type(readout) == "table" and #readout >= 1,
            "UnstableAnomalies:analyse marks anomaly analysed and returns readout lines")

        -- Enter while open
        local entered = UnstableAnomalies:enter(game --[[@as Meridian]], anom)
        check(entered and rawget(game, "_jumpedTo") == anom.destId,
            "UnstableAnomalies:enter triggers jump to linked destination system")

        -- Stability decay & collapse timer
        anom.remaining = 2.0
        UnstableAnomalies:update(game --[[@as Meridian]], 1.0)
        check(not anom.collapsed and anom.remaining <= 1.01, "update ticks down anomaly stability timer")
        UnstableAnomalies:update(game --[[@as Meridian]], 2.0)
        check(anom.collapsed == true, "anomaly collapses when remaining time reaches 0")
        check(not UnstableAnomalies:enter(game --[[@as Meridian]], anom),
            "collapsed anomaly refuses entry")

        -- Save / restore
        local saved = UnstableAnomalies:save()
        UnstableAnomalies:reset()
        UnstableAnomalies:restore(saved)
        local p = UnstableAnomalies.persisted[anom.key]
        check(p ~= nil and p.collapsed == true and p.discovered == true and p.analysed == true,
            "UnstableAnomalies:restore recovers collapsed/discovered/analysed state")
    end

    UnstableAnomalies:clear()
    HeadlessEnv.setGlobal("Meridian", nil)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 3. ResourceZones: generation, discovery, harvesting & depletion contraction
--------------------------------------------------------------------------------
print("Test 3: ResourceZones generation, active zone detection, and harvesting")
do
    local ship = env.makeMockShip({ name = "GasHarvester", pos = { x = 0, y = 0, z = 0 } })
    local game = makeExploreGame(ship, 733)
    HeadlessEnv.setGlobal("Meridian", game)
    PlayerCargo:reset()
    ResourceZones:reset()

    ResourceZones:enterSystem(game --[[@as Meridian]])
    check(#ResourceZones.zones >= 1,
        string.format("ResourceZones:enterSystem generated %d resource zones", #ResourceZones.zones))

    ---@type ResourceZone|nil
    local gasZone = nil
    for _, z in ipairs(ResourceZones.zones) do
        if z.kind == "gas" then gasZone = z break end
    end
    check(gasZone ~= nil, "system contains at least one gas resource zone")

    if gasZone then
        ResourceZones:discoverZone(gasZone, game --[[@as Meridian]], false)
        check(gasZone.discovered == true, "ResourceZones:discoverZone marks zone discovered")

        local inside, depth = ResourceZones:activeGasZone(
            Position(gasZone.position.x, gasZone.position.y, gasZone.position.z)
        )
        check(inside == gasZone and depth > 0.9, "activeGasZone detects ship at cloud core with high depth")

        local startRem = gasZone.remaining
        local ok, taken = ResourceZones:scoopCycle(game --[[@as Meridian]], gasZone, 5)
        check(ok and taken ~= nil and taken >= 1 and gasZone.remaining < startRem,
            string.format("scoopCycle harvests gas (%d taken, %.0f remaining)", taken or 0, gasZone.remaining))

        -- Deplete below 25% to verify gas stage contraction
        gasZone.remaining = math.max(1, math.floor(gasZone.capacity * 0.20))
        ResourceZones:scoopCycle(game --[[@as Meridian]], gasZone, 1)
        check(gasZone.gasStage >= 3 and gasZone.targetRadius < gasZone.baseRadius,
            string.format("depletion contracts gas cloud (stage=%d, targetR=%.2f < baseR=%.2f)",
                gasZone.gasStage, gasZone.targetRadius, gasZone.baseRadius))

        -- Save / restore
        local saved = ResourceZones:save()
        ResourceZones:reset()
        ResourceZones:restore(saved)
        local p = ResourceZones.persisted[gasZone.key]
        check(p ~= nil and p.discovered == true, "ResourceZones:restore recovers persisted zone state")
    end

    ResourceZones:clear()
    HeadlessEnv.setGlobal("Meridian", nil)
    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 4. StarHazard: heatAt, keepOut, shield drain then hull burn
--------------------------------------------------------------------------------
print("Test 4: StarHazard heat curve, keepOut clamping, and damage order")
do
    local star = Entity.Create("TestStar", PhysicsComponents.Transform())
    local starTr = assert(star:get(PhysicsComponents.Transform)) --[[@as TransformComponent]]
    starTr:setPos(Position(0, 0, 0))
    starTr:setScale(10.0) -- star radius = 10 GU

    local ship = env.makeMockShip({
        name = "StarTester", pos = { x = 500, y = 0, z = 0 }, health = 500, shield = 100,
    })
    local game = makeExploreGame(ship, 744)
    game.starEntity = star

    local cfg = Config.game.starHazard
    local outerDist = 10.0 * cfg.outer
    local innerDist = 10.0 * cfg.inner
    local midDist = (outerDist + innerDist) * 0.5

    local heatFar = StarHazard.heatAt(game --[[@as Meridian]], Position(outerDist + 5, 0, 0))
    local heatMid = StarHazard.heatAt(game --[[@as Meridian]], Position(midDist, 0, 0))
    local heatNear = StarHazard.heatAt(game --[[@as Meridian]], Position(innerDist * 0.8, 0, 0))
    check(heatFar == 0, "StarHazard.heatAt is 0 outside outer radius")
    check(heatMid > 0 and heatMid < 1, string.format("StarHazard.heatAt ramps smoothly inside hazard (%.3f)", heatMid))
    check(heatNear == 1, "StarHazard.heatAt saturates at 1.0 inside inner radius")

    -- keepOut pushes inner point outside keep-out boundary and preserves safe point
    local pushed = StarHazard.keepOut(game --[[@as Meridian]], { x = 5, y = 0, z = 0 })
    local pushedDist = math.sqrt(pushed.x * pushed.x + pushed.y * pushed.y + pushed.z * pushed.z)
    check(pushedDist >= outerDist * 1.25, "StarHazard.keepOut pushes point outside star keep-out zone")
    local safe = StarHazard.keepOut(game --[[@as Meridian]], { x = outerDist * 3, y = 0, z = 0 })
    check(safe.x == outerDist * 3, "StarHazard.keepOut leaves already-safe point unchanged")

    -- Damage order: shields drain first, then hull burns
    local rbComp = assert(ship:get(PhysicsComponents.RigidBody)) --[[@as RigidBodyComponent]]
    local rb = rbComp:getRigidBody()
    rb:setPos(Position(innerDist * 0.9, 0, 0))
    local defComp = assert(ship:get(ConstructComponents.Defense))
    local healthComp = assert(ship:get(CoreComponents.Health))
    defComp:setCurrentShield(10)
    healthComp:setCurrentHealth(500)

    StarHazard:update(game --[[@as Meridian]], 0.5)
    check(defComp:getCurrentShield() < 10 and healthComp:getCurrentHealth() == 500,
        "StarHazard drains shields before touching hull")

    defComp:setCurrentShield(0)
    StarHazard:update(game --[[@as Meridian]], 0.5)
    check(healthComp:getCurrentHealth() < 500, "StarHazard burns hull once shields are depleted")

    -- Docked bypass
    local hpBefore = healthComp:getCurrentHealth()
    game.docked = true
    StarHazard:update(game --[[@as Meridian]], 1.0)
    check(healthComp:getCurrentHealth() == hpBefore and StarHazard.heat == 0,
        "StarHazard skips damage when player is docked")

    Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(star, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 5. SignalTracker: observation, scan/pulse refinement, and reset
--------------------------------------------------------------------------------
print("Test 5: SignalTracker observation, uncertainty refinement, and pulse")
do
    SignalTracker:reset()

    local playerShip = env.makeMockShip({ name = "SensorShip", pos = { x = 0, y = 0, z = 0 } })
    local targetEnt = env.makeMockShip({ name = "MysterySignal", pos = { x = 100, y = 0, z = 0 } })
    local game = makeExploreGame(playerShip, 755)
    game.simTime = 10.0

    local mockSubject = { discovered = false }
    local _, track = SignalTracker:observe({
        key = "salvage:1:1",
        kind = "salvage",
        entity = targetEnt,
        subject = mockSubject --[[@as SalvageSite]],
        pos = { x = 100, y = 0, z = 0 },
        here = Position(0, 0, 0),
        noise = 20.0,
        identifyAt = 30.0,
        seed = 12345,
        label = "Salvage Signal",
        loudness = 0.8,
        now = 10.0,
    })

    check(track ~= nil and track.sigma == 20.0, "SignalTracker:observe creates track with passive sigma")
    local est = SignalTracker.estimateOf(track)
    check(est ~= nil and (est.x ~= 100 or est.z ~= 0),
        "SignalTracker.estimateOf offsets unidentified signal by uncertainty")

    -- Fire a sensor pulse to narrow uncertainty
    local pulsed = SignalTracker:pulse(game --[[@as Meridian]])
    check(pulsed == true, "SignalTracker:pulse fires when ready")
    check(track.sigma < 20.0, string.format("sensor pulse narrows track sigma (%.2f < 20.0)", track.sigma))

    -- Second immediate pulse is gated by cooldown
    check(not SignalTracker:pulse(game --[[@as Meridian]]), "sensor pulse is gated by cooldown")
    check(SignalTracker:pulseWait(game.simTime) > 0, "pulseWait reports remaining cooldown seconds")

    -- Triangulation: move ship, refresh observation, and fire second pulse after cooldown
    local sigmaAfterFirst = track.sigma
    game.simTime = game.simTime + SignalTracker:pulseWait(game.simTime) + 1.0
    local vantage2 = Position(0, 0, 80)
    assert(playerShip:get(PhysicsComponents.RigidBody)):getRigidBody():setPos(vantage2)
    SignalTracker:observe({
        key = "salvage:1:1",
        kind = "salvage",
        entity = targetEnt,
        subject = mockSubject --[[@as SalvageSite]],
        pos = { x = 100, y = 0, z = 0 },
        here = vantage2,
        noise = 20.0,
        identifyAt = 30.0,
        seed = 12345,
        label = "Salvage Signal",
        loudness = 0.8,
        now = game.simTime,
    })
    check(SignalTracker:pulse(game --[[@as Meridian]]), "second sensor pulse fires from offset vantage")
    check(track.sigma < sigmaAfterFirst,
        string.format("second pulse further tightens sigma (%.2f < %.2f)", track.sigma, sigmaAfterFirst))

    SignalTracker:reset()
    check(SignalTracker:get("salvage:1:1") == nil, "SignalTracker:reset clears all tracks")

    Registry:destroyEntity(playerShip, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    Registry:destroyEntity(targetEnt, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

print(string.format("\ntest-exploration-sites-and-hazards: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
