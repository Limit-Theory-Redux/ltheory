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
local ffi = require("ffi")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ConstructEntities = require("Modules.Constructs.Entities")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local Pulse = require("Modules.Constructs.Effects.Pulse")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local Sfx = require("Shared.Audio.Sfx")
local LoadoutRangePolicy = require("Shared.Helpers.LoadoutRangePolicy")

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
---@field hasPosition boolean|nil
---@field healthFraction number
---@field frame integer the last frame it was seen
---@field exploded boolean|nil its death explosion was spawned
---@field shapeResolved boolean|nil surface and targetPointSeed were looked up
---@field surface TargetSurface|nil its hull triangles, when it has a generated mesh
---@field targetPointSeed integer|nil
---@field _aiSeenStamp integer|nil internal AI deduplication stamp
---@field _assignStamp integer|nil internal assignTargets candidate membership stamp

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
---@field kind? string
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
---@field _pdChecked boolean|nil point-defense intercept roll already evaluated for this shot
---@field _isGuided boolean|nil cached WeaponClassData guided flag set on launch
---@field _srcKey integer|string|nil cached entityKey(sourceShip) set on launch
---@field _tgtKey integer|string|nil cached entityKey(targetEntity) set on launch
---@field _guidedIndex integer|nil 1-based index in ProjectileSystem.guidedShots
---@field _guidedBucketIndex integer|nil 1-based index in guidedByTarget or untargetedGuided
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

---@class WeaponTrackingBuffers
---@field capacity integer
---@field active boolean
---@field generation integer
---@field weapon WeaponDefinition[]
---@field targetBody (RigidBody|nil)[]
---@field swayBasis (BeamSwayBasis|nil)[]
---@field hasSolution integer[]
---@field aimReady integer[]
---@field modelCode integer[]
---@field hasTargetPointLocal integer[]
---@field hasSwayBasis integer[]
---@field ready integer[]
---@field fireable integer[]
---@field warmTime number[]
---@field srcX number[]
---@field srcY number[]
---@field srcZ number[]
---@field tgtX number[]
---@field tgtY number[]
---@field tgtZ number[]
---@field locX number[]
---@field locY number[]
---@field locZ number[]
---@field aimX number[]
---@field aimY number[]
---@field aimZ number[]
---@field offX number[]
---@field offY number[]
---@field offZ number[]
---@field angX number[]
---@field angY number[]
---@field solTime number[]
---@field solConf number[]
---@field swayPhase number[]
---@field swayTime number[]
---@field pdShotIndices integer[]
---@field planShotIndices integer[]
---@field planShots string[]
---@field pdPlan WeaponFirePlan
---@field firePlan WeaponFirePlan
---@field weaponByMount table<string, WeaponDefinition>
---@field losSrc Position
---@field losTgt Position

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
---@field mountIndexById table<string, integer>
---@field mountWeapons WeaponDefinition[]
---@field mountWeaponIds (integer|nil)[]
---@field mountWeaponRefs (ProceduralContentRef|nil)[]
---@field mountRoles (string|nil)[]
---@field mountTargetBodies (RigidBody|nil)[]
---@field mountTargetRecords (WeaponContact|nil)[]
---@field mountTargetSurfaces (TargetSurface|nil)[]
---@field mountTargetPointSeeds (integer|nil)[]
---@field mountTargetTrackKeys (string|nil)[]
---@field hasMountTargets boolean
---@field aimField AimField|nil
---@field trackingBuffers WeaponTrackingBuffers|nil
---@field _aiCandidates (WeaponContact|AITargetRecord)[]|nil
---@field _aiFilteredCandidates (WeaponContact|AITargetRecord)[]|nil
---@field _aiSeenStamp integer|nil
---@field _cachedAIConfig WeaponAIConfig|nil
---@field _cachedAIConfigWeapon WeaponDefinition|nil
---@field _cachedAIConfigRange number|nil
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
---@field lastImpact? { shotSerial?: integer, mountId?: string, position?: Position }
---@field lastBeamImpact? { shotSerial?: integer, mountId?: string, position?: Position }
---@field contactTrackKeyList string[]|nil
---@field _assignStamp integer
---@field _rescoreTimer number
---@field _lastCandidateCount integer
---@field _lastFocusTargetEntity Entity|nil
---@field _lastMountFocus table<string, Entity>
---@field _hasValidAssignment boolean
---@field _aiTargetRecordScratch AITargetRecord|nil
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
    self.mountCount = #self.turrets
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

    -- Dense 1..N arrays aligned to self.turrets for zero-allocation combat ticks
    self.mountIndexById = {}
    self.mountWeapons = {}
    self.mountWeaponIds = {}
    self.mountWeaponRefs = {}
    self.mountRoles = {}
    self.mountTargetBodies = {}
    self.mountTargetRecords = {}
    self.mountTargetSurfaces = {}
    self.mountTargetPointSeeds = {}
    self.mountTargetTrackKeys = {}
    self.mountTargetByMount = {}
    self.hasMountTargets = false

    ---@type number
    local longestRange = LoadoutRangePolicy.effectiveWeaponRange(self.weapon)
    for i = 1, self.mountCount do
        local turret = self.turrets[i]
        local mountId = turret.mountId
        self.mountIndexById[mountId] = i
        local weapon = WeaponSystem:resolveWeapon(turret.component)
        self.mountWeapons[i] = weapon
        self.mountWeaponIds[i] = turret.component.weaponId
        self.mountWeaponRefs[i] = turret.component.weaponRef
        self.mountRoles[i] = self.weaponRoleByMount[mountId] or (weapon and weapon.combatRole)
        local r = LoadoutRangePolicy.effectiveWeaponRange(weapon)
        if r > longestRange then longestRange = r end
    end
    self.longestRange = longestRange
    self.engagementRange = options.engagementRange or longestRange * ENGAGEMENT_RANGE_FACTOR
    self.aimField = (AimField and AimField.Create) and AimField.Create() or nil
    self.trackingBuffers = self:ensureTrackingBuffers(self.mountCount)

    -- Lazy compatibility proxy for external UI/testbed inspection of battery.trackingByMount[mountId]
    local batteryRef = self
    self.trackingByMount = setmetatable({}, {
        __index = function(_, mountId)
            return batteryRef:getMountTracking(mountId)
        end,
    })

    self.manualTrigger = false
    self._assignStamp = 0
    self._rescoreTimer = 0
    self._lastCandidateCount = 0
    self._lastFocusTargetEntity = nil
    self._lastMountFocus = {}
    self._hasValidAssignment = false
    if options.aiActive ~= nil then
        self:setAIActive(options.aiActive)
    end
end)

local MODEL_NAME_BY_CODE = {
    [1] = "intercept",
    [2] = "closest-approach",
    [3] = "beam-direct",
}

---Allocate or resize flat Structure-of-Arrays tracking buffers for `mountCount` mounts.
---@param mountCount integer
---@return WeaponTrackingBuffers
function WeaponBattery:ensureTrackingBuffers(mountCount)
    local cap = math.max(1, mountCount or 0)
    local buf = self.trackingBuffers
    if buf and buf.capacity >= cap then
        return buf
    end
    local size = cap + 1
    ---@type WeaponTrackingBuffers
    local newBuf = {
        capacity = cap,
        active = false,
        generation = 0,
        weapon = {},
        targetBody = {},
        swayBasis = {},
        hasSolution = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        aimReady = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        modelCode = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        hasTargetPointLocal = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        hasSwayBasis = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        ready = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        fireable = ffi.new("uint8_t[?]", size) --[[@as integer[] ]],
        warmTime = ffi.new("double[?]", size) --[[@as number[] ]],
        srcX = ffi.new("double[?]", size) --[[@as number[] ]],
        srcY = ffi.new("double[?]", size) --[[@as number[] ]],
        srcZ = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtX = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtY = ffi.new("double[?]", size) --[[@as number[] ]],
        tgtZ = ffi.new("double[?]", size) --[[@as number[] ]],
        locX = ffi.new("double[?]", size) --[[@as number[] ]],
        locY = ffi.new("double[?]", size) --[[@as number[] ]],
        locZ = ffi.new("double[?]", size) --[[@as number[] ]],
        aimX = ffi.new("double[?]", size) --[[@as number[] ]],
        aimY = ffi.new("double[?]", size) --[[@as number[] ]],
        aimZ = ffi.new("double[?]", size) --[[@as number[] ]],
        offX = ffi.new("double[?]", size) --[[@as number[] ]],
        offY = ffi.new("double[?]", size) --[[@as number[] ]],
        offZ = ffi.new("double[?]", size) --[[@as number[] ]],
        angX = ffi.new("double[?]", size) --[[@as number[] ]],
        angY = ffi.new("double[?]", size) --[[@as number[] ]],
        solTime = ffi.new("double[?]", size) --[[@as number[] ]],
        solConf = ffi.new("double[?]", size) --[[@as number[] ]],
        swayPhase = ffi.new("double[?]", size) --[[@as number[] ]],
        swayTime = ffi.new("double[?]", size) --[[@as number[] ]],
        pdShotIndices = {},
        planShotIndices = {},
        planShots = {},
        pdPlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        firePlan = { shots = {}, nextIndex = 1, startIndex = 1 },
        weaponByMount = {},
        losSrc = Position(0, 0, 0),
        losTgt = Position(0, 0, 0),
    }
    self.trackingBuffers = newBuf
    return newBuf
end

---Cached weapon resolution for mount `mountIndex` (avoids per-tick table allocations).
---@param mountIndex integer
---@return WeaponDefinition
function WeaponBattery:getResolvedWeapon(mountIndex)
    local mount = self.turrets[mountIndex]
    local turret = mount.component
    local cached = self.mountWeapons[mountIndex]
    if cached
        and self.mountWeaponIds[mountIndex] == turret.weaponId
        and self.mountWeaponRefs[mountIndex] == turret.weaponRef
    then
        return cached
    end
    local resolved = WeaponSystem:resolveWeapon(turret)
    self.mountWeapons[mountIndex] = resolved
    self.mountWeaponIds[mountIndex] = turret.weaponId
    self.mountWeaponRefs[mountIndex] = turret.weaponRef
    local longestRange = LoadoutRangePolicy.effectiveWeaponRange(self.weapon)
    for i = 1, self.mountCount do
        local r = LoadoutRangePolicy.effectiveWeaponRange(self.mountWeapons[i])
        if r > longestRange then longestRange = r end
    end
    self.longestRange = longestRange
    return resolved
end

---Materialize a WeaponFireSolution table from flat buffers (called only at spawn time or lazy inspection).
---@param mountIndex integer
---@return WeaponFireSolution|nil
function WeaponBattery:materializeFireSolution(mountIndex)
    local buf = self.trackingBuffers
    if not buf or not buf.active or buf.hasSolution[mountIndex] == 0 then
        return nil
    end
    local targetPointLocal = nil
    if buf.hasTargetPointLocal[mountIndex] == 1 then
        targetPointLocal = Vec3f(buf.locX[mountIndex], buf.locY[mountIndex], buf.locZ[mountIndex])
    end
    local swayBasis = nil
    if buf.hasSwayBasis[mountIndex] == 1 then
        swayBasis = buf.swayBasis[mountIndex]
    end
    return {
        time = buf.solTime[mountIndex],
        position = Position(buf.aimX[mountIndex], buf.aimY[mountIndex], buf.aimZ[mountIndex]),
        aimOffset = Vec3f(buf.offX[mountIndex], buf.offY[mountIndex], buf.offZ[mountIndex]),
        aimAngles = Vec3f(buf.angX[mountIndex], buf.angY[mountIndex], 0),
        targetPoint = Position(buf.tgtX[mountIndex], buf.tgtY[mountIndex], buf.tgtZ[mountIndex]),
        targetPointLocal = targetPointLocal,
        swayPhase = buf.swayPhase[mountIndex],
        swayTime = buf.swayTime[mountIndex],
        swayBasis = swayBasis,
        confidence = buf.solConf[mountIndex],
        model = MODEL_NAME_BY_CODE[buf.modelCode[mountIndex]] or "intercept",
    }
end

---Lazy compatibility accessor for UI/testbeds inspecting per-mount tracking state.
---@param mountId string
---@return WeaponMountTracking|nil
function WeaponBattery:getMountTracking(mountId)
    local idx = self.mountIndexById and self.mountIndexById[mountId]
    local buf = self.trackingBuffers
    if not idx or not buf or not buf.active then
        return nil
    end
    local targetBody = buf.targetBody[idx]
    if not targetBody then
        return nil
    end
    local solution = self:materializeFireSolution(idx)
    local aim = nil
    if solution then
        local turret = self.turrets[idx].component
        aim = {
            yaw = turret.yaw,
            pitch = turret.pitch,
            desiredYaw = turret.desiredYaw,
            desiredPitch = turret.desiredPitch,
            rawDesiredYaw = turret.desiredYaw,
            rawDesiredPitch = turret.desiredPitch,
            aimError = turret.aimError or 0,
            withinLimits = turret.withinAimLimits == true,
            ready = buf.aimReady[idx] == 1,
        }
    end
    return {
        weapon = buf.weapon[idx],
        solution = solution,
        aimPosition = Position(buf.aimX[idx], buf.aimY[idx], buf.aimZ[idx]),
        aim = aim,
        sourcePosition = Position(buf.srcX[idx], buf.srcY[idx], buf.srcZ[idx]),
        targetPoint = Position(buf.tgtX[idx], buf.tgtY[idx], buf.tgtZ[idx]),
        targetBody = targetBody,
    }
end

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
    local mountCount = self.mountCount
    local turrets = self.turrets
    local mountTargetBodies = self.mountTargetBodies
    local mountTargetRecords = self.mountTargetRecords
    local mountTargetSurfaces = self.mountTargetSurfaces
    local mountTargetPointSeeds = self.mountTargetPointSeeds
    local mountTargetTrackKeys = self.mountTargetTrackKeys
    local mountTargetByMount = self.mountTargetByMount

    if candidateCount == 0 then
        if self.hasMountTargets then
            for i = 1, mountCount do
                mountTargetBodies[i] = nil
                mountTargetRecords[i] = nil
                mountTargetSurfaces[i] = nil
                mountTargetPointSeeds[i] = nil
                mountTargetTrackKeys[i] = nil
                if mountTargetByMount then
                    mountTargetByMount[turrets[i].mountId] = nil
                end
            end
            self.hasMountTargets = false
        end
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

    local mountRoles = self.mountRoles
    local mountFocus = self.mountFocus
    local lastMountFocus = self._lastMountFocus
    local focusTargetEntity = self.focusTargetEntity
    local rangeScale = LoadoutRangePolicy.batteryRangeScale(self)
    local range = math.max(self.longestRange or 0, self.weapon and self.weapon.range or 0) * 0.95 * rangeScale
    local rangeSquared = range * range

    -- Check if we can throttle full per-mount target re-scoring this tick
    local canReuse = dt ~= nil and dt > 0
        and self._hasValidAssignment
        and (self._rescoreTimer + dt) < TARGET_RESCORE_INTERVAL
        and candidateCount == self._lastCandidateCount
        and focusTargetEntity == self._lastFocusTargetEntity
    if canReuse then
        local stamp = self._assignStamp + 1
        self._assignStamp = stamp
        for c = 1, candidateCount do
            candidates[c]._assignStamp = stamp
        end
        for i = 1, mountCount do
            local mount = turrets[i]
            local mountId = mount.mountId
            if mountFocus[mountId] ~= lastMountFocus[mountId] then
                canReuse = false
                break
            end
            if mount and mount.body then
                local assigned = mountTargetRecords[i]
                if not assigned
                    or assigned._assignStamp ~= stamp
                    or assigned.enabled == false
                    or not assigned.position
                then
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
        self._lastFocusTargetEntity = focusTargetEntity
        local hasAny = false
        for i = 1, mountCount do
            local mount = turrets[i]
            local mountId = mount.mountId
            local focusOverride = mountFocus[mountId]
            lastMountFocus[mountId] = focusOverride
            if mount and mount.body then
                local origin = mount.body:getPos()
                local chosen = WeaponSystem:chooseBestTarget(
                    mount,
                    candidates,
                    origin,
                    range,
                    mountRoles[i],
                    focusOverride or focusTargetEntity)
                    -- Nothing in range: track the nearest so the turret stays ready
                    or WeaponSystem:selectNearestTarget(origin, candidates, math.huge)
                if chosen then
                    resolveTargetShape(chosen)
                    local trackKey = chosen.trackKey
                    if not trackKey then
                        trackKey = tostring(chosen.id)
                        chosen.trackKey = trackKey
                    end
                    mountTargetBodies[i] = chosen.body
                    mountTargetRecords[i] = chosen
                    mountTargetSurfaces[i] = chosen.surface
                    mountTargetPointSeeds[i] = chosen.targetPointSeed
                    mountTargetTrackKeys[i] = trackKey
                    if mountTargetByMount then
                        mountTargetByMount[mountId] = chosen.body
                    end
                    hasAny = true
                else
                    mountTargetBodies[i] = nil
                    mountTargetRecords[i] = nil
                    mountTargetSurfaces[i] = nil
                    mountTargetPointSeeds[i] = nil
                    mountTargetTrackKeys[i] = nil
                    if mountTargetByMount then
                        mountTargetByMount[mountId] = nil
                    end
                end
            end
        end
        self.hasMountTargets = hasAny
        self._hasValidAssignment = hasAny
    end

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
    local turrets = self.turrets
    for i = 1, self.mountCount do
        local turret = turrets[i]
        turret.body:setPos(bodyComponent:toWorldScaled(
            turret.bodyLocalPosition or turret.localPosition))
        turret.body:setRot(parentRotation * turret.localRotation)
    end
end

---The contact a mount engages, else the battery's focus.
---@return Entity|nil entity, RigidBody|nil body
---@param mountId string
function WeaponBattery:getMountTarget(mountId)
    local idx = self.mountIndexById and self.mountIndexById[mountId]
    if idx then
        local record = self.mountTargetRecords[idx]
        if record then
            return record.entity, record.body
        end
    else
        local body = self.mountTargetByMount and self.mountTargetByMount[mountId]
        local record = body and self.mountTargetEntities and self.mountTargetEntities[body]
        if record then
            return record.entity, record.body
        end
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
    if self.mountTargetBodies then
        for i = 1, self.mountCount do
            self.mountTargetBodies[i] = nil
            self.mountTargetRecords[i] = nil
            self.mountTargetSurfaces[i] = nil
            self.mountTargetPointSeeds[i] = nil
            self.mountTargetTrackKeys[i] = nil
            if self.mountTargetByMount and self.turrets[i] then
                self.mountTargetByMount[self.turrets[i].mountId] = nil
            end
        end
    end
    self.hasMountTargets = false
    if self.trackingBuffers then
        self.trackingBuffers.active = false
    end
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
