-- Travels between star systems in a running game (`LimitTheoryRedux:switchSystem`) and checks the
-- game survives it whole: starts the Galaxy scenario with its economy, runs it a while, jumps to a
-- linked system, runs there, and jumps back. After each jump: it ended well, the player is in the
-- system asked for, in the same ship, at rest at the system's edge on the side it came from; the old
-- system left nothing behind (`sweepSystem`: not its signals, a fire, a blast or its wreckage, a wreck, a drone in
-- flight, and the player's missions are kept); no
-- frame of the jump took too long; the player knows the system they came to, and its signals are
-- placed. Back in the first system, the entities, the event subscriptions and the Lua heap are about where
-- they were on the first visit. The cameras run in the lane, where the scene is held.
-- A ship the player bought there before the first jump waits there while they are away
-- (`FarAssets`) and is back on their return, where it was, with its cargo and crew;
-- given books that earn, it pays the player while away, as time passes there and not only at the
-- jump home (`FarAssetsSystem`, which the game runs), and its books show it when they are back. A
-- second ship bought with it is lost while the player is away: it is gone on their return. Goods in
-- the player's warehouse at a home station (`PlayerWarehouse`) are kept while they are away, their fee
-- going on, and are at that station again on the return.
--
--   LTHEORY_SWITCH_FRAMES   frames to run in each system before jumping on (default 120)
--   LTHEORY_SWITCH_SHOTS    a folder: screenshots of the first jump's overlay (2.5 s and 6 s into it)
--   LTHEORY_SWITCH_CAMERA   the camera mode the jumps are flown in (an Enums.CameraMode number)
--   LTHEORY_SWITCH_RECALL   1: away, recall the ship bought at home (`FarAssets:recall`) and check it
--                           arrives at the gate from home, with its cargo; then end
--   LTHEORY_SWITCH_ONE      1: quit after the first jump's arrival
--                           and of the arrival
local Scenarios = require('Config.Scenarios')
local Registry  = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local GateManager = require('Modules.Travel.Managers.GateManager')
local Discovery = require('Modules.Discovery')
local Level = require('Shared.Definitions.DiscoveryDefs').Level
local Economy = require('Modules.Economy.Components')
local Player = require('Modules.Player.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local Items = require('Shared.Registries.Items')
local Game      = require('States.App.LTheoryRedux')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local PlayerShipyard = require('Modules.Player.Managers.PlayerShipyard')
local FarAssets = require('Modules.Player.Managers.FarAssets')
local PlayerWarehouse = require('Modules.Player.Managers.PlayerWarehouse')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local NameComponent = require('Modules.Core.Components.NameComponent')
local PlayerFinances = require('Modules.Player.Systems.PlayerFinancesSystem')
local SimClock = require('Shared.Helpers.SimClock')
local FireSystem = require('Modules.Salvage.Systems.FireSystem')
local CameraSystem = require('Modules.Cameras.Systems.CameraSystem')
local DebrisSystem = require('Modules.Constructs.Systems.DebrisSystem')
local ExplosionEffectEntity = require('Modules.Constructs.Entities.ExplosionEffectEntity')
local Materials = require('Shared.Registries.Materials')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
local Drones = require('Modules.Drones')

---@class SystemSwitchTest: LimitTheoryRedux
local SystemSwitchTest = Subclass("SystemSwitchTest", Game)

local FRAMES = tonumber(os.getenv('LTHEORY_SWITCH_FRAMES')) or 120
-- Frames the wreck may take beyond those.
local WRECK_FRAMES = 900
local SHOTS = os.getenv('LTHEORY_SWITCH_SHOTS')
-- Quit after the first jump's overlay shots (for working on the lane's look).
local LANE_ONLY = os.getenv('LTHEORY_SWITCH_LANE_ONLY') == '1'
-- Seconds into the first jump its overlay is shot.
local SHOT_TIMES = { 2.5, 6 }
-- The longest a frame of a jump may take, in milliseconds (as a new game's, `NewGameTest`).
local LONGEST_FRAME_MS = 500
-- How far the entities and the Lua heap may be off their first visit's, back in the first system.
local RETURN_TOLERANCE = 0.25
-- The event subscriptions a trip may add: systems the other system needs for the first time.
local SUBSCRIPTIONS_GROW = 12

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
-- Discovery on: the jump leaves the old system's signals and finds the new one's.
scenario.knowledge = "home"
SystemSwitchTest.autostartScenario = scenario
SystemSwitchTest.autostartSeed = 7

--- The shots through the lane's portal (`LaneScene:startApproach`): as it opens, and as the approach brings the
--- far end up and past: sets `shot` when one is due.
function SystemSwitchTest:portalShot()
    local lane, job = self.lane, self.jumpJob
    if not lane or not lane.portalAt then return end
    self.portalShots = self.portalShots or {}
    local due
    if not self.portalShots[1] and lane.time - lane.portalAt >= 0.6 then due = 1
    elseif not self.portalShots[2] and lane.approachAt and lane:approach() >= 0.45 then due = 2
    elseif not self.portalShots[3] and lane:approach() >= 0.7 then due = 3
    end
    if not due then return end
    self.portalShots[due] = true
    self.shot = format("%s/portal-%d.png", SHOTS, due)
end

function SystemSwitchTest:onInit()
    Game.onInit(self)
    -- Screenshots are saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then self.captureMode = true end
end

function SystemSwitchTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    -- The test's own capture (reading the frame back, writing it out) is not the jump's frame.
    self.lastFrame = Engine:getTime()
    -- Where the view is, for a shot that looks wrong: the eye's distance from the ship and the view's width.
    local CameraManager = require('Modules.Cameras.Managers.CameraManager')
    local eye, apart = CameraManager:getEye(), -1
    if eye and self.playerShip then
        local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        apart = math.sqrt((p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2)
    end
    Log.Info("SystemSwitchTest: saved %s (eye %.4f from the ship, fov %.1f, %s)", path, apart, CameraManager:getFov(),
        tostring(CameraManager:getActiveCameraName()))
end

function SystemSwitchTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SystemSwitchTest: FAILED: " .. what, ...)
    end
end

function SystemSwitchTest:finish()
    Log.Info("SystemSwitchTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function entityCount()
    local n = 0
    for _ in pairs(Registry.entities) do n = n + 1 end
    return n
end

-- The handlers the event bus calls: a component of a system that is left has none any more.
local function subscriptionCount()
    local n = 0
    for _ in pairs(EventTunnels) do n = n + 1 end
    return n
end

local function heapKb()
    collectgarbage("collect")
    collectgarbage("collect")
    return collectgarbage("count")
end

---A blast that goes on and wreckage that drifts, far from the ship: they go with the system.
function SystemSwitchTest:leaveBlast()
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local at = Position(p.x, p.y + 500, p.z)
    ExplosionEffectEntity(1, { position = at, size = 1, duration = 100, loop = true })
    DebrisSystem:spray(at, Vec3f(0, 1, 0), Vec3f(0, 0, 0), 1, 3, Materials.Metal:instance())
end

---A wreck left in sight in a task, as the game leaves them: its hull is made over some frames, and once.
function SystemSwitchTest:leaveWreck()
    local p = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    FrameScheduler:spawn("test wreck", function()
        local like = SpawnerSystem.agents[1]
        self.wreck = WreckSystem:wreck({ kind = "Fighter", seed = 60493, generation = like and like.generation,
            name = "Switch Test", position = Position(p.x, p.y + 1.5, p.z) })
    end)
end

---A drone out of the player's ship as the jump starts: it is taken aboard when the system goes.
function SystemSwitchTest:launchDrone()
    self.bay = Drones.Components.DroneBay({ kind = "Strike", capacity = 1 })
    self.playerShip:add(self.bay)
    if Drones.DroneSystem:launch(self.playerShip, self.bay) then self.bay.aboard = 0 end
    self:check(#self.bay.out == 1, "a drone flies as the jump starts (%d)", #self.bay.out)
end

function SystemSwitchTest:checkDrone()
    if not self.bay then return end
    self:check(#self.bay.out == 0 and self.bay.aboard == 1, "the drone is back aboard (%d aboard, %d out)",
        self.bay.aboard, #self.bay.out)
    self.playerShip:remove(Drones.Components.DroneBay)
    self.bay = nil
end

---What a system looks like when the player is settled in it.
function SystemSwitchTest:measure()
    return { system = self.galaxySystem, entities = entityCount(), heap = heapKb(),
        subscriptions = subscriptionCount(),
        stations = #SpawnerSystem:getStations() }
end

---Cargo taken on in the system (a stack younger than it): the ship carries it through the jump.
function SystemSwitchTest:loadCargo()
    local inventory = self.playerShip:get(Economy.Inventory)
    if not inventory then return end
    for id = 1, Items:getItemCount() do
        local def = Items:getDefinition(id)
        if def and def.group ~= "Virtual" and InventoryManager:getRoomFor(inventory, id) >= 3 then
            local before = InventoryManager:count(inventory, id)
            if InventoryManager:add(inventory, id, 3) then
                self.cargo = { id = id, count = before + 3 }
                return
            end
        end
    end
end

---The cargo loaded before the jump is still aboard and counts.
function SystemSwitchTest:checkCargo()
    if not self.cargo then return end
    local inventory = self.playerShip:get(Economy.Inventory)
    local ok, count = pcall(InventoryManager.count, InventoryManager, inventory, self.cargo.id)
    self:check(ok and count == self.cargo.count, "the cargo taken on before the jump is aboard (%s of %d)", tostring(count), self.cargo.count)
    local listed, cargo = pcall(PlayerManager.cargo, PlayerManager)
    self:check(listed and cargo[self.cargo.id] == self.cargo.count, "and the player's cargo lists it (%s)", tostring(listed and cargo[self.cargo.id] or cargo))
end

---Buys the player a hauler at a station of the home system that sells ships, with cargo aboard:
---what the player owns there, for the jumps to keep (`FarAssets`).
function SystemSwitchTest:buyFleetShip()
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1e6)
    local hull = Items.Constructs["ShipHull,Solo"].id
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local yard = station.entity
        if Registry:hasEntity(yard) and #PlayerShipyard:offers(yard) > 0 then
            InventoryManager:add(yard:get(Economy.Inventory), hull, 1)
            local ship = PlayerFleet:buy(yard, "Hauler")
            if ship then
                local inventory = ship:get(Economy.Inventory)
                local item
                for id = 1, Items:getItemCount() do
                    local def = Items:getDefinition(id)
                    if not item and def and def.group ~= "Virtual" and InventoryManager:getRoomFor(inventory, id) >= 5
                        and InventoryManager:add(inventory, id, 5) then
                        item = id
                    end
                end
                local at = yard:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
                self.fleet = { name = ship:get(NameComponent):getName(), item = item, count = item and InventoryManager:count(inventory, item),
                    crew = #PeopleManager:membersOf(ship), yard = Position(at.x, at.y, at.z) }
                Log.Info("SystemSwitchTest: bought %s at %s (%d crew)", self.fleet.name, station.kind, self.fleet.crew)
                InventoryManager:add(yard:get(Economy.Inventory), hull, 1)
                local doomed = PlayerFleet:buy(yard, "Hauler")
                self:check(doomed ~= nil, "a second ship is bought")
                self.fleet.doomed = doomed and doomed:get(NameComponent):getName()
                return
            end
        end
    end
    self:check(false, "a ship can be bought in the home system")
end

---Puts goods into a warehouse at a home station, some of them out on a sell order there.
function SystemSwitchTest:stockWarehouse()
    local station
    for _, s in ipairs(SpawnerSystem:getStations()) do
        local alive = Registry:alive(s.entity)
        if not station and alive and alive:get(Economy.Marketplace) then station = alive end
    end
    if not station then return self:check(false, "a home station has a market") end
    local item = Items.RefinedMaterials.Iron.id
    local warehouse = PlayerWarehouse:open(PlayerManager:getPlayer(), station)
    InventoryManager:add(warehouse:get(Economy.Inventory), item, 1000)
    self:check(MarketplaceSystem:postAsk(station, warehouse, item, 200, 1e6) ~= nil, "the warehouse posts a sell order")
    self.stored = { item = item, count = 1000, name = station:get(NameComponent):getName() }
end

---The goods in the home station's warehouse: kept while the player is away, at the station on their return.
function SystemSwitchTest:checkWarehouse()
    local w, warehouse = self.stored, PlayerWarehouse:all()[1]
    if not w then return end
    self:check(warehouse ~= nil and PlayerWarehouse:goodsOf(warehouse)[w.item] == w.count,
        "the warehouse keeps its goods, those on orders with them")
    if not warehouse then return end
    local cmp, owed = warehouse:get(Player.Warehouse), PlayerWarehouse:owedAt(warehouse, MarketplaceSystem:now())
    local spent = owed - (PlayerFinances.book[PlayerWarehouse.category] or 0)
    if self.target ~= self.home then
        self:check(cmp.station == nil and cmp.system == self.home and cmp.key ~= nil,
            "away, it notes its station's key (%s)", tostring(cmp.key))
        w.spent = spent
        return
    end
    local station = Registry:alive(cmp.station)
    local name = station and station:get(NameComponent):getName() or "none"
    self:check(name == w.name, "back home, it is at its station again (%s)", name)
    self:check(w.spent ~= nil and spent > w.spent, "and its fee went on while the player was away (%.2f, then %.2f)",
        w.spent or 0, spent)
end

---Gives the bought ship books of a ship that has earned a while (`FarAssets:rateOf`), so it earns away.
function SystemSwitchTest:fleetBooks()
    local f = self.fleet
    if not f then return end
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.name == f.name then
            local agent = PeopleManager:commandOf(row.ship, Economy.EconomyAgent)
            if agent then
                local now = MarketplaceSystem:now()
                agent.joined, agent.earned, agent.spent = now - 2000, 20000, 0
                f.agentEarned = agent.earned
                f.rate = FarAssets:rateOf(row.ship, now)
                -- Where it is when the player leaves, as its record is written: the game runs on while
                -- the drive spools, and the ship may fly far meanwhile.
                local ship, write = row.ship, FarAssets.write
                FarAssets.write = function(assets, systemId, root, only, at)
                    if root == ship and Registry:hasEntity(ship) then
                        local p = ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
                        f.yard = Position(p.x, p.y, p.z)
                    end
                    return write(assets, systemId, root, only, at)
                end
            end
        end
    end
    self:check(f.rate ~= nil and f.rate > 0, "the bought ship has an earning rate (%s)", tostring(f.rate))
    f.book = PlayerFinances.book[FarAssets.category] or 0
end

---The bought ship: kept in the home system's record while the player is away, back on their return.
function SystemSwitchTest:checkFleet()
    local f = self.fleet
    if not f then return end
    local here
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.name == f.name then here = row.ship end
    end
    if self.target ~= self.home then
        local records = FarAssets.bySystem[self.home] or {}
        local work, doomed
        for _, record in ipairs(records) do
            for _, w in ipairs(record.work or {}) do
                if w.name == f.name then work = w end
                if w.name == f.doomed then doomed = w end
            end
        end
        self:check(here == nil and work ~= nil, "away, the bought ship waits in the home system's records (%d)", #records)
        self:check(work ~= nil and f.rate ~= nil and math.abs(work.rate - f.rate) < 0.02 * f.rate, "earning %.2f credits a second (%.2f)",
            work and work.rate or 0, f.rate or 0)
        self:check(work ~= nil and work.threshold > 0 and work.hazard >= 0, "with a loss threshold (%s)", work and work.threshold or "none")
        -- The second ship's luck runs out: it is lost at the next payment.
        self:check(doomed ~= nil, "the second ship waits there too")
        if doomed then doomed.threshold = 0 end
        -- The record goes through a save file and back: the trip home brings the ship from that.
        local SaveGame = require('Core.Save.SaveGame')
        local path = Config.paths.files .. "test-far-assets" .. SaveGame.EXTENSION
        local ok, err = pcall(SaveGame.save, path, {})
        local save = ok and SaveGame.read(path)
        local data = save and SaveGame.sectionData(save, "player.farAssets")
        self:check(data ~= nil and data.systems ~= nil and #data.systems == 1, "the record is in a save (%s)", tostring(err or (data and "read") or "missing"))
        if data then SaveGame.sections["player.farAssets"].load(data, nil) end
        os.remove(path)
        -- Paid as time passes here: the game runs FarAssetsSystem (not loaded here, to see that it
        -- is), told to settle often for the test.
        local system = package.loaded['Modules.Player.Systems.FarAssetsSystem']
        if system then system.settleS, system.untilSettle = 0.5, 0.5 end
        f.awayBook = PlayerFinances.book[FarAssets.category] or 0
        return
    end
    self:check(here ~= nil and FarAssets.bySystem[self.home] == nil, "back home, the bought ship is in the player's fleet again")
    if f.doomed then
        local gone = true
        for _, row in ipairs(PlayerFleet:ships()) do
            if row.name == f.doomed then gone = false end
        end
        -- Told on the flight HUD while away (seen then, as the alert may have run out by now), or now.
        local told = f.told or self:toldOfLoss(f.doomed)
        self:check(gone and told, "the ship lost away is gone, and the player was told (%s, %s)", tostring(gone), tostring(told))
    end
    if not here then return end
    local inventory = here:get(Economy.Inventory)
    local count = f.item and InventoryManager:count(inventory, f.item)
    self:check(count == f.count, "with its cargo (%s of %s)", tostring(count), tostring(f.count))
    local book = (PlayerFinances.book[FarAssets.category] or 0) - (f.book or 0)
    local agent = PeopleManager:commandOf(here, Economy.EconomyAgent)
    local onBooks = agent and f.agentEarned and agent.earned - f.agentEarned or 0
    Log.Info("SystemSwitchTest: the bought ship made %.0f credits away (%.0f on its books before wages)", book, onBooks)
    -- The second ship, new, earned at the rate of its kind (this one's) until it was lost.
    self:check(book > 0, "the far ships paid the player while away (%.1f)", book)
    self:check(onBooks > 0 and onBooks <= book + 1e-6, "and this one's books show its share (%.1f before wages)", onBooks)
    local crew = #PeopleManager:membersOf(here)
    self:check(crew == f.crew and crew > 0, "and its crew (%d of %d)", crew, f.crew)
    local owner = here:get(Economy.Ownership)
    self:check(owner and owner:getOwner() == PlayerManager:getPlayer().id, "and still the player's")
    local p = here:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    self:check(f.yard ~= nil, "its place was taken as it was kept")
    if not f.yard then return end
    local off = math.sqrt((p.x - f.yard.x) ^ 2 + (p.y - f.yard.y) ^ 2 + (p.z - f.yard.z) ^ 2)
    local near = require('Config.Gen.UniverseScaleConfig'):toGameUnits(50e3, "starSystem")
    self:check(off < near, "where it was when the player left (%.0f off, within %.0f)", off, near)
end

---Whether the player is told of the loss of the ship named `name` in the home system: on the flight
---HUD (`AssetsRenderSystem`, which takes the losses and shows each for `alertS`), or still waiting for it.
---@param name string
---@return boolean
function SystemSwitchTest:toldOfLoss(name)
    for _, loss in ipairs(FarAssets.losses) do
        if loss.name == name and loss.system == self.home then return true end
    end
    for _, alert in ipairs(require('Modules.UI.Systems.AssetsRenderSystem').alerts) do
        if alert.text:find(name:upper(), 1, true) then return true end
    end
    return false
end

---Away (`LTHEORY_SWITCH_RECALL`): orders the home system's ships here, then waits for the bought one
---to come out at the gate from home. Returns true while it runs.
function SystemSwitchTest:recallStep()
    local f = self.fleet
    if not f or self.phase ~= "away" then return false end
    local now = MarketplaceSystem:now()
    if not self.recall then
        -- Short delays, for the test: the order and the jump take seconds.
        FarAssets.linkS, FarAssets.jumpS = 2, 6
        require('Modules.Player.Systems.FarAssetsSystem').settleS = 0.5
        local count, reachAt = FarAssets:recall(self.home)
        -- The second ship may be ordered too: its loss is only found at the next payment.
        self:check(count >= 1 and reachAt ~= nil, "the bought ship is recalled (%d ordered)", count)
        self.recall = { at = now, reachAt = reachAt or now, deadline = now + 60 }
        return true
    end
    local here
    for _, row in ipairs(PlayerFleet:ships()) do
        if row.name == f.name then here = row.ship end
    end
    if not here then
        if now > self.recall.deadline then
            self:check(false, "the recalled ship arrives within a minute")
            self:finish()
        end
        return true
    end
    local took = now - self.recall.at
    Log.Info("SystemSwitchTest: the recalled ship arrived after %.1f s (the order reached it after %.1f s)", took,
        self.recall.reachAt - self.recall.at)
    self:check(took >= FarAssets.linkS + FarAssets.jumpS - 0.01, "it came after the data link's delay and a jump (%.1f s)", took)
    local inventory = here:get(Economy.Inventory)
    local count = f.item and InventoryManager:count(inventory, f.item)
    self:check(count == f.count, "with its cargo (%s of %s)", tostring(count), tostring(f.count))
    self:check(#PeopleManager:membersOf(here) == f.crew, "and its crew")
    local gate = self.gates and self.gates[self.home]
    local p = here:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    if gate then
        local mouth, mouthR = GateManager:mouthOf(gate)
        local off = math.sqrt((p.x - mouth.x) ^ 2 + (p.y - mouth.y) ^ 2 + (p.z - mouth.z) ^ 2)
        self:check(off < mouthR * 4, "out of the gate from home (%.0f from its mouth, %.0f across)", off, mouthR)
    end
    self:check(FarAssets.bySystem[self.home] == nil or #FarAssets:journeys() == 0, "and no longer on its way")
    self:finish()
    return true
end

function SystemSwitchTest:jump(to)
    self.shipId = self.playerShip.id
    self:loadCargo()
    self.longest = 0
    -- The camera the jump is flown in (an `Enums.CameraMode`), when working on how each mode sees it.
    local mode = tonumber(os.getenv('LTHEORY_SWITCH_CAMERA'))
    if mode and self.player then self.player:setMode(mode) end
    if self.jumps == nil then self:fleetBooks() end
    local ok, why = self:switchSystem(to)
    self:check(ok, "the jump to system %d starts (%s)", to, tostring(why))
    if not ok then return self:finish() end
    -- The game forgets its job once it is done (`updateSaveJobs`): the test keeps it.
    self.jumpJob = self.loadJob
    self.jumpStart, self.shotsTaken = Engine:getTime(), 0
    -- The test's own measuring (full collections) is not the jump's frame.
    self.lastFrame = Engine:getTime()
    self.jumps = (self.jumps or 0) + 1
    self.phase, self.target, self.from = "jumping", to, self.galaxySystem
end

---The cameras' system owns its events: a lane, which holds the scene, runs only what it knows by its owner.
function SystemSwitchTest:camerasRunInLane()
    for _, owner in pairs(EventTunnelOwners) do
        if rawequal(owner, CameraSystem) then return owner.runsInLane == true end
    end
    return false
end

---Notes in `toldOfGate` what the HUD tells of a gate from now on.
function SystemSwitchTest:watchGateNotices()
    local InGame = require('UI.HmGui.Views.Gameplay.InGame')
    self.toldOfGate = nil
    if self.watching then return end
    self.watching = true
    local notice = InGame.notice
    InGame.notice = function(view, text)
        if text:find("^Gate to ") then self.toldOfGate = text end
        return notice(view, text)
    end
end

function SystemSwitchTest:checkArrival()
    local job = self.jumpJob
    self:watchGateNotices()
    self:check(self:camerasRunInLane(), "the cameras follow the ship in the lane")
    self:check(job.ok == true, "the jump ended well (%s)", tostring(job.error))
    self:check(self.galaxySystem == self.target, "the player is in system %d (%s)", self.target, tostring(self.galaxySystem))
    self:check(self.playerShip ~= nil and self.playerShip.id == self.shipId and Registry:hasEntity(self.playerShip),
        "the player flies the same ship")
    self:check(self.lastSystemSweep == 0, "the old system left nothing behind (%s)", tostring(self.lastSystemSweep))
    self:checkDrone()
    self:checkCargo()
    self:checkFleet()
    self:checkWarehouse()
    self:check(self.longest < LONGEST_FRAME_MS, "no frame of the jump took %d ms or more (%.0f)", LONGEST_FRAME_MS, self.longest)
    local Knowledge = Discovery.Knowledge
    self:check(Knowledge:levelOf("system", self.target) >= Level.Located, "the player knows system %d", self.target)
    self:check(Knowledge.signalsPlaced, "its signals are placed")
    local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local pos = body:getPos()
    local gate = self.gates and self.gates[self.from]
    local radius
    if gate then
        -- Out of the mouth of the gate back to where it came from, in front of it.
        local mouth, mouthR = GateManager:mouthOf(gate)
        local off = math.sqrt((pos.x - mouth.x) ^ 2 + (pos.y - mouth.y) ^ 2 + (pos.z - mouth.z) ^ 2)
        radius = math.sqrt(mouth.x ^ 2 + mouth.y ^ 2 + mouth.z ^ 2)
        self:check(off < mouthR * 3, "the ship came out of the gate to system %d (%.0f from its mouth, %.0f across)",
            self.from, off, mouthR)
    else
        local edge = self:systemEdgeToward(self.from)
        local off = math.sqrt((pos.x - edge.x) ^ 2 + (pos.y - edge.y) ^ 2 + (pos.z - edge.z) ^ 2)
        radius = math.sqrt(edge.x ^ 2 + edge.y ^ 2 + edge.z ^ 2)
        self:check(off < 1e-3 * math.max(1, radius), "the ship came out at the edge toward system %d (%.0f off)", self.from, off)
    end
    local gates = 0
    for _ in pairs(self.gates or {}) do gates = gates + 1 end
    Log.Info("SystemSwitchTest: %d gates in system %d (%s back to %d)", gates, self.galaxySystem,
        gate and "one" or "none", self.from)
    local v = Vec3f()
    body:getVelocity(v)
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    Log.Info("SystemSwitchTest: in system %d after %.0f ms frames at most; %d stations, %d entities, ship %.0f from the centre, speed %.2f",
        self.galaxySystem, self.longest, #SpawnerSystem:getStations(), entityCount(), radius, speed)
end

function SystemSwitchTest:onInput(data)
    local now = Engine:getTime()
    local frameMs = self.lastFrame and (now - self.lastFrame) * 1000 or 0
    self.lastFrame = now
    Game.onInput(self, data)

    if self.phase == "jumping" then
        self.longest = math.max(self.longest, frameMs)
        if frameMs >= 250 then
            Log.Info("SystemSwitchTest: a frame of %.0f ms after '%s'", frameMs, tostring(self.lastLabel))
        end
        self.lastLabel = self.jumpJob.label
        local into = now - self.jumpStart
        -- A probe of the lane's look: before the last shot, the drive's effects off.
        if LANE_ONLY and os.getenv('LTHEORY_SWITCH_PROBE') == '1' and into >= 5 and not self.probed then
            self.probed = true
            require('Modules.Rendering.Systems.SpeedFeelSystem'):disable()
            local drive = self.playerShip:get(require('Modules.Constructs.Components').TravelDrive)
            if drive then drive:setState("idle") end
            if self.lane then self.lane.update = function() end end
            Log.Info("SystemSwitchTest: probe: the drive's effects off")
        end
        if SHOTS and self.jumps == 1 and SHOT_TIMES[self.shotsTaken + 1] and into >= SHOT_TIMES[self.shotsTaken + 1] then
            self.shotsTaken = self.shotsTaken + 1
            self.shot = format("%s/transit-%d.png", SHOTS, self.shotsTaken)
            -- The lane's buffers in the last shot, when working on its look.
            if LANE_ONLY and not SHOT_TIMES[self.shotsTaken + 1] and os.getenv('LTHEORY_SWITCH_BUFFERS') == '1' then
                require('Modules.Rendering.Systems.RenderCoreSystem').settings.showBuffers = true
            end
        elseif SHOTS and LANE_ONLY and not SHOT_TIMES[self.shotsTaken + 1] and not self.shot then
            return self:quit(Core.ExitCode.Success)
        end
        if SHOTS and self.jumps == 1 and not self.shot then self:portalShot() end
        if self.jumpJob.done then
            self:checkArrival()
            self.phase, self.frames = self.target == self.home and "back" or "away", 0
        end
        return
    end
    if not self.playerShip or self.historyTimelapse or (self.loadJob and not self.loadJob.done) then return end
    self.frames = (self.frames or 0) + 1
    if SHOTS and self.phase == "away" and self.frames == 15 then self.shot = SHOTS .. "/arrival-1.png" end
    if SHOTS and self.phase == "away" and self.frames == 90 then self.shot = SHOTS .. "/arrival-2.png" end
    -- The gate it came out of is behind it: the ship isn't told to fly through it.
    if self.phase == "away" and self.frames == 60 then
        self:check(not self.toldOfGate, "coming out of a gate, the ship is not told of it (%s)", tostring(self.toldOfGate))
    end
    -- Only the first jump, when working on how it looks.
    if os.getenv('LTHEORY_SWITCH_ONE') == '1' and self.phase == "away" and self.frames == 100 then
        return self:quit(Core.ExitCode.Success)
    end
    -- The second ship is lost away, at a payment there: its alert is watched for while away.
    if self.phase == "away" and self.fleet and self.fleet.doomed and not self.fleet.told then
        self.fleet.told = self:toldOfLoss(self.fleet.doomed)
    end
    -- The ship bought at home joins the economy a step after it is bought, well before the jump.
    if not self.phase and self.frames == math.floor(FRAMES / 2) then
        self:buyFleetShip()
        self:stockWarehouse()
        -- What burns in a system goes out with it (the sweep finds none of it).
        FireSystem:ignite(self.playerShip, SimClock:now() + 1000, { count = 1 })
        self:leaveBlast()
        self:leaveWreck()
    end
    if os.getenv('LTHEORY_SWITCH_RECALL') == '1' and self.frames >= 10 and self:recallStep() then return end
    if self.frames < FRAMES then return end
    -- The wreck's hull takes some frames to build.
    if not self.phase and not self.wreck and self.frames < FRAMES + WRECK_FRAMES then return end

    if not self.phase then
        self.home = self.galaxySystem
        self.first = self:measure()
        local links = self.galaxy.systems[self.home].links
        Log.Info("SystemSwitchTest: home system %d: %d stations, %d entities, %.0f kB of Lua; %d links",
            self.home, self.first.stations, self.first.entities, self.first.heap, #links)
        self:check(#links > 0, "the home system has links")
        if #links == 0 then return self:finish() end
        self:check(self.wreck ~= nil, "a wreck was left in sight of the ship")
        self:launchDrone()
        self:jump(links[1])
    elseif self.phase == "away" then
        local f = self.fleet
        if f and f.awayBook then
            local paid = (PlayerFinances.book[FarAssets.category] or 0) - f.awayBook
            self:check(package.loaded['Modules.Player.Systems.FarAssetsSystem'] ~= nil and paid > 0,
                "away, the far ships are paid as time passes, before the trip home (%.1f)", paid)
        end
        self:jump(self.home)
    elseif self.phase == "back" then
        local again = self:measure()
        Log.Info("SystemSwitchTest: back home: %d stations, %d entities (%d the first time), %.0f kB of Lua (%.0f)",
            again.stations, again.entities, self.first.entities, again.heap, self.first.heap)
        self:check(math.abs(again.entities - self.first.entities) <= RETURN_TOLERANCE * self.first.entities,
            "back home, about as many entities as the first time (%d, %d)", again.entities, self.first.entities)
        Log.Info("SystemSwitchTest: %d event subscriptions (%d the first time)", again.subscriptions,
            self.first.subscriptions)
        self:check(again.subscriptions <= self.first.subscriptions + SUBSCRIPTIONS_GROW,
            "back home, about as many event subscriptions as the first time (%d, %d)", again.subscriptions,
            self.first.subscriptions)
        self:check(again.heap <= (1 + RETURN_TOLERANCE) * self.first.heap,
            "back home, the Lua heap is about as large as the first time (%.0f kB, %.0f kB)", again.heap, self.first.heap)
        self:finish()
    end
end

return SystemSwitchTest
