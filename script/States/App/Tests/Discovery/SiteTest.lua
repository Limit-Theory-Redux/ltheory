-- Checks signals' sites (`SiteSystem`, doc/script/sites.md) in a game with discovery on: a signal of
-- each kind with a site (a battlefield, a station's wreckage, ruins, a cache, a pirates' den, a game's first find) is put far apart from the
-- others, and the player's ship is put at each in turn:
-- - its site is made over frames, no frame's site work over `FRAME_MS`, with the pieces its kind has
--   (wrecks of both sides; a broken station and ships; a station barely drifted apart; canisters;
--   a den's station and ships the pirates' own);
-- - a wreck of it salvaged empty and a canister partly taken stay so: the ship goes away (its pieces
--   are taken down) and comes back (made again where they were, the salvaged one not);
-- - the record of what is left saves and loads the same (`Atlas:data`, `Atlas:load`);
-- - far from every site the check costs only its distances.
--
--   LTHEORY_SITE_SHOTS   a folder: a screenshot of each site, and one from nearer past the ship
--   LTHEORY_SITE_KIND    only these sites ("haven,first")
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Discovery/SiteTest
--
-- Logs each failed check and ends with a failure exit code.

local Registry          = require('Core.ECS.Registry')
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PhysicsComponents = require('Modules.Physics.Components')
local Presence          = require('Modules.Presence')
local Discovery         = require('Modules.Discovery')
local Salvage           = require('Modules.Salvage.Components')
local Sites             = require('Modules.Sites')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local FrameScheduler    = require('Shared.Tools.FrameScheduler')
local Rulesets          = require('Config.Gen.Rulesets')
local RuleEvaluator     = require('Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator')

local SiteSystem, Atlas = Sites.System, Discovery.Atlas

---@class SiteTest: LimitTheoryRedux
local SiteTest = Subclass("SiteTest", Game)

local scenario = {}
-- A galaxy's system: the atlas keeps what is left of a site by its system.
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 0.3
scenario.historyYears = 100
scenario.knowledge = "home"
SiteTest.autostartScenario = scenario
SiteTest.autostartSeed = 7

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'SiteTest')

local SHOTS = os.getenv('LTHEORY_SITE_SHOTS')
local SETTLE_FRAMES = 30
-- The sites, each this far (km) from the ship's start and from each other, and where they put the
-- ship (km from the middle).
local APART_KM, NEAR_KM = 400, 3
-- For the nearer picture: how near (km), its nose how far below the site, and the frames until it is taken.
local CLOSE_KM, CLOSE_BELOW, CLOSE_FRAMES = 1.8, 0.3, 60
-- Their places among the live system's signals: past the placed ones'.
local PLACE = 900
local firstFind = Rulesets.Finds.Standard.first
local KINDS = {
    { kind = "battlefield", wrecks = 6, site = { age = 30, amount = 2, sides = {
        { name = "Test Guild", style = "Industrial" }, { name = "Test Raiders", style = "Crystalline" } } } },
    { kind = "wreckage", wrecks = 2, station = true, site = { age = 60, sides = {
        { name = "Test Empire", style = "Ancient" }, { name = "Test Union", style = "Alien" } } } },
    { kind = "ruins", wrecks = 1, station = true, site = { age = 200, sides = { { name = "Test Old Ones", style = "Ancient" } } } },
    { kind = "cache", wrecks = 1, canisters = 2 },
    -- Its side in the history is who broke it.
    { kind = "haven", wrecks = 3, most = 5, station = true, own = "a pirate", site = { age = 40, amount = 2, sides = {
        { name = "Test Empire", style = "Ancient" } } } },
    -- A game's first find: a cache whose hauler still shows what it was, looked at from nearer.
    { kind = "cache", name = "first", wrecks = 1, canisters = 2, nearKm = 0.7, closeKm = 0.3, site = { age = 150,
        sizeM = RuleEvaluator.evaluate(RNG.Create(1), firstFind.sizeM, {}),
        hull = RuleEvaluator.evaluateAll(RNG.Create(1), firstFind.hull) } },
}
local ONLY = os.getenv('LTHEORY_SITE_KIND')
if ONLY then
    for i = #KINDS, 1, -1 do
        if not (',' .. ONLY .. ','):find(',' .. (KINDS[i].name or KINDS[i].kind) .. ',', 1, true) then
            table.remove(KINDS, i)
        end
    end
end
-- The most frames a site may take to be made, and to be taken down; the most a frame's site work may
-- take (ms).
local MAKE_FRAMES, DOWN_FRAMES, FRAME_MS = 60 * 30, 120, 40
-- Checks far from every site, and the most one may take (ms).
local FAR_CHECKS, FAR_MS = 200, 0.2

local metre = ScaleConfig:toGameUnits(1, "starSystem")

function SiteTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("SiteTest: FAILED: " .. what, ...)
    end
    return ok
end

function SiteTest:finish()
    self.finished = true
    Log.Info("SiteTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function SiteTest:onInit()
    self.passed, self.failed = 0, 0
    if SHOTS then self.captureMode = true end
    Game.onInit(self)
    self.frames = 0
    -- The time each frame's scheduler turn takes (the sites are made in its tasks).
    self.worstMs = 0
    local run = FrameScheduler.run
    FrameScheduler.run = function(scheduler, ...)
        local t = TimeStamp.Now()
        run(scheduler, ...)
        if self.measuring then self.worstMs = math.max(self.worstMs, t:getElapsed() * 1000) end
    end
end

function SiteTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("SiteTest: saved %s", path)
end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---Puts the player's ship `km` from `signal`'s middle, toward the system's star side, facing it, or with its nose
---`below` it (a share of the way there), so that the ship hides nothing from the camera behind it.
local function putShip(signal, km, below)
    local s = signal:get(Discovery.Components.Signal)
    local body = bodyOf(PlayerManager:getShip())
    local d = Vec3f(0.6, 0.25, 0.75):normalize()
    local far = km * 1000 * metre
    body:setPos(Position(s.x + d.x * far, s.y + d.y * far, s.z + d.z * far))
    body:setRot(Quat.FromLookUp(Vec3f(-d.x, -d.y - (below or 0), -d.z):normalize(), Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Where a piece is: its wreck's virtual body, or its canister's.
local function placeOf(entity)
    local virtual = entity:get(Presence.Components.VirtualBody)
    local p = virtual and virtual:getPosition() or bodyOf(entity):getPos()
    return p.x, p.y, p.z
end

---The pieces of a site, by index: what each is and where.
local function layoutOf(signal)
    local out = {}
    for i, entity in pairs(SiteSystem:piecesOf(signal) or {}) do
        if Registry:hasEntity(entity) then
            local x, y, z = placeOf(entity)
            out[i] = { entity = entity, x = x, y = y, z = z, canister = entity:get(Salvage.Canister) ~= nil,
                field = entity:get(Salvage.Wreck) and entity:get(Salvage.Wreck):getField() ~= nil }
        end
    end
    return out
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function SiteTest:onInput(data)
    Game.onInput(self, data)
    if not PlayerManager:getShip() or self.loadJob or self.historyTimelapse or self.finished then return end
    self.frames = self.frames + 1
    if self.frames < SETTLE_FRAMES then return end
    if not self.signals then self:placeSignals() end
    local step = self.step
    if step then
        self.stepFrames = self.stepFrames + 1
        step(self)
    end
end

---Puts the test's signals far apart, away from the ship's start.
function SiteTest:placeSignals()
    local start = bodyOf(PlayerManager:getShip()):getPos()
    self.signals = {}
    for i, k in ipairs(KINDS) do
        local far = APART_KM * i * 1000 * metre
        self.signals[i] = Discovery.Signals:make("Test " .. k.kind, {
            kind = k.kind, x = start.x + far, y = start.y, z = start.z - far * 0.5, radius = 1, strength = 0.5,
            place = PLACE + i, site = k.site,
        })
    end
    -- Far from all of them, nothing is made, and the check costs only its distances.
    self:checkFar()
    self:visit(1)
end

function SiteTest:goTo(step)
    self.step, self.stepFrames = step, 0
end

function SiteTest:checkFar()
    local t = TimeStamp.Now()
    for _ = 1, FAR_CHECKS do SiteSystem:update() end
    local ms = t:getElapsed() * 1000 / FAR_CHECKS
    Log.Info("SiteTest: a check far from every site: %.4f ms", ms)
    self:check(ms < FAR_MS, "a check far from every site takes %.4f ms (at most %.2f)", ms, FAR_MS)
    for _, signal in ipairs(self.signals) do
        self:check(count(SiteSystem:piecesOf(signal) or {}) == 0, "nothing is made far from %s",
            signal:get(Discovery.Components.Signal).kind)
    end
end

---Puts the ship at site `i` and waits for it to be made.
function SiteTest:visit(i)
    self.index = i
    putShip(self.signals[i], KINDS[i].nearKm or NEAR_KM)
    self.worstMs, self.measuring = 0, true
    self:goTo(self.waitMade)
end

function SiteTest:waitMade()
    local k, signal = KINDS[self.index], self.signals[self.index]
    if SiteSystem:isMade(signal) then
        self.measuring = false
        Log.Info("SiteTest: %s made in %d frames, its worst frame's scheduler turn %.1f ms", k.kind,
            self.stepFrames, self.worstMs)
        self:check(self.worstMs <= FRAME_MS, "%s: its worst frame's site work %.1f ms (at most %d)", k.kind,
            self.worstMs, FRAME_MS)
        self:checkSite(k, signal)
        if SHOTS then self.shot = string.format("%s/site-%s.png", SHOTS, k.name or k.kind) end
        self:goTo(SHOTS and self.nearer or self.salvage)
    elseif self.stepFrames > MAKE_FRAMES then
        self:check(false, "%s: made within %d frames", k.kind, MAKE_FRAMES)
        self:next()
    end
end

---Takes a picture from nearer, past the ship.
function SiteTest:nearer()
    if self.shot then return end
    if self.stepFrames <= CLOSE_FRAMES then
        putShip(self.signals[self.index], KINDS[self.index].closeKm or CLOSE_KM, CLOSE_BELOW)
        if self.stepFrames == CLOSE_FRAMES then
            self.shot = string.format("%s/site-%s-close.png", SHOTS, KINDS[self.index].name or KINDS[self.index].kind)
        end
        return
    end
    self:goTo(self.salvage)
end

---The pieces a site of its kind has.
function SiteTest:checkSite(k, signal)
    local layout = layoutOf(signal)
    local wrecks, canisters, stations, own = 0, 0, 0, 0
    for _, piece in pairs(layout) do
        if piece.canister then canisters = canisters + 1 else wrecks = wrecks + 1 end
        local wreck = piece.entity:get(Salvage.Wreck)
        local name = wreck and wreck:getName() or ""
        if name:find("^Ruins of") or name:find("^Wreckage of") then
            stations = stations + 1
        end
        if k.own and name:find(k.own, 1, true) then own = own + 1 end
        self:check(piece.entity:get(Sites.Components.SitePiece) ~= nil, "%s: each piece is marked a site's", k.kind)
    end
    local s = signal:get(Discovery.Components.Signal)
    local reach = 0
    for _, piece in pairs(layout) do
        reach = math.max(reach, math.sqrt((piece.x - s.x) ^ 2 + (piece.y - s.y) ^ 2 + (piece.z - s.z) ^ 2) / metre)
    end
    Log.Info("SiteTest: %s: %d wrecks (%d of a station), %d canisters, within %.0f m", k.kind, wrecks, stations,
        canisters, reach)
    self:check(wrecks >= k.wrecks, "%s: at least %d wrecks (%d)", k.kind, k.wrecks, wrecks)
    self:check(wrecks <= (k.most or wrecks), "%s: at most %d wrecks (%d)", k.kind, k.most or 0, wrecks)
    -- The den's station and all its ships but one of who broke it.
    self:check(not k.own or own >= math.max(3, wrecks - 1), "%s: %d of %d wrecks are %s's", k.kind, own, wrecks,
        k.own or "")
    self:check(canisters >= (k.canisters or 0), "%s: at least %d canisters (%d)", k.kind, k.canisters or 0, canisters)
    self:check(not k.station or stations == 1, "%s: one station broken up (%d)", k.kind, stations)
    -- A site of one piece has it at its middle.
    self:check(reach < 10000, "%s: its pieces within 10 km of its middle (%.0f m)", k.kind, reach)
end

---Salvages a wreck of the site empty, takes a unit from a canister, then sends the ship away.
function SiteTest:salvage()
    if self.shot then return end
    local signal = self.signals[self.index]
    local layout = layoutOf(signal)
    self.before = layout
    self.emptied, self.taken = nil, nil
    -- The last whole wreck (not the broken station), salvaged empty; a canister one unit lighter.
    for i, piece in pairs(layout) do
        local wreck = piece.entity:get(Salvage.Wreck)
        if wreck and not piece.field and (not self.emptied or i > self.emptied) then self.emptied = i end
        local canister = piece.entity:get(Salvage.Canister)
        if canister and not self.taken then
            for item, units in pairs(canister.cargo) do
                canister.cargo[item] = units > 1 and units - 1 or nil
                self.taken = { index = i, item = item, units = units - 1 }
                break
            end
        end
    end
    if self.emptied then
        local wreck = layout[self.emptied].entity:get(Salvage.Wreck)
        wreck:setScrap(0)
        for item in pairs(wreck:getCargo()) do wreck:getCargo()[item] = nil end
    end
    self:goTo(self.away)
end

function SiteTest:away()
    -- The salvaged wreck goes at the wreck check; then the ship leaves.
    if self.stepFrames == 90 then
        local k = KINDS[self.index]
        if self.emptied then
            self:check(not Registry:hasEntity(self.before[self.emptied].entity), "%s: the wreck salvaged empty is gone",
                k.kind)
        end
        putShip(self.signals[self.index], APART_KM * 0.5)
    elseif self.stepFrames > 90 then
        if count(SiteSystem:piecesOf(self.signals[self.index]) or {}) == 0 then
            self:check(true, "taken down")
            putShip(self.signals[self.index], NEAR_KM)
            self:goTo(self.back)
        elseif self.stepFrames > 90 + DOWN_FRAMES then
            self:check(false, "%s: taken down within %d frames of leaving", KINDS[self.index].kind, DOWN_FRAMES)
            self:next()
        end
    end
end

function SiteTest:back()
    local k, signal = KINDS[self.index], self.signals[self.index]
    if not SiteSystem:isMade(signal) then
        if self.stepFrames > MAKE_FRAMES then
            self:check(false, "%s: made again within %d frames", k.kind, MAKE_FRAMES)
            self:next()
        end
        return
    end
    local after = layoutOf(signal)
    local moved, missing = 0, 0
    for i, piece in pairs(self.before) do
        local again = after[i]
        if i == self.emptied then
            self:check(again == nil, "%s: the wreck salvaged empty is not made again", k.kind)
        elseif not again then
            missing = missing + 1
        else
            local d = math.sqrt((again.x - piece.x) ^ 2 + (again.y - piece.y) ^ 2 + (again.z - piece.z) ^ 2) / metre
            if d > 1 then moved = moved + 1 end
        end
    end
    self:check(missing == 0, "%s: every other piece is made again (%d missing)", k.kind, missing)
    self:check(moved == 0, "%s: each where it was (%d moved)", k.kind, moved)
    if self.taken then
        local again = after[self.taken.index]
        local left = again and again.entity:get(Salvage.Canister).cargo[self.taken.item] or 0
        self:check(left == self.taken.units, "%s: the canister holds what was left in it (%d, %d)", k.kind, left,
            self.taken.units)
    end
    self:next()
end

function SiteTest:next()
    if self.index < #KINDS then
        self:visit(self.index + 1)
    else
        self.step = nil
        self:checkRecord()
        self:finish()
    end
end

---What is left of the sites, saved and loaded, is the same.
function SiteTest:checkRecord()
    local function recordData(r) return { level = r.level, what = r.what } end
    -- Loading clears the atlas, the system it is in too (the game enters it again).
    local here = Atlas.here
    local function sitesOf()
        local out = {}
        for i = 1, #KINDS do
            local site = Atlas:siteOf(here, PLACE + i)
            local pieces = {}
            for index, p in pairs(site and site.pieces or {}) do
                local left = {}
                for n, units in ipairs(p.left or {}) do left[n] = units end
                pieces[#pieces + 1] = string.format("%d:%s:%s:%s", index, tostring(p.gone), tostring(p.scrap),
                    table.concat(left, ","))
            end
            table.sort(pieces)
            out[i] = table.concat(pieces, " ")
        end
        return out
    end
    local before = sitesOf()
    self:check(here ~= nil and before[1] ~= "", "the sites have records in the atlas")
    local data = Atlas:data(recordData)
    Atlas:load(data, function(d) return { level = d.level, what = d.what } end)
    local after = sitesOf()
    for i, k in ipairs(KINDS) do
        self:check(before[i] == after[i], "%s: its record loads the same (%s / %s)", k.kind, before[i], after[i])
    end
end

return SiteTest
