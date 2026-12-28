local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local PhysicsComponents = require("Modules.Physics.Components")
local DroneComponents = require("Modules.Drones.Components")
local DroneKinds = require("Shared.Definitions.DroneKindDefs")
local BattleSides = require("Shared.Combat.BattleSides")
local CombatPower = require("Shared.Combat.CombatPower")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local SimClock = require("Shared.Helpers.SimClock")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/battles.md

---The battles of the system the player is in, found in what the ships do: armed ships that hunt or shoot at
---each other in one place are one fight, whichever fleets they came with. A fight is a **battle** from
---`minShips` ships with `minSide` on each of its two main sides, and stays one until nobody has fought
---for `calmS`. Sides come from who fights whom (`BattleSides`), their strengths from
---what the ships can do now (`CombatPower`).
---
---It tells all there is; what the player knows of it is `BattleReports`'. It gives no ship an order.
---Battles are not saved: a loaded fight is found again.
---
---Cost: a look at every fighting ship's target every `tickS`, `lookPerFrame` ships a frame, and the rest
---only for ships in a fight. A ship's weapons are added up once.
---@class BattleSystem
---@overload fun(self: BattleSystem): BattleSystem class internal
---@overload fun(): BattleSystem class external
local BattleSystem = Class("BattleSystem", function(self)
    local config = Config.game.battles
    self.config = config
    self.profiler = QuickProfiler("BattleSystem", false, false)
    self.engageRange = ScaleConfig:toGameUnits(config.engageM, "starSystem")
    self.joinRange = ScaleConfig:toGameUnits(config.joinM, "starSystem")
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onLost(e.ship) end)
    WorldEvents:subscribe("StationLost", function(e) self:onLost(e.station) end)
end)

---@class BattleSide
---@field teams table<string|integer, boolean> Whom its ships fly for: a faction's id (the liege's, for a
---vassal), "player", or a lone ship
---@field team string|integer Its strongest team, which it is named after
---@field faction Entity|nil That team's faction
---@field ids integer[] Its ships in the fight
---@field strength number
---@field arriving integer Armed ships on their way
---@field arrivingStrength number
---@field lost integer Ships it lost
---@field lostStrength number
---@field fallen integer[] And their ids

---@class Battle
---@field id integer
---@field sides BattleSide[] The two main sides first
---@field x number
---@field y number
---@field z number
---@field radius number
---@field since number Sim seconds
---@field foughtAt number When someone fought last
---@field balance number The first side's part of the balance (`CombatPower.balance`)
---@field change number What that changed by in the last `trendS`
---@field standing integer `CombatPower.standing`, for the first side

---Forgets every battle, for a new world.
function BattleSystem:clear()
    ---@type Battle[]
    self.battles = {}
    self.lastId = 0
    ---@type table<integer, table<integer, number>> Attacker id -> victim id -> when it hit it last
    self.hits = {}
    ---@type table<integer, table> Ship id -> what is known of it while it is in a fight
    self.known = {}
    self.untilTick = 0
    -- Ships not known before whose weapons were added up in this frame.
    self.newcomers = 0
    ---@type BattleLook|nil The look under way
    self.current = nil
    -- Counts the looks begun, and those done, for who shows the battles.
    self.stamp, self.version = 0, 0
end

---@return Battle[]
function BattleSystem:getBattles() return self.battles end

---@param id integer
---@return Battle|nil
function BattleSystem:getBattle(id)
    for _, battle in ipairs(self.battles) do
        if battle.id == id then return battle end
    end
    return nil
end

---@param victim Entity
---@param attacker Entity|nil
function BattleSystem:onHit(victim, attacker)
    if not attacker or attacker.id == victim.id then return end
    local hits = self.hits[attacker.id]
    if not hits then
        hits = {}
        self.hits[attacker.id] = hits
    end
    hits[victim.id] = SimClock:now()
end

---Whether one entity hit another of late (within `hitS`).
---@param attackerId integer
---@param victimId integer
---@return boolean
function BattleSystem:hasHit(attackerId, victimId)
    local hits = self.hits[attackerId]
    local at = hits and hits[victimId]
    return at ~= nil and SimClock:now() - at <= self.config.hitS
end

---@param ship Entity
function BattleSystem:onLost(ship)
    local known = self.known[ship.id]
    local side = known and known.side
    if side then
        side.lost, side.lostStrength = side.lost + 1, side.lostStrength + known.strength
        side.fallen[#side.fallen + 1] = ship.id
    end
    self.known[ship.id] = nil
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    local component = entity:get(PhysicsComponents.RigidBody)
    local body = component and component:getRigidBody()
    return body and body:getPos() or nil
end

---Whom an entity flies for: the player, its faction (a vassal's liege), or itself.
---@param entity Entity
---@return string|integer team, Entity|nil faction
local function teamOf(entity)
    if Reputation:isPlayersOwn(entity) then return "player", FactionManager:factionOf(entity) end
    local faction = FactionManager:factionOf(entity)
    if not faction then return "ship" .. entity.id, nil end
    for _ = 1, 4 do
        local liege = FactionManager:liegeOf(faction)
        if not liege then break end
        faction = liege
    end
    return faction.id, faction
end

---The damage a second an entity's turrets deal when every shot hits, the part of it from its light guns
---(`LightGuns`), and the strongest of those.
---@param entity Entity
---@return number rate, number light, LightGun|nil lightGun
function BattleSystem.weaponRate(entity)
    local LightGuns = require("Shared.Combat.LightGuns")
    local WeaponResolver = require("Shared.Content.WeaponResolver")
    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
    local rate, light, lightGun, children = 0, 0, nil, entity:get(CoreComponents.Children)
    if not children then return 0, 0 end
    for child in children:iterChildren() do
        local turret = Registry:hasEntity(child) and child:get(ConstructComponents.Turret)
        if turret then
            local weapon = WeaponResolver:resolve({ weaponId = turret.weaponId, weaponRef = turret.weaponRef })
            if weapon then
                local each = CombatPower.weaponRate(weapon, WeaponRegistry:getDamagePerSecond(weapon))
                local gun = LightGuns.gunOf(weapon, turret.mountRole)
                rate = rate + each
                if gun then
                    light = light + each
                    if not lightGun or gun.rate > lightGun.rate then lightGun = gun end
                end
            end
        end
    end
    return rate, light, lightGun
end

---How much an entity can still take (`CombatPower.staying`), and its hull with its armor and its shield now; nil for
---one without a hull, or destroyed.
---@param entity Entity
---@return number|nil staying, number|nil hull, number|nil shield
function BattleSystem.stayingOf(entity)
    local health, defense = entity:get(CoreComponents.Health), entity:get(ConstructComponents.Defense)
    if not health or health:isDestroyed() then return nil end
    local hull, armor = health:getCurrentHealth(), defense and defense:getArmor() or 0
    local shield = defense and defense:getCurrentShield() or 0
    return CombatPower.staying(hull, shield, defense and defense:getShieldRegen(), armor), hull + armor, shield
end

---What a carrier's drones add in a fight, those aboard and those out: the damage their guns deal a second,
---and the hulls that draw fire off it. Nothing without drones that fight.
---@param entity Entity
---@return number rate, number staying
function BattleSystem.dronesOf(entity)
    local bay = entity:get(DroneComponents.DroneBay)
    local kind = bay and DroneKinds[bay.kind]
    if not (kind and kind.armament) then return 0, 0 end
    local count = bay.aboard + #bay.out
    if count == 0 then return 0, 0 end
    local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
    local generation = require("Modules.Drones.Systems.DroneSystem").generationFor(entity)
    local weapon = require("Shared.Content.WeaponResolver")
        :resolve({ weaponId = ArmamentRecipes.droneWeapon({ generation = generation }) })
    local each = weapon and CombatPower.weaponRate(weapon, WeaponRegistry:getDamagePerSecond(weapon)) or 0
    return count * kind.guns * each, count * kind.hullHealth
end

---The share of the shots at an entity that hit it (`CombatPower.hitOn`).
---@param entity Entity
---@param size string Its size class
---@return number
function BattleSystem.hitOn(entity, size)
    local cfg, rb = Config.game.battles, entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    return CombatPower.hitOn(size, body and ScaleConfig:toRealMeters(body:getBoundingRadius(), "starSystem"),
        cfg.hitBySize, cfg.hitNarrow)
end

---What is known of an armed ship in a fight, its state as of now; nil for one that can't fight.
---@param entity Entity|nil
---@return table|nil
function BattleSystem:look(entity)
    if not entity or not entity:get(ConstructComponents.WeaponControl) then return nil end
    local staying, hull, shield = BattleSystem.stayingOf(entity)
    local at = positionOf(entity)
    if not staying or not at then return nil end
    local known = self.known[entity.id]
    if not known then
        local targetable = entity:get(ConstructComponents.Targetable)
        local rate, light, lightGun = BattleSystem.weaponRate(entity)
        known = { id = entity.id, entity = entity, gunRate = rate, light = light, lightGun = lightGun, strength = 0,
            size = targetable and targetable:getSizeClass() or "small" }
        known.hit = BattleSystem.hitOn(entity, known.size)
        self.known[entity.id] = known
        self.newcomers = self.newcomers + 1
    end
    if known.lookedAt == self.stamp then return known end
    known.lookedAt = self.stamp
    known.team, known.faction = teamOf(entity)
    local droneRate, droneStaying = BattleSystem.dronesOf(entity)
    known.rate = known.gunRate + droneRate
    known.staying, known.hull, known.shield = staying + droneStaying, hull, shield
    known.x, known.y, known.z = at.x, at.y, at.z
    return known
end

---@class BattleLook A look at all fighting ships, spread over frames
---@field agents table[] Ship and its `CombatAgent`, in turn
---@field at integer How far it is
---@field ships table<integer, table> The ships in a fight, by id
---@field duels integer[][] Who fights whom, by id
---@field coming { ship: table, target: integer }[] Who is on the way to whom

---@param look BattleLook
---@param a table
---@param b table
---@param now number
local function fight(look, a, b, now)
    look.ships[a.id], look.ships[b.id] = a, b
    a.foughtAt, b.foughtAt = now, now
    look.duels[#look.duels + 1] = { a.id, b.id }
end

---Starts a look: the ships that fight for someone, to be gone through a part a frame.
---@return BattleLook
function BattleSystem:startLook()
    self.stamp = self.stamp + 1
    local agents = {}
    for ship, agent in Registry:view(Factions.CombatAgent) do
        if agent.target then agents[#agents + 1] = { ship, agent } end
    end
    return { agents = agents, at = 0, ships = {}, duels = {}, coming = {} }
end

---Goes on with a look, `lookPerFrame` ships, or fewer once `newPerFrame` of them and their targets had their weapons
---added up. Returns whether it is through.
---@param look BattleLook
---@param now number
---@return boolean
function BattleSystem:goOn(look, now)
    local range2, last = self.engageRange * self.engageRange, look.at + self.config.lookPerFrame
    self.newcomers = 0
    while look.at < #look.agents and look.at < last and self.newcomers < self.config.newPerFrame do
        look.at = look.at + 1
        local ship, agent = look.agents[look.at][1], look.agents[look.at][2]
        local target = Registry:alive(ship) and agent.target and Registry:alive(agent.target)
        -- A raider's unarmed prey is no enemy in a battle.
        if target and target:get(ConstructComponents.WeaponControl) then
            local a, b = self:look(ship), self:look(target)
            if a and b and a.team ~= b.team then
                if (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 <= range2 then
                    fight(look, a, b, now)
                else
                    look.coming[#look.coming + 1] = { ship = a, target = b.id }
                end
            end
        end
    end
    return look.at >= #look.agents
end

---Adds the hits of late to a look, and puts it in order.
---@param look BattleLook
---@param now number
function BattleSystem:addHits(look, now)
    for attackerId, victims in pairs(self.hits) do
        local attacker = Registry:alive(attackerId)
        for victimId, at in pairs(victims) do
            if now - at > self.config.hitS or not attacker then
                victims[victimId] = nil
            else
                local a, b = self:look(attacker), self:look(Registry:alive(victimId))
                if a and b and a.team ~= b.team then fight(look, a, b, now) end
            end
        end
        if not next(victims) then self.hits[attackerId] = nil end
    end
    table.sort(look.duels, function(p, q)
        if p[1] ~= q[1] then return p[1] < q[1] end
        return p[2] < q[2]
    end)
    table.sort(look.coming, function(p, q) return p.ship.id < q.ship.id end)
end

---Whether two teams are at each other's throats, whether or not they shoot now.
---@param a string|integer
---@param b string|integer
---@return boolean
local function hostileTeams(a, b)
    local function factionOf(team)
        if type(team) == "number" then return Registry:alive(team), true end
        return nil, team == "player"
    end
    local one, known = factionOf(a)
    local two, alsoKnown = factionOf(b)
    if not known or not alsoKnown then return false end
    if one and two then return FactionManager:isHostile(one, two) end
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    return ship ~= nil and (one or two) ~= nil and FactionManager:engages(one or two, ship)
end

---The battle a group of ships is: the one most of them were in, not taken by another group yet.
---@param group BattleGroup
---@param taken table<integer, boolean>
---@return Battle|nil
function BattleSystem:battleOf(group, taken)
    local votes, best = {}, nil
    for _, ship in ipairs(group.ships) do
        local battle = ship.battle
        if battle and not taken[battle.id] and self:getBattle(battle.id) then
            votes[battle] = (votes[battle] or 0) + 1
            if not best or votes[battle] > votes[best]
                or (votes[battle] == votes[best] and battle.id < best.id) then best = battle end
        end
    end
    return best
end

---The sides of a battle, from the group's: a side keeps its losses and its place while one of its teams is
---still on it.
---@param battle Battle
---@param group BattleGroup
function BattleSystem:setSides(battle, group)
    local old, sides, used = battle.sides, {}, {}
    for _, teams in ipairs(group.sides) do
        local side
        for _, candidate in ipairs(old) do
            for _, team in ipairs(teams) do
                if candidate.teams[team] and not used[candidate] then side = side or candidate end
            end
        end
        side = side or { lost = 0, lostStrength = 0, fallen = {} }
        used[side] = true
        side.teams, side.ids, side.ships = {}, {}, {}
        for _, team in ipairs(teams) do side.teams[team] = true end
        sides[#sides + 1] = side
    end
    -- The first side stays the first.
    if #sides >= 2 and old[1] and sides[2] == old[1] then sides[1], sides[2] = sides[2], sides[1] end
    battle.sides = sides
end

---@param battle Battle
---@param team string|integer
---@return BattleSide|nil
local function sideOf(battle, team)
    for _, side in ipairs(battle.sides) do
        if side.teams[team] then return side end
    end
    return nil
end

---Adds up a battle whose sides hold their ships: strengths, names, where it is and how it stands.
---@param battle Battle
---@param now number
function BattleSystem:addUp(battle, now)
    local hitBySize = self.config.hitBySize
    local x, y, z, n = 0, 0, 0, 0
    for i, side in ipairs(battle.sides) do
        local enemies = {}
        for j, other in ipairs(battle.sides) do
            if i ~= j then for _, ship in ipairs(other.ships) do enemies[#enemies + 1] = ship end end
        end
        -- The enemies are the same for each of its ships: what share of its shots lands is reckoned once.
        local shares, alone = {}, {}
        side.strength = CombatPower.strength(side.ships, enemies, hitBySize, shares)
        local byTeam = {}
        for _, ship in ipairs(side.ships) do
            alone[1] = ship
            ship.strength = CombatPower.strength(alone, enemies, hitBySize, shares)
            ship.side, ship.battle = side, battle
            side.ids[#side.ids + 1] = ship.id
            byTeam[ship.team] = (byTeam[ship.team] or 0) + ship.strength
            if not side.team or not side.teams[side.team] or byTeam[ship.team] > (byTeam[side.team] or 0) then
                side.team = ship.team
            end
            if side.team == ship.team then side.faction = ship.faction end
            x, y, z, n = x + ship.x, y + ship.y, z + ship.z, n + 1
        end
        side.arriving, side.arrivingStrength = 0, 0
    end
    if n > 0 then battle.x, battle.y, battle.z = x / n, y / n, z / n end
    local far = 0
    for _, side in ipairs(battle.sides) do
        for _, ship in ipairs(side.ships) do
            far = math.max(far, (ship.x - battle.x) ^ 2 + (ship.y - battle.y) ^ 2 + (ship.z - battle.z) ^ 2)
        end
    end
    battle.radius = math.sqrt(far)
    local one, two = battle.sides[1], battle.sides[2]
    battle.balance = CombatPower.balance(one and one.strength or 0, two and two.strength or 0)
    local track = battle.track
    track[#track + 1] = { at = now, balance = battle.balance }
    while #track > 1 and now - track[1].at > self.config.trendS do table.remove(track, 1) end
    battle.change = battle.balance - track[1].balance
    battle.standing = CombatPower.standing(battle.balance, battle.change)
end

---Whether a group is large enough to be a battle.
---@param group BattleGroup
---@param counts table<string|integer, integer> Its ships by team
---@return boolean
function BattleSystem:isBattle(group, counts)
    if #group.ships < self.config.minShips or #group.sides < 2 then return false end
    for i = 1, 2 do
        local n = 0
        for _, team in ipairs(group.sides[i]) do n = n + (counts[team] or 0) end
        if n < self.config.minSide then return false end
    end
    return true
end

---Finds the battles from a finished look.
---@param look BattleLook
---@param now number
function BattleSystem:update(look, now)
    self:addHits(look, now)
    local ships, duels, coming = look.ships, look.duels, look.coming
    local taken = {}
    for _, group in ipairs(BattleSides.groups(ships, duels, hostileTeams, self.joinRange)) do
        local battle, begun = self:battleOf(group, taken), false
        if not battle then
            local counts = {}
            for _, ship in ipairs(group.ships) do counts[ship.team] = (counts[ship.team] or 0) + 1 end
            if self:isBattle(group, counts) then
                self.lastId, begun = self.lastId + 1, true
                battle = { id = self.lastId, sides = {}, since = now, track = {}, x = 0, y = 0, z = 0, radius = 0 }
                self.battles[#self.battles + 1] = battle
            end
        end
        if battle then
            taken[battle.id], battle.foughtAt = true, now
            self:setSides(battle, group)
            for _, ship in ipairs(group.ships) do
                local side = sideOf(battle, ship.team)
                if side then side.ships[#side.ships + 1] = ship end
            end
            self:rest(battle, ships, now)
            self:addUp(battle, now)
            if begun then WorldEvents:report("BattleBegun", { battle = battle }) end
        end
    end
    self:arrivals(coming)
    self:endBattles(taken, now)
    -- Ships in no fight any more are forgotten.
    for id, known in pairs(self.known) do
        if known.lookedAt ~= self.stamp and now - (known.foughtAt or -math.huge) > self.config.calmS then
            self.known[id] = nil
        end
    end
    self.version = self.version + 1
end

---Ships of a battle that have no one to shoot at this moment still belong to it.
---@param battle Battle
---@param fighting table<integer, table>
---@param now number
function BattleSystem:rest(battle, fighting, now)
    local resting = {}
    for id, known in pairs(self.known) do
        if known.battle == battle and not fighting[id] and now - known.foughtAt <= self.config.calmS then
            resting[#resting + 1] = id
        end
    end
    table.sort(resting)
    for _, id in ipairs(resting) do
        local entity = Registry:alive(id)
        local health = entity and entity:get(CoreComponents.Health)
        if health and health:isDestroyed() then
            -- A destroyed hull stays while its death effects play: its loss is counted now, as it leaves the
            -- battle, since `ShipLost` finds it no more.
            self:onLost(entity)
        else
            local ship = self:look(entity)
            local side = ship and sideOf(battle, ship.team)
            local near = ship and (ship.x - battle.x) ^ 2 + (ship.y - battle.y) ^ 2 + (ship.z - battle.z) ^ 2
                <= (battle.radius + self.joinRange) ^ 2
            if side and near then side.ships[#side.ships + 1] = ship else self.known[id] = nil end
        end
    end
end

---Counts the ships on their way to a battle, on the side they will fight for.
---@param coming table[]
function BattleSystem:arrivals(coming)
    for _, c in ipairs(coming) do
        local target = self.known[c.target]
        local battle = target and target.battle and self:getBattle(target.battle.id)
        local side = battle and target.lookedAt == self.stamp and c.ship.battle ~= battle
            and (sideOf(battle, c.ship.team) or (target.side == battle.sides[1] and battle.sides[2]) or battle.sides[1])
        if side and side ~= target.side then
            side.arriving = side.arriving + 1
            side.arrivingStrength = side.arrivingStrength
                + CombatPower.strength({ c.ship }, target.side.ships, self.config.hitBySize)
        end
    end
end

---Ends the battles in which nobody has fought for `calmS`. The main side left when the other is gone has won.
---@param going table<integer, boolean> The battles somebody fights in now
---@param now number
function BattleSystem:endBattles(going, now)
    for i = #self.battles, 1, -1 do
        local battle = self.battles[i]
        if not going[battle.id] and now - battle.foughtAt > self.config.calmS then
            table.remove(self.battles, i)
            ---Whether a side has a ship left.
            local function stands(side)
                for _, id in ipairs(side.ids) do
                    if Registry:alive(id) then return true end
                end
                return false
            end
            local one, two = battle.sides[1], battle.sides[2]
            local first, second = one ~= nil and stands(one), two ~= nil and stands(two)
            local winner = first ~= second and (first and one or two) or nil
            for _, known in pairs(self.known) do
                if known.battle == battle then known.battle, known.side = nil, nil end
            end
            WorldEvents:report("BattleEnded", { battle = battle, winner = winner })
        end
    end
end

---@param e EventData
function BattleSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if not self.current and self.untilTick > 0 then return end
    self.profiler:start()
    local now = SimClock:now()
    if not self.current then
        self.untilTick, self.current = self.config.tickS, self:startLook()
    elseif self:goOn(self.current, now) then
        local look = self.current
        self.current = nil
        self:update(look, now)
    end
    self.profiler:stop()
end

return BattleSystem()
