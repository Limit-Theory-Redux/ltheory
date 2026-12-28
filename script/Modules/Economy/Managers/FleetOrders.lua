local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

-- Design: doc/script/player.md ("The fleet": direct orders)

---Direct orders (`AgentCommands`) to several ships of one owner at once. Whoever commands a fleet gives them
---here: the player (`PlayerFleet:command`) and a faction's admiral (`AdmiralSystem`) alike.
---@class FleetOrders
local FleetOrders = {}

---@class FleetOrdersResult
---@field ordered Entity[]
---@field gaveUp { ship: Entity, what: string }[] The contracts given up for the order
---@field cant { ship: Entity, why: string }[] The ships that can't take it (`AgentCommands:canTake`)

---The captain of a ship as its owner may order them, or nil: not the owner's, or without a captain. One in a
---realm's service, or lent to a captain, takes orders from whom it serves under instead (`ServiceComponent`).
---@param owner Entity
---@param ship Entity
---@return EconomyAgentComponent|nil
function FleetOrders.captainOf(owner, ship)
    local ownership = Registry:alive(ship) and ship:get(Economy.Ownership)
    local service = ownership and ship:get(Factions.Service)
    local from = service and service.ordersFrom or ownership and ownership:getOwner()
    if from ~= owner.id then return nil end
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---Gives an order to an owner's ships; "resume" lifts the one they have. Ships that don't take the owner's orders
---(`captainOf`) are skipped.
---@param owner Entity Who owns the ships: the player, a faction's leader
---@param ships Entity[]
---@param kind string A key of `AgentCommands.Kinds`, or "resume"
---@param target Entity|integer|nil
---@param wingSize integer|nil Ships that patrol do so in wings of so many
---@param firstWing integer|nil The first wing's number (0), when the fleet is ordered in parts
---@param holds table<integer, { at: Position|nil, by: Entity|nil, holdFire: boolean|nil }>|nil How each ship holds
---(`AgentCommands:issue`), by its id
---@return FleetOrdersResult
function FleetOrders.give(owner, ships, kind, target, wingSize, firstWing, holds)
    local result = { ordered = {}, gaveUp = {}, cant = {} }
    for _, ship in ipairs(ships) do
        local agent = FleetOrders.captainOf(owner, ship)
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
                local wing = wingSize and (firstWing or 0) + math.floor(#result.ordered / wingSize) or nil
                local what = AgentCommands:issue(ship, agent, kind, target, wing, holds and holds[ship.id])
                result.ordered[#result.ordered + 1] = ship
                if what then result.gaveUp[#result.gaveUp + 1] = { ship = ship, what = what } end
            end
        end
    end
    return result
end

return FleetOrders
