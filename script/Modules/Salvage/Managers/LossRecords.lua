-- What a lost ship was, taken in the moment before it is destroyed: once it is gone its job is ended
-- and its last attacker forgotten. The record goes on its wreck as the wreck's log
-- (`WreckLogComponent`) and into the `ShipLost` world event.

local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Fitting = require("Modules.Fitting.Components")
local SavedFit = require("Modules.Fitting.SavedFit")

---@class LossRecord
---@field name string
---@field kind string
---@field faction Entity|nil
---@field owner Entity|nil Who owned it (its cargo's owner: a person, a station, a faction's leader)
---@field cargo table<integer, integer>
---@field modules table<string, ModuleRecord|false>|nil Its modules as they were, by slot id
---@field jobKind string|nil
---@field jobItem integer|nil
---@field jobFrom Entity|nil
---@field jobTo Entity|nil
---@field killer Entity|nil
---@field killerName string|nil
---@field killerFaction Entity|nil
---@field lostAt number

local LossRecords = {}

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
    local slots = ship:get(Fitting.Slots)
    local fit = slots and SavedFit.record(slots)
    local record = {
        name = name, kind = kind, cargo = cargo, modules = fit and fit.modules,
        faction = FactionManager:factionOf(ship),
        owner = Registry:alive(ship:get(Economy.Ownership) and ship:get(Economy.Ownership):getOwner()),
        lostAt = require("Modules.Economy.Systems.MarketplaceSystem"):now(),
    }
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local job = agent and agent.job
    if job then
        record.jobKind, record.jobItem = job.kind, job.itemId
        record.jobFrom, record.jobTo = Registry:alive(job.source), Registry:alive(job.destination)
    end
    local killer = Registry:alive(killerId)
    if killer then
        local nameCmp = killer:get(NameComponent)
        record.killer, record.killerName = killer, nameCmp and nameCmp:getTrueName() or nil
        record.killerFaction = FactionManager:factionOf(killer)
    end
    return record
end

return LossRecords
