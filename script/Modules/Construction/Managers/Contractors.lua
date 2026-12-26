local Registry = require("Core.ECS.Registry")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local CoreComponents = require("Modules.Core.Components")
local Docking = require("Modules.Docking.Components")
local Drones = require("Modules.Drones.Components")
local Physics = require("Modules.Physics.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/construction.md

---The ships hired for a job. One is an independent's: its captain owns it, so it is on nobody's fleet lists and its
---hirer can't order, sell or keep it. It comes into the system as a ship bought there does, flies to the place it is
---hired for on a captain's order (`AgentCommands`), parks there and works (`ContractorComponent.state`), and leaves
---the system once the work is over. On its way it is a ship like any other, and can be lost.
---@class Contractors
local Contractors = {}

---What a ship can be hired for: whether the work, the entity it was hired for, still goes on.
---@type table<string, fun(work: Entity): boolean>
Contractors.Jobs = {
    build = function(work) return work:get(Construction.ConstructionSite) ~= nil end,
}

local function spawner() return require("Modules.Spawning.Systems.SpawnerSystem") end
local function agentCommands() return require("Modules.Economy.Managers.AgentCommands") end
local function convoyShips() return require("Modules.Convoys.Managers.ConvoyShips") end
local function farAssets() return require("Modules.Player.Managers.FarAssets") end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rigid = entity:get(Physics.RigidBody)
    return rigid and rigid:getRigidBody() or nil
end

---@param ship Entity
---@return boolean
local function whole(ship)
    local health = ship:get(CoreComponents.Health)
    return not (health and health:isDestroyed())
end

---@param metres number
---@return number
local function units(metres)
    return ScaleConfig:toGameUnits(metres, "starSystem")
end

---@param p Position
---@return { x: number, y: number, z: number }
local function plain(p)
    return { x = p.x, y = p.y, z = p.z }
end

---The ship hired for a work, on its way or at it; nil when there is none, or it was lost.
---@param work Entity
---@return Entity|nil ship, ContractorComponent|nil
function Contractors.of(work)
    for ship, data in Registry:view(Construction.Contractor) do
        if data.work == work.id and data.state ~= "leaving" and whole(ship) then return ship, data end
    end
    return nil, nil
end

---The hired ship at work beside a station or site, or nil.
---@param beside Entity
---@return Entity|nil ship, ContractorComponent|nil
function Contractors.at(beside)
    for ship, data in Registry:view(Construction.Contractor) do
        if data.beside == beside.id and data.state == "working" and whole(ship) then return ship, data end
    end
    return nil, nil
end

---The drones a ship has aboard.
---@param ship Entity
---@return integer
function Contractors.dronesOf(ship)
    local bay = ship:get(Drones.DroneBay)
    return bay and bay.aboard or 0
end

-- Coming ---------------------------------------------------------------------------------------------

---The nearest gate's front to a place, by which ships come and go; nil in a system with none.
---@param from Position
---@return Position|nil
local function gateNear(from)
    local game = farAssets().game
    local best, nearest = nil, math.huge
    for to, gate in pairs(game and game.gates or {}) do
        if Registry:hasEntity(gate) then
            local point = farAssets():departure(to)
            local d = from:distance(point)
            if d < nearest then best, nearest = point, d end
        end
    end
    return best
end

---Where a ship for hire comes into the system: beside the nearest shipyard that isn't its hirer's enemy; with none
---as a ship bought there does, beside the first station of its hirer's faction, or of the system; with no station
---either, out of a gate.
---@param employer Entity
---@param beside Entity
---@return Position
local function arrivalOf(employer, beside)
    local s, at, own = spawner(), EntityPosition.Get(beside), FactionManager:factionOf(employer)
    local home, nearest = nil, math.huge
    for _, station in ipairs(s:getStations()) do
        if station.kind == "Shipyard" and Registry:hasEntity(station.entity)
            and not FactionManager:isHostile(own, FactionManager:factionOf(station.entity)) then
            local d = at:distance(EntityPosition.Get(station.entity))
            if d < nearest then home, nearest = station.entity, d end
        end
    end
    local entry = s:factionEntryOf(employer)
    for _, station in ipairs(entry and entry.stations or {}) do
        if not home and Registry:hasEntity(station) then home = station end
    end
    local first = s:getStations()[1]
    if not home and first and Registry:hasEntity(first.entity) then home = first.entity end
    if home then return s:besideStation(home, #s:getAgents() + 1) end
    return gateNear(at) or Position(at.x + units(ConstructionConfig.hired.leaveM), at.y, at.z)
end

---The directions a spot is looked for in: the 26 to the faces, edges and corners of a cube.
local DIRECTIONS = {}
for x = -1, 1 do
    for y = -1, 1 do
        for z = -1, 1 do
            local l = math.sqrt(x * x + y * y + z * z)
            if l > 0 then DIRECTIONS[#DIRECTIONS + 1] = { x / l, y / l, z / l } end
        end
    end
end

---Where a ship parks at a station or site: off its hull, on the side farthest from the ways in to its ports.
---@param beside Entity
---@param ship Entity
---@return Position
local function spotAt(beside, ship)
    local body = bodyOf(beside)
    local at = EntityPosition.Get(beside)
    if not body then return at end
    local ports, lanes = beside:get(Docking.DockingPorts), {}
    for _, port in ipairs(ports and ports:getPorts() or {}) do
        local a = port.approachRadii
        local l = a and math.sqrt(a.right * a.right + a.up * a.up + a.forward * a.forward) or 0
        if l > 0 then lanes[#lanes + 1] = { a.right / l, a.up / l, a.forward / l } end
    end
    local best, least = DIRECTIONS[1], math.huge
    for _, d in ipairs(DIRECTIONS) do
        local most = -1
        for _, lane in ipairs(lanes) do most = math.max(most, d[1] * lane[1] + d[2] * lane[2] + d[3] * lane[3]) end
        if most < least - 1e-6 then best, least = d, most end
    end
    local out = body:getBoundingRadius() + (ship:get(Physics.RigidBody):getRadius() or 0)
        + units(ConstructionConfig.hired.gapM)
    local rot = body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return Position(at.x + (right.x * best[1] + up.x * best[2] + forward.x * best[3]) * out,
        at.y + (right.y * best[1] + up.y * best[2] + forward.y * best[3]) * out,
        at.z + (right.z * best[1] + up.z * best[2] + forward.z * best[3]) * out)
end

---Hires a ship for a work: it comes into the system and flies to where it is needed. Nil while its hull is being
---made: the caller asks again later. What it is paid is its hirer's business.
---@param spec { ship: string, job: string, employer: Entity, work: Entity, beside: Entity, name: string } `ship`: its `ShipKindDefs` key; `name`: what it is called, numbered
---@return Entity|nil ship
function Contractors.hire(spec)
    assert(Contractors.Jobs[spec.job], "Contractors: no job " .. tostring(spec.job))
    local s = spawner()
    local design = s:hireDesign(spec.ship)
    if not design then return nil end
    -- Its captain has no savings to buy ships of their own with (`CaptainProjectSystem`), and waits for the order.
    local ship = s:spawnAgent({ kind = spec.ship, seed = design, name = s:nextName(spec.name), credits = 0,
        position = arrivalOf(spec.employer, spec.beside), awaitsOrders = true })
    ship:add(Construction.Contractor({ job = spec.job, employer = spec.employer.id, work = spec.work.id,
        beside = spec.beside.id, spot = plain(spotAt(spec.beside, ship)), since = MarketplaceSystem:now() }))
    -- Marauders prey on independents: one that works for them flies as theirs.
    local faction = FactionManager:factionOf(spec.employer)
    if faction and FactionManager:isMarauders(faction) then
        ship:add(Factions.FactionMembership(faction.id))
        FactionManager:enlist(ship)
    end
    Log.Debug("[Construction] %s is hired by %s", tostring(ship), tostring(spec.employer))
    return ship
end

---Puts a ship that had the time to get there at its spot, at work.
---@param ship Entity
---@param data ContractorComponent
function Contractors.park(ship, data)
    require("Modules.Presence").DormantShips:wake(ship)
    local body, spot = bodyOf(ship), data.spot
    if body and spot then
        body:setPos(Position(spot.x, spot.y, spot.z))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    end
    data.state, data.since = "working", MarketplaceSystem:now()
end

-- Leaving --------------------------------------------------------------------------------------------

---Sends a ship off: its work is over, and its drones count for nobody.
---@param ship Entity
---@param data ContractorComponent
function Contractors.dismiss(ship, data)
    if data.state == "leaving" then return end
    local from = EntityPosition.Get(ship)
    local out = gateNear(from)
    if not out then
        -- On from its hull's far side, away from what it worked at.
        local spot = data.spot or plain(from)
        local beside = Registry:alive(data.beside)
        local at = beside and EntityPosition.Get(beside) or Position(spot.x, spot.y, spot.z - 1)
        local dx, dy, dz = spot.x - at.x, spot.y - at.y, spot.z - at.z
        local k = units(ConstructionConfig.hired.leaveM) / math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
        out = Position(from.x + dx * k, from.y + dy * k, from.z + dz * k)
    end
    data.state, data.since, data.leaveTo = "leaving", MarketplaceSystem:now(), plain(out)
end

---Takes a ship out of the scene, as it jumps out of the system, and its crew with it.
---@param ship Entity
local function takeOut(ship)
    local entry, agent = convoyShips().entryOf(ship), convoyShips().agentOf(ship)
    if not entry then return end
    local DormantShips = require("Modules.Presence").DormantShips
    local seen = not DormantShips:isDormant(ship)
    DormantShips:wake(ship)
    if agent then
        if agent.command then agentCommands():lift(ship, agent, true) end
        agentCommands():stopWork(ship, agent)
    end
    local body = seen and bodyOf(ship)
    if body then
        require("Modules.Constructs.Systems.JumpEffectSystem"):onJump("depart", ship, body:getPos(),
            body:getRot():getForward(), false)
    end
    local crew = PeopleManager:membersOf(ship)
    for i = #crew, 1, -1 do PeopleManager:unassign(crew[i].person) end
    require("Modules.Spawning.Managers.ShipRemoval").takeOut(spawner(), entry)
    for _, member in ipairs(crew) do
        if Registry:hasEntity(member.person) then Registry:destroyEntity(member.person) end
    end
end

-- Each step ------------------------------------------------------------------------------------------

---@param ship Entity
---@param data ContractorComponent
local function step(ship, data)
    if not whole(ship) then return end
    local config, now = ConstructionConfig.hired, MarketplaceSystem:now()
    if data.state ~= "leaving" then
        local work = Registry:alive(data.work)
        if not work or not Registry:alive(data.beside) or not Contractors.Jobs[data.job](work) then
            Contractors.dismiss(ship, data)
        end
    end
    local to = data.state == "leaving" and data.leaveTo or data.spot
    if not to then return end
    local place = Position(to.x, to.y, to.z)
    local there = convoyShips().metres(EntityPosition.Get(ship), place) <= config.arriveM
    if data.state == "leaving" and (there or now - data.since > config.leaveMostS) then return takeOut(ship) end
    if data.state == "coming" and there then data.state, data.since = "working", now end
    convoyShips().send(ship, place)
end

---Moves every hired ship on (`ConstructionSystem`): each flies to its spot, works there, and leaves.
function Contractors.step()
    local ships = {}
    for ship in Registry:view(Construction.Contractor) do ships[#ships + 1] = ship end
    table.sort(ships, function(a, b) return a.id < b.id end)
    for _, ship in ipairs(ships) do step(ship, ship:get(Construction.Contractor)) end
end

---The ship hired for a work and its crew, which are written down with it when its system is left.
---@param work Entity
---@return Entity[]
function Contractors.partsOf(work)
    local ship = Contractors.of(work)
    local parts = { ship }
    for _, member in ipairs(ship and PeopleManager:membersOf(ship) or {}) do parts[#parts + 1] = member.person end
    return parts
end

return Contractors
