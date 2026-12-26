-- Missions testbed: starts the game into the default scenario with its economy (seed 1) and gives
-- keys that make what missions come from, so their HUD, map layer and Missions panel can be tried
-- without waiting for the world:
--
--   F4       a laden ship near the player's is lost (to a hostile ship, when one is about): its
--            wreck, with its log, drifts 3 km off; its owner may post a recovery contract for it
--   F7       the player examines the nearest wreck: a lead from its log, and the wreck tutorial
--   Page Up  the best open contract is tracked as a mission (a haul, bounty, scout or recovery), or
--            taken when it is posted work (a patrol, sweep or escort)
--   R        the player's ship moves next to the tracked mission's mark
--
-- The rest is the normal game: Y the Missions panel, M the map, F6 / F9 save and load.
--
--   LTHEORY_MUTE=1 ./bin/ltr Testbeds/Missions
--
--   LTHEORY_MISSIONS_SHOTS=<dir>   a scripted run instead: a ship lost, its wreck examined and its
--                                  lead tracked, the flight view saved (the cards, the tracker, the mark); the best
--                                  contract tracked, saved again; up to ten more taken on, and leads from more
--                                  lost ships, more than the panel has room for;
--                                  the map with the Missions panel, saved; then it quits. The files are
--                                  flight.png, contract.png, map.png.
--
-- Design: doc/script/missions.md

local PhysicsComponents = require('Modules.Physics.Components')
local Economy           = require('Modules.Economy.Components')
local Scenarios         = require('Config.Scenarios')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Query             = require('Shared.Query.Query')
local QueryKinds        = require('Shared.Query.QueryKinds')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem       = require('Modules.Salvage.Systems.WreckSystem')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts   = require('Modules.Player.Managers.PlayerContracts')
local MissionManager    = require('Modules.Missions.Managers.MissionManager')
local MissionHud        = require('Modules.Missions.Managers.MissionHud')
local MissionSystem     = require('Modules.Missions').System
local ContractMissions  = require('Modules.Missions.Sources.ContractMissions')
local Actions           = require('Input.ActionBindings.MissionsTestbedActions')
local Game              = require('States.App.LTheoryRedux')

---@class MissionsTestbed: LimitTheoryRedux
local Missions = Subclass("MissionsTestbed", Game)

-- How long a line about the last key stays, real seconds.
local MESSAGE_S = 6

-- The scripted run's steps, by frames since the player's ship was there.
local SHOTS = os.getenv('LTHEORY_MISSIONS_SHOTS')
local SCRIPT = {
    { 60, "lose" }, { 75, "examine" }, { 80, "lead" }, { 110, "shot", "flight" }, { 130, "contract" },
    { 170, "shot", "contract" }, { 172, "losemore" }, { 175, "board" }, { 178, "examineall" },
    { 180, "missions" }, { 230, "shot", "map" }, { 240, "quit" },
}

local function rigidBodyOf(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody() or nil
end

local function cargoOf(entity)
    local inventory = entity:get(Economy.Inventory)
    local units = 0
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        units = units + InventoryManager:count(inventory, itemId)
    end
    return units
end

local function say(game, text, ...)
    game.scenarioData.message = string.format(text, ...)
    game.scenarioData.messageAt = Engine:getTime()
    Log.Info("Missions testbed: %s", game.scenarioData.message)
end

---F4: the laden agent nearest the player's ship (or, with none laden, the nearest one, loaded) is moved
---3 km off it and lost, to the nearest ship hostile to the player when there is one.
local function loseShip(game)
    local ship = PlayerManager:getShip()
    local here = ship and QueryKinds.positionOf(ship)
    if not here then return end
    local best, bestD
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        local entity = agent.entity
        if entity and entity:isValid() and entity.id ~= ship.id and cargoOf(entity) > 0 then
            local d = here:distance(QueryKinds.positionOf(entity))
            if not bestD or d < bestD then best, bestD = agent, d end
        end
    end
    -- With none laden yet (early on), the nearest agent is loaded with an ore field's item.
    if not best then
        local item = SpawnerSystem.fields and SpawnerSystem.fields[1] and SpawnerSystem.fields[1].item
        for _, agent in ipairs(SpawnerSystem:getAgents()) do
            local entity = agent.entity
            if item and entity and entity:isValid() and entity.id ~= ship.id and entity:get(Economy.Inventory) then
                local d = here:distance(QueryKinds.positionOf(entity))
                if not bestD or d < bestD then best, bestD = agent, d end
            end
        end
        local inventory = best and best.entity:get(Economy.Inventory)
        local units = inventory and math.min(20, InventoryManager:getRoomFor(inventory, item)) or 0
        if units <= 0 or not InventoryManager:add(inventory, item, units) then
            return say(game, "No ship to lose")
        end
    end
    local offset = ScaleConfig:toGameUnits(3e3, "starSystem")
    rigidBodyOf(best.entity):setPos(Position(here.x + offset, here.y, here.z))
    local ctx = Query.context({ player = ship })
    local raider = Query.select({ kind = "ship", where = { { "hostileToPlayer" } }, near = "player", order = "nearest" }, ctx)[1]
    if raider then require('Modules.People.Systems.CrewSystem').lastAttacker[best.entity.id] = raider.id end
    SpawnerSystem:removeShip(best)
    say(game, "%s was lost 3 km off%s", best.name, raider and " to a hostile ship" or "")
end

---F7: the player examines the nearest wreck.
local function examineWreck(game)
    local ship = PlayerManager:getShip()
    local here = ship and QueryKinds.positionOf(ship)
    if not here then return end
    local best, bestD
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        if wreck:isValid() then
            local d = here:distance(QueryKinds.positionOf(wreck))
            if not bestD or d < bestD then best, bestD = wreck, d end
        end
    end
    if not best then return say(game, "No wreck: lose a ship with F4") end
    WorldEvents:report("Examined", { by = ship, entity = best })
    game.scenarioData.examined = best
    say(game, "Examined the nearest wreck, %s off", ScaleConfig:formatDistance(bestD))
end

---Page Up: the best paying open contract of a kind a mission follows is tracked; with none, posted
---work is taken.
local function takeContract(game)
    local rows = PlayerContracts:open()
    for _, row in ipairs(rows) do
        if row.playable and ContractMissions.trackable[row.kind] and ContractMissions.track(row.project, row.kind) then
            return say(game, "Tracking a %s contract of %s", row.kind, row.owner or "?")
        end
    end
    for _, row in ipairs(rows) do
        if row.playable and PlayerContracts:accept(row) then
            return say(game, "Took a %s contract of %s", row.kind, row.owner or "?")
        end
    end
    say(game, "No open contract the player can take (%d open)", #rows)
end

---The scripted run: more ships lost, so their leads fill the panel past what it has room for.
local function loseMore(game)
    for _ = 1, 8 do loseShip(game) end
end

---The scripted run: every wreck examined.
local function examineAll()
    local ship = PlayerManager:getShip()
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        if wreck:isValid() then WorldEvents:report("Examined", { by = ship, entity = wreck }) end
    end
end

---The scripted run: up to ten of the board's contracts tracked, the last one the tracked mission.
local function takeBoard(game)
    local taken = 0
    for _, row in ipairs(PlayerContracts:open()) do
        if taken < 10 and row.playable and ContractMissions.trackable[row.kind]
            and ContractMissions.track(row.project, row.kind) then
            taken = taken + 1
        end
    end
    say(game, "Tracking %d contracts from the board", taken)
end

---R: the player's ship is moved 1.5 km short of the tracked mission's mark (to an area's centre).
local function jumpToMark(game)
    local mission = MissionSystem:tracked()
    local line = mission and MissionHud.lineOf(mission)
    local at = line and line.mark and line.mark.position
    local body = rigidBodyOf(PlayerManager:getShip())
    if not (at and body) then return say(game, "No mark to move to") end
    local p = body:getPos()
    local short = line.mark.radius and 0 or ScaleConfig:toGameUnits(1.5e3, "starSystem")
    local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
    local d = math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
    local k = math.min(1, short / d)
    body:setPos(Position(at.x + dx * k, at.y + dy * k, at.z + dz * k))
    say(game, "Moved to %s", line.label or "the mark")
end

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1

function scenario.onInput(game, dt)
    for _, binding in pairs(Actions) do binding:update(dt) end
    if Actions.Lose:isPressed() then loseShip(game) end
    if Actions.Examine:isPressed() then examineWreck(game) end
    if Actions.Contract:isPressed() then takeContract(game) end
    if Actions.Jump:isPressed() then jumpToMark(game) end
end

scenario.controls = {
    { keys = "F4", action = "Lose a laden ship nearby" },
    { keys = "F7", action = "Examine the nearest wreck" },
    { keys = "Page Up", action = "Track or take the best contract" },
    { keys = "R", action = "Move to the tracked mark" },
}

function scenario.overlayLines(game)
    local data = game.scenarioData
    local tracked = MissionSystem:tracked()
    local line = tracked and MissionHud.lineOf(tracked)
    local lines = {
        "MISSIONS TESTBED   F4 lose a ship   F7 examine a wreck   PgUp contract   R to the mark   Y missions",
        string.format("%d active, %d ended   %d wrecks   tracked: %s", #MissionManager:active(),
            #MissionManager:all(false), #WreckSystem:getWrecks(), line and line.title or "none"),
    }
    if data.message and Engine:getTime() - (data.messageAt or 0) < MESSAGE_S then lines[#lines + 1] = data.message end
    return lines
end

---The scripted run (`LTHEORY_MISSIONS_SHOTS`): its steps on their frames.
---@param data EventData
function Missions:onInput(data)
    Game.onInput(self, data)
    if not SHOTS or not self.playerShip then return end
    self.shipFrames = (self.shipFrames or 0) + 1
    for _, step in ipairs(SCRIPT) do
        if step[1] == self.shipFrames then
            local what = step[2]
            if what == "lose" then loseShip(self)
            elseif what == "examine" then examineWreck(self)
            elseif what == "lead" then
                local lead = MissionManager:find(self.scenarioData.examined or "", true)
                if lead then MissionSystem:track(lead) end
            elseif what == "contract" then takeContract(self)
            elseif what == "board" then takeBoard(self)
            elseif what == "losemore" then loseMore(self)
            elseif what == "examineall" then examineAll()
            elseif what == "missions" then self:toggleMissions()
            elseif what == "shot" then self.pendingShot = SHOTS .. "/" .. step[3] .. ".png"
            elseif what == "quit" then self:quit(Core.ExitCode.Success) end
        end
    end
end

---Saves the scripted run's pending shot once the frame is drawn.
---@param data EventData
function Missions:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("Missions testbed: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
end

Missions.autostartScenario = scenario
Missions.autostartSeed = 1

return Missions
