local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local AgentCommands = require("Modules.Economy.Managers.AgentCommands")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local Physics = require("Modules.Physics.Components")
local Celestial = require("Modules.CelestialObjects.Components")
local StarHeat = require("Modules.CelestialObjects.StarHeat")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/player.md ("The fleet": direct orders)

---Direct orders (`AgentCommands`) to several ships of one owner at once. Whoever commands a fleet gives them
---here: the player (`PlayerFleet:command`) and a faction's admiral (`AdmiralSystem`) alike.
---@class FleetOrders
local FleetOrders = {
    -- Ships sent to a point stand in rows of at least so many, and keep off planets, moons and stations by this much
    -- (metres).
    rowShips = 5,
    clearM = 2000,
}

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

---@param entity Entity
---@return number Game units
local function radiusOf(entity)
    local component = entity:get(Physics.RigidBody)
    local body = component and component:getRigidBody()
    return body and body:getBoundingRadius() or 0
end

---What ships sent to a point keep out of: the planets, moons and stations, and each star's heat.
---@return { at: Position, radius: number }[]
local function obstacles()
    local list = {}
    local clear = ScaleConfig:toGameUnits(FleetOrders.clearM, "starSystem")
    local function add(entity, radius) list[#list + 1] = { at = EntityPosition.Get(entity), radius = radius + clear } end
    for star in Registry:view(Celestial.Star) do
        local luminosity = star:get(Celestial.Luminosity)
        local heat = luminosity and StarHeat.radius(Config.game.starHeat.warn, luminosity:getLuminosity()) or 0
        add(star, math.max(radiusOf(star), heat))
    end
    for _, component in ipairs({ Celestial.Planet, Celestial.Moon }) do
        for body in Registry:view(component) do add(body, radiusOf(body)) end
    end
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        if Registry:hasEntity(entry.entity) then add(entry.entity, radiusOf(entry.entity)) end
    end
    return list
end

---Where each of several ships sent to a point holds (`give`'s `holds`): one goes to the point itself, more stand
---round it in rows across the way they come, far enough apart for the largest of them. A ship keeps its side and
---its rank, so their ways don't cross. A spot in a planet, a moon, a station or a star's heat is moved out of it.
---@param ships Entity[]
---@param at Position
---@return table<integer, { at: Position }>
function FleetOrders.spots(ships, at)
    local list, largest, cx, cz = {}, 0, 0, 0
    for i, ship in ipairs(ships) do
        local p, radius = EntityPosition.Get(ship), radiusOf(ship)
        list[i] = { id = ship.id, x = p.x, z = p.z, radius = radius }
        largest, cx, cz = math.max(largest, radius), cx + p.x / #ships, cz + p.z / #ships
    end
    -- The way there, level: `fx`, `fz` ahead and `fz`, `-fx` to the side.
    local fx, fz = at.x - cx, at.z - cz
    local length = math.sqrt(fx * fx + fz * fz)
    if length > 1e-9 then fx, fz = fx / length, fz / length else fx, fz = 0, 1 end
    for _, s in ipairs(list) do
        s.ahead, s.side = (s.x - cx) * fx + (s.z - cz) * fz, (s.x - cx) * fz - (s.z - cz) * fx
    end
    -- An armed ship patrols round its spot, so two of those circles fit between two spots.
    local gap = ScaleConfig:toGameUnits(2 * AgentCommands.holdRadiusM, "starSystem") + 2 * largest
    local across = math.min(#list, math.max(FleetOrders.rowShips, math.ceil(math.sqrt(#list))))
    local rows = math.ceil(#list / math.max(across, 1))
    table.sort(list, function(a, b) return a.ahead > b.ahead or a.ahead == b.ahead and a.id < b.id end)
    local blocked, holds = obstacles(), {}
    for row = 1, rows do
        local line = {}
        for i = (row - 1) * across + 1, math.min(row * across, #list) do line[#line + 1] = list[i] end
        table.sort(line, function(a, b) return a.side < b.side or a.side == b.side and a.id < b.id end)
        local back = ((rows + 1) / 2 - row) * gap
        for i, s in ipairs(line) do
            local side = (i - (#line + 1) / 2) * gap
            local spot = Position(at.x + fx * back + fz * side, at.y, at.z + fz * back - fx * side)
            for _, o in ipairs(blocked) do
                local dx, dy, dz = spot.x - o.at.x, spot.y - o.at.y, spot.z - o.at.z
                local d, need = math.sqrt(dx * dx + dy * dy + dz * dz), o.radius + s.radius
                if d < need then
                    if d < 1e-9 then dx, dy, dz, d = 0, 1, 0, 1 end
                    spot = Position(o.at.x + dx / d * need, o.at.y + dy / d * need, o.at.z + dz / d * need)
                end
            end
            holds[s.id] = { at = spot }
        end
    end
    return holds
end

return FleetOrders
