local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ConstructComponents = require("Modules.Constructs.Components")

-- Design: doc/script/player.md

---The player's fleet: the ships they buy at a shipyard (`SpawnerSystem:sellShip`), crewed by the
---player's employees, whose captains work for the player (what they earn goes to the player's
---account through the ship's ownership), and the standing orders the player gives each captain
---(`EconomyAgentComponent.Orders`): any work, trade, mining, security, or escorting the player's ship.
---A project the player sets for their own ships (`takers` own) is worked by this fleet.
---@class PlayerFleet
local PlayerFleet = Class("PlayerFleet", function(self) end)

-- The kinds a shipyard sells the player, and the orders in the order a button cycles them.
PlayerFleet.Kinds = { "Hauler", "Miner", "Fighter" }
PlayerFleet.OrderCycle = { "any", "trade", "mine", "security", "escort" }

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---The ships a station sells the player, with the price and whether a hull is in stock now: none at
---a station that sells none.
---@param station Entity|nil
---@return { kind: string, price: number, inStock: boolean }[]
function PlayerFleet:offers(station)
    if not station or not Registry:hasEntity(station) then return {} end
    local price, inStock = spawner():shipPriceAt(station)
    if not price then return {} end
    local offers = {}
    for _, kind in ipairs(PlayerFleet.Kinds) do
        offers[#offers + 1] = { kind = kind, price = math.floor(price), inStock = inStock }
    end
    return offers
end

---Buys a ship of `kind` at the station for the player. Nil when it can't be had (none sold there,
---no hull in stock, not enough credits).
---@param station Entity
---@param kind string
---@return Entity|nil ship
function PlayerFleet:buy(station, kind)
    local player = PlayerManager:getPlayer()
    if not player then return nil end
    return spawner():sellShip(player, kind, station)
end

---@param ship Entity
---@return EconomyAgentComponent|nil
local function agentOf(ship)
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---@class PlayerFleetRow
---@field ship Entity
---@field name string
---@field kind string
---@field activity string
---@field orders string
---@field earned number
---@field cargo integer Units held
---@field projectId integer|nil The open project it is assigned to (`assign`)

---The player's ships (not the one they fly), in the order they were bought.
---@return PlayerFleetRow[]
function PlayerFleet:ships()
    local player = PlayerManager:getPlayer()
    if not player then return {} end
    local rows = {}
    for _, entry in ipairs(spawner():getAgents()) do
        local ship = entry.entity
        local ownership = Registry:hasEntity(ship) and ship:get(Economy.Ownership)
        if ownership and ownership:getOwner() == player.id and ship ~= PlayerManager:getShip() then
            local agent = agentOf(ship)
            local name = ship:get(NameComponent)
            local inventory = ship:get(Economy.Inventory)
            local units = 0
            for itemId in pairs(inventory and inventory:getInventory() or {}) do
                units = units + InventoryManager:count(inventory, itemId)
            end
            rows[#rows + 1] = {
                ship = ship, name = name and name:getName() or tostring(ship), kind = entry.kind,
                activity = agent and agent:getActivity() or "starting", orders = agent and agent.orders or "any",
                earned = agent and agent.earned or 0, cargo = units, projectId = self:assignedTo(ship),
            }
        end
    end
    return rows
end

---Gives one of the player's ships standing orders (`EconomyAgentComponent.Orders`); "escort" escorts
---the ship the player flies, and only an armed ship takes it (an unarmed one could only park). Its
---captain takes them at its next choice of work.
---@param ship Entity
---@param orders string
---@return boolean
function PlayerFleet:setOrders(ship, orders)
    local player, agent = PlayerManager:getPlayer(), agentOf(ship)
    local ownership = ship:get(Economy.Ownership)
    if not player or not agent or not ownership or ownership:getOwner() ~= player.id then return false end
    if not Economy.EconomyAgent.Orders[orders] then return false end
    if orders == "escort" and not ship:get(ConstructComponents.WeaponControl) then return false end
    agent.orders = orders
    agent.escortWardId = orders == "escort" and PlayerManager:getShip() and PlayerManager:getShip().id or nil
    return true
end

---Assigns one of the player's ships to a project (one of the player's, or a contract it may take),
---or frees it with nil: while the project is open its captain takes that project's contracts only,
---at its next choice of work, whatever its standing orders.
---@param ship Entity
---@param project Entity|nil
---@return boolean
function PlayerFleet:assign(ship, project)
    local player, agent = PlayerManager:getPlayer(), agentOf(ship)
    local ownership = ship:get(Economy.Ownership)
    if not player or not agent or not ownership or ownership:getOwner() ~= player.id then return false end
    agent.projectId = project and project.id or nil
    return true
end

---The open project the ship is assigned to, or nil.
---@param ship Entity
---@return integer|nil projectId
function PlayerFleet:assignedTo(ship)
    local agent = agentOf(ship)
    local project = agent and agent.projectId and Registry:getEntityById(agent.projectId)
    local data = project and project:get(require("Modules.Projects.Components.ProjectComponent"))
    return data and data:isOpen() and project.id or nil
end

---Gives the ship the next standing orders in `OrderCycle`.
---@param ship Entity
---@return string|nil orders
function PlayerFleet:cycleOrders(ship)
    local agent = agentOf(ship)
    if not agent then return nil end
    local index = 1
    for i, orders in ipairs(PlayerFleet.OrderCycle) do
        if orders == agent.orders then index = i end
    end
    local nextOrders = PlayerFleet.OrderCycle[index % #PlayerFleet.OrderCycle + 1]
    self:setOrders(ship, nextOrders)
    return nextOrders
end

return PlayerFleet()
