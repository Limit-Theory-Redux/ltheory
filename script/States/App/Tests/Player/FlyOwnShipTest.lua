-- Flying another of the player's ships (doc/script/player.md, "Flying another of your ships"): starts
-- the game into the default scenario with its economy, buys a hauler and a fighter, and docks the player
-- and the hauler at the shipyard. The player takes the hauler: checks that the game, the camera, the
-- hold, the ship's summary, the weapons, the taken contract, the escorts and the fleet follow, that the
-- ship left stays docked in the fleet with its cargo and a captain, and that nobody and no order is left
-- on the hauler. A contract its captain worked is given up, and a departure asked for is called off. Then
-- they fly it, save and load, dock again, switch back and save and load once more: the cargo stays in its
-- ship and no ship is there twice or gone. Last, a faction's hauler gives up to the player, who takes it
-- over, has it dock and flies it: it keeps the look it was built with, also through a save and load. At
-- each step, docked, in flight and loaded, one ship is called "You", the one flown; a ship named while
-- flown has that name once left; no save holds "You"; a ship built in place of the flown one takes the
-- label. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FlyOwnShipTest
--
--   LTHEORY_OWNSHIPS_SHOTS   a folder: screenshots of Fleets before the switch and with the ship taken
--                            over, Loadout after the switch, and the HUD and first-person view in flight

local Scenarios          = require('Config.Scenarios')
local ScaleConfig        = require('Config.Gen.UniverseScaleConfig')
local Economy            = require('Modules.Economy.Components')
local Rendering          = require('Modules.Rendering.Components')
local Registry           = require('Core.ECS.Registry')
local PhysicsComponents  = require('Modules.Physics.Components')
local PlayerComponents   = require('Modules.Player.Components')
local Constructs         = require('Modules.Constructs.Components')
local CoreComponents     = require('Modules.Core.Components')
local NameComponent      = require('Modules.Core.Components.NameComponent')
local Factions           = require('Modules.Factions.Components')
local DockingComponents  = require('Modules.Docking.Components')
local SurrenderSystem    = require('Modules.Factions.Systems.SurrenderSystem')
local StationViewSystem  = require('Modules.Cameras.Systems.StationViewSystem')
local InventoryManager   = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem  = require('Modules.Economy.Systems.MarketplaceSystem')
local AutoPilotSystem    = require('Modules.Constructs.Systems.AutoPilotSystem')
local DockingSystem      = require('Modules.Docking.Systems.DockingSystem')
local FactionManager     = require('Modules.Factions.Managers.FactionManager')
local PeopleManager      = require('Modules.People.Managers.PeopleManager')
local SpawnerSystem      = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager      = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts    = require('Modules.Player.Managers.PlayerContracts')
local PlayerFleet        = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipInfo     = require('Modules.Player.Managers.PlayerShipInfo')
local PlayerShipSwap     = require('Modules.Player.Managers.PlayerShipSwap')
local EntityName         = require('Shared.Helpers.EntityName')
local LossRecords        = require('Modules.Salvage.Managers.LossRecords')
local SaveGame           = require('Core.Save.SaveGame')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local ProjectManager     = require('Modules.Projects.Managers.ProjectManager')
local DockedScreen       = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local Fleets             = require('UI.HmGui.Views.Gameplay.Docked.Fleets')
local Items              = require('Shared.Registries.Items')
local GameSave           = require('States.GameSave')
local Game               = require('States.App.LTheoryRedux')

---@class FlyOwnShipTest: LimitTheoryRedux
local FlyOwnShipTest = Subclass("FlyOwnShipTest", Game)

local SHOTS = os.getenv('LTHEORY_OWNSHIPS_SHOTS')
local SLOT = "test-fly-own-ship"
-- Simulated seconds any one step may wait for something (a crew, a docking, a save) before it counts as
-- failed: frames would give a fast machine less time than the flights take.
local STEP_S = 400
-- Frames a screen is up before its screenshot.
local SHOT_FRAMES = 20
-- Units of ore put in each hold: what tells the two holds apart.
local OWN_ORE, HAULER_ORE = 5, 40
-- How far from the port the taken ship flies before the save.
local AWAY_M = 3000

Config.paths.files = Directory.GetPrefPath(Config.org, 'FlyOwnShipTest')

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FlyOwnShipTest.autostartScenario = scenario
FlyOwnShipTest.autostartSeed = 1

function FlyOwnShipTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function FlyOwnShipTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("FlyOwnShipTest: saved %s", path)
end

function FlyOwnShipTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FlyOwnShipTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FlyOwnShipTest: FAILED: " .. what, ...)
    end
    return ok
end

function FlyOwnShipTest:finish()
    os.remove(GameSave.path(SLOT))
    EventBus:setTimeScale(1)
    Log.Info("FlyOwnShipTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function ore()
    return Items.RawMaterials.IronOre.id
end

local function oreIn(ship)
    return InventoryManager:count(ship:get(Economy.Inventory), ore())
end

local function agentOf(ship)
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

local function yardStation()
    for _, station in ipairs(SpawnerSystem:getStations()) do
        if station.kind == "Shipyard" then return station.entity end
    end
    return nil
end

---The player's fleet ship of a kind.
---@param kind string
---@return Entity|nil
local function fleetShip(kind)
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.kind == kind then return row.ship end
    end
    return nil
end

---Puts the player's ship beside the yard, in reach to dock.
function FlyOwnShipTest:beside(yard)
    local body = yard:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    local own = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    own:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
    own:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

-- The name the player gives the hauler while flying it.
local NAMED = "Long Haul"

---One ship is called "You": the one flown. What is kept of it is its own name or kind.
---@param when string
function FlyOwnShipTest:checkLabel(when)
    local flown, labelled = PlayerManager:getShip(), 0
    for _, name in Registry:view(NameComponent) do
        if name:getName() == "You" then labelled = labelled + 1 end
    end
    local name = flown:get(NameComponent)
    local kept = name:getTrueName()
    self:check(labelled == 1 and name:getName() == "You" and EntityName.within(flown, "?") == "you",
        "%s: one ship is \"You\", the one flown (%d)", when, labelled)
    self:check(kept ~= "You" and not kept:find("Entity", 1, true), "%s: its own name is kept (%s)", when, kept)
end

---No string of the finished save is the label.
---@param when string
function FlyOwnShipTest:checkSaved(when)
    local save = SaveGame.read(GameSave.path(SLOT))
    if not self:check(save ~= nil, "%s: the save reads", when) then return end
    local seen, found = {}, 0
    local function walk(value)
        if value == "You" then found = found + 1 end
        if type(value) ~= "table" or seen[value] then return end
        seen[value] = true
        for key, held in pairs(value) do
            walk(key)
            walk(held)
        end
    end
    walk(save.sections)
    self:check(found == 0, "%s: the save holds no \"You\" (%d)", when, found)
end

---The game, the camera, the hold and the summary are about `ship`, of `capacity` with `units` of ore;
---nobody is aboard it, it is in no fleet, and the three ships are each there once.
---@param when string
function FlyOwnShipTest:checkFlown(when, ship, capacity, units)
    self:checkLabel(when)
    self:check(PlayerManager:getShip() == ship and self.playerShip == ship, "%s: the player's ship is it", when)
    self:check(self.player.ship == ship, "%s: the controls and camera are on it", when)
    self:check(self.playerShipHandle ~= nil and self.playerShipHandle.root == ship, "%s: the game holds its hull",
        when)
    local summary = PlayerShipInfo:summary()
    self:check(summary.cargoCapacity == capacity, "%s: the hold shown is %d (%s)", when, capacity,
        tostring(summary.cargoCapacity))
    self:check(oreIn(ship) == units, "%s: it holds %d ore (%d)", when, units, oreIn(ship))
    local kind = capacity == 600 and "Hauler" or "Fighter"
    local shown = summary.class or summary.type -- as the screens do
    self:check(shown == kind, "%s: its screens call it a %s (%s)", when, kind, tostring(shown))
    self:check(#PeopleManager:membersOf(ship) == 0 and not agentOf(ship), "%s: no captain, no crew and no order on it",
        when)
    local listed = false
    for _, entry in ipairs(SpawnerSystem:getAgents()) do listed = listed or entry.entity == ship end
    self:check(not listed and not PlayerFleet:owns(ship), "%s: it is no fleet ship", when)
    self:check(ship:get(Constructs.AutoPilot) and ship:get(Constructs.ShipFlightControl)
        and ship:get(Constructs.ControlInput) and ship:get(Constructs.TravelDrive),
        "%s: it can be flown", when)
    self:check(ship:get(Constructs.Targetable):getTeam() == FactionManager.PLAYER_TEAM,
        "%s: it is on the player's team", when)
    local owned = 0
    local player = PlayerManager:getPlayer()
    for entity, ownership in Registry:view(Economy.Ownership) do
        if ownership:getOwner() == player.id and entity:get(Constructs.ShipData) then owned = owned + 1 end
    end
    self:check(#PlayerFleet:ownShips() == 2 and owned == 3, "%s: two ships in the fleet, three owned (%d, %d)", when,
        #PlayerFleet:ownShips(), owned)
end

---`ship` is a fleet ship the player left: a captain on a dock order at `yard`, its hold and its cargo.
---@param when string
function FlyOwnShipTest:checkLeft(when, ship, yard, capacity, units)
    if not self:check(ship ~= nil and PlayerFleet:owns(ship), "%s: the ship left is in the fleet", when) then return end
    local agent = agentOf(ship)
    self:check(agent.command == "dock" and agent.moored and agent.commandTargetId == yard.id,
        "%s: ordered to stay docked there (%s, %s)", when, tostring(agent.command), tostring(agent.moored))
    self:check(not agent.job and not agent.projectId and agent.orders == "any", "%s: no other work (%s)", when,
        tostring(agent.orders))
    self:check(ship:get(Economy.Inventory):getCapacity() == capacity and oreIn(ship) == units,
        "%s: its hold of %d with %d ore (%s, %d)", when, capacity, units,
        tostring(ship:get(Economy.Inventory):getCapacity()), oreIn(ship))
    self:check(not ship:get(Constructs.AutoPilot) and not ship:get(Constructs.ShipFlightControl),
        "%s: the player's controls are off it", when)
    self:check(ship:get(Constructs.Targetable):getTeam() == FactionManager.PLAYER_FLEET_TEAM,
        "%s: it is on the fleet's team", when)
end

---What is about the ship the player flies: the taken contract, the escort project and the escort.
---@param when string
function FlyOwnShipTest:checkFollows(when, ship, left)
    self:check(ship:get(PlayerComponents.Contract) ~= nil and left:get(PlayerComponents.Contract) == nil,
        "%s: the taken contract is on the ship flown", when)
    local warded = nil
    for _, project in ipairs(PlayerContracts:own()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Escort" and data:isOpen() then warded = data.target.ward end
    end
    self:check(warded == ship.id, "%s: the escort project guards it (%s)", when, tostring(warded))
    local escort = fleetShip("Fighter")
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.kind == "Fighter" and row.orders == "escort" then escort = row.ship end
    end
    self:check(agentOf(escort).escortWardId == ship.id, "%s: the escorting fighter escorts it", when)
end

---In first person the flown hull isn't drawn; the ship left is.
---@param when string
function FlyOwnShipTest:checkFirstPerson(when, flown, left)
    self:check(not flown:get(Rendering.Render):isVisible(), "%s: in first person the hull flown is not drawn", when)
    self:check(left:get(Rendering.Render):isVisible(), "%s: the ship left is drawn", when)
end

---The batteries that fire for the player's ships.
function FlyOwnShipTest:batteries()
    local n = 0
    for _, battery in ipairs(self.weaponCombat.batteries) do
        if battery.team == FactionManager.PLAYER_TEAM or battery.team == FactionManager.PLAYER_FLEET_TEAM then
            n = n + 1
        end
    end
    return n
end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- Buys a hauler and a fighter, with hulls stocked for them.
steps[#steps + 1] = function(self)
    local yard = yardStation()
    if not yard then return end
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    local bought = {}
    for _, kind in ipairs({ "Hauler", "Fighter" }) do
        InventoryManager:add(yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
        bought[#bought + 1] = PlayerFleet:buy(yard, kind)
    end
    self.hauler, self.escort = bought[1], bought[2]
    if not self:check(#bought == 2, "a hauler and a fighter are bought") then return self:finish() end
    self:beside(yard)
    return true
end

-- Cargo in both, the fighter escorting, a contract and an escort project on the ship flown; both dock.
steps[#steps + 1] = function(self)
    if not (PlayerFleet:owns(self.hauler) and PlayerFleet:owns(self.escort)) then return end
    local yard = yardStation()
    if PlayerDockingSystem.inReach ~= yard then
        self:beside(yard)
        return
    end
    self.own = self.playerShip
    self:check(InventoryManager:add(self.own:get(Economy.Inventory), ore(), OWN_ORE)
        and InventoryManager:add(self.hauler:get(Economy.Inventory), ore(), HAULER_ORE), "ore goes into both holds")
    self:check(PlayerFleet:setOrders(self.escort, "escort"), "the fighter escorts the player")
    local now = MarketplaceSystem:now()
    self.own:add(PlayerComponents.Contract({
        kind = "patrol", projectId = 0, ownerId = yard.id, key = "patrol:" .. yard.id, stationId = yard.id,
        payout = 1, duration = 1e9, expiresAt = now + 1e9,
    }))
    self:check(PlayerContracts:escortMe(100000, 1000, "own") ~= nil, "an escort is asked for the ship flown")
    self:check(PlayerDockingSystem:dock(), "the player docks")
    PlayerFleet:command({ self.hauler }, "dock", yard)
    EventBus:setTimeScale(4)
    return true
end

steps[#steps + 1] = function(self)
    if not (PlayerDockingSystem:isDocked() and DockingSystem:isDocked(self.hauler)) then return end
    EventBus:setTimeScale(1)
    self:check(PlayerShipSwap:blocker(self.hauler) == nil, "the docked hauler can be flown")
    self:check(PlayerShipSwap:blocker(self.escort) == "away", "a ship not docked here can't")
    self:check(PlayerShipSwap:blocker(self.own) == "none", "nor the ship flown")
    self.armed = self:batteries()
    DockedScreen.show("Fleets")
    Fleets.state().selected = self.hauler.id
    self.wait = SHOT_FRAMES
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if SHOTS then self.shot = SHOTS .. "/own-ships-fleets.png" end
    self.wait = 3
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    local yard = yardStation()
    -- Its captain works a contract, and both ships have asked for the departure lane.
    agentOf(self.hauler).job = { kind = "patrol", projectId = 0 }
    local waiting = { self.hauler:get(DockingComponents.Docking), self.own:get(DockingComponents.Docking) }
    for _, docking in ipairs(waiting) do docking.wantsOut, docking.wantsOutSince = true, 0 end
    local flies, gaveUp = PlayerShipSwap:fly(self.hauler)
    if not self:check(flies, "the player takes the hauler") then return self:finish() end
    self:check(gaveUp == "patrol contract", "the contract its captain worked is given up (%s)", tostring(gaveUp))
    self:check(not waiting[1].wantsOut and not waiting[2].wantsOut, "neither ship still asks to leave its port")
    self:checkFlown("switched", self.hauler, 600, HAULER_ORE)
    self:checkLeft("switched", self.own, yard, 120, OWN_ORE)
    self:checkFollows("switched", self.hauler, self.own)
    self:check(DockingSystem:isDocked(self.own) and DockingSystem:isDocked(self.hauler), "both stay docked")
    self:check(self:batteries() == self.armed, "each armed ship has one battery (%d, %d)", self:batteries(),
        self.armed)
    local row = nil
    for _, r in ipairs(PlayerFleet:ships()) do
        if r.ship == self.own then row = r end
    end
    self:check(row ~= nil and row.kind == "Fighter" and row.name ~= "SpaceshipEntity",
        "the ship left is listed as a fighter with a name (%s)", row and row.name or "?")
    DockedScreen.show("Loadout")
    self.wait = SHOT_FRAMES
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if SHOTS then self.shot = SHOTS .. "/own-ships-loadout.png" end
    self.wait = 3
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    self:check(PlayerDockingSystem:undock(), "the hauler leaves its port")
    return true
end

-- Out of the port the player has the controls: the autopilot flies it off.
steps[#steps + 1] = function(self)
    if DockingSystem:phaseOf(self.hauler) then return end
    local p = self.hauler:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    self.from = Position(p.x, p.y, p.z)
    local away = ScaleConfig:toGameUnits(AWAY_M * 2, "starSystem")
    AutoPilotSystem:engage(self.hauler, Position(p.x, p.y + away, p.z))
    EventBus:setTimeScale(4)
    return true
end

steps[#steps + 1] = function(self)
    local p = self.hauler:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    if p:distance(self.from) < ScaleConfig:toGameUnits(AWAY_M, "starSystem") then return end
    EventBus:setTimeScale(1)
    AutoPilotSystem:disengage(self.hauler)
    self:check(true, "the hauler flies")
    self:check(DockingSystem:isDocked(self.own) and agentOf(self.own).command == "dock",
        "the ship left stays docked meanwhile")
    self.wait = SHOT_FRAMES
    return true
end

-- The HUD of the ship taken, then its first-person view, once the station view has handed the camera back.
steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 or StationViewSystem:isActive() then return end
    if SHOTS then self.shot = SHOTS .. "/own-ships-hud.png" end
    self.wait = 3
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    self.player:setMode(Enums.CameraMode.FirstPerson)
    self.wait = SHOT_FRAMES
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    self:checkFirstPerson("flying", self.hauler, self.own)
    if SHOTS then self.shot = SHOTS .. "/own-ships-first-person.png" end
    self.wait = 3
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    self.player:setMode(Enums.CameraMode.Chase)
    self:checkLabel("in flight")
    self:check(self:saveGame(SLOT, { name = "FlyOwnShipTest" }), "the game starts saving")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self:checkSaved("in flight")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 2 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local yard = yardStation()
    local flown = PlayerManager:getShip()
    local own = nil
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        if ship:get(Economy.Inventory):getCapacity() == 120 and oreIn(ship) == OWN_ORE then own = ship end
    end
    if not self:check(flown ~= nil and own ~= nil, "loaded: both ships are back") then return self:finish() end
    self.hauler, self.own = flown, own
    self:checkFlown("loaded", flown, 600, HAULER_ORE)
    self:checkLeft("loaded", own, yard, 120, OWN_ORE)
    self:checkFollows("loaded", flown, own)
    self:check(self:batteries() == self.armed, "loaded: each armed ship has one battery (%d, %d)", self:batteries(),
        self.armed)
    EventBus:setTimeScale(4)
    return true
end

-- Ships load undocked: the ship left goes back to its port, and the player docks again.
steps[#steps + 1] = function(self)
    local yard = yardStation()
    if not PlayerDockingSystem:isDocked() then
        if not DockingSystem:phaseOf(self.playerShip) then
            if PlayerDockingSystem.inReach == yard then PlayerDockingSystem:dock() else self:beside(yard) end
        end
        return
    end
    if not DockingSystem:isDocked(self.own) then return end
    EventBus:setTimeScale(1)
    self:check(PlayerFleet:rename(self.playerShip, NAMED) == NAMED
        and PlayerManager:getShip():get(NameComponent):getName() == "You"
        and require('Modules.Player.Managers.PlayerShipInfo'):summary().name == NAMED,
        "the ship flown is named: still \"You\", its own screen says %s", NAMED)
    -- Taken in first person, the camera and what is drawn change with the ship.
    self.player:setMode(Enums.CameraMode.FirstPerson)
    if not self:check(PlayerShipSwap:fly(self.own), "the player takes their first ship back") then
        return self:finish()
    end
    self:checkFirstPerson("switched back", self.own, self.hauler)
    self.player:setMode(Enums.CameraMode.Chase)
    self:checkFlown("switched back", self.own, 120, OWN_ORE)
    self:checkLeft("switched back", self.hauler, yard, 600, HAULER_ORE)
    self:checkFollows("switched back", self.own, self.hauler)
    local left = self.hauler:get(NameComponent):getName()
    self:check(left == NAMED, "switched back: the ship left has its name (%s)", left)
    local line = PlayerFleet:acknowledge("guard", self.own, { ordered = { self.hauler }, gaveUp = {}, cant = {} })
    self:check(line ~= nil and line:find("guarding you", 1, true) ~= nil, "an order's line says \"you\" (%s)", line)
    local lost = LossRecords.of(self.hauler, NAMED, "Hauler", self.own.id)
    self:check(lost.killerName == self.own:get(NameComponent):getTrueName() and lost.killerName ~= "You",
        "a loss records who it was, not \"You\" (%s)", tostring(lost.killerName))
    self:check(self:batteries() == self.armed, "switched back: each armed ship has one battery (%d, %d)",
        self:batteries(), self.armed)
    self:check(self:saveGame(SLOT, { name = "FlyOwnShipTest" }), "the game starts saving again")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self.lastLoad = nil
    self:checkSaved("a later save")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 2 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the second save loaded (%s)", tostring(self.loadError))
    local flown, hauler = PlayerManager:getShip(), fleetShip("Hauler")
    if not self:check(flown ~= nil and hauler ~= nil, "loaded again: both ships are back") then return self:finish() end
    self:checkFlown("loaded again", flown, 120, OWN_ORE)
    self:checkLeft("loaded again", hauler, yardStation(), 600, HAULER_ORE)
    self:check(hauler:get(NameComponent):getName() == NAMED, "loaded again: the ship left has its name (%s)",
        hauler:get(NameComponent):getName())
    self:checkFollows("loaded again", flown, hauler)
    self.own, self.hauler = flown, hauler
    return true
end

-- A hauler of a faction of its own, spawned beside the player: the ship to take over. The yard's guns turn
-- on a ship taken from its owner's faction, and the start system may have no other.
steps[#steps + 1] = function(self)
    local _, leader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Kingdom, seed = 4242 })
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local aside = ScaleConfig:toGameUnits(150, "starSystem")
    self.prize = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = leader,
        position = Position(p.x + aside, p.y, p.z) })
    self.prizeName = self.prize:get(NameComponent):getName()
    self.builtBy = FactionManager:factionOf(self.prize):get(Factions.Faction):getType()
    return true
end

-- Its captain aboard, it is beaten, gives up and is taken over, and told to dock at the yard.
steps[#steps + 1] = function(self)
    if not agentOf(self.prize) then return end
    local health = self.prize:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth() * 0.25)
    local surrender = SurrenderSystem:giveUp(self.prize, self.playerShip)
    if not self:check(surrender ~= nil and surrender.what == "ship", "a beaten hauler gives up its ship") then
        return self:finish()
    end
    if not self:check(SurrenderSystem:capture(self.prize, self.playerShip), "the player takes it over") then
        return self:finish()
    end
    self:check(PlayerFleet:owns(self.prize), "it is in the player's fleet")
    PlayerFleet:command({ self.prize }, "dock", yardStation())
    EventBus:setTimeScale(4)
    return true
end

steps[#steps + 1] = function(self)
    local yard = yardStation()
    if not PlayerDockingSystem:isDocked() then
        if not DockingSystem:phaseOf(self.playerShip) then
            if PlayerDockingSystem.inReach == yard then PlayerDockingSystem:dock() else self:beside(yard) end
        end
        return
    end
    if not Registry:hasEntity(self.prize) then
        self:check(false, "the captured hauler lives to dock")
        return self:finish()
    end
    if not DockingSystem:isDocked(self.prize) then return end
    EventBus:setTimeScale(1)
    self:check(PlayerShipSwap:blocker(self.prize) == nil, "the captured hauler, docked here, can be flown")
    DockedScreen.show("Fleets")
    Fleets.state().selected = self.prize.id
    self.wait = SHOT_FRAMES
    return true
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if SHOTS then self.shot = SHOTS .. "/own-ships-captured.png" end
    self.wait = 3
    return true
end

---The player flies the captured hauler, built as its faction builds; their first ship is left docked.
---@param when string
function FlyOwnShipTest:checkPrize(when)
    local flown = PlayerManager:getShip()
    self:checkLabel(when)
    self:check(flown ~= nil and flown:get(NameComponent):getOwnName() == self.prizeName,
        "%s: the captured one is flown", when)
    self:check(#PeopleManager:membersOf(flown) == 0 and not agentOf(flown) and not PlayerFleet:owns(flown),
        "%s: with no crew, order or place in the fleet", when)
    self:check(flown:get(Constructs.Targetable):getTeam() == FactionManager.PLAYER_TEAM,
        "%s: it is on the player's team", when)
    local entry = PlayerShipSwap.flown
    self:check(entry ~= nil and entry.entity == flown and entry.builtBy == self.builtBy,
        "%s: it keeps the look it was built with (%s, %s)", when, tostring(entry and entry.builtBy),
        tostring(self.builtBy))
    self:checkLeft(when, self.own, yardStation(), 120, OWN_ORE)
end

steps[#steps + 1] = function(self)
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if not self:check(PlayerShipSwap:fly(self.prize), "the player takes the captured hauler") then
        return self:finish()
    end
    self:checkPrize("captured, flown")
    self:check(self:saveGame(SLOT, { name = "FlyOwnShipTest" }), "the game starts saving the captured ship")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self.lastLoad = nil
    self:checkSaved("a later save")
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or #PlayerFleet:ownShips() < 2 then return end
    self:check(self.lastLoad ~= nil and not self.loadError, "the third save loaded (%s)", tostring(self.loadError))
    self.own = nil
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        if ship:get(Economy.Inventory):getCapacity() == 120 and oreIn(ship) == OWN_ORE then self.own = ship end
    end
    if not self:check(self.own ~= nil, "loaded: the ship left is back") then return self:finish() end
    self:checkPrize("captured, loaded")
    -- The ship flown is gone and another stands in its place.
    self:replacePlayerShip(Enums.ShipType.Fighter, 1, 7)
    self:checkLabel("a new hull")
    self:finish()
    return true
end

function FlyOwnShipTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    -- A loading screen draws thousands of frames a second: they don't count against a step.
    if self.loadJob and not self.loadJob.done then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < 60 then return end
    self.step = self.step or 1
    local step = steps[self.step]
    if not step then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    if step(self) then
        self.step, self.stepStart = self.step + 1, nil
    elseif not self.done and MarketplaceSystem:now() - self.stepStart > STEP_S then
        self:check(false, "step %d in time", self.step)
        self:finish()
    end
end

return FlyOwnShipTest
