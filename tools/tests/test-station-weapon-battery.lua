--[[----------------------------------------------------------------------------
  test-station-weapon-battery: headless LuaJIT test verifying:
    1. SpaceStationEntity attaches Constructs.Targetable and turretHardpoints.
    2. Meridian:spawnStations attaches a WeaponBattery per spawned station via
       WeaponCombatSystem:addBattery, sets team & hostileTeams from Polities,
       and scales turret count by stationArchetype and systemHostility.
    3. Hostile Targetable ships near a station trigger target acquisition,
       turret tracking, and weapon firing through WeaponCombatSystem.
    4. WeaponCombatSystem:clear() cleans up all station batteries cleanly.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-station%-weapon%-battery%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
local makeRigidBody = env.makeRigidBody

local Registry = env.Registry
local Entity = env.Entity
local CoreComponents = env.CoreComponents
local PhysicsComponents = env.PhysicsComponents
local ConstructComponents = env.ConstructComponents
local EconomyComponents = env.EconomyComponents
local SpaceStationEntity = require("Modules.Constructs.Entities.SpaceStationEntity")
local WeaponCombatSystem = require("Modules.Constructs.Systems.WeaponCombatSystem")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local Units = require("Shared.Units")
local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")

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

-- Mock physics world (clear LOS)
local mockWorld = env.makeMockPhysicsWorld()

--------------------------------------------------------------------------------
-- 1. SpaceStationEntity has Targetable and turretHardpoints
--------------------------------------------------------------------------------
print("Test 1: SpaceStationEntity components and hardpoints")
do
    local st = SpaceStationEntity(1234, {}, nil)
    local targetable = st:get(ConstructComponents.Targetable)
    check(targetable ~= nil, "SpaceStationEntity has Targetable component")
    assert(targetable)
    check(targetable:getTeam() == "neutral", "default station team is neutral")
    check(targetable:getSizeClass() == "capital", "default station sizeClass is capital")
    check(type(st.turretHardpoints) == "table" and #st.turretHardpoints >= 4,
        string.format("SpaceStationEntity defines %d turret hardpoints", #(st.turretHardpoints or {})))
    Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

--------------------------------------------------------------------------------
-- 2. Meridian:spawnStations registers WeaponBattery per station, scales turrets
--    by archetype & hostility, engages hostile ship, and clears cleanly
--------------------------------------------------------------------------------
print("Test 2: Meridian:spawnStations battery attachment, combat firing, and cleanup")
do
    local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
    local galaxy = GalaxyGenerator:generate(77, { position = Position(0, 0, 0), name = "Home" }, ScaleConfig.universe, Config.game.galaxy)
    Polities:generate(galaxy, 77, 1, 1)

    -- Attach WorldAndScene methods onto a mock Meridian class
    local MockMeridian = {}
    local mockDeps = {
        Registry = Registry,
        CoreComponents = CoreComponents,
        PhysicsComponents = PhysicsComponents,
        ConstructComponents = ConstructComponents,
        EconomyComponents = EconomyComponents,
        Polities = Polities,
        Factions = Factions,
        WeaponBattery = WeaponBattery,
        ---@class (exact) TestMockStationGenerator
        ---@field createStation fun(self: TestMockStationGenerator, seed: integer, cfg: { archetype?: string, position?: Position, scale?: number }): Entity
        StationGenerator = {
            ---@param _ TestMockStationGenerator
            ---@param seed integer
            ---@param cfg { archetype?: string, position?: Position, scale?: number }
            ---@return Entity
            createStation = function(_, seed, cfg)
                local st = SpaceStationEntity(seed, {}, nil)
                st.stationArchetype = cfg.archetype
                local rb = makeRigidBody(cfg.position, 9.5)
                rb:setScale(cfg.scale or 0.01)
                local rbCmp = assert(st:get(PhysicsComponents.RigidBody))
                rbCmp:setRigidBody(rb --[[@as RigidBody]])
                rawset(rbCmp, "toWorldScaled", function(_, p) return rb:toWorldScaled(p --[[@as Position]]) end)
                rawset(rbCmp, "getRadius", function() return rb:getBoundingRadius() end)
                return st
            end,
        },
        StationNames = {
            forStation = function(_, idx) return "Station " .. tostring(idx) end,
        },
        LunarOps = { at = function() return nil end },
        ProductionSystem = {
            standingCrew = function() return 3 end,
            assign = function() end,
        },
        StationTradeSystem = { stock = function() end },
        PlayerStations = { inSystem = function() return {} end },
    }
    local attachWorldAndScene = require("States.App.Meridian.WorldAndScene")
    attachWorldAndScene(MockMeridian --[[@as Meridian]], mockDeps)

    ---@param pos Position
    ---@return Entity
    local function makePlanet(pos)
        local e = Entity.Create("PlanetEntity")
        ---@param _ Entity
        ---@param cmp Component
        ---@return { getPos: fun(): Position, getScale: fun(): number }|nil
        e.get = function(_, cmp)
            if cmp == PhysicsComponents.Transform then
                return {
                    getPos = function() return pos end,
                    getScale = function() return 1.0 end,
                }
            end
            return nil
        end
        return e
    end

    local weaponCombat = WeaponCombatSystem(mockWorld --[[@as Physics]])
    local sysId = 1
    local owner = assert(Polities:ownerOf(sysId))
    local hostilityLevel = 1

    ---@class (exact) TestStationWithBattery : Entity
    ---@field weaponBattery WeaponBattery

    local game = setmetatable({
        cfg = { maxStations = 4, stationOrbitMult = 2.0, stationScale = 0.01 },
        galaxy = galaxy,
        currentSystemId = sysId,
        seed = 77,
        rng = RNG.Create(77),
        world = mockWorld,
        weaponCombat = weaponCombat,
        stations = {} --[[@as TestStationWithBattery[] ]],
        planets = {
            makePlanet(Position(0, 0, 0)),
            makePlanet(Position(50, 0, 0)),
            makePlanet(Position(100, 0, 0)),
            makePlanet(Position(150, 0, 0)),
        },
        labeledEntities = {},
        recordMoons = function() end,
        currentHostility = function() return nil, hostilityLevel end,
        systemOreIds = function() return {} end,
        systemHasHideout = function() return true end,
    }, { __index = MockMeridian })

    game:spawnStations()

    local batteries = weaponCombat:getBatteries()
    check(#game.stations == 4, string.format("spawned %d stations", #game.stations))
    check(#batteries == 4, string.format("registered %d station batteries in WeaponCombatSystem", #batteries))

    local hub = game.stations[1]
    local hideout = game.stations[4]
    check(hub.weaponBattery ~= nil and hub.weaponBattery.team == owner.id,
        string.format("tradeHub battery team matches system owner (%s)", tostring(hub.weaponBattery and hub.weaponBattery.team)))
    check(hideout.weaponBattery ~= nil and Factions.isPirate(hideout.weaponBattery.team),
        string.format("hideout battery team is local pirate clan (%s)", tostring(hideout.weaponBattery and hideout.weaponBattery.team)))

    local hubTurretsLow = hub.weaponBattery.mountCount

    -- Clean up and respawn at hostility 5 to verify turret count scales up
    weaponCombat:clear()
    check(#weaponCombat:getBatteries() == 0, "WeaponCombatSystem:clear removes all station batteries")
    for _, st in ipairs(game.stations) do
        Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end

    hostilityLevel = 5
    game:spawnStations()
    local hubHigh = game.stations[1]
    local hubTurretsHigh = hubHigh.weaponBattery.mountCount
    check(hubTurretsHigh > hubTurretsLow,
        string.format("station turret count scales with hostility (%d at H5 > %d at H1)", hubTurretsHigh, hubTurretsLow))

    -- Spawn a hostile pirate Targetable ship within weapon range of hubHigh
    local hubPos = hubHigh:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local pirateTeam = Factions.here(Factions.Pirate, sysId)
    local raider = Entity.Create("HostileRaider",
        PhysicsComponents.RigidBody(),
        CoreComponents.Health(500),
        ConstructComponents.Targetable(pirateTeam, "small"))
    local raiderRb = makeRigidBody(Position(hubPos.x + Units.km(2), hubPos.y, hubPos.z), 0.02)
    raider:get(PhysicsComponents.RigidBody):setRigidBody(raiderRb --[[@as RigidBody]])
    mockWorld.hitTargetBody = raiderRb

    local fired = false
    for _ = 1, 20 do
        weaponCombat:preUpdate(0.1)
        weaponCombat:update(0.1)
        if #hubHigh.weaponBattery.beams > 0 or #hubHigh.weaponBattery.projectiles > 0 then
            fired = true
            break
        end
        weaponCombat:postUpdate(0.1)
    end
    check(#hubHigh.weaponBattery.targetCandidates >= 1,
        string.format("station battery acquired hostile Targetable contact (%d candidates)", #hubHigh.weaponBattery.targetCandidates))
    check(hubHigh.weaponBattery.mountTargetByMount ~= nil and next(hubHigh.weaponBattery.mountTargetByMount) ~= nil,
        "station battery assigned targets to turret mounts")
    check(fired, "station WeaponBattery fired weapons at hostile ship")

    weaponCombat:clear()
    check(#weaponCombat:getBatteries() == 0, "WeaponCombatSystem:clear cleans up active combat batteries")
    Registry:destroyEntity(raider, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    for _, st in ipairs(game.stations) do
        Registry:destroyEntity(st, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

print(string.format("\ntest-station-weapon-battery: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
