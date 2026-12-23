-- Headless deterministic tests for navigation & gravity-well modules:
--   Modules.Navigation.Systems.JumpGateSystem
--   Modules.Navigation.Managers.JumpGateGenerator
--   Modules.Physics.Systems.GravityWellSystem
--   Modules.Navigation.Systems.GalaxyMap
--
-- Usage: luajit tools/tests/test-navigation-and-gravity-wells.lua

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-navigation%-and%-gravity%-wells%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessWorld = require("lib.headless-world")
HeadlessWorld.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })
require("Shared.Definitions")
local HeadlessEnv = require("lib.headless_env")

-- Stub UI / audio / model modules needed only for rendering or engine meshes
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return {
        play = function() end,
    }
end)

HeadlessEnv.setPreload("Shared.Gen.Models.PropModels", function()
    return {
        buildJumpGateModel = function()
            return {}, { mockFrame = true }
        end,
    }
end)

HeadlessEnv.setPreload("UI.DrawEx", function() return {} end)
HeadlessEnv.setPreload("UI.MapLabels", function() return {} end)
HeadlessEnv.setPreload("UI.MapFrame", function() return {} end)
HeadlessEnv.setPreload("UI.HmGui.Styles.EdgeStyle", function() return {} end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function()
    return {
        clearSearch = function() end,
        getText = function() return "" end,
    }
end)

local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Registry = require("Core.ECS.Registry")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

local origPosition = Position
---@class (exact) NavPosition
---@field x number
---@field y number
---@field z number
---@field distance fun(self: NavPosition, other: NavPosition): number
local NavPosMethods = {}

---@param self NavPosition
---@param other NavPosition
---@return number
function NavPosMethods:distance(other)
    local dx = self.x - other.x
    local dy = self.y - other.y
    local dz = self.z - other.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local NavPosMt = { __index = NavPosMethods }

HeadlessEnv.setGlobal("Position", function(x, y, z)
    local p = origPosition(x, y, z)
    if not getmetatable(p) then
        setmetatable(p, NavPosMt)
    elseif not p.distance then
        p.distance = NavPosMethods.distance
    end
    return p
end)

-- Minimal headless RigidBody mock supporting position, scale, rotation, bounding radius, and forces
---@class (exact) NavMockBody
---@field _pos Position
---@field _scale number
---@field _rot Quat|nil
---@field _kinematic boolean
---@field _radius number
---@field forces Vec3f[]
---@field getPos fun(self: NavMockBody): Position
---@field setPos fun(self: NavMockBody, p: Position)
---@field setKinematic fun(self: NavMockBody, k: boolean)
---@field setScale fun(self: NavMockBody, s: number)
---@field setRot fun(self: NavMockBody, r: Quat)
---@field getBoundingRadius fun(self: NavMockBody): number
---@field applyForce fun(self: NavMockBody, f: Vec3f)
local NavMockBodyMethods = {}
local NavMockBodyMt = { __index = NavMockBodyMethods }

---@param pos Position|nil
---@param radius number|nil
---@return NavMockBody
local function makeBody(pos, radius)
    local p = pos or Position(0, 0, 0)
    return setmetatable({
        _pos = Position(p.x, p.y, p.z),
        _scale = radius or 1,
        _rot = nil,
        _kinematic = false,
        _radius = radius or 1,
        forces = {},
    }, NavMockBodyMt) --[[@as NavMockBody]]
end

---@param self NavMockBody
---@return Position
function NavMockBodyMethods:getPos()
    return self._pos
end

---@param self NavMockBody
---@param p Position
function NavMockBodyMethods:setPos(p)
    self._pos = Position(p.x, p.y, p.z)
end

---@param self NavMockBody
---@param k boolean
function NavMockBodyMethods:setKinematic(k)
    self._kinematic = k
end

---@param self NavMockBody
---@param s number
function NavMockBodyMethods:setScale(s)
    self._scale = s
end

---@param self NavMockBody
---@param r Quat
function NavMockBodyMethods:setRot(r)
    self._rot = r
end

---@param self NavMockBody
---@return number
function NavMockBodyMethods:getBoundingRadius()
    return self._radius
end

---@param self NavMockBody
---@param f Vec3f
function NavMockBodyMethods:applyForce(f)
    self.forces[#self.forces + 1] = f
end

-- Stub RigidBody.CreateTrimeshFromMesh, Quat.FromRotateTo, and Window if not present
if not rawget(_G, "RigidBody") then
    HeadlessEnv.setGlobal("RigidBody", {
        CreateTrimeshFromMesh = function()
            return makeBody(Position(0, 0, 0), 1)
        end,
    })
elseif not RigidBody.CreateTrimeshFromMesh then
    rawset(RigidBody, "CreateTrimeshFromMesh", function()
        return makeBody(Position(0, 0, 0), 1)
    end)
end

if not Quat.FromRotateTo then
    local quatObj = Quat --[[@as { FromRotateTo?: fun(a: Vec3f, b: Vec3f): Quat }]]
    rawset(quatObj, "FromRotateTo", function(_from, _to)
        return Quat.Identity and Quat.Identity() or { x = 0, y = 0, z = 0, w = 1 }
    end)
end

HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})

-- Minimal mock Entity helper for headless tests
---@class (exact) NavMockEntity
---@field _name string
---@field _valid boolean
---@field _transform TransformComponent|nil
---@field _rigidBody RigidBodyComponent|nil
---@field _flight ShipFlightControlComponent|nil
---@field _gateCmp JumpGateComponent|nil
---@field isValid fun(self: NavMockEntity): boolean
---@field get fun(self: NavMockEntity, cls: unknown): TransformComponent|RigidBodyComponent|ShipFlightControlComponent|nil
local NavMockEntityMethods = {}
local NavMockEntityMt = {
    __index = NavMockEntityMethods,
    __tostring = function(self) return self._name end,
}

---@param name string
---@return NavMockEntity
local function makeEntity(name)
    return setmetatable({
        _name = name,
        _valid = true,
        _transform = nil,
        _rigidBody = nil,
        _flight = nil,
        _gateCmp = nil,
    }, NavMockEntityMt) --[[@as NavMockEntity]]
end

---@param self NavMockEntity
---@return boolean
function NavMockEntityMethods:isValid()
    return self._valid
end

---@param self NavMockEntity
---@param cls unknown
---@return TransformComponent|RigidBodyComponent|ShipFlightControlComponent|nil
function NavMockEntityMethods:get(cls)
    if cls == PhysicsComponents.Transform then return self._transform end
    if cls == PhysicsComponents.RigidBody then return self._rigidBody end
    if cls == ConstructComponents.ShipFlightControl then return self._flight end
    return nil
end

-- Stub NavigationEntities.JumpGate to return a headless entity with Transform, RigidBody, and JumpGate component
HeadlessEnv.setPreload("Modules.Navigation.Entities", function()
    return {
        JumpGate = function(_seed, _meshes, gateCmp)
            local e = makeEntity("JumpGateEntity")
            e._transform = PhysicsComponents.Transform()
            e._rigidBody = PhysicsComponents.RigidBody()
            e._gateCmp = gateCmp
            return e
        end,
    }
end)

-- Direct requires of target modules under test
local JumpGateSystem    = require("Modules.Navigation.Systems.JumpGateSystem")
local JumpGateGenerator = require("Modules.Navigation.Managers.JumpGateGenerator")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local GalaxyMap         = require("Modules.Navigation.Systems.GalaxyMap")

local passed, failed = 0, 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

---@param a number
---@param b number
---@param eps number
---@param msg string
local function checkNear(a, b, eps, msg)
    if math.abs(a - b) <= eps then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s (got %.6f, expected %.6f +- %.6f)\n", msg, a, b, eps))
    end
end

--------------------------------------------------------------------------------
-- 1. JumpGateSystem
--------------------------------------------------------------------------------
do
    ---@type JumpGatePlacement
    local gateA = {
        entity = makeEntity("JumpGateEntity") --[[@as Entity]],
        poi = "PlanetEntity",
        destination = { id = 2, name = "Vega", seed = 2, position = Position(10, 0, 0), links = {} },
        position = Position(100, 0, 0),
        axis = Vec3f(0, 0, 1),
        radius = 20,
    }
    ---@type JumpGatePlacement
    local gateB = {
        entity = makeEntity("JumpGateEntity") --[[@as Entity]],
        poi = "PlanetEntity",
        destination = { id = 3, name = "Rigel", seed = 3, position = Position(0, 0, 10), links = {} },
        position = Position(500, 0, 0),
        axis = Vec3f(1, 0, 0),
        radius = 20,
    }

    local watch = JumpGateSystem:watch({ gateA, gateB })
    check(#watch.gates == 2, "JumpGateSystem:watch stores gate list")

    -- Nearest and gateTo queries
    local near, dist = JumpGateSystem:nearest(watch, Position(110, 0, 0))
    check(near == gateA, "JumpGateSystem:nearest returns closest gate")
    checkNear(dist, 10, 1e-6, "JumpGateSystem:nearest returns Euclidean distance")
    check(JumpGateSystem:gateTo(watch, 3) == gateB, "JumpGateSystem:gateTo finds gate by systemId")
    check(JumpGateSystem:gateTo(watch, 999) == nil, "JumpGateSystem:gateTo returns nil for unknown system")

    -- Initial update establishes side without triggering a crossing
    local c0 = JumpGateSystem:update(watch, Position(100, 0, -15))
    check(c0 == nil, "JumpGateSystem:update does not trigger on first observation")

    -- Moving on the same side does not trigger
    local c1 = JumpGateSystem:update(watch, Position(100, 0, -5))
    check(c1 == nil, "JumpGateSystem:update does not trigger when staying on same side")

    -- Crossing plane inside ring opening (radius 20 * 0.85 = 17; radial offset = 5)
    local c2 = JumpGateSystem:update(watch, Position(100, 5, 10))
    check(c2 == gateA, "JumpGateSystem:update detects plane crossing inside ring opening")

    -- Crossing back outside ring opening (midpoint x=150 -> radial offset = 50 > 17) does not trigger
    local c3 = JumpGateSystem:update(watch, Position(200, 0, -10))
    check(c3 == nil, "JumpGateSystem:update ignores plane crossing outside ring opening")

    -- Reset forgets lastPos so a subsequent teleport across the plane does not trigger
    JumpGateSystem:reset(watch)
    check(watch.lastPos == nil, "JumpGateSystem:reset clears lastPos")
    local c4 = JumpGateSystem:update(watch, Position(100, 0, 15))
    check(c4 == nil, "JumpGateSystem:update after reset does not trigger on first position")

    -- passedWithin: fast segment passing through range between endpoints
    check(
        JumpGateSystem:passedWithin(gateA, Position(100, 0, -100), Position(100, 0, 100), 15),
        "JumpGateSystem:passedWithin detects segment passing through gate centre"
    )
    check(
        not JumpGateSystem:passedWithin(gateA, Position(200, 0, -100), Position(200, 0, 100), 15),
        "JumpGateSystem:passedWithin rejects segment outside range"
    )
end

--------------------------------------------------------------------------------
-- 2. JumpGateGenerator
--------------------------------------------------------------------------------
do
    local galaxy = GalaxyGenerator:generate(
        1337,
        { position = Position(0, 0, 0), name = "Solis" },
        UniverseScaleConfig.universe,
        Config.game.galaxy
    )
    check(galaxy ~= nil and #galaxy.systems >= 2, "GalaxyGenerator produces systems for JumpGateGenerator")

    -- Find a system with at least one link
    local sysId = 1
    for i, s in ipairs(galaxy.systems) do
        if #s.links > 0 then
            sysId = i
            break
        end
    end
    local sys = galaxy.systems[sysId]

    -- Build a headless planet POI and starSystem container
    local planet = makeEntity("PlanetEntity")
    local pt = PhysicsComponents.Transform()
    pt:setPos(Position(2000, 0, 1000))
    pt:setScale(120)
    planet._transform = pt

    local starSystem = makeEntity("StarSystemEntity")
    local attached = {}
    local origAttach = Registry.attachEntity
    ---@param _self Registry
    ---@param parent Entity
    ---@param child Entity
    Registry.attachEntity = function(_self, parent, child)
        attached[#attached + 1] = { parent = parent, child = child }
    end

    local addedBodies = {}
    local mockWorld = {
        addRigidBody = function(_self, rb)
            addedBodies[#addedBodies + 1] = rb
        end,
    }

    local gates = JumpGateGenerator:createGates({
        seed = 424242,
        galaxy = galaxy,
        systemId = sysId,
        starSystem = starSystem --[[@as Entity]],
        planets = { planet --[[@as Entity]] },
        belts = {},
        star = nil,
        world = mockWorld --[[@as Physics]],
        cfg = Config.game.jumpGates,
    })

    Registry.attachEntity = origAttach

    check(#gates == #sys.links, "JumpGateGenerator:createGates builds one gate per system link")
    check(#addedBodies == #sys.links, "JumpGateGenerator:createGates adds every gate rigid body to physics world")
    check(#attached == #sys.links, "JumpGateGenerator:createGates attaches every gate to starSystem")
    if #gates > 0 then
        local g = gates[1]
        check(g.destination ~= nil and g.destination.id ~= sysId, "Generated gate points to a distinct destination system")
        check(g.radius == Config.game.jumpGates.radius, "Generated gate uses configured ring radius")
        local axisLen = math.sqrt(g.axis.x * g.axis.x + g.axis.y * g.axis.y + g.axis.z * g.axis.z)
        checkNear(axisLen, 1.0, 1e-4, "Generated gate axis is unit-length")
    end
end

--------------------------------------------------------------------------------
-- 2b. GalaxyGenerator: no single closed gate cuts systems off
--------------------------------------------------------------------------------
do
    local cfg = Config.game.galaxy
    ---@param seed integer
    ---@return Galaxy
    local function make(seed)
        return GalaxyGenerator:generate(seed, { position = Position(0, 0, 0), name = "Solis" },
            UniverseScaleConfig.universe, cfg)
    end

    local onlyWays, doubled, overfull, systems, links, most = 0, 0, 0, 0, 0, 0
    for seed = 1, 300 do
        local galaxy = make(seed * 7777)
        systems, links = systems + #galaxy.systems, links + #galaxy.links
        ---@type table<string, boolean>
        local seen = {}
        for _, link in ipairs(galaxy.links) do
            if GalaxyGenerator:isOnlyWayAcross(galaxy, link) then onlyWays = onlyWays + 1 end
            local key = math.min(link.a, link.b) .. "-" .. math.max(link.a, link.b)
            if seen[key] or link.a == link.b then doubled = doubled + 1 end
            seen[key] = true
        end
        for _, system in ipairs(galaxy.systems) do
            most = math.max(most, #system.links)
            if #system.links > cfg.maxLinksSecondRoute then overfull = overfull + 1 end
        end
    end
    print(string.format("300 galaxies: %.2f gates a system, at most %d", 2 * links / systems, most))
    check(onlyWays == 0, "every link has another way round (" .. onlyWays .. " do not)")
    check(doubled == 0, "no pair of systems is linked twice, or a system to itself")
    check(overfull == 0, "second routes keep to maxLinksSecondRoute")

    local one, two = make(4242), make(4242)
    local same = #one.links == #two.links
    for i, link in ipairs(one.links) do
        local other = two.links[i]
        same = same and other ~= nil and link.a == other.a and link.b == other.b
    end
    check(same, "a seed always gives the same links")

    -- The check itself: a chain of three has no way round, a ring does
    ---@param pairsOf integer[][]
    ---@return Galaxy
    local function network(pairsOf)
        ---@type Galaxy
        local galaxy = { systems = {}, links = {}, radius = 1 }
        for id = 1, 3 do
            galaxy.systems[id] = { id = id, name = "S" .. id, seed = id, position = Position(id, 0, 0), links = {} }
        end
        for id, pair in ipairs(pairsOf) do
            galaxy.links[id] = { id = id, a = pair[1], b = pair[2], distance = 1, inTree = false }
            table.insert(galaxy.systems[pair[1]].links, id)
            table.insert(galaxy.systems[pair[2]].links, id)
        end
        return galaxy
    end
    local chain, ring = network({ { 1, 2 }, { 2, 3 } }), network({ { 1, 2 }, { 2, 3 }, { 3, 1 } })
    check(GalaxyGenerator:isOnlyWayAcross(chain, chain.links[1]), "a chain's link is the only way across")
    check(not GalaxyGenerator:isOnlyWayAcross(ring, ring.links[1]), "a ring's link has a way round")
end

--------------------------------------------------------------------------------
-- 3. GravityWellSystem
--------------------------------------------------------------------------------
do
    -- Reset singleton state
    GravityWellSystem.zones = {}
    GravityWellSystem.currentZone = nil
    GravityWellSystem.currentZoneType = "openSpace"
    GravityWellSystem.prevBodyPositions = {}
    GravityWellSystem.prevZoneBody = nil
    GravityWellSystem.depth = 0
    GravityWellSystem.deepZone = nil
    GravityWellSystem.pull = 0
    GravityWellSystem.hold = false
    GravityWellSystem.shipPos = nil

    -- Create a planet body of radius 100 with a gravity well zone of radius 1000
    local planet = makeEntity("PlanetEntity")
    local planetTransform = PhysicsComponents.Transform()
    planetTransform:setPos(Position(0, 0, 0))
    planetTransform:setScale(100)
    local planetBody = makeBody(Position(0, 0, 0), 100)
    local planetRbCmp = PhysicsComponents.RigidBody()
    planetRbCmp:setRigidBody(planetBody --[[@as RigidBody]])
    planet._transform = planetTransform
    planet._rigidBody = planetRbCmp

    GravityWellSystem.zones = {
        {
            entity = planet --[[@as Entity]],
            parentEntity = planet --[[@as Entity]],
            parentName = "Aurelia",
            zoneType = "planet",
            radius = 1000,
        },
    }

    -- Depth checks: 0 outside, 0.5 at geometric mean sqrt(100*1000) ~= 316.228, 1.0 at surface
    local dOut, zOut = GravityWellSystem:depthAt(Position(1500, 0, 0))
    checkNear(dOut, 0, 1e-6, "GravityWellSystem:depthAt is 0 outside zone")
    check(zOut == nil, "GravityWellSystem:depthAt returns nil zone outside well")

    local dMid, zMid = GravityWellSystem:depthAt(Position(math.sqrt(100 * 1000), 0, 0))
    checkNear(dMid, 0.5, 1e-4, "GravityWellSystem:depthAt is 0.5 at geometric mean distance")
    check(zMid ~= nil and zMid.parentName == "Aurelia", "GravityWellSystem:depthAt identifies deepest zone")

    local dSurf = GravityWellSystem:depthAt(Position(100, 0, 0))
    checkNear(dSurf, 1.0, 1e-6, "GravityWellSystem:depthAt is 1.0 at body surface")

    -- Pull checks: 0 outside, positive inward pull mid-well
    local pOut = GravityWellSystem:pullAt(Position(1500, 0, 0))
    checkNear(pOut, 0, 1e-6, "GravityWellSystem:pullAt is 0 outside zone")

    local pMid, px, py, pz = GravityWellSystem:pullAt(Position(300, 0, 0))
    check(pMid > 0, "GravityWellSystem:pullAt is positive inside planet well")
    checkNear(px or 0, -1.0, 1e-4, "GravityWellSystem:pullAt points inward along -X")
    checkNear(py or 0, 0.0, 1e-4, "GravityWellSystem:pullAt Y component is 0")
    checkNear(pz or 0, 0.0, 1e-4, "GravityWellSystem:pullAt Z component is 0")

    -- Charge time & drive limit
    local chargeOpen = GravityWellSystem:chargeTimeAt(Position(5000, 0, 0))
    local chargeDeep = GravityWellSystem:chargeTimeAt(Position(200, 0, 0))
    check(chargeDeep > chargeOpen, "GravityWellSystem:chargeTimeAt increases inside gravity well")

    local speedOpen, isOpen = GravityWellSystem:driveLimitAt(Position(5000, 0, 0))
    local speedIn, isInOpen = GravityWellSystem:driveLimitAt(Position(200, 0, 0))
    check(isOpen == true, "GravityWellSystem:driveLimitAt reports openSpace far from body")
    check(isInOpen == false, "GravityWellSystem:driveLimitAt reports not openSpace inside well")
    check(speedIn < speedOpen, "GravityWellSystem:driveLimitAt caps travel drive speed inside well")

    -- Update loop: enter well, velocity match, hold position, exit well
    local ship = makeEntity("ShipEntity")
    local shipBody = makeBody(Position(300, 0, 0), 10)
    local shipRbCmp = PhysicsComponents.RigidBody()
    shipRbCmp:setRigidBody(shipBody --[[@as RigidBody]])
    local flightCmp = ConstructComponents.ShipFlightControl()
    ship._rigidBody = shipRbCmp
    ship._flight = flightCmp

    local shipEnt = ship --[[@as Entity]]
    GravityWellSystem:update(0.016, shipEnt)
    check(GravityWellSystem:getZoneType() == "planet", "GravityWellSystem:update transitions into planet zone")
    check(GravityWellSystem:getZoneName() == "Aurelia (planet)", "GravityWellSystem:getZoneName formats parent and type")
    check(GravityWellSystem:playerDepth() > 0, "GravityWellSystem:playerDepth reflects current well depth")
    check(#shipBody.forces == 1, "GravityWellSystem:update applies inward pull force when not holding")

    -- Move planet by +20 along X and enable hold: ship should velocity-match by +20 and receive no pull force
    GravityWellSystem:setHold(true)
    planetBody:setPos(Position(20, 0, 0))
    GravityWellSystem:update(0.016, shipEnt)
    checkNear(shipBody:getPos().x, 320, 1e-4, "GravityWellSystem:update velocity-matches ship with orbiting body")
    check(#shipBody.forces == 1, "GravityWellSystem:setHold(true) suppresses pull force")

    -- Leave well: zone returns to openSpace and hold resets to false
    shipBody:setPos(Position(5000, 0, 0))
    GravityWellSystem:update(0.016, shipEnt)
    check(GravityWellSystem:getZoneType() == "openSpace", "GravityWellSystem:update returns to openSpace outside well")
    check(GravityWellSystem:getZoneName() == "Open Space", "GravityWellSystem:getZoneName returns Open Space")
    check(GravityWellSystem.hold == false, "GravityWellSystem:update clears hold on leaving well")
    checkNear(GravityWellSystem:getMaxDriveSpeed(), speedOpen, 1e-4, "GravityWellSystem:getMaxDriveSpeed matches open space limit")
end

--------------------------------------------------------------------------------
-- 4. GalaxyMap
--------------------------------------------------------------------------------
do
    local galaxy = GalaxyGenerator:generate(
        2026,
        { position = Position(0, 0, 0), name = "Solis" },
        UniverseScaleConfig.universe,
        Config.game.galaxy
    )
    local state = GalaxyMap:create()
    check(state.enabled == false and state.filter == "all", "GalaxyMap:create initializes default state")

    GalaxyMap:open(state, galaxy, 1, nil)
    check(state.galaxy == galaxy, "GalaxyMap:open attaches galaxy")
    check(state.currentId == 1 and state.visited[1] == true, "GalaxyMap:open marks current system visited")
    check(state.zoom > 0 and state.minZoom < state.zoom and state.maxZoom > state.zoom, "GalaxyMap:open computes valid zoom bounds")

    -- Hovering a neighbor previews a route
    local targetId = galaxy.systems[2] and 2 or 1
    state.hoveredId = targetId
    local id, sys, previewing, route = GalaxyMap:resolveInfoTarget(state)
    check(id == targetId and sys == galaxy.systems[targetId], "GalaxyMap:resolveInfoTarget resolves hovered system")
    check(previewing == true, "GalaxyMap:resolveInfoTarget sets previewing=true when hoveredId ~= selectedId")
    if targetId ~= 1 then
        check(route ~= nil and #route >= 1 and route[#route] == targetId, "GalaxyMap:resolveInfoTarget computes preview route")
    end

    -- Context menu dismissal
    state.contextMenu = { systemId = targetId, x = 100, y = 200 }
    check(GalaxyMap:dismissContextMenu(state) == true, "GalaxyMap:dismissContextMenu returns true when open")
    check(state.contextMenu == nil, "GalaxyMap:dismissContextMenu clears contextMenu")
    check(GalaxyMap:dismissContextMenu(state) == false, "GalaxyMap:dismissContextMenu returns false when already closed")

    -- Hostility lookup
    local hInfo = GalaxyMap:hostilityOf({
        id = 1, name = "Solis", seed = 1, position = Position(0, 0, 0), links = {}, hostility = 1,
    })
    check(hInfo ~= nil and type(hInfo.name) == "string", "GalaxyMap:hostilityOf returns hostility config entry")
    check(GalaxyMap:hostilityOf({
        id = 1, name = "Solis", seed = 1, position = Position(0, 0, 0), links = {},
    }) == nil, "GalaxyMap:hostilityOf returns nil when hostility unset")

    -- Reset clears visited and course
    state.course = { targetId }
    GalaxyMap:reset(state)
    check(next(state.visited) == nil and state.course == nil, "GalaxyMap:reset clears visited and course")
end

print(string.format("test-navigation-and-gravity-wells: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
