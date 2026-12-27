-- What a home fleet does (`HomeFleetSystem`, `AdmiralPlan`), in the game of `Testbeds/HomeFleet`: it lies at anchor by
-- its naval base, which the map names, while a trader docks there; its admiral sends it on patrol as one wing the
-- battleship leads, to a station and to the gate, which a ship still gets through; it defends the system by itself when
-- an enemy comes; and with an enemy here too strong for it, its admiral calls the realm's ships from next door and
-- attacks it with them. Saves screenshots to LTHEORY_FLEET_SHOTS (none without it). Logs each failed check and
-- ends with a failure exit code.
--
--   LTHEORY_FLEET_WAR=1   only the two fights, without the anchorage and the patrol before them
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/HomeFleetPatrol
--
-- Design: doc/script/factions.md ("Admirals")

local ScaleConfig      = require('Config.Gen.UniverseScaleConfig')
local Registry         = require('Core.ECS.Registry')
local Formations       = require('Modules.Formations.Components')
local Travel           = require('Modules.Travel.Components')
local FleetOrders      = require('Modules.Economy.Managers.FleetOrders')
local FactionManager   = require('Modules.Factions.Managers.FactionManager')
local PlayerAim        = require('Modules.Player.Managers.PlayerAim')
local ShipBrief        = require('Modules.Player.Managers.ShipBrief')
local AdmiralSystem    = require('Modules.Factions.Systems.AdmiralSystem')
local HomeFleetSystem  = require('Modules.Factions.Systems.HomeFleetSystem')
local WarFrontSystem   = require('Modules.Factions.Systems.WarFrontSystem')
local DockingSystem    = require('Modules.Docking.Systems.DockingSystem')
local FormationSystem  = require('Modules.Formations.Systems.FormationSystem')
local SpawnerSystem    = require('Modules.Spawning.Systems.SpawnerSystem')
local LiveHistory      = require('Modules.Strategy.Systems.LiveHistorySystem')
local EntityPosition   = require('Shared.Helpers.EntityPosition')
local DevTools         = require('Shared.Tools.DevTools')
local HomeFleetTest    = require('States.App.Tests.Testbeds.HomeFleet')

---@class HomeFleetPatrolTestbed: HomeFleetTestbed
local PatrolTest = Subclass("HomeFleetPatrolTestbed", HomeFleetTest)

local FAST = 8

---@param a Entity
---@param b Entity
---@return number metres
local function apart(a, b)
    return ScaleConfig:toRealMeters(EntityPosition.Get(a):distance(EntityPosition.Get(b)), "starSystem")
end

---Whether every ship of the group flies in one wing, led by the first of them, within `rangeM` of it.
---@param ids integer[]
---@param rangeM number
---@return boolean
local function together(ids, rangeM)
    local lead = Registry:alive(ids[1])
    local formation = lead and FormationSystem:formationOf(lead)
    local members = formation and formation:get(Formations.Formation):getMembers() or {}
    if members[1] ~= ids[1] or #members < #ids then return false end
    for _, id in ipairs(ids) do
        if apart(lead, Registry:alive(id)) > rangeM then return false end
    end
    return true
end

---@param entry SpawnedFaction
---@return FleetCommand
local function commandOf(entry) return assert(AdmiralSystem:commandOf(entry.leader.id)) end

---Waits for the admiral to decide so, thinking at once.
---@param entry SpawnedFaction
---@param plan string
---@param limitS number
---@return boolean
function PatrolTest:decides(entry, plan, limitS)
    return self:wait(limitS, function() return commandOf(entry).admiral.plan == plan end)
end

---How far the ships of a group are from their berths, at most.
---@param base Entity
---@param group { group: integer, ids: integer[] }
---@return number metres
local function offBerth(base, group)
    local furthest = 0
    for id, hold in pairs(HomeFleetSystem:berths(base, group.group, group.ids)) do
        furthest = math.max(furthest, EntityPosition.Get(Registry:alive(id)):distance(hold.at))
    end
    return ScaleConfig:toRealMeters(furthest, "starSystem")
end

---At anchor: each in its berth, what the player reads of it, and the traffic at its base.
---@param entry SpawnedFaction
---@param base Entity
function PatrolTest:checkAnchor(entry, base)
    self:check(self:decides(entry, "anchor", 120), "the admiral has them lie at anchor")
    local group = AdmiralSystem:groupsOf(entry)[1]
    if not self:check(group ~= nil and group.work == "anchor", "the group is known to") then return end
    self:checkPort(entry, base)
    local off = offBerth(base, group)
    self:check(off < 3500, "each keeps its berth (%.0f m off at most)", off)
    local lead = Registry:alive(group.ids[1])
    local brief = ShipBrief.of(lead, nil)
    self:check(brief.group == "Line group: 1 Battleship, 1 Destroyer, 1 Frigate, 2 Fighters",
        "its flagship tells of the group (%s)", tostring(brief.group))
    self:check(brief.work:find("At anchor at ", 1, true) == 1, "and what it does (%s)", tostring(brief.work))
    self:check(brief.rank == "Adm.", "with its admiral aboard (%s %s, of %s)", brief.rank, brief.captain, brief.faction)
    self:check(ShipBrief.of(Registry:alive(group.ids[2]), nil).group == nil, "the others only of themselves")
    self:check(HomeFleetSystem:bases()[base.id] == "Line group, at anchor", "the map has their naval base (%s)",
        tostring(HomeFleetSystem:bases()[base.id]))
    self:picture(lead, "anchor", 4)
    self:pictureReadings(lead, base)
end

---What the player reads of the group: the target panel for its flagship, and its base on the map.
---@param lead Entity
---@param base Entity
function PatrolTest:pictureReadings(lead, base)
    if not os.getenv('LTHEORY_FLEET_SHOTS') then return end
    DevTools:teleportTo(lead)
    self.player:setMode(Enums.CameraMode.Chase)
    self:wait(15, function() return PlayerAim:pick(lead) end)
    local sensor = self.playerShip:get(require('Modules.Sensors.Components').Sensor)
    self:wait(30, function() return sensor:getTarget() ~= nil end)
    -- As after a full scan, before the panel fades again.
    local view = sensor:getTarget()
    if view then sensor:getState().reads[view] = 3 end
    self:shoot("target", 1.5)
    PlayerAim:clearTarget()
    self:setMapMode(2)
    self.pace = 1
    self:wait(2)
    local map = self:map()
    for _, e in ipairs(map.entries) do
        if e.entity and e.entity.id == base.id then
            map:select({ entry = e })
            map:flyTo(map.selected)
            break
        end
    end
    self:shoot("map", 5)
    self:setMapMode(0)
end

---One of the faction's traders in the system.
---@param entry SpawnedFaction
---@return Entity|nil
local function traderOf(entry)
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local captain = Registry:hasEntity(ship.entity) and FleetOrders.captainOf(entry.leader, ship.entity)
        if captain and captain.kind == "Hauler" and not DockingSystem:phaseOf(ship.entity) then return ship.entity end
    end
    return nil
end

---Puts a trader into the scene beside something, awake.
---@param trader Entity
---@param beside Entity
local function bring(trader, beside)
    local at, off = EntityPosition.Get(beside), ScaleConfig:toGameUnits(25e3, "starSystem")
    require('Modules.Presence').DormantShips:wake(trader)
    trader:get(require('Modules.Physics.Components').RigidBody):getRigidBody()
        :setPos(Position(at.x + off, at.y, at.z + off))
end

---A trader docks at their base past them, and leaves again.
---@param entry SpawnedFaction
---@param base Entity
function PatrolTest:checkPort(entry, base)
    local trader = traderOf(entry)
    if not self:check(trader ~= nil, "there is a trader to dock") then return end
    bring(trader, base)
    FleetOrders.give(entry.leader, { trader }, "dock", base)
    local started = self.clock
    local docked = self:wait(400, function()
        local docking = trader:get(require('Modules.Docking.Components').Docking)
        return docking ~= nil and docking:getStation() == base.id
            and DockingSystem:phaseOf(trader) == Enums.DockingPhase.Docked
    end)
    self:check(docked, "a trader docks at their base (%.0f s)", self.clock - started)
    FleetOrders.give(entry.leader, { trader }, "resume")
end

---On patrol: to each place in turn, as one wing. One leg is watched from beside the flagship, at the game's own pace.
---@param entry SpawnedFaction
---@param base Entity
function PatrolTest:checkPatrol(entry, base)
    self.pace = FAST
    local command, group = commandOf(entry), AdmiralSystem:groupsOf(entry)[1]
    local ids, lead = group.ids, Registry:alive(group.ids[1])
    command.admiral.since = command.admiral.since - Config.game.admirals.anchorS * 2
    if not self:check(self:decides(entry, "patrol", 60), "in time they go on patrol") then return end
    local seen, gate = {}, nil
    while command.admiral.plan == "patrol" and command.admiral.targetId ~= base.id do
        local target, started = Registry:alive(command.admiral.targetId), self.clock
        local watched = #seen == 1
        if watched then
            self:setOrbitFocus(lead, self:orbitDistances(500))
            self.pace = 1
        else
            self.player:setMode(Enums.CameraMode.Chase)
            self.pace = FAST
        end
        local came = self:wait(1500, function() return apart(lead, target) < 40e3 end)
        self:check(came, "their flagship is at %s after %.0f s%s", tostring(target), self.clock - started,
            watched and ", watched" or "")
        if not came then return end
        started = self.clock
        local joined = self:wait(300, function() return together(ids, 12e3) end)
        self:check(joined, "with all %d in its wing %.0f s later", #ids, self.clock - started)
        if #seen < 2 then
            local work = ShipBrief.of(lead, nil).work
            self:check(work:find("Patrolling at ", 1, true) == 1, "it says so (%s)", work)
            self:picture(lead, watched and "wing" or "patrol", watched and 6 or 5, target)
        end
        seen[#seen + 1] = target
        if target:get(Travel.Gate) then
            gate = target
            self:checkGate(entry, target)
        end
        command.thereAt = (command.thereAt or self.clock) - Config.game.admirals.lookS
        self:wait(120, function() return command.admiral.targetId ~= target.id end)
    end
    self:check(gate ~= nil and #seen >= 2, "%d places, a gate among them", #seen)
    self.player:setMode(Enums.CameraMode.Chase)
    self.pace = FAST
    self:check(self:decides(entry, "anchor", 1500), "and then they are at their base again")
    self.pace = 4
    local berthed = self:wait(400, function() return offBerth(base, group) < 3500 end)
    self:check(berthed, "each in its berth (%.0f m off at most)", offBerth(base, group))
end

---A trader leaves through the gate while the group is there.
---@param entry SpawnedFaction
---@param gate Entity
function PatrolTest:checkGate(entry, gate)
    local toward
    for _, g in ipairs(WarFrontSystem:gates()) do if g.gate == gate then toward = g.toward end end
    local command, trader = commandOf(entry), nil
    self:wait(300, function()
        -- They stay until it is through.
        command.thereAt, trader = nil, traderOf(entry)
        return trader ~= nil
    end)
    if not self:check(trader ~= nil, "there is a trader to send") then return end
    bring(trader, gate)
    FleetOrders.give(entry.leader, { trader }, "jump", toward)
    local started = self.clock
    local left = self:wait(600, function()
        command.thereAt = nil
        return not Registry:hasEntity(trader)
    end)
    self:check(left, "a trader leaves through the gate past them (%.0f s)", self.clock - started)
end

---How many of these ships are destroyed or have given up.
---@param ships Entity[]
---@param owner SpawnedFaction Whose they were
---@return integer
local function lost(ships, owner)
    local n = 0
    for _, ship in ipairs(ships) do
        if not Registry:hasEntity(ship) or FactionManager:inTruce(ship.id)
            or not FleetOrders.captainOf(owner.leader, ship) then
            n = n + 1
        end
    end
    return n
end

---Takes ships out of the scene.
---@param ships Entity[]
---@param from integer The first of them to go
local function take(ships, from)
    for i = from, #ships do
        for _, spawned in ipairs(SpawnerSystem:getAgents()) do
            if spawned.entity == ships[i] then SpawnerSystem:removeShip(spawned) break end
        end
    end
end

---Sets two factions at war with each other, or at peace.
---@param a SpawnedFaction
---@param b SpawnedFaction
---@param relation number
local function relate(a, b, relation)
    for _, pair in ipairs({ { a, b }, { b, a } }) do
        FactionManager:setBaseline(pair[1].entity, pair[2].entity, relation)
        FactionManager:setRelation(pair[1].entity, pair[2].entity, relation)
    end
end

---An enemy comes for the base: the group, all there is, defends it.
---@param entry SpawnedFaction
---@param base Entity
---@param other SpawnedFaction Who the enemy is
function PatrolTest:checkDefence(entry, base, other)
    local command = commandOf(entry)
    for _, id in ipairs({ unpack(command.order) }) do
        local ship = Registry:alive(id)
        if ship and not HomeFleetSystem:has(ship) then
            AdmiralSystem:leave(ship)
            take({ ship }, 1)
        end
    end
    local at, enemies = EntityPosition.Get(base), {}
    local off = ScaleConfig:toGameUnits(18e3, "starSystem")
    for i = 1, 3 do
        enemies[i] = SpawnerSystem:spawnAgent({ kind = "Frigate", owner = other.leader, awaitsOrders = true,
            position = Position(at.x + off, at.y + off * 0.1 * i, at.z) })
    end
    relate(entry, other, -1)
    FleetOrders.give(other.leader, enemies, "assault", base)
    -- As with a war fleet on its way out that a ship of the group joins.
    command.admiral.plan = "withdraw"
    self:check(self:decides(entry, "defend", 120), "with only the group here, its admiral defends the base")
    self:check(self:wait(900, function() return lost(enemies, other) > 0 end),
        "and an enemy ship is destroyed or gives up")
    take(enemies, 1)
end

-- Metres between two of the fleet's ships, by their middles: a battleship is 2 km long.
local LINE_GAP_M = 3000

---A line of battleships that waits in the open with orders to hold their fire, out from the side of the base the
---group lies on: well past what counts as an attack on the base, within sight of the group.
---@param base Entity
---@param other SpawnedFaction Whose they are
---@param count integer
---@return Entity[]
local function fleetInTheOpen(base, other, count)
    local at, berth = EntityPosition.Get(base), HomeFleetSystem:berth(base, 1)
    local out = Vec3f(berth.x - at.x, 0, berth.z - at.z):normalize()
    local off = at:distance(berth) + ScaleConfig:toGameUnits(Config.game.admirals.sightM * 0.85, "starSystem")
    local ships = {}
    for i = 1, count do
        local side = ScaleConfig:toGameUnits(LINE_GAP_M, "starSystem") * (i - count / 2)
        local ship = SpawnerSystem:spawnAgent({ kind = "Battleship", owner = other.leader, awaitsOrders = true,
            position = Position(at.x + out.x * off - out.z * side, at.y, at.z + out.z * off + out.x * side) })
        FleetOrders.give(other.leader, { ship }, "hold", nil, nil, nil, { [ship.id] = { holdFire = true } })
        ships[i] = ship
    end
    return ships
end

---An enemy fleet in the open stronger than the group: its admiral calls the realm's ships from next door, and
---fights with them.
---@param entry SpawnedFaction
---@param base Entity
---@param other SpawnedFaction
function PatrolTest:checkCall(entry, base, other)
    local command, model = commandOf(entry), LiveHistory:model()
    command.seen = {}
    -- The trader sent through the gate left as a ship that withdraws does, after which its fleet regroups.
    WarFrontSystem.regroupUntil[entry] = nil
    local gates = WarFrontSystem:gates()
    local there = model:hold(model.systems[gates[1].toward], entry.history)
    local more = 120 * LiveHistory:shipRatio(entry.history)
    there.fleet, model.factions[entry.history].fleet = there.fleet + more, model.factions[entry.history].fleet + more
    local ships = #command.order
    -- Their admiral sees them all at once: one that sees the first alone goes for it.
    command.awaits, command.decision = true, nil
    local enemies = fleetInTheOpen(base, other, 3)
    command.awaits = nil
    self:check(self:wait(300, function() return command.decision ~= nil and command.decision.call end),
        "against more than they can beat they call for help (%s)", tostring(command.admiral.plan))
    -- (Once the hulls of their kinds are built, in the background.)
    if not self:check(self:wait(900, function() return #command.order > ships and not command.awaits end),
        "and ships come from next door (%d, %d before)", #command.order, ships) then return end
    self:check(self:decides(entry, "attack", 300), "with those they attack it (%s)", tostring(command.admiral.plan))
    self:check(self:wait(600, function() return lost(enemies, other) > 0 end),
        "and an enemy ship is destroyed or gives up (%d of %d)", lost(enemies, other), #enemies)
end

function PatrolTest:run()
    local entry = self:checkGroup("in a new game")
    if not entry then return end
    self.pace = 4
    self:wait(120, function() return AdmiralSystem:admiralOf(entry) ~= nil end)
    if not self:check(AdmiralSystem:commandOf(entry.leader.id) ~= nil, "an admiral leads them") then return end
    local base = assert(HomeFleetSystem:baseOf(entry))
    -- Their war's strikes, and what else the history sends, wait until the peace has been looked at.
    for _, front in ipairs(WarFrontSystem:getFronts()) do front.nextWaveAt = math.huge end
    WarFrontSystem.reinforce = function() return false end
    Config.game.admirals.patrolStops = 2
    if not os.getenv('LTHEORY_FLEET_WAR') then
        self:checkAnchor(entry, base)
        self:checkPatrol(entry, base)
        self.pace = 4
    end
    local front = WarFrontSystem:getFronts()[1]
    if not self:check(front ~= nil, "their realm has an enemy next door") then return end
    self:checkDefence(entry, base, front.enemyEntry)
    self:checkCall(entry, base, front.enemyEntry)
end

return PatrolTest
