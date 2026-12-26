-- Rescues and lures (`RescueProjectSystem`, `LureSystem`; doc/script/factions.md): starts the Galaxy scenario
-- with a history and, far out in space, in one run:
-- - a raider closes in on a trader; the player answers its call with the key, drives the raider off, is paid
--   and thought better of, and the trader's crew remembers them;
-- - a patrol saves another trader, and is paid the same way;
-- - a third trader is lost: its rescue fails;
-- - marauders set a lure at a danger spot: the bait flies there, calls with a port that is on no map, and
--   shows as neutral, but as hostile once the player's sensors have classed it;
-- - the game is saved and loaded with a rescue open and the lure calling: both are still there;
-- - the player flies to the bait: the signal is gone, its mission goes cold, and the marauders attack the
--   player. Once the player is away they are free again, but for one that got another order meanwhile,
--   and there is no second lure so soon.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_RESCUE_SHOTS (a folder) it saves a
-- picture of the call, the lure and the trap.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Missions/RescueTest
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local LureNames = require('Config.Gen.Radio.LureNames')
local Registry = require('Core.ECS.Registry')
local Radio = require('Modules.Comms').Radio
local CoreComponents = require('Modules.Core.Components')
local Discovery = require('Modules.Discovery')
local Knowledge = require('Modules.Discovery.Managers.Knowledge')
local Economy = require('Modules.Economy.Components')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Reputation = require('Modules.Factions.Managers.Reputation')
local LureSystem = require('Modules.Factions.Systems.LureSystem')
local ThreatSystem = require('Modules.Factions.Systems.ThreatSystem')
local MissionManager = require('Modules.Missions.Managers.MissionManager')
local ContractMissions = require('Modules.Missions.Sources.ContractMissions')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PhysicsComponents = require('Modules.Physics.Components')
local PlayerCalls = require('Modules.Player.Managers.PlayerCalls')
local RescueProjectSystem = require('Modules.Projects.Systems.RescueProjectSystem')
local Sensors = require('Modules.Sensors.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local DiscoveryDefs = require('Shared.Definitions.DiscoveryDefs')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local Items = require('Shared.Registries.Items')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class RescueTest: LimitTheoryRedux
local RescueTest = Subclass("RescueTest", Game)

-- Seconds a step may take, metres a raider starts from its prey, and the prey's cargo.
local STEP_S, START_M, CARGO = 240, 20e3, 40
local SLOT = "test-rescue"

local SHOTS = os.getenv('LTHEORY_RESCUE_SHOTS')
-- Frames the camera and the HUD get before a picture is taken.
local POSE_FRAMES = 60

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
RescueTest.autostartScenario = scenario
RescueTest.autostartSeed = 7

function RescueTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("RescueTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("RescueTest: FAILED: " .. what, ...)
    end
    return ok
end

---Takes a picture of what is on screen, once by its name; the step waits for it.
---@param name string
---@return boolean taken True without a folder for them too
function RescueTest:picture(name)
    self.pictured = self.pictured or {}
    if not SHOTS or self.pictured[name] then return true end
    if self.posing ~= name then self.posing, self.poseFrames = name, POSE_FRAMES end
    return false
end

function RescueTest:captureTick()
    if not self.posing then return end
    self.poseFrames = self.poseFrames - 1
    if self.poseFrames > 0 then return end
    self:captureSave(string.format("%s/%s.png", SHOTS, self.posing))
    self.pictured[self.posing], self.posing = true, nil
end

function RescueTest:onInit()
    if SHOTS then self.captureMode = true end
    Game.onInit(self)
end

function RescueTest:finish()
    self.done = true
    if self.unsubscribe then self.unsubscribe() end
    Log.Info("RescueTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function now() return MarketplaceSystem:now() end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---@param at Position
---@param dx number Metres
---@param dy number|nil
local function off(at, dx, dy) return Position(at.x + units(dx), at.y + units(dy or 0), at.z) end

---@param step string
function RescueTest:go(step)
    self.step, self.since = step, now()
    Log.Info("RescueTest: %s", step)
end

---Whether a step has run out of time; ends the test then.
function RescueTest:late(what)
    if now() - self.since <= STEP_S then return false end
    self:check(false, "%s within %d s", what, STEP_S)
    self:finish()
    return true
end

function RescueTest:move(ship, at)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Puts the player's ship some metres from a place, looking at it.
---@param at Position
---@param metres number
function RescueTest:stand(at, metres)
    local from = off(at, -metres, metres * 0.1)
    self:move(self.playerShip, from)
    local ahead = Vec3f(at.x - from.x, at.y - from.y, at.z - from.z):normalize()
    self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setRot(Quat.FromLook(ahead, Vec3f(0, 1, 0)))
end

function RescueTest:spawn(kind, owner, at, task)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, economy = task == nil, position = at })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
    if task then ship:add(Factions.CombatAgent(task, { off(at, 500), off(at, -500) })) end
    return ship
end

---A trader with cargo and money, `y` metres off to the side of the others, and a raider after it. The player
---is near enough for them to fly in the scene, and too far off to drive the raider away. The
---raider is sent (`sendRaider`) once the trader has a captain at work, who holds there under an order.
function RescueTest:trader(owner, y)
    self.at = off(self.home, 0, y)
    self.ward = self:spawn("Hauler", owner, self.at)
    InventoryManager:add(self.ward:get(Economy.Inventory), Items.RawMaterials.IronOre.id, CARGO)
    self.raider, self.project, self.data = nil, nil, nil
    self:move(self.playerShip, off(self.at, 0, 30e3))
end

---@return boolean sent
function RescueTest:sendRaider()
    if self.raider then return true end
    local agent = PeopleManager:commandOf(self.ward, Economy.EconomyAgent)
    if not agent then return false end
    -- Or it is off to sell its cargo before the raider is there.
    AgentCommands:issue(self.ward, agent, "hold")
    self:move(self.ward, self.at)
    if AccountManager:balanceOf(self.ward) < 20000 then
        AccountManager:deposit(AccountManager:accountOf(self.ward), 20000)
    end
    self.raider = self:spawn("Fighter", self.marauders, off(EntityPosition.Get(self.ward), START_M),
        Enums.CombatTask.Raid)
    self.raider:get(Factions.CombatAgent).target = self.ward.id
    return true
end

---The trader's open rescue, once there is one.
function RescueTest:rescue()
    if not self.project then self.project, self.data = RescueProjectSystem:of(self.ward) end
    return self.data
end

---Takes the ships of a step far away.
function RescueTest:retire()
    for _, ship in ipairs({ self.ward, self.raider, self.patrol }) do
        if Registry:hasEntity(ship) then
            if ship:get(Factions.CombatAgent) then
                require('Modules.Factions.Systems.CombatAgentSystem'):release(ship)
            end
            self:move(ship, off(self.home, 5e8, 1e6 * (ship.id % 50)))
        end
    end
    self.patrol = nil
end

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() then return end
    for _, entry in pairs(LiveHistory.liveOf) do
        if entry.entity and entry.leader and not FactionManager:isMarauders(entry.entity)
            and not FactionManager:liegeOf(entry.entity)
            and (not self.entry or entry.entity.id < self.entry.entity.id) then
            self.entry = entry
        end
    end
    if not self:check(self.entry ~= nil, "a faction is here") then return self:finish() end
    for _, faction in ipairs(FactionManager:all()) do
        if FactionManager:isMarauders(faction) then self.marauders = self.marauders or faction end
    end
    self.marauders = self.marauders or
        FactionManager:create({ type = Enums.FactionType.Marauders, name = "Test Marauders" })
    self.home = off(EntityPosition.Get(self.playerShip), 0, 3e6)
    local health = self.playerShip:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
    self:check(not LureSystem:allowed(LureSystem.graceS - 1), "no lure in a game's first hour")
    self:trader(self.entry.leader, 0)
    self:go("answer")
end

---The player answers a call for help.
function steps.answer(self)
    if not self:sendRaider() or not self:rescue() then return self:late("the trader pays for help") end
    local call = PlayerCalls:current(self.playerShip)
    if not call and now() - self.since < STEP_S and self.data:isOpen() then return end
    if call and not self:picture("rescue-call") then return end
    self:check(self.data.contract and self.data.contract.kind == "rescue" and self.data.contract.payout > 0,
        "it offers a contract at once: %s", tostring(self.data.contract and self.data.contract.payout))
    self:check(call ~= nil and call.id == "answerCall", "the player can answer it: %s",
        PlayerCalls:status("J"))
    self:check(call ~= nil and PlayerCalls:press(), "and does")
    self:check(ContractMissions.missionOf(self.project) ~= nil, "it is a mission")
    local _, history = Reputation:realmOf(self.ward)
    self.history, self.standing = history, Reputation:standing(history)
    self.balance, self.payout = AccountManager:balanceOf(self.playerShip), self.data.contract.payout
    self:go("save")
end

function steps.save(self)
    -- The player goes for the raider.
    if self.data:isOpen() then
        if Registry:hasEntity(self.raider) then
            self:move(self.playerShip, off(EntityPosition.Get(self.raider), 1500))
        end
        return self:late("the rescue ends")
    end
    self:check(self.data.status == "done" and self.data.target.savedBy == self.playerShip.id,
        "the player saved the trader (%s)", self.data.status)
    self:check(AccountManager:balanceOf(self.playerShip) >= self.balance + self.payout, "and is paid %d",
        self.payout)
    self:check(self.history == nil or Reputation:standing(self.history) > self.standing, "their standing rises")
    local mission = MissionManager:find(self.project)
    local status = mission and MissionManager:dataOf(mission).status
    if status == "active" and now() - self.since < STEP_S then return end
    self:check(status == "complete", "the mission is complete (%s)", tostring(status))
    self:retire()
    self:trader(nil, 1e6)
    self:go("patrol")
end

---Security of another owner saves a ship by the same contract.
function steps.patrol(self)
    if not self:sendRaider() or not self:rescue() then return self:late("an independent pays for help") end
    if not self.patrol then
        self.patrol = self:spawn("Fighter", self.entry.leader, off(EntityPosition.Get(self.ward), -8e3),
            Enums.CombatTask.Escort)
        self.patrol:get(Factions.CombatAgent).ward = self.ward.id
        self.payout = self.data.contract.payout
    end
    if self.data:isOpen() then return self:late("the patrol's rescue ends") end
    self:check(self.data.status == "done" and self.data.target.savedBy == self.patrol.id
        and self.data.spent == self.payout, "a guard saved the independent and was paid (%s, %d of %d)",
        self.data.status, self.data.spent, self.payout)
    self:retire()
    self:trader(nil, 2e6)
    self:go("lost")
end

function steps.lost(self)
    if not self:sendRaider() or not self:rescue() then return self:late("the third trader pays for help") end
    if not self.killed then
        self.killed = true
        self.ward:get(CoreComponents.Health):setCurrentHealth(0)
    end
    if self.data:isOpen() then return self:late("the lost ship's rescue ends") end
    self:check(self.data.status == "failed" and self.data.target.savedBy == nil, "a ship lost fails its rescue (%s)",
        self.data.status)
    self:retire()
    self:lure()
end

---A danger spot in the player's hearing, with three marauders that lie in wait near it.
function RescueTest:lure()
    self.spot = off(self.home, 0, 8e6)
    self:move(self.playerShip, off(self.spot, 0, -150e3))
    for i = 1, 3 do
        local at = off(self.spot, 10e3 * i, 5e3)
        local combat = Factions.CombatAgent(Enums.CombatTask.Raid, { off(at, 500), off(at, -500) })
        combat.leaveAt = now() + 2 * STEP_S
        self:spawn("Fighter", self.marauders, at):add(combat)
    end
    ThreatSystem:addDanger(self.spot, 50, self.entry.entity)
    LureSystem.graceS, LureSystem.untilLook = 0, 2
    self:go("gather")
end

function steps.gather(self)
    local lure = LureSystem.lure
    if not lure or lure.stage == "gather" then return self:late("a lure is set and calls") end
    if not self:check(lure.stage == "call" and #lure.wing >= 1, "a bait calls, with %d others", #lure.wing) then
        return self:finish()
    end
    local bait = Registry:alive(lure.bait)
    self:check(EntityPosition.Get(bait):distance(self.spot) <= units(LureSystem.springM), "from the danger spot")
    self:go("hear")
end

---The last call of a kind.
local function lastCall(kind)
    for i = #Radio.calls, 1, -1 do
        if Radio.calls[i].kind == kind then return Radio.calls[i], i end
    end
    return nil
end

function steps.hear(self)
    local lure, call = LureSystem.lure, lastCall("lure")
    if not call or not self:picture("lure") then return self:late("the call is heard") end
    local bait = Registry:alive(lure.bait)
    self:check(call.name == lure.name and call.stance == "neutral", "it calls as %s, %s: %s", call.name,
        tostring(call.stance), call.text)
    local ports = {}
    for _, port in ipairs(LureNames.ports) do ports[port] = true end
    self:check(ports[lure.port] and not LureSystem.seenThrough(self.playerShip, bait),
        "its port is on no map (%s), and nobody has looked at it yet", lure.port)
    -- The tell: a sensor that has classed it.
    local sensor, signature = self.playerShip:get(Sensors.Sensor), bait:get(Sensors.SensorSignature)
    local view = sensor and signature and sensor:getView(signature)
    if view then
        local memory = sensor:getState().memory
        local before = memory[view]
        memory[view] = { tier = 2 }
        self:check(LureSystem.seenThrough(self.playerShip, bait), "a sensor that classed it sees through it")
        memory[view] = before
    else
        Log.Info("RescueTest: the sensor has no view of the bait from here")
    end
    local signal = Registry:alive(lure.signal)
    self:check(signal ~= nil, "its distress signal is out")
    if not signal then return self:finish() end
    -- Only so many missions of the kind run at once, and it may have been heard already with no room for one.
    Knowledge:forget("entity", signal.id)
    for _, mission in ipairs(MissionManager:active()) do MissionManager:finish(mission, "dropped") end
    Knowledge:learn("entity", signal.id, DiscoveryDefs.Level.Detected, "scan", "signal",
        { fuzz = { x = 0, y = 0, z = 0, r = 1 } })
    self.signal = signal
    self:go("offered")
end

function steps.offered(self)
    if not MissionManager:find(self.signal) then return self:late("answering it is offered") end
    self:check(true, "answering it is offered like any other call")
    self:trader(nil, 4e6)
    self:go("open")
end

---A rescue open while the game is saved.
function steps.open(self)
    if not self:sendRaider() or not self:rescue() then return self:late("a trader pays for help") end
    self.saved = { budget = self.data.budget, untilTime = self.data.target.untilTime, lure = LureSystem.lure,
        lastAt = LureSystem.lastAt[LureSystem:systemHere()] }
    self:check(self.saved.lure ~= nil and self.saved.lure.stage == "call", "the lure still calls")
    self:go("saving")
end

function steps.saving() end

function steps.loaded(self)
    local rescues = RescueProjectSystem:open()
    local data
    for _, rescue in ipairs(rescues) do
        if rescue.data.target.untilTime == self.saved.untilTime then data = rescue.data end
    end
    self:check(data ~= nil and data.budget == self.saved.budget and Registry:alive(data.target.ward) ~= nil
        and Registry:alive(data.target.attacker) ~= nil, "the open rescue is there again, its ship and attacker too")
    local lure, was = LureSystem.lure, self.saved.lure
    if not self:check(lure ~= nil and lure.stage == "call" and lure.name == was.name and #lure.wing == #was.wing
        and Registry:alive(lure.bait) ~= nil, "the lure still calls, as %s", tostring(lure and lure.name)) then
        return self:finish()
    end
    self:check(LureSystem.lastAt[LureSystem:systemHere()] == self.saved.lastAt, "and it is known when it began")
    local signal = Registry:alive(lure.signal)
    self:check(signal ~= nil and signal:get(Discovery.Components.Signal).lure, "its signal is still a false one")
    self.mission = signal and MissionManager:find(signal)
    self:check(self.mission ~= nil and MissionManager:dataOf(self.mission):isActive(),
        "from far off it can't be told")
    self.wing = { Registry:alive(lure.bait) }
    for _, other in ipairs(lure.wing) do self.wing[#self.wing + 1] = Registry:alive(other.ship) end
    self.unsubscribe = DamageEvents:subscribe(function(victim, attacker)
        local ship = DamageEvents:rootOf(victim)
        if attacker and ship and ship.id == self.playerShip.id then self.hits = (self.hits or 0) + 1 end
    end)
    self:stand(EntityPosition.Get(self.wing[1]), 4e3)
    self:go("sprung")
end

function steps.sprung(self)
    local lure = LureSystem.lure
    if not self.sprang then
        if not lure or lure.stage ~= "sprung" then return self:late("the trap springs") end
        self.sprang = true
        self:check(lure.signal == nil, "the false signal is gone")
        for _, ship in ipairs(self.wing) do
            local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
            self:check(agent ~= nil and agent.command == "attack", "%s attacks", tostring(ship))
        end
    end
    if not self.hits or not self:picture("trap") then return self:late("they fire at the player") end
    local data = self.mission and MissionManager:dataOf(self.mission)
    if data and data:isActive() then return self:late("the mission ends") end
    self:check(data ~= nil and data.status == "cold", "the mission goes cold (%s)", tostring(data and data.status))
    self:check(lastCall("trap") ~= nil, "they gloat over the radio")
    -- One of them gets another order: it stands when the lure is over.
    self.ordered = self.wing[#self.wing]
    AgentCommands:issue(self.ordered, PeopleManager:commandOf(self.ordered, Economy.EconomyAgent), "hold")
    self:move(self.playerShip, off(self.home, 0, -5e6))
    self:go("away")
end

function steps.away(self)
    if LureSystem.lure then return self:late("the marauders give up") end
    for _, ship in ipairs(self.wing) do
        local agent = Registry:hasEntity(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent)
        if ship.id == self.ordered.id then
            self:check(agent ~= nil and agent.command == "hold", "%s keeps the order it got since", tostring(ship))
        else
            self:check(not agent or agent.command == nil, "%s is free again", tostring(ship))
        end
    end
    self:check(not LureSystem:allowed(now()) and LureSystem:allowed(now() + LureSystem.everyS),
        "there is no other lure here for %d s", LureSystem.everyS)
    self:finish()
end

function RescueTest:restoreSave(save)
    Game.restoreSave(self, save)
    self.loaded = true
end

---Saves and loads the way the menus do, through the frame loop.
function RescueTest:onInput(data)
    Game.onInput(self, data)
    if self.done or self.step ~= "saving" then return end
    if not self.savingBegan then
        self.savingBegan = true
        self:check(self:saveGame(SLOT, { name = "RescueTest" }), "the game starts saving")
    elseif not self.saveJob and not self.loading then
        self.loading = true
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    elseif self.loading and not self.loadJob then
        if not self:check(self.loaded == true, "the save loaded: %s", tostring(self.loadError)) then
            return self:finish()
        end
        os.remove(GameSave.path(SLOT))
        self:go("loaded")
    end
end

function RescueTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.saveJob or self.historyTimelapse then return end
    steps[self.step or "start"](self)
end

return RescueTest
