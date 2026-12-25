-- Giving up and capture (`SurrenderSystem`, doc/script/surrender.md): starts the Galaxy scenario with a history
-- and, far out in space, sets the hulls and reports the hits itself, so each captain's fear is known:
-- - the player demands a trader's cargo with the key: it stops, drops it, is under truce and free again, and
--   the theft is an offence;
-- - a brash warship as good as whole refuses;
-- - a beaten marauder gives up its ship: its guns fall silent, the player takes it over with the key, it
--   follows them in the fleet, and that is no crime;
-- - a realm's trader taken over is piracy, which it can't report itself; of an owner who is wanted, it is none;
-- - a badly beaten trader gives up to a marauder unasked, who flies there and takes the ship;
-- - a marauder demands from the player: ignored, it is a refusal; given in, the player pays and is let go,
--   until they fire on;
-- - the game is saved and loaded with a ship waiting to be taken over: it still waits, and the captured ship
--   is still the player's, with the look it was built with;
-- - the player fires on the ship that gave up: the truce is over, and that ship trusts them no
--   more, though others do.
-- Logs each failed check and ends with a failure exit code. With LTHEORY_SURRENDER_SHOTS (a folder) it saves
-- a picture of each thing the player can say.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/SurrenderTest
local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local AdmiralSystem = require('Modules.Factions.Systems.AdmiralSystem')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local SurrenderSystem = require('Modules.Factions.Systems.SurrenderSystem')
local People = require('Modules.People.Components')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PhysicsComponents = require('Modules.Physics.Components')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local PlayerCalls = require('Modules.Player.Managers.PlayerCalls')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local DormantShips = require('Modules.Presence').DormantShips
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local TraitDefs = require('Shared.Definitions.TraitDefs')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local Items = require('Shared.Registries.Items')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class SurrenderTest: LimitTheoryRedux
local SurrenderTest = Subclass("SurrenderTest", Game)

local STEP_S, CARGO, HULL = 150, 20, 1e7
local SLOT = "test-surrender"

local SHOTS = os.getenv('LTHEORY_SURRENDER_SHOTS')
-- Frames the camera and the HUD get before a picture is taken.
local POSE_FRAMES = 60

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
SurrenderTest.autostartScenario = scenario
SurrenderTest.autostartSeed = 7

function SurrenderTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("SurrenderTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("SurrenderTest: FAILED: " .. what, ...)
    end
    return ok
end

---Takes a picture of what is on screen, once by its name; the step waits for it.
---@param name string
---@return boolean taken True without a folder for them too
function SurrenderTest:picture(name)
    self.pictured = self.pictured or {}
    if not SHOTS or self.pictured[name] then return true end
    if self.posing ~= name then self.posing, self.poseFrames = name, POSE_FRAMES end
    return false
end

function SurrenderTest:captureTick()
    if not self.posing then return end
    self.poseFrames = self.poseFrames - 1
    if self.poseFrames > 0 then return end
    self:captureSave(string.format("%s/%s.png", SHOTS, self.posing))
    self.pictured[self.posing], self.posing = true, nil
end

function SurrenderTest:onInit()
    if SHOTS then self.captureMode = true end
    Game.onInit(self)
end

function SurrenderTest:finish()
    self.done = true
    LawSystem.offence = nil
    Log.Info("SurrenderTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function now() return MarketplaceSystem:now() end

---@param at Position
---@param dx number Metres
---@param dy number|nil
local function off(at, dx, dy)
    local metre = ScaleConfig:toGameUnits(1, "starSystem")
    return Position(at.x + dx * metre, at.y + (dy or 0) * metre, at.z)
end

---@param step string
function SurrenderTest:go(step)
    self.step, self.since = step, now()
    Log.Info("SurrenderTest: %s", step)
end

---Whether a step has run out of time; ends the test then.
function SurrenderTest:late(what)
    if now() - self.since <= STEP_S then return false end
    self:check(false, "%s within %d s", what, STEP_S)
    self:finish()
    return true
end

function SurrenderTest:move(ship, at)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Puts the player's ship some metres from a place, looking at it.
---@param at Position
---@param metres number
function SurrenderTest:stand(at, metres)
    local from = off(at, -metres, metres * 0.1)
    self:move(self.playerShip, from)
    local ahead = Vec3f(at.x - from.x, at.y - from.y, at.z - from.z):normalize()
    self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setRot(Quat.FromLook(ahead, Vec3f(0, 1, 0)))
end

---@param ship Entity
---@param share number
local function setHull(ship, share)
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(HULL)
    health:setCurrentHealth(HULL * share)
end

---A ship at a place of its own, `y` metres off, with cargo, and the player 2 km from it.
function SurrenderTest:spawn(kind, owner, y)
    self.at = off(self.home, 0, y)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, owner = owner, position = self.at })
    setHull(ship, 1)
    self:stand(self.at, 2000)
    InventoryManager:add(ship:get(Economy.Inventory), Items.RawMaterials.IronOre.id, CARGO)
    return ship
end

---Sets a captain's manner (nil: plain) and the ship's hull, holds it where it was made, and has it hit by
---`attacker`. False until its captain is there, waits under an order, and the ship flies in the scene.
function SurrenderTest:beat(ship, share, attacker, manner)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return false end
    -- Or it is off to work, and asleep, before the camera is there.
    if not agent.command then AgentCommands:issue(ship, agent, "hold") end
    if DormantShips:isDormant(ship) then return false end
    local person = PeopleManager:commanderOf(ship):get(People.Person)
    for _, trait in ipairs({ "aggression", "caution", "discipline" }) do
        person:setTrait(trait, trait == manner and 1 or TraitDefs.traits[trait].mean)
    end
    setHull(ship, share)
    self:move(ship, self.at)
    DamageEvents:report(ship.id, attacker, 10)
    return true
end

local function cargoOf(ship)
    return InventoryManager:count(ship:get(Economy.Inventory), Items.RawMaterials.IronOre.id)
end

---What the player can say now, asked at once.
local function offer()
    PlayerCalls.lookAt = 0
    return PlayerCalls:current(PlayerManager:getShip())
end

function SurrenderTest:offended(crime)
    for _, offence in ipairs(self.offences) do
        if offence.crime == crime then return offence end
    end
    return nil
end

---The player hits a ship, picks it as their target and demands what it has. True once they have.
function SurrenderTest:demand(ship, share, manner)
    if self.demanded == ship then
        -- One that broke off patches its hull (`CombatTacticsSystem`), as nothing really hits it here.
        local surrender = SurrenderSystem.byShip[ship.id]
        if surrender and surrender.stage == "asked" then setHull(ship, share) end
        return true
    end
    if self.beatenShip ~= ship then
        if not self:beat(ship, share, self.playerShip, manner) then return false end
        self.beatenShip = ship
    end
    -- Its captain flies on meanwhile, and a ship asleep is no target.
    self:move(ship, self.at)
    if not PlayerAim:pick(ship) then return false end
    if not self:picture("demand-" .. self.step) then return false end
    self.offences = {}
    local call = offer()
    local line = PlayerCalls:status("J")
    self:check(call ~= nil and call.id == "demand" and PlayerCalls:press(), "the player can demand: %s (docking %s)",
        line, tostring(DockingSystem:phaseOf(ship)))
    self.demanded = ship
    return true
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
    setHull(self.playerShip, 1)
    self.offences = {}
    LawSystem.offence = function(law, crime, attacker, victim, silent)
        self.offences[#self.offences + 1] = { crime = crime, victim = victim.id, silent = silent }
        return getmetatable(law).__index.offence(law, crime, attacker, victim, silent)
    end
    self.ship = self:spawn("Hauler", self.entry.leader, 0)
    self:go("cargo")
end

function steps.cargo(self)
    if not self:demand(self.ship, 0.55, "caution") then return self:late("the trader has a captain") end
    local surrender = SurrenderSystem.byShip[self.ship.id]
    if surrender and surrender.stage ~= "free" then return self:late("the trader hands its cargo over") end
    self:check(surrender ~= nil and surrender.what == "cargo" and cargoOf(self.ship) == 0,
        "the trader drops its cargo (%d left)", cargoOf(self.ship))
    self:check(surrender ~= nil and surrender.canister ~= nil and Registry:hasEntity(surrender.canister),
        "in a canister")
    self:check(self:offended("theft") ~= nil, "it is a theft")
    self:check(FactionManager:inTruce(self.ship.id) and not FactionManager:engages(self.marauders, self.ship),
        "and it is left alone, by marauders too")
    self:check(PeopleManager:commandOf(self.ship, Economy.EconomyAgent).command == nil, "free to go")
    self:check(offer() == nil or offer().id ~= "demand", "it isn't asked again at once")
    self.ship = self:spawn("Fighter", self.entry.leader, 1e6)
    self:go("refuse")
end

function steps.refuse(self)
    if not self:demand(self.ship, 0.95, "aggression") then return self:late("the warship has a captain") end
    if not self.fleetSeen then
        self.fleetSeen = true
        local commands = AdmiralSystem.commands
        self:check(SurrenderSystem:canGiveUp(self.ship), "a captain on their own could give up")
        AdmiralSystem.commands = { { admiral = { ships = { [self.ship.id] = 1 } } } }
        self:check(not SurrenderSystem:canGiveUp(self.ship), "one of a war fleet doesn't")
        AdmiralSystem.commands = commands
    end
    if SurrenderSystem.byShip[self.ship.id] then return self:late("the warship answers") end
    self:check(not FactionManager:inTruce(self.ship.id) and cargoOf(self.ship) == CARGO,
        "a warship as good as whole refuses")
    self.ship = self:spawn("Fighter", self.marauders, 2e6)
    self:go("prize")
end

function steps.prize(self)
    if not self:demand(self.ship, 0.14) then return self:late("the marauder has a captain") end
    local surrender = SurrenderSystem.byShip[self.ship.id]
    if surrender and surrender.stage == "asked" then return self:late("the marauder answers") end
    local battery = DormantShips:batteryOf(self.ship)
    if not self.near then
        if not self.yielded then
            self.yielded = self:check(surrender ~= nil and surrender.what == "ship" and surrender.stage == "waiting",
                "a marauder gives up its ship")
        end
        if not self.yielded or not surrender then return self:finish() end
        -- It comes to a stop first.
        if now() - surrender.since < SurrenderSystem.stopS then return end
        self.near = true
        self:check(battery ~= nil and battery.team == FactionManager.TRUCE_TEAM, "its guns are silent")
        self:check(offer() == nil or offer().id ~= "takeOver", "from 2 km away it can't be taken over")
        self:stand(EntityPosition.Get(self.ship), 300)
    end
    if not self:picture("take-over") then return end
    local call = offer()
    self:check(call ~= nil and call.id == "takeOver" and PlayerCalls:press(), "from 300 m it can")
    self:check(PlayerFleet:owns(self.ship) and PlayerFleet:commandOf(self.ship) == "follow",
        "it is the player's, and follows them")
    self:check(battery ~= nil and battery.team == FactionManager.PLAYER_FLEET_TEAM, "its guns are the player's")
    self:check(self:offended("piracy") == nil, "taking a marauder's ship is no crime")
    self.prize = self.ship
    self:go("captured")
end

function steps.captured(self)
    if not self:picture("captured") then return end
    self.ship = self:spawn("Hauler", self.entry.leader, 3e6)
    self:go("piracy")
end

function steps.piracy(self)
    if not self:beat(self.ship, 0.1, self.playerShip) then return self:late("the trader has a captain") end
    self.offences = {}
    -- It gives up at the hit; here once more, with its owner wanted.
    SurrenderSystem:remove(SurrenderSystem.byShip[self.ship.id])
    LawSystem.isWanted = function() return true end
    local surrender = SurrenderSystem:giveUp(self.ship, self.playerShip)
    LawSystem.isWanted = nil
    if not self:check(surrender ~= nil and surrender.what == "ship", "the trader gives up its ship") then
        return self:finish()
    end
    self:check(not surrender.crime, "taking a wanted owner's ship is no crime")
    SurrenderSystem:remove(surrender)
    -- The player has no faction, so only marauders are their enemies.
    surrender = SurrenderSystem:giveUp(self.ship, self.playerShip)
    self:check(surrender ~= nil and surrender.crime == true, "taking anyone else's is")
    self:move(self.playerShip, off(EntityPosition.Get(self.ship), 0, 300))
    self:check(SurrenderSystem:capture(self.ship, self.playerShip), "the player takes it over")
    local offence = self:offended("piracy")
    self:check(offence ~= nil and offence.silent == true, "it is piracy, and the ship itself can't report it")
    self.ship = self:spawn("Hauler", nil, 4e6)
    self.raider = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = self.marauders, position = off(self.at, 3000) })
    self:go("unasked")
end

function steps.unasked(self)
    if not self.beaten then
        self.beaten = PeopleManager:commandOf(self.raider, Economy.EconomyAgent) ~= nil
            and not DormantShips:isDormant(self.raider) and self:beat(self.ship, 0.1, self.raider, "caution")
        if not self.beaten then return self:late("both have captains") end
        local surrender = SurrenderSystem.byShip[self.ship.id]
        self:check(surrender ~= nil and surrender.stage == "waiting", "a nervous trader gives up unasked")
    end
    if SurrenderSystem.byShip[self.ship.id] then return self:late("the marauder takes the ship over") end
    self:check(FactionManager:factionOf(self.ship) == self.marauders, "the ship is the marauders' now")
    setHull(self.playerShip, 0.5)
    InventoryManager:add(self.playerShip:get(Economy.Inventory), Items.RawMaterials.IronOre.id, CARGO)
    self.at = off(self.home, 0, 5e6)
    self:move(self.playerShip, self.at)
    self:move(self.raider, off(self.at, 2000))
    self:go("ignored")
end

function steps.ignored(self)
    if not self.asked then
        DamageEvents:report(self.playerShip.id, self.raider, 10)
        local asked = SurrenderSystem.byShip[self.playerShip.id]
        if not asked then return self:late("the marauder demands from the player") end
        self.asked = true
        local call = offer()
        self:check(asked.what == "cargo" and call ~= nil and call.id == "giveUp", "a marauder demands: %s",
            PlayerCalls:status("J"))
        self:check(FactionManager:inTruce(self.playerShip.id), "and holds its fire until the answer")
        return
    end
    if SurrenderSystem.byShip[self.playerShip.id] then
        self:picture("give-in")
        return self:late("the demand lapses")
    end
    self:check(cargoOf(self.playerShip) == CARGO and not FactionManager:inTruce(self.playerShip.id),
        "ignored, it is a refusal")
    SurrenderSystem.askAt, SurrenderSystem.lookAt = {}, {}
    self:go("paid")
end

function steps.paid(self)
    if not SurrenderSystem.byShip[self.playerShip.id] then
        DamageEvents:report(self.playerShip.id, self.raider, 10)
        return self:late("the marauder demands again")
    end
    self:check(offer() ~= nil and PlayerCalls:press(), "the player gives in")
    local surrender = SurrenderSystem.byShip[self.playerShip.id]
    self:check(cargoOf(self.playerShip) == 0 and surrender ~= nil and surrender.stage == "free",
        "the cargo is gone and the player free")
    self:check(FactionManager:inTruce(self.playerShip.id), "and let go")
    local control = self.playerShip:get(ConstructComponents.WeaponControl)
    if self:check(control ~= nil, "the player's ship is armed") then
        control:setTriggerHeld(true)
        SurrenderSystem:watchTrigger(now())
        self:check(FactionManager:inTruce(self.playerShip.id), "a finger still on the trigger breaks nothing")
        SurrenderSystem:watchTrigger(now() + SurrenderSystem.triggerS + 1)
        self:check(not FactionManager:inTruce(self.playerShip.id), "firing on does")
        control:setTriggerHeld(false)
    end
    -- Under truce the player could demand nothing.
    SurrenderSystem:remove(SurrenderSystem.byShip[self.playerShip.id])
    self.ship = self:spawn("Hauler", self.entry.leader, 6e6)
    self:go("before")
end

function steps.before(self)
    if not self:beat(self.ship, 0.1, self.playerShip) then return self:late("the last trader has a captain") end
    local surrender = SurrenderSystem.byShip[self.ship.id] or SurrenderSystem:giveUp(self.ship, self.playerShip)
    if not surrender then return self:late("the last trader gives up") end
    self.name = self.ship:get(NameComponent):getName()
    self.prizeName = self.prize:get(NameComponent):getName()
    self:go("saving")
end

function steps.saving() end

function steps.loaded(self)
    -- A moment for the systems to take the loaded world up.
    if now() - self.since < 2 then return end
    local player, waiting = PlayerManager:getPlayer(), nil
    for _, surrender in ipairs(SurrenderSystem.list) do
        if surrender.stage == "waiting" and surrender.owner == player.id then waiting = surrender end
    end
    if not self:check(waiting ~= nil, "a ship still waits to be taken over") then return self:finish() end
    self.ship = Registry:alive(waiting.ship)
    local agent = PeopleManager:commandOf(self.ship, Economy.EconomyAgent)
    self:check(self.ship:get(NameComponent):getName() == self.name and FactionManager:inTruce(self.ship.id)
        and self.ship:get(ConstructComponents.Targetable):getTeam() == FactionManager.TRUCE_TEAM,
        "the same one, under truce")
    self:check(agent ~= nil and agent.command == "hold" and agent.commandHoldsFire == true, "and holds")
    local found
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.name == self.prizeName and PlayerFleet:owns(entry.entity) then found = entry end
    end
    self:check(found ~= nil and found.builtBy == Enums.FactionType.Marauders,
        "the captured ship is still the player's, as the marauders built it")
    if not found then return self:finish() end
    self.prize = found.entity
    self:go("broken")
end

function steps.broken(self)
    if now() - self.since < SurrenderSystem.settleS + 1 then return end
    for _ = 1, SurrenderSystem.strayHits do DamageEvents:report(self.ship.id, self.playerShip, 10) end
    self:check(FactionManager:inTruce(self.ship.id), "a few stray hits break no truce")
    DamageEvents:report(self.ship.id, self.playerShip, 10)
    self:check(not FactionManager:inTruce(self.ship.id) and SurrenderSystem.byShip[self.ship.id] == nil,
        "one more does")
    self:check(not SurrenderSystem:trusted(self.playerShip, self.ship), "and that ship gives up to the player no more")
    self:check(SurrenderSystem:trusted(self.playerShip, self.prize), "but another still would")
    self:finish()
end

function SurrenderTest:restoreSave(save)
    Game.restoreSave(self, save)
    self.loaded = true
end

---Saves and loads the way the menus do, through the frame loop.
function SurrenderTest:onInput(data)
    Game.onInput(self, data)
    if self.done or self.step ~= "saving" then return end
    if not self.savingBegan then
        self.savingBegan = true
        self:check(self:saveGame(SLOT, { name = "SurrenderTest" }), "the game starts saving")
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

function SurrenderTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.saveJob or self.historyTimelapse then return end
    steps[self.step or "start"](self)
end

return SurrenderTest
