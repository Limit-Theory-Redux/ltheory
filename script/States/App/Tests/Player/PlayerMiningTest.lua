-- The player's mining laser fired by hand (`PlayerMining`, `MiningSystem:beginManual`), in a running
-- game: starts the Galaxy scenario and, with the player's ship pointed at a rock with ore,
--   1. the HUD's line offers to mine it (its ore by name);
--   2. the mine key turns the laser on; the ship stays the player's (its controls manual), and the
--      laser takes ore into the hold, faster on a vein than off one;
--   3. an empty capacitor stops the laser until it has refilled;
--   4. turned onto another rock, the laser works that one;
--   5. a full hold turns the laser off.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/PlayerMiningTest
--   LTHEORY_MINING_SHOT   a folder: a screenshot of the laser on a vein
-- Design: doc/script/player.md
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local ControlOwnerSystem = require('Modules.Constructs.Systems.ControlOwnerSystem')
local MiningSystem = require('Modules.Economy.Systems.MiningSystem')
local PlayerMining = require('Modules.Player.Managers.PlayerMining')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class PlayerMiningTest: LimitTheoryRedux
local PlayerMiningTest = Subclass("PlayerMiningTest", Game)

local SHOT = os.getenv('LTHEORY_MINING_SHOT')
local SETTLE_FRAMES = 120
-- The ship is put this far off a rock's surface (metres), nose at its centre.
local GAP_M = 300
-- Seconds each step may take.
local STEP_S = 30

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
PlayerMiningTest.autostartScenario = scenario
PlayerMiningTest.autostartSeed = 7

function PlayerMiningTest:onInit()
    Game.onInit(self)
    if SHOT then self.captureMode = true end
end

function PlayerMiningTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function PlayerMiningTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PlayerMiningTest: FAILED: " .. what, ...)
    end
    return ok
end

function PlayerMiningTest:finish()
    Log.Info("PlayerMiningTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---The rocks with ore, nearest the player's ship first.
function PlayerMiningTest:oreRocks()
    local p = body(self.playerShip):getPos()
    local rocks = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local q, rb = rock:get(Economy.Quantity), rock:get(PhysicsComponents.RigidBody)
        if q and q:getQuantity() > 0 and rock:get(Economy.Yield) and rb and rb:getRigidBody() then
            rocks[#rocks + 1] = { rock = rock, d = p:distance(rb:getRigidBody():getPos()) }
        end
    end
    table.sort(rocks, function(a, b) return a.d < b.d end)
    local list = {}
    for i, r in ipairs(rocks) do list[i] = r.rock end
    return list
end

---Puts the ship `GAP_M` off the rock's surface along `dir` from its centre (world axes, unit), still,
---its nose at the centre.
function PlayerMiningTest:pointAt(rock, dir)
    local rb = body(rock)
    local c, r = rb:getPos(), rb:getBoundingRadius()
    local d = r + ScaleConfig:toGameUnits(GAP_M, "starSystem")
    local ship = body(self.playerShip)
    ship:setPos(Position(c.x + dir.x * d, c.y + dir.y * d, c.z + dir.z * d))
    ship:setRot(Quat.FromLookUp(Vec3f(-dir.x, -dir.y, -dir.z), math.abs(dir.y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---The direction from the rock's centre to its first vein (world axes), and the one furthest from all.
function PlayerMiningTest:veinDirections(rock)
    local rb = body(rock)
    local spots = rock:get(Economy.Yield):getSpots()
    local onVein = MiningSystem:worldDirection(rb, spots[1])
    local best, bestCos
    for _, cand in ipairs({ Vec3f(1, 0, 0), Vec3f(-1, 0, 0), Vec3f(0, 1, 0), Vec3f(0, -1, 0), Vec3f(0, 0, 1), Vec3f(0, 0, -1) }) do
        local near = -1
        for _, s in ipairs(spots) do
            local w = MiningSystem:worldDirection(rb, s)
            near = math.max(near, w.x * cand.x + w.y * cand.y + w.z * cand.z)
        end
        if not bestCos or near < bestCos then best, bestCos = cand, near end
    end
    return onVein, best
end

function PlayerMiningTest:ore()
    local inventory = self.playerShip:get(Economy.Inventory)
    if not inventory then return 0 end
    local n = 0
    for itemId in pairs(inventory:getInventory()) do n = n + InventoryManager:count(inventory, itemId) end
    return n
end

function PlayerMiningTest:go(step)
    self.step, self.stepAt = step, Engine:getTime()
end

---@param data EventData
function PlayerMiningTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local now = Engine:getTime()
    if self.stepAt and now - self.stepAt > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local ship = self.playerShip
    local step = self.step or "prompt"
    if step == "prompt" then
        local rocks = self:oreRocks()
        if not self:check(#rocks >= 2, "there are rocks with ore (%d)", #rocks) then return self:finish() end
        self.rock, self.other = rocks[1], rocks[2]
        self.onVein, self.offVein = self:veinDirections(self.rock)
        self:pointAt(self.rock, self.offVein)
        local line = PlayerMining:status(ship, "R")
        local name = require('Shared.Registries.Items'):displayName(self.rock:get(Economy.Item):getItem())
        self:check(line:find("Mine " .. name, 1, true) ~= nil, "the HUD offers to mine the %s rock ahead: '%s'", name, line)
        PlayerMining:toggle(ship)
        self.mining = ship:get(Economy.Mining)
        self:check(self.mining ~= nil and self.mining.manual, "the mine key turns the laser on")
        self:check(ControlOwnerSystem:ownerOf(ship) == Enums.ControlOwner.Manual, "the ship stays the player's to fly")
        self.oreAt = self:ore()
        self:go("offVein")
    elseif step == "offVein" then
        self:pointAt(self.rock, self.offVein)
        if not self.mining.lasing then return end
        self.offShare = self.offShare or self.mining.share
        if self:ore() > self.oreAt then
            self:check(self.mining.rock == self.rock.id, "the laser works the rock ahead")
            self:check(PlayerMining:status(ship, "R"):find("Mining", 1, true) ~= nil, "the HUD says what the laser mines")
            self.oreAt = self:ore()
            self:go("onVein")
        end
    elseif step == "onVein" then
        self:pointAt(self.rock, self.onVein)
        self.mining.charge = 1
        -- The laser reads where the ship is when the mining system runs: a few frames on the vein.
        self.onVeinFrames = (self.onVeinFrames or 0) + 1
        if self.onVeinFrames > 3 and self.mining.lasing and self.mining.share then
            self:check(self.mining.share > self.offShare, "a vein yields more than the bare rock (%.2f against %.2f)",
                self.mining.share, self.offShare)
            if SHOT then self.shot = SHOT .. "/mining-laser.png" end
            self:go("recharge")
        end
    elseif step == "recharge" then
        self:pointAt(self.rock, self.onVein)
        if not self.recharging then
            self.mining.charge = 0.0001
            self.recharging = true
            return
        end
        if self.mining.recharging then
            if not self.sawRecharge then self:check(not self.mining.lasing, "an empty capacitor stops the laser") end
            self.sawRecharge = true
            self.oreRecharge = self.oreRecharge or self:ore()
            if self:ore() ~= self.oreRecharge then self.tookWhileRecharging = true end
        elseif self.sawRecharge and self.mining.lasing then
            self:check(not self.tookWhileRecharging, "it takes nothing while it refills")
            self:check(true, "the laser fires again once refilled")
            self:go("switch")
        end
    elseif step == "switch" then
        local dir = Vec3f(0, 1, 0)
        self:pointAt(self.other, dir)
        self.mining.charge = 1
        if self.mining.lasing and self.mining.rock == self.other.id then
            self:check(true, "turned onto another rock, the laser works that one")
            -- Fill the hold to within a unit of full.
            local inventory = ship:get(Economy.Inventory)
            local filler = require('Shared.Registries.Items').RawMaterials.IronOre.id
            local room = InventoryManager:getRoomFor(inventory, filler)
            if room > 1 then InventoryManager:add(inventory, filler, room - 1) end
            self:go("full")
        end
    elseif step == "full" then
        self:pointAt(self.other, Vec3f(0, 1, 0))
        self.mining.charge = 1
        if not ship:get(Economy.Mining) then
            self:check(true, "a full hold turns the laser off")
            self:check(PlayerMining:status(ship, "R"):find("Mining", 1, true) == nil, "and the HUD's line no longer shows it")
            self:finish()
        end
    end
end

return PlayerMiningTest
