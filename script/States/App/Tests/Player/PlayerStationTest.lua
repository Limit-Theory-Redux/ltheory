-- The player's own station (doc/script/construction.md): starts the Galaxy scenario with its history and
-- economy and has the player build an outpost from the Projects screen's library (`PlayerOperations`).
-- Checks that a realm lets them build in its space only once they are Friendly with it, that the site costs
-- what was quoted, the permit included, and that a hired crew builds it. Then the player leaves the system
-- and comes back, and saves and loads: the site has at least the goods and the share built that it had, its
-- money adds up, and the run follows it again. An unfinished station of a faction's is kept too, and one
-- that had the time is a working station on the return. In the end the outpost works, and is the player's.
--
-- Environment (all optional):
--   LTHEORY_STATION_S      simulated seconds the outpost may take (default 5400)
--   LTHEORY_STATION_SHOTS  1: screenshots of the building site and of the finished outpost
--
-- Run: LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr.exe Player/PlayerStationTest
local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local GameSave          = require('States.GameSave')
local ConstructionConfig = require('Config.Economy.ConstructionConfig')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local StationEconomies  = require('Shared.Definitions.StationEconomyDefs')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local Reputation        = require('Modules.Factions.Managers.Reputation')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local Construction      = require('Modules.Construction.Components')
local Economy           = require('Modules.Economy.Components')
local Physics           = require('Modules.Physics.Components')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerOperations  = require('Modules.Player.Managers.PlayerOperations')
local FarAssets         = require('Modules.Player.Managers.FarAssets')
local SimPacing         = require('States.App.Tests.Support.SimPacing')
local Game              = require('States.App.LTheoryRedux')

---@class PlayerStationTest: LimitTheoryRedux
local PlayerStationTest = Subclass("PlayerStationTest", Game)

local BUILD_S = tonumber(os.getenv('LTHEORY_STATION_S')) or 5400
local SHOTS = os.getenv('LTHEORY_STATION_SHOTS') == '1'
local TIME_SCALE, LOG_S = 16, 120
local KIND, SLOT = "Outpost", "test-player-station"
-- The frames the game runs before the test begins, and those a founding may take.
local WARM_FRAMES, FOUND_FRAMES = 120, 3000

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
PlayerStationTest.autostartScenario = scenario
PlayerStationTest.autostartSeed = 7

function PlayerStationTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("PlayerStationTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PlayerStationTest: FAILED: " .. what, ...)
    end
    return ok
end

function PlayerStationTest:finish()
    Log.Info("PlayerStationTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.phase = "done"
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PlayerStationTest:onInit()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
end

function PlayerStationTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

---The site the player has under way here, or nil.
---@return Entity|nil
local function ownSite()
    return ConstructionSites.openOf(PlayerManager:getPlayer())[1]
end

---How far a site is, and the credits it and its project hold.
---@param site Entity
---@return { built: number, delivered: number, total: number, credits: number }
local function measure(site)
    local state = ConstructionSites.stateOf(site)
    local project = ProjectManager:dataOf(Registry:alive(site:get(Construction.ConstructionSite).projectId))
    local held = 0
    for _, order in ipairs(MarketplaceSystem:getOrdersOf(site, site)) do
        held = held + order:get(Economy.Price):getPrice() * order:get(Economy.Quantity):getQuantity()
    end
    local fees = project and project.escrow or 0
    for _, id in ipairs(project and project.children or {}) do
        local child = ProjectManager:dataOf(Registry:alive(id))
        fees = fees + (child and child.escrow or 0)
    end
    return { built = state.built, delivered = state.delivered, total = state.total,
        credits = AccountManager:balanceOf(site) + held + fees }
end

---Checks that a site kept what it had: its goods, its share built, and no more credits than before.
---@param site Entity|nil
---@param before table `measure`'s
---@param when string
function PlayerStationTest:checkKept(site, before, when)
    if not self:check(site ~= nil, "%s, the site is there", when) then return end
    local now = measure(site)
    self:check(now.delivered >= before.delivered - 1e-6 and now.built >= before.built - 1e-6,
        "%s, it has at least what it had (%.0f of %.0f there, was %.0f; %.0f built, was %.0f)", when, now.delivered,
        now.total, before.delivered, now.built, before.built)
    self:check(now.credits <= before.credits + 1 and now.credits > 0.5 * before.credits,
        "%s, its credits are there, and none from nowhere (%.0f, was %.0f)", when, now.credits, before.credits)
    self:check(site:get(Construction.ConstructionSite).crew == ConstructionConfig.crew.drones, "%s, so is its crew", when)
end

---A faction's station under way beside one of its own: the factions' sites are kept as well.
function PlayerStationTest:foundTheirs()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if not FactionManager:isMarauders(faction.entity) and #faction.stations > 0 and (faction.history or 0) > 0 then
            AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e6, "test")
            local site = ConstructionSites.found({ kind = KIND, beside = faction.stations[1], owner = faction.leader })
            if site then
                self.theirs = { history = faction.history, stations = #faction.stations }
                return
            end
        end
    end
    self:check(false, "a faction founds a station of its own")
end

---The player builds an outpost by a station in a realm's space, once the realm lets them.
function PlayerStationTest:found()
    self.home = self.galaxySystem
    self:foundTheirs()
    local player = PlayerManager:getPlayer()
    player:get(Economy.PlayerBankAccount):setAccountBalance(1e6)
    local task = PlayerOperations:newTask("BuildStation")
    self:check(task.stationKind == KIND and task.place ~= nil, "a Build station task comes filled in (%s at %s)",
        tostring(task.stationKind), tostring(task.place))
    -- A place where a permit is needed, when there is one, else any the station fits.
    local best, quote
    for _, place in ipairs(PlayerOperations:places()) do
        task.place = place[1]
        local q = PlayerOperations:quoteOf(task)
        if q and (q.why == "permission" or (not best and not q.why)) then
            best, quote = place, q
            if q.why == "permission" then break end
        end
    end
    if not self:check(best ~= nil, "there is a place to build") then return self:finish() end
    task.place = best[1]
    if self:check(quote.why == "permission", "a realm asks for standing in its space (%s)", best[2]) then
        self:check(PlayerOperations:problem(task) ~= nil, "and the task says so: %s", tostring(PlayerOperations:problem(task)))
        Reputation:raise(quote.holder, 0.5)
        quote = PlayerOperations:quoteOf(task)
        self:check(quote.permit == ConstructionConfig.permit.fee, "its permit costs %d", quote.permit)
    end
    self:check(quote.why == nil, "Friendly, the player may build (%s)", tostring(quote.why))
    self:check(quote.crew > 0, "with no drones near, a crew is hired (%d)", quote.crew)
    Log.Info("PlayerStationTest: %s, %d credits: goods %d, haulage %d, crew %d, permit %d, opening money %d",
        PlayerOperations:taskName(task), quote.total, quote.purchases, quote.fees, quote.crew, quote.permit, quote.capital)
    self.task, self.quote, self.before = task, quote, PlayerManager:credits()
    self.run = PlayerOperations:start(PlayerOperations:newOperation(task))
    if not self:check(self.run ~= nil, "the project starts") then return self:finish() end
    self:check(PlayerManager:credits() == self.before, "nothing is paid before the site stands")
    self.phase, self.frames = "founding", 0
end

function PlayerStationTest:founding()
    self.frames = self.frames + 1
    local run = self.run
    if run.status == "running" and not run.project and self.frames < FOUND_FRAMES then return end
    local site = ownSite()
    if not self:check(run.project ~= nil and site ~= nil, "the site stands after %d frames (%s)", self.frames,
        run.log[#run.log].text) then
        return self:finish()
    end
    local paid = self.before - PlayerManager:credits()
    self:check(math.abs(paid - self.quote.total) <= 1, "it costs what was quoted (%d of %d)", paid, self.quote.total)
    self:check(PlayerOperations:quoteOf(self.task).why == "building already", "one building at a time")
    self.foundedAt, self.logAt, self.phase = MarketplaceSystem:now(), 0, "supplying"
    self:lookAt(site)
end

---Turns the camera on a station, for the pictures.
---@param station Entity
function PlayerStationTest:lookAt(station)
    if not SHOTS then return end
    local at, back = EntityPosition.Get(station), ScaleConfig:toGameUnits(6000, "starSystem")
    self.playerShip:get(Physics.RigidBody):getRigidBody():setPos(Position(at.x, at.y + back * 0.3, at.z + back))
    local r = station:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
    self.player:setOrbitTarget(station, { distance = r * 2.6, minDistance = r, maxDistance = r * 10 })
    self.player:setMode(Enums.CameraMode.Orbit)
    self.player:setOrbitAngles(0.9, 0.35)
    self.hudHidden = true
end

---Logs the site's progress every `LOG_S`. Returns its time since it was founded.
---@param site Entity
---@return number elapsed
function PlayerStationTest:follow(site)
    local elapsed = MarketplaceSystem:now() - self.foundedAt
    if elapsed >= self.logAt then
        self.logAt = elapsed + LOG_S
        local m = measure(site)
        Log.Info("PlayerStationTest: %.0f s: %.0f %% there, %.0f %% built, %.0f credits held", elapsed,
            100 * m.delivered / m.total, 100 * m.built / m.total, m.credits)
    end
    return elapsed
end

---Waits until some of the site is built, then leaves the system.
function PlayerStationTest:supplying()
    local site = ownSite()
    if not site then
        self:check(false, "the site stands while it is supplied")
        return self:finish()
    end
    local elapsed, m = self:follow(site), measure(site)
    if m.built < 0.2 * m.total and elapsed < BUILD_S / 2 then return end
    self:check(m.built > 0, "the crew builds (%.0f %% after %.0f s)", 100 * m.built / m.total, elapsed)
    if SHOTS and not self.shotSite then
        self.shotSite, self.doScreenshot, self.shotFrames = true, true, 0
        return
    end
    if SHOTS and self.shotFrames < 5 then self.shotFrames = self.shotFrames + 1 return end
    self.kept = measure(site)
    self:jump(self.galaxy.systems[self.home].links[1])
end

---@param to integer
function PlayerStationTest:jump(to)
    self.hudHidden = false
    local ok, why = self:switchSystem(to)
    if not self:check(ok, "the jump to system %d starts (%s)", to, tostring(why)) then return self:finish() end
    self.jumpJob, self.phase = self.loadJob, "jumping"
end

function PlayerStationTest:jumping()
    if not self.jumpJob.done then return end
    self:check(self.jumpJob.ok == true, "the jump ended well (%s)", tostring(self.jumpJob.error))
    self:check(self.lastSystemSweep == 0, "the old system left nothing behind (%s)", tostring(self.lastSystemSweep))
    self.frames = 0
    if self.galaxySystem ~= self.home then
        local left = 0
        for _ in Registry:view(Construction.ConstructionSite) do left = left + 1 end
        self:check(ownSite() == nil and left == 0, "away, no site is there (%d)", left)
        self:check(#(FarAssets.bySystem[self.home] or {}) > 0, "the player's is kept with its system")
        local theirs = FarAssets.sites[self.home]
        self:check(theirs ~= nil and #theirs == 1, "and so is the faction's")
        -- Time enough to finish that one.
        if theirs then theirs[1].leftAt = theirs[1].leftAt - 4 * ConstructionConfig.awaySupplyS end
        self:check(self.run.status == "running" and self.run.away ~= nil, "the run waits for the player")
        self.phase = "away"
    else
        self:checkKept(ownSite(), self.kept, "back")
        self:check(self.run.status == "running" and self.run.project ~= nil and Registry:hasEntity(self.run.project),
            "the run follows its project again")
        self.phase = "back"
    end
end

function PlayerStationTest:away()
    self.frames = self.frames + 1
    if self.frames > WARM_FRAMES then self:jump(self.home) end
end

function PlayerStationTest:back()
    self.frames = self.frames + 1
    if self.frames < WARM_FRAMES then return end
    local stations = 0
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if self.theirs and faction.history == self.theirs.history then stations = #faction.stations end
    end
    self:check(self.theirs ~= nil and stations > self.theirs.stations,
        "the faction's, with the time it had, is a station of its (%d, were %d)", stations,
        self.theirs and self.theirs.stations or 0)
    local site = ownSite()
    if not site then return self:toBuilding() end
    self.kept, self.phase = measure(site), "saving"
    self:check(self:saveGame(SLOT, { name = "PlayerStationTest" }), "the game starts saving")
end

function PlayerStationTest:saving()
    if self.saveJob then return end
    self.phase = "loading"
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
end

function PlayerStationTest:loading()
    if self.loadJob or not self.playerShip then return end
    self:checkKept(ownSite(), self.kept, "loaded")
    self:toBuilding()
end

function PlayerStationTest:toBuilding()
    self.phase = "building"
end

---@return Entity|nil
local function ownStation()
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local ownership = Registry:hasEntity(station.entity) and station.entity:get(Economy.Ownership)
        if ownership and ownership:getOwner() == PlayerManager:getPlayer().id then return station.entity end
    end
    return nil
end

function PlayerStationTest:building()
    local site = ownSite()
    if site then
        local elapsed = self:follow(site)
        if elapsed < BUILD_S then return end
        self:check(false, "it is built within %d s", BUILD_S)
        return self:finish()
    end
    local station = ownStation()
    if not self:check(station ~= nil, "the outpost works, and is the player's") then return self:finish() end
    Log.Info("PlayerStationTest: built %.0f s after it was founded", MarketplaceSystem:now() - self.foundedAt)
    self:check(#station:get(Economy.Production):getLines() == #StationEconomies[KIND].modules, "it runs its modules")
    self:check(AccountManager:balanceOf(station) >= 0.8 * StationEconomies[KIND].credits, "it opened with its money (%d)",
        AccountManager:balanceOf(station))
    self:lookAt(station)
    self.phase, self.frames = "built", 0
end

function PlayerStationTest:built()
    self.frames = self.frames + 1
    if SHOTS and self.frames == 60 then self.doScreenshot = true end
    if self.frames > (SHOTS and 70 or 1) then self:finish() end
end

function PlayerStationTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.phase == "done" then return end
    if self.phase == "jumping" or self.phase == "saving" or self.phase == "loading" then return self[self.phase](self) end
    if not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self.phase then return self[self.phase](self) end
    self.warm = (self.warm or 0) + 1
    if self.warm > WARM_FRAMES then self:found() end
end

return PlayerStationTest
