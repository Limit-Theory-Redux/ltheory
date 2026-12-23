---Projectile movement, guidance, collision, damage, lifetime.
---
---Runs after WeaponSystem:update in the tick order owned by the host
---state's Sim handler (see AIWeaponSystem.lua header).
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local LightManager = require("Modules.Rendering.Managers.LightManager")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")
local Units = require("Shared.Units")
local TurretHitModel = require("Modules.Constructs.Systems.TurretHitModel")
local WeaponClassData = require("Shared.Data.WeaponClassData")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ConstructComponents = nil
local function getConstructComponents()
    if not ConstructComponents then
        ConstructComponents = require("Modules.Constructs.Components")
    end
    return ConstructComponents
end

---@type ProfessionTracks|false|nil
local cachedProfessionTracks = nil
---@type string|nil
local cachedPlayerTeam = nil

---@param sourceShip Entity|nil
---@return number
local function playerVanguardDamageMult(sourceShip)
    if not sourceShip or not sourceShip.get then return 1.0 end
    local targetable = sourceShip:get(getConstructComponents().Targetable)
    if not targetable or not targetable.getTeam then return 1.0 end
    if cachedPlayerTeam == nil then
        local okF, Factions = pcall(require, "Modules.NPC.Factions")
        cachedPlayerTeam = (okF and Factions and Factions.Player) or "player"
    end
    if targetable:getTeam() ~= cachedPlayerTeam then return 1.0 end
    if cachedProfessionTracks == nil then
        local okP, ProfessionTracks = pcall(require, "Modules.Progression.ProfessionTracks")
        cachedProfessionTracks = (okP and ProfessionTracks and ProfessionTracks.multiplier) and ProfessionTracks or false
    end
    if cachedProfessionTracks then
        return cachedProfessionTracks:multiplier("vanguard")
    end
    return 1.0
end

---@class (exact) ProjectileLight
---@field color Vec3f
---@field pos Position
---@field radius? number
---@field intensity? number

---@class (exact) ProjectileShotConfig
---@field source Entity|nil
---@field sourceShip Entity|nil
---@field position Position|Vec3f|nil
---@field velocity Vec3f|nil
---@field damage? number
---@field lifetime? number
---@field guidance? ProjectileGuidance|nil
---@field targetBody? RigidBody|nil
---@field targetEntity? Entity|nil
---@field visual? ProjectileVisual|nil
---@field mountId? string
---@field weaponId? integer|nil
---@field range? number
---@field shotSerial? integer
---@field effect? Pulse
---@field shaderKey? string|nil

---@class (exact) PointDefenseDefender
---@field key integer|string
---@field entity Entity|nil
---@field mountCount integer
---@field rangeGU number
---@field cooldowns number[]
---@field vigil boolean|nil a Gargoyle nearly at rest: it shoots down what is meant for others too
---@field _pdGen integer

---@class (exact) ProjectileContact
---@field entity Entity|nil
---@field position Position|nil
---@field radius number
---@field health HealthComponent|nil

---@class (exact) ProjectileSystem
---@field shots WeaponProjectile[]
---@field lights ProjectileLight[]
---@field shotField ShotField|nil
---@field shotOf table<integer, WeaponProjectile>
---@field activeShotCount integer
---@field contacts ProjectileContact[]
---@field contactById table<integer, ProjectileContact>
---@field _ownedContactById table<integer, ProjectileContact>
---@field _contactPool ProjectileContact[]
---@field _contactKeys integer[]
---@field _contactCount integer
---@field _contactKeyCount integer
---@field pdDefenders table<integer|string, PointDefenseDefender>
---@field pdDefenderList PointDefenseDefender[]
---@field _pdDefenderNext PointDefenseDefender[]
---@field pdDefenderCount integer
---@field _pdGen integer
---@field pdCooldowns table<integer|string, number[]>
---@field guidedShots WeaponProjectile[]
---@field guidedShotCount integer
---@field guidedByTarget table<integer|string, WeaponProjectile[]>
---@field _guidedBucketKeys (integer|string)[]
---@field _guidedBucketKeyCount integer
---@field untargetedGuided WeaponProjectile[]
---@field _pdInterceptRecords WeaponProjectile[]
---@field _pdInterceptX number[]
---@field _pdInterceptY number[]
---@field _pdInterceptZ number[]
---@field PD_CONFIG { rangeGU: number, cooldown: number, interceptChance: number }
---@field impactDiagCount integer|nil
---@field impactSerial integer|nil
---@overload fun(): ProjectileSystem
local ProjectileSystem = Class("ProjectileSystem", function(self)
    self.shots = {}
    self.lights = {}
    self.activeShotCount = 0
    self.contacts = {}
    local byId = {} ---@type table<integer, ProjectileContact>
    self.contactById = byId
    self._ownedContactById = byId
    self._contactPool = {}
    self._contactKeys = {}
    self._contactCount = 0
    self._contactKeyCount = 0
    self.pdDefenders = {}
    self.pdDefenderList = {}
    self._pdDefenderNext = {}
    self.pdDefenderCount = 0
    self._pdGen = 0
    self.pdCooldowns = {}
    self.guidedShots = {}
    self.guidedShotCount = 0
    self.guidedByTarget = {}
    self._guidedBucketKeys = {}
    self._guidedBucketKeyCount = 0
    self.untargetedGuided = {}
    self._pdInterceptRecords = {}
    self._pdInterceptX = {}
    self._pdInterceptY = {}
    self._pdInterceptZ = {}
end)

local EPSILON = 0.000001
local PD_RANGE_GU = 2.8 -- 28 km flak point-defense screen envelope
local PD_COOLDOWN = 1.6 -- seconds between intercept attempts per flak mount
-- A Gargoyle nearly at rest (`screen`): further, faster and surer, and for its friends
local VIGIL_RANGE_GU = Units.km(45)
local VIGIL_SPEED = Units.km(1.5) -- a second; any faster and it is only a ship with flak
local VIGIL_COOLDOWN = 0.8
local VIGIL_CHANCE = 0.85
local PD_INTERCEPT_CHANCE = 0.45 -- per ready flak mount attempt against guided ordnance

ProjectileSystem.PD_CONFIG = {
    rangeGU = PD_RANGE_GU,
    cooldown = PD_COOLDOWN,
    interceptChance = PD_INTERCEPT_CHANCE,
}

---@param entity Entity|nil
---@return integer|string|nil
local function entityKey(entity)
    if not entity or entity.id == nil then
        return nil
    end
    local n = tonumber(entity.id)
    if n then return math.floor(n) end
    return tostring(entity.id)
end

---@alias FlakImpactVisual { impact?: { shield?: { color?: Color, intensity?: number, radius?: number, duration?: number }, hull?: { color?: Color, intensity?: number, radius?: number, duration?: number } } }

---@type FlakImpactVisual|nil
local cachedFlakVisual = nil

---@return FlakImpactVisual
local function getFlakImpactVisual()
    if cachedFlakVisual then
        return cachedFlakVisual
    end
    local okReg, ProjectileRegistry = pcall(require, "Shared.Registries.ProjectileRegistry")
    local flakId = Enums and Enums.Weapon and Enums.Weapon.Projectile and Enums.Weapon.Projectile.Flak
    if okReg and ProjectileRegistry and flakId then
        local def = ProjectileRegistry:get(flakId)
        if def and def.visual and def.visual.impact then
            cachedFlakVisual = def.visual
            return cachedFlakVisual
        end
    end
    cachedFlakVisual = {
        impact = {
            hull = {
                color = Color and Color(2.4, 1.6, 0.5, 1.0) or { r = 2.4, g = 1.6, b = 0.5, a = 1.0 },
                intensity = 8.0,
                radius = 0.16,
                duration = 0.28,
            },
        },
    }
    return cachedFlakVisual
end

---@param startPosition Position|Vec3f
---@param endPosition Position|Vec3f
---@param center Position|Vec3f
---@param radius number
---@return { t: number, position: Position }|nil
function ProjectileSystem:segmentSphereHit(startPosition, endPosition, center, radius)
    assert(startPosition and endPosition and center and radius >= 0)

    local dx = endPosition.x - startPosition.x
    local dy = endPosition.y - startPosition.y
    local dz = endPosition.z - startPosition.z
    local fx = startPosition.x - center.x
    local fy = startPosition.y - center.y
    local fz = startPosition.z - center.z

    local a = dx * dx + dy * dy + dz * dz
    local c = fx * fx + fy * fy + fz * fz - radius * radius

    if c <= 0 then
        return { t = 0, position = Position(startPosition.x, startPosition.y, startPosition.z) }
    end
    if a < EPSILON then
        return nil
    end

    local b = 2 * (fx * dx + fy * dy + fz * dz)
    local discriminant = b * b - 4 * a * c
    if discriminant < 0 then
        return nil
    end

    local root = math.sqrt(math.max(0, discriminant))
    local first = (-b - root) / (2 * a)
    local second = (-b + root) / (2 * a)
    local t = nil

    if first >= 0 and first <= 1 then
        t = first
    end
    if second >= 0 and second <= 1 and (not t or second < t) then
        t = second
    end
    if not t then
        return nil
    end

    -- Double precision, like the world positions
    return {
        t = t,
        position = Position(
            startPosition.x + dx * t,
            startPosition.y + dy * t,
            startPosition.z + dz * t
        )
    }
end

local SHOT_HIT = 1
local scratchHitPos = Position(0, 0, 0)
local scratchVel = Vec3f(0, 0, 0)
local ZERO_VEL = Vec3f(0, 0, 0)

---@param color ColorLike|nil
---@return number|nil r, number|nil g, number|nil b
local function extractLightRGB(color)
    if not color then
        return nil, nil, nil
    end
    if color.r ~= nil then
        return color.r, color.g, color.b
    end
    if color.x ~= nil then
        return color.x, color.y, color.z
    end
    if color[1] ~= nil then
        return color[1], color[2], color[3]
    end
    local c = Color.from(color)
    return c.r, c.g, c.b
end

---@class (exact) ProjectileShot : WeaponProjectile
---@field __index? ProjectileShot
local Shot = {}
Shot.__index = Shot

---@return Entity|nil
function Shot:getSource()
    return self.source
end

---@return Vec3f
function Shot:getVelocity()
    return self.velocity
end

---@param velocity Vec3f
function Shot:setVelocity(velocity)
    self.velocity = velocity
end

---@return number
function Shot:getDamage()
    return self.damage
end

---@return number
function Shot:getRemainingLifetime()
    return self.remainingLifetime
end

---@param lifetime number
function Shot:setRemainingLifetime(lifetime)
    self.remainingLifetime = lifetime
end

---@param self ProjectileSystem
---@param n integer
---@param x number
---@param y number
---@param z number
---@param r number
---@param g number
---@param b number
---@param radius number
---@param intensity number
---@return ProjectileLight
local function pushLight(self, n, x, y, z, r, g, b, radius, intensity)
    local light = self.lights[n]
    if not light then
        light = { color = Vec3f(0, 0, 0), pos = Position(0, 0, 0) }
        self.lights[n] = light
    end
    light.pos.x, light.pos.y, light.pos.z = x, y, z
    light.color.x, light.color.y, light.color.z = r, g, b
    light.radius, light.intensity = radius, intensity
    return light
end

---Allocates a lightweight entity-free shot record and tracks it for lighting and cleanup.
---@param config ProjectileShotConfig
---@return WeaponProjectile
function ProjectileSystem:newShot(config)
    local visual = config.visual or {}
    local pos = config.position
    local vel = config.velocity
    local guidance = config.guidance
    local bodyColor = visual.bodyColor
    local lightR, lightG, lightB = extractLightRGB(visual.lightColor)
    local lightIntensity = lightR and math.max(0, visual.lightIntensity or 1) or 0
    local lightRadius = math.max(0, visual.lightRadius or 0)

    local shot = setmetatable({
        source = config.source,
        sourceShip = config.sourceShip,
        position = pos and Position(pos.x, pos.y, pos.z) or Position(0, 0, 0),
        previousPosition = nil,
        velocity = vel and Vec3f(vel.x, vel.y, vel.z) or Vec3f(0, 0, 0),
        damage = config.damage or 0,
        remainingLifetime = config.lifetime or 0,
        guidance = guidance,
        guidanceFuel = guidance and guidance.fuelLifetime or nil,
        targetBody = config.targetBody,
        targetEntity = config.targetEntity,
        visual = visual,
        dissipationDuration = math.max(0, visual.dissipationDuration or 0),
        lightColorR = lightR,
        lightColorG = lightG,
        lightColorB = lightB,
        lightRadius = lightRadius,
        lightIntensity = lightIntensity,
        lightBaseIntensity = lightIntensity,
        _rpgResolved = nil,
        _rpgHit = nil,
        _rpgMult = nil,
        _isGuided = nil,
        _srcKey = nil,
        _tgtKey = nil,
        _guidedIndex = nil,
        _guidedBucketIndex = nil,
        mountId = config.mountId,
        weaponId = config.weaponId,
        range = config.range,
        shotSerial = config.shotSerial,
        effect = config.effect,
        pulseDistance = 0,
        pColorR = bodyColor and bodyColor.r or 1,
        pColorG = bodyColor and bodyColor.g or 1,
        pColorB = bodyColor and bodyColor.b or 1,
        pulseHeadSize = visual.headSize,
        pulseTailWidth = visual.tailWidth,
        pulseTailLength = visual.tailLength,
        shaderKey = config.shaderKey,
        slot = nil,
        battery = nil,
        dissipating = nil,
        dissipationRemaining = nil,
        _shotIndex = nil,
    }, Shot)

    local shots = self.shots
    local index = #shots + 1
    shots[index] = shot
    shot._shotIndex = index
    return shot
end

---The shots in flight of every battery, stepped as one batch (`ShotField`: movement, guidance,
---the sweep against the contacts, lifetimes); each live shot's record by its slot there.
---@return ShotField
function ProjectileSystem:field()
    if not self.shotField then
        self.shotField = ShotField.Create()
        self.shotOf = {}
    end
    return self.shotField
end

---Removes a shot record from the incremental guided-shot indices in O(1).
---@param self ProjectileSystem
---@param record WeaponProjectile
local function removeFromGuidedIndex(self, record)
    local gIdx = record._guidedIndex
    if not gIdx then
        return
    end
    local guidedShots = self.guidedShots
    local lastIdx = self.guidedShotCount
    if gIdx ~= lastIdx then
        local swapped = guidedShots[lastIdx]
        guidedShots[gIdx] = swapped
        swapped._guidedIndex = gIdx
    end
    guidedShots[lastIdx] = nil
    self.guidedShotCount = lastIdx - 1
    record._guidedIndex = nil

    local bIdx = record._guidedBucketIndex
    if bIdx then
        local tgtKey = record._tgtKey
        local bucket = tgtKey ~= nil and self.guidedByTarget[tgtKey] or self.untargetedGuided
        if bucket then
            local bLast = #bucket
            if bIdx ~= bLast then
                local swapped = bucket[bLast]
                bucket[bIdx] = swapped
                swapped._guidedBucketIndex = bIdx
            end
            bucket[bLast] = nil
        end
        record._guidedBucketIndex = nil
    end
end

---A battery's new shot (`WeaponBattery:spawnProjectile`'s record) flies from now on: into the field,
---with what it hits and how it homes.
---@param battery WeaponBattery
---@param record WeaponProjectile
function ProjectileSystem:launch(battery, record)
    local field = self:field()
    local profile = WeaponClassData.forWeaponId(record.weaponId)
    -- EVE-style RPG hit roll once per locked-target projectile: rolled hits
    -- track cleanly onto the target hull with quality-scaled damage; rolled
    -- misses streak visibly past.
    if record.targetEntity and record._rpgResolved == nil then
        local hit, mult = TurretHitModel.roll(record.sourceShip, record.targetEntity, record.range, 0.90, profile)
        record._rpgResolved = true
        record._rpgHit = hit
        record._rpgMult = mult
    end

    local p = record.position
    local v = record.velocity
    local guidance = record.guidance
    local target = record.targetEntity
    ---@type EntityId|integer
    local targetId = 0
    local proximity = 0
    if guidance and target then
        targetId = target.id
        proximity = guidance.proximityRadius or 0
    elseif record._rpgHit and target then
        targetId = target.id
        proximity = 0.24
    end

    local slot = field:add(
        p.x, p.y, p.z,
        v.x, v.y, v.z,
        record.remainingLifetime,
        record.source and record.source.id or 0,
        record.sourceShip and record.sourceShip.id or 0,
        targetId,
        proximity)
    if guidance then
        field:setGuidance(
            slot,
            guidance.maximumTurnRate or math.rad(45),
            guidance.maximumAcceleration or guidance.thrust or 0,
            guidance.maximumSpeed or 0,
            guidance.seekerLeadTime or 0.35,
            record.guidanceFuel or -1)
    elseif record._rpgHit and targetId ~= 0 then
        field:setGuidance(slot, 5.5, 0, 0, 0, -1)
    end
    record.slot = slot
    record.battery = battery
    if self.shotOf[slot] == nil then
        self.activeShotCount = self.activeShotCount + 1
    end
    self.shotOf[slot] = record

    local isGuided = (profile and profile.guided) == true
    local srcKey = entityKey(record.sourceShip)
    local tgtKey = entityKey(target)
    record._isGuided = isGuided
    record._srcKey = srcKey
    record._tgtKey = tgtKey
    if isGuided then
        local guidedShots = self.guidedShots
        local gIdx = self.guidedShotCount + 1
        self.guidedShotCount = gIdx
        guidedShots[gIdx] = record
        record._guidedIndex = gIdx

        if tgtKey ~= nil then
            local bucket = self.guidedByTarget[tgtKey]
            if not bucket then
                bucket = {}
                self.guidedByTarget[tgtKey] = bucket
                local kCount = self._guidedBucketKeyCount + 1
                self._guidedBucketKeyCount = kCount
                self._guidedBucketKeys[kCount] = tgtKey
            end
            local bIdx = #bucket + 1
            bucket[bIdx] = record
            record._guidedBucketIndex = bIdx
        else
            local untargeted = self.untargetedGuided
            local bIdx = #untargeted + 1
            untargeted[bIdx] = record
            record._guidedBucketIndex = bIdx
        end
    end
end

---A shot leaves the field (it is gone, or it fades where it stopped).
---@param record WeaponProjectile
function ProjectileSystem:release(record)
    local slot = record.slot
    if slot and self.shotField then
        self.shotField:remove(slot)
        if self.shotOf and self.shotOf[slot] ~= nil then
            self.shotOf[slot] = nil
            if self.activeShotCount > 0 then
                self.activeShotCount = self.activeShotCount - 1
            end
        end
    end
    record.slot = nil
    removeFromGuidedIndex(self, record)
end

---Stops tracking a shot completely (releases its ShotField slot and removes its light).
---@param record WeaponProjectile
function ProjectileSystem:forget(record)
    if not record then
        return
    end
    self:release(record)
    local index = record._shotIndex
    if index then
        local shots = self.shots
        local lastIndex = #shots
        local lastShot = shots[lastIndex]
        if index ~= lastIndex and lastShot then
            shots[index] = lastShot
            lastShot._shotIndex = index
        end
        shots[lastIndex] = nil
        record._shotIndex = nil
        if lastIndex == 1 and #self.lights > 0 then
            for i = #self.lights, 1, -1 do
                self.lights[i] = nil
            end
            LightManager:setSourceLights("projectiles", self.lights)
        end
    end
end

---Clears all live shots, ShotField slots, and published projectile point lights.
function ProjectileSystem:clear()
    if self.shotField and self.shotOf then
        for slot, record in pairs(self.shotOf) do
            self.shotField:remove(slot)
            record.slot = nil
        end
        self.shotOf = {}
    end
    self.activeShotCount = 0

    local guidedShots = self.guidedShots
    for i = self.guidedShotCount, 1, -1 do
        local record = guidedShots[i]
        record._guidedIndex = nil
        record._guidedBucketIndex = nil
        guidedShots[i] = nil
    end
    self.guidedShotCount = 0

    local untargeted = self.untargetedGuided
    for i = #untargeted, 1, -1 do
        untargeted[i] = nil
    end

    local bucketKeys = self._guidedBucketKeys
    local guidedByTarget = self.guidedByTarget
    for i = self._guidedBucketKeyCount, 1, -1 do
        local key = bucketKeys[i]
        local bucket = guidedByTarget[key]
        if bucket then
            for j = #bucket, 1, -1 do
                bucket[j] = nil
            end
            guidedByTarget[key] = nil
        end
        bucketKeys[i] = nil
    end
    self._guidedBucketKeyCount = 0

    local contacts = self.contacts
    for i = self._contactCount, 1, -1 do
        local c = contacts[i]
        if c then
            c.entity = nil
            c.position = nil
            c.health = nil
        end
        contacts[i] = nil
    end
    self._contactCount = 0

    local ownedById = self._ownedContactById
    local contactKeys = self._contactKeys
    for i = self._contactKeyCount, 1, -1 do
        ownedById[contactKeys[i]] = nil
        contactKeys[i] = nil
    end
    self._contactKeyCount = 0
    self.contactById = ownedById

    local defList = self.pdDefenderList
    local defenders = self.pdDefenders
    local cooldowns = self.pdCooldowns
    for i = self.pdDefenderCount, 1, -1 do
        local def = defList[i]
        if def then
            local key = def.key
            defenders[key] = nil
            cooldowns[key] = nil
            def.entity = nil
        end
        defList[i] = nil
    end
    self.pdDefenderCount = 0

    local interceptRecords = self._pdInterceptRecords
    for i = #interceptRecords, 1, -1 do
        interceptRecords[i] = nil
    end

    local shots = self.shots
    for i = #shots, 1, -1 do
        shots[i]._shotIndex = nil
        shots[i] = nil
    end
    local lights = self.lights
    for i = #lights, 1, -1 do
        lights[i] = nil
    end
    LightManager:setSourceLights("projectiles", lights)
end

---Publishes active and dissipating projectile point lights to LightManager.
function ProjectileSystem:publishLights()
    local shots = self.shots
    local nLights = 0
    for i = 1, #shots do
        local shot = shots[i]
        if shot.lightColorR and shot.lightIntensity > 0 then
            nLights = nLights + 1
            local pos = shot.position
            pushLight(
                self, nLights,
                pos.x, pos.y, pos.z,
                shot.lightColorR, shot.lightColorG, shot.lightColorB,
                shot.lightRadius, shot.lightIntensity)
        end
    end
    local lights = self.lights
    for i = #lights, nLights + 1, -1 do
        lights[i] = nil
    end
    LightManager:setSourceLights("projectiles", lights)
end

---How far a shot in flight has flown (nil once it has stopped).
---@param record WeaponProjectile
---@return number|nil
function ProjectileSystem:flown(record)
    return record.slot and self.shotField and self.shotField:getFlown(record.slot)
end

---Resolves a mount's weapon definition without pcall or lookup-table allocations.
---@param battery WeaponBattery
---@param mountIndex integer
---@param mount WeaponMount
---@return WeaponDefinition|nil
local function resolveMountWeapon(battery, mountIndex, mount)
    local comp = mount.component
    if not comp then
        return nil
    end
    local weaponId = comp.weaponId
    local weaponRef = comp.weaponRef
    if weaponId == nil and weaponRef == nil then
        return comp.weapon
    end
    if battery.getResolvedWeapon then
        if battery.mountWeapons then
            local cached = battery.mountWeapons[mountIndex]
            if cached
                and battery.mountWeaponIds[mountIndex] == weaponId
                and battery.mountWeaponRefs[mountIndex] == weaponRef
            then
                return cached
            end
            if WeaponRegistry:resolveIdentity(weaponId, weaponRef) == nil then
                return nil
            end
        end
        return battery:getResolvedWeapon(mountIndex)
    end
    return WeaponRegistry:resolveIdentity(weaponId, weaponRef)
end

--- Whether a ship is a Gargoyle standing watch: nearly at rest, its guns free
--- for whatever is thrown at the ships around it.
---@param ship Entity
---@return boolean
local function keepsVigil(ship)
    local loadout = ship.get and ship:get(getConstructComponents().Loadout)
    if not loadout or loadout:getStat("screen", 0) <= 0 then return false end
    local rigid = ship:get(PhysicsComponents.RigidBody)
    local body = rigid and rigid:getRigidBody()
    if not body then return false end
    local v = body:getVelocity()
    return v.x * v.x + v.y * v.y + v.z * v.z <= VIGIL_SPEED * VIGIL_SPEED
end

--- Whether a missile is this ship's business: flown at it, or by an enemy of it.
---@param def PointDefenseDefender
---@param record WeaponProjectile
---@return boolean
local function guardsAgainst(def, record)
    if record._tgtKey == def.key then return true end
    local Targetable = getConstructComponents().Targetable
    local mine = def.entity and def.entity:get(Targetable)
    local source = record.sourceShip
    local theirs = source and source.isValid and source:isValid() and source:get(Targetable)
    return mine ~= nil and theirs and require("Modules.NPC.Factions").isHostile(mine:getTeam(), theirs:getTeam()) or false
end

---Indexes active `antiSwarm` (point-defense) mounts per living ship battery.
---@param batteries WeaponBattery[]|nil
function ProjectileSystem:refreshPointDefense(batteries)
    local gen = self._pdGen + 1
    self._pdGen = gen
    local defenders = self.pdDefenders
    local cooldowns = self.pdCooldowns
    local prevList = self.pdDefenderList
    local prevCount = self.pdDefenderCount
    local nextList = self._pdDefenderNext
    local nextCount = 0

    if batteries then
        for bi = 1, #batteries do
            local battery = batteries[bi]
            local ship = battery and battery.ship
            local shipValid = ship and (not ship.isValid or ship:isValid())
            local batteryValid = battery and (not battery.isValid or battery:isValid())
            if shipValid and batteryValid then
                local health = ship.get and ship:get(CoreComponents.Health)
                if not (health and health:isDestroyed()) then
                    local mountCount = 0
                    local maxRangeGU = 0
                    local turrets = battery.turrets
                    if turrets and #turrets > 0 then
                        for mi = 1, #turrets do
                            local mount = turrets[mi]
                            if mount and mount.component and not mount.component.groupDisabled and not mount.component.silenced then
                                local spec = resolveMountWeapon(battery, mi, mount)
                                local profile = spec and WeaponClassData.forWeapon(spec) or nil
                                if profile and profile.antiSwarm then
                                    mountCount = mountCount + 1
                                    local r = (spec and spec.range and spec.range > 0)
                                        and math.min(spec.range, PD_RANGE_GU)
                                        or PD_RANGE_GU
                                    if r > maxRangeGU then maxRangeGU = r end
                                end
                            end
                        end
                    elseif battery.construction and battery.construction.loadout then
                        local loadout = battery.construction.loadout
                        for li = 1, #loadout do
                            local entry = loadout[li]
                            local spec = entry and entry.weapon
                            local profile = spec and WeaponClassData.forWeapon(spec) or nil
                            if profile and profile.antiSwarm then
                                mountCount = mountCount + 1
                                local r = (spec and spec.range and spec.range > 0)
                                    and math.min(spec.range, PD_RANGE_GU)
                                    or PD_RANGE_GU
                                if r > maxRangeGU then maxRangeGU = r end
                            end
                        end
                    end
                    if mountCount > 0 then
                        local key = entityKey(ship)
                        if key ~= nil then
                            local def = defenders[key]
                            local vigil = keepsVigil(ship)
                            local rangeGU = vigil and VIGIL_RANGE_GU or maxRangeGU > 0 and maxRangeGU or PD_RANGE_GU
                            if not def then
                                local cds = cooldowns[key]
                                if not cds then
                                    cds = {}
                                    for m = 1, mountCount do cds[m] = 0 end
                                    cooldowns[key] = cds
                                elseif #cds ~= mountCount then
                                    for m = 1, mountCount do cds[m] = 0 end
                                    for m = #cds, mountCount + 1, -1 do cds[m] = nil end
                                end
                                def = {
                                    key = key,
                                    entity = ship,
                                    mountCount = mountCount,
                                    rangeGU = rangeGU,
                                    cooldowns = cds,
                                    vigil = vigil,
                                    _pdGen = gen,
                                }
                                defenders[key] = def
                                nextCount = nextCount + 1
                                nextList[nextCount] = def
                            else
                                local cds = def.cooldowns
                                if def.mountCount ~= mountCount then
                                    for m = 1, mountCount do cds[m] = 0 end
                                    for m = #cds, mountCount + 1, -1 do cds[m] = nil end
                                end
                                def.entity = ship
                                def.mountCount = mountCount
                                def.rangeGU = rangeGU
                                def.vigil = vigil
                                if def._pdGen ~= gen then
                                    def._pdGen = gen
                                    nextCount = nextCount + 1
                                    nextList[nextCount] = def
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    for i = 1, prevCount do
        local oldDef = prevList[i]
        if oldDef._pdGen ~= gen then
            local oldKey = oldDef.key
            defenders[oldKey] = nil
            cooldowns[oldKey] = nil
            oldDef.entity = nil
        end
        prevList[i] = nil
    end

    self.pdDefenderList = nextList
    self._pdDefenderNext = prevList
    self.pdDefenderCount = nextCount
end

---Gathers the live Targetable contacts shots can hit this frame: each one's position,
---velocity, radius and health, read once a frame after the physics step, and hands them
---to the Rust `ShotField`.
---@param batteries? WeaponBattery[]
---@return ProjectileContact[] contacts
function ProjectileSystem:refreshContacts(batteries)
    local contacts = self.contacts
    local byId = self._ownedContactById
    local contactKeys = self._contactKeys
    local prevCount = self._contactCount
    local prevKeyCount = self._contactKeyCount

    for i = prevKeyCount, 1, -1 do
        byId[contactKeys[i]] = nil
        contactKeys[i] = nil
    end
    self._contactKeyCount = 0
    self.contactById = byId

    if self.activeShotCount == 0 then
        if prevCount > 0 then
            for i = prevCount, 1, -1 do
                local c = contacts[i]
                if c then
                    c.entity = nil
                    c.position = nil
                    c.health = nil
                end
                contacts[i] = nil
            end
            self._contactCount = 0
        end
        if self.shotField then
            self.shotField:clearContacts()
        end
        return contacts
    end

    local constructComps = getConstructComponents()
    local field = self:field()
    field:clearContacts()

    local pool = self._contactPool
    local count = 0
    local keyCount = 0
    for entity, targetable in Registry:view(constructComps.Targetable) do
        if targetable:isEnabled() then
            local rbComponent = entity:get(PhysicsComponents.RigidBody)
            local body = rbComponent and rbComponent:getRigidBody()
            if rbComponent and body then
                local position = body:getPos()
                local v = body.getVelocity and body:getVelocity() or ZERO_VEL
                local health = entity:get(CoreComponents.Health)
                local radius = rbComponent:getRadius() or 0
                count = count + 1
                local contact = pool[count]
                if not contact then
                    contact = {
                        entity = entity,
                        position = position,
                        radius = radius,
                        health = health,
                    }
                    pool[count] = contact
                else
                    contact.entity = entity
                    contact.position = position
                    contact.radius = radius
                    contact.health = health
                end
                contacts[count] = contact
                local numericId = tonumber(entity.id)
                if numericId then
                    local idInt = math.floor(numericId)
                    byId[idInt] = contact
                    keyCount = keyCount + 1
                    contactKeys[keyCount] = idInt
                end
                field:addContact(
                    entity.id,
                    position.x, position.y, position.z,
                    v.x, v.y, v.z,
                    radius,
                    not (health and health:isDestroyed()))
            end
        end
    end

    for i = prevCount, count + 1, -1 do
        local c = contacts[i]
        if c then
            c.entity = nil
            c.position = nil
            c.health = nil
        end
        contacts[i] = nil
    end
    self._contactCount = count
    self._contactKeyCount = keyCount

    if batteries ~= nil then
        self:refreshPointDefense(batteries)
    end
    return contacts
end

---A shot stopped (it struck, or ran out): it fades where it is, or is gone.
---@param self ProjectileSystem
---@param record WeaponProjectile
local function stopShot(self, record)
    if record.slot then
        self.shotField:getPos(record.slot, record.position)
    end
    self:release(record)
    if not self:beginDissipation(record) then
        record.battery:removeProjectileRecord(record)
    end
end

---Handles a `SHOT_HIT` event from `ShotField`. Returns `(struck, destroyed)`.
---@param self ProjectileSystem
---@param field ShotField
---@param eventIndex integer
---@param record WeaponProjectile
---@param entity Entity
---@return boolean struck
---@return boolean destroyed
local function strikeContact(self, field, eventIndex, record, entity)
    local ownTargetId = record.targetEntity and record.targetEntity.id
    if ownTargetId ~= nil and entity.id == ownTargetId
        and record._rpgResolved and not record._rpgHit
    then
        -- Rolled miss on locked target: reject the contact so the shot streaks past.
        return false, false
    end

    field:getEventAt(eventIndex, scratchHitPos)
    local hitPosition = Position(scratchHitPos.x, scratchHitPos.y, scratchHitPos.z)
    record.position.x, record.position.y, record.position.z = hitPosition.x, hitPosition.y, hitPosition.z
    field:setPos(record.slot, hitPosition.x, hitPosition.y, hitPosition.z)
    record.previousPosition = hitPosition

    local effect = record.effect
    if effect then
        local flown = field:getFlown(record.slot)
        record.pulseDistance = flown
        effect.pos = hitPosition
        effect.dist = flown
    end

    local constructComps = getConstructComponents()
    local impactHealth = entity:get(CoreComponents.Health)
    if impactHealth then
        local profile = WeaponClassData.forWeaponId(record.weaponId)
        local defense = entity:get(constructComps.Defense)
        local srcShip = record.sourceShip
        local srcLoadout = srcShip and srcShip.get and srcShip:get(constructComps.Loadout)
        local srcFlight = srcShip and srcShip.get and srcShip:get(constructComps.ShipFlightControl)
        local tgtFlight = entity and entity.get and entity:get(constructComps.ShipFlightControl)
        local dmgScale = (srcLoadout and srcLoadout:getStat("weaponDamage", 1.0) or 1.0)
            * playerVanguardDamageMult(srcShip)
            * (srcFlight and srcFlight.weaponOverclockDmg or 1.0)
            * (tgtFlight and tgtFlight.damageBarrierMult or 1.0)
            * (tgtFlight and tgtFlight.rooted or 1.0)
            * FlightModifierHelper.curse(srcShip)
        local thrown = record:getDamage() * (record._rpgMult or 1.0) * dmgScale
        local totalDamage = ModuleTraits.incoming(entity, thrown, profile and profile.key)
        local hullDamage = totalDamage
        local absorbed = 0
        local wasAlive = not impactHealth:isDestroyed()
        if defense then
            local targetable = entity and entity.get and entity:get(constructComps.Targetable) or nil
            local targetSizeClass = targetable and targetable.getSizeClass and targetable:getSizeClass() or nil
            local hd, abs = defense:applyDamage(totalDamage, profile, targetSizeClass)
            hullDamage = hd
            absorbed = abs
        end
        if hullDamage > 0 then
            self:applyDamage(record, impactHealth, hullDamage)
        end
        if wasAlive then ModuleTraits.struck(entity, srcShip, thrown) end
        local battery = assert(record.battery, "a shot in flight has its battery")
        if wasAlive and battery.reportDamage then
            battery:reportDamage(entity, totalDamage, hullDamage, impactHealth:isDestroyed(),
                record.mountId)
        end
        self:spawnImpactEffect(battery, record.visual, hitPosition,
            defense and absorbed > 0, entity)
        battery.lastImpact = {
            shotSerial = record.shotSerial,
            mountId = record.mountId,
            position = hitPosition,
        }
        if impactHealth:isDestroyed() then
            Log.Info("WeaponSystem projectile destroyed target entity "
                .. tostring(entity.id))
        end
        return true, impactHealth:isDestroyed()
    end

    return true, false
end

---@param entity Entity|nil
---@param byId table<integer, ProjectileContact>|nil
---@return Position|nil pos, number radius
local function defenderKinematics(entity, byId)
    if not entity then return nil, 0 end
    if byId then
        local numericId = tonumber(entity.id)
        local contact = numericId and byId[math.floor(numericId)] or nil
        if contact and contact.position then
            return contact.position, contact.radius or 0
        end
    end
    if entity.isValid and not entity:isValid() then return nil, 0 end
    local rbComp = entity.get and entity:get(PhysicsComponents.RigidBody)
    if rbComp then
        local body = rbComp:getRigidBody()
        if body then
            return body:getPos(), (rbComp.getRadius and rbComp:getRadius()) or 0
        end
    end
    local tr = entity.get and entity:get(PhysicsComponents.Transform)
    return tr and tr:getPos() or nil, 0
end

---Point-defense interception pass for incoming guided ordnance near ships with
---active `antiSwarm` mounts (`FlakCannon`). Runs in Lua before `ShotField:step`
---so intercepted torpedoes detonate in flight with zero hull or shield damage.
---@param dt number
---@return integer interceptedCount
function ProjectileSystem:runPointDefense(dt)
    local defList = self.pdDefenderList
    local defCount = self.pdDefenderCount
    for i = 1, defCount do
        local def = defList[i]
        local cds = def.cooldowns
        for m = 1, def.mountCount do
            local cd = cds[m]
            if cd > 0 then
                cd = cd - dt
                cds[m] = cd > 0 and cd or 0
            end
        end
    end

    local guidedCount = self.guidedShotCount
    local field = self.shotField
    if defCount == 0 or guidedCount == 0 or not field then
        return 0
    end

    local defenders = self.pdDefenders
    local guidedShots = self.guidedShots
    local byId = self.contactById
    local interceptRecords = self._pdInterceptRecords
    local interceptX = self._pdInterceptX
    local interceptY = self._pdInterceptY
    local interceptZ = self._pdInterceptZ
    local interceptCount = 0

    for gi = 1, guidedCount do
        local record = guidedShots[gi]
        local slot = record.slot
        if slot and not record.dissipating and not record._pdChecked then
            field:getPos(slot, scratchHitPos)
            local sx, sy, sz = scratchHitPos.x, scratchHitPos.y, scratchHitPos.z
            local srcKey = record._srcKey
            local tgtKey = record._tgtKey

            ---@type PointDefenseDefender|nil
            local chosenDef = nil

            -- A Gargoyle on watch first, if one has a gun ready
            for di = 1, defCount do
                local def = defList[di]
                if def.vigil and def.key ~= srcKey and guardsAgainst(def, record) then
                    local ready = false
                    for m = 1, def.mountCount do ready = ready or def.cooldowns[m] <= 0 end
                    local dPos = ready and defenderKinematics(def.entity, byId) or nil
                    if dPos then
                        local dx, dy, dz = sx - dPos.x, sy - dPos.y, sz - dPos.z
                        if dx * dx + dy * dy + dz * dz <= def.rangeGU * def.rangeGU then
                            chosenDef = def
                            break
                        end
                    end
                end
            end

            if not chosenDef and tgtKey ~= nil and tgtKey ~= srcKey and defenders[tgtKey] then
                local def = defenders[tgtKey]
                local dPos, dRad = defenderKinematics(def.entity, byId)
                if dPos then
                    local dx, dy, dz = sx - dPos.x, sy - dPos.y, sz - dPos.z
                    local lim = def.rangeGU + dRad
                    if (dx * dx + dy * dy + dz * dz) <= lim * lim then
                        chosenDef = def
                    end
                end
            elseif not chosenDef then
                local bestDistSq = math.huge
                for di = 1, defCount do
                    local def = defList[di]
                    -- (one on watch has had its say above)
                    if def.key ~= srcKey and not def.vigil then
                        local dPos, dRad = defenderKinematics(def.entity, byId)
                        if dPos then
                            local dx, dy, dz = sx - dPos.x, sy - dPos.y, sz - dPos.z
                            local dSq = dx * dx + dy * dy + dz * dz
                            local lim = def.rangeGU + dRad
                            if dSq <= lim * lim and dSq < bestDistSq then
                                bestDistSq = dSq
                                chosenDef = def
                            end
                        end
                    end
                end
            end

            if chosenDef then
                local cds = chosenDef.cooldowns
                local readyIdx = nil
                for m = 1, chosenDef.mountCount do
                    if cds[m] <= 0 then
                        readyIdx = m
                        break
                    end
                end
                if readyIdx then
                    record._pdChecked = true
                    cds[readyIdx] = chosenDef.vigil and VIGIL_COOLDOWN or PD_COOLDOWN
                    if math.random() < (chosenDef.vigil and VIGIL_CHANCE or PD_INTERCEPT_CHANCE) then
                        interceptCount = interceptCount + 1
                        interceptRecords[interceptCount] = record
                        interceptX[interceptCount] = sx
                        interceptY[interceptCount] = sy
                        interceptZ[interceptCount] = sz
                    end
                end
            end
        end
    end

    if interceptCount > 0 then
        local flakVisual = getFlakImpactVisual()
        for i = 1, interceptCount do
            local record = interceptRecords[i]
            interceptRecords[i] = nil
            local ix, iy, iz = interceptX[i], interceptY[i], interceptZ[i]
            record.position.x = ix
            record.position.y = iy
            record.position.z = iz
            if record.battery then
                scratchHitPos.x, scratchHitPos.y, scratchHitPos.z = ix, iy, iz
                self:spawnImpactEffect(record.battery, flakVisual, scratchHitPos, false, nil)
            end
            stopShot(self, record)
        end
    end

    return interceptCount
end

---Returns true if any live guided projectile is approaching `targetEntity` within `rangeGU`.
---@param targetEntity Entity|nil
---@param rangeGU? number
---@return boolean
function ProjectileSystem:hasIncomingGuided(targetEntity, rangeGU)
    if self.guidedShotCount == 0 then
        return false
    end
    local field = self.shotField
    if not targetEntity or not field then
        return false
    end
    local tgtKey = entityKey(targetEntity)
    if tgtKey == nil then
        return false
    end
    local targeted = self.guidedByTarget[tgtKey]
    local targetedCount = targeted and #targeted or 0
    local untargeted = self.untargetedGuided
    local untargetedCount = #untargeted
    if targetedCount == 0 and untargetedCount == 0 then
        return false
    end
    local limit = rangeGU or (PD_RANGE_GU * 1.4)
    local limitSq = limit * limit
    local tPos = defenderKinematics(targetEntity, self.contactById)
    if not tPos then
        return false
    end
    local tx, ty, tz = tPos.x, tPos.y, tPos.z
    for i = 1, targetedCount do
        local record = targeted[i]
        local slot = record.slot
        if slot and not record.dissipating and record._srcKey ~= tgtKey then
            field:getPos(slot, scratchHitPos)
            local dx = scratchHitPos.x - tx
            local dy = scratchHitPos.y - ty
            local dz = scratchHitPos.z - tz
            if (dx * dx + dy * dy + dz * dz) <= limitSq then
                return true
            end
        end
    end
    for i = 1, untargetedCount do
        local record = untargeted[i]
        local slot = record.slot
        if slot and not record.dissipating and record._srcKey ~= tgtKey then
            field:getPos(slot, scratchHitPos)
            local dx = scratchHitPos.x - tx
            local dy = scratchHitPos.y - ty
            local dz = scratchHitPos.z - tz
            if (dx * dx + dy * dy + dz * dz) <= limitSq then
                return true
            end
        end
    end
    return false
end

---Steps every shot in flight `dt` seconds as one batch in Rust, after the physics step
---(`refreshContacts` first): hits and expiries come back as events.
---@param dt number
function ProjectileSystem:step(dt)
    self:runPointDefense(dt)
    local field = self:field()
    local n = field:step(dt)
    if n == 0 then
        return
    end
    ---@type table<WeaponBattery, boolean>
    local destroyedBy = {}
    local hasDestroyed = false
    local shotOf = self.shotOf
    local byId = self.contactById or {}
    for i = 0, n - 1 do
        local record = shotOf[field:getEventSlot(i)]
        if record then
            if field:getEventKind(i) == SHOT_HIT then
                local contactId = tonumber(field:getEventContact(i))
                local contact = contactId and byId[contactId] or nil
                local struck, destroyed = false, false
                if contact then
                    struck, destroyed = strikeContact(self, field, i, record, contact.entity)
                end
                local battery = record.battery
                if destroyed and battery then
                    destroyedBy[battery] = true
                    hasDestroyed = true
                end
                if struck then
                    stopShot(self, record)
                end
            else
                stopShot(self, record)
            end
        end
    end
    if hasDestroyed then
        for battery in pairs(destroyedBy) do
            if battery.onTargetDestroyed then
                battery:onTargetDestroyed()
            end
        end
    end
end

---@param projectile WeaponProjectile
---@return boolean
function ProjectileSystem:beginDissipation(projectile)
    if projectile.dissipating then
        return true
    end

    local duration = projectile.dissipationDuration or 0
    if duration <= 0 then
        return false
    end

    projectile.dissipating = true
    projectile.dissipationDuration = duration
    projectile.dissipationRemaining = duration
    projectile.lightBaseIntensity = projectile.lightBaseIntensity or projectile.lightIntensity or 0

    if projectile.effect then
        projectile.effect.lifeMax = duration
        projectile.effect.life = duration
        projectile.effect.vel.x = 0
        projectile.effect.vel.y = 0
        projectile.effect.vel.z = 0
    end
    return true
end

---A battery's shots after the batch step: those in flight sync their position and pulse
---effect from `ShotField`; those fading dim and are removed when done.
---@param state WeaponBattery
---@param dt number
---@return boolean|nil false when there are no projectiles
function ProjectileSystem:update(state, dt)
    local projectileCount = #state.projectiles
    if projectileCount == 0 then return false end

    local field = self.shotField
    for index = projectileCount, 1, -1 do
        local projectile = state.projectiles[index]

        if projectile.dissipating then
            projectile.dissipationRemaining = projectile.dissipationRemaining - dt
            local fraction = math.max(0,
                projectile.dissipationRemaining / projectile.dissipationDuration)
            if projectile.effect then
                projectile.effect.life = math.max(0, projectile.dissipationRemaining)
                projectile.effect.vel.x = 0
                projectile.effect.vel.y = 0
                projectile.effect.vel.z = 0
            end
            projectile.lightIntensity = (projectile.lightBaseIntensity or 0) * fraction
            if projectile.dissipationRemaining <= 0 then
                state:removeProjectile(index)
            end
        elseif projectile.slot and field then
            local pos = projectile.position
            field:getPos(projectile.slot, pos)
            projectile.previousPosition = pos
            projectile.remainingLifetime = math.max(0, projectile.remainingLifetime - dt)

            field:getVelocity(projectile.slot, scratchVel)
            if projectile.guidance or projectile._rpgHit then
                projectile.velocity.x = scratchVel.x
                projectile.velocity.y = scratchVel.y
                projectile.velocity.z = scratchVel.z
            end

            local effect = projectile.effect
            if effect then
                local flown = field:getFlown(projectile.slot)
                effect.pos = pos
                effect.vel.x = scratchVel.x
                effect.vel.y = scratchVel.y
                effect.vel.z = scratchVel.z
                local speed = math.sqrt(
                    scratchVel.x * scratchVel.x
                    + scratchVel.y * scratchVel.y
                    + scratchVel.z * scratchVel.z)
                if speed > EPSILON then
                    effect.dir.x = scratchVel.x / speed
                    effect.dir.y = scratchVel.y / speed
                    effect.dir.z = scratchVel.z / speed
                end
                projectile.pulseDistance = flown
                effect.dist = flown
                effect.life = projectile.remainingLifetime
            end
        end
    end
end

---Spawn a transient impact light at the hit position. Effect data comes
---from the weapon's effect.visual.impact (hull vs shield variants).
---@param state WeaponBattery
---@param visual { impact?: { shield?: { color?: Color, intensity?: number, radius?: number, duration?: number }, hull?: { color?: Color, intensity?: number, radius?: number, duration?: number } } }|nil Projectile/beam effect definition (visual.impact)
---@param position Position|Vec3f Hit position
---@param shieldUp boolean|nil True when the target's shield absorbed the hit
---@param target Entity|nil what was hit (its shield ripples when `shieldUp`)
function ProjectileSystem:spawnImpactEffect(state, visual, position, shieldUp, target)
    local impact = visual and visual.impact
    self.impactDiagCount = (self.impactDiagCount or 0) + 1
    if self.impactDiagCount <= 5 then
        Log.Info(string.format(
            "impact diag %d: visual=%s impact=%s shieldUp=%s",
            self.impactDiagCount,
            tostring(visual ~= nil),
            tostring(impact ~= nil),
            tostring(shieldUp)))
    end
    if not impact then
        return
    end
    local preset = (shieldUp and impact.shield) or impact.hull
    if not preset then
        return
    end
    local ImpactEffectEntity =
        require("Modules.Constructs.Entities.ImpactEffectEntity")
    self.impactSerial = (self.impactSerial or 0) + 1
    local entity = ImpactEffectEntity(self.impactSerial, {
        position = Position(position.x, position.y, position.z),
        color = preset.color,
        intensity = preset.intensity,
        radius = preset.radius,
        duration = preset.duration,
        shieldOf = shieldUp and target or nil,
        targetId = target and target.id or nil,
    })
    state.lightEffects = state.lightEffects or {}
    table.insert(state.lightEffects, entity)
end


---@param projectile WeaponProjectile
---@param health HealthComponent
---@param amount number|nil
---@return boolean
---Apply damage to health. `amount` overrides the projectile's own damage
---(used when a shield absorbed part of the hit).
function ProjectileSystem:applyDamage(projectile, health, amount)
    if not projectile or not health or health:isDestroyed() then
        return false
    end
    local damage = amount or projectile:getDamage()
    if damage <= 0 then
        return true
    end
    health:setCurrentHealth(health:getCurrentHealth() - damage)
    return true
end

return ProjectileSystem()
