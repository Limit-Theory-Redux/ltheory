-- Discovery testbed: starts the game into the default scenario with its economy (seed 1), knowing
-- only the home planet and its stations (`knowledge = "home"`), and gives keys that make finds
-- without flying for them, so the discovery HUD, map, missions and cartographic agency can be tried:
--
--   F4       a ship near the player's is lost: its distress call is a signal to answer
--   R        the player's ship moves next to the nearest thing it has heard of but not mapped,
--            facing it (a heard thing's search area centre), to pinpoint and survey it
--
-- The rest is the normal game: H scans the system, M the map, Y the Missions panel, F6 / F9 save and
-- load; docked, the Cartographic Agency screen sells the data.
--
--   LTHEORY_MUTE=1 ./bin/ltr Testbeds/Discovery
--
--   LTHEORY_DISCOVERY_SHOTS=<dir>  a scripted run instead: the flight view and the map at the start;
--                                  a scan, the flight view and the map after it, and the flight view
--                                  once that is no news; a survey up close;
--                                  docked at the nearest known
--                                  station, the Cartographic Agency screen; then it quits. The files are
--                                  flight.png, map.png, scan.png, map-scan.png, quiet.png, survey.png and
--                                  agency.png. The galaxy's unknown stars: Map/MapCaptureTest with
--                                  LTHEORY_MAP_KNOWLEDGE=home.
--
-- Design: doc/script/discovery.md

local PhysicsComponents   = require('Modules.Physics.Components')
local Scenarios           = require('Config.Scenarios')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local QueryKinds          = require('Shared.Query.QueryKinds')
local DiscoveryDefs       = require('Shared.Definitions.DiscoveryDefs')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Discovery           = require('Modules.Discovery')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Actions             = require('Input.ActionBindings.DiscoveryTestbedActions')
local Game                = require('States.App.LTheoryRedux')

local Level, Knowledge, Things = DiscoveryDefs.Level, Discovery.Knowledge, Discovery.Things

---@class DiscoveryTestbed: LimitTheoryRedux
local DiscoveryTestbed = Subclass("DiscoveryTestbed", Game)

-- How long a line about the last key stays, real seconds.
local MESSAGE_S = 6
-- Frames a docking may take in the scripted run before it gives up on the agency's shot.
local DOCK_FRAMES = 3000

-- The scripted run's steps, by frames since the player's ship was there.
local SHOTS = os.getenv('LTHEORY_DISCOVERY_SHOTS')
local SCRIPT = {
    { 60, "shot", "flight" }, { 70, "map" }, { 130, "shot", "map" }, { 140, "unmap" },
    { 150, "scan" }, { 420, "shot", "scan" }, { 430, "map" }, { 490, "shot", "map-scan" },
    { 500, "unmap" }, { 890, "shot", "quiet" }, { 900, "jump" },
    { 1160, "shot", "survey" }, { 1170, "dock" },
}

local function bodyOf(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody() or nil
end

local function say(game, text, ...)
    game.scenarioData.message = string.format(text, ...)
    game.scenarioData.messageAt = Engine:getTime()
    Log.Info("Discovery testbed: %s", game.scenarioData.message)
end

---Where a thing is to the player: a heard thing at its search area's centre.
---@param thing DiscoveryThing
---@return Position|nil
local function believedAt(thing)
    local p = Things.positionOf(thing)
    local record = Knowledge:recordOf(thing.space, thing.key)
    local fuzz = record and record.level < Level.Located and record.fuzz
    if p and fuzz then p = Position(p.x + fuzz.x, p.y + fuzz.y, p.z + fuzz.z) end
    return p
end

---F4: the agent nearest the player's ship is lost 3 km off it, and calls for help.
local function loseShip(game)
    local ship = PlayerManager:getShip()
    local here = ship and QueryKinds.positionOf(ship)
    if not here then return end
    local best, bestD
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        local entity = agent.entity
        if entity and entity:isValid() and entity.id ~= ship.id then
            local d = here:distance(QueryKinds.positionOf(entity))
            if not bestD or d < bestD then best, bestD = agent, d end
        end
    end
    if not best then return say(game, "No ship to lose") end
    local offset = ScaleConfig:toGameUnits(3e3, "starSystem")
    bodyOf(best.entity):setPos(Position(here.x + offset, here.y, here.z))
    SpawnerSystem:removeShip(best)
    say(game, "%s was lost 3 km off", best.name)
end

---R: the player's ship is moved next to the nearest thing it has heard of or located but not
---mapped (a heard thing's search area centre), and turned to face it, at rest.
local function jumpToFind(game)
    local ship = PlayerManager:getShip()
    local body = bodyOf(ship)
    local here = body and body:getPos()
    if not here then return end
    local best, bestD, bestAt
    for _, thing in ipairs(Discovery.System.things) do
        local level = Knowledge:levelOf(thing.space, thing.key)
        local def = DiscoveryDefs.Things[thing.what]
        if level > Level.Unknown and level < Level.Mapped and def and def.mapS and thing.what ~= "star" then
            local at = believedAt(thing)
            local d = at and here:distance(at)
            if d and (not bestD or d < bestD) then best, bestD, bestAt = thing, d, at end
        end
    end
    if not best then return say(game, "Nothing heard of to fly to: scan with H") end
    -- Close enough to survey it once it is pinpointed: half its survey distance.
    local stand = math.max(best.radius or 0, 1) * DiscoveryDefs.Things[best.what].survey * 0.5
    local dx, dy, dz = here.x - bestAt.x, here.y - bestAt.y, here.z - bestAt.z
    local k = stand / math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
    body:setPos(Position(bestAt.x + dx * k, bestAt.y + dy * k, bestAt.z + dz * k))
    local look = Vec3f(-dx, -dy, -dz):normalize()
    body:setRot(Quat.FromLookUp(look, Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    say(game, "Moved next to %s", Things.kindName(best.what, best.entity))
end

---The station nearest the player's ship that the player has surveyed, or nil.
local function nearestKnownStation()
    local here = QueryKinds.positionOf(PlayerManager:getShip())
    local best, bestD
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        if entity and entity:isValid() and Knowledge:entityLevel(entity) >= Level.Surveyed then
            local d = here:distance(QueryKinds.positionOf(entity))
            if not bestD or d < bestD then best, bestD = entity, d end
        end
    end
    return best
end

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
scenario.knowledge = "home"

function scenario.onInput(game, dt)
    for _, binding in pairs(Actions) do binding:update(dt) end
    if Actions.Lose:isPressed() then loseShip(game) end
    if Actions.Jump:isPressed() then jumpToFind(game) end
end

scenario.controls = {
    { keys = "F4", action = "Lose a ship nearby" },
    { keys = "R", action = "Move to the nearest unmapped find" },
}

function scenario.overlayLines(game)
    local data = game.scenarioData
    local lines = {
        "DISCOVERY TESTBED   H scan   R to a find   F4 lose a ship   M map   Y missions",
        require('Modules.UI.Systems.DiscoveryRenderSystem'):countsText() or "Nothing counted: scan with H",
    }
    if data.message and Engine:getTime() - (data.messageAt or 0) < MESSAGE_S then lines[#lines + 1] = data.message end
    return lines
end

---The scripted run's docking: placed by the nearest known station, docked, then the agency shown.
function DiscoveryTestbed:dockStep()
    local dock = self.docking
    dock.frames = dock.frames + 1
    if dock.frames > DOCK_FRAMES then
        Log.Warn("Discovery testbed: no docking in time (at %s), no agency shot", dock.step)
        return self:quit(Core.ExitCode.Failure)
    end
    if dock.step == "place" then
        dock.station = nearestKnownStation()
        if not dock.station then
            Log.Warn("Discovery testbed: no known station to dock at")
            return self:quit(Core.ExitCode.Failure)
        end
        local station = bodyOf(dock.station)
        local p, r = station:getPos(), station:getBoundingRadius()
        bodyOf(self.playerShip):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        bodyOf(self.playerShip):setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        dock.step = "reach"
    elseif dock.step == "reach" then
        if PlayerDockingSystem.inReach == dock.station then
            PlayerDockingSystem:dock()
            dock.step = "docking"
        end
    elseif dock.step == "docking" then
        if PlayerDockingSystem:isDocked() then
            DockedScreen.show("Cartographic Agency")
            dock.step, dock.shownAt = "shown", dock.frames
        end
    elseif dock.step == "shown" and dock.frames - dock.shownAt == 40 then
        self.pendingShot = SHOTS .. "/agency.png"
        dock.step = "quit"
    elseif dock.step == "quit" and not self.pendingShot then
        self:quit(Core.ExitCode.Success)
    end
end

---The scripted run (`LTHEORY_DISCOVERY_SHOTS`): its steps on their frames.
---@param data EventData
function DiscoveryTestbed:onInput(data)
    Game.onInput(self, data)
    if not SHOTS or not self.playerShip then return end
    self.shipFrames = (self.shipFrames or 0) + 1
    if self.docking then return self:dockStep() end
    for _, step in ipairs(SCRIPT) do
        if step[1] == self.shipFrames then
            local what = step[2]
            if what == "map" then self:setMapMode(2)
            elseif what == "unmap" then self:setMapMode(0)
            elseif what == "scan" then
                if not Discovery.System:startScan() then Log.Warn("Discovery testbed: the scan did not start") end
            elseif what == "jump" then jumpToFind(self)
            elseif what == "dock" then self.docking = { step = "place", frames = 0 }
            elseif what == "shot" then self.pendingShot = SHOTS .. "/" .. step[3] .. ".png" end
        end
    end
end

---Saves the scripted run's pending shot once the frame is drawn.
---@param data EventData
function DiscoveryTestbed:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("Discovery testbed: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
end

DiscoveryTestbed.autostartScenario = scenario
DiscoveryTestbed.autostartSeed = 1

return DiscoveryTestbed
