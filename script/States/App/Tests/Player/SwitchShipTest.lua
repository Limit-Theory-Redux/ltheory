-- Going over to another of the player's ships without a station (`ShipSwitch`; doc/script/player.md, "Flying another
-- of your ships"), in the default scenario with a fighter near the player's ship and a hauler far off, asleep:
-- - Command's menu of the hauler has "Fly this ship"; greyed with the travel drive on; chosen, the player flies the
--   hauler, awake, the map stays as it is and the camera is with the hauler when the map closes;
-- - the ship left holds where it was, with a captain; the player goes back to it;
-- - in flight the action line names the key while the fighter is the target; a short press does nothing, a hold goes
--   over; a hold with the drive on says why not;
-- - in the middle of a fight the player goes over to a ship that fights, and back;
-- - the free cursor's menu has the row, and a greyed one keeps the menu open;
-- - a save after a change loads with the same ship flown and the other two in the fleet.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Player/SwitchShipTest
--   LTHEORY_SWITCH_SHOTS   a folder: the map's menu, plain and greyed, and the action line
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local Constructs = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Presence = require('Modules.Presence')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local GalaxyRoute = require('Modules.Travel.Managers.GalaxyRoute')
local FlightPointer = require('Modules.Player.Managers.FlightPointer')
local PlayerActions = require('Modules.Player.Managers.PlayerActions')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local ShipSwitch = require('Modules.Player.Managers.ShipSwitch')
local ShipActions = require('Input.ActionBindings.ShipActions')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class SwitchShipTest: LimitTheoryRedux
local SwitchShipTest = Subclass("SwitchShipTest", Game)

local SHOTS = os.getenv('LTHEORY_SWITCH_SHOTS')
local SLOT = "test-switch-ship"
-- Frames before the first step, and the seconds any one step may take.
local SETTLE_FRAMES, STEP_S = 200, 40
-- How far off the two other ships are.
local NEAR_M, FAR_M = 3e3, 4e8

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
SwitchShipTest.autostartScenario = scenario
SwitchShipTest.autostartSeed = 1

function SwitchShipTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function SwitchShipTest:captureTick()
    if not self.shot then return end
    local path = string.format("%s/%s.png", SHOTS, self.shot)
    self.shot = nil
    self:captureSave(path)
end

function SwitchShipTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SwitchShipTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SwitchShipTest: FAILED: " .. what, ...)
    end
    return ok
end

function SwitchShipTest:finish()
    self.done = true
    os.remove(GameSave.path(SLOT))
    Log.Info("SwitchShipTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function bodyOf(ship)
    return ship:get(PhysicsComponents.RigidBody):getRigidBody()
end

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

local function dormant(ship)
    return ship:get(Presence.Components.Dormant)
end

---Where a ship is, awake or not.
local function placeOf(ship)
    local asleep = dormant(ship)
    return asleep and asleep.position or bodyOf(ship):getPos()
end

local function metresBetween(a, b)
    return a:distance(b) / units(1)
end

local function agentOf(ship)
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---The row "Fly this ship" of a menu.
local function flyRow(items)
    for _, item in ipairs(items) do
        if item[1] == "Fly this ship" then return item end
    end
    return nil
end

---The player flies `ship`, awake, with the controls, the weapons and the camera there; `left` is in the fleet and
---holds. The camera is looked at with the map closed only.
---@param when string
function SwitchShipTest:checkFlown(when, ship, left)
    self:check(PlayerManager:getShip() == ship and self.playerShip == ship and self.player.ship == ship,
        "%s: the player flies it", when)
    self:check(not dormant(ship) and not agentOf(ship) and not PlayerFleet:owns(ship),
        "%s: it is awake, has no captain and is in no fleet", when)
    self:check(ship:get(Constructs.AutoPilot) and ship:get(Constructs.ShipFlightControl) and
        ship:get(Constructs.ControlInput) and ship:get(Constructs.TravelDrive), "%s: it can be flown", when)
    local agent = agentOf(left)
    self:check(PlayerFleet:owns(left) and agent and agent.command == "hold", "%s: the ship left holds (%s)", when,
        tostring(agent and agent.command))
    self:check(not left:get(Constructs.AutoPilot), "%s: with the player's controls off it", when)
    if self.mapMode == 0 then
        local off = metresBetween(CameraManager:getEye(), placeOf(ship))
        self:check(off < 1000, "%s: the camera is with it (%.0f m)", when, off)
    end
end

-- The key of the action line, as the test holds it: "press", "down", "held" or nil.
function SwitchShipTest:useKey()
    local key = ShipActions.FlyShip
    key.isPressed = function() return self.key == "press" end
    key.isDown = function() return self.key ~= nil end
    key.isHeld = function() return self.key == "held" end
end

-- The steps in turn: each runs every frame until it returns true. `n` counts its frames, `s` its seconds.
local steps = {}
local function add(name, run) steps[#steps + 1] = { name = name, run = run } end

add("ships", function(self, n)
    if n == 1 then
        self:useKey()
        self.own = self.playerShip
        self.player:setMode(Enums.CameraMode.Chase)
        -- Out of every station's way.
        local p = bodyOf(self.own):getPos()
        local at = Position(p.x, p.y + units(2e6), p.z)
        bodyOf(self.own):setPos(at)
        self.home = at
        local player = PlayerManager:getPlayer()
        local function make(kind, x)
            return SpawnerSystem:spawnAgent({ kind = kind, owner = player, economy = true,
                position = Position(at.x + units(x), at.y, at.z) })
        end
        self.fighter, self.hauler = make("Fighter", NEAR_M), make("Hauler", FAR_M)
        return
    end
    if not (PlayerFleet:owns(self.fighter) and PlayerFleet:owns(self.hauler)) then return end
    PlayerFleet:command({ self.fighter, self.hauler }, "hold")
    return true
end)

add("asleep", function(self)
    if not dormant(self.hauler) or dormant(self.fighter) then return end
    self:check(true, "the far ship is asleep, the near one isn't")
    self:check(ShipSwitch:row(self.own) == nil, "the ship flown has no row")
    self:check(ShipSwitch:row(SpawnerSystem:getStations()[1].entity) == nil, "nor has a station")
    self:toggleAssets()
    return true
end)

add("map", function(self, n, s)
    local map = self:map()
    if n < 60 or s < 1 then return end
    if n == 60 or not self.map1 then
        self.map1 = map
        map:setCameraMode("tactical")
        map:scanBodies()
        map:select({ entry = map:entryOf(self.hauler) })
        self.at = placeOf(self.hauler)
    end
    if s < 3 then return end
    -- With the travel drive on it is greyed.
    local drive = self.own:get(Constructs.TravelDrive)
    drive:setState("active")
    local row = flyRow(map:menuItems())
    drive:setState("idle")
    self:check(row and row.off == "Your drive is on", "with the drive on the row says why not (%s)",
        tostring(row and row.off))
    row = flyRow(map:menuItems())
    if not self:check(row and not row.off, "Command's menu offers to fly it") then return self:finish() end
    self.item = row
    map.menu = { x = 300, y = 300, target = map.selected }
    self.shot = "menu"
    return true
end)

add("menu", function(self, n)
    local drive = self.own:get(Constructs.TravelDrive)
    if n == 3 then
        self.greyed = ShipSwitch.why
        ShipSwitch.why = function() return "Your drive is on" end
    elseif n == 5 then
        self.shot = "menu-greyed"
    elseif n == 8 then
        local buttons = 0
        for _, b in ipairs(self:map().overlay.ui.buttons) do
            if b.action == self.item[2] then buttons = buttons + 1 end
        end
        ShipSwitch.why = nil
        self:check(self:map().menu ~= nil and buttons == 0 and drive:getState() == "idle", "greyed it can't be clicked")
    elseif n == 10 then
        self:map().menu = nil
        GalaxyRoute.path, GalaxyRoute.at = { 1, 2 }, 1
        self.item[2]()
        return true
    end
end)

add("far", function(self, _, s)
    if s < 2 then return end
    local map = self:map()
    self:check(map == self.map1 and map.playerShip == self.hauler and self.mapMode == 2, "the map stays as it is")
    local entry = map:entryOf(self.hauler)
    self:check(entry and entry.kind == "player" and map:playerEntry() == entry, "and shows it as the player's (%s)",
        tostring(entry and entry.kind))
    self:check(not GalaxyRoute:active(), "the journey plotted for the ship left has ended")
    self:check(metresBetween(placeOf(self.hauler), self.at) < 2e4, "it is where it was (%.0f m)",
        metresBetween(placeOf(self.hauler), self.at))
    self:checkFlown("far ship", self.hauler, self.own)
    self:setMapMode(0)
    return true
end)

add("bridge", function(self, _, s)
    if s < 2 then return end
    self:checkFlown("far ship, map closed", self.hauler, self.own)
    self:check(CameraManager:getActiveCameraName() ~= "Map", "the map gave the camera back")
    local off = metresBetween(placeOf(self.own), self.home)
    self:check(off < 5e3, "the ship left is where it was (%.0f m)", off)
    self:check(ShipSwitch:fly(self.own), "the player goes back")
    return true
end)

add("back", function(self, _, s)
    if s < 2 or dormant(self.fighter) then return end
    self:checkFlown("back", self.own, self.hauler)
    self:check(PlayerAim:pick(self.fighter), "the near ship is picked as the target")
    return true
end)

add("line", function(self, n)
    if n < 5 then return end
    local line = PlayerActions:current(self.own)
    self:check(line and line.id == "flyShip" and line.verb == "switch to this ship" and line.hold and line.key ~= nil,
        "the action line offers it (%s, %s)", tostring(line and line.id), tostring(line and line.key))
    self.shot = "line"
    return true
end)

-- A short press; then a hold with the drive on; then a hold.
add("keys", function(self, n)
    local drive = self.own:get(Constructs.TravelDrive)
    if n == 3 then self.key = "press"
    elseif n == 4 then self.key = "down"
    elseif n == 6 then self.key = nil
    elseif n == 8 then
        self:check(self.playerShip == self.own, "a short press does nothing")
        self.stateOf, drive.getState = drive.getState, function() return "charging" end
        self.key = "press"
    elseif n == 9 then self.key = "held"
    elseif n == 11 then
        local line = PlayerActions:current(self.own)
        self:check(self.playerShip == self.own and line and line.warn and line.text == "Your drive is on",
            "with the drive on it says why not (%s)", tostring(line and line.text))
        drive.getState = nil
        self.key = nil
    elseif n == 14 then self.key = "press"
    elseif n == 15 then self.key = "held"
    elseif n == 18 then
        self.key = nil
        self:check(self.playerShip == self.fighter, "held, the player goes over")
        return true
    end
end)

add("near", function(self, _, s)
    if s < 1.5 then return end
    self:checkFlown("near ship", self.fighter, self.own)
    self:check(PlayerActions:current(self.fighter) == nil or PlayerActions:current(self.fighter).id ~= "flyShip",
        "the action line is quiet again")
    local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = 12, credits = 0 })
    local p = placeOf(self.own)
    self.enemy = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, economy = false,
        position = Position(p.x, p.y, p.z + units(2500)) })
    PlayerFleet:command({ self.own }, "attack", self.enemy)
    return true
end)

add("fight", function(self)
    local combat = PeopleManager:commandOf(self.own, Factions.CombatAgent) or self.own:get(Factions.CombatAgent)
    if not (combat and combat.target == self.enemy.id) then return end
    self:check(true, "the ship left fights")
    self:check(ShipSwitch:fly(self.own), "the player goes over to it in the fight")
    return true
end)

add("fought", function(self, _, s)
    if s < 4 then return end
    if not self:check(Registry:hasEntity(self.own) and Registry:hasEntity(self.fighter), "both ships are there") then
        return self:finish()
    end
    self:checkFlown("in the fight", self.own, self.fighter)
    self:check(PlayerArmament.battery ~= nil and PlayerArmament.battery.ship == self.own,
        "its weapons are the player's to fire")
    local fires
    for _, battery in ipairs(self.weaponCombat:getBatteries()) do
        if battery.ship == self.fighter then fires = (fires or 0) + 1 end
    end
    self:check(fires == 1, "the ship left has its weapons once (%s)", tostring(fires))
    self:check(ShipSwitch:fly(self.fighter), "and the player goes back in the fight")
    if Registry:hasEntity(self.enemy) and not dormant(self.enemy) then
        bodyOf(self.enemy):setPos(Position(self.home.x - units(5e8), self.home.y, self.home.z))
    end
    return true
end)

add("menu in flight", function(self, _, s)
    if s < 1.5 then return end
    PlayerFleet:command({ self.own }, "hold")
    self:checkFlown("back in the fight", self.fighter, self.own)
    local actions = self:pointerActions()
    local object = { entity = self.own, target = true, key = self.own.id, name = "own" }
    local row = flyRow(FlightPointer:itemsFor(object, actions))
    self:check(row and not row.off, "the free cursor's menu has it")
    self:check(ShipSwitch:row(self.enemy) == nil, "and an enemy's has not")
    FlightPointer.menu = { x = 100, y = 100, entity = self.own, name = "own",
        items = { { "Fly this ship", function() self:check(false, "a greyed row does nothing") end,
            off = "It is docked" } } }
    local x, y = FlightPointer:menuRowPlace(1)
    FlightPointer:press(self.player, "primary", x, y, actions)
    self:check(FlightPointer.menu ~= nil, "a greyed row keeps the menu open")
    FlightPointer.menu = nil
    self:check(self:saveGame(SLOT, { name = "SwitchShipTest" }), "the game starts saving")
    return true
end)

add("saved", function(self)
    if self.saveJob then return end
    self.lastLoad = nil
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end)

add("loaded", function(self, _, s)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 2 or s < 2 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local hauler, own
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        if ship:get(Economy.Inventory):getCapacity() == 600 then hauler = ship else own = ship end
    end
    if not self:check(hauler ~= nil and own ~= nil, "the other two are in the fleet") then return self:finish() end
    self:checkFlown("loaded", self.playerShip, own)
    self:check(ShipSwitch:fly(own), "loaded, the player can change ships again")
    self.fighter = PlayerFleet:ownShips()
    self:check(self.playerShip == own and #self.fighter == 2, "and does")
    return true
end)

function SwitchShipTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.done then return end
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local now = Engine:getTime()
    self.index = self.index or 1
    if not self.stepAt then self.stepAt, self.stepN = now, 0 end
    self.stepN = self.stepN + 1
    local step = steps[self.index]
    if step.run(self, self.stepN, now - self.stepAt) then
        self.index, self.stepAt = self.index + 1, nil
        if not steps[self.index] then self:finish() end
    elseif not self.done and now - self.stepAt > STEP_S then
        self:check(false, "step '%s' in time", step.name)
        self:finish()
    end
end

return SwitchShipTest
