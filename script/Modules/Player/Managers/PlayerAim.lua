local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PaniniProjection = require("Shared.Helpers.PaniniProjection")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ContactNames = require("Modules.Sensors.ContactNames")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local Registry = require("Core.ECS.Registry")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local WeaponTrackingSystem = require("Modules.Constructs.Systems.WeaponTrackingSystem")
local PlayerWeaponGroups = require("Modules.Player.Managers.PlayerWeaponGroups")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---How the player aims the ship's weapons by hand. Each frame (`update`, after the player controller):
---- **The aim ray**: from the camera's eye through the flight's cursor (chase and first person), else
---  along the ship's nose. The guns converge on the point of the ray at the target's depth, else on
---  what the ray meets (a rock, a hull); over empty space they fire parallel to it.
---- **The ship's motion**: over empty space a shot carries the ship's velocity, so that the stream runs to
---  the cursor however the ship moves; with something solid under the cursor it carries none, and hits
---  that point (`state.carry`, what the shots take of the velocity).
---- **The target**: the one the player picked (`targetNearestReticle`, `pick`, `clearTarget`), else the hostile
---  contact whose lead point lies nearest the aim ray within the assist cone.
---- **The lead**: for each kind of weapon in the picked weapon group (`PlayerWeaponGroups`), where its
---  shot meets the target (`WeaponTrackingSystem:solveIntercept` on the target's motion track): a
---  projectile's intercept, a beam's target itself, a missile's intercept at its launch speed.
---- **The assist**: the Aim Assist setting's strength (0 off .. 1 full) and its cone. Within the cone
---  the guns' aim is pulled from the ray's point to the lead (`weightOf`); at full strength and within
---  half the cone they aim at the lead itself. A missile launcher locks a target kept within its seeker
---  cone for its lock time; a locked missile homes, an unlocked one flies straight.
---- **The mining laser**, fired by hand: pointed along the aim ray within its gimbal, or at the rock
---  with ore in the cone.
---
---The player's battery (`WeaponBattery:setManualAim`) reads `state` and fires the picked group's
---mounts (`state.firing`) whenever the trigger is held, at the target or at nothing. The HUD reads
---`feed` (the `aim` HUD feed).
---@class PlayerAim
---@overload fun(self: PlayerAim): PlayerAim class internal
---@overload fun(): PlayerAim class external
local PlayerAim = Class("PlayerAim", function(self)
    self:clear()
end)

local EPS = 1e-6

---The aim's configuration (`Config.game.playerAim`), with its defaults.
---@return table
local function config()
    return Config.game.playerAim
end

---The Aim Assist setting: its strength, 0 (off) to 1 (full), and its cone's half-angle in radians.
---@return number strength
---@return number cone
function PlayerAim.assistSetting()
    local cfg = config()
    local strength = GameState.input.aimAssist
    if strength == nil then strength = cfg.assist end
    local degrees = GameState.input.aimAssistCone or cfg.coneDeg
    return Math.Clamp(strength, 0, 1), math.rad(Math.Clamp(degrees, cfg.coneMinDeg, cfg.coneMaxDeg))
end

---How much the assist pulls the aim to a lead `angle` radians off the aim ray: the strength within
---half the cone, fading to nothing at its edge.
---@param angle number
---@param strength number
---@param cone number
---@return number weight 0..1
function PlayerAim.weightOf(angle, strength, cone)
    if strength <= 0 or cone <= 0 or angle >= cone then return 0 end
    local inner = cone * 0.5
    if angle <= inner then return strength end
    local t = (angle - inner) / (cone - inner)
    return strength * (1 - t * t * (3 - 2 * t))
end

---The kind of aim a weapon takes: "beam", "missile" (a guided projectile) or "projectile".
---@param weapon table
---@return string
function PlayerAim.kindOf(weapon)
    local effect = weapon and weapon.effect
    if not effect then return "projectile" end
    if effect.kind == Enums.Weapon.Effect.Beam then return "beam" end
    if effect.guidance then return "missile" end
    return "projectile"
end

---Forgets the target, the lock and the aim (a new game, another ship).
function PlayerAim:clear()
    ---@type Entity|nil the target the player picked
    self.picked = nil
    ---@type table|nil the target's motion track (`trackOf`)
    self.track = nil
    ---@type number the last frame's time, in which the bodies moved to where they are
    self.lastDt = 0
    ---@type WeaponBattery|nil the battery that aims
    self.battery = nil
    self.lock = { id = nil, held = 0, locked = false }
    ---@type table|nil what the battery reads (see `update`)
    self.state = nil
    ---@type table|nil the `aim` HUD feed
    self.feed = nil
    ---@type number|nil one over the depth the guns converge at, as eased (`convergeDepth`)
    self.inverseDepth = nil
    ---@type number|nil the share of the ship's velocity the shots take (`carryOf`)
    self.carryShare = nil
    self.cycle = {}
end

local function bodyOf(entity)
    local rb = entity and entity:isValid() and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

local function alive(entity)
    if not entity or not entity:isValid() then return false end
    local health = entity:get(CoreComponents.Health)
    return not (health and health:isDestroyed())
end

local function normalized(x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < EPS then return nil end
    return (Vec3f(x / l, y / l, z / l))
end

---The angle between unit direction `dir` and the direction from `from` to `p`.
local function angleTo(from, dir, p)
    local d = normalized(p.x - from.x, p.y - from.y, p.z - from.z)
    if not d then return 0 end
    return (math.acos(Math.Clamp(d.x * dir.x + d.y * dir.y + d.z * dir.z, -1, 1)))
end

---The world direction through a point of the window (logical pixels), from the active camera: the
---camera's own rotation and field of view, through the Panini projection back to the rendered frame.
---@param px number
---@param py number
---@return Vec3f|nil
function PlayerAim.directionThrough(px, py)
    local W, H = Window:width(), Window:height()
    if W <= 0 or H <= 0 then return nil end
    local fwd, right, up = CameraManager:getForward(), CameraManager:getRight(), CameraManager:getUp()
    if not fwd then return nil end
    local nx, ny = 2 * px / W - 1, 1 - 2 * py / H
    local panini = CameraManager:getPanini()
    if panini then nx, ny = PaniniProjection.toFrame(nx, ny, panini) end
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local sx, sy = nx * tanHalf * W / H, ny * tanHalf
    return normalized(fwd.x + right.x * sx + up.x * sy, fwd.y + right.y * sx + up.y * sy,
        fwd.z + right.z * sx + up.z * sy)
end

---The aim ray: its origin (the eye, or the ship), its direction, and whether it goes through the
---flight's cursor.
---@param player PlayerController
---@param shipBody RigidBody
---@return Position origin, Vec3f dir, boolean cursor
function PlayerAim:aimRay(player, shipBody)
    local x, y = player:aimMarker()
    local eye = CameraManager:getEye()
    if x and eye and player:isPiloting() then
        local dir = PlayerAim.directionThrough(x, y)
        if dir then return eye, dir, true end
    end
    local p = shipBody:getPos()
    return Position(p.x, p.y, p.z), shipBody:getRot():getForward(), false
end

local function mostMountsFirst(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.speed > b.speed
end

---The weapons on the battery's mounts that fire (`firing`; nil: every mount), one lead group per kind
---and speed: { kind, speed, range, weapon, count }, the most mounts first.
---@param battery WeaponBattery
---@param firing table<string, boolean>|nil
---@return table[]
local function leadGroups(battery, firing)
    local groups, byKey = {}, {}
    for _, mount in ipairs(battery.turrets or {}) do
        local weapon = (not firing or firing[mount.mountId]) and WeaponSystem:resolveWeapon(mount.component)
        if weapon then
            local kind = PlayerAim.kindOf(weapon)
            local speed = kind ~= "beam" and weapon.effect.speed or 0
            local key = kind .. ":" .. string.format("%.4g", speed)
            local group = byKey[key]
            if not group then
                group = { kind = kind, speed = speed, range = weapon.range or 0, weapon = weapon, count = 0,
                    guidance = weapon.effect.guidance }
                byKey[key] = group
                groups[#groups + 1] = group
            end
            group.count = group.count + 1
            group.range = math.max(group.range, weapon.range or 0)
        end
    end
    table.sort(groups, mostMountsFirst)
    return groups
end

---Where the cursor is put for a group's shot to meet the target, from the ship: the intercept on the
---target's track of a shot that moves with the ship (`originVelocity`), less what the ship's motion
---carries the shot; the target itself for a beam; nil when no shot can catch it.
---@param group table
---@param track table
---@param origin Position
---@param originVelocity Vec3f
---@param targetBody RigidBody
---@return Position|nil point, number time
local function leadOf(group, track, origin, originVelocity, targetBody)
    if group.kind == "beam" or group.speed <= EPS then
        local p = targetBody:getPos()
        return Position(p.x, p.y, p.z), 0
    end
    local cfg = track.config
    local solution = WeaponTrackingSystem:solveIntercept(origin, originVelocity, track, Vec3f(0, 0, 0),
        targetBody.getScale and targetBody:getScale() or 1, group.speed, cfg, group.range, group.warm)
    if not solution then return nil, 0 end
    local at, t, v = solution.position, solution.time, originVelocity
    return Position(at.x - v.x * t, at.y - v.y * t, at.z - v.z * t), t
end

-- The tracking constants for the target's motion track (as a weapon without its own would have).
local TRACK_CONFIG = {
    predictionHorizon = 8.0, turnRateFloor = 0.0005, turnRateLimit = 8.0, predictionDamping = 0.35,
}

---The contact records the assist and the picking consider: the battery's hostile candidates, and the
---picked target's even when it isn't one.
---@param battery WeaponBattery
---@return table[]
function PlayerAim:contactsOf(battery)
    local list = {}
    for _, record in ipairs(battery.targetCandidates or {}) do list[#list + 1] = record end
    return list
end

---Every live Targetable contact but the player's ship, within `range` of `origin` (for picking).
---@param ship Entity
---@param origin Position
---@param range number
---@return table[] { entity, body }
local function targetablesNear(ship, origin, range)
    local list = {}
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        if entity.id ~= ship.id and targetable:isEnabled() and alive(entity) then
            local body = bodyOf(entity)
            if body then
                local p = body:getPos()
                local dx, dy, dz = p.x - origin.x, p.y - origin.y, p.z - origin.z
                if dx * dx + dy * dy + dz * dz <= range * range then
                    list[#list + 1] = { entity = entity, body = body, id = entity.id }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---Picks the contact nearest the aim ray within `cone` (radians; default the picking cone), the next
---one on each call while the aim stays (cycling by angle); clears the target when there is none.
---@param ship Entity
---@param cone number|nil
---@return Entity|nil
function PlayerAim:targetNearestReticle(ship, cone)
    local ray = self.ray
    local body = bodyOf(ship)
    if not ray or not body then return nil end
    cone = cone or math.rad(config().pickConeDeg)
    local range = ScaleConfig:toGameUnits(config().pickRangeM, "starSystem")
    local ranked = {}
    for _, record in ipairs(targetablesNear(ship, body:getPos(), range)) do
        local angle = angleTo(ray.origin, ray.dir, record.body:getPos())
        if angle <= cone then
            record.angle = angle
            ranked[#ranked + 1] = record
        end
    end
    table.sort(ranked, function(a, b)
        if a.angle ~= b.angle then return a.angle < b.angle end
        return a.id < b.id
    end)
    if #ranked == 0 then
        self.picked = nil
        return nil
    end
    -- Again with the same contacts in the cone: the next one after the picked target.
    local index = 1
    if self.picked then
        for i, record in ipairs(ranked) do
            if record.entity.id == self.picked.id then index = i % #ranked + 1 break end
        end
    end
    self.picked = ranked[index].entity
    return self.picked
end

---Picks `entity` as the target (one the player pointed at: `FlightPointer`), while it is a target.
---@param entity Entity
---@return boolean picked
function PlayerAim:pick(entity)
    local targetable = entity and entity:isValid() and entity:get(ConstructComponents.Targetable)
    if not (targetable and targetable:isEnabled() and alive(entity)) then return false end
    self.picked = entity
    return true
end

---Drops the picked target.
function PlayerAim:clearTarget()
    self.picked = nil
end

---The target the player picked, while it lives and is a target (a ship far off goes to sleep, no
---longer one: `DormantShipSystem`).
---@return Entity|nil
function PlayerAim:getPicked()
    local picked = self.picked
    local targetable = picked and picked:isValid() and picked:get(ConstructComponents.Targetable)
    if picked and not (alive(picked) and targetable and targetable:isEnabled()) then self.picked = nil end
    return self.picked
end

-- How long the target's acceleration is averaged over (seconds): a pilot's small corrections don't throw the lead
-- about, a turn it holds counts.
local ACCELERATION_S = 0.25

---Brings the target's motion track (`WeaponTrackingSystem`'s, its config attached) up to the frame and returns it.
---Its velocity is the body's own. Its acceleration is the change of that over the last frame's time, `moved`, in
---which the bodies moved to where they are now: this frame's time is still to come, and another one.
---@param entity Entity
---@param body RigidBody
---@param moved number seconds
---@return table track
function PlayerAim:trackOf(entity, body, moved)
    local p, v, w = body:getPos(), body:getVelocity(), body:getVelocityA()
    local track = self.track
    if not track or track.id ~= entity.id then
        track = { id = entity.id, config = TRACK_CONFIG, confidence = 1, velocity = Vec3f(v.x, v.y, v.z),
            acceleration = Vec3f(0, 0, 0) }
        self.track = track
    elseif moved > EPS then
        -- A new track's first change is taken whole: averaged in from none, its lead lags.
        local a, last = track.acceleration, track.velocity
        local k = track.measured and 1 - math.exp(-moved / ACCELERATION_S) or 1
        track.measured = true
        a.x = a.x + ((v.x - last.x) / moved - a.x) * k
        a.y = a.y + ((v.y - last.y) / moved - a.y) * k
        a.z = a.z + ((v.z - last.z) / moved - a.z) * k
        last.x, last.y, last.z = v.x, v.y, v.z
    end
    track.position = Position(p.x, p.y, p.z)
    track.rotation = body:getRot()
    track.angularVelocity = Vec3f(w.x, w.y, w.z)
    return track
end

---The candidate whose lead (for the first group) is nearest the aim ray within the cone, and its angle.
local function assistCandidate(self, battery, groups, origin, velocity, cone)
    local best, bestAngle
    local ray = self.ray
    for _, record in ipairs(self:contactsOf(battery)) do
        if record.entity:isValid() and record.body then
            local p = record.body:getPos()
            local v = record.velocity or Vec3f()
            local lead = p
            local group = groups[1]
            if group and group.kind ~= "beam" and group.speed > EPS then
                local intercept = WeaponSystem:solveIntercept(origin, velocity, p, v, group.speed)
                lead = intercept and intercept.position or p
            end
            -- The contact itself counts too: the player aims at the ship as often as at its lead.
            local angle = math.min(angleTo(ray.origin, ray.dir, lead), angleTo(ray.origin, ray.dir, p))
            if angle <= cone and (not bestAngle or angle < bestAngle) then
                best, bestAngle = record, angle
            end
        end
    end
    return best, bestAngle
end

---Where the aim ray meets something solid within `reach` of the ship (the ship itself left out), and its
---body; nil without.
local function rayHit(world, origin, dir, reach, shipBody)
    if not world then return nil end
    local to = Position(origin.x + dir.x * reach, origin.y + dir.y * reach, origin.z + dir.z * reach)
    local hit = RaycastHelper:castSegment(world, origin, to, { ignoreBody = shipBody })
    if not hit then return nil end
    return hit.position, hit.body
end

-- The depth that stands for an endless one: guns a few hundred metres apart are parallel to each other at it.
local ENDLESS = 1e9

---The depth from the eye the guns converge at this frame: `hit`'s, else endless. Eased in inverse depth, in
---which the guns' angle changes evenly, so that they don't snap as the cursor slides onto a thing or off it.
---@param hit number|nil
local function convergeDepth(self, hit, dt)
    local want = hit and 1 / math.max(hit, 1) or 0
    local inverse = self.inverseDepth or want
    self.inverseDepth = inverse + (want - inverse) * (1 - math.exp(-3 * dt / config().carryBlendS))
    return 1 / math.max(self.inverseDepth, 1 / ENDLESS)
end

---What a hand-fired shot takes of the ship's velocity (its turning apart): none with something solid under the
---cursor, all of it over empty space, going from the one to the other over `carryBlendS`. The target's own
---hull is not solid here: its lead is worked out for a shot that takes all of it.
---@param velocity Vec3f
---@param solid boolean
---@return Vec3f
local function carryOf(self, velocity, solid, dt)
    local want = solid and 0 or 1
    local share, step = self.carryShare or want, dt / config().carryBlendS
    share = share < want and math.min(want, share + step) or math.max(want, share - step)
    self.carryShare = share
    return (Vec3f(velocity.x * share, velocity.y * share, velocity.z * share))
end

---The missile lock: kept while the target stays within the seeker cone round the aim ray, complete
---after the lock time.
local function updateLock(self, group, target, angle, dt)
    local lock = self.lock
    local cfg = config().missile
    local id = target and target.entity.id
    if not group or not id or angle > math.rad(cfg.seekerConeDeg) then
        lock.id, lock.held, lock.locked = nil, 0, false
        return lock
    end
    if lock.id ~= id then lock.id, lock.held, lock.locked = id, 0, false end
    local lockS = group.guidance and group.guidance.lockTime or cfg.lockS
    lock.held = lock.held + dt
    lock.progress = math.min(1, lock.held / math.max(lockS, EPS))
    lock.locked = lock.held >= lockS
    return lock
end

---The rock with ore nearest the aim ray within the cone and the laser's reach of the nose, or nil.
local function rockInCone(origin, dir, cone, nose, reach)
    local best, bestAngle
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local quantity = rock:get(Economy.Quantity)
        local body = quantity and quantity:getQuantity() > 0 and rock:get(Economy.Yield) and bodyOf(rock)
        if body then
            local c = body:getPos()
            local dx, dy, dz = c.x - nose.x, c.y - nose.y, c.z - nose.z
            local gap = math.sqrt(dx * dx + dy * dy + dz * dz) - body:getBoundingRadius()
            if gap <= reach then
                local angle = angleTo(origin, dir, c)
                if angle <= cone and (not bestAngle or angle < bestAngle) then best, bestAngle = body, angle end
            end
        end
    end
    return best
end

---Points the hand-fired mining laser (`MiningComponent.aimDirection`): along the aim ray's point
---within the gimbal round the nose, or at the rock with ore in the cone. Nothing while it is off.
local function aimMiningLaser(self, ship, shipBody, world, strength, cone)
    local mining = ship:get(Economy.Mining)
    if not mining or not mining.manual then return nil end
    local laser = ship:get(Economy.MiningLaser)
    local reach = laser and laser:getRange() or 0
    local cfg = config().mining
    local ray = self.ray
    local p, rot = shipBody:getPos(), shipBody:getRot()
    local nose = rot:getForward()
    local target = rayHit(world, ray.origin, ray.dir, reach * 2 + ray.toShip, shipBody)
    if strength > 0 then
        local rock = rockInCone(ray.origin, ray.dir, cone * cfg.coneScale, p, reach)
        if rock and not target then target = rock:getPos() end
    end
    if not target then
        local d = ray.toShip + reach
        target = Position(ray.origin.x + ray.dir.x * d, ray.origin.y + ray.dir.y * d, ray.origin.z + ray.dir.z * d)
    end
    local dir = normalized(target.x - p.x, target.y - p.y, target.z - p.z) or nose
    -- Within the gimbal round the nose.
    local gimbal = math.rad(cfg.gimbalDeg)
    local cosine = dir.x * nose.x + dir.y * nose.y + dir.z * nose.z
    if cosine < math.cos(gimbal) then
        local ox, oy, oz = dir.x - nose.x * cosine, dir.y - nose.y * cosine, dir.z - nose.z * cosine
        local side = normalized(ox, oy, oz)
        if side then
            dir = Vec3f(nose.x * math.cos(gimbal) + side.x * math.sin(gimbal),
                nose.y * math.cos(gimbal) + side.y * math.sin(gimbal),
                nose.z * math.cos(gimbal) + side.z * math.sin(gimbal))
        else
            dir = nose
        end
    end
    mining.aimDirection = dir
    local lasing = mining.lasing == true
    return { direction = dir, reach = reach, lasing = lasing, onVein = lasing and (mining.share or 0) >= cfg.onVeinShare }
end

---The aim this frame: call each frame after the player controller has moved the cursor (PreSim).
---Writes `state` for the player's battery and `feed` for the HUD; nil without a ship.
---@param player PlayerController
---@param battery WeaponBattery|nil the player's battery (`PlayerArmament.battery`)
---@param world Physics|nil for what the aim ray meets
---@param dt number
function PlayerAim:update(player, battery, world, dt)
    local ship = player and player:getShip()
    PlayerWeaponGroups:sync(ship, battery)
    local shipBody = bodyOf(ship)
    if not shipBody then
        self.state, self.feed, self.ray = nil, nil, nil
        return
    end
    local cfg = config()
    local strength, cone = PlayerAim.assistSetting()
    local origin, dir, cursor = self:aimRay(player, shipBody)
    local shipPos = shipBody:getPos()
    local toShip = math.max(0, (shipPos.x - origin.x) * dir.x + (shipPos.y - origin.y) * dir.y
        + (shipPos.z - origin.z) * dir.z)
    self.ray = { origin = origin, dir = dir, cursor = cursor, toShip = toShip }
    local moved = self.lastDt
    self.lastDt = dt

    local mining = aimMiningLaser(self, ship, shipBody, world, strength, cone)
    local armed = battery and battery:isValid()
    -- Only the picked weapon group's mounts fire, and only theirs lead and lock.
    local firing = PlayerWeaponGroups:firingMounts()
    local groups = armed and leadGroups(battery, firing) or {}
    local velocity = shipBody:getVelocity()

    -- The target: picked, else the assist's in the cone.
    local picked = self:getPicked()
    local target, assisted
    if picked then
        target = { entity = picked, body = bodyOf(picked), id = picked.id, picked = true }
    elseif armed and strength > 0 then
        local record = assistCandidate(self, battery, groups, shipPos, velocity, cone)
        if record then target = { entity = record.entity, body = record.body, id = record.id } assisted = true end
    end
    if target and not target.body then target = nil end

    -- The leads, one per weapon group, and the assist's weight on each.
    local leads = {}
    local track
    -- A track is only of a target followed frame by frame: one that was away starts anew.
    if not target then self.track = nil end
    if target then
        track = self:trackOf(target.entity, target.body, moved)
        for i, group in ipairs(groups) do
            self.warm = self.warm or {}
            group.warm = self.warm[group.kind .. group.speed] or {}
            self.warm[group.kind .. group.speed] = group.warm
            local point, time = leadOf(group, track, shipPos, velocity, target.body)
            if point then
                local angle = angleTo(origin, dir, point)
                local tp = target.body:getPos()
                local distance = math.sqrt((point.x - shipPos.x) ^ 2 + (point.y - shipPos.y) ^ 2
                    + (point.z - shipPos.z) ^ 2)
                leads[i] = {
                    kind = group.kind, speed = group.speed, point = point, time = time, angle = angle,
                    weight = PlayerAim.weightOf(angle, strength, cone * (cfg.coneScale[group.kind] or 1)),
                    inRange = distance <= group.range, range = group.range, count = group.count,
                    offset = Vec3f(point.x - tp.x, point.y - tp.y, point.z - tp.z),
                }
            end
        end
    end
    local first = leads[1]
    local lockGroup
    for _, group in ipairs(groups) do if group.kind == "missile" then lockGroup = group break end end
    local lock = updateLock(self, lockGroup, target, target and angleTo(origin, dir, target.body:getPos()) or math.huge,
        dt)

    -- The depth the guns converge at without a target: what the ray meets within their range, else none.
    local reach = 0
    for _, group in ipairs(groups) do reach = math.max(reach, group.range) end
    local hit, hitBody
    if armed then hit, hitBody = rayHit(world, origin, dir, toShip + reach, shipBody) end
    local solid = hit ~= nil and not (target and hitBody == target.body)
    local depth = convergeDepth(self, hit
        and math.sqrt((hit.x - origin.x) ^ 2 + (hit.y - origin.y) ^ 2 + (hit.z - origin.z) ^ 2) or nil, dt)

    self.state = {
        origin = origin, dir = dir, depth = depth, carry = carryOf(self, velocity, solid, dt),
        target = target, track = track, leads = leads, groups = groups, firing = firing,
        strength = strength, cone = cone, lock = lock,
        -- How much the assist pulls a weapon of `kind` to its lead `point` (seen from the aim ray).
        weightOf = function(kind, point)
            return PlayerAim.weightOf(angleTo(origin, dir, point), strength, cone * (cfg.coneScale[kind] or 1))
        end,
    }
    if armed then battery:setManualAim(self.state) end
    self.battery = armed and battery or nil

    local tp = target and target.body:getPos()
    local health = target and target.entity:get(CoreComponents.Health)
    local defense = target and target.entity:get(ConstructComponents.Defense)
    local targetable = target and target.entity:get(ConstructComponents.Targetable)
    self.feed = {
        cursor = cursor, origin = origin, dir = dir, depth = depth,
        strength = strength, cone = cone, armed = armed == true,
        firing = armed and battery.manualTrigger == true or false,
        guns = armed and battery.gunPoint or nil,
        target = target and {
            id = target.id, picked = target.picked == true, assisted = assisted == true,
            name = ContactNames.of(target.entity),
            position = Position(tp.x, tp.y, tp.z), radius = target.body:getBoundingRadius(),
            distance = math.sqrt((tp.x - shipPos.x) ^ 2 + (tp.y - shipPos.y) ^ 2 + (tp.z - shipPos.z) ^ 2),
            hull = health and health:getMaxHealth() > 0 and health:getCurrentHealth() / health:getMaxHealth() or nil,
            shield = defense and defense:getMaxShield() > 0 and defense:getCurrentShield() / defense:getMaxShield()
                or nil,
            sizeClass = targetable and targetable:getSizeClass() or nil,
        } or nil,
        leads = leads,
        lead = first,
        lock = lockGroup and { progress = lock.progress or 0, locked = lock.locked } or nil,
        mining = mining,
    }
end

---The `aim` feed as the frame is drawn, after the bodies moved: the target where it is now, its leads as far off it
---as they were worked out, and where the guns came to point. Drawn where they were before the move, they would
---tremble against the ship on the screen with every uneven frame.
---@return table|nil
function PlayerAim:feedNow()
    local feed, target = self.feed, self.state and self.state.target
    if not feed then return nil end
    if self.battery and self.battery:isValid() then feed.guns = self.battery.gunPoint end
    if feed.target and target and alive(target.entity) then
        local p = target.body:getPos()
        feed.target.position = Position(p.x, p.y, p.z)
        for _, lead in pairs(feed.leads) do
            local o = lead.offset
            lead.point = Position(p.x + o.x, p.y + o.y, p.z + o.z)
        end
    end
    return feed
end

return PlayerAim()
