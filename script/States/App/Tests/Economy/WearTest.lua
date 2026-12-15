-- Ship wear (doc/script/economy.md, Wear): starts the Galaxy scenario and, in its system, checks that:
-- - a hit to a ship's hull wears it by `hullShare` of the hit's share of its hull;
-- - a jump out of its drive wears it by `perJump`, and an ion storm where it jumps out or drops out
--   by up to `stormPerJump` more;
-- - a worn ship's drive charges slower and is capped lower, and its damage control patches its hull
--   only up to its condition;
-- - a docked worn ship is repaired with the station's steel, up to `stationCap` away from a shipyard
--   (fully at one), its owner paying the station, the steel used up, its hull mended with it;
-- - the ships wear as they fly the system (their jumps, for flown and virtual ships);
-- - the docked Ship overview's summary carries the player ship's condition.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Economy/WearTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local Docking = require('Modules.Docking.Components')
local Items = require('Shared.Registries.Items')
local Wear = require('Shared.Helpers.Wear')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local JumpEvents = require('Shared.Helpers.JumpEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local WearSystem = require('Modules.Constructs.Systems.WearSystem')
local TravelDriveSystem = require('Modules.Constructs.Systems.TravelDriveSystem')
local RepairSystem = require('Modules.Economy.Systems.RepairSystem')
local CombatTacticsSystem = require('Modules.Factions.Systems.CombatTacticsSystem')
local WeatherSystem = require('Modules.Weather.Systems.WeatherSystem')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PlayerShipInfo = require('Modules.Player.Managers.PlayerShipInfo')
local Game = require('States.App.LTheoryRedux')

---@class WearTest: LimitTheoryRedux
local WearTest = Subclass("WearTest", Game)

local SETTLE_FRAMES = 240
-- Frames to wait for the ships' own jumps to wear them, at most.
local FLY_FRAMES = 6000
-- Frames to wait for a ship to dock, at most.
local DOCK_FRAMES = 6000
local EPS = 1e-6

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 200
scenario.galaxySettings = { count = 60 }
scenario.economyDensity = 1
WearTest.autostartScenario = scenario
WearTest.autostartSeed = tonumber(os.getenv('LTHEORY_WEAR_SEED')) or 3

function WearTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("WearTest: FAILED: " .. what, ...)
    end
    return ok
end

function WearTest:finish()
    Log.Info("WearTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function WearTest:onInit()
    Game.onInit(self)
    self.frames = 0
end

---An AI ship of the spawner's with a drive and a hull, docked or in space as asked.
---@param docked boolean
---@return Entity|nil
local function shipThat(docked)
    for _, entry in ipairs(SpawnerSystem.agents or {}) do
        local ship = entry.entity
        if Registry:hasEntity(ship) and ship:get(Constructs.TravelDrive) and ship:get(CoreComponents.Health)
            and DockingSystem:isDocked(ship) == docked and (docked or DockingSystem:phaseOf(ship) == nil) then
            return ship
        end
    end
    return nil
end

---@param ship Entity
---@param condition number
local function setCondition(ship, condition)
    local c = ship:get(Constructs.Condition)
    if not c then
        c = Constructs.Condition()
        ship:add(c)
    end
    c:set(condition)
end

function WearTest:eventChecks()
    local cfg = Config.game.wear
    local ship = shipThat(false)
    if not self:check(ship ~= nil, "a ship in space to wear") then return end
    setCondition(ship, 1)
    -- A hit.
    local health = ship:get(CoreComponents.Health)
    local max = health:getMaxHealth()
    local hit = max * 0.2
    health:setCurrentHealth(health:getCurrentHealth() - hit)
    DamageEvents:report(ship.id, nil, hit)
    local afterHit = Wear.conditionOf(ship)
    self:check(math.abs(afterHit - (1 - cfg.hullShare * 0.2)) < EPS, "a hit wears the ship by hullShare of it (%.4f)",
        afterHit)
    -- A jump, away from storms and in one.
    local pos = EntityPosition.Get(ship)
    pos = Position(pos.x, pos.y, pos.z)
    local stormFree = WeatherSystem:severityAt(pos) == 0
    JumpEvents:report(JumpEvents.Depart, ship, pos, Vec3f(0, 0, 1), true)
    local afterJump = Wear.conditionOf(ship)
    self:check(not stormFree or math.abs(afterHit - afterJump - cfg.perJump) < EPS,
        "a jump out wears the ship by perJump (%.4f)", afterHit - afterJump)
    WeatherSystem:formStorm(pos.x, pos.y, pos.z, 1e7, 1, 600)
    -- A storm grows in; this one is at full strength at once.
    WeatherSystem.storms[#WeatherSystem.storms].storm.strength = 1
    local severity = WeatherSystem:severityAt(pos)
    JumpEvents:report(JumpEvents.Arrive, ship, pos, Vec3f(0, 0, 1), true)
    local storm = afterJump - Wear.conditionOf(ship)
    self:check(severity > 0 and storm > 0 and storm <= cfg.stormPerJump + EPS,
        "a storm where the drive drops out wears the ship (%.4f at severity %.2f)", storm, severity)

    -- The effects.
    setCondition(ship, 1)
    local soundMult, soundRate = TravelDriveSystem:targetMultOf(ship), Wear.chargeRate(ship)
    setCondition(ship, 0)
    local wornMult, wornRate = TravelDriveSystem:targetMultOf(ship), Wear.chargeRate(ship)
    self:check(math.abs(wornRate - (1 - cfg.chargeSlow)) < EPS and soundRate == 1,
        "a worn drive charges slower (%.2f of a sound one's rate)", wornRate)
    self:check(soundMult <= 1 + EPS or wornMult < soundMult, "a worn drive's cap is lower (%.1f, sound %.1f)",
        wornMult, soundMult)
    self:check(math.abs(Wear.speedFactor(ship) - (1 - cfg.speedLoss)) < EPS,
        "a worn ship keeps 1 - speedLoss of its drive")

    -- Damage control stops at the condition.
    setCondition(ship, 0.4)
    health:setCurrentHealth(max * 0.1)
    local now = MarketplaceSystem:now()
    CombatTacticsSystem:repair(ship, { brokeOff = true, hitAt = -math.huge, repairedAt = now - 1000 }, now)
    local patched = health:getCurrentHealth() / max
    self:check(math.abs(patched - 0.4) < 1e-3, "damage control patches a worn hull only up to its condition (%.2f)",
        patched)
    setCondition(ship, 1)
    health:setCurrentHealth(max)
end

---Wears a docked ship and stocks its station with steel, for `repairChecks` to see it mended; false
---while no ship is docked.
---@return boolean
function WearTest:startRepair()
    local ship = shipThat(true)
    if not ship then return false end
    local station = Entity(ship:get(Docking.Docking):getStation())
    local steel = Items.RefinedMaterials.Steel.id
    local stock = station:get(Economy.Inventory)
    InventoryManager:add(stock, steel, 100)
    AccountManager:deposit(AccountManager:accountOf(ship), 1000000, "sales")
    setCondition(ship, 0.2)
    local health = ship:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth() * 0.2)
    self.repair = {
        ship = ship, station = station, cap = RepairSystem:capAt(station),
        steel = InventoryManager:count(stock, steel), mended = RepairSystem.mended,
        balance = AccountManager:balanceOf(ship), stationBalance = AccountManager:balanceOf(station),
    }
    return true
end

function WearTest:repairChecks()
    local r = self.repair
    if not r then return end
    local cfg = Config.game.wear
    local steel = Items.RefinedMaterials.Steel.id
    local condition = Wear.conditionOf(r.ship)
    local used = r.steel - InventoryManager:count(r.station:get(Economy.Inventory), steel)
    local yard = SpawnerSystem:shipyardEntryOf(r.station) ~= nil
    self:check(r.cap == (yard and 1 or cfg.stationCap), "a station mends up to its cap (%.2f, a shipyard: %s)", r.cap,
        tostring(yard))
    -- What the repair mended (the ship may have flown on and worn a little since).
    local mended = RepairSystem.mended - r.mended
    self:check(math.abs(mended - (r.cap - 0.2)) < 1e-3 and condition <= r.cap + EPS,
        "a docked worn ship is repaired up to its station's cap (mended %.3f, now %.3f)", mended, condition)
    self:check(used == math.ceil((r.cap - 0.2) * cfg.steelPerRepair), "the repair used the station's steel (%d)", used)
    self:check(AccountManager:balanceOf(r.ship) < r.balance and AccountManager:balanceOf(r.station) > r.stationBalance,
        "the ship's owner paid the station")
    local health = r.ship:get(CoreComponents.Health)
    self:check(health:getCurrentHealth() >= health:getMaxHealth() * (0.2 + mended) - 1e-3 or health:isDestroyed(),
        "the repair mended the hull")
    self:check(RepairSystem.mended > 0, "the repair system counts what it mended (%.2f)", RepairSystem.mended)
    -- Anywhere else than a shipyard, a shipyard mends fully.
    for _, entry in ipairs(SpawnerSystem.stations or {}) do
        if entry.kind == "Shipyard" and Registry:hasEntity(entry.entity) then
            self:check(RepairSystem:capAt(entry.entity) == 1, "a shipyard mends fully")
            break
        end
    end
end

function WearTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = self.frames + 1
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self.jumpsAtStart = WearSystem.worn.jumps
        self:eventChecks()
        self.phase, self.frames = "dock", 0
    elseif self.phase == "dock" then
        -- Wait for a ship to dock.
        if self.frames % 30 == 0 and self:startRepair() then
            self.phase, self.frames = "repair", 0
        elseif self.frames > DOCK_FRAMES then
            self:check(false, "a docked ship to repair")
            self.phase, self.frames = "repair", 0
        end
    elseif self.phase == "repair" then
        -- RepairSystem runs every 2 s.
        if self.frames < 300 then return end
        self:repairChecks()
        local summary = PlayerShipInfo:summary()
        self:check(summary ~= nil and summary.condition == Wear.conditionOf(self.playerShip),
            "the Ship overview's summary carries the player ship's condition")
        self.phase, self.frames = "flying", 0
    elseif self.phase == "flying" then
        local worn = WearSystem.worn.jumps - self.jumpsAtStart
        if worn > 0 or self.frames >= FLY_FRAMES then
            self:check(worn > 0, "the ships wear as they jump about the system (%.3f)", worn)
            Log.Info("WearTest: worn since the start: hits %.3f, jumps %.3f, storms %.3f; mended %.3f with %d steel",
                WearSystem.worn.hits, WearSystem.worn.jumps, WearSystem.worn.storms, RepairSystem.mended,
                RepairSystem.steel)
            self.phase = "done"
            self:finish()
        end
    end
end

return WearTest
