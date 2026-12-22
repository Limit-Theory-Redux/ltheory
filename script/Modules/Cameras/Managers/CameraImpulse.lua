--- Centralized camera impulse dispatcher: translates named gameplay events
--- (incoming weapon hits, nearby ship explosions, wreck debris collisions,
--- system jumps) into `CameraShake:addTrauma` calls through
--- `CameraManager:getShake()`.
---
--- Profiles live in `Config.render.speedFeel.impulses`. Every impulse is gated
--- and scaled by `GameState.render.speedShake` and
--- `GameState.render.shakeIntensity` (independent of
--- `GameState.render.speedIntensity`), with optional world-space distance
--- attenuation, per-event cooldown gaps, and soft trauma caps so rapid combat
--- events never saturate the camera.
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

---@class (exact) CameraImpulse
---@field getIntensity fun(): number
---@field attenuation fun(pos: Position|{ x: number, y: number, z: number }, refDist: number, maxDist: number, exponent?: number): number
---@field emit fun(eventName: string, strength?: number, pos?: Position|{ x: number, y: number, z: number }, sizeClass?: string): number
---@field reset fun(clearCooldowns?: boolean)
local CameraImpulse = {}

---@type table<string, number>
local lastEmitted = {}

---@param x number
---@return number
local function clamp01(x)
    if x < 0 then return 0 end
    if x > 1 then return 1 end
    return x
end

---@return number now seconds from Engine clock (0 if unavailable)
local function nowSeconds()
    if Engine and Engine.getTime then
        return Engine:getTime()
    end
    return 0
end

--- Effective camera shake intensity multiplier from Settings (0 when shake is
--- disabled, intensity <= 0, or the game is paused). Defaults to 1.0 when
--- `GameState.render.shakeIntensity` is unset (older `user.ini` files).
---@return number intensity
function CameraImpulse.getIntensity()
    if not GameState or not GameState.render then
        return 0
    end
    if GameState.paused then
        return 0
    end
    if GameState.render.speedShake ~= true then
        return 0
    end
    local intensity = GameState.render.shakeIntensity
    if intensity == nil then
        intensity = 1.0
    end
    if intensity <= 0 then
        return 0
    end
    return intensity
end

--- World-space distance attenuation relative to `CameraManager:getEye()`.
--- Returns 0 at or beyond `maxDist`, and 1 at zero distance.
---@param pos Position|{ x: number, y: number, z: number } world position with x, y, z fields
---@param refDist number reference distance in game units
---@param maxDist number cutoff distance in game units
---@param exponent number|nil falloff exponent (default 1.35, matching Sfx.playExplosion)
---@return number attenuation 0..1
function CameraImpulse.attenuation(pos, refDist, maxDist, exponent)
    if not pos or not refDist or not maxDist or refDist <= 0 or maxDist <= 0 then
        return 1.0
    end
    if CameraManager.getActiveCameraName and not CameraManager:getActiveCameraName() then
        return 0
    end
    local eye = CameraManager:getEye()
    if not eye then
        return 0
    end
    local dx = pos.x - eye.x
    local dy = pos.y - eye.y
    local dz = pos.z - eye.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist >= maxDist then
        return 0
    end
    return 1.0 / (1.0 + (dist / refDist) ^ (exponent or 1.35))
end

--- Dispatch a named camera impulse event (`shieldHit`, `hullHit`, `explosion`,
--- `debrisImpact`, `jumpDepart`, `jumpArrive`).
--- Takes scalar/existing arguments to avoid per-call table allocations on hot
--- combat paths.
---@param eventName string key in `Config.render.speedFeel.impulses`
---@param strength number|nil optional scalar driver (e.g. hit or debris damage)
---@param pos Position|{ x: number, y: number, z: number }|nil optional world position for distance falloff
---@param sizeClass string|nil optional size class key (`small`, `medium`, `large`, `capital`)
---@return number appliedTrauma trauma actually added to `CameraShake` (0 if suppressed)
function CameraImpulse.emit(eventName, strength, pos, sizeClass)
    local intensity = CameraImpulse.getIntensity()
    if intensity <= 0 then
        return 0
    end
    if Meridian and Meridian.docked then
        return 0
    end

    local speedFeel = Config and Config.render and Config.render.speedFeel
    local impulses = speedFeel and speedFeel.impulses
    local profile = impulses and impulses[eventName]
    if not profile then
        return 0
    end

    -- Resolve optional size-class sub-profile (e.g. ship explosions)
    local spec = profile
    if profile.bySizeClass then
        spec = profile.bySizeClass[sizeClass]
            or profile.bySizeClass[profile.defaultSizeClass or "medium"]
        if not spec then
            return 0
        end
    end

    -- Compute raw trauma before attenuation and intensity scaling
    local rawTrauma = 0
    if spec.trauma then
        rawTrauma = spec.trauma
    elseif spec.baseTrauma then
        local damageRef = spec.damageRef or 1
        local frac = damageRef > 0 and clamp01((strength or 0) / damageRef) or 0
        rawTrauma = spec.baseTrauma + (spec.damageTrauma or 0) * frac
        if spec.maxSingle and rawTrauma > spec.maxSingle then
            rawTrauma = spec.maxSingle
        end
    end
    if rawTrauma <= 0 then
        return 0
    end

    -- Distance attenuation before cooldown check so out-of-range events never
    -- starve nearby ones.
    local refDist = spec.refDist or profile.refDist
    local maxDist = spec.maxDist or profile.maxDist
    if pos and refDist and maxDist then
        local atten = CameraImpulse.attenuation(pos, refDist, maxDist, spec.falloffExponent or profile.falloffExponent)
        if atten <= 0 then
            return 0
        end
        rawTrauma = rawTrauma * atten
    end

    -- Per-event minimum cooldown gap
    local minGap = spec.minGap or profile.minGap or 0
    if minGap > 0 then
        local now = nowSeconds()
        local last = lastEmitted[eventName]
        if last and now - last < minGap then
            return 0
        end
        lastEmitted[eventName] = now
    end

    local shake = CameraManager:getShake()
    if not shake then
        return 0
    end

    local scaled = rawTrauma * intensity
    local cap = spec.cap or profile.cap or 1.0
    -- At reduced intensity (< 1.0), scale the cap proportionally; above 1.0,
    -- keep the profile cap so rapid salvos cannot pin trauma at 1.0.
    local effectiveCap = cap * math.min(1.0, intensity)
    local current = shake.trauma or 0
    if current >= effectiveCap then
        return 0
    end

    local delta = math.min(scaled, effectiveCap - current)
    if delta <= 0 then
        return 0
    end
    shake:addTrauma(delta)
    return delta
end

--- Stop active camera shake immediately (pause, docking, scene teardown).
---@param clearCooldowns boolean|nil if true, also clear per-event cooldown timestamps
function CameraImpulse.reset(clearCooldowns)
    local shake = CameraManager:getShake()
    if shake then
        shake:reset()
    end
    if clearCooldowns then
        for key in pairs(lastEmitted) do
            lastEmitted[key] = nil
        end
    end
end

return CameraImpulse
