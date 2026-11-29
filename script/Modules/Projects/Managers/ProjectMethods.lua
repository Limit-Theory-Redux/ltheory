local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")

-- Design: doc/script/projects.md

---@param id integer|nil
---@return Entity|nil
local function alive(id)
    if not id then return nil end
    local entity = Entity(id)
    return Registry:hasEntity(entity) and entity or nil
end

---How projects are planned and followed: each kind's methods (`ProjectDefs`), and the contracts
---they post on the job board. The planner `ProjectSystem` uses (`plan`, `step`, `childEnded`).
---
---**Haul** (Supply): a contract on the job board for the station's input: every unit delivered to
---the station's bid earns a fee on top of the price, paid out of the project's escrow, at most
---`feeShare` of the item's start price and what the escrow holds for the units still wanted.
---@class ProjectMethods
local ProjectMethods = {}

ProjectMethods.feeShare = 0.35
-- A Fleet project orders one ship at a time, at most this often; a ship order gives up after this long.
ProjectMethods.orderEveryS = 30
ProjectMethods.orderGiveUpS = 900

---What buys ships for projects (the spawner, which knows the shipyards): `estimate(role)` the price
---of one, `count(ownerId, role)` the owner's ships of the role, `order(project, data)` buys one out of
---the project's escrow and spawns it, returning true when it did.
---@type table|nil
local shipyard = nil

---@param hook table { estimate, count, order }
function ProjectMethods.setShipyard(hook)
    shipyard = hook
end

-- Who may take a project's contracts, as the job planner reads it.
ProjectMethods.TakerCodes = { anyone = 0, allied = 1, own = 2 }

---The owner entity of a ship (its Ownership's owner), or the ship itself.
---@param ship Entity
---@return integer
function ProjectMethods.ownerIdOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner() or ship.id
end

---Whether a ship may take a project's contracts (`ProjectDefs.Takers`): its owner's own ships, the
---owner's faction, or anyone not hostile to the owner.
---@param data ProjectComponent
---@param ship Entity
---@return boolean
function ProjectMethods.mayTake(data, ship)
    local takers = data.takers or ProjectDefs.Takers.Anyone
    if takers == ProjectDefs.Takers.Own then return ProjectMethods.ownerIdOf(ship) == data.ownerId end
    local owner = alive(data.ownerId)
    local ownerFaction = owner and FactionManager:factionOf(owner)
    local shipFaction = FactionManager:factionOf(ship)
    if takers == ProjectDefs.Takers.Allied then
        return ownerFaction ~= nil and shipFaction ~= nil and ownerFaction.id == shipFaction.id
    end
    return not FactionManager:isHostile(ownerFaction, shipFaction)
end

---@param data ProjectComponent
---@return integer
local function stillWanted(data)
    local t = data.target
    local station = alive(t.station)
    local inventory = station and station:get(Economy.Inventory)
    local have = inventory and InventoryManager:count(inventory, t.item) or 0
    return math.max(0, (t.quantity or 0) - have)
end

---The fee a unit of a Haul contract pays now.
---@param data ProjectComponent
---@return integer
function ProjectMethods.haulFee(data)
    local wanted = stillWanted(data)
    if wanted <= 0 then return 0 end
    local cap = MarketplaceSystem:getStartPrice(data.target.item) * ProjectMethods.feeShare
    return math.floor(math.min(cap, data.escrow / wanted))
end

local Methods = {
    -- BuildShip: buy a hull at a shipyard (or from no shipyard, at the spawner's price) out of escrow.
    OrderAtShipyard = {
        usable = function() return shipyard ~= nil end,
        start = function(project, data) data.note = "ordering at a shipyard" end,
        step = function(project, data)
            if shipyard.order(project, data) then
                data.note = "ship built"
                ProjectManager:finish(project, "done")
            else
                data.note = string.format("waiting for a hull (escrow %d)", data.escrow)
            end
        end,
    },
    -- Fleet: one BuildShip at a time while the owner has fewer ships of the role than the target,
    -- each funded from the owner's account.
    BuildEach = {
        usable = function() return shipyard ~= nil end,
        start = function(project, data) data.nextOrderAt = 0 end,
        step = function(project, data)
            local t = data.target
            local have = shipyard.count(data.ownerId, t.role)
            local building = 0
            for _, childId in ipairs(data.children) do
                local child = alive(childId)
                local childData = child and child:get(ProjectComponent)
                if childData and childData:isOpen() then building = building + 1 end
            end
            data.note = string.format("%d of %d %s, %d on order", have, t.count, t.role, building)
            local now = MarketplaceSystem:now()
            if have + building < t.count and building == 0 and now >= (data.nextOrderAt or 0) then
                data.nextOrderAt = now + ProjectMethods.orderEveryS
                ProjectManager:create({ kind = "BuildShip", ownerId = data.ownerId, parentId = project.id,
                    fundFromOwner = true, budget = math.ceil(shipyard.estimate(t.role) * 1.1),
                    target = { role = t.role }, failIf = { "After", time = now + ProjectMethods.orderGiveUpS } })
            end
        end,
    },
    Haul = {
        usable = function(data)
            local station = alive(data.target.station)
            return station ~= nil and station:get(Economy.Marketplace) ~= nil and data.escrow > 0
        end,
        start = function(project, data)
            data.contract = { kind = "haul", station = data.target.station, item = data.target.item,
                fee = ProjectMethods.haulFee(data) }
            data.note = string.format("haul contract, %d a unit", data.contract.fee)
        end,
        step = function(project, data)
            local contract = data.contract
            if not contract then return end
            contract.fee = ProjectMethods.haulFee(data)
            data.note = string.format("haul contract, %d a unit, %d wanted", contract.fee, stillWanted(data))
        end,
    },
}

---Chooses the first usable method of the project's kind not tried yet and starts it; with none
---left, the project fails.
---@param project Entity
---@param data ProjectComponent
function ProjectMethods.plan(project, data)
    local def = ProjectDefs.get(data.kind)
    for _, name in ipairs(def and def.methods or {}) do
        local method = Methods[name]
        if method and not data.tried[name] and method.usable(data) then
            data.method, data.status = name, "active"
            method.start(project, data)
            return
        end
    end
    if def and #def.methods > 0 then
        local anyKnown = false
        for _, name in ipairs(def.methods) do anyKnown = anyKnown or Methods[name] ~= nil end
        -- A kind whose methods aren't built yet waits; one whose methods all failed fails.
        if anyKnown then ProjectManager:finish(project, "failed") end
    end
end

---@param project Entity
---@param data ProjectComponent
function ProjectMethods.step(project, data)
    local method = data.method and Methods[data.method]
    if method and method.step then method.step(project, data) end
end

---A sub-project ended: a failed one makes its parent try its next method.
---@param parent Entity
---@param data ProjectComponent
---@param child Entity
---@param status string
function ProjectMethods.childEnded(parent, data, child, status)
    -- A standing project (a fleet) just orders again later.
    local def = ProjectDefs.get(data.kind)
    if def and def.standing then return end
    if status == "failed" and data.method then
        data.tried[data.method] = true
        data.method, data.status, data.contract = nil, "planning", nil
    end
end

---The open contracts of a kind, keyed `station:item`, each `{ project, data, fee }`.
---@param kind string
---@return table<string, table>
function ProjectMethods.contracts(kind)
    local found = {}
    for project, data in Registry:view(ProjectComponent) do
        local c = data:isOpen() and data.contract
        if c and c.kind == kind and c.fee > 0 then
            local key = c.station .. ":" .. c.item
            local best = found[key]
            if not best or c.fee > best.fee then found[key] = { project = project, data = data, fee = c.fee } end
        end
    end
    return found
end

return ProjectMethods
