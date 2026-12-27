local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")

-- Design: doc/script/factions.md, doc/script/security.md

---How threatened each station is: a station's threat rises when a ship of its faction is hit within
---`radius` of it (by the damage over `damagePerThreat`) or raided there (by `raidThreat`; a raid
---farther out, on the lanes and fields between, is felt at the faction's nearest station), and halves
---every `halfLifeS`. The job board posts security jobs at the threatened stations, paid by them.
---
---Danger is also kept where the incidents happen, stations or not: each incident adds its threat to
---the **hotspot** within `hotspotRadius` of it (or starts one there), which remembers the faction hurt
---and its attackers (where and when each was last seen) and halves like a station's threat; it goes
---below `hotspotFloor`, and an attacker seen no more for `attackerMemoryS` is forgotten.
---@class ThreatSystem
local ThreatSystem = Class("ThreatSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function ThreatSystem:registerVars()
    self.profiler = QuickProfiler("ThreatSystem", false, false)
    self.radius = ScaleConfig:toGameUnits(150e3, "starSystem")
    self.damagePerThreat = 100
    self.raidThreat = 3
    self.halfLifeS = 180
    ---@type table<integer, number> Station id -> threat
    self.threat = {}
    self.hotspotRadius = ScaleConfig:toGameUnits(100e3, "starSystem")
    self.hotspotFloor = 0.2
    self.attackerMemoryS = 120
    ---@type DangerHotspot[]
    self.hotspots = {}
    -- Hotspot ids count down from -1, so they never meet an entity's id among the places of the jobs.
    self.lastHotspotId = 0
end

---Forgets every station's threat and the danger hotspots, for a new world.
function ThreatSystem:clear()
    self.threat = {}
    self.hotspots = {}
end

function ThreatSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker, amount)
        self:onIncident(victim, amount / self.damagePerThreat, false, attacker)
    end)
end

---@param e EventData
function ThreatSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    local keep = 0.5 ^ (dt / self.halfLifeS)
    for id, threat in pairs(self.threat) do
        threat = threat * keep
        self.threat[id] = threat > 0.01 and threat or nil
    end
    local now = self:now()
    for i = #self.hotspots, 1, -1 do
        local spot = self.hotspots[i]
        spot.danger = spot.danger * keep
        for id, seen in pairs(spot.attackers) do
            if now - seen.at > self.attackerMemoryS or not Registry:hasEntity(Entity(id)) then spot.attackers[id] = nil end
        end
        if spot.danger < self.hotspotFloor then table.remove(self.hotspots, i) end
    end
end

---@return number Simulated seconds
function ThreatSystem:now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---@class DangerHotspot A place of incidents
---@field id integer Negative
---@field x number
---@field y number
---@field z number Where, the danger-weighted middle of its incidents
---@field danger number
---@field faction Entity|nil The faction its incidents hurt: the first's, kept while the hotspot lasts
---@field payer Entity|nil Who pays for its security: the owner of the first ship hurt (a faction's
---leader holds its treasury), else the faction; kept while it exists
---@field attackers table<integer, { x: number, y: number, z: number, at: number }> Attacker id -> where and when last seen
---@field incidents integer

---The number a hotspot goes by where it is shown: its id counts down, this one up.
---@param id integer
---@return integer
function ThreatSystem.numberOf(id)
    return -id
end

---Adds an incident's danger at a point to its hotspot, or starts one.
---@param at Position
---@param amount number
---@param faction Entity|nil
---@param attacker Entity|nil
---@param victim Entity|nil
function ThreatSystem:addDanger(at, amount, faction, attacker, victim)
    local spot, best = nil, self.hotspotRadius * self.hotspotRadius
    for _, candidate in ipairs(self.hotspots) do
        local dx, dy, dz = candidate.x - at.x, candidate.y - at.y, candidate.z - at.z
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 <= best then spot, best = candidate, d2 end
    end
    if not spot then
        self.lastHotspotId = self.lastHotspotId - 1
        spot = { id = self.lastHotspotId, x = at.x, y = at.y, z = at.z, danger = 0, attackers = {}, incidents = 0 }
        self.hotspots[#self.hotspots + 1] = spot
    else
        -- It drifts toward where the incidents are, by their weight.
        local w = amount / (spot.danger + amount)
        spot.x, spot.y, spot.z = spot.x + (at.x - spot.x) * w, spot.y + (at.y - spot.y) * w, spot.z + (at.z - spot.z) * w
    end
    spot.danger = spot.danger + amount
    spot.incidents = spot.incidents + 1
    -- The hotspot is the hurt faction's: a later incident there (its defenders' hits on a raider
    -- are not incidents at all) doesn't hand its security to another.
    if not spot.faction or not Registry:hasEntity(spot.faction) then spot.faction = faction end
    if not spot.payer or not Registry:hasEntity(spot.payer) then
        local ownership = victim and victim:get(Economy.Ownership)
        local owner = ownership and ownership:getOwner()
        owner = owner and (rawtype(owner) == "number" and Entity(owner) or owner)
        spot.payer = (owner and Registry:hasEntity(owner) and owner) or faction
    end
    -- Only those hostile to the victim are the hotspot's attackers.
    local rbCmp = attacker and Registry:hasEntity(attacker)
        and FactionManager:isHostile(FactionManager:factionOf(attacker), faction)
        and attacker:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then
        local p = body:getPos()
        spot.attackers[attacker.id] = { x = p.x, y = p.y, z = p.z, at = self:now() }
    end
end

---@return DangerHotspot[]
function ThreatSystem:getHotspots()
    return self.hotspots
end

---@param id integer
---@return DangerHotspot|nil
function ThreatSystem:getHotspot(id)
    for _, spot in ipairs(self.hotspots) do
        if spot.id == id then return spot end
    end
    return nil
end

---The attacker of the hotspot seen last, and when.
---@param spot DangerHotspot
---@return table|nil seen { x, y, z, at }
function ThreatSystem:lastAttacker(spot)
    local last = nil
    for _, seen in pairs(spot.attackers) do
        if not last or seen.at > last.at then last = seen end
    end
    return last
end

---The danger at a point: the hotspots' within `hotspotRadius` of it (Command's Threat mode rings the
---assets in danger).
---@param at Position
---@return number
function ThreatSystem:dangerAt(at)
    local total, r2 = 0, self.hotspotRadius * self.hotspotRadius
    for _, spot in ipairs(self.hotspots) do
        local dx, dy, dz = spot.x - at.x, spot.y - at.y, spot.z - at.z
        if dx * dx + dy * dy + dz * dz <= r2 then total = total + spot.danger end
    end
    return total
end

---The danger of the hotspots a straight flight from `a` to `b` passes within `hotspotRadius` of.
---@param a Position
---@param b Position
---@return number
function ThreatSystem:dangerAlong(a, b)
    local total, r2 = 0, self.hotspotRadius * self.hotspotRadius
    local ux, uy, uz = b.x - a.x, b.y - a.y, b.z - a.z
    local length2 = ux * ux + uy * uy + uz * uz
    for _, spot in ipairs(self.hotspots) do
        local px, py, pz = spot.x - a.x, spot.y - a.y, spot.z - a.z
        local t = length2 > 0 and math.max(0, math.min(1, (px * ux + py * uy + pz * uz) / length2)) or 0
        local dx, dy, dz = px - ux * t, py - uy * t, pz - uz * t
        if dx * dx + dy * dy + dz * dz <= r2 then total = total + spot.danger end
    end
    return total
end

---Raises the threat of the stations of the victim's faction near it.
---@param victim Entity
---@param amount number Threat to add
---@param nearestOtherwise boolean|nil With no station of the faction within `radius`, the nearest one feels it
---@param attacker Entity|nil Who struck
function ThreatSystem:onIncident(victim, amount, nearestOtherwise, attacker)
    local faction = FactionManager:factionOf(victim)
    local rbCmp = victim:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    -- A raider being shot at is no danger to anyone: marauders get no hotspots, nor security.
    if not faction or not body or amount <= 0 or FactionManager:isMarauders(faction) then return end
    local at = body:getPos()
    self:addDanger(at, amount, faction, attacker, victim)
    local felt, nearest, nearestDist = false, nil, math.huge
    for station in Registry:view(Economy.Marketplace) do
        local stationBody = station:get(PhysicsComponents.RigidBody) and station:get(PhysicsComponents.RigidBody):getRigidBody()
        if stationBody and FactionManager:factionOf(station) == faction then
            local p = stationBody:getPos()
            local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist <= self.radius then
                self.threat[station.id] = (self.threat[station.id] or 0) + amount
                felt = true
            elseif dist < nearestDist then
                nearest, nearestDist = station, dist
            end
        end
    end
    if not felt and nearestOtherwise and nearest then
        self.threat[nearest.id] = (self.threat[nearest.id] or 0) + amount
    end
end

---A raid on the victim: its faction's stations near it feel it, or else its nearest. An independent's station feels its
---own.
---@param victim Entity
---@param raider Entity|nil
function ThreatSystem:reportRaid(victim, raider)
    if not FactionManager:factionOf(victim) and victim:get(Economy.Marketplace) then
        self.threat[victim.id] = (self.threat[victim.id] or 0) + self.raidThreat
        return
    end
    self:onIncident(victim, self.raidThreat, true, raider)
end

---@param station Entity
---@return number threat
function ThreatSystem:threatOf(station)
    return self.threat[station.id] or 0
end

return ThreatSystem()
