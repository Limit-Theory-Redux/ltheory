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

---Forgets every record (a game ended or another starts).
function FarAssets:clear()
    self.bySystem = {}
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
    local ships, stations, names = 0, 0, {}
    local NameComponent = require("Modules.Core.Components.NameComponent")
    for _, e in ipairs(roots) do
        if e:get(ConstructComponents.SpaceStation) then stations = stations + 1 else ships = ships + 1 end
        local name = e:get(NameComponent)
        names[#names + 1] = name and name:getName() or tostring(e)
    end
    self.bySystem[systemId] = { sections = sections, ships = ships, stations = stations, names = names }
    Log.Info("FarAssets: %d ships and %d stations of the player's kept in system %d (%d entities, %d references let go)",
        ships, stations, systemId, sections[EntitySerializer.ENTITIES].data.count, ctx.report.dangling)
    return #roots
end

---Brings back what the player left in the system they enter (`leave`), after its world is built:
---their ships and stations where they were, with their parts, cargo, crews and orders.
---@param systemId integer
---@return Entity[] entities The entities made, by the record's index
function FarAssets:enter(systemId)
    local record = systemId and self.bySystem[systemId]
    if not record then return {} end
    self.bySystem[systemId] = nil
    SaveGame.loadSchemas()
    local ctx = SaveContext("load")
    for id, name in pairs(gameNames()) do ctx.byKey[name] = id end
    local entities = EntitySerializer.load(ctx, Registry, record.sections)
    -- The crews are the spawner's people again (their needs and wages), as when they were hired.
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local People = require("Modules.People.Components")
    for _, e in pairs(entities) do
        if Registry:hasEntity(e) and e:get(People.Person) and not spawner.known[e.id] then
            spawner.known[e.id] = true
            spawner.people[#spawner.people + 1] = e
        end
    end
    local lines = ctx:reportLines()
    Log.Info("FarAssets: %d ships and %d stations of the player's back in system %d%s", record.ships, record.stations,
        systemId, #lines > 0 and (" (" .. table.concat(lines, "; ") .. ")") or "")
    return entities
end

---What the player has in each system they are not in, for their lists.
---@return { system: integer, ships: integer, stations: integer, names: string[] }[]
function FarAssets:summary()
    local out = {}
    for system, r in pairs(self.bySystem) do
        out[#out + 1] = { system = system, ships = r.ships, stations = r.stations, names = r.names }
    end
    table.sort(out, function(a, b) return a.system < b.system end)
    return out
end

return FarAssets()
