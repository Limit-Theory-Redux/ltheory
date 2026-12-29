local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local CommsReach = require("Modules.Fitting.CommsReach")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local Reputation = require("Modules.Factions.Managers.Reputation")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local LawLedger = require("Shared.Law.LawLedger")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/factions.md (self-defence)

local function LawSystem() return require("Modules.Factions.Systems.LawSystem") end
local function PirateRealm() return require("Modules.Factions.Systems.PirateRealmSystem") end
local function HoldUp() return require("Modules.Factions.Managers.HoldUp") end
local function PlayerManager() return require("Modules.Player.Managers.PlayerManager") end

---Ships under fire defend themselves, whatever the factions' relations. Hits on a ship by one that is
---no enemy are forgiven as the law forgives them (`LawLedger.hit`: the same `toleranceHits` within
---`toleranceS`; none for a marauder's ship). One more starts a **fight** between the attacker and the
---ship's **defenders**: the ship itself, its wing, and the escorts of it or of the ship it escorts, as
---far as they are armed. Each defender takes the attacker as an enemy (`FactionManager:attackersOf`, read
---by the weapons, `CombatAgentSystem` and the drone bays); the rest of its faction stays out of it, and a
---defender's fire is neither a crime nor sours the factions (`FactionManager:defends`). That holds for the
---ship the player flies too, whose guns stay the player's.
---
---An attacker that the player's ships fire back at fires at them in turn, until `calmS` after their last
---hit on it: strays may have started the fight. It began it, so its fire stays a crime.
---
---Armed enemies fight without any of this, except where a pirate realm keeps its peace: there the one
---hit first defends itself, so that only the other side's fire is a crime.
---
---An unarmed ship runs, and calls for help: the nearest `maxHelpers` patrols of its faction that its radio
---reaches (`CommsReach`) join its defenders, out of the scene or in it. Its comms relay works at full power while
---it is in the fight. It runs from an enemy's fire too, at the first hit. From raiders closing in it runs
---on its thrusters, and charges its travel drive with the first hit. Too near a station for the drive, it runs
---into a port there when that is nearer than the way out (`HoldUp.refugeOf`). A ship on its way into a port keeps
---to it. Attacked by several, it runs from all of them, by one order.
---
---A fight ends `calmS` after the attacker's last hit on any of its defenders, or once the attacker is
---`giveUpM` from all of them. Fights are not saved.
---
---A hit costs a few table lookups, and nothing is done per ship: `update` walks the fights every `tickS`.
---@class SelfDefenceSystem
local SelfDefenceSystem = Class("SelfDefenceSystem", function(self)
    self:registerVars()
    self:clear()
    self:registerEvents()
end)

---@class DefenceFight
---@field attacker integer The attacking ship's entity id
---@field weapons table<integer, boolean> What of it is fired at: the ship, and its drones that hit a defender
---@field victim integer The ship it attacked first
---@field defenders table<integer, boolean>
---@field lastHit number When the attacker hit or threatened its victim last, economy seconds
---@field answered table<integer, boolean>|nil What of the player's fires back at the attacker: ships and their drones
---@field answeredAt number|nil When one of them hit it last
---@field raid boolean|nil Whether it began with a raider closing in
---@field hit boolean|nil Whether the attacker hit its victim
---@field calls boolean|nil Whether the victim calls for help
---@field flight Entity|nil The order the victim runs by: one of the fights it was attacked in has it
---@field flightAt number|nil When it was given
---@field drives boolean|nil Whether that order uses the travel drive

function SelfDefenceSystem:registerVars()
    self.tickS = 1
    self.calmS = 60
    self.giveUpM = 60e3
    self.maxHelpers = 2
    -- How far a running ship flies at a time, and the least seconds between two such orders.
    self.runM = 150e3
    self.runAgainS = 10
end

---Forgets every fight, for a new world.
function SelfDefenceSystem:clear()
    self.watch = LawLedger.newWatch()
    ---@type table<integer, table<integer, DefenceFight>> Attacker id -> victim or defender id -> the fight
    self.fights = {}
    ---@type DefenceFight[]
    self.list = {}
    self.untilTick = 0
    ---@type table<integer, boolean> The ships that call for help: their relays are asked for full work
    self.calling = {}
    FactionManager:setDefences({}, {})
end

function SelfDefenceSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end

---@param entity Entity|nil
---@return Position|nil
local function positionOf(entity)
    local component = entity and entity:get(PhysicsComponents.RigidBody)
    local body = component and component:getRigidBody()
    return body and body:getPos() or nil
end

---@param ship Entity
---@return boolean
local function isArmed(ship)
    return ship:get(ConstructComponents.WeaponControl) ~= nil
end

---Whether two ships are on one side: the same owner's, or of one faction.
---@param a Entity
---@param b Entity
---@return boolean
local function sameSide(a, b)
    local ownA, ownB = a:get(Economy.Ownership), b:get(Economy.Ownership)
    if ownA and ownB and ownA:getOwner() == ownB:getOwner() then return true end
    local faction, other = FactionManager:factionOf(a), FactionManager:factionOf(b)
    return faction ~= nil and other ~= nil and faction.id == other.id
end

---The ship a drone was launched from, or the entity itself.
---@param entity Entity
---@return Entity|nil
local function launcherOf(entity)
    local drone = entity:get(require("Modules.Drones.Components").Drone)
    if not drone then return entity end
    return Registry:alive(drone.carrierId)
end
SelfDefenceSystem.launcherOf = launcherOf

---Whether it matters who began a fight between two enemies: a pirate realm in its own space keeps its
---peace with those not at war with it (`keepsPeaceWith`), on whichever side of the fight its ship is.
---@param a Entity|nil A side's faction
---@param b Entity|nil
---@return boolean
local function underPeace(a, b)
    local realm = PirateRealm()
    return realm:keepsPeaceWith(a, b) or realm:keepsPeaceWith(b, a)
end

---@param victim Entity
---@param source Entity|nil The ship or drone whose weapon hit it
function SelfDefenceSystem:onHit(victim, source)
    if not source or not Registry:hasEntity(source) then return end
    local attacker = launcherOf(source)
    local ship = DamageEvents:rootOf(victim)
    if not attacker or not ship or ship.id == attacker.id then return end
    -- A ship that gave up fights no one, whoever's last shots still land.
    if FactionManager:inTruce(ship.id) or FactionManager:inTruce(attacker.id) then return end
    local now = MarketplaceSystem:now()
    local fight = self.fights[attacker.id] and self.fights[attacker.id][ship.id]
    if fight then
        fight.lastHit = now
        if fight.victim == ship.id and not fight.hit then
            fight.hit = true
            local running = self:runningFrom(ship.id)
            if running and not running.drives then self:run(fight, now) end
        end
        if not fight.weapons[source.id] then
            fight.weapons[source.id] = true
            self:publish()
        end
        return
    end
    -- Ships only: a station's defence is the law's matter, and a drone is its carrier's.
    if not ship:get(Economy.Ownership) or ship:get(Economy.Marketplace) or not positionOf(ship) then return end
    if sameSide(ship, attacker) then return end
    if FactionManager:defends(attacker, ship) then return self:answer(ship, attacker, source, now) end
    if require("Modules.Presence").DormantShips:isDormant(ship) then return end

    local faction = FactionManager:factionOf(ship)
    if FactionManager:engages(faction, attacker) then
        -- Enemies fight as they are; only the unarmed has something to do about it, and the armed where
        -- the law asks who began.
        if isArmed(ship) and not underPeace(faction, FactionManager:factionOf(attacker)) then return end
    elseif not FactionManager:isMarauders(faction) then
        local _, law = LawSystem():realmOf(ship)
        if not LawLedger.hit(self.watch, law, attacker.id, ship.id, now) then return end
    end
    self:begin(ship, attacker, source, now)
end

---A raider close to its prey is an attack without a hit: the unarmed prey runs and calls for help. Told
---again while the raider is near, it keeps the fight going.
---@param ship Entity The prey
---@param raider Entity
---@param now number
function SelfDefenceSystem:threaten(ship, raider, now)
    local fight = self.fights[raider.id] and self.fights[raider.id][ship.id]
    if fight then
        fight.lastHit = now
    elseif not isArmed(ship) and positionOf(ship) and not sameSide(ship, raider) then
        self:begin(ship, raider, raider, now, true)
    end
end

---An attacker goes for a ship that its guns would leave alone (they pick no fight with the ship an
---independent player flies): the fight begins without a hit, the ship may defend itself, and the
---attacker's guns take the player's ship. Told again while the attack goes on, it keeps the fight going.
---@param attacker Entity
---@param ship Entity
---@param now number
function SelfDefenceSystem:assail(attacker, ship, now)
    if sameSide(ship, attacker) or not positionOf(ship) then return end
    local fight = self.fights[attacker.id] and self.fights[attacker.id][ship.id]
    if fight then fight.lastHit = now else self:begin(ship, attacker, attacker, now) end
    self:answer(attacker, ship, ship, now)
end

---A defender hit the attacker of its fight. If the defender is the player's, the attacker fires back.
---@param ship Entity The attacker of the fight
---@param defender Entity
---@param source Entity What of the defender's hit it: itself or its drone
---@param now number
function SelfDefenceSystem:answer(ship, defender, source, now)
    local fight = self.fights[ship.id] and self.fights[ship.id][defender.id]
    if not fight or not Reputation:isPlayers(defender) then return end
    fight.answeredAt = now
    local answered = fight.answered or {}
    fight.answered = answered
    if answered[defender.id] and answered[source.id] then return end
    answered[defender.id], answered[source.id] = true, true
    self:publish()
end

---The armed ships that stand by a ship under fire: itself, its wing, and the escorts of it or of the
---ship it escorts.
---@param ship Entity
---@param attacker Entity
---@return table<integer, boolean> ids
function SelfDefenceSystem:defendersOf(ship, attacker)
    local ids = {}
    local function take(other)
        if other and other.id ~= attacker.id and isArmed(other) and not sameSide(other, attacker) then
            ids[other.id] = true
        end
    end
    take(ship)
    local wing = FormationSystem:formationOf(ship)
    if wing and Registry:hasEntity(wing) then
        local members = wing:get(require("Modules.Formations.Components").Formation):getMembers()
        for _, id in ipairs(members) do take(Registry:alive(id)) end
    end
    local agent = ship:get(Factions.CombatAgent)
    local ward = agent and agent.task == Enums.CombatTask.Escort and agent.ward or ship.id
    for escort, combat in Registry:view(Factions.CombatAgent) do
        if combat.task == Enums.CombatTask.Escort and combat.ward == ward then take(escort) end
    end
    return ids
end

---@param ship Entity
---@param attacker Entity
---@param source Entity What of the attacker's hit it: itself or its drone
---@param now number
---@param raid boolean|nil Whether it is a raider closing in, before any hit
function SelfDefenceSystem:begin(ship, attacker, source, now, raid)
    local fight = {
        attacker = attacker.id, victim = ship.id, weapons = { [attacker.id] = true, [source.id] = true },
        defenders = self:defendersOf(ship, attacker), lastHit = now, raid = raid, hit = not raid,
        calls = not isArmed(ship),
    }
    local helpers = fight.calls and self:callForHelp(fight, ship, attacker) or 0
    self.list[#self.list + 1] = fight
    if not isArmed(ship) then
        local running = self:runningFrom(ship.id)
        if not running or (fight.hit and not running.drives) then self:run(fight, now) end
    end
    self:publish()
    if not isArmed(ship) then WorldEvents:report("HelpCalled", { ship = ship, by = attacker }) end
    -- Its hits are the fight's now: once that is over, the tolerance counts from the start.
    local hits = self.watch.hits[attacker.id]
    if hits then hits[ship.id] = nil end
    local count = 0
    for _ in pairs(fight.defenders) do count = count + 1 end
    Log.Info("[Defence] %s is attacked by %s: %d ships may fire back, %d of them came to help", tostring(ship),
        tostring(attacker), count, helpers)
end

---An armed ship stands by one under attack (a rescuer, `RescueProjectSystem`): it joins the defenders in
---every fight that `ward` was attacked in. Told again, it changes nothing.
---@param ward Entity
---@param ship Entity
function SelfDefenceSystem:join(ward, ship)
    if ship.id == ward.id or not isArmed(ship) then return end
    local changed = false
    for _, fight in ipairs(self.list) do
        if fight.victim == ward.id and fight.attacker ~= ship.id and not fight.defenders[ship.id] then
            local attacker = Registry:alive(fight.attacker)
            if attacker and not sameSide(ship, attacker) then
                fight.defenders[ship.id], changed = true, true
            end
        end
    end
    if changed then self:publish() end
end

---A ship gave up: the fights it was attacked in or attacked in are over, and it stands by no one.
---@param ship Entity
function SelfDefenceSystem:standDown(ship)
    for i = #self.list, 1, -1 do
        local fight = self.list[i]
        if fight.victim == ship.id or fight.attacker == ship.id then
            table.remove(self.list, i)
            self:endFlight(fight)
        else
            fight.defenders[ship.id] = nil
            if fight.answered then fight.answered[ship.id] = nil end
        end
    end
    self:publish()
end

---When a ship was last hit or threatened by whoever it defends itself against, in economy seconds; nil
---when it is in no fight that began with it.
---@param ship Entity
---@return number|nil
function SelfDefenceSystem:lastAttackOn(ship)
    local last
    for _, fight in ipairs(self.list) do
        if fight.victim == ship.id and (not last or fight.lastHit > last) then last = fight.lastHit end
    end
    return last
end

---Whether a contact is one that a ship under attack can call: an armed ship on patrol with no target of its own,
---in the scene or virtual, but not switched off as a target otherwise.
---@param row ContactRow
---@return boolean
local function isFreePatrol(row)
    if row.source ~= "body" or row.destroyed or not isArmed(row.entity) then return false end
    if not row.enabled and not require("Modules.Presence").DormantShips:isDormant(row.entity) then return false end
    local agent = row.entity:get(Factions.CombatAgent)
    return agent ~= nil and agent.task == Enums.CombatTask.Patrol and not agent.target
end

---The nearest patrols of the ship's faction within its radio's reach join its defenders.
---@param fight DefenceFight
---@param ship Entity
---@param attacker Entity
---@return integer helpers
function SelfDefenceSystem:callForHelp(fight, ship, attacker)
    local faction = FactionManager:factionOf(ship)
    if not faction then return 0 end
    local flown = PlayerManager():getShip()
    local reach = ScaleConfig:toGameUnits(CommsReach.of(ship), "starSystem")
    local found = ContactIndex:within(positionOf(ship), reach, function(row)
        local other = row.entity
        if other.id == attacker.id or fight.defenders[other.id] or (flown and other.id == flown.id)
            or not isFreePatrol(row) then return false end
        local own = FactionManager:factionOf(other)
        return own ~= nil and own.id == faction.id
    end, self.maxHelpers)
    for i = 1, #found do fight.defenders[found[i].id] = true end
    return #found
end

---The fight whose order a ship runs by now, if it runs.
---@param shipId integer
---@return DefenceFight|nil
function SelfDefenceSystem:runningFrom(shipId)
    for _, fight in ipairs(self.list) do
        if fight.victim == shipId and fight.flight and Registry:hasEntity(fight.flight) then return fight end
    end
    return nil
end

---A fight is over: its victim runs on while another attacks it, else its order to run ends.
---@param fight DefenceFight Off the list already
function SelfDefenceSystem:endFlight(fight)
    if not fight.flight then return end
    for _, other in ipairs(self.list) do
        if other.victim == fight.victim and not other.flight then
            other.flight, other.flightAt, other.drives = fight.flight, fight.flightAt, fight.drives
            fight.flight = nil
            return
        end
    end
    Nav.cancelAndRelease(fight.flight)
    fight.flight = nil
end

---Sends a ship into a port of the station beside it, to be safe there.
---@param ship Entity
---@param agent EconomyAgentComponent|nil Its captain's
---@param station Entity
---@param now number
---@return boolean goes False when no port is free
function SelfDefenceSystem:shelter(ship, agent, station, now)
    if agent then
        return require("Modules.Economy.Systems.EconomyAgentSystem"):shelter(ship, agent, station, now, self.calmS)
    end
    return DockingSystem:requestDock(ship, station, false)
end

---Makes the fight's victim run from those who attack it, if it is free to: not a building depot, the ship the player
---flies, one under its owner's direct order, or one in or on its way into a port.
---@param fight DefenceFight
---@param now number
function SelfDefenceSystem:run(fight, now)
    local ship, attacker = Registry:alive(fight.victim), Registry:alive(fight.attacker)
    local from, at = positionOf(attacker), positionOf(ship)
    if not ship or not from or not at or ship:get(Economy.Marketplace) then return end
    local flown = PlayerManager():getShip()
    if (flown and flown.id == ship.id) or DockingSystem:phaseOf(ship) ~= nil then return end
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if agent and agent.command then return end
    -- A miner leaves its rock with what it has: its run holds the ship's controls. The run's end is its
    -- captain's to take note of, who goes on with the ore.
    local mining = ship:get(Economy.Mining)
    if mining then
        local MiningSystem = require("Modules.Economy.Systems.MiningSystem")
        if not agent then
            MiningSystem:finish(ship)
        elseif not mining:isDone() then
            MiningSystem:stop(ship, mining)
        end
    end
    -- Away from all who attack it, the nearest most, by one order.
    local dx, dy, dz, drives = 0, 0, 0, false
    local function leave(other, foe)
        local x, y, z = at.x - foe.x, at.y - foe.y, at.z - foe.z
        local d2 = math.max(x * x + y * y + z * z, 1e-12)
        dx, dy, dz = dx + x / d2, dy + y / d2, dz + z / d2
        drives = drives or other.hit == true or not other.raid
        Nav.cancelAndRelease(other.flight)
        other.flight = nil
    end
    leave(fight, from)
    for _, other in ipairs(self.list) do
        local foe = other ~= fight and other.victim == ship.id and positionOf(Registry:alive(other.attacker))
        if foe then leave(other, foe) end
    end
    local station = HoldUp().refugeOf(ship)
    if station and self:shelter(ship, agent, station, now) then return end
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 1e-12 then dx, dy, dz, d = 0, 0, 1, 1 end
    local far = ScaleConfig:toGameUnits(self.runM, "starSystem") / d
    local away = Position(at.x + dx * far, at.y + dy * far, at.z + dz * far)
    -- An order with a facing flies without the travel drive.
    fight.flight = Nav.order(ship, Nav.Orders.MoveTo { target = away, facing = not drives and { target = away } or nil,
        priority = Nav.Priority.Combat })
    fight.flightAt, fight.drives = now, drives
end

---Whether the attacker is still within `giveUpM` of anyone in the fight.
---@param fight DefenceFight
---@param attacker Entity
---@return boolean
function SelfDefenceSystem:inReach(fight, attacker)
    local from = positionOf(attacker)
    if not from then return false end
    local reach = ScaleConfig:toGameUnits(self.giveUpM, "starSystem")
    local function near(id)
        local at = positionOf(Registry:alive(id))
        if not at then return false end
        local dx, dy, dz = at.x - from.x, at.y - from.y, at.z - from.z
        return dx * dx + dy * dy + dz * dz <= reach * reach
    end
    if near(fight.victim) then return true end
    for id in pairs(fight.defenders) do
        if near(id) then return true end
    end
    return false
end

---@param e EventData
function SelfDefenceSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.tickS
    self:update(MarketplaceSystem:now())
end

---Ends the fights that are over, and keeps the ships that run running.
---@param now number
function SelfDefenceSystem:update(now)
    LawLedger.due(self.watch, now, function(id) return Registry:alive(id) ~= nil end)
    local changed = false
    for i = #self.list, 1, -1 do
        local fight = self.list[i]
        local attacker = Registry:alive(fight.attacker)
        if not attacker or now - fight.lastHit > self.calmS or now < fight.lastHit
            or not self:inReach(fight, attacker) then
            table.remove(self.list, i)
            self:endFlight(fight)
            changed = true
            Log.Info("[Defence] the fight of %d with %d is over", fight.victim, fight.attacker)
        elseif fight.flight and now - fight.flightAt >= self.runAgainS
            and (not Registry:hasEntity(fight.flight) or FormationSystem:hasEnded(fight.flight)) then
            self:run(fight, now)
        end
        if fight.answered and now - fight.answeredAt > self.calmS then
            fight.answered, fight.answeredAt = nil, nil
            changed = true
        end
    end
    if changed then self:publish() end
end

---Makes the lookups again from the fights: who is in a fight with whom, for the hits, whom each defender
---may fire at, for the law, and whom each ship in a fight fires at, for the weapons
---(`FactionManager:setDefences`).
function SelfDefenceSystem:publish()
    local fights, foes = {}, {}
    for _, fight in ipairs(self.list) do
        local by = fights[fight.attacker] or {}
        fights[fight.attacker] = by
        by[fight.victim] = fight
        for id in pairs(fight.defenders) do
            by[id] = by[id] or fight
            local set = foes[id] or {}
            foes[id] = set
            for weapon in pairs(fight.weapons) do set[weapon] = true end
        end
    end
    self.fights = fights
    self:workRelays()
    -- An attacker that fires back takes its targets without a defender's right to.
    local targets = foes
    for _, fight in ipairs(self.list) do
        if fight.answered then
            if targets == foes then
                targets = {}
                for id, set in pairs(foes) do targets[id] = set end
            end
            local set = {}
            for id in pairs(targets[fight.attacker] or {}) do set[id] = true end
            for id in pairs(fight.answered) do set[id] = true end
            targets[fight.attacker] = set
        end
    end
    -- No one fires at a ship under truce.
    if next(FactionManager.truces) ~= nil then
        local open = {}
        for id, set in pairs(targets) do
            open[id] = {}
            for other in pairs(set) do
                if not FactionManager:inTruce(other) then open[id][other] = true end
            end
        end
        targets = open
    end
    FactionManager:setDefences(foes, targets)
end

---The relays of the ships that call for help work at full power, those of the ones that did idle again.
function SelfDefenceSystem:workRelays()
    local calling = {}
    for _, fight in ipairs(self.list) do
        if fight.calls then calling[fight.victim] = true end
    end
    for id in pairs(calling) do
        local ship = not self.calling[id] and Registry:alive(id)
        if ship then CommsReach.use(ship, "help", true) end
    end
    for id in pairs(self.calling) do
        local ship = not calling[id] and Registry:alive(id)
        if ship then CommsReach.use(ship, "help", false) end
    end
    self.calling = calling
end

return SelfDefenceSystem()
