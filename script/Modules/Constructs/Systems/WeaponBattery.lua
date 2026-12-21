---One armed ship's weapons at run time.
---
---The weapon systems (AIWeaponSystem, WeaponTrackingSystem, WeaponSystem,
---ProjectileSystem, BeamSystem) keep no state of their own: they are called
---with a duck-typed `state` that they read and write. A WeaponBattery is that
---state for one ship: its weapon control, targeting, tracking and capacitor
---components, its turrets, the line-of-sight obstacles, the live beams and
---projectiles, the target candidates and the per-mount target assignment;
---plus the callbacks the systems call (spawnBeam, spawnProjectile, removeBeam,
---removeProjectile, onTargetDestroyed).
---
---A battery is built from an ArmedShipBuilder construction and run by a
---WeaponCombatSystem, which feeds it target candidates and calls the systems
---in order each frame. The battery never destroys its ship: the ship is a
---ConstructManager handle owned by whoever built it.
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ConstructEntities = require("Modules.Constructs.Entities")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local Pulse = require("Modules.Constructs.Effects.Pulse")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local Sfx = require("Shared.Audio.Sfx")

-- Where surface target points wander and how far they may face away from the
-- shooter (see WeaponSystem:sampleTargetPoint).
local DEFAULT_TARGET_POINT = {
    motionAmplitude = 0.08,
    motionFrequency = 0.60,
}

-- The engagement range is this many times the longest weapon range: contacts
-- further out are not tracked at all.
local ENGAGEMENT_RANGE_FACTOR = 2.0

-- Interval (seconds) between full per-mount target re-scores when the
-- candidate set is stable and every assigned mount target stays valid/in range.
local TARGET_RESCORE_INTERVAL = 0.1

-- Pulse effect structs come from a memory pool and are never freed by the
-- projectile code (Pulse's destructor expects a reference-counted source),
-- so spent ones are kept here and reused.
---@type Pulse[]
local freePulses = {}

---@return Pulse
local function acquirePulse()
    local count = #freePulses
    if count > 0 then
        local pulse = freePulses[count]
        freePulses[count] = nil
        return pulse
    end
    return Pulse:new()
end

---@param pulse Pulse|nil
local function releasePulse(pulse)
    if pulse then
        freePulses[#freePulses + 1] = pulse
    end
end

---@class WeaponBatteryOptions
---@field name string|nil shown in logs and overlays (default: "battery")
---@field team string|nil contacts of this Targetable team are not engaged
---@field hostileTeams string[]|nil when set, only contacts of these Targetable teams are engaged (factions)
---@field aiActive boolean|nil the weapon AI picks targets and fires (default: the control's own setting)
---@field targetPoint TargetPointSampleOptions|nil {motionAmplitude, motionFrequency, minFacingDot} for surface target points
---@field engagementRange number|nil contacts further away are ignored (default: twice the longest weapon range)
---@field aiConfig WeaponAIConfig|nil AIWeaponSystem config override {targetRange, defaultMode, modeBySizeClass}
---@field aiTargetRotationInterval number|nil seconds between AI focus target rotations (default 8)

---A live contact as WeaponCombatSystem:refreshTargets keeps it (one record per entity, kept while
---it lives, so the weapon systems can compare records across frames).
---@class WeaponContact
---@field id EntityId
---@field trackKey string|nil cached tostring(id)
---@field entity Entity
---@field body RigidBody
---@field enabled boolean
---@field team string
---@field sizeClass string
---@field label string
---@field position Position|nil where it was this frame
---@field velocity Vec3f|nil from its last two positions
---@field healthFraction number
---@field frame integer the last frame it was seen
---@field exploded boolean|nil its death explosion was spawned
---@field shapeResolved boolean|nil surface and targetPointSeed were looked up
---@field surface TargetSurface|nil its hull triangles, when it has a generated mesh
---@field targetPointSeed integer|nil

---One mount's aim this turn (WeaponTrackingSystem:update), read by WeaponSystem:updateFromTracking.
---@class WeaponMountTracking
---@field weapon WeaponDefinition
---@field solution WeaponFireSolution|nil
---@field aimPosition Position
---@field aim TurretAimResult|nil
---@field sourcePosition Position
---@field targetPoint Position
---@field targetBody RigidBody the contact this mount engages

---@class ProjectileGuidance
---@field fuelLifetime? number
---@field turnRate? number
---@field leadFactor? number
---@field mode? string
---@field lockConeCos? number
---@field armDelay? number
---@field acceleration? number
---@field maxSpeed? number
---@field proximityRadius? number
---@field maximumTurnRate? number
---@field maximumAcceleration? number
---@field thrust? number
---@field maximumSpeed? number
---@field seekerLeadTime? number

---@class ProjectileVisual
---@field bodyColor? Color
---@field headSize? number
---@field tailWidth? number
---@field tailLength? number
---@field dissipationDuration? number
---@field lightColor? ColorLike
---@field lightRadius? number
---@field lightIntensity? number
---@field color? Color
---@field scale? number
---@field impact? { shield?: { color?: Color, intensity?: number, radius?: number, duration?: number }, hull?: { color?: Color, intensity?: number, radius?: number, duration?: number } }

---A shot in flight (WeaponBattery:spawnProjectile), flown by ProjectileSystem and drawn by Pulse.Render.
---@class WeaponProjectile
---@field source Entity|nil
---@field sourceShip Entity|nil
---@field position Position
---@field previousPosition Position|nil
---@field velocity Vec3f
---@field damage number
---@field remainingLifetime number
---@field guidance ProjectileGuidance|nil
---@field guidanceFuel number|nil
---@field targetBody RigidBody|nil
---@field targetEntity Entity|nil
---@field visual ProjectileVisual
---@field dissipationDuration number
---@field lightColorR number|nil
---@field lightColorG number|nil
---@field lightColorB number|nil
---@field lightRadius number
---@field lightIntensity number
---@field lightBaseIntensity number|nil its light's intensity when it began to fade
---@field _rpgResolved boolean|nil its hit roll was made (TurretHitModel)
---@field _rpgHit boolean|nil
---@field _rpgMult number|nil the rolled hit's damage multiplier
---@field mountId string
---@field weaponId integer|nil
---@field range number its weapon's range (the hit roll's)
---@field shotSerial integer
---@field effect Pulse its Pulse instance (the drawn streak)
---@field pulseDistance number
---@field pColorR number
---@field pColorG number
---@field pColorB number
---@field pulseHeadSize number
---@field pulseTailWidth number
---@field pulseTailLength number
---@field shaderKey string|nil
---@field slot integer|nil its slot in the shot field (ProjectileSystem:launch)
---@field battery WeaponBattery|nil the battery that fired it (ProjectileSystem:launch)
---@field dissipating boolean|nil it hit or ran out and is fading
---@field dissipationRemaining number|nil
---@field _shotIndex integer|nil
---@field getDamage fun(self: WeaponProjectile): number
---@field getVelocity fun(self: WeaponProjectile): Vec3f
---@field setVelocity fun(self: WeaponProjectile, velocity: Vec3f)
---@field getSource fun(self: WeaponProjectile): Entity|nil
---@field getRemainingLifetime fun(self: WeaponProjectile): number
---@field setRemainingLifetime fun(self: WeaponProjectile, lifetime: number)

---A lit beam (WeaponBattery:spawnBeam), run by BeamSystem.
---@class WeaponBeam
---@field entity Entity
---@field component BeamComponent
---@field sourceBody RigidBody
---@field targetPoint Position|Vec3f|nil where it ends this frame
---@field mountId string
---@field weaponId integer|nil
---@field shotSerial integer

---@class WeaponBattery
---@field name string
---@field construction ArmedShipConstruction
---@field ship Entity
---@field shipHandle ConstructHandle
---@field shipBody RigidBody
---@field shipBodyComponent RigidBodyComponent
---@field radius number
---@field capitalBody RigidBody
---@field team string|nil
---@field hostileTeams table<string, boolean>|nil
---@field control WeaponControlComponent
---@field targeting TargetingComponent
---@field weaponTrackingComponent WeaponTrackingComponent
---@field weaponCapacitor WeaponCapacitorComponent
---@field turrets WeaponMount[]
---@field turretsById table<string, WeaponMount>
---@field mountIds string[]
---@field mountCount integer
---@field weapon WeaponDefinition|nil
---@field aiWeaponCombatRole string|nil a Weapon.CombatRole
---@field aiConfig WeaponAIConfig|nil
---@field aiTargetRotationInterval number|nil
---@field targetPointOptions TargetPointSampleOptions
---@field losObstacles LineOfSightObstacle[]
---@field world Physics|nil set by WeaponCombatSystem:addBattery
---@field capacitorOwnerKey string|nil unique per battery, set by WeaponCombatSystem:addBattery
---@field weaponCapacitorRequestId string|nil its standing capacitor reservation (WeaponSystem)
---@field projectiles WeaponProjectile[]
---@field beams WeaponBeam[]
---@field lightEffects Entity[]
---@field lastShotOrder string[]
---@field targetCandidates WeaponContact[]
---@field mountTargetByMount table<string, RigidBody>|nil mount id -> the contact it engages
---@field mountTargetEntities table<RigidBody, WeaponContact>|nil
---@field contactRecords table<RigidBody, WeaponContact>|nil
---@field contactTrackKeys table<RigidBody, string>|nil
---@field contactTracks table<string, ContactTrack>|nil
---@field mountSurfaces table<string, TargetSurface>|nil
---@field mountTargetPointSeeds table<string, integer>|nil
---@field weaponTargetEntity Entity|nil the focus target
---@field weaponTargetBody RigidBody|nil
---@field aiTargetRotationTimer number|nil
---@field aiTargetSizeClass string|nil
---@field aiWasActive boolean|nil
---@field deltaTime number|nil this turn's step (WeaponSystem:update)
---@field aimStep integer|nil turns aimed
---@field targetPointTime number|nil
---@field beamSwayBasisByMount table<string, BeamSwayBasis>|nil
---@field trackingByMount table<string, WeaponMountTracking>|nil
---@field trackingPickByMount table<string, table<string, unknown>>|nil
---@field trackingPointOptions TargetPointSampleOptions|nil
---@field trackingStreams table<string, {seed: number, rng: RNG}>|nil
---@field interceptWarm table<string, WeaponInterceptWarm>|nil
---@field focusTargetEntity Entity|nil
---@field attackEntity Entity|nil
---@field attackEntities Entity[]
---@field mountFocus table<string, Entity>
---@field longestRange number
---@field engagementRange number
---@field manualTrigger boolean
---@field weaponRoleByMount table<string, string> mount id -> its weapon's Weapon.CombatRole
---@field lastImpact? table<string, any>
---@field lastBeamImpact? table<string, any>
---@field _mountTargetEntities table<RigidBody, WeaponContact>
---@field _contactTrackKeys table<RigidBody, string>
---@field _liveTrackKeys table<string, boolean>
---@field _mountTargetByMount table<string, RigidBody>
---@field _mountSurfaces table<string, TargetSurface>
---@field _mountTargetPointSeeds table<string, integer>
---@field _contactBodies RigidBody[]
---@field _liveTrackKeyList string[]
---@field contactTrackKeyList string[]|nil
---@field _rescoreTimer number
---@field _lastCandidateCount integer
---@field _lastFocusTargetEntity Entity|nil
---@field _lastMountFocus table<string, Entity>
---@field _hasValidAssignment boolean
---@field _aiAssignedScratch table<string, boolean>|nil
---@field _aiAssignedKeys string[]|nil
---@field _aiCandidatesScratch WeaponContact[]|nil
---@field _aiFilteredScratch (WeaponContact|AITargetRecord)[]|nil
---@field _aiTargetRecordScratch AITargetRecord|nil
---@field _aiDefaultConfig WeaponAIConfig|nil
---@field _aiDefaultConfigWeapon WeaponDefinition|nil
---@field _trackingByMountScratch table<string, WeaponMountTracking>|nil
---@field _trackingEntryScratch table<string, WeaponMountTracking>|nil
---@field _fireSolutionScratch table<string, WeaponFireSolution>|nil
---@field _interceptScratch table<string, WeaponIntercept>|nil
---@field _aimResultScratch table<string, TurretAimResult>|nil
---@field _accuracyScratch table<string, { position: Position, offset: Vec3f, angles: Vec3f }>|nil
---@field _sampleScratch table<string, TargetPointSample>|nil
---@field _worldTargetPointScratch table<string, Position>|nil
---@field _readyByMountScratch table<string, boolean>|nil
---@field _weaponByMountScratch table<string, WeaponDefinition>|nil
---@field _fireableScratch table<string, boolean>|nil
---@field _pdShotsScratch string[]|nil
---@field _pdPlanScratch WeaponFirePlan|nil
---@field _firePlanScratch WeaponFirePlan|nil
---@overload fun(construction: ArmedShipConstruction, options: WeaponBatteryOptions|nil): WeaponBattery
local WeaponBattery = Class("WeaponBattery", function(self, construction, options)
    ---@cast self WeaponBattery
    ---@cast construction ArmedShipConstruction
    ---@cast options WeaponBatteryOptions|nil
    assert(type(construction) == "table" and construction.shipHandle,
        "a weapon battery needs an armed ship construction (ArmedShipBuilder:build)")
    options = options or {}

    self.name = options.name or "battery"
    self.construction = construction
    self.team = options.team
    -- Set of the teams this battery engages (nil: every team but its own)
    if options.hostileTeams then
        self.hostileTeams = {}
        for _, team in ipairs(options.hostileTeams) do
            self.hostileTeams[team] = true
        end
    end
    self.ship = construction.ship
    self.shipHandle = construction.shipHandle
    self.shipBody = construction.shipBody
    self.shipBodyComponent = construction.shipHandle.bodyComponent
    self.radius = math.max(construction.shipRadius or 0, 0.0001)

    -- The state the weapon systems read
    self.capitalBody = construction.shipBody
    self.control = construction.control
    self.targeting = construction.targeting
    self.weaponTrackingComponent = construction.weaponTrackingComponent
    self.weaponCapacitor = construction.capacitor
    self.turrets = construction.turrets
    self.turretsById = construction.turretsById
    self.mountIds = construction.mountIds
    self.mountCount = #construction.mountIds
    self.weapon = construction.defaultWeapon
    self.aiWeaponCombatRole = construction.defaultWeapon and construction.defaultWeapon.combatRole
    self.aiConfig = options.aiConfig
    self.aiTargetRotationInterval = options.aiTargetRotationInterval
    self.targetPointOptions = options.targetPoint or DEFAULT_TARGET_POINT
    self.losObstacles = {
        -- No fixed position: the hull test follows the ship's body.
        { body = construction.shipBody, kind = "hull", radius = self.radius },
    }
    self.projectiles = {}
    self.beams = {}
    self.lightEffects = {}
    self.lastShotOrder = {}
    self.targetCandidates = {}
    ---@type Entity|nil the contact the mounts should all take when they can
    --- (the player's locked target); passed to WeaponSystem:chooseBestTarget
    self.focusTargetEntity = nil
    ---@type Entity|nil a contact to engage whatever its team (the player's
    --- Attack on a ship that is not hostile); WeaponCombatSystem adds it to
    --- the candidates
    self.attackEntity = nil
    ---@type Entity[] more contacts to engage whatever their team (the
    --- player's other attacked targets); added to the candidates like
    --- `attackEntity`
    self.attackEntities = {}
    ---@type table<string, Entity> per mount, the contact it should take when
    --- it can (the player's targets spread over the mounts); else the
    --- battery's `focusTargetEntity`
    self.mountFocus = {}

    -- Per-mount combat role, for spreading the mounts over the contacts
    self.weaponRoleByMount = {}
    for _, loadout in ipairs(construction.loadout or {}) do
        if loadout.mountId and loadout.weapon then
            self.weaponRoleByMount[loadout.mountId] = loadout.weapon.combatRole
        end
    end

    local WeaponClassData = require("Shared.Data.WeaponClassData")
    ---@param w WeaponDefinition|nil
    ---@return number
    local function effectiveRange(w)
        if not w then return 0 end
        local profile = WeaponClassData.forWeapon(w)
        local classReach = profile and (profile.optimal + profile.falloff * 1.35) or 0
        return math.max(w.range or 0, classReach)
    end

    ---@type number
    local longestRange = effectiveRange(self.weapon)
    for _, turret in ipairs(self.turrets) do
        local weapon = WeaponSystem:resolveWeapon(turret.component)
        local r = effectiveRange(weapon)
        if r > longestRange then longestRange = r end
    end
    self.longestRange = longestRange
    self.engagementRange = options.engagementRange or longestRange * ENGAGEMENT_RANGE_FACTOR

    self.manualTrigger = false
    -- Pre-allocated scratch tables reused by assignTargets (cleared in place)
    self._mountTargetEntities = {}
    self._contactTrackKeys = {}
    self._liveTrackKeys = {}
    self._mountTargetByMount = {}
    self._mountSurfaces = {}
    self._mountTargetPointSeeds = {}
    self._contactBodies = {}
    self._liveTrackKeyList = {}
    self._rescoreTimer = 0
    self._lastCandidateCount = 0
    self._lastFocusTargetEntity = nil
    self._lastMountFocus = {}
    self._hasValidAssignment = false
    if options.aiActive ~= nil then
        self:setAIActive(options.aiActive)
    end
end)

---A hit this battery's weapons landed (called by ProjectileSystem and
---BeamSystem where they apply damage): into the CombatLog, with this
---battery's ship as the attacker.
---@param target Entity
---@param damage number before shields
---@param hullDamage number after shields
---@param killed boolean this hit destroyed the target
---@param mountId string|nil the mount that fired
function WeaponBattery:reportDamage(target, damage, hullDamage, killed, mountId)
    CombatLog:report(self.ship, self.team, target, damage, hullDamage, killed,
        mountId, mountId and self:weaponName(mountId) or nil)
end

---The name of the weapon in a mount, for the battle text.
---@param mountId string
---@return string|nil
function WeaponBattery:weaponName(mountId)
    local mount = self.turretsById and self.turretsById[mountId]
    if not mount then return nil end
    local ok, weapon = pcall(WeaponSystem.resolveWeapon, WeaponSystem, mount.component)
    return ok and weapon and weapon.name or nil
end

---False once the ship is gone (its construct was destroyed).
---@return boolean
function WeaponBattery:isValid()
    return self.ship ~= nil and self.ship:isValid()
end

--- Whether a shot of its is in flight or a beam of its is lit.
---@return boolean
function WeaponBattery:isFiring()
    return #self.projectiles > 0 or #self.beams > 0
end

---@return boolean
function WeaponBattery:isAIActive()
    return self.control:isActive()
end

---Turn the weapon AI on (it picks the focus target, the fire mode and holds
---the trigger) or off (the turrets keep tracking; `setTriggerHeld` fires).
---@param active boolean
function WeaponBattery:setAIActive(active)
    active = active == true
    self.control:setActive(active)
    if self.targeting then
        self.targeting:setAutoAcquireEnabled(active)
    end
    self.control:setSequenceIndex(1)
    self.manualTrigger = false
    self.control:setTriggerHeld(false)
    -- No stale focus from the other mode
    self.weaponTargetEntity = nil
    self.weaponTargetBody = nil
end

---The fire mode while the AI is off (the AI picks its own).
---@param mode integer Enums.Weapon.FireMode
function WeaponBattery:setFireMode(mode)
    if self.control:isActive() then
        return
    end
    self.control:setMode(mode)
    self.control:setSequenceIndex(1)
end

---Hold or release the trigger while the AI is off. Releasing it starts the
---firing sequence over.
---@param held boolean
function WeaponBattery:setTriggerHeld(held)
    held = held == true
    if self.manualTrigger and not held then
        self.control:setSequenceIndex(1)
    end
    self.manualTrigger = held
end

---Start the firing sequence over and forget the last impacts.
function WeaponBattery:resetSequence()
    self.control:setSequenceIndex(1)
    self.lastImpact = nil
    self.lastBeamImpact = nil
end

---Charge and capacity of all capacitor banks, and of the first bank of each
---group (laser, plasma).
---@return { charge: number, maxCharge: number, laser: { charge: number, maxCharge: number }|nil, plasma: { charge: number, maxCharge: number }|nil }
function WeaponBattery:getCapacitorSummary()
    local summary = { charge = 0, maxCharge = 0 }
    local capacitor = self.weaponCapacitor
    if not capacitor then
        return summary
    end
    for _, bank in ipairs(capacitor:getBanks()) do
        summary.charge = summary.charge + bank.charge
        summary.maxCharge = summary.maxCharge + bank.maxCharge
    end
    summary.laser = capacitor:getBanks(Enums.Weapon.CapacitorGroup.Laser)[1]
    summary.plasma = capacitor:getBanks(Enums.Weapon.CapacitorGroup.Plasma)[1]
    return summary
end

---The surface triangles and target-point seed of a contact, once: weapons aim
---at points on a ship's hull rather than at its centre. Contacts without a
---generated mesh are aimed at their centre.
---@param candidate WeaponContact
local function resolveTargetShape(candidate)
    if candidate.shapeResolved then
        return
    end
    candidate.shapeResolved = true
    local entity = candidate.entity
    local shipData = entity:get(ConstructComponents.ShipData)
    local mesh = shipData and shipData:getGeneratedMesh()
    if mesh then
        candidate.surface = WeaponSystem:buildTargetSurface(mesh)
    end
    -- Same seed TargetGenerator gives its targets
    local seedComponent = entity:get(CoreComponents.Seed)
    local pointRng = RNG.Create(seedComponent and seedComponent:getSeed() or candidate.id)
    candidate.targetPointSeed = pointRng:getInt(0, 2147483646)
end

---Spread the mounts over the contacts (each mount picks the best contact for
---its role, in range, else the nearest one), and choose the focus target
---while the AI is off. Runs before the physics step; the AI picks its own
---focus after it.
---@param dt number|nil optional step delta; when provided, throttles full re-scoring while targets are stable
function WeaponBattery:assignTargets(dt)
    local candidates = self.targetCandidates
    local candidateCount = #candidates
    local aiActive = self.control:isActive()

    local contactBodies = self._contactBodies
    local liveTrackKeyList = self._liveTrackKeyList
    local mountTargetEntities = self._mountTargetEntities
    local contactTrackKeys = self._contactTrackKeys
    local liveTrackKeys = self._liveTrackKeys
    local mountTargetByMount = self._mountTargetByMount
    local mountSurfaces = self._mountSurfaces
    local mountTargetPointSeeds = self._mountTargetPointSeeds
    local mountIds = self.mountIds
    local mountCount = #mountIds

    if candidateCount == 0 then
        if contactBodies then
            for i = #contactBodies, 1, -1 do
                local body = contactBodies[i]
                mountTargetEntities[body] = nil
                contactTrackKeys[body] = nil
                contactBodies[i] = nil
            end
        end
        if liveTrackKeyList then
            for i = #liveTrackKeyList, 1, -1 do
                liveTrackKeys[liveTrackKeyList[i]] = nil
                liveTrackKeyList[i] = nil
            end
        end
        if mountTargetByMount then
            for i = 1, mountCount do
                local mountId = mountIds[i]
                mountTargetByMount[mountId] = nil
                mountSurfaces[mountId] = nil
                mountTargetPointSeeds[mountId] = nil
            end
        end
        self.mountTargetByMount = nil
        self.mountTargetEntities = nil
        self.contactRecords = nil
        self.contactTrackKeys = nil
        self.mountSurfaces = nil
        self.mountTargetPointSeeds = nil
        self.contactTracks = nil
        self.contactTrackKeyList = nil
        self._hasValidAssignment = false
        self._rescoreTimer = 0
        self._lastCandidateCount = 0
        if not aiActive then
            self.weaponTargetEntity = nil
            self.weaponTargetBody = nil
        end
        self.control:setTriggerHeld(false)
        return
    end

    -- Clear contact lookup tables in place via dense key arrays
    for i = #contactBodies, 1, -1 do
        local body = contactBodies[i]
        mountTargetEntities[body] = nil
        contactTrackKeys[body] = nil
        contactBodies[i] = nil
    end
    for i = #liveTrackKeyList, 1, -1 do
        liveTrackKeys[liveTrackKeyList[i]] = nil
        liveTrackKeyList[i] = nil
    end

    -- body -> candidate record, read by AIWeaponSystem and the tracking
    local bodyCount = 0
    local keyCount = 0
    for i = 1, candidateCount do
        local candidate = candidates[i]
        local key = candidate.trackKey
        if not key then
            key = tostring(candidate.id)
            candidate.trackKey = key
        end
        local body = candidate.body
        if mountTargetEntities[body] == nil then
            bodyCount = bodyCount + 1
            contactBodies[bodyCount] = body
        end
        contactTrackKeys[body] = key
        mountTargetEntities[body] = candidate
        if not liveTrackKeys[key] then
            liveTrackKeys[key] = true
            keyCount = keyCount + 1
            liveTrackKeyList[keyCount] = key
        end
    end
    self.mountTargetEntities = mountTargetEntities
    self.contactRecords = mountTargetEntities
    self.contactTrackKeys = contactTrackKeys
    -- Drop the motion tracks of contacts that are gone using dense key list
    local contactTracks = self.contactTracks
    local trackKeyList = self.contactTrackKeyList
    if contactTracks and trackKeyList then
        for i = #trackKeyList, 1, -1 do
            local key = trackKeyList[i]
            if not liveTrackKeys[key] then
                contactTracks[key] = nil
                local last = #trackKeyList
                if i ~= last then
                    trackKeyList[i] = trackKeyList[last]
                end
                trackKeyList[last] = nil
            end
        end
    end

    local range = math.max(self.longestRange or 0, self.weapon and self.weapon.range or 0) * 0.95
    local rangeSquared = range * range
    local lastMountFocus = self._lastMountFocus
    local mountFocus = self.mountFocus
    local turretsById = self.turretsById

    -- Check if we can throttle full per-mount re-scoring this tick
    local canReuse = dt ~= nil and dt > 0
        and self._hasValidAssignment
        and (self._rescoreTimer + dt) < TARGET_RESCORE_INTERVAL
        and candidateCount == self._lastCandidateCount
        and self.focusTargetEntity == self._lastFocusTargetEntity
    if canReuse then
        for i = 1, mountCount do
            local mountId = mountIds[i]
            if mountFocus[mountId] ~= lastMountFocus[mountId] then
                canReuse = false
                break
            end
            local mount = turretsById[mountId]
            if mount and mount.body then
                local assignedBody = mountTargetByMount[mountId]
                local assigned = assignedBody and mountTargetEntities[assignedBody]
                if not assigned or assigned.enabled == false or not assigned.position then
                    canReuse = false
                    break
                end
                local origin = mount.body:getPos()
                local dx = assigned.position.x - origin.x
                local dy = assigned.position.y - origin.y
                local dz = assigned.position.z - origin.z
                if dx * dx + dy * dy + dz * dz > rangeSquared then
                    canReuse = false
                    break
                end
            end
        end
    end

    if canReuse then
        self._rescoreTimer = self._rescoreTimer + dt
    else
        self._rescoreTimer = 0
        self._lastCandidateCount = candidateCount
        self._lastFocusTargetEntity = self.focusTargetEntity
        local weaponRoleByMount = self.weaponRoleByMount
        local focusTargetEntity = self.focusTargetEntity
        for i = 1, mountCount do
            local mountId = mountIds[i]
            local focusOverride = mountFocus[mountId]
            lastMountFocus[mountId] = focusOverride
            mountTargetByMount[mountId] = nil
            mountSurfaces[mountId] = nil
            mountTargetPointSeeds[mountId] = nil
            local mount = turretsById[mountId]
            if mount and mount.body then
                local origin = mount.body:getPos()
                local chosen = WeaponSystem:chooseBestTarget(
                    mount,
                    candidates,
                    origin,
                    range,
                    weaponRoleByMount[mountId],
                    focusOverride or focusTargetEntity)
                    -- Nothing in range: track the nearest so the turret stays ready
                    or WeaponSystem:selectNearestTarget(origin, candidates, math.huge)
                if chosen then
                    resolveTargetShape(chosen)
                    mountTargetByMount[mountId] = chosen.body
                    mountSurfaces[mountId] = chosen.surface
                    mountTargetPointSeeds[mountId] = chosen.targetPointSeed
                end
            end
        end
        self._hasValidAssignment = true
    end
    self.mountTargetByMount = mountTargetByMount
    self.mountSurfaces = mountSurfaces
    self.mountTargetPointSeeds = mountTargetPointSeeds

    if aiActive then
        -- AIWeaponSystem holds the trigger again when it has a target
        self.control:setTriggerHeld(false)
        return
    end

    -- AI off: the focus is the best contact in range (kept unless another
    -- is decisively better); the player holds the trigger.
    local origin = self.shipBody:getPos()
    local focusRange = self.targeting and self.targeting:getRange() or range
    local focus = WeaponSystem:selectPriorityTarget(
        origin, candidates, focusRange, self.aiWeaponCombatRole, self.weaponTargetEntity)
    self.weaponTargetEntity = focus and focus.entity or nil
    self.weaponTargetBody = focus and focus.body or nil
    self.control:setTriggerHeld(self.manualTrigger and focus ~= nil)
end

---Move the turret bodies with the ship (they are kept out of the physics
---world, so nothing else does).
function WeaponBattery:syncTurretTransforms()
    local bodyComponent = self.shipBodyComponent
    local parentRotation = self.shipBody:getRot()
    for _, turret in ipairs(self.turrets) do
        turret.body:setPos(bodyComponent:toWorldScaled(
            turret.bodyLocalPosition or turret.localPosition))
        turret.body:setRot(parentRotation * turret.localRotation)
    end
end

---The contact a mount engages, else the battery's focus.
---@return Entity|nil entity, RigidBody|nil body
---@param mountId string
function WeaponBattery:getMountTarget(mountId)
    local body = self.mountTargetByMount and self.mountTargetByMount[mountId]
    local record = body and self.mountTargetEntities and self.mountTargetEntities[body]
    if record then
        return record.entity, record.body
    end
    return self.weaponTargetEntity, self.weaponTargetBody
end

---WeaponSystem callback: a beam weapon fired.
---@param mount WeaponMount
---@param solution WeaponFireSolution
---@param weapon WeaponDefinition
---@param shotSerial integer
function WeaponBattery:spawnBeam(mount, solution, weapon, shotSerial)
    assert(weapon.effect.kind == Enums.Weapon.Effect.Beam,
        "projectile weapons cannot spawn beams")
    local presentation = WeaponRegistry:getPresentation(weapon)
    -- Copy scratch Position/Vec3f/BeamSwayBasis values so long-lived beams never alias per-mount scratch state
    local rawTargetPoint = solution.targetPoint or solution.position
    local beamTargetPoint = rawTargetPoint
        and Position(rawTargetPoint.x, rawTargetPoint.y, rawTargetPoint.z)
        or nil
    local rawTargetLocal = solution.targetPointLocal
    local targetPointLocal = rawTargetLocal
        and Vec3f(rawTargetLocal.x, rawTargetLocal.y, rawTargetLocal.z)
        or nil
    local rawAimAngles = solution.aimAngles
    local aimAngles = rawAimAngles
        and Vec3f(rawAimAngles.x, rawAimAngles.y, rawAimAngles.z)
        or nil
    local rawBasis = solution.swayBasis
    local swayBasis = rawBasis and {
        distance = rawBasis.distance,
        lookX = rawBasis.lookX,
        lookY = rawBasis.lookY,
        lookZ = rawBasis.lookZ,
        rightX = rawBasis.rightX,
        rightY = rawBasis.rightY,
        rightZ = rawBasis.rightZ,
        upX = rawBasis.upX,
        upY = rawBasis.upY,
        upZ = rawBasis.upZ,
    } or nil
    local entity = ConstructEntities.Beam(shotSerial, {}, {
        source = mount.entity,
        target = (self:getMountTarget(mount.mountId)),
        effect = weapon.effect --[[@as BeamDefinition]],
        visual = presentation,
        damagePerSecond = WeaponRegistry:getDamagePerSecond(weapon),
        duration = weapon.beamDuration or weapon.effect.duration or weapon.cooldown,
        targetPoint = beamTargetPoint,
        targetPointLocal = targetPointLocal,
        aimAngles = aimAngles,
        swayPhase = solution.swayPhase,
        swayTime = solution.swayTime,
        swayBasis = swayBasis,
    })
    local beamCmp = assert(entity:get(ConstructComponents.Beam) --[[@as BeamComponent|nil]],
        "a beam entity has a Beam component")
    beamCmp.sourceShip = self.ship
    table.insert(self.beams, {
        entity = entity,
        component = beamCmp,
        sourceBody = mount.body,
        targetPoint = beamTargetPoint,
        mountId = mount.mountId,
        weaponId = weapon.id,
        shotSerial = shotSerial,
    })
    local isPlayer = Meridian and self.ship == Meridian.playerShip
    Sfx.playWeaponFire(mount.body and mount.body:getPos(), weapon, isPlayer)
end

---How fast a mount is moving: the ship's velocity (the turret bodies are
---not simulated, so their own reads zero).
---@param mount WeaponMount
---@return Vec3f
function WeaponBattery:sourceVelocity(mount)
    if self.shipBody then
        return self.shipBody:getVelocity()
    end
    return mount.body:getVelocity()
end

---WeaponSystem callback: a projectile weapon fired.
---@param mount WeaponMount
---@param solution WeaponFireSolution
---@param weapon WeaponDefinition
---@param shotSerial integer
function WeaponBattery:spawnProjectile(mount, solution, weapon, shotSerial)
    local sourcePosition = mount.body:getPos()
    -- The turret bodies are kept out of the physics world (moved with the
    -- ship by syncTurretTransforms), so theirs reads zero: a shot leaves
    -- with the ship's own velocity, or a ship going faster than its shots
    -- overtakes them
    local sourceVelocity = self:sourceVelocity(mount)
    -- `solution.position` is the world-space intercept point at `t = solution.time`.
    -- Because the projectile inherits `sourceVelocity`, subtract `sourceVelocity * t`
    -- from the aim vector so `sourcePosition + (muzzleDir * speed + sourceVelocity) * t`
    -- lands directly on `solution.position` even while orbiting at high lateral speed.
    local leadTime = solution.time or 0
    local dx = solution.position.x - sourcePosition.x - sourceVelocity.x * leadTime
    local dy = solution.position.y - sourcePosition.y - sourceVelocity.y * leadTime
    local dz = solution.position.z - sourcePosition.z - sourceVelocity.z * leadTime
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    if length < 0.000001 then
        dx = solution.position.x - sourcePosition.x
        dy = solution.position.y - sourcePosition.y
        dz = solution.position.z - sourcePosition.z
        length = math.sqrt(dx * dx + dy * dy + dz * dz)
        if length < 0.000001 then
            return
        end
    end

    local projectile = weapon.effect
    assert(projectile.kind == Enums.Weapon.Effect.Projectile, "beam weapons cannot spawn projectiles")
    local visual = projectile.visual
    local scale = projectile.speed / length
    local velocity = Vec3f(
        dx * scale + sourceVelocity.x,
        dy * scale + sourceVelocity.y,
        dz * scale + sourceVelocity.z)
    local pulse = acquirePulse()
    pulse.pos = sourcePosition
    pulse.vel = velocity
    pulse.dir = velocity:normalize()
    pulse.lifeMax = projectile.lifetime
    pulse.life = pulse.lifeMax
    pulse.dist = 0

    local targetEntity, targetBody = self:getMountTarget(mount.mountId)
    -- Its own ship is not something it can hit: the shot starts inside the
    -- ship's contact sphere, and would strike it the moment it was fired
    local record = ProjectileSystem:newShot({
        source = mount.entity,
        sourceShip = self.ship,
        position = sourcePosition,
        velocity = velocity,
        damage = weapon.damage,
        lifetime = projectile.lifetime,
        guidance = projectile.guidance,
        targetBody = targetBody,
        targetEntity = targetEntity,
        visual = visual,
        mountId = mount.mountId,
        weaponId = weapon.id,
        range = weapon.range,
        shotSerial = shotSerial,
        effect = pulse,
        shaderKey = projectile.shaderKey or (projectile.archetype == "missile" and "missile" or nil),
    })
    table.insert(self.projectiles, record)
    ProjectileSystem:launch(self, record)
    local isPlayer = Meridian and self.ship == Meridian.playerShip
    Sfx.playWeaponFire(sourcePosition, weapon, isPlayer)
end

---BeamSystem callback: a beam ended.
---@param index integer
function WeaponBattery:removeBeam(index)
    local beam = table.remove(self.beams, index)
    if beam and beam.entity:isValid() then
        Registry:destroyEntity(beam.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

---ProjectileSystem callback: a projectile hit something or ran out.
---@param index integer
function WeaponBattery:removeProjectile(index)
    local projectile = table.remove(self.projectiles, index)
    if not projectile then
        return
    end
    ProjectileSystem:forget(projectile)
    releasePulse(projectile.effect)
end

---ProjectileSystem callback: the shot `record` hit something or ran out.
---@param record WeaponProjectile
function WeaponBattery:removeProjectileRecord(record)
    local projectiles = self.projectiles
    for index = #projectiles, 1, -1 do
        if projectiles[index] == record then
            self:removeProjectile(index)
            return
        end
    end
end

function WeaponBattery:clearBeams()
    for index = #self.beams, 1, -1 do
        self:removeBeam(index)
    end
end

function WeaponBattery:clearProjectiles()
    for index = #self.projectiles, 1, -1 do
        self:removeProjectile(index)
    end
end

---ProjectileSystem/BeamSystem callback: a contact was destroyed (BeamSystem
---passes it, ProjectileSystem does not). Whoever owns the contact removes it;
---the battery stops tracking it.
---@param entity Entity|nil
function WeaponBattery:onTargetDestroyed(entity)
    if entity and self.contactTracks then
        self.contactTracks[tostring(entity.id)] = nil
    end
    if entity then
        require("Modules.Constructs.Systems.WeaponTrackingSystem"):forgetContact(tostring(entity.id))
    end
end

---Forget the effect lights that have expired.
function WeaponBattery:pruneLightEffects()
    local effects = self.lightEffects
    for index = #effects, 1, -1 do
        local effect = effects[index]
        if not effect or not effect:isValid() then
            table.remove(effects, index)
        end
    end
end

---Remove everything the battery spawned (beams, projectiles, effect lights)
---and release its capacitor reservation. The ship stays.
function WeaponBattery:destroy()
    self:clearBeams()
    self:clearProjectiles()
    for _, effect in ipairs(self.lightEffects) do
        if effect and effect:isValid() then
            Registry:destroyEntity(effect, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
    self.lightEffects = {}
    WeaponSystem:releaseStateCapacitorReservation(self)
    self.control:setTriggerHeld(false)
    self.targetCandidates = {}
    self.mountTargetByMount = nil
    self.mountTargetEntities = nil
    self.contactRecords = nil
    self.contactTracks = nil
    self.contactTrackKeyList = nil
    self._hasValidAssignment = false
    self._rescoreTimer = 0
    self._lastCandidateCount = 0
    self.weaponTargetEntity = nil
    self.weaponTargetBody = nil
end

return WeaponBattery
