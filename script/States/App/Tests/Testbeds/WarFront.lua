-- War front testbed: starts a Galaxy game (its history included), jumps system by system to the nearest
-- one on a war front (a faction holding stations there at war with a neighbour's owner), and checks the
-- front is fought live (`WarFrontSystem`): the front is found, the defenders go on a war footing and
-- keep a battle group, the enemy's first strike wing comes through the gate hostile to them, and it
-- fights there (damage taken or dealt by its ships). Every ship is one of the history's: the war fleets here
-- are as large as it says, the wing is taken from the enemy's ships behind the gate, ships lost are gone
-- from their faction's fleet, and what is left is there again after leaving and coming back. Each fleet is led
-- by an admiral, a captain of its own (`AdmiralSystem`), whose orders its ships fly; one ordered out through
-- the gate is in the system behind it. Saved and loaded in the middle of the war, the fleets, the front and who
-- leads are the same. LTHEORY_WAR_END picks how it ends: "load" (saved and loaded), "jump" (out and back) or both,
-- one after the other (default). Saves screenshots of the wing's arrival and of the fight to
-- LTHEORY_WAR_SHOTS (default: the working folder). Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/WarFront
--
-- The game is of the seed LTHEORY_WAR_SEED, in the galaxy LTHEORY_GALAXY (its size and dimensions, as "Small,3").
-- `Testbeds/Chronicle` finds seeds with a front next to the start (LTHEORY_CHRONICLE_STARTS).
--
-- Design: doc/script/factions.md

local Scenarios      = require('Config.Scenarios')
local Registry       = require('Core.ECS.Registry')
local Economy        = require('Modules.Economy.Components')
local FleetOrders    = require('Modules.Economy.Managers.FleetOrders')
local PeopleManager  = require('Modules.People.Managers.PeopleManager')
local People         = require('Modules.People.Components')
local AdmiralSystem  = require('Modules.Factions.Systems.AdmiralSystem')
local HomeFleetSystem = require('Modules.Factions.Systems.HomeFleetSystem')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local AccountManager = require('Modules.Economy.Managers.AccountManager')
local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
local SpawnerSystem  = require('Modules.Spawning.Systems.SpawnerSystem')
local WarFrontSystem = require('Modules.Factions.Systems.WarFrontSystem')
local LiveHistory    = require('Modules.Strategy.Systems.LiveHistorySystem')
local HullClasses    = require('Shared.Economy.HullClasses')
local DamageEvents   = require('Shared.Helpers.DamageEvents')
local DevTools       = require('Shared.Tools.DevTools')
local SaveGame       = require('Core.Save.SaveGame')
local GalaxySettings = require('Config.Gen.Rulesets.Galaxy.GalaxySettings')
local GameSave       = require('States.GameSave')
local Game           = require('States.App.LTheoryRedux')

---@class WarFrontTestbed: LimitTheoryRedux
local WarFrontTest = Subclass("WarFrontTestbed", Game)

local SHOTS = os.getenv('LTHEORY_WAR_SHOTS') or '.'
local TIME_SCALE = 4
-- Systems the test may jump through to reach a front.
local MAX_HOPS = 8
-- Milliseconds of a frame a jump may build in: the crossing isn't watched here, so it needn't stay smooth.
local JUMP_BUDGET_MS = 100
-- How the test ends: "load", "jump" or "both".
local END = os.getenv('LTHEORY_WAR_END') or "both"
local SLOT = "warfronttest"
-- Simulated seconds the first wave has to come, and then to fight.
local WAVE_LIMIT_S = 200
local FIGHT_LIMIT_S = 900
-- And the defender's battle group to be opened, which the spawner sees to every half a minute.
local GROUP_LIMIT_S = 60
-- Simulated seconds an admiral has to give the fleet their orders, and a ship to be out through the gate.
local ORDERS_LIMIT_S = 60
local LEAVE_LIMIT_S = 120

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.galaxySettings = GalaxySettings.fromText(os.getenv('LTHEORY_GALAXY'))
WarFrontTest.autostartScenario = scenario
WarFrontTest.autostartNewGame = true
WarFrontTest.autostartSeed = tonumber(os.getenv('LTHEORY_WAR_SEED') or '') or 7

function WarFrontTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("WarFront: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("WarFront: %s failed", what)
    end
end

function WarFrontTest:onInit()
    SaveGame.FRAME_BUDGET_MS = JUMP_BUDGET_MS
    Game.onInit(self)
end

function WarFrontTest:finishTest()
    Log.Info("WarFront: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Whether a system is on a front, by the history alone: a holder there at war with a neighbour's owner.
local function onFront(model, id)
    local here = model.systems[id]
    for _, toward in ipairs(here and here.links or {}) do
        local enemy = model.systems[toward] and model.systems[toward].owner
        for _, holding in ipairs(here.holdings or {}) do
            if enemy and holding.faction ~= enemy and model:atWar(enemy, holding.faction) then return true end
        end
    end
    return false
end

---The path of linked systems from `from` to the nearest system on a front (breadth first), or nil.
local function pathToFront(model, galaxy, from)
    local previous, queue, seen = {}, { from }, { [from] = true }
    local head = 1
    while head <= #queue do
        local id = queue[head]
        head = head + 1
        if onFront(model, id) then
            local path = {}
            while id ~= from do
                table.insert(path, 1, id)
                id = previous[id]
            end
            return path
        end
        for _, n in ipairs(galaxy.systems[id].links or {}) do
            if not seen[n] then
                seen[n], previous[n] = true, id
                queue[#queue + 1] = n
            end
        end
    end
    return nil
end

---What the enemy has behind the front's gate and here, in the history's ships.
---@return number there, number here
function WarFrontTest:holdings()
    local model = LiveHistory:model()
    local enemy = self.front.enemy
    local there = model:holding(model.systems[self.front.toward], enemy)
    local here = model:holding(model.systems[LiveHistory.system], enemy)
    return there and there.fleet or 0, here and here.fleet or 0
end

---What a faction's ships here are worth, in solo hulls: those that stand for the history's by a ratio
---(`LiveHistory:shipRatio`), and those of its home fleet, which are the history's one for one.
---@return number worth, number home
local function worthHere(entry)
    local worth, home = 0, 0
    for _, ship in ipairs(SpawnerSystem.agents) do
        if Registry:hasEntity(ship.entity) and FactionManager:factionOf(ship.entity) == entry.entity then
            local hulls = HullClasses:weightOf(ship.kind)
            if HomeFleetSystem:has(ship.entity) then home = home + hulls else worth = worth + hulls end
        end
    end
    return worth, home
end

---What a faction's ships here are in the history's.
---@param entry SpawnedFaction
---@param historyId integer
---@return number
local function fleetHere(entry, historyId)
    local worth, home = worthHere(entry)
    return worth * LiveHistory:shipRatio(historyId) + home
end

---The war fleets here against the history's, and enough ships behind the gate for a wing.
function WarFrontTest:checkFleets()
    local model = LiveHistory:model()
    for _, t in ipairs(require("Modules.History").Genesis.last.taken.factions) do
        local entry = t.warships and LiveHistory.liveOf[t.faction.id]
        if entry then
            local worth, ratio = (worthHere(entry)), LiveHistory:shipRatio(t.faction.id)
            self:check(math.abs(worth * ratio - t.heldFleet) < math.max(1, t.heldFleet * 0.02), string.format(
                "%s's %.0f ships stand for the history's %.1f", t.faction.name, worth, t.heldFleet))
        end
    end
    local enemy = model.factions[self.front.enemy]
    local there = model:hold(model.systems[self.front.toward], self.front.enemy)
    local short = (there.stations * 2 + 24) - there.fleet
    if short > 0 then there.fleet, enemy.fleet = there.fleet + short, enemy.fleet + short end
    local a, b = self:holdings()
    self.thereBefore, self.sentFrom = a, a + b
end

---Ships of the wing lost to the defenders are gone from the enemy's fleet; the rest go into the history.
function WarFrontTest:checkLosses()
    local model, ratio = LiveHistory:model(), LiveHistory:shipRatio(self.front.enemy)
    local enemy, entry = model.factions[self.front.enemy], self.front.enemyEntry
    LiveHistory:tick(0)
    local before, victim = enemy.fleet, nil
    for _, ship in ipairs(SpawnerSystem.agents) do
        if Registry:hasEntity(ship.entity) and FactionManager:factionOf(ship.entity) == entry.entity
            and not HomeFleetSystem:has(ship.entity) then
            victim = ship
            break
        end
    end
    if not victim then return self:check(false, "a ship of the enemy's is left to lose") end
    local worth = HullClasses:weightOf(victim.kind)
    LiveHistory:onShipLost({ ship = victim.entity, record = { kind = victim.kind, faction = entry.entity,
        killerFaction = self.front.defenders[1].entity } })
    LiveHistory:tick(0)
    self:check(math.abs(before - enemy.fleet - worth * ratio) < 1e-6, string.format(
        "a ship lost here is gone from its faction's fleet (%.2f to %.2f)", before, enemy.fleet))
    local _, here = self:holdings()
    self:check(math.abs(here - fleetHere(entry, self.front.enemy)) < 1e-6, string.format(
        "the history has the ships that are here (%.1f)", here))
end

---Sees whether the defender keeps a battle group, a home fleet's or one of its war footing.
function WarFrontTest:lookForGroup()
    local d = self.front.defenders[1]
    if self.groupSeen or not (#ProjectManager:openOf(d.leader.id, "BattleGroup") > 0 or HomeFleetSystem:homeOf(d)) then
        return
    end
    self.groupSeen = true
    self:check(true, "the defender keeps a battle group on its war footing")
end

---The enemy's admiral leads their fleet: a person of the faction, captain of one of its ships, whose orders
---the others fly. False while the orders are still going out.
---@return boolean done
function WarFrontTest:checkAdmiral()
    local entry = self.front.enemyEntry
    local command = AdmiralSystem:commandOf(entry.leader.id)
    local person = command and command.person
    local plan = command and command.admiral.plan
    local ordered, ships = 0, command and #command.order or 0
    for _, id in ipairs(command and command.order or {}) do
        local agent = FleetOrders.captainOf(entry.leader, Registry:alive(id))
        if agent and agent.command and command.given[id] == command.number then ordered = ordered + 1 end
    end
    if (not plan or ordered < ships) and self.clock - self.waitStart < ORDERS_LIMIT_S then return false end
    local flagship = person and PeopleManager:postOf(person)
    self:check(flagship ~= nil and command.admiral.ships[flagship.id] ~= nil
        and PeopleManager:commanderOf(flagship).id == person.id, "the enemy's fleet is led from one of its ships")
    self:check(person ~= nil and FactionManager:factionOf(person) == entry.entity
        and person:get(People.Career):getEmployer() == entry.leader.id
        and person:get(Economy.EconomyAgent) ~= nil, "by a captain of the faction, in its pay")
    self:check(plan ~= nil and ships > 0 and ordered == ships, string.format(
        "who decided (%s) and ordered the fleet (%d of %d ships)", tostring(plan), ordered, ships))
    return true
end

---Orders one of the enemy's ships out through the gate, from right in front of it.
function WarFrontTest:orderOut()
    local entry, toward = self.front.enemyEntry, self.front.toward
    LiveHistory:tick(0)
    local command = AdmiralSystem:commandOf(entry.leader.id)
    local flagship = command and PeopleManager:postOf(command.person)
    for _, ship in ipairs(SpawnerSystem.agents) do
        local ordered = command and flagship and Registry:hasEntity(ship.entity) and ship.entity.id ~= flagship.id
            and not HomeFleetSystem:has(ship.entity) and command.admiral.ships[ship.entity.id]
            and FleetOrders.captainOf(entry.leader, ship.entity)
        if ordered then
            local FarAssets = require('Modules.Player.Managers.FarAssets')
            local point = FarAssets:gateToward(toward)
            self:check(point ~= nil, "there is a way out through the gate")
            if not point then break end
            -- The player waits at the gate, so the ship flies there itself: far from the player it is virtual,
            -- and its body isn't where it is.
            DevTools:teleportToGate(self.front.gate)
            require('Modules.Presence').DormantShips:wake(ship.entity)
            ship.entity:get(require('Modules.Physics.Components').RigidBody):getRigidBody():setPos(point)
            local there = self:holdings()
            -- Out of the fleet, whose admiral would call it back.
            command.admiral.ships[ship.entity.id] = nil
            for i, id in ipairs(command.order) do
                if id == ship.entity.id then table.remove(command.order, i) break end
            end
            FleetOrders.give(entry.leader, { ship.entity }, "jump", toward)
            self.out = { ship = ship.entity, there = there, at = self.clock,
                fleet = LiveHistory:model().factions[self.front.enemy].fleet,
                worth = HullClasses:weightOf(ship.kind) * LiveHistory:shipRatio(self.front.enemy) }
            return
        end
    end
    self:check(false, "a ship of the enemy's is left to order out")
end

---Whether the ship ordered out is gone, into the system behind the gate.
---@return boolean done
function WarFrontTest:checkOut()
    local out = self.out
    if Registry:hasEntity(out.ship) and self.clock - out.at < LEAVE_LIMIT_S then return false end
    local there = self:holdings()
    self:check(not Registry:hasEntity(out.ship), "a ship ordered out leaves through the gate")
    self:check(math.abs(there - out.there - out.worth) < 1e-6 * math.max(1, there), string.format(
        "it is in the system behind it (%.2f there, %.2f before)", there, out.there))
    self:check(LiveHistory:model().factions[self.front.enemy].fleet == out.fleet, "and no loss to its faction")
    self:check(WarFrontSystem:regrouping(self.front.enemyEntry), "whose fleet regroups")
    return true
end

---Who leads a fleet, by what they decided, and with how many ships. By name: a load gives everything new ids.
---@param command FleetCommand|nil
---@return string|nil
local function ledBy(command)
    if not command or not command.person then return nil end
    return string.format("%s, %s, %d ships", command.person:get(People.Person):getFullName(),
        tostring(command.admiral.plan), #command.order)
end

---What a save has to keep of the war: each war fleet here, the size of its faction's whole fleet, and who leads it.
---@return table<integer, table> kept by the faction's id in the history
function WarFrontTest:warState()
    local model, kept = LiveHistory:model(), {}
    for id, entry in pairs(LiveHistory.liveOf) do
        local command = AdmiralSystem:commandOf(entry.leader.id)
        if entry.warFooting or id == self.front.enemy then
            kept[id] = { worth = (worthHere(entry)), fleet = model.factions[id].fleet,
                admiral = ledBy(command) }
        end
    end
    return kept
end

---Saves the game as it is and starts to load it.
---@return boolean ok
function WarFrontTest:startReload()
    LiveHistory:tick(0)
    AdmiralSystem:tick()
    self.kept = self:warState()
    -- What each defender has in its account now: its war chest was paid before the save.
    self.balances = {}
    for _, d in ipairs(self.front.defenders) do
        self.balances[d.history] = AccountManager:balanceOf(d.leader)
    end
    local ok = self:saveGame(SLOT, { now = true, quiet = true })
    self:check(ok, "the war saves")
    if not ok then return false end
    self:check(self:loadGame(GameSave.path(SLOT)), "the save starts to load")
    self.reload = self.loadJob
    return self.reload ~= nil
end

---The war after the load against `startReload`'s.
function WarFrontTest:checkReload()
    self:check(self.reload.ok == true, "the save loaded")
    if not self.reload.ok then return end
    -- The admirals take up their fleets at their system's next tick.
    AdmiralSystem:tick()
    local model, factions = LiveHistory:model(), 0
    for id, was in pairs(self.kept) do
        factions = factions + 1
        local entry = LiveHistory.liveOf[id]
        local name = model.factions[id].name
        local worth = entry and (worthHere(entry)) or -1
        self:check(math.abs(worth - was.worth) < 1e-6, string.format(
            "loaded, %s has the ships it had here (%.0f of %.0f)", name, worth, was.worth))
        self:check(math.abs(model.factions[id].fleet - was.fleet) < 1e-6, string.format(
            "and the fleet it had in all (%.2f of %.2f)", model.factions[id].fleet, was.fleet))
        local command = was.admiral and entry and AdmiralSystem:commandOf(entry.leader.id)
        if was.admiral then
            local now = ledBy(command)
            self:check(now == was.admiral,
                string.format("led by the same admiral (%s; %s)", was.admiral, tostring(now)))
        end
    end
    self:check(factions > 0, "a war fleet was here to save")
    for _, front in ipairs(WarFrontSystem:getFronts()) do
        if front.toward == self.front.toward and front.enemy == self.front.enemy then
            self.front = front
            self:checkChests()
            return
        end
    end
    self:check(false, "the front is there after the load")
end

---The defenders keep the credits they had when saved: the load does not pay their war chest again.
function WarFrontTest:checkChests()
    self:check(next(self.balances) ~= nil, "a defender was there to save")
    for id, was in pairs(self.balances) do
        local now = -1
        for _, d in ipairs(self.front.defenders) do
            if d.history == id then now = AccountManager:balanceOf(d.leader) end
        end
        self:check(math.abs(now - was) < 1e-6, string.format(
            "loaded, a defender keeps its credits (%.0f of %.0f)", now, was))
    end
end

local function busy(self)
    return self.historyTimelapse or (self.loadJob and not self.loadJob.done) or not self.playerShip
end

---Logs the longest frame while the first wing comes, and the usual one before it; and sees to it that at each
---frame the history has the ships that are here, and the rest behind the gate.
function WarFrontTest:watchFrames()
    local now = Engine:getTime()
    local ms = self.frameAt and (now - self.frameAt) * 1000
    self.frameAt = now
    if not ms or not self.front or self.framesTold then return end
    self.frames, self.arriving = self.frames or {}, self.arriving or {}
    if WarFrontSystem:arriving(self.front.enemyEntry) then
        self.arriving[#self.arriving + 1] = ms
        local there, here = self:holdings()
        local ships = fleetHere(self.front.enemyEntry, self.front.enemy)
        self.astray = math.max(self.astray or 0, math.abs(there + here - self.sentFrom), math.abs(here - ships))
    elseif not self.wave then
        self.frames[#self.frames + 1] = ms
        if #self.frames > 120 then table.remove(self.frames, 1) end
    else
        self.framesTold = true
        -- The last ship came in the frame before.
        self.arriving[#self.arriving + 1] = ms
        table.sort(self.frames)
        table.sort(self.arriving)
        local n, m = #self.frames, #self.arriving
        Log.Info("WarFront: %d ships came in %d frames: usually %.1f ms, longest %.1f ms; before %.1f ms and %.1f ms",
            #self.wave, m, self.arriving[math.ceil(m / 2)], self.arriving[m], self.frames[math.ceil(n / 2)] or 0,
            self.frames[n] or 0)
        self:check((self.astray or math.huge) < math.max(1, self.sentFrom * 0.02), string.format(
            "each ship was in one place as they came (%.2f astray)", self.astray or -1))
    end
end

function WarFrontTest:onInput(data)
    Game.onInput(self, data)
    if busy(self) then return end
    local dt = data:deltaTime()
    self.clock = (self.clock or 0) + dt
    self:watchFrames()

    if not self.path then
        local model = require("Modules.History").Genesis.last.model
        self.path = pathToFront(model, self.galaxy, self.galaxySystem) or false
        self:check(self.path and #self.path <= MAX_HOPS, "a system on a war front is within reach")
        if not self.path or #self.path > MAX_HOPS then return self:finishTest() end
        Log.Info("WarFront: %d jumps to the front", #self.path)
        self.hop = 0
    end
    if self.hop < #self.path then
        self.hop = self.hop + 1
        local ok, why = self:switchSystem(self.path[self.hop])
        if not ok then
            self:check(false, "jump " .. self.hop .. " (" .. tostring(why) .. ")")
            return self:finishTest()
        end
        return
    end

    if not self.front then
        local fronts = WarFrontSystem:getFronts()
        self:check(#fronts > 0, "the system's war front is found")
        if #fronts == 0 then return self:finishTest() end
        self.front = fronts[1]
        local d = self.front.defenders[1]
        self:check(d.warFooting == true, "the defender is on a war footing")
        self:check(FactionManager:isHostile(self.front.enemyEntry.entity, d.entity),
            "the enemy and the defender are hostile")
        self:checkFleets()
        -- Waves come sooner in the test; the player waits by the gate to see the first one.
        self.front.nextWaveAt = WarFrontSystem.time + 20
        self.callAt = self.front.nextWaveAt
        DevTools:teleportToGate(self.front.gate)
        EventBus:setTimeScale(TIME_SCALE)
        self.waitStart = self.clock
        self.hurt = 0
        DamageEvents:subscribe(function(victim, attacker)
            local enemy = self.front and self.front.enemyEntry.entity
            local function enemies(e)
                return e ~= nil and Registry:hasEntity(e) and FactionManager:factionOf(e) == enemy
            end
            if enemies(victim) or enemies(attacker) then self.hurt = self.hurt + 1 end
        end)
        return
    end

    if not self.wave then
        -- An enemy with a fleet here sends more when its admiral calls: the test calls for them.
        if self.front.waves == 0 and AdmiralSystem:admiralOf(self.front.enemyEntry)
            and WarFrontSystem.time >= self.callAt then
            WarFrontSystem:callHelp(self.front.enemyEntry)
        end
        if self.front.waves > 0 then
            self.wave = self.front.came
            self:check(#self.wave >= 3, "the first strike wing came through the gate (" .. #self.wave .. " ships)")
            local there, here = self:holdings()
            local kept = math.abs(there + here - self.sentFrom) < 1e-6 * math.max(1, self.sentFrom)
            self:check(kept and there < self.thereBefore, string.format(
                "its ships left the system behind the gate (%.1f there, %.1f here, %.1f before)",
                there, here, self.sentFrom))
            EventBus:setTimeScale(1)
            self.shotAt = self.clock + 3
            self.waitStart = self.clock
        elseif self.clock - self.waitStart > WAVE_LIMIT_S then
            self:check(false, "a strike wing came within " .. WAVE_LIMIT_S .. " s")
            return self:finishTest()
        end
        return
    end

    if not self.admiralSeen then
        self.admiralSeen = self:checkAdmiral()
        if not self.admiralSeen then return end
    end

    if self.shotAt and self.clock >= self.shotAt then
        self.shotAt = nil
        self.pendingShot = SHOTS .. "/war-arrival.png"
        EventBus:setTimeScale(TIME_SCALE)
        return
    end

    if not self.fought then
        self:lookForGroup()
        if self.hurt > 0 then
            self.fought = true
            self:check(true, "the strike wing fights (" .. self.hurt .. " hits)")
            local target = self.wave[1]
            for _, ship in ipairs(self.wave) do
                if Registry:hasEntity(ship) then target = ship break end
            end
            if Registry:hasEntity(target) then DevTools:teleportTo(target) end
            EventBus:setTimeScale(1)
            self.endAt = self.clock + 4
        elseif self.clock - self.waitStart > FIGHT_LIMIT_S then
            self:check(false, "the strike wing fought within " .. FIGHT_LIMIT_S .. " s")
            if not self.groupSeen then self:check(false, "the defender keeps a battle group") end
            return self:finishTest()
        end
        return
    end

    -- (The fight may be over before the defender's fleet is looked at for the first time.)
    self:lookForGroup()
    if self.endAt and self.clock >= self.endAt and (self.groupSeen or self.clock - self.waitStart > GROUP_LIMIT_S) then
        self.endAt = nil
        if not self.groupSeen then self:check(false, "the defender keeps a battle group") end
        self:checkLosses()
        self.pendingShot = SHOTS .. "/war-fight.png"
        self:orderOut()
        EventBus:setTimeScale(TIME_SCALE)
        if not self.out then self.leaveNext = true end
        return
    end
    if self.out and not self.outSeen then
        self.outSeen = self:checkOut()
        self.leaveNext = self.outSeen
        return
    end

    -- Saved in the middle of it and loaded again.
    if self.leaveNext and not self.pendingShot and END ~= "jump" and not self.reloaded then
        if not self.reload then
            if not self:startReload() then return self:finishTest() end
            return
        end
        if not self.reload.done then return end
        self.reloaded = true
        self:checkReload()
        os.remove(GameSave.path(SLOT))
        if END == "load" or self.failed > 0 then return self:finishTest() end
        return
    end

    -- Out through the gate and back: the fleets the history has here now are here again.
    if self.leaveNext and not self.pendingShot then
        self.leaveNext = nil
        self.home = self.galaxySystem
        self.away = self.front.toward
        local ok = self:switchSystem(self.away)
        self:check(ok, "the jump out")
        if not ok then return self:finishTest() end
        return
    end
    if self.away and not self.back then
        local model = LiveHistory:model()
        local held = model:holding(model.systems[self.home], self.front.enemy)
        self.leftHere = held and held.fleet or 0
        self.back = true
        self:check(self:switchSystem(self.home), "the jump back")
        return
    end
    if self.back then
        local entry = LiveHistory.liveOf[self.front.enemy]
        local worth = entry and fleetHere(entry, self.front.enemy) or 0
        self:check(math.abs(worth - self.leftHere) < math.max(1, self.leftHere * 0.05), string.format(
            "back here, the enemy's fleet is what was left (%.1f of %.1f)", worth, self.leftHere))
        self:finishTest()
    end
end

function WarFrontTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("WarFront: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
end

return WarFrontTest
