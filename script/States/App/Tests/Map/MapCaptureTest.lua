-- Scripted views of the in-game map (doc/script/map.md), for captures and measurements: starts the
-- Galaxy scenario, opens the map and runs a script of views over the frames, so a capture
-- (LTHEORY_CAPTURE, LTHEORY_CAPTURE_EXTRA_FRAMES) saves the same views every run. The map steps its
-- clock by 1/60 s a frame here, so its fades and flights land on the same frames whatever the
-- frame rate.
--
--   LTHEORY_MAP            "<frame>:<actions>;..." with frames counted from the game's first input
--                          and actions separated by commas (see `ACTIONS` below), e.g.
--                          "20:open,galaxy,mode=2;80:flat=1;140:mode=4"
--   LTHEORY_MAP_STATS      every that many frames, log the map's CPU time a frame and the renderer's
--   LTHEORY_GALAXY_COUNT   an exact number of systems for the galaxy (default: New Game's settings)
--   LTHEORY_GALAXY_DIMS    2 or 3
--   LTHEORY_GALAXY_SHAPE   the galaxy's shape (`Enums.Gen.GalaxyShapes`)
--   LTHEORY_MAP_SCENARIO   another scenario's id (default Galaxy), e.g. SinglePlanetWithBelt
--   LTHEORY_MAP_ECONOMY    the scenario's economy density (its ships), e.g. 1
--   LTHEORY_MAP_KNOWLEDGE  what the player knows at the start (`DiscoveryDefs.StartKnowledge`), e.g.
--                          home: the map shows only that (default: everything, discovery off)
--   LTHEORY_MAP_HISTORY    years of the universe's history to run first (default none), for the
--                          history's holders and measures; needs an economy (LTHEORY_MAP_ECONOMY)
--   LTHEORY_MAP_SPREAD     how the history spreads (`GenConfig.historySpread`), e.g. StandardSpread as in a new game
--                          (default: OpenSpread)
--   LTHEORY_MAP_SHOTS      the folder the action `shot=<name>` saves <name>.png in (default: the working folder)
--
--   ./target/release/ltr Map/MapCaptureTest
local Scenarios = require('Config.Scenarios')
local Game      = require('States.App.LTheoryRedux')

---@class MapCaptureTest: LimitTheoryRedux
local MapCaptureTest = Subclass("MapCaptureTest", Game)

local STATS_EVERY = tonumber(os.getenv('LTHEORY_MAP_STATS') or '')
local STEP = 1 / 60
local SHOTS = os.getenv('LTHEORY_MAP_SHOTS') or '.'

-- The Galaxy scenario (or LTHEORY_MAP_SCENARIO), with the galaxy's settings and the economy from the
-- environment when given.
local scenario = {}
for key, value in pairs(Scenarios.find(os.getenv('LTHEORY_MAP_SCENARIO') or "Galaxy")) do scenario[key] = value end
scenario.economyDensity = tonumber(os.getenv('LTHEORY_MAP_ECONOMY') or '') or scenario.economyDensity
scenario.knowledge = os.getenv('LTHEORY_MAP_KNOWLEDGE') or scenario.knowledge
scenario.historyYears = tonumber(os.getenv('LTHEORY_MAP_HISTORY') or '') or scenario.historyYears
scenario.historySpread = os.getenv('LTHEORY_MAP_SPREAD') or scenario.historySpread
do
    local count = tonumber(os.getenv('LTHEORY_GALAXY_COUNT') or '')
    local dims = tonumber(os.getenv('LTHEORY_GALAXY_DIMS') or '')
    if count or dims then
        local settings = {}
        for key, value in pairs(GameState.gen.galaxy) do settings[key] = value end
        settings.count = count or settings.count
        settings.dimensions = dims or settings.dimensions
        scenario.galaxySettings = settings
    end
end
local shape = os.getenv('LTHEORY_GALAXY_SHAPE')
if shape then
    scenario.galaxy = DeepClone(scenario.galaxy)
    scenario.galaxy.galaxy.shape = { type = Enums.Gen.Rule.Fixed, value = shape }
end
MapCaptureTest.autostartScenario = scenario
MapCaptureTest.autostartSeed = 19

-- The script: actions by frame.
local script = {}
for frame, actions in (os.getenv('LTHEORY_MAP') or ''):gmatch("(%d+):([^;]+)") do script[tonumber(frame)] = actions end

---The farthest system the player's reaches, a long route.
local function farthest(map)
    local far, most = nil, -1
    for id, hops in pairs(map.data.hops) do
        if hops > most or (hops == most and id < far) then far, most = id, hops end
    end
    return far
end

-- What each action does to the map (`value`: what follows its `=`).
local ACTIONS = {
    mode = function(map, value) map:setMode(tonumber(value) or 1) end,
    view = function(map, value) map:setView(tonumber(value) or 1) end,
    flat = function(map, value) map:setFlat(value ~= "0") end,
    search = function(map, value) map:setSearch(value) end,
    focus = function(map) map:flyTo(map.selected) end,
    -- The right-click menu, opened at the selection.
    menu = function(map)
        local e = map.selected and map.selected.entry
        if not (e and e.mx) then return end
        local x, y = map.camera:project(e.mx, e.my, e.mz)
        if x then map:openMenu(map.selected, x, y) end
    end,
    spin = function(map, value) map.spin = tonumber(value) end,
    galaxy = function(map)
        local d = map.data
        map.camera:set(0, d.planeY or 0, 0, (d.radius or 1) * 1.7)
        map.follow = nil
    end,
    system = function(map)
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, map:systemDistance())
        map.follow = nil
    end,
    -- The system `value` of the screen's height wide (`MapView:systemSize`), seen from over its middle.
    size = function(map, value)
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, map.sysRadius / ((tonumber(value) or 1) * math.tan(map.camera.fovY * 0.5)))
        map.follow = nil
    end,
    -- 2d, 3d or tactical.
    camera = function(map, value) map:setCameraMode(value) end,
    -- As the Tab key: from the system out to the galaxy, and back.
    tab = function(map) map:toggleScale() end,
    fly = function(map, value)
        if value == "galaxy" then map:overview() else map:flyTo({ system = map.here }) end
    end,
    yaw = function(map, value)
        local a = math.rad(tonumber(value) or 0)
        map.camera.yaw, map.camera.yawTarget = a, a
    end,
    pitch = function(map, value)
        local a = math.rad(tonumber(value) or 45)
        map.camera.pitch, map.camera.pitchTarget = a, a
    end,
    dist = function(map, value)
        local v = tonumber(value) or 1
        map.camera.dist, map.camera.distTarget = v, v
    end,
    -- The whole galaxy from so many of its radii.
    away = function(map, value)
        local d = map.data
        map.camera:set(0, d.planeY or 0, 0, (d.radius or 1) * (tonumber(value) or 1.7))
        map.follow = nil
    end,
    -- Scroll steps (positive in), within the zoom's limits, at once.
    zoom = function(map, value)
        map.camera:zoom(tonumber(value) or 0, 0.25)
        map.camera.dist = map.camera.distTarget
    end,
    -- A legend entry's filter, by its place in the list.
    filter = function(map, value)
        local mode = map.modes[map.mode]
        local list = mode.legend and mode.legend(map.data) or {}
        local entry = list[tonumber(value) or 1]
        if entry and entry.key ~= nil then map:setFilter(entry.key) end
    end,
    -- here, a system id, the first planet, station or ship, the player's ship, else the farthest system.
    select = function(map, value)
        if value == "here" then
            map:select({ system = map.here })
        elseif value == "planet" or value == "station" or value == "ship" or value == "player" then
            for _, e in ipairs(map.entries) do
                if e.kind == value then
                    map:select({ entry = e })
                    break
                end
            end
        elseif tonumber(value) then
            map:select({ system = tonumber(value) })
        elseif map.data.count > 0 then
            map:select({ system = farthest(map) })
        end
    end,
}

---The game's map, stepped evenly and measured here: its first use wraps it.
function MapCaptureTest:map()
    local map = Game.map(self)
    if map.captureWrapped then return map end
    map.captureWrapped = true
    local prepare, draw = map.prepare, map.draw
    local stats = { frames = 0, cpu = 0 }
    function map.prepare(m, _)
        local clock = TimeStamp.Now()
        if m.spin then m.camera.yawTarget = m.camera.yawTarget + m.spin * STEP end
        prepare(m, STEP)
        stats.cpu = stats.cpu + clock:getElapsed()
    end
    function map.draw(m, w, h)
        local clock = TimeStamp.Now()
        draw(m, w, h)
        stats.cpu = stats.cpu + clock:getElapsed()
        stats.frames = stats.frames + 1
        if STATS_EVERY and stats.frames >= STATS_EVERY then
            local d, f = m.data, m.frame or {}
            Log.Info("MAP_STATS systems=%d links=%d bodies=%d orbits=%d map_cpu_ms=%.3f render_thread_ms=%.2f gpu_ms=%.2f",
                d.count, d.graph and #d.graph.links or 0, f.bodies or 0, f.orbits or 0,
                stats.cpu * 1000 / stats.frames, tonumber(Renderer:statsFrameTimeUs()) / 1000,
                Renderer:statsGpuAvailable() and tonumber(Renderer:statsGpuTotalUs()) / 1000 or -1)
            stats.frames, stats.cpu = 0, 0
        end
    end
    return map
end

---Runs the script's actions of this frame: `open` and `close` open and close the map, `autopilot` and
---`drive` press the map's autopilot and travel drive buttons, `shot` saves this frame's picture and `quit`
---ends the run, the rest act on the map.
function MapCaptureTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse then return end
    self.scriptFrame = (self.scriptFrame or 0) + 1
    local actions = script[self.scriptFrame]
    if not actions then return end
    Log.Info("MapCaptureTest frame %d: %s", self.scriptFrame, actions)
    if actions:find("open") and self.mapMode ~= 2 then self:setMapMode(2) end
    local map = self:map()
    for act in actions:gmatch("[^,]+") do
        local key, value = act:match("^%s*([%w_]+)=?(.-)%s*$")
        if key == "close" then
            self:setMapMode(0)
        elseif key == "autopilot" then
            -- As the autopilot's key or button: fly to the selection, or cancel.
            map:runPilotAction()
        elseif key == "drive" then
            -- As the travel drive's button: engage or stop it.
            map.pilot.toggleDrive()
        elseif key == "shot" then
            self.mapShot = value
        elseif key == "quit" then
            self:quit()
        elseif ACTIONS[key] then
            ACTIONS[key](map, value)
        end
    end
end

---@param data EventData
function MapCaptureTest:onPostRender(data)
    Game.onPostRender(self, data)
    if not self.mapShot then return end
    self:captureSave(string.format("%s/%s.png", SHOTS, self.mapShot))
    self.mapShot = nil
end

return MapCaptureTest
