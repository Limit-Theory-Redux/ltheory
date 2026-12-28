-- Runs navigation scenarios with nobody at the window: spawns each scenario's ships, steers
-- them to their targets through a `NavWorld`, logs the metrics and ends with an exit code.
-- `NavigationSandbox` runs every scenario in turn; `NavigationSandbox/<Name>` runs one. A run
-- fails on a collision, a deadlock, or a ship that doesn't finish in time.
-- Design: doc/script/nav/navigation-sandbox.md
local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local DrawEx                = require("UI.DrawEx")

local PhysicsComponents     = require("Modules.Physics.Components")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipGenerator         = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local RenderCoreSystem      = require("Modules.Rendering.Systems.RenderCoreSystem")

local CameraEntity          = require("Modules.Cameras.Entities").Camera
local CameraManager         = require("Modules.Cameras.Managers.CameraManager")
local OrbitCameraController = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local CameraDataComponent   = require("Modules.Cameras.Components.CameraDataComponent")
-- Required for its event subscriptions: it moves the orbit camera and reads its input.
require("Modules.Cameras.Systems.CameraSystem")

local RenderingComponents   = require("Modules.Rendering.Components")
local CoreComponents        = require("Modules.Core.Components")
local NavigationComponents  = require("Modules.Navigation.Components")
local SpatialComponents     = require("Modules.Spatial.Components")
local SpatialEntities       = require("Modules.Spatial.Entities")
local CostProfileRegistry   = require("Shared.Registries.CostProfileRegistry")
local Entity                = require("Core.ECS.Entity")
local Nav                   = require("Modules.Navigation")
local NavConfig             = require("Config.Navigation.NavConfig")
local NavAgentHelper        = require("Shared.Helpers.NavAgentHelper")
local OrbitMath             = require("Shared.Helpers.OrbitMath")

local ScenarioMetrics      = require("States.App.Tests.NavigationSandbox.Support.ScenarioMetrics")
local PlanClient            = require("States.App.Tests.NavigationSandbox.Support.PlanClient")
local NavDebugDraw          = require("States.App.Tests.NavigationSandbox.Support.NavDebugDraw")
local ShipBehaviour         = require("States.App.Tests.NavigationSandbox.Support.ShipBehaviour")
local Metres                = require("States.App.Tests.NavigationSandbox.Support.Metres")

---@class SandboxShipSpec
---@field start number[] { x, y, z } in metres
---@field target number[]|nil { x, y, z } in metres; the ship stops there. Not used with a route, nor with a Pursue, Follow or Orbit behaviour, which have their own point. With `targetFrame`, an offset from that obstacle
---@field targetFrame integer|nil Plan: index of the obstacle the goal rides on, so the ship stops at rest relative to it; needs `facing`
---@field route number[][]|nil Waypoints { x, y, z } in metres, flown in a loop from the first
---@field behaviour SandboxBehaviourSpec|nil What the ship does besides flying to `target`; see `ShipBehaviour`
---@field facing number[]|nil Direction the ship faces at the start, not along the y axis; toward its first target by default
---@field hull integer|nil An `Enums.ShipHulls` value, which sets the ship's size; Solo by default
---@field costProfile string|nil Name in `Enums.CostProfile`: how the ship weighs the scenario's zones; none by default, so the zones cost their `pathCost`
---@field costProfileChange SandboxCostProfileChange|nil Plan: the ship changes its cost profile
---@field expect SandboxShipExpectation|nil Plan, Orders: what the run is judged by besides arriving
---@field joinAtS number|nil The ship becomes an agent this many simulated seconds in. Its body is in physics from the start, so the agents sense it as an obstacle until then
---@field joinsSlotOf integer|nil With `joinAtS`: index of an earlier ship with `removeAtS`; the run fails unless the ship gets the agent id that one had
---@field removeAtS number|nil The ship stops being an agent this many simulated seconds in, and its body, with its controls released, coasts on in physics

---@class SandboxCostProfileChange
---@field afterPlans integer The change is made once the ship has taken this many plans
---@field to string Name in `Enums.CostProfile`

---@class SandboxShipExpectation
---@field zone "avoid"|"cross"|nil The ship keeps out of every cost zone, or goes through one
---@field replans integer|nil How many times the ship asks for a new plan, because its profile changed
---@field replanned integer|nil Orders: the judged order is announced replanned at least this many times
---@field chosen integer|nil Orders: the candidate (index in the order's `choose.points`) the ship's estimates choose

---@class SandboxZoneSpec
---@field position number[] { x, y, z } in metres
---@field radius number In metres
---@field pathCost number Extra cost per metre crossed, before a profile weighs it
---@field tags string[]|nil Names of `ZoneKind` tags
---@field costChange SandboxZoneCostChange|nil The zone's path cost changes while the scenario runs

---@class SandboxZoneCostChange
---@field afterS number The change is made when the scenario has run this many simulated seconds
---@field pathCost number The new path cost per metre crossed, before a profile weighs it

---@class SandboxObstacleCircleSpec
---@field centre number[]|nil { x, y, z } in metres; not used with `around`
---@field around integer|nil Index of an earlier obstacle: the circle is about that obstacle's position, which may itself move
---@field radius number In metres
---@field periodS number Seconds for one turn; the sphere starts on the +x side and moves toward +z

---@class SandboxObstacleSpec
---@field position number[]|nil { x, y, z } in metres; not used with a circle
---@field radius number In metres
---@field circle SandboxObstacleCircleSpec|nil Moves the sphere on a circle in the xz plane
---@field station boolean|nil The sphere is a space station: a body of the system, whose hull estimates and plans keep clear of

---@class SandboxScenario
---@field name string
---@field ships SandboxShipSpec[]
---@field obstacles SandboxObstacleSpec[]|nil
---@field zones SandboxZoneSpec[]|nil Cost zones, spheres that a planned path goes around when that is cheaper than crossing them
---@field safeRadiusFactor number|nil The planner keeps paths out of a sphere this many times an obstacle's radius; 1 when nil
---@field timeLimit number|nil Seconds of simulated time for every ship to arrive or deadlock; route ships fly until it ends
---@field avoidance SandboxAvoidanceSpec|nil The avoidance tuning; the navigation world's defaults when nil
---@field layoutScale number|nil Instead of `speedScaled`: the factor the lengths shrink by, above the speed scale where a scenario's bodies must stay large against the ships; the circles' periods and the time limit stretch by the excess
---@field speedScaled boolean|nil The lengths are laid out for the Solo's old top speed (8.8 km/s) and shrink to the current one, so the flights take as long as laid out

---@class SandboxAvoidanceSpec
---@field horizonS number Look-ahead, in seconds
---@field clearanceRadii number Distance kept from an obstacle's surface, in ship radii
---@field aimFactor number The detour passes the obstacle's reach at this multiple of it

---@class NavigationSandbox: Application
---@field scenarios SandboxScenario[]|nil The scenarios this app runs; every scenario when nil
local NavigationSandbox = Subclass("NavigationSandbox", Application)

-- Every scenario, in the order `NavigationSandbox` runs them; each is an app of its own.
local SCENARIO_NAMES   = { "SingleShip", "HeadOn", "CrossingStreams", "CircleSwap", "ObstacleField",
    "SeekThrough", "HoldAfterCruise", "PursueRock", "FollowLeader", "OrbitRock", "SystemCrossing", "SpeedCap", "CostZoneReplan", "AgentRemoval",
    "OrdersMoveTo", "OrdersOrbit", "OrdersFollow", "OrdersPriority", "OrdersEstimate",
    "OrdersReplan" }
local SCENARIO_MODULES = "States.App.Tests.NavigationSandbox."
local SEED             = 1
local DEFAULT_HULL     = Enums.ShipHulls.Solo
local DEFAULT_TIME_LIMIT_S = 120
-- Sensing mask with every collision group bit set.
local SENSING_MASK     = 0xFFFFFFFF
-- The longest physics step; a longer frame advances the simulation by this much only.
local MAX_STEP_S       = 0.05
-- The simulation runs this many times faster than real time (the engine's time scale), so a
-- physics step is nearer the game's own and a run takes a quarter of its simulated time.
local TIME_SCALE       = 4.0
-- The camera orbits the scenario's centre at this many times its extent, from above.
local CAMERA_DISTANCE_FACTOR = 2.5
local CAMERA_PITCH     = 0.6
local CAMERA_NAME      = "NavigationSandbox"
local UP               = Vec3f(0, 1, 0)
-- The uniform environment: a small cube map of one dim grey, and the light's direction.
local ENV_MAP_SIZE     = 4
local ENV_GREY         = 0.05
local STAR_DIR         = Vec3f(1, 1, 1):normalize()
-- HUD text: font, size and layout in pixels, colour.
local HUD_FONT, HUD_FONT_SIZE = 'Unageo-Medium', 11
local HUD_X, HUD_Y, HUD_LINE = 40, 40, 25
local HUD_W, HUD_H = 40, 20
local HUD_GREY, HUD_ALPHA = 0.9, 0.9
local HUD_ALIGN_X, HUD_ALIGN_Y = 0.0, 0.5
-- Marker colours (r, g, b, a) by ship state; the target and the course use the flying colour.
local MARKER_COLORS    = {
    flying     = { 0.3, 0.7, 1.0, 1.0 },
    pending    = { 0.3, 0.7, 1.0, 1.0 },
    removed    = { 0.5, 0.5, 0.5, 1.0 },
    onStation  = { 0.8, 0.9, 0.3, 1.0 },
    arrived    = { 0.3, 1.0, 0.4, 1.0 },
    deadlocked = { 1.0, 0.3, 0.2, 1.0 },
    obstacle   = { 0.5, 0.5, 0.5, 1.0 },
    zone       = { 1.0, 0.6, 0.2, 1.0 },
}
-- Filled spheres are drawn at this fraction of their colour: the additive pass is exposed for
-- much dimmer content, and a full-strength fill saturates to white.
local FILL_BRIGHTNESS  = 0.12
local FILL_COLORS      = {}
for state, c in pairs(MARKER_COLORS) do
    FILL_COLORS[state] = { c[1] * FILL_BRIGHTNESS, c[2] * FILL_BRIGHTNESS, c[3] * FILL_BRIGHTNESS, c[4] }
end
local COURSE_ALPHA     = 0.5

---An app that runs only `scenario`. A scenario module returns the result.
---@param scenario SandboxScenario
---@return NavigationSandbox
function NavigationSandbox.ScenarioApp(scenario)
    local app = Subclass("NavigationSandbox" .. scenario.name, NavigationSandbox)
    app.scenario = scenario
    app.scenarios = { scenario }
    return app
end

local toPosition = Metres.position

function NavigationSandbox:onInit()
    Window:setPresentMode(PresentMode.NoVsync)
    Window:setFullscreen(false, true)

    -- Scenario modules require this one, so they are loaded only now, after it.
    if not self.scenarios then
        self.scenarios = {}
        for _, name in ipairs(SCENARIO_NAMES) do
            table.insert(self.scenarios, require(SCENARIO_MODULES .. name).scenario)
        end
    end

    self.savedTimeScale = GameState.timeScale
    GameState.timeScale = TIME_SCALE
    self.rng = RNG.Create(SEED)
    self.failedScenarios = 0
    self:createEnvironment()
    self:createCamera()
    self.markers = Entity.Create("NavigationSandboxMarkers",
        RenderingComponents.Render(function(_, blendMode) self:drawMarkers(blendMode) end))
    self:startScenario(1)
end

function NavigationSandbox:onExit()
    GameState.timeScale = self.savedTimeScale
    Registry:destroyEntity(self.markers, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

---Ship, target and course markers: the ships are far below a pixel at the framing distance.
---Drawn in the additive pass only, so they are not covered by the opaque geometry's lighting.
---@param blendMode integer
function NavigationSandbox:drawMarkers(blendMode)
    if blendMode ~= BlendMode.Additive or not self.obstacles then return end
    NavDebugDraw.begin()
    for _, obstacle in ipairs(self.obstacles) do
        NavDebugDraw.sphere(obstacle.rb:getPos(), obstacle.radius, FILL_COLORS.obstacle)
        if obstacle.safeRadius > obstacle.radius then
            NavDebugDraw.sphere(obstacle.rb:getPos(), obstacle.safeRadius, MARKER_COLORS.obstacle, true)
        end
    end
    for _, zone in ipairs(self.zones) do
        NavDebugDraw.sphere(zone.centre, zone.radius, FILL_COLORS.zone)
        NavDebugDraw.sphere(zone.centre, zone.radius, MARKER_COLORS.zone, true)
    end
    for _, ship in ipairs(self.ships) do
        local flying = MARKER_COLORS.flying
        local onStation = ship.state == "flying" and ShipBehaviour.isOnStation(ship)
        NavDebugDraw.sphere(ship.rb:getPos(), ship.rb:getBoundingRadius(),
            FILL_COLORS[onStation and "onStation" or ship.state])
        NavDebugDraw.sphere(ship.target, ScenarioMetrics.RULES.range, flying, true)
        if ship.state == "flying" then
            NavDebugDraw.line(ship.rb:getPos(), ship.target,
                { flying[1], flying[2], flying[3], COURSE_ALPHA })
        end
    end
    NavDebugDraw.finish()
end

---A uniform environment instead of a generated skybox: the lighting shaders read the
---`envMap` and `irMap` cube maps, and the irradiance of a uniform map is the map itself.
function NavigationSandbox:createEnvironment()
    self.envMap = TexCube.Create(ENV_MAP_SIZE, TexFormat.RGBA16F)
    self.envMap:clear(ENV_GREY, ENV_GREY, ENV_GREY, 1)
    Renderer:setEnvironment(self.envMap, self.envMap)
    CameraManager:setStarDir(STAR_DIR)
end

function NavigationSandbox:createCamera()
    local camera = CameraEntity()
    CameraManager:registerCamera(CAMERA_NAME, camera)
    self.camera = OrbitCameraController(camera,
        { initialPitch = CAMERA_PITCH, minDistance = 0, maxDistance = math.huge, zoomSpeed = 0.6, mouseSensitivity = 0.01 })
    camera:get(CameraDataComponent):setController(self.camera)
    CameraManager:setActiveCamera(CAMERA_NAME)
    -- An entity without a rigid body: the camera orbits its target offset.
    self.camera:setTarget(Registry:createEntity())
end

---The point an obstacle's centre stays within `reach` of, whatever the time: its position when it
---is static, its circle's centre when it circles one, and the parent's point when it is a moon,
---with the circle's radius added to the reach.
---@param obstacle SandboxObstacle
---@return Position centre
---@return number reach Game units
function NavigationSandbox:obstacleFrame(obstacle)
    local circle = obstacle.circle
    if not circle then return obstacle.home, 0 end
    if not circle.around then return circle.centre, circle.radius end
    local centre, reach = self:obstacleFrame(self.obstacles[circle.around])
    return centre, reach + circle.radius
end

---Point the camera at the middle of every start and target of the scenario.
---@param scenario SandboxScenario
function NavigationSandbox:frameCamera(scenario)
    -- Each point has a padding: the obstacle's radius, so that its whole sphere is in view.
    local points, padding = {}, {}
    for _, spec in ipairs(scenario.ships) do
        table.insert(points, toPosition(spec.start))
        table.insert(padding, 0)
        -- A goal on an obstacle is in the frame of the obstacle, which is framed itself.
        local waypoints = spec.route or (spec.target and not spec.targetFrame and { spec.target }) or {}
        for _, waypoint in ipairs(waypoints) do
            table.insert(points, toPosition(waypoint))
            table.insert(padding, 0)
        end
        for _, point in ipairs(spec.behaviour and spec.behaviour.through or {}) do
            table.insert(points, toPosition(point))
            table.insert(padding, 0)
        end
        -- The points the orders fly to; an order on an obstacle is in the obstacle's frame.
        for _, order in ipairs(spec.behaviour and spec.behaviour.orders or {}) do
            for _, point in ipairs(order.points or { order.point }) do
                table.insert(points, toPosition(point))
                table.insert(padding, 0)
            end
        end
    end
    -- A moving obstacle is framed by its whole circle, and a moon by its parent's frame.
    for _, obstacle in ipairs(self.obstacles) do
        local centre, reach = self:obstacleFrame(obstacle)
        table.insert(points, centre)
        table.insert(padding, obstacle.radius + reach)
    end
    for _, zone in ipairs(self.zones) do
        table.insert(points, zone.centre)
        table.insert(padding, zone.radius)
    end
    local cx, cy, cz = 0, 0, 0
    for _, p in ipairs(points) do cx, cy, cz = cx + p.x, cy + p.y, cz + p.z end
    local centre = Position(cx / #points, cy / #points, cz / #points)
    local extent = 0
    for i, p in ipairs(points) do extent = math.max(extent, p:distance(centre) + padding[i]) end

    self.camera:setTargetOffset(Vec3f(centre.x, centre.y, centre.z))
    self.camera:setDistance(extent * CAMERA_DISTANCE_FACTOR)
end

---@param spec SandboxShipSpec
---@param index integer
---@return SandboxShip
function NavigationSandbox:spawnShip(spec, index)
    local route
    if spec.route then
        route = {}
        for _, waypoint in ipairs(spec.route) do table.insert(route, toPosition(waypoint)) end
    end
    local start = toPosition(spec.start)
    -- A ship that tracks a body has no target until its behaviour gives it one, and a goal that
    -- rides on an obstacle is placed once the obstacles exist.
    local frameOffset = spec.targetFrame and toPosition(spec.target)
    local target = route and route[1] or not spec.targetFrame and spec.target and toPosition(spec.target) or start
    local facing
    if spec.facing then
        facing = Vec3f(spec.facing[1], spec.facing[2], spec.facing[3])
    else
        assert((spec.target and not spec.targetFrame) or route,
            "a ship without a target, or with a goal on an obstacle, or a route needs a facing")
        facing = Vec3f(target.x - start.x, target.y - start.y, target.z - start.z)
    end
    local hull = spec.hull or DEFAULT_HULL
    local entity = ShipGenerator:createFighter(self.rng:get31(), {
        hull = hull,
        position = start,
        rotation = Quat.FromLook(facing:normalize(), UP),
        scale = Config.game.shipHulls.scale[hull],
        isKinematic = false,
        flightProfile = Enums.FlightProfile.Solo,
    })
    entity:add(ConstructComponents.ControlInput())
    if spec.costProfile then
        local id = assert(Enums.CostProfile[spec.costProfile], "unknown cost profile " .. spec.costProfile)
        entity:add(NavigationComponents.CostProfile(CostProfileRegistry:get(id)))
    end
    assert(not spec.costProfileChange or (spec.costProfile and spec.behaviour and spec.behaviour.kind == "Plan"),
        "a cost profile change needs a Plan ship with a cost profile")
    local rb = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    self.world:addRigidBody(rb)
    return {
        entity = entity,
        rb = rb,
        spec = spec,
        behaviour = spec.behaviour and ShipBehaviour.create(spec.behaviour),
        target = target,
        targetFrame = spec.targetFrame,
        targetOffset = frameOffset,
        route = route,
        waypointIndex = route and 1 or nil,
        label = string.format("ship %d", index),
    }
end

---Where an obstacle is `t` seconds into the scenario: a circling one on its circle, about its
---centre or about the position of the obstacle it circles.
---@param obstacles SandboxObstacle[]
---@param obstacle SandboxObstacle
---@param t number
---@return Position
local function obstaclePosition(obstacles, obstacle, t)
    local circle = obstacle.circle
    if not circle then return obstacle.home end
    local c = circle.around and obstaclePosition(obstacles, obstacles[circle.around], t) or circle.centre
    local x, y, z = OrbitMath.offsetAt(circle.radius, 0, 2 * math.pi / circle.periodS, 0, t)
    return Position(c.x + x, c.y + y, c.z + z)
end

---A sphere: a kinematic unit-radius body scaled to the obstacle's radius. A static one sits at
---its position; one with a circle starts on it and is moved by `moveObstacles`. The obstacle a
---circle is about must already be spawned.
---@param spec SandboxObstacleSpec
---@param index integer
---@param safeRadiusFactor number The obstacle's safe radius as a multiple of its radius
---@return SandboxObstacle
function NavigationSandbox:spawnObstacle(spec, index, safeRadiusFactor)
    local radius = Metres.length(spec.radius)
    local circle, home
    if spec.circle then
        local around = spec.circle.around
        assert(not around or around < index, "an obstacle circles an earlier obstacle")
        assert(around or spec.circle.centre, "a circle has a centre or circles an obstacle")
        circle = {
            centre = spec.circle.centre and toPosition(spec.circle.centre),
            around = around,
            radius = Metres.length(spec.circle.radius),
            periodS = Metres.duration(spec.circle.periodS),
        }
    else
        home = toPosition(spec.position)
    end
    local obstacle = {
        radius = radius,
        safeRadius = radius * safeRadiusFactor,
        home = home,
        circle = circle,
        label = string.format("obstacle %d", index),
    }
    local obstacles = self.obstacles
    obstacle.positionAt = function(t) return obstaclePosition(obstacles, obstacle, t) end
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(obstaclePosition(self.obstacles, obstacle, 0))
    rb:setScale(radius)
    obstacle.rb = rb
    obstacle.entity = Entity.Create("NavigationSandboxObstacle", PhysicsComponents.RigidBody(rb))
    if spec.station then obstacle.entity:add(ConstructComponents.SpaceStation()) end
    self.world:addRigidBody(rb)
    return obstacle
end

---A cost zone: a zone entity with a sphere shape, a path cost and tags, which planners find through
---the registry. It is not a physics body: ships fly through it, and its cost is in their plans.
---@param spec SandboxZoneSpec
---@param index integer
---@return SandboxZone
function NavigationSandbox:spawnZone(spec, index)
    local centre = toPosition(spec.position)
    local radius = Metres.length(spec.radius)
    local entity = SpatialEntities.Zone()
    local shape = entity:get(SpatialComponents.Shape)
    shape:setShape(Enums.ZoneShape.Sphere)
    shape:setRadius(radius)
    entity:get(PhysicsComponents.Transform):setPos(centre)
    entity:add(NavigationComponents.PathCost(spec.pathCost))
    if spec.tags then entity:add(CoreComponents.Tag(table.unpack(spec.tags))) end
    return { entity = entity, spec = spec, centre = centre, radius = radius, label = string.format("zone %d", index) }
end

---Gives each zone the path cost its spec changes to, once the scenario has run for the time the spec waits for.
function NavigationSandbox:applyZoneChanges()
    for _, zone in ipairs(self.zones) do
        local change = zone.spec.costChange
        if change and not zone.changed and self.simTime >= change.afterS then
            zone.changed = true
            zone.entity:get(NavigationComponents.PathCost):setCost(change.pathCost)
        end
    end
end

---Set the kinematic targets of the circling obstacles to where they are at `t`, so physics sees
---their velocity over the step that ends there.
---@param t number Seconds into the scenario
function NavigationSandbox:moveObstacles(t)
    for _, obstacle in ipairs(self.obstacles) do
        if obstacle.circle then
            obstacle.rb:setKinematicTarget(obstaclePosition(self.obstacles, obstacle, t), obstacle.rb:getRot())
        end
    end
end

---The avoidance period every ship of the scenario runs at, in seconds: the environment variable
---`LTHEORY_NAV_UPDATE_PERIOD_S` if set, so one build can be run at several periods, else the
---scenario's `updatePeriodS`, else 0 (avoidance at every step).
---@return number
function NavigationSandbox:updatePeriodS()
    local override = os.getenv("LTHEORY_NAV_UPDATE_PERIOD_S")
    if override then
        local seconds = tonumber(override)
        if not seconds or seconds < 0 then
            error(string.format("LTHEORY_NAV_UPDATE_PERIOD_S must be zero or more seconds, got '%s'", override))
        end
        return seconds
    end
    return self.scenarios[self.scenarioIndex].updatePeriodS or 0
end

---Makes the ship an agent of the sandbox's `NavWorld`, at the scenario's avoidance period.
---@param ship SandboxShip
function NavigationSandbox:addAgent(ship)
    ship.agent = NavAgentHelper.addShip(self.nav, ship.entity, ship.rb)
    self.nav:setAvoidancePeriod(ship.agent, self:updatePeriodS())
end

---Register the ships as agents in a `NavWorld` over the physics world, turn sensing on so the
---obstacles are found from physics, send each ship to its target, and allocate the buffers its
---results are copied into.
function NavigationSandbox:createNavigation()
    self.nav = NavWorld.Create(self.world)
    local ordered = {}
    for _, ship in ipairs(self.ships) do
        ship.input = ship.entity:get(ConstructComponents.ControlInput)
        if ShipBehaviour.isOrdered(ship) then
            table.insert(ordered, ship)
        elseif ship.state == "flying" then
            self:addAgent(ship)
        end
    end
    -- The obstacles are kinematic bodies in the physics world, so sensing finds them in every
    -- collision group; the ships are agents and are never sensed.
    self.nav:setSensing(SENSING_MASK)
    for _, ship in ipairs(self.ships) do
        if ship.state == "flying" and not ShipBehaviour.isOrdered(ship) then self:startShip(ship) end
    end
    -- The ships with orders are flown by `Nav`, in a navigation world of its own over the same bodies.
    if #ordered > 0 then
        Nav.attach(self.world)
        self.ordersAttached = true
        for _, ship in ipairs(ordered) do self:startShip(ship) end
    end
    local avoidance = self.scenarios[self.scenarioIndex].avoidance or NavConfig.avoidance
    self.nav:setAvoidanceTuning(avoidance.horizonS, avoidance.clearanceRadii, avoidance.aimFactor)
    -- Room for every ship at once: a slot is never past the number of ships.
    self.axes = ffi.new("double[?]", #self.ships * NavWorld.AxisCount())
    self.arrived = ffi.new("bool[?]", #self.ships)
end

---Gives an agent its goal: its behaviour, or to arrive at its target.
---@param ship SandboxShip
function NavigationSandbox:startShip(ship)
    if ship.behaviour then
        ShipBehaviour.start(self.nav, ship, self.ships, self.obstacles, ScenarioMetrics.RULES, self.planner)
    else
        self.nav:setArrive(ship.agent, ship.target, ScenarioMetrics.RULES.range)
    end
end

---Removes the agents of the ships whose time has come, and adds those that join. A removed ship
---keeps its body in physics and its controls are released, so it coasts. Removals come first, so
---that a ship joining at the same time takes the slot that was freed.
function NavigationSandbox:applyLifecycle()
    for _, ship in ipairs(self.ships) do
        if ship.state == "flying" and ShipBehaviour.isOrdered(ship) then
            ShipBehaviour.issueDueOrders(ship, self.ships, self.obstacles, self.simTime, self.metrics)
        end
    end
    for _, ship in ipairs(self.ships) do
        local removeAtS = ship.spec.removeAtS
        if ship.state == "flying" and removeAtS and self.simTime >= removeAtS then
            ship.freedSlot = ship.agent
            self.nav:removeAgent(ship.agent)
            ship.agent = nil
            ship.input:clearAxes()
            self.metrics:shipRemoved(ship, self.simTime)
        end
    end
    for _, ship in ipairs(self.ships) do
        if ship.state == "pending" and self.simTime >= ship.spec.joinAtS then
            self:addAgent(ship)
            self:startShip(ship)
            -- Expecting a freed slot that doesn't exist (-1) fails the run too.
            local expected = ship.spec.joinsSlotOf and (self.ships[ship.spec.joinsSlotOf].freedSlot or -1)
            self.metrics:shipJoined(ship, self.simTime, expected)
        end
    end
end

---@param index integer Index into `self.scenarios`
function NavigationSandbox:startScenario(index)
    local scenario = self.scenarios[index]
    self.scenarioIndex = index
    self.simTime = 0
    local speedScale = Metres.soloSpeedScale()
    local layoutScale = scenario.layoutScale or (scenario.speedScaled and speedScale or 1)
    Metres.setLayoutScale(layoutScale,scenario.layoutScale and layoutScale / speedScale or 1)
    self.timeLimit = Metres.duration(scenario.timeLimit or DEFAULT_TIME_LIMIT_S)

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    self.ships, self.obstacles = {}, {}
    for i, spec in ipairs(scenario.ships) do
        table.insert(self.ships, self:spawnShip(spec, i))
    end
    for i, spec in ipairs(scenario.obstacles or {}) do
        table.insert(self.obstacles, self:spawnObstacle(spec, i, scenario.safeRadiusFactor or 1))
    end
    self.zones = {}
    for i, spec in ipairs(scenario.zones or {}) do
        table.insert(self.zones, self:spawnZone(spec, i))
    end
    self.metrics = ScenarioMetrics(scenario.name, self.ships, self.obstacles, self.zones, scenario.avoidance)
    if self.metrics.plansExpected > 0 then
        self.planner = self.planner or PlanClient.start()
    end
    self:createNavigation()
    self:frameCamera(scenario)
    Log.Info("NavigationSandbox: %s: started, %d ships, %d obstacles", scenario.name, #self.ships, #self.obstacles)
end

function NavigationSandbox:endScenario()
    local scenario = self.scenarios[self.scenarioIndex]
    self.metrics:summarize(self.simTime)
    local failures = self.metrics:failures()
    if #failures > 0 then
        self.failedScenarios = self.failedScenarios + 1
        -- Log.Error raises, which would skip the remaining scenarios; the exit code reports the failure.
        Log.Warn("NavigationSandbox: %s: failed: %s (time limit %.0f s)", scenario.name,
            table.concat(failures, ", "), self.timeLimit)
    end

    if self.planner then self.planner:reset() end
    -- Registered bodies must stay in physics while the navigation worlds exist.
    if self.ordersAttached then
        Nav.detach()
        self.ordersAttached = false
        for _, ship in ipairs(self.ships) do ShipBehaviour.releaseOrders(ship) end
    end
    self.nav = nil
    for _, ship in ipairs(self.ships) do
        self.world:removeRigidBody(ship.rb)
        Registry:destroyEntity(ship.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    for _, obstacle in ipairs(self.obstacles) do
        self.world:removeRigidBody(obstacle.rb)
        Registry:destroyEntity(obstacle.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    for _, zone in ipairs(self.zones) do
        Registry:destroyEntity(zone.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.ships, self.obstacles, self.zones, self.metrics, self.world = nil, nil, nil, nil, nil
    self.axes, self.arrived = nil, nil

    if self.scenarioIndex < #self.scenarios then
        self:startScenario(self.scenarioIndex + 1)
    else
        Log.Info("NavigationSandbox: %d scenarios run, %d failed", #self.scenarios, self.failedScenarios)
        self:quit(self.failedScenarios == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

---Milliseconds since `start`, from a monotonic clock.
---@param start InstantTime
---@return number
local function msSince(start)
    return InstantTime.Now():durationSince(start)
end

---Gives a ship the cost profile its spec changes to, once it has taken the plans the spec waits for.
---@param ship SandboxShip
function NavigationSandbox:applyProfileChange(ship)
    local change = ship.spec.costProfileChange
    if not change or ship.profileChanged or ship.behaviour.plansTaken < change.afterPlans then return end
    ship.profileChanged = true
    local id = assert(Enums.CostProfile[change.to], "unknown cost profile " .. change.to)
    ship.entity:get(NavigationComponents.CostProfile):setProfile(CostProfileRegistry:get(id))
end

---The glue between the navigation step and the ships' control inputs: advance route ships whose
---waypoint is reached and ships on to the next phase of their behaviour, stop the agents of
---finished ships (except those that keep tracking a body), then copy the step's axes into the
---control inputs.
function NavigationSandbox:applyNavigation()
    self:applyLifecycle()
    self:applyZoneChanges()
    local count, stride = self.nav:slotCount(), NavWorld.AxisCount()
    self.nav:copyAxes(self.axes, count * stride)
    self.nav:copyArrived(self.arrived, count)
    if self.planner then
        for _, reply in ipairs(self.planner:poll()) do
            if reply.probe then
                self.metrics:planProbed(reply)
            else
                self.metrics:planReceived(reply, self.simTime)
                ShipBehaviour.planReceived(self.nav, reply.ship, reply.plan, self.simTime)
            end
        end
    end
    -- A ship that is not an agent (yet to join, or removed) has no axes to write: a removed
    -- ship's controls were released when it was removed.
    for _, ship in ipairs(self.ships) do
        if ship.agent then self:applyToAgent(ship) end
    end
end

---One agent's share of `applyNavigation`.
---@param ship SandboxShip A ship with an agent
function NavigationSandbox:applyToAgent(ship)
    if ship.state ~= "flying" then
        local keeps = ship.behaviour and ShipBehaviour.keepsBehaviour(ship)
        if not ship.released and not keeps then
            self.nav:clearBehaviour(ship.agent)
            ship.released = true
        end
    elseif ship.behaviour then
        self:applyProfileChange(ship)
        if ShipBehaviour.planIsStale(ship) then
            ShipBehaviour.replan(self.nav, ship, ScenarioMetrics.RULES, self.planner, self.simTime)
            self.metrics:planRequestedAgain(ship, self.simTime)
        else
            ShipBehaviour.advance(self.nav, ship, self.arrived[ship.agent], self.simTime,
                ScenarioMetrics.RULES, self.metrics)
        end
    elseif ship.route and self.arrived[ship.agent] then
        self.metrics:waypointReached(ship, self.simTime)
        self.nav:setArrive(ship.agent, ship.target, ScenarioMetrics.RULES.range)
        self.nav:refresh(ship.agent)
    end
    NavAgentHelper.writeAxes(self.axes, ship.agent, ship.entity, ship.input, self.stepS)
end

--- PreSim: the navigation step, then the control input writers; both are timed.
---@param data EventData
function NavigationSandbox:onPreSim(data)
    if not self.metrics then return end
    -- The frame's own time: the engine's delta is scaled.
    self.metrics:recordFrame(data:deltaTime() / TIME_SCALE)
    local start = InstantTime.Now()
    self.stepS = data:deltaTime()
    self.nav:step(self.stepS)
    self.stepMs = msSince(start)
    start = InstantTime.Now()
    self:applyNavigation()
    self.glueMs = msSince(start)
end

--- Sim: actuation from the control input, then the physics step.
---@param data EventData
function NavigationSandbox:onSim(data)
    if not self.metrics then return end
    -- A long frame (the first one loads shaders and assets) must not become one long physics
    -- step: ships at full speed would cross kilometres in it and tunnel through each other.
    local dt = math.min(data:deltaTime(), MAX_STEP_S)
    local start = InstantTime.Now()
    ShipFlightSystem:update(dt)
    local actuationMs = msSince(start)
    self:moveObstacles(self.simTime + dt)
    self.world:update(dt)
    self.simTime = self.simTime + dt
    self.metrics:recordTimings(self.stepMs, self.glueMs, actuationMs)
end

--- PostSim: the metrics of the step, and the end of the scenario.
---@param data EventData
function NavigationSandbox:onPostSim(data)
    if not self.metrics then return end
    -- The points that tracking ships are to be at move with their bodies: judge against where
    -- they are now.
    for _, ship in ipairs(self.ships) do ShipBehaviour.refreshTarget(ship) end
    self.metrics:update(self.world, self.simTime)
    if self.metrics:isDone() or self.simTime >= self.timeLimit then
        self:endScenario()
    end
end

---@param data EventData
function NavigationSandbox:onRender(data)
    RenderCoreSystem:render(data)
    if not self.metrics then return end

    local metrics = self.metrics
    local lines = {
        string.format("Scenario %d/%d: %s", self.scenarioIndex, #self.scenarios, metrics.name),
        string.format("Simulated: %.1f s of %.0f s", self.simTime, self.timeLimit),
        string.format("Arrived %d, waypoints %d, seek points %d, deadlocked %d, of %d ships", metrics.arrivals,
            metrics.waypoints, metrics.passes, metrics.deadlocks, #self.ships),
        string.format("Collisions: %d with obstacles, %d between ships", metrics.obstacleCollisions,
            metrics.shipCollisions),
        string.format("Navigation per frame (mean ms): step %.3f, glue %.3f, actuation %.3f",
            metrics:meanMs(metrics.timings.step), metrics:meanMs(metrics.timings.glue),
            metrics:meanMs(metrics.timings.actuation)),
    }
    self:immediateUI(function()
        for i, line in ipairs(lines) do
            DrawEx.TextAdditive(HUD_FONT, line, HUD_FONT_SIZE, HUD_X, HUD_Y + (i - 1) * HUD_LINE, HUD_W, HUD_H,
                HUD_GREY, HUD_GREY, HUD_GREY, HUD_ALPHA, HUD_ALIGN_X, HUD_ALIGN_Y)
        end
    end)
end

return NavigationSandbox
