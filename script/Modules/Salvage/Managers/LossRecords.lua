-- What a lost ship was, taken in the moment before it is destroyed: once it is gone its job is ended
-- and its last attacker forgotten. The record goes on its wreck as the wreck's log
-- (`WreckLogComponent`) and into the `ShipLost` world event.

local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local NameComponent = require("Modules.Core.Components.NameComponent")

---@class LossRecord
---@field name string
---@field kind string
---@field faction Entity|nil
---@field owner Entity|nil Who owned it (its cargo's owner: a person, a station, a faction's leader)
---@field cargo table<integer, integer>
---@field jobKind string|nil
---@field jobItem integer|nil
---@field jobFrom Entity|nil
---@field jobTo Entity|nil
---@field killer Entity|nil
---@field killerName string|nil
---@field killerFaction Entity|nil
---@field lostAt number

local LossRecords = {}

local function alive(id)
    local entity = id and Entity(id)
    return entity and Registry:hasEntity(entity) and entity or nil
end

---The record of `ship`, read before it is destroyed.
---@param ship Entity
---@param name string Its name
---@param kind string Its `ShipKindDefs` key
---@param killerId integer|nil The entity id of what hit it last (`CrewSystem.lastAttacker`)
---@return LossRecord
function LossRecords.of(ship, name, kind, killerId)
    local cargo = {}
    local inventory = ship:get(Economy.Inventory)
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        local quantity = InventoryManager:count(inventory, itemId)
        if quantity > 0 then cargo[itemId] = quantity end
    end
    local record = {
        name = name, kind = kind, cargo = cargo,
        faction = FactionManager:factionOf(ship),
        owner = alive(ship:get(Economy.Ownership) and ship:get(Economy.Ownership):getOwner()),
        lostAt = require("Modules.Economy.Systems.MarketplaceSystem"):now(),
    }
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local job = agent and agent.job
    if job then
        record.jobKind, record.jobItem = job.kind, job.itemId
        record.jobFrom, record.jobTo = alive(job.source), alive(job.destination)
    end
    local killer = alive(killerId)
    if killer then
        local nameCmp = killer:get(NameComponent)
        record.killer, record.killerName = killer, nameCmp and nameCmp:getName() or nil
        record.killerFaction = FactionManager:factionOf(killer)
    end
    return record
end

return LossRecords
