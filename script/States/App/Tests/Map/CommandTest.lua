-- The game menu's Command tab (doc/script/map.md, "Command"): starts the Galaxy scenario with its
-- economy and everything known, lets the economy run, opens the map in the player's system and goes to
-- Command. Command must show its own modes and only the Hologram and Overlay views; each of its modes
-- must build its marks, legend and panel lines, and show round the player's assets what it is about
-- (their rings, their sensor ranges, their heat). Back on the Map tab, the Map's mode and view return.
-- Last, the heat of ships far from the camera, which fly and fight as data (`DormantShipSystem`): one that
-- waits or lies docked shows cold, one under way hot, and one in a fight too, its guns' recharge with it.
--
--   LTHEORY_COMMAND_SHOTS   a folder: a screenshot of each mode
--   LTHEORY_COMMAND_CLOSE   frame the player's ship close instead of the system
local Registry = require('Core.ECS.Registry')
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Docking = require('Modules.Docking.Components').Docking
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Fitting = require('Modules.Fitting')
local Nav = require('Modules.Navigation')
local PhysicsComponents = require('Modules.Physics.Components')
local DormantShipSystem = require('Modules.Presence.Systems.DormantShipSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local Game = require('States.App.LTheoryRedux')

---@class CommandTest: LimitTheoryRedux
local CommandTest = Subclass("CommandTest", Game)

local SHOTS = os.getenv('LTHEORY_COMMAND_SHOTS')
-- Frames before the map opens: the economy's ships take their first jobs.
local SETTLE_FRAMES = 1200
-- Frames each mode shows.
local MODE_FRAMES = 20
-- Frames the ships far from the camera get to decide what they do (every 16), and the most they may take to
-- leave the scene, and then to engage.
local DECIDE_FRAMES, SETTLE_FAR_FRAMES = 40, 1800
-- Metres: how far off the ships of the far part are, how far from each other they are and the two that
-- fight, and how far one flies.
local AWAY_M, APART_M, FIGHT_M, FLIGHT_M = 5e8, 1e6, 8e3, 1e11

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

-- Far from the camera ---------------------------------------------------------------------------------------

---A ship far from everything, that goes virtual by itself once it has flown a moment.
---@param kind string
---@param owner Entity
---@param upM number metres from the first station
---@param alongM number metres
---@return Entity
local function farShip(kind, owner, upM, alongM)
    local at = SpawnerSystem:getStations()[1].entity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local position = Position(at.x + ScaleConfig:toGameUnits(alongM, "starSystem"),
        at.y + ScaleConfig:toGameUnits(upM, "starSystem"), at.z)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = false, lead = false,
        position = position })
    DormantShipSystem:allow(ship)
    return ship
end

---Three haulers, to wait, to dock and to fly off, and two frigates that are enemies, each on a patrol
---that has the other in reach.
function CommandTest:spawnFar()
    local lawful, marauder
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if FactionManager:isMarauders(entry.entity) then
            marauder = marauder or entry.leader
        elseif #entry.stations > 0 then
            lawful = lawful or entry.leader
        end
    end
    if not marauder then
        marauder = select(2, SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, credits = 0 }))
    end
    self.far = {
        waiting = farShip("Hauler", lawful, AWAY_M, APART_M),
        flying = farShip("Hauler", lawful, AWAY_M, 2 * APART_M),
        docked = farShip("Hauler", lawful, AWAY_M, 3 * APART_M),
        first = farShip("Frigate", lawful, AWAY_M, 0),
        second = farShip("Frigate", marauder, AWAY_M, FIGHT_M),
    }
    for _, ship in ipairs({ self.far.first, self.far.second }) do
        local at = ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        local on = Position(at.x, at.y, at.z + ScaleConfig:toGameUnits(FIGHT_M, "starSystem"))
        ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { Position(at.x, at.y, at.z), on }))
    end
end

---@return boolean Whether every one of them is virtual
function CommandTest:areFar()
    for _, ship in pairs(self.far) do
        if not Registry:hasEntity(ship) or not DormantShipSystem:isDormant(ship) then return false end
    end
    return true
end

---Puts a ship straight into a port of a station that is out of the player's sight too.
---@param ship Entity
---@return boolean Whether one had a port for it
function CommandTest:putInPort(ship)
    local eye = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local station = entry.entity
        local away = station:get(PhysicsComponents.RigidBody):getRigidBody():getPos():distance(eye)
        if away > 2 * DormantShipSystem.sleepRange and DockingSystem:requestDock(ship, station, true, true) then
            local docking = ship:get(Docking)
            if docking:getPort() then
                DockingSystem:dropOrder(docking)
                DockingSystem:holdBody(ship)
                docking:setPhase(Enums.DockingPhase.Docked)
                return true
            end
            DockingSystem:release(ship)
        end
    end
    return false
end

---Puts one hauler in a port, and sends one off across the system.
function CommandTest:sendFar()
    self:check(self:putInPort(self.far.docked), "a station out of sight has a port for a hauler")
    local at = self.far.flying:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    Nav.order(self.far.flying, Nav.Orders.MoveTo {
        target = Position(at.x + ScaleConfig:toGameUnits(FLIGHT_M, "starSystem"), at.y, at.z) })
end

---@return boolean Whether the two frigates have engaged each other
function CommandTest:areFighting()
    return self.far.first:get(Factions.CombatAgent):getTarget() == self.far.second.id
        and self.far.second:get(Factions.CombatAgent):getTarget() == self.far.first.id
end

---Checks the heat the map shows of the ships far from the camera.
function CommandTest:checkFar(map)
    if not self:check(self:areFar(), "Heat: they are still virtual") then return end
    self:check(DockingSystem:isDocked(self.far.docked), "Heat: far off, a ship lies docked")
    self:check(self:areFighting(), "Heat: far off, two enemies fight")
    local heat, hot = require("Modules.Map.Command.CommandMarks").heatNow(map), {}
    for name, ship in pairs(self.far) do
        hot[name] = heat[ship.id] or 0
        Log.Info("CommandTest: far off, %s runs at %.2f", name, hot[name])
    end
    self:check(hot.waiting > 0 and hot.waiting < 0.12, "Heat: far off, a hauler that waits is cold (%.2f)", hot.waiting)
    self:check(hot.docked > 0 and hot.docked < 0.12, "Heat: and so is one in a port (%.2f)", hot.docked)
    self:check(hot.flying > 3 * hot.waiting, "Heat: one under way is hot (%.2f)", hot.flying)
    for _, name in ipairs({ "first", "second" }) do
        local slots, recharge = self.far[name]:get(Fitting.Components.Slots), 0
        for _, slot in ipairs(slots:getSlots()) do
            local module = slots:getModule(slot.id)
            if module and module.type == "capacitor" then
                recharge = math.max(recharge, slots:getPower():levelOf(slot.id))
            end
        end
        self:check(hot[name] > 0.2 and recharge > 0,
            "Heat: a frigate in a fight is hot (%.2f), its guns' recharge with it (%.2f)", hot[name], recharge)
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
        self:spawnFar()
        self.phase, self.frames = "far", 0
    elseif self.phase == "far" then
        if self.frames < SETTLE_FAR_FRAMES and not self:areFar() then return end
        if not self:check(self:areFar(), "ships far from the camera go virtual") then return self:finish() end
        self:sendFar()
        self.phase, self.frames = "settle", 0
    elseif self.phase == "settle" then
        if self.frames < SETTLE_FAR_FRAMES and self:areFar() and not self:areFighting() then return end
        self.phase, self.frames = "heat", 0
    elseif self.phase == "heat" and self.frames >= DECIDE_FRAMES then
        self:checkFar(self:map())
        self:setMapMode(0)
        return self:finish()
    end
end

return CommandTest
