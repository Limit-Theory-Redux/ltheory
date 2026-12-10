-- War front testbed: starts a Galaxy game (its history included), jumps system by system to the nearest
-- one on a war front (a faction holding stations there at war with a neighbour's owner), and checks the
-- front is fought live (`WarFrontSystem`): the front is found, the defenders go on a war footing and
-- open a battle group, the enemy's first strike wing comes through the gate hostile to them, and it
-- fights there (damage taken or dealt by its ships). Saves screenshots of the wing's arrival and of
-- the fight to LTHEORY_WAR_SHOTS (default: the working folder). Logs each failed check and ends with a
-- failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/WarFront
--
-- Design: doc/script/factions.md

local Scenarios      = require('Config.Scenarios')
local Registry       = require('Core.ECS.Registry')
local Factions       = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
local SpawnerSystem  = require('Modules.Spawning.Systems.SpawnerSystem')
local WarFrontSystem = require('Modules.Factions.Systems.WarFrontSystem')
local DamageEvents   = require('Shared.Helpers.DamageEvents')
local DevTools       = require('Shared.Tools.DevTools')
local Game           = require('States.App.LTheoryRedux')

---@class WarFrontTestbed: LimitTheoryRedux
local WarFrontTest = Subclass("WarFrontTestbed", Game)

local SHOTS = os.getenv('LTHEORY_WAR_SHOTS') or '.'
local TIME_SCALE = 4
-- Systems the test may jump through to reach a front.
local MAX_HOPS = 8
-- Simulated seconds the first wave has to come, and then to fight.
local WAVE_LIMIT_S = 200
local FIGHT_LIMIT_S = 900

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
WarFrontTest.autostartScenario = scenario
WarFrontTest.autostartNewGame = true
WarFrontTest.autostartSeed = tonumber(os.getenv('LTHEORY_WAR_SEED') or '') or 7

function WarFrontTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("WarFront: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("WarFront: %s failed", what)
    end
end

function WarFrontTest:finishTest()
    Log.Info("WarFront: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Whether a system is on a front, by the history alone: a holder there at war with a neighbour's owner.
local function onFront(model, id)
    local here = model.systems[id]
    for _, toward in ipairs(here and here.links or {}) do
        local enemy = model.systems[toward] and model.systems[toward].owner
        for _, holding in ipairs(here.holdings or {}) do
            if enemy and holding.faction ~= enemy and model:atWar(enemy, holding.faction) then return true end
        end
    end
    return false
end

---The path of linked systems from `from` to the nearest system on a front (breadth first), or nil.
local function pathToFront(model, galaxy, from)
    local previous, queue, seen = {}, { from }, { [from] = true }
    local head = 1
    while head <= #queue do
        local id = queue[head]
        head = head + 1
        if onFront(model, id) then
            local path = {}
            while id ~= from do
                table.insert(path, 1, id)
                id = previous[id]
            end
            return path
        end
        for _, n in ipairs(galaxy.systems[id].links or {}) do
            if not seen[n] then
                seen[n], previous[n] = true, id
                queue[#queue + 1] = n
            end
        end
    end
    return nil
end

local function busy(self)
    return self.historyTimelapse or (self.loadJob and not self.loadJob.done) or not self.playerShip
end

function WarFrontTest:onInput(data)
    Game.onInput(self, data)
    if busy(self) then return end
    local dt = data:deltaTime()
    self.clock = (self.clock or 0) + dt

    if not self.path then
        local model = require("Modules.History").Genesis.last.model
        self.path = pathToFront(model, self.galaxy, self.galaxySystem) or false
        self:check(self.path and #self.path <= MAX_HOPS, "a system on a war front is within reach")
        if not self.path or #self.path > MAX_HOPS then return self:finishTest() end
        Log.Info("WarFront: %d jumps to the front", #self.path)
        self.hop = 0
    end
    if self.hop < #self.path then
        self.hop = self.hop + 1
        local ok, why = self:switchSystem(self.path[self.hop])
        if not ok then
            self:check(false, "jump " .. self.hop .. " (" .. tostring(why) .. ")")
            return self:finishTest()
        end
        return
    end

    if not self.front then
        local fronts = WarFrontSystem:getFronts()
        self:check(#fronts > 0, "the system's war front is found")
        if #fronts == 0 then return self:finishTest() end
        self.front = fronts[1]
        local d = self.front.defenders[1]
        self:check(d.warFooting == true, "the defender is on a war footing")
        self:check(FactionManager:isHostile(self.front.enemyEntry.entity, d.entity), "the enemy and the defender are hostile")
        -- Waves come sooner in the test; the player waits by the gate to see the first one.
        self.front.nextWaveAt = WarFrontSystem.time + 20
        DevTools:teleportToGate(self.front.gate)
        EventBus:setTimeScale(TIME_SCALE)
        self.waitStart = self.clock
        self.hurt = 0
        DamageEvents:subscribe(function(victim, attacker)
            local enemy = self.front and self.front.enemyEntry.entity
            local function enemies(e)
                return e ~= nil and Registry:hasEntity(e) and FactionManager:factionOf(e) == enemy
            end
            if enemies(victim) or enemies(attacker) then self.hurt = self.hurt + 1 end
        end)
        return
    end

    if not self.wave then
        if self.front.waves > 0 then
            self.wave = {}
            for _, ship in ipairs(SpawnerSystem.agents) do
                local combat = Registry:hasEntity(ship.entity) and ship.entity:get(Factions.CombatAgent)
                if combat and combat.wingKey and combat.wingKey:find("^war:") then self.wave[#self.wave + 1] = ship.entity end
            end
            self:check(#self.wave >= 3, "the first strike wing came through the gate (" .. #self.wave .. " ships)")
            EventBus:setTimeScale(1)
            self.shotAt = self.clock + 3
            self.waitStart = self.clock
        elseif self.clock - self.waitStart > WAVE_LIMIT_S then
            self:check(false, "a strike wing came within " .. WAVE_LIMIT_S .. " s")
            return self:finishTest()
        end
        return
    end

    if self.shotAt and self.clock >= self.shotAt then
        self.shotAt = nil
        self.pendingShot = SHOTS .. "/war-arrival.png"
        EventBus:setTimeScale(TIME_SCALE)
        return
    end

    if not self.fought then
        local d = self.front.defenders[1]
        local group = #ProjectManager:openOf(d.leader.id, "BattleGroup") > 0
        if group and not self.groupSeen then
            self.groupSeen = true
            self:check(true, "the defender opened a battle group on its war footing")
        end
        if self.hurt > 0 then
            self.fought = true
            self:check(true, "the strike wing fights (" .. self.hurt .. " hits)")
            local target = self.wave[1]
            for _, ship in ipairs(self.wave) do
                if Registry:hasEntity(ship) then target = ship break end
            end
            if Registry:hasEntity(target) then DevTools:teleportTo(target) end
            EventBus:setTimeScale(1)
            self.endAt = self.clock + 4
        elseif self.clock - self.waitStart > FIGHT_LIMIT_S then
            self:check(false, "the strike wing fought within " .. FIGHT_LIMIT_S .. " s")
            if not self.groupSeen then self:check(false, "the defender opened a battle group") end
            return self:finishTest()
        end
        return
    end

    if self.endAt and self.clock >= self.endAt then
        self.endAt = nil
        if not self.groupSeen then self:check(false, "the defender opened a battle group") end
        self.pendingShot = SHOTS .. "/war-fight.png"
        self.quitNext = true
    end
end

function WarFrontTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("WarFront: saved %s", self.pendingShot)
        self.pendingShot = nil
        if self.quitNext then self:finishTest() end
    end
end

return WarFrontTest
