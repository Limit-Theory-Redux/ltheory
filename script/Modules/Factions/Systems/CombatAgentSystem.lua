local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RaiderConfig = require("Config.Economy.RaiderConfig")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Construction = require("Modules.Construction.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PirateRealmSystem = require("Modules.Factions.Systems.PirateRealmSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local CombatTacticsSystem = require("Modules.Factions.Systems.CombatTacticsSystem")
local People = require("Modules.People.Components")
local ShipTierDefs = require("Shared.Definitions.ShipTierDefs")
local CombatPower = require("Shared.Combat.CombatPower")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local CargoList = require("Shared.Helpers.CargoList")
local EntityName = require("Shared.Helpers.EntityName")

local HoldUp = require("Modules.Factions.Managers.HoldUp")
local Stagger = require("Shared.Helpers.Stagger")

local function RaidSystem() return require("Modules.Factions.Systems.RaidSystem") end
local function BattleSystem() return require("Modules.Factions.Systems.BattleSystem") end
local function DormantShips() return require("Modules.Presence").DormantShips end
local function ConstructionSites() return require("Modules.Construction.Managers.ConstructionSites") end

-- Design: doc/script/factions.md

---Flies the ships on fighting jobs (`CombatAgentComponent`). On a patrol, a ship circles its points
---(round the station it guards) and, when a ship of a hostile faction comes within `guardRange`,
---follows it close (a ship with a doctrine flies maneuvers at it instead: `CombatTacticsSystem`); its
---weapons do the rest, the target first (`WeaponControl` focus). Among the
---hostiles in reach a captain takes the one nearest by a measure that grows with the others already
---engaging it (`crowding`) and leans by the captain's own bias, so a group spreads over the enemy
---instead of all of them picking the same nearest ship. One nearly finished, one that shoots at the ship or its ward,
---and one its guns can really hurt count as nearer (`weightOf`). It looks again every `lookAgainS` in a fight, and
---goes for another only when that one is clearly better (`switchAt`). On a raid, a ship circles the place it lies in
---wait at (`RaiderSystem`), and goes for the nearest trader or miner of a faction it is hostile to that comes within
---`huntRange` (not one docked) and that the raiders near can hold up (`HoldUp`), and keeps beside it; staying within
---`raidRange` for `raidS` forces part of the victim's cargo out into its hold (carried home to sell), raises the
---threat at the victim's stations, turns the victim's faction against the raider, and ends the raid. A building depot
---with too few guards (`findDepot`) is prey too. Prey defends itself once the raider is near (`RaidSystem`). A
---hostile patrol or the player in an armed ship that comes close drives a raider off its prey; one that shoots at it
---has a fight. The raid is over when it is outnumbered or badly damaged: it flees home (`raidTarget`). An escort
---follows its ward and engages hostile ships within `guardRange` of it. A ship that defends itself against an
---attacker (`FactionManager:attackersOf`) engages it as an enemy. The decisions are made every `scanS`, each ship at
---its own time (`Stagger`), and a fleet that begins at once makes its first over a few steps (`FIRST_SHARE`); the
---flights are navigation orders (Patrol, Follow). The ships that patrol one station fly it as a wing
---(`FormationSystem`): the most experienced captain leads and flies the route, the others hold their slots, and an
---engagement (a Combat order) takes a wingman out of its slot until it ends. Runs at PreSim.
---@class CombatAgentSystem
local CombatAgentSystem = Class("CombatAgentSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function CombatAgentSystem:registerVars()
    self.profiler = QuickProfiler("CombatAgentSystem", false, false)
    self.scanS = 2
    self.guardRange = ScaleConfig:toGameUnits(40e3, "starSystem")
    -- A raider goes for prey this near it: one that comes out of its travel drive is caught before it docks.
    self.huntRange = ScaleConfig:toGameUnits(RaiderConfig.reachM, "starSystem")
    self.guardsRange = ScaleConfig:toGameUnits(RaiderConfig.guardsM, "starSystem")
    self.raidRange = ScaleConfig:toGameUnits(3e3, "starSystem")
    self.raidS = 10
    -- The share of each cargo a raid takes, and how far a raid turns the victim's faction.
    self.raidShare = 0.3
    self.raidPenalty = 0.2
    -- After a raid, or when security drives it off, a pirate leaves victims alone this long.
    self.pirateCooldownS = 60
    -- A raider this near the place it lies in wait at is there; one farther off is on its way to it.
    self.waitRange = ScaleConfig:toGameUnits(RaiderConfig.arrivedM, "starSystem")
    -- Followers keep this far behind their target, in metres.
    self.followGapM = 1500
    -- A ship with a doctrine flies its maneuvers within this of its target at most, and follows it from farther. It
    -- starts them nearer (`flownNear`).
    self.tacticsRange = ScaleConfig:toGameUnits(50e3, "starSystem")
    -- How much farther a target seems for each other ship engaging it: 0.6 makes one with two
    -- attackers already about as good as a free one twice as far.
    self.crowding = 0.6
    -- How often a ship in a fight looks whether another enemy is a better target, and how much nearer that one has to
    -- seem: this share of what its target does.
    self.lookAgainS = 6
    self.switchAt = 0.6
    ---@type table<integer, integer> Target entity id -> the agents engaging it
    self.engagers = {}
end

function CombatAgentSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end

---A raider remembers who shot at it last: a ship, or the one a drone came from.
---@param victim Entity
---@param source Entity|nil
function CombatAgentSystem:onHit(victim, source)
    local ship = DamageEvents:rootOf(victim)
    local agent = ship and ship:get(Factions.CombatAgent)
    if not agent or agent.task ~= Enums.CombatTask.Raid or not source or not Registry:hasEntity(source) then return end
    local foe = require("Modules.Factions.Systems.SelfDefenceSystem").launcherOf(source)
    if not foe or foe.id == ship.id then return end
    local own, theirs = FactionManager:factionOf(ship), FactionManager:factionOf(foe)
    if own and theirs and own.id == theirs.id then return end
    -- It doesn't wait for its next look to answer a new one.
    if agent.foe ~= foe.id and not agent.fights then agent.nextScanAt = nil end
    agent.foe, agent.foeAt = foe.id, MarketplaceSystem:now()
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
    return (math.sqrt(dx * dx + dy * dy + dz * dz))
end

-- The ships `update` goes through, and their agents: taken first, as deciding changes who has one.
local seenShips, seenAgents = {}, {}
-- The ships that make their first decision in one step: this share of all, at least so many.
local FIRST_SHARE, FIRST_MIN = 16, 8

function CombatAgentSystem:update()
    self.profiler:start()
    local now = MarketplaceSystem:now()
    local ships, agents, n = seenShips, seenAgents, 0
    local engagers = {}
    for ship, agent in Registry:view(Factions.CombatAgent) do
        n = n + 1
        ships[n], agents[n] = ship, agent
        if agent.target then engagers[agent.target] = (engagers[agent.target] or 0) + 1 end
    end
    self.engagers = engagers
    local first = math.max(FIRST_MIN, math.ceil(n / FIRST_SHARE))
    for i = 1, n do
        local ship, agent = ships[i], agents[i]
        ships[i], agents[i] = nil, nil
        if ship:get(PhysicsComponents.RigidBody) then
            local due = agent.nextScanAt
            if due and now >= due or not due and first > 0 then
                if not due then first = first - 1 end
                agent.nextScanAt = Stagger.next(due, now, self.scanS, ship.id)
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
        control:setHeldUp(nil)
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

---How a ship ranks in a wing by its size, where the larger hull leads: its tier (`ShipTierDefs`), as size classes
---are too wide (a destroyer and a battleship are both large).
---@param ship Entity
---@return integer
local function sizeRank(ship)
    local rb = ship:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    return body and ShipTierDefs.ofLength(2 * ScaleConfig:toRealMeters(body:getBoundingRadius(), "starSystem")) or 1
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

---What a ship's weapons are told to spare: neither chosen nor fought back.
---@param ship Entity
---@return integer|nil entityId
local function sparedBy(ship)
    local control = ship:get(ConstructComponents.WeaponControl)
    return control and control:getSpared()
end

-- What makes a target seem nearer or farther than it is (`chooseEnemy`).
-- One of a doctrine's preferred sizes (a bomber's large ships).
local PREFERRED = 0.25
-- One with next to nothing left of its hull and shield; a whole one is as near as it is.
local FINISHED = 0.55
-- One that shot at the ship or at its ward lately.
local THREAT = 0.5
-- One that the ship's guns can do nothing to seems 1 / `HARMLESS` as far as one they do all their damage to.
local HARMLESS = 0.35
-- The nearest any of them can seem, for its distance.
local LEAST_WEIGHT = FINISHED * THREAT

-- Seconds after which a ship's guns are added up again: some may be shot away, or others fitted.
local GUNS_AGAIN_S = 30

---What a ship's guns do a second, added up now and then and kept with its fighting job.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
local function sumGuns(ship, agent, now)
    if agent.gunsAt and now >= agent.gunsAt and now - agent.gunsAt < GUNS_AGAIN_S then return end
    agent.gunRate, agent.gunLight, agent.lightGun = BattleSystem().weaponRate(ship)
    agent.gunsAt = now
end

---The share of its damage a ship lands on a target, against what it lands on a small one: light guns do nothing to
---one they can't bring down in reasonable time, and a large narrow hull is missed by part of the shots. 1 for a ship
---without guns, which have no say then.
---@param agent CombatAgentComponent
---@param row ContactRow
---@param hull number The target's hull and armor now
---@param shield number
---@return number 0 to 1
local function hurtShare(agent, row, hull, shield)
    local rate = agent.gunRate or 0
    if rate <= 0 then return 1 end
    local cfg, size = Config.game.battles, row.sizeClass
    local landed, gun = rate - agent.gunLight, agent.lightGun
    if gun and CombatPower.canKill(gun, size, hull, shield) then
        landed = landed + agent.gunLight * (CombatPower.LARGE[size] and gun.toLarge or 1)
    end
    local hit = CombatPower.hitOn(size, ScaleConfig:toRealMeters(row.radius, "starSystem"), cfg.hitBySize,
        cfg.hitNarrow)
    return math.min(1, landed / rate * hit / cfg.hitBySize.small)
end

---How much nearer or farther than it is a target seems to a ship for the state it is in, for whom it shoots at, and
---for what the ship's guns do to it. All of it a pilot sees: hull and shield of a contact, and who hits them.
---@param ship Entity
---@param agent CombatAgentComponent|nil
---@param row ContactRow The target
---@param now number
---@return number At least `LEAST_WEIGHT`
local function weightOf(ship, agent, row, now)
    local health, defense = row.health, row.entity:get(ConstructComponents.Defense)
    local hull, most = health and health:getCurrentHealth() or 0, health and health:getMaxHealth() or 0
    local shield = 0
    if defense then
        shield = defense:getCurrentShield()
        hull, most = hull + defense:getArmor(), most + defense:getMaxArmor() + defense:getMaxShield()
    end
    local left = most > 0 and math.max(0, math.min(1, (hull + shield) / most)) or 1
    local weight = FINISHED + (1 - FINISHED) * left
    local battles, ward = BattleSystem(), agent and agent.ward
    if battles:hasHit(row.id, ship.id) or ward and battles:hasHit(row.id, ward) then weight = weight * THREAT end
    if agent then
        sumGuns(ship, agent, now)
        weight = weight / (HARMLESS + (1 - HARMLESS) * hurtShare(agent, row, hull, shield))
    end
    return weight
end

---The hostile ship within `range` that is nearest by distance, made longer by the ships already
---engaging it (`crowding`) and by the captain's bias, and longer or shorter by its size, its state, whom it shoots at
---and what the ship's guns do to it (`weightOf`).
---@param ship Entity
---@param from Position
---@param own Entity|nil Its faction
---@param range number
---@param armedOnly boolean|nil Whether unarmed ones are left alone
---@param now number
---@param current Entity|nil The one it is after now
---@return Entity|nil best
---@return number score How far that one seems
---@return number currentScore And the one it is after, not counting the ship itself among those engaging it; no end
---of it when it isn't there to be shot at
function CombatAgentSystem:chooseEnemy(ship, from, own, range, armedOnly, now, current)
    local lean, crowding, engagers = bias(ship), self.crowding, self.engagers
    local tactics = ship:get(Factions.CombatTactics)
    local doctrine = tactics and require("Shared.Definitions.CombatDoctrineDefs")[tactics:getDoctrine()]
    local prefers = doctrine and doctrine.prefers
    local agent = ship:get(Factions.CombatAgent)
    local best, bestScore, currentScore = nil, math.huge, math.huge
    local currentId = current and current.id
    -- A virtual ship (`DormantShipSystem`) fights virtual ships too; one in the scene only those in it.
    local virtual = require("Modules.Presence").DormantShips:isDormant(ship)
    local spared = sparedBy(ship)
    local rows, d2s, count = ContactIndex:near(from, range)
    for i = 1, count do
        local row = rows[i]
        local other = row.entity
        if other ~= ship and other.id ~= spared and row.source == "body" and (row.enabled or virtual)
            and not row.destroyed then
            local isCurrent = other.id == currentId
            local others = math.max(0, (engagers[other.id] or 0) - (isCurrent and 1 or 0))
            local score = math.sqrt(d2s[i]) * (1 + crowding * others) * lean
            if prefers and prefers[row.sizeClass] then score = score * PREFERRED end
            -- (Most are too far for anything else about them to matter.)
            if (score * LEAST_WEIGHT <= bestScore or isCurrent)
                and FactionManager:engages(own, other, ship)
                and (not armedOnly or other:get(ConstructComponents.WeaponControl)) then
                score = score * weightOf(ship, agent, row, now)
                if isCurrent then currentScore = score end
                if score < bestScore or (score == bestScore and best and other.id < best.id) then
                    best, bestScore = other, score
                end
            end
        end
    end
    return best, bestScore, currentScore
end

local NO_ATTACKERS = {}

---The nearest of the attackers a ship defends itself against, or nil.
---@param ship Entity
---@param from Position
---@return Entity|nil
local function attackerOf(ship, from)
    local attackers = FactionManager:attackersOf(ship.id)
    if not attackers then return nil end
    local best, bestD, spared = nil, math.huge, sparedBy(ship)
    for id in pairs(attackers) do
        local other = id ~= spared and Registry:alive(id)
        local at = other and positionOf(other)
        local d = at and distance(from, at)
        if d and (d < bestD or (d == bestD and id < best.id)) then best, bestD = other, d end
    end
    return best
end

---Who shot at a raider lately: it is still about, within a fight's reach, and under no truce.
---@param agent CombatAgentComponent
---@param pos Position
---@param now number
---@return Entity|nil
function CombatAgentSystem:foeOf(agent, pos, now)
    local foe = agent.foe and Registry:alive(agent.foe)
    local at = foe and positionOf(foe)
    if not at or now - agent.foeAt > RaiderConfig.underFireS or now < agent.foeAt or FactionManager:inTruce(foe.id)
        or distance(pos, at) > self.tacticsRange then
        agent.foe, agent.foeAt = nil, nil
        return nil
    end
    return foe
end

---The strength round a place, a raider's own by default within twice the `raidRange`: the armed ships against its
---faction there (guards, and the player in an armed ship), the nearest of them, and the fighting ships of its own,
---itself included.
---@param ship Entity
---@param pos Position
---@param own Entity|nil
---@param range number|nil
---@return integer foes, Entity|nil guard, integer mates
function CombatAgentSystem:strengthNear(ship, pos, own, range)
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    -- A virtual raider meets virtual ships; one in the scene only those in it.
    local virtual = require("Modules.Presence").DormantShips:isDormant(ship)
    local foes, mates, guard, nearestD2 = 0, 0, nil, math.huge
    ContactIndex:visit(pos.x, pos.y, pos.z, range or self.raidRange * 2, function(row, d2)
        local other = row.entity
        if row.source ~= "body" or row.destroyed or not (row.enabled or virtual) then return end
        local combat = other:get(Factions.CombatAgent)
        local isPlayer = flown ~= nil and other.id == flown.id
        if not combat and not (isPlayer and other:get(ConstructComponents.WeaponControl)) then return end
        local faction = FactionManager:factionOf(other)
        if own and faction and faction.id == own.id then
            mates = mates + 1
        elseif (isPlayer or combat.task ~= Enums.CombatTask.Raid)
            and FactionManager:isHostile(own, faction or FactionManager:sideOf(other))
            and not FactionManager:atPeace(own or ship, other) then
            foes = foes + 1
            if d2 < nearestD2 or (d2 == nearestD2 and other.id < guard.id) then guard, nearestD2 = other, d2 end
        end
    end)
    return foes, guard, math.max(mates, 1)
end

---Whether a raider's raid is a job of its captain's, which can end and send it home. One told to raid where it
---is (a test's) goes back to its route instead.
---@param ship Entity
---@return boolean
local function hasRaidJob(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local job = agent and agent.job
    return job ~= nil and job.kind == "raid"
end

---A raider gives its raid up and flees home.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
function CombatAgentSystem:flee(ship, agent, now)
    agent.fights = nil
    agent.cooldownUntil = now + self.pirateCooldownS
    agent.activity = "fleeing security"
    if hasRaidJob(ship) then agent.over = "fled" end
end

---What a raider goes for:
---- **whoever shoots at it** (`fights`), unless it is badly damaged (`CombatTacticsSystem:isSpent`) or outnumbered,
---  by two or more and by more than its own side has there: then it flees;
---- nobody, with a guard close by: it leaves its prey alone for `pirateCooldownS`;
---- else its **prey**: the one it is after, or the nearest within `huntRange`: a ship with cargo, else a building
---  depot (`findDepot`), else an empty ship.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
---@param pos Position
---@param own Entity|nil Its faction
---@param target Entity|nil What it is after
---@return Entity|nil
function CombatAgentSystem:raidTarget(ship, agent, now, pos, own, target)
    if agent.over then return nil end
    local foe = self:foeOf(agent, pos, now)
    local foes, guard, mates = self:strengthNear(ship, pos, own)
    local outnumbered = foes > 1 and foes > mates
    if foe or outnumbered then RaidSystem():drivenOff(ship, foe or guard) end
    if outnumbered or (foe and CombatTacticsSystem:isSpent(ship)) then
        self:flee(ship, agent, now)
        return nil
    end
    if foe then
        -- A station is no match for one ship.
        if foe:get(Economy.Marketplace) then
            self:flee(ship, agent, now)
            return nil
        end
        agent.fights = true
        return foe
    end
    if agent.fights then agent.fights, target = nil, nil end
    if guard then
        agent.cooldownUntil = now + self.pirateCooldownS
        agent.activity = "fleeing security"
        RaidSystem():drivenOff(ship, guard)
        return nil
    end
    -- Another raider was at the depot first.
    if target and target:get(Construction.Depot) and not ConstructionSites().canRob(target, self.raidShare) then
        target = nil
    end
    if target or now < (agent.cooldownUntil or 0) then return target end
    return self:findPrey(ship, pos, own)
end

---The building depot a raider robs: the nearest within `huntRange` of a faction it is hostile to that has goods to
---take, with fewer than `depotGuards` guards near.
---@param ship Entity
---@param pos Position
---@param own Entity|nil
---@return Entity|nil
function CombatAgentSystem:findDepot(ship, pos, own)
    local best, least = nil, self.huntRange
    for depot in Registry:view(Construction.Depot) do
        local at = positionOf(depot)
        local d = at and distance(pos, at) or math.huge
        if (d < least or (d == least and best and depot.id < best.id))
            and FactionManager:isHostile(own, FactionManager:factionOf(depot))
            and not PirateRealmSystem:spares(own, depot) and ConstructionSites().canRob(depot, self.raidShare)
            and self:strengthNear(ship, at, own, self.guardsRange) < RaiderConfig.depotGuards then
            best, least = depot, d
        end
    end
    return best
end

---The prey a raider goes for: an unarmed agent of a hostile faction, out of port, within `huntRange`, with cargo; else
---a building depot; else such a ship without cargo.
---
---A ship has to be one that the raiders near can hold up (`HoldUp`). The one another of them is after already
---comes first.
---@param ship Entity
---@param pos Position
---@param own Entity|nil
---@return Entity|nil
function CombatAgentSystem:findPrey(ship, pos, own)
    local company = HoldUp:company(ship, MarketplaceSystem:now())
    local function prey(other, laden)
        local economic = PeopleManager:commandOf(other, Economy.EconomyAgent)
        if not economic or other:get(ConstructComponents.WeaponControl) then return false end
        if FactionManager:inTruce(other.id) then return false end
        if not FactionManager:isHostile(own, FactionManager:sideOf(other)) then return false end
        if PirateRealmSystem:spares(own, other) then return false end
        local phase = DockingSystem:phaseOf(other)
        if phase ~= nil and phase ~= Enums.DockingPhase.Approaching then return false end
        local cargo = other:get(Economy.Inventory)
        if laden and (cargo == nil or InventoryManager:getMass(cargo) <= 0) then return false end
        return HoldUp:canHold(company, other)
    end
    local target = HoldUp:preyOf(company)
    -- An owner's Steal contract has its raiders hunt haulers carrying the item first.
    local wanted = require("Modules.Projects.Managers.ProjectMethods").stealWanted(ship)
    if wanted and not target then
        target = nearest(pos, self.huntRange, function(other)
            local cargo = other:get(Economy.Inventory)
            return prey(other, true) and cargo ~= nil and InventoryManager:count(cargo, wanted) > 0
        end, true)
    end
    target = target or nearest(pos, self.huntRange, function(other) return prey(other, true) end, true)
        or self:findDepot(ship, pos, own)
        or nearest(pos, self.huntRange, function(other) return prey(other, false) end, true)
    -- Prey that is virtual far from the camera (`DormantShipSystem`) comes back into the scene to be hunted by a
    -- raider in the scene; a virtual raider holds it up as data.
    local DormantShips = require("Modules.Presence").DormantShips
    if target and not DormantShips:isDormant(ship) then DormantShips:wake(target) end
    return target
end

---The target a ship in a fight goes on with: its own, or every `lookAgainS` another that is clearly better, so that it
---doesn't jump between two much alike; and at once when its own is destroyed. A wingman's is its lead's, one that
---broke off has other worries, and an attacker a ship defends itself against is no choice of its own.
---@param ship Entity
---@param agent CombatAgentComponent
---@param target Entity
---@param from Position What it reckons from: itself, or its ward
---@param own Entity|nil Its faction
---@param now number
---@return Entity
function CombatAgentSystem:reconsider(ship, agent, target, from, own, now)
    local row = ContactIndex:get(target.id)
    local isLost = row ~= nil and row.destroyed
    if not isLost and agent.lookAgainAt and now < agent.lookAgainAt
        and agent.lookAgainAt - now <= self.lookAgainS then
        return target
    end
    agent.lookAgainAt = now + self.lookAgainS
    local tactics = ship:get(Factions.CombatTactics)
    if tactics and (tactics.leadId or tactics.brokeOff) then return target end
    if not isLost and (FactionManager:attackersOf(ship.id) or NO_ATTACKERS)[target.id] then return target end
    local best, score, current = self:chooseEnemy(ship, from, own, self.guardRange, agent.armedOnly, now, target)
    return best and score < current * self.switchAt and best or target
end

---Whether a ship is near enough to its target to fly its maneuvers. It comes under its travel drive to where they
---start, by how fast it is (`FightFit`), and keeps them up to `tacticsRange` from then on: one that breaks off or
---gives chase is not to turn round, or leap after the other, for getting a little farther away.
---@param ship Entity
---@param agent CombatAgentComponent
---@param target Entity
---@param away number Its distance, in game units
---@return boolean
function CombatAgentSystem:flownNear(ship, agent, target, away)
    if away > self.tacticsRange then return false end
    local tactics = ship:get(Factions.CombatTactics)
    if tactics and agent.orderKind == "tactics" and (agent.target == target.id or tactics.brokeOff) then return true end
    local approachM = CombatTacticsSystem:approachOf(ship)
    return not approachM or away <= ScaleConfig:toGameUnits(approachM, "starSystem")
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
    if target and not forced and agent.task ~= Task.Raid and not FactionManager:engages(own, target, ship)
        and not (FactionManager:attackersOf(ship.id) or NO_ATTACKERS)[target.id] then
        target = nil
    end

    -- Nor is prey that has paid the raider's realm for protection.
    if target and agent.task == Task.Raid and PirateRealmSystem:spares(own, target) then target = nil end

    if agent.task == Task.Raid then
        target = self:raidTarget(ship, agent, now, pos, own, target)
    else
        local isNew = not target
        target = target or attackerOf(ship, pos)
        if not target then
            target = self:chooseEnemy(ship, wardPos or pos, own, self.guardRange, agent.armedOnly, now)
        elseif not isNew and not forced then
            target = self:reconsider(ship, agent, target, wardPos or pos, own, now)
        end
        if isNew then agent.lookAgainAt = now + self.lookAgainS end
    end

    -- Prey that made it into a port is lost.
    local holdsUp = HoldUp.isPrey(agent, target)
    local phase = holdsUp and DockingSystem:phaseOf(target)
    if phase and phase ~= Enums.DockingPhase.Approaching and phase ~= Enums.DockingPhase.Failed then
        self:loseTo(target, now)
        target, holdsUp = nil, false
    end
    if not holdsUp then HoldUp.aim(ship, nil) end

    -- The others choosing after it this scan see whom it engages.
    local engagers = self.engagers
    if agent.target and (not target or agent.target ~= target.id) then
        engagers[agent.target] = math.max(0, (engagers[agent.target] or 1) - 1)
    end
    if target and agent.target ~= target.id then engagers[target.id] = (engagers[target.id] or 0) + 1 end
    local control = ship:get(ConstructComponents.WeaponControl)
    if control then
        local focus = agent.task == Task.Raid and not agent.fights and attackerOf(ship, pos) or target
        control:setFocusTarget(focus and focus.id or nil)
        -- A raid is a hold-up: only armed ships are shot at, and the prey as far as that stops it (`HoldUp`).
        control:setArmedOnly(agent.armedOnly == true)
    end

    if target and agent.task == Task.Raid and not agent.fights then
        local DormantShips = require("Modules.Presence").DormantShips
        local alarm = ScaleConfig:toGameUnits(RaidSystem().alarmM, "starSystem")
        if distance(pos, positionOf(target)) <= alarm and now >= (agent.cooldownUntil or 0)
            and not DormantShips:isDormant(ship) and not DormantShips:isDormant(target) then
            RaidSystem():closing(ship, target, now)
        end
    end

    if target then
        -- Maneuvers are flown near the target; one farther off is followed under the travel drive first.
        -- Prey is not fought: raiders keep beside it.
        local near = not holdsUp and self:flownNear(ship, agent, target, distance(pos, positionOf(target)))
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
            agent.order = Nav.order(ship, Nav.Orders.Follow { target = target,
                offset = holdsUp and HoldUp.placeBeside(ship, target) or Vec3d(0, 0, -self.followGapM),
                priority = Nav.Priority.Combat })
            agent.orderKind = "follow"
        end
        agent.activity = (agent.task == Task.Raid and not agent.fights and "hunting " or "engaging ")
            .. EntityName.within(target, tostring(target))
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
            agent.activity = "escorting " .. EntityName.within(ward, tostring(ward))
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

---Whether a ship is at the place its patrol circles.
---@param ship Entity
---@param agent CombatAgentComponent
---@return boolean
function CombatAgentSystem:atPlace(ship, agent)
    local pos, post = positionOf(ship), agent.patrol[1]
    return pos ~= nil and post ~= nil and distance(pos, post) <= self.waitRange
end

---Whether a raider lies in wait: it is at its place, with no prey in reach as it last looked. It stays until
---some turns up or its time there is over.
---@param ship Entity
---@return boolean
function CombatAgentSystem:liesInWait(ship)
    local agent = ship:get(Factions.CombatAgent)
    if not agent or agent.task ~= Enums.CombatTask.Raid then return false end
    if agent.target or agent.over or agent.orderKind ~= "patrol" then return false end
    -- One that waits out its cooldown is about to look again.
    if agent.cooldownUntil and MarketplaceSystem:now() < agent.cooldownUntil + self.scanS * 2 then return false end
    return self:atPlace(ship, agent)
end

---Seconds a raider that lies in wait stays yet; 0 for any other ship.
---@param ship Entity
---@return number
function CombatAgentSystem:waitLeftS(ship)
    if not self:liesInWait(ship) then return 0 end
    -- One whose time hasn't started counting has all of it.
    local leaveAt = ship:get(Factions.CombatAgent).leaveAt
    return leaveAt and math.max(0, leaveAt - MarketplaceSystem:now()) or math.huge
end

---The prey got away: those after it let it go, and look for another after `pirateCooldownS`.
---@param prey Entity
---@param now number
function CombatAgentSystem:loseTo(prey, now)
    for ship, agent in Registry:view(Factions.CombatAgent) do
        if agent.target == prey.id and HoldUp.isPrey(agent, prey) then
            agent.target, agent.closeSince = nil, nil
            agent.cooldownUntil = now + self.pirateCooldownS
            self:dropOrder(agent)
            HoldUp.aim(ship, nil)
            RaidSystem():escaped(ship)
        end
    end
end

---A pirate that has stayed close to its victim long enough takes part of its cargo, or of what lies at a depot. A
---ship has to be held up for that long (`HoldUp`), and not be about to leave.
---@param ship Entity
---@param agent CombatAgentComponent
---@param now number
function CombatAgentSystem:raid(ship, agent, now)
    if agent.fights then return end
    local victim = Registry:alive(agent.target)
    local pos, victimPos = positionOf(ship), victim and positionOf(victim)
    local holdsUp = HoldUp.isPrey(agent, victim)
    if holdsUp and victimPos then
        local state = HoldUp:step(ship, victim, self.raidRange, now)
        if state == "escaped" then return self:loseTo(victim, now) end
        if state == "waits" then
            agent.closeSince = nil
            return
        end
    end
    if not victimPos or distance(pos, victimPos) > self.raidRange then
        agent.closeSince = nil
        return
    end
    agent.closeSince = agent.closeSince or now
    if now - agent.closeSince < self.raidS then return end
    if holdsUp and not HoldUp:isHeld(victim, self.raidRange, now) then
        -- Far from the camera nothing else tells that it left.
        if DormantShips():isDormant(victim) then self:loseTo(victim, now) end
        return
    end

    local hold, cargo = ship:get(Economy.Inventory), victim:get(Economy.Inventory)
    local taken, loot = 0, {}
    if victim:get(Construction.Depot) then
        taken, loot = ConstructionSites().rob(victim, ship, self.raidShare)
    elseif hold and cargo then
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
    RaidSystem():robbed(ship, { cargo = CargoList.of(loot) })
    -- Loot an owner's Steal contract wants goes to its station, for the contract's fee. The rest stays
    -- in the raider's hold: it goes home with it and sells it there, or at a den, whose fence pays from its
    -- own account. A raider with no home has nowhere to sell it, and keeps it; no credits are made for
    -- it (the recipes' income is the economy's only source of them).
    local Projects = require("Modules.Projects.Managers.ProjectMethods")
    for itemId, quantity in pairs(loot) do Projects.payStolen(ship, itemId, quantity) end
    Log.Debug("[CombatAgent] %s raided %s for %d units", tostring(ship), tostring(victim), taken)
    agent.cooldownUntil, agent.target, agent.closeSince = now + self.pirateCooldownS, nil, nil
    HoldUp.aim(ship, nil)
    if holdsUp then HoldUp:pay(victim) end
    self:dropOrder(agent)
    agent.activity = "making off with cargo"
    if taken > 0 and hasRaidJob(ship) then agent.over = "robbed" end
end

return CombatAgentSystem()
