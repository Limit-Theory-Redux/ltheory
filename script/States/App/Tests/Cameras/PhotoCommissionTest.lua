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
--   LTHEORY_PHOTO_SEED   the universe seed (default 7)

local Scenarios           = require('Config.Scenarios')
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
local ContractMissions    = require('Modules.Missions.Sources.ContractMissions')
local PhotoMissions       = require('Modules.Missions.Sources.PhotoMissions')
local CameraManager       = require('Modules.Cameras.Managers.CameraManager')
local PhotoJudge          = require('Modules.Cameras.Managers.PhotoJudge')
local PhotoScene          = require('Modules.Cameras.Managers.PhotoScene')
local PhotoModeSystem     = require('Modules.Cameras.Systems.PhotoModeSystem')
local RenderCoreSystem    = require('Modules.Rendering.Systems.RenderCoreSystem')
local ContactIndex        = require('Modules.Constructs.Systems.ContactIndex')
local ConstructComponents = require('Modules.Constructs.Components')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local ProjectManager      = require('Modules.Projects.Managers.ProjectManager')
local ProjectMethods      = require('Modules.Projects.Managers.ProjectMethods')
local ProjectSystem       = require('Modules.Projects.Systems.ProjectSystem')
local PhotoProjectSystem  = require('Modules.Projects.Systems.PhotoProjectSystem')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local WeatherSystem       = require('Modules.Weather.Systems.WeatherSystem')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local SimPacing           = require('States.App.Tests.Support.SimPacing')

local MissionManager = Missions.Manager

---@class PhotoCommissionTest: LimitTheoryRedux
local PhotoCommissionTest = Subclass("PhotoCommissionTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
PhotoCommissionTest.autostartScenario = scenario
PhotoCommissionTest.autostartSeed = tonumber(os.getenv('LTHEORY_PHOTO_SEED')) or 7

local TIME_SCALE = 4
-- Frames before the world is used: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30
-- Frames the camera's matrices take to follow a move.
local AIM_FRAMES = 3
local BATTLE_SHIPS = 24
local SLOT = "test-photo"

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

function PhotoCommissionTest:run()
    wait(SETTLE_FRAMES)
    waitUntil("the player's ship", 60, function() return PlayerManager:getShip() ~= nil end)
    self:judgeChecks()
    self:openCommissions()
    self:planetPictures()
    self:stationPicture()
    self:battlePictures()
    self:stormPicture()
    self:saveAndLoad()
    self:handIn()
    self:lapse()
    self:finish()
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
    waitUntil("the picture", 30, function() return not RenderCoreSystem:isHiResShotPending() end)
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

local function stepKind(mission)
    local step = MissionManager:dataOf(mission):currentStep()
    return step and step.kind
end

-- The judge ----------------------------------------------------------------------------------------------

function PhotoCommissionTest:judgeChecks()
    self:enterPhoto()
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
        and row.text:find("Photograph", 1, true) == 1, "the board shows the commission (%s)",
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

function PhotoCommissionTest:planetPictures()
    self:enterPhoto()
    local t = self.planet:get(PhysicsComponents.Transform)
    local p, radius = t:getPos(), t:getScale()
    local sun = starward(p)
    local lit, dark, far = along(p, sun, 3 * radius), along(p, sun, -3 * radius), along(p, sun, 60 * radius)

    self:aim(lit, along(lit, sun, radius))
    self:expect(verdictOf(self.planetSubject, self.planet), "not in the frame", "the planet behind the camera")
    self:aim(dark, p)
    self:expect(verdictOf(self.planetSubject, self.planet), "in shadow", "its night side")
    self:aim(far, p)
    self:expect(verdictOf(self.planetSubject, self.planet), "too small", "the planet from far off")
    self:check(self:shutter():find("too small", 1, true) ~= nil, "the shutter tells why")
    self:check(stepKind(self.missions.planet) == "Photograph" and not PhotoMissions.recordOf(self.missions.planet),
        "a failed picture leaves the mission waiting")

    self:aim(lit, p)
    local shot = PhotoScene.shot()
    local behind, before = along(p, sun, -2 * radius), along(p, sun, 1.5 * radius)
    self:check(shot.blocked(behind.x, behind.y, behind.z) and not shot.blocked(before.x, before.y, before.z),
        "the planet hides what is behind it, and nothing in front")
    local text = self:shutter()
    local record = PhotoMissions.recordOf(self.missions.planet)
    self:check(text:find("pays", 1, true) ~= nil and record ~= nil and record.score > 0,
        "a day side picture passes (%s)", text)
    self:check(stepKind(self.missions.planet) == "Dock", "the mission moves on to the hand-in (%s)",
        tostring(stepKind(self.missions.planet)))
    local data = ProjectManager:dataOf(MissionManager:viewOf(self.missions.planet).ctx.roles.contract)
    self:check(data.failIf[1] == "Gone" and data.failIf.entity == self.client.id,
        "with the picture taken only the client's end lapses it")

    local score = record and record.score or 0
    self:aim(along(p, sun, 6 * radius), p)
    self:shutter()
    record = PhotoMissions.recordOf(self.missions.planet)
    self:check(record ~= nil and record.score >= score, "a worse picture does not replace it (%s, %s)",
        tostring(record and record.score), tostring(score))
end

function PhotoCommissionTest:stationPicture()
    local body = bodyOf(self.other)
    local p, radius = body:getPos(), body:getBoundingRadius()
    self:aim(along(p, starward(p), 3 * radius), p)
    self:expect(verdictOf("station", self.other), nil, "the station from close by")
    self:shutter()
    self:check(PhotoMissions.recordOf(self.missions.station) ~= nil, "its commission has its picture")
end

---Ships of the world, flying, to stage a battle with.
local function spareShips()
    local out = {}
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        local entity = agent.entity
        if entity ~= ship() and Registry:hasEntity(entity) and entity:get(ConstructComponents.ShipData)
            and entity:get(PhysicsComponents.RigidBody) and not DockingSystem:isDocked(entity) then
            out[#out + 1] = entity
            if #out == BATTLE_SHIPS then break end
        end
    end
    return out
end

function PhotoCommissionTest:battlePictures()
    local ships = spareShips()
    self:check(#ships == BATTLE_SHIPS, "the world has ships to stage a battle with (%d)", #ships)
    if #ships < BATTLE_SHIPS then return end
    local size = 0
    for _, entity in ipairs(ships) do size = math.max(size, bodyOf(entity):getBoundingRadius()) end
    local here = QueryKinds.positionOf(ship())
    local eye = Position(here.x, here.y + metres(30e3), here.z)
    local centre = Position(eye.x + 30 * size, eye.y, eye.z)
    for i, entity in ipairs(ships) do
        local column, row = (i - 1) % 6, math.floor((i - 1) / 6)
        local body = bodyOf(entity)
        body:setPos(Position(centre.x, centre.y + (row - 1.5) * 4 * size, centre.z + (column - 2.5) * 4 * size))
        body:setVelocity(Vec3f(0, 0, 0))
    end
    ContactIndex:invalidate()
    self:aim(eye, centre)
    self:expect(verdictOf("battle"), "there is no battle", "ships that do not fight")
    for i, entity in ipairs(ships) do DamageEvents:report(entity.id, ships[i % #ships + 1], 1) end
    local verdict = verdictOf("battle")
    self:expect(verdict, nil, "the same ships firing")
    self:check((verdict.shown or 0) >= 20, "it shows 20 ships or more (%s)", tostring(verdict.shown))
    self:shutter()
    self:check(PhotoMissions.recordOf(self.missions.battle) ~= nil and stepKind(self.missions.battle) == "Dock",
        "the battle commission has its picture")
end

function PhotoCommissionTest:stormPicture()
    local storm = WeatherSystem:getStorms()[1]
    if storm then
        local centre = Position(storm.x, storm.y, storm.z)
        self:aim(centre, along(centre, { x = 1, y = 0, z = 0 }, storm.storm.radius))
        local verdict = verdictOf("storm")
        self:check(not verdict.ok, "no picture of a storm from inside it (%s)", tostring(verdict.reason))
    else
        self:expect(verdictOf("storm"), "there is no storm", "a world without storms")
    end
    self:check(stepKind(self.missions.storm) == "Photograph", "the storm commission still waits")
    self:leavePhoto()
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
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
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

function PhotoCommissionTest:handIn()
    local client = MissionManager:viewOf(self.loaded.planet.mission).ctx.roles.station
    local due = 0
    for _, name in ipairs({ "planet", "station", "battle" }) do
        local entry = self.loaded[name]
        local record = PhotoMissions.recordOf(entry.mission)
        due = due + ProjectMethods.photoPay(entry.data, record and record.score or 0)
    end
    local before = PlayerManager:credits()
    local body = bodyOf(client)
    local p, r = body:getPos(), body:getBoundingRadius()
    bodyOf(ship()):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    bodyOf(ship()):setVelocity(Vec3f(0, 0, 0))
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
