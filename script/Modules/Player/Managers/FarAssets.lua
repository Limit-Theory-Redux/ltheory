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
---it held and the orders it had. While the player is away it waits as it was.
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
---@field bySystem table<integer, FarAssetsRecord>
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
    self.losses = {}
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
---roots, and every entity that goes with them (parts, cargo stacks, crews).
---@return Entity[] roots, table<integer, boolean> only
function FarAssets:collect()
    local player, flown = PlayerManager:getPlayer(), PlayerManager:getShip()
    local roots, only = {}, {}
    if not player then return roots, only end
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
        roots[#roots + 1] = entity
        take(entity)
        for _, member in ipairs(PeopleManager:membersOf(entity)) do take(member.person) end
    end
    for _, entry in ipairs(spawner:getAgents()) do root(entry.entity) end
    for station in Registry:view(ConstructComponents.SpaceStation) do root(station) end
    return roots, only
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
    for system, record in pairs(self.bySystem) do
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
end

---Sums each far ship's loss hazard over `dt` and loses those past their threshold.
---@param system integer
---@param record FarAssetsRecord
---@param dt number
---@param now number
function FarAssets:risk(system, record, dt, now)
    local hazard = self.lossPerS * self:danger(system) * dt
    for _, w in ipairs(record.work or {}) do
        if not w.lost and w.threshold then
            w.hazard = w.hazard + hazard
            if w.hazard >= w.threshold then
                w.lost = true
                record.rate = record.rate - w.rate
                record.lost = (record.lost or 0) + 1
                self.losses[#self.losses + 1] = { name = w.name, system = system, at = now }
                Log.Info("FarAssets: %s was lost in system %d", w.name, system)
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
    for _, r in pairs(self.bySystem) do
        ships, stations, systems = ships + r.ships - (r.lost or 0), stations + r.stations, systems + 1
    end
    return ships, stations, systems
end

---The losses the player has not been told of, taken off the list.
---@return { name: string, system: integer, at: number }[]
function FarAssets:takeLosses()
    local list = self.losses
    self.losses = {}
    return list
end

---Writes what the player owns in the system they are leaving into its record; the teardown then
---destroys it with the system. Nothing is written when they own nothing there.
---@param systemId integer
---@return integer count The ships and stations written
function FarAssets:leave(systemId)
    if not systemId then return 0 end
    local roots, only = self:collect()
    if #roots == 0 then return 0 end
    SaveGame.loadSchemas()
    local ctx = SaveContext("save")
    local list = EntitySerializer.save(ctx, Registry, { only = only, names = gameNames() })
    local sections = {}
    for _, s in ipairs(list) do sections[s.id] = { version = s.version, data = s.data } end
    local ships, stations, names, work, rate = 0, 0, {}, {}, 0
    local NameComponent = require("Modules.Core.Components.NameComponent")
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    for _, e in ipairs(roots) do
        local name = e:get(NameComponent)
        name = name and name:getName() or tostring(e)
        names[#names + 1] = name
        if e:get(ConstructComponents.SpaceStation) then
            stations = stations + 1
        else
            ships = ships + 1
            local commander = PeopleManager:commanderOf(e)
            local index = commander and ctx.indexOf[commander.id]
            if index then
                local r, keep = self:rateOf(e, now)
                local u = uniform(systemId * 7919 + index * 104729 + now * 1000)
                work[#work + 1] = { index = index, name = name, rate = r, keep = keep, earned = 0, hazard = 0,
                    threshold = -math.log(u) }
                rate = rate + r
            end
        end
    end
    self.bySystem[systemId] = { sections = sections, ships = ships, stations = stations, names = names,
        work = work, rate = rate, earned = 0, paidTo = now, lost = 0 }
    Log.Info("FarAssets: %d ships and %d stations of the player's kept in system %d (%d entities, %d references let go), making %.2f credits a second",
        ships, stations, systemId, sections[EntitySerializer.ENTITIES].data.count, ctx.report.dangling, rate)
    return #roots
end

---Brings back what the player left in the system they enter (`leave`), after its world is built:
---their ships and stations where they were, with their parts, cargo, crews and orders.
---@param systemId integer
---@return Entity[] entities The entities made, by the record's index
function FarAssets:enter(systemId)
    local record = systemId and self.bySystem[systemId]
    if not record then return {} end
    self:settle()
    self.bySystem[systemId] = nil
    SaveGame.loadSchemas()
    local ctx = SaveContext("load")
    for id, name in pairs(gameNames()) do ctx.byKey[name] = id end
    local entities = EntitySerializer.load(ctx, Registry, record.sections)
    -- The ships lost while the player was away go, and their crews with them.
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
    -- What each ship made away goes on its books, as earned before wages, so its rate holds.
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
    Log.Info("FarAssets: %d ships and %d stations of the player's back in system %d (%d lost), %.0f credits made away%s",
        record.ships - (record.lost or 0), record.stations, systemId, record.lost or 0, record.earned or 0, #lines > 0 and (" (" .. table.concat(lines, "; ") .. ")") or "")
    return entities
end

---What the player has in each system they are not in, for their lists.
---@return { system: integer, name: string, ships: integer, stations: integer, names: string[], rate: number, earned: number, lost: integer }[]
function FarAssets:summary()
    local out = {}
    for system, r in pairs(self.bySystem) do
        out[#out + 1] = { system = system, name = self:systemName(system), ships = r.ships - (r.lost or 0),
            stations = r.stations, names = r.names,
            rate = r.rate or 0, earned = r.earned or 0, lost = r.lost or 0 }
    end
    table.sort(out, function(a, b) return a.system < b.system end)
    return out
end

return FarAssets()
