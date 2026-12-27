local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RaiderConfig = require("Config.Economy.RaiderConfig")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Construction = require("Modules.Construction.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")

-- Design: doc/script/factions.md ("The hold-up")

local function DormantShips() return require("Modules.Presence").DormantShips end
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---How raiders hold up an unarmed ship: its travel drive takes it away from them within seconds, so they need the
---guns to keep the drive from filling (`holds`). They go only for ships that those of them near can hold, take
---places round it, and strike together. Then they shoot to stop the drive, not to kill: at the shield, and past it
---only while the drive charges or runs. They fire in bursts, so that their damage is what the sum counts on.
---
---A ship that is virtual, far from the camera, has no drive to shoot at: there the same sum says whether they hold
---it.
---@class HoldUp
---@overload fun(self: HoldUp): HoldUp class internal
---@overload fun(): HoldUp class external
local HoldUp = Class("HoldUp", function(self)
    self:clear()
    DamageEvents:subscribe(function(victim, attacker, amount) self:onHit(victim, attacker, amount) end)
end)

---@class HeldUpShip
---@field since number When the first raider was beside it, economy seconds
---@field seenAt number When one was last
---@field struckAt number|nil When they struck
---@field countAt number When to look again whether enough are there
---@field rate number The damage a second of the raiders beside it (`rateBeside`), when last counted
---@field left number The damage they may still do now, since they struck
---@field reckonedAt number When that was
---@field pauses boolean Whether they wait for the next burst
---@field dealt number The damage they did since they struck
---@field paid boolean|nil Whether it gave up cargo: no one shoots at it then

---Forgets every hold-up, for a new world.
function HoldUp:clear()
    ---@type table<integer, HeldUpShip> Prey id -> how far its hold-up is
    self.ships = {}
    ---@type table<integer, table|false> Ship id -> its `ShipKindDefs` entry
    self.kinds = {}
    self.pruneAt = 0
end

---Drops, once in `pruneS`, what is past or gone: hold-ups of a while ago, the kinds of ships that are no
---more.
---@param now number Economy seconds
function HoldUp:prune(now)
    if now < self.pruneAt then return end
    self.pruneAt = now + RaiderConfig.pruneS
    for id, ship in pairs(self.ships) do
        if now - ship.seenAt > RaiderConfig.matesS then self.ships[id] = nil end
    end
    for id in pairs(self.kinds) do
        if not Registry:alive(id) then self.kinds[id] = nil end
    end
end

---Whether a raider holds its target up: an unarmed ship it is after, not one that shot at it nor a building depot.
---@param agent CombatAgentComponent
---@param target Entity|nil
---@return boolean
function HoldUp.isPrey(agent, target)
    return target ~= nil and agent.task == Enums.CombatTask.Raid and not agent.fights
        and target:get(ConstructComponents.WeaponControl) == nil and target:get(Construction.Depot) == nil
end

---The hull damage a second a raider deals to a ship, by the rates of fights far from the camera.
---@param raider Entity
---@param prey Entity
---@return number
function HoldUp:rateOf(raider, prey)
    local kind = self.kinds[raider.id]
    if kind == nil then
        kind = DormantShips():kindOf(raider) or false
        self.kinds[raider.id] = kind
    end
    return kind and DormantShips():rateAt(kind, prey) or 0
end

---How long a ship flies before its drive may charge, in seconds: out of the space round a station.
---@param prey Entity
---@return number seconds
---@return boolean docks Whether the station's hull is nearer, so that it runs for a port
local function exposureOf(prey)
    local way = TravelDriveSystem:wayFromStations(prey)
    if way <= 0 then return 0, false end
    local profile = ConstructComponents.FlightProfile.ProfileOf(prey)
    local station, gap = HoldUp.stationBy(prey)
    return way / profile.maxSpeed, station ~= nil and gap < way and DockingSystem:canTake(prey, station)
        and not FactionManager:isHostile(FactionManager:factionOf(prey), FactionManager:factionOf(station))
end

---The station whose hull is nearest to a ship.
---@param ship Entity
---@return Entity|nil station
---@return number gap To its hull, game units
function HoldUp.stationBy(ship)
    local at, best, least = EntityPosition.Get(ship), nil, math.huge
    for station in Registry:view(ConstructComponents.SpaceStation) do
        local component = station:get(PhysicsComponents.RigidBody)
        local body = component and component:getRigidBody()
        if body then
            local gap = at:distance(body:getPos()) - body:getBoundingRadius()
            if gap < least then best, least = station, gap end
        end
    end
    return best, least
end

---Where a ship chased near a station goes: into a port there, when that is nearer than the way out to where its
---drive runs.
---@param prey Entity
---@return Entity|nil station Nil when it flies out, or is in open space
function HoldUp.refugeOf(prey)
    local _, docks = exposureOf(prey)
    return docks and (HoldUp.stationBy(prey)) or nil
end

---Whether raiders who deal `rate` together keep a ship's drive from filling.
---@param prey Entity
---@param rate number Hull damage a second
---@return boolean
function HoldUp:holds(prey, rate)
    local drive = prey:get(ConstructComponents.TravelDrive)
    if not drive then return true end
    local strength = TravelDriveSystem:strengthOf(prey)
    if not strength then return false end
    local exposed, docks = exposureOf(prey)
    if docks then return false end
    local defense, cfg = prey:get(ConstructComponents.Defense), Config.game.travelDrive
    return TravelDriveMath.heldBy(rate, defense and defense:getCurrentShield() or 0, strength, cfg.shieldHitShare,
        cfg.chargeRequired, exposed)
end

---The raiders that would go for prey with this one: itself, and those of its faction near it that are free or
---after a ship too.
---@param raider Entity
---@param now number
---@return Entity[]
function HoldUp:company(raider, now)
    self:prune(now)
    local own, at = FactionManager:factionOf(raider), EntityPosition.Get(raider)
    local range, list = units(RaiderConfig.joinM), { raider }
    for other, agent in Registry:view(Factions.CombatAgent) do
        if other.id ~= raider.id and agent.task == Enums.CombatTask.Raid and not agent.over and not agent.fights
            and now >= (agent.cooldownUntil or 0) then
            local faction = FactionManager:factionOf(other)
            if own and faction and faction.id == own.id and at:distance(EntityPosition.Get(other)) <= range then
                list[#list + 1] = other
            end
        end
    end
    return list
end

---Whether a company holds a ship.
---@param company Entity[]
---@param prey Entity
---@return boolean
function HoldUp:canHold(company, prey)
    local rate = 0
    for _, raider in ipairs(company) do rate = rate + self:rateOf(raider, prey) end
    return self:holds(prey, rate)
end

---The ship a raider's company is after already, for it to join.
---@param company Entity[] Itself first
---@return Entity|nil
function HoldUp:preyOf(company)
    for i = 2, #company do
        local agent = company[i]:get(Factions.CombatAgent)
        local prey = Registry:alive(agent.target)
        if HoldUp.isPrey(agent, prey) then return prey end
    end
    return nil
end

---A raider's place beside its prey, in the prey's axes: behind it, each to another side.
---@param raider Entity
---@param prey Entity
---@return Vec3d
function HoldUp.placeBeside(raider, prey)
    local body = prey:get(PhysicsComponents.RigidBody):getRigidBody()
    local radius, angle = body:getBoundingRadius(), (raider.id % 1024) * 2.4
    local aside = radius + units(RaiderConfig.asideM)
    return Vec3d(math.cos(angle) * aside, math.sin(angle) * aside * 0.6, -radius - units(RaiderConfig.behindM))
end

---What a raider's guns fire at though it is unarmed, or nothing.
---@param raider Entity
---@param prey Entity|nil
function HoldUp.aim(raider, prey)
    local control = raider:get(ConstructComponents.WeaponControl)
    if control then control:setHeldUp(prey and prey.id or nil) end
end

---Whether a hit on a ship held up still serves to stop it: on its shield, and past that while its drive fills or
---runs. Not on one under truce, or nearly a wreck.
---@param prey Entity
---@return boolean
local function firesAt(prey)
    if FactionManager:inTruce(prey.id) then return false end
    local health = prey:get(CoreComponents.Health)
    if not health or health:getCurrentHealth() < RaiderConfig.spareHull * health:getMaxHealth() then return false end
    local drive, defense = prey:get(ConstructComponents.TravelDrive), prey:get(ConstructComponents.Defense)
    if not drive then return false end
    if defense and defense:getCurrentShield() > 0 then return true end
    local state = drive:getState()
    return state == "active" or (state == "charging" and drive:getChargeProgress() >= RaiderConfig.leaveCharge)
end

---A hit by one of its raiders on a ship held up counts against their burst.
---@param victim Entity
---@param attacker Entity|nil
---@param amount number
function HoldUp:onHit(victim, attacker, amount)
    if not attacker or not next(self.ships) then return end
    local prey = DamageEvents:rootOf(victim)
    local ship = prey and self.ships[prey.id]
    local agent = ship and ship.struckAt and attacker:get(Factions.CombatAgent)
    if agent and agent.target == prey.id and HoldUp.isPrey(agent, prey) then
        ship.left, ship.dealt = ship.left - amount, ship.dealt + amount
    end
end

---Whether the raiders beside a ship fire now. They have one budget of damage together: each beside it adds its rate,
---and any of them spends it, so that the others make up for one that turns or misses.
---@param ship HeldUpShip
---@param now number
---@return boolean
function HoldUp:bursts(ship, now)
    ship.left = math.min(ship.rate * RaiderConfig.saveS, ship.left + ship.rate * (now - ship.reckonedAt))
    ship.reckonedAt = now
    if ship.left <= 0 then
        ship.pauses = true
    elseif ship.left >= ship.rate * RaiderConfig.againS then
        ship.pauses = false
    end
    return not ship.pauses
end

---The damage a second of the raiders beside a ship.
---@param prey Entity
---@param range number Game units
---@return number
function HoldUp:rateBeside(prey, range)
    local rate, at = 0, EntityPosition.Get(prey)
    for raider, agent in Registry:view(Factions.CombatAgent) do
        if agent.target == prey.id and HoldUp.isPrey(agent, prey)
            and at:distance(EntityPosition.Get(raider)) <= range then
            rate = rate + self:rateOf(raider, prey)
        end
    end
    return rate
end

---One step of a raider beside its prey, or after it. Returns how the hold-up stands.
---@param raider Entity
---@param prey Entity
---@param range number How near is beside it, game units
---@param now number Economy seconds
---@return "waits"|"struck"|"escaped" state
function HoldUp:step(raider, prey, range, now)
    self:prune(now)
    local ship = self.ships[prey.id]
    if ship and (now - ship.seenAt > RaiderConfig.matesS or now < ship.seenAt) then
        self.ships[prey.id], ship = nil, nil
    end
    -- Far from the camera raiders hold a ship by the sum alone (`isHeld`), whatever its drive does.
    local drive = not DormantShips():isDormant(prey) and prey:get(ConstructComponents.TravelDrive)
    if ship and ship.struckAt and drive and drive:getState() == "active" and now - ship.seenAt > 1 then
        return "escaped"
    end
    if EntityPosition.Get(raider):distance(EntityPosition.Get(prey)) > range then
        HoldUp.aim(raider, nil)
        return "waits"
    end
    if not ship then
        ship = { since = now, seenAt = now, countAt = now, rate = 0, left = 0, reckonedAt = now, pauses = false,
            dealt = 0 }
        self.ships[prey.id] = ship
    end
    ship.seenAt = now
    if now >= ship.countAt then
        ship.countAt = now + 0.5
        ship.rate = self:rateBeside(prey, range)
        if not ship.struckAt and (now - ship.since >= RaiderConfig.matesS
            or (drive and drive:getState() == "charging") or self:holds(prey, ship.rate)) then
            ship.struckAt, ship.reckonedAt, ship.left = now, now, ship.rate * RaiderConfig.burstS
        end
    end
    local fires = ship.struckAt and self:bursts(ship, now) and not ship.paid and firesAt(prey)
    HoldUp.aim(raider, fires and prey or nil)
    return ship.struckAt and "struck" or "waits"
end

---A ship gave up cargo: the raiders cease fire.
---@param prey Entity
function HoldUp:pay(prey)
    local ship = self.ships[prey.id]
    if ship then ship.paid = true end
end

---Whether the raiders beside a ship have it for good, so that it gives up part of its cargo: its drive is all but
---empty or off, and they can hold it by the sum or have for `standS`; far from the camera, by the sum alone.
---@param prey Entity
---@param range number Game units
---@param now number
---@return boolean
function HoldUp:isHeld(prey, range, now)
    local drive = prey:get(ConstructComponents.TravelDrive)
    if not drive then return true end
    if DormantShips():isDormant(prey) then return self:holds(prey, self:rateBeside(prey, range)) end
    local state = drive:getState()
    if state == "active" or (state == "charging" and drive:getChargeProgress() >= RaiderConfig.heldCharge) then
        return false
    end
    local ship = self.ships[prey.id]
    return (ship ~= nil and ship.struckAt ~= nil and now - ship.struckAt >= RaiderConfig.standS)
        or self:holds(prey, self:rateBeside(prey, range))
end

return HoldUp()
