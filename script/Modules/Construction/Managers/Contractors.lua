local Registry = require("Core.ECS.Registry")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Construction = require("Modules.Construction.Components")
local ParkingSpot = require("Modules.Construction.Managers.ParkingSpot")
local CoreComponents = require("Modules.Core.Components")
local Docking = require("Modules.Docking.Components")
local Depots = require("Modules.Construction.Managers.Depots")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Drones = require("Modules.Drones.Components")
local Physics = require("Modules.Physics.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")

-- Design: doc/script/construction.md

---The ships hired for a job, each by a `HireShip` project, whoever's it is. One is an independent's: its captain owns
---it, so it is on nobody's fleet lists and its hirer can't order, sell or keep it. It comes into the system as a ship
---bought there does, flies to the place it is hired for on a captain's order (`AgentCommands`), and works there
---(`ContractorComponent.state`), docked where its job has a berth for it, else parked. It leaves the system once its
---project has ended, with the depot it takes along, if it takes one. On its way it is a ship like any
---other, and can be lost.
---@class Contractors
local Contractors = {}

---@class ContractorJob
---@field ship string The `ShipKindDefs` key of the ship that does it
---@field name string What such a ship is called, numbered
---@field goesOn fun(work: Entity, order: ProjectComponent): boolean Whether there is still work to do
---@field again fun(beside: Entity, order: ProjectComponent): boolean Whether another is sent for one that was lost
---@field spotFor nil|fun(work: Entity, ship: Entity): Position|nil Where it stops; off the hull of `beside` without one
---@field hostOf nil|fun(work: Entity, beside: Entity): Entity|nil The station it docks at while it works
---@field step nil|fun(work: Entity, ship: Entity, contract: ContractorComponent, order: ProjectComponent) What it does
---each step at work

---What a ship can be hired for (a `HireShip` project's `job`): the module whose work it is adds it.
---@type table<string, ContractorJob>
Contractors.Jobs = {}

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

---The open project a ship was hired by, or nil: its work is over.
---@param contract ContractorComponent
---@return ProjectComponent|nil
function Contractors.projectOf(contract)
    local data = ProjectManager:dataOf(Registry:alive(contract.project))
    return data and data:isOpen() and data or nil
end

---What a `HireShip` project is for, and where its ship parks.
---@param data ProjectComponent
---@return Entity|nil work, Entity|nil beside
function Contractors.workOf(data)
    return Registry:alive(data.target.store or data.target.station), Registry:alive(data.target.station)
end

---The ship a `HireShip` project has hired, on its way or at work; nil when there is none, or it was lost.
---@param project Entity
---@return Entity|nil ship, ContractorComponent|nil
function Contractors.of(project)
    for ship, contract in Registry:view(Construction.Contractor) do
        if contract.project == project.id and contract.state ~= "leaving" and whole(ship) then return ship, contract end
    end
    return nil, nil
end

---The hired ship at work beside a station or site, or nil.
---@param beside Entity
---@return Entity|nil ship, ContractorComponent|nil
function Contractors.at(beside)
    for ship, contract in Registry:view(Construction.Contractor) do
        local data = contract.state == "working" and whole(ship) and Contractors.projectOf(contract)
        if data and data.target.station == beside.id then return ship, contract end
    end
    return nil, nil
end

---The contract of the ship at work beside a station or site, though its project may have just ended; or nil.
---@param beside Entity
---@return ContractorComponent|nil
function Contractors.workerAt(beside)
    for ship, contract in Registry:view(Construction.Contractor) do
        local data = contract.state == "working" and whole(ship)
            and ProjectManager:dataOf(Registry:alive(contract.project))
        if data and data.target.station == beside.id then return contract end
    end
    return nil
end

---The drones a ship has aboard to build with: none while its bay is off.
---@param ship Entity
---@return integer
function Contractors.dronesOf(ship)
    local bay = ship:get(Drones.DroneBay)
    return bay and bay.on and bay.aboard or 0
end

-- Coming ---------------------------------------------------------------------------------------------

---The nearest gate's front to a place, by which ships come and go, and the gate; nil in a system with none.
---@param from Position
---@return Position|nil
---@return Entity|nil
local function gateNear(from)
    local game = farAssets().game
    local best, through, nearest = nil, nil, math.huge
    for to, gate in pairs(game and game.gates or {}) do
        if Registry:hasEntity(gate) then
            local point = farAssets():departure(to)
            local d = from:distance(point)
            if d < nearest then best, through, nearest = point, gate, d end
        end
    end
    return best, through
end

---Where a ship for hire comes into the system: beside the nearest shipyard that isn't its hirer's enemy; with none
---as a ship bought there does, beside the first station of its hirer's faction, or of the system; with no station
---either, out of a gate.
---@param employer Entity
---@param beside Entity
---@return Position
---@return Entity|nil gate The gate it comes out of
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
    local front, gate = gateNear(at)
    return front or Position(at.x + units(ConstructionConfig.hired.leaveM), at.y, at.z), gate
end

---Whether nothing but `beside` is where a ship would park: no other hull, nor another hired ship's spot.
---@param at Position
---@param radius number The ship's
---@param beside Entity
---@param ship Entity
---@return boolean
local function isFree(at, radius, beside, ship)
    local gapM = ConstructionConfig.hired.gapM
    -- Required here, not at the top: it requires this module.
    local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
    if not ConstructionSites.isClear(at, radius, gapM, beside) then return false end
    for other, contract in Registry:view(Construction.Contractor) do
        local spot, body = contract.spot, bodyOf(other)
        if other.id ~= ship.id and contract.state ~= "leaving" and spot and body
            and at:distance(Position(spot.x, spot.y, spot.z)) < radius + body:getBoundingRadius() + units(gapM) then
            return false
        end
    end
    return true
end

---Where a ship parks at a station or site (`ParkingSpot`): off its hull, on the side it comes from.
---@param beside Entity
---@param ship Entity
---@return Position
local function spotAt(beside, ship)
    local body = bodyOf(beside)
    local at = EntityPosition.Get(beside)
    if not body then return at end
    local rot = body:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local ports, lanes = beside:get(Docking.DockingPorts), {}
    for _, port in ipairs(ports and ports:getPorts() or {}) do
        local a = port.approachRadii
        local l = a and math.sqrt(a.right * a.right + a.up * a.up + a.forward * a.forward) or 0
        if l > 0 then
            lanes[#lanes + 1] = { (right.x * a.right + up.x * a.up + forward.x * a.forward) / l,
                (right.y * a.right + up.y * a.up + forward.y * a.forward) / l,
                (right.z * a.right + up.z * a.up + forward.z * a.forward) / l }
        end
    end
    local from, radius = EntityPosition.Get(ship), ship:get(Physics.RigidBody):getRadius()
    local x, y, z = ParkingSpot.find(body:getBoundingRadius(), radius, units(ConstructionConfig.hired.gapM),
        { from.x - at.x, from.y - at.y, from.z - at.z }, lanes, function(dx, dy, dz)
            return isFree(Position(at.x + dx, at.y + dy, at.z + dz), radius, beside, ship)
        end)
    return Position(at.x + x, at.y + y, at.z + z)
end

---Hires the ship of a `HireShip` project: it comes into the system and flies to where it is needed. Nil while its
---hull is being made: ask again later.
---@param project Entity
---@return Entity|nil ship
function Contractors.hire(project)
    local data = ProjectManager:dataOf(project)
    local job, owner = Contractors.Jobs[data.target.job], Registry:alive(data.ownerId)
    local work, beside = Contractors.workOf(data)
    if not owner or not work or not beside then return nil end
    local s = spawner()
    local design = s:hireDesign(job.ship)
    if not design then return nil end
    -- Its captain has no savings to buy ships of their own with (`CaptainProjectSystem`), and waits for the order.
    local position, gate = arrivalOf(owner, beside)
    local ship = s:spawnAgent({ kind = job.ship, seed = design, name = s:nextName(job.name), credits = 0,
        position = position, awaitsOrders = true })
    require("Modules.Travel.Systems.GatePassageSystem"):come(ship, gate)
    local spot = job.spotFor and job.spotFor(work, ship) or spotAt(beside, ship)
    ship:add(Construction.Contractor({ project = project.id, spot = plain(spot), since = MarketplaceSystem:now() }))
    -- Marauders prey on independents: one that works for them flies as theirs.
    local faction = FactionManager:factionOf(owner)
    if faction and FactionManager:isMarauders(faction) then
        ship:add(Factions.FactionMembership(faction.id))
        FactionManager:enlist(ship)
    end
    Log.Debug("[Construction] %s is hired by %s", tostring(ship), tostring(owner))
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

---Sends a hired ship to work beside another station than the one it was hired at.
---@param ship Entity
---@param data ContractorComponent
---@param beside Entity
function Contractors.moveTo(ship, data, beside)
    data.spot, data.state, data.since = plain(spotAt(beside, ship)), "coming", MarketplaceSystem:now()
end

-- Pay ------------------------------------------------------------------------------------------------

---Counts a share of a `HireShip` project's work as done by its ship.
---@param project Entity
---@param share number Of all the work, 0 to 1
function Contractors.earn(project, share)
    local target = ProjectManager:dataOf(project).target
    target.due = (target.due or 0) + target.pay * share
end

---Counts credits as owed to a `HireShip` project's ship, over what it earns by its work.
---@param project Entity
---@param credits number
function Contractors.owe(project, credits)
    local target = ProjectManager:dataOf(project).target
    target.due = (target.due or 0) + credits
end

---Pays a hired ship out of its project for the work it has done since it was last paid, once that comes to an
---instalment (`ConstructionConfig.hired.payShare`), or at once with `all`.
---@param project Entity
---@param all boolean|nil
function Contractors.pay(project, all)
    local data = ProjectManager:dataOf(project)
    local due = math.floor(math.min(data.target.due or 0, data.escrow))
    if due <= 0 or (not all and due < data.target.pay * ConstructionConfig.hired.payShare) then return end
    data.target.due = data.target.due - ProjectManager:spend(project, due, "contractors")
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
        local order = ProjectManager:dataOf(Registry:alive(data.project))
        local beside = order and Registry:alive(order.target.station)
        local at = beside and EntityPosition.Get(beside) or Position(spot.x, spot.y, spot.z - 1)
        local dx, dy, dz = spot.x - at.x, spot.y - at.y, spot.z - at.z
        local k = units(ConstructionConfig.hired.leaveM) / math.max(1e-9, math.sqrt(dx * dx + dy * dy + dz * dz))
        out = Position(from.x + dx * k, from.y + dy * k, from.z + dz * k)
    end
    data.state, data.since, data.leaveTo = "leaving", MarketplaceSystem:now(), plain(out)
end

---Takes a ship out of the scene, as it jumps out of the system, and its crew with it.
---@param ship Entity
---@param isThrough boolean|nil It went through a gate: there is no jump to see
local function takeOut(ship, isThrough)
    local entry, agent = convoyShips().entryOf(ship), convoyShips().agentOf(ship)
    if not entry then return end
    local DormantShips = require("Modules.Presence").DormantShips
    local seen = not isThrough and not DormantShips:isDormant(ship)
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

---Has a ship dock at a station, or stay docked there.
---@param ship Entity
---@param host Entity
---@return boolean docks False without a free berth that takes it
local function dock(ship, host)
    local agent = convoyShips().agentOf(ship)
    if not agent then return false end
    if agent.command == "dock" and agent.commandTargetId == host.id and ship:get(Docking.Docking) then return true end
    if DockingSystem:countPorts(host, DockingSystem:sizeOf(ship)) == 0 then return false end
    agentCommands():issue(ship, agent, "dock", host)
    return true
end

---Has a ship do its job's work, docked at its berth when there is one free.
---@param ship Entity
---@param data ContractorComponent
---@param order ProjectComponent
---@return boolean docked Whether it has a berth, or is on its way in
local function work(ship, data, order)
    local job, on, beside = Contractors.Jobs[order.target.job], Contractors.workOf(order)
    if not job or not on or not beside then return false end
    if job.step then job.step(on, ship, data, order) end
    local host = job.hostOf and job.hostOf(on, beside)
    return host ~= nil and dock(ship, host)
end

---@param ship Entity
---@param data ContractorComponent
local function step(ship, data)
    if not whole(ship) then return end
    local config, now = ConstructionConfig.hired, MarketplaceSystem:now()
    local order = Contractors.projectOf(data)
    if data.state ~= "leaving" and not order then Contractors.dismiss(ship, data) end
    if data.state == "working" and work(ship, data, order) then return end
    if data.takes then
        -- It waits where it is until the depot has folded up.
        local depot = Registry:alive(data.takes)
        -- One that was destroyed meanwhile is a hulk.
        if depot and not depot:get(Construction.Depot) then depot = nil end
        if depot and not Depots.isFolded(depot) then
            data.since = now
            return
        end
        if depot then spawner():removeDepot(depot) end
        data.takes = nil
    end
    local to = data.state == "leaving" and data.leaveTo or data.spot
    if not to then return end
    local place = Position(to.x, to.y, to.z)
    local there = convoyShips().metres(EntityPosition.Get(ship), place) <= config.arriveM
    if data.state == "leaving" then
        local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
        if GatePassageSystem:isPassing(ship) then return end
        if now - data.since > config.leaveMostS then return takeOut(ship) end
        if there then
            -- Out through the gate where that can be seen, else as it jumps.
            local _, gate = gateNear(place)
            local flies, waits = GatePassageSystem:leave(ship, gate, function() return true end,
                function() takeOut(ship, true) end)
            if flies then return end
            if not waits then return takeOut(ship) end
        end
    end
    if data.state == "coming" and there then data.state, data.since = "working", now end
    convoyShips().send(ship, place)
end

---Has a ship take a depot along when it leaves.
---@param contract ContractorComponent
---@param depot Entity
function Contractors.take(contract, depot)
    contract.takes = depot.id
end

---Whether a ship is there, or on its way, to take a depot away.
---@param depot Entity
---@return boolean
function Contractors.isTaken(depot)
    for ship, contract in Registry:view(Construction.Contractor) do
        if contract.takes == depot.id and whole(ship) then return true end
    end
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data and data:isOpen() and data.kind == "HireShip" and data.target.station == depot.id then return true end
    end
    return false
end

---Moves every hired ship on (`ConstructionSystem`): each flies to its spot, works there, and leaves.
function Contractors.step()
    local ships = {}
    for ship in Registry:view(Construction.Contractor) do ships[#ships + 1] = ship end
    table.sort(ships, function(a, b) return a.id < b.id end)
    for _, ship in ipairs(ships) do step(ship, ship:get(Construction.Contractor)) end
end

---A `HireShip` project's ship and its crew, which are written down with it when its system is left.
---@param project Entity
---@return Entity[]
function Contractors.partsOf(project)
    local ship = Contractors.of(project)
    local parts = { ship }
    for _, member in ipairs(ship and PeopleManager:membersOf(ship) or {}) do parts[#parts + 1] = member.person end
    return parts
end

return Contractors
