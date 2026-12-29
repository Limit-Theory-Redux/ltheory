local Registry = require("Core.ECS.Registry")
local SaveTypes = require("Core.Save.SaveTypes")
local Convoys = require("Modules.Convoys.Components")
local Constructs = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local ShipFit = require("Modules.Fitting.ShipFit")
local JumpEffectSystem = require("Modules.Constructs.Systems.JumpEffectSystem")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Items = require("Shared.Registries.Items")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- Design: doc/script/convoys.md

---A convoy's ships: in the scene as any others (their captains on direct orders, `AgentCommands`), and
---between systems as records of plain data, read back into the scene where the convoy comes out.
---@class ConvoyShips
local ConvoyShips = {}

---A ship of a convoy while it is not in the scene.
---@class ConvoyShip
---@field kind string A `ShipKindDefs` key
---@field name string|nil
---@field seed number|nil Its design's; one of its faction's designs when nil
---@field health number|nil The share of its hull it has left (whole when nil)
---@field armor number|nil And of its armor (whole when nil)
---@field wear table<string, number>|nil And of each module that isn't whole, by slot id (`ShipFit.wearOf`)
---@field role "cargo"|"guard"
---@field cargo { item: string, count: integer }[] By item name (`SaveTypes.itemKey`)

-- Two places this near each other (metres) are one to a ship ordered there.
local SAME_PLACE_M = 200

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end

---The spawner's entry of a ship.
---@param ship Entity
---@return SpawnedShip|nil
function ConvoyShips.entryOf(ship)
    for _, entry in ipairs(spawner():getAgents()) do
        if entry.entity.id == ship.id then return entry end
    end
    return nil
end

---@param ship Entity
---@return EconomyAgentComponent|nil
function ConvoyShips.agentOf(ship)
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---What a ship carries, by item id in order.
---@param ship Entity
---@return { item: integer, count: integer }[]
function ConvoyShips.cargoOf(ship)
    local inventory, list = ship:get(Economy.Inventory), {}
    for item in pairs(inventory and inventory:getInventory() or {}) do
        local count = InventoryManager:count(inventory, item)
        if count > 0 then list[#list + 1] = { item = item, count = count } end
    end
    table.sort(list, function(a, b) return a.item < b.item end)
    return list
end

---How far apart two places are, in metres.
---@param a Position
---@param b Position
---@return number
function ConvoyShips.metres(a, b)
    return ScaleConfig:toRealMeters(a:distance(b), "starSystem")
end

---Gives a ship's captain a direct order, unless it is on it. A ship that can't take it keeps what it does.
---@param ship Entity
---@param kind string A key of `AgentCommands.Kinds`
---@param target Entity|nil
function ConvoyShips.order(ship, kind, target)
    local agent = ConvoyShips.agentOf(ship)
    if not agent or (agent.command == kind and agent.commandTargetId == (target and target.id or nil)) then return end
    if not AgentCommands:canTake(ship, kind, target) then AgentCommands:issue(ship, agent, kind, target) end
end

---Sends a ship to a place, to hold there, unless it is on its way there already.
---@param ship Entity
---@param place Position
function ConvoyShips.send(ship, place)
    local agent = ConvoyShips.agentOf(ship)
    if not agent then return end
    local at = agent.command == "hold" and agent.commandAt
    if at and ConvoyShips.metres(Position(at.x, at.y, at.z), place) <= SAME_PLACE_M then return end
    AgentCommands:issue(ship, agent, "hold", nil, nil, { at = place })
end

---Lets a ship go: its captain is on standing orders again.
---@param ship Entity
function ConvoyShips.release(ship)
    local agent = ConvoyShips.agentOf(ship)
    if agent and agent.command then AgentCommands:lift(ship, agent) end
    AgentCommands:leaveWing(ship)
    if ship:get(Convoys.Member) then ship:remove(Convoys.Member) end
end

---The share of its armor a ship has left; nil for one without.
---@param ship Entity
---@return number|nil
local function armorShareOf(ship)
    local defense = ship:get(Constructs.Defense)
    if not defense or defense:getMaxArmor() <= 0 then return nil end
    return defense:getArmor() / defense:getMaxArmor()
end

---Takes a ship out of the scene, as it jumps, and gives its record. Its crew leaves it, for its owner's
---next ships. Nil for a ship the spawner doesn't know.
---@param ship Entity
---@param unseen boolean|nil Whether the scene goes with it, so there is no jump to show
---@return ConvoyShip|nil
function ConvoyShips.take(ship, unseen)
    local entry, member = ConvoyShips.entryOf(ship), ship:get(Convoys.Member)
    if not entry or not member then return nil end
    local DormantShips = require("Modules.Presence").DormantShips
    local seen = not unseen and not DormantShips:isDormant(ship)
    DormantShips:wake(ship)
    local health = ship:get(CoreComponents.Health)
    local record = { kind = entry.kind, name = entry.name, seed = entry.seed, role = member.role, cargo = {},
        health = health and health:getCurrentHealth() / math.max(health:getMaxHealth(), 1e-6) or nil,
        armor = armorShareOf(ship), wear = ShipFit.wearOf(ship) }
    local inventory = ship:get(Economy.Inventory)
    for _, c in ipairs(ConvoyShips.cargoOf(ship)) do
        record.cargo[#record.cargo + 1] = { item = SaveTypes.itemKey(c.item), count = c.count }
        InventoryManager:remove(inventory, c.item, c.count)
    end
    local agent = ConvoyShips.agentOf(ship)
    if agent then
        if agent.command then AgentCommands:lift(ship, agent, true) end
        AgentCommands:stopWork(ship, agent)
    end
    if seen then
        local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
        JumpEffectSystem:onJump("depart", ship, body:getPos(), body:getRot():getForward(), false)
    end
    ship:remove(Convoys.Member)
    local crew = PeopleManager:membersOf(ship)
    for i = #crew, 1, -1 do PeopleManager:unassign(crew[i].person) end
    require("Modules.Spawning.Managers.ShipRemoval").takeOut(spawner(), entry)
    return record
end

---Whether the hulls of the records' kinds are made, so putting them in the scene doesn't wait for one.
---@param leader Entity Their owner
---@param records ConvoyShip[]
---@return boolean
function ConvoyShips.ready(leader, records)
    local ready = true
    for _, record in ipairs(records) do
        ready = spawner():designsReady(leader, record.kind, record.seed) and ready
    end
    return ready
end

---Puts the records' ships into the scene as a convoy's, in slot order, each at `placeOf(slot)`.
---@param key string The convoy's key
---@param leader Entity Their owner
---@param records ConvoyShip[]
---@param placeOf fun(slot: integer): Position
---@return Entity[] ships
function ConvoyShips.put(key, leader, records, placeOf)
    local ships = {}
    for slot, record in ipairs(records) do
        local ship = spawner():spawnAgent({ kind = record.kind, name = record.name, seed = record.seed,
            position = placeOf(slot), owner = leader })
        ship:add(Convoys.Member(key, record.role, slot))
        ships[slot] = ship
    end
    -- Their holds and captains, before the cargo goes in.
    spawner():startPending()
    for slot, record in ipairs(records) do
        local ship = ships[slot]
        local health = ship:get(CoreComponents.Health)
        if health and record.health then health:setCurrentHealth(health:getMaxHealth() * record.health) end
        local inventory = ship:get(Economy.Inventory)
        for _, c in ipairs(record.cargo) do
            local item = SaveTypes.itemId(c.item)
            if item and inventory then
                InventoryManager:add(inventory, item, math.min(c.count, InventoryManager:getRoomFor(inventory, item)))
            end
        end
        -- After its cargo: damaged pods hold less, but what is in them stays.
        if record.wear then ShipFit.setWear(ship, record.wear) end
        -- After its modules' wear: worn plates hold less, and it is a share of that.
        local defense = record.armor and ship:get(Constructs.Defense)
        if defense then defense:setCurrentArmor(defense:getMaxArmor() * record.armor) end
    end
    return ships
end

---The mass a kind of ship can carry.
---@param kind string
---@return number
function ConvoyShips.holdOf(kind)
    return ShipKinds[kind].capacity
end

---The mass a ship of a record can still take.
---@param record ConvoyShip
---@return number
function ConvoyShips.roomOf(record)
    local room = ConvoyShips.holdOf(record.kind)
    for _, c in ipairs(record.cargo) do
        local item = SaveTypes.itemId(c.item)
        if item then room = room - c.count * Items:getDefinition(item).mass end
    end
    return math.max(0, room)
end

---The living ships of a convoy in the scene with a role, by slot.
---@param key string
---@param role "cargo"|"guard"|"raider"
---@return { ship: Entity, member: ConvoyMemberComponent }[]
function ConvoyShips.membersOf(key, role)
    local list = {}
    for ship, member in Registry:view(Convoys.Member) do
        local health = ship:get(CoreComponents.Health)
        if member.convoy == key and member.role == role and not (health and health:isDestroyed()) then
            list[#list + 1] = { ship = ship, member = member }
        end
    end
    table.sort(list, function(a, b)
        if a.member.slot ~= b.member.slot then return a.member.slot < b.member.slot end
        return a.ship.id < b.ship.id
    end)
    return list
end

---Where a ship is.
---@param ship Entity
---@return Position
function ConvoyShips.at(ship)
    return EntityPosition.Get(ship)
end

return ConvoyShips
