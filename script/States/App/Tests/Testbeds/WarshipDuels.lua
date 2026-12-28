-- Warships of one style in duels, each against the next larger class, all at once and far apart in the Battle testbed's
-- scene; and two fights of a class at its own job: a corvette against a pair of fighters, whose price and upkeep it
-- has, and a destroyer against five. Every ship is ordered on its foe and its captain fights as in the game. Checks
-- that both sides of each fight hit, that the larger ship of a duel has the larger share of its hull, armor and shield
-- left when one is lost or the time is up, and that point defence aims only at what it can bring down in reasonable
-- time. Logs what each side has left and how much of its reactor each class used, each failed check, and ends with a
-- failure exit code.
--
--   LTHEORY_DUELS_SECONDS   simulated seconds the fights have at most (default 240)
--   LTHEORY_DUELS_ONLY      the class whose fight as the larger side is flown alone (default: every fight)
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./bin/ltr Testbeds/WarshipDuels
-- Design: doc/script/ship-bodies.md

local Registry            = require("Core.ECS.Registry")
local BattleTestbed       = require("States.App.Tests.Testbeds.Battle")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local Factions            = require("Modules.Factions.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local DamageEvents        = require("Shared.Helpers.DamageEvents")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local CombatPower         = require("Shared.Combat.CombatPower")
local GunBearing          = require("Shared.Combat.GunBearing")
local DormantShips        = require("Modules.Presence").DormantShips

---@class WarshipDuels: BattleTestbed
local WarshipDuels = Subclass("WarshipDuels", BattleTestbed)

local SEED = 20261227
local LIMIT_S = tonumber(os.getenv("LTHEORY_DUELS_SECONDS")) or 240
-- (The scene's step is capped, `BattleTestbed:onSim`: more than this and a slow machine falls behind.)
local TIME_SCALE = 2
local LOG_EVERY_S = 30
-- Metres between two fights, past any ship's guard range, and between the sides of one at its start.
local APART_M, START_M = 200000, 6000
-- A fight: `more` is the side that has to come out ahead (none: only told), the other's ships come first.
local FIGHTS = {
    { { "Fighter", 1 }, { "Corvette", 1 }, more = 2 },
    { { "Corvette", 1 }, { "Frigate", 1 }, more = 2 },
    { { "Frigate", 1 }, { "Destroyer", 1 }, more = 2 },
    { { "Destroyer", 1 }, { "Cruiser", 1 }, more = 2 },
    { { "Cruiser", 1 }, { "Battleship", 1 }, more = 2 },
    { { "Fighter", 2 }, { "Corvette", 1 } },
    { { "Fighter", 5 }, { "Destroyer", 1 } },
}

local ONLY = os.getenv("LTHEORY_DUELS_ONLY")
if ONLY then
    local picked = {}
    for _, fight in ipairs(FIGHTS) do
        if fight.more == 2 and fight[2][1] == ONLY then picked[#picked + 1] = fight end
    end
    assert(#picked > 0, "LTHEORY_DUELS_ONLY: no fight with " .. ONLY)
    FIGHTS = picked
end

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

---A ship's hull, armor and shield together, now and at most; 0 now for one that is lost.
local function strengthOf(ship)
    if not Registry:hasEntity(ship) then return 0 end
    local health, defense = ship:get(CoreComponents.Health), ship:get(ConstructComponents.Defense)
    if health:isDestroyed() then return 0 end
    local left, most = health:getCurrentHealth(), health:getMaxHealth()
    if not defense then return left, most end
    return left + defense:getArmor() + defense:getCurrentShield(),
        most + defense:getMaxArmor() + defense:getMaxShield()
end

function WarshipDuels:check(ok, fmt, ...)
    local what = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("WarshipDuels: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("WarshipDuels: FAILED: %s", what)
    end
end

function WarshipDuels:onInit()
    self.passed, self.failed, self.aims = 0, 0, { small = 0, large = 0, hopeless = 0 }
    self:createScene()
    local leaders, teams = {}, {}
    -- Both of one style: each style has weapons of its own, and here only the classes differ.
    for i = 1, 2 do
        teams[i], leaders[i] = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild, seed = SEED + i,
            credits = 0 })
    end
    FactionManager:setBaseline(teams[1], teams[2], -1)
    FactionManager:setRelation(teams[1], teams[2], -1)

    self.fights, self.sideOf = {}, {}
    for i, spec in ipairs(FIGHTS) do
        local z = metres(APART_M) * (i - (#FIGHTS + 1) / 2)
        local fight = { more = spec.more, sides = {} }
        for s = 1, 2 do
            local kind, count = spec[s][1], spec[s][2]
            local side = { name = count .. " " .. kind, ships = {}, kinds = {}, most = 0 }
            for n = 1, count do
                local at = Position(metres(START_M) * (s - 1.5), metres(200) * (n - (count + 1) / 2), z)
                local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = leaders[s], position = at,
                    economy = false, lead = false })
                ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { Position(0, 0, z) }))
                side.ships[n], side.kinds[ship.id], self.sideOf[ship.id] = ship, kind, side
                local _, most = strengthOf(ship)
                side.most = side.most + most
            end
            fight.sides[s] = side
        end
        self:order(fight)
        self.fights[i] = fight
    end

    -- What the Battle testbed's own fleets would be: none.
    self.sides, self.twinSides = {}, {}
    self.hits, self.damage = 0, 0
    self.unsubscribeDamage = DamageEvents:subscribe(function(ship, attacker, amount)
        self.hits, self.damage = self.hits + 1, self.damage + amount
        local victim = self.sideOf[ship.id]
        if victim and attacker then victim.taken = (victim.taken or 0) + amount end
    end)
    self.simTime, self.logClock, self.frames, self.toldAt = 0, 0, 0, 0
    self.realClock, self.lastLogReal = TimeStamp.Now(), 0
    self:createCamera()
    self.followed = self.fights[math.min(5, #self.fights)].sides[2].ships[1]
    self.camera:setTarget(self.followed)
    EventBus:setTimeScale(TIME_SCALE)
end

---Each ship of a fight ordered on one of the other side's that lives.
function WarshipDuels:order(fight)
    for s, side in ipairs(fight.sides) do
        local foe
        for _, ship in ipairs(fight.sides[3 - s].ships) do
            if not foe and strengthOf(ship) > 0 then foe = ship end
        end
        for _, ship in ipairs(side.ships) do
            local agent = Registry:hasEntity(ship) and ship:get(Factions.CombatAgent)
            if agent then agent.forcedTarget = foe and foe.id end
        end
    end
end

---What share of its strength a side has left.
local function leftOf(side)
    local left = 0
    for _, ship in ipairs(side.ships) do left = left + (strengthOf(ship)) end
    return left / side.most
end

local function told(fight)
    local a, b = fight.sides[1], fight.sides[2]
    return string.format("%s %.0f%% left, %s %.0f%%", a.name, 100 * leftOf(a), b.name, 100 * leftOf(b))
end

---Ends a fight: what came of it.
function WarshipDuels:settle(fight)
    fight.over = true
    local a, b = fight.sides[1], fight.sides[2]
    local what = string.format("%s after %.0f s", told(fight), self.simTime)
    self:check((a.taken or 0) > 0 and (b.taken or 0) > 0, "both sides hit: %s", what)
    if fight.more then
        self:check(leftOf(fight.sides[fight.more]) > leftOf(fight.sides[3 - fight.more]), "the %s is ahead: %s",
            fight.sides[fight.more].name, what)
    end
end

---Logs how each ship of a fight brings its guns to bear: what its hull lets through ahead and abeam, damage a
---second when every shot hits (`GunBearing`).
function WarshipDuels:tellGuns()
    for _, fight in ipairs(self.fights) do
        for _, side in ipairs(fight.sides) do
            local battery = DormantShips:batteryOf(side.ships[1])
            if battery then
                Log.Info("WarshipDuels: %s: guns that take on a ship of any size bear with %.0f a second ahead, "
                    .. "%.0f to starboard, %.0f to port", side.name, GunBearing.rateToward(battery, 0, 1),
                    GunBearing.rateToward(battery, 1, 0), GunBearing.rateToward(battery, -1, 0))
            end
        end
    end
end

---Counts what the light guns (`LightGuns`: point defence) aim at: small and medium ships, large ones they can bring
---down in time, and any they can't (by more than what recharges between two choices).
function WarshipDuels:watchLightGuns()
    local aims = self.aims
    for _, battery in ipairs(SpawnerSystem.hooks.weaponCombat.batteries) do
        for mountId, group in pairs(battery.lightGuns) do
            local body = battery.mountTargetByMount and battery.mountTargetByMount[mountId]
            local record = body and battery.mountTargetEntities[body]
            local ship = record and record.entity
            local defense = ship and Registry:hasEntity(ship) and ship:get(ConstructComponents.Defense)
            if defense then
                local hull = ship:get(CoreComponents.Health):getCurrentHealth() + defense:getArmor()
                local shield = defense:getCurrentShield()
                local what = CombatPower.LARGE[record.sizeClass] and "large" or "small"
                if not CombatPower.canKill(group.gun, record.sizeClass, hull * 0.9, shield * 0.9) then
                    what = "hopeless"
                end
                aims[what] = aims[what] + 1
            end
        end
    end
end

---@param data EventData
function WarshipDuels:onPostSim(data)
    BattleTestbed.onPostSim(self, data)
    if self.done then return end
    if not self.toldGuns then
        self.toldGuns = true
        self:tellGuns()
    end
    self:watchLightGuns()
    local open = 0
    for _, fight in ipairs(self.fights) do
        if not fight.over then
            self:order(fight)
            for _, side in ipairs(fight.sides) do self:countPower(side) end
            if leftOf(fight.sides[1]) == 0 or leftOf(fight.sides[2]) == 0 or self.simTime >= LIMIT_S then
                self:settle(fight)
            else
                open = open + 1
            end
        end
    end
    if self.simTime - self.toldAt >= LOG_EVERY_S then
        self.toldAt = self.simTime
        for _, fight in ipairs(self.fights) do
            if not fight.over then
                Log.Info("WarshipDuels: %.0f s: %s, %.0f and %.0f damage a second taken", self.simTime, told(fight),
                    (fight.sides[1].taken or 0) / self.simTime, (fight.sides[2].taken or 0) / self.simTime)
            end
        end
    end
    if open == 0 then
        self.done = true
        local aims = self.aims
        self:check((ONLY or aims.small > 0) and aims.hopeless == 0, "point defence aims at what it can bring down: "
            .. "%d looks at small and medium ships, %d at large ones nearly lost, %d at ones it can't", aims.small,
            aims.large, aims.hopeless)
        Log.Info("WarshipDuels: %s", self:powerLine())
        Log.Info("WarshipDuels: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return WarshipDuels
