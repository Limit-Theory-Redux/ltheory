-- Direct orders to fight and dock (doc/script/player.md, "The fleet"): starts the game into the default
-- scenario with its economy, puts the player's ship by the shipyard, buys three fighters and a hauler,
-- and spawns two marauders near them: the player's target, made tough, and a decoy nearer the
-- fighters. Orders all four to attack the target, and checks that the hauler says it can't, that the
-- fighters engage the target and never the decoy, and that they go back to their standing orders when
-- it dies. Then orders the fighters to guard the shipyard (they patrol round it) and all four to dock
-- there (each docks, at the yard or the nearest station with a port free). Logs each failed check and
-- ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetAttackTest

local Scenarios         = require('Config.Scenarios')
local Registry          = require('Core.ECS.Registry')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents    = require('Modules.Core.Components')
local Economy           = require('Modules.Economy.Components')
local Factions          = require('Modules.Factions.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local DockingSystem     = require('Modules.Docking.Systems.DockingSystem')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local PlayerAim         = require('Modules.Player.Managers.PlayerAim')
local Game              = require('States.App.LTheoryRedux')

---@class FleetAttackTest: LimitTheoryRedux
local FleetAttackTest = Subclass("FleetAttackTest", Game)

-- Simulated seconds a step may take before it counts as failed.
local STEP_S = 600
-- Simulated seconds the fighters fight the target before it dies; seconds they have to resume after.
local FIGHT_S, RESUME_S = 30, 10
-- Simulated seconds the guards have to reach their patrol, and how far out it may lie (station radii).
local GUARD_S, GUARD_RADII = 90, 12

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FleetAttackTest.autostartScenario = scenario
FleetAttackTest.autostartSeed = 1

function FleetAttackTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetAttackTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetAttackTest: FAILED: " .. what, ...)
    end
    return ok
end

function FleetAttackTest:finish()
    Log.Info("FleetAttackTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function FleetAttackTest:go(step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function FleetAttackTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

function FleetAttackTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind == "Shipyard" then self.yard = station.entity end
        end
        if not self.yard then return end
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
        local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        local Items = require("Shared.Registries.Items")
        local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
        self.fighters = {}
        for i, kind in ipairs({ "Fighter", "Fighter", "Fighter", "Hauler" }) do
            InventoryManager:add(self.yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
            local ship = PlayerFleet:buy(self.yard, kind)
            if kind == "Hauler" then self.hauler = ship else self.fighters[#self.fighters + 1] = ship end
        end
        if not self:check(#self.fighters == 3 and self.hauler ~= nil, "three fighters and a hauler are bought") then
            return self:finish()
        end
        self:go("crewed")
    elseif step == "crewed" then
        for _, ship in ipairs(self.fighters) do if not agentOf(ship) then return end end
        if not agentOf(self.hauler) then return end
        -- The player's ships are made tough too: the test is about whom they fight, not who wins.
        for _, ship in ipairs({ self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }) do
            local tough = ship:get(CoreComponents.Health)
            tough:setMaxHealth(1e7)
            tough:setCurrentHealth(1e7)
        end
        -- Two marauders 3 km off: the target, tough, and a decoy a little nearer the fighters.
        local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
        local at = EntityPosition.Get(self.fighters[1])
        self.target = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
            position = Position(at.x + units(3000), at.y, at.z) })
        self.decoy = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
            position = Position(at.x + units(2000), at.y + units(300), at.z) })
        local health = self.target:get(CoreComponents.Health)
        health:setMaxHealth(1e7)
        health:setCurrentHealth(1e7)
        self:check(FactionManager:isHostile(FactionManager:factionOf(self.fighters[1]), FactionManager:factionOf(self.target)),
            "the marauders are hostile to the player's ships")
        self:go("target")
    elseif step == "target" then
        if self:elapsed() < 1 then return end
        PlayerAim:pick(self.target)
        self:check(PlayerAim:getPicked() == self.target, "the player targets the marauder")
        local all = { self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }
        local result = PlayerFleet:command(all, "attack")
        self:check(#result.ordered == 3, "the three fighters take the order to attack (%d)", #result.ordered)
        self:check(#result.cant == 1 and result.cant[1].ship == self.hauler and result.cant[1].why == "unarmed",
            "the hauler says it can't: %s", result.cant[1] and result.cant[1].why or "nothing")
        self.engaged, self.strayed = {}, nil
        self:go("fight")
    elseif step == "fight" then
        for _, ship in ipairs(self.fighters) do
            local combat = ship:get(Factions.CombatAgent)
            local target = combat and combat.target
            if target == self.target.id then self.engaged[ship.id] = true end
            if target and target ~= self.target.id then self.strayed = tostring(ship) end
        end
        if self:elapsed() < FIGHT_S then return end
        local engaged = 0
        for _ in pairs(self.engaged) do engaged = engaged + 1 end
        self:check(engaged == 3, "the three fighters engage the target (%d)", engaged)
        self:check(self.strayed == nil, "and none engages another ship (%s)", tostring(self.strayed))
        -- The target dies; the decoy goes.
        self.target:get(CoreComponents.Health):setCurrentHealth(0)
        if Registry:hasEntity(self.decoy) then Registry:destroyEntity(self.decoy, Enums.Registry.EntityDestroyMode.DestroyChildren) end
        self:go("resume")
    elseif step == "resume" then
        local ordered = 0
        for _, ship in ipairs(self.fighters) do
            local agent = agentOf(ship)
            if not agent then
                self:check(false, "%s is still there", tostring(ship))
                return self:finish()
            end
            if agent.command then ordered = ordered + 1 end
        end
        if ordered > 0 then
            if self:elapsed() > RESUME_S then
                self:check(false, "with the target dead they resume within %d s (%d still ordered)", RESUME_S, ordered)
                return self:finish()
            end
            return
        end
        self:check(true, "with the target dead they go back to their standing orders (%.1f s)", self:elapsed())
        local result = PlayerFleet:command(self.fighters, "guard", self.yard)
        self:check(#result.ordered == 3, "the fighters take the order to guard the shipyard (%d)", #result.ordered)
        self:go("guard")
    elseif step == "guard" then
        local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local reach = body:getBoundingRadius() * GUARD_RADII
        local near = 0
        for _, ship in ipairs(self.fighters) do
            local combat = ship:get(Factions.CombatAgent)
            if combat and combat.task == Enums.CombatTask.Patrol and EntityPosition.Get(ship):distance(body:getPos()) <= reach then
                near = near + 1
            end
        end
        if near == 3 then
            self:check(true, "the guards patrol round the shipyard (%.0f s)", self:elapsed())
            local all = { self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }
            local result = PlayerFleet:command(all, "dock", self.yard)
            self:check(#result.ordered == 4, "all four take the order to dock (%d)", #result.ordered)
            self:go("dock")
        elseif self:elapsed() > GUARD_S then
            self:check(false, "the guards patrol round the shipyard within %d s (%d of 3)", GUARD_S, near)
            return self:finish()
        end
    elseif step == "dock" then
        local docked, where = 0, {}
        for _, ship in ipairs({ self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }) do
            if DockingSystem:isDocked(ship) then
                docked = docked + 1
                where[#where + 1] = agentOf(ship).activity
            end
        end
        if docked < 4 then return end
        self:check(true, "all four dock (%.0f s): %s", self:elapsed(), table.concat(where, "; "))
        self.dockedAt = MarketplaceSystem:now()
        self:go("stay")
    elseif step == "stay" then
        if self:elapsed() < 20 then return end
        local docked = 0
        for _, ship in ipairs({ self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }) do
            if DockingSystem:isDocked(ship) and agentOf(ship).command == "dock" then docked = docked + 1 end
        end
        self:check(docked == 4, "docked, they stay until resumed (%d of 4)", docked)
        local result = PlayerFleet:command({ self.fighters[1], self.fighters[2], self.fighters[3], self.hauler }, "resume")
        self:check(#result.ordered == 4, "and resume (%d)", #result.ordered)
        return self:finish()
    end
end

return FleetAttackTest
