local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")
local SaveContext = require("Core.Save.SaveContext")
local EntitySerializer = require("Core.Save.EntitySerializer")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---The player's ships and stations in the star systems the player is not in. A jump tears down the
---system the player leaves (`LimitTheoryRedux:leaveSystem`); what the player owns there (their fleet
---but the ship they fly, and their stations, with their parts, cargo and crews) is first written into
---a record of that system, the way a save writes the world (`EntitySerializer`, of that part alone),
---and comes back from it when the player enters the system again (`enter`): where it was, with what
---it held and the orders it had. Each ship and station is a record of its own (with its parts, cargo
---and crew), so each can be ordered on its own.
---
---Orders: the player may send a far ship to another system (`order`; `recall` sends every ship of a
---system to the player's). An order goes by data link through the gates: it reaches the ship
---`linkS` seconds a jump after it is given. Then the ship flies the route the player knows
---(`GalaxyRoute.plan`), `jumpS` seconds a jump, earning nothing on the way. It arrives in the player's
---system at the edge toward where it came from (out of that gate's mouth), or, elsewhere, joins that
---system's records.
---
---While the player is away, each ship goes on earning at its own rate (`rateOf`): what it made for
---the player in the system, net of its purchases and its crew's wages, over the time it worked. The
---player's account gets it as the economy's clock runs (`settle`), and the ship's books show it when
---the player is back. A stranded escort, or a ship that earned nothing, earns nothing away.
---
---A far ship may be lost, as ships are in a live system: at the measured rate of the live economy's
---losses (`lossPerS`), the more where the history says the system is fought over (`danger`). Each ship
---has a hazard threshold drawn when the player leaves; once its summed hazard passes it, the ship is
---lost: it earns no more, the player is told (`losses`), and it and its crew are gone when the player
---comes back.
---
---A record refers to the player and the ship they fly by name (`game:player`, `game:ship`), so it
---outlives a save and a load (`player.farAssets`); a reference to anything else outside it (a station
---of the system, a ship it followed) is not kept, as a save keeps no reference to what it doesn't hold.
---@class FarAssets
---@field bySystem table<integer, FarAssetsRecord[]> Each system's records, a ship or station each
---@field travelling FarAssetsTravel[] Ships flying between systems on an order
---@field notices string[] What the player is told: orders that reached a ship, arrivals, no routes
---@field game LimitTheoryRedux|nil The running game: its galaxy and the system the player is in
local FarAssets = Class("FarAssets", function(self)
    self:clear()
end)

---@class FarAssetsRecord
---@field sections table<string, { version: integer, data: table }> As a save's (`EntitySerializer`)
---@field ships integer
---@field stations integer
---@field names string[] The ships' and stations' names, for the player's lists
---@field work FarAssetsWork[] Each ship's work while away
---@field rate number Credits a second the ships make together, net (negative: they cost)
---@field earned number Credits they made since the player left
---@field paidTo number The economy's time the player's account is paid to
---@field lost integer Ships lost since the player left
---@field root integer|nil The ship's or station's index in the record
---@field order { to: integer, reachAt: number }|nil An order on its way by data link

---@class FarAssetsTravel
---@field record FarAssetsRecord
---@field from integer The system it left
---@field to integer
---@field path integer[] The systems on its route, `from` and `to` included
---@field arriveAt number The economy's time it arrives

---@class FarAssetsWork
---@field index integer The ship's commander's index in the record (`EntitySerializer`)
---@field name string
---@field rate number Credits a second, net
---@field keep number The share of what it earns the owner keeps, after wages
---@field earned number Credits made since the player left
---@field hazard number Summed loss hazard since the player left
---@field threshold number The hazard at which it is lost (-log of a uniform draw)
---@field lost boolean|nil

-- A ship is judged by its own books after this many economy seconds of work; a younger one by the
-- others of its kind in the system.
FarAssets.minAge = 600
-- What a far ship's books go under.
FarAssets.category = "far fleet"
-- A ship's chance of being lost a second of game time in a system at peace: the live economy's losses
-- a day over its fleet (`CivRates.measured`, 24-hour `Testbeds/EconomySim` runs).
do
    local measured = require("Shared.History.CivRates").measured
    FarAssets.lossPerS = measured.shipsLostPerDay / measured.fleetPerSystem / 86400
end
-- How much likelier a loss is in a system the history says is contested, or that no faction holds.
FarAssets.dangerContested = 3
FarAssets.dangerUnheld = 2
-- Seconds of game time an order takes to reach a far ship, a jump between the player and it.
FarAssets.linkS = 20
-- Seconds of game time a far ship takes for a jump on an order: flying to the gate and the lane.
FarAssets.jumpS = 180
-- Losses the player has not been told of yet, the oldest first.
---@type { name: string, system: integer, at: number }[]
FarAssets.losses = {}

---How much likelier than at peace a far ship is lost in a system (`lossPerS`), from the history.
---@param systemId integer
---@return number
function FarAssets:danger(systemId)
    local genesis = require("Modules.History").Genesis.last
    local system = genesis and genesis.model and genesis.model.systems[systemId]
    if not system then return 1 end
    if system.contested then return self.dangerContested end
    if not system.owner then return self.dangerUnheld end
    return 1
end

-- A uniform draw in (0, 1) from a seed (a Lehmer step), for the loss thresholds: the same record
-- gives the same thresholds.
local STREAM_M = 2147483647
local function uniform(seed)
    local x = math.floor(seed) % (STREAM_M - 1) + 1
    for _ = 1, 3 do x = (x * 48271) % STREAM_M end
    return x / STREAM_M
end

---Forgets every record (a game ended or another starts).
function FarAssets:clear()
    self.bySystem = {}
    self.travelling = {}
    self.losses = {}
    self.notices = {}
end

---The game the records belong to (its galaxy, the system the player is in).
---@param game LimitTheoryRedux
function FarAssets:setGame(game)
    self.game = game
end

---The names that stand for the entities a record may refer to outside itself: the player and the
---ship they fly, kept through a jump.
---@return table<integer, string> byId
local function gameNames()
    local names = {}
    local player, ship = PlayerManager:getPlayer(), PlayerManager:getShip()
    if player then names[player.id] = "game:player" end
    if ship then names[ship.id] = "game:ship" end
    return names
end

---What the player owns in the system they are in, but the ship they fly: their ships' and stations'
---roots, each with every entity that goes with it (parts, cargo stacks, crew).
---@return { root: Entity, only: table<integer, boolean> }[]
function FarAssets:collect()
    local player, flown = PlayerManager:getPlayer(), PlayerManager:getShip()
    local out, only = {}, nil
    if not player then return out end
    local function owned(entity)
        local ownership = entity:get(Economy.Ownership)
        return ownership and ownership:getOwner() == player.id and entity ~= flown
    end
    local function take(entity)
        if not entity or only[entity.id] or not Registry:hasEntity(entity) then return end
        only[entity.id] = true
        local children = entity:get(CoreComponents.Children)
        if children then
            for child in children:iterChildren() do take(child) end
        end
        local inventory = entity:get(Economy.Inventory)
        if inventory then
            for _, stacks in pairs(inventory:getInventory()) do
                for _, stack in pairs(stacks) do take(stack) end
            end
        end
    end
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local seen = {}
    local function root(entity)
        if seen[entity.id] or not Registry:hasEntity(entity) or not owned(entity) then return end
        seen[entity.id] = true
        only = {}
        take(entity)
        for _, member in ipairs(PeopleManager:membersOf(entity)) do take(member.person) end
        out[#out + 1] = { root = entity, only = only }
    end
    for _, entry in ipairs(spawner:getAgents()) do root(entry.entity) end
    for station in Registry:view(ConstructComponents.SpaceStation) do root(station) end
    return out
end

---The share of what a ship earns its owner keeps: what is left after its employed crew's wages.
---@param ship Entity
---@return number
local function keepOf(ship)
    local CrewRoles = require("Shared.Definitions.CrewRoleDefs")
    local keep = 1
    if Config.game.people.wages then
        for _, member in ipairs(PeopleManager:membersOf(ship)) do
            local role = CrewRoles[member.role]
            if role and role.share and PeopleManager:employerOf(member.person) then keep = keep - role.share end
        end
    end
    return math.max(0, keep)
end

---A ship's net credits a second for its owner, from its books (`EconomyAgentComponent`): earned less
---wages and purchases, over the time it worked; nil while it has worked less than `minAge`.
---@param agent EconomyAgentComponent
---@param keep number
---@param now number
---@return number|nil
local function ownRate(agent, keep, now)
    local age = agent.joined and now - agent.joined or 0
    if age < FarAssets.minAge then return nil end
    return (agent.earned * keep - agent.spent) / age
end

---What a ship of the player's makes a second while away: its own rate, or, new, the mean of the
---system's ships of its kind that have worked long enough (theirs with this ship's wages); 0 without.
---@param ship Entity
---@param now number
---@return number rate, number keep
function FarAssets:rateOf(ship, now)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not agent then return 0, 1 end
    local keep = keepOf(ship)
    if agent.orders == "escort" then return 0, keep end
    local own = ownRate(agent, keep, now)
    if own then return own, keep end
    local sum, n = 0, 0
    for _, other in Registry:view(Economy.EconomyAgent) do
        if other ~= agent and other.kind == agent.kind then
            local r = ownRate(other, keep, now)
            if r then sum, n = sum + r, n + 1 end
        end
    end
    return n > 0 and sum / n or 0, keep
end

---Pays the player what their far ships made since the last payment (or takes what they cost, while
---the account holds it).
---@param now number|nil The economy's time; its clock's by default
function FarAssets:settle(now)
    now = now or require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local player = PlayerManager:getPlayer()
    local account = player and player:get(Economy.PlayerBankAccount)
    for system, records in pairs(self.bySystem) do
        for _, record in ipairs(records) do self:pay(system, record, account, now) end
    end
    -- On the way, a ship earns nothing; it runs the risk of a system at peace.
    for _, t in ipairs(self.travelling) do
        local dt = now - (t.record.paidTo or now)
        if dt > 0 then self:risk(nil, t.record, dt, now) end
        t.record.paidTo = now
    end
    self:advance(now)
end

---Pays the player what one record's ships made since its last payment, and sums their risk.
---@param system integer
---@param record FarAssetsRecord
---@param account PlayerBankAccount|nil
---@param now number
function FarAssets:pay(system, record, account, now)
    local dt = now - (record.paidTo or now)
    if dt > 0 and record.rate and record.rate ~= 0 then
        local credits = record.rate * dt
        local AccountManager = require("Modules.Economy.Managers.AccountManager")
        local paid = credits > 0 and AccountManager:deposit(account, credits, FarAssets.category)
            or credits < 0 and AccountManager:withdraw(account, -credits, FarAssets.category)
        if paid then
            record.earned = (record.earned or 0) + credits
            for _, w in ipairs(record.work or {}) do
                if not w.lost then w.earned = w.earned + w.rate * dt end
            end
        end
    end
    if dt > 0 then self:risk(system, record, dt, now) end
    record.paidTo = now
end

---Sums each far ship's loss hazard over `dt` and loses those past their threshold.
---@param system integer|nil Nil between systems: the risk of a system at peace
---@param record FarAssetsRecord
---@param dt number
---@param now number
function FarAssets:risk(system, record, dt, now)
    local hazard = self.lossPerS * (system and self:danger(system) or 1) * dt
    for _, w in ipairs(record.work or {}) do
        if not w.lost and w.threshold then
            w.hazard = w.hazard + hazard
            if w.hazard >= w.threshold then
                w.lost = true
                record.rate = record.rate - w.rate
                record.lost = (record.lost or 0) + 1
                self.losses[#self.losses + 1] = { name = w.name, system = system, at = now }
                Log.Info("FarAssets: %s was lost in system %s", w.name, tostring(system))
            end
        end
    end
end

---The name of the galaxy's system `id`, from the history (or its number).
---@param id integer
---@return string
function FarAssets:systemName(id)
    local genesis = require("Modules.History").Genesis.last
    local system = genesis and genesis.model and genesis.model.systems[id]
    return system and system.name or ("System " .. tostring(id))
end

---How many ships and stations the player has away, in how many systems.
---@return integer ships, integer stations, integer systems
function FarAssets:counts()
    local ships, stations, systems = 0, 0, 0
    for _, records in pairs(self.bySystem) do
        if #records > 0 then systems = systems + 1 end
        for _, r in ipairs(records) do
            ships, stations = ships + r.ships - (r.lost or 0), stations + r.stations
        end
    end
    for _, t in ipairs(self.travelling) do ships = ships + t.record.ships - (t.record.lost or 0) end
    return ships, stations, systems
end

---The losses the player has not been told of, taken off the list.
---@return { name: string, system: integer, at: number }[]
function FarAssets:takeLosses()
    local list = self.losses
    self.losses = {}
    return list
end

---Writes one ship's or station's record (`leave`): its entities, and its work while away.
---@param systemId integer
---@param root Entity
---@param only table<integer, boolean>
---@param now number
---@return FarAssetsRecord record, SaveContext ctx
function FarAssets:write(systemId, root, only, now)
    local ctx = SaveContext("save")
    local list = EntitySerializer.save(ctx, Registry, { only = only, names = gameNames() })
    local sections = {}
    for _, s in ipairs(list) do sections[s.id] = { version = s.version, data = s.data } end
    local NameComponent = require("Modules.Core.Components.NameComponent")
    local name = root:get(NameComponent)
    name = name and name:getName() or tostring(root)
    local record = { sections = sections, ships = 0, stations = 0, names = { name }, work = {}, rate = 0, earned = 0,
        paidTo = now, lost = 0, root = ctx.indexOf[root.id] }
    if root:get(ConstructComponents.SpaceStation) then
        record.stations = 1
    else
        record.ships = 1
        local commander = PeopleManager:commanderOf(root)
        local index = commander and ctx.indexOf[commander.id]
        if index then
            local r, keep = self:rateOf(root, now)
            local u = uniform(systemId * 7919 + root.id * 104729 + now * 1000)
            record.work[1] = { index = index, name = name, rate = r, keep = keep, earned = 0, hazard = 0,
                threshold = -math.log(u) }
            record.rate = r
        end
    end
    return record, ctx
end

---Writes what the player owns in the system they are leaving into its records, a ship or station
---each; the teardown then destroys it with the system.
---@param systemId integer
---@param game LimitTheoryRedux|nil
---@return integer count The ships and stations written
function FarAssets:leave(systemId, game)
    if game then self:setGame(game) end
    if not systemId then return 0 end
    local roots = self:collect()
    if #roots == 0 then return 0 end
    SaveGame.loadSchemas()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local records = self.bySystem[systemId] or {}
    self.bySystem[systemId] = records
    local ships, stations, entities, dangling, rate = 0, 0, 0, 0, 0
    for _, r in ipairs(roots) do
        local record, ctx = self:write(systemId, r.root, r.only, now)
        records[#records + 1] = record
        ships, stations, rate = ships + record.ships, stations + record.stations, rate + record.rate
        entities = entities + record.sections[EntitySerializer.ENTITIES].data.count
        dangling = dangling + ctx.report.dangling
    end
    Log.Info("FarAssets: %d ships and %d stations of the player's kept in system %d (%d entities, %d references let go), making %.2f credits a second",
        ships, stations, systemId, entities, dangling, rate)
    return #roots
end

---Loads one record into the live system: its entities, less a lost ship and its crew; its crew among
---the spawner's people again; what its ship made away on its books.
---@param record FarAssetsRecord
---@return Entity|nil root The ship or station, unless lost
function FarAssets:load(record)
    SaveGame.loadSchemas()
    local ctx = SaveContext("load")
    for id, name in pairs(gameNames()) do ctx.byKey[name] = id end
    local entities = EntitySerializer.load(ctx, Registry, record.sections)
    -- A ship lost while the player was away goes, and its crew with it.
    for _, w in ipairs(record.work or {}) do
        local commander = w.lost and entities[w.index]
        local ship = commander and Registry:hasEntity(commander) and PeopleManager:postOf(commander)
        if ship then
            for _, member in ipairs(PeopleManager:membersOf(ship)) do Registry:destroyEntity(member.person) end
            Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
        if commander and Registry:hasEntity(commander) then Registry:destroyEntity(commander) end
    end
    -- The crews are the spawner's people again (their needs and wages), as when they were hired.
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local People = require("Modules.People.Components")
    for _, e in pairs(entities) do
        if Registry:hasEntity(e) and e:get(People.Person) and not spawner.known[e.id] then
            spawner.known[e.id] = true
            spawner.people[#spawner.people + 1] = e
        end
    end
    -- What its ship made away goes on its books, as earned before wages, so its rate holds.
    for _, w in ipairs(record.work or {}) do
        local commander = not w.lost and entities[w.index]
        local agent = commander and Registry:hasEntity(commander) and commander:get(Economy.EconomyAgent)
        if agent and w.earned ~= 0 then
            if w.earned > 0 then
                agent:addEarnings("away", w.keep > 0 and w.earned / w.keep or w.earned)
            else
                agent.spent = agent.spent - w.earned
            end
        end
    end
    local lines = ctx:reportLines()
    if #lines > 0 then Log.Info("FarAssets: %s: %s", record.names[1] or "?", table.concat(lines, "; ")) end
    local root = record.root and entities[record.root]
    return root and Registry:hasEntity(root) and root or nil
end

---Brings back what the player left in the system they enter (`leave`), after its world is built:
---their ships and stations where they were, with their parts, cargo, crews and orders. An order on
---its way to one of them is dropped: the player is there to give it.
---@param systemId integer
---@param game LimitTheoryRedux|nil
---@return Entity[] roots The ships and stations back
function FarAssets:enter(systemId, game)
    if game then self:setGame(game) end
    local records = systemId and self.bySystem[systemId]
    if not records then return {} end
    self:settle()
    records = self.bySystem[systemId] or {}
    self.bySystem[systemId] = nil
    local roots, ships, stations, lost, earned = {}, 0, 0, 0, 0
    for _, record in ipairs(records) do
        local root = self:load(record)
        if root then roots[#roots + 1] = root end
        ships, stations = ships + record.ships - (record.lost or 0), stations + record.stations
        lost, earned = lost + (record.lost or 0), earned + (record.earned or 0)
    end
    Log.Info("FarAssets: %d ships and %d stations of the player's back in system %d (%d lost), %.0f credits made away",
        ships, stations, systemId, lost, earned)
    return roots
end

---The jumps between two systems on the player's known routes (`GalaxyRoute.plan`), or nil.
---@param from integer
---@param to integer
---@return integer[]|nil path
function FarAssets:route(from, to)
    local galaxy = self.game and self.game.galaxy
    if not galaxy then return nil end
    return require("Modules.Travel.Managers.GalaxyRoute").plan(galaxy, from, to)
end

---Sends the far ship of record `index` in `system` to system `to`. The order reaches it after the
---data link's delay (`linkS` a jump from the player's system); it flies once it has it (`advance`).
---Returns when it reaches the ship, or nil and why not.
---@param system integer
---@param index integer
---@param to integer
---@return number|nil reachAt, string|nil why
function FarAssets:order(system, index, to)
    local record = self.bySystem[system] and self.bySystem[system][index]
    if not record then return nil, "no such asset" end
    if record.stations > 0 then return nil, "a station stays where it is" end
    if not record.root then return nil, "kept with others (an older save's record)" end
    if record.ships - (record.lost or 0) <= 0 then return nil, "lost" end
    if to == system then return nil, "already there" end
    local here = self.game and self.game.galaxySystem
    local link = here and self:route(here, system)
    if not link then return nil, "no data link to it" end
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    record.order = { to = to, reachAt = now + self.linkS * (#link - 1) }
    return record.order.reachAt
end

---Sends every far ship in `system` to the player's system (`order`). Returns how many were ordered
---and when the order reaches them.
---@param system integer
---@return integer count, number|nil reachAt
function FarAssets:recall(system)
    local here = self.game and self.game.galaxySystem
    if not here then return 0 end
    local count, reachAt = 0, nil
    for i in ipairs(self.bySystem[system] or {}) do
        local at = self:order(system, i, here)
        if at then count, reachAt = count + 1, at end
    end
    return count, reachAt
end

---Puts a ship that came in on an order at the live system's edge toward the system it came from,
---out of that gate's mouth when there is one, a little apart from others.
---@param ship Entity
---@param from integer
---@param n integer How many came in before it
function FarAssets:placeArrival(ship, from, n)
    local game = self.game
    local PhysicsComponents = require("Modules.Physics.Components")
    local rb = ship:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if not body or not game then return end
    local at
    local gate = game.gates and game.gates[from]
    if gate then
        local mouth, mouthR = require("Modules.Travel.Managers.GateManager"):mouthOf(gate)
        at = Position(mouth.x + mouthR * (0.5 + n), mouth.y + mouthR * 0.25, mouth.z)
    else
        local edge = game:systemEdgeToward(from)
        local r = math.max(1, body:getBoundingRadius())
        at = Position(edge.x + r * 4 * n, edge.y + r * 2, edge.z)
    end
    body:setPos(at)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Carries out the orders that reached their ships, and brings in the ships that arrived: into the
---live system when it is where they go (not while a jump builds it), into that system's records
---elsewhere.
---@param now number
function FarAssets:advance(now)
    for system, records in pairs(self.bySystem) do
        for i = #records, 1, -1 do
            local record = records[i]
            local order = record.order
            if order and order.reachAt <= now then
                record.order = nil
                local path = self:route(system, order.to)
                if path then
                    table.remove(records, i)
                    self.travelling[#self.travelling + 1] = { record = record, from = system, to = order.to, path = path,
                        arriveAt = now + self.jumpS * (#path - 1) }
                    self.notices[#self.notices + 1] = format("%s left %s for %s", record.names[1], self:systemName(system),
                        self:systemName(order.to))
                else
                    self.notices[#self.notices + 1] = format("%s knows no route to %s", record.names[1],
                        self:systemName(order.to))
                end
            end
        end
        if #records == 0 then self.bySystem[system] = nil end
    end
    local game = self.game
    local jumping = game and game.loadJob and not game.loadJob.done
    local arrived = 0
    for i = #self.travelling, 1, -1 do
        local t = self.travelling[i]
        local live = game and game.galaxySystem == t.to
        if t.arriveAt <= now and not (live and jumping) then
            table.remove(self.travelling, i)
            t.record.paidTo = now
            local from = t.path[#t.path - 1] or t.from
            if live then
                local ship = self:load(t.record)
                if ship then
                    self:placeArrival(ship, from, arrived)
                    arrived = arrived + 1
                end
            else
                local records = self.bySystem[t.to] or {}
                self.bySystem[t.to] = records
                records[#records + 1] = t.record
            end
            if t.record.ships - (t.record.lost or 0) > 0 then
                self.notices[#self.notices + 1] = format("%s arrived in %s", t.record.names[1], self:systemName(t.to))
                Log.Info("FarAssets: %s arrived in system %d from %d", t.record.names[1], t.to, from)
            end
        end
    end
end

---What the player is told of their far ships (orders carried out, arrivals), taken off the list.
---@return string[]
function FarAssets:takeNotices()
    local list = self.notices
    self.notices = {}
    return list
end

---What the player has in each system they are not in, for their lists.
---@return { system: integer, name: string, ships: integer, stations: integer, names: string[], rate: number, earned: number, lost: integer, ordered: integer, reachAt: number|nil }[]
function FarAssets:summary()
    local out = {}
    for system, records in pairs(self.bySystem) do
        local row = { system = system, name = self:systemName(system), ships = 0, stations = 0, names = {}, rate = 0,
            earned = 0, lost = 0, ordered = 0 }
        for _, r in ipairs(records) do
            row.ships, row.stations = row.ships + r.ships - (r.lost or 0), row.stations + r.stations
            row.rate, row.earned, row.lost = row.rate + (r.rate or 0), row.earned + (r.earned or 0), row.lost + (r.lost or 0)
            for _, n in ipairs(r.names) do row.names[#row.names + 1] = n end
            if r.order then
                row.ordered = row.ordered + 1
                row.reachAt = math.max(row.reachAt or 0, r.order.reachAt)
            end
        end
        out[#out + 1] = row
    end
    table.sort(out, function(a, b) return a.system < b.system end)
    return out
end

---The far ships flying between systems on an order, the soonest to arrive first.
---@return { name: string, from: integer, to: integer, arriveAt: number }[]
function FarAssets:journeys()
    local out = {}
    for _, t in ipairs(self.travelling) do
        if t.record.ships - (t.record.lost or 0) > 0 then
            out[#out + 1] = { name = t.record.names[1], from = t.from, to = t.to, arriveAt = t.arriveAt }
        end
    end
    table.sort(out, function(a, b) return a.arriveAt < b.arriveAt end)
    return out
end

return FarAssets()
