-- A station built by a living system (doc/script/construction.md): starts the Galaxy scenario with its
-- history and economy, has a faction found a power plant beside one of its stations, and lets the system
-- supply it: its haulers and independents take the haul contracts, the faction's drones build. Checks that
-- ships bring goods to the site and are paid for it, that it grows as they come, and, within BUILD_S
-- simulated seconds, that it is a working station that produces. Logs the site's progress as it goes and
-- ends with a failure exit code when a check fails.
--
-- Environment (all optional):
--   LTHEORY_BUILD_S      simulated seconds it may take (default 5400)
--   LTHEORY_BUILD_SHOTS  1: screenshots of the site at the start, half built and finished
--
-- Run: LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr.exe Economy/ConstructionSceneTest
local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local Construction      = require('Modules.Construction.Components')
local Economy           = require('Modules.Economy.Components')
local Physics           = require('Modules.Physics.Components')
local CoreComponents    = require('Modules.Core.Components')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local PlayerWarehouse   = require('Modules.Player.Managers.PlayerWarehouse')
local Items             = require('Shared.Registries.Items')
local Projects          = require('Modules.Projects.Components')
local ContractMissions  = require('Modules.Missions.Sources.ContractMissions')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local SimPacing         = require('States.App.Tests.Support.SimPacing')
local Game              = require('States.App.LTheoryRedux')

---@class ConstructionSceneTest: LimitTheoryRedux
local ConstructionSceneTest = Subclass("ConstructionSceneTest", Game)

local BUILD_S = tonumber(os.getenv('LTHEORY_BUILD_S')) or 5400
local SHOTS = os.getenv('LTHEORY_BUILD_SHOTS') == '1'
local KIND, TIME_SCALE, LOG_S = "PowerPlant", 16, 120

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
ConstructionSceneTest.autostartScenario = scenario
ConstructionSceneTest.autostartSeed = 7

function ConstructionSceneTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ConstructionSceneTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ConstructionSceneTest: FAILED: " .. what, ...)
    end
    return ok
end

function ConstructionSceneTest:finish()
    Log.Info("ConstructionSceneTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ConstructionSceneTest:onInit()
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
end

function ConstructionSceneTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

---A screenshot of the frame, if they are wanted.
function ConstructionSceneTest:shot()
    if SHOTS then self.doScreenshot = true end
end

---The player's goods in a warehouse at a building site move to another station when it is given up or
---destroyed.
---@param faction SpawnedFaction
function ConstructionSceneTest:warehouseAtSite(faction)
    local hold, iron = self.playerShip:get(Economy.Inventory), Items.RefinedMaterials.Iron.id
    for _, how in ipairs({ "given up", "destroyed" }) do
        local position = ConstructionSites.placeBeside(faction.stations[1], KIND)
        local site = position and ConstructionSites.found({ kind = KIND, position = position, owner = faction.leader })
        if not self:check(site ~= nil, "a site to be %s is founded", how) then return end
        InventoryManager:add(hold, iron, 1)
        self:check(PlayerWarehouse:store(site, iron, 1) == 1, "the player stores goods at it")
        local warehouse = PlayerWarehouse:at(site)
        if how == "given up" then
            ConstructionSites.abandon(site)
        else
            site:get(CoreComponents.Health):setCurrentHealth(0)
            SpawnerSystem:loseStations()
        end
        self:check(PlayerWarehouse:at(site) == nil and Registry:hasEntity(warehouse)
            and PlayerWarehouse:unitsOf(warehouse) == 1, "%s, the goods are at another station", how)
        -- Put away again, for the next site's check.
        PlayerWarehouse:close(warehouse)
    end
end

---A haul contract of the site's can be tracked from the board.
function ConstructionSceneTest:trackHaul()
    local market = ConstructionSites.marketOf(self.site)
    if not market then return end
    for project, data in Registry:view(Projects.Project) do
        local contract = data.contract
        if contract and contract.kind == "haul" and data:isOpen() and contract.station == market.id then
            self.hauled = true
            return self:check(ContractMissions.track(project, "haul") ~= nil, "a haul to the site can be tracked")
        end
    end
end

---The site, founded by the faction with the most stations that is no marauder, with the credits for it.
function ConstructionSceneTest:found()
    local best = nil
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if not FactionManager:isMarauders(faction.entity) and #faction.stations > 0
            and (not best or #faction.stations > #best.stations) then
            best = faction
        end
    end
    if not self:check(best ~= nil, "a faction with a station") then return self:finish() end
    AccountManager:deposit(AccountManager:accountOf(best.leader), 1e6, "test")
    self:warehouseAtSite(best)
    local position = ConstructionSites.placeBeside(best.stations[1], KIND)
    local site, why
    if position then site, why = ConstructionSites.found({ kind = KIND, position = position, owner = best.leader }) end
    if not self:check(site ~= nil, "a site is founded (%s)", tostring(why)) then return self:finish() end
    self.site, self.startedAt, self.logAt = site, MarketplaceSystem:now(), 0
    local at, back = EntityPosition.Get(site), ScaleConfig:toGameUnits(9000, "starSystem")
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    body:setPos(Position(at.x, at.y + back * 0.3, at.z + back))
    if SHOTS then
        -- Pictures of the site itself, without the player's ship and the HUD before it.
        local r = site:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
        self.player:setOrbitTarget(site, { distance = r * 2.2, minDistance = r, maxDistance = r * 10 })
        self.player:setMode(Enums.CameraMode.Orbit)
        self.player:setOrbitAngles(0.9, 0.35)
        self.hudHidden = true
    end
    -- Who sells to it, but itself.
    self.brought, self.sellers = 0, {}
    MarketplaceSystem:onSettle(function(buyer, seller, _, quantity)
        if buyer.id == site.id and not self.finishedAt then
            self.brought = self.brought + quantity
            self.sellers[seller.id] = true
        end
    end)
end

function ConstructionSceneTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if not self.site then
        self.warm = (self.warm or 0) + 1
        if self.warm > 120 then self:found() end
        return
    end
    local elapsed = MarketplaceSystem:now() - self.startedAt
    if not Registry:hasEntity(self.site) then
        self:check(false, "the site stands until it is built")
        return self:finish()
    end
    local building = self.site:get(Construction.ConstructionSite)
    if building then
        if not self.hauled then self:trackHaul() end
        local state = ConstructionSites.stateOf(self.site)
        local share = state.built / state.total
        if elapsed >= self.logAt then
            self.logAt = elapsed + LOG_S
            Log.Info("ConstructionSceneTest: %.0f s: %.0f %% there, %.0f %% built, %d units brought, %d drones",
                elapsed, 100 * state.delivered / state.total, 100 * share, self.brought, building.drones)
        end
        if elapsed > 20 and not self.shotStart then self.shotStart = true self:shot() end
        if share > 0.5 and not self.shotHalf then self.shotHalf = true self:shot() end
        if elapsed < BUILD_S then return end
        self:check(false, "it is built within %d s (%.0f %% there, %.0f %% built)", BUILD_S,
            100 * state.delivered / state.total, 100 * share)
        return self:finish()
    end
    if not self.finishedAt then
        self.finishedAt = MarketplaceSystem:now()
        local sellers = 0
        for _ in pairs(self.sellers) do sellers = sellers + 1 end
        self:check(self.brought > 0 and sellers > 0, "ships brought it goods (%d units, %d sellers)",
            self.brought, sellers)
        self:check(self.site:get(Economy.MarketMaker) ~= nil, "it is a station after %.0f s", elapsed)
        self:check(self.hauled, "it asked for hauls while it was built")
        return
    end
    -- A power plant's solar arrays need nothing: it makes energy cells at once.
    local cycles = 0
    for _, line in ipairs(self.site:get(Economy.Production):getLines()) do cycles = cycles + line.cycles end
    if cycles == 0 and MarketplaceSystem:now() - self.finishedAt < 300 then return end
    self:check(cycles > 0, "it produces (%d cycles)", cycles)
    self:shot()
    self:finish()
end

return ConstructionSceneTest
