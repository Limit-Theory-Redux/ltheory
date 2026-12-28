-- The player's death and who they go on as (`Succession`, doc/script/player.md, "When your ship is lost"), in a new
-- game of the Galaxy scenario with its economy:
-- - in the guided start, with one ship, a fine and a bounty: the watching, the choice, no save meanwhile, and the heir,
--   with the family's name, half the standing, no bounty and enough to start with;
-- - with credits and nothing else: a free captain of the system, whose ship and wallet are all there is; then a
--   newcomer, whom nobody knows;
-- - with a captain in the system, shot down by a ship: the captain takes over, in the ship they fly;
-- - with a captain in the system before: that system is built and the captain takes over there, and the wreck is still
--   in the other one when the player comes back;
-- - with a station alone: the heir is the only choice, and starts at it.
-- After each the ship they lost lies there as a wreck with its cargo and its log, and the game is saved and loaded.
-- Last, the New Game page is shown, with the field for the player's name.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_LIFE_SHOTS set to a folder, saves
-- screenshots there: the choice (also with a captain whose ship has a long name), the next ship, the log of the
-- wreck and the New Game page.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/SuccessionTest

local Scenarios         = require('Config.Scenarios')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local Registry          = require('Core.ECS.Registry')
local CoreComponents    = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local NameComponent     = require('Modules.Core.Components.NameComponent')
local DockingComponents = require('Modules.Docking.Components')
local Economy           = require('Modules.Economy.Components')
local Salvage           = require('Modules.Salvage.Components')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem       = require('Modules.Salvage.Systems.WreckSystem')
local LawSystem         = require('Modules.Factions.Systems.LawSystem')
local LiveHistory       = require('Modules.Strategy.Systems.LiveHistorySystem')
local CaptainProjectSystem = require('Modules.Projects.Systems.CaptainProjectSystem')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerFaction     = require('Modules.Player.Managers.PlayerFaction')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local Succession        = require('Modules.Player.Managers.Succession')
local FlightPointer     = require('Modules.Player.Managers.FlightPointer')
local FlightObjects     = require('Modules.Player.Managers.FlightObjects')
local MissionRenderSystem = require('Modules.UI.Systems.MissionRenderSystem')
local Presence          = require('Modules.Presence')
local Guide             = require('Modules.Missions').Guide
local ScanReads         = require('Modules.Sensors.Managers.ScanReads')
local DamageChain       = require('Shared.Helpers.DamageChain')
local DamageEvents      = require('Shared.Helpers.DamageEvents')
local FrameScheduler    = require('Shared.Tools.FrameScheduler')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local ShipActions       = require('Input.ActionBindings.ShipActions')
local Items             = require('Shared.Registries.Items')
local GameSave          = require('States.GameSave')
local UIPageMainMenu    = require('UI.HmGui.Pages.MainMenu')
local Game              = require('States.App.LTheoryRedux')

---@class SuccessionTest: LimitTheoryRedux
local SuccessionTest = Subclass("SuccessionTest", Game)

local SHOTS = os.getenv('LTHEORY_LIFE_SHOTS')
local SLOT = "test-succession"
local ORE = Items.RawMaterials.IronOre.id
local LONG_NAME = "Long Patience of Wahitte"
local LEAST = Config.game.succession.leastCredits

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
SuccessionTest.autostartScenario = scenario
SuccessionTest.autostartNewGame = true
SuccessionTest.autostartSeed = 1

function SuccessionTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SuccessionTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SuccessionTest: FAILED: " .. what, ...)
    end
    return ok
end

-- What `need` ends a case with.
local ENDED = {}

---Ends the case here when `ok` is false: what follows in it needs it.
function SuccessionTest:need(ok, what, ...)
    if not self:check(ok, what, ...) then error(ENDED, 0) end
end

---Waits, a frame at a time, until `done()` or `limitS` simulated seconds are over.
---@return boolean
function SuccessionTest:wait(limitS, done)
    local endAt = self.clock + limitS
    while self.clock < endAt do
        coroutine.yield()
        if done and done() then return true end
    end
    return done == nil
end

---Waits for a load or a jump to end.
function SuccessionTest:waitForWorld()
    while self.loadJob and not self.loadJob.done do coroutine.yield() end
    coroutine.yield()
end

---Waits until neither a save nor a load runs (the game saves by itself now and then).
function SuccessionTest:waitForSaves()
    while self:saveOrLoadRunning() do coroutine.yield() end
end

---@param name string
function SuccessionTest:shoot(name)
    if not SHOTS then return end
    self.shot = string.format("%s/succession-%s.png", SHOTS, name)
    coroutine.yield()
    coroutine.yield()
end

local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end
local function nameOf(entity) return entity:get(NameComponent):getTrueName() end
local function own() return PlayerManager:getPlayer():get(Economy.PlayerBankAccount) end

---Puts a ship near a station, at rest.
local function putBeside(ship, station, radii)
    local p, r = EntityPosition.Get(station), bodyOf(station):getBoundingRadius()
    bodyOf(ship):setPos(Position(p.x + r * radii, p.y + r * 0.5, p.z))
    bodyOf(ship):setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---How far a ship is from the nearest station, in metres.
local function metresToStation(ship)
    local least = math.huge
    for _, station in ipairs(SpawnerSystem:getStations()) do
        least = math.min(least, EntityPosition.Get(ship):distance(EntityPosition.Get(station.entity)))
    end
    return ScaleConfig:toRealMeters(least, "starSystem")
end

---The realms the player's standing is kept with here.
---@return table<integer, number>
local function standing()
    local model = LiveHistory:model()
    return model and model.player and model.player.standing or {}
end

---The player's ship is destroyed, by `killer` if given, with `units` of ore in its hold; waits for the choice.
---@return LostLife
function SuccessionTest:die(what, units, killer)
    local ship = PlayerManager:getShip()
    InventoryManager:add(ship:get(Economy.Inventory), ORE, units)
    -- (A hold may have had some, or no room for all of it.)
    self.lost, self.units = ship, InventoryManager:count(ship:get(Economy.Inventory), ORE)
    self.lives = #Succession.former
    self.oldName = PlayerManager:person():getFullName()
    if killer then
        DamageChain.deal(ship, 1e9, true)
        DamageEvents:report(ship.id, killer, 1e9)
    else
        ship:get(CoreComponents.Health):setCurrentHealth(0)
    end
    self:need(self:wait(2, function() return Succession:isBetween() end), "%s: the death is noticed", what)
    local ok, why = self:saveGame(SLOT, { now = true, quiet = true })
    self:check(not ok, "%s: nothing is saved between two lives (%s)", what, tostring(why))
    local life = Succession.life
    self:check(life.phase == "watching", "%s: first the ship is watched", what)
    self:need(self:wait(60, function() return life.phase == "choosing" end), "%s: then comes the choice", what)
    for _, choice in ipairs(life.choices) do
        Log.Info("SuccessionTest: %s: \"%s\" - %s: %s", what, life.line, choice.name, choice.about)
    end
    self:check(PlayerManager:getShip() == ship and Registry:hasEntity(ship), "%s: the lost ship is still theirs", what)
    return life
end

---The first choice of a kind.
---@return LifeChoice|nil
local function choiceOf(life, kind)
    for _, choice in ipairs(life.choices) do
        if choice.kind == kind then return choice end
    end
    return nil
end

---The player goes on; checks what holds for everyone.
---@param choice LifeChoice
function SuccessionTest:goOn(what, choice)
    self:need(choice ~= nil, "%s: they can be chosen", what)
    local lost = self.lost
    self:check(Succession:choose(choice), "%s: chosen", what)
    self:need(self:wait(600, function() return not Succession:isBetween() and not (self.loadJob and not self.loadJob.done) end),
        "%s: the player goes on", what)
    coroutine.yield()
    local ship, player = PlayerManager:getShip(), PlayerManager:getPlayer()
    self:check(ship ~= lost and self.playerShip == ship and not Registry:hasEntity(lost), "%s: in another ship", what)
    self:check(ship:get(Economy.Ownership):getOwner() == player.id and not PeopleManager:commanderOf(ship),
        "%s: which is theirs, with nobody else at its controls", what)
    self:check(PlayerManager:person():getFullName() == choice.name, "%s: as %s", what, choice.name)
    self:check(#Succession.former == self.lives + 1 and Succession.former[#Succession.former].name == self.oldName,
        "%s: the life that ended is written down", what)
end

---The wreck the player's last ship left here: its cargo and its log.
---@return Entity|nil
function SuccessionTest:checkWreck(what)
    local former = Succession.former[#Succession.former]
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        if nameOf(wreck) == "Wreck of " .. former.ship then
            local cargo = wreck:get(Salvage.Wreck):getCargo()
            self:check((cargo[ORE] or 0) == self.units, "%s: the wreck holds the cargo (%s of %d)", what,
                tostring(cargo[ORE]), self.units)
            self:check(wreck:get(Salvage.WreckLog) ~= nil, "%s: and its log", what)
            return wreck
        end
    end
    self:check(false, "%s: the lost ship lies there as \"Wreck of %s\"", what, former.ship)
    return nil
end

---Saves and loads the game: the player is who they were.
function SuccessionTest:reload(what)
    local name, credits, lives, ship = PlayerManager:person():getFullName(), PlayerManager:credits(),
        #Succession.former, nameOf(PlayerManager:getShip())
    self:waitForSaves()
    local ok, why = self:saveGame(SLOT, { now = true, quiet = true })
    self:need(ok, "%s: the game saves (%s)", what, tostring(why))
    self:need(self:requestLoad(GameSave.path(SLOT)), "%s: and starts to load", what)
    self:waitForWorld()
    os.remove(GameSave.path(SLOT))
    self:need(self.playerShip ~= nil, "%s: it loads", what)
    self:check(PlayerManager:person():getFullName() == name and nameOf(PlayerManager:getShip()) == ship,
        "%s: loaded, the player is %s in %s", what, name, ship)
    self:check(math.abs(PlayerManager:credits() - credits) < 1 and #Succession.former == lives and not Succession:isBetween(),
        "%s: with their credits and the lives before", what)
end

---A hauler of the player's with its captain aboard.
---@return Entity ship, string captain
function SuccessionTest:hire(what)
    local yard
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then yard = yard or station.entity end
    end
    yard = yard or SpawnerSystem:spawnStation({ kind = "Shipyard", owner = SpawnerSystem:getFactions()[1].leader,
        position = SpawnerSystem:besideStation(SpawnerSystem:getStations()[1].entity, 90), seed = 4242 })
    AccountManager:deposit(own(), 1e6)
    putBeside(self.playerShip, yard, 3)
    InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
    local ship = PlayerFleet:buy(yard, "Hauler")
    self:need(ship ~= nil, "%s: a hauler is bought", what)
    self:need(self:wait(300, function() return PeopleManager:commanderOf(ship) ~= nil end), "%s: it has a captain", what)
    PlayerFleet:command({ ship }, "hold")
    return ship, PeopleManager:commanderOf(ship):get(require("Modules.People.Components").Person):getFullName()
end

---The wreck of the player's last ship, scanned from close by: its log in the target panel.
function SuccessionTest:shootLog(wreck)
    if not SHOTS or not wreck then return end
    -- One that isn't in view has no body, only a place.
    local p = wreck:get(Presence.Components.VirtualBody):getPosition()
    local d, up = ScaleConfig:toGameUnits(260, "starSystem"), ScaleConfig:toGameUnits(25, "starSystem")
    local body = bodyOf(self.playerShip)
    body:setPos(Position(p.x, p.y + up, p.z + d))
    body:setRot(Quat.FromLookUp(Vec3f(0, 0, -1), Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    self:wait(3)
    self:wait(10, function()
        if not FlightPointer.selected then FlightPointer:select(FlightObjects.ofEntity(wreck, "wreck")) end
        return FlightPointer.selected ~= nil
    end)
    self:wait(1.5)
    self.keyDown = true
    self:check(self:wait(40, function()
        local known = ScanReads.known(wreck)
        return known ~= nil and known.level >= ScanReads.Full
    end), "the wreck's log can be read by a scan")
    self:wait(1.5)
    self:shoot("3-log")
    self.keyDown = false
end

function SuccessionTest:testHeir()
    local what = "guided start"
    self:check(Guide.isRunning(), "%s: the guide runs", what)
    local person, ledger = PlayerManager:person(), LawSystem:historyLedger()
    self:check(person:getFullName() ~= "Captain" and person.born ~= nil, "a new game names the player (%s)",
        person:getFullName())
    local realm = SpawnerSystem:getFactions()[1]
    local history = LiveHistory:historyFaction(realm.leader)
    self:need(ledger ~= nil and history > 0, "%s: a realm of the history is here", what)
    ledger.rows["player@" .. history] = { owner = "player", realm = history, fine = 200, fineAt = LawSystem:now(), bounty = 5000,
        lastOffence = LawSystem:now(), decayedAt = LawSystem:now(), knownHulls = {}, offences = 1, flags = {},
        lastSeen = { system = self.galaxySystem, at = LawSystem:now() } }
    standing()[history] = 40
    own():setAccountBalance(3000)
    local life = self:die(what, 7)
    self:check(life.choices[1].kind == "heir" and choiceOf(life, "newcomer") ~= nil and choiceOf(life, "captain") == nil,
        "%s: with one ship an heir and a newcomer go on, no captain", what)
    self:wait(0.5)
    self:shoot("1-choice")
    local family = person.familyName
    self:goOn(what, life.choices[1])
    local after = PlayerManager:person()
    self:check(after.familyName == family and after:getFullName() ~= self.oldName, "%s: the heir has the family's name", what)
    self:check(PlayerManager:credits() >= Config.game.player.startCredits and Succession.helped,
        "%s: with as much as a new game gives (%.0f)", what, PlayerManager:credits())
    self:check(math.abs(standing()[history] - 20) < 1, "%s: and half the standing (%s)", what, tostring(standing()[history]))
    local row = LawSystem:rowOf("player", history)
    self:check(not row or row.bounty == 0 and row.fine == 0, "%s: the bounty and the fine are gone", what)
    self:check(Guide.isRunning(), "%s: the guide goes on", what)
    local notice, card = PlayerFaction:nextNotice(), MissionRenderSystem.card
    self:check((not notice or notice.kind ~= "wanted") and (not card or card.kind ~= "wanted"),
        "%s: no news for the one who died waits or is shown", what)
    self:check(metresToStation(self.playerShip) < 60e3, "%s: they start before a station (%.0f m off)", what,
        metresToStation(self.playerShip))
    self:wait(3)
    self:shoot("2-next-ship")
    local wreck = self:checkWreck(what)
    self:shootLog(wreck)
    self:reload(what)
    self.realm = history
end

function SuccessionTest:testFree()
    local what = "free captain"
    own():setAccountBalance(50000)
    local life = self:die(what, 3)
    local choice = choiceOf(life, "free")
    self:need(choice ~= nil, "%s: one is offered", what)
    local ship = choice.ship
    self:goOn(what, choice)
    self:check(PlayerManager:getShip() == ship, "%s: in the ship they had", what)
    self:check(PlayerManager:credits() <= LEAST, "%s: with what was on them (%.0f)", what, PlayerManager:credits())
    self:check((standing()[self.realm] or 0) == 0, "%s: and no standing", what)
    self:checkWreck(what)
    self:reload(what)
end

function SuccessionTest:testNewcomer()
    local what = "newcomer"
    own():setAccountBalance(50000)
    local life = self:die(what, 4)
    self:goOn(what, choiceOf(life, "newcomer"))
    self:check(PlayerManager:credits() == LEAST, "%s: with what anyone starts over with (%.0f)", what, PlayerManager:credits())
    self:checkWreck(what)
    self:reload(what)
end

function SuccessionTest:testCaptain()
    local what = "captain here"
    local ship, captain = self:hire(what)
    local longName = PlayerFleet:rename(ship, LONG_NAME)
    local killer = SpawnerSystem:getFactions()[1].leader
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.entity ~= ship and not PlayerFleet:owns(entry.entity) then killer = entry.entity end
    end
    local life = self:die(what, 5, killer)
    self:check(Succession.former[#Succession.former].how == "killed" and life.line:find(", killed", 1, true) ~= nil,
        "%s: what is told names the killing (%s)", what, life.line)
    self:check(#life.choices == 1 and life.choices[1].name == captain, "%s: only the captain goes on", what)
    self:check(life.choices[1].about:find(longName, 1, true) ~= nil, "%s: with their ship's name", what)
    self:wait(0.5)
    self:shoot("4-choice-captain")
    -- (as they are now: the economy goes on while the player chooses)
    local credits = PlayerManager:credits()
    self:goOn(what, life.choices[1])
    self:check(PlayerManager:getShip() == ship, "%s: in the ship they fly", what)
    self:check(PlayerManager:credits() >= 0.99 * credits, "%s: with all the credits (%.0f)", what, PlayerManager:credits())
    -- A person with ships and savings, but one who gives their own orders.
    CaptainProjectSystem:check()
    self:check(#ProjectManager:openOf(PlayerManager:getPlayer().id, "BuildShip") == 0,
        "%s: and nobody orders ships with them", what)
    self:checkWreck(what)
    self:reload(what)
end

function SuccessionTest:testFarCaptain()
    local what = "captain elsewhere"
    local ship, captain = self:hire(what)
    local shipName, home = nameOf(ship), self.galaxySystem
    -- Farther from the player than what comes along through a jump.
    local p = EntityPosition.Get(self.playerShip)
    bodyOf(self.playerShip):setPos(Position(p.x, p.y + ScaleConfig:toGameUnits(3e6, "starSystem"), p.z))
    self:wait(1)
    self:waitForSaves()
    local ok, why = self:switchSystem(self.galaxy.systems[home].links[1])
    self:need(ok, "%s: the player jumps away (%s)", what, tostring(why))
    self:waitForWorld()
    local away = self.galaxySystem
    self:need(away ~= home and #PlayerFleet:ships() == 0, "%s: alone", what)
    local life = self:die(what, 6)
    self:check(#life.choices == 1 and life.choices[1].name == captain and life.choices[1].far ~= nil,
        "%s: the captain left behind goes on", what)
    self:goOn(what, life.choices[1])
    self:check(self.galaxySystem == home, "%s: in the system they are in", what)
    self:check(nameOf(PlayerManager:getShip()) == shipName, "%s: in their %s", what, shipName)
    self:reload(what)
    for _, to in ipairs({ away, home }) do
        self:waitForSaves()
        ok, why = self:switchSystem(to)
        self:need(ok, "%s: a jump to system %d (%s)", what, to, tostring(why))
        self:waitForWorld()
        if to == away then self:checkWreck(what .. ", back where they died") end
    end
end

function SuccessionTest:testStation()
    local what = "station"
    local station = SpawnerSystem:spawnStation({ kind = "Refinery", owner = PlayerManager:getPlayer(),
        position = SpawnerSystem:besideStation(SpawnerSystem:getStations()[1].entity, 60), seed = 77 })
    own():setAccountBalance(100000)
    putBeside(self.playerShip, station, 4)
    self:wait(2)
    local life = self:die(what, 8)
    self:check(#life.choices == 1 and life.choices[1].kind == "heir", "%s: only an heir goes on", what)
    self:goOn(what, life.choices[1])
    self:wait(3)
    self:shoot("5-station")
    self:check(PlayerManager:credits() < 100000 and PlayerManager:credits() >= LEAST,
        "%s: the fighter is paid from the inheritance (%.0f left)", what, PlayerManager:credits())
    self:check(station:get(Economy.Ownership):getOwner() == PlayerManager:getPlayer().id, "%s: and owns the station", what)
    if station:get(DockingComponents.DockingPorts) then
        local d = EntityPosition.Get(self.playerShip):distance(EntityPosition.Get(station))
        self:check(d < 60 * bodyOf(station):getBoundingRadius(), "%s: before which they start", what)
    end
    self:checkWreck(what)
    self:reload(what)
end

---The page a new game starts from, with the field for the player's name.
function SuccessionTest:testNewGamePage()
    -- In one go, as the menu does it: in this coroutine it would pause with half the scene gone.
    FrameScheduler:atOnce(function() self:returnToMainMenu() end)
    for _ = 1, 60 do coroutine.yield() end
    UIPageMainMenu:setView("Newgame")
    for _ = 1, 30 do coroutine.yield() end
    local view = UIPageMainMenu:getCurrentView()
    self:check(view ~= nil and view.name == "Newgame", "New Game: its page is shown")
    self:shoot("6-new-game")
end

---Brings the player into a ship again after a case that ended early.
function SuccessionTest:recover()
    self.keyDown = false
    self:waitForWorld()
    if Succession:isBetween() then
        self:wait(60, function() return Succession.life == nil or Succession.life.phase == "choosing" end)
        if Succession.life then Succession:choose(Succession.life.choices[1]) end
        self:wait(120, function() return not Succession:isBetween() end)
    end
    self:waitForWorld()
end

function SuccessionTest:run()
    self:wait(3)
    for _, case in ipairs({ "testHeir", "testFree", "testNewcomer", "testCaptain", "testFarCaptain", "testStation" }) do
        if not self.playerShip then return end
        Log.Info("SuccessionTest: %s", case)
        local ok, err = xpcall(function() self[case](self) end, function(e)
            return e == ENDED and e or debug.traceback(tostring(e))
        end)
        if not ok then
            if err ~= ENDED then self:check(false, "%s ran (%s)", case, err) end
            self:recover()
            -- The guided start's help is given once: a case after one that ended early counts without it.
            Succession.helped = true
        end
    end
    local ok, err = xpcall(function() self:testNewGamePage() end, debug.traceback)
    if not ok then self:check(false, "testNewGamePage ran (%s)", err) end
end

function SuccessionTest:onInit()
    ShipActions.ScanView.isDown = function() return self.keyDown == true end
    Game.onInit(self)
end

function SuccessionTest:onInput(data)
    Game.onInput(self, data)
    if self.over or self.historyTimelapse then return end
    if not self.thread and ((self.loadJob and not self.loadJob.done) or not self.playerShip
        or not SpawnerSystem:getFactions()[1] or not SpawnerSystem:getStations()[1]) then
        return
    end
    self.clock = (self.clock or 0) + data:deltaTime()
    self.thread = self.thread or coroutine.create(function() self:run() end)
    local ok, err = coroutine.resume(self.thread)
    if not ok then self:check(false, "the test ran (%s)", debug.traceback(self.thread, tostring(err))) end
    if coroutine.status(self.thread) == "dead" then
        self.over = true
        Log.Info("SuccessionTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
        self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

function SuccessionTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.shot then
        self:captureSave(self.shot)
        self.shot = nil
    end
end

return SuccessionTest
