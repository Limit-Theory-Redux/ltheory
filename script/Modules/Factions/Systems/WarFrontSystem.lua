local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FactionsComponents = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local GateManager = require("Modules.Travel.Managers.GateManager")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local WarFleetDefs = require("Shared.Definitions.WarFleetDefs")
local CivRates = require("Shared.History.CivRates")
local SimRandom = require("Shared.Helpers.SimRandom")
local Seeder = require("Shared.History.Seeder")
local NameCulture = require("Shared.History.NameCulture")

-- Design: doc/script/factions.md (war fronts)

---The war fronts of the system the player is in, fought live. The history says who is at war; a
---system is on a front where a faction holding stations here is at war with the owner of a system
---next to it, a gate between them.
---
---Every ship is one the history has. The war fleets it has in the system (`SpawnedFaction.warships`) meet
---when the player comes in: one attacks a station of its enemy, the other defends it (`deploy`). Strike
---wings through the gate are taken from the enemy's ships in the system behind it (`sendWave`, each
---`waveIntervalS` while there are any to spare), and what its fleet sends later comes the same way
---(`reinforce`). A ship lost here is gone from its faction's fleet (`LiveHistorySystem`). There is no limit
---to how many fight.
---
---The defenders answer as to any attack (the threat board's hotspots, security jobs) and go on a war
---footing: their battle group (`SpawnerSystem`) needs no budget, and a war chest pays for its ships once.
---The enemy's sub-factions that joined its war on a defender (`DiplomacyProcess`) send every other wave in
---its stead, in turn.
---
---Nothing is saved: on entering a system (a load included) the fronts are found again; the ships that
---fight there are the scene's.
---@class WarFrontSystem
local WarFrontSystem = Class("WarFrontSystem", function(self)
    -- The first wave comes this long after the player arrives; then one each interval, give or take
    -- `waveJitter` of it.
    self.firstWaveS = 90
    self.waveIntervalS = 300
    self.waveJitter = 0.3
    -- A wave takes this share of the ships the enemy can spare next door, and is worth at least so many solo
    -- hulls: with fewer to spare none comes. Its stations there keep this share of the ships they call for.
    self.waveShare = 0.5
    self.leastWave = 3
    self.garrisonShare = 0.5
    -- War fleets meet this far from the station they fight over, in wings of so many ships.
    self.fleetRange = ScaleConfig:toGameUnits(45e3, "starSystem")
    self.wingSize = 8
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

---Sends the war fleets here at each other, finds the system's war fronts (`game.gates`, the history's
---owners and wars) and puts the defenders on a war footing. Called once the system's factions and gates
---are in the scene.
---@param game LimitTheoryRedux
function WarFrontSystem:enter(game)
    self:clear()
    local model = historyModel()
    if model then self:deploy(model) end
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

---The live history, which knows what a live ship stands for.
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---The ships a faction can spare in the system a front's gate leads to, worth in solo hulls here.
---@param front WarFront
---@param entry SpawnedFaction
---@return number
function WarFrontSystem:spareOf(front, entry)
    local model = historyModel()
    local there = model and model.systems[front.toward]
    local holding = there and entry.history and model:holding(there, entry.history)
    if not holding then return 0 end
    local spare = holding.fleet - holding.stations * CivRates.fleetPerStation * self.garrisonShare
    return math.max(0, spare) / liveHistory():shipRatio(entry.history)
end

---The front's next wave, and who sends it: every other one a sub-faction that joined the war, in turn. Nil
---while whoever's turn it is has no ships to spare.
---@param front WarFront
---@return { kind: string, count: integer }[]|nil ships
---@return SpawnedFaction attacker
function WarFrontSystem:waveOf(front)
    local attacker, n = front.enemyEntry, front.waves + 1
    local allies = front.allies or {}
    if #allies > 0 and n % 2 == 0 then
        local ally = allies[(n / 2 - 1) % #allies + 1]
        if self:spareOf(front, ally) >= self.leastWave then attacker = ally end
    end
    local spare = self:spareOf(front, attacker)
    if spare < self.leastWave then return nil, attacker end
    return WarFleetDefs.compose(math.max(self.leastWave, spare * self.waveShare)), attacker
end

---Whether the hulls of ships are made (`SpawnerSystem:designsReady`); the first ask starts them.
---@param ships { kind: string, count: integer }[]
---@param entry SpawnedFaction
---@return boolean
local function hullsReady(ships, entry)
    local ready = true
    for _, s in ipairs(ships) do ready = SpawnerSystem:designsReady(entry.leader, s.kind) and ready end
    return ready
end

---Sends ships on a patrol round a station: they fight whatever is hostile to them there, in wings.
---@param ships Entity[]
---@param target Entity
---@param key string Names their wings
function WarFrontSystem:sendTo(ships, target, key)
    local at = EntityPosition.Get(target)
    for i, ship in ipairs(ships) do
        local wing = math.floor((i - 1) / self.wingSize)
        local patrol = {}
        for k = 0, 3 do
            local angle = (k + wing * 0.31) * math.pi / 2
            patrol[k + 1] = Position(at.x + math.cos(angle) * self.patrolRadius, at.y + (wing % 5 - 2) * self.spacing,
                at.z + math.sin(angle) * self.patrolRadius)
        end
        local combat = FactionsComponents.CombatAgent(Enums.CombatTask.Patrol, patrol)
        combat.wingKey = string.format("%s:%d", key, wing)
        ship:add(combat)
    end
end

---Sets ships in rows facing `forward`, behind `at`.
---@param ships Entity[]
---@param at Position
---@param forward { x: number, z: number } Unit length
function WarFrontSystem:drawUp(ships, at, forward)
    local PhysicsComponents = require("Modules.Physics.Components")
    for i, ship in ipairs(ships) do
        local row, column = math.floor((i - 1) / 10), (i - 1) % 10 - 4.5
        local body = ship:get(PhysicsComponents.RigidBody)
        body = body and body:getRigidBody()
        if body then
            row, column = row * self.spacing * 2, column * self.spacing * 2
            body:setPos(Position(at.x - forward.x * row - forward.z * column, at.y,
                at.z - forward.z * row + forward.x * column))
        end
    end
end

---The war fleets the history has here meet: of two at war, the one without a station here, or else the
---larger, attacks the other's station nearest it; the other's fleet defends that station.
---@param model table
function WarFrontSystem:deploy(model)
    local entries = {}
    for _, entry in ipairs(SpawnerSystem.factions) do
        if entry.history and model.factions[entry.history] then entries[#entries + 1] = entry end
    end
    local sent = {}
    local function fleetOf(entry) return sent[entry] and {} or entry.warships or {} end
    for _, attacker in ipairs(entries) do
        for _, defender in ipairs(entries) do
            local ships, others = fleetOf(attacker), fleetOf(defender)
            local attacks = #attacker.stations == 0 or #ships > #others
            if attacker ~= defender and attacks and #ships > 0 and #defender.stations > 0
                and model:atWar(attacker.history, defender.history) then
                local from = EntityPosition.Get(ships[1])
                local target, near = nil, math.huge
                for _, station in ipairs(defender.stations) do
                    local d = Registry:hasEntity(station) and EntityPosition.Get(station):distance(from)
                    if d and d < near then target, near = station, d end
                end
                if target then
                    local at = EntityPosition.Get(target)
                    local dx, dz = at.x - from.x, at.z - from.z
                    local len = math.max(math.sqrt(dx * dx + dz * dz), 1e-6)
                    local forward = len > 1e-3 and { x = dx / len, z = dz / len } or { x = 1, z = 0 }
                    local off = self.fleetRange
                    self:drawUp(ships, Position(at.x - forward.x * off, at.y, at.z - forward.z * off), forward)
                    self:sendTo(ships, target, "war:fleet" .. attacker.history)
                    self:sendTo(others, target, "war:fleet" .. defender.history)
                    sent[attacker] = true
                    if #others > 0 then sent[defender] = true end
                    local a, b = model.factions[attacker.history].name, model.factions[defender.history].name
                    Log.Info("[WarFront] %d ships of %s attack %s, %d of %s defend it", #ships, a, tostring(target),
                        #others, b)
                end
            end
        end
    end
    -- One with no enemy to meet keeps watch at its own station.
    for _, entry in ipairs(entries) do
        local ships = fleetOf(entry)
        if #ships > 0 and entry.stations[1] then self:sendTo(ships, entry.stations[1], "war:fleet" .. entry.history) end
        entry.warships = nil
    end
end

---Brings ships of a faction through a front's gate, at the defenders' station nearest it.
---@param front WarFront
---@param entry SpawnedFaction
---@param ships { kind: string, count: integer }[]
---@return boolean came
function WarFrontSystem:arrive(front, entry, ships)
    local target = Registry:hasEntity(front.gate) and targetOf(front)
    if not target then return false end
    front.waves = front.waves + 1
    local mouth, radius, forward, right = GateManager:frameOf(front.gate)
    local came = {}
    for _, s in ipairs(ships) do
        for _ = 1, s.count do
            local count = #came
            local along = self.arriveAt * radius + math.floor(count / 5) * self.spacing
            local side = ((count % 5) - 2) * self.spacing
            local position = Position(mouth.x + forward.x * along + right.x * side,
                mouth.y + forward.y * along + right.y * side, mouth.z + forward.z * along + right.z * side)
            came[count + 1] = SpawnerSystem:spawnAgent({ kind = s.kind, position = position, owner = entry.leader,
                economy = false })
        end
    end
    self:sendTo(came, target, string.format("war:%d:%d", front.toward, front.waves))
    local name, wave = tostring(entry.entity:get(FactionsComponents.Faction):getName()), WarFleetDefs.nameOf(ships)
    Log.Info("[WarFront] wave %d (%s, %d ships) of %s through the gate to %s, at %s", front.waves, wave, #came, name,
        tostring(front.toward), tostring(target))
    WorldEvents:report("WarStrike", { attacker = entry.entity, target = target, ships = #came, wave = wave })
    return true
end

---Moves ships between the history's holdings of a faction, so that its fleet stays as large as it was.
---@param entry SpawnedFaction
---@param from integer|nil The history's system they leave; nil when the history moved them already
---@param worth number In solo hulls here
---@return boolean moved False when the history has no room for them here
local function moveHere(entry, from, worth)
    local model, live = historyModel(), liveHistory()
    local here = model and live.system and model:hold(model.systems[live.system], entry.history)
    if not here then return false end
    local ships = worth * live:shipRatio(entry.history)
    local there = from and model:holding(model.systems[from], entry.history)
    if there then there.fleet = math.max(0, there.fleet - ships) end
    here.fleet = here.fleet + ships
    model:changed()
    return true
end

---Sends the front's next wave: ships the enemy has in the system behind the gate.
---@param front WarFront
---@return boolean sent
function WarFrontSystem:sendWave(front)
    -- While a year of the history runs, its fleets are on the move.
    if liveHistory():yearUnderWay() then return false end
    local ships, attacker = self:waveOf(front)
    if not ships or not Registry:hasEntity(front.gate) or not targetOf(front) then return false end
    if not hullsReady(ships, attacker) then return false end
    if not moveHere(attacker, front.toward, WarFleetDefs.worthOf(ships)) then return false end
    return self:arrive(front, attacker, ships)
end

---Ships the history's fleet of a faction sent here since: they come through its front's gate.
---@param entry SpawnedFaction
---@param worth number In solo hulls
---@return boolean came
function WarFrontSystem:reinforce(entry, worth)
    for _, front in ipairs(self.fronts) do
        local with = front.enemyEntry == entry
        for _, ally in ipairs(front.allies or {}) do with = with or ally == entry end
        if with and targetOf(front) and Registry:hasEntity(front.gate) then
            local ships = WarFleetDefs.compose(worth)
            return moveHere(entry, nil, WarFleetDefs.worthOf(ships)) and self:arrive(front, entry, ships)
        end
    end
    return false
end

---@param e EventData
function WarFrontSystem:onPostSim(e)
    if #self.fronts == 0 then return end
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    for _, front in ipairs(self.fronts) do
        if self.time >= front.nextWaveAt then
            local ships, attacker = self:waveOf(front)
            -- With none to spare, or once they are sent, the next is due an interval on; else as soon as it can.
            if not ships or (hullsReady(ships, attacker) and self:sendWave(front)) then
                local jitter = 1 + (SimRandom.get("WarFrontSystem"):getUniform() * 2 - 1) * self.waveJitter
                front.nextWaveAt = self.time + self.waveIntervalS * jitter
            end
        end
    end
end

---The fronts of the system the player is in.
---@return WarFront[]
function WarFrontSystem:getFronts()
    return self.fronts
end

return WarFrontSystem()
