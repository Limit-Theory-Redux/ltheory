-- The player's mining laser fired by hand (`PlayerMining`, `MiningSystem:beginManual`), in a running
-- game: starts the Galaxy scenario and, with the player's ship pointed at a rock with ore,
--   1. the HUD's line offers to mine it (its ore by name), once no scan is under way and no station is in reach;
--   2. the mine key turns the laser on; the ship stays the player's (its controls manual), and the
--      laser takes ore into the hold, faster on a vein than off one;
--   3. an empty capacitor stops the laser until it has refilled;
--   4. turned onto another rock, the laser works that one;
--   5. a full hold turns the laser off;
--   6. the prospect pulse marks the rocks with ore round the ship, within its reach, and works out
--      their make-up; it can't pulse again at once;
--   7. the stations buy the ores the chain doesn't refine: each one running a sideline on copper,
--      beryllium or thorium ore bids for it, without asking for it by contract;
--   8. a better laser's stats (another model) are the ones the laser works by.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/PlayerMiningTest
--   LTHEORY_MINING_SHOT   a folder: screenshots of the laser on a vein and of the prospected rocks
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
local PlayerActions = require('Modules.Player.Managers.PlayerActions')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerWeaponGroups = require('Modules.Player.Managers.PlayerWeaponGroups')
local Prospecting = require('Modules.Economy.Managers.Prospecting')
local RockKnowledge = require('Modules.Economy.Managers.RockKnowledge')
local PlayerProspecting = require('Modules.Player.Managers.PlayerProspecting')
local Items = require('Shared.Registries.Items')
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

---The ore field's rocks with ore, nearest the player's ship first: not a belt's (`RingOreTest`'s),
---which leave the scene as the ship moves off.
function PlayerMiningTest:oreRocks()
    local p = body(self.playerShip):getPos()
    local rocks = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local q, rb = rock:get(Economy.Quantity), rock:get(PhysicsComponents.RigidBody)
        if q and q:getQuantity() > 0 and rock:get(Economy.Yield) and rb and rb:getRigidBody()
            and not rock:get(CelestialComponents.FieldRock) then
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

---Puts the ship beside the marked rocks, still, its nose at their middle.
---@param marks ProspectMark[]
function PlayerMiningTest:overlook(marks)
    local x, y, z, far = 0, 0, 0, 0
    for _, mark in ipairs(marks) do
        x, y, z = x + mark.pos.x / #marks, y + mark.pos.y / #marks, z + mark.pos.z / #marks
    end
    local middle = Position(x, y, z)
    for _, mark in ipairs(marks) do far = math.max(far, middle:distance(mark.pos)) end
    local ship = body(self.playerShip)
    ship:setPos(Position(x, y, z + 1.2 * far))
    ship:setRot(Quat.FromLookUp(Vec3f(0, 0, -1), Vec3f(0, 1, 0)))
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
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob or self.shot then return end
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
        -- Read by a close scan (`RockKnowledgeTest` checks that).
        RockKnowledge:learn(RockKnowledge.Player, RockKnowledge.keyOf(self.rock), Prospecting.reading(self.rock))
        self:go("scanned")
    elseif step == "scanned" then
        -- A scan under way, of a rock the ship pointed at by itself, has the action line until it ends.
        self:pointAt(self.rock, self.offVein)
        if PlayerProspecting:scanning() then return end
        -- Docking looks for a station in reach a few times a second: until it has, the line can still offer the one
        -- the ship was near before.
        if PlayerDockingSystem.inReach ~= PlayerDockingSystem:findInReach(ship) then return end
        local action = PlayerActions:current(ship) or {}
        local name = require('Shared.Registries.Items'):displayName(self.rock:get(Economy.Item):getItem())
        self:check(action.text == name and action.verb == "mine" and action.key ~= nil,
            "the action line offers to mine the %s rock ahead: '%s', %s", name, tostring(action.text), tostring(action.verb))
        PlayerMining:toggle(ship)
        self.mining = ship:get(Economy.Mining)
        self:check(self.mining ~= nil and self.mining.manual, "the mine key turns the laser on")
        self:check(ControlOwnerSystem:ownerOf(ship) == Enums.ControlOwner.Manual, "the ship stays the player's to fly")
        self.oreAt = self:ore()
        self:go("offVein")
    elseif step == "offVein" then
        local action
        self:pointAt(self.rock, self.offVein)
        if not self.mining.lasing then return end
        self.offShare = self.offShare or self.mining.share
        if self:ore() > self.oreAt then
            self:check(self.mining.rock == self.rock.id, "the laser works the rock ahead")
            action = PlayerActions:current(ship) or {}
            self:check(action.text == "Hold" and (action.progress or 0) > 0, "the action line shows the hold filling (%s %s)",
                tostring(action.text), tostring(action.value))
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
            if not self.sawRecharge then
                self:check(not self.mining.lasing, "an empty capacitor stops the laser")
                local group
                for _, g in ipairs((PlayerWeaponGroups:feed() or {}).groups or {}) do
                    if g.kind == "mining" then group = g end
                end
                self:check(group ~= nil and group.recharging and group.charge ~= nil and group.charge < 1,
                    "and its weapon group shows it refilling")
            end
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
            local action = PlayerActions:current(ship) or {}
            self:check(action.text == "Hold full" and action.warn, "and the action line says it is full (%s, %s)",
                tostring(action.text), tostring(action.value))
            if SHOT then self.shot = SHOT .. "/mining-full.png" end
            self:go("prospect")
        end
    elseif step == "prospect" then
        self:pointAt(self.rock, Vec3f(0, 1, 0))
        if not self.pulsed then
            PlayerProspecting:clear()
            self.pulsed = true
            self:check(PlayerProspecting:pulse(ship), "the prospect key sends a pulse")
            self:check(not PlayerProspecting:pulse(ship), "no second pulse while one sweeps")
            return
        end
        if not PlayerProspecting.foundAt then return end
        local marks = PlayerProspecting:marks()
        local reach = ScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
        local p, within, held = body(ship):getPos(), true, true
        for _, mark in ipairs(marks) do
            local rb = body(mark.rock)
            if p:distance(rb:getPos()) - rb:getBoundingRadius() > reach * 1.01 then within = false end
            if mark.rock:get(Economy.Quantity):getQuantity() <= 0 then held = false end
        end
        self:check(#marks > 0, "the pulse marks the rocks with ore round the ship (%d)", #marks)
        self:check(within and held, "each one within its reach, and holding ore")
        self:check(not PlayerProspecting:pulse(ship) and PlayerProspecting:cooldown() > 0, "it can't pulse again at once")
        self:go(SHOT and "field" or "buyers")
    elseif step == "field" then
        -- For the picture: from outside, looking at the middle of the marked rocks.
        self:overlook(PlayerProspecting:marks())
        if now - self.stepAt < 3 then return end
        self.shot = SHOT .. "/mining-prospect.png"
        self:go("buyers")
    elseif step == "buyers" then
        -- The stations repost their orders every few seconds: waited for.
        local lines, bidding, contracted = self:sidelineBids()
        if (lines > 0 and bidding == lines) or now - self.stepAt > STEP_S - 1 then
            self:check(lines > 0 and bidding == lines, "each station's ore sideline bids for its ore (%d of %d)", bidding, lines)
            self:check(not contracted, "and none asks for it by contract")
            self:go("laser")
        end
    elseif step == "laser" then
        local laser = PlayerMining:laserOf(ship)
        local before = { range = laser:getRange(), rate = laser:getRate() }
        laser:setModel("MkII")
        local mk2 = Economy.MiningLaser.modelOf("MkII")
        self:check(laser:getRate() == mk2.rate and laser:getRate() > before.rate and laser:getRange() > before.range,
            "a better laser works by its own stats (%.1f a second, against %.1f)", laser:getRate(), before.rate)
        local ok, why = PlayerMining:fit(ship, "MkIII")
        self:check(not ok and why ~= nil, "a laser is refitted only docked at a station ('%s')", tostring(why))
        laser:setModel("Unknown")
        self:check(laser:getModel() == Config.game.mining.lasers[1].model, "a model the config lacks is the first")
        self:finish()
    end
end

-- The ores only the stations' sidelines buy.
local SIDELINE_ORES = {
    [Items.RawMaterials.CopperOre.id] = true, [Items.RawMaterials.BerylliumOre.id] = true,
    [Items.RawMaterials.ThoriumOre.id] = true,
}

---The stations' sidelines on an ore: how many there are, how many of them bid for their ore on their
---station's market, and whether a station asks for one of those ores by contract.
---@return integer lines, integer bidding, boolean contracted
function PlayerMiningTest:sidelineBids()
    local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
    local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
    local lines, bidding, contracted = 0, 0, false
    for station in Registry:view(Economy.Production) do
        if station:get(Economy.Marketplace) then
            for _, line in ipairs(station:get(Economy.Production):getLines()) do
                for _, stack in ipairs(line.recipe.inputs) do
                    if line.recipe.optional and SIDELINE_ORES[stack.item.id] then
                        lines = lines + 1
                        if MarketplaceSystem:quote(station, stack.item.id).demand > 0 then bidding = bidding + 1 end
                    end
                end
            end
            for _, project in ipairs(ProjectManager:openOf(station.id, "Supply")) do
                if SIDELINE_ORES[ProjectManager:dataOf(project).target.item] then contracted = true end
            end
        end
    end
    return lines, bidding, contracted
end

return PlayerMiningTest
