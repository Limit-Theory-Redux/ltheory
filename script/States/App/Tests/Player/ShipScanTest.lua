-- The player's scan of ships and wrecks (`PlayerScan`, `ScanReads`, doc/script/sensors.md), in a normal game
-- out in space, the scan key held through the game's own input:
-- - a hauler too far to be seen for who it is: the scan is offered, and reads its name, faction and hull,
--   but no cargo;
-- - from close by: the scan falls back when the ship turns away half way, and when something comes in
--   between, and reads the hauler's real cargo once it holds;
-- - its cargo stays known as it was at the last read once it is far off again;
-- - with nothing to scan, the key is the ore view's;
-- - a wreck the player selected: its cargo and its log;
-- - a wreck that broke up, one of its pieces drifting in the way: it is read all the same;
-- - after a save and a load, all of it is still known, and the target panel shows it without a scan.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_SCAN_SHOTS set to a folder, saves
-- screenshots there.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/ShipScanTest
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local ShipActions = require('Input.ActionBindings.ShipActions')
local NameComponent = require('Modules.Core.Components.NameComponent')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local IntelStore = require('Modules.Intel.Managers.IntelStore')
local PhysicsComponents = require('Modules.Physics.Components')
local FlightObjects = require('Modules.Player.Managers.FlightObjects')
local FlightPointer = require('Modules.Player.Managers.FlightPointer')
local PlayerActions = require('Modules.Player.Managers.PlayerActions')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local PlayerScan = require('Modules.Player.Managers.PlayerScan')
local PlayerScanView = require('Modules.Player.Managers.PlayerScanView')
local RenderComponents = require('Modules.Rendering.Components')
local Salvage = require('Modules.Salvage.Components')
local DebrisFieldSystem = require('Modules.Salvage.Systems.DebrisFieldSystem')
local WreckLogs = require('Modules.Salvage.Managers.WreckLogs')
local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
local SensorComponents = require('Modules.Sensors.Components')
local ScanReads = require('Modules.Sensors.Managers.ScanReads')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local HudFeeds = require('Modules.UI.HudFeeds')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local RaycastHelper = require('Shared.Helpers.RaycastHelper')
local WorldEvents = require('Shared.Helpers.WorldEvents')
local Items = require('Shared.Registries.Items')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class ShipScanTest: LimitTheoryRedux
local ShipScanTest = Subclass("ShipScanTest", Game)

local SHOTS = os.getenv('LTHEORY_SCAN_SHOTS')
local SLOT = "ship-scan-test"
local HAULER, WRECK = "Scan Test Hauler", "Wreck of Scan Test Prospector"
-- Metres ahead: past where the hauler is known by sight, and within reach of a full scan.
local FAR_M, CLOSE_M = 3000, 260
-- Where the broken wreck lies: as far ahead, and so far to the side.
local ASIDE_M = 120
-- The longest a step may take, seconds of play (a load's by the engine's clock).
local STEP_S, LOAD_S = 20, 240

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
ShipScanTest.autostartScenario = scenario
ShipScanTest.autostartSeed = 7

function ShipScanTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ShipScanTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ShipScanTest: FAILED: " .. what, ...)
    end
end

function ShipScanTest:finish()
    self.step = "done"
    os.remove(GameSave.path(SLOT))
    Log.Info("ShipScanTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function bodyOf(entity)
    local rb = entity and Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody() or nil
end

---The place `ahead` metres along the way the player's ship faced at the start, and `aside` metres to its right.
function ShipScanTest:off(ahead, aside)
    local p, f, r = self.at, self.heading:getForward(), self.heading:getRight()
    local a, s = ScaleConfig:toGameUnits(ahead, "starSystem"), ScaleConfig:toGameUnits(aside or 0, "starSystem")
    return Position(p.x + f.x * a + r.x * s, p.y + f.y * a + r.y * s, p.z + f.z * a + r.z * s)
end

---Has a thing stay at a place (its body, each step).
function ShipScanTest:put(entity, at, rot)
    self.held[entity.id] = { entity = entity, at = at, rot = rot }
end

function ShipScanTest:onPreSim(data)
    Game.onPreSim(self, data)
    for _, held in pairs(self.held or {}) do
        local body = bodyOf(held.entity)
        if body then
            body:setPos(held.at)
            if held.rot then body:setRot(held.rot) end
            body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        end
    end
end

---What a ship really carries: item id -> units.
local function cargoOf(ship)
    local inventory, cargo = ship:get(Economy.Inventory), {}
    for itemId in pairs(inventory:getInventory()) do
        local units = InventoryManager:count(inventory, itemId)
        if units > 0 then cargo[itemId] = units end
    end
    return cargo
end

---Whether a read's cargo is `cargo`, item by item.
local function sameCargo(read, cargo)
    local kinds, listed = 0, read and read.cargo and #read.cargo or -1
    for itemId, units in pairs(cargo) do
        kinds = kinds + 1
        local found = false
        for _, entry in ipairs(read and read.cargo or {}) do
            found = found or entry.item == itemId and entry.units == units
        end
        if not found then return false end
    end
    return kinds == listed
end

function ShipScanTest:progress()
    local state = self.playerShip:get(SensorComponents.Sensor):getState()
    return state.target and state.progress[state.target] or 0
end

function ShipScanTest:shot(name)
    if SHOTS then self.pendingShot = SHOTS .. "/" .. name .. ".png" end
end

local steps = {}

function steps.start(self)
    local faction
    for _, entry in ipairs(SpawnerSystem.factions) do
        local fits = #entry.stations > 0 and not FactionManager:isMarauders(entry.entity)
        if fits then faction = faction or entry end
    end
    self:check(faction ~= nil, "a faction with a station is here")
    if not faction then return self:finish() end
    local here = EntityPosition.Get(self.playerShip)
    self.at = Position(here.x, here.y + ScaleConfig:toGameUnits(3e6, "starSystem"), here.z)
    self.heading = bodyOf(self.playerShip):getRot()
    self:put(self.playerShip, self.at, self.heading)

    self.faction = faction
    -- With no work of its own, which would have it fly off
    local hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = faction.leader, economy = false, name = HAULER,
        position = self:off(FAR_M) })
    if not hauler:get(Economy.Inventory) then hauler:add(Economy.Inventory()) end
    local hold = hauler:get(Economy.Inventory)
    InventoryManager:add(hold, Items.RawMaterials.IronOre.id, 12)
    InventoryManager:add(hold, Items.Waste.Scrap.id, 5)
    self.hauler = hauler
    self:put(hauler, self:off(FAR_M), self.heading)
    WorldEvents.checking = true
    WorldEvents:subscribe("Scanned", function(e) self.scanned = e end)
    self:go("far")
end

function steps.far(self)
    if not PlayerAim:getPicked() then PlayerAim:pick(self.hauler) end
    if not self.keyDown then
        -- Its signature, then a reading of it, each within a second or so
        local action = self:elapsed() > 3 and PlayerScan:action(self.playerShip)
        if not action then return end
        local line = PlayerActions:current(self.playerShip)
        self:check(line ~= nil and line.id == "scanShip" and line.verb == "scan" and line.hold
            and PlayerScan:hasTarget(self.playerShip), "a ship in reach: the action line offers the scan")
        self:check(ScanReads.known(self.hauler) == nil, "nothing is known of it before")
        self.keyDown = true
    elseif self:progress() > 0.5 and not self.shotFar then
        self.shotFar = true
        local line = PlayerActions:current(self.playerShip)
        self:check(line ~= nil and line.text == "Scanning" and (line.progress or 0) > 0.5,
            "and says how far it has come")
        self:check(not PlayerScanView.on, "the key is the scan's, not the ore's")
        self:shot("1-scanning")
    end
    local known = ScanReads.known(self.hauler)
    if not known then return end
    self:check(known.level == ScanReads.Who and known.cargo == nil, "from afar a scan reads who it is, no cargo")
    self:check(known.who.name == HAULER and known.who.kind == "ship" and known.who.hull == Enums.ShipHulls.Solo
        and known.who.faction == FactionManager:factionOf(self.hauler), "its name, hull and faction")
    self:check(self.scanned ~= nil and self.scanned.entity == self.hauler and self.scanned.level == ScanReads.Who,
        "the world hears of the read")
    self:go("farRead")
end

function steps.farRead(self)
    if self:elapsed() < 1.2 then return end
    if not self.shotFarRead then
        self.shotFarRead = true
        self:shot("2-far-read")
        return
    end
    self:check(ScanReads.known(self.hauler).level == ScanReads.Who, "held on from afar, it reads no more")
    self:put(self.hauler, self:off(CLOSE_M), self.heading)
    self:go("half")
end

function steps.half(self)
    if self:progress() < 0.5 then return end
    self.halfWay = self:progress()
    -- Away: the target is off to the side
    self:put(self.playerShip, self.at, Quat.FromLook(self.heading:getRight(), self.heading:getUp()))
    self:go("away")
end

function steps.away(self)
    if self:elapsed() < 0.7 then return end
    local progress = self:progress()
    self:check(progress < self.halfWay - 0.1 and progress > 0,
        "turned away half way, the scan falls back (%.2f to %.2f)", self.halfWay, progress)
    self:check(ScanReads.known(self.hauler).level == ScanReads.Who, "and has read nothing more")
    self:put(self.playerShip, self.at, self.heading)
    self.blocker = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = self.faction.leader, economy = false,
        position = self:off(CLOSE_M / 2) })
    self:put(self.blocker, self:off(CLOSE_M / 2), self.heading)
    self:go("blocked")
end

function steps.blocked(self)
    if self:elapsed() < 2.5 then return end
    self:check(self:progress() == 0, "with a ship in between it falls back to nothing (%.2f)", self:progress())
    self:put(self.blocker, self:off(CLOSE_M / 2, 2000), self.heading)
    self:go("close")
end

function steps.close(self)
    local known = ScanReads.known(self.hauler)
    if known.level < ScanReads.Full then return end
    self:check(sameCargo(known, cargoOf(self.hauler)) and #known.cargo >= 2, "from close by it reads the real cargo")
    self:check(known.log == nil, "and no log: it is no wreck")
    self:go("closeRead")
end

function steps.closeRead(self)
    if self:elapsed() < 1.2 then return end
    if not self.shotClose then
        self.shotClose = true
        self:shot("3-close-read")
        return
    end
    local lines = HudFeeds.sensor.target.contents
    self:check(lines ~= nil and #lines == #ScanReads.known(self.hauler).cargo and lines[1]:find("^CARGO: ") ~= nil,
        "the target panel lists it (%s)", table.concat(lines or {}, ", "))
    self.keyDown = false
    self:put(self.hauler, self:off(FAR_M), self.heading)
    self:go("left")
end

function steps.left(self)
    if self:elapsed() < 2.5 then return end
    if not self.haulerCargo then
        self.haulerCargo = cargoOf(self.hauler)
        InventoryManager:remove(self.hauler:get(Economy.Inventory), Items.RawMaterials.IronOre.id, 4)
        self.stepAt = self.clock
        return
    end
    self:check(sameCargo(ScanReads.known(self.hauler), self.haulerCargo), "far off, its cargo is known as it was")
    PlayerAim:clearTarget()
    self:put(self.hauler, self:off(FAR_M, 1500), self.heading)
    self:go("ore")
end

function steps.ore(self)
    -- Pressed at 0.5 s and again at 1.5 s, half a second each
    local t = self:elapsed()
    self.keyDown = t > 0.5 and t < 1 or t > 1.5 and t < 2
    if t > 1 and t < 1.5 and not self.oreShown then
        self.oreShown = true
        self:check(PlayerScanView.on, "with nothing to scan, the key turns the ore view on")
    end
    if t < 2.5 then return end
    self:check(not PlayerScanView.on, "and off again")
    local at, cargo = self:off(CLOSE_M), { [Items.RawMaterials.IronOre.id] = 7 }
    self.wreck = WreckSystem:wreck({ kind = "Hauler", seed = 11, name = "Scan Test Prospector", position = at,
        velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(), cargo = cargo, record = {
            name = "Scan Test Prospector", kind = "Hauler", cargo = cargo, jobKind = "trade",
            faction = self.faction.entity, jobItem = Items.RawMaterials.IronOre.id, jobTo = self.faction.stations[1],
            killerName = "Black Kite", lostAt = MarketplaceSystem:now() - 7200,
        } })
    self:go("wreck")
end

function steps.wreck(self)
    if not FlightPointer.selected then FlightPointer:select(FlightObjects.ofEntity(self.wreck, "wreck")) end
    if self:elapsed() > 1.5 then self.keyDown = true end
    local known = ScanReads.known(self.wreck)
    if not known or known.level < ScanReads.Full then return end
    self:check(known.who.kind == "wreck" and known.who.name == WRECK, "a wreck selected and scanned: its name")
    self:check(sameCargo(known, self.wreck:get(Salvage.Wreck):getCargo()), "its cargo")
    self:check(known.log == self.wreck:get(Salvage.WreckLog), "and its log")
    self:check(IntelStore:find(WreckLogs.keyOf(known.log)) ~= nil, "which is the player's intel now")
    self:go("wreckRead")
end

function steps.wreckRead(self)
    if self:elapsed() < 1.2 then return end
    if not self.shotWreck then
        self.shotWreck = true
        self:shot("4-wreck-read")
        return
    end
    local text = table.concat(HudFeeds.sensor.target.contents or {}, " | ")
    self:check(text:find("LOG: Lost 2 h ago", 1, true) ~= nil and text:find("Hit by Black Kite", 1, true) ~= nil,
        "the target panel tells its log (%s)", text)
    self.keyDown = false
    local render = self.blocker:get(RenderComponents.Render):getMeshes()[1]
    local at = self:off(CLOSE_M, ASIDE_M)
    self.field = DebrisFieldSystem:breakUp(bodyOf(self.blocker), render.mesh, render.material, 3)
    self.broken = WreckSystem:wreck({ kind = "Hauler", seed = 12, name = "Scan Test Broken", position = at,
        velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(), cargo = {}, field = self.field })
    self:go("broken")
end

function steps.broken(self)
    local data = self.field:get(Salvage.DebrisField)
    if not self.piece then
        if self:elapsed() < 0.5 then return end
        self:check(#data.chunks > 1, "the broken wreck's pieces are there (%d)", #data.chunks)
        if #data.chunks < 2 then return self:finish() end
        DebrisFieldSystem:loosen(data, 2, self.world, bodyOf(self.blocker):getMass(), Config.game.wreckDebris)
        self.piece = data.chunks[2]
        self:put(self.piece, self:off(CLOSE_M / 2, ASIDE_M / 2), self.heading)
        FlightPointer:select(FlightObjects.ofEntity(self.broken, "wreck"))
        return
    end
    if self:elapsed() > 2 then self.keyDown = true end
    if not self.wayChecked and self:elapsed() > 2.5 then
        self.wayChecked = true
        local hit = RaycastHelper:castSegment(self.world, self.at, self:off(CLOSE_M * 0.8, ASIDE_M * 0.8),
            { ignoreBody = bodyOf(self.playerShip) })
        self:check(hit ~= nil and hit.body == bodyOf(self.piece), "one of its pieces lies in the way")
    end
    local known = ScanReads.known(self.broken)
    if not self.wayChecked or not known or known.level < ScanReads.Full then return end
    self:check(known.who.name == "Wreck of Scan Test Broken", "a broken-up wreck is read past its own pieces")
    self.keyDown, self.held[self.piece.id] = false, nil
    self:check(self:saveGame(SLOT, { name = "ShipScanTest" }), "the game starts saving")
    self:go("saving")
end

function steps.saving(self)
    if self.saveJob then return end
    self.held = {}
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    self:go("loading")
end

function steps.loading(self)
    if self.loadJob then return end
    self:check(not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    self.hauler, self.wreck = nil, nil
    for entity, name in Registry:view(NameComponent) do
        if name:getName() == HAULER then self.hauler = entity end
        if entity:get(Salvage.Wreck) and name:getName() == WRECK then self.wreck = entity end
    end
    self:check(self.hauler ~= nil and self.wreck ~= nil, "the hauler and the wreck are there again")
    if not (self.hauler and self.wreck) then return self:finish() end
    local hauler, wreck = ScanReads.known(self.hauler), ScanReads.known(self.wreck)
    self:check(hauler ~= nil and hauler.level == ScanReads.Full and sameCargo(hauler, self.haulerCargo),
        "the hauler's cargo is known as it was read")
    self:check(wreck ~= nil and wreck.level == ScanReads.Full and wreck.log ~= nil
        and wreck.log.killerName == "Black Kite", "and the wreck's log")
    PlayerAim:pick(self.hauler)
    self:go("known")
end

function steps.known(self)
    if self:elapsed() < 3 then return end
    local target = HudFeeds.sensor and HudFeeds.sensor.target
    self:check(target ~= nil and target.read == ScanReads.Full and target.contents ~= nil and target.brief ~= nil,
        "the target panel shows what is known without a scan")
    self:finish()
end

function ShipScanTest:go(step)
    self.step, self.stepAt, self.stepFrom = step, self.clock, Engine:getTime()
end

function ShipScanTest:elapsed() return self.clock - self.stepAt end

function ShipScanTest:onInit()
    self.held = {}
    -- The scan key, as the test holds it.
    ShipActions.ScanView.isDown = function() return self.keyDown == true end
    Game.onInit(self)
end

function ShipScanTest:onInput(data)
    Game.onInput(self, data)
    if self.step == "done" then return end
    local loads = self.step == "saving" or self.step == "loading"
    if not loads and (self.historyTimelapse or (self.loadJob and not self.loadJob.done) or not self.playerShip) then
        return
    end
    self.clock = (self.clock or 0) + data:deltaTime()
    if not self.step then self:go("start") end
    local late = loads and Engine:getTime() - self.stepFrom > LOAD_S or not loads and self:elapsed() > STEP_S
    if late then
        local action = self.playerShip and PlayerActions:current(self.playerShip)
        self:check(false, "the step '%s' ends in time (%s)", self.step, action and action.text or "no action")
        return self:finish()
    end
    steps[self.step](self)
end

function ShipScanTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        self.pendingShot = nil
    end
end

return ShipScanTest
