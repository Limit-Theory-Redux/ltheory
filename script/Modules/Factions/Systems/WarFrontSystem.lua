local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FactionsComponents = require("Modules.Factions.Components")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local GateManager = require("Modules.Travel.Managers.GateManager")
local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local WarFleetDefs = require("Shared.Definitions.WarFleetDefs")
local CivRates = require("Shared.History.CivRates")
local HomeFleets = require("Shared.History.HomeFleets")
local SimRandom = require("Shared.Helpers.SimRandom")
local Seeder = require("Shared.History.Seeder")
local NameCulture = require("Shared.History.NameCulture")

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
    -- The ships of a wing come through one after the other, this long apart.
    self.arriveEveryS = 0.25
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

---@class WarArrival A wing on its way through a gate
---@field gate Entity
---@field toward integer The system it comes from
---@field entry SpawnedFaction
---@field ships { kind: string, count: integer }[]
---@field kinds string[] The kind of each of its ships, in the order they come
---@field came Entity[]
---@field front WarFront|nil The front it strikes on
---@field nextAt number When the next ship is due, by this system's clock

---Forgets the fronts (another system, or the game ended). Ships of a wing that were still to come stay where the
---history has them, next door.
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
    ---@type WarArrival[] The wings on their way through a gate, one after the other
    self.arrivals = {}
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
        -- A system the player's faction governs is the player's to defend, not a front of the history's.
        if enemy and gate and Registry:hasEntity(gate) and not model.factions[enemy].player then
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

---A gate of the live system was built anew: its front, if it has one, comes out of the new one.
---@param toward integer The system it leads to
---@param gate Entity
function WarFrontSystem:regate(toward, gate)
    for _, front in ipairs(self.fronts) do
        if front.toward == toward then front.gate = gate end
    end
end

---Puts a defender on a war footing: its battle group needs no budget, and its war chest pays once.
---@param entry SpawnedFaction
function WarFrontSystem:warFooting(entry)
    entry.warFooting = true
    if entry.warChestPaid then return end
    entry.warChestPaid = true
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

---What a front's attacker is after (`targetOf`).
---@param front WarFront
---@return Entity|nil
function WarFrontSystem:targetOf(front) return targetOf(front) end

---The live history, which knows what a live ship stands for.
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---The ships a faction can spare in another system, worth in solo hulls here; none while its fleet that
---withdrew regroups or a wing of its is on its way here.
---@param entry SpawnedFaction
---@param system integer The history's system
---@return number
function WarFrontSystem:spareIn(entry, system)
    local model = historyModel()
    local there = model and model.systems[system]
    local holding = there and entry.history and model:holding(there, entry.history)
    if not holding or self:regrouping(entry) or self:arriving(entry) then return 0 end
    -- (Its home fleet stays where it is.)
    local spare = holding.fleet - HomeFleets.worthAt(holding)
        - holding.stations * CivRates.fleetPerStation * self.garrisonShare
    return math.max(0, spare) / liveHistory():shipRatio(entry.history)
end

---Whether a faction's fleet withdrew from here not long ago.
---@param entry SpawnedFaction
---@return boolean
function WarFrontSystem:regrouping(entry)
    return self.time < (self.regroupUntil[entry] or 0)
end

---Whether a wing of a faction is on its way through a gate.
---@param entry SpawnedFaction
---@return boolean
function WarFrontSystem:arriving(entry)
    for _, arrival in ipairs(self.arrivals) do
        if arrival.entry == entry then return true end
    end
    return false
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

---Moves ships between the history's holdings of a faction, so that its fleet stays as large as it was. Its
---callers wait while the history steps (`yearUnderWay`), which moves the fleets itself.
---@param entry SpawnedFaction
---@param from integer|nil The history's system they leave; nil for ships it has nowhere yet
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

---The next ship of a wing comes through the gate: in one step the history has it here and it is here, so whatever
---the player does meanwhile (a save, a jump), each ship is in one place.
---@param arrival WarArrival
---@return boolean came False when no more come
function WarFrontSystem:bringShip(arrival)
    local entry, gate, count = arrival.entry, arrival.gate, #arrival.came
    local kind = arrival.kinds[count + 1]
    local model, live = historyModel(), liveHistory()
    if not kind or not model or not live.system or self:regrouping(entry) then return false end
    if not Registry:hasEntity(gate) or not Registry:hasEntity(entry.leader) then return false end
    -- The history may have sent them elsewhere since.
    local worth = WarFleetDefs.worthOf({ { kind = kind, count = 1 } })
    local there = model:holding(model.systems[arrival.toward], entry.history)
    if not there or there.fleet < worth * live:shipRatio(entry.history) - 1e-6 then return false end
    if not moveShips(entry, arrival.toward, live.system, worth) then return false end
    local mouth, radius, forward, right = GateManager:frameOf(gate)
    local along = self.arriveAt * radius + math.floor(count / 5) * self.spacing
    local side = ((count % 5) - 2) * self.spacing
    local position = Position(mouth.x + forward.x * along + right.x * side,
        mouth.y + forward.y * along + right.y * side, mouth.z + forward.z * along + right.z * side)
    local ship = SpawnerSystem:spawnAgent({ kind = kind, position = position, owner = entry.leader,
        awaitsOrders = true })
    GatePassageSystem:come(ship, gate)
    arrival.came[count + 1] = ship
    AdmiralSystem:join(entry, { ship }, true)
    return true
end

---A wing is here, or as much of it as comes: its admiral decides again, and the strike is told of.
---@param arrival WarArrival
function WarFrontSystem:arrived(arrival)
    local entry, came, front = arrival.entry, arrival.came, arrival.front
    if #came == 0 then return end
    AdmiralSystem:complete(entry)
    Log.Info("[WarFront] %d of %d ships of %s through the gate to %s", #came, #arrival.kinds,
        tostring(entry.entity:get(FactionsComponents.Faction):getName()), tostring(arrival.toward))
    local target = front and targetOf(front)
    if not front or not target then return end
    front.waves = front.waves + 1
    front.came = came
    WorldEvents:report("WarStrike", { attacker = entry.entity, target = target, ships = #came,
        wave = WarFleetDefs.nameOf(arrival.ships) })
end

---Brings the ships due, a wing at a time. None while the history steps: it moves the fleets itself then.
function WarFrontSystem:bringArrivals()
    local arrival = self.arrivals[1]
    if not arrival or self.time < arrival.nextAt then return end
    arrival.nextAt = self.time + self.arriveEveryS
    if liveHistory():yearUnderWay() or self:bringShip(arrival) then return end
    table.remove(self.arrivals, 1)
    self:arrived(arrival)
end

---Sends a wing of a faction through a gate to its admiral's fleet: of the ships it has in the system behind it. They
---come one by one (`bringShip`).
---@param gate Entity
---@param toward integer The system it leads to
---@param entry SpawnedFaction
---@param ships { kind: string, count: integer }[]
---@param front WarFront|nil
function WarFrontSystem:send(gate, toward, entry, ships, front)
    local kinds = {}
    for _, s in ipairs(ships) do
        for _ = 1, s.count do kinds[#kinds + 1] = s.kind end
    end
    self.arrivals[#self.arrivals + 1] = { gate = gate, toward = toward, entry = entry, ships = ships, kinds = kinds,
        came = {}, front = front, nextAt = self.time }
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
    self:send(front.gate, front.toward, attacker, ships, front)
    return true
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
    self.callAt[entry] = self.time + self:interval()
    self:send(gate, toward, entry, ships, self:frontOf(entry, toward))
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
    -- The history has them behind the gate until they come.
    if not moveShips(entry, nil, front.toward, WarFleetDefs.worthOf(ships)) then return false end
    self:send(front.gate, front.toward, entry, ships, front)
    return true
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
    self:bringArrivals()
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
