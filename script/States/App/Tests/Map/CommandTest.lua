-- The game menu's Command tab (doc/script/map.md, "Command"): starts the Galaxy scenario with its
-- economy and everything known, lets the economy run, opens the map in the player's system and goes to
-- Command. Command must show its own modes and only the Hologram and Overlay views; each of its modes
-- must build its marks, legend and panel lines, and show round the player's assets what it is about
-- (their rings, their sensor ranges, their heat). Back on the Map tab, the Map's mode and view return.
--
--   LTHEORY_COMMAND_SHOTS   a folder: a screenshot of each mode
--   LTHEORY_COMMAND_CLOSE   frame the player's ship close instead of the system
local Scenarios = require('Config.Scenarios')
local Game = require('States.App.LTheoryRedux')

---@class CommandTest: LimitTheoryRedux
local CommandTest = Subclass("CommandTest", Game)

local SHOTS = os.getenv('LTHEORY_COMMAND_SHOTS')
-- Frames before the map opens: the economy's ships take their first jobs.
local SETTLE_FRAMES = 1200
-- Frames each mode shows.
local MODE_FRAMES = 20

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "everything"
CommandTest.autostartScenario = scenario
CommandTest.autostartSeed = 19

function CommandTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function CommandTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("CommandTest: saved %s", path)
end

function CommandTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("CommandTest: FAILED: " .. what, ...)
    end
    return ok
end

function CommandTest:finish()
    Log.Info("CommandTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The marks of the current mode, counted by kind ("ring" or "lane") and by key.
local function tally(map)
    local rings, lanes, byKey = 0, 0, {}
    for _, m in ipairs(map:modeMarks()) do
        if m.from then lanes = lanes + 1 else rings = rings + 1 end
        if m.key ~= nil then byKey[m.key] = (byKey[m.key] or 0) + 1 end
    end
    return rings, lanes, byKey
end

---Checks the mode shown now: its legend and panel lines build, and what it is about shows.
function CommandTest:checkMode(map)
    local mode = map.modes[map.mode]
    local name = mode.name
    local ok, legend = pcall(mode.systemLegend or function() return {} end, map)
    self:check(ok, "%s: the system legend builds (%s)", name, ok and "" or tostring(legend))
    legend = ok and legend or {}
    for _, e in ipairs(map.entries) do
        local fine, err = pcall(mode.bodyInfo or function() end, map, e)
        if not self:check(fine, "%s: the panel of %s builds (%s)", name, e.label or e.kind, tostring(err)) then break end
    end
    local rings, lanes = tally(map)
    local CommandMarks = require("Modules.Map.Command.CommandMarks")
    local assets = #CommandMarks.assets(map)
    Log.Info("CommandTest: %s: %d rings, %d lanes, %d legend rows, %d assets", name, rings, lanes, #legend, assets)
    self:check(assets > 0, "%s: the player's ship is an asset", name)
    self:check(#legend > 0, "%s: the legend has rows", name)
    if name == "Assets" then
        self:check(rings >= assets, "Assets: every asset is ringed (%d rings, %d assets)", rings, assets)
    elseif name == "Sensors" then
        self:check(rings >= 3 * assets, "Sensors: each asset's sensor ranges show (%d rings)", rings)
        local player = map.entries[1]
        for _, e in ipairs(map.entries) do if e.kind == "player" then player = e end end
        local r = CommandMarks.sensorRanges(player)
        self:check(r.detect > r.classify and r.classify > r.identify and r.identify > 0,
            "Sensors: the ranges fall from heard to identified (%.0f, %.0f, %.0f m)", r.detect, r.classify, r.identify)
    elseif name == "Heat" then
        self:check(rings >= assets, "Heat: each asset's heat reach shows (%d rings)", rings)
    end
    local first = legend[1]
    if first and first.key ~= nil then
        map:setFilter(first.key)
        local fine, err = pcall(map.writeSystem, map, 1)
        self:check(fine, "%s: the system draws filtered (%s)", name, tostring(err))
        map:setFilter(first.key)
    end
end

function CommandTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local GameMenu = require("Modules.Map.GameMenu")
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:setMapMode(2)
        local map = self:map()
        map:select({ system = map.here })
        local x, y, z = map:systemCenter()
        map.camera:set(x, y, z, (map.sysRadius or 1) * 0.4)
        map.follow = nil
        -- With LTHEORY_COMMAND_CLOSE, close round the player's ship: its rings at their size.
        if os.getenv('LTHEORY_COMMAND_CLOSE') then
            for _, e in ipairs(map.entries or {}) do
                if e.kind == "player" then
                    map:select({ entry = e })
                    local px, py, pz = map:toMap(map.posOf(e))
                    local CommandMarks = require("Modules.Map.Command.CommandMarks")
                    map.camera:set(px, py, pz, CommandMarks.toGame(120e3) * map.sysScale)
                    map.follow = e
                end
            end
        end
        -- The Map on Economy and the Rendered view, to come back to.
        map:setMode(3)
        map:setView(3)
        self.phase, self.frames = "enter", 0
    elseif self.phase == "enter" then
        if self.frames == 3 then
            self:toggleAssets()
        elseif self.frames == 6 then
            local map = self:map()
            self:check(GameMenu.current == "command" and GameMenu.onMap(), "K shows the Command tab, on the map")
            self:check(map:sweepProgress() < 1, "the switch to Command sweeps (%.2f)", map:sweepProgress())
            self:check(map.modeSet == "command" and #map.modes == 5, "Command shows its own modes (%s, %d)", map.modeSet, #map.modes)
            self:check(map.view == 1, "Command leaves the Rendered view for the hologram (%d)", map.view)
            map:setView(3)
            self:check(map.view ~= 3, "Command offers no Rendered view")
            map:nextView()
            self:check(map.view == 2, "R steps to the Overlay (%d)", map.view)
            map:nextView()
            self:check(map.view == 1, "and round to the Hologram (%d)", map.view)
            self.phase, self.modeIndex, self.frames = "modes", 1, 0
            map:setMode(1)
        end
    elseif self.phase == "modes" then
        -- The sweep into Command, half way.
        if SHOTS and self.modeIndex == 1 and self.frames == 6 then
            local map = self:map()
            Log.Info("CommandTest: sweep at %.2f", map:sweepProgress())
            self.shot = string.format("%s/command-0-sweep.png", SHOTS)
        end
        if self.frames < MODE_FRAMES then return end
        local map = self:map()
        if self.frames == MODE_FRAMES then
            self:checkMode(map)
            if SHOTS then self.shot = string.format("%s/command-%d-%s.png", SHOTS, map.mode, map.modes[map.mode].name) end
        end
        if self.frames < MODE_FRAMES + 2 then return end
        if self.modeIndex >= #map.modes then
            -- The cameras and the active plane, on Assets.
            map:setMode(1)
            self.phase, self.frames = "cameras", 0
            return
        end
        self.modeIndex, self.frames = self.modeIndex + 1, 0
        map:setMode(self.modeIndex)
    elseif self.phase == "cameras" then
        local map = self:map()
        local cam = map.camera
        if self.frames == 1 then
            self:check(map.cameraMode == "3d", "the map starts in 3D (%s)", map.cameraMode)
            map:cycleCamera()
            self:check(map.cameraMode == "tactical" and not map.flat, "X steps 3D -> Tactical (%s)", map.cameraMode)
            self:check(map:planeShown(), "Command in the system shows the active plane")
            self:check(map:planeHeight() == 0 and map:planeText() == "ECLIPTIC", "the plane starts on the ecliptic (%s)", map:planeText())
        elseif self.frames == 3 then
            -- It flies in on the player's ship (`TacticalCloseTest`): out again, for the view of the whole system.
            self:check(map.follow ~= nil and map.follow.kind == "player", "Tactical goes to the player's ship")
            map:letGo()
            local cx, cy, cz = map:systemCenter()
            cam:flyTo(cx, cy, cz, map:systemDistance(), 0.1)
        elseif self.frames == 60 then
            self:check(map:closeAlpha() == 0, "zoomed out it is the hologram (%.2f)", map:closeAlpha())
            self:check(math.abs(cam.pitchTarget - map:tacticalPitch()) < 1e-6, "Tactical holds its pitch (%.2f)", cam.pitchTarget)
            local before = cam.yawTarget
            cam:turn(0.3, 0.5)
            self:check(cam.yawTarget ~= before, "Tactical still turns")
            -- Up a step, then the cursor's point on the plane lies at its height.
            map:stepPlane(1)
            local hgt = map:planeHeight()
            self:check(hgt > 0, "Shift+wheel steps the plane up (%s)", map:planeText())
            local x, y, z, world = map:cursorOnPlane(cam.w * 0.5, cam.h * 0.5)
            self:check(x ~= nil and math.abs(y - map:planeMapY()) < 1e-9 * math.max(1, math.abs(y)),
                "the screen's centre meets the plane")
            if world then
                self:check(math.abs(world.y - map.originPos.y - hgt) < 1e-6 * math.max(1, hgt), "at the plane's height in the world")
            end
            map:stepPlane(-1)
            self:check(map:planeHeight() == 0, "and back down it stops at the ecliptic (%s)", map:planeText())
            map:stepPlane(-1)
            map:stepPlane(-1)
            self:check(map:planeHeight() < 0, "and on below it (%s)", map:planeText())
        elseif self.frames == 85 then
            self:check(math.abs(cam.pitch - map:tacticalPitch()) < 0.05, "Tactical keeps its pitch after a tilt (%.2f)", cam.pitch)
            Log.Info("CommandTest: tactical, plane %s, pitch %.2f", map:planeText(), cam.pitch)
            if SHOTS then
                map.planeProbe = { x = cam.w * 0.62, y = cam.h * 0.55 }
                self.shot = string.format("%s/command-tactical.png", SHOTS)
            end
        elseif self.frames == 90 then
            map:cycleCamera()
            self:check(map.cameraMode == "2d" and map.flat, "X steps Tactical -> 2D (%s)", map.cameraMode)
            map:cycleCamera()
            self:check(map.cameraMode == "3d" and not map.flat, "and round to 3D (%s)", map.cameraMode)
            map:setPlane(0)
            map.planeProbe = nil
            GameMenu.show("map")
            self.phase, self.frames = "leave", 0
        end
    elseif self.phase == "leave" and self.frames >= 3 then
        local map = self:map()
        self:check(map.modeSet == "map" and map.mode == 3, "back on the Map, its mode returns (%s, %d)", map.modeSet, map.mode)
        self:check(map.view == 3, "and its view (%d)", map.view)
        self:setMapMode(0)
        return self:finish()
    end
end

return CommandTest
