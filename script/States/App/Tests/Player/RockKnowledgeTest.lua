-- Finding ore (`Prospecting`, `RockKnowledge`): starts the Galaxy scenario knowing only home and checks that
-- the player knows no rock; that an ore field's rocks are the same on every visit; that a pulse tells the
-- likely ore and signal of the rocks round the ship and no more, the same each time; that holding the nose on
-- a rock from near by, anywhere on it, reads it, and not before its time;
-- that the scan view (`PlayerScanView`) shows on a scanned rock only, and only while it is on;
-- that a miner's captain learns by the same calls the same of it, for its faction and not for the player;
-- that a faction keeps its best finds only; what the action line (`PlayerActions`) says at each point; and
-- that a save brings all of it back. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_ROCKS_SHOTS  a folder: screenshots of the marks after a pulse, of the scanned rock ahead
--                        and of it in the scan view
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/RockKnowledgeTest
-- Design: doc/script/economy.md (Finding rocks)
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local GameSave = require('States.GameSave')
local PhysicsComponents = require('Modules.Physics.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy = require('Modules.Economy.Components')
local Prospecting = require('Modules.Economy.Managers.Prospecting')
local RockKnowledge = require('Modules.Economy.Managers.RockKnowledge')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local SpawningComponents = require('Modules.Spawning.Components')
local EconomyPlanner = require('Modules.Spawning.Managers.EconomyPlanner')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerProspecting = require('Modules.Player.Managers.PlayerProspecting')
local PlayerActions = require('Modules.Player.Managers.PlayerActions')
local PlayerScanView = require('Modules.Player.Managers.PlayerScanView')
local RockScanLook = require('Shared.Rendering.RockScanLook')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')

---@class RockKnowledgeTest: LimitTheoryRedux
local RockKnowledgeTest = Subclass("RockKnowledgeTest", Game)

local SHOTS = os.getenv('LTHEORY_ROCKS_SHOTS')
local SLOT = "test-rocks"
local SETTLE_FRAMES = 120
-- Seconds each step may take.
local STEP_S = 30
-- The ship is held this far off a rock's surface (metres).
local GAP_M = 500
local Level, Player = RockKnowledge.Level, RockKnowledge.Player

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'RockKnowledgeTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.knowledge = "home"
RockKnowledgeTest.autostartScenario = scenario
RockKnowledgeTest.autostartSeed = 7

function RockKnowledgeTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function RockKnowledgeTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function RockKnowledgeTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RockKnowledgeTest: FAILED: " .. what, ...)
    end
    return ok
end

function RockKnowledgeTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("RockKnowledgeTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.step = "done"
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function count(records)
    local n = 0
    for _ in pairs(records) do n = n + 1 end
    return n
end

---The ore field rock nearest the player's ship, with ore.
---@return Entity|nil
function RockKnowledgeTest:nearestRock()
    local from, best, bestD = bodyOf(self.playerShip):getPos(), nil, nil
    for rock in Registry:view(CelestialComponents.Asteroid) do
        if not rock:get(CelestialComponents.FieldRock) and Prospecting.reading(rock) then
            local d = from:distance(bodyOf(rock):getPos())
            if not bestD or d < bestD then best, bestD = rock, d end
        end
    end
    return best
end

---Holds a ship over the rock, still, its nose at the rock or away from it.
---@param ship Entity
---@param away boolean
function RockKnowledgeTest:hold(ship, away)
    local rock = bodyOf(self.rock)
    local c, s = rock:getPos(), away and 1 or -1
    local d = rock:getBoundingRadius() + ScaleConfig:toGameUnits(GAP_M, "starSystem")
    local body = bodyOf(ship)
    body:setPos(Position(c.x, c.y + d, c.z))
    body:setRot(Quat.FromLookUp(Vec3f(0, s, 0), Vec3f(1, 0, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---What the action line shows, and it in words for a failed check.
---@return HudActionFeed|table, string
function RockKnowledgeTest:shown()
    local action = PlayerActions:current(self.playerShip) or {}
    return action, string.format("%s, %s, %s", tostring(action.text), tostring(action.value), tostring(action.verb))
end

function RockKnowledgeTest:go(step)
    self.step, self.stepAt = step, MarketplaceSystem:now()
end

---@param a RockRecord
---@param b RockRecord
local function sameReading(a, b)
    return a and b and a.itemId == b.itemId and a.level == b.level and a.bars == b.bars and a.veins == b.veins
        and math.abs(a.radiusM - b.radiusM) < 0.5
end

---A field's rocks are made from a seed its system's plan names, so a revisit makes the same ones.
function RockKnowledgeTest:checkFields()
    local layout
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layout = cmp:getLayout() break end
    local planned, fields = layout and layout.oreFields or {}, SpawnerSystem.fields
    local same, seeds = #planned > 0 and #fields >= #planned, {}
    for i, field in ipairs(planned) do
        same = same and field.seed ~= nil and fields[i].seed == field.seed and not seeds[field.seed]
        seeds[field.seed or 0] = true
    end
    self:check(same, "each ore field is made from its plan's seed (%d fields)", #planned)
    local first, again = EconomyPlanner.plan(nil, 42, 3), EconomyPlanner.plan(nil, 42, 3)
    for i, field in ipairs(first.oreFields) do
        self:check(field.seed ~= nil and field.seed == again.oreFields[i].seed, "planned again, field %d has the same", i)
    end
end

---A rock is pointed at anywhere on it, however large it looks from there.
function RockKnowledgeTest:checkPointing()
    local cfg, body, rock = Config.game.mining.prospect.scan, bodyOf(self.playerShip), bodyOf(self.rock)
    self:hold(self.playerShip, false)
    local c, r = rock:getPos(), rock:getBoundingRadius()
    local d = c:distance(body:getPos())
    local function points(share)
        local angle = math.asin(math.min(1, share * r / d))
        body:setRot(Quat.FromLookUp(Vec3f(math.sin(angle), -math.cos(angle), 0), Vec3f(math.cos(angle), math.sin(angle), 0)))
        return Prospecting.rockAhead(self.playerShip, ScaleConfig:toGameUnits(cfg.rangeM, "starSystem"),
            math.cos(math.rad(cfg.coneDeg)), self.rock) ~= nil
    end
    local wide = math.deg(math.asin(0.9 * r / d))
    self:check(wide > cfg.coneDeg and points(0) and points(0.5) and points(0.9),
        "a rock is pointed at anywhere on it, to %.0f degrees off its middle", wide)
    self:check(not points(1.1), "and not past its edge")
    self:hold(self.playerShip, true)
end

function RockKnowledgeTest:checkStart()
    self.rock = self:nearestRock()
    if not self:check(self.rock ~= nil, "the system has an ore field") then return self:finish() end
    self.key = RockKnowledge.keyOf(self.rock)
    self:checkFields()
    self:checkPointing()
    self:check(self.knewAtStart == 0, "a new game's player knows no rock")
    -- The ship may have had its nose on a rock beside its start since: the steps begin with none known.
    local records = RockKnowledge:all(Player)
    for key in pairs(records) do records[key] = nil end
    self:check(PlayerProspecting:known(self.rock) == nil, "not the nearest either")
    -- The factions have lived here for years.
    local knowing, scanned, stations = 0, true, SpawnerSystem:getStations()
    for _, station in ipairs(stations) do
        local faction = FactionManager:factionOf(station.entity)
        local rocks = faction and Prospecting.knownTo(faction.id) or {}
        if next(rocks) then knowing = knowing + 1 end
        local ofOre = {}
        for _, record in pairs(rocks) do
            ofOre[record.itemId] = (ofOre[record.itemId] or 0) + 1
            scanned = scanned and record.level == Level.Scanned
                and ofOre[record.itemId] <= Config.game.mining.prospect.startRocks
        end
    end
    self:check(#stations > 0 and knowing == #stations and scanned,
        "each station's faction starts with a few scanned rocks of each ore (%d of %d)", knowing, #stations)
    -- How often a pulse is right, over many rocks.
    local item, right, again = self.rock:get(Economy.Item):getItem(), 0, true
    for i = 1, 2000 do
        local likely = Prospecting.likelyOre("ore:1:" .. i, item)
        if likely == item then right = right + 1 end
        again = again and likely == Prospecting.likelyOre("ore:1:" .. i, item)
    end
    local sure = Config.game.mining.prospect.sureOre
    self:check(math.abs(right / 2000 - sure) < 0.05, "a pulse takes %.2f of the rocks right (%.2f)", right / 2000, sure)
    self:check(again, "and the same rock for the same ore each time")
    self:go("pulse")
end

function RockKnowledgeTest:checkPulse()
    local records, signals = RockKnowledge:all(Player), true
    for _, record in pairs(records) do
        signals = signals and record.level == Level.Signal and record.units == nil and record.veins == nil
            and record.bars >= 1 and record.bars <= 3
    end
    self:check(count(records) > 0 and records[self.key] ~= nil, "the pulse finds the rocks round the ship (%d)",
        count(records))
    self:check(signals, "it tells their likely ore and signal, not what they hold")
    self:hold(self.playerShip, false)
    local action, words = self:shown()
    self:check(action.verb == "point at it to scan", "the action line says to scan the rock ahead (%s)", words)
    self:hold(self.playerShip, true)
    if SHOTS then self.shot = SHOTS .. "/rocks-pulse.png" end
    self:go("scan")
end

function RockKnowledgeTest:checkScan()
    local record = RockKnowledge:recordOf(Player, self.key)
    self:check(sameReading(record, Prospecting.reading(self.rock)), "the scan reads the rock's ore, size and veins")
    self:check(record.units == self.rock:get(Economy.Quantity):getQuantity(), "and its units (%s)",
        tostring(record.units))
    local action, words = self:shown()
    self:check(action.verb == "mine" and action.key ~= nil and action.value == tostring(record.units),
        "the action line names the scanned rock's units and the key to mine it (%s)", words)
    -- The key's hint goes once the player knows it; the rock stays.
    local used = PlayerActions.used
    PlayerActions.used = { mine = PlayerActions.learnedAfter }
    action, words = self:shown()
    self:check(action.verb == "see its ore" and action.key ~= nil, "who knows the laser's key is told the scan view's (%s)",
        words)
    PlayerScanView.on = true
    action, words = self:shown()
    self:check(action.text ~= nil and action.verb == nil, "but not while the view is on (%s)", words)
    PlayerScanView.on = false
    PlayerActions.used.scanView = PlayerActions.learnedAfter
    action, words = self:shown()
    self:check(action.text ~= nil and action.key == nil and action.verb == nil,
        "a key used %d times is no longer shown (%s)", PlayerActions.learnedAfter, words)
    PlayerActions.used = used
    self:check((used.prospect or 0) >= 1 and (used.scanRock or 0) >= 1, "the pulse and the scan count as learned once")
    if SHOTS then self.shot = SHOTS .. "/rocks-scan.png" end
    self:go("view")
end

---The scan view over the scanned rock ahead: it comes over the rock with its key, goes while the rock isn't
---known, and goes with its key again.
function RockKnowledgeTest:scanViewTurn()
    local shown, records = RockScanLook.shownOn(self.rock), RockKnowledge:all(Player)
    if not self.view then
        self:check(PlayerScanView.rock == nil and shown == 0, "no scan view before its key")
        PlayerScanView:toggle()
        self.view = "coming"
    elseif self.view == "coming" and shown == 1 then
        self:check(PlayerScanView.rock == self.rock, "the scan view shows on the scanned rock ahead")
        if SHOTS then self.shot = SHOTS .. "/rocks-view.png" end
        self.view = "shown"
    elseif self.view == "shown" then
        self.record, records[self.key] = records[self.key], nil
        self.view = "unknown"
    elseif self.view == "again" and shown == 1 then
        PlayerScanView:toggle()
        self.view = "going"
    elseif self.view == "going" and shown == 0 then
        self:check(PlayerScanView.rock == nil, "its key turns it off again")
        self:go("captain")
    end
    if self.view == "unknown" then
        -- Not read again meanwhile.
        PlayerProspecting.closeScan = Prospecting.newScan()
        if shown > 0 then return end
        self:check(PlayerScanView.on, "and not on one that isn't scanned, though it is on")
        records[self.key] = self.record
        self.view = "again"
    end
end

---A miner of a faction, for the captain's turn.
---@return Entity|nil ship, Entity|nil faction
function RockKnowledgeTest:miner()
    for ship in Registry:view(Economy.MiningLaser) do
        local faction = ship.id ~= self.playerShip.id and ship:get(PhysicsComponents.RigidBody)
            and FactionManager:factionOf(ship)
        if faction then return ship, faction end
    end
    return nil, nil
end

function RockKnowledgeTest:captainsTurn()
    local ship, faction = self:miner()
    if not self:check(ship ~= nil, "a faction has a miner") then return self:finish() end
    ---@cast ship Entity
    ---@cast faction Entity
    local before = count(RockKnowledge:all(Player))
    RockKnowledge.factions[faction.id] = nil
    local scan = Prospecting.newScan()
    self:hold(ship, false)
    local early = Prospecting.scan(scan, ship, faction.id, Config.game.mining.prospect.scan.holdS * 0.5)
    self:check(not early and RockKnowledge:levelOf(faction.id, self.key) == Level.Unknown,
        "a captain's scan takes its time too")
    for _ = 1, 20 do Prospecting.scan(scan, ship, faction.id, Config.game.mining.prospect.scan.holdS * 0.1) end
    self:check(sameReading(RockKnowledge:recordOf(faction.id, self.key), RockKnowledge:recordOf(Player, self.key)),
        "it reads the same of the rock as the player's")
    Prospecting.pulse(bodyOf(ship):getPos(), faction.id)
    self:check(RockKnowledge:levelOf(faction.id, self.key) == Level.Scanned, "a pulse doesn't undo a scan")
    self:check(count(RockKnowledge:all(Player)) == before, "the player learns nothing of the faction's finds")

    local most = Config.game.mining.prospect.factionRocks
    for i = 1, most + 20 do
        RockKnowledge:learn(faction.id, "test:" .. i, { level = Level.Signal, itemId = 1, bars = 1 + i % 3,
            radiusM = 50, at = MarketplaceSystem:now() })
    end
    self:check(count(RockKnowledge:all(faction.id)) == most, "a faction keeps %d finds (%d)", most,
        count(RockKnowledge:all(faction.id)))
    self:check(RockKnowledge:levelOf(faction.id, self.key) == Level.Scanned, "the scanned one among them")
    -- Many big rocks leave the small ones their half.
    local knower = -1
    for i = 1, most * 2 do
        RockKnowledge:learn(knower, "test:" .. i, { level = Level.Scanned, itemId = 1, bars = i <= most and 1 or 3,
            units = i <= most and 30 or 1000, radiusM = 50, at = MarketplaceSystem:now() })
    end
    local big = 0
    for _, record in pairs(RockKnowledge:all(knower)) do big = big + (record.bars == 3 and 1 or 0) end
    self:check(count(RockKnowledge:all(knower)) == most and big == most / 2,
        "half of what it keeps is big rocks, half small (%d big of %d)", big, count(RockKnowledge:all(knower)))
    RockKnowledge.factions[knower] = nil
    self.savedPlayer, self.savedFaction = {}, count(RockKnowledge:all(faction.id))
    for key, record in pairs(RockKnowledge:all(Player)) do self.savedPlayer[key] = record end
    -- One of its records no other faction has: it is found again by it.
    for key in pairs(RockKnowledge:all(faction.id)) do
        if key:find("test:", 1, true) then self.factionKey = key end
    end
    self.savedUsed = PlayerActions.used.scanRock or 0
    self:check(self:saveGame(SLOT, { name = "RockKnowledgeTest" }), "the game starts saving")
    self:go("saving")
end

function RockKnowledgeTest:checkLoaded()
    local lost, records = 0, RockKnowledge:all(Player)
    for key, record in pairs(self.savedPlayer) do
        if not sameReading(records[key], record) or records[key].units ~= record.units then lost = lost + 1 end
    end
    self:check(lost == 0 and count(records) >= count(self.savedPlayer),
        "the load brings back what the player knew (%d lost)", lost)
    local kept = 0
    for _, factionRocks in pairs(RockKnowledge.factions) do
        if factionRocks[self.factionKey] then kept = count(factionRocks) end
    end
    self:check(self.savedUsed > 0 and (PlayerActions.used.scanRock or 0) >= self.savedUsed, "the actions the player has learned (%s)",
        tostring(PlayerActions.used.scanRock))
    self:check(kept == self.savedFaction, "and what the faction knew (%d of %d)", kept, self.savedFaction)
    self:finish()
end

function RockKnowledgeTest:onInput(data)
    Game.onInput(self, data)
    local step = self.step
    if step == "done" then return end
    if step == "saving" then
        if not self.saveJob then
            self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
            self:go("loading")
        end
        return
    end
    if step == "loading" then
        if not self.loadJob then self:checkLoaded() end
        return
    end
    if not self.playerShip or self.historyTimelapse or (self.loadJob and not self.loadJob.done) then return end
    self.frames = (self.frames or 0) + 1
    self.knewAtStart = self.knewAtStart or count(RockKnowledge:all(Player))
    if self.frames < SETTLE_FRAMES then return end
    if not step then return self:checkStart() end
    if self.shot then return end

    if MarketplaceSystem:now() - self.stepAt > STEP_S then
        self:check(false, "step '%s' ends within %d s", step, STEP_S)
        return self:finish()
    end
    if step == "pulse" then
        self:hold(self.playerShip, true)
        if not self.pulsed then
            PlayerProspecting:clear()
            self.pulsed = PlayerProspecting:pulse(self.playerShip)
        elseif PlayerProspecting.foundAt then
            self:checkPulse()
        end
    elseif step == "scan" then
        self:hold(self.playerShip, false)
        local progress = PlayerProspecting:scanning()
        if progress and progress > 0.2 and not self.halfway then
            self.halfway = true
            self:check(RockKnowledge:levelOf(Player, self.key) == Level.Signal, "the scan takes its time")
        end
        if RockKnowledge:levelOf(Player, self.key) == Level.Scanned then
            self:check(self.halfway == true, "the action line could show the scan's progress")
            self:checkScan()
        end
    elseif step == "view" then
        self:hold(self.playerShip, false)
        self:scanViewTurn()
    elseif step == "captain" then
        self:captainsTurn()
    end
end

return RockKnowledgeTest
