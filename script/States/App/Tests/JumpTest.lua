--[[
Jump test: boots the real game (Meridian) and travels the gate network.

1. Starts a Custom game (Single Planet home) and checks the galaxy and its gates.
2. Opens the Galaxy Map and plots a course to the farthest system (by jumps).
3. Sets the course and jumps along it gate by gate, checking after each
   jump that the ship is in the right system, next to the gate it came
   through, and that the course carries on.
4. Flies the ship through a gate (moved across the ring's plane, through
   its opening) and checks that this jumps too.
5. Starts a Custom game with a Small galaxy and checks its size.

It takes screenshots on the way (./screenshot/): the galaxy map, each
arrival.

Run it from the repository root after a build:

    ./bin/ltr JumpTest

Exit code 0 and "JumpTest: passed". A failed check stops the game with its
error and exit code 1. It needs a GPU and a window, so CI does not run it.
]]

---@class JumpTestGame : Meridian
local Game = require('States.App.Meridian')
local Scenarios = require('Config.Scenarios')
local GalaxyGenerator = require('Modules.Navigation.Managers.GalaxyGenerator')
local GalaxyMap = require('Modules.Navigation.Systems.GalaxyMap')
local JumpGateSystem = require('Modules.Navigation.Systems.JumpGateSystem')
local PhysicsComponents = require('Modules.Physics.Components')
local Custom = require('Config.Scenarios.Custom')
local GameRules = require('Shared.GameRules')

-- Custom's options (Config/Scenarios/Custom.lua)
local SINGLE_PLANET, SMALL_GALAXY = 5, 1
assert(Custom.systems[SINGLE_PLANET].ruleset == "SinglePlanetWithBelt")
assert(Custom.galaxySizes[SMALL_GALAXY].name == "Small")
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local Screenshot = require('Render.ScreenCap')

local GAME_SEED = 7
local SETTLE_FRAMES = 20 -- frames after building or jumping, before checking

Config.paths.files = Directory.GetPrefPath(Config.org, 'JumpTest')
os.remove(Config.paths.files .. Config.userInitFilename .. Config.userInitFiletype)

---@param condition boolean|TableVal|nil
---@param message string
local function check(condition, message, ...)
    if not condition then
        error("JumpTest: " .. string.format(message, ...), 2)
    end
end

local function shipPos()
    return Game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
end

---@return Galaxy
local function theGalaxy()
    return assert(Game.galaxy, "JumpTest: the game has no galaxy")
end

---@param id integer
local function systemName(id)
    return theGalaxy().systems[id].name
end

--- Right after a jump from `fromId`: the ship was placed by the gate back to
--- `fromId`, and is still near it. Checked on the first frame after the jump:
--- on a course the autopilot sets off for the next gate at once.
---@param fromId integer
local function checkArrival(fromId)
    local back = JumpGateSystem:gateTo(Game.gateWatch, fromId)
    check(back, "%s has no gate back to %s", systemName(Game.currentSystemId), systemName(fromId))
    assert(back)
    local arrival = Game.lastArrival
    check(arrival and arrival.gate == back, "the ship did not arrive at the gate back")
    local placed = arrival.position:distance(back.position)
    local expected = back.radius * Config.game.jumpGates.arrivalDistance
    check(math.abs(placed - expected) < 1e-3, "ship placed %.3f from the gate (expected %.3f)", placed, expected)
    local now = shipPos():distance(back.position)
    check(now < Config.game.jumpGates.activationRange, "ship already %.3f from the gate", now)
    check(#Game.jumpGates == #theGalaxy().systems[Game.currentSystemId].links,
        "%s has %d gates for %d links", systemName(Game.currentSystemId), #Game.jumpGates,
        #theGalaxy().systems[Game.currentSystemId].links)
end

-- The steps, each a function run once; it returns the frames to wait before
-- the next one, or `wait` to be called again next frame.
---@type { name: string, fn: fun(): (integer|boolean|string|nil), done?: boolean }[]
local steps = {}
---@class JumpTestState
---@field target integer|nil the system the course goes to
---@field route integer[]|nil
---@field arrivedFrom integer|nil the system of the last jump
---@field arrivalChecked boolean|nil
---@field startWait integer|nil
---@field settle integer|nil
---@field flyFrom integer|nil
---@field flyTo integer|nil
---@field flyWait integer|nil
---@field flyRadius number|nil
---@field flyMoved boolean|nil
---@field flyCross (fun(t: number): Position)|nil the point `t` along the gate's axis, off its centre
local state = {}

---@param name string
---@param fn fun(): (integer|boolean|string|nil)
local function step(name, fn)
    steps[#steps + 1] = { name = name, fn = fn }
end

step("start", function()
    ---@async
    local function build() Game:startGame(GAME_SEED, Scenarios.find("Custom", { system = SINGLE_PLANET })) end
    Game:buildNow(build)
    return SETTLE_FRAMES
end)

step("galaxy", function()
    local galaxy = theGalaxy()
    local cfg = GameRules:galaxyConfig()
    check(#galaxy.systems >= cfg.systemCount.min and #galaxy.systems <= cfg.systemCount.max,
        "%d systems", #galaxy.systems)
    for _, system in ipairs(galaxy.systems) do
        check(#system.links >= 1, "%s has no links", system.name)
        check(#system.links <= cfg.maxLinksPerSystem, "%s has %d links", system.name, #system.links)
        check(GalaxyGenerator:route(galaxy, 1, system.id), "%s unreachable", system.name)
    end
    check(#Game.jumpGates == #galaxy.systems[1].links, "%d gates for %d links",
        #Game.jumpGates, #galaxy.systems[1].links)
    Log.Info("JumpTest: %d systems, %d links, %d gates here", #galaxy.systems, #galaxy.links, #Game.jumpGates)

    -- The farthest system, in jumps
    local best, bestRoute = nil, {}
    for _, system in ipairs(galaxy.systems) do
        local route = GalaxyGenerator:route(galaxy, 1, system.id)
        if route and #route > #bestRoute then best, bestRoute = system, route end
    end
    assert(best)
    state.target, state.route = best.id, bestRoute
    Log.Info("JumpTest: course to %s, %d jumps", best.name, #bestRoute)
    return 1
end)

step("galaxy map", function()
    -- As M pressed twice would (system, galaxy), then a click on the target
    Game.mapMode = 2
    Game.galaxyMapState.enabled = true
    GalaxyMap:open(Game.galaxyMapState, theGalaxy(), Game.currentSystemId, nil)
    Game.galaxyMapState.selectedId = state.target
    Game.galaxyMapState.route = GalaxyGenerator:route(theGalaxy(), Game.currentSystemId, state.target)
    return 5
end)

step("galaxy map screenshot", function()
    Screenshot()
    Game.mapMode = 0
    Game.galaxyMapState.enabled = false
    Game.mapClosedFrame = true
    Game:setCourse(state.route)
    check(Game.course and #Game.course == #state.route, "course not set")
    return 2
end)

-- One jump along the course per call, until it is done
step("course", function()
    if Game.jump then return "wait" end
    if state.arrivedFrom then
        -- The jump starts in a simulation step after the ship was moved
        if Game.currentSystemId == state.arrivedFrom then
            state.startWait = (state.startWait or 0) + 1
            check(state.startWait < SETTLE_FRAMES, "no jump from %s", systemName(state.arrivedFrom))
            return "wait"
        end
        state.startWait = 0
        if not state.arrivalChecked then
            checkArrival(assert(state.arrivedFrom))
            check(Game.course == nil or AutoPilotSystem:isActive(Game.playerShip),
                "the course did not carry on from %s", systemName(Game.currentSystemId))
            Log.Info("JumpTest: arrived in %s", systemName(Game.currentSystemId))
            state.arrivalChecked = true
            -- The test moves the ship itself: stop the autopilot's flight
            -- (the course stays), or the ship carries its speed into the move
            AutoPilotSystem:disengage(Game.playerShip)
        end
        -- The screenshot once the screen has faded back in
        if (state.settle or 0) < SETTLE_FRAMES then
            state.settle = (state.settle or 0) + 1
            return "wait"
        end
        Screenshot()
        state.arrivedFrom, state.settle, state.arrivalChecked = nil, 0, nil
    end

    if not Game.course then
        check(Game.currentSystemId == state.target, "course ended in %s, not %s",
            systemName(Game.currentSystemId), systemName(state.target))
        return 1
    end

    -- Instead of the autopilot's flight: put the ship in range of the gate
    -- it heads for; the course jumps on its own from there.
    local gate = JumpGateSystem:gateTo(Game.gateWatch, Game.course[1])
    check(gate, "no gate to the course's next system")
    assert(gate)
    local rb = Game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local a = gate.axis
    rb:setPos(Position(gate.position.x - a.x * gate.radius * 2, gate.position.y - a.y * gate.radius * 2,
        gate.position.z - a.z * gate.radius * 2))
    state.arrivedFrom = Game.currentSystemId
    return "wait"
end)

step("fly through", function()
    if state.flyFrom == nil then
        local gate = Game.jumpGates[1]
        state.flyFrom, state.flyTo = Game.currentSystemId, gate.destination.id
        local rb = Game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        local a = gate.axis
        -- In front of the ring, off-centre but inside the opening...
        local off = gate.radius * 0.4
        local side = math.abs(a.y) < 0.9 and Vec3f(0, 1, 0) or Vec3f(1, 0, 0)
        ---@param t number
        state.flyCross = function(t)
            return Position(gate.position.x + a.x * t + side.x * off,
                gate.position.y + a.y * t + side.y * off,
                gate.position.z + a.z * t + side.z * off)
        end
        rb:setPos(state.flyCross(-gate.radius))
        state.flyRadius = gate.radius
        return "wait"
    end
    if not state.flyMoved then
        -- ...then behind it: the path crossed the plane inside the opening
        Game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(state.flyCross(state.flyRadius))
        state.flyMoved = true
        return "wait"
    end
    if Game.jump then return "wait" end
    if Game.currentSystemId ~= state.flyTo and (state.flyWait or 0) < SETTLE_FRAMES then
        state.flyWait = (state.flyWait or 0) + 1
        return "wait"
    end
    check(Game.currentSystemId == state.flyTo, "flying through the gate to %s left the ship in %s",
        systemName(state.flyTo), systemName(Game.currentSystemId))
    checkArrival(assert(state.flyFrom))
    Log.Info("JumpTest: flew through to %s", systemName(state.flyTo))
    return 1
end)

step("small galaxy", function()
    Game:returnToMainMenu()
    return 3
end)

step("small galaxy start", function()
    ---@async
    local function build() Game:startGame(GAME_SEED, Scenarios.find("Custom", { galaxy = SMALL_GALAXY })) end
    Game:buildNow(build)
    return SETTLE_FRAMES
end)

step("small galaxy size", function()
    local size = Custom.galaxySizes[SMALL_GALAXY]
    local count = #theGalaxy().systems
    check(count >= size.min and count <= size.max, "a Small galaxy has %d systems", count)
    return 1
end)

local current, waitFrames = 0, 0

local function advance()
    if current > #steps then return end
    if waitFrames > 0 then
        waitFrames = waitFrames - 1
        return
    end
    if current == 0 or steps[current].done then
        current = current + 1
        if current > #steps then
            Log.Info("JumpTest: passed")
            Engine:exit()
            return
        end
        Log.Info("JumpTest: %s", steps[current].name)
    end
    local result = steps[current].fn()
    if result == "wait" then return end
    steps[current].done = true
    waitFrames = type(result) == "number" and result or 0
end

-- After the game's own onInit
function Game:afterInit()
    GameState.render.fullscreen = false
    Window:setFullscreen(false, false)
    self:soundOff()
end

local gameOnPreRender = Game.onPreRender
-- the game's own, wrapped
---@param data EventData
Game.onPreRender = function(self, data)
    gameOnPreRender(self, data)
    advance()
end

return Game
