local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FactionsComponents = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local GateManager = require("Modules.Travel.Managers.GateManager")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local WarWaveDefs = require("Shared.Definitions.WarWaveDefs")
local SimRandom = require("Shared.Helpers.SimRandom")
local Seeder = require("Shared.History.Seeder")
local NameCulture = require("Shared.History.NameCulture")

-- Design: doc/script/factions.md (war fronts)

---The war fronts of the system the player is in, fought live. The history says who is at war; a
---system is on a front where a faction holding stations here is at war with the owner of a system
---next to it, a gate between them. The enemy sends strike wings through that gate (`WarWaveDefs`, an
---escalating wave each `waveIntervalS`), at the defender's station nearest it; they fly as one wing
---and fight whatever is hostile round it. The defenders answer as to any attack (the threat board's
---hotspots, security jobs) and go on a war footing: their battle group (`SpawnerSystem`) needs no
---budget, and a war chest pays for its ships once.
---The enemy's sub-factions that joined its war on a defender (`DiplomacyProcess`) send every other
---wave in its stead, in turn.
---
---Nothing is saved: on entering a system (a load included) the fronts are found again, and ships of
---an earlier wave still in the scene are counted as the enemy's.
---@class WarFrontSystem
local WarFrontSystem = Class("WarFrontSystem", function(self)
    -- The first wave comes this long after the player arrives; then one each interval, give or take
    -- `waveJitter` of it.
    self.firstWaveS = 90
    self.waveIntervalS = 300
    self.waveJitter = 0.3
    -- A wave comes only while fewer than this many of the enemy's ships fight here.
    self.maxAttackers = 12
    -- The strike wing patrols round its target this far out, until it meets its enemies.
    self.patrolRadius = ScaleConfig:toGameUnits(6e3, "starSystem")
    -- Its ships come out this many mouth radii in front of the gate, and this far apart.
    self.arriveAt = 3
    self.spacing = ScaleConfig:toGameUnits(300, "starSystem")
    -- What a defender's war chest gives it once, toward its battle group's ships.
    self.warChest = 80000
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---@class WarFront
---@field toward integer The galaxy system the gate leads to (the enemy's)
---@field gate Entity
---@field enemy integer The history's faction that attacks
---@field enemyEntry SpawnedFaction Its live faction here
---@field allies SpawnedFaction[] The live factions of its sub-factions that joined its war on a defender
---@field defenders SpawnedFaction[] The live factions here at war with it
---@field waves integer Waves sent
---@field nextWaveAt number Sim seconds

---Forgets the fronts (another system, or the game ended).
function WarFrontSystem:clear()
    ---@type WarFront[]
    self.fronts = {}
    self.time = 0
end

---The history's model of the game, or nil without one.
local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---The live faction (`SpawnerSystem`) a history's faction is here, or nil.
---@param model table
---@param id integer
---@return SpawnedFaction|nil
local function liveEntryOf(model, id)
    local f = model.factions[id]
    local name = f and NameCulture.shortName(f.name)
    for _, entry in ipairs(SpawnerSystem.factions) do
        if entry.history == id then return entry end
    end
    for _, entry in ipairs(SpawnerSystem.factions) do
        local faction = Registry:hasEntity(entry.entity) and entry.entity:get(FactionsComponents.Faction)
        if faction and name and faction:getName() == name then
            entry.history = id
            return entry
        end
    end
    return nil
end

---The enemy's live faction, made when it holds nothing here (a visitor that keeps no fleet), with
---the history's relations to the factions here.
---@param model table
---@param id integer
---@return SpawnedFaction
local function enemyEntryOf(model, id)
    local entry = liveEntryOf(model, id)
    if not entry then
        local f = model.factions[id]
        SpawnerSystem:spawnFaction({ type = Seeder.kindOf(f), name = NameCulture.shortName(f.name), seed = id, credits = 0 })
        entry = SpawnerSystem.factions[#SpawnerSystem.factions]
        entry.history = id
        entry.visiting = true
    end
    for _, other in ipairs(SpawnerSystem.factions) do
        if other ~= entry and other.history then
            local disposition, baseline = Seeder.disposition(model, id, other.history)
            FactionManager:setBaseline(entry.entity, other.entity, baseline or disposition)
            FactionManager:setRelation(entry.entity, other.entity, disposition)
        end
    end
    return entry
end

---A history faction's live faction here: the one in the scene, or one made to visit, with the history's
---relations to the factions here (`HunterSystem` sends its hunters as it).
---@param id integer The history's faction id
---@return SpawnedFaction|nil
function WarFrontSystem:entryOf(id)
    local model = historyModel()
    if not model or not model.factions[id] then return nil end
    return enemyEntryOf(model, id)
end

---Finds the system's war fronts (`game.gates`, the history's owners and wars) and puts the
---defenders on a war footing. Called once the system's factions and gates are in the scene.
---@param game LimitTheoryRedux
function WarFrontSystem:enter(game)
    self:clear()
    local model = historyModel()
    local here = model and game.galaxySystem and model.systems[game.galaxySystem]
    if not here or not game.gates then return end
    -- The history's factions that hold stations here and have a live faction.
    local present = {}
    for _, holding in ipairs(here.holdings or {}) do
        local entry = liveEntryOf(model, holding.faction)
        if entry then present[#present + 1] = { id = holding.faction, entry = entry } end
    end
    for _, toward in ipairs(here.links or {}) do
        local there = model.systems[toward]
        local enemy = there and there.owner
        local gate = game.gates[toward]
        if enemy and gate and Registry:hasEntity(gate) then
            local defenders = {}
            for _, p in ipairs(present) do
                if p.id ~= enemy and model:atWar(enemy, p.id) then defenders[#defenders + 1] = p.entry end
            end
            if #defenders > 0 then
                -- Its sub-factions that joined its war on one of the defenders.
                local allies = {}
                for _, sub in ipairs(model:subjectsOf(model.factions[enemy])) do
                    for _, p in ipairs(present) do
                        local r = model:relation(sub.id, p.id)
                        if sub.alive and r.war and r.joined == model.pairKey(enemy, p.id) then
                            allies[#allies + 1] = enemyEntryOf(model, sub.id)
                            break
                        end
                    end
                end
                local front = { toward = toward, gate = gate, enemy = enemy, enemyEntry = enemyEntryOf(model, enemy),
                    allies = allies, defenders = defenders, waves = 0, nextWaveAt = self.firstWaveS }
                self.fronts[#self.fronts + 1] = front
                for _, d in ipairs(defenders) do self:warFooting(d) end
                Log.Info("[WarFront] %s is on a front: %s attacks through the gate to %s, %d sub-factions with it",
                    tostring(game.galaxySystem), model.factions[enemy].name, tostring(toward), #allies)
            end
        end
    end
end

---Puts a defender on a war footing: its battle group needs no budget, and its war chest pays once.
---@param entry SpawnedFaction
function WarFrontSystem:warFooting(entry)
    if entry.warFooting then return end
    entry.warFooting = true
    AccountManager:deposit(AccountManager:accountOf(entry.leader), self.warChest, "war")
end

---How many of a faction's ships fight in the scene.
---@param entry SpawnedFaction
---@return integer
local function shipsOf(entry)
    local n = 0
    for _, ship in ipairs(SpawnerSystem.agents) do
        if Registry:hasEntity(ship.entity) and FactionManager:factionOf(ship.entity) == entry.entity then n = n + 1 end
    end
    return n
end

---The defenders' station nearest the front's gate, or nil when they hold none any more.
---@param front WarFront
---@return Entity|nil
local function targetOf(front)
    local mouth = GateManager:mouthOf(front.gate)
    local best, bestDistance = nil, math.huge
    for _, d in ipairs(front.defenders) do
        for _, station in ipairs(d.stations) do
            if Registry:hasEntity(station) then
                local distance = EntityPosition.Get(station):distance(mouth)
                if distance < bestDistance then best, bestDistance = station, distance end
            end
        end
    end
    return best
end

---The front's wave `n`, and who sends it: every other one a sub-faction that joined the war, in turn.
---@param front WarFront
---@param n integer
---@return table wave
---@return table attacker
local function waveOf(front, n)
    local attacker = front.enemyEntry
    local allies = front.allies or {}
    if #allies > 0 and n % 2 == 0 then attacker = allies[(n / 2 - 1) % #allies + 1] end
    return WarWaveDefs.forWave(n), attacker
end

---Whether the hulls of the front's next wave are made (`SpawnerSystem:designsReady`).
---@param front WarFront
---@return boolean
local function waveReady(front)
    local wave, attacker = waveOf(front, front.waves + 1)
    local ready = true
    for _, ships in ipairs(wave.ships) do
        ready = SpawnerSystem:designsReady(attacker.leader, ships.kind) and ready
    end
    return ready
end

---Sends the front's next wave through its gate, at the defenders' station nearest it.
---@param front WarFront
function WarFrontSystem:sendWave(front)
    local target = targetOf(front)
    if not target then return end
    front.waves = front.waves + 1
    local wave, attacker = waveOf(front, front.waves)
    local at = EntityPosition.Get(target)
    local patrol = {}
    for i = 0, 3 do
        local angle = i * math.pi / 2
        patrol[#patrol + 1] = Position(at.x + math.cos(angle) * self.patrolRadius, at.y, at.z + math.sin(angle) * self.patrolRadius)
    end
    local mouth, radius, forward, right = GateManager:frameOf(front.gate)
    local wingKey = string.format("war:%d:%d", front.toward, front.waves)
    local count = 0
    for _, ships in ipairs(wave.ships) do
        for _ = 1, ships.count do
            local along = self.arriveAt * radius + math.floor(count / 3) * self.spacing
            local side = ((count % 3) - 1) * self.spacing
            local position = Position(mouth.x + forward.x * along + right.x * side, mouth.y + forward.y * along + right.y * side,
                mouth.z + forward.z * along + right.z * side)
            local ship = SpawnerSystem:spawnAgent({ kind = ships.kind, position = position, owner = attacker.leader, economy = false })
            local combat = FactionsComponents.CombatAgent(Enums.CombatTask.Patrol, patrol)
            combat.wingKey = wingKey
            ship:add(combat)
            count = count + 1
        end
    end
    local enemyName = tostring(attacker.entity:get(FactionsComponents.Faction):getName())
    Log.Info("[WarFront] wave %d (%s, %d ships) of %s through the gate to %s, at %s",
        front.waves, wave.name, count, enemyName, tostring(front.toward), tostring(target))
    WorldEvents:report("WarStrike", { attacker = attacker.entity, target = target, ships = count, wave = wave.name })
end

---@param e EventData
function WarFrontSystem:onPostSim(e)
    if #self.fronts == 0 then return end
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    for _, front in ipairs(self.fronts) do
        if self.time >= front.nextWaveAt and waveReady(front) then
            local jitter = 1 + (SimRandom.get("WarFrontSystem"):getUniform() * 2 - 1) * self.waveJitter
            front.nextWaveAt = self.time + self.waveIntervalS * jitter
            local attackers = shipsOf(front.enemyEntry)
            for _, ally in ipairs(front.allies or {}) do attackers = attackers + shipsOf(ally) end
            if Registry:hasEntity(front.gate) and attackers < self.maxAttackers then self:sendWave(front) end
        end
    end
end

---The fronts of the system the player is in.
---@return WarFront[]
function WarFrontSystem:getFronts()
    return self.fronts
end

return WarFrontSystem()
