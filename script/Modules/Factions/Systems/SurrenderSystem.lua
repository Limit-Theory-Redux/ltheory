local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local CargoList = require("Shared.Helpers.CargoList")
local EntityName = require("Shared.Helpers.EntityName")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local CoreComponents = require("Modules.Core.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local SelfDefenceSystem = require("Modules.Factions.Systems.SelfDefenceSystem")
local Nav = require("Modules.Navigation")
local PeopleManager = require("Modules.People.Managers.PeopleManager")

-- Design: doc/script/surrender.md

local function AgentCommands() return require("Modules.Economy.Managers.AgentCommands") end
local function LawSystem() return require("Modules.Factions.Systems.LawSystem") end
local function PlayerManager() return require("Modules.Player.Managers.PlayerManager") end
local function PirateRealm() return require("Modules.Factions.Systems.PirateRealmSystem") end
local function PlayerFaction() return require("Modules.Player.Managers.PlayerFaction") end
local function Canisters() return require("Modules.Salvage.Systems.CanisterSystem") end

---Giving up instead of dying. Three actions, the same for the player and every captain:
---
--- - **demand** (`demand`): a victor asks a beaten ship for its cargo, its owner's credits, or the ship
---   (`termsFor`: how beaten it is decides which);
--- - **give up** (`giveUp`): the ship stops and hands it over. Another captain does when it is afraid enough
---   (`fearOf`, `Rulesets.Combat.Surrender`), badly beaten also unasked; the player with a key;
--- - **take over** (`capture`): the victor comes within `boardM` of a ship given up, which is then its owner's,
---   crew and all.
---
---From giving up until it is over the ship is under truce (`FactionManager:setTruce`): it holds its fire, and
---no one's weapons or captains pick it. The victor that keeps firing on it breaks the truce: that is an assault
---between enemies too, and that ship gives up to its owner no more for `faithlessS`. So does the ship by firing.
---
---Only captains who choose their work give up (`EconomyAgentComponent`); hunters and the ships of a war fleet
---(`AdmiralSystem`) fight on. The ship the player flies is never asked for.
---
---A hit costs a few table lookups, and a beaten ship is looked at once in `lookS`. The surrenders under way
---are walked every `tickS`.
---@class SurrenderSystem
---@overload fun(self: SurrenderSystem): SurrenderSystem class internal
---@overload fun(): SurrenderSystem class external
local SurrenderSystem = Class("SurrenderSystem", function(self)
    self:registerVars()
    self:clear()
    self:registerEvents()
end)

---@alias SurrenderTerms "cargo"|"credits"|"ship"

---@alias SurrenderStage "asked"|"stopping"|"waiting"|"free"
---"asked" the victor waits for its answer, "stopping" it gave up cargo or credits and comes to a stop to hand
---them over, "waiting" it gave up the ship and waits to be taken over, "free" it is paid for and may leave

---@class Surrender
---@field ship integer Who gives up
---@field victor integer To which ship
---@field owner integer And to whom: the victor's owner
---@field what SurrenderTerms
---@field price integer|nil The credits, for "credits"
---@field stage SurrenderStage
---@field since number When the stage began, economy seconds
---@field untilTime number When it ends
---@field crime boolean|nil Whether taking it is a crime
---@field hits integer The victor's side's hits on it under truce
---@field canister Entity|nil The cargo it dropped

function SurrenderSystem:registerVars()
    self.tickS = 1
    self.lookS = 1
    -- A demand: from how near, for how long it stands, and how long until the same ship is asked again.
    self.demandM = 15e3
    self.answerS = 3
    self.playerAnswerS = 15
    self.againS = 20
    self.spareS = 300
    -- The player may demand from a ship their side hit this lately.
    self.hitS = 60
    self.stopS = 8
    self.leaveS = 120
    self.waitS = 180
    self.boardM = 500
    -- Fire already under way when the ship gave up, and stray hits, break no truce.
    self.settleS = 5
    -- How long the player, asked for something or under truce, has to let go of the trigger.
    self.triggerS = 2
    self.strayHits = 3
    self.faithlessS = 1800
    -- How far a robbery or a capture turns the victim's faction, as a raid does.
    self.penalty = 0.2
end

function SurrenderSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end

---Forgets every surrender, for a new world.
function SurrenderSystem:clear()
    ---@type Surrender[]
    self.list = {}
    ---@type table<integer, Surrender> Ship id -> its surrender
    self.byShip = {}
    ---@type table<integer, number> Ship id -> from when it may be asked again
    self.askAt = {}
    ---@type table<integer, number> Ship id -> from when a hit on it is looked at again
    self.lookAt = {}
    ---@type table<integer, number> Ship id -> when the player's side hit it last
    self.playerHitAt = {}
    ---@type table<integer, { owner: integer, at: number }> Ship id -> who broke its truce, and until when it gives
    ---up to them no more
    self.faithless = {}
    -- The victors' orders to fly to what was given up, by ship id.
    ---@type table<integer, Entity>
    self.approaches = {}
    self.untilTick, self.untilPrune = 0, 60
    self.loaded = nil
    FactionManager:clearTruces()
    ---@type table<integer, { victor: integer, at: number }> Ship id -> whom it gave up to in a fight that was no
    ---crime, and when
    self.yielded = {}
end

-- Enums.FactionType's names, by value.
local KIND_NAME = {}
for name, value in pairs(Enums.FactionType) do
    if type(value) == "number" then KIND_NAME[value] = name end
end

local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---@param a Entity
---@param b Entity
---@return number metres
local function metresBetween(a, b)
    return EntityPosition.Get(a):distance(EntityPosition.Get(b)) / units(1)
end

---@param ship Entity
---@return integer|nil
local function ownerIdOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner() or nil
end

---@param ship Entity
---@return boolean
local function isFlown(ship)
    local flown = PlayerManager():getShip()
    return flown ~= nil and flown.id == ship.id
end

---@param ship Entity
---@return number share Of its hull; 0 for a wreck
local function hullOf(ship)
    local health = ship:get(CoreComponents.Health)
    local most = health and health:getMaxHealth() or 0
    return most > 0 and math.max(0, health:getCurrentHealth() / most) or 0
end

---@param ship Entity
---@return table<integer, integer> cargo Item id -> units
local function cargoOf(ship)
    local inventory, cargo = ship:get(Economy.Inventory), {}
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        local count = InventoryManager:count(inventory, itemId)
        if count > 0 then cargo[itemId] = count end
    end
    return cargo
end

-- What and when --------------------------------------------------------------------------------------

---What a ship as beaten as this one gives up: the ship, its cargo, or with an empty hold credits (how many).
---Nil when it has nothing to give.
---@param ship Entity
---@return SurrenderTerms|nil what
---@return integer|nil price
function SurrenderSystem:termsFor(ship)
    local terms = Rulesets.Combat.Surrender.terms
    local flown = isFlown(ship)
    if hullOf(ship) <= terms.shipHull and not flown then return "ship" end
    if next(cargoOf(ship)) ~= nil then return "cargo" end
    local balance = AccountManager:balanceOf(ship)
    local price = math.floor(math.min(terms.payMax, balance * terms.payShare))
    if price >= terms.payMin then return "credits", price end
    return not flown and "ship" or nil
end

---One of the ruleset's tables by a kind; 0 for a kind it leaves out.
local function pointsFor(rule, key, kind)
    if not kind then return 0 end
    local context = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")()
    context:set(key, kind)
    local value = RuleEvaluator.evaluateOr(RNG.Create(1), rule, context, key, 0)
    return type(value) == "number" and value or 0
end

---How many more armed ships stand against a ship than with it near it.
---@param ship Entity
---@param victor Entity
---@return integer
function SurrenderSystem:oddsAgainst(ship, victor)
    local own, theirs = FactionManager:factionOf(ship), FactionManager:factionOf(victor)
    local owner, victorOwner = ownerIdOf(ship), ownerIdOf(victor)
    local at, more = EntityPosition.Get(ship), 0
    ContactIndex:visit(at.x, at.y, at.z, units(Rulesets.Combat.Surrender.oddsM), function(row)
        local other = row.entity
        if row.source ~= "body" or row.destroyed or other.id == ship.id or not Registry:hasEntity(other)
            or not other:get(ConstructComponents.WeaponControl) or FactionManager:inTruce(other.id) then
            return
        end
        local faction, otherOwner = FactionManager:factionOf(other), ownerIdOf(other)
        if other.id == victor.id or otherOwner == victorOwner or (faction and theirs and faction.id == theirs.id) then
            more = more + 1
        elseif otherOwner == owner or (faction and own and faction.id == own.id) then
            more = more - 1
        end
    end)
    return more
end

---How afraid a ship's captain is of a victor: the hull lost in points, and the odds, whether it is armed, how
---the captain is and whom they serve (`Rulesets.Combat.Surrender`).
---@param ship Entity
---@param victor Entity
---@return number
function SurrenderSystem:fearOf(ship, victor)
    local rules = Rulesets.Combat.Surrender
    local fear = (1 - hullOf(ship)) * 100
    fear = fear + math.max(-rules.oddsMost, math.min(rules.oddsMost, self:oddsAgainst(ship, victor) * rules.perShip))
    if not ship:get(ConstructComponents.WeaponControl) then fear = fear + rules.unarmed end
    local manner = require("Modules.Comms.Managers.RadioVoice").manner(ship)
    fear = fear + pointsFor(rules.manner, "manner", manner)
    local faction = FactionManager:factionOf(ship)
    local kind = faction and KIND_NAME[faction:get(Factions.Faction):getType()]
    return fear + pointsFor(rules.faction, "kind", kind)
end

---Whether a ship can give up: flown by the player or by a captain who chooses their work, in no war fleet, in
---the scene, out of port, no wreck, and under no truce.
---@param ship Entity
---@return boolean
function SurrenderSystem:canGiveUp(ship)
    local surrender = self.byShip[ship.id]
    if surrender and surrender.stage ~= "asked" then return false end
    if ship:get(Economy.Marketplace) or hullOf(ship) <= 0 then return false end
    -- One that only flies to its port is still out in space.
    local phase = DockingSystem:phaseOf(ship)
    if phase and phase ~= Enums.DockingPhase.Approaching and phase ~= Enums.DockingPhase.Failed then return false end
    if require("Modules.Presence").DormantShips:isDormant(ship) then return false end
    if isFlown(ship) then return true end
    return PeopleManager:commandOf(ship, Economy.EconomyAgent) ~= nil
        and not require("Modules.Factions.Systems.AdmiralSystem"):leads(ship)
end

---Whether a ship can take a surrender: someone's, no station, of another side than the ship, and no raider the
---ship's side has paid to be left alone (`PirateRealmSystem:spares`).
---@param victor Entity
---@param ship Entity
---@return boolean
function SurrenderSystem:mayDemand(victor, ship)
    if PirateRealm():spares(FactionManager:factionOf(victor), ship) then return false end
    local owner = ownerIdOf(victor)
    if not owner or victor.id == ship.id or victor:get(Economy.Marketplace) or not Registry:alive(owner)
        or owner == ownerIdOf(ship) or FactionManager:inTruce(victor.id) then
        return false
    end
    local own, theirs = FactionManager:factionOf(ship), FactionManager:factionOf(victor)
    return not (own and theirs and own.id == theirs.id)
end

---Whether a ship still gives up to a victor: not to an owner who broke its truce lately. Other ships don't
---know of it.
---@param victor Entity
---@param ship Entity
---@return boolean
function SurrenderSystem:trusted(victor, ship)
    local broken = self.faithless[ship.id]
    return not broken or broken.owner ~= ownerIdOf(victor) or MarketplaceSystem:now() >= broken.at
end

-- The actions ---------------------------------------------------------------------------------------

---@param surrender Surrender
---@param stage SurrenderStage
---@param now number
---@param seconds number
local function enter(surrender, stage, now, seconds)
    surrender.stage, surrender.since, surrender.untilTime = stage, now, now + seconds
end

---@param surrender Surrender
function SurrenderSystem:add(surrender)
    self:remove(self.byShip[surrender.ship])
    self.list[#self.list + 1] = surrender
    self.byShip[surrender.ship] = surrender
end

---Forgets a surrender; its truce goes with it.
---@param surrender Surrender|nil
function SurrenderSystem:remove(surrender)
    if not surrender then return end
    for i = #self.list, 1, -1 do
        if self.list[i] == surrender then table.remove(self.list, i) end
    end
    self.byShip[surrender.ship] = nil
    self:endApproach(surrender)
    self:truce(surrender.ship, false)
end

---Puts a ship under truce or ends it: no one's guns take it, nor do its own fire.
---@param shipId integer
---@param on boolean
function SurrenderSystem:truce(shipId, on)
    if FactionManager:inTruce(shipId) == on then return end
    FactionManager:setTruce(shipId, on)
    SelfDefenceSystem:publish()
end

---What is asked, in words.
---@param what SurrenderTerms
---@param price integer|nil
---@return string
function SurrenderSystem.termsText(what, price)
    if what == "credits" then return string.format("%d credits", price or 0) end
    return what == "cargo" and "your cargo" or "your ship"
end

---A victor demands of a beaten ship what it has to give (`termsFor`). Its captain answers in a moment; the
---player has `playerAnswerS` to. A captain who demands holds everyone's fire until then.
---@param victor Entity
---@param ship Entity
---@return Surrender|nil
function SurrenderSystem:demand(victor, ship)
    local now = MarketplaceSystem:now()
    if self.byShip[ship.id] or now < (self.askAt[ship.id] or 0) or not self:mayDemand(victor, ship)
        or not self:canGiveUp(ship) then
        return nil
    end
    local what, price = self:termsFor(ship)
    if not what then return nil end
    local surrender = { ship = ship.id, victor = victor.id, owner = ownerIdOf(victor), what = what, price = price,
        hits = 0 }
    enter(surrender, "asked", now, isFlown(ship) and self.playerAnswerS or self.answerS)
    self:add(surrender)
    if not isFlown(victor) then self:truce(ship.id, true) end
    require("Modules.Comms.Systems.RadioSystem"):ask { kind = "demand", sender = victor, other = ship,
        names = { terms = self.termsText(what, price) } }
    return surrender
end

---A ship refuses, by a word or by its silence: the fight goes on, and it isn't asked again for a while. The
---player may ask again sooner; another captain has said it once.
---@param surrender Surrender
function SurrenderSystem:refuse(surrender)
    self:remove(surrender)
    local again = Reputation:isPlayers(Registry:alive(surrender.victor)) and self.againS or self.spareS
    self.askAt[surrender.ship] = MarketplaceSystem:now() + again
    local ship = Registry:alive(surrender.ship)
    if ship and not isFlown(ship) then
        require("Modules.Comms.Systems.RadioSystem"):ask { kind = "refused", sender = ship,
            other = Registry:alive(surrender.victor) }
    end
end

---No one fights a ship any more: it stops fighting, the fights it is in end, and those told to attack it, or
---after its cargo, let it go.
---@param ship Entity
function SurrenderSystem:ceaseFire(ship)
    SelfDefenceSystem:standDown(ship)
    self:truce(ship.id, true)
    local now = MarketplaceSystem:now()
    for _, combat in Registry:view(Factions.CombatAgent) do
        if combat.forcedTarget == ship.id then combat.forcedTarget = nil end
        if combat.target == ship.id then
            combat.target, combat.closeSince = nil, nil
            if combat.task == Enums.CombatTask.Raid then
                combat.cooldownUntil = math.max(combat.cooldownUntil or 0, now + self.leaveS)
            end
        end
    end
    local attacking = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        if (agent.command == "attack" or agent.command == "assault") and agent.commandTargetId == ship.id then
            attacking[#attacking + 1] = { ship = PeopleManager:postOf(commander), agent = agent }
        end
    end
    for _, a in ipairs(attacking) do AgentCommands():lift(a.ship, a.agent) end
end

---A ship gives up to a victor: what it was asked for, or unasked the ship. It is under truce from now on.
---@param ship Entity
---@param victor Entity
---@return Surrender|nil
function SurrenderSystem:giveUp(ship, victor)
    if not self:mayDemand(victor, ship) or not self:canGiveUp(ship) then return nil end
    local now, surrender = MarketplaceSystem:now(), self.byShip[ship.id]
    if not surrender then
        local what, price = self:termsFor(ship)
        if not what then return nil end
        surrender = { ship = ship.id, victor = victor.id, owner = ownerIdOf(victor), what = what, price = price,
            hits = 0 }
        self:add(surrender)
    end
    -- By how the fight began: the truce ends it.
    surrender.crime = LawSystem():isCrime(victor, ship) and not LawSystem():isWanted(ship)
    if not surrender.crime then self.yielded[ship.id] = { victor = victor.id, at = now } end
    self:ceaseFire(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if not isFlown(ship) then
        AgentCommands():issue(ship, agent, "hold", nil, nil, { holdFire = true })
        require("Modules.Comms.Systems.RadioSystem"):ask { kind = "yields", sender = ship, other = victor }
    end
    if surrender.what == "ship" then
        enter(surrender, "waiting", now, self.waitS)
        if Reputation:isPlayers(victor) then
            PlayerFaction():notify("surrender", "SURRENDER", EntityName.of(ship, "A ship"),
                string.format("It gives up the ship. Come within %d m to take it over.", self.boardM))
        end
    else
        enter(surrender, "stopping", now, isFlown(ship) and 0 or self.stopS)
    end
    WorldEvents:report("Surrendered", { ship = ship, by = victor, what = surrender.what })
    Log.Info("[Surrender] %s gives up to %s: %s", tostring(ship), tostring(victor), surrender.what)
    return surrender
end

---Whether a hit is the victor's fire already under way when a ship gave up a fight that was no crime: the
---law takes it for part of that fight (`settleS`), as the truce does.
---@param attacker Entity
---@param victim Entity
---@return boolean
function SurrenderSystem:underWay(attacker, victim)
    local yielded = self.yielded[victim.id]
    if not yielded or yielded.victor ~= attacker.id then return false end
    local since = MarketplaceSystem:now() - yielded.at
    return since >= 0 and since <= self.settleS
end

---The player gives in to the demand made of them.
---@return boolean
function SurrenderSystem:playerGivesUp()
    local ship = PlayerManager():getShip()
    local surrender = ship and self.byShip[ship.id]
    local victor = surrender and surrender.stage == "asked" and Registry:alive(surrender.victor)
    if not victor then return false end
    if not self:giveUp(ship, victor) then return false end
    self:handOver(surrender, ship, MarketplaceSystem:now())
    return true
end

---What taking from a ship costs the victor: the law's crime, and the ship's faction's goodwill.
---@param crime string
---@param surrender Surrender
---@param ship Entity
---@param victor Entity
function SurrenderSystem:answerFor(crime, surrender, ship, victor)
    if not surrender.crime then return end
    -- A ship taken over is in no position to report it: another witness has to.
    LawSystem():offence(crime, victor, ship, crime == "piracy")
    require("Modules.Factions.Systems.ThreatSystem"):reportRaid(ship, victor)
    local faction, theirs = FactionManager:factionOf(ship), FactionManager:factionOf(victor)
    if faction and theirs then FactionManager:adjust(faction, theirs, -self.penalty) end
end

---The ship drops its cargo or pays, and is free to go.
---@param surrender Surrender
---@param ship Entity
---@param now number
function SurrenderSystem:handOver(surrender, ship, now)
    local victor, taken = Registry:alive(surrender.victor), {}
    if surrender.what == "cargo" then
        local inventory, dropped = ship:get(Economy.Inventory), {}
        for itemId, count in pairs(cargoOf(ship)) do
            if InventoryManager:remove(inventory, itemId, count) then dropped[itemId] = count end
        end
        surrender.canister = next(dropped) and Canisters():drop(ship, dropped) or nil
        taken.cargo = CargoList.of(dropped)
    else
        local paid = AccountManager:payUpTo(ship, Registry:alive(surrender.owner), surrender.price, "tribute")
        taken.credits = paid
        if victor and Reputation:isPlayers(victor) then
            PlayerFaction():notify("surrender", "SURRENDER", string.format("%d credits", paid),
                EntityName.of(ship, "A ship") .. " paid to be let go.")
        end
    end
    if victor then
        self:answerFor("theft", surrender, ship, victor)
        local RaidSystem = require("Modules.Factions.Systems.RaidSystem")
        local raid = RaidSystem.raids[victor.id]
        if raid and raid.victim.id == ship.id then RaidSystem:robbed(victor, taken) end
    end
    enter(surrender, "free", now, self.leaveS)
    self.askAt[surrender.ship] = now + self.spareS
    self:resume(ship)
end

---The captain goes back to their work.
---@param ship Entity
function SurrenderSystem:resume(ship)
    local agent = not isFlown(ship) and PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if agent and agent.command == "hold" and agent.commandHoldsFire then AgentCommands():lift(ship, agent) end
end

---A ship given up becomes the victor's owner's: its crew works for them from now on, and what the ship was
---doing ends. The player's prize follows them.
---@param ship Entity Under truce, waiting
---@param victor Entity
---@return boolean captured
function SurrenderSystem:capture(ship, victor)
    local surrender = self.byShip[ship.id]
    if not surrender or surrender.stage ~= "waiting" or ownerIdOf(victor) ~= surrender.owner
        or metresBetween(ship, victor) > self.boardM + self:reachOf(ship, victor) then
        return false
    end
    local owner = Registry:alive(surrender.owner)
    if not owner then return false end
    self:answerFor("piracy", surrender, ship, victor)
    self:resume(ship)
    self:handShip(ship, owner)
    self:remove(surrender)
    FactionManager:enlist(ship)
    WorldEvents:report("Captured", { ship = ship, by = victor })
    Log.Info("[Surrender] %s took %s over", tostring(victor), tostring(ship))
    if Reputation:isPlayers(victor) then self:joinFleet(ship) end
    return true
end

---Makes a ship another owner's, with its crew: what it was doing ends. It has to be enlisted after
---(`FactionManager:enlist`).
---@param ship Entity
---@param owner Entity
function SurrenderSystem:handShip(ship, owner)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if agent then
        AgentCommands():stopWork(ship, agent)
        agent.projectId, agent.escortWardId, agent.orders = nil, nil, "any"
    end
    require("Modules.Spawning.Systems.SpawnerSystem"):keepStyle(ship)
    local faction = FactionManager:factionOf(owner)
    ship:get(Economy.Ownership):setOwner(owner.id)
    for _, member in ipairs(PeopleManager:membersOf(ship)) do
        member.person:get(require("Modules.People.Components").Career):setEmployer(owner.id)
        if member.person:get(Factions.FactionMembership) then member.person:remove(Factions.FactionMembership) end
        if faction then member.person:add(Factions.FactionMembership(faction.id)) end
        PeopleManager:experience(member.person, "Captured")
    end
end

---The player's prize: it follows the ship they fly.
---@param ship Entity
function SurrenderSystem:joinFleet(ship)
    local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
    PlayerFleet:command({ ship }, "follow")
    require("Modules.Player.Managers.PlayerAssets"):rebuild()
    PlayerFaction():notify("surrender", "CAPTURED", EntityName.of(ship, "A ship"),
        "It is yours now, and its crew works for you.")
end

---How far apart two ships' centres are when their hulls touch, in metres.
---@param a Entity
---@param b Entity
---@return number
function SurrenderSystem:reachOf(a, b)
    local reach = 0
    for _, ship in ipairs({ a, b }) do
        local component = ship:get(require("Modules.Physics.Components").RigidBody)
        local body = component and component:getRigidBody()
        reach = reach + (body and body:getBoundingRadius() or 0)
    end
    return reach / units(1)
end

---Someone broke the truce: it is over, and the ship fights or runs again.
---@param surrender Surrender
---@param byVictor boolean Whether the victor did, or the ship itself
function SurrenderSystem:breakTruce(surrender, byVictor)
    local ship, victor = Registry:alive(surrender.ship), Registry:alive(surrender.victor)
    self:remove(surrender)
    local now = MarketplaceSystem:now()
    self.askAt[surrender.ship] = now + self.spareS
    if byVictor then
        self.faithless[surrender.ship] = { owner = surrender.owner, at = now + self.faithlessS }
        if ship and victor then LawSystem():offence("assault", victor, ship) end
    end
    if ship then self:resume(ship) end
    Log.Info("[Surrender] the truce of %d is broken by %s", surrender.ship, byVictor and "the victor" or "the ship")
end

-- What happens --------------------------------------------------------------------------------------

---The player's guns still fire while no one else's take their ship: whoever keeps on firing refuses, or breaks
---the truce, whatever the shots hit.
---@param now number
function SurrenderSystem:watchTrigger(now)
    local ship = PlayerManager():getShip()
    local own = ship and self.byShip[ship.id]
    local control = own and ship:get(ConstructComponents.WeaponControl)
    if not control or not control:isTriggerHeld() or now - own.since <= self.triggerS then return end
    if own.stage == "asked" then self:refuse(own) else self:breakTruce(own, false) end
end

---@param victim Entity
---@param source Entity|nil
function SurrenderSystem:onHit(victim, source)
    if not source or not Registry:hasEntity(source) then return end
    local attacker, ship = SelfDefenceSystem.launcherOf(source), DamageEvents:rootOf(victim)
    if not attacker or not ship or attacker.id == ship.id then return end
    local now = MarketplaceSystem:now()

    local own = self.byShip[attacker.id]
    -- Another captain's guns are silent under truce: what still hits was fired before.
    if own and isFlown(attacker) and now - own.since > self.settleS then
        if own.stage ~= "asked" then
            self:breakTruce(own, false)
        elseif ownerIdOf(ship) == own.owner then
            self:refuse(own)
        end
    end
    local surrender = self.byShip[ship.id]
    if surrender and surrender.stage ~= "asked" then
        if ownerIdOf(attacker) == surrender.owner and now - surrender.since > self.settleS then
            surrender.hits = surrender.hits + 1
            if surrender.hits > self.strayHits then self:breakTruce(surrender, true) end
        end
        return
    end

    local players = Reputation:isPlayers(attacker)
    if players then self.playerHitAt[ship.id] = now end
    if surrender or now < (self.lookAt[ship.id] or 0) then return end
    self.lookAt[ship.id] = now + self.lookS
    local rules, hull = Rulesets.Combat.Surrender, hullOf(ship)
    if hull > rules.demandHull or not self:canGiveUp(ship) or not self:mayDemand(attacker, ship) then return end
    if hull <= rules.yields.lastHull and not isFlown(ship) and self:termsFor(ship) == "ship"
        and self:trusted(attacker, ship) and self:fearOf(ship, attacker) >= rules.yields.unasked then
        self:giveUp(ship, attacker)
    elseif not players and FactionManager:isMarauders(FactionManager:factionOf(attacker))
        and PeopleManager:commanderOf(attacker) then
        self:demand(attacker, ship)
    end
end

---The captain of a ship asked for something decides.
---@param surrender Surrender
---@param ship Entity
---@param victor Entity
function SurrenderSystem:answer(surrender, ship, victor)
    local yields = Rulesets.Combat.Surrender.yields
    local needs = surrender.what == "ship" and yields.ship or yields.goods
    local fear = isFlown(ship) and 0 or self:fearOf(ship, victor)
    if fear < needs or not self:trusted(victor, ship) or not self:giveUp(ship, victor) then
        Log.Info("[Surrender] %s refuses its %s: a fear of %d of %d", tostring(ship), surrender.what, fear, needs)
        self:refuse(surrender)
    end
end

---The victor's order to fly to what it won: one of another captain's, the player flies themselves.
---@param surrender Surrender
---@param victor Entity
---@param target Entity
function SurrenderSystem:approach(surrender, victor, target)
    local order = self.approaches[surrender.ship]
    if order and Registry:hasEntity(order) then return end
    self.approaches[surrender.ship] = Nav.order(victor, Nav.Orders.Follow { target = target,
        offset = Vec3d(0, 0, -self.boardM / 2), priority = Nav.Priority.Combat })
end

---@param surrender Surrender
function SurrenderSystem:endApproach(surrender)
    Nav.cancelAndRelease(self.approaches[surrender.ship])
    self.approaches[surrender.ship] = nil
end

---Another captain takes what it won: the ship, once it is there, or the cargo it dropped.
---@param surrender Surrender
---@param ship Entity
---@param victor Entity
function SurrenderSystem:collect(surrender, ship, victor)
    if isFlown(victor) or not PeopleManager:commanderOf(victor) then return end
    if surrender.stage == "waiting" then
        if not self:capture(ship, victor) then self:approach(surrender, victor, ship) end
        return
    end
    local canister = surrender.canister and Registry:alive(surrender.canister.id)
    if not canister then return self:endApproach(surrender) end
    if metresBetween(canister, victor) > self.boardM + self:reachOf(canister, victor) then
        return self:approach(surrender, victor, canister)
    end
    Canisters():collect(canister, victor)
    surrender.canister = nil
    self:endApproach(surrender)
end

---@param surrender Surrender
---@param now number
function SurrenderSystem:step(surrender, now)
    local ship, victor = Registry:alive(surrender.ship), Registry:alive(surrender.victor)
    if not ship or hullOf(ship) <= 0 then return self:remove(surrender) end
    if victor and (hullOf(victor) <= 0 or FactionManager:inTruce(victor.id)) then victor = nil end
    local over = now >= surrender.untilTime
    if surrender.stage == "asked" then
        if not victor then
            self:remove(surrender)
        elseif over then
            self:answer(surrender, ship, victor)
        end
    elseif surrender.stage == "stopping" then
        if over then self:handOver(surrender, ship, now) end
    elseif over or (surrender.stage == "waiting" and not victor) then
        -- Left alone: it is free.
        self.askAt[surrender.ship] = now + self.spareS
        self:remove(surrender)
        self:resume(ship)
    elseif victor then
        self:collect(surrender, ship, victor)
    end
end

---Drops what is past, so nothing is kept of ships long gone.
---@param now number
function SurrenderSystem:prune(now)
    for _, times in ipairs({ self.askAt, self.lookAt }) do
        for id, at in pairs(times) do
            if now >= at then times[id] = nil end
        end
    end
    for id, broken in pairs(self.faithless) do
        if now >= broken.at then self.faithless[id] = nil end
    end
    for id, at in pairs(self.playerHitAt) do
        if now - at > self.hitS then self.playerHitAt[id] = nil end
    end
end

---@param e EventData
function SurrenderSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    if #self.list > 0 then self:watchTrigger(MarketplaceSystem:now()) end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.tickS
    local now = MarketplaceSystem:now()
    if self.loaded then
        -- The guns of a loaded ship are given its owner's team after this system's data is read.
        self.loaded = nil
        for _, surrender in ipairs(self.list) do
            local ship = Registry:alive(surrender.ship)
            if ship then FactionManager:enlist(ship) end
        end
    end
    self.untilPrune = self.untilPrune - self.tickS
    if self.untilPrune <= 0 then
        self.untilPrune = 60
        self:prune(now)
    end
    if #self.list == 0 then return end
    local list = {}
    for i, surrender in ipairs(self.list) do list[i] = surrender end
    for _, surrender in ipairs(list) do
        if self.byShip[surrender.ship] == surrender then self:step(surrender, now) end
    end
end

---The surrenders as they are saved: those with a truce, and whose was broken by whom.
---@return table
function SurrenderSystem:toData()
    local data = { list = {}, faithless = {} }
    for _, s in ipairs(self.list) do
        if s.stage ~= "asked" then
            data.list[#data.list + 1] = { ship = s.ship, victor = s.victor, owner = s.owner, what = s.what,
                price = s.price, stage = s.stage, since = s.since, untilTime = s.untilTime, crime = s.crime,
                hits = s.hits }
        end
    end
    for id, broken in pairs(self.faithless) do
        data.faithless[#data.faithless + 1] = { ship = id, owner = broken.owner, at = broken.at }
    end
    table.sort(data.faithless, function(a, b) return a.ship < b.ship end)
    return data
end

---@param data table `toData`'s, its ids those of this world
function SurrenderSystem:fromData(data)
    self:clear()
    for _, s in ipairs(data.list or {}) do
        if s.ship and s.owner and Registry:alive(s.ship) then
            self:add(s)
            self:truce(s.ship, true)
        end
    end
    for _, entry in ipairs(data.faithless or {}) do
        if entry.ship and entry.owner then
            self.faithless[entry.ship] = { owner = entry.owner, at = entry.at }
        end
    end
    self.loaded = #self.list > 0
end

return SurrenderSystem()
