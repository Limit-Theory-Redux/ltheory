local Registry       = require("Core.ECS.Registry")
local Economy        = require("Modules.Economy.Components")
local Factions       = require("Modules.Factions.Components")
local PeopleManager  = require("Modules.People.Managers.PeopleManager")
local AgentCommands  = require("Modules.Economy.Managers.AgentCommands")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PlayerManager  = require("Modules.Player.Managers.PlayerManager")
local DevCheats      = require("Shared.Tools.DevCheats")
local DevRealms      = require("Shared.Tools.DevRealms")
local DevSpawner     = require("Shared.Tools.DevSpawner")

---What the developer tools have the player's target do, and what its captain has in mind.
---@class DevOrders
local DevOrders = {}

---The captain's agent of a ship with one, not the player's own.
---@param ship Entity|nil
---@return EconomyAgentComponent|nil
local function agentOf(ship)
    if not ship or not Registry:hasEntity(ship) or ship == PlayerManager:getShip() then return nil end
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---Whether a ship has a captain that takes orders.
---@param ship Entity|nil
---@return boolean
function DevOrders.hasCaptain(ship) return agentOf(ship) ~= nil end

---Has a ship attack the one the player flies, whatever its realm thinks of them. Its realm wants them for it.
---@param ship Entity
---@return string
function DevOrders.attackMe(ship)
    local agent, mine, name = agentOf(ship), PlayerManager:getShip(), DevCheats.nameOf(ship)
    if not agent or not mine then return name .. " has no captain to order" end
    if not ship:get(require("Modules.Constructs.Components").WeaponControl) then return name .. " has no weapons" end
    local ownership = ship:get(Economy.Ownership)
    local owner = ownership and Registry:alive(ownership:getOwner())
    if owner and FactionManager:factionOf(ship) then DevRealms.makeEnemy(owner) end
    if agent.command then AgentCommands:lift(ship, agent, true) end
    AgentCommands:stopWork(ship, agent)
    AgentCommands:issue(ship, agent, "hold")
    local combat = ship:get(Factions.CombatAgent)
    if not combat then return name .. " can't fight now" end
    combat.forcedTarget = mine.id
    return name .. " attacks you"
end

---Whether a ship stands still on the tools' order.
---@param ship Entity|nil
---@return boolean
function DevOrders.standsStill(ship)
    local agent = agentOf(ship)
    return agent ~= nil and agent.command == "hold" and agent.commandHoldsFire == true
end

---Has a ship stop where it is and hold its fire, or go back to its own work.
---@param ship Entity
---@param on boolean
---@return string
function DevOrders.standStill(ship, on)
    local agent, name = agentOf(ship), DevCheats.nameOf(ship)
    if not agent then return name .. " has no captain to order" end
    if not on then
        AgentCommands:lift(ship, agent)
        return name .. " does what it wants again"
    end
    AgentCommands:issue(ship, agent, "hold", nil, nil, { holdFire = true })
    return name .. " stops and holds its fire"
end

---Has a ship surrender to the player, by the rules of a surrender.
---@param ship Entity
---@return string
function DevOrders.giveUp(ship)
    local surrender = require("Modules.Factions.Systems.SurrenderSystem"):giveUp(ship, PlayerManager:getShip())
    if not surrender then return DevCheats.nameOf(ship) .. " can't surrender to you" end
    return DevCheats.nameOf(ship) .. " surrenders to you"
end

---Whether the player can be given a ship: one with a captain that isn't theirs.
---@param ship Entity|nil
---@return boolean
function DevOrders.canBeMine(ship)
    return agentOf(ship) ~= nil and not require("Modules.Player.Managers.PlayerFleet"):owns(ship)
end

---Makes a ship the player's, with its crew, as a captured one is.
---@param ship Entity
---@return string
function DevOrders.makeMine(ship)
    local surrenders = require("Modules.Factions.Systems.SurrenderSystem")
    if require("Modules.Factions.Systems.AdmiralSystem"):leads(ship) then
        return DevCheats.nameOf(ship) .. " has a realm's leader aboard"
    end
    local truce = surrenders.byShip[ship.id]
    if truce then
        surrenders:resume(ship)
        surrenders:remove(truce)
    end
    surrenders:handShip(ship, PlayerManager:getPlayer())
    FactionManager:enlist(ship)
    surrenders:joinFleet(ship)
    return DevCheats.nameOf(ship) .. " is yours"
end

---Puts a ship beside the player's, at rest.
---@param ship Entity
---@return string
function DevOrders.bringHere(ship)
    local body = ship:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
    if require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then return "It is docked, or docking" end
    if not body then return DevCheats.nameOf(ship) .. " can't be moved" end
    require("Modules.Presence").DormantShips:wake(ship)
    local places, why = DevSpawner.placesBy({ body:getBoundingRadiusCompound() }, 0)
    local place = places[1]
    if not place then return why or "No free space beside you" end
    body:setPos(place)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    return DevCheats.nameOf(ship) .. " is beside you"
end

---What a ship is about: its hull, its captain's work and order, and whom it fights.
---@param ship Entity|nil
---@return string
function DevOrders.describe(ship)
    if not ship or not Registry:hasEntity(ship) then return "You have no target: pick one in flight first." end
    local lines = { DevCheats.nameOf(ship) }
    local health = ship:get(require("Modules.Core.Components").Health)
    local defense = ship:get(require("Modules.Constructs.Components").Defense)
    if health then
        lines[#lines + 1] = string.format("Hull %d of %d", health:getCurrentHealth(), health:getMaxHealth())
    end
    if defense then
        lines[#lines + 1] = string.format("Armor %d of %d, shield %d of %d", defense:getArmor(),
            defense:getMaxArmor(), defense:getCurrentShield(), defense:getMaxShield())
    end
    local agent = agentOf(ship)
    if agent then
        lines[#lines + 1] = string.format("Captain: %s", agent.activity or "nothing")
        lines[#lines + 1] = string.format("Job: %s", agent.job and agent.job.kind or "none")
        lines[#lines + 1] = string.format("Order: %s", agent.command or "none")
    end
    local combat = ship:get(Factions.CombatAgent)
    if combat then
        local foe = Registry:alive(combat.forcedTarget) or Registry:alive(combat.target)
        lines[#lines + 1] = string.format("Fight: %s", combat.activity or "none")
        lines[#lines + 1] = string.format("Its target: %s", foe and DevCheats.nameOf(foe) or "none")
    end
    return table.concat(lines, "\n")
end

return DevOrders
