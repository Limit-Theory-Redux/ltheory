-- The player's own station (doc/script/construction.md): starts the Galaxy scenario with its history and economy and
-- has the player build an outpost from the Projects screen's library (`PlayerOperations`), at a spot as one chosen on
-- the map. Checks that such a spot by a planet costs what a place beside the planet does, that none is by a star, on a
-- gate or a moon, or far outside the system, that it is gone in another system, that a realm lets
-- them build in its space only once they are Friendly with it, that the site costs what was quoted, the permit
-- included, and that a hired construction ship flies in, brings the depot and builds from it: the first is lost on
-- its way and costs nothing, the next is paid for the depot and for what it builds, is on no list of the player's
-- ships, and leaves with the depot when the work is done. A faction far from its own drones hires one too. Then the
-- player leaves the system and comes back, and saves and loads: the site has at least the goods and the share built
-- that it had, its money adds up, and the run follows it again. An unfinished station of a faction's is kept too, and
-- one that had the time is a working station on the return, which the history counts; another faction's extension
-- goes on at its station, made anew, and makes it larger. In the end the outpost works, and is the player's: money
-- goes in and out of it, it stops and starts hiring guards, its page tells of its modules and stock, it is extended
-- by a module, and it earns. Raiders hold it up while the player is far off: the game is saved and loaded with its guns
-- silent, and the raid goes on; they take no more than their share, its hull is unharmed and its guns fire again. The
-- next ones are beaten off by ships of a faction and get nothing. Then the player leaves it for another system: it earns
-- there into its own account, raiders take their share once and not again within the hour, and after a save, a load and
-- the way back it has exactly that. The history tells of the station the player built. Once the player has a faction,
-- an admiral of its liege watches over the station, and one of an enemy's makes it a target.
--
-- Environment (all optional):
--   LTHEORY_STATION_S      simulated seconds the outpost may take (default 5400)
--   LTHEORY_STATION_EARN_S simulated seconds it may take to earn something (default 3600)
--   LTHEORY_STATION_SHOTS  a directory: screenshots there of the building site, the finished outpost, its page
--                          (the station's menu), the hired ship at the site with its drones, and the Finances and
--                          Projects screens with it
--   LTHEORY_STATION_FROM   a save this test made with the station far away: it goes on from there
--
-- Run: LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr.exe Player/PlayerStationTest
local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local GameSave          = require('States.GameSave')
local ConstructionConfig = require('Config.Economy.ConstructionConfig')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local StationEconomies  = require('Shared.Definitions.StationEconomyDefs')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local Depots            = require('Modules.Construction.Managers.Depots')
local Docking           = require('Modules.Docking.Components')
local DockingSystem     = require('Modules.Docking.Systems.DockingSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local Reputation        = require('Modules.Factions.Managers.Reputation')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local Contractors       = require('Modules.Construction.Managers.Contractors')
local Construction      = require('Modules.Construction.Components')
local Economy           = require('Modules.Economy.Components')
local Physics           = require('Modules.Physics.Components')
local Celestial         = require('Modules.CelestialObjects.Components')
local Travel            = require('Modules.Travel.Components')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerOperations  = require('Modules.Player.Managers.PlayerOperations')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local CoreComponents    = require('Modules.Core.Components')
local NameComponent     = require('Modules.Core.Components.NameComponent')
local PlayerStations    = require('Modules.Player.Managers.PlayerStations')
local PlayerFinances    = require('Modules.Player.Systems.PlayerFinancesSystem')
local StationInfo       = require('Modules.Player.Managers.StationInfo')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local DockedScreen      = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local FarAssets         = require('Modules.Player.Managers.FarAssets')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local Items             = require('Shared.Registries.Items')
local RaidConfig        = require('Config.Economy.StationRaidConfig')
local StationRaids      = require('Modules.Factions.Managers.StationRaids')
local StationRaidSystem = require('Modules.Factions.Systems.StationRaidSystem')
local Factions          = require('Modules.Factions.Components')
local WorldEvents       = require('Shared.Helpers.WorldEvents')
local LiveHistory       = require('Modules.Strategy.Systems.LiveHistorySystem')
local SimPacing         = require('States.App.Tests.Support.SimPacing')
local Game              = require('States.App.LTheoryRedux')

---@class PlayerStationTest: LimitTheoryRedux
local PlayerStationTest = Subclass("PlayerStationTest", Game)

local BUILD_S = tonumber(os.getenv('LTHEORY_STATION_S')) or 5400
local EARN_S = tonumber(os.getenv('LTHEORY_STATION_EARN_S')) or 3600
local SHOTS = os.getenv('LTHEORY_STATION_SHOTS')
local FROM = os.getenv('LTHEORY_STATION_FROM')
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

-- Where the test goes on when a phase ends in an error; it ends for one not named here.
local AFTER = { hiring = "supplying", supplying = "building", away = "building", back = "building",
    built = "screens", extending = "screens", raiders = "screens", raided = "screens", earning = "screens", kept = "screens", returned = "screens" }

---Runs a phase. An error in it is a failed check, and the test goes on behind it.
---@param phase string
function PlayerStationTest:runPhase(phase)
    local ok, why = xpcall(self[phase], debug.traceback, self)
    if ok then return end
    self:check(false, "%s runs without an error: %s", phase, tostring(why))
    if self.phase ~= phase then return end
    if not AFTER[phase] or (AFTER[phase] == "screens" and not SHOTS) then return self:finish() end
    self.phase, self.frames = AFTER[phase], 0
end

---Has a system's method tell of its first error as a failed check, where it would end the game.
---@param system table
---@param method string
function PlayerStationTest:watch(system, method)
    local run, told = system[method], false
    system[method] = function(...)
        local ok, why = xpcall(run, debug.traceback, ...)
        if ok or told then return end
        told = true
        self:check(false, "%s runs without an error: %s", method, tostring(why))
    end
end

function PlayerStationTest:onInit()
    self:watch(require('Modules.Projects.Systems.ProjectSystem'), "check")
    self:watch(require('Modules.Construction.Systems.ConstructionSystem'), "step")
    self:watch(require('Modules.Constructs.Systems.StationDroneSystem'), "pick")
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    -- Each picture is saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then self.captureMode = true end
end

function PlayerStationTest:captureTick()
    if not self.shot then return end
    self:captureSave(string.format("%s/%s.png", SHOTS, self.shot))
    self.shot = nil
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

---@param ship Entity
---@return string
local function nameOf(ship)
    return ship:get(NameComponent):getName()
end

---How far a site is, and the credits it and its project hold.
---@param site Entity
---@return { built: number, delivered: number, total: number, credits: number, ship: string|nil }
local function measure(site)
    local state = ConstructionSites.stateOf(site)
    local project = ProjectManager:dataOf(Registry:alive(site:get(Construction.ConstructionSite).projectId))
    local held = 0
    local market = ConstructionSites.marketOf(site)
    for _, order in ipairs(market and MarketplaceSystem:getOrdersOf(market, site) or {}) do
        held = held + order:get(Economy.Price):getPrice() * order:get(Economy.Quantity):getQuantity()
    end
    local fees = project and project.escrow or 0
    for _, id in ipairs(project and project.children or {}) do
        local child = ProjectManager:dataOf(Registry:alive(id))
        fees = fees + (child and child.escrow or 0)
    end
    local ship = ConstructionSites.shipOf(site)
    return { built = state.built, delivered = state.delivered, total = state.total, ship = ship and nameOf(ship),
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
    local ship, contract = ConstructionSites.shipOf(site)
    self:check(ship ~= nil and nameOf(ship) == before.ship and contract.state == "working",
        "%s, so is its construction ship, at work (%s, was %s)", when, tostring(now.ship), tostring(before.ship))
end

---A faction's station under way out of its own drones' reach, which takes a hired ship: the factions' sites are kept
---as well.
function PlayerStationTest:foundTheirs()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if not FactionManager:isMarauders(faction.entity) and #faction.stations > 0 and (faction.history or 0) > 0 then
            AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e6, "test")
            local beside, spec = faction.stations[1], nil
            local at = EntityPosition.Get(beside)
            for i = 2, 6 do
                local out = ScaleConfig:toGameUnits(i * ConstructionConfig.drone.reachM, "starSystem")
                for _, side in ipairs({ 1, -1 }) do
                    local try = { kind = KIND, beside = beside, owner = faction.leader,
                        position = Position(at.x + side * out, at.y, at.z) }
                    local quote = ConstructionSites.quote(try)
                    if not spec and not quote.why and quote.crew > 0 then spec = try end
                end
            end
            local site = spec and ConstructionSites.found(spec)
            if site then
                self.theirs = { history = faction.history, stations = #faction.stations, site = site }
                return
            end
        end
    end
    self:check(false, "a faction founds a station of its own")
end

---The size a station runs a recipe at, 0 without a module for it.
---@param station Entity
---@param recipe RecipeDefinition
---@return integer
local function sizeAt(station, recipe)
    for _, line in ipairs(station:get(Economy.Production):getLines()) do
        if line.recipe == recipe then return line.size end
    end
    return 0
end

---Another faction extends a station of its own: that is kept too, though its station is made anew. Left out where
---the system has only one faction, as an owner builds one thing at a time.
function PlayerStationTest:extendTheirs()
    local others = 0
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local other = (faction.history or 0) > 0 and not (self.theirs and faction.history == self.theirs.history)
            and not FactionManager:isMarauders(faction.entity)
        if other and #faction.stations > 0 then others = others + 1 end
        for _, station in ipairs(other and faction.stations or {}) do
            AccountManager:deposit(AccountManager:accountOf(faction.leader), 1e6, "test")
            for _, line in ipairs(station:get(Economy.Production):getLines()) do
                local size = line.size
                if ConstructionSites.expand({ station = station, recipe = line.recipe, owner = faction.leader }) then
                    self.grows = { history = faction.history, recipe = line.recipe, size = size,
                        at = EntityPosition.Get(station) }
                    return
                end
            end
        end
    end
    if others > 0 then return self:check(false, "a faction extends a station of its own") end
    Log.Info("PlayerStationTest: no second faction here, so none extends a station")
end

---Checks what the factions built while the player was away: a new station is one of its faction's, which the history
---counts, and an extended one is larger.
function PlayerStationTest:checkTheirs()
    local stations, size = 0, nil
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if self.theirs and faction.history == self.theirs.history then stations = #faction.stations end
        for _, station in ipairs(self.grows and faction.history == self.grows.history and faction.stations or {}) do
            if EntityPosition.Get(station):distance(self.grows.at) < 1 then size = sizeAt(station, self.grows.recipe) end
        end
    end
    self:check(self.theirs ~= nil and stations > self.theirs.stations,
        "the faction's, with the time it had, is a station of its (%d, were %d)", stations,
        self.theirs and self.theirs.stations or 0)
    if self.grows then
        self:check(size == self.grows.size + 1, "and the extended one is a size larger (%s, was %d)", tostring(size),
            self.grows.size)
    end
    if not self.theirs or LiveHistory:yearUnderWay() then return end
    LiveHistory:tick(0)
    local model = LiveHistory:model()
    local holding = model:holding(model.systems[self.home], self.theirs.history)
    local before = LiveHistory.seeded[self.theirs.history].heldStations
    self:check(holding ~= nil and holding.stations > before, "the history counts the new one (%.2f stations, were %.2f)",
        holding and holding.stations or 0, before)
end

---Checks what free spots of the system a station can stand at, and what it costs there.
function PlayerStationTest:checkSpots()
    local player = PlayerManager:getPlayer()
    local planets, same = 0, 0
    for planet in Registry:view(Celestial.Planet) do
        local at = ConstructionSites.placeBeside(planet, KIND)
        if at then
            local spot = ConstructionSites.quote({ owner = player, kind = KIND, position = at })
            local beside = ConstructionSites.quote({ owner = player, kind = KIND, beside = planet })
            planets = planets + 1
            if spot.total == beside.total and spot.holder == beside.holder and spot.why == beside.why then
                same = same + 1
            else
                Log.Warn("PlayerStationTest: a spot by %s costs %d (%s), beside it %d (%s)", nameOf(planet), spot.total,
                    tostring(spot.why), beside.total, tostring(beside.why))
            end
        end
    end
    self:check(planets > 0 and same == planets, "a spot by a planet costs what a place beside it does (%d of %d)", same,
        planets)
    local farthest, star = 0, nil
    for entity in Registry:view(Celestial.Star) do star = star or EntityPosition.Get(entity) end
    local function refused(at, what)
        local quote = ConstructionSites.quote({ owner = player, kind = KIND, position = at })
        self:check(not ConstructionSites.isWithin(at) or not ConstructionSites.isClear(at, 1), "no station %s (%s)",
            what, tostring(quote.why))
    end
    for component, what in pairs({ [Celestial.Planet] = "in a planet", [Celestial.Moon] = "in a moon",
        [Travel.Gate] = "on a gate" }) do
        local first
        for entity in Registry:view(component) do
            local at = EntityPosition.Get(entity)
            first = first or at
            if star then farthest = math.max(farthest, at:distance(star)) end
        end
        if first then refused(first, what) end
    end
    if star then
        refused(star, "in the star")
        refused(Position(star.x + 2 * farthest, star.y, star.z), "far outside the system")
    end
end

---Moves a task from beside its place to the spot there, as one chosen on the map: it is built for the same.
---@param task PlayerTask
---@return ConstructionQuote
function PlayerStationTest:toSpot(task)
    local was, beside = task.place, PlayerOperations:quoteOf(task)
    local at = ConstructionSites.placeBeside(PlayerOperations:placeOf(task).beside, KIND)
    task.place = { system = self.galaxySystem, at = at }
    local quote = PlayerOperations:quoteOf(task)
    if not self:check(quote ~= nil and quote.why == nil, "the player may build at a spot there (%s)",
        tostring(quote and quote.why)) then
        task.place = was
        return beside
    end
    self:check(quote.total - quote.permit == beside.total - beside.permit, "for the same but the permit (%d, %d)",
        quote.total - quote.permit, beside.total - beside.permit)
    return quote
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
    self:checkSpots()
    quote = self:toSpot(task)
    self:check(quote.crew > 0, "with no drones near, a construction ship is hired (%d)", quote.crew)
    Log.Info("PlayerStationTest: %s, %d credits: goods %d, haulage %d, ship %d, permit %d, opening money %d",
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
    self.foundedAt, self.logAt, self.phase = MarketplaceSystem:now(), 0, "hiring"
    self:lookAt(site, 5)
    -- What the ship is paid goes to nobody here: it is from outside.
    self.paidShip = 0
    ProjectManager:onPaid(function(project, payee, amount)
        local data = ProjectManager:dataOf(project)
        if data.kind == "HireShip" and data.ownerId == PlayerManager:getPlayer().id and not payee then
            self.paidShip = self.paidShip + amount
        end
    end)
end

---The first ship that comes is lost on its way: it costs nothing, and another comes.
function PlayerStationTest:hiring()
    local site = ownSite()
    if not site then
        self:check(false, "the site stands while its ship comes")
        return self:toBuilding()
    end
    local elapsed = self:follow(site)
    local ship, contract = ConstructionSites.shipOf(site)
    if self.theirs and Registry:hasEntity(self.theirs.site) and ConstructionSites.shipOf(self.theirs.site) then
        self.theirs.hired = true
    end
    if not self.lost then
        if ship and contract.state == "coming" then
            for _, row in ipairs(PlayerFleet:ships()) do
                if row.ship == ship then self:check(false, "the hired ship is none of the player's fleet") end
            end
            self:check(EntityPosition.Get(ship):distance(EntityPosition.Get(site))
                > ScaleConfig:toGameUnits(ConstructionConfig.hired.arriveM, "starSystem"), "%s flies in after %.0f s",
                nameOf(ship), elapsed)
            self.lost = nameOf(ship)
            ship:get(CoreComponents.Health):setCurrentHealth(0)
        end
    elseif ship and nameOf(ship) ~= self.lost then
        local data = site:get(Construction.ConstructionSite)
        self:check(data.built == 0 and self.paidShip == 0, "lost on its way, it costs nothing; %s comes after %.0f s",
            nameOf(ship), elapsed)
        self.phase = "supplying"
    end
    if elapsed > BUILD_S / 4 then
        self:check(false, "a construction ship comes, and another when it is lost (%s)", tostring(self.lost))
        self.phase = "supplying"
    end
end

---Turns the camera on a station, for the pictures.
---@param station Entity
---@param radii number|nil How many of its radii away
---@param yaw number|nil
function PlayerStationTest:lookAt(station, radii, yaw)
    if not SHOTS then return end
    local at, back = EntityPosition.Get(station), ScaleConfig:toGameUnits(6000, "starSystem")
    self.playerShip:get(Physics.RigidBody):getRigidBody():setPos(Position(at.x, at.y + back * 0.3, at.z + back))
    local r = station:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
    self.player:setOrbitTarget(station, { distance = r * (radii or 2.6), minDistance = r, maxDistance = r * 10 })
    self.player:setMode(Enums.CameraMode.Orbit)
    self.player:setOrbitAngles(yaw or 0.9, 0.35)
    self.hudHidden = true
end

---Turns the camera on the ship hired for a site, the site behind it, for the pictures.
---@param site Entity
function PlayerStationTest:lookPast(site)
    local ship = ConstructionSites.shipOf(site)
    if not ship then return end
    local at, there = EntityPosition.Get(ship), EntityPosition.Get(site)
    local r = ship:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
    self.player:setOrbitTarget(ship, { distance = r * 5, minDistance = r, maxDistance = r * 20 })
    self.player:setOrbitAngles(math.atan2(at.x - there.x, at.z - there.z) + 0.5,
        math.max(-1.2, math.min(1.2, math.asin((at.y - there.y) / at:distance(there)))) + 0.15)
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
        return self:toBuilding()
    end
    local elapsed, m = self:follow(site), measure(site)
    if m.built < 0.2 * m.total and elapsed < BUILD_S / 2 then return end
    if not self.checkedShip then
        self.checkedShip = true
        local ship, contract = ConstructionSites.shipOf(site)
        local data = site:get(Construction.ConstructionSite)
        local _, hire = ConstructionSites.hireOf(site)
        local pay, due = hire and hire.target.pay or 0, hire and hire.target.due or 0
        self:check(hire ~= nil and hire.parentId == data.projectId, "its hire is a project under the station's")
        self:check(m.built > 0 and ship ~= nil and contract.state == "working" and data.drones == Contractors.dronesOf(ship),
            "the ship's %d drones build (%.0f %% after %.0f s)", data.drones, 100 * m.built / m.total, elapsed)
        -- From bounding sphere to bounding sphere; a ship may stop short of its spot, never past it.
        local gapM = ship and ScaleConfig:toRealMeters(EntityPosition.Get(ship):distance(EntityPosition.Get(site))
            - ship:get(Physics.RigidBody):getRadius() - site:get(Physics.RigidBody):getRadius(), "starSystem") or 0
        self:check(gapM >= 0.9 * ConstructionConfig.hired.gapM, "it stands off the hull (%.0f m between them)", gapM)
        local brought = ConstructionConfig.depot.credits
        self:check(self.paidShip > 0 and math.abs(self.paidShip + due - brought - pay * m.built / m.total) < 1,
            "it is paid for the depot and as it builds (%d paid, %.0f due, of %d in all)", self.paidShip, due,
            brought + pay)
        local depot = Depots.of(site)
        self:check(depot ~= nil and Depots.isOpen(depot), "it brought the site's depot")
        local docking = ship and ship:get(Docking.Docking)
        self:check(docking ~= nil and depot ~= nil and docking:getStation() == depot.id and DockingSystem:atBerth(ship),
            "and works from a berth of it")
        self:check(self.theirs ~= nil and self.theirs.hired == true, "the faction has hired one as well")
    end
    -- The site, and the ship at it with the site behind it.
    if SHOTS then
        self.shotFrames = (self.shotFrames or 0) + 1
        if self.shotFrames == 5 then self.shot = "site" end
        if self.shotFrames == 10 then self:lookPast(site) end
        if self.shotFrames == 60 then self.shot = "ship" end
        if self.shotFrames < 65 then return end
    end
    self.measured = measure(site)
    -- Begun only now, so that it is still under way as they leave.
    self:extendTheirs()
    self:jump(self.galaxy.systems[self.home].links[1])
end

---@param to integer
function PlayerStationTest:jump(to)
    self.hudHidden = false
    -- What the pictures looked at stays behind.
    if SHOTS then self.player:setOrbitTarget(nil) end
    local ok, why = self:switchSystem(to)
    if not self:check(ok, "the jump to system %d starts (%s)", to, tostring(why)) then return self:toBuilding() end
    self.jumpJob, self.phase = self.loadJob, "jumping"
end

function PlayerStationTest:jumping()
    if not self.jumpJob.done then return end
    self:check(self.jumpJob.ok == true, "the jump ended well (%s)", tostring(self.jumpJob.error))
    self:check(self.lastSystemSweep == 0, "the old system left nothing behind (%s)", tostring(self.lastSystemSweep))
    self.frames = 0
    if self.leftStation then
        self.phase = self.galaxySystem ~= self.home and "earning" or "returned"
        return
    end
    if self.galaxySystem ~= self.home then
        local left = 0
        for _ in Registry:view(Construction.ConstructionSite) do left = left + 1 end
        self:check(ownSite() == nil and left == 0, "away, no site is there (%d)", left)
        self:check(#(FarAssets.bySystem[self.home] or {}) > 0, "the player's is kept with its system")
        local theirs = FarAssets.sites[self.home]
        local most = self.grows and 2 or 1
        self:check(theirs ~= nil and #theirs == most, "and so is what factions build here (%d of %d)", #(theirs or {}),
            most)
        -- Time enough to finish them.
        for _, record in ipairs(theirs or {}) do record.leftAt = record.leftAt - 4 * ConstructionConfig.awaySupplyS end
        self:check(self.run.status == "running" and self.run.away ~= nil, "the run waits for the player")
        local problem = PlayerOperations:problem(self.task)
        self:check(PlayerOperations:placeOf(self.task) == nil and problem ~= nil, "its spot is not in this system: %s",
            tostring(problem))
        self.phase = "away"
    else
        self:checkKept(ownSite(), self.measured, "back")
        self:check(self.run.status == "running" and self.run.project ~= nil and Registry:hasEntity(self.run.project),
            "the run follows its project again")
        local project = self.run.project and ProjectManager:dataOf(self.run.project)
        self:check(project ~= nil and project:isOpen() and project.escrow > 0,
            "the building kept its money across the jumps (%d)", project and project.escrow or 0)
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
    self:checkTheirs()
    local site = ownSite()
    if not site then return self:toBuilding() end
    self.measured, self.phase = measure(site), "saving"
    self:check(self:saveGame(SLOT, { name = "PlayerStationTest" }), "the game starts saving")
end

function PlayerStationTest:saving()
    if self.saveJob then return end
    self.phase = "loading"
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
end

function PlayerStationTest:loading()
    if self.loadJob or not self.playerShip then return end
    if FROM and not self.leftStation then self:resume() end
    if self.leftStation then
        self.phase = "kept"
        return
    end
    if self.raid then
        self:raidLoaded()
        return
    end
    self:checkKept(ownSite(), self.measured, "loaded")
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
        -- As if it were, for what comes after.
        ConstructionSites.finish(site)
        return
    end
    local station = ownStation()
    if not self:check(station ~= nil, "the outpost works, and is the player's") then return self:finish() end
    Log.Info("PlayerStationTest: built %.0f s after it was founded", MarketplaceSystem:now() - self.foundedAt)
    self:check(#station:get(Economy.Production):getLines() == #StationEconomies[KIND].modules, "it runs its modules")
    self:check(AccountManager:balanceOf(station) >= 0.8 * StationEconomies[KIND].credits, "it opened with its money (%d)",
        AccountManager:balanceOf(station))
    local project = ProjectManager:dataOf(self.run.project)
    self:check(not project or not project:isOpen(), "and its project ended with it")
    self:lookAt(station)
    self.phase, self.frames = "built", 0
end

function PlayerStationTest:built()
    self.frames = self.frames + 1
    if SHOTS and self.frames == 60 then self.shot = "outpost" end
    if self.frames < (SHOTS and 70 or 1) then return end
    self.hudHidden = false
    local station = ownStation()
    self:logLoot(station, "a fresh outpost")
    self:checkMoney(station)
    self:checkGuards(station)
    self:extend(station)
end

---What a raid would take of the goods a station has now, and whether a chief comes for that.
---@param station Entity
---@param what string
function PlayerStationTest:logLoot(station, what)
    local worth, share = StationRaids.worthOf(station), StationRaids.shareOf(station)
    Log.Info("PlayerStationTest: %s has goods worth %.0f, a raid takes %.0f of them (%.0f %%), %d raiders come for that",
        what, worth, worth * share, share * 100, StationRaids.sent(0, worth * share))
end

---Money goes in and out, no more than there is, and the net worth stays.
---@param station Entity
function PlayerStationTest:checkMoney(station)
    local credits, held, worth = PlayerManager:credits(), AccountManager:balanceOf(station), PlayerFinances:worth().total
    self:check(PlayerStations.move(station, 5000) == 5000 and PlayerManager:credits() == credits - 5000
        and AccountManager:balanceOf(station) == held + 5000, "5000 credits go into the station")
    self:check(math.abs(PlayerFinances:worth().total - worth) < 1, "the net worth counts them")
    self:check(PlayerStations.move(station, -5000) == -5000 and PlayerManager:credits() == credits, "and out again")
    local all = PlayerStations.move(station, -1e9)
    self:check(all == -math.floor(held) and AccountManager:balanceOf(station) >= 0, "no more than it holds (%d)", -all)
    PlayerStations.move(station, -all)
end

---@param station Entity
function PlayerStationTest:checkGuards(station)
    self:check(PlayerStations.hiresGuards(station), "it hires guards, unless told not to")
    local project = ProjectManager:create({ kind = "Guard", ownerId = station.id, budget = 100,
        target = { station = station.id } })
    self:check(PlayerStations.defence(station).setAside >= 100, "what it sets aside for guards shows")
    PlayerStations.setHiresGuards(station, false)
    self:check(not PlayerStations.hiresGuards(station) and not ProjectManager:dataOf(project):isOpen()
        and PlayerStations.defence(station).setAside == 0, "told not to, it ends its guards' contracts")
    PlayerStations.setHiresGuards(station, true)
    local told = {}
    for _, fact in ipairs(StationInfo.facts(station)) do
        told[fact.label] = fact.text
        Log.Info("PlayerStationTest: %s: %s", fact.label, fact.text)
    end
    self:check(told.Modules ~= nil and told.Stock ~= nil and told.Guards ~= nil, "its page tells how it works")
end

---The player extends it by the first module offered, through the task its page opens.
---@param station Entity
function PlayerStationTest:extend(station)
    self.sizes = self:sizeOf(station)
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1e6)
    local op, task = PlayerOperations:operationAt("ExpandStation", station)
    self:check(PlayerOperations:operationAt("ExpandStation", station) == op, "its page opens the same project again")
    local quote = PlayerOperations:quoteOf(task)
    if not self:check(quote ~= nil and quote.why == nil, "it can be extended (%s)", tostring(quote and quote.why)) then
        return self:toScreens(station)
    end
    Log.Info("PlayerStationTest: %s, %d credits", PlayerOperations:taskName(task), quote.total)
    self.work = PlayerOperations:start(op)
    if not self:check(self.work ~= nil and self.work.project ~= nil, "the extension starts") then
        return self:toScreens(station)
    end
    self.extendedAt, self.earned, self.phase = MarketplaceSystem:now(), 0, "extending"
end

---How many modules a station has, a size each.
---@param station Entity
---@return integer
function PlayerStationTest:sizeOf(station)
    local sum = 0
    for _, line in ipairs(station:get(Economy.Production):getLines()) do sum = sum + line.size end
    return sum
end

---Waits until it is extended and has earned.
function PlayerStationTest:extending()
    local station = ownStation()
    if not station then
        self:check(false, "the outpost stands")
        return self:finish()
    end
    self.earned = math.max(self.earned, AccountManager:earningRate(station))
    local elapsed = MarketplaceSystem:now() - self.extendedAt
    if self.work.status == "running" and elapsed < BUILD_S then return end
    if self.work.status ~= "running" and self.earned == 0 and elapsed < EARN_S then return end
    local hired = 0
    for _ in Registry:view(Construction.Contractor) do hired = hired + 1 end
    if hired > 0 and elapsed < ConstructionConfig.hired.leaveMostS + 60 then return end
    self:check(hired == 0, "the hired ships have left (%d are here)", hired)
    self:check(#Depots.leftOver() == 0, "and took the depots along (%d are here)", #Depots.leftOver())
    self:check(self.work.status == "done" and self:sizeOf(station) == self.sizes + 1, "it is extended by a module (%s, %.0f s)",
        self.work.status, elapsed)
    self:check(self.earned > 0, "it earns (%.0f credits an hour at most)", self.earned * 3600)
    self:startRaids(station)
end

---What a station owns in credits: its account, its bids and what its projects hold.
---@param station Entity
---@return number
local function moneyOf(station)
    return AccountManager:balanceOf(station) + MarketplaceSystem:creditsHeldBy(station, station)
        + PlayerStations.defence(station).setAside
end

---A station's store of steel, which it neither uses nor sells: what raiders take shows in it.
---@param station Entity
---@return integer
local function steelOf(station)
    local steel = Items.RefinedMaterials.Steel.id
    return InventoryManager:count(station:get(Economy.Inventory), steel)
        + MarketplaceSystem:goodsHeldBy(station, station, steel)
end

local STEEL = 100
-- A raid threshold no hazard reaches, and a time that doesn't come.
local NEVER = 1e9
-- The steel raiders come for, how many of them there are and how far off they start, how far off the player stays, and
-- how long (simulated seconds) a raid may take.
local RAID_STEEL, RAIDERS, RAIDERS_M, OFF_M, RAID_S = 300, 4, 90e3, 400e3, 3600

---@param at Position
---@param dx number Metres
---@param dz number|nil
---@return Position
local function off(at, dx, dz)
    return Position(at.x + ScaleConfig:toGameUnits(dx, "starSystem"), at.y,
        at.z + ScaleConfig:toGameUnits(dz or 0, "starSystem"))
end

---@param station Entity
---@return number
local function hullOf(station)
    local health = station:get(CoreComponents.Health)
    return health and health:getCurrentHealth() or 0
end

---@param station Entity
---@return boolean
local function gunsFire(station)
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.entity.id == station.id then return not entry.battery or entry.battery:isAIActive() end
    end
    return false
end

---A band of marauders some way off the station, with goods in it worth their while, and the player far away. No other
---raid sets out meanwhile.
---@param station Entity
function PlayerStationTest:startRaids(station)
    StationRaidSystem:clear()
    StationRaidSystem.nextAt = NEVER
    PlayerStations.setHiresGuards(station, false)
    self:logLoot(station, "the outpost, extended,")
    self:check(InventoryManager:add(station:get(Economy.Inventory), Items.RefinedMaterials.Steel.id, RAID_STEEL),
        "the station has room for %d steel", RAID_STEEL)
    local band = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12 })
    self.playerShip:get(Physics.RigidBody):getRigidBody():setPos(off(EntityPosition.Get(station), -OFF_M))
    self.raid = { band = band.id, count = 0 }
    self.phase, self.frames = "raiders", 0
end

---A fighter that no shot of the test's few minutes brings down.
---@param owner Entity
---@param at Position
---@param task integer|nil A `CombatTask`: it has no job of its own then
---@return Entity
function PlayerStationTest:spawnFighter(owner, at, task)
    local ship = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = owner, position = at, economy = task == nil })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e6)
    health:setCurrentHealth(1e6)
    if task then ship:add(Factions.CombatAgent(task, { off(at, 500), off(at, -500) })) end
    return ship
end

---Sends the band for the station once its captains are at work: new ships each time, their holds empty.
function PlayerStationTest:raiders()
    self.frames = self.frames + 1
    local station, raid, now = ownStation(), self.raid, MarketplaceSystem:now()
    if self.frames == 1 then
        for _, faction in ipairs(SpawnerSystem:getFactions()) do
            for i = 1, faction.entity.id == raid.band and RAIDERS or 0 do
                self:spawnFighter(faction.leader, off(EntityPosition.Get(station), RAIDERS_M, 1000 * i))
            end
        end
    end
    if self.frames < WARM_FRAMES then return end
    raid.count = raid.count + 1
    station:get(require('Modules.Constructs.Components').SpaceStation).raidedAt = nil
    raid.begun, raid.ended, raid.at = nil, nil, now
    raid.steel, raid.hull, raid.store = steelOf(station), hullOf(station), StationRaids.worthOf(station)
    if not raid.unsubscribe then
        local first = WorldEvents:subscribe("StationRaidBegun", function(e) raid.begun = e end)
        local last = WorldEvents:subscribe("StationRaidEnded", function(e) raid.ended = e end)
        raid.unsubscribe = function() first() last() end
    end
    local sent = StationRaidSystem:begin(station, Registry:alive(raid.band), now)
    if not self:check(sent ~= nil, "raid %d sets out for the station", raid.count) then return self:endRaids(station) end
    self:check(StationRaidSystem:begin(station, Registry:alive(raid.band), now) == nil, "and none after it within the hour")
    self.phase = "raided"
end

---Follows the raid under way. The first is saved and loaded once the station has given in, its guns silent; the second
---meets a faction's ships.
function PlayerStationTest:raided()
    local station, raid = ownStation(), self.raid
    if not station then
        self:check(false, "the station stands")
        return self:finish()
    end
    if MarketplaceSystem:now() - raid.at > RAID_S then
        self:check(false, "raid %d ends in time (%s)", raid.count, StationRaidSystem.raid and StationRaidSystem.raid.stage)
        return self:endRaids(station)
    end
    local under = StationRaidSystem.raid
    if raid.begun and not raid.answered and under and (raid.count > 1 or under.stage == "load") then
        raid.answered = true
        if raid.count == 1 then
            self:check(not gunsFire(station), "it has given in, its guns are silent")
            raid.ships, self.phase = #under.ships + #under.gone, "saving"
            self:check(self:saveGame(SLOT, { name = "PlayerStationTest" }), "the game starts saving, %d raiders there",
                raid.ships)
            return
        end
        local lead = Registry:alive(under.ships[1].ship)
        for i = 1, raid.begun.ships + 1 do
            self:spawnFighter(self:guardians(), off(EntityPosition.Get(lead), 3000, 500 * i), Enums.CombatTask.Patrol)
        end
    end
    if raid.ended then self:checkRaid(station) end
end

---The leader of a faction here that marauders fight.
---@return Entity
function PlayerStationTest:guardians()
    local band = Registry:alive(self.raid.band)
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if #faction.stations > 0 and FactionManager:isHostile(band, faction.entity) then return faction.leader end
    end
    error("no faction here fights marauders")
end

---The game is loaded with the first raid under way: it goes on.
function PlayerStationTest:raidLoaded()
    local raid, kept = self.raid, StationRaidSystem.raid
    self:check(ownStation() ~= nil, "loaded in the raid, the station is there")
    local there = kept and #kept.ships + #kept.gone or 0
    self:check(there == raid.ships and Registry:alive(kept.station) == ownStation(), "and so are its raiders (%d of %d)",
        there, raid.ships)
    raid.band = kept and kept.band or raid.band
    -- The clock went back to the save's.
    raid.at, self.phase = MarketplaceSystem:now(), "raided"
end

---What a raid that is over took.
---@param station Entity
function PlayerStationTest:checkRaid(station)
    local raid, ended = self.raid, self.raid.ended
    local lost, most = raid.steel - steelOf(station), math.floor(raid.steel * RaidConfig.share)
    self:check(hullOf(station) >= raid.hull, "nobody shot at the station (%.0f of %.0f)", hullOf(station), raid.hull)
    self:check(gunsFire(station), "its guns are on again")
    self:check(StationRaidSystem.raid == nil, "and the raid is over")
    if raid.count == 1 then
        self:check(ended.outcome == "robbed" and lost > 0 and lost <= most, "it is %s of %d steel (at most %d)",
            ended.outcome, lost, most)
        self:check(ended.units >= lost and ended.worth > 0, "%d units worth %d in all, of goods worth %d (%.0f %%)",
            ended.units, ended.worth, raid.store, 100 * ended.worth / math.max(raid.store, 1))
        self.phase, self.frames, raid.answered = "raiders", 0, nil
        StationRaidSystem.nextAt = NEVER
        return
    end
    self:check(ended.outcome == "beatenOff" and ended.by ~= nil and lost == 0, "the next is %s by %s, %d steel lost",
        ended.outcome, ended.by and nameOf(ended.by) or "nobody", lost)
    self:endRaids(station)
end

---@param station Entity
function PlayerStationTest:endRaids(station)
    if self.raid.unsubscribe then self.raid.unsubscribe() end
    StationRaidSystem.nextAt, self.raid = NEVER, nil
    PlayerStations.setHiresGuards(station, true)
    self:leaveStation(station)
end

---Leaves the system with the station at work, a load of steel in its store.
---@param station Entity
function PlayerStationTest:leaveStation(station)
    self:checkHistory()
    self:check(InventoryManager:add(station:get(Economy.Inventory), Items.RefinedMaterials.Steel.id, STEEL),
        "the station has room for %d steel", STEEL)
    self.leftStation = { money = moneyOf(station), steel = steelOf(station) }
    self:jump(self.galaxy.systems[self.home].links[1])
end

---The record of the station while the player is away.
---@return FarAssetsRecord|nil
function PlayerStationTest:stationRecord()
    for _, record in ipairs(FarAssets.bySystem[self.home] or {}) do
        if record.trade then return record end
    end
    return nil
end

---Has the time away pass for the station alone.
---@param record FarAssetsRecord
---@param seconds number
local function pass(record, seconds)
    record.paidTo = record.paidTo - seconds
    FarAssets:settle()
end

---Away, the station earns into its own account, and raiders come.
function PlayerStationTest:earning()
    local record, left = self:stationRecord(), self.leftStation
    if not self:check(record ~= nil, "away, the station is kept and at work") then return self:toScreens() end
    local trade, credits = record.trade, PlayerManager:credits()
    self:check(math.abs(record.credits - left.money) <= 500, "with its money (%d, had %d)", record.credits, left.money)
    self:check(trade.rate > 0, "it makes %.0f credits an hour", trade.rate * 3600)
    trade.threshold = NEVER
    if trade.raidedAt and MarketplaceSystem:now() - trade.raidedAt < RaidConfig.everyS then
        trade.threshold = 0
        pass(record, 1)
        self:check(trade.raids == 0, "raiders who came before the player left don't come again within the hour")
        trade.threshold = NEVER
    end
    trade.raidedAt = nil
    local before = trade.made
    pass(record, 3600)
    self:check(math.abs(trade.made - before - 3600 * trade.rate) <= 60 * trade.rate, "an hour brings it %.0f credits",
        trade.made - before)
    -- Loot that raiders come for, and no guards.
    trade.rate, trade.guards = math.max(trade.rate, 1), 0
    pass(record, 36000)
    local made, open = trade.made, trade.open
    trade.threshold = 0
    pass(record, 1)
    self:check(trade.raids == 1 and math.abs(made - trade.made - RaidConfig.share * open) <= 60 * trade.rate,
        "raiders take their share of it (%.0f of %.0f)", made - trade.made, open)
    trade.threshold = 0
    pass(record, 60)
    self:check(trade.raids == 1, "and don't come again within the hour")
    self:check(math.abs(PlayerManager:credits() - credits) <= 1, "none of it goes through the player's account")
    self:check(#PlayerStations.rows() == 1 and PlayerStations.rows()[1].rate ~= nil, "Finances tells what it earns there")
    trade.threshold = NEVER
    left.made, left.at, left.rate, left.credits = trade.made, MarketplaceSystem:now(), trade.rate, record.credits
    left.kept = trade.kept
    self:check(left.kept < 1 and left.kept >= 1 - RaidConfig.share - 1e-6, "it keeps %.0f %% of its goods", left.kept * 100)
    self.phase = "saving"
    self:check(self:saveGame(SLOT, { name = "PlayerStationTest" }), "the game starts saving, the station far away")
end

---Goes on from `FROM`: what the station held and made as the save has it.
function PlayerStationTest:resume()
    for system in pairs(FarAssets.bySystem) do
        self.home = system
        local record = self:stationRecord()
        if record then
            local trade = record.trade
            self.leftStation = { made = trade.made, at = MarketplaceSystem:now(), rate = trade.rate, kept = trade.kept,
                credits = record.credits, stores = trade.stores }
            Log.Info("PlayerStationTest: the station holds %d credits, made %d, keeps %.0f %% of goods worth %d",
                record.credits, trade.made, trade.kept * 100, trade.stores)
            return
        end
    end
    error("the save has no station far away")
end

---The most a station's money may be off what it should be: what it makes in the frames of a load.
local SLACK = 1000

---The game is loaded, with the player away from the station or beside it.
function PlayerStationTest:kept()
    local left = self.leftStation
    if self.galaxySystem == self.home then
        local station = ownStation()
        if self:check(station ~= nil, "loaded beside it, the station is there") then
            self:check(math.abs(moneyOf(station) - left.money) <= SLACK, "with its money (%d, had %d)", moneyOf(station),
                left.money)
        end
        if station then self:checkAdmirals(station) end
        return self:toScreens(station)
    end
    local record = self:stationRecord()
    if self:check(record ~= nil, "loaded, the station is kept") then
        self:check(math.abs(record.trade.made - left.made) <= SLACK, "with what it made (%d, was %d)", record.trade.made,
            left.made)
    end
    self:jump(self.home)
end

---The history has the station the player built, by its next tick.
function PlayerStationTest:checkHistory()
    local model, told = LiveHistory:model(), nil
    for _, event in ipairs(model.events) do
        if event.kind == "deed" and event.outcome == "built" and event.place == LiveHistory.system then
            told = require('Shared.History').Narrator.line(model, event)
        end
    end
    self:check(told ~= nil, "the history tells of it (%s)", tostring(told))
end

---What an admiral of a faction here makes of the player's station: a post while the player's faction is sworn to
---theirs, a target when it is at war with them.
---@param station Entity
function PlayerStationTest:checkAdmirals(station)
    local AdmiralSystem = require('Modules.Factions.Systems.AdmiralSystem')
    local entry = nil
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if not entry and #faction.stations > 0 and not FactionManager:isMarauders(faction.entity) then entry = faction end
    end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1e6)
    local own, why = require('Modules.Player.Managers.PlayerFaction'):charter(entry.stations[1], "Test Company")
    if not self:check(own ~= nil, "the player charters a faction (%s)", tostring(why)) then return end
    if own:get(Factions.Allegiance) then own:remove(Factions.Allegiance) end
    own:add(Factions.Allegiance(entry.entity.id, entry.entity:get(Factions.Faction):getName(), 0.7))
    local ships, order = {}, {}
    for i = 1, 2 do
        local ship = self:spawnFighter(entry.leader, off(EntityPosition.Get(entry.stations[1]), 20e3, 1000 * i),
            Enums.CombatTask.Patrol)
        ships[ship.id], order[i] = 1, ship.id
    end
    local command = { leader = entry.leader, order = order, admiral = { ships = ships }, seen = {} }
    ---@param places string "posts" or "targets"
    ---@param relation number
    ---@return AdmiralPlace|nil
    local function seenAs(places, relation)
        FactionManager:setRelation(entry.entity, own, relation)
        local s = AdmiralSystem:situation(command, entry.entity, entry, require('Shared.Helpers.SimClock'):now())
        for _, place in ipairs(s and s[places] or {}) do
            if place.id == station.id then return place end
        end
        return nil
    end
    local post = seenAs("posts", 0.6)
    self:check(post ~= nil and post.sworn == true and post.value < 1, "its liege's admiral watches over the station")
    self:check(seenAs("targets", 0.6) == nil, "and doesn't attack it")
    own:remove(Factions.Allegiance)
    self:check(seenAs("targets", -0.9) ~= nil and seenAs("posts", -0.9) == nil, "an enemy's makes it a target")
    seenAs("posts", 0.6)
end

---Back at the station, it has what it had and what it made, once, less what raiders took.
function PlayerStationTest:returned()
    local station, left = ownStation(), self.leftStation
    if not self:check(station ~= nil, "back, the station is there") then return self:toScreens() end
    local count = 0
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if PlayerStations.isOwn(entry.entity) then count = count + 1 end
    end
    self:check(count == 1, "once (%d)", count)
    local due = left.credits + left.made + left.rate * (MarketplaceSystem:now() - left.at)
    self:check(math.abs(moneyOf(station) - due) <= SLACK, "it has what it held and made (%d of %d)", moneyOf(station), due)
    self:check(self:stationRecord() == nil, "and nothing more is kept for it")
    self:check(gunsFire(station), "its guns are on")
    if left.stores then
        local worth, due = StationRaids.worthOf(station), left.stores * left.kept
        self:check(math.abs(worth - due) <= 500, "it has goods worth %d (%d of %d were to be left)", worth, due,
            left.stores)
    else
        local lost = math.floor(left.steel * (1 - left.kept) + 1e-6)
        self:check(steelOf(station) == left.steel - lost, "raiders took %d of its %d steel (%d left)", lost, left.steel,
            steelOf(station))
    end
    left.money, self.phase = moneyOf(station), "saving"
    self:check(self:saveGame(SLOT, { name = "PlayerStationTest" }), "the game starts saving, beside it")
end

---The pictures of the screens come last; with none asked for, the test is over.
---@param station Entity|nil None: no pictures either
function PlayerStationTest:toScreens(station)
    if not SHOTS or not station then return self:finish() end
    local at, r = EntityPosition.Get(station), station:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
    self.playerShip:get(Physics.RigidBody):getRigidBody():setPos(Position(at.x + r * 3, at.y + r * 0.5, at.z))
    self.phase, self.frames = "screens", 0
end

-- The pictures of the screens: each one's name and what shows it.
local SCREENS = {
    { "page", function() end },
    { "finances", function() DockedScreen.open("Finances") end },
    { "projects", function() DockedScreen.open("Projects") end },
}
local SCREEN_FRAMES = 150

---Docks the player at it and takes the pictures of its page and of the screens.
function PlayerStationTest:screens()
    if not PlayerDockingSystem:isDocked() then
        if PlayerDockingSystem.inReach == ownStation() and not self.asked then
            PlayerDockingSystem:dock()
            self.asked = true
        end
        self.waited = (self.waited or 0) + 1
        if self.waited > FOUND_FRAMES then
            Log.Warn("PlayerStationTest: no pictures of the screens: the ship did not dock")
            self:finish()
        end
        return
    end
    self.frames = self.frames + 1
    local step, frame = math.floor((self.frames - 1) / SCREEN_FRAMES) + 1, (self.frames - 1) % SCREEN_FRAMES
    if not SCREENS[step] then return self:finish() end
    if frame == 0 then SCREENS[step][2]() end
    if frame == SCREEN_FRAMES - 10 then self.shot = SCREENS[step][1] end
end

function PlayerStationTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.phase == "done" then return end
    if self.phase == "jumping" or self.phase == "saving" or self.phase == "loading" then
        return self:runPhase(self.phase)
    end
    if not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self.phase then return self:runPhase(self.phase) end
    self.warm = (self.warm or 0) + 1
    if self.warm <= WARM_FRAMES then return end
    self.phase = FROM and "loading" or "found"
    if FROM then self:check(self:requestLoad(FROM), "%s starts loading", FROM) end
end

return PlayerStationTest
