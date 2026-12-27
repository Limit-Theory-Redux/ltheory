-- The Debug screen's travel, building, events, orders to the target, switches and files (doc/script/dev-tools.md) in
-- a running game: each is started and its first effect checked, a fight by its ships' orders and kinds, a hunt by the
-- hunters' arrival. The game is saved in the middle of a battle and loaded: its ships are as they were. Every switch
-- is set, and everything is as before after the game's end puts it back. Last a jump by name.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/DebugToolsTest
--
--   LTHEORY_DEBUG_SHOTS   a folder: a screenshot of each of the screen's tabs

local Scenarios           = require('Config.Scenarios')
local Registry            = require('Core.ECS.Registry')
local Economy             = require('Modules.Economy.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Construction        = require('Modules.Construction.Components')
local Factions            = require('Modules.Factions.Components')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local Celestial           = require('Modules.CelestialObjects.Components')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local ConstructionSites   = require('Modules.Construction.Managers.ConstructionSites')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerAim           = require('Modules.Player.Managers.PlayerAim')
local SurrenderSystem     = require('Modules.Factions.Systems.SurrenderSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local RenderCoreSystem    = require('Modules.Rendering.Systems.RenderCoreSystem')
local EntityPosition      = require('Shared.Helpers.EntityPosition')
local Items               = require('Shared.Registries.Items')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local FrameScheduler      = require('Shared.Tools.FrameScheduler')
local DevTools            = require('Shared.Tools.DevTools')
local DevSpawner          = require('Shared.Tools.DevSpawner')
local DevRealms           = require('Shared.Tools.DevRealms')
local DevWorld            = require('Shared.Tools.DevWorld')
local DevBuild            = require('Shared.Tools.DevBuild')
local DevEvents           = require('Shared.Tools.DevEvents')
local DevOrders           = require('Shared.Tools.DevOrders')
local DevSwitches         = require('Shared.Tools.DevSwitches')
local DevCheats           = require('Shared.Tools.DevCheats')
local DebugView           = require('UI.HmGui.Views.Gameplay.Debug')
local SaveGame            = require('Core.Save.SaveGame')
local GameSave            = require('States.GameSave')
local Game                = require('States.App.LTheoryRedux')

---@class DebugToolsTest: LimitTheoryRedux
local DebugToolsTest = Subclass("DebugToolsTest", Game)

local SHOTS = os.getenv('LTHEORY_DEBUG_SHOTS')
-- Seconds any one step may take before it counts as failed; the test goes on with the next.
local STEP_S = 60
local SETTLE_FRAMES = 120
-- A load and a jump build a whole system, and a fight many hulls, seconds.
local LOAD_S, JUMP_S, FIGHT_S = 300, 300, 120
-- The scheduler's share of a frame while they do, ms.
local BUILD_BUDGET_MS = 250
local SLOT = "debugtoolstest"
-- Frames a tab is up before its screenshot.
local SHOT_FRAMES = 20
-- The scheduler's share of a frame here: nobody plays, so the hulls may take more of it.
local BUDGET_MS = 40

Config.paths.files = Directory.GetPrefPath(Config.org, 'DebugToolsTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
DebugToolsTest.autostartScenario = scenario
DebugToolsTest.autostartSeed = 7

function DebugToolsTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    FrameScheduler.budgetMs, SaveGame.FRAME_BUDGET_MS = BUDGET_MS, BUILD_BUDGET_MS
end

function DebugToolsTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("DebugToolsTest: saved %s", path)
end

function DebugToolsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DebugToolsTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DebugToolsTest: FAILED: " .. what, ...)
    end
    return ok
end

function DebugToolsTest:finish()
    Log.Info("DebugToolsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---How many of the ships have the order.
---@param ships Entity[]
---@param kind string
---@return integer
local function ordered(ships, kind)
    local n = 0
    for _, ship in ipairs(ships) do
        local agent = Registry:hasEntity(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent)
        if agent and agent.command == kind then n = n + 1 end
    end
    return n
end

---Destroys the ships, so that they are not in the way of the next step.
---@param ships Entity[]
local function clear(ships)
    for _, ship in ipairs(ships) do
        if Registry:hasEntity(ship) then DevCheats.damage(ship, 3) end
    end
end

---Ends every bounty on the player, so that no one here shoots at what the next steps make.
local function endBounties()
    for _, entry in ipairs(DevRealms.here()) do
        if DevCheats.isWantedBy(entry) then DevCheats.endBounty(entry) end
    end
end

---How far the player's ship is from something, in metres.
---@param entity Entity
---@return number
local function metresTo(entity)
    local at = EntityPosition.Get(PlayerManager:getShip())
    return ScaleConfig:toRealMeters(at:distance(EntityPosition.Get(entity)), "starSystem")
end

---@class DebugToolsStep
---@field name string
---@field run fun(self: DebugToolsTest): boolean|nil Called once a frame until it returns true
---@field seconds number What it may take

---@type DebugToolsStep[]
local steps = {}
---@param name string
---@param run fun(self: DebugToolsTest): boolean|nil
---@param seconds number|nil What it may take; `STEP_S` by default
local function step(name, run, seconds) steps[#steps + 1] = { name = name, run = run, seconds = seconds or STEP_S } end

---A step that starts something `DevSpawner` makes, and checks it once it is made.
---@param name string
---@param start fun(self: DebugToolsTest): boolean
---@param check fun(self: DebugToolsTest)
---@param seconds number|nil What it may take; `STEP_S` by default
local function making(name, start, check, seconds)
    step(name, function(self)
        if DevSpawner:isBusy() then return end
        if not self.started then
            self.started = true
            self:check(start(self), "%s starts", name)
            return
        end
        check(self)
        return true
    end, seconds)
end

-- Fights ---------------------------------------------------------------------------------------------

step("a safe ship", function()
    -- Nobody plays: what is started here must not end the player's ship, or the steps after it.
    DevCheats.setSafe(true)
    return true
end)

---The kinds of the ships, as "2 Fighter, 1 Frigate".
---@param ships Entity[]
---@return string
local function kindsOf(ships)
    local isOne, count, list = {}, {}, {}
    for _, ship in ipairs(ships) do isOne[ship.id] = true end
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        if isOne[agent.entity.id] then count[agent.kind] = (count[agent.kind] or 0) + 1 end
    end
    for kind, n in pairs(count) do list[#list + 1] = n .. " " .. kind end
    table.sort(list)
    return table.concat(list, ", ")
end

---Checks a fight just made: how many of its ships have the order, and that they are of the kinds the game sends.
---@param test DebugToolsTest
---@param order string
---@param least integer
---@param kinds string
local function checkFight(test, order, least, kinds)
    local n, made = ordered(DevEvents.made, order), kindsOf(DevEvents.made)
    test:check(n >= least, "%d ships have the order to %s (%s)", n, order, tostring(DevSpawner:status()))
    test:check(made == kinds, "they are the game's own mix (%s; wanted %s)", made, kinds)
end

making("a raid on a station", DevEvents.raidStation, function(self)
    checkFight(self, "assault", 4, "1 Frigate, 3 Fighter")
    clear(DevEvents.made)
end, FIGHT_S)

making("a raid on a convoy", DevEvents.raidConvoy, function(self)
    self:check(DevSpawner:status() ~= nil, "it says: %s", tostring(DevSpawner:status()))
    clear(DevEvents.made)
end, FIGHT_S)

making("a patrol", DevEvents.patrol, function(self)
    checkFight(self, "guard", 3, "1 Corvette, 2 Fighter")
    self.patrol = DevEvents.made
end, FIGHT_S)

making("a battle", DevEvents.battle, function(self)
    checkFight(self, "attack", 12, "2 Bomber, 2 Destroyer, 2 Frigate, 6 Fighter")
    self.battle = DevEvents.made
end, FIGHT_S)

step("the battle's shots", function(self)
    if #self.battle == 0 then return true end
    for _, ship in ipairs(self.battle) do
        local defense = Registry:hasEntity(ship) and ship:get(ConstructComponents.Defense)
        if not defense or defense:getCurrentShield() < defense:getMaxShield() then
            return self:check(true, "someone is hit")
        end
    end
end)

---Each living ship of the fights by name, with its kind, its realm and its order. By name: a load gives everything
---new ids.
---@param names table<string, boolean>
---@return table<string, string>
local function shipsByName(names)
    local list = {}
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        if names[agent.name] and DevCheats.hasHull(agent.entity) then
            local captain, faction = PeopleManager:commandOf(agent.entity, Economy.EconomyAgent),
                FactionManager:factionOf(agent.entity)
            list[agent.name] = string.format("%s, %s, %s", agent.kind,
                faction and faction:get(Factions.Faction):getName() or "no realm",
                captain and captain.command or "no order")
        end
    end
    return list
end

step("a save after the fights", function(self)
    if not self.kept then
        self.names = {}
        for _, ships in ipairs({ self.patrol or {}, self.battle or {} }) do
            for _, ship in ipairs(ships) do
                if Registry:hasEntity(ship) then self.names[DevCheats.nameOf(ship)] = true end
            end
        end
        self.kept = shipsByName(self.names)
        local saved, why = self:saveGame(SLOT, { now = true, quiet = true })
        if not self:check(saved, "the game saves (%s)", tostring(why)) then return true end
        if not self:check(self:loadGame(GameSave.path(SLOT)), "it starts to load") then return true end
        self.reload = self.loadJob
        return
    end
    os.remove(GameSave.path(SLOT))
    self:check(self.reload.ok == true, "the save loads (%s)", tostring(self.reload.error))
    local now, same, all = shipsByName(self.names), 0, 0
    for name, was in pairs(self.kept) do
        all = all + 1
        if now[name] == was then same = same + 1
        else Log.Warn("DebugToolsTest: %s was %s, is %s", name, was, tostring(now[name])) end
    end
    self:check(all > 0 and same == all, "the fights' ships are as they were (%d of %d)", same, all)
    for _, line in ipairs(self.lastLoad and self.lastLoad:reportLines() or {}) do
        Log.Info("DebugToolsTest: the load says: %s", line)
    end
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        if self.names[agent.name] then clear({ agent.entity }) end
    end
    -- The load ended the game the switch was set in.
    DevCheats.setSafe(true)
    return true
end, LOAD_S)

-- Travel ---------------------------------------------------------------------------------------------

step("teleports", function(self)
    self.home = PlayerManager:getShip():get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    for name, component in pairs({ moon = Celestial.Moon, star = Celestial.Star }) do
        local entity = DevTools:nearest(component)
        if entity then self:check(DevTools:teleportTo(entity), "the ship is put by the nearest %s", name)
        else Log.Info("DebugToolsTest: no %s with a body here", name) end
    end
    self:check(DevWorld.toField(), "the ship is put by the nearest ore field")
    self:check(DevTools:teleportToPoint(self.home), "and back")
    local lists, count = DevWorld.systemLists(), 0
    for _, list in ipairs(lists) do count = count + #list.names end
    self:check(#lists > 0 and count == #DevWorld.systems(), "every system is in a list (%d in %d)", count, #lists)
    local where = DevWorld.whereText()
    self:check(where:find("seed 7, system") ~= nil, "it says where the ship is: %s", where)
    return true
end)

-- Build and economy ----------------------------------------------------------------------------------

making("a building site", function(self)
    return DevSpawner:run(function()
        local entry = DevRealms.friend()
        AccountManager:deposit(AccountManager:accountOf(entry.leader), 1e7, "test")
        local place = DevSpawner.placesBy({ ScaleConfig:toGameUnits(3000, "starSystem") },
            ScaleConfig:toGameUnits(20000, "starSystem"))[1]
        self.site, self.why = ConstructionSites.found({ kind = "Outpost", owner = entry.leader, position = place })
    end)
end, function(self)
    if not self:check(self.site ~= nil, "a site is founded (%s)", tostring(self.why)) then return end
    self:check(DevBuild.nearestSite() ~= nil, "it is found")
    self.site = DevBuild.nearestSite()
    self:check(#ConstructionSites.stateOf(self.site).missing > 0, "it misses goods")
    Log.Info("DebugToolsTest: %s", DevBuild.deliver())
    self:check(#ConstructionSites.stateOf(self.site).missing == 0, "all its goods are delivered")
    Log.Info("DebugToolsTest: %s", DevBuild.finish())
    self:check(Registry:hasEntity(self.site) and not self.site:get(Construction.ConstructionSite)
        and self.site:get(Economy.Marketplace) ~= nil, "it is a working station")
end)

step("a station's stock", function(self)
    local station = DevBuild.station()
    if not self:check(station ~= nil, "there is a station") then return true end
    local balance = AccountManager:balanceOf(station)
    DevBuild.addMoney(1000)
    self:check(AccountManager:balanceOf(station) == balance + 1000, "it has the credits")
    Log.Info("DebugToolsTest: %s", DevBuild.empty())
    local says = "nothing fits"
    for id = 1, Items:getItemCount() do
        says = DevBuild.stock(Items:getDefinition(id), 5)
        if says:find("5 .* more") then break end
    end
    self:check(says:find("5 .* more") ~= nil, "goods go into its stock (%s)", says)
    self:check(type(DevBuild.stockHulls()) == "string", "ships on order: %s", DevBuild.stockHulls())
    return true
end)

-- The target -----------------------------------------------------------------------------------------

making("a target", function()
    return DevSpawner:spawn({ kind = "Corvette", side = DevSpawner.Side.Friendly, count = 1, distanceM = 20000 })
end, function(self) self.other = DevSpawner.made[1] end)

step("orders to the target", function(self)
    local ship = self.other
    if not ship or not DevOrders.hasCaptain(ship) then return end
    PlayerAim:pick(ship)
    Log.Info("DebugToolsTest: %s", (DevOrders.describe(ship):gsub("\n", "; ")))
    DevOrders.standStill(ship, true)
    self:check(DevOrders.standsStill(ship), "it stands still")
    DevOrders.standStill(ship, false)
    self:check(not DevOrders.standsStill(ship), "it goes back to work")
    Log.Info("DebugToolsTest: %s", DevOrders.bringHere(ship))
    self:check(metresTo(ship) < 2000, "it is beside the player (%d m)", metresTo(ship))
    local says = DevOrders.attackMe(ship)
    local combat = ship:get(Factions.CombatAgent)
    self:check(combat ~= nil and combat.forcedTarget == PlayerManager:getShip().id, "it goes for the player (%s)", says)
    says = DevOrders.giveUp(ship)
    self:check(says:find("surrenders") ~= nil, "it gives up (%s)", says)
    says = DevOrders.makeMine(ship)
    self:check(PlayerFleet:owns(ship) and not SurrenderSystem.byShip[ship.id], "it is the player's then (%s)", says)
    endBounties()
    return true
end)

making("another target", function()
    return DevSpawner:spawn({ kind = "Hauler", side = DevSpawner.Side.Neutral, count = 1, distanceM = 5000 })
end, function(self) self.other = DevSpawner.made[1] end)

step("pictures", function(self)
    if not SHOTS then return true end
    if not self.tab then
        if not self.other or not DevOrders.hasCaptain(self.other) then return end
        PlayerAim:pick(self.other)
        self.tab, self.wait = 1, SHOT_FRAMES
        self:openPauseMenu()
        self:openDebug()
        DebugView:setTab(1)
        return
    end
    self.wait = self.wait - 1
    if self.wait == 3 then
        local name = DebugView:getTabName(self.tab):lower():gsub(" ", "-")
        self.shot = string.format("%s/tools-%d-%s.png", SHOTS, self.tab, name)
    end
    if self.wait > 0 then return end
    self.tab, self.wait = self.tab + 1, SHOT_FRAMES
    if self.tab > DebugView:getTabCount() then
        self:closePauseMenu()
        return true
    end
    DebugView:setTab(self.tab)
end)

step("a target made the player's", function(self)
    local ship = self.other
    if not ship or not DevOrders.hasCaptain(ship) then return end
    self:check(DevOrders.canBeMine(ship), "it can be the player's")
    local says = DevOrders.makeMine(ship)
    self:check(PlayerFleet:owns(ship) and PlayerFleet:commandOf(ship) == "follow", "it is, and follows (%s)", says)
    PlayerAim:pick(ship)
    return true
end)

making("big ships", function()
    return DevSpawner:spawn({ kind = "IndustryShip", side = DevSpawner.Side.Mine, count = 5, distanceM = 5000,
        sameDesign = true })
end, function(self)
    local touching = 0
    for _, ship in ipairs(DevSpawner.made) do
        local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
        for entity in Registry:view(PhysicsComponents.RigidBody) do
            local isPart = entity:get(ConstructComponents.Turret) or entity:get(ConstructComponents.StationPart)
            local other = not isPart and entity ~= ship and entity:get(PhysicsComponents.RigidBody):getRigidBody()
            if other and body:getPos():distance(EntityPosition.Get(entity))
                < body:getBoundingRadiusCompound() + other:getBoundingRadiusCompound() then
                touching = touching + 1
            end
        end
    end
    self:check(#DevSpawner.made == 5 and touching == 0, "five industry ships touch nothing (%d)", touching)
end)

-- Events ---------------------------------------------------------------------------------------------

step("storms", function(self)
    Log.Info("DebugToolsTest: %s", DevEvents.startStorm())
    self:check(#WeatherSystem.storms > 0, "there is a storm")
    DevEvents.endStorms()
    self:check(#WeatherSystem.storms == 0, "there is none after")
    return true
end)

for index, signal in ipairs(DevEvents.Signals) do
    making("signal: " .. signal.name, function() return DevEvents.makeSignal(index) end, function(self)
        local made = DevEvents.signal
        self:check(made ~= nil and Registry:hasEntity(made), "%s", tostring(DevSpawner:status()))
        if signal.kind ~= "first" then return end
        self.first = made
    end)
end

step("the first find's place", function(self)
    if not self.first then return true end
    if not self.looked then
        self.looked = true
        local at = self.first:get(require('Modules.Discovery.Components').Signal)
        local off = ScaleConfig:toGameUnits(1500, "starSystem")
        DevTools:teleportToPoint(Position(at.x + off, at.y, at.z))
    end
    -- Its hulls are built over frames.
    local pieces = 0
    for _ in Registry:view(require('Modules.Sites.Components').SitePiece) do pieces = pieces + 1 end
    if pieces == 0 then return end
    self:check(true, "there is something to see there (%d pieces)", pieces)
    DevTools:teleportToPoint(self.home)
    return true
end)

step("room after the signals", function(self)
    local radius = ScaleConfig:toGameUnits(100, "starSystem")
    local places, why = DevSpawner.placesBy({ radius, radius, radius, radius }, ScaleConfig:toGameUnits(4000,
        "starSystem"))
    self:check(#places == 4, "there is room for more ships (%s)", tostring(why))
    return true
end)

making("bounty hunters", function()
    return DevEvents.hunters()
end, function(self)
    local says = tostring(DevSpawner:status())
    self:check(says:find("after you") ~= nil, "they are here (%s)", says)
    local hunting = {}
    for hunter, combat in Registry:view(Factions.CombatAgent) do
        if combat.forcedTarget == PlayerManager:getShip().id then hunting[#hunting + 1] = hunter end
    end
    self:check(#hunting > 0, "%d go for the ship flown", #hunting)
    endBounties()
    clear(hunting)
end)

step("missions", function(self)
    local view = DevEvents.mission()
    if view then
        local at, says = view.data.current, DevEvents.finishStep()
        self:check(view.data.current ~= at or not view.data:isActive(), "the step is done (%s)", says)
    else
        Log.Info("DebugToolsTest: no mission is followed here")
    end
    DevEvents.skipGuide()
    self:check(not DevEvents.isGuided(), "the guided start is over")
    return true
end)

-- The switches ---------------------------------------------------------------------------------------

---Everything a switch changes, as text.
---@return string
local function switches()
    local list = {}
    for _, id in ipairs(DevSwitches.Effects) do list[#list + 1] = tostring(RenderCoreSystem.settings[id]) end
    for _, get in ipairs({ DevSwitches.isWeatherOn, DevSwitches.isHudOn, DevSwitches.isPanelOn,
        DevSwitches.isRenderInfoOn, DevSwitches.areOutlinesOn, DevSwitches.speed, DevCheats.isSafe }) do
        list[#list + 1] = tostring(get())
    end
    list[#list + 1] = tostring(DevSwitches.watching) .. tostring(DevSwitches.fullPower)
    return table.concat(list, " ")
end

step("the switches", function(self)
    if not self.before then
        DevCheats.setSafe(false)
        self.before = switches()
        DevCheats.setSafe(true)
        for _, id in ipairs(DevSwitches.Effects) do DevSwitches.setEffect(id, not DevSwitches.isEffectOn(id)) end
        DevSwitches.setWeather(not DevSwitches.isWeatherOn())
        DevSwitches.setHud(not DevSwitches.isHudOn())
        DevSwitches.setPanel(true)
        DevSwitches.setOutlines(true)
        DevSwitches.setSpeed(3)
        DevSwitches.setWatching(true)
        DevSwitches.fullPower = true
        local banks = PlayerManager:getShip():get(ConstructComponents.WeaponCapacitor)
        self.bank = banks and banks:getBanks()[1]
        if self.bank then self.bank.charge = 0 end
        self.wait = 30
        return
    end
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    self:check(GameState.timeScale == 5, "the game runs five times as fast")
    if self.bank then self:check(self.bank.charge == self.bank.maxCharge, "the weapons are charged") end
    self:check(switches() ~= self.before, "the switches are set: %s", switches())
    DevSwitches.reset()
    self:check(switches() == self.before, "all is as before: %s", switches())
    return true
end)

-- A jump -------------------------------------------------------------------------------------------

step("a jump by name", function(self)
    if not self.to then
        for _, wanted in ipairs(DevWorld.Wanted) do
            local model = require('Modules.History').Genesis.last.model
            local id = DevTools:nearestSystem(function(system) return wanted.test(model, system) end)
            Log.Info("DebugToolsTest: nearest with %s: %s", wanted.name, tostring(id))
        end
        for _, system in ipairs(DevWorld.systems()) do
            if system.id ~= self.galaxySystem then self.to = system.id break end
        end
        local ok, says = DevWorld.jumpTo(self.to)
        self:check(ok, "the jump starts (%s)", says)
        return not ok
    end
    if self.galaxySystem ~= self.to then return end
    self:check(true, "the player is in system %d", self.to)
    Log.Info("DebugToolsTest: %s", DevWorld.chartGalaxy())
    return true
end, JUMP_S)

function DebugToolsTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    self.step = self.step or 1
    local now = steps[self.step]
    if not now then return self:finish() end
    self.stepStart = self.stepStart or Engine:getTime()
    if self.logged ~= self.step then
        self.logged = self.step
        Log.Info("DebugToolsTest: at %.0f s: %s", Engine:getTime(), now.name)
    end
    local late = Engine:getTime() - self.stepStart > now.seconds
    if late then self:check(false, "%s in time (%s)", now.name, tostring(DevSpawner:status())) end
    if late or now.run(self) then self.step, self.stepStart, self.started = self.step + 1, nil, nil end
end

return DebugToolsTest
