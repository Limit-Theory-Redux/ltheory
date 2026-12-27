-- Direct orders to the player's ships (doc/script/player.md, "The fleet"): starts the game into the
-- default scenario with its economy, puts the player's ship by the shipyard, buys a hauler and two
-- fighters, gives the hauler trade orders, the first fighter escort orders and assigns the second to a
-- Guard project of the player's, and once they work orders them all to follow the player. Checks that
-- the patrol contract given up is reported, that the three form on the player's ship and keep apart,
-- under the travel drive too (the log gives how far behind they fall; they catch up on their own drives),
-- that Hold keeps each within 500 m of its spot while the player flies off, and that Resume has the
-- hauler trading, the first fighter escorting and the second guarding again within 10 s. Logs each
-- failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Player/FleetCommandTest

local Scenarios         = require('Config.Scenarios')
local Registry          = require('Core.ECS.Registry')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy           = require('Modules.Economy.Components')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet       = require('Modules.Player.Managers.PlayerFleet')
local PlayerContracts   = require('Modules.Player.Managers.PlayerContracts')
local FormationSystem   = require('Modules.Formations.Systems.FormationSystem')
local clearOfStations   = require('States.App.Tests.Support.ClearOfStations')
local Game              = require('States.App.LTheoryRedux')

---@class FleetCommandTest: LimitTheoryRedux
local FleetCommandTest = Subclass("FleetCommandTest", Game)

-- Simulated seconds a step may take before it counts as failed.
local STEP_S = 900
-- Simulated seconds the wing has to form, on the drive, to form again after it, and on hold.
local FORM_S, DRIVE_S, REFORM_S, HOLD_S = 120, 20, 300, 60
-- Simulated seconds a formed wing settles before its spacing is checked.
local SETTLE_S = 10
-- Seconds Resume has to set them working again, and how far a held ship may stray (metres).
local RESUME_S, HOLD_M = 10, 500
-- How close to the player's ship a formed wing keeps, in spacings.
local FORMED_SPACINGS = 4

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
FleetCommandTest.autostartScenario = scenario
FleetCommandTest.autostartSeed = 1

function FleetCommandTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("FleetCommandTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("FleetCommandTest: FAILED: " .. what, ...)
    end
    return ok
end

function FleetCommandTest:finish()
    Log.Info("FleetCommandTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function agentOf(ship) return PeopleManager:commandOf(ship, Economy.EconomyAgent) end
local function metres(units) return units / ScaleConfig:toGameUnits(1, "starSystem") end
local function distanceM(a, b) return metres(EntityPosition.Get(a):distance(EntityPosition.Get(b))) end
local function radiusM(ship) return metres(ship:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()) end

function FleetCommandTest:go(step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function FleetCommandTest:elapsed() return MarketplaceSystem:now() - self.stepStart end

---The wing's shape now: the farthest of the three from the player's ship, and the closest two of all
---four ships as a share of the room their hulls need (below 1: they touch).
function FleetCommandTest:measure()
    local all = { self.playerShip, self.hauler, self.fighterA, self.fighterB }
    local far, room = 0, math.huge
    for i = 2, #all do far = math.max(far, distanceM(all[i], self.playerShip)) end
    for i = 1, #all do
        for j = i + 1, #all do
            room = math.min(room, distanceM(all[i], all[j]) / (radiusM(all[i]) + radiusM(all[j])))
        end
    end
    return far, room
end

---The wing's spacing (metres), as the formation laid it out.
function FleetCommandTest:spacing()
    local member = self.hauler:get(require('Modules.Formations.Components').FormationMember)
    return member and member.spacingM or nil
end

function FleetCommandTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.stepStart = self.stepStart or MarketplaceSystem:now()
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind == "Shipyard" then self.yard = station.entity end
        end
        if not self.yard then return end
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
        local body = self.yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        local Items = require("Shared.Registries.Items")
        local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
        local bought = {}
        for _, kind in ipairs({ "Hauler", "Fighter", "Fighter" }) do
            InventoryManager:add(self.yard:get(Economy.Inventory), Items.Constructs["ShipHull,Solo"].id, 1)
            bought[#bought + 1] = PlayerFleet:buy(self.yard, kind)
        end
        self.hauler, self.fighterA, self.fighterB = bought[1], bought[2], bought[3]
        if not self:check(#bought == 3, "a hauler and two fighters are bought") then return self:finish() end
        EventBus:setTimeScale(4)
        self:go("crewed")
    elseif step == "crewed" then
        if not (agentOf(self.hauler) and agentOf(self.fighterA) and agentOf(self.fighterB)) then return end
        PlayerFleet:setOrders(self.hauler, "trade")
        PlayerFleet:setOrders(self.fighterA, "escort")
        self.guard = PlayerContracts:create({ kind = "Guard", budget = 4000, takers = "own", target = { station = self.yard.id } })
        self:check(self.guard ~= nil and PlayerFleet:assign(self.fighterB, self.guard), "the second fighter is assigned to a Guard project")
        self:go("working")
    elseif step == "working" then
        local h, a, b = agentOf(self.hauler).job, agentOf(self.fighterA).job, agentOf(self.fighterB).job
        if not (h and (h.kind == "trade" or h.kind == "sale") and a and a.kind == "escort" and b and b.kind == "patrol"
                and b.projectId) then
            return
        end
        self:check(true, "they work: the hauler trades, one fighter escorts, the other guards on contract")
        EventBus:setTimeScale(1)
        local result = PlayerFleet:command({ self.hauler, self.fighterA, self.fighterB }, "follow")
        self:check(#result.ordered == 3, "all three take the order to follow (%d)", #result.ordered)
        local reported = false
        for _, g in ipairs(result.gaveUp) do
            if g.ship == self.fighterB and g.what:find("patrol contract") then reported = true end
        end
        self:check(reported, "the patrol contract the guard gave up is reported (%d reports)", #result.gaveUp)
        for _, ship in ipairs({ self.hauler, self.fighterA, self.fighterB }) do
            local agent = agentOf(ship)
            self:check(agent.command == "follow" and agent.job == nil and not EconomyAgentSystem.awaiting[ship.id],
                "%s follows, with no job and no thought pending", tostring(ship))
        end
        self:check(agentOf(self.fighterB).projectId == self.guard.id, "the guard's assignment waits")
        -- They form up where the player's drive can run.
        clearOfStations(self.playerShip)
        self:go("forming")
    elseif step == "forming" then
        local spacing = self:spacing()
        local far, room = self:measure()
        if spacing and far <= FORMED_SPACINGS * spacing and self:elapsed() > 5 then
            Log.Info("FleetCommandTest: formed in %.0f s, the farthest %.0f m from the player (spacing %.0f m), closest at %.2f of its room",
                self:elapsed(), far, spacing, room)
            self:go("settle")
        elseif self:elapsed() > FORM_S then
            self:check(false, "the wing forms within %d s (the farthest %.0f m off, spacing %s m)", FORM_S, far, tostring(spacing))
            return self:finish()
        end
    elseif step == "settle" then
        -- Ships still sliding into their slots may pass close by; a settled wing keeps apart.
        if self:elapsed() < SETTLE_S then return end
        local _, room = self:measure()
        self:check(room >= 1, "the formed wing keeps apart once settled (%.2f)", room)
        do
            local lead = FormationSystem:leaderOf(self.hauler)
            self:check(lead ~= nil and lead.id == self.playerShip.id, "the player's ship leads the wing")
            -- The travel drive, straight on.
            local input = self.playerShip:get(ConstructComponents.ControlInput)
            input:setDriveRequest(Enums.TravelDriveRequest.Engage)
            self.driveFar, self.driveRoom = 0, math.huge
            self:go("drive")
        end
    elseif step == "drive" then
        local far, room = self:measure()
        self.driveFar, self.driveRoom = math.max(self.driveFar, far), math.min(self.driveRoom, room)
        local input = self.playerShip:get(ConstructComponents.ControlInput)
        if self:elapsed() < DRIVE_S then
            input:setDriveRequest(Enums.TravelDriveRequest.Engage)
            return
        end
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
        local drive = self.playerShip:get(ConstructComponents.TravelDrive)
        Log.Info("FleetCommandTest: %d s on the drive (now %s): the farthest fell %.0f m behind, closest at %.2f of its room",
            DRIVE_S, drive and drive:getState() or "none", self.driveFar, self.driveRoom)
        self:check(self.driveRoom >= 1, "on the drive the wing never touches (%.2f)", self.driveRoom)
        self:go("reform")
    elseif step == "reform" then
        local spacing = self:spacing()
        local far, room = self:measure()
        local drive = self.playerShip:get(ConstructComponents.TravelDrive)
        if drive and drive:getState() ~= "idle" then return end
        -- Every 30 s, where each follower is and what it does, for a wing slow to come back.
        if self:elapsed() >= (self.reformLogAt or 0) then
            self.reformLogAt = self:elapsed() + 30
            for _, ship in ipairs({ self.hauler, self.fighterA, self.fighterB }) do
                local agent = agentOf(ship)
                local d = ship:get(ConstructComponents.TravelDrive)
                Log.Info("FleetCommandTest:   %.0f s: %s %.0f m off, %s, drive %s", self:elapsed(), tostring(ship),
                    metres(EntityPosition.Get(ship):distance(EntityPosition.Get(self.playerShip))),
                    agent and agent.activity or "no captain", d and d:getState() or "none")
            end
        end
        if spacing and far <= FORMED_SPACINGS * spacing then
            Log.Info("FleetCommandTest: formed again %.0f s after the drive (they caught up on their own drives)", self:elapsed())
            self:check(room >= 1, "and keeps apart (%.2f)", room)
            local result = PlayerFleet:command({ self.hauler, self.fighterA, self.fighterB }, "hold")
            self:check(#result.ordered == 3, "all three take the order to hold (%d)", #result.ordered)
            self.spots = {}
            for _, ship in ipairs({ self.hauler, self.fighterA, self.fighterB }) do
                self.spots[ship.id] = EntityPosition.Get(ship)
            end
            self.strayed = 0
            -- The player's ship flies off; they stay.
            local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
            local p = body:getPos()
            body:setPos(Position(p.x + ScaleConfig:toGameUnits(20000, "starSystem"), p.y, p.z))
            self:go("hold")
        elseif self:elapsed() > REFORM_S then
            self:check(false, "the wing forms again within %d s after the drive (the farthest %.0f m off)", REFORM_S, far)
            return self:finish()
        end
    elseif step == "hold" then
        for _, ship in ipairs({ self.hauler, self.fighterA, self.fighterB }) do
            local d = metres(EntityPosition.Get(ship):distance(self.spots[ship.id]))
            self.strayed = math.max(self.strayed, d)
        end
        if self:elapsed() < HOLD_S then return end
        self:check(self.strayed <= HOLD_M, "for %d s on hold none strays more than %d m from its spot (%.0f m)", HOLD_S, HOLD_M,
            self.strayed)
        local result = PlayerFleet:command({ self.hauler, self.fighterA, self.fighterB }, "resume")
        self:check(#result.ordered == 3, "all three go back to their standing orders (%d)", #result.ordered)
        self:go("resume")
    elseif step == "resume" then
        local h, a, b = agentOf(self.hauler), agentOf(self.fighterA), agentOf(self.fighterB)
        local trading = h.job ~= nil and h.command == nil
        local escorting = a.job and a.job.kind == "escort" and a.job.wardId == self.playerShip.id
        local guarding = b.job and b.job.kind == "patrol" and b.job.destination == self.yard.id
        if trading and escorting and guarding then
            self:check(self:elapsed() <= RESUME_S, "within %d s the hauler works (%s), one fighter escorts, the other guards (%.1f s)",
                RESUME_S, tostring(h.job.kind), self:elapsed())
            self:check(FormationSystem:formationOf(self.playerShip) == nil, "the player's wing is gone")
            return self:finish()
        elseif self:elapsed() > RESUME_S * 3 then
            self:check(false, "back to work within %d s (hauler %s, escort %s, guard %s)", RESUME_S, tostring(h.activity),
                tostring(a.activity), tostring(b.activity))
            return self:finish()
        end
    end
end

return FleetCommandTest
