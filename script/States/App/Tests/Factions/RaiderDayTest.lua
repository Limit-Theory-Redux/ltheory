-- A raider's day (`RaiderSystem`, doc/script/factions.md): starts the Galaxy scenario with a history, gives a
-- band of marauders a den far out and one fighter, and follows it, first far from the player and then near:
-- - it goes out to a place where ships slow down and lies in wait there for its time;
-- - it takes the cargo of a hauler that comes in reach, goes home, sells it and rests, docked;
-- - near the player it is then shot at: by one guard, and it fights back; by three, and it flees home;
-- - its den is attacked while it rests there: it comes out, and goes home again when it is over.
-- The game is saved and loaded while it waits, flies home and rests: it goes on where it was. Only the test's
-- hauler is prey, and the system's own armed ships are ordered to stay where they are. Logs each failed check
-- and ends with a failure exit code.
--
--   LTHEORY_RAIDER_SHOTS  a folder: the raider as it waits, and docked at its den
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Factions/RaiderDayTest
local Scenarios = require('Config.Scenarios')
local RaiderConfig = require('Config.Economy.RaiderConfig')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Economy = require('Modules.Economy.Components')
local AgentCommands = require('Modules.Economy.Managers.AgentCommands')
local InventoryManager = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local CombatAgentSystem = require('Modules.Factions.Systems.CombatAgentSystem')
local RaiderSystem = require('Modules.Factions.Systems.RaiderSystem')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local DormantShips = require('Modules.Presence').DormantShips
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory = require('Modules.Strategy.Systems.LiveHistorySystem')
local DamageEvents = require('Shared.Helpers.DamageEvents')
local EntityPosition = require('Shared.Helpers.EntityPosition')
local Items = require('Shared.Registries.Items')
local GameSave = require('States.GameSave')
local SimPacing = require('States.App.Tests.Support.SimPacing')
local Game = require('States.App.LTheoryRedux')

---@class RaiderDayTest: LimitTheoryRedux
local RaiderDayTest = Subclass("RaiderDayTest", Game)

local SHOTS = os.getenv('LTHEORY_RAIDER_SHOTS')
local SLOT = "test-raider-day"
local RAIDER, DEN = "Day Raider", "Day Den"
-- Economy seconds a step may take: a leg across the system, or a whole wait.
local STEP_S = 900
local CARGO = 60
-- How far from the raider the player stays while it is watched near, and the hauler comes, in metres.
local NEAR_M, PREY_M = 15e3, 40e3
local DEN_M = 3e6
-- Frames before a picture, for the camera and the ship to settle.
local POSE_FRAMES = 60

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 1
RaiderDayTest.autostartScenario = scenario
RaiderDayTest.autostartSeed = 7

local function now() return MarketplaceSystem:now() end
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end
local function bodyOf(entity) return entity:get(PhysicsComponents.RigidBody):getRigidBody() end
local function metres(a, b) return EntityPosition.Get(a):distance(EntityPosition.Get(b)) / units(1) end

---@param at Position
---@param dx number Metres
---@param dy number|nil
local function off(at, dx, dy) return Position(at.x + units(dx), at.y + units(dy or 0), at.z) end

function RaiderDayTest:check(ok, what, ...)
    self[ok and "passed" or "failed"] = self[ok and "passed" or "failed"] + 1
    if ok then Log.Info("RaiderDayTest: ok - " .. what, ...) else Log.Warn("RaiderDayTest: FAILED: " .. what, ...) end
    return ok
end

function RaiderDayTest:finish()
    if self.done then return end
    self.done = true
    Log.Info("RaiderDayTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function RaiderDayTest:go(step)
    Log.Info("RaiderDayTest: %s: step %s", self.near and "near" or "far", step)
    self.step, self.since, self.frames = step, now(), 0
end

function RaiderDayTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    self.pacing = SimPacing(16, 0.3)
    self.pacing:start()
    -- Only the test's hauler is prey, and only its band's raider goes for it.
    CombatAgentSystem.findPrey = function(_, ship)
        local mine = self.raider and ship.id == self.raider.id
        local hauler = mine and self.hauler
        if not hauler or not Registry:hasEntity(hauler) then return nil end
        if metres(hauler, ship) > RaiderConfig.reachM then return nil end
        if not DormantShips:isDormant(ship) then DormantShips:wake(hauler) end
        return hauler
    end
    -- Far from the player it chooses among all places; near, it takes the one closest to its den, a short flight.
    local openPlaces = RaiderSystem.openPlaces
    RaiderSystem.openPlaces = function(system)
        local places = openPlaces(system)
        if not self.near or not self.den then return places end
        local at, best, nearest = EntityPosition.Get(self.den), nil, math.huge
        for _, place in ipairs(places) do
            local d = at:distance(Position(place.x, place.y, place.z))
            if d < nearest then best, nearest = place, d end
        end
        return { best }
    end
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function RaiderDayTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function RaiderDayTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
end

-- The raider and what it does ---------------------------------------------------------------------------

function RaiderDayTest:agent() return PeopleManager:commandOf(self.raider, Economy.EconomyAgent) end
function RaiderDayTest:combat() return self.raider:get(Factions.CombatAgent) end
function RaiderDayTest:docked() return DockingSystem:phaseOf(self.raider) == Enums.DockingPhase.Docked end
function RaiderDayTest:cargo() return InventoryManager:count(self.raider:get(Economy.Inventory), self.item) end

---What it does, for a failure's line.
function RaiderDayTest:doing()
    local agent, combat = self:agent(), self:combat()
    return string.format("%s, %s, %.0f km from its den", agent and agent.activity or "no agent",
        combat and combat.activity or "no fight", metres(self.raider, self.den) / 1e3)
end

---The band's ship and den, by name: a load makes them anew.
function RaiderDayTest:find()
    self.raider, self.den, self.hauler = nil, nil, nil
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.name == RAIDER and Registry:hasEntity(entry.entity) then self.raider = entry.entity end
    end
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.name == DEN then self.den = entry.entity end
    end
    return self.raider ~= nil and self.den ~= nil
end

---A faction that isn't marauders: its leader, whose ships the raider meets.
local function victims()
    local best
    for _, entry in ipairs(SpawnerSystem.factions) do
        if not FactionManager:isMarauders(entry.entity) and (not best or entry.entity.id < best.entity.id) then
            best = entry
        end
    end
    return best and best.leader
end

function RaiderDayTest:movePlayer(at)
    local body = bodyOf(self.playerShip)
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Orders the system's own armed ships to stay where they are, the new ones too: no patrol of theirs meets the
---raider or attacks its den.
function RaiderDayTest:holdGuards()
    local band = FactionManager:factionOf(self.den)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        local ship = entry.entity
        local captain = Registry:hasEntity(ship) and ship:get(ConstructComponents.WeaponControl)
            and PeopleManager:commandOf(ship, Economy.EconomyAgent)
        local faction = captain and FactionManager:factionOf(ship)
        if captain and not captain.command and not (faction and faction.id == band.id)
            and not AgentCommands:canTake(ship, "hold") then
            AgentCommands:issue(ship, captain, "hold", nil, nil, { holdFire = true })
        end
    end
end

---Keeps the player's ship near the raider, out of the way of what it does, or far from it.
function RaiderDayTest:follow()
    if not self.near then return end
    if metres(self.playerShip, self.raider) > NEAR_M * 1.6 then
        self:movePlayer(off(EntityPosition.Get(self.raider), 0, NEAR_M))
    end
end

---A guard of the victims', beside the raider.
function RaiderDayTest:guard(k)
    local ship = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = victims(), economy = false,
        position = off(EntityPosition.Get(self.raider), 1500, 400 * k) })
    local health = ship:get(CoreComponents.Health)
    health:setMaxHealth(1e7)
    health:setCurrentHealth(1e7)
    local at = EntityPosition.Get(self.raider)
    ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, { off(at, 500), off(at, -500) }))
    self.guards[#self.guards + 1] = ship
    return ship
end

---Sends what the test added far away.
function RaiderDayTest:retire()
    for i, ship in ipairs(self.guards) do
        if Registry:hasEntity(ship) then
            CombatAgentSystem:release(ship)
            bodyOf(ship):setPos(off(EntityPosition.Get(self.den), 5e8, 1e6 * i))
        end
    end
    self.guards = {}
end

-- Steps ---------------------------------------------------------------------------------------------------

local steps = {}

function steps.start(self)
    if not LiveHistory.system or not LiveHistory:model() or not victims() then return end
    self.home = EntityPosition.Get(self.playerShip)
    local health = self.playerShip:get(CoreComponents.Health)
    self:check(health:getMaxHealth() == require('Shared.Definitions.ShipKindDefs').Fighter.hullHealth,
        "the player's ship has a fighter's hull (%d)", health:getMaxHealth())
    health:setMaxHealth(1e8)
    health:setCurrentHealth(1e8)
    self.guards, self.item = {}, Items.RefinedMaterials.Steel.id
    local _, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, name = "Day Band",
        credits = 5000 })
    local at = off(self.home, 0, DEN_M)
    SpawnerSystem:spawnStation({ kind = "Den", owner = boss, name = DEN, seed = 11, position = at })
    local raider = SpawnerSystem:spawnAgent({ kind = "Fighter", owner = boss, name = RAIDER,
        position = off(at, 12e3) })
    raider:get(CoreComponents.Health):setMaxHealth(1e6)
    raider:get(CoreComponents.Health):setCurrentHealth(1e6)
    if not self:check(self:find(), "the band is there") then return self:finish() end
    self:check(RaiderSystem:homeOf(raider) == self.den, "its den is the raider's home")
    self:check(#RaiderSystem:places() > 0, "there are places to lie in wait at (%d)", #RaiderSystem:places())
    self:go("out")
end

function steps.out(self)
    local agent = self:agent()
    local job = agent and agent.job
    if not job or job.kind ~= "raid" or not self:combat() then return end
    self:check(RaiderSystem:place(job.placeId) ~= nil, "it goes out to a place to wait at (%s)", tostring(job.placeId))
    self:go("arrive")
end

function steps.arrive(self)
    local combat = self:combat()
    if not combat or not combat.leaveAt or not CombatAgentSystem:liesInWait(self.raider) then return end
    -- The player has only just come after it: it wakes over the next frames.
    self.arrivedFrame = self.arrivedFrame or self.frames
    if self.near and DormantShips:isDormant(self.raider) and self.frames - self.arrivedFrame < 60 then return end
    self.arrivedFrame = nil
    self:check(DormantShips:isDormant(self.raider) == not self.near, "it is %s", self.near and "in the scene" or "far")
    local left = combat.leaveAt - now()
    self:check(left > 0 and left <= RaiderConfig.waitS + 1, "it lies in wait there, %.0f s more", left)
    -- The place's id may be a gate's or a station's entity id, which a load changes: the circle it flies tells.
    local circle = combat.patrol[1]
    self.kept = { leaveAt = combat.leaveAt, circle = Position(circle.x, circle.y, circle.z) }
    if self.fights then return self:go("shotAt") end
    self:go(SHOTS and self.near and "pictureWaits" or "saveWaits")
end

function steps.pictureWaits(self) self:picture("waits", "saveWaits") end

function steps.loadedWaits(self)
    local agent, combat = self:agent(), self:combat()
    if not agent or not agent.job then return end
    local circle = combat and combat.patrol[1]
    self:check(agent.job.kind == "raid" and circle ~= nil and circle:distance(self.kept.circle) < units(100)
        and combat.leaveAt == self.kept.leaveAt and agent.waitUntil == combat.leaveAt,
        "loaded, it waits on at its place until its time (%s)", self:doing())
    self:go("prey")
end

---A hauler with cargo comes in reach and stays there.
function steps.prey(self)
    if not self.hauler then
        self.hauler = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = victims(),
            position = off(EntityPosition.Get(self.raider), PREY_M) })
        self.hauler:get(CoreComponents.Health):setMaxHealth(1e7)
        self.hauler:get(CoreComponents.Health):setCurrentHealth(1e7)
        InventoryManager:add(self.hauler:get(Economy.Inventory), self.item, CARGO)
        -- One raider can't hold a ship that has a travel drive (`HoldUp`).
        self.hauler:remove(ConstructComponents.TravelDrive)
        return
    end
    local captain = PeopleManager:commandOf(self.hauler, Economy.EconomyAgent)
    if not captain then return end
    if not captain.command then AgentCommands:issue(self.hauler, captain, "hold", nil, nil, nil) end
    if self:cargo() == 0 then return end
    self.taken = self:cargo()
    self:check(true, "it takes %d of the hauler's %d cargo", self.taken, CARGO)
    self:go("homeward")
end

function steps.homeward(self)
    local agent = self:agent()
    if not agent.homeward then
        if self.frames > 60 then
            self:check(false, "then it goes home (%s)", self:doing())
            self:finish()
        end
        return
    end
    self:check(self:combat() == nil, "then it goes home: %s", agent.activity)
    AgentCommands:lift(self.hauler, PeopleManager:commandOf(self.hauler, Economy.EconomyAgent))
    self.hauler = nil
    self:go("saveHome")
end

function steps.loadedHome(self)
    local agent = self:agent()
    if not agent or not agent.job then return end
    self:check(agent.homeward == true and agent.job.kind ~= "raid" and self:cargo() == self.taken,
        "loaded, it goes on home with its loot: %s", agent.activity)
    self:go("rest")
end

function steps.rest(self)
    local agent = self:agent()
    if not agent.restUntil then return end
    local left = agent.restUntil - now()
    self:check(self:docked() and metres(self.raider, self.den) < 20e3, "it rests at home, docked, for %.0f s", left)
    -- A market takes what it has use for: the rest goes along on the next trip.
    if self.taken then
        local demand = MarketplaceSystem:quote(self.den, self.item).demand
        self:check(self:cargo() < self.taken or demand < self.taken, "its loot is sold (%d left, %d wanted)",
            self:cargo(), demand)
    end
    self.taken = nil
    self.kept = { restUntil = agent.restUntil }
    if self.fights then return self:go("defend") end
    self:go(SHOTS and self.near and "pictureDocked" or "saveRests")
end

function steps.pictureDocked(self) self:picture("docked", "saveRests") end

function steps.loadedRests(self)
    local agent = self:agent()
    if not agent or self.frames < 5 then return end
    -- Ships load beside their port, not in it.
    self:check(agent.restUntil == self.kept.restUntil and metres(self.raider, self.den) < 20e3,
        "loaded, it rests on until its time (%s)", self:doing())
    -- The same day again near the player, then one of fights.
    if self.near then self.fights = true end
    self.near = true
    self:go("out")
end

function steps.shotAt(self)
    if #self.guards == 0 then self:guard(0) end
    local combat, guard = self:combat(), self.guards[1]
    if not self.hitAt then
        DamageEvents:report(self.raider.id, guard, 1)
        self.hitAt = now()
        return
    end
    if not (combat and combat.fights) and now() - self.hitAt < 10 then return end
    self:check(combat ~= nil and combat.fights == true and combat.target == guard.id,
        "shot at by one guard, it fights back (%s)", self:doing())
    self:guard(1)
    self:guard(2)
    self:go("flee")
end

function steps.flee(self)
    local agent = self:agent()
    if not agent.homeward then
        if now() - self.since > 20 then
            self:check(false, "against three it flees (%s)", self:doing())
            self:finish()
        end
        return
    end
    self:check(self:combat() == nil, "against three it flees home: %s", agent.activity)
    self:retire()
    self:go("rest")
end

function steps.defend(self)
    local agent = self:agent()
    if not self.attacked then
        self.attacked = now()
        DamageEvents:report(self.den.id, self.playerShip, 1)
        return
    end
    if self:docked() or not self:combat() then return end
    self:check(agent.job ~= nil and agent.job.defends == true, "an attack on its den brings it out (%s)", self:doing())
    local fires = FactionManager:attackersOf(self.raider.id)
    local enemies = FactionManager:engages(FactionManager:factionOf(self.den), self.playerShip)
    self:check(enemies or fires ~= nil and fires[self.playerShip.id] == true, "and its guns take the attacker")
    self:movePlayer(off(EntityPosition.Get(self.den), 0, 25e3))
    self.near = false
    self:go("calm")
end

function steps.calm(self)
    if not self:agent().restUntil then return end
    self:check(now() - self.attacked >= RaiderConfig.defendS, "it goes home again %.0f s after the attack",
        now() - self.attacked)
    self:finish()
end

-- Pictures, saves and loads --------------------------------------------------------------------------------

---Holds the player's ship by the raider for a picture, then goes to `after`: docked, it is seen from outside
---its den; waiting, from the star's side. No trader takes its port meanwhile.
function RaiderDayTest:picture(name, after)
    if self.frames == 1 then
        self.pacing.maxScale, self.pacing.scale = 1, 1
        self.yieldRule = DockingSystem.yieldRule
        DockingSystem:setYieldRule(function() return false end)
    end
    if self.frames <= POSE_FRAMES + 5 then
        local at = EntityPosition.Get(self.raider)
        local from = EntityPosition.Get(name == "docked" and self.den or self.starEntity)
        local d = Vec3f(at.x - from.x, at.y - from.y, at.z - from.z):normalize()
        if name ~= "docked" then d = d * -1 end
        local k, below = units(name == "docked" and 140 or 90), units(name == "docked" and 40 or 25)
        self:movePlayer(Position(at.x + d.x * k, at.y + d.y * k - below, at.z + d.z * k))
        bodyOf(self.playerShip):setRot(Quat.FromLookUp(d * -1, Vec3f(0, 1, 0)))
    end
    if self.frames == POSE_FRAMES then
        self.shot = string.format("%s/raider-%s.png", SHOTS, name)
    elseif self.frames > POSE_FRAMES + 5 then
        self.pacing.maxScale = 16
        DockingSystem:setYieldRule(self.yieldRule)
        self:follow()
        self:go(after)
    end
end

-- The step a save is made in -> the one after its load.
local SAVES = { saveWaits = "loadedWaits", saveHome = "loadedHome", saveRests = "loadedRests" }

function RaiderDayTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    local after = SAVES[self.step]
    if self.done or not after then return end
    if not self.saving then
        self.saving = "save"
        self:check(self:saveGame(SLOT, { name = "RaiderDayTest", quiet = true }), "the game starts saving")
    elseif self.saving == "save" and not self.saveJob then
        self.saving = "load"
        if not self:check(self:loadGame(GameSave.path(SLOT)), "the save starts loading") then return self:finish() end
        self.loading = self.loadJob
    elseif self.saving == "load" and self.loading and self.loading.done and not self.loadJob then
        self.saving = nil
        local loaded = self.loading.ok == true and self:find()
        if not self:check(loaded, "the save loaded (%s)", tostring(self.loadError)) then return self:finish() end
        self:go(after)
    end
end

function RaiderDayTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.done or not self.playerShip or self.loadJob or self.saving or self.historyTimelapse then return end
    if not self.step then self:go("start") end
    if SAVES[self.step] then return end
    self.frames = self.frames + 1
    if self.raider and not Registry:hasEntity(self.raider) then
        self:check(false, "the raider lives (step %s)", self.step)
        return self:finish()
    end
    if now() - self.since > STEP_S then
        self:check(false, "step '%s' in time (%s)", self.step, self.raider and self:doing() or "no raider")
        return self:finish()
    end
    if self.den and self.frames % 30 == 1 then self:holdGuards() end
    if self.raider and not self.step:find("^picture") then self:follow() end
    steps[self.step](self)
end

return RaiderDayTest
