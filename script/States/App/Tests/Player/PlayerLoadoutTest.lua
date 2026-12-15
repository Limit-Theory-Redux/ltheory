-- The player's ship's modules, weapons and mining laser in a running game: starts the Galaxy scenario
-- and checks the player's ship and another ship are built with their default loadouts (`Loadouts`), and
-- the player's ship is armed (`PlayerArmament`); with another ship moved in front of it, holding
-- the trigger fires at it. Then, pointed at a rock with ore (`PlayerMining`), the mine key turns the
-- mining laser on, which puts ore in the hold, and the mine key again turns it off.
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerMining = require('Modules.Player.Managers.PlayerMining')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Fitting = require('Modules.Fitting')
local Game = require('States.App.LTheoryRedux')

---@class PlayerLoadoutTest: LimitTheoryRedux
local PlayerLoadoutTest = Subclass("PlayerLoadoutTest", Game)

local SETTLE_FRAMES = 120
-- Where the target ship is put: this far in front of the player's ship (metres).
local TARGET_AHEAD_M = 800
-- Seconds the trigger is held, and the mining run is given to take ore.
local FIRE_S = 4
local MINE_S = 40

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
PlayerLoadoutTest.autostartScenario = scenario
PlayerLoadoutTest.autostartSeed = 7

function PlayerLoadoutTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PlayerLoadoutTest: FAILED: " .. what, ...)
    end
    return ok
end

function PlayerLoadoutTest:finish()
    Log.Info("PlayerLoadoutTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PlayerLoadoutTest:body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---A point `metres` ahead of the player's ship's nose.
function PlayerLoadoutTest:ahead(metres)
    local rb = self:body(self.playerShip)
    local p, f = rb:getPos(), rb:getRot():getForward()
    local d = ScaleConfig:toGameUnits(metres, "starSystem")
    return Position(p.x + f.x * d, p.y + f.y * d, p.z + f.z * d)
end

---The ship other than the player's nearest it.
function PlayerLoadoutTest:otherShip()
    local p = self:body(self.playerShip):getPos()
    local best, bestD
    for ship in Registry:view(ConstructComponents.ShipData) do
        local rb = ship.id ~= self.playerShip.id and ship:get(PhysicsComponents.RigidBody)
        rb = rb and rb:getRigidBody()
        if rb and ship:get(ConstructComponents.Targetable) then
            local d = p:distance(rb:getPos())
            if not bestD or d < bestD then best, bestD = ship, d end
        end
    end
    return best
end

---Checks `ship` carries the loadout `name`: a reactor in its reactor slot, and each of the loadout's
---internal modules in one of its internal slots.
function PlayerLoadoutTest:checkModules(ship, name, who)
    local slots = ship:get(Fitting.Components.Slots)
    if not self:check(slots ~= nil, "%s has its slots", who) then return end
    local reactor = slots:getModule("internal.1")
    self:check(reactor ~= nil and reactor.type == "reactor", "%s has a reactor", who)
    local fitted = {}
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and slot.type == "internal" then fitted[module.blueprint] = (fitted[module.blueprint] or 0) + 1 end
    end
    for _, id in ipairs(Fitting.Loadouts.get()[name].internal) do
        self:check((fitted[id] or 0) > 0, "%s carries its %s", who, id)
        fitted[id] = (fitted[id] or 0) - 1
    end
end

---The spawner's record (its entity and kind) of the first ship it spawned that is still in the game.
function PlayerLoadoutTest:someAgent()
    for _, agent in ipairs(require('Modules.Spawning.Systems.SpawnerSystem').agents or {}) do
        if Registry:hasEntity(agent.entity) then return agent end
    end
    return nil
end

---The rock with ore nearest the player's ship.
function PlayerLoadoutTest:oreRock()
    local p = self:body(self.playerShip):getPos()
    local best, bestD
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local q, rb = rock:get(Economy.Quantity), rock:get(PhysicsComponents.RigidBody)
        if q and q:getQuantity() > 0 and rock:get(Economy.Yield) and rb and rb:getRigidBody() then
            local d = p:distance(rb:getRigidBody():getPos())
            if not bestD or d < bestD then best, bestD = rock, d end
        end
    end
    return best
end

function PlayerLoadoutTest:ore()
    local inventory = self.playerShip:get(Economy.Inventory)
    if not inventory then return 0 end
    local n = 0
    for itemId in pairs(inventory:getInventory()) do n = n + InventoryManager:count(inventory, itemId) end
    return n
end

function PlayerLoadoutTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    local now = Engine:getTime()
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:checkModules(self.playerShip, "Player", "the player's ship")
        local agent = self:someAgent()
        if self:check(agent ~= nil, "the game has spawned ships") then
            self:checkModules(agent.entity, agent.kind, "a " .. agent.kind)
        end
        self:check(PlayerArmament:isArmed(), "the player's ship is armed")
        local battery = PlayerArmament.battery
        self:check(battery and #battery.turrets > 0, "with turrets (%d)", battery and #battery.turrets or 0)
        local target = self:otherShip()
        if not self:check(target ~= nil, "there is another ship to fire at") then return self:finish() end
        -- A target of a team of its own: the battery engages hostile teams only (`FactionManager:
        -- teamsHostile`), and the nearest ship may be a friend or an independent trader.
        target:get(ConstructComponents.Targetable):setTeam("loadout:target")
        local rb = self:body(target)
        rb:setPos(self:ahead(TARGET_AHEAD_M))
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        self.target, self.shots = target, 0
        -- The fire key, as the game reads it each frame (`PlayerController:fireHeld`), held in this phase.
        self.player.fireHeld = function() return self.phase == "fire" end
        self.phase, self.phaseAt = "fire", now
    elseif self.phase == "fire" then
        -- Held on the target in front of the ship, as the scene moves on.
        self:body(self.target):setPos(self:ahead(TARGET_AHEAD_M))
        local battery = PlayerArmament.battery
        self.shots = math.max(self.shots, #battery.projectiles + #battery.beams)
        if now - self.phaseAt < FIRE_S then return end
        self:check(self.shots > 0, "holding the trigger fires at the ship in front (%d shots in flight at most)",
            self.shots)
        -- Mining: pointed at the nearest rock with ore, a few hundred metres off its surface.
        local rock = self:oreRock()
        if not self:check(rock ~= nil, "there is a rock with ore") then return self:finish() end
        local rockRb = self:body(rock)
        local c, r = rockRb:getPos(), rockRb:getBoundingRadius()
        local away = ScaleConfig:toGameUnits(500, "starSystem") + r
        local at = Position(c.x + away, c.y, c.z)
        self:placeShip(self.playerShip, at, Vec3f(-1, 0, 0))
        self.oreBefore = self:ore()
        PlayerMining:toggle(self.playerShip)
        self:check(self.playerShip:get(Economy.Mining) ~= nil, "the mine key turns the mining laser on")
        self.phase, self.phaseAt = "mine", now
    elseif self.phase == "mine" then
        if self:ore() > self.oreBefore or now - self.phaseAt > MINE_S then
            self:check(self:ore() > self.oreBefore, "the laser puts ore in the hold (%d units)",
                self:ore() - self.oreBefore)
            PlayerMining:toggle(self.playerShip)
            self:check(self.playerShip:get(Economy.Mining) == nil, "the mine key again turns it off")
            self:finish()
        end
    end
end

return PlayerLoadoutTest
