local Registry = require("Core.ECS.Registry")
local Factions = require("Modules.Factions.Components")
local CivRates = require("Shared.History.CivRates")

-- Design: doc/script/factions.md (governed space)

---Who governs the star system's space, and each planet's: the system's governor from the history
---(`Shared/History/Seeder`), and a planet's the faction that holds most of the stations placed at it when
---that is not the system's governor. A station placed at a planet is in that planet's space; any other
---place is in the system's.
---
---The governor takes a levy of the market taxes paid in its space (`MarketplaceSystem`): a share by its
---kind of state (`CivRates.levy`), as in the history.
---
---The record is the system's: `clear` forgets it for another system, and it is saved
---(`Modules/Factions/Save`).
---@class TerritoryManager
local TerritoryManager = Class("TerritoryManager", function(self)
    self:clear()
end)

-- Each `Enums.FactionType` by its name, for the levy's kinds of state.
local KIND_NAME = {}
for name, value in pairs(Enums.FactionType) do
    if type(value) == "number" then KIND_NAME[value] = name end
end
-- Kinds of state that take no levy: a pirate realm takes tolls and protection money (`PirateRealmSystem`).
local UNGOVERNED = { Marauders = true }

---Forgets the record (another system, or the game ended).
function TerritoryManager:clear()
    ---@type integer|nil The faction entity that governs the system
    self.system = nil
    ---@type table<integer, integer> Planet entity id -> the faction entity that governs its space
    self.planets = {}
    ---@type table<integer, integer> Station entity id -> the planet entity it was placed at
    self.stations = {}
end

---@param faction Entity|nil
function TerritoryManager:setSystemGovernor(faction)
    self.system = faction and faction.id or nil
end

---@param planet Entity
---@param faction Entity|nil
function TerritoryManager:setPlanetGovernor(planet, faction)
    self.planets[planet.id] = faction and faction.id or nil
end

---Records that `station` was placed at `planet`: it is in that planet's space.
---@param station Entity
---@param planet Entity
function TerritoryManager:place(station, planet)
    self.stations[station.id] = planet.id
end

---@return Entity|nil faction The system's governor
function TerritoryManager:systemGovernor()
    return Registry:alive(self.system)
end

---The faction that governs the space an entity is in: its planet's governor for a station placed at a
---planet that has one, else the system's.
---@param entity Entity|integer|nil
---@return Entity|nil faction
function TerritoryManager:governorOf(entity)
    local id = type(entity) == "table" and entity.id or entity
    local planet = id and self.stations[id]
    local governor = planet and Registry:alive(self.planets[planet])
    return governor or Registry:alive(self.system)
end

---The faction that governs the space at a planet: its own governor when it has one, else the system's.
---@param planet Entity
---@return Entity|nil faction
function TerritoryManager:governorAt(planet)
    return Registry:alive(self.planets[planet.id]) or Registry:alive(self.system)
end

---The planet a station was placed at, or nil.
---@param station Entity
---@return Entity|nil
function TerritoryManager:planetOf(station)
    return Registry:alive(self.stations[station.id])
end

---The share of the taxes in its space a governor takes: by its kind of state, none for one that
---takes none.
---@param governor Entity
---@return number share 0..1
function TerritoryManager:levyOf(governor)
    local faction = governor and governor:get(Factions.Faction)
    local kind = faction and KIND_NAME[faction:getType()]
    if not kind or UNGOVERNED[kind] then return 0 end
    return CivRates.levy[kind] or 0
end

return TerritoryManager()
