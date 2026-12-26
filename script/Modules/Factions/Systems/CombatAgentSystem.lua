local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PirateRealmSystem = require("Modules.Factions.Systems.PirateRealmSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local CombatTacticsSystem = require("Modules.Factions.Systems.CombatTacticsSystem")
local People = require("Modules.People.Components")

local function RaidSystem() return require("Modules.Factions.Systems.RaidSystem") end

-- Design: doc/script/factions.md

---Flies the ships on fighting jobs (`CombatAgentComponent`). On a patrol, a ship circles its points
---(round the station it guards) and, when a ship of a hostile faction comes within `guardRange`,
---follows it close (a ship with a doctrine flies maneuvers at it instead: `CombatTacticsSystem`); its
---weapons do the rest, the target first (`WeaponControl` focus). Among the
---hostiles in reach a captain takes the one nearest by a measure that grows with the others already
---engaging it (`crowding`) and leans by the captain's own bias, so a group spreads over the enemy
---instead of all of them picking the same nearest ship. On a raid, a ship hunts the nearest trader or miner of a
---faction it is hostile to within `huntRange` (not one docked), and follows it; staying within
---`raidRange` for `raidS` forces part of the victim's cargo out into its hold (carried to its
---faction's den to sell, or, without one, fenced at once for part of its value), raises the threat at the victim's stations, turns the victim's
---faction against the raider, and sends it off to find another. Prey defends itself once the raider is
---near (`RaidSystem`). A raider that a hostile patrol or the player in an armed ship comes close to breaks off. An
---escort follows its ward and engages hostile ships within `guardRange` of it. A ship that defends itself against an
---attacker (`FactionManager:attackersOf`) engages it as an enemy; a raider only turns its guns on it, and keeps to
---its raid. The decisions are made every `scanS`; the flights are navigation orders (Patrol, Follow). The ships that
---patrol one station fly it as a wing (`FormationSystem`): the most experienced captain leads and flies the route,
---the others hold their slots, and an engagement (a Combat order) takes a wingman out of its slot until it ends. Runs
---at PreSim.
---@class CombatAgentSystem
local CombatAgentSystem = Class("CombatAgentSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function CombatAgentSystem:registerVars()
    self.profiler = QuickProfiler("CombatAgentSystem", false, false)
    self.scanS = 2
    self.guardRange = ScaleConfig:toGameUnits(40e3, "starSystem")
    -- Raiders hunt across the star system (the travel drive closes the distance).
    self.huntRange = ScaleConfig:toGameUnits(1e11, "starSystem")
    self.raidRange = ScaleConfig:toGameUnits(3e3, "starSystem")
    self.raidS = 10
    -- The share of each cargo a raid takes, and how far a raid turns the victim's faction.
    self.raidShare = 0.3
    self.raidPenalty = 0.2
    -- After a raid, or when security drives it off, a pirate leaves victims alone this long.
    self.pirateCooldownS = 60
    -- A raider this near its route lies in wait there; one farther off is still on its way back to it.
    self.waitRange = ScaleConfig:toGameUnits(100e3, "starSystem")
    -- Followers keep this far behind their target, in metres.
    self.followGapM = 1500
    -- A ship with a doctrine flies its maneuvers within this of its target, and follows it from farther.
    self.tacticsRange = ScaleConfig:toGameUnits(50e3, "starSystem")
    -- How much farther a target seems for each other ship engaging it: 0.6 makes one with two
    -- attackers already about as good as a free one twice as far.
    self.crowding = 0.6
    ---@type table<integer, integer> Target entity id -> the agents engaging it
    self.engagers = {}
end

function CombatAgentSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function CombatAgentSystem:onPreSim(e)
    self:update()
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return body and body:getPos() or nil
end

---@param a Position
---@param b Position
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function CombatAgentSystem:update()
    self.profiler:start()
    local now = MarketplaceSystem:now()
    local agents = {}
    local engagers = {}
    for ship, agent in Registry:view(Factions.CombatAgent) do
        agents[#agents + 1] = { ship, agent }
        if agent.target then engagers[agent.target] = (engagers[agent.target] or 0) + 1 end
    end
    self.engagers = engagers
    for _, entry in ipairs(agents) do
        local ship, agent = entry[1], entry[2]
        if ship:get(PhysicsComponents.RigidBody) then
            if now >= (agent.nextScanAt or 0) then
                agent.nextScanAt = now + self.scanS
                self:decide(ship, agent, now)
            end
            if agent.task == Enums.CombatTask.Raid then self:raid(ship, agent, now) end
        end
    end
    self.profiler:stop()
end

---@param agent CombatAgentComponent
function CombatAgentSystem:dropOrder(agent)
    local order = agent.order
    agent.order, agent.orderKind = nil, nil
    Nav.cancelAndRelease(order)
end

---A ship that goes virtual mid-fight (`DormantShipSystem`) gives up its maneuvers, which only the
---scene can fly: it follows its target instead, as a virtual ship does, until it comes back into the
---scene and takes its maneuvers up again (`decide`).
---@param ship Entity
function CombatAgentSystem:fightVirtual(ship)
    local agent = ship:get(Factions.CombatAgent)
    if not agent or agent.orderKind ~= "tactics" then return end
    CombatTacticsSystem:release(ship)
    self:dropOrder(agent)
    local target = agent.target and Registry:getEntityById(agent.target)
    if target then
        agent.order = Nav.order(ship, Nav.Orders.Follow { target = target, offset = Vec3d(0, 0, -self.followGapM),
            priority = Nav.Priority.Combat })
        agent.orderKind = "follow"
    end
end

---Ends the ship's fighting job: its order is dropped and its `CombatAgentComponent` removed.
---@param ship Entity
function CombatAgentSystem:release(ship)
    local agent = ship:get(Factions.CombatAgent)
    if not agent then return end
    self:dropOrder(agent)
    FormationSystem:leave(ship)
    local control = ship:get(ConstructComponents.WeaponControl)
    if control then
        control:setFocusTarget(nil)
        control:setArmedOnly(false)
    end
    CombatTacticsSystem:release(ship)
    ship:remove(Factions.CombatAgent)
end

---How senior a ship's commander is, to lead a wing: the patrols and other jobs they have done.
---@param ship Entity
---@return number
local function seniority(ship)
    local captain = PeopleManager:commanderOf(ship)
    local career = captain and captain:get(People.Career)
    if not career then return 0 end
    return career:getExperience("patrol") * 2 + career:getExperience("trade") + career:getExperience("mining")
end

-- How a size class ranks in a wing: the larger hull leads.
local SIZE_RANK = { small = 1, medium = 2, large = 3, capital = 4 }

---A ship's size class's rank (`SIZE_RANK`).
---@param ship Entity
---@return integer
local function sizeRank(ship)
    local targetable = ship:get(require("Modules.Constructs.Components").Targetable)
    return SIZE_RANK[targetable and targetable:getSizeClass() or "small"] or 1
end

---Puts a patrolling ship in its wing (the station's it guards, or its battle group's, `wingKey`): it
---starts the wing, takes the lead from a leader of a smaller hull, or takes the first slot behind the
---leader of a smaller hull or with a less senior captain than its own (the leader keeps the lead
---among equals). So a capital ship leads, its escorts after it, the fighters last.
---@param ship Entity
---@param agent CombatAgentComponent
function CombatAgentSystem:joinWing(ship, agent)
    self.wings = self.wings or {}
    local key = agent.wingKey or agent.postId
    local wing = self.wings[key]
    if wing and not Registry:hasEntity(wing) then wing = nil end
    if wing and FormationSystem:formationOf(ship) == wing then return end
    if not wing then
        self.wings[key] = FormationSystem:create("Wedge", { ship })
        Log.Debug("[CombatAgent] %s leads the wing guarding %d", tostring(ship), agent.postId)
        return
    end
    local members = wing:get(require("Modules.Formations.Components").Formation):getMembers()
    local size, mine, slot = sizeRank(ship), seniority(ship), #members + 1
    local leader = Registry:alive(members[1])
    if leader and sizeRank(leader) < size then
        slot = 1
    else
        for i = 2, #members do
            local other = Registry:alive(members[i])
            if other then
                local otherSize = sizeRank(other)
                if otherSize < size or (otherSize == size and seniority(other) < mine) then slot = i break end
            end
        end
    end
    FormationSystem:join(wing, ship, slot)
    Log.Debug("[CombatAgent] %s joins the wing guarding %d in slot %d", tostring(ship), agent.postId, slot)
end

---The nearest ship to `from` that `accept` takes, within `range`.
---@param from Position
---@param range number
---@param accept fun(ship: Entity): boolean
---@param includeVirtual boolean|nil Virtual ships too (their targets are disabled)
---@return Entity|nil, number|nil
local function nearest(from, range, accept, includeVirtual)
    local row, d = ContactIndex:nearest(from, range, function(row)
        -- A disabled target (a virtual ship's, out of the scene) is passed by, unless asked for.
        return row.source == "body" and (row.enabled or includeVirtual) and accept(row.entity)
    end)
    return row and row.entity, d
end

---A captain's own lean in choosing among targets, fixed per ship: a share around 1 (from 0.85 to
---1.15), so captains don't all choose alike.
---@param ship Entity
---@return number
local function bias(ship)
    return 0.85 + 0.3 * ((ship.id * 2654435761) % 1000) / 1000
end

---The hostile ship within `range` that is nearest by distance, made longer by the ships already
---engaging it (`crowding`) and by the captain's bias.
---@param ship Entity
---@param from Position
---@param own Entity|nil Its faction
---@param range number
---@return Entity|nil
function CombatAgentSystem:chooseEnemy(ship, from, own, range)
    local lean, crowding, engagers = bias(ship), self.crowding, self.engagers
    -- A doctrine's preferred sizes (a bomber's large ships) seem much nearer.
    local tactics = ship:get(Factions.CombatTactics)
    local doctrine = tactics and require("Shared.Definitions.CombatDoctrineDefs")[tactics:getDoctrine()]
    local prefers = doctrine and doctrine.prefers
    local best, bestScore = nil, math.huge
    -- A virtual ship (`DormantShipSystem`) fights virtual ships too; one in the scene only those in it.
    local virtual = require("Modules.Presence").DormantShips:isDormant(ship)
    ContactIndex:visit(from.x, from.y, from.z, range, function(row, d2)
        local other = row.entity
        if other ~= ship and row.source == "body" and (row.enabled or virtual) then
            local score = math.sqrt(d2) * (1 + crowding * (engagers[other.id] or 0)) * lean
            if prefers and prefers[row.sizeClass] then score = score * 0.25 end
            if (score < bestScore or (score == bestScore and best and other.id < best.id))
                and FactionManager:engages(own, other) then
                best, bestScore = other, score
            end
        end
    end)
    return best
end

local NO_ATTACKERS = {}

---The nearest of the attackers a ship defends itself against, or nil.
---@param ship Entity
---@param from Position
---@return Entity|nil
local function attackerOf(ship, from)
    local attackers = FactionManager:attackersOf(ship.id)
    if not attackers then return nil end
    local best, bestD = nil, math.huge
    for id in pairs(attackers) do
        local other = Registry:alive(id)
        local at = other and positionOf(other)
        local d = at and distance(from, at)
        if d and (d < bestD or (d == bestD and id < best.id)) then best, bestD = other, d end
    end
    return best
end

---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
function CombatAgentSystem:decide(ship, agent, now)
    local pos = positionOf(ship)
    local own = FactionManager:factionOf(ship)
    local target = Registry:alive(agent.target)

    -- Keep a target while it lives and stays within reach; else look for one. An escort reckons
    -- from its ward.
    local Task = Enums.CombatTask
    local ward = agent.task == Task.Escort and Registry:alive(agent.ward)
    local wardPos = ward and positionOf(ward)
    local range = agent.task == Task.Raid and self.huntRange or self.guardRange
    local targetPos = target and positionOf(target)
    -- A target its owner ordered it to attack is kept while it lives, however far it flies.
    local forced = Registry:alive(agent.forcedTarget)
    if forced then
        target = forced
    elseif not targetPos or distance(wardPos or pos, targetPos) > range * 1.5 then
        target = nil
    end
    -- Any other target no longer an enemy (a peace made, a bounty paid) is let go; a raider's prey
    -- stays prey.
    if target and not forced and agent.task ~= Task.Raid and not FactionManager:engages(own, target)
        and not (FactionManager:attackersOf(ship.id) or NO_ATTACKERS)[target.id] then
        target = nil
    end

    -- Nor is prey that has paid the raider's realm for protection.
    if target and agent.task == Task.Raid and PirateRealmSystem:spares(own, target) then target = nil end

    if agent.task == Enums.CombatTask.Raid then
        -- Security close by drives a pirate off, and so does the player in an armed ship.
        local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
        local guard = nearest(pos, self.raidRange * 2, function(other)
            if flown and other.id == flown.id then
                return other:get(ConstructComponents.WeaponControl) ~= nil
                    and FactionManager:isHostile(own, FactionManager:factionOf(other))
            end
            local combat = other:get(Factions.CombatAgent)
            return combat ~= nil and combat:getTask() ~= Enums.CombatTask.Raid
                and FactionManager:isHostile(own, FactionManager:factionOf(other))
        end)
        if guard then
            agent.cooldownUntil, target = now + self.pirateCooldownS, nil
            agent.activity = "fleeing security"
            RaidSystem():drivenOff(ship, guard)
        elseif not target and now >= (agent.cooldownUntil or 0) then
            -- Prey: an unarmed agent of a hostile faction, out of port; one with cargo first.
            local function prey(other, laden)
                local economic = PeopleManager:commandOf(other, Economy.EconomyAgent)
                if not economic or other:get(ConstructComponents.WeaponControl) then return false end
                if FactionManager:inTruce(other.id) then return false end
                if not FactionManager:isHostile(own, FactionManager:factionOf(other)) then return false end
                if PirateRealmSystem:spares(own, other) then return false end
                local phase = DockingSystem:phaseOf(other)
                if phase ~= nil and phase ~= Enums.DockingPhase.Approaching then return false end
                local cargo = other:get(Economy.Inventory)
                return not laden or (cargo ~= nil and InventoryManager:getMass(cargo) > 0)
            end
            -- An owner's Steal contract has its raiders hunt haulers carrying the item first.
            local wanted = require("Modules.Projects.Managers.ProjectMethods").stealWanted(ship)
            if wanted then
                target = nearest(pos, self.huntRange, function(other)
                    local cargo = other:get(Economy.Inventory)
                    return prey(other, true) and cargo ~= nil and InventoryManager:count(cargo, wanted) > 0
                end, true)
            end
            target = target or nearest(pos, self.huntRange, function(other) return prey(other, true) end, true)
                or nearest(pos, self.huntRange, function(other) return prey(other, false) end, true)
            -- Prey that is virtual far from the camera (`DormantShipSystem`) comes back into the scene
            -- to be hunted by a raider in the scene; a virtual raider holds it up as data.
            local virtual = require("Modules.Presence").DormantShips:isDormant(ship)
            if target and not virtual then require("Modules.Presence").DormantShips:wake(target) end
        end
    else
        target = target or attackerOf(ship, pos) or self:chooseEnemy(ship, wardPos or pos, own, self.guardRange)
    end

    -- The others choosing after it this scan see whom it engages.
    local engagers = self.engagers
    if agent.target and (not target or agent.target ~= target.id) then
        engagers[agent.target] = math.max(0, (engagers[agent.target] or 1) - 1)
    end
    if target and agent.target ~= target.id then engagers[target.id] = (engagers[target.id] or 0) + 1 end
    local control = ship:get(ConstructComponents.WeaponControl)
    if control then
        local focus = agent.task == Task.Raid and attackerOf(ship, pos) or target
        control:setFocusTarget(focus and focus.id or nil)
        -- A raid is a hold-up: the prey is unarmed and gives up cargo; only armed ships are shot at.
        control:setArmedOnly(agent.task == Enums.CombatTask.Raid)
    end

    if target and agent.task == Task.Raid then
        local DormantShips = require("Modules.Presence").DormantShips
        local alarm = ScaleConfig:toGameUnits(RaidSystem().alarmM, "starSystem")
        if distance(pos, positionOf(target)) <= alarm and now >= (agent.cooldownUntil or 0)
            and not DormantShips:isDormant(ship) and not DormantShips:isDormant(target) then
            RaidSystem():closing(ship, target, now)
        end
    end

    if target then
        -- Maneuvers are flown near the target; one farther off is followed under the travel drive first.
        local near = distance(pos, positionOf(target)) <= self.tacticsRange
        if not near and agent.orderKind == "tactics" then
            CombatTacticsSystem:release(ship)
            agent.orderKind = nil
        end
        if near and CombatTacticsSystem:adopt(ship) then
            -- A ship with a doctrine flies maneuvers (`CombatTacticsSystem`), which own its order.
            if agent.orderKind ~= "tactics" then
                self:dropOrder(agent)
                agent.orderKind = "tactics"
            end
            if agent.target ~= target.id then agent.target, agent.closeSince = target.id, nil end
        elseif agent.target ~= target.id or agent.orderKind ~= "follow" then
            self:dropOrder(agent)
            agent.target, agent.closeSince = target.id, nil
            -- A Combat order: it takes over from a wing's slot-keeping, which goes on after.
            agent.order = Nav.order(ship, Nav.Orders.Follow { target = target, offset = Vec3d(0, 0, -self.followGapM),
                priority = Nav.Priority.Combat })
            agent.orderKind = "follow"
        end
        local name = target:get(require("Modules.Core.Components.NameComponent"))
        agent.activity = (agent.task == Enums.CombatTask.Raid and "hunting " or "engaging ")
            .. (name and name:getName() or tostring(target))
    else
        agent.target = nil
        if agent.task == Enums.CombatTask.Patrol and agent.postId then self:joinWing(ship, agent) end
        if ward and wardPos then
            -- An escort flies beside its ward, under the travel drive as the ward does.
            if agent.orderKind ~= "escort" then
                self:dropOrder(agent)
                agent.order = Nav.order(ship, Nav.Orders.Follow { target = ward,
                    offset = Vec3d(self.followGapM, 0, -self.followGapM) })
                agent.orderKind = "escort"
            end
            local name = ward:get(require("Modules.Core.Components.NameComponent"))
            agent.activity = "escorting " .. (name and name:getName() or tostring(ward))
            return
        end
        if FormationSystem:isWingman(ship) then
            -- The wing flies it: no route of its own.
            if agent.orderKind ~= "wing" then
                self:dropOrder(agent)
                agent.orderKind = "wing"
            end
        elseif agent.orderKind ~= "patrol" and #agent.patrol >= 2 then
            self:dropOrder(agent)
            agent.order = Nav.order(ship, Nav.Orders.Patrol { points = agent.patrol, loop = true })
            agent.orderKind = "patrol"
        end
        if agent.activity ~= "fleeing security" or now >= (agent.cooldownUntil or 0) then agent.activity = "patrolling" end
    end
end

---Whether a raider lies in wait: it flies its raid's route, and found no prey as it last looked. It stays
---there until some turns up. One that waits out its cooldown is about to look again.
---@param ship Entity
---@return boolean
function CombatAgentSystem:liesInWait(ship)
    local agent = ship:get(Factions.CombatAgent)
    if not agent or agent.task ~= Enums.CombatTask.Raid then return false end
    if agent.target or agent.orderKind ~= "patrol" then return false end
    if agent.cooldownUntil and MarketplaceSystem:now() < agent.cooldownUntil + self.scanS * 2 then return false end
    local pos, post = positionOf(ship), agent.patrol[1]
    return pos ~= nil and post ~= nil and distance(pos, post) <= self.waitRange
end

---A pirate that has stayed close to its victim long enough takes part of its cargo.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
function CombatAgentSystem:raid(ship, agent, now)
    local victim = Registry:alive(agent.target)
    local pos, victimPos = positionOf(ship), victim and positionOf(victim)
    if not victimPos or distance(pos, victimPos) > self.raidRange then
        agent.closeSince = nil
        return
    end
    agent.closeSince = agent.closeSince or now
    if now - agent.closeSince < self.raidS then return end

    local hold, cargo = ship:get(Economy.Inventory), victim:get(Economy.Inventory)
    local taken, loot = 0, {}
    if hold and cargo then
        for itemId in pairs(cargo:getInventory()) do
            local quantity = math.floor(InventoryManager:count(cargo, itemId) * self.raidShare)
            quantity = math.min(quantity, InventoryManager:getRoomFor(hold, itemId))
            if quantity > 0 and InventoryManager:remove(cargo, itemId, quantity) then
                InventoryManager:add(hold, itemId, quantity)
                taken = taken + quantity
                loot[itemId] = (loot[itemId] or 0) + quantity
            end
        end
    end
    agent.raids = agent.raids + taken
    local victimFaction, own = FactionManager:factionOf(victim), FactionManager:factionOf(ship)
    if victimFaction and own then FactionManager:adjust(victimFaction, own, -self.raidPenalty) end
    require("Modules.Factions.Systems.ThreatSystem"):reportRaid(victim, ship)
    if taken > 0 then require("Modules.Factions.Systems.LawSystem"):onRaid(victim, ship) end
    RaidSystem():robbed(ship)
    -- Loot an owner's Steal contract wants goes to its station, for the contract's fee. The rest stays
    -- in the raider's hold: it sells it at its faction's den (`FenceSystem`), whose fence pays from its
    -- own account. A raider with no den has nowhere to sell it, and keeps it; no credits are made for
    -- it (the recipes' income is the economy's only source of them).
    local Projects = require("Modules.Projects.Managers.ProjectMethods")
    for itemId, quantity in pairs(loot) do Projects.payStolen(ship, itemId, quantity) end
    Log.Debug("[CombatAgent] %s raided %s for %d units", tostring(ship), tostring(victim), taken)
    agent.cooldownUntil, agent.target, agent.closeSince = now + self.pirateCooldownS, nil, nil
    self:dropOrder(agent)
    agent.activity = "making off with cargo"
end

return CombatAgentSystem()
