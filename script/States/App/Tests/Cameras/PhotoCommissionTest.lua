-- Photo commissions in a generated world with an economy. The judge first, on things placed before the
-- photo camera: a pass, and each way a picture fails (not in the frame, cut off, too small, hidden, in
-- shadow, inside a storm; for a battle too few ships, dots, hidden). Then stations open commissions (at
-- most two a station, no subject twice) and the player tracks four from the board: of a planet, a
-- station, a battle and a storm. Pictures are taken in photo mode with its own shutter: failing ones
-- leave the mission waiting, a passing one moves it on and a worse one does not replace it; a battle is
-- none until ships fire. The game is saved and loaded with pictures waiting, the player docks at the
-- client and is paid for each, and a commission that lapses fails its mission. Logs each failed check
-- and ends with a failure exit code.
--
-- Photo mode's live check is held against the judge in each of those: a pass, each failure, a battle. With
-- the planet's and the station's commissions both accepted, it follows the tracked one, turns to the other
-- where only that one's picture would pass, and with neither tracked goes by what is in the picture.
-- The card's list and its next step (`PhotoAdvice`) are held against the verdict in each case, and the ring
-- drawn against the judge's while the camera turns.
--
-- The shutter's pictures go to a folder of the test's, emptied at its end. With no room left a picture is judged
-- all the same but not saved, and one for the contract alone passes and is kept without a file.
--
-- Opening photo mode clears what a crash left of a picture half written.
-- With the time frozen the exposure is held to follow the camera as it turns from the planet to empty space.
--
--   LTHEORY_PHOTO_SEED    the universe seed (default 7)
--   LTHEORY_PHOTO_SHOTS   a folder: saves a picture of the screen, panel and ring, for each case
--   LTHEORY_PHOTO_FIRST=1 instead, a new game in a galaxy (LTHEORY_GALAXY, as "Small,3") waits for the
--                         first commission the stations post by themselves, logs it and ends
--   LTHEORY_PHOTO_FROZEN=1  only the exposure's check with the time frozen, and a contract's picture after it
--   LTHEORY_PHOTO_TWO=1   only the two commissions' check, and a picture taken for the one not tracked

local Scenarios           = require('Config.Scenarios')
local GalaxySettings      = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local Game                = require('States.App.LTheoryRedux')
local GameSave            = require('States.GameSave')
local Registry            = require('Core.ECS.Registry')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Query               = require('Shared.Query.Query')
local QueryKinds          = require('Shared.Query.QueryKinds')
local DamageEvents        = require('Shared.Helpers.DamageEvents')
local PhotoSubjectDefs    = require('Shared.Definitions.PhotoSubjectDefs')
local Missions            = require('Modules.Missions')
local MissionHud          = require('Modules.Missions.Managers.MissionHud')
local MissionRenderSystem = require('Modules.UI.Systems.MissionRenderSystem')
local MissionSystem       = require('Modules.Missions.Systems.MissionSystem')
local ContractMissions    = require('Modules.Missions.Sources.ContractMissions')
local PhotoMissions       = require('Modules.Missions.Sources.PhotoMissions')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local PhotoAdvice         = require('Modules.Cameras.Managers.PhotoAdvice')
local PhotoFolder         = require('Modules.Cameras.Managers.PhotoFolder')
local PhotoContract       = require('Modules.UI.Systems.PhotoContractRenderSystem')
local PhotoJudge          = require('Modules.Cameras.Managers.PhotoJudge')
local PhotoScene          = require('Modules.Cameras.Managers.PhotoScene')
local PhotoModeSystem     = require('Modules.Cameras.Systems.PhotoModeSystem')
local RenderCoreSystem    = require('Modules.Rendering.Systems.RenderCoreSystem')
local ExposureManager     = require('Modules.Rendering.Managers.ExposureManager')
local ContactIndex        = require('Modules.Constructs.Systems.ContactIndex')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local ProjectManager      = require('Modules.Projects.Managers.ProjectManager')
local ProjectMethods      = require('Modules.Projects.Managers.ProjectMethods')
local ProjectSystem       = require('Modules.Projects.Systems.ProjectSystem')
local PhotoProjectSystem  = require('Modules.Projects.Systems.PhotoProjectSystem')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local SimPacing           = require('States.App.Tests.Support.SimPacing')

local MissionManager = Missions.Manager

---@class PhotoCommissionTest: LimitTheoryRedux
local PhotoCommissionTest = Subclass("PhotoCommissionTest", Game)

local FIRST = os.getenv('LTHEORY_PHOTO_FIRST') == "1"
local FROZEN = os.getenv('LTHEORY_PHOTO_FROZEN') == "1"
local TWO = os.getenv('LTHEORY_PHOTO_TWO') == "1"
local SHOT_DIR = "./screenshot/photo-commission-test/"

local scenario = {}
for key, value in pairs(FIRST and Scenarios.find("Galaxy") or Scenarios.default) do scenario[key] = value end
if FIRST then
    scenario.galaxySettings = GalaxySettings.fromText(os.getenv('LTHEORY_GALAXY'))
    PhotoCommissionTest.autostartNewGame = true
else
    scenario.economyDensity = 1
end
PhotoCommissionTest.autostartScenario = scenario
PhotoCommissionTest.autostartSeed = tonumber(os.getenv('LTHEORY_PHOTO_SEED')) or 7

local TIME_SCALE = 4
-- Frames before the world is used: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30
-- Frames the camera's matrices take to follow a move.
local AIM_FRAMES = 3
local BATTLE_SHIPS = 24
-- A second, small fight far off: the reason a picture fails is of the battle looked at.
local ASIDE_SHIPS = 3
local SLOT = "test-photo"
local SHOTS = os.getenv('LTHEORY_PHOTO_SHOTS')
-- Wall-clock seconds in which photo mode's live check (4 times a second) reads the camera again.
local AIM_SECONDS = 0.6
-- Seconds the exposure takes to settle on what the camera sees.
local EXPOSE_SECONDS = 2

function PhotoCommissionTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PhotoCommissionTest: FAILED: " .. what, ...)
    end
end

function PhotoCommissionTest:finish()
    self.done = true
    for _, path in ipairs(self.saved) do os.remove(path) end
    Directory.Remove(SHOT_DIR:sub(1, -2))
    Log.Info("PhotoCommissionTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- The script: a coroutine resumed once a frame ----------------------------------------------------------

local function wait(frames)
    for _ = 1, frames do coroutine.yield() end
end

---Waits until `done` holds, at most `seconds` by the clock.
local function waitUntil(what, seconds, done)
    local stop = Engine:getTime() + seconds
    while not done() do
        if Engine:getTime() > stop then error("timed out waiting for " .. what) end
        coroutine.yield()
    end
end

function PhotoCommissionTest:onInit()
    self.passed, self.failed, self.done = 0, 0, false
    self.saved = {}
    Config.render.photo.shotDir = SHOT_DIR
    GameState.ui.tutorials = false
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    self.script = coroutine.create(function() self:run() end)
end

function PhotoCommissionTest:onSim(data)
    if not PhotoModeSystem:isActive() then self.pacing:fit(data:deltaTime()) end
    Game.onSim(self, data)
end

function PhotoCommissionTest:onInput(data)
    Game.onInput(self, data)
    -- Photo mode keeps the clock itself.
    if not PhotoModeSystem:isActive() then self.pacing:apply() end
    if self.done or coroutine.status(self.script) ~= "suspended" then return end
    local ok, err = coroutine.resume(self.script)
    if not ok then
        self:check(false, "the script ran: %s", debug.traceback(self.script, tostring(err)))
        self:finish()
    end
end

---Starts a large picture and leaves it being written as the game closes, when the run takes pictures: the file
---`closing.webp` in their folder has to be whole.
function PhotoCommissionTest:closeWhileWriting()
    if not SHOTS then return end
    RenderCoreSystem:requestHiResShot(SHOTS .. "/closing.webp", Config.render.photo.shotScale)
    waitUntil("the picture to be drawn", 30, function() return RenderCoreSystem.writingShot ~= nil end)
    self:check(not File.Exists(SHOTS .. "/closing.webp"), "the game closes while a picture is being written")
end

---What the stations of a new game ask for first, and what could be pictured then.
function PhotoCommissionTest:firstCommission()
    -- A new game's history is made first, behind its loading screen.
    waitUntil("the player's ship", 400, function() return PlayerManager:getShip() ~= nil end)
    local first
    waitUntil("the first commission", 200, function()
        for _, project in ipairs(ProjectManager:all()) do
            local data = ProjectManager:dataOf(project)
            if data.kind == "Photo" and data:isOpen() and data.contract then first = first or data end
        end
        return first ~= nil
    end)
    local station = Registry:alive(first.contract.station)
    Log.Info("PhotoCommissionTest: first commission: %s for %s, up to %d; a storm to picture: %s, battles: %d",
        PhotoMissions.describe(first.contract), QueryKinds.get("station").props.name.get(station),
        first.contract.payout, PhotoScene.nearestStorm() and "yes" or "no", #PhotoScene.battles())
    self:check(first.contract.payout > 0, "the stations post a commission in a new game")
end

function PhotoCommissionTest:run()
    if FIRST then
        self:firstCommission()
        return self:finish()
    end
    wait(SETTLE_FRAMES)
    waitUntil("the player's ship", 60, function() return PlayerManager:getShip() ~= nil end)
    if not (TWO or FROZEN) then self:judgeChecks() end
    self:openCommissions()
    if not TWO then
        self:clearsUnfinished()
        self:frozenLight()
    end
    if FROZEN then return self:finish() end
    self:twoCommissions()
    if TWO then return self:finish() end
    self:planetPictures()
    self:stationPicture()
    self:battlePictures()
    self:stormPicture()
    self:saveAndLoad()
    self:giveUp()
    self:handIn()
    self:lapse()
    self:closeWhileWriting()
    self:finish()
end

---Saves the picture asked for once the frame is drawn.
function PhotoCommissionTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("PhotoCommissionTest: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
end

-- Helpers ------------------------------------------------------------------------------------------------

local function ship() return PlayerManager:getShip() end

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function clients()
    return Query.select({ kind = "station", known = "located", where = { { "hostileToPlayer", is = false } },
        pick = 1000 }, Query.context({ player = ship() }))
end

---The unit direction from `a` to `b`.
local function direction(a, b)
    local x, y, z = b.x - a.x, b.y - a.y, b.z - a.z
    local d = math.sqrt(x * x + y * y + z * z)
    return { x = x / d, y = y / d, z = z / d }
end

local function along(p, d, k)
    return Position(p.x + d.x * k, p.y + d.y * k, p.z + d.z * k)
end

---The direction from `p` to the star.
local function starward(p)
    for star in Registry:view(CelestialComponents.Star) do
        return direction(p, star:get(PhysicsComponents.Transform):getPos())
    end
    local d = CameraManager:getStarDir()
    return { x = d.x, y = d.y, z = d.z }
end

function PhotoCommissionTest:enterPhoto()
    if not PhotoModeSystem:isActive() then PhotoModeSystem:toggle(ship()) end
    PhotoModeSystem:set("fov", 60)
    PhotoModeSystem:set("frame", 1)
    wait(AIM_FRAMES)
end

function PhotoCommissionTest:leavePhoto()
    if not PhotoModeSystem:isActive() then return end
    PhotoModeSystem:exit()
    self:resumeFlightCamera()
    wait(AIM_FRAMES)
end

---Puts the photo camera at `eye`, looking at `target`.
function PhotoCommissionTest:aim(eye, target)
    local d = direction(eye, target)
    local up = math.abs(d.y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)
    PhotoModeSystem.controller:place(eye, Quat.FromLookUp(Vec3f(d.x, d.y, d.z), up))
    wait(AIM_FRAMES)
    local f = CameraManager:getViewRot():getForward()
    self:check(f.x * d.x + f.y * d.y + f.z * d.z > 0.99, "the photo camera looks where it is aimed")
end

---Presses photo mode's shutter and waits for the file; what it told of the commissions.
function PhotoCommissionTest:shutter()
    waitUntil("the last picture", 30, function() return not RenderCoreSystem:isHiResShotPending() end)
    PhotoModeSystem:act("HiResShot")
    local text = PhotoModeSystem:currentVerdict() or ""
    if RenderCoreSystem:isHiResShotPending() then
        PhotoModeSystem:act("HiResShot")
        self:check(PhotoModeSystem:currentNote() == "Still saving the last picture",
            "the shutter says that a picture is still being saved")
    end
    -- The game goes on while a thread writes the file: its frames then, and the longest of them. The first is the
    -- one that drew the large picture.
    local at, frames, longest, writing = Engine:getTime(), 0, 0, false
    waitUntil("the picture", 30, function()
        local now = Engine:getTime()
        if writing then frames, longest = frames + 1, math.max(longest, now - at) end
        at, writing = now, RenderCoreSystem.writingShot ~= nil
        return not RenderCoreSystem:isHiResShotPending()
    end)
    self.lastSaved = (PhotoModeSystem:currentNote() or ""):match("^Saved %d+x%d+: (.+)$")
    if self.lastSaved then
        self.saved[#self.saved + 1] = self.lastSaved
        Log.Info("PhotoCommissionTest: %d frames while the file was written, the longest %.0f ms", frames,
            longest * 1000)
        self:check(frames >= 3, "the game goes on while the file is written (%d frames)", frames)
    end
    return text
end

local function verdictOf(subject, thing)
    return PhotoScene.judge(PhotoScene.shot(), PhotoSubjectDefs.get(subject), thing)
end

function PhotoCommissionTest:expect(verdict, reason, what)
    if reason then
        self:check(not verdict.ok and verdict.score == 0 and (verdict.reason or ""):find(reason, 1, true) ~= nil,
            "%s fails with \"%s\" (%s)", what, reason, verdict.ok and "passed" or tostring(verdict.reason))
    else
        self:check(verdict.ok and verdict.score > 0 and verdict.score <= 1, "%s passes (%s)", what,
            verdict.ok and tostring(verdict.score) or tostring(verdict.reason))
    end
end

---Saves a picture of the screen, when the run takes them.
function PhotoCommissionTest:picture(name)
    if not SHOTS then return end
    wait(2)
    self.pendingShot = string.format("%s/%s.png", SHOTS, name)
    while self.pendingShot do coroutine.yield() end
end

---Holds photo mode's live check of the tracked commission against the judge, and saves a picture of it.
function PhotoCommissionTest:live(name, mission, verdict)
    MissionSystem:track(mission)
    -- The last shot's verdict would hide which text is the live check's.
    PhotoModeSystem.verdict = nil
    local stop = Engine:getTime() + AIM_SECONDS
    while Engine:getTime() < stop do coroutine.yield() end
    local aim = PhotoModeSystem.aim
    self:check(aim ~= nil and aim.verdict.ok == verdict.ok and aim.verdict.reason == verdict.reason,
        "%s: the live check says what the judge does (%s, %s)", name,
        aim and tostring(aim.verdict.reason) or "none", tostring(verdict.reason))
    if verdict.fill > 0 then
        self:check(aim ~= nil and aim.verdict.ring ~= nil, "%s: the live check rings the subject", name)
    end
    if aim then
        local open = 0
        for _, row in ipairs(PhotoAdvice.rows(aim.verdict)) do open = open + (row.ok == false and 1 or 0) end
        self:check(verdict.ok and open == 0 or not verdict.ok and (open > 0 or not aim.verdict.subject),
            "%s: the card's list has something open only while the picture would fail (%d)", name, open)
        local step = PhotoAdvice.step(aim)
        self:check(#step > 0 and (step:find("Press", 1, true) == 1) == (verdict.ok and
            not (aim.kept and verdict.score <= aim.kept.score + 0.005)), "%s: it says what to do (%s)", name, step)
        self:check((aim.pay > 0) == verdict.ok and aim.pay <= aim.most, "%s: it says what it pays (%d of %d)", name,
            aim.pay, aim.most)
    end
    self:picture(name)
end

local function stepKind(mission)
    local step = MissionManager:dataOf(mission):currentStep()
    return step and step.kind
end

-- The judge ----------------------------------------------------------------------------------------------

function PhotoCommissionTest:judgeChecks()
    self:enterPhoto()
    local stop = Engine:getTime() + AIM_SECONDS
    while Engine:getTime() < stop do coroutine.yield() end
    self:check(PhotoModeSystem.aim == nil, "without a commission photo mode checks nothing")
    local shot = PhotoScene.shot()
    local rot = CameraManager:getViewRot()
    local e, f, r, u = shot.eye, shot.forward, rot:getRight(), rot:getUp()
    shot.blocked = function() return false end
    shot.lit = function() return 1 end

    ---A sphere `d` ahead, `x` to the side and `y` up.
    local function at(d, x, y, radius)
        return { x = e.x + f.x * d + r.x * x + u.x * y, y = e.y + f.y * d + r.y * x + u.y * y,
            z = e.z + f.z * d + r.z * x + u.z * y, radius = radius }
    end
    local function judge(sphere, selfLit, outside)
        return PhotoJudge.judge(shot, { shape = "sphere", sphere = sphere, minFill = 0.02, goodFill = 0.25,
            selfLit = selfLit, outside = outside })
    end

    self:expect(judge(at(100, 0, 0, 20)), nil, "a sphere ahead")
    self:expect(judge(at(-100, 0, 0, 20)), "not in the frame", "one behind")
    self:expect(judge(at(100, 400, 0, 20)), "not in the frame", "one far to the side")
    local x = 0
    repeat
        x = x + 1
        local inside, full = PhotoJudge.outline(shot, at(100, x, 0, 20))
    until inside < 0.45 * full or x > 400
    self:expect(judge(at(100, x, 0, 20)), "cut off", "one over the frame's edge")
    self:expect(judge(at(100, 0, 0, 0.5)), "too small", "a small one")
    local few = 0
    shot.blocked, shot.lit = function() return true end, function() return 0.1 end
    for _, row in ipairs(PhotoAdvice.rows(judge(at(100, 0, 0, 0.5)))) do few = few + (row.ok == false and 1 or 0) end
    self:check(few == 3, "a small, covered and dark one has all three open in the list (%d)", few)
    shot.blocked, shot.lit = function() return false end, function() return 1 end

    shot.blocked = function() return true end
    self:expect(judge(at(100, 0, 0, 20)), "hidden", "a covered one")
    local rays
    local function cover(n)
        rays = 0
        shot.blocked = function()
            rays = rays + 1
            return rays <= n
        end
    end
    cover(2)
    self:expect(judge(at(100, 0, 0, 20)), nil, "one two fifths covered")
    cover(3)
    self:expect(judge(at(100, 0, 0, 20)), "hidden", "one three fifths covered")
    shot.blocked = function() return false end

    shot.lit = function() return 0.1 end
    self:expect(judge(at(100, 0, 0, 20)), "in shadow", "a dark one")
    self:expect(judge(at(100, 0, 0, 20), true), nil, "a self-lit one")
    shot.lit = function() return 1 end
    self:expect(judge(at(10, 0, 0, 20), true, true), "inside it", "a storm round the camera")

    local function battle(count, radius)
        local ships = {}
        for i = 0, count - 1 do
            ships[#ships + 1] = at(100, (i % 5 - 2) * 6, (math.floor(i / 5) - 2) * 6, radius)
        end
        return PhotoJudge.judge(shot, { shape = "ships", ships = ships, minFill = 0.005, goodFill = 0.03,
            minShips = 20, minShipSize = 0.004 })
    end
    self:expect(battle(25, 1.5), nil, "25 ships ahead")
    self:expect(battle(5, 1.5), "too few ships", "5 ships")
    self:expect(battle(25, 0.1), "more than dots", "25 specks")
    shot.blocked = function() return true end
    self:expect(battle(25, 1.5), "only 0 of 20 ships in sight", "25 covered ships")

    local crop = PhotoJudge.cropOf(1600, 900, 2.35)
    self:check(crop.w == 1600 and math.abs(crop.h - 1600 / 2.35) < 1e-6 and crop.x == 0, "a wide frame crops bars")
    crop = PhotoJudge.cropOf(1600, 900, 1)
    self:check(crop.w == 900 and crop.x == 350, "a square frame crops the sides")
    self:leavePhoto()
end

-- Commissions --------------------------------------------------------------------------------------------

function PhotoCommissionTest:openCommissions()
    waitUntil("two stations the player knows", 60, function() return #clients() >= 2 end)
    local stations = clients()
    for _, station in ipairs(stations) do
        AccountManager:deposit(AccountManager:accountOf(station), 100000, "test")
    end

    -- The world's own storms would pass the storm commission from behind another subject.
    WeatherSystem:clear()
    self:raiseShips()

    local posted = PhotoProjectSystem:post(ship())
    self:check(posted ~= nil, "a station posts a commission")
    for _ = 1, 40 do PhotoProjectSystem:post(ship()) end
    local perStation, asked, twice = {}, {}, 0
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Photo" and data:isOpen() then
            perStation[data.ownerId] = (perStation[data.ownerId] or 0) + 1
            local key = data.target.subject .. ":" .. (data.target.entity or 0)
            if asked[key] then twice = twice + 1 end
            asked[key] = true
            self:check(data.escrow >= PhotoProjectSystem.minFee, "a commission holds its fee (%d)", data.escrow)
        end
    end
    local most = 0
    for _, station in ipairs(stations) do most = math.max(most, perStation[station.id] or 0) end
    self:check(most <= PhotoProjectSystem.maxPerStation, "at most %d a station (%d)",
        PhotoProjectSystem.maxPerStation, most)
    self:check(twice == 0, "no subject is asked for twice (%d)", twice)

    local planet = Query.select({ kind = "body", known = "located", where = { { "type", is = "planet" } },
        near = "player", order = "nearest" }, Query.context({ player = ship() }))[1]
    for entity in Registry:view(CelestialComponents.Planet) do planet = planet or entity end
    local planetType = planet and QueryKinds.get("body").props.planetType.get(planet)
    self:check(planetType ~= nil and PhotoSubjectDefs.get("planet:" .. tostring(planetType)) ~= nil,
        "the system has a planet that is a subject (%s)", tostring(planetType))
    self.client, self.planet, self.planetSubject = stations[1], planet, "planet:" .. tostring(planetType)
    self.other = stations[2]
    local function open(subject, thing)
        local project = PhotoProjectSystem:commission(self.client, PhotoSubjectDefs.get(subject), thing)
        self:check(project ~= nil, "a %s commission opens", subject)
        return project
    end
    local projects = {
        planet = open(self.planetSubject, planet),
        station = open("station", self.other),
        battle = open("battle"),
        storm = open("storm"),
    }
    waitUntil("the contracts", 60, function()
        for _, name in ipairs({ "planet", "station", "battle", "storm" }) do
            local data = ProjectManager:dataOf(projects[name])
            if not (data and data.contract) then return false end
        end
        return true
    end)

    local row
    for _, r in ipairs(PlayerContracts:open()) do
        if r.project == projects.planet then row = r end
    end
    local budget = ProjectManager:dataOf(projects.planet).contract.payout
    self:check(row ~= nil and row.kind == "photo" and row.playable and row.pay == budget
        and row.text:find("Photograph", 1, true) == 1 and not row.text:find("Entity", 1, true),
        "the board shows the commission, by no name of a kind of entity (%s)",
        row and row.text or "none")

    self.missions = {}
    for _, name in ipairs({ "planet", "station", "battle", "storm" }) do
        local mission = ContractMissions.track(projects[name], "photo")
        self:check(mission ~= nil and MissionManager:dataOf(mission).kind == "PhotoCommission"
            and stepKind(mission) == "Photograph", "tracking the %s commission makes it a mission", name)
        if not mission then error("no mission to go on with") end
        self.missions[name] = mission
    end
    local line = MissionHud.lineOf(self.missions.planet)
    self:check(line.title:find("Photo of", 1, true) == 1 and line.step:find("Photograph", 1, true) == 1
        and line.mark ~= nil, "it reads as a picture to take, and marks the planet (%s: %s)",
        tostring(line.title), tostring(line.step))
end

---The planet's and the station's commissions, accepted in that order: which one photo mode goes by.
function PhotoCommissionTest:twoCommissions()
    local planet, station = self.missions.planet, self.missions.station
    local t = self.planet:get(PhysicsComponents.Transform)
    local p, radius = t:getPos(), t:getScale()
    local body = bodyOf(self.other)
    local s, size = body:getPos(), body:getBoundingRadius()
    s = Position(s.x, s.y, s.z)
    local atPlanet = { along(p, starward(p), 3 * radius), p }
    local atStation = { along(s, starward(s), 3 * size), s }
    ---What a mission's commission asks for, in the words it is told in.
    local function wordsOf(mission)
        local project = MissionManager:viewOf(mission).ctx.roles.contract
        return PhotoMissions.describe(ProjectManager:dataOf(project).contract)
    end
    local function subjectOf(mission) return (wordsOf(mission):gsub("^%l", string.upper)) end
    local function case(what, tracked, view, mission, ok, other)
        self:aim(view[1], view[2])
        MissionSystem.trackedId = tracked and tracked.id or nil
        PhotoModeSystem.verdict = nil
        local stop = Engine:getTime() + AIM_SECONDS
        while Engine:getTime() < stop do coroutine.yield() end
        local aim = PhotoModeSystem.aim
        self:check(aim ~= nil and aim.subject == subjectOf(mission) and aim.verdict.ok == ok and aim.other == other,
            "two commissions, %s: %s", what,
            aim and string.format("%s, %s%s", aim.subject, aim.verdict.ok and "passes" or aim.verdict.reason,
                aim.other and ", not the tracked one" or "") or "nothing")
    end

    self:enterPhoto()
    local away
    for _, axis in ipairs({ { 0, 1, 0 }, { 0, -1, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
        local view = { atStation[1], along(atStation[1], Vec3f(axis[1], axis[2], axis[3]), size) }
        self:aim(view[1], view[2])
        if verdictOf(self.planetSubject, self.planet).fill == 0 and verdictOf("station", self.other).fill == 0 then
            away = view
            break
        end
    end
    self:check(away ~= nil, "two commissions: a view with neither subject in it")
    away = away or atStation
    case("the second tracked, looking at it", station, atStation, station, true, false)
    case("the second tracked, looking at the first", station, atPlanet, planet, true, true)
    case("the first tracked, looking at the second", planet, atStation, station, true, true)
    case("the second tracked, neither in the picture", station, away, station, false, false)
    case("none tracked, looking at the second", nil, atStation, station, true, false)
    case("none tracked, looking at the first", nil, atPlanet, planet, true, false)
    case("none tracked, neither in the picture", nil, away, planet, false, false)
    if TWO then
        self:aim(atPlanet[1], atPlanet[2])
        MissionSystem:track(station)
        local text = self:shutter()
        self:check(PhotoMissions.recordOf(planet) ~= nil and PhotoMissions.recordOf(station) == nil
            and text:find("For " .. wordsOf(planet), 1, true) == 1,
            "a picture of the one not tracked counts for it, and says so (%s)", text)
        self:picture("two-shutter")
    end
    self:leavePhoto()
end

---Puts a station close before the camera at `eye`, looking at `p`, until the planet is hidden, pictures
---it and puts the station back. It is a commission's too, whose picture passes then: photo mode turns to that one.
function PhotoCommissionTest:hiddenPlanet(eye, p)
    local body = bodyOf(self.other)
    local home = body:getPos()
    home = Position(home.x, home.y, home.z)
    local size = body:getBoundingRadius()
    local found
    for _, k in ipairs({ 1.6, 1.25, 1.0, 0.8 }) do
        -- Out of photo mode: physics has to step for a line of sight to meet what was moved.
        self:leavePhoto()
        body:setPos(along(eye, direction(eye, p), k * size))
        wait(AIM_FRAMES * 2)
        self:enterPhoto()
        self:aim(eye, p)
        local verdict = verdictOf(self.planetSubject, self.planet)
        if not verdict.ok and verdict.reason:find("hidden", 1, true) then
            found = verdict
            break
        end
    end
    self:check(found ~= nil, "a station close before the camera hides the planet")
    if found then
        MissionSystem:track(self.missions.planet)
        PhotoModeSystem.verdict = nil
        local stop = Engine:getTime() + AIM_SECONDS
        while Engine:getTime() < stop do coroutine.yield() end
        local aim = PhotoModeSystem.aim
        self:check(aim ~= nil and aim.other and aim.verdict.ok and aim.def.form == "station",
            "with the planet hidden the live check turns to the station before it (%s)", aim and aim.subject or "none")
        self:picture("06-hidden")
    end
    self:leavePhoto()
    body:setPos(home)
    wait(AIM_FRAMES * 2)
    self:enterPhoto()
end

function PhotoCommissionTest:planetPictures()
    self:enterPhoto()
    local t = self.planet:get(PhysicsComponents.Transform)
    local p, radius = t:getPos(), t:getScale()
    local sun = starward(p)
    local lit, dark, far = along(p, sun, 3 * radius), along(p, sun, -3 * radius), along(p, sun, 60 * radius)
    local mission = self.missions.planet
    local function case(name, reason, what)
        local verdict = verdictOf(self.planetSubject, self.planet)
        self:expect(verdict, reason, what)
        self:live(name, mission, verdict)
    end

    self:aim(lit, along(lit, sun, radius))
    case("01-not-in-frame", "not in the frame", "the planet behind the camera")
    self:aim(dark, p)
    case("02-shadow", "in shadow", "its night side")
    -- From the side of the night: the way to the day is on the screen.
    local round = math.sqrt(sun.x * sun.x + sun.z * sun.z)
    if round > 0.1 then
        local c, s = math.cos(math.rad(130)), math.sin(math.rad(130)) / round
        self:aim(along(p, { x = sun.x * c + sun.z * s, y = sun.y * c, z = sun.z * c - sun.x * s }, 3 * radius), p)
        case("02-shadow-side", "in shadow", "its night side, from beside it")
    end
    self:aim(far, p)
    -- Where the picture is taken from: a failure here is the camera's place, or what the judge makes of it.
    local eye = CameraManager:getEye()
    Log.Info("PhotoCommissionTest: far off, %.1f radii from the planet (%.1f from where the camera was put), fov "
        .. "%.1f, radius x%.2f, %.3f %% of the picture", eye:distance(t:getPos()) / t:getScale(),
        eye:distance(far) / radius, CameraManager:getFov(), t:getScale() / radius,
        verdictOf(self.planetSubject, self.planet).fill * 100)
    case("03-too-small", "too small", "the planet from far off")
    local count = PhotoFolder.count()
    self:check(self:shutter():find("too small", 1, true) ~= nil, "the shutter tells why")
    local path = self.lastSaved
    self:check(path ~= nil and path:find("/photo .+%.webp$") ~= nil and File.Exists(path)
        and PhotoFolder.count() == count + 1 and PhotoFolder.used() > 0 and PhotoModeSystem.verdictFile == "saved",
        "the picture is saved and counted (%s, %s)", tostring(path), PhotoFolder.sizeText(PhotoFolder.used()))
    self:picture("04-shutter-too-small")
    local room = GameState.render.photoSpace
    GameState.render.photoSpace = PhotoFolder.used() / 1e9 * 0.999
    self:check(self:shutter():find("too small", 1, true) ~= nil and self.lastSaved == nil
        and (PhotoModeSystem:currentNote() or ""):find("Not saved", 1, true) == 1 and PhotoFolder.count() == count + 1
        and PhotoModeSystem.verdictFile == "full" and File.Exists(path or ""),
        "with no room for pictures it is judged, not saved, says so, and nothing is deleted")
    self:picture("04-full-folder")
    GameState.render.photoSpace = room
    self:check(stepKind(mission) == "Photograph" and not PhotoMissions.recordOf(mission),
        "a failed picture leaves the mission waiting")

    -- Turned away from the planet until the frame's edge cuts it.
    local flat = math.sqrt(sun.x * sun.x + sun.z * sun.z)
    local side = flat > 0.1 and { x = sun.z / flat, y = 0, z = -sun.x / flat } or { x = 1, y = 0, z = 0 }
    local verdict
    for k = 1, 32 do
        self:aim(lit, along(p, side, k * radius * 0.25))
        verdict = verdictOf(self.planetSubject, self.planet)
        if not verdict.ok then break end
    end
    self:expect(verdict, "cut off", "the planet over the frame's edge")
    self:live("05-cut-off", mission, verdict)

    self:ringFollows(lit, p, side, radius)
    self:hiddenPlanet(lit, p)

    self:aim(lit, p)
    local shot = PhotoScene.shot()
    local behind, before = along(p, sun, -2 * radius), along(p, sun, 1.5 * radius)
    self:check(shot.blocked(behind.x, behind.y, behind.z) and not shot.blocked(before.x, before.y, before.z),
        "the planet hides what is behind it, and nothing in front")
    case("07-pass", nil, "its day side")
    local files = PhotoFolder.count()
    PhotoModeSystem:act("ContractShot")
    local text = PhotoModeSystem:currentVerdict() or ""
    self:check(PhotoModeSystem.verdictFile == "none" and not RenderCoreSystem:isHiResShotPending(),
        "a picture for the contract alone makes no file")
    self:picture("08-contract-only")
    PhotoFolder.refresh()
    self:check(PhotoFolder.count() == files, "nor does one turn up (%d, %d)", PhotoFolder.count(), files)
    local record = PhotoMissions.recordOf(mission)
    self:check(text:find("pays", 1, true) ~= nil and record ~= nil and record.score > 0,
        "a day side picture passes (%s)", text)
    self:check(stepKind(mission) == "Dock", "the mission moves on to the hand-in (%s)", tostring(stepKind(mission)))
    local data = ProjectManager:dataOf(MissionManager:viewOf(mission).ctx.roles.contract)
    self:check(data.failIf[1] == "Gone" and data.failIf.entity == self.client.id,
        "with the picture taken only the client's end lapses it")

    local score = record and record.score or 0
    self:aim(along(p, sun, 6 * radius), p)
    self:shutter()
    self:picture("08-file-saved")
    record = PhotoMissions.recordOf(mission)
    self:check(record ~= nil and record.score >= score, "a worse picture does not replace it (%s, %s)",
        tostring(record and record.score), tostring(score))
end

---What a crash left of a picture half written is gone once photo mode opens; another game may still write a new one.
function PhotoCommissionTest:clearsUnfinished()
    self:leavePhoto()
    local new = PhotoFolder.newPath() .. ".part"
    local old = SHOT_DIR .. "photo 2020-01-02 03-04-05.webp.part"
    self:check(File.WriteCstr(old, "x") and File.WriteCstr(new, "x"), "two unfinished pictures are there")
    self:enterPhoto()
    self:check(not File.Exists(old) and File.Exists(new), "photo mode clears the old unfinished picture alone")
    os.remove(new)
    self:leavePhoto()
end

---Freezes the time before the planet's day side and turns a quarter away from it: the exposure goes on by the clock.
---Then, in a run for this alone, back to the planet for its contract's picture.
function PhotoCommissionTest:frozenLight()
    local t = self.planet:get(PhysicsComponents.Transform)
    local p, radius = t:getPos(), t:getScale()
    local sun = starward(p)
    local lit = along(p, sun, 3 * radius)
    local flat = math.sqrt(sun.x * sun.x + sun.z * sun.z)
    local side = flat > 0.1 and { x = sun.z / flat, y = 0, z = -sun.x / flat } or { x = 1, y = 0, z = 0 }

    self:enterPhoto()
    MissionSystem:track(self.missions.planet)
    local adapted = 0
    local update = ExposureManager.update
    ExposureManager.update = function(manager, scene, depth, w, h, dt)
        adapted = adapted + dt
        return update(manager, scene, depth, w, h, dt)
    end
    ---How long the exposure followed the view for, of the seconds by the clock.
    local function settle()
        adapted = 0
        local start = Engine:getTime()
        while Engine:getTime() < start + EXPOSE_SECONDS do coroutine.yield() end
        return adapted / (Engine:getTime() - start)
    end
    self:aim(lit, p)
    settle()
    self:picture("frozen-1-planet")
    self:aim(lit, along(lit, side, radius))
    local share = settle()
    self:check(GameState.paused and share > 0.5, "with the time frozen the exposure follows the camera (%.0f %%)",
        share * 100)
    ExposureManager.update = update
    self:picture("frozen-2-quarter-turn")
    if not FROZEN then return self:leavePhoto() end

    if SHOTS then
        RenderCoreSystem:requestHiResShot(SHOTS .. "/frozen-3-saved.webp", Config.render.photo.shotScale)
        waitUntil("the picture", 60, function() return not RenderCoreSystem:isHiResShotPending() end)
        self:check(File.Exists(SHOTS .. "/frozen-3-saved.webp"), "the picture of the quarter turn is saved")
    end
    self:aim(lit, p)
    settle()
    self:picture("frozen-4-planet-again")
    PhotoModeSystem:act("ContractShot")
    self:picture("frozen-5-after-contract-shot")
    self:check(PhotoMissions.recordOf(self.missions.planet) ~= nil, "the contract has its picture")
    self:leavePhoto()
end

---Turns the camera past the planet, a step a frame: the ring drawn stays where the judge rings it, also in
---the frames in which the live check does not judge.
function PhotoCommissionTest:ringFollows(eye, p, side, radius)
    MissionSystem:track(self.missions.planet)
    self:aim(eye, p)
    wait(AIM_FRAMES)
    local first, last, worst, frames = nil, nil, 0, 0
    for i = 1, 40 do
        local d = direction(eye, along(p, side, i * radius * 0.02))
        PhotoModeSystem.controller:place(eye, Quat.FromLookUp(Vec3f(d.x, d.y, d.z), Vec3f(0, 1, 0)))
        -- Neighbouring frames' pictures, in which a ring that lags would be off.
        if SHOTS and i >= 20 and i <= 22 then self.pendingShot = string.format("%s/turning-%d.png", SHOTS, i) end
        coroutine.yield()
        local drawn, judged = PhotoContract.ring, verdictOf(self.planetSubject, self.planet).ring
        if drawn and judged then
            frames, first, last = frames + 1, first or judged, judged
            worst = math.max(worst, math.abs(drawn.x - judged.x), math.abs(drawn.y - judged.y))
        end
    end
    local way = first and math.max(math.abs(last.x - first.x), math.abs(last.y - first.y)) or 0
    self:check(frames >= 35 and way > 40 and worst <= 2 * way / frames,
        "the ring follows the planet each frame (%.1f px off at most, over %.0f px in %d frames)", worst, way, frames)
end

function PhotoCommissionTest:stationPicture()
    local body = bodyOf(self.other)
    local p, radius = body:getPos(), body:getBoundingRadius()
    self:aim(along(p, starward(p), 3 * radius), p)
    local verdict = verdictOf("station", self.other)
    self:expect(verdict, nil, "the station from close by")
    self:live("09-station", self.missions.station, verdict)
    -- With no room for a file the picture counts all the same.
    local room = GameState.render.photoSpace
    GameState.render.photoSpace = 0
    self:shutter()
    self:check(PhotoMissions.recordOf(self.missions.station) ~= nil and self.lastSaved == nil,
        "its commission has its picture, without a file")
    GameState.render.photoSpace = room
end

---Launches the test's own ships, far above the player, to stage its battles with: the world's are
---busy, and a quiet system has too few.
function PhotoCommissionTest:raiseShips()
    local here = QueryKinds.positionOf(ship())
    self.fleet = {}
    for i = 1, BATTLE_SHIPS + ASIDE_SHIPS do
        self.fleet[i] = SpawnerSystem:spawnAgent({ kind = "Fighter", economy = false,
            position = Position(here.x + 0.2 * i, here.y + metres(50e3), here.z) })
    end
    wait(SETTLE_FRAMES)
end

function PhotoCommissionTest:battlePictures()
    local ships = { unpack(self.fleet, 1, BATTLE_SHIPS) }
    local aside = { unpack(self.fleet, BATTLE_SHIPS + 1) }
    local size = 0
    for _, entity in ipairs(ships) do size = math.max(size, bodyOf(entity):getBoundingRadius()) end
    local here = QueryKinds.positionOf(ship())
    local eye = Position(here.x, here.y + metres(30e3), here.z)
    local centre = Position(eye.x + 30 * size, eye.y, eye.z)
    for i, entity in ipairs(ships) do
        local column, row = (i - 1) % 6, math.floor((i - 1) / 6)
        local body = bodyOf(entity)
        body:setPos(Position(centre.x, centre.y + (row - 1.5) * 4 * size, centre.z + (column - 2.5) * 4 * size))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    for i, entity in ipairs(aside) do
        local body = bodyOf(entity)
        body:setPos(Position(eye.x, eye.y + 100, eye.z + i * 4 * size))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    ContactIndex:invalidate()
    local mission = self.missions.battle
    local function case(name, reason, what)
        local verdict = verdictOf("battle")
        self:expect(verdict, reason, what)
        self:live(name, mission, verdict)
        return verdict
    end
    self:aim(eye, centre)
    case("10-no-battle", "there is no battle", "ships that do not fight")
    local function fire()
        for _, group in ipairs({ ships, aside }) do
            for i, entity in ipairs(group) do DamageEvents:report(entity.id, group[i % #group + 1], 1) end
        end
    end

    fire()
    -- Turned away until too few of them are in the frame.
    for k = 1, 60 do
        self:aim(eye, Position(centre.x, centre.y, centre.z + k * 2 * size))
        local verdict = verdictOf("battle")
        if not verdict.ok and verdict.reason:find("too few", 1, true) then break end
    end
    case("11-too-few", "too few ships", "half the battle out of the frame")
    -- Drawn back until they are dots.
    for k = 1, 8 do
        local from = Position(centre.x - 30 * size * 2 ^ k, centre.y, centre.z)
        self:aim(from, centre)
        local verdict = verdictOf("battle")
        if not verdict.ok and verdict.reason:find("dots", 1, true) then break end
    end
    case("12-dots", "more than dots", "the battle from far off")

    self:aim(eye, centre)
    local verdict = case("13-battle", nil, "the same ships firing")
    self:check((verdict.shown or 0) >= 20, "it shows 20 ships or more (%s)", tostring(verdict.shown))
    self:shutter()
    self:check(PhotoMissions.recordOf(mission) ~= nil and stepKind(mission) == "Dock",
        "the battle commission has its picture")
end

-- A storm of the test's own, far below the player: the only one there is.
function PhotoCommissionTest:stormPicture()
    local mission = self.missions.storm
    local here = QueryKinds.positionOf(ship())
    local radius = metres(4000e3)
    local centre = Position(here.x, here.y - 10 * radius, here.z)
    WeatherSystem:clear()
    -- Two more the marker passes over: one too weak to picture, closer by, and one far off.
    local function form(x, y, strength)
        WeatherSystem:formStorm(x, y, centre.z, radius, 1, 1e6)
        local formed = WeatherSystem:getStorms()
        local storm = formed[#formed].storm
        storm.age, storm.strength = Config.game.weather.rampS, strength
    end
    form(here.x, here.y - 3 * radius, 0.1)
    form(centre.x + 30 * radius, centre.y, 1)
    form(centre.x, centre.y, 1)
    local mark = MissionHud.lineOf(mission).mark
    self:check(mark ~= nil and math.abs(mark.position.x - centre.x) < 1 and math.abs(mark.position.y - centre.y) < 1,
        "the mission marks the nearest storm that can be pictured")
    WeatherSystem:endStorm(2)
    WeatherSystem:endStorm(1)
    local function case(name, reason, what)
        local verdict = verdictOf("storm")
        self:expect(verdict, reason, what)
        self:live(name, mission, verdict)
    end

    self:aim(centre, Position(centre.x + radius, centre.y, centre.z))
    case("14-inside-storm", "inside it", "a storm round the camera")
    self:shutter()
    self:aim(Position(centre.x - 3 * radius, centre.y, centre.z), centre)
    case("15-storm", nil, "the storm from outside")
    WeatherSystem:clear()
    self:expect(verdictOf("storm"), "there is no storm", "a world without storms")
    self:check(stepKind(mission) == "Photograph", "the storm commission still waits")
    self:leavePhoto()
    self:check(PhotoModeSystem.aim == nil, "out of photo mode there is no live check")
end

-- Save, hand-in, lapse ------------------------------------------------------------------------------------

---The photo missions, by the subject their contract asks for.
local function missionsBySubject()
    local out, count = {}, 0
    for _, mission in ipairs(MissionManager:active()) do
        if MissionManager:dataOf(mission).kind == "PhotoCommission" then
            local project = MissionManager:viewOf(mission).ctx.roles.contract
            local data = ProjectManager:dataOf(project)
            out[data.target.subject] = { mission = mission, project = project, data = data }
            count = count + 1
        end
    end
    return out, count
end

function PhotoCommissionTest:saveAndLoad()
    local scores = {}
    for name, mission in pairs(self.missions) do
        local record = PhotoMissions.recordOf(mission)
        scores[name] = record and record.score
    end
    local planetName = QueryKinds.get("body").props.name.get(self.planet)
    local planetSubject = self.planetSubject
    -- Saved over frames, as the player saves: the game holds the world still meanwhile.
    self:check(self:saveGame(SLOT, { quiet = true }), "the game starts saving")
    waitUntil("the save to end", 60, function() return not self.saveJob end)
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    wait(2)
    waitUntil("the save to load", 180, function() return not self.loadJob and ship() ~= nil end)
    wait(SETTLE_FRAMES)

    local found, count = missionsBySubject()
    self:check(count == 4, "the four missions come back (%d)", count)
    local planet, station, battle, storm = found[planetSubject], found.station, found.battle, found.storm
    if not (planet and station and battle and storm) then error("missions are missing after the load") end
    self.loaded = { planet = planet, station = station, battle = battle, storm = storm }
    for _, name in ipairs({ "planet", "station", "battle" }) do
        local entry = self.loaded[name]
        local record = PhotoMissions.recordOf(entry.mission)
        self:check(record ~= nil and record.score == scores[name] and stepKind(entry.mission) == "Dock",
            "the %s picture comes back with its score", name)
        local client = MissionManager:viewOf(entry.mission).ctx.roles.station
        self:check(entry.data.failIf[1] == "Gone" and client ~= nil and Registry:hasEntity(client),
            "the %s commission keeps its client", name)
    end
    self:check(stepKind(storm.mission) == "Photograph", "the storm commission still waits for its picture")
    local thing = planet.data.contract.entity
    local entity = thing and Registry:alive(thing)
    self:check(entity ~= nil and QueryKinds.get("body").props.name.get(entity) == planetName,
        "the planet commission still asks for its planet (%s)", tostring(planetName))
end

---A commission given up after its picture passed has its time limit again.
function PhotoCommissionTest:giveUp()
    local function photograph(mission)
        for _, step in ipairs(MissionManager:dataOf(mission).steps) do
            if step.kind == "Photograph" then return step end
        end
    end
    local limit = photograph(self.loaded.planet.mission).timeLimit
    self:check(limit ~= nil and limit[1] == "Any", "a kept picture notes the time limit it ends, through a save")
    local named, contract = {}, self.loaded.planet.data.contract
    for _, part in ipairs(limit or {}) do
        if rawtype(part) == "table" and part[1] == "Gone" then named[#named + 1] = part.entity end
    end
    self:check(named[1] == contract.station and named[2] == contract.entity,
        "which names the client and the subject as they are after the load (%s, %s)", tostring(named[1]),
        tostring(named[2]))
    -- As `keep` leaves it, the storm one having no picture to keep yet.
    local storm = self.loaded.storm
    local step = photograph(storm.mission)
    step.photo, step.timeLimit = { score = 0.5, path = "", at = 0 }, storm.data.failIf
    storm.data.failIf = { "Gone", entity = storm.data.contract.station }
    MissionSystem:drop(storm.mission)
    self:check(storm.data:isOpen() and storm.data.failIf[1] == "Any",
        "a commission given up with a picture taken has its time limit again (%s)", tostring(storm.data.failIf[1]))
    storm.mission = ContractMissions.track(storm.project, "photo")
    self:check(storm.mission ~= nil, "and can be tracked again")
    if not storm.mission then error("no mission to lapse") end
end

function PhotoCommissionTest:handIn()
    local client = MissionManager:viewOf(self.loaded.planet.mission).ctx.roles.station
    local due = 0
    for _, name in ipairs({ "planet", "station", "battle" }) do
        local entry = self.loaded[name]
        local record = PhotoMissions.recordOf(entry.mission)
        due = due + ProjectMethods.photoPay(entry.data, record and record.score or 0)
    end
    -- The harbour takes its fees out of the same account, whenever its pass falls.
    local harbour = require('Modules.Economy.Systems.HarbourSystem')
    harbour.dockingFee, harbour.berthPerHour = 0, 0
    local before = PlayerManager:credits()
    local body = bodyOf(client)
    local p, r = body:getPos(), body:getBoundingRadius()
    bodyOf(ship()):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    bodyOf(ship()):setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    waitUntil("the client's port in reach", 30, function() return PlayerDockingSystem.inReach == client end)
    self:check(PlayerDockingSystem:dock(), "the player asks to dock at the client")
    waitUntil("the docking", 90, function() return PlayerDockingSystem:isDocked() end)
    wait(SETTLE_FRAMES)
    for _, name in ipairs({ "planet", "station", "battle" }) do
        local entry = self.loaded[name]
        local data = MissionManager:dataOf(entry.mission)
        self:check(data.status == "complete" and entry.data.status == "done", "the %s picture is handed in (%s, %s)",
            name, data.status, entry.data.status)
    end
    self:check(due > 0 and PlayerManager:credits() - before == due, "the player is paid for each (%s of %d)",
        tostring(PlayerManager:credits() - before), due)

    -- The pay as the player reads it: a finished commission's card over the account.
    self:check(DockedScreen.show("Finances"), "the Finances screen opens")
    local card
    local stop = Engine:getTime() + 60
    while not card and Engine:getTime() < stop do
        local c = MissionRenderSystem.card
        if c and c.kind == "end" and c.outcome == "complete" then card = c end
        coroutine.yield()
    end
    self:check(card ~= nil, "a card says the commission is complete (%s)", card and card.title or "none")
    wait(SETTLE_FRAMES)
    self:picture("16-paid")

    -- The job board at the client: the commissions still open.
    local shown = false
    for _, row in ipairs(PlayerContracts:open()) do shown = shown or row.kind == "photo" end
    self:check(shown, "the board lists the photo commissions still open")
    self:check(DockedScreen.show("Contracts"), "the Contracts screen opens")
    wait(SETTLE_FRAMES)
    self:picture("17-board")
end

function PhotoCommissionTest:lapse()
    local storm = self.loaded.storm
    storm.data.failIf = { "After", time = 0 }
    ProjectSystem:check()
    wait(SETTLE_FRAMES)
    self:check(storm.data.status == "failed" and MissionManager:dataOf(storm.mission).status == "failed",
        "a lapsed commission fails its mission (%s, %s)", storm.data.status,
        MissionManager:dataOf(storm.mission).status)
end

return PhotoCommissionTest
