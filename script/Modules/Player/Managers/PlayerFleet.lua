local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ConstructComponents = require("Modules.Constructs.Components")
local PlayerComponents = require("Modules.Player.Components")

-- Design: doc/script/player.md

---The player's fleet: the ships they buy at a shipyard (`SpawnerSystem:sellShip`), crewed by the
---player's employees, whose captains work for the player (what they earn goes to the player's
---account through the ship's ownership), and the standing orders the player gives each captain
---(`EconomyAgentComponent.Orders`): any work, trade, mining, security, or escorting the player's ship.
---A project the player sets for their own ships (`takers` own) is worked by this fleet.
---
---Groups, the classic way: Ctrl+digit puts the ships picked now (`selected`) in group 0 to 9, a digit
---picks a group again (`FleetGroupKeys`). A ship may be in several groups; its groups are kept on it
---(`FleetGroupComponent`). The picked ships are the ones direct orders go to (`command`: follow the
---player's ship, hold, or resume the standing orders; `AgentCommands`).
---@class PlayerFleet
---@field selection { group: integer|nil, ids: integer[] } The ships picked now, and the group they are, if one
local PlayerFleet = Class("PlayerFleet", function(self)
    self.selection = { group = nil, ids = {} }
end)

-- Groups 0 to 9, one for each digit key.
PlayerFleet.GROUPS = 10

-- The kinds a shipyard sells the player.
PlayerFleet.Kinds = { "Hauler", "Miner", "Fighter" }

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

---Whether `ship` is one of the player's own ships in the system, not the one they fly.
---@param ship Entity|nil
---@return boolean
function PlayerFleet:owns(ship)
    local player = PlayerManager:getPlayer()
    if not player or not ship or not Registry:hasEntity(ship) or ship == PlayerManager:getShip() then return false end
    local ownership = ship:get(Economy.Ownership)
    return ownership ~= nil and ownership:getOwner() == player.id and agentOf(ship) ~= nil
end

---The player's own ships in the system (not the one they fly), in the order they were bought.
---@return Entity[]
function PlayerFleet:ownShips()
    local list = {}
    for _, entry in ipairs(spawner():getAgents()) do
        if self:owns(entry.entity) then list[#list + 1] = entry.entity end
    end
    return list
end

---@param n integer
local function checkGroup(n)
    assert(type(n) == "number" and n >= 0 and n < PlayerFleet.GROUPS and n % 1 == 0, "a fleet group is 0 to 9")
end

---The player's ships in the system that are in group `n`.
---@param n integer 0 to 9
---@return Entity[]
function PlayerFleet:group(n)
    checkGroup(n)
    local list = {}
    for _, ship in ipairs(self:ownShips()) do
        local groups = ship:get(PlayerComponents.FleetGroup)
        if groups and groups:has(n) then list[#list + 1] = ship end
    end
    return list
end

---The groups a ship is in (1 to 9, then 0).
---@param ship Entity
---@return integer[]
function PlayerFleet:groupsOf(ship)
    local groups = ship and Registry:hasEntity(ship) and ship:get(PlayerComponents.FleetGroup)
    return groups and groups:groups() or {}
end

---@param ship Entity
---@return FleetGroupComponent
local function groupsCmp(ship)
    local groups = ship:get(PlayerComponents.FleetGroup)
    if not groups then
        groups = PlayerComponents.FleetGroup()
        ship:add(groups)
    end
    return groups
end

---Makes group `n` exactly these of the player's ships (Ctrl+digit): the others in the system leave it,
---each keeps its other groups. Ships not the player's are skipped. How many are in it now.
---@param n integer 0 to 9
---@param ships Entity[]
---@return integer count
function PlayerFleet:assignGroup(n, ships)
    checkGroup(n)
    local chosen, count = {}, 0
    for _, ship in ipairs(ships) do
        if self:owns(ship) and not chosen[ship.id] then
            chosen[ship.id] = true
            count = count + 1
        end
    end
    for _, ship in ipairs(self:ownShips()) do
        local on = chosen[ship.id] == true
        local groups = ship:get(PlayerComponents.FleetGroup)
        if on then
            groupsCmp(ship):set(n, true)
        elseif groups then
            groups:set(n, false)
        end
    end
    return count
end

---Puts one of the player's ships in group `n`, or takes it out (the Fleets screen's toggles).
---@param ship Entity
---@param n integer 0 to 9
---@param on boolean
---@return boolean done
function PlayerFleet:setInGroup(ship, n, on)
    checkGroup(n)
    if not self:owns(ship) then return false end
    groupsCmp(ship):set(n, on)
    return true
end

---Picks these of the player's ships to take orders; `group` names the group they are, if one.
---@param ships Entity[]
---@param group integer|nil
---@return Entity[] picked The player's own ships among them
function PlayerFleet:select(ships, group)
    local ids, picked, seen = {}, {}, {}
    for _, ship in ipairs(ships) do
        if self:owns(ship) and not seen[ship.id] then
            seen[ship.id] = true
            ids[#ids + 1] = ship.id
            picked[#picked + 1] = ship
        end
    end
    self.selection = { group = group, ids = ids }
    return picked
end

---Picks group `n`'s ships (a digit key). An empty group picks nothing.
---@param n integer 0 to 9
---@return Entity[]
function PlayerFleet:selectGroup(n)
    return self:select(self:group(n), n)
end

---Picks every one of the player's ships in the system (a digit pressed twice).
---@return Entity[]
function PlayerFleet:selectAll()
    return self:select(self:ownShips(), nil)
end

---Adds a ship to the picked ships, or takes it out when it is in them (a shift click on the map).
---@param ship Entity
---@return boolean picked Whether it is picked now
function PlayerFleet:togglePicked(ship)
    if not self:owns(ship) then return false end
    local ships, found = {}, false
    for _, picked in ipairs(self:selected()) do
        if picked == ship then found = true else ships[#ships + 1] = picked end
    end
    if not found then ships[#ships + 1] = ship end
    self:select(ships, nil)
    return not found
end

---The picked ships still the player's and in the system.
---@return Entity[]
function PlayerFleet:selected()
    local list = {}
    for _, id in ipairs(self.selection.ids) do
        local ship = Registry:getEntityById(id)
        if ship and self:owns(ship) then list[#list + 1] = ship end
    end
    return list
end

---Whether a ship is among the picked ones.
---@param ship Entity
---@return boolean
function PlayerFleet:isPicked(ship)
    if not ship then return false end
    for _, id in ipairs(self.selection.ids) do
        if id == ship.id then return self:owns(ship) end
    end
    return false
end

-- What each direct order is called when the player is told it was taken.
local COMMAND_NAMES = { follow = "Following you", hold = "Holding position", attack = "Attacking", guard = "Guarding",
    dock = "Docking", resume = "Back to standing orders" }

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or tostring(entity)
end

---The target an order goes to when the caller names none: the player's ship for "follow"; the
---player's target for "attack"; for "guard" the player's target when it isn't hostile, else the
---player's ship; for "dock" the player's target when it is a station (else the nearest that will have
---them).
---@param kind string
---@return Entity|nil
function PlayerFleet:targetFor(kind)
    local own = PlayerManager:getShip()
    local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
    if kind == "follow" then return own end
    if kind == "attack" then return picked end
    if kind == "guard" then
        local FactionManager = require("Modules.Factions.Managers.FactionManager")
        local friendly = picked and not FactionManager:isHostile(FactionManager:factionOf(PlayerManager:getPlayer()),
            FactionManager:factionOf(picked))
        return friendly and picked or own
    end
    if kind == "dock" then
        return picked and picked:get(require("Modules.Docking.Components").DockingPorts) and picked or nil
    end
    return nil
end

---Gives the player's ships a direct order (`AgentCommands`): "follow" the player's ship, "hold" where
---they are, "attack" a target (the player's, by default) until it dies, "guard" a ship or station,
---"dock" at a station, or "resume" their standing orders. Each ordered ship ends its job first; a
---contract job is given up, and the player is told. A ship that can't take the order (an unarmed
---one told to attack or guard) is skipped and says why. Ships not the player's are skipped.
---@param ships Entity[]
---@param kind string "follow", "hold", "attack", "guard", "dock" or "resume"
---@param target Entity|nil What the order is about (`targetFor` when nil)
---@return { ordered: Entity[], gaveUp: { ship: Entity, what: string }[], cant: { ship: Entity, why: string }[] }
function PlayerFleet:command(ships, kind, target)
    local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
    local result = { ordered = {}, gaveUp = {}, cant = {} }
    if not COMMAND_NAMES[kind] then return result end
    target = target or self:targetFor(kind)
    for _, ship in ipairs(ships) do
        local agent = self:owns(ship) and agentOf(ship)
        if agent and kind == "resume" then
            if agent.command then
                AgentCommands:lift(ship, agent)
                result.ordered[#result.ordered + 1] = ship
            end
        elseif agent then
            local why = AgentCommands:canTake(ship, kind, target)
            if why then
                result.cant[#result.cant + 1] = { ship = ship, why = why }
            else
                local what = AgentCommands:issue(ship, agent, kind, target)
                result.ordered[#result.ordered + 1] = ship
                if what then result.gaveUp[#result.gaveUp + 1] = { ship = ship, what = what } end
            end
        end
    end
    local InGame = require("UI.HmGui.Views.Gameplay.InGame")
    local n = #result.ordered
    if n > 0 then
        local about = (kind == "attack" or kind == "guard") and target and (" " .. nameOf(target)) or ""
        InGame:noticef("%s%s: %s", COMMAND_NAMES[kind], about, n == 1 and "1 ship" or string.format("%d ships", n))
    end
    for _, g in ipairs(result.gaveUp) do InGame:noticef("%s gave up its %s", nameOf(g.ship), g.what) end
    for _, c in ipairs(result.cant) do InGame:noticef("%s can't: %s", nameOf(c.ship), c.why) end
    return result
end

---The direct order a ship of the player's flies (`AgentCommands`), or nil.
---@param ship Entity
---@return string|nil
function PlayerFleet:commandOf(ship)
    local agent = self:owns(ship) and agentOf(ship)
    return agent and agent.command or nil
end

---Forgets the picked ships (a load, a new game).
function PlayerFleet:clearSelection()
    self.selection = { group = nil, ids = {} }
end

return PlayerFleet()
