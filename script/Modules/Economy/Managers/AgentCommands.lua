local Registry = require("Core.ECS.Registry")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Nav = require("Modules.Navigation")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Presence = require("Modules.Presence")
local ConstructComponents = require("Modules.Constructs.Components")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local EntityName = require("Shared.Helpers.EntityName")
local NavAgentHelper = require("Shared.Helpers.NavAgentHelper")
local AgentReasons = require("Modules.Economy.Managers.AgentReasons")

-- Design: doc/script/player.md ("The fleet": direct orders)

---Direct orders to a captain, on top of its owner's standing orders (`EconomyAgentComponent.command`):
---`hold` (keep to where it is, or to a given place), `follow` (a slot in a wing led by another ship, the
---player's), `attack` (a target it keeps to until it dies), `assault` (a hostile station or ship and
---whatever defends it: it fights what is nearest there), `guard` (a ship, a station or a gate) and `dock`
---(at a station that isn't hostile and has a free port); `lift` gives the standing orders back. Only an
---armed ship attacks, assaults or guards (`canTake`). The player and a faction's admiral give the same ones
---(`FleetOrders`). An order ends the captain's job first: what it carries stays aboard, and a contract job
---is given up (the caller is told which). While it stands the captain doesn't think (`EconomyAgentSystem:step` hands the ship here first), so the job planner never sees
---it, and an assignment to a project waits. When it is lifted the captain is idle, and thinks again
---under its standing orders.
---@class AgentCommands
local AgentCommands = {
    -- A hold keeps an armed ship on a patrol this far round its spot (metres), so it still fights.
    holdRadiusM = 150,
    waitM = 3e3,
    holdPoints = 6,
    -- One told to hold is on its way there while it is farther off than this (metres).
    placeM = 1000,
    -- The shape of a wing following a leader (`FormationDefs`).
    wingShape = "Wedge",
    -- A guarded station is patrolled this many of its radii out, on this many points (as a guard job's).
    guardRadii = 8,
    guardPoints = 16,
    -- An assault circles its target this far out (metres), and each wing of a fleet its own part and height.
    assaultRadiusM = 6000,
    wingHeightM = 300,
    -- A follower farther than this from its leader (metres; the leader went off on the travel drive)
    -- leaves the wing and flies to the leader on its own plan, drive and all (the order follows the
    -- leader as it moves, and plans again by itself: aiming it again would restart its plan and keep the
    -- drive from engaging); within `rejoinM` it takes its slot again.
    catchUpM = 20000,
    rejoinM = 4000,
    -- A ship that opens a wormhole has stopped once it is slower than this (metres a second).
    restMS = 10,
}

-- Each order, and the target it takes: none, a ship to follow, one to attack, what to assault or to guard,
-- or a station to dock at (nil: the nearest that will have it).
AgentCommands.Kinds = { hold = "none", follow = "ship", attack = "ship", assault = "any", guard = "any",
    dock = "station", jump = "system" }
-- The orders only an armed ship takes.
AgentCommands.ArmedOnly = { attack = true, assault = true, guard = true }

local function agentSystem() return require("Modules.Economy.Systems.EconomyAgentSystem") end
local function combatSystem() return require("Modules.Factions.Systems.CombatAgentSystem") end
local function combatComponent() return require("Modules.Factions.Components").CombatAgent end
-- A jump order flies to the gate and goes on as a record in transit (`FarAssets:depart`).
local function farAssets() return require("Modules.Player.Managers.FarAssets") end
-- A ship that opens wormholes by itself needs no gate for one.
local function wormholes() return require("Modules.Travel.Systems.WormholeDriveSystem") end
local function passages() return require("Modules.Travel.Systems.GatePassageSystem") end

---How far apart two entities are, in metres.
---@param a Entity
---@param b Entity
---@return number
local function metresBetween(a, b)
    return ScaleConfig:toRealMeters(EntityPosition.Get(a):distance(EntityPosition.Get(b)), "starSystem")
end

---How fast a ship moves, in metres a second, over what its gravity well carries it along with.
---@param ship Entity
---@return number
local function speedOf(ship)
    local component = ship:get(PhysicsComponents.RigidBody)
    local body = component and component:getRigidBody()
    if not body then return 0 end
    local v, cx, cy, cz = body:getVelocity(), NavAgentHelper.carriedVelocityOf(ship)
    local x, y, z = v.x - cx, v.y - cy, v.z - cz
    return ScaleConfig:toRealMeters(math.sqrt(x * x + y * y + z * z), "starSystem")
end

---@param ship Entity
---@return boolean
local function armed(ship)
    return ship:get(ConstructComponents.WeaponControl) ~= nil
end

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    return EntityName.within(entity, tostring(entity))
end

---The contract the job works, if it is one: a security contract (patrol, sweep, escort, rescue) of a project,
---or a project's haul or recovery contract for what it sells. A description, or nil.
---@param ship Entity
---@param job EconomyJob|nil
---@return string|nil
function AgentCommands.contractOf(ship, job)
    if not job then return nil end
    if job.projectId and (job.kind == "patrol" or job.kind == "sweep" or job.kind == "escort"
            or job.kind == "rescue") then
        return job.kind .. " contract"
    end
    if job.destination and job.itemId and (job.kind == "sale" or job.kind == "trade" or job.kind == "mining") then
        local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
        local key = job.destination .. ":" .. job.itemId
        if ProjectMethods.contracts("haul", ship)[key] then
            return "haul contract to " .. nameOf(Registry:alive(job.destination))
        end
        if ProjectMethods.contracts("recover", ship)[key] then return "recovery contract" end
    end
    return nil
end

---Stops what the captain does: no thought waits for it, its fight (an escort's too) and its job end,
---and a ship flying to a port lets the port go (a docked one stays docked until its order flies it out).
---@param ship Entity
---@param agent EconomyAgentComponent
---@return string|nil gaveUp The contract it gave up, if its job was one
function AgentCommands:stopWork(ship, agent)
    local system = agentSystem()
    system.awaiting[ship.id] = nil
    agent.why, agent.whyAbout = nil, nil
    local gaveUp = self.contractOf(ship, agent.job)
    if ship:get(combatComponent()) then combatSystem():release(ship) end
    local phase = DockingSystem:phaseOf(ship)
    if phase and phase ~= Enums.DockingPhase.Docked and phase ~= Enums.DockingPhase.Leaving then
        DockingSystem:release(ship)
    end
    system:endJob(agent)
    agent.homeward, agent.restUntil = nil, nil
    FormationSystem:leave(ship)
    return gaveUp
end

---Whether the ship can take the order: nil when it can, else why not ("unarmed", "no target",
---"not hostile", "at truce").
---@param ship Entity
---@param kind string
---@param target Entity|nil
---@return string|nil
function AgentCommands:canTake(ship, kind, target)
    if self.ArmedOnly[kind] and not armed(ship) then return "unarmed" end
    local wants = self.Kinds[kind]
    if (wants == "ship" or wants == "any") and not target then return "no target" end
    if (kind == "attack" or kind == "assault")
        and not FactionManager:isHostile(FactionManager:sideOf(ship), FactionManager:sideOf(target)) then
        return "not hostile"
    end
    local side = FactionManager:factionOf(ship) or ship
    if (kind == "attack" or kind == "assault") and FactionManager:atPeace(side, target) then
        return "at truce"
    end
    if wants == "system" then
        if type(target) ~= "number" then return "no system" end
        local opens = wormholes():driveOf(ship) and wormholes():isNextDoor(target)
        if not opens and not farAssets():gateToward(target) then return "no way there" end
    end
    return nil
end

---Where a ship told to hold keeps to: its spot, which moves with what it was ordered to stay by. Nil when that is
---gone, or for another order.
---@param agent EconomyAgentComponent
---@return Position|nil
function AgentCommands.placeOf(agent)
    local at = agent.command == "hold" and agent.commandAt
    if not at then return nil end
    if not agent.commandTargetId then return Position(at.x, at.y, at.z) end
    local by = Registry:alive(agent.commandTargetId)
    if not by then return nil end
    local from = EntityPosition.Get(by)
    return Position(from.x + at.x, from.y + at.y, from.z + at.z)
end

---Where a ship told to hold still flies to; nil once it is there.
---@param ship Entity
---@param agent EconomyAgentComponent
---@return Position|nil
function AgentCommands:headingFor(ship, agent)
    local place = self.placeOf(agent)
    if not place then return nil end
    local off = ScaleConfig:toRealMeters(EntityPosition.Get(ship):distance(place), "starSystem")
    return off > self.placeM and place or nil
end

---Gives the captain an order (`Kinds`), with its target. Ends its job first.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param kind string A key of `AgentCommands.Kinds`
---@param target Entity|integer|nil What the order is about: the ship to follow or attack, what to assault or
---guard, the station to dock at, the system to jump to
---@param wing integer|nil The wing of its fleet it patrols in, from 0 (`FleetOrders`); nil: alone
---@param hold { at: Position|nil, by: Entity|nil, holdFire: boolean|nil }|nil How a hold is kept: `at` a place
---the ship flies to first (by default, where it is), which moves with `by`, and with `holdFire` it picks no fight
---@return string|nil gaveUp The contract it gave up, if its job was one
function AgentCommands:issue(ship, agent, kind, target, wing, hold)
    assert(self.Kinds[kind], "AgentCommands: no order " .. tostring(kind))
    assert(not self:canTake(ship, kind, target), "AgentCommands: the ship can't take this order")
    if agent.command then self:lift(ship, agent, true) end
    local gaveUp = self:stopWork(ship, agent)
    -- One that still comes out of a gate holds where it will be let go.
    local at = hold and hold.at or passages():comesTo(ship) or EntityPosition.Get(ship)
    agent.command = kind
    agent.commandHoldsFire = hold and hold.holdFire or nil
    if self.Kinds[kind] == "system" then
        agent.commandTargetId, agent.commandSystem = nil, target
    else
        agent.commandTargetId, agent.commandSystem = target and target.id or nil, nil
    end
    agent.commandAt = { x = at.x, y = at.y, z = at.z }
    if hold and hold.by then
        local from = EntityPosition.Get(hold.by)
        agent.commandTargetId = hold.by.id
        agent.commandAt = { x = at.x - from.x, y = at.y - from.y, z = at.z - from.z }
    end
    agent.commandIssuedAt = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    agent.commandApplied, agent.commandWing = false, wing
    agent.state = Enums.EconomyAgentState.Commanded
    -- It flies in the scene while ordered, and so does what it attacks.
    Presence.DormantShips:wake(ship)
    if kind == "attack" then Presence.DormantShips:wake(target) end
    self:apply(ship, agent)
    return gaveUp
end

---Lifts the captain's order: it is idle, and thinks again under its standing orders.
---@param ship Entity|nil
---@param agent EconomyAgentComponent
---@param quiet boolean|nil Another order follows at once: what the order flew ends, nothing more
function AgentCommands:lift(ship, agent, quiet)
    local kind = agent.command
    if not kind then return end
    agent.command, agent.commandTargetId, agent.commandAt, agent.commandIssuedAt, agent.commandApplied =
        nil, nil, nil, nil, nil
    agent.commandSystem, agent.commandHoldsFire, agent.commandWing = nil, nil, nil
    agent.catchingUp, agent.catchUpAt, agent.moored = nil, nil, nil
    if ship and Registry:hasEntity(ship) then
        if kind == "follow" then self:leaveWing(ship) end
        if kind == "jump" then
            wormholes():stop(ship)
            if FormationSystem:isWingman(ship) then self:leaveWing(ship) end
        end
        if ship:get(combatComponent()) then combatSystem():release(ship) end
        -- One on its way to a port lets it go; one docked stays until its work flies it out.
        local phase = kind == "dock" and DockingSystem:phaseOf(ship)
        if phase and phase ~= Enums.DockingPhase.Docked and phase ~= Enums.DockingPhase.Leaving then
            DockingSystem:release(ship)
        end
    end
    agentSystem():endJob(agent)
end

---The wing `leader` leads for its followers, made when there is none.
---@param leader Entity
---@return Entity formation
function AgentCommands:wingOf(leader)
    local formation = FormationSystem:formationOf(leader)
    local lead = formation and FormationSystem:leaderOf(leader)
    if lead and lead.id == leader.id then return formation end
    -- Unpaced: the leader (the player's ship) flies at its own speed, and the wing keeps up as it can.
    return FormationSystem:create(self.wingShape, { leader }, { paceShare = 0 })
end

---Takes a follower out of its wing; a wing left with its leader alone ends.
---@param ship Entity
function AgentCommands:leaveWing(ship)
    local formation = FormationSystem:formationOf(ship)
    FormationSystem:leave(ship)
    local wing = formation and formation:get(require("Modules.Formations.Components").Formation)
    if wing and #wing.members <= 1 then FormationSystem:disband(formation) end
end

-- Points on a flat circle of `radius` round `centre`.
local function circleRound(centre, radius, count)
    local points = {}
    for i = 1, count do
        local angle = (i - 1) * 2 * math.pi / count
        points[i] = Position(centre.x + math.cos(angle) * radius, centre.y, centre.z + math.sin(angle) * radius)
    end
    return points
end

---Whether a ship or station is gone, or destroyed.
---@param entity Entity|nil
---@return boolean
local function dead(entity)
    if not entity then return true end
    local health = entity:get(CoreComponents.Health)
    return health ~= nil and health:isDestroyed()
end

---Whether the entity of this id is gone or destroyed (an attack's or a guard's target: the order ends).
---@param id integer|nil
---@return boolean
function AgentCommands.targetGone(id)
    return dead(id and Registry:alive(id))
end

---The station the ship docks at: `wanted` when it isn't hostile and has a port free for it, else the
---nearest such station of the system; nil when none will have it. Asks for the port.
---@param ship Entity
---@param wanted Entity|nil
---@return Entity|nil station
function AgentCommands:dockAt(ship, wanted)
    local own, from = FactionManager:sideOf(ship), EntityPosition.Get(ship)
    local function welcome(station)
        return station and not dead(station) and not FactionManager:isHostile(own, FactionManager:factionOf(station))
    end
    if welcome(wanted) and DockingSystem:requestDock(ship, wanted, false) then return wanted end
    -- A hired ship has no use for another port than that of the place it works at.
    if ship:get(require("Modules.Construction.Components").Contractor) then return nil end
    local stations = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local station = Registry:alive(entry.entity and entry.entity.id)
        if station and station ~= wanted and welcome(station) then
            stations[#stations + 1] = { station = station, d = from:distance(EntityPosition.Get(station)) }
        end
    end
    table.sort(stations, function(a, b) return a.d < b.d end)
    for _, s in ipairs(stations) do
        if DockingSystem:requestDock(ship, s.station, false) then return s.station end
    end
    return nil
end

---Whether a guard of it is a patrol round it: a station or a gate, which stays where it is.
---@param ward Entity
---@return boolean
local function standsStill(ward)
    return ward:get(require("Modules.Docking.Components").DockingPorts) ~= nil
        or ward:get(require("Modules.Travel.Components").Gate) ~= nil
end

---A patrol round `centre`, engaging what is hostile there; a wing of a fleet (`agent.commandWing`) flies its
---own part of the circle, together.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param at Entity What it patrols at
---@param centre Position
---@param radius number
---@return CombatAgentComponent
function AgentCommands:patrolAt(ship, agent, at, centre, radius)
    local wing = agent.commandWing
    if not wing then
        return combatComponent()(Enums.CombatTask.Patrol, circleRound(centre, radius, self.guardPoints), nil)
    end
    local height = ScaleConfig:toGameUnits(self.wingHeightM, "starSystem") * (wing % 5 - 2)
    local points = circleRound(Position(centre.x, centre.y + height, centre.z), radius, self.guardPoints)
    local patrol, first = {}, math.floor(wing * 0.382 * self.guardPoints)
    for i = 1, #points do patrol[i] = points[(first + i - 1) % #points + 1] end
    local combat = combatComponent()(Enums.CombatTask.Patrol, patrol, at.id)
    local owner = ship:get(require("Modules.Economy.Components").Ownership):getOwner()
    combat.wingKey = string.format("fleet:%d:%s:%d:%d", owner, agent.command, at.id, wing)
    return combat
end

---Whether a ship ordered to dock is docked, or docking, at the station it is to (any, when the order names
---none): there it stays.
---@param ship Entity
---@param agent EconomyAgentComponent
---@return boolean
local function docksAsOrdered(ship, agent)
    local docking = ship:get(require("Modules.Docking.Components").Docking)
    if agent.command ~= "dock" or not docking then return false end
    return not agent.commandTargetId or docking:getStation() == agent.commandTargetId
end

---Sets the ship flying its order: out of its port first (unless it docks there), then a hold (a small
---patrol for an armed ship, back to its spot and a Hold for another), its slot in the leader's wing, a
---fight with its target, a guard of its ward, or a docking.
---@param ship Entity
---@param agent EconomyAgentComponent
function AgentCommands:apply(ship, agent)
    local phase = DockingSystem:phaseOf(ship)
    local kind = agent.command
    if docksAsOrdered(ship, agent) then
        agent.commandApplied = true
        return
    end
    if phase == Enums.DockingPhase.Docked then
        DockingSystem:undock(ship)
        agent.activity = "undocking"
        return
    elseif phase then
        return
    end
    -- A fight it still has (one a load brought back) gives way to the order's own.
    if kind ~= "follow" and ship:get(combatComponent()) then combatSystem():release(ship) end
    if kind == "hold" then
        local by = Registry:alive(agent.commandTargetId)
        local centre = self.placeOf(agent)
        if not centre then return self:lift(ship, agent) end
        if armed(ship) and not agent.commandHoldsFire then
            local radius = ScaleConfig:toGameUnits(self.holdRadiusM, "starSystem")
            ship:add(combatComponent()(Enums.CombatTask.Patrol, circleRound(centre, radius, self.holdPoints), nil))
        else
            -- One told to hold its fire waits where it stops, as long as that is near the place.
            local near = ScaleConfig:toGameUnits(self.waitM, "starSystem")
            local there = agent.commandHoldsFire and EntityPosition.Get(ship):distance(centre) <= near
            agent.order = Nav.order(ship, there and Nav.Orders.Hold {}
                or Nav.Orders.MoveTo { target = centre, frame = by })
        end
        agent.activity = self:headingFor(ship, agent) and "flying to its place" or "holding position"
    elseif kind == "follow" then
        local leader = Registry:alive(agent.commandTargetId)
        if not leader then return self:lift(ship, agent) end
        agent.commandApplied = true
        if metresBetween(ship, leader) > self.catchUpM then return self:catchUp(ship, agent, leader) end
        -- One in its wing already keeps its slot.
        local lead = FormationSystem:leaderOf(ship)
        if not lead or lead.id ~= leader.id then FormationSystem:join(self:wingOf(leader), ship) end
        agent.activity = "following " .. nameOf(leader)
    elseif kind == "attack" then
        local target = Registry:alive(agent.commandTargetId)
        if dead(target) then return self:lift(ship, agent) end
        local radius = ScaleConfig:toGameUnits(self.holdRadiusM, "starSystem")
        local combat = combatComponent()(Enums.CombatTask.Patrol, circleRound(EntityPosition.Get(ship), radius, self.holdPoints), nil)
        combat.forcedTarget = target.id
        ship:add(combat)
        agent.activity = "attacking " .. nameOf(target)
    elseif kind == "assault" then
        local target = Registry:alive(agent.commandTargetId)
        if dead(target) then return self:lift(ship, agent) end
        local radius = ScaleConfig:toGameUnits(self.assaultRadiusM, "starSystem")
        ship:add(self:patrolAt(ship, agent, target, EntityPosition.Get(target), radius))
        agent.activity = "assaulting " .. nameOf(target)
    elseif kind == "guard" then
        local ward = Registry:alive(agent.commandTargetId)
        if dead(ward) then return self:lift(ship, agent) end
        local combat
        if standsStill(ward) then
            -- A station or a gate: a patrol round it, as a station's guards fly.
            local body = ward:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
            combat = self:patrolAt(ship, agent, ward, body:getPos(), body:getBoundingRadius() * self.guardRadii)
        else
            local radius = ScaleConfig:toGameUnits(self.holdRadiusM, "starSystem")
            combat = combatComponent()(Enums.CombatTask.Escort, circleRound(EntityPosition.Get(ward), radius, self.holdPoints), nil)
            combat.ward = ward.id
            Presence.DormantShips:wake(ward)
        end
        ship:add(combat)
        agent.activity = "guarding " .. nameOf(ward)
    elseif kind == "dock" then
        local station = self:dockAt(ship, Registry:alive(agent.commandTargetId))
        if not station then
            agent.activity = "no port free"
            agent.why, agent.whyAbout = AgentReasons.Why.NoPortAnywhere, nil
            agent.commandRetryAt = (agent.commandRetryAt or 0) + 1
            return
        end
        agent.commandTargetId = station.id
        agent.activity = "docking at " .. nameOf(station)
    elseif kind == "jump" then
        if wormholes():driveOf(ship) then return self:openWay(ship, agent) end
        local opener = wormholes():openerFor(ship, agent.commandSystem)
        if opener then
            -- One of its own opens a wormhole there: through that, at its side.
            agentSystem():dropOrder(agent)
            FormationSystem:join(self:wingOf(opener), ship)
            agent.activity = "jumping with " .. nameOf(opener)
            agent.commandApplied = true
            return
        end
        local point = farAssets():gateToward(agent.commandSystem)
        if not point then return self:lift(ship, agent) end
        agent.order = Nav.order(ship, Nav.Orders.MoveTo { target = point })
        agent.activity = "jumping to " .. farAssets():systemName(agent.commandSystem)
    end
    agent.commandApplied = true
end

---The ship stops, and holds from where it is now.
---@param ship Entity
---@param agent EconomyAgentComponent
function AgentCommands:holdHere(ship, agent)
    agentSystem():dropOrder(agent)
    agent.order = Nav.order(ship, Nav.Orders.Hold {})
end

---A ship that opens wormholes by itself has the order to jump: it flies clear of what is too near for one, then holds
---there while it charges (`WormholeDriveSystem`), which takes it and its wing through.
---@param ship Entity
---@param agent EconomyAgentComponent
function AgentCommands:openWay(ship, agent)
    agent.commandApplied = true
    local drives = wormholes()
    if drives:isBusy(ship) then
        -- A hold ends where it was ordered: from a flight the ship would turn back there while its wormhole opens
        -- ahead of it. Ordered anew until it has stopped, it holds where it comes to rest.
        if drives:isCharging(ship) and speedOf(ship) > self.restMS then self:holdHere(ship, agent) end
        return
    end
    local next = drives:isNextDoor(agent.commandSystem) and agent.commandSystem
        or farAssets():nextToward(agent.commandSystem)
    if not next then return self:lift(ship, agent) end
    local ok, _, centre, reach = drives:begin(ship, next)
    if ok then
        self:holdHere(ship, agent)
        agent.activity = "opening a wormhole to " .. farAssets():systemName(next)
        return
    end
    -- What else keeps it from that (its travel drive runs, say) passes.
    local order = agent.order
    local status = order and Registry:hasEntity(order) and order:get(Nav.Components.OrderStatus)
    if not centre or status and not status:hasEnded() then return end
    agentSystem():dropOrder(agent)
    agent.order = Nav.order(ship, Nav.Orders.MoveTo { target = drives:clearOf(ship, centre, reach) })
    agent.activity = "flying clear to open a wormhole"
end

---Out of the wing and after the leader on the ship's own plan (the travel drive takes it there). An
---order already flying after the leader is left alone.
---@param ship Entity
---@param agent EconomyAgentComponent
---@param leader Entity
function AgentCommands:catchUp(ship, agent, leader)
    local order = agent.order
    local status = order and Registry:hasEntity(order) and order:get(Nav.Components.OrderStatus)
    if agent.catchingUp and status and not status:hasEnded() and order:get(Nav.Components.MoveToOrder) then return end
    self:leaveWing(ship)
    agentSystem():dropOrder(agent)
    agent.order = Nav.order(ship, Nav.Orders.MoveTo { target = leader })
    agent.catchingUp = true
    agent.catchUpAt = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    agent.activity = "catching up with " .. nameOf(leader)
end

---Whether a docked ship on an order keeps its port from ships that come to trade: the one the player has
---picked to sell (`PlayerShipSales.pick`), ordered to dock at the station they are docked at. Any other
---gives way, so a fleet ordered in can't shut out the station's trade.
---@param ship Entity
---@param agent EconomyAgentComponent
---@return boolean
function AgentCommands:keepsPort(ship, agent)
    if agent.command ~= "dock" then return false end
    -- The ship the player left to fly another stays where they left it.
    if agent.moored then return true end
    -- A hired ship works from its berth.
    if ship:get(require("Modules.Construction.Components").Contractor) then return true end
    if not require("Modules.Player.Managers.PlayerShipSales").isPicked(ship) then return false end
    local Docking = require("Modules.Docking.Components").Docking
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not flown or DockingSystem:phaseOf(flown) ~= Enums.DockingPhase.Docked then return false end
    local docking = ship:get(Docking)
    return docking ~= nil and docking:getStation() == flown:get(Docking):getStation()
end

---The ship's step while it has an order (`EconomyAgentSystem:step`): keeps it flying the order. An
---attack or an assault ends with its target, a guard with its ward; a docked ship stays docked.
---@param ship Entity
---@param agent EconomyAgentComponent
function AgentCommands:step(ship, agent)
    agent.state = Enums.EconomyAgentState.Commanded
    if not agent.commandApplied then return self:apply(ship, agent) end
    local kind = agent.command
    if kind == "follow" then
        local leader = Registry:alive(agent.commandTargetId)
        if not leader then return self:lift(ship, agent) end
        local d = metresBetween(ship, leader)
        if agent.catchingUp then
            if d <= self.rejoinM then
                agent.catchingUp, agent.catchUpAt = nil, nil
                agentSystem():dropOrder(agent)
                FormationSystem:join(self:wingOf(leader), ship)
                agent.activity = "following " .. nameOf(leader)
            else
                -- Arrived where the leader was, or given up: after it again.
                self:catchUp(ship, agent, leader)
            end
            return
        end
        if d > self.catchUpM then return self:catchUp(ship, agent, leader) end
        local lead = FormationSystem:leaderOf(ship)
        if not lead or lead.id ~= leader.id then FormationSystem:join(self:wingOf(leader), ship) end
    elseif kind == "attack" then
        -- Its target dead or gone, it goes back to its standing orders.
        if dead(Registry:alive(agent.commandTargetId)) then return self:lift(ship, agent) end
        if not ship:get(combatComponent()) then agent.commandApplied = false end
    elseif kind == "guard" or kind == "assault" then
        if dead(Registry:alive(agent.commandTargetId)) then return self:lift(ship, agent) end
        if not ship:get(combatComponent()) then agent.commandApplied = false end
    elseif kind == "dock" then
        local phase = DockingSystem:phaseOf(ship)
        if phase == Enums.DockingPhase.Docked then
            agent.activity = "docked at " .. nameOf(Registry:alive(agent.commandTargetId))
        elseif phase == nil or phase == Enums.DockingPhase.Failed then
            -- Turned away, or its port taken: the next station.
            if phase then DockingSystem:release(ship) end
            agent.commandApplied = false
        end
    elseif kind == "jump" then
        -- At the gate it goes on as a record in transit; if the way is gone, back to standing orders.
        if passages():isPassing(ship) then return end
        if wormholes():driveOf(ship) then return self:openWay(ship, agent) end
        local opener, leader = wormholes():openerFor(ship, agent.commandSystem), FormationSystem:leaderOf(ship)
        local isWith = leader ~= nil and leader.id ~= ship.id
        if opener and isWith and leader.id == opener.id then return end
        if opener or isWith then
            -- One of its own opens a wormhole there now, or no longer does.
            if isWith then self:leaveWing(ship) end
            agent.commandApplied = false
            return
        end
        local point, reach, gate = farAssets():gateToward(agent.commandSystem)
        if not point then return self:lift(ship, agent) end
        local at = EntityPosition.Get(ship)
        local dx, dy, dz = at.x - point.x, at.y - point.y, at.z - point.z
        if dx * dx + dy * dy + dz * dz <= reach * reach then
            if farAssets():leaveThrough(gate, ship, agent, agent.commandSystem) then return end
        end
        local order = agent.order
        local status = order and Registry:hasEntity(order) and order:get(Nav.Components.OrderStatus)
        if not status or status:hasEnded() then agent.commandApplied = false end
    elseif kind == "hold" then
        agent.activity = self:headingFor(ship, agent) and "flying to its place" or "holding position"
        if armed(ship) and not agent.commandHoldsFire then
            if not ship:get(combatComponent()) then agent.commandApplied = false end
        else
            -- Back at its spot it holds there.
            local order = agent.order
            local status = order and Registry:hasEntity(order) and order:get(Nav.Components.OrderStatus)
            if not status or status:hasEnded() then
                agentSystem():dropOrder(agent)
                agent.order = Nav.order(ship, Nav.Orders.Hold {})
            end
        end
    end
end

---Lifts every captain's order (the player leaves the system: no wing goes along yet).
function AgentCommands:liftAll()
    local Economy = require("Modules.Economy.Components")
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local ordered = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        if agent.command and not agent.moored then
            ordered[#ordered + 1] = { commander = commander, agent = agent }
        end
    end
    for _, entry in ipairs(ordered) do
        self:lift(PeopleManager:postOf(entry.commander), entry.agent)
    end
end

return AgentCommands
