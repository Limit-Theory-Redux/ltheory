--- Unified sensory feedback dispatcher: maps semantic gameplay event keys to
--- paired `Sfx.CUES` audio cues, optional `CameraImpulse` trauma profiles, and
--- optional shared per-event cooldown windows.
---
--- Keeps `Sfx.cue` and `CameraImpulse.emit` as the underlying primitives so all
--- volume, mute, pause, docked, and shake-intensity guards remain intact, while
--- providing one zero-allocation contract on hot combat paths and shared
--- deduplication across paired gameplay/UI transitions.
local Sfx = require("Shared.Audio.Sfx")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")

---@class FeedbackCueDef
---@field sfx string|nil key in `Sfx.CUES`
---@field impulse string|nil key in `Config.render.speedFeel.impulses`
---@field minGap number|nil shared per-event deduplication window in seconds
---@field defaultStrength number|nil fallback scalar strength passed to `CameraImpulse.emit` when caller omits `strength`
---@field gainScale number|nil optional gain multiplier passed to `Sfx.cue`

---@class FeedbackCue
local FeedbackCue = {}

---@type table<string, number>
local lastEmitted = {}

---@return number now seconds from Engine clock (0 if unavailable)
local function nowSeconds()
    if Engine and Engine.getTime then
        return Engine:getTime()
    end
    return 0
end

--- Declarative catalog of semantic gameplay feedback events.
---@type table<string, FeedbackCueDef>
FeedbackCue.EVENTS = {
    -- Combat & warp transitions
    shield_break          = { sfx = "shield_break",          impulse = "shieldBreak", minGap = 0.50 },
    hull_critical         = { sfx = "hull_critical",         impulse = "hullHit",     defaultStrength = 40, minGap = 0.80 },
    warp_charge           = { sfx = "warp_charge",           minGap = 0.50 },
    warp_engage           = { sfx = "warp_engage",           minGap = 0.50 },
    warp_disengage        = { sfx = "warp_disengage",        minGap = 0.50 },

    -- Flight, stealth, & sensors
    undock                = { sfx = "undock",                minGap = 0.40 },
    cloak_engage          = { sfx = "cloak_engage",          minGap = 0.35 },
    cloak_disengage       = { sfx = "cloak_disengage",       minGap = 0.35 },
    sensor_pulse          = { sfx = "sensor_pulse",          minGap = 0.25 },

    -- Exploration & anomalies
    anomaly_enter         = { sfx = "anomaly_enter",         minGap = 0.60 },
    anomaly_rough_transit = { sfx = "anomaly_rough_transit", impulse = "hullHit",     defaultStrength = 40, minGap = 0.40 },
    salvage_cache_unlock  = { sfx = "salvage_cache_unlock",  minGap = 0.45 },

    -- Missions, bounties, & contracts
    bounty_voucher        = { sfx = "bounty_voucher",        minGap = 0.80 },
    salvage_lead_complete = { sfx = "salvage_lead_complete", minGap = 0.60 },
    contract_complete     = { sfx = "contract_complete",     minGap = 0.60 },
    escort_failed         = { sfx = "escort_failed",         minGap = 0.80 },
    escort_complete       = { sfx = "escort_complete",       minGap = 0.80 },
    escort_wave_cleared   = { sfx = "escort_wave_cleared",   minGap = 0.60 },
    escort_ambush         = { sfx = "escort_ambush",         minGap = 0.80 },
}

--- Dispatch a semantic gameplay feedback event across its configured audio and
--- camera impulse channels. Uses scalar/existing arguments to avoid per-call
--- table allocations on hot combat paths.
---@param eventName string key in `FeedbackCue.EVENTS`
---@param strength number|nil optional scalar driver forwarded to `CameraImpulse.emit`
---@param pos Position|Vec3f|{ x: number, y: number, z: number }|nil optional world position forwarded to `CameraImpulse.emit`
---@param sizeClass string|nil optional size class forwarded to `CameraImpulse.emit`
---@return boolean emitted true if the event was dispatched (not unknown or deduplicated)
---@return number appliedTrauma trauma actually added to `CameraShake` (0 if none or suppressed)
function FeedbackCue.emit(eventName, strength, pos, sizeClass)
    local spec = eventName ~= nil and FeedbackCue.EVENTS[eventName] or nil
    if not spec then
        if Log and Log.Warn then
            Log.Warn("FeedbackCue.emit: unknown event '%s'", tostring(eventName))
        end
        return false, 0
    end

    local minGap = spec.minGap
    if minGap and minGap > 0 then
        local now = nowSeconds()
        local last = lastEmitted[eventName]
        if last and now - last < minGap then
            return false, 0
        end
        lastEmitted[eventName] = now
    end

    if spec.sfx then
        Sfx.cue(spec.sfx, spec.gainScale)
    end

    local appliedTrauma = 0
    if spec.impulse then
        local impulseStrength = strength ~= nil and strength or spec.defaultStrength
        appliedTrauma = CameraImpulse.emit(spec.impulse, impulseStrength, pos, sizeClass)
    end

    return true, appliedTrauma
end

--- Clear shared per-event deduplication timestamps (for scene teardown or tests).
function FeedbackCue.reset()
    for key in pairs(lastEmitted) do
        lastEmitted[key] = nil
    end
end

return FeedbackCue
