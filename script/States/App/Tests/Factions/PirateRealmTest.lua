-- Pirate realms in the live game (#884 step L10; `PirateRealmSystem`, `GalaxyGates`, doc/script/law.md):
-- starts the Galaxy scenario with a history, has a pirate realm rise in a system behind a gate, and goes
-- there and back. Checks that:
-- - the gate into its space asks a toll on the action line, which goes from the player to the realm, and other
--   gates are free, and coming out of its gate the toll for going straight back is on the line too;
-- - its live faction are marauders with a den, whose law covers its space, and it hails the player, who is
--   offered its protection on the action line;
-- - with LTHEORY_REALM_SHOTS=<dir>, both lines and the den are shot, and the player docks there for its
--   Factions screen;
-- - an armed ship of the player's that a raider shoots first fires back without a crime;
-- - its raider robs a hauler of the player's that has no pass;
-- - once the player has paid at its den, the raider leaves the hauler alone and may demand nothing of it, also
--   after a save and a load;
-- - while a pass runs, the realm's guns hold their fire on the player's ships, and take them again after;
-- - a faction here buys a pass when raids would cost it more, and its convoys are left alone;
-- - an attack order of the player's on the realm ends their pass, so that both sides fire; one on another
--   side keeps it;
-- - a murder of one of its ships in its space makes the player wanted there;
-- - back home, the pass still runs in its books, and spares no one outside its space.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/PirateRealmTest
local Scenarios = require('Config.Scenarios')
local PirateRealmConfig = require('Config.Economy.PirateRealmConfig')
local LawlessnessConfig = require('Config.Economy.LawlessnessConfig')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local Factions = require('Modules.Factions.Components')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local LawSystem = require('Modules.Factions.Systems.LawSystem')
local PirateRealmSystem = require('Modules.Factions.Systems.PirateRealmSystem')
local ConvoyRaiders = require('Modules.Convoys.Managers.ConvoyRaiders')
local SurrenderSystem = require('Modules.Factions.Systems.SurrenderSystem')
local PlayerActions = require('Modules.Player.Managers.PlayerActions')
local PlayerCalls = require('Modules.Player.Managers.PlayerCalls')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local PlayerFleet = require('Modules.Player.Managers.PlayerFleet')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local PlayerFaction = require('Modules.Player.Managers.PlayerFaction')
local GateManager = require('Modules.Travel.Managers.GateManager')
local GateEntrySystem = require('Modules.Travel.Systems.GateEntrySystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local Order = require('Shared.History.Civ.OrderProcess')
local LawLedger = require('Shared.Law.LawLedger')
local Items = require('Shared.Registries.Items')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local GameSave = require('States.GameSave')
local JumpWatch = require('States.App.Tests.Support.JumpWatch')
local Game = require('States.App.LTheoryRedux')

---@class PirateRealmTest: LimitTheoryRedux
local PirateRealmTest = Subclass("PirateRealmTest", Game)

-- Where the pictures go, if anywhere, and the frames docking and the screen may take.
local SHOTS = os.getenv('LTHEORY_REALM_SHOTS')
local DOCK_FRAMES, SCREEN_FRAMES = 1800, 40
-- Frames the camera and the HUD get before a picture is taken, and how far before the gate its toll is seen
-- (mouth radii).
local POSE_FRAMES, TOLL_AT = 90, 6

-- Economy seconds a step may take, and that the raider is watched sparing the hauler.
local STEP_S, SPARE_S = 120, 25
local SLOT = "test-pirate-realm"
local CARGO = 40
-- Another faction's stations in the realm's space.
local GUEST_STATIONS = 4
-- How far from the player's ship the raid is, metres: an armed player close by drives raiders off.
local RAID_M = 30e3

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
PirateRealmTest.autostartScenario = scenario
PirateRealmTest.autostartSeed = 7

function PirateRealmTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("PirateRealmTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("PirateRealmTest: FAILED: " .. what, ...)
    end
    return ok
end

function PirateRealmTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    -- The cards the player is shown, by kind.
    self.notices, self.pictured = {}, {}
    local notify = PlayerFaction.notify
    PlayerFaction.notify = function(faction, kind, ...)
        self.notices[kind] = (self.notices[kind] or 0) + 1
        return notify(faction, kind, ...)
    end
end

function PirateRealmTest:finish()
    if self.done then return end
    self.done = true
    Log.Info("PirateRealmTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PirateRealmTest:go(step)
    Log.Info("PirateRealmTest: step %s", step)
    self.step, self.stepStart = step, MarketplaceSystem:now()
end

function PirateRealmTest:elapsed()
    local now = MarketplaceSystem:now()
    return now - (self.stepStart or now)
end

---Flies through the gate to a system, as crossing its mouth does, and goes on at `step` once there.
function PirateRealmTest:cross(to, step)
    self.heading = to
    GateEntrySystem:enter(to)
    if not self:check(self.loadJob ~= nil, "the gate to %d opens", to) then return self:finish() end
    self:go(step)
end

local function credits() return AccountManager:balanceOf(PlayerManager:getPlayer()) end

---The player's row in the pirate realm's books.
function PirateRealmTest:row() return LawSystem:rowOf("player", self.realm) end

---Whether the realm's guns and ships would go for a ship of the player's now.
---@param ship Entity
function PirateRealmTest:targets(ship)
    local realm = LawSystem:realmEntry(self.realm).entity
    local team = realm:get(Factions.Faction):getTeam()
    return FactionManager:teamsHostile(team, FactionManager:teamOf(ship)) and FactionManager:engages(realm, ship)
end

---@param entity Entity
---@return RigidBody
local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end

---Puts the player's ship at a place, still, looking at another.
---@param at Position
---@param toward Position
function PirateRealmTest:pose(at, toward)
    local body = bodyOf(self.playerShip)
    body:setPos(at)
    body:setRot(Quat.FromLookUp(Vec3f(toward.x - at.x, toward.y - at.y, toward.z - at.z):normalize(), Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Whether the picture `name` is taken, or none is wanted; asks for it at first.
---@param name string
---@return boolean
function PirateRealmTest:shot(name)
    if not SHOTS or self.pictured[name] then return true end
    if self.posing ~= name then self.posing, self.poseFrames = name, POSE_FRAMES end
    return false
end

---A point `m` metres to the side of the player's ship.
function PirateRealmTest:beside(m, up)
    local p = bodyOf(self.playerShip):getPos()
    return Position(p.x + ScaleConfig:toGameUnits(m, "starSystem"),
        p.y + ScaleConfig:toGameUnits(up or 0, "starSystem"), p.z)
end

---The step at the start: a pirate realm in a system behind a gate, and its toll.
function PirateRealmTest:prepare()
    local model = LiveHistory:model()
    self.home = self.galaxySystem
    for toward in pairs(self.gates or {}) do
        if self:canSwitchSystem(toward) and (not self.wild or toward < self.wild) then self.wild = toward end
    end
    if not self:check(self.wild ~= nil, "a system lies behind a gate") then return self:finish() end
    -- Its holder leaves it, and a haven there grows into a pirate realm that takes the stations.
    local wild = model.systems[self.wild]
    if wild.owner then model:release(wild, wild.owner) end
    model:process("order"):freehold(model, wild)
    self.realm = wild.owner
    -- The start system's holder keeps a foothold there, to trade among the pirates.
    local guest = model.systems[self.home].owner
    if guest then model:settle(wild, model.factions[guest], GUEST_STATIONS) end
    self:check(Order.isFreehold(model.factions[self.realm]), "%s's is a pirate realm now (%d stations)",
        tostring(wild.name), math.floor(model:holding(wild, self.realm).stations))
    -- The gates drawn before the realm rose ask its toll all the same.
    local gates = GateManager:gatesOf(self.galaxy, model)
    local toll, owner = gates:tollOf(self.home, self.wild)
    self:check(toll >= PirateRealmConfig.gateToll and owner == self.realm, "its gate asks a toll (%d cr)", toll)
    self:check(gates:tollOf(self.wild, self.home) == toll, "the same both ways")
    local free = true
    for _, gate in ipairs(gates.list) do
        local asked, to = gates:tollOf(gate.system, gate.toward)
        free = free and (asked == 0 or Order.isFreehold(model.factions[to]))
    end
    self:check(free, "the gates of other realms are free")
    PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(1000000)
    self.toll = toll
    self:go("toll")
end

---The step before the gate: its toll on the action line, then through it.
function PirateRealmTest:payToll()
    local gate, toll = self.gates[self.wild], self.toll
    self:pose(GateManager:pointOnAxis(gate, TOLL_AT), (GateManager:frameOf(gate)))
    local action = GateEntrySystem:action()
    if not action or not self:shot("toll") then return end
    local line = PlayerActions:current(self.playerShip)
    self:check(line ~= nil and line.id == "payToll" and line.value == string.format("%d cr", toll),
        "the action line says so: '%s %s'", line and tostring(line.text) or "", line and tostring(line.value) or "")
    local model = LiveHistory:model()
    self.purse = credits()
    local faction = model.factions[self.realm]
    local treasury = faction.treasury
    self:cross(self.wild, "arrive")
    self:check(self.purse - credits() == toll, "crossing costs it (%d cr)", self.purse - credits())
    self:check(math.abs(faction.treasury - treasury - toll) < 0.01,
        "and the realm, which is not here, has it in its treasury (%.2f cr more)", faction.treasury - treasury)
end

function PirateRealmTest:arrive()
    local entry = LawSystem:realmEntry(self.realm)
    if not entry then
        self:check(false, "the realm is in its system")
        return self:finish()
    end
    if not self.hailed then
        self.hailed = true
        self:check(FactionManager:isMarauders(entry.entity), "its live faction are marauders")
        self:check(PirateRealmSystem.realm == entry.entity.id, "it governs its space")
        self:check(LawSystem:lawOfRealm(self.realm).enforces == "realm", "its law covers its realm")
        self:check((self.notices.hail or 0) == 1, "it hails the player")
        PlayerCalls.lookAt = 0
        local call = PlayerCalls:current(self.playerShip)
        self:check(call ~= nil and call.id == "payProtection", "and its protection is offered over the radio: %s",
            PlayerCalls:status("J"))
    end
    if not self:shot("hail") then return end
    if not self.den then
        for _, station in ipairs(entry.stations) do
            if Registry:hasEntity(station) and station:get(Economy.Fence) then self.den = station end
        end
        self:check(self.den ~= nil, "it has a den")
    end
    local health = self.playerShip:get(CoreComponents.Health)
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
    if SHOTS and self.den then
        local body = bodyOf(self.den)
        local p, r = body:getPos(), body:getBoundingRadius()
        -- From the star's side, so it is lit, and above the ship in the picture.
        local star = self.starEntity:get(PhysicsComponents.Transform):getPos()
        local d = Vec3f(star.x - p.x, 0, star.z - p.z):normalize()
        self:pose(Position(p.x + d.x * r * 3, p.y - r * 0.3, p.z + d.z * r * 3), Position(p.x, p.y - r * 0.8, p.z))
        if not self:shot("den") then return end
        self.frames = 0
        return self:go("dock")
    end
    self:setRaid()
end

function PirateRealmTest:captureTick()
    if self.posing then
        self.poseFrames = self.poseFrames - 1
        if self.poseFrames <= 0 then
            self:captureSave(string.format("%s/realm-%s.png", SHOTS, self.posing))
            self.pictured[self.posing], self.posing = true, nil
        end
        return
    end
    if not self.shotPending then return end
    self:captureSave(string.format("%s/realm-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

---Docks at the den, shoots what it offers on the Factions screen, and leaves for the raid.
function PirateRealmTest:dockAndShoot()
    self.frames = self.frames + 1
    if self.step == "dock" then
        if PlayerDockingSystem:isDocked() then
            self:check(true, "the player docks at its den")
            DockedScreen.show("Factions")
            self.frames = 0
            self:go("shot")
        elseif PlayerDockingSystem.inReach == self.den and not PlayerDockingSystem.docking then
            PlayerDockingSystem:dock()
        elseif self.frames > DOCK_FRAMES then
            self:check(false, "the player docks at its den")
            self:setRaid()
        end
    elseif self.frames == SCREEN_FRAMES then
        self.shotPending = "protection"
    elseif self.frames > SCREEN_FRAMES * 2 then
        PlayerDockingSystem:undock()
        self:setRaid()
    end
end

---A raider shoots an armed ship of the player's first: its fire back is no crime, one at a ship of the
---realm's that did nothing still is. The ships are made far from where the raid is staged, and destroyed.
function PirateRealmTest:defend()
    local entry = LawSystem:realmEntry(self.realm)
    local person = PlayerManager:getPlayer()
    local function fighter(owner, m)
        return SpawnerSystem:spawnAgent({ kind = "Fighter", owner = owner, economy = false,
            position = self:beside(m, 10 * RAID_M) })
    end
    local guard, shooter, other = fighter(person, 2000), fighter(entry.leader, 2500), fighter(entry.leader, 3000)
    DamageEvents:report(guard.id, shooter, 5)
    self:check(FactionManager:defends(guard, shooter) and not LawSystem:isCrime(guard, shooter),
        "an armed ship a raider shot first may fire back: no crime")
    self:check(LawSystem:isCrime(guard, other), "a shot at one that did nothing is")
    for _, ship in ipairs({ guard, shooter, other }) do ship:get(CoreComponents.Health):setCurrentHealth(0) end
end

---Sets the raid, off from the player's ship.
function PirateRealmTest:setRaid()
    self:defend()
    local entry = LawSystem:realmEntry(self.realm)
    -- A hauler of the player's with cargo, and a raider of the realm's near it.
    self.hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = PlayerManager:getPlayer(),
        position = self:beside(1500, RAID_M) })
    -- One raider can't hold a ship that has a travel drive (`HoldUp`).
    self.hauler:remove(ConstructComponents.TravelDrive)
    self.raider = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = entry.leader, economy = false,
        position = self:beside(2500, RAID_M) })
    self.raider:add(Factions.CombatAgent(Enums.CombatTask.Raid, {}))
    self:fillHold()
    self:go("raid")
end

---Fills the hauler's hold again.
function PirateRealmTest:fillHold()
    local item = Items.RefinedMaterials.Steel.id
    self.item = item
    local hold = self.hauler:get(Economy.Inventory)
    InventoryManager:add(hold, item, CARGO - InventoryManager:count(hold, item))
    self.cargo = InventoryManager:count(hold, item)
end

---Keeps the hauler where it is, and the raider within its reach and ready to raid.
function PirateRealmTest:stage()
    local People = require("Modules.People.Managers.PeopleManager")
    local agent = People:commandOf(self.hauler, Economy.EconomyAgent)
    if not agent then return false end
    bodyOf(self.hauler):setPos(self:beside(1500, RAID_M))
    local combat = self.raider:get(Factions.CombatAgent)
    if not combat then return false end
    combat.cooldownUntil = nil
    local a, b = bodyOf(self.raider):getPos(), bodyOf(self.hauler):getPos()
    if a:distance(b) > ScaleConfig:toGameUnits(2500, "starSystem") then
        bodyOf(self.raider):setPos(self:beside(2500, RAID_M))
    end
    return true
end

function PirateRealmTest:cargoLeft()
    return InventoryManager:count(self.hauler:get(Economy.Inventory), self.item)
end

function PirateRealmTest:pay()
    self:check(PirateRealmSystem:offerAt(self.den) ~= nil and PirateRealmSystem:offerAt(self.den).left == nil,
        "its den offers protection")
    self:check(self:targets(self.hauler), "without a pass its guns take the player's ships")
    local before = credits()
    local till, why = PirateRealmSystem:buyPass(self.den)
    self:check(till ~= nil and before - credits() == PirateRealmConfig.passFee, "the player pays %d cr for it (%s)",
        before - credits(), tostring(why))
    self:check(self:row() ~= nil and self:row().flags.protectedUntil == till, "the pass is in its books")
    self:check(not self:targets(self.hauler), "with it they hold their fire")
    -- A pass that has run out leaves the ship a target again.
    self:row().flags.protectedUntil = MarketplaceSystem:now() - 1
    PirateRealmSystem:refresh()
    self:check(self:targets(self.hauler), "once it has run out they take it again")
    self:row().flags.protectedUntil = till
    PirateRealmSystem:refresh()
    self:fillHold()
    self.next = "save"
    self:go("spared")
end

---A faction here with trade to lose buys its own pass.
function PirateRealmTest:factionsPay()
    local entry
    for _, other in ipairs(SpawnerSystem.factions) do
        if other.history and other.history ~= self.realm and not FactionManager:isMarauders(other.entity) then
            entry = entry or other
        end
    end
    if not entry then
        Log.Info("PirateRealmTest: no other faction is here; its pass is left out")
        return
    end
    local account = AccountManager:accountOf(entry.leader)
    local rate = 2 * PirateRealmConfig.passFee / (PirateRealmConfig.passS * LawlessnessConfig.lossShare)
    AccountManager:deposit(account, rate * AccountManager.earningsS + PirateRealmConfig.passFee * 10, "income")
    PirateRealmSystem.passes[entry.entity.id] = nil
    PirateRealmSystem:sellToFactions()
    self:check((PirateRealmSystem.passes[entry.entity.id] or 0) > MarketplaceSystem:now(),
        "a faction with trade to lose pays for its own")
    local raided = false
    for _, band in ipairs(ConvoyRaiders.bands(entry.entity)) do
        raided = raided or band.faction == LawSystem:realmEntry(self.realm).entity
    end
    self:check(not raided, "and the realm sends no raiders after its convoys")
end

---A ship of the player's for the attack orders, far from the raid; its captain comes a tick later.
function PirateRealmTest:setOrders()
    self.ordered = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = PlayerManager:getPlayer(),
        position = self:beside(2000, 10 * RAID_M) })
    self:go("orders")
end

---The pass holds an independent player's ship. Then the player, with a faction of their own for this, orders a
---ship of theirs to attack another side, then
---the realm: only the second ends the pass. The pass is put back as it was.
function PirateRealmTest:attackOrders()
    local person = PlayerManager:getPlayer()
    local realm = LawSystem:realmEntry(self.realm)
    local team = realm.entity:get(Factions.Faction):getTeam()
    local band = FactionManager:create({ type = Enums.FactionType.Marauders, name = "PirateRealmTest band" })
    local chief = FactionManager:createMember(band, "PirateRealmTest chief")
    local function fighter(owner, m)
        return SpawnerSystem:spawnAgent({ kind = "Fighter", owner = owner, economy = false,
            position = self:beside(m, 10 * RAID_M) })
    end
    local ship, other, foe = self.ordered, fighter(chief, 2500), fighter(realm.leader, 3000)
    self:check(AgentCommands:canTake(ship, "attack", foe) == "at truce" and not FactionManager:engages(nil, foe, ship),
        "an independent player's ship is held by the pass too, and picks no ship of the realm's")
    local own = FactionManager:create({ type = Enums.FactionType.Player, name = "PirateRealmTest's own" })
    person:add(Factions.FactionMembership(own.id))
    FactionManager:enlistAll(person)
    PirateRealmSystem:refresh()
    local till = self:row().flags.protectedUntil
    self:check(AgentCommands:canTake(ship, "attack", foe) == "at truce" and not self:targets(ship),
        "the pass holds the player's ship and the realm's apart")
    local result = PlayerFleet:command({ ship }, "attack", other)
    self:check(#result.ordered == 1 and self:row().flags.protectedUntil == till and not self:targets(ship),
        "an attack order on another side is taken and keeps the pass: %s", tostring(result.ack))
    self:check(PlayerFleet:passNote("attack", foe) ~= nil, "one on the realm says it ends the pass")
    result = PlayerFleet:command({ ship }, "attack", foe)
    self:check(#result.ordered == 1 and result.ack:find("ends your pass", 1, true) ~= nil,
        "it is taken, and says so: %s", tostring(result.ack))
    self:check(self:row().flags.protectedUntil == nil and PirateRealmSystem:playerPass() == nil, "the pass is gone")
    self:check(self:targets(ship) and FactionManager:teamsHostile(FactionManager:teamOf(ship), team)
        and FactionManager:engages(FactionManager:factionOf(ship), foe), "and both sides are hostile")
    for _, made in ipairs({ ship, other, foe }) do made:get(CoreComponents.Health):setCurrentHealth(0) end
    person:remove(Factions.FactionMembership)
    FactionManager:enlistAll(person)
    self:row().flags.protectedUntil = till
    PirateRealmSystem:refresh()
end

---The player destroys one of its ships beside another, which tells.
function PirateRealmTest:murder()
    local entry = LawSystem:realmEntry(self.realm)
    self.victim = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = entry.leader, economy = false,
        position = self:beside(2500, RAID_M + 500) })
    self:go("murder")
end

function PirateRealmTest:onInput(data)
    Game.onInput(self, data)
    self.jumpWatch = self.jumpWatch or JumpWatch()
    self.jumpWatch:look(self.loadJob)
    if not self.done and not self.loadJob and (self.step == "dock" or self.step == "shot") then self:dockAndShoot() end
    if self.done or self.step ~= "save" then return end
    if not self.saveStarted then
        self.saveStarted = true
        self.saved = { hauler = self.hauler.id, till = self:row().flags.protectedUntil }
        self:check(self:saveGame(SLOT, { name = "PirateRealmTest", quiet = true }), "the game starts saving")
    elseif not self.saveJob and not self.loadStarted then
        self.loadStarted = true
        self:check(self:loadGame(GameSave.path(SLOT)), "the save starts loading")
        self.loading = self.loadJob
    elseif self.loadStarted and self.loading and self.loading.done and not self.loadJob then
        self:check(self.loading.ok == true, "the save loaded (%s)", tostring(self.loadError))
        if not self.loading.ok then return self:finish() end
        self:go("loaded")
    end
end

---After a load: the pass, and the hauler and the raider again (the entities are new).
function PirateRealmTest:loaded()
    PirateRealmSystem:refresh()
    local row = self:row()
    self:check(row ~= nil and row.flags.protectedUntil == self.saved.till and PirateRealmSystem:playerPass() ~= nil,
        "a save and a load keep the pass")
    self:check((self.notices.hail or 0) == 1, "and the realm does not hail again")
    local entry = LawSystem:realmEntry(self.realm)
    self.hauler, self.raider = nil, nil
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        local ship = agent.entity
        if Registry:hasEntity(ship) then
            local owner = ship:get(Economy.Ownership):getOwner()
            if owner == PlayerManager:getPlayer().id and agent.kind == "Hauler" then self.hauler = ship end
            if owner == entry.leader.id and ship:get(Factions.CombatAgent)
                and ship:get(Factions.CombatAgent):getTask() == Enums.CombatTask.Raid then
                self.raider = self.raider or ship
            end
        end
    end
    if not self:check(self.hauler ~= nil and self.raider ~= nil, "the hauler and a raider are there again") then
        return self:finish()
    end
    self:factionsPay()
    self:fillHold()
    self.next = "murder"
    self:go("spared")
end

function PirateRealmTest:checkMurder()
    self:stage()
    if self.victim then
        if self:elapsed() < 2 then return end
        DamageEvents:report(self.victim.id, self.playerShip, 5)
        self.victim:get(CoreComponents.Health):setCurrentHealth(0)
        self.victim = nil
        return
    end
    local row = self:row()
    local status = LawLedger.status(row, LawSystem:lawOfRealm(self.realm))
    if status ~= "wanted" and status ~= "hunted" then return end
    local realm = LawSystem:realmEntity(self.realm)
    self:check(FactionManager:hunting(realm, FactionManager.PLAYER_TEAM),
        "a murder in its space makes the player wanted there (bounty %d)", math.floor(row.bounty))
    self:cross(self.home, "home")
end

function PirateRealmTest:checkHome()
    -- Out of the realm's gate: going straight back costs the toll, so it is shown. A load builds the gates
    -- from who holds their systems by then, so the toll asked now may not be the one first paid.
    local toll = GateEntrySystem:tollOf(self.wild)
    local action = GateEntrySystem:action()
    self:check(toll > 0 and action ~= nil and action.value == string.format("%d cr", toll),
        "out of the realm's gate, the toll of going back is on the action line (%s of %d cr)",
        tostring(action and action.value), toll)
    local row = self:row()
    self:check(row ~= nil and LawLedger.protectedUntil(row, MarketplaceSystem:now()) ~= nil,
        "back home, the pass still runs in its books")
    local spared = PirateRealmSystem.realm ~= nil
    for _, entry in ipairs(SpawnerSystem.factions) do
        spared = spared or PirateRealmSystem:spares(entry.entity, self.playerShip)
    end
    self:check(not spared, "and spares no one outside its space")
    self:finish()
end

function PirateRealmTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.historyTimelapse then return end
    if self.step == "save" then return end
    if self:elapsed() > STEP_S then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    if self.heading and self.galaxySystem ~= self.heading then return end
    local step = self.step
    if not step then
        if LiveHistory.system and LiveHistory:model() then self:prepare() end
    elseif step == "toll" then
        self:payToll()
    elseif step == "arrive" then
        self:arrive()
    elseif step == "raid" then
        if self:stage() and self:cargoLeft() < self.cargo then
            self:check(true, "without a pass its raider robs the player's hauler (%d of %d left)", self:cargoLeft(),
                self.cargo)
            self:check(SurrenderSystem:mayDemand(self.raider, self.hauler), "and could demand its cargo of it")
            self:pay()
        end
    elseif step == "spared" then
        self:stage()
        local target = self.raider:get(Factions.CombatAgent):getTarget()
        self.chased = self.chased or self:elapsed() > 5 and target == self.hauler.id
        if self:elapsed() < SPARE_S then return end
        self:check(not self.chased and self:cargoLeft() == self.cargo,
            "with a pass it leaves the hauler alone for %d s", SPARE_S)
        self:check(not SurrenderSystem:mayDemand(self.raider, self.hauler), "and may demand nothing of it")
        if self.next == "murder" then self:setOrders() else self:go("save") end
    elseif step == "loaded" then
        self:loaded()
    elseif step == "orders" then
        local People = require("Modules.People.Managers.PeopleManager")
        if People:commandOf(self.ordered, Economy.EconomyAgent) then
            self:attackOrders()
            self:murder()
        end
    elseif step == "murder" then
        self:checkMurder()
    elseif step == "home" then
        self:checkHome()
    end
end

return PirateRealmTest
