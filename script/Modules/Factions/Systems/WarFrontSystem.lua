local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FactionsComponents = require("Modules.Factions.Components")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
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
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/factions.md (war fronts)

---The war fronts of the system the player is in, fought live. The history says who is at war; a
---system is on a front where a faction holding stations here is at war with the owner of a system
---next to it, a gate between them.
---
---Every ship is one the history has, and each faction's fleet here is led by its admiral (`AdmiralSystem`), who
---decides where it fights; this system brings the ships in and out. The war fleets the history has in the
---system (`SpawnedFaction.warships`) are there when the player comes in (`deploy`). A faction next door with no
---fleet here strikes through the gate on its own (`sendWave`); one with a fleet here sends more when its
---admiral calls (`callHelp`), both of the ships it has behind the gate, and what the history sends later comes
---the same way (`reinforce`). A fleet that withdraws goes back through the gate (`departed`) and comes again
---when it has regrouped. A ship lost here is gone from its faction's fleet (`LiveHistorySystem`). There is no
---limit to how many fight.
---
---The defenders answer as to any attack (the threat board's hotspots, security jobs) and go on a war
---footing: their battle group (`SpawnerSystem`) needs no budget, and a war chest pays for its ships once.
---The enemy's sub-factions that joined its war on a defender (`DiplomacyProcess`) strike in turn with it.
---
---Nothing is saved: on entering a system (a load included) the fronts are found again; the ships that
---fight there and their admirals are the scene's.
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
    -- A war fleet without a station here is this far from its enemy's when the player comes in.
    self.fleetRange = ScaleConfig:toGameUnits(45e3, "starSystem")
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
---@field came Entity[]|nil The last wave's ships

---Forgets the fronts (another system, or the game ended).
function WarFrontSystem:clear()
    ---@type WarFront[]
    self.fronts = {}
    self.time = 0
    ---@type LimitTheoryRedux|nil
    self.game = nil
    ---@type table<SpawnedFaction, number> When its admiral can call for more ships, by this system's clock
    self.callAt = {}
    ---@type table<SpawnedFaction, number> Until when a fleet that withdrew regroups
    self.regroupUntil = {}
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
        SpawnerSystem:spawnFaction({ type = Seeder.kindOf(f), name = NameCulture.shortName(f.name), seed = id,
            credits = 0 })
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

---Hands the war fleets here to their admirals, finds the system's war fronts (`game.gates`, the history's
---owners and wars) and puts the defenders on a war footing. Called once the system's factions and gates
---are in the scene.
---@param game LimitTheoryRedux
function WarFrontSystem:enter(game)
    self:clear()
    self.game = game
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

---The ships a faction can spare in another system, worth in solo hulls here; none while its fleet that
---withdrew regroups.
---@param entry SpawnedFaction
---@param system integer The history's system
---@return number
function WarFrontSystem:spareIn(entry, system)
    local model = historyModel()
    local there = model and model.systems[system]
    local holding = there and entry.history and model:holding(there, entry.history)
    if not holding or self:regrouping(entry) then return 0 end
    local spare = holding.fleet - holding.stations * CivRates.fleetPerStation * self.garrisonShare
    return math.max(0, spare) / liveHistory():shipRatio(entry.history)
end

---Whether a faction's fleet withdrew from here not long ago.
---@param entry SpawnedFaction
---@return boolean
function WarFrontSystem:regrouping(entry)
    return self.time < (self.regroupUntil[entry] or 0)
end

---The ships of a wing sent out of so many to spare.
---@param spare number In solo hulls
---@return { kind: string, count: integer }[]
function WarFrontSystem:wingOf(spare)
    return WarFleetDefs.compose(math.max(self.leastWave, spare * self.waveShare))
end

---The front's next wave, and who sends it: the enemy and its sub-factions that joined the war in turn, those
---that have ships to spare and no fleet here (whose admiral calls for more instead). Nil with none.
---@param front WarFront
---@return { kind: string, count: integer }[]|nil ships
---@return SpawnedFaction|nil attacker
function WarFrontSystem:waveOf(front)
    local attackers = { front.enemyEntry, unpack(front.allies or {}) }
    for i = 1, #attackers do
        local attacker = attackers[(front.waves + i - 1) % #attackers + 1]
        local spare = AdmiralSystem:admiralOf(attacker) and 0 or self:spareIn(attacker, front.toward)
        if spare >= self.leastWave then return self:wingOf(spare), attacker end
    end
    return nil, nil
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

---Hands the war fleets the history has here to their admirals. One of a faction without a station here stands
---off the nearest station of an enemy.
---@param model table
function WarFrontSystem:deploy(model)
    for _, entry in ipairs(SpawnerSystem.factions) do
        local ships = entry.history and model.factions[entry.history] and entry.warships or {}
        if #ships > 0 and #entry.stations == 0 then
            local from = EntityPosition.Get(ships[1])
            local target, near = nil, math.huge
            for _, enemy in ipairs(SpawnerSystem.factions) do
                local fights = enemy ~= entry and enemy.history and model:atWar(entry.history, enemy.history)
                for _, station in ipairs(fights and enemy.stations or {}) do
                    local d = Registry:hasEntity(station) and EntityPosition.Get(station):distance(from)
                    if d and d < near then target, near = station, d end
                end
            end
            if target then
                local at = EntityPosition.Get(target)
                local dx, dz = at.x - from.x, at.z - from.z
                local len = math.sqrt(dx * dx + dz * dz)
                local forward = len > 1e-3 and { x = dx / len, z = dz / len } or { x = 1, z = 0 }
                local off = self.fleetRange
                self:drawUp(ships, Position(at.x - forward.x * off, at.y, at.z - forward.z * off), forward)
            end
        end
        AdmiralSystem:join(entry, ships)
        entry.warships = nil
    end
end

---Brings ships of a faction through a gate, to its admiral's fleet: all within one frame, also when a task
---(an admiral's thinking, a year of the history) sent for them, so that a save or a jump never finds a wing that
---is half here.
---@param gate Entity
---@param toward integer The system it leads to
---@param entry SpawnedFaction
---@param ships { kind: string, count: integer }[]
---@return Entity[] came
function WarFrontSystem:comeThrough(gate, toward, entry, ships)
    local mouth, radius, forward, right = GateManager:frameOf(gate)
    local started = Engine:getTime()
    local came = FrameScheduler:whole(function()
        local list = {}
        for _, s in ipairs(ships) do
            for _ = 1, s.count do
                local count = #list
                local along = self.arriveAt * radius + math.floor(count / 5) * self.spacing
                local side = ((count % 5) - 2) * self.spacing
                local position = Position(mouth.x + forward.x * along + right.x * side,
                    mouth.y + forward.y * along + right.y * side, mouth.z + forward.z * along + right.z * side)
                list[count + 1] = SpawnerSystem:spawnAgent({ kind = s.kind, position = position,
                    owner = entry.leader, awaitsOrders = true })
            end
        end
        AdmiralSystem:join(entry, list)
        return list
    end)
    Log.Info("[WarFront] %d ships of %s through the gate to %s, made in %.1f ms", #came,
        tostring(entry.entity:get(FactionsComponents.Faction):getName()), tostring(toward),
        (Engine:getTime() - started) * 1000)
    return came
end

---Brings an attacker's ships through a front's gate, and tells of the strike.
---@param front WarFront
---@param entry SpawnedFaction
---@param ships { kind: string, count: integer }[]
---@return boolean came
function WarFrontSystem:arrive(front, entry, ships)
    local target = Registry:hasEntity(front.gate) and targetOf(front)
    if not target then return false end
    front.waves = front.waves + 1
    front.came = self:comeThrough(front.gate, front.toward, entry, ships)
    WorldEvents:report("WarStrike", { attacker = entry.entity, target = target, ships = #front.came,
        wave = WarFleetDefs.nameOf(ships) })
    return true
end

---Moves ships between the history's holdings of a faction, so that its fleet stays as large as it was. Its
---callers wait while the history steps (`yearUnderWay`), which moves the fleets itself.
---@param entry SpawnedFaction
---@param from integer|nil The history's system they leave; nil when the history moved them already
---@param to integer
---@param worth number In solo hulls here
---@return boolean moved False when the history has no room for them there
local function moveShips(entry, from, to, worth)
    local model, live = historyModel(), liveHistory()
    local there = model and model.systems[to] and entry.history and model:hold(model.systems[to], entry.history)
    if not there then return false end
    local ships = worth * live:shipRatio(entry.history)
    local left = from and model:holding(model.systems[from], entry.history)
    if left then left.fleet = math.max(0, left.fleet - ships) end
    there.fleet = there.fleet + ships
    model:changed()
    return true
end

---Sends the front's next wave: ships the enemy has in the system behind the gate.
---@param front WarFront
---@return boolean sent
function WarFrontSystem:sendWave(front)
    local live = liveHistory()
    if live:yearUnderWay() or not live.system then return false end
    local ships, attacker = self:waveOf(front)
    if not ships or not Registry:hasEntity(front.gate) or not targetOf(front) then return false end
    if not hullsReady(ships, attacker) then return false end
    if not moveShips(attacker, front.toward, live.system, WarFleetDefs.worthOf(ships)) then return false end
    return self:arrive(front, attacker, ships)
end

---The front a faction attacks here on, through the gate to a system (any, without one), or nil.
---@param entry SpawnedFaction
---@param toward integer|nil
---@return WarFront|nil
function WarFrontSystem:frontOf(entry, toward)
    for _, front in ipairs(self.fronts) do
        local with = front.enemyEntry == entry
        for _, ally in ipairs(front.allies or {}) do with = with or ally == entry end
        if with and (not toward or front.toward == toward) and Registry:hasEntity(front.gate) then return front end
    end
    return nil
end

---The gates of the system, by the system each leads to, in order.
---@return { toward: integer, gate: Entity }[]
function WarFrontSystem:gates()
    local list = {}
    for toward, gate in pairs(self.game and self.game.gates or {}) do
        if Registry:hasEntity(gate) then list[#list + 1] = { toward = toward, gate = gate } end
    end
    table.sort(list, function(a, b) return a.toward < b.toward end)
    return list
end

---Where help for a faction's fleet here could come from now: the system next door with the most ships to
---spare, and how many.
---@param entry SpawnedFaction
---@return integer|nil toward, Entity|nil gate, number spare In solo hulls
function WarFrontSystem:helpFor(entry)
    if self.time < (self.callAt[entry] or 0) then return nil, nil, 0 end
    local toward, gate, most = nil, nil, 0
    for _, g in ipairs(self:gates()) do
        local spare = self:spareIn(entry, g.toward)
        if spare >= self.leastWave and spare > most then toward, gate, most = g.toward, g.gate, spare end
    end
    return toward, gate, most
end

---An admiral calls for help: ships of their faction next door come through the gate. The next call is heard a
---wave's interval later.
---@param entry SpawnedFaction
---@return boolean came
function WarFrontSystem:callHelp(entry)
    local live = liveHistory()
    local toward, gate, spare = self:helpFor(entry)
    if not toward or not gate or live:yearUnderWay() or not live.system then return false end
    local ships = self:wingOf(spare)
    if not hullsReady(ships, entry) then return false end
    if not moveShips(entry, toward, live.system, WarFleetDefs.worthOf(ships)) then return false end
    self.callAt[entry] = self.time + self:interval()
    local front = self:frontOf(entry, toward)
    if not front or not self:arrive(front, entry, ships) then self:comeThrough(gate, toward, entry, ships) end
    return true
end

---The system a faction's fleet here withdraws to: next door, where it has the most stations, or the one it
---attacks from. Nil with none.
---@param entry SpawnedFaction
---@return integer|nil
function WarFrontSystem:homeOf(entry)
    local model = historyModel()
    if not model or not entry.history then return nil end
    local home, most = nil, 0
    for _, g in ipairs(self:gates()) do
        local holding = model.systems[g.toward] and model:holding(model.systems[g.toward], entry.history)
        if holding and holding.stations > most then home, most = g.toward, holding.stations end
    end
    local front = not home and self:frontOf(entry)
    return home or front and front.toward or nil
end

---The gate a faction's fleet here has at its back.
---@param entry SpawnedFaction
---@return Entity|nil
function WarFrontSystem:gateOf(entry)
    local home = self:homeOf(entry)
    local gate = home and self.game.gates[home]
    return gate and Registry:hasEntity(gate) and gate or nil
end

---A faction's ship went through the gate on a jump order: it and its crew are the history's again, in the
---system it left for, and its fleet regroups for `regroupS` before it comes here again.
---@param ship Entity
---@param to integer
---@return boolean departed False while it has to wait
function WarFrontSystem:departed(ship, to)
    local live = liveHistory()
    if live:yearUnderWay() or not live.system then return false end
    local spawned, entry = nil, nil
    for _, agent in ipairs(SpawnerSystem:getAgents()) do
        if agent.entity == ship then spawned = agent break end
    end
    local ownership = ship:get(require("Modules.Economy.Components").Ownership)
    for _, faction in ipairs(SpawnerSystem.factions) do
        if ownership and faction.leader.id == ownership:getOwner() then entry = faction break end
    end
    if not spawned or not entry then return false end
    local worth = require("Shared.Economy.HullClasses"):weightOf(spawned.kind)
    if not moveShips(entry, live.system, to, worth) then return false end
    self.regroupUntil[entry] = self.time + Config.game.admirals.regroupS
    local crew = require("Modules.People.Managers.PeopleManager"):membersOf(ship)
    Log.Info("[WarFront] %s left for system %s", spawned.name, tostring(to))
    require("Modules.Spawning.Managers.ShipRemoval").takeOut(SpawnerSystem, spawned)
    for _, member in ipairs(crew) do
        if Registry:hasEntity(member.person) then Registry:destroyEntity(member.person) end
    end
    return true
end

---Ships the history's fleet of a faction sent here since: they come through its front's gate.
---@param entry SpawnedFaction
---@param worth number In solo hulls
---@return boolean came
function WarFrontSystem:reinforce(entry, worth)
    local front, live = self:frontOf(entry), liveHistory()
    if not front or not live.system or not targetOf(front) or self:regrouping(entry) then return false end
    local ships = WarFleetDefs.compose(worth)
    return moveShips(entry, nil, live.system, WarFleetDefs.worthOf(ships)) and self:arrive(front, entry, ships)
end

---@return number seconds To the next wave, or until an admiral's next call is heard
function WarFrontSystem:interval()
    return self.waveIntervalS * (1 + (SimRandom.get("WarFrontSystem"):getUniform() * 2 - 1) * self.waveJitter)
end

---@param e EventData
function WarFrontSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    for _, front in ipairs(self.fronts) do
        if self.time >= front.nextWaveAt then
            local ships, attacker = self:waveOf(front)
            -- With none to come, or once they are sent, the next is due an interval on; else as soon as it can.
            if not ships or not attacker or (hullsReady(ships, attacker) and self:sendWave(front)) then
                front.nextWaveAt = self.time + self:interval()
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
