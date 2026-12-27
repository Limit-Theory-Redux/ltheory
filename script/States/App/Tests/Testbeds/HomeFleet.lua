-- Home fleet testbed: starts New Game's galaxy at a seed whose start system is a rich realm's
-- (`CivHomeFleetProcess`, doc/script/history.md) and checks that its battle group is there from the first frame:
-- the ships the history has it keep, by the naval base with room between them, led by its admiral, at anchor.
-- Then that the game's counts are the history's, that a battleship lost is ordered with the realm's money and joins the
-- group when it is built, that a save keeps the group, that one from before home fleets has none beside the player,
-- and that it is there when they come back from the system next door. Saves screenshots to LTHEORY_FLEET_SHOTS (none
-- without it). Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/HomeFleet

local Scenarios         = require('Config.Scenarios')
local GalaxySettings    = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Registry          = require('Core.ECS.Registry')
local Economy           = require('Modules.Economy.Components')
local Factions          = require('Modules.Factions.Components')
local Physics           = require('Modules.Physics.Components')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local AdmiralSystem     = require('Modules.Factions.Systems.AdmiralSystem')
local HomeFleetSystem   = require('Modules.Factions.Systems.HomeFleetSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory       = require('Modules.Strategy.Systems.LiveHistorySystem')
local HullClasses       = require('Shared.Economy.HullClasses')
local HomeFleets        = require('Shared.History.HomeFleets')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local GameSave          = require('States.GameSave')
local Game              = require('States.App.LTheoryRedux')

---@class HomeFleetTestbed: LimitTheoryRedux
local HomeFleetTest = Subclass("HomeFleetTestbed", Game)

local SHOTS = os.getenv('LTHEORY_FLEET_SHOTS')
local SLOT = "test-home-fleet"
local TIME_SCALE = 4

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.galaxySettings = GalaxySettings.fromText("Small,3")
HomeFleetTest.autostartScenario = scenario
HomeFleetTest.autostartNewGame = true
HomeFleetTest.autostartSeed = 193

function HomeFleetTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("HomeFleet: ok - " .. what, ...)
    else
        self.failed = self.failed + 1
        Log.Warn("HomeFleet: FAILED: " .. what, ...)
    end
    return ok
end

function HomeFleetTest:onInit()
    self.passed, self.failed = 0, 0
    Game.onInit(self)
end

---@param e Entity
local function bodyOf(e) return e:get(Physics.RigidBody):getRigidBody() end

---@param entry SpawnedFaction
---@return Entity[]
function HomeFleetTest.shipsOf(entry)
    local ships = {}
    for i, member in ipairs(HomeFleetSystem:ships()[entry.leader.id] or {}) do ships[i] = member.ship end
    return ships
end

---Waits, a frame at a time, until `done()` or `limitS` simulated seconds are over.
---@param limitS number
---@param done (fun(): boolean)|nil
---@return boolean
function HomeFleetTest:wait(limitS, done)
    local endAt = self.clock + limitS
    while self.clock < endAt do
        coroutine.yield()
        if done and done() then return true end
    end
    return done == nil
end

---Waits for a load or a jump to end.
function HomeFleetTest:waitForWorld()
    while self.loadJob and not self.loadJob.done do coroutine.yield() end
    coroutine.yield()
end

---The faction that keeps a home fleet here, by the history.
---@return SpawnedFaction|nil entry, CivHomeFleet|nil home
function HomeFleetTest.keeper()
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        local home = HomeFleetSystem:homeOf(entry)
        if home then return entry, home end
    end
    return nil, nil
end

---The next frame drawn as a picture, once the scene has had `settleS` to come into view.
---@param name string
---@param settleS number
function HomeFleetTest:shoot(name, settleS)
    self.pace = 1
    self:wait(settleS)
    self.shot = string.format("%s/home-fleet-%s.png", SHOTS, name)
    coroutine.yield()
    coroutine.yield()
    self.pace = TIME_SCALE
end

---The camera round a ship of the group, and a picture of it without the HUD: from its lit side, or against `behind`.
---@param ship Entity
---@param name string
---@param radii number How far off, in the ship's radii
---@param behind Entity|nil What is to be seen behind it
function HomeFleetTest:picture(ship, name, radii, behind)
    if not SHOTS then return end
    self:setOrbitFocus(ship, self:orbitDistances(bodyOf(ship):getBoundingRadius() * radii / 3))
    if behind then
        local at, there = EntityPosition.Get(ship), EntityPosition.Get(behind)
        self.player:setOrbitAngles(math.atan2(at.x - there.x, at.z - there.z) + 0.25, 0.18)
    end
    local hidden = self.hudHidden
    self.hudHidden = true
    self:shoot(name, 6)
    self.hudHidden = hidden
end

---The group as the history has it, by its base.
---@param what string
---@return SpawnedFaction|nil, CivHomeFleet|nil
function HomeFleetTest:checkGroup(what)
    local entry, home = HomeFleetTest.keeper()
    if not self:check(entry ~= nil, "%s: a faction keeps a home fleet here", what) then return end
    local wanted, counts = HomeFleets.shipsOf(home.groups), HomeFleetSystem:count()[entry.history] or {}
    for _, kind in ipairs(HomeFleets.kinds()) do
        self:check((counts[kind] or 0) == (wanted[kind] or 0), "%s: %d of its %d %ss are here", what, counts[kind] or 0,
            wanted[kind] or 0, kind)
    end
    return entry, home
end

---The hulls apart from each other and from the stations.
---@param entry SpawnedFaction
function HomeFleetTest:checkRoom(entry)
    local ships, base = HomeFleetTest.shipsOf(entry), HomeFleetSystem:baseOf(entry)
    local least = math.huge
    for i, ship in ipairs(ships) do
        local at, r = EntityPosition.Get(ship), bodyOf(ship):getBoundingRadius()
        for j = i + 1, #ships do
            least = math.min(least, at:distance(EntityPosition.Get(ships[j])) - r
                - bodyOf(ships[j]):getBoundingRadius())
        end
        for _, station in ipairs(SpawnerSystem:getStations()) do
            least = math.min(least, at:distance(EntityPosition.Get(station.entity)) - r
                - bodyOf(station.entity):getBoundingRadius())
        end
    end
    self:check(least > 0, "no hull touches another or a station (%.0f m)",
        ScaleConfig:toRealMeters(least, "starSystem"))
    local off = EntityPosition.Get(ships[1]):distance(EntityPosition.Get(base))
    self:check(off < bodyOf(base):getBoundingRadius() * 20, "they lie by %s (%.0f km)", tostring(base),
        ScaleConfig:toRealMeters(off, "starSystem") / 1000)
end

---Its admiral, and the wing.
---@param entry SpawnedFaction
function HomeFleetTest:checkLed(entry)
    local ships = HomeFleetTest.shipsOf(entry)
    local led = self:wait(120, function() return AdmiralSystem:admiralOf(entry) ~= nil end)
    if not self:check(led, "an admiral leads them") then return end
    for _, ship in ipairs(ships) do
        if not AdmiralSystem:leads(ship) then self:check(false, "%s is in their fleet", tostring(ship)) end
    end
    local ordered = self:wait(240, function()
        for _, ship in ipairs(ships) do
            local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
            if not agent or agent.command ~= "hold" then return false end
        end
        return true
    end)
    self:check(ordered, "each captain has their order: they lie at anchor")
end

---What the game counts is what the history has.
---@param entry SpawnedFaction
function HomeFleetTest:checkCounts(entry)
    local model = LiveHistory:model()
    local holding = model:holding(model.systems[LiveHistory.system], entry.history)
    local before, fleet = holding.fleet, model.factions[entry.history].fleet
    LiveHistory:tick(0)
    self:check(math.abs(holding.fleet - before) < math.max(1, before * 0.02),
        "the fleet here is the history's (%.1f of %.1f)", holding.fleet, before)
    self:check(model.factions[entry.history].fleet == fleet, "and the realm's is unchanged")
    self:check(HomeFleets.worthAt(holding) == HomeFleets.worth(HomeFleets.shipsOf(holding.home.groups)),
        "the home fleet is whole in the history")
end

---The battleship lost, ordered and built.
---@param entry SpawnedFaction
function HomeFleetTest:checkReplaced(entry)
    local flagship
    for _, member in ipairs(HomeFleetSystem:ships()[entry.leader.id]) do
        if member.kind == HomeFleets.kinds()[1] then flagship = flagship or member end
    end
    local kind, count = flagship.kind, #HomeFleetTest.shipsOf(entry)
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        if ship.entity.id == flagship.ship.id then
            SpawnerSystem:removeShip(ship)
            break
        end
    end
    local function order()
        for _, project in ipairs(ProjectManager:openOf(entry.leader.id, "BuildShip")) do
            local data = ProjectManager:dataOf(project)
            if data.target.homeGroup then return data end
        end
        return nil
    end
    self:check(self:wait(120, function() return #HomeFleetTest.shipsOf(entry) == count - 1 and order() ~= nil end),
        "with its %s lost, one is ordered", kind)
    local data = order()
    if not data then return end
    self:check(data.target.role == kind and data.escrow > 0, "a %s, for %.0f credits", data.target.role, data.escrow)
    -- A hull ready at the shipyard, if there is one.
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then
            InventoryManager:add(station.entity:get(Economy.Inventory), HullClasses:itemOf(kind), 2)
        end
    end
    self:check(self:wait(900, function() return #HomeFleetTest.shipsOf(entry) == count end),
        "it is built and joins the group")
    self:wait(20)
    self:check(#HomeFleetTest.shipsOf(entry) == count and order() == nil, "and no more are ordered")
    for _, ship in ipairs(HomeFleetTest.shipsOf(entry)) do
        if not AdmiralSystem:leads(ship) then self:check(false, "%s joined its admiral's fleet", tostring(ship)) end
    end
end

---Saves and loads the game.
function HomeFleetTest:reload()
    if not self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves") then return false end
    self:check(self:loadGame(GameSave.path(SLOT)), "and starts to load")
    self:waitForWorld()
    os.remove(GameSave.path(SLOT))
    return self:check(self.playerShip ~= nil and self.loadError == nil, "it loads (%s)", tostring(self.loadError))
end

---Takes the home fleets out of the game, as one saved before there were any has it.
---@param entry SpawnedFaction
local function forget(entry)
    for _, ship in ipairs(HomeFleetTest.shipsOf(entry)) do ship:remove(Factions.HomeFleet) end
    local model = LiveHistory:model()
    model.homeFleets = nil
    for _, system in ipairs(model.systems) do
        for _, holding in ipairs(system.holdings) do holding.home = nil end
    end
end

---The whole test, a step after another (`coroutine.yield` waits a frame).
function HomeFleetTest:run()
    local entry = self:checkGroup("in a new game")
    if not entry then return end
    self:checkRoom(entry)
    local first = HomeFleetTest.shipsOf(entry)[1]
    self.pace = TIME_SCALE
    self:checkLed(entry)
    self:checkCounts(entry)
    self:picture(first, "wing", 5)
    self:checkReplaced(entry)

    if not self:reload() then return end
    entry = self:checkGroup("loaded")
    if not entry then return end
    self.pace = TIME_SCALE
    self:checkLed(entry)

    forget(entry)
    if not self:reload() then return end
    local home
    entry, home = HomeFleetTest.keeper()
    if not self:check(entry ~= nil, "an older game's realm keeps a home fleet") then return end
    self:wait(60)
    self:check(home.awaited and #HomeFleetTest.shipsOf(entry) == 0, "none of it is beside the player (%d ships)",
        #HomeFleetTest.shipsOf(entry))

    local here, faction = self.galaxySystem, entry.history
    local next = self.galaxy.systems[here].links[1]
    for _, to in ipairs({ next, here }) do
        local ok, why = self:switchSystem(to)
        if not self:check(ok, "the jump to system %d (%s)", to, tostring(why)) then return end
        self:waitForWorld()
        self:check(self.galaxySystem == to, "arrives")
    end
    entry = self:checkGroup("back again")
    if not entry then return end
    self:check(entry.history == faction, "it is the same realm's")
    self:checkRoom(entry)
    self:picture(HomeFleetTest.shipsOf(entry)[1], "back", 5)
end

function HomeFleetTest:onInput(data)
    Game.onInput(self, data)
    if self.over or self.historyTimelapse then return end
    if not self.thread and ((self.loadJob and not self.loadJob.done) or not self.playerShip
        or not SpawnerSystem:getFactions()[1]) then
        return
    end
    -- (The game sets its own pace every frame.)
    EventBus:setTimeScale(self.pace or 1)
    self.clock = (self.clock or 0) + data:deltaTime()
    self.thread = self.thread or coroutine.create(function() self:run() end)
    local ok, err = coroutine.resume(self.thread)
    if not ok then self:check(false, "the test ran (%s)", debug.traceback(self.thread, tostring(err))) end
    if coroutine.status(self.thread) == "dead" then
        self.over = true
        Log.Info("HomeFleet: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

function HomeFleetTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.shot then
        self:captureSave(self.shot)
        self.shot = nil
    end
end

return HomeFleetTest
