local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local CoreComponents = require("Modules.Core.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ConstructComponents = require("Modules.Constructs.Components")
local Factions = require("Modules.Factions.Components")
local PlayerComponents = require("Modules.Player.Components")
local HullClasses = require("Shared.Economy.HullClasses")
local EntityName = require("Shared.Helpers.EntityName")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")

-- Design: doc/script/player.md

---The player's fleet: the ships they buy at a shipyard (`PlayerShipyard`), crewed by the
---player's employees, whose captains work for the player (what they earn goes to the player's
---account through the ship's ownership), and the standing orders the player gives each captain
---(`EconomyAgentComponent.Orders`): any work, trade, mining, security, or escorting the player's ship.
---A project the player sets for their own ships (`takers` own) is worked by this fleet.
---
---Groups, the classic way: Ctrl+digit puts the ships picked now (`selected`) in group 0 to 9, a digit
---picks a group again (`FleetGroupKeys`). A ship may be in several groups; its groups are kept on it
---(`FleetGroupComponent`). The picked ships are the ones direct orders go to (`command`: follow the
---player's ship, hold, or resume the standing orders; `AgentCommands`). They may be the player's own ships or
---those a realm lent to them (`commands`); what only an owner can do (sell, name, set standing orders) goes by
---`owns`.
---@class PlayerFleet
---@field selection { group: integer|nil, ids: integer[] } The ships picked now, and the group they are, if one
local PlayerFleet = Class("PlayerFleet", function(self)
    self.selection = { group = nil, ids = {} }
end)

-- Groups 0 to 9, one for each digit key.
PlayerFleet.GROUPS = 10
-- The most characters a ship's name has.
PlayerFleet.NAME_LENGTH = 24
-- An assault is flown in wings of so many ships.
PlayerFleet.WING_SIZE = 8

---@return table Spawner (`SpawnerSystem`)
local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

---Buys a ship of `kind` at the station for the player (`PlayerShipyard:buy`): it joins the fleet. Nil
---when it can't be had.
---@param station Entity
---@param kind string
---@return Entity|nil ship
function PlayerFleet:buy(station, kind)
    return (require("Modules.Player.Managers.PlayerShipyard"):buy(station, kind))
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
---@field hull integer Its hull (`Enums.ShipHulls`)
---@field health number|nil Its hull's health
---@field maxHealth number|nil
---@field cargoMass number What its hold carries, by mass
---@field cargoCapacity number What its hold takes, by mass
---@field cargoWhat integer|nil The item it carries most of, by mass
---@field payouts number[] What its last jobs earned, the latest last (`EconomyAgentComponent.payouts`)
---@field state integer|nil Its captain's state (`Enums.EconomyAgentState`)
---@field job string|nil The kind of job it is on (`EconomyJob.kind`)
---@field item integer|nil The goods that job is about
---@field command string|nil Its direct order (`AgentCommands`); nil on its standing orders
---@field mines boolean Whether it carries a mining laser
---@field armed boolean Whether it carries weapons

---What a ship's hold carries: its mass, its capacity, and the item it holds most of by mass.
---@param inventory InventoryComponent|nil
---@return number mass, number capacity, integer|nil most
local function holdOf(inventory)
    if not inventory then return 0, 0, nil end
    local Items = require("Shared.Registries.Items")
    local most, mostMass = nil, 0
    for itemId in pairs(inventory:getInventory()) do
        local definition = Items:getDefinition(itemId)
        local mass = InventoryManager:count(inventory, itemId) * (definition and definition.mass or 0)
        if mass > mostMass then most, mostMass = itemId, mass end
    end
    return InventoryManager:getMass(inventory), inventory:getCapacity(), most
end

---Adds a ship's hull, hold, payouts, direct order and what it is fitted with to its row.
---@param row PlayerFleetRow
---@param agent EconomyAgentComponent|nil
local function addDetail(row, agent)
    local ship = row.ship
    local health = ship:get(CoreComponents.Health)
    row.sizeTier = HullClasses:tierOf(row.kind)
    row.health = health and health:getCurrentHealth() or nil
    row.maxHealth = health and health:getMaxHealth() or nil
    row.cargoMass, row.cargoCapacity, row.cargoWhat = holdOf(ship:get(Economy.Inventory))
    row.payouts = agent and agent.payouts or {}
    row.state, row.command = agent and agent.state, agent and agent.command
    row.job = agent and agent.job and agent.job.kind or nil
    row.mines = ship:get(Economy.MiningLaser) ~= nil
    row.armed = ship:get(ConstructComponents.WeaponControl) ~= nil
end

---The player's ships (not the one they fly), in the order they were bought.
---@return PlayerFleetRow[]
function PlayerFleet:ships()
    local player = PlayerManager:getPlayer()
    if not player then return {} end
    return self:rowsOf(function(ship)
        local ownership = ship:get(Economy.Ownership)
        return ownership ~= nil and ownership:getOwner() == player.id and ship ~= PlayerManager:getShip()
    end)
end

---The ships lent to the player (`isLent`), in the order they were built.
---@return PlayerFleetRow[]
function PlayerFleet:lentShips()
    return self:rowsOf(function(ship) return self:isLent(ship) end)
end

---@param listed fun(ship: Entity): boolean
---@return PlayerFleetRow[]
function PlayerFleet:rowsOf(listed)
    local rows = {}
    for _, entry in ipairs(spawner():getAgents()) do
        local ship = entry.entity
        if Registry:hasEntity(ship) and listed(ship) then
            local agent = agentOf(ship)
            local name = ship:get(NameComponent)
            local inventory = ship:get(Economy.Inventory)
            local units = 0
            for itemId in pairs(inventory and inventory:getInventory() or {}) do
                units = units + InventoryManager:count(inventory, itemId)
            end
            local row = {
                ship = ship, name = name and name:getName() or tostring(ship), kind = entry.kind,
                activity = agent and agent:getActivity() or "starting", orders = agent and agent.orders or "any",
                earned = agent and agent.earned or 0, cargo = units, projectId = self:assignedTo(ship),
                item = agent and agent.job and agent.job.itemId or nil,
            }
            addDetail(row, agent)
            rows[#rows + 1] = row
        end
    end
    return rows
end

---Names one of the player's ships, the one they fly too, by what the player typed (`EntityName.clean`).
---Everything that names the ship reads the new name from then on; what was written down before (a
---report's log) keeps the old one.
---@param ship Entity
---@param text string
---@return string|nil name As the ship is called now; nil when it can't be named that
function PlayerFleet:rename(ship, text)
    local name = EntityName.clean(text, PlayerFleet.NAME_LENGTH)
    local player = PlayerManager:getPlayer()
    if not name or not player or not Registry:hasEntity(ship) then return nil end
    local ownership, called = ship:get(Economy.Ownership), ship:get(NameComponent)
    local own = ship == PlayerManager:getShip() or ownership and ownership:getOwner() == player.id
    if not own or not called then return nil end
    called:rename(name)
    -- The spawner keeps each ship's name too: its wreck and the record of its loss are called by it.
    for _, entry in ipairs(spawner():getAgents()) do
        if entry.entity == ship then entry.name = name end
    end
    require("Modules.Player.Managers.PlayerAssets"):rebuild()
    return name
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
    ScreenEvents:report("orderGo")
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

---Whether a ship is one a realm the player serves lent to them (`Commissions`): it flies by their orders, and stays
---the realm's.
---@param ship Entity|nil
---@return boolean
function PlayerFleet:isLent(ship)
    local player = PlayerManager:getPlayer()
    local service = player and ship and Registry:hasEntity(ship) and ship:get(Factions.Service)
    return service ~= nil and service ~= false and service.ordersFrom == player.id and agentOf(ship) ~= nil
end

---Whether the player gives a ship its orders: one of their own, or one lent to them.
---@param ship Entity|nil
---@return boolean
function PlayerFleet:commands(ship)
    return self:owns(ship) or self:isLent(ship)
end

---The ships in the system the player gives orders to (not the one they fly), their own and those lent to them, in
---the order they were built.
---@return Entity[]
function PlayerFleet:ownShips()
    local list = {}
    for _, entry in ipairs(spawner():getAgents()) do
        if self:commands(entry.entity) then list[#list + 1] = entry.entity end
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
        if self:commands(ship) and not chosen[ship.id] then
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
    if not self:commands(ship) then return false end
    groupsCmp(ship):set(n, on)
    return true
end

---Picks these of the player's ships to take orders; `group` names the group they are, if one.
---@param ships Entity[]
---@param group integer|nil
---@return Entity[] picked The ships among them that take the player's orders
function PlayerFleet:select(ships, group)
    local ids, picked, seen = {}, {}, {}
    for _, ship in ipairs(ships) do
        if self:commands(ship) and not seen[ship.id] then
            seen[ship.id] = true
            ids[#ids + 1] = ship.id
            picked[#picked + 1] = ship
        end
    end
    self.selection = { group = group, ids = ids }
    if #picked > 0 then ScreenEvents:report(#picked > 1 and "pickMany" or "pick") end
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
    if not self:commands(ship) then return false end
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
        if ship and self:commands(ship) then list[#list + 1] = ship end
    end
    return list
end

---Whether a ship is among the picked ones.
---@param ship Entity
---@return boolean
function PlayerFleet:isPicked(ship)
    if not ship then return false end
    for _, id in ipairs(self.selection.ids) do
        if id == ship.id then return self:commands(ship) end
    end
    return false
end

-- Each direct order: what its slot on the order wheel says, what the lead ship answers when it is
-- taken, and what the HUD's group strip says the ships are doing (`%s`: the target's name).
local COMMAND_NAMES = { follow = "Follow me", hold = "Hold", attack = "Attack", assault = "Assault", guard = "Guard",
    dock = "Dock", jump = "Jump", resume = "Resume", move = "Move" }
local ACK = { follow = "forming on you", hold = "holding here", attack = "engaging %s", assault = "assaulting %s",
    guard = "guarding %s",
    dock = "docking at %s", jump = "jumping to %s", resume = "back to standing orders", move = "on the way" }
local DOING = { follow = "following you", hold = "holding", attack = "attacking %s", assault = "assaulting %s",
    guard = "guarding %s",
    dock = "docking at %s", jump = "jumping to %s", move = "moving" }
-- What each direct order is on the screens, once a ship takes it.
local ORDER_MOMENTS = { follow = "orderGo", hold = "orderStop", attack = "orderAttack", assault = "orderAttack",
    guard = "orderGuard", dock = "orderGo", jump = "orderGo", resume = "orderGo",
    move = "orderGo" }
-- The order wheel's slots, clockwise from the top.
PlayerFleet.WHEEL = { "attack", "guard", "dock", "resume", "hold", "follow" }
-- How long the latest acknowledgement stays news (HUD feeds' seconds).
PlayerFleet.ACK_S = 6

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    return EntityName.within(entity, tostring(entity))
end

---The target an order goes to when the caller names none: the player's ship for "follow"; the
---player's target for "attack" and "assault"; for "guard" the player's target when it isn't hostile, else the
---player's ship; for "dock" the player's target when it is a station (else the nearest that will have
---them).
---@param kind string
---@return Entity|nil
function PlayerFleet:targetFor(kind)
    local own = PlayerManager:getShip()
    local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
    if kind == "follow" then return own end
    if kind == "attack" or kind == "assault" then return picked end
    if kind == "guard" then
        local FactionManager = require("Modules.Factions.Managers.FactionManager")
        local friendly = picked and not FactionManager:isHostile(FactionManager:sideOf(PlayerManager:getPlayer()),
            FactionManager:factionOf(picked))
        return friendly and picked or own
    end
    if kind == "dock" then
        return picked and picked:get(require("Modules.Docking.Components").DockingPorts) and picked or nil
    end
    return nil
end

---What an order to attack or assault `target` costs besides: the end of the pass the player holds from
---its realm (`PirateRealmSystem:endPlayerPass`), in words. Nil when it costs none.
---@param kind string
---@param target Entity|integer|nil
---@return string|nil
function PlayerFleet:passNote(kind, target)
    if kind ~= "attack" and kind ~= "assault" then return nil end
    local realm = require("Modules.Factions.Systems.PirateRealmSystem"):passAgainst(target)
    return realm and string.format("ends your pass with %s", realm) or nil
end

---Gives the player's ships a direct order (`AgentCommands`): "follow" the player's ship, "hold" where
---they are, "attack" a target (the player's, by default) until it dies, "assault" one and what defends it,
---"guard" a ship or station,
---"dock" at a station, "move" to a point and hold there (`FleetOrders.spots`: each ship its own spot round it),
---or "resume" their standing orders. Each ordered ship ends its job first; a
---contract job is given up, and the player is told. A ship that can't take the order (an unarmed
---one told to attack or guard) is skipped and says why. Ships not the player's are skipped. An attack on
---a realm the player holds a pass of ends the pass, when a ship takes the order (`passNote`).
---@param ships Entity[]
---@param kind string "follow", "hold", "move", "attack", "assault", "guard", "dock", "jump" or "resume"
---@param target Entity|Position|nil What the order is about (`targetFor` when nil); the point to "move" to
---@param label string|nil What the ships are called in the acknowledgement ("Group 2"), if anything
---@return { ordered: Entity[], gaveUp: { ship: Entity, what: string }[], cant: { ship: Entity, why: string }[],
---ack: string }
function PlayerFleet:command(ships, kind, target, label)
    local FleetOrders = require("Modules.Economy.Managers.FleetOrders")
    local player = PlayerManager:getPlayer()
    if not COMMAND_NAMES[kind] or not player or kind == "move" and not target then return { ordered = {}, gaveUp = {}, cant = {} } end
    target = target or self:targetFor(kind)
    local own = {}
    for _, ship in ipairs(ships) do
        if self:commands(ship) then own[#own + 1] = ship end
    end
    local note = self:passNote(kind, target)
    if note then
        -- The pass goes first, so that the order is taken and both sides fire at once.
        local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
        local taken = false
        for _, ship in ipairs(own) do
            if FleetOrders.captainOf(player, ship) then
                local why = AgentCommands:canTake(ship, kind, target)
                taken = taken or why == nil or why == "at truce"
            end
        end
        if taken then
            require("Modules.Factions.Systems.PirateRealmSystem"):endPlayerPass()
        else
            note = nil
        end
    end
    local result
    if kind == "move" then
        ---@cast target Position
        result = FleetOrders.give(player, own, "hold", nil, nil, nil, FleetOrders.spots(own, target))
    else
        result = FleetOrders.give(player, own, kind, target, kind == "assault" and PlayerFleet.WING_SIZE or nil)
    end
    result.ack = self:acknowledge(kind, target, result, label, note)
    if result.ack then ScreenEvents:report(#result.ordered > 0 and ORDER_MOMENTS[kind] or "deny") end
    -- What these ships fly now is the player's doing: no line when the strip sees it next.
    if self.watched then
        for _, ship in ipairs(result.ordered) do self.watched[ship.id] = nil end
    end
    return result
end

---The direct order a ship of the player's flies (`AgentCommands`), or nil.
---@param ship Entity
---@return string|nil
function PlayerFleet:commandOf(ship)
    local agent = self:commands(ship) and agentOf(ship)
    return agent and agent.command or nil
end

---The point a ship of the player's was sent to and still flies to; nil once it is there.
---@param ship Entity
---@return Position|nil
function PlayerFleet:headingFor(ship)
    local agent = self:commands(ship) and agentOf(ship)
    if not agent or agent.command ~= "hold" then return nil end
    return require("Modules.Economy.Managers.AgentCommands"):headingFor(ship, agent)
end

---What a ship's direct order is about: the ship or station it follows, attacks, guards or docks at; or nil.
---@param ship Entity
---@return Entity|nil
function PlayerFleet:orderTarget(ship)
    local agent = self:commands(ship) and agentOf(ship)
    return agent and agent.command and agent.commandTargetId and Registry:alive(agent.commandTargetId) or nil
end

---@param n integer
---@return string
local function shipsText(n)
    return n == 1 and "1 ship" or string.format("%d ships", n)
end

---@param phrases table<string, string>
---@param kind string
---@param target Entity|nil
---@return string
local function phrase(phrases, kind, target)
    local text = phrases[kind] or kind
    if not text:find("%%s") then return text end
    if type(target) == "number" then
        return string.format(text, require("Modules.Player.Managers.FarAssets"):systemName(target))
    end
    if target then return string.format(text, nameOf(target)) end
    return string.format(text, kind == "dock" and "the nearest station" or "?")
end

---Tells the player an order was taken, in one line from the lead ship (the first that took it), with
---the ships that couldn't take it or gave up a contract for it; it shows as a notice and on the HUD's
---group strip (the `fleet` feed). The line.
---@param kind string
---@param target Entity|nil
---@param result { ordered: Entity[], gaveUp: { ship: Entity, what: string }[], cant: { ship: Entity, why: string }[] }
---@param label string|nil
---@param note string|nil What the order costs besides (`passNote`)
---@return string|nil
function PlayerFleet:acknowledge(kind, target, result, label, note)
    local n = #result.ordered
    local parts = {}
    if n > 0 then
        local who = nameOf(result.ordered[1])
        if label then who = label .. ", " .. who end
        local line = string.format("%s: %s", who, phrase(ACK, kind, target))
        if n > 1 then line = line .. string.format(" (%s)", shipsText(n)) end
        parts[1] = line
        parts[2] = note
    elseif #result.cant > 0 or #result.gaveUp > 0 then
        parts[1] = string.format("%s: no ship can %s", label or "Order", string.lower(COMMAND_NAMES[kind] or kind))
    else
        return nil
    end
    for _, c in ipairs(result.cant) do parts[#parts + 1] = string.format("%s can't: %s", nameOf(c.ship), c.why) end
    for _, g in ipairs(result.gaveUp) do
        parts[#parts + 1] = string.format("%s gave up its %s", nameOf(g.ship), g.what)
    end
    local text = table.concat(parts, "; ")
    self:tell(text)
    return text
end

---Shows a line from the fleet: a notice, and the latest line on the HUD's group strip.
---@param text string
function PlayerFleet:tell(text)
    local HudFeeds = require("Modules.UI.HudFeeds")
    self.lastAck = { text = text, at = HudFeeds.time }
    HudFeeds.fleetDue = true
    HudFeeds:note("fleet")
    require("UI.HmGui.Views.Gameplay.InGame"):notice(text)
end

---The order wheel's slots for these ships (`PlayerFleet.WHEEL`'s order): each order, where it goes,
---and whether one of them can take it now.
---@param ships Entity[]
---@param kinds string[]|nil Other orders than the wheel's
---@return { kind: string, name: string, hint: string|nil, enabled: boolean }[]
function PlayerFleet:orderSlots(ships, kinds)
    local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
    local slots = {}
    for i, kind in ipairs(kinds or self.WHEEL) do
        local enabled, why = false, nil
        local target = kind ~= "resume" and self:targetFor(kind) or nil
        local note = self:passNote(kind, target)
        for _, ship in ipairs(ships) do
            local agent = self:commands(ship) and agentOf(ship)
            if agent then
                if kind == "resume" then
                    if agent.command then enabled = true end
                else
                    local cant = AgentCommands:canTake(ship, kind, target)
                    -- The order ends the pass that holds the truce.
                    if cant == "at truce" and note then cant = nil end
                    if cant then why = why or cant else enabled = true end
                end
            end
        end
        local hint
        if not enabled then
            hint = kind == "resume" and "No order stands" or (why and (why:sub(1, 1):upper() .. why:sub(2)))
        elseif kind == "dock" or kind == "attack" or kind == "assault" or kind == "guard" then
            hint = phrase(ACK, kind, target)
            hint = hint:sub(1, 1):upper() .. hint:sub(2)
            if note then hint = hint .. ", " .. note end
        end
        slots[i] = { kind = kind, name = COMMAND_NAMES[kind], hint = hint, enabled = enabled }
    end
    return slots
end

---What a ship of the player's is doing for the group strip: its direct order, or nil on standing orders.
---@param ship Entity
---@return string|nil
function PlayerFleet:doing(ship)
    local agent = self:commands(ship) and agentOf(ship)
    if not agent or not agent.command then return nil end
    local target = agent.commandSystem or (agent.commandTargetId and Registry:alive(agent.commandTargetId))
    if agent.command == "dock" and agent.activity and agent.activity:find("^docked at") then return agent.activity end
    return phrase(DOING, self:headingFor(ship) and "move" or agent.command, target)
end

---The HUD's group strip (the `fleet` feed): each group with ships, how many, and what they do (one
---order for all, "mixed orders", or "standing orders"); and the latest line from the fleet, while it is
---news. Also tells the player when an order ends by itself (its target gone, the ships docked), as it
---sees the change since the last call. Nil while the player has no ship in the system.
---@param now number The HUD feeds' clock
---@return { groups: { n: integer, name: string|nil, count: integer, doing: string }[], ack: string|nil, ackAge: number }|nil
function PlayerFleet:feed(now)
    local own = self:ownShips()
    self:watchOrders(own)
    if #own == 0 then return nil end
    local groups = {}
    for _, n in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 0 }) do
        local count, doing, mixed = 0, nil, false
        for _, ship in ipairs(own) do
            local cmp = ship:get(PlayerComponents.FleetGroup)
            if cmp and cmp:has(n) then
                count = count + 1
                local d = self:doing(ship) or "standing orders"
                if doing and d ~= doing then mixed = true end
                doing = doing or d
            end
        end
        if count > 0 then
            groups[#groups + 1] = { n = n, name = require("Modules.Player.Managers.PlayerWings"):ownName(n), count = count,
                doing = mixed and "mixed orders" or doing }
        end
    end
    local ack = self.lastAck
    local age = ack and now - ack.at or math.huge
    return { groups = groups, ack = ack and age <= self.ACK_S and ack.text or nil, ackAge = age }
end

---Sees which ships' orders ended by themselves since the last look (an attack or guard whose target
---is gone, a dock that docked) and tells the player, one line for the ships of each ending.
---@param own Entity[]
function PlayerFleet:watchOrders(own)
    local last = self.watched or {}
    local now, ended = {}, {}
    for _, ship in ipairs(own) do
        local agent = agentOf(ship)
        if agent and agent.command then
            local docked = agent.command == "dock" and agent.activity and agent.activity:find("^docked at") ~= nil
            local target = agent.commandTargetId and Registry:alive(agent.commandTargetId)
            now[ship.id] = { kind = agent.command, targetId = agent.commandTargetId, docked = docked,
                targetName = target and nameOf(target) or (last[ship.id] and last[ship.id].targetName) }
        end
        local was, is = last[ship.id], now[ship.id]
        local key
        if was and not is and (was.kind == "attack" or was.kind == "assault" or was.kind == "guard")
            and require("Modules.Economy.Managers.AgentCommands").targetGone(was.targetId) then
            key = was.kind .. ":" .. tostring(was.targetId)
        elseif is and is.docked and was and not was.docked then
            key = "docked:" .. tostring(is.targetId)
        end
        if key then
            ended[key] = ended[key] or { ships = {}, was = is or was }
            table.insert(ended[key].ships, ship)
        end
    end
    self.watched = now
    for key, e in pairs(ended) do
        local lead, n = nameOf(e.ships[1]), #e.ships
        local more = n > 1 and string.format(" (%s)", shipsText(n)) or ""
        local text
        if key:find("^docked") then
            text = string.format("%s: docked%s", lead, more)
        else
            local what = e.was.targetName or "the target"
            text = string.format("%s: %s is down, back to standing orders%s", lead, what, more)
            if e.was.kind == "guard" then
                text = string.format("%s: lost %s, back to standing orders%s", lead, what, more)
            end
        end
        self:tell(text)
    end
end

---The systems the player's ships here can be told to jump to: those a way that works leads to from the player's
---system, and for a ship that opens its own way all next door, each with its name.
---@return { id: integer, name: string }[]
function PlayerFleet:jumpTargets()
    local FarAssets = require("Modules.Player.Managers.FarAssets")
    local game = FarAssets.game
    local here = game and game.galaxy and game.galaxySystem and game.galaxy.systems[game.galaxySystem]
    local out = {}
    local gates = require("Modules.Travel.Managers.GateManager").gates
    local opens = false
    for _, ship in ipairs(self:selected()) do
        opens = opens or ship:get(require("Modules.Travel.Components").WormholeDrive) ~= nil
    end
    local seen = {}
    local function add(id)
        if seen[id] then return end
        seen[id] = true
        out[#out + 1] = { id = id, name = FarAssets:systemName(id) }
    end
    for _, id in ipairs(here and here.links or {}) do
        if opens or not gates or gates:crossable(game.galaxySystem, id) then add(id) end
    end
    for _, gate in ipairs(gates and here and gates.bySystem[game.galaxySystem] or {}) do
        if gate.passing then add(gate.toward) end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

---Forgets the picked ships and the fleet's lines (a load, a new game).
function PlayerFleet:clearSelection()
    self.selection = { group = nil, ids = {} }
    self.lastAck, self.watched = nil, nil
end

return PlayerFleet()
