-- Fleet jumps (doc/script/player.md, "The fleet"): starts the game into the Galaxy scenario with its
-- economy, buys two fighters and a hauler by the shipyard and orders them to follow the player. Jumps
-- to a linked system and checks that the three came through with the player, beside them and still
-- following, and take their slots. Then orders them to jump back to the system the player came from
-- and checks that they fly to the gate and go on as records in transit (`FarAssets`, 180 s a jump),
-- that a save and a load mid-transit keep them, and that once the player is back there they are live
-- again when their time is up, on their standing orders. A Supply run started just before the first jump
-- ends with it: its project pays back what it held, and a notice says so. The player's ship and one of the
-- three jump under a truce and come out on their own teams. The jump is made with the map open in its
-- Overlay view, and the game has a camera on the other side. At the end the player docks, picks a station
-- on the map and undocks: the autopilot is off while docked, and flies there once out. Logs each failed
-- check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetJumpTest

local Scenarios         = require('Config.Scenarios')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local Economy           = require('Modules.Economy.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FormationSystem   = require('Modules.Formations.Systems.FormationSystem')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local PlayerFaction     = require('Modules.Player.Managers.PlayerFaction')
local PlayerOperations  = require('Modules.Player.Managers.PlayerOperations')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local ConstructComponents = require('Modules.Constructs.Components')
local SurrenderSystem   = require('Modules.Factions.Systems.SurrenderSystem')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local FarAssets         = require('Modules.Player.Managers.FarAssets')
local GameSave          = require('States.GameSave')
local Game              = require('States.App.LTheoryRedux')
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local AutoPilotSystem   = require('Modules.Constructs.Systems.AutoPilotSystem')
local ControlOwnerSystem = require('Modules.Constructs.Systems.ControlOwnerSystem')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')

---@class FleetJumpTest: LimitTheoryRedux
local FleetJumpTest = Subclass("FleetJumpTest", Game)

local SLOT = "test-fleet-jump"
-- Simulated seconds a step may take before it counts as failed (a jump holds the clock still).
local STEP_S = 400
-- Simulated seconds the followers have to form before the jump, and to take their slots after it.
local FORM_S = 120
-- How near the player the followers must come out of the gate (metres), and form (metres).
local LAND_M, FORMED_M = 3000, 1500

local scenario = {}
-- A galaxy, so the start system has linked systems to jump to (as SystemSwitchTest's).
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.economyDensity = 1
scenario.historyYears = 100
FleetJumpTest.autostartScenario = scenario
FleetJumpTest.autostartSeed = 1

function FleetJumpTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetJumpTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetJumpTest: FAILED: " .. what, ...)
    end
    return ok
end

---Starts a Supply run, its project holding money, and listens for what the jump says of it.
function FleetJumpTest:startRun()
    local task = PlayerOperations:newTask("Supply")
    self.run = PlayerOperations:start(PlayerOperations:newOperation(task))
    local project = self.run and ProjectManager:dataOf(self.run.project)
    self.held = project and project.escrow or 0
    self:check(self.held > 0, "a Supply run starts, its project holding money (%d)", self.held)
    self.notify = PlayerFaction.notify
    PlayerFaction.notify = function(faction, kind, eyebrow, title, text)
        if kind == "leftBehind" then self.told = title end
        return self.notify(faction, kind, eyebrow, title, text)
    end
end

---The team the weapons know a ship by.
local function teamOf(ship)
    local targetable = ship:get(ConstructComponents.Targetable)
    return targetable and targetable:getTeam()
end

function FleetJumpTest:finish()
    if self.notify then PlayerFaction.notify = self.notify end
    os.remove(GameSave.path(SLOT))
    Log.Info("FleetJumpTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function metres(u) return ScaleConfig:toRealMeters(u, "starSystem") end

local function distance(a, b)
    local p, q = EntityPosition.Get(a), EntityPosition.Get(b)
    local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
    return metres(math.sqrt(dx * dx + dy * dy + dz * dz))
end

function FleetJumpTest:go(step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function FleetJumpTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

---The farthest of the player's ships from the player's, in metres, and how many there are.
function FleetJumpTest:spread()
    local own, far = PlayerFleet:ownShips(), 0
    for _, ship in ipairs(own) do far = math.max(far, distance(ship, self.playerShip)) end
    return far, #own
end

function FleetJumpTest:jumping()
    return self.loadJob ~= nil and not self.loadJob.done
end

---The system's shipyard. A seed's history may give the system none: with `build`, one is put up then, beside its
---first station.
---@param build boolean
---@return Entity|nil
local function shipyard(build)
    local stations = SpawnerSystem:getStations()
    for _, station in ipairs(stations) do
        if station.kind == "Shipyard" then return station.entity end
    end
    local faction = SpawnerSystem:getFactions()[1]
    if not (build and stations[1] and faction) then return nil end
    Log.Info("FleetJumpTest: the system has no shipyard, one is put up")
    return SpawnerSystem:spawnStation({ kind = "Shipyard", owner = faction.leader, seed = 4242,
        position = SpawnerSystem:besideStation(stations[1].entity, 90) })
end

---Puts the player by a shipyard and asks to dock there once it is in reach.
function FleetJumpTest:stepPort()
    if not self.placed then
        self.yard = shipyard(true)
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind ~= "Shipyard" then self.aim = self.aim or station.entity end
        end
        if not (self.yard and self.aim) then
            self:check(false, "there is a shipyard to dock at, and a station to fly to")
            return self:finish()
        end
        local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        local mine = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        mine:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        mine:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        self.placed = true
    end
    if PlayerDockingSystem.inReach ~= self.yard then return end
    PlayerDockingSystem:dock()
    self:go("docking")
end

---In port: picks a mark and calls it off, then picks a station, and undocks.
function FleetJumpTest:stepDocking()
    if not PlayerDockingSystem:isDocked() then return end
    local pilot = self:mapPilot()
    pilot.engagePoint(EntityPosition.Get(self.aim))
    self:check(not AutoPilotSystem:isActive(self.playerShip) and pilot.waiting(),
        "docked, a picked point is a course that waits, the autopilot off")
    pilot.cancel()
    self:check(not pilot.waiting() and PlayerDockingSystem:plotted() == nil, "and it is called off")
    pilot.engage(self.aim)
    self:check(not AutoPilotSystem:isActive(self.playerShip) and pilot.waiting() and pilot.target() == self.aim,
        "docked, a picked station waits, the autopilot off")
    PlayerDockingSystem:undock()
    self:go("leaving")
end

function FleetJumpTest:stepLeaving()
    if PlayerDockingSystem:isInPort() then return end
    -- A second for the docking system and the order to take over.
    self.outAt = self.outAt or self:elapsed()
    if self:elapsed() - self.outAt < 1 then return end
    local owner = ControlOwnerSystem:ownerOf(self.playerShip)
    self:check(AutoPilotSystem:isActive(self.playerShip) and owner == Enums.ControlOwner.Orders,
        "out of the port, the autopilot is on and flies the ship (control %s)", tostring(owner))
    self.farAt = distance(self.playerShip, self.aim)
    self:go("flying")
end

function FleetJumpTest:stepFlying()
    local far = distance(self.playerShip, self.aim)
    if far > self.farAt - 100 and self:elapsed() < 60 then return end
    self:check(far <= self.farAt - 100, "and the ship closes on the station (%.0f m, was %.0f m)", far, self.farAt)
    return self:finish()
end

function FleetJumpTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self:jumping() or self.saveJob then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        -- A while for the system's own yard to be there before one is put up.
        self.yard = shipyard(self:elapsed() > 10)
        if not self.yard then
            if self:elapsed() > 60 then
                self:check(false, "the start system has a shipyard")
                return self:finish()
            end
            return
        end
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
        local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        local Items = require("Shared.Registries.Items")
        local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
        self.bought = {}
        for _, kind in ipairs({ "Fighter", "Fighter", "Hauler" }) do
            InventoryManager:add(self.yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
            self.bought[#self.bought + 1] = PlayerFleet:buy(self.yard, kind)
        end
        self:check(#self.bought == 3, "two fighters and a hauler are bought")
        self:go("crewed")
    elseif step == "crewed" then
        for _, ship in ipairs(self.bought) do if not agentOf(ship) then return end end
        local result = PlayerFleet:command(self.bought, "follow")
        self:check(#result.ordered == 3, "the three take the order to follow (%d)", #result.ordered)
        self:go("form")
    elseif step == "form" then
        local far = self:spread()
        if far > FORMED_M and self:elapsed() < FORM_S then return end
        self:check(far <= FORMED_M, "they form on the player before the jump (farthest %.0f m)", far)
        self:setMapMode(2)
        -- The Overlay view, which shows the scene through the map's camera.
        self.gameMap:setView(2)
        self:go("map")
    elseif step == "map" then
        if CameraManager:getActiveCameraName() ~= "Map" and self:elapsed() < 30 then return end
        self:check(CameraManager:getActiveCameraName() == "Map", "the open map has the camera (%s)",
            tostring(CameraManager:getActiveCameraName()))
        local here = self.galaxy.systems[self.galaxySystem]
        self.home, self.away = self.galaxySystem, here.links[1]
        local ok, why = false, "no link"
        self:startRun()
        local ally = PlayerFleet:ownShips()[1]
        SurrenderSystem:truce(self.playerShip.id, true)
        if ally then SurrenderSystem:truce(ally.id, true) end
        self:check(teamOf(self.playerShip) == FactionManager.TRUCE_TEAM and ally ~= nil
            and teamOf(ally) == FactionManager.TRUCE_TEAM, "the player's ship and one of the three are under truce")
        if self.away then ok, why = self:switchSystem(self.away) end
        if not self:check(ok, "the jump to system %s starts (%s)", tostring(self.away), tostring(why)) then
            return self:finish()
        end
        self:go("landed")
    elseif step == "landed" then
        self:check(self.galaxySystem == self.away, "the player is in system %d (%s)", self.away, tostring(self.galaxySystem))
        local camera = CameraManager:getActiveCameraName()
        local eye = CameraManager:getActiveCameraEntity()
        self:check(self.mapMode == 0 and camera ~= "Map" and eye ~= nil,
            "the map is closed and the game has its camera (%s)", tostring(camera))
        local far, count = self:spread()
        self:check(count == 3, "the three came through the jump with the player (%d)", count)
        self:check(count > 0 and far <= LAND_M, "they come out beside the player (farthest %.0f m)", far)
        local following = 0
        for _, ship in ipairs(PlayerFleet:ownShips()) do
            if PlayerFleet:commandOf(ship) == "follow" then following = following + 1 end
        end
        self:check(following == count, "and still follow the player (%d of %d)", following, count)
        self:check(not FarAssets.bySystem[self.home], "none of them stayed behind as a record of the old system")
        self:check(self.told == string.format("%d credits paid back", self.held),
            "the run's project pays back what it held, and says so (%s of %d)", tostring(self.told), self.held)
        self:check(self.run and self.run.status == "stopped", "and the run stops")
        self:check(teamOf(self.playerShip) == FactionManager.PLAYER_TEAM, "the player's ship is on its own team (%s)",
            tostring(teamOf(self.playerShip)))
        local truced = 0
        for _, ship in ipairs(PlayerFleet:ownShips()) do
            if teamOf(ship) ~= FactionManager.PLAYER_FLEET_TEAM then truced = truced + 1 end
        end
        self:check(truced == 0, "and the three on the fleet's (%d are not)", truced)
        self:go("slots")
    elseif step == "slots" then
        local slotted, own = 0, PlayerFleet:ownShips()
        for _, ship in ipairs(own) do
            local leader = FormationSystem:leaderOf(ship)
            if leader and leader.id == self.playerShip.id then slotted = slotted + 1 end
        end
        local far = self:spread()
        if (slotted < #own or far > FORMED_M) and self:elapsed() < FORM_S then return end
        self:check(slotted == #own and #own == 3, "they take their slots in the player's wing (%d of %d)", slotted, #own)
        self:check(far <= FORMED_M, "and keep them (farthest %.0f m)", far)
        -- Back where the player came from, without the player: through the gate they came out of.
        self.group = own
        local result = PlayerFleet:command(own, "jump", self.home)
        self:check(#result.ordered == 3, "the three take the order to jump to system %d (%d; %s)", self.home,
            #result.ordered, tostring(result.ack))
        self:go("transit")
    elseif step == "transit" then
        local going = 0
        for _, t in ipairs(FarAssets.travelling) do if t.to == self.home then going = going + 1 end end
        if going < 3 then
            -- Every 30 s, how far each ship still in the scene is from the gate's point, and what it does.
            if self:elapsed() >= (self.transitLogAt or 0) then
                self.transitLogAt = self:elapsed() + 30
                local point, reach = FarAssets:gateToward(self.home)
                local Nav = require("Modules.Navigation")
                for _, ship in ipairs(self.group) do
                    local agent = require("Core.ECS.Registry"):hasEntity(ship) and agentOf(ship)
                    if agent then
                        local order = agent.order
                        local live = order and require("Core.ECS.Registry"):hasEntity(order)
                        Log.Info("FleetJumpTest:   %.0f s: %s %.0f m from the gate's point (reach %.0f m), %s, order %s%s",
                            self:elapsed(), tostring(ship), point and metres(EntityPosition.Get(ship):distance(point)) or -1,
                            metres(reach or 0), tostring(agent.activity), live and tostring(Nav.status(order)) or "none",
                            live and Nav.failure(order) and (" failed " .. tostring(Nav.failure(order))) or "")
                    end
                end
            end
            return
        end
        local now = MarketplaceSystem:now()
        local soonest, latest = math.huge, 0
        for _, t in ipairs(FarAssets.travelling) do
            soonest, latest = math.min(soonest, t.arriveAt - now), math.max(latest, t.arriveAt - now)
        end
        self:check(true, "at the gate the three go on as records in transit (%d)", going)
        self:check(latest <= FarAssets.jumpS + 1 and soonest >= FarAssets.jumpS - 60,
            "a jump's time ahead of them (%.0f to %.0f s)", soonest, latest)
        local _, live = self:spread()
        self:check(live == 0, "none of them is left live here (%d)", live)
        self.arriveAt = latest + now
        self:check(self:saveGame(SLOT, { name = "FleetJumpTest" }), "the game starts saving mid-transit")
        self:go("saved")
    elseif step == "saved" then
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
        self:go("loaded")
    elseif step == "loaded" then
        self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
        local going = 0
        for _, t in ipairs(FarAssets.travelling) do if t.to == self.home then going = going + 1 end end
        self:check(going == 3, "the load keeps the three in transit (%d)", going)
        local ok, why = self:switchSystem(self.home)
        if not self:check(ok, "the player jumps home (%s)", tostring(why)) then return self:finish() end
        self:go("home")
    elseif step == "home" then
        local _, live = self:spread()
        local now = MarketplaceSystem:now()
        if live < 3 and now < self.arriveAt + FarAssets.jumpS then return end
        self:check(self.galaxySystem == self.home, "the player is home (%s)", tostring(self.galaxySystem))
        self:check(live == 3, "the three are live there again (%d, %.0f s after their time)", live, now - self.arriveAt)
        self:check(now >= self.arriveAt - 1, "not before their time (%.0f s early)", math.max(0, self.arriveAt - now))
        local standing = 0
        for _, ship in ipairs(PlayerFleet:ownShips()) do
            if PlayerFleet:commandOf(ship) == nil then standing = standing + 1 end
        end
        self:check(standing == live, "on their standing orders (%d of %d)", standing, live)
        self:go("port")
    elseif step == "port" then
        return self:stepPort()
    elseif step == "docking" then
        return self:stepDocking()
    elseif step == "leaving" then
        return self:stepLeaving()
    elseif step == "flying" then
        return self:stepFlying()
    end
end

return FleetJumpTest
