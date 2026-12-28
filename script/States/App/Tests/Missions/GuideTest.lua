-- Plays the guided start of a new game (`GuideMissions`, `FirstMissions`) in the galaxy scenario:
--   1. a new game begins it: the first mission is tracked, its line names the player's own key, and no
--      other source offers anything while it leads;
--   2. each mission is done the way the player does it (the drive engaged, the system scanned, the first find
--      surveyed, a pulse sent, ore mined with the ship's laser, a docking, a sale), and gives the next;
--   3. the game is saved and loaded with the docking under way: it goes on where it was, the old laser found
--      still in the player's keeping; docked, it is fitted free and comes off again when another is;
--   4. without a pirate to fight it hands on to a mission of the world's, when there is one, and gives the
--      fight later, once there is one, beside it;
--   5. the fight's bounty is a contract paid from its owner's account, posted again once it ran out; a pirate
--      another ship takes over or shoots down sends the player after the next one; one that gets away is to be
--      found again; a jump during the fight ends the mission; the player's own kill is paid, and the guide ends;
--   6. begun again: a mission is skipped, what the player did on their own is not asked for, the
--      Tutorials setting takes the guide back and gives it again, a sale at another station completes the
--      docking mission, END GUIDE ends it for good;
--   7. a save without a guide in it loads without one.
-- The ship is put near each goal rather than flown there. Lone pirates are added where the system has fewer
-- than the test shoots down.
--
--   LTHEORY_GUIDE_SEED   the universe seed (default 7)
--   LTHEORY_GUIDE_SHOTS  a folder: each mission's first line as the player sees it, the find's site, the bought
--                        and the found laser cutting, and the Loadout screen's laser card
-- Design: doc/script/missions.md

local Registry            = require('Core.ECS.Registry')
local Scenarios           = require('Config.Scenarios')
local Game                = require('States.App.LTheoryRedux')
local GameSave            = require('States.GameSave')
local ScaleConfig         = require('Config.Gen.UniverseScaleConfig')
local Query               = require('Shared.Query.Query')
local QueryKinds          = require('Shared.Query.QueryKinds')
local WorldEvents         = require('Shared.Helpers.WorldEvents')
local DamageEvents        = require('Shared.Helpers.DamageEvents')
local ControlsHelp        = require('Input.ControlsHelp')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local Missions            = require('Modules.Missions')
local CoreComponents      = require('Modules.Core.Components')
local PhysicsComponents   = require('Modules.Physics.Components')
local TravelDriveSystem   = require('Modules.Constructs.Systems.TravelDriveSystem')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local Economy             = require('Modules.Economy.Components')
local Factions            = require('Modules.Factions.Components')
local LaserDesigns        = require('Modules.Economy.Managers.LaserDesigns')
local AccountManager      = require('Modules.Economy.Managers.AccountManager')
local InventoryManager    = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem   = require('Modules.Economy.Systems.MarketplaceSystem')
local Knowledge           = require('Modules.Discovery.Managers.Knowledge')
local DiscoverySystem     = require('Modules.Discovery.Systems.DiscoverySystem')
local DiscoveryThings     = require('Modules.Discovery.Managers.DiscoveryThings')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local clearOfStations     = require('States.App.Tests.Support.ClearOfStations')
local MiningGuide         = require('Modules.Player.Managers.MiningGuide')
local PlayerMining        = require('Modules.Player.Managers.PlayerMining')
local PlayerProspecting   = require('Modules.Player.Managers.PlayerProspecting')
local PlayerRefit         = require('Modules.Player.Managers.PlayerRefit')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local ProjectManager      = require('Modules.Projects.Managers.ProjectManager')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local DockedScreen        = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Loadout             = require('UI.HmGui.Views.Gameplay.Docked.Loadout')
local SimPacing           = require('States.App.Tests.Support.SimPacing')

local Guide, MissionManager, MissionSystem = Missions.Guide, Missions.Manager, Missions.System

---@class GuideTest: LimitTheoryRedux
local GuideTest = Subclass("GuideTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
GuideTest.autostartScenario = scenario
GuideTest.autostartSeed = tonumber(os.getenv('LTHEORY_GUIDE_SEED')) or 7
GuideTest.autostartNewGame = true

local SHOTS = os.getenv('LTHEORY_GUIDE_SHOTS')
local TIME_SCALE = 3
-- Frames before the guide is looked at: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 60
-- How long added pirates get to take up a raid, and how long they stay (simulated seconds).
local WAIT_FRAMES = 1800
local RAID_S = 3600
-- Frames a line has been up when its picture is taken: the card is in, the tracker shows.
local SHOT_FRAMES = 45
-- Simulated seconds a phase may take.
local PHASE_S = 90
-- The port may be in a rock: docking and undocking wait for its lane, then glide (`DockingSystem.maxCaveGlideS`).
local PORT_S = 480
local LIMIT_S = { port = PORT_S, undock = PORT_S }
-- How far off a rock's surface the ship mines it from, in metres.
local MINE_GAP_M = 300
-- How far off a find's site its picture is taken, in metres, and the simulated seconds its making may take.
local SITE_VIEW_M, SITE_S = 700, 60
-- Frames of mining after which the bought laser's picture is taken, and the found one's.
local CUT_FRAMES, CUT_FOUND_FRAMES = 20, 45
local SLOT = "test-guide"
-- The old mining laser every new game has to find.
local FOUND = "found:" .. require('Shared.Definitions.DiscoveryDefs').FirstFind

function GuideTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GuideTest: FAILED: " .. what, ...)
    end
    return ok
end

function GuideTest:finish()
    self.phase = "done"
    Log.Info("GuideTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- Helpers ------------------------------------------------------------------------------------------------

local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

local function playerPosition() return QueryKinds.positionOf(PlayerManager:getShip()) end

---Puts the player's ship `distance` (game units) off `at`, on the side it comes from, still, its nose at it.
local function placeAt(at, distance)
    local here = playerPosition()
    local x, y, z = here.x - at.x, here.y - at.y, here.z - at.z
    local d = math.sqrt(x * x + y * y + z * z)
    if d < 1e-6 then x, y, z, d = 1, 0, 0, 1 end
    x, y, z = x / d, y / d, z / d
    local body = bodyOf(PlayerManager:getShip())
    body:setPos(Position(at.x + x * distance, at.y + y * distance, at.z + z * distance))
    body:setRot(Quat.FromLookUp(Vec3f(-x, -y, -z), math.abs(y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

local function held(item)
    local inventory = PlayerManager:getShip():get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, item) or 0
end

local function balance() return AccountManager:balanceOf(PlayerManager:getPlayer()) end

---The guide's mission: its kind, its view, and its step's kind and line.
local function current()
    local mission = Guide.current()
    local view = mission and MissionManager:viewOf(mission)
    if not view then return nil end
    local step = view.data:currentStep()
    return view.data.kind, view, step and step.kind, step and MissionManager:stepText(view, step)
end

---The running missions that are not the guide's, by kind.
local function othersRunning()
    local kinds = {}
    for _, mission in ipairs(MissionManager:active()) do
        local kind = MissionManager:dataOf(mission).kind
        if not Guide.owns(kind) then kinds[#kinds + 1] = kind end
    end
    return table.concat(kinds, ", ")
end

---How many running missions are of `kind`.
local function countOf(kind)
    local n = 0
    for _, mission in ipairs(MissionManager:active()) do
        if MissionManager:dataOf(mission).kind == kind then n = n + 1 end
    end
    return n
end

---Pirates the fight's own rule takes: a fighter, whole, that lies in wait alone.
local function lonePirates()
    local ctx = Query.context({ player = PlayerManager:getShip() })
    local role = require('Shared.Definitions.MissionDefs').get("GuideFight").roles[2].select
    return Query.select({ kind = role.kind, where = role.where, near = "player", order = "nearest", pick = 100 }, ctx)
end

---Adds `count` marauders' fighters far from everything and each other, each at a spot of its own where it lies in
---wait, as a loaded one does. Each is a band of its own, without the credits to buy more ships: one band's
---fighters would join up.
local function addPirates(count)
    local here = playerPosition()
    for i = 1, count do
        local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, credits = 0 })
        local at = Position(here.x + units(400e3) * i, here.y + units(1000e3), here.z)
        local ship = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, position = at })
        local combat = Factions.CombatAgent(Enums.CombatTask.Raid,
            { Position(at.x + units(500), at.y, at.z), Position(at.x - units(500), at.y, at.z) })
        combat.leaveAt = MarketplaceSystem:now() + RAID_S
        ship:add(combat)
    end
end

---Every ship hostile to the player, for a failure's line.
local function hostiles()
    local ctx = Query.context({ player = PlayerManager:getShip() })
    local props, out = QueryKinds.get("ship").props, {}
    for _, ship in ipairs(Query.select({ kind = "ship", pick = 50, where = { { "hostileToPlayer" } } }, ctx)) do
        out[#out + 1] = string.format("%s (%s, %s near)", props.name.get(ship), props.kind.get(ship),
            props.hostilesNear.get(ship, ctx, { range = 30e3 }))
    end
    return #out > 0 and table.concat(out, ", ") or "none"
end

---Shoots a ship down: its last hit is `attacker`'s.
local function shootDown(ship, attacker)
    DamageEvents:report(ship.id, attacker, 500)
    ship:get(CoreComponents.Health):setCurrentHealth(0)
end

---The open bounty on a ship, or nil.
local function bountyOn(ship)
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Destroy" and data:isOpen() and data.target.entity == ship.id then return data end
    end
    return nil
end

-- Phases -------------------------------------------------------------------------------------------------

function GuideTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    WorldEvents.checking = true
    GameState.ui.tutorials = true
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    self.phase = "settle"
end

function GuideTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

function GuideTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function GuideTest:go(phase)
    self.phase, self.since, self.tried = phase, MarketplaceSystem:now(), nil
end

---Leaves only the last card waiting: the test plays faster than the cards of the steps before go by.
local function dropOldCards()
    local notices = MissionSystem.notices
    MissionSystem.notices = { notices[#notices] }
    require('Modules.UI.Systems.MissionRenderSystem').card = nil
end

---Goes to `phase` once the picture `name` is taken (at once without pictures).
function GuideTest:picture(name, phase)
    if not SHOTS then return self:go(phase) end
    dropOldCards()
    self.pictureName, self.pictureNext, self.pictureFrames = name, phase, 0
    self:go("picture")
end

function GuideTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if not PlayerManager:getShip() or self.loadJob or self.phase == "done" then return end
    self.frames = self.frames + 1
    local ok, err = xpcall(function() self:step() end, debug.traceback)
    if not ok then
        self:check(false, "phase %s ran: %s", tostring(self.phase), tostring(err))
        self:finish()
    end
end

function GuideTest:step()
    local phase = self.phase
    if phase == "settle" then
        if self.frames >= SETTLE_FRAMES then self:begun() end
        return
    end
    if MarketplaceSystem:now() - self.since > (LIMIT_S[phase] or PHASE_S) then
        local kind, _, step, line = current()
        self:check(false, "phase %s ends in time (%s, %s: %s)", phase, tostring(kind), tostring(step), tostring(line))
        return self:finish()
    end
    self["on_" .. phase](self)
end

function GuideTest:on_picture()
    self.pictureFrames = self.pictureFrames + 1
    if self.pictureFrames == SHOT_FRAMES then
        self.shot = string.format("%s/%s.png", SHOTS, self.pictureName)
    elseif self.pictureFrames > SHOT_FRAMES and not self.shot then
        self:go(self.pictureNext)
    end
end

---Checks that the guide's mission is `kind`, tracked and at a step of `step`.
function GuideTest:at(kind, step)
    local is, view, isStep, line = current()
    self:check(is == kind and isStep == step, "the guide is at %s, %s (%s, %s: %s)", kind, step, tostring(is),
        tostring(isStep), tostring(line))
    self:check(view ~= nil and MissionSystem:tracked() == view.entity, "%s is tracked", kind)
    self:check(countOf(kind) == 1, "%s is given once (%d)", kind, countOf(kind))
    if line then Log.Info("GuideTest: %s: %s", kind, line) end
    return view, line
end

-- 1. Fly

function GuideTest:begun()
    self:check(Guide.isLeading(), "a new game begins the guide")
    local view, line = self:at("GuideFly", "Approach")
    if not view then return self:finish() end
    local key = ControlsHelp.keysOf(ShipActions.ThrustZ)
    self:check(key ~= "" and line:find(key, 1, true) ~= nil, "its line names the player's key %s (%s)", key, line)
    self:check(othersRunning() == "", "no other mission is offered (%s)", othersRunning())
    self.field = view.ctx.roles.field
    self:check(self.player:isPiloting(), "the ship is the player's to fly")
    self:picture("1-fly", "fly")
end

---The step that asks for the drive, beside a station: it sends the player away first, and asks for the drive
---again once they are far enough.
function GuideTest:besideStation()
    local ship = PlayerManager:getShip()
    local station = SpawnerSystem:getStations()[1].entity
    placeAt(QueryKinds.positionOf(station), station:get(PhysicsComponents.RigidBody):getRadius() + units(1e3))
    local _, _, _, line = current()
    self:check(line:find("Fly away from the station first", 1, true) ~= nil, "beside a station the drive waits (%s)", line)
    self:check(TravelDriveSystem:isStationNear(ship), "no drive runs there")
    -- Its nose away from the station, or it would be moved through it.
    local body = bodyOf(ship)
    local nose = body:getRot():getForward()
    body:setRot(Quat.FromLookUp(Vec3f(-nose.x, -nose.y, -nose.z), body:getRot():getUp()))
    clearOfStations(ship)
    _, _, _, line = current()
    local key = ControlsHelp.keysOf(ShipActions.TravelDrive)
    self:check(key ~= "" and line:find(key, 1, true) ~= nil, "away from it the line names the drive's key %s (%s)", key, line)
end

function GuideTest:on_fly()
    local _, view, step = current()
    local at = QueryKinds.get("field").props.position.get(self.field)
    if step == "Approach" and not self.tried then
        self.tried = true
        -- (Not clear of stations: the field may lie so near one that this would take the ship past it.)
        placeAt(at, playerPosition():distance(at) - units(2e3))
    elseif step == "Drive" and self.tried ~= "drive" then
        self.tried = "drive"
        self:besideStation()
        self.player:toggleDrive()
    elseif step == "Reach" then
        self.player:toggleDrive()
        self:check(Guide.isDone("GuideFly"), "the drive engaged counts as the first flight")
        placeAt(at, units(4e3))
        self.flight = view.entity
        self:go("reach")
    end
end

-- 2. Scan

function GuideTest:on_reach()
    if current() ~= "GuideScan" then return end
    self:check(MissionManager:dataOf(self.flight).status == "complete", "reaching the field completes the first flight")
    self:at("GuideScan", "Scan")
    self:picture("2-scan", "scan")
end

function GuideTest:on_scan()
    local kind, _, step = current()
    if kind == "GuideScan" and step == "Scan" then
        if not self.tried then self.tried = DiscoverySystem:startScan() end
        return
    end
    self:check(othersRunning() == "", "what the scan hears offers no missions of its own (%s)", othersRunning())
    self:check(DiscoverySystem:canResolve("signal") == (step == "Resolve"),
        "pointing at a signal is asked for when one is near enough (%s)", tostring(step))
    self:go("resolve")
end

function GuideTest:on_resolve()
    local kind, _, step = current()
    if kind == "GuideScan" and step == "Resolve" then
        -- Point the nose at a heard signal, where the player sees it: at its uncertain place.
        for _, thing in ipairs(DiscoverySystem.things) do
            local record = thing.what == "signal" and Knowledge:recordOf(thing.space, thing.key)
            local pos = record and record.level == 1 and record.fuzz and DiscoveryThings.positionOf(thing)
            if pos then
                local at = Position(pos.x + record.fuzz.x, pos.y + record.fuzz.y, pos.z + record.fuzz.z)
                local here = playerPosition()
                if here:distance(at) <= 0.7 * DiscoverySystem.reach then return placeAt(at, here:distance(at)) end
            end
        end
        return
    end
    self:check(othersRunning() == "", "a signal located offers no mission of its own (%s)", othersRunning())
    self:go("find")
end

-- 3. Find

function GuideTest:on_find()
    local kind, view, step = current()
    if kind == "GuideFind" then
        local signal = view.ctx.roles.signal
        if not self.tried then
            self.tried = step
            self.find = signal
            self:at("GuideFind", step)
            self:check(Knowledge:entityLevel(signal) >= 1, "the player has heard the find, or is told of it")
            self:check(MissionSystem:tracked() ~= nil and #LaserDesigns.list() == #Config.game.mining.lasers,
                "no laser is found yet")
        end
        -- Beside it, where the ship locates it, surveys it and maps it by itself.
        local radius = signal:get(require('Modules.Discovery.Components').Signal).radius
        if playerPosition():distance(self:signalAt(signal)) > 4 * radius then
            placeAt(self:signalAt(signal), 2 * radius)
        end
        return
    end
    self:check(Guide.isDone("GuideFind"), "surveying the find completes its mission")
    self:check(LaserDesigns.get(FOUND) ~= nil and LaserDesigns.waitsFor(PlayerManager:getShip()),
        "its old mining laser is the player's")
    self:picture("3-find", SHOTS and "site" or "found")
end

---The find's hulk, from near by.
function GuideTest:on_site()
    if not self.tried then
        self.tried = true
        -- Its nose below the site, which the ship would hide from the camera behind it.
        local at = self:signalAt(self.find)
        placeAt(at, units(SITE_VIEW_M))
        local here = playerPosition()
        local way = Vec3f(at.x - here.x, at.y - here.y - 0.35 * units(SITE_VIEW_M), at.z - here.z)
        bodyOf(PlayerManager:getShip()):setRot(Quat.FromLookUp(way:normalize(), Vec3f(0, 1, 0)))
    end
    local made = require('Modules.Sites').System:isMade(self.find)
    if not made and MarketplaceSystem:now() - self.since < SITE_S then return end
    self:check(made, "the find's site is made")
    self:picture("3-site", "found")
end

function GuideTest:signalAt(signal)
    return QueryKinds.get("signal").props.position.get(signal)
end

-- 4. Mine

function GuideTest:on_found()
    local view = Guide.current() and MissionManager:viewOf(Guide.current())
    local mining = view ~= nil and view.data.kind == "GuideMine"
    if not self:check(mining, "mining comes next (%s)", tostring((current()))) then return self:finish() end
    -- The field whose ore sells may be another than the first flight's.
    self.field = view.ctx.roles.field
    local buyer = view.ctx.roles.station
    local buys = QueryKinds.get("station").props.buys.get(buyer, view.ctx, { item = self.field.spec.item })
    self:check((buys or 0) >= 1, "its station bids for the field's ore (%s)", tostring(buys))
    self:check(QueryKinds.knownLevel("station", buyer) >= require('Shared.Definitions.DiscoveryDefs').Level.Surveyed,
        "the player is told of its station")
    self:check(MissionManager:title(view):find("unknown", 1, true) == nil, "its title names it (%s)",
        MissionManager:title(view))
    placeAt(QueryKinds.get("field").props.position.get(self.field), units(4e3))
    self:go("atField")
end

function GuideTest:on_atField()
    local _, _, step = current()
    if step ~= "Use" then return end
    self:at("GuideMine", "Use")
    self:picture("4-mine", "mine")
end

---The rock of the guide's field with the most ore, and where its first vein points.
function GuideTest:fieldRock()
    local at = QueryKinds.get("field").props.position.get(self.field)
    local best, most, vein
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local quantity, yield = rock:get(Economy.Quantity), rock:get(Economy.Yield)
        local rb = rock:get(PhysicsComponents.RigidBody)
        if quantity and yield and rb and rb:getRigidBody() and rock:get(Economy.Item):getItem() == self.field.spec.item
            and bodyOf(rock):getPos():distance(at) <= units(30e3) and quantity:getQuantity() > (most or 0) then
            best, most = rock, quantity:getQuantity()
            vein = require('Modules.Economy.Systems.MiningSystem'):worldDirection(bodyOf(rock), yield:getSpots()[1])
        end
    end
    return best, vein
end

function GuideTest:restoreLaser(ship)
    PlayerMining:laserOf(ship):setModel(self.boughtLaser)
end

---Takes a picture of the ship's own laser cutting, then one of the found one in its place, which goes again
---well before the ore is mined: the mission after it asks whether the laser waits to be fitted.
function GuideTest:cutPictures(ship)
    self.cutFrames = (self.cutFrames or 0) + 1
    if self.cutFrames == CUT_FRAMES then
        self.shot = SHOTS .. "/4-cut-bought.png"
    elseif self.cutFrames == CUT_FRAMES + 2 then
        local laser = PlayerMining:laserOf(ship)
        self.boughtLaser = laser:getModel()
        laser:setModel(FOUND)
    elseif self.cutFrames == CUT_FOUND_FRAMES then
        self.shot = SHOTS .. "/4-cut-found.png"
    elseif self.cutFrames == CUT_FOUND_FRAMES + 2 then
        self:restoreLaser(ship)
    end
end

function GuideTest:on_mine()
    local kind, view, step = current()
    local ship = PlayerManager:getShip()
    if kind == "GuideMine" and step == "Use" then
        if not self.tried then self.tried = PlayerProspecting:pulse(ship) end
    elseif kind == "GuideMine" and step == "Collect" then
        local spec = view.data:currentStep()
        if not self.rock then
            self.rock, self.vein = self:fieldRock()
            if not self:check(self.rock ~= nil, "the field has rocks with its ore") then return self:finish() end
            self.item, self.oreWanted = spec.item, spec.units
            self:at("GuideMine", "Collect")
        end
        -- Held on the vein: the ship would drift off it.
        local c, d = bodyOf(self.rock):getPos(), bodyOf(self.rock):getBoundingRadius() + units(MINE_GAP_M)
        local v, body = self.vein, bodyOf(ship)
        body:setPos(Position(c.x + v.x * d, c.y + v.y * d, c.z + v.z * d))
        body:setRot(Quat.FromLookUp(Vec3f(-v.x, -v.y, -v.z), math.abs(v.y) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        if not ship:get(Economy.Mining) then PlayerMining:toggle(ship) end
        if SHOTS then self:cutPictures(ship) end
    else
        self:check(PlayerMining:laserOf(ship):getModel() ~= FOUND, "the laser found is not on the ship yet")
        self:check(held(self.item) >= self.oreWanted, "the ore asked for is in the hold (%d of %d)", held(self.item),
            self.oreWanted)
        if ship:get(Economy.Mining) then PlayerMining:toggle(ship) end
        self:check(Guide.isDone("GuideMine"), "mining is done")
        -- 5. Dock
        view = self:at("GuideDock", "Reach")
        if not view then return self:finish() end
        self.station = view.ctx.roles.station
        local buys = MiningGuide.buyerText({ station = self.station, price = 1, demand = 1 })
        self:check(buys:find(QueryKinds.get("station").props.name.get(self.station), 1, true) ~= nil,
            "a buyer is named (%s)", buys)
        placeAt(QueryKinds.positionOf(self.station), playerPosition():distance(QueryKinds.positionOf(self.station)))
        self:picture("5-dock", "save")
    end
end

function GuideTest:on_save()
    self.stationName = QueryKinds.get("station").props.name.get(self.station)
    self.missions = #MissionManager:all()
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self:go("loaded")
end

function GuideTest:on_loaded()
    self:check(Guide.isLeading() and Guide.isDone("GuideFly") and Guide.isDone("GuideMine")
        and not Guide.isDone("GuideDock"), "the guide goes on after a load, what was done still done")
    self:check(#MissionManager:all() == self.missions, "it gives nothing again (%d of %d)", #MissionManager:all(),
        self.missions)
    local view = self:at("GuideDock", "Reach")
    if not view then return self:finish() end
    self.station = view.ctx.roles.station
    self:check(self.station ~= nil and QueryKinds.get("station").props.name.get(self.station) == self.stationName,
        "its station is found again (%s)", tostring(self.stationName))
    self:check(held(self.item) >= self.oreWanted, "the ore is still in the hold")
    self:check(LaserDesigns.waitsFor(PlayerManager:getShip()), "the laser found is still the player's")
    self:go("port")
end

function GuideTest:on_port()
    local kind, _, step = current()
    local radius = bodyOf(self.station):getBoundingRadius()
    if not self.tried and not PlayerDockingSystem:isDocked() then
        self.tried = true
        placeAt(QueryKinds.positionOf(self.station), radius * 3)
    elseif step == "Dock" and PlayerDockingSystem.inReach == self.station and self.tried ~= "asked" then
        self.tried = "asked"
        self:check(PlayerDockingSystem:dock(), "the player asks to dock")
    elseif step == "Use" and SHOTS and not self.loadoutShown then
        self.loadoutShown = true
        DockedScreen.show("Loadout")
        Loadout.offer(self.station, PlayerRefit.designOf(FOUND))
        self:picture("5-loadout", "port")
    elseif step == "Use" then
        if self.loadoutShown then DockedScreen.close() end
        self:fitFound()
    elseif step == "Deliver" then
        self:check(PlayerDockingSystem:isDocked(), "docking does the step")
        self:check(othersRunning() == "", "the first docking hands no tutorial of its own (%s)", othersRunning())
        self:at("GuideDock", "Deliver")
        self:picture("5-sell", "sell")
    elseif kind ~= "GuideDock" then
        self:check(false, "the docking mission asks for the sale (%s)", tostring(kind))
        self:finish()
    end
end

---Fits the laser found, takes it out and fits it again: free, and the player's all along.
function GuideTest:fitFound()
    local ship, laser, design = PlayerManager:getShip(), LaserDesigns.get(FOUND), PlayerRefit.designOf(FOUND)
    local quote = PlayerRefit.quote(self.station, ship, PlayerRefit.bestSlot(ship, design).id, design)
    local after = balance() + quote.refund
    local function refit(new) return (PlayerRefit.refit(self.station, ship, quote.slot.id, new)) end
    self:at("GuideDock", "Use")
    self:check(refit(design) and PlayerMining:laserOf(ship):getRate() == laser.rate, "the laser found works as itself")
    self:check(refit(nil) and laser.state == "stored" and refit(design), "taken out, it's theirs, and goes on again")
    self:check(not LaserDesigns.waitsFor(ship) and balance() == after, "none waits any more, and it was free")
end

function GuideTest:on_sell()
    if not self.tried then
        self.tried = true
        self.lone = #lonePirates()
        Log.Info("GuideTest: %d lone pirates in the system", self.lone)
        self.before = balance()
        local sold, earned = PlayerTrade:sell(self.station, self.item, held(self.item))
        self:check(sold > 0 and balance() == self.before + earned, "the ore sells for its price (%d for %d)", sold,
            earned)
        return
    end
    if self.lone == 0 and not self.addedAt then self:handedOn() end
    if not self.addedAt then
        -- The first fight needs a pirate, and the next one another.
        if self.lone < 2 then addPirates(2) end
        self.addedAt = self.frames
    elseif #lonePirates() >= 2 or self.frames - self.addedAt > WAIT_FRAMES then
        local lone = #lonePirates()
        if not self:check(lone >= 2, "there are lone pirates to hunt (%d of %s)", lone, hostiles()) then
            return self:finish()
        end
        if self.lone == 0 then
            -- The next thing the player does has the guide look again.
            WorldEvents:report("PlayerUsed", { action = "missions" })
            local fight = Guide.current()
            self:check(fight ~= nil and current() == "GuideFight", "the fight is given once there is a pirate (%s)",
                tostring((current())))
            if not fight then return self:finish() end
            self:check(self.next == nil or MissionSystem:tracked() == self.next, "the player's mission stays tracked")
            MissionSystem:track(fight)
        end
        self:go("fight")
    end
end

---Without a pirate the guide hands the player on, and waits with the fight.
function GuideTest:handedOn()
    self:check(Guide.isRunning() and not Guide.isLeading() and Guide.current() == nil,
        "without a pirate the guide leads no more, and waits")
    self.next = MissionSystem:tracked()
    local data = self.next and MissionManager:dataOf(self.next)
    self:check(data == nil or data.source == "contract" or data.source == "discovery",
        "a mission of the world's is tracked next (%s)", tostring(data and data.kind))
end

-- 6. Fight

function GuideTest:on_fight()
    if current() ~= "GuideFight" then return end
    local view = self:at("GuideFight", "Use")
    if not view then return self:finish() end
    self.pirate = view.ctx.roles.pirate
    local bounty = bountyOn(self.pirate)
    self:check(bounty ~= nil and bounty.escrow >= 50 and bounty.payerId ~= nil
        and bounty.payerId ~= PlayerManager:getPlayer().id, "a bounty is on it, out of its owner's account (%s)",
        tostring(bounty and bounty.escrow))
    self:picture("6-fight", "lapse")
end

---The player stays docked past the bounty's time.
function GuideTest:on_lapse()
    local bounty = bountyOn(self.pirate)
    if not self.tried then
        self.tried = bounty
        bounty.failIf = { "After", time = MarketplaceSystem:now() }
    elseif bounty and bounty ~= self.tried then
        self:check(not self.tried:isOpen() and bounty.escrow >= 50 and current() == "GuideFight",
            "a bounty that ran out is posted again (%s, %s)", tostring(self.tried.status), tostring(bounty.escrow))
        self:go("taken")
    end
end

---Another ship takes the pirate over while the player is docked: another is picked, or the same one again,
---which is a pirate still, as nobody took it but the event.
function GuideTest:on_taken()
    if not self.tried then
        self.tried = Guide.current()
        self:check(PlayerDockingSystem:isDocked(), "the player is still docked")
        local other
        for _, entry in ipairs(SpawnerSystem:getAgents()) do
            local ship = entry.entity
            if ship.id ~= self.pirate.id and ship ~= PlayerManager:getShip() then other = ship end
        end
        WorldEvents:report("Captured", { ship = self.pirate, by = other })
        self:check(MissionManager:dataOf(self.tried).status == "cold",
            "a pirate another ship took over leaves the mission cold, also in port (%s)",
            MissionManager:dataOf(self.tried).status)
    elseif current() == "GuideFight" then
        local _, view = current()
        self.pirate = view.ctx.roles.pirate
        MissionSystem:track(view.entity)
        self:go("undock")
    else
        WorldEvents:report("PlayerUsed", { action = "missions" })
    end
end

function GuideTest:on_undock()
    local _, _, step = current()
    if step == "Use" and not self.tried then
        self.tried = PlayerDockingSystem:undock()
    elseif step == "Reach" and not PlayerDockingSystem:station() then
        -- Another ship gets this one: the guide has the player hunt the next.
        self.lost = Guide.current()
        shootDown(self.pirate, nil)
        self:go("cold")
    end
end

function GuideTest:on_cold()
    local kind, view = current()
    if self.lost == Guide.current() then return end
    self:check(MissionManager:dataOf(self.lost).status == "cold", "a pirate another ship got leaves the mission cold")
    self:check(kind == "GuideFight" and view.ctx.roles.pirate.id ~= self.pirate.id, "and another is picked (%s)",
        tostring(kind))
    if kind ~= "GuideFight" then return self:finish() end
    self.pirate = view.ctx.roles.pirate
    self:check(bountyOn(self.pirate) ~= nil, "with a bounty too")
    self:go("hunt")
end

function GuideTest:on_hunt()
    local _, _, step = current()
    if step == "Reach" then
        placeAt(QueryKinds.positionOf(self.pirate), units(12e3))
    elseif step == "Destroy" then
        self:at("GuideFight", "Destroy")
        placeAt(QueryKinds.positionOf(self.pirate), units(200e3))
        self:go("away")
    end
end

---The pirate got away: it is to be found again.
function GuideTest:on_away()
    local _, _, step = current()
    if not self.found and step == "Reach" then
        self.found = true
        self:at("GuideFight", "Reach")
        placeAt(QueryKinds.positionOf(self.pirate), units(2e3))
    elseif self.found and step == "Destroy" then
        self:picture("6-fire", "jump")
    end
end

---The player flies through a gate in the middle of the fight.
function GuideTest:on_jump()
    if not self.tried then
        self.tried = Guide.current()
        self.home, self.pirateName = self.galaxySystem, QueryKinds.get("ship").props.name.get(self.pirate)
        for toward in pairs(self.gates or {}) do
            if self:canSwitchSystem(toward) and (not self.away or toward < self.away) then self.away = toward end
        end
        if not self:check(self.away ~= nil, "a system lies behind a gate") then return self:finish() end
        self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves in the fight")
        require('Modules.Travel.Systems.GateEntrySystem'):enter(self.away)
        self:check(self.loadJob ~= nil, "the gate opens")
    elseif self.galaxySystem == self.away and Guide.current() ~= self.tried then
        self:check(MissionManager:dataOf(self.tried).status == "cold", "a jump in the fight ends the mission (%s)",
            MissionManager:dataOf(self.tried).status)
        local kind, view, step = current()
        self:check(kind == "GuideFight" and step == "Reach" and Registry:hasEntity(view.ctx.roles.pirate)
            or kind == nil and not Guide.isLeading() and Guide.isRunning(),
            "the fight is given anew there, or waits (%s, %s)", tostring(kind), tostring(step))
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
        self:go("back")
    end
end

function GuideTest:on_back()
    if self.galaxySystem ~= self.home then return end
    if not self.tried then
        self.tried = true
        local view = self:at("GuideFight", "Destroy")
        if not view then return self:finish() end
        self.pirate = view.ctx.roles.pirate
        self:check(self.pirate ~= nil and QueryKinds.get("ship").props.name.get(self.pirate) == self.pirateName,
            "the fight goes on after a load (%s)", tostring(self.pirateName))
        self:check(bountyOn(self.pirate) ~= nil, "its bounty is still open")
    elseif require('Modules.Projects.Systems.SecurityProjectSystem').shares[self.pirate.id] then
        -- The hits on a bounty's target count from the security system's first look after a load.
        placeAt(QueryKinds.positionOf(self.pirate), units(2e3))
        self:go("kill")
    end
end

function GuideTest:on_kill()
    if not self.tried then
        self.tried = true
        self.before, self.fight = balance(), Guide.current()
        self.security = require('Modules.Projects.Systems.SecurityProjectSystem')
        shootDown(self.pirate, PlayerManager:getShip())
    elseif not Registry:hasEntity(self.pirate) and balance() > self.before then
        self:check(MissionManager:dataOf(self.fight).status == "complete", "the player's kill completes the fight (%s)",
            MissionManager:dataOf(self.fight).status)
        self:check(true, "the bounty is paid")
        Log.Info("GuideTest: the bounty paid %d", balance() - self.before)
        self:ended()
    end
end

-- Its end, and begun again

function GuideTest:ended()
    self:check(not Guide.isRunning() and Guide.current() == nil, "after the last mission the guide has ended")
    if self.lone == 0 then return self:picture("6-next", "again") end
    local tracked = MissionSystem:tracked()
    local data = tracked and MissionManager:dataOf(tracked)
    self:check(data == nil or data.source == "contract" or data.source == "discovery",
        "a mission of the world's is tracked next (%s)", tostring(data and data.kind))
    Log.Info("GuideTest: handed on to %s", tostring(data and MissionManager:title(MissionManager:viewOf(tracked))))
    self:picture("6-next", "again")
end

---The guide of a new game, in this one.
local function beginAgain()
    Missions.Sources.offered.Guide = nil
    Guide.begin()
end

function GuideTest:on_again()
    placeAt(QueryKinds.get("field").props.position.get(self.field), units(100e3))
    GameState.ui.tutorials = false
    beginAgain()
    self:check(not Guide.isRunning() and Guide.current() == nil, "a new game with Tutorials off has no guide")
    GameState.ui.tutorials = true
    beginAgain()
    local view = self:at("GuideFly", "Approach")
    if not view then return self:finish() end
    -- Out of order: sold at a station before any of it was asked for.
    WorldEvents:report("PlayerUsed", { action = "screen:Commodities" })
    self:check(Guide.isDone("GuideDock") and current() == "GuideFly",
        "what is done early counts, the mission given stays")
    MissionSystem:drop(view.entity, "skipped")
    self:check(Guide.isDone("GuideFly") and current() == "GuideScan", "a skipped mission gives the next (%s)",
        tostring((current())))
    -- The setting takes the guide back and gives it again.
    GameState.ui.tutorials = false
    Guide.refresh()
    self:check(Guide.current() == nil and Guide.isRunning(), "Tutorials off takes the mission back")
    GameState.ui.tutorials = true
    Guide.refresh()
    self:check(current() == "GuideScan", "Tutorials on gives it again")
    MissionSystem:drop(Guide.current(), "skipped")
    self:check(current() == "GuideMine", "the third comes next (%s)", tostring((current())))
    MissionSystem:drop(Guide.current(), "skipped")
    self:check(current() ~= "GuideDock", "the one done early is not asked for (%s)", tostring((current())))

    self:soldElsewhere()
    beginAgain()
    self:check(Guide.current() ~= nil, "the guide has a mission before it is ended")
    self:toggleMissions()
    self:picture("7-panel", "stop")
end

---The ore is sold at another station than the docking mission's, before the player got to that one.
function GuideTest:soldElsewhere()
    beginAgain()
    for _ = 1, 3 do MissionSystem:drop(Guide.current(), "skipped") end
    local kind, view = current()
    if not self:check(kind == "GuideDock", "the docking mission comes after the first three (%s)", tostring(kind)) then
        return
    end
    local other
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.entity.id ~= view.ctx.roles.station.id then other = entry.entity end
    end
    WorldEvents:report("Traded", { buyer = other, seller = other, item = self.item, units = 1, price = 1 })
    self:check(view.data:isActive(), "another's sale leaves it open")
    WorldEvents:report("Traded", { buyer = other, seller = PlayerManager:getShip(), item = self.item, units = 1,
        price = 1 })
    self:check(view.data.status == "complete", "a sale at another station completes it (%s)", view.data.status)
end

---END GUIDE, on the Missions screen.
function GuideTest:on_stop()
    self.stopFrames = (self.stopFrames or 0) + 1
    if self.stopFrames < SHOT_FRAMES then return end
    local stop
    for _, button in ipairs(self:map().overlay.ui.buttons) do
        if button.action == Guide.stop then stop = button end
    end
    if not self:check(stop ~= nil, "the Missions screen has a button that ends the guide") then return self:finish() end
    stop.action()
    self:check(not Guide.isRunning() and Guide.current() == nil, "END GUIDE ends it with its mission")
    Guide.begin()
    Guide.refresh()
    self:check(Guide.current() == nil, "for good")
    self:toggleMissions()

    -- A save from before there was a guide.
    Missions.Sources.offered.Guide = nil
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "a game without a guide saves")
    self:check(self:requestLoad(GameSave.path(SLOT)), "and loads")
    self:go("older")
end

function GuideTest:on_older()
    self:check(not Guide.isRunning() and Guide.current() == nil, "a save without a guide loads without one")
    self:finish()
end

return GuideTest
