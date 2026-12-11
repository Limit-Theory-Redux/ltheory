-- The rocks of a planet's ring hold ore the player can mine (`AsteroidFieldSystem`, `FieldRock`), in
-- a running game: starts Single Planet With Belt (the player next to a rock of the planet's ring) and
--   1. the ring's rocks near the player hold ore (Item, Quantity, Yield);
--   2. the mining laser takes ore from one of them;
--   3. the rock goes when the player leaves, what is left in it kept on its field;
--   4. back again, the rock comes back holding what it held (grown back a little at most);
--   5. what was mined round-trips through the field's save data (`minedOf`, `setMined`);
--   6. the economy's miners are not sent to the ring's rocks (they come and go with the player).
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/RingOreTest
-- Design: doc/script/player.md
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local JobBoardSystem = require('Modules.Economy.Systems.JobBoardSystem')
local MiningSystem = require('Modules.Economy.Systems.MiningSystem')
local PlayerMining = require('Modules.Player.Managers.PlayerMining')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class RingOreTest: LimitTheoryRedux
local RingOreTest = Subclass("RingOreTest", Game)

local SETTLE_FRAMES = 120
-- The ship is put this far off a rock's surface (metres), nose at its centre.
local GAP_M = 300
-- How far the ship goes to leave the ring (world units, past the field's despawn reach).
local AWAY = 400000
-- Seconds each step may take.
local STEP_S = 40

RingOreTest.autostartScenario = Scenarios.find("SinglePlanetWithBelt")
RingOreTest.autostartSeed = 7

function RingOreTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RingOreTest: FAILED: " .. what, ...)
    end
    return ok
end

function RingOreTest:finish()
    Log.Info("RingOreTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function isRing(field)
    local parent = field:get(CoreComponents.Parent)
    local p = parent and parent:getParent()
    return p ~= nil and p:get(CelestialComponents.AsteroidRing) ~= nil
end

---The spawned rocks of rings, with ore, nearest the ship first.
function RingOreTest:ringRocks()
    local p = body(self.playerShip):getPos()
    local rocks = {}
    for rock, fr in Registry:view(CelestialComponents.FieldRock) do
        local q, rb = rock:get(Economy.Quantity), rock:get(PhysicsComponents.RigidBody)
        if isRing(fr:getField()) and rb and rb:getRigidBody() then
            rocks[#rocks + 1] = { rock = rock, q = q, d = p:distance(rb:getRigidBody():getPos()) }
        end
    end
    table.sort(rocks, function(a, b) return a.d < b.d end)
    return rocks
end

---The spawned rock of a field's index, or nil.
local function rockAt(field, index)
    for rock, fr in Registry:view(CelestialComponents.FieldRock) do
        if fr:getField().id == field.id and fr:getIndex() == index then return rock end
    end
    return nil
end

---Puts the ship `GAP_M` off the rock's surface along `dir` from its centre (world axes, unit), still,
---its nose at the centre.
function RingOreTest:pointAt(rock, dir)
    local rb = body(rock)
    local c, r = rb:getPos(), rb:getBoundingRadius()
    local d = r + ScaleConfig:toGameUnits(GAP_M, "starSystem")
    local ship = body(self.playerShip)
    ship:setPos(Position(c.x + dir.x * d, c.y + dir.y * d, c.z + dir.z * d))
    ship:setRot(Quat.FromLookUp(Vec3f(-dir.x, -dir.y, -dir.z), math.abs(dir.y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function RingOreTest:ore()
    local inventory = self.playerShip:get(Economy.Inventory)
    if not inventory then return 0 end
    local n = 0
    for itemId in pairs(inventory:getInventory()) do n = n + InventoryManager:count(inventory, itemId) end
    return n
end

---At most what grows back since the laser stopped (`regrowSeconds` from empty to full), plus a unit.
function RingOreTest:grown()
    return self.full / Config.gen.asteroids.ore.regrowSeconds * (Engine:getTime() - self.leftAt + 5) + 1
end

function RingOreTest:go(step)
    self.step, self.stepAt = step, Engine:getTime()
end

---@param data EventData
function RingOreTest:onPreSim(data)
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
    local step = self.step or "find"
    if step == "find" then
        self.stepAt = self.stepAt or now
        local rocks = self:ringRocks()
        if #rocks == 0 then return end
        local withOre = 0
        for _, r in ipairs(rocks) do
            if r.q and r.q:getQuantity() > 0 and r.rock:get(Economy.Yield) and r.rock:get(Economy.Item) then
                withOre = withOre + 1
            end
        end
        self:check(withOre == #rocks, "every ring rock near the player holds ore (%d of %d)", withOre, #rocks)
        self.rock = rocks[1].rock
        local fr = self.rock:get(CelestialComponents.FieldRock)
        self.field, self.index = fr:getField(), fr:getIndex()
        self.full = self.rock:get(Economy.Yield):getMaxQuantity()
        self.dir = MiningSystem:worldDirection(body(self.rock), self.rock:get(Economy.Yield):getSpots()[1])
        self:pointAt(self.rock, self.dir)
        PlayerMining:toggle(ship)
        self.oreAt = self:ore()
        self:go("mine")
    elseif step == "mine" then
        self:pointAt(self.rock, self.dir)
        local mining = ship:get(Economy.Mining)
        if mining then mining.charge = 1 end
        if self:ore() >= self.oreAt + 5 then
            PlayerMining:toggle(ship)
            self.left = self.rock:get(Economy.Quantity):getQuantity()
            self:check(self.left < self.full, "the laser takes ore from a ring rock (%d of %d left)", self.left, self.full)
            local fx, fy, fz = AsteroidFieldSystem.originOf(self.field)
            local p = body(ship):getPos()
            self.back = { x = p.x - fx, y = p.y - fy, z = p.z - fz }
            self.rockId = self.rock.id
            self.leftAt = Engine:getTime()
            self:go("leave")
        end
    elseif step == "leave" then
        local fx, fy, fz = AsteroidFieldSystem.originOf(self.field)
        local rb = body(ship)
        rb:setPos(Position(fx + self.back.x, fy + self.back.y + AWAY, fz + self.back.z))
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        if not Registry:hasEntity(self.rock) then
            local a = self.field:get(CelestialComponents.AsteroidBeltData):getAsteroidData()[self.index]
            self:check(a.left and a.left >= self.left and a.left <= self.left + self:grown(),
                "the rock's field keeps what is left in it once it goes (%s, %d)", tostring(a.left), self.left)
            self:go("back")
        end
    elseif step == "back" then
        local fx, fy, fz = AsteroidFieldSystem.originOf(self.field)
        local rb = body(ship)
        rb:setPos(Position(fx + self.back.x, fy + self.back.y, fz + self.back.z))
        rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        local rock = rockAt(self.field, self.index)
        if rock then
            local q = rock:get(Economy.Quantity):getQuantity()
            local grown = self:grown()
            self:check(rock.id ~= self.rockId, "the rock is made again when the player comes back")
            self:check(q >= self.left and q <= self.left + grown, "it holds what it held (%d, was %d, at most %.1f grown)",
                q, self.left, grown)
            self.rock = rock
            self:go("save")
        end
    elseif step == "save" then
        local mined = AsteroidFieldSystem:minedOf(self.field)
        local found
        for i = 1, #mined - 2, 3 do
            if mined[i] == self.index then found = mined[i + 1] end
        end
        local q = self.rock:get(Economy.Quantity):getQuantity()
        self:check(found == q, "the field's save data has what the rock holds (%s, %d)", tostring(found), q)
        AsteroidFieldSystem:setMined(self.field, {})
        self:check(self.rock:get(Economy.Quantity):getQuantity() == self.full, "a field loaded unmined has its rock full")
        AsteroidFieldSystem:setMined(self.field, mined)
        self:check(self.rock:get(Economy.Quantity):getQuantity() == q, "loading the save data puts back what was mined")
        self:go("jobs")
        self.jobsFrom = Engine:getTime()
    elseif step == "jobs" then
        -- The job board is rebuilt every few seconds: look once it has been.
        if Engine:getTime() - self.jobsFrom < 6 then return end
        local onField = 0
        for _, job in ipairs(JobBoardSystem:getMining()) do
            if Registry:hasEntity(job.rock) and job.rock:get(CelestialComponents.FieldRock) then onField = onField + 1 end
        end
        self:check(onField == 0, "no mining job sends the economy's miners to a ring rock (%d)", onField)
        self:finish()
    end
end

return RingOreTest
