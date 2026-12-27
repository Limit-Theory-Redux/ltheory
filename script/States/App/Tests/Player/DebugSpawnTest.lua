-- The Debug screen's ships, things and cheats (doc/script/dev-tools.md) in a running game. Spawns an enemy realm's
-- fighter and checks that it attacks the ship flown; a pirate's, a friendly realm's and a neutral captain's; then
-- every ship type as the player's own, through the screen's own rows, with the game paused as it is there. Each is an
-- asset, holds, takes an order and is there again after a save and a load. Twenty battleships are made without any
-- two touching, five fighters each of its own design, and the player goes over to a new frigate in open space. Then
-- a station, an ore field, a wreck and a canister, and what the last two tabs change. Logs each failed check and ends
-- with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/DebugSpawnTest
--
--   LTHEORY_DEBUG_SHOTS   a folder: a screenshot of each of the screen's tabs

local Scenarios           = require('Config.Scenarios')
local Registry            = require('Core.ECS.Registry')
local Economy             = require('Modules.Economy.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local CoreComponents      = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Salvage             = require('Modules.Salvage.Components')
local FactionManager      = require('Modules.Factions.Managers.FactionManager')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerAim           = require('Modules.Player.Managers.PlayerAim')
local ShipKinds           = require('Shared.Definitions.ShipKindDefs')
local EntityPosition      = require('Shared.Helpers.EntityPosition')
local DamageChain         = require('Shared.Helpers.DamageChain')
local FrameScheduler      = require('Shared.Tools.FrameScheduler')
local DevSpawner          = require('Shared.Tools.DevSpawner')
local DevThings           = require('Shared.Tools.DevThings')
local DevCheats           = require('Shared.Tools.DevCheats')
local DevRealms           = require('Shared.Tools.DevRealms')
local DebugRows           = require('UI.HmGui.Views.Gameplay.DebugRows')
local DebugView           = require('UI.HmGui.Views.Gameplay.Debug')
local GameSave            = require('States.GameSave')
local Game                = require('States.App.LTheoryRedux')

---@class DebugSpawnTest: LimitTheoryRedux
local DebugSpawnTest = Subclass("DebugSpawnTest", Game)

local SHOTS = os.getenv('LTHEORY_DEBUG_SHOTS')
local SLOT = "test-debug-spawn"
local Side = DevSpawner.Side
-- Seconds any one step may take before it counts as failed.
local STEP_S = 120
local SETTLE_FRAMES = 120
-- Frames a tab is up before its screenshot.
local SHOT_FRAMES = 20
-- The scheduler's share of a frame here: nobody plays, so the hulls may take more of it.
local BUDGET_MS = 40

Config.paths.files = Directory.GetPrefPath(Config.org, 'DebugSpawnTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
DebugSpawnTest.autostartScenario = scenario
DebugSpawnTest.autostartSeed = 7

function DebugSpawnTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    FrameScheduler.budgetMs = BUDGET_MS
end

function DebugSpawnTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("DebugSpawnTest: saved %s", path)
end

function DebugSpawnTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DebugSpawnTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DebugSpawnTest: FAILED: " .. what, ...)
    end
    return ok
end

function DebugSpawnTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("DebugSpawnTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---What is left of a ship's shield, armor and hull.
---@param ship Entity
---@return number
local function strengthOf(ship)
    local defense = ship:get(ConstructComponents.Defense)
    return ship:get(CoreComponents.Health):getCurrentHealth()
        + (defense and defense:getCurrentShield() + defense:getArmor() or 0)
end

---@param rows MenuRow[]
---@param label string
---@return MenuRow
local function rowOf(rows, label)
    for _, row in ipairs(rows) do
        if row.label == label then return row end
    end
    error("the Debug screen has no row " .. label)
end

---The spawner's entry of a ship.
---@param ship Entity
---@return SpawnedShip|nil
local function entryOf(ship)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity == ship then return entry end
    end
    return nil
end

---How many pairs of the ships touch, and how many of them touch another body.
---@param ships Entity[]
---@return integer pairs, integer others
local function touching(ships)
    local isOne, between, others = {}, 0, 0
    for _, ship in ipairs(ships) do isOne[ship.id] = true end
    for i, ship in ipairs(ships) do
        local at, r = bodyOf(ship):getPos(), bodyOf(ship):getBoundingRadiusCompound()
        for j = i + 1, #ships do
            local other = bodyOf(ships[j])
            if at:distance(other:getPos()) < r + other:getBoundingRadiusCompound() then between = between + 1 end
        end
        for entity in Registry:view(PhysicsComponents.RigidBody) do
            -- Turrets and moving parts have bodies of their own, on their ship or station, that nothing collides with.
            local isPart = entity:get(ConstructComponents.Turret) or entity:get(ConstructComponents.StationPart)
            local body = not isPart and not isOne[entity.id]
                and entity:get(PhysicsComponents.RigidBody):getRigidBody()
            if body and at:distance(EntityPosition.Get(entity)) < r + body:getBoundingRadiusCompound() then
                others = others + 1
            end
        end
    end
    return between, others
end

---Destroys the ships made last, so that they are not in the way of the next step.
local function clearMade()
    for _, ship in ipairs(DevSpawner.made) do
        if Registry:hasEntity(ship) then DevCheats.damage(ship, 2) end
    end
end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- An enemy realm's fighter, before anyone is there to help the player.
steps[#steps + 1] = function(self)
    if #DevSpawner.made == 0 then
        if not DevSpawner:isBusy() then
            self.full = strengthOf(self.playerShip)
            self:check(DevSpawner:spawn({ kind = "Fighter", side = Side.Enemy, count = 1, distanceM = 5000 }),
                "an enemy is asked for")
        end
        return
    end
    if strengthOf(self.playerShip) >= self.full then return end
    local enemy = DevSpawner.made[1]
    self:check(true, "the enemy hits the ship flown (%.0f of %.0f left)", strengthOf(self.playerShip), self.full)
    local faction = FactionManager:factionOf(enemy)
    self:check(faction ~= nil and DevRealms.attacksPlayer(faction), "its realm is after the player (%s)",
        DevSpawner:status())
    local entry = faction and SpawnerSystem:factionEntryOf(Registry:alive(enemy:get(Economy.Ownership):getOwner()))
    if self:check(entry ~= nil and DevCheats.isWantedBy(entry), "the player is wanted there") then
        DevCheats.endBounty(entry)
        self:check(not DevCheats.isWantedBy(entry) and not DevRealms.attacksPlayer(faction),
            "until the bounty is ended")
    end
    DevCheats.setSafe(true)
    local before = strengthOf(self.playerShip)
    DamageChain.deal(self.playerShip, 50)
    self:check(strengthOf(self.playerShip) == before, "with no damage on, a hit takes nothing")
    DevCheats.setSafe(false)
    DamageChain.deal(self.playerShip, 1)
    self:check(strengthOf(self.playerShip) < before, "without it, it does")
    DevCheats.repair(self.playerShip)
    self:check(strengthOf(self.playerShip) >= self.full, "the ship flown is repaired")
    PlayerAim:pick(enemy)
    self:check(PlayerAim:getPicked() == enemy, "the enemy is the target")
    rowOf(DebugRows.me, "Destroy the target").run()
    self:check(enemy:get(CoreComponents.Health):isDestroyed(), "the target is destroyed (%s)", tostring(DebugRows.said))
    return true
end

-- One of each other side.
local OTHERS = {
    { side = Side.Pirate, what = "a pirate's", is = function(faction) return FactionManager:isMarauders(faction) end },
    { side = Side.Friendly, what = "a friendly realm's", is = function(faction)
        return faction ~= nil and not FactionManager:isMarauders(faction) and not DevRealms.attacksPlayer(faction)
    end },
    { side = Side.Neutral, what = "a neutral captain's", is = function(faction) return faction == nil end },
}
steps[#steps + 1] = function(self)
    self.other = self.other or 0
    if DevSpawner:isBusy() then return end
    local last = OTHERS[self.other]
    if last then
        local ship = DevSpawner.made[1]
        if self:check(ship ~= nil, "%s ship is made (%s)", last.what, tostring(DevSpawner:status())) then
            self:check(last.is(FactionManager:factionOf(ship)) and not PlayerFleet:owns(ship), "it is %s", last.what)
        end
        clearMade()
    end
    self.other = self.other + 1
    if not OTHERS[self.other] then return true end
    DevSpawner:spawn({ kind = "Hauler", side = OTHERS[self.other].side, count = 1, distanceM = 5000 })
end

-- The hulls of every type's next design, made side by side here, as one after the other takes far longer.
steps[#steps + 1] = function(self)
    local PlayerShipyard = require('Modules.Player.Managers.PlayerShipyard')
    self.designs = self.designs or {}
    local ready = 0
    for i, kind in ipairs(DevSpawner.kinds()) do
        if not self.designs[i] then
            local index, seeds = PlayerShipyard.nextDesign(kind)
            self.designs[i] = seeds[index]
        end
        if DevSpawner.isHullMade(PlayerManager:getPlayer(), kind, self.designs[i]) then ready = ready + 1 end
    end
    if ready > (self.ready or 0) then
        self.ready, self.stepStart = ready, Engine:getTime()
    end
    return ready == #self.designs
end

-- Every type as the player's own, by the screen's rows, in the pause menu.
steps[#steps + 1] = function(self)
    if not self.kinds then
        self.kinds, self.mine = DevSpawner.kinds(), {}
        local n = 0
        for _ in pairs(ShipKinds) do n = n + 1 end
        self:check(n == #self.kinds, "the screen lists all %d types", n)
        self:openPauseMenu()
        self:openDebug()
        DebugView:setTab(2)
        rowOf(DebugRows.ships, "Whose").set(1)
        rowOf(DebugRows.ships, "How far away").set(2)
    elseif DevSpawner:isBusy() then
        return
    else
        local kind, ship = self.kinds[#self.mine + 1], DevSpawner.made[1]
        local entry = ship and entryOf(ship)
        if not self:check(entry ~= nil and entry.kind == kind, "a %s is made (%s)", kind, tostring(DevSpawner:status()))
        then
            return self:finish()
        end
        self.mine[#self.mine + 1] = ship
        self.stepStart = Engine:getTime()
    end
    if #self.mine == #self.kinds then
        local between, others = touching(self.mine)
        self:check(between == 0 and others == 0, "none touches another or anything else (%d, %d)", between, others)
        self:closePauseMenu()
        return true
    end
    rowOf(DebugRows.ships, "Ship type").set(#self.mine + 1)
    rowOf(DebugRows.ships, "Spawn").run()
end

-- Each is an asset under a hold order, and takes another.
steps[#steps + 1] = function(self)
    for _, ship in ipairs(self.mine) do
        if not PlayerFleet:owns(ship) then return end
    end
    local listed, holding = 0, 0
    for _, row in ipairs(PlayerFleet:ships()) do
        for _, ship in ipairs(self.mine) do
            if row.ship == ship then listed = listed + 1 end
        end
    end
    for _, ship in ipairs(self.mine) do
        if PlayerFleet:commandOf(ship) == "hold" then holding = holding + 1 end
    end
    self:check(listed == #self.mine, "all are in the fleet list (%d of %d)", listed, #self.mine)
    self:check(holding == #self.mine, "all hold where they are (%d of %d)", holding, #self.mine)
    local result = PlayerFleet:command(self.mine, "follow", self.playerShip)
    self:check(#result.ordered == #self.mine, "all take an order (%d of %d)", #result.ordered, #self.mine)
    PlayerFleet:command(self.mine, "hold")
    return true
end

steps[#steps + 1] = function(self)
    if DevSpawner:isBusy() then return end
    if not self.wantsBig then
        self.wantsBig = true
        DevSpawner:spawn({ kind = "Battleship", side = Side.Mine, count = 20, distanceM = 5000, sameDesign = true })
        return
    end
    self:check(#DevSpawner.made == 20, "twenty battleships are made (%s)", tostring(DevSpawner:status()))
    local between, others = touching(DevSpawner.made)
    self:check(between == 0 and others == 0, "none touches another or anything else (%d, %d)", between, others)
    return true
end

steps[#steps + 1] = function(self)
    if DevSpawner:isBusy() then return end
    if not self.wantsFive then
        self.wantsFive = true
        DevSpawner:spawn({ kind = "Fighter", side = Side.Mine, count = 5, distanceM = 0 })
        return
    end
    local seeds, different = {}, 0
    for _, ship in ipairs(DevSpawner.made) do
        local entry = entryOf(ship)
        if entry and not seeds[entry.seed] then seeds[entry.seed], different = true, different + 1 end
    end
    self:check(different == 5, "five fighters have five designs (%d)", different)
    return true
end

-- Over to a new frigate, in open space.
steps[#steps + 1] = function(self)
    if DevSpawner:isBusy() then return end
    if not self.left then
        self.left = self.playerShip
        DevSpawner:spawn({ kind = "Frigate", side = Side.Mine, count = 1, distanceM = 0, fly = true })
        return
    end
    local ship = DevSpawner.made[1]
    self:check(ship ~= nil and PlayerManager:getShip() == ship and self.playerShip == ship and self.player.ship == ship,
        "the player flies the new frigate (%s)", tostring(DevSpawner:status()))
    self:check(PlayerFleet:owns(self.left) and PlayerFleet:commandOf(self.left) == "hold",
        "the ship left is in the fleet and holds (%s)", tostring(PlayerFleet:commandOf(self.left)))
    return true
end

local THINGS = {
    { "station", function() return DevThings:station("Outpost", true, 5000) end },
    { "ore field", function() return DevThings:oreField(DevThings.ores()[1], 5000) end },
    { "wreck", function() return DevThings:wreck("Hauler", 1000) end },
    { "canister", function() return DevThings:canister(DevThings.ores()[1], 10, 1000) end },
}
steps[#steps + 1] = function(self)
    if DevSpawner:isBusy() then return end
    self.thing = self.thing or 0
    if self.thing > 0 then
        self:check(DevThings:isThere(), "a %s is made (%s)", THINGS[self.thing][1], tostring(DevSpawner:status()))
        if self.thing == 1 and DevThings:isThere() then
            local ownership = DevThings.made:get(Economy.Ownership)
            self:check(ownership ~= nil and ownership:getOwner() == PlayerManager:getPlayer().id, "it is the player's")
        elseif self.thing == 3 and DevThings:isThere() then
            self:check(DevThings.made:get(Salvage.Wreck) ~= nil, "it is one to salvage")
        end
    end
    self.thing = self.thing + 1
    DevThings.made = nil
    if not THINGS[self.thing] then return true end
    THINGS[self.thing][2]()
end

-- Money, goods, trust and the map.
steps[#steps + 1] = function(self)
    local credits = PlayerManager:credits()
    DevCheats.addMoney(1000)
    self:check(PlayerManager:credits() == credits + 1000, "the credits are added")
    local ore = DevThings.ores()[1]
    DevCheats.addGoods(ore, 3)
    self:check((PlayerManager:cargo())[ore.id] == 3, "the goods are in the hold (%s)",
        tostring((PlayerManager:cargo())[ore.id]))
    local tried
    for _, entry in ipairs(DevRealms.here()) do
        if not tried and DevCheats.trustOf(entry) then
            tried = entry
            for rank = 1, 5 do
                DevCheats.setTrust(entry, rank)
                self:check(DevCheats.trustOf(entry) == rank, "a realm's trust is set to %d", rank)
            end
        end
    end
    self:check(tried ~= nil, "there is a realm that keeps trust")
    self:check(DevCheats.canReveal(), "there is something to find on the map")
    local said = DevCheats.revealSystem()
    local Knowledge = require('Modules.Discovery.Managers.Knowledge')
    local Surveyed = require('Shared.Definitions.DiscoveryDefs').Level.Surveyed
    local hidden = 0
    for _, thing in ipairs(require('Modules.Discovery.Systems.DiscoverySystem').things) do
        if Knowledge:levelOf(thing.space, thing.key) < Surveyed then hidden = hidden + 1 end
    end
    self:check(hidden == 0, "the map shows everything (%d hidden; %s)", hidden, said)
    return true
end

-- Every ship is there again after a save and a load.
steps[#steps + 1] = function(self)
    for _, ship in ipairs(DevSpawner.made) do
        if ship ~= self.playerShip and not PlayerFleet:owns(ship) then return end
    end
    self.count = #PlayerFleet:ownShips()
    self:check(self:saveGame(SLOT, { name = "DebugSpawnTest" }), "the game starts saving %d ships", self.count)
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self.lastLoad = nil
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or not self.lastLoad then return end
    if #PlayerFleet:ownShips() < self.count and not self.waited then
        self.waited = Engine:getTime()
        return
    end
    if self.waited and #PlayerFleet:ownShips() < self.count and Engine:getTime() - self.waited < 5 then return end
    self:check(not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local kinds, holding = {}, 0
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        local entry = entryOf(ship)
        if entry then kinds[entry.kind] = true end
        if PlayerFleet:commandOf(ship) == "hold" then holding = holding + 1 end
    end
    local missing = {}
    for _, kind in ipairs(self.kinds) do
        if not kinds[kind] then missing[#missing + 1] = kind end
    end
    self:check(#PlayerFleet:ownShips() == self.count, "all %d ships are back (%d)", self.count, #PlayerFleet:ownShips())
    self:check(#missing == 0, "of every type (missing: %s)", table.concat(missing, ", "))
    self:check(holding == self.count, "each holds as before (%d)", holding)
    return true
end

-- A picture of each tab, with a target and a line at the lower edge.
steps[#steps + 1] = function(self)
    if not SHOTS then return true end
    if not self.tab then
        self.tab, self.wait = 1, SHOT_FRAMES
        PlayerAim:pick(PlayerFleet:ownShips()[1])
        self:openPauseMenu()
        self:openDebug()
        DebugView:setTab(1)
        return
    end
    self.wait = self.wait - 1
    if self.wait == 3 then
        local name = DebugView:getTabName(self.tab):lower():gsub(" ", "-")
        self.shot = string.format("%s/debug-%d-%s.png", SHOTS, self.tab, name)
    end
    if self.wait > 0 then return end
    self.tab, self.wait = self.tab + 1, SHOT_FRAMES
    if self.tab > DebugView:getTabCount() then return true end
    DebugView:setTab(self.tab)
end

-- Escape goes back to the pause menu. The menu's screens speak to the app the game runs, which this test's is a
-- subclass of: that one is asked.
steps[#steps + 1] = function(self)
    if not self.pauseMenuOpen then self:openPauseMenu() end
    LimitTheoryRedux:openDebug()
    DebugView:escape()
    self:check(not LimitTheoryRedux.debugOpen and self.pauseMenuOpen, "Escape goes back to the pause menu")
    self:closePauseMenu()
    self:finish()
    return true
end

function DebugSpawnTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    self.step = self.step or 1
    local step = steps[self.step]
    if not step then return end
    self.stepStart = self.stepStart or Engine:getTime()
    if step(self) then
        self.step, self.stepStart = self.step + 1, nil
    elseif not self.done and Engine:getTime() - self.stepStart > STEP_S then
        self:check(false, "step %d in time (%s)", self.step, tostring(DevSpawner:status()))
        self:finish()
    end
end

return DebugSpawnTest
