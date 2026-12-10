-- The exploration atlas across visits and a save (doc/script/discovery.md, The atlas): starts the
-- Galaxy scenario knowing only home, and in the home system surveys a planet, locates an ore field,
-- runs the system scan and examines a signal (its credits paid). Then it jumps to a linked system
-- and checks the home system's knowledge stayed in the atlas, by key, with no record left by a dead
-- entity id; there it buys star charts of the systems linked to it (`Cartographics`). Back home: the
-- second visit is counted, the knowledge is laid over the new entities, the signal placed again is
-- still examined and pays nothing a second time, and the progress is the same. Then it saves and
-- loads, and checks the atlas came back whole. Last, the map in its Exploration mode, with the
-- rings and a hovered system's tag.
--
--   LTHEORY_ATLAS_SHOTS   a folder: screenshots of the map's exploration rings and the hover tag,
--                         and of the flight HUD's exploration line
--   LTHEORY_ATLAS_FRAMES  frames to settle in each system (default 60)
--
--   ./target/release/ltr Discovery/AtlasTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local GameSave = require('States.GameSave')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local Discovery = require('Modules.Discovery')
local Cartographics = require('Modules.Discovery.Managers.Cartographics')
local Level = require('Shared.Definitions.DiscoveryDefs').Level
local Game = require('States.App.LTheoryRedux')

---@class AtlasTest: LimitTheoryRedux
local AtlasTest = Subclass("AtlasTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_ATLAS_FRAMES')) or 60
local SHOTS = os.getenv('LTHEORY_ATLAS_SHOTS')
local SLOT = "test-atlas"
-- The map's exploration mode, by its place in the mode list.
local EXPLORATION_MODE = 7

local Knowledge, Atlas, Signals = Discovery.Knowledge, Discovery.Atlas, Discovery.Signals

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'AtlasTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 0.3
scenario.historyYears = 100
scenario.knowledge = "home"
AtlasTest.autostartScenario = scenario
AtlasTest.autostartSeed = 7

function AtlasTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function AtlasTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("AtlasTest: FAILED: " .. what, ...)
    end
end

function AtlasTest:finish()
    os.remove(GameSave.path(SLOT))
    Log.Info("AtlasTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function AtlasTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("AtlasTest: saved %s", path)
end

---The live entity with atlas key `key`, or nil.
local function entityOfKey(key)
    for id, k in pairs(Atlas.liveKeys) do
        if k == key then return require('Core.ECS.Entity')(id) end
    end
    for entity, signal in Registry:view(Discovery.Components.Signal) do
        if signal.place and ("signal#" .. signal.place) == key then return entity end
    end
    return nil
end

---A lasting signal of the live system that holds credits.
local function signalWithCredits()
    local best
    for entity, signal in Registry:view(Discovery.Components.Signal) do
        if signal.place and (signal.holds.credits or 0) > 0 and (not best or signal.place < best.place) then
            best = { entity = entity, place = signal.place, credits = signal.holds.credits }
        end
    end
    return best
end

local function near(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) < 1e-6
end

---Learns things in the home system: a planet surveyed, a field located, the scan, a signal examined.
function AtlasTest:exploreHome()
    self.home = self.galaxySystem
    local planet = entityOfKey("planet#1")
    self:check(planet ~= nil, "the home system has a planet keyed planet#1")
    if planet then Knowledge:learn("entity", planet.id, Level.Surveyed, "survey", "planet", { entity = planet }) end
    self.hasField = SpawnerSystem.fields and SpawnerSystem.fields[1] ~= nil
    if self.hasField then Knowledge:learn("field", 1, Level.Located, "scan", "field") end
    Discovery.System:scan(self.playerShip)
    local signal = signalWithCredits()
    self:check(signal ~= nil, "the home system has a lasting signal that holds credits")
    if not signal then return self:finish() end
    self.signal = signal
    self.creditsBefore = PlayerManager:credits()
    Knowledge:learn("entity", signal.entity.id, Level.Mapped, "survey", "signal", { entity = signal.entity })
end

function AtlasTest:checkHomeExplored()
    local signal = self.signal
    local component = signal.entity:get(Discovery.Components.Signal)
    self:check(component.examined, "the mapped signal was examined")
    self:check(PlayerManager:credits() >= self.creditsBefore + signal.credits,
        "its %d credits were paid (%d before, %d now)", signal.credits, self.creditsBefore, PlayerManager:credits())
    self:check(Atlas:wasExamined(self.home, signal.place), "the atlas notes signal#%d examined", signal.place)
    local state = Atlas:stateOf(self.home)
    self:check(state == "scanned", "the home system reads as scanned (%s)", state)
    local progress = Atlas:progressOf(self.home)
    self:check(progress ~= nil and progress > 0, "the home system has some progress (%s)", tostring(progress))
    Log.Info("AtlasTest: home system %d: %s, %d things, signal#%d holds %d credits", self.home,
        tostring(Atlas:tagOf(self.home)), #Atlas:systemOf(self.home).keys, signal.place, signal.credits)
end

function AtlasTest:checkAway()
    local s = Atlas:systemOf(self.home)
    self:check(s.things["planet#1"] and s.things["planet#1"].level >= Level.Surveyed, "away, the atlas keeps planet#1 surveyed")
    local key = "signal#" .. self.signal.place
    self:check(s.things[key] and s.things[key].level == Level.Mapped, "away, the atlas keeps %s mapped", key)
    if self.hasField then
        self:check(s.things["field#1"] and s.things["field#1"].level >= Level.Located, "away, the atlas keeps field#1 located")
    end
    local stale = 0
    for id in pairs(Knowledge:all("entity")) do
        if not Registry:hasEntity(require('Core.ECS.Entity')(id)) then stale = stale + 1 end
    end
    self:check(stale == 0, "no record is kept by a dead entity id (%d)", stale)
    self:check(Atlas:stateOf(self.away) == "visited", "the system jumped to reads as visited (%s)", Atlas:stateOf(self.away))
    self:check(near(Atlas:progressOf(self.home), self.progress), "the home system's progress stays (%s, %s)",
        tostring(Atlas:progressOf(self.home)), tostring(self.progress))
    local elsewhere = false
    for _, row in ipairs(Cartographics.sellable()) do
        if row.space == "atlas" then elsewhere = true end
    end
    self:check(elsewhere, "the home system's data still sells from here")
    -- Star charts of the unvisited systems linked to this one.
    local charts = Cartographics.chartOf("starcharts")
    self:check(#charts > 0, "star charts of %d linked systems are for sale", #charts)
    local AccountManager = require('Modules.Economy.Managers.AccountManager')
    AccountManager:deposit(AccountManager:accountOf(PlayerManager:getPlayer()), Cartographics.chartPrice("starcharts"), "test")
    local ok, count = Cartographics.buy("starcharts")
    self:check(ok and count == #charts, "the star charts are bought (%d)", count or 0)
    self.charted = charts[1] and charts[1].key
    if self.charted then
        local state, charted = Atlas:stateOf(self.charted)
        self:check(state == "unvisited" and charted, "system %d reads as charted, unvisited", self.charted)
        self:check(Atlas:tagOf(self.charted) == "Charted", "its tag says Charted (%s)", tostring(Atlas:tagOf(self.charted)))
        self:check(Knowledge:levelOf("system", self.charted) >= Level.Located, "the player knows where it lies")
    end
end

---Back home, or after a load: the home system's knowledge on its new entities.
function AtlasTest:checkHomeAgain(when)
    local s = Atlas:systemOf(self.home)
    self:check(s and s.visits == 2, "%s, the home system was visited twice (%s)", when, tostring(s and s.visits))
    local planet = entityOfKey("planet#1")
    self:check(planet and Knowledge:entityLevel(planet) >= Level.Surveyed, "%s, planet#1 is surveyed on its new entity", when)
    if self.hasField then
        self:check(Knowledge:levelOf("field", 1) >= Level.Located, "%s, field#1 is located", when)
    end
    local entity = entityOfKey("signal#" .. self.signal.place)
    self:check(entity ~= nil, "%s, signal#%d is placed", when, self.signal.place)
    if entity then
        self:check(entity.id ~= self.signal.entity.id or when ~= "back home", "%s, it is a new entity", when)
        self:check(entity:get(Discovery.Components.Signal).examined, "%s, signal#%d is still examined", when, self.signal.place)
        self:check(Knowledge:entityLevel(entity) == Level.Mapped, "%s, signal#%d is still mapped", when, self.signal.place)
        local credits = PlayerManager:credits()
        local rose = Knowledge:learn("entity", entity.id, Level.Mapped, "survey", "signal", { entity = entity })
        Signals:examine(entity)
        self:check(not rose and PlayerManager:credits() == credits, "%s, signal#%d pays nothing again (%d, %d)", when,
            self.signal.place, credits, PlayerManager:credits())
    end
    -- After a load the progress is checked through the things known: a save made in a system jumped
    -- into loads its planned stations and fields again beside the saved ones, which count too.
    if when == "back home" then
        self:check(near(Atlas:progressOf(self.home), self.progress), "%s, the home system's progress is the same (%s, %s)",
            when, tostring(Atlas:progressOf(self.home)), tostring(self.progress))
    end
    self:check(Atlas:stateOf(self.home) == "scanned", "%s, the home system still reads as scanned", when)
end

function AtlasTest:checkLoaded()
    -- Every thing known at the save, known as well on its loaded entity.
    local things, lost, count = Atlas:systemOf(self.home).things, {}, 0
    for key, level in pairs(self.savedLevels) do
        count = count + 1
        local record = things[key]
        if not record or record.level ~= level then lost[#lost + 1] = key end
    end
    table.sort(lost)
    self:check(#lost == 0, "after the load, the %d things known at home are known as well (%s)", count, table.concat(lost, " "))
    local live = 0
    for _, thing in ipairs(Discovery.System.things) do
        local key = Atlas:keyOf(thing.space, thing.key)
        if key and things[key] and Knowledge:recordOf(thing.space, thing.key) == things[key] then live = live + 1 end
    end
    self:check(live >= count, "after the load, the atlas's records are the live things' (%d of %d)", live, count)
    self:checkHomeAgain("after the load")
    local away = Atlas:systemOf(self.away)
    self:check(away and away.visits == 1, "after the load, the other system was visited once")
    if self.charted then
        local _, charted = Atlas:stateOf(self.charted)
        self:check(charted, "after the load, system %d is still charted", self.charted)
    end
    self:check(Atlas:wasExamined(self.home, self.signal.place), "after the load, the atlas still notes signal#%d examined",
        self.signal.place)
end

---Opens the map on the home system's neighbourhood in the Exploration mode, the hover held on
---`hover`.
function AtlasTest:openMap(hover)
    if self.mapMode ~= 2 then self:setMapMode(2) end
    local map = self:map()
    map:setMode(EXPLORATION_MODE)
    local d = map.data
    local h = self.home
    map.camera:set(d.px[h], d.planeY or 0, d.pz[h], (d.medianLink or 1) * 6)
    map.follow = nil
    map.pick = function(m) m.hovered = { system = hover } end
    map.labelsDirty = true
end

---Jumps to system `to`; `next` is the phase once there.
function AtlasTest:jump(to, next)
    local ok, why = self:switchSystem(to)
    self:check(ok, "the jump to system %d starts (%s)", to, tostring(why))
    if not ok then return self:finish() end
    -- The game forgets its job once it is done: the test keeps it.
    self.jumpJob = self.loadJob
    self.phase, self.next = "jumping", next
end

function AtlasTest:onInput(data)
    Game.onInput(self, data)
    if self.phase == "jumping" then
        if self.jumpJob.done then
            self:check(self.jumpJob.ok == true, "the jump ended well (%s)", tostring(self.jumpJob.error))
            self.phase, self.frames = self.next, 0
            -- The home system's progress as it was left: passive detection may raise it while the ship
            -- stays (through the jump's spool too), never while it is away.
            if self.phase == "away" then self.progress = Atlas:progressOf(self.home) end
            -- Back home, before passive detection runs there again.
            if self.phase == "back" then self:checkHomeAgain("back home") end
        end
        return
    end
    if self.phase == "saving" then
        if not self.saveJob then
            self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
            self.phase = "loading"
        end
        return
    end
    if self.phase == "loading" then
        if not self.loadJob then
            self.phase, self.frames = "loaded", 0
            self:checkLoaded()
        end
        return
    end
    if not self.playerShip or self.historyTimelapse or (self.loadJob and not self.loadJob.done) then return end
    self.frames = (self.frames or 0) + 1

    if not self.phase then
        if self.frames == FRAMES then self:exploreHome() end
        if self.frames == FRAMES + 30 then
            self:checkHomeExplored()
            if SHOTS then self.shot = SHOTS .. "/atlas-hud.png" end
        end
        if self.frames == FRAMES + 40 then
            local links = self.galaxy.systems[self.home].links
            self:check(#links > 0, "the home system has links")
            if #links == 0 then return self:finish() end
            self.away = links[1]
            self:jump(self.away, "away")
        end
    elseif self.phase == "away" and self.frames == FRAMES then
        self:checkAway()
        self:jump(self.home, "back")
    elseif self.phase == "back" and self.frames == FRAMES then
        -- What is saved: the progress as the save holds the world.
        self.progress = Atlas:progressOf(self.home)
        self.savedLevels = {}
        for key, record in pairs(Atlas:systemOf(self.home).things) do self.savedLevels[key] = record.level end
        self:check(self:saveGame(SLOT, { name = "AtlasTest" }), "the game starts saving")
        self.phase = "saving"
    elseif self.phase == "loaded" then
        if self.frames == FRAMES then
            if not SHOTS then return self:finish() end
            self:openMap(self.away)
        elseif self.frames == FRAMES + 90 then
            self.shot = SHOTS .. "/atlas-map-visited.png"
        elseif self.frames == FRAMES + 95 then
            self:openMap(self.charted or self.away)
        elseif self.frames == FRAMES + 135 then
            self.shot = SHOTS .. "/atlas-map-charted.png"
        elseif self.frames == FRAMES + 140 then
            self:openMap(self.home)
        elseif self.frames == FRAMES + 180 then
            self.shot = SHOTS .. "/atlas-map-home.png"
        elseif self.frames == FRAMES + 190 then
            self:finish()
        end
    end
end

return AtlasTest
