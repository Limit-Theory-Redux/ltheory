--- Ship AI voice announcer: single-channel priority queue over the pre-rendered
--- Ogg Vorbis voice clips in `res/sound/system/audio/voice/`.
---
--- Guarantees voice lines never talk over each other, lets critical warnings
--- preempt ambient chatter, deduplicates queued requests, enforces per-clip
--- cooldowns so rapid combat/hazard ticks never spam, and respects
--- `GameState.audio.{soundEnabled, masterVolume, voiceVolume}`.
---@class (exact) ShipVoiceClipSpec
---@field prio integer
---@field cd number
---@field cue? string

---@class (exact) ShipVoice
---@field CLIPS table<string, ShipVoiceClipSpec>
---@field play fun(key: string, opts?: { force?: boolean, cooldown?: number, priority?: integer, skipCue?: boolean }|nil): boolean
---@field update fun(dt: number)
---@field refreshVolume fun()
---@field reset fun(resetCooldowns?: boolean|nil)
---@field timeSince fun(key: string): number
local ShipVoice = {}

local FeedbackCue = require("Shared.Audio.FeedbackCue")

--- Priority tiers (higher wins / preempts lower):
---   4 = Critical / immediate interrupt (hull failure, hull critical, critical radiation)
---   3 = Urgent combat / threat warning (shields down, under attack, contraband, nemesis, losses)
---   2 = Active flight / action / milestone feedback (warp, jump, dock, cloak, kills, contracts)
---   1 = Ambient / exploration / system security announcement
---@type table<string, ShipVoiceClipSpec>
local CLIP_SPEC = {
    -- Combat & Ship Status
    shield_low            = { prio = 3, cd = 14.0, cue = "alert_warning" },
    shield_depleted       = { prio = 3, cd = 10.0, cue = "shield_break" },
    shield_online         = { prio = 2, cd = 10.0, cue = "alert_chime" },
    hull_damaged          = { prio = 3, cd = 14.0, cue = "alert_warning" },
    hull_critical         = { prio = 4, cd = 12.0, cue = "hull_critical" },
    hull_failure          = { prio = 4, cd = 5.0,  cue = "alert_hazard_critical" },
    target_destroyed      = { prio = 2, cd = 2.5,  cue = "alert_chime" },
    hostiles_detected     = { prio = 2, cd = 25.0, cue = "alert_warning" },
    under_attack          = { prio = 3, cd = 18.0, cue = "alert_hazard" },
    out_of_range          = { prio = 2, cd = 7.0,  cue = "alert_denied" },
    capacitor_low         = { prio = 2, cd = 10.0, cue = "alert_denied" },

    -- Navigation, Travel & Flight Systems
    warp_drive_charging   = { prio = 2, cd = 2.0,  cue = "warp_charge" },
    warp_drive_active     = { prio = 2, cd = 2.0,  cue = "warp_engage" },
    warp_drive_disengaged = { prio = 2, cd = 2.0,  cue = "warp_disengage" },
    jump_initiating       = { prio = 2, cd = 4.0,  cue = "jump_spool" },
    jump_complete         = { prio = 2, cd = 3.0,  cue = "jump_arrive" },
    jump_aborted          = { prio = 2, cd = 2.0,  cue = "alert_denied" },
    autopilot_engaged     = { prio = 2, cd = 2.0,  cue = "alert_chime" },
    autopilot_disengaged  = { prio = 2, cd = 2.0,  cue = "alert_chime" },
    destination_reached   = { prio = 2, cd = 2.0,  cue = "alert_chime" },
    cloak_active          = { prio = 2, cd = 1.5,  cue = "cloak_engage" },
    cloak_disengaged      = { prio = 2, cd = 1.5,  cue = "cloak_disengage" },
    enter_secure          = { prio = 1, cd = 4.0,  cue = "alert_chime" },
    enter_contested       = { prio = 1, cd = 4.0,  cue = "alert_chime" },
    enter_lawless         = { prio = 1, cd = 4.0,  cue = "alert_warning" },

    -- Docking, Stations & Operations
    docking_complete      = { prio = 2, cd = 2.0,  cue = "dock_engage" },
    undocking             = { prio = 2, cd = 2.0,  cue = "undock" },
    docking_denied        = { prio = 2, cd = 4.0,  cue = "alert_denied" },
    outpost_online        = { prio = 2, cd = 3.0,  cue = "alert_chime" },
    cargo_full            = { prio = 2, cd = 10.0, cue = "alert_denied" },
    asteroid_depleted     = { prio = 2, cd = 3.0,  cue = "alert_chime" },
    salvage_cleared       = { prio = 2, cd = 3.0,  cue = "alert_chime" },

    -- Exploration & Environmental Hazards
    radiation_high        = { prio = 3, cd = 16.0, cue = "alert_hazard" },
    radiation_critical    = { prio = 4, cd = 12.0, cue = "alert_hazard_critical" },
    anomaly_detected      = { prio = 1, cd = 4.0,  cue = "discovery_anomaly" },
    anomaly_collapsed     = { prio = 1, cd = 4.0,  cue = "alert_chime" },
    salvage_detected      = { prio = 1, cd = 4.0,  cue = "discovery_salvage" },
    hideout_identified    = { prio = 1, cd = 4.0,  cue = "alert_chime" },

    -- Law, Contracts, Crew & Fleet
    scan_detected         = { prio = 2, cd = 8.0,  cue = "alert_warning" },
    contraband_detected   = { prio = 3, cd = 6.0,  cue = "alert_hazard" },
    bounty_on_vessel      = { prio = 3, cd = 10.0, cue = "alert_warning" },
    bounty_eliminated     = { prio = 2, cd = 3.0,  cue = "bounty_voucher" },
    contract_complete     = { prio = 2, cd = 3.0,  cue = "contract_complete" },
    nemesis_inbound       = { prio = 3, cd = 10.0, cue = "alert_hazard" },
    crew_lost             = { prio = 3, cd = 6.0,  cue = "alert_hazard" },
    outpost_defense_down  = { prio = 3, cd = 8.0,  cue = "alert_hazard" },
    crew_unpaid           = { prio = 2, cd = 10.0, cue = "alert_denied" },
    job_complete          = { prio = 2, cd = 4.0,  cue = "alert_chime" },
    security_inbound      = { prio = 3, cd = 10.0, cue = "alert_hazard" },
    bounty_hunters_inbound = { prio = 3, cd = 10.0, cue = "alert_hazard" },
    security_hostile      = { prio = 3, cd = 8.0,  cue = "alert_warning" },
    wanted_cleared        = { prio = 2, cd = 6.0,  cue = "alert_chime" },
    target_escaped        = { prio = 2, cd = 4.0,  cue = "alert_denied" },
    scanner_activity      = { prio = 2, cd = 20.0, cue = "alert_warning" },

    -- Factions & Territory
    system_claimed        = { prio = 2, cd = 4.0,  cue = "alert_chime" },
    garrison_broken       = { prio = 2, cd = 6.0,  cue = "alert_chime" },

    -- Greetings
    welcome_aboard        = { prio = 1, cd = 5.0,  cue = "alert_chime" },
    welcome_back          = { prio = 1, cd = 5.0,  cue = "alert_chime" },
}

local MAX_QUEUE      = 2    -- max pending lines behind the active one
local INTER_CLIP_GAP = 0.18 -- brief breath between consecutive announcements
local STALE_AFTER_S  = 4.5  -- drop lower-priority queued lines if delayed too long
local PREEMPT_FADE_MS = 70  -- smooth crossfade cut when a critical line interrupts

---@type table<string, Sound|false>
local soundCache = {}       -- key -> Sound userdata (or false if missing/failed)
---@type table<string, number>
local lastPlayed = {}       -- key -> clock seconds when last started
local clock = 0
---@type { key: string, prio: integer, instance: SoundInstance }|nil
local current = nil         -- { key, prio, instance }
local gapTimer = 0
---@type { key: string, prio: integer, queuedAt: number }[]
local queue = {}            -- array of { key, prio, queuedAt }

--- Exposed list of valid clip keys (useful for tests/verification).
ShipVoice.CLIPS = CLIP_SPEC

---@return string
local function voiceDir()
    if Config and Config.paths and Config.paths.soundVoice then
        return Config.paths.soundVoice
    end
    return "./res/sound/system/audio/voice/"
end

---@return number
local function effectiveVolume()
    if not GameState or not GameState.audio or not GameState.audio.soundEnabled then
        return 0
    end
    local voice = GameState.audio.voiceVolume
    if voice == nil then voice = 0.85 end
    local master = GameState.audio.masterVolume
    if master == nil then master = 1.0 end
    return math.max(0, math.min(1.5, voice * master))
end

---@return Audio|nil
local function getAudioManager()
    if GameState and GameState.audio and GameState.audio.manager then
        return GameState.audio.manager
    end
    return nil
end

---@param key string
---@return Sound|nil
local function loadClip(key)
    local cached = soundCache[key]
    if cached ~= nil then
        return cached or nil
    end
    if not Sound or not Sound.Load then
        return nil
    end
    local path = voiceDir() .. key .. ".ogg"
    local ok, sound = pcall(Sound.Load, path, false)
    if ok and sound then
        soundCache[key] = sound
        return sound
    end
    Log.Warn("ShipVoice: failed to load '%s': %s", path, tostring(sound))
    soundCache[key] = false
    return nil
end

---@param key string
---@param prio integer
---@return boolean
local function startClip(key, prio)
    local manager = getAudioManager()
    if not manager or not manager.play then return false end
    local vol = effectiveVolume()
    if vol <= 0.001 then return false end
    local sound = loadClip(key)
    if not sound then return false end

    local ok, instance = pcall(manager.play, manager, sound, vol, 0)
    if not ok or not instance then
        Log.Warn("ShipVoice: play failed for '%s': %s", key, tostring(instance))
        return false
    end
    current = { key = key, prio = prio, instance = instance }
    lastPlayed[key] = clock
    return true
end

---@param fadeMs integer|nil
local function stopCurrent(fadeMs)
    if current and current.instance then
        pcall(current.instance.stop, current.instance, fadeMs or 0)
    end
    current = nil
end

---@return boolean
local function isCurrentPlaying()
    if not current or not current.instance then return false end
    local ok, playing = pcall(current.instance.isPlaying, current.instance)
    return ok and playing == true
end

--- Enqueue or immediately play a ship AI voice line by key.
--- Always fires the paired non-verbal `FeedbackCue` (when configured and not
--- suppressed via `opts.skipCue`) even if `voiceVolume` is muted or the voice
--- channel is busy, subject to the clip's cooldown and deduplication guards.
---@param key string one of the clip keys in `res/sound/system/audio/voice/`
---@param opts { force?: boolean, cooldown?: number, priority?: integer, skipCue?: boolean }|nil optional `{ force = boolean, cooldown = number, priority = integer, skipCue = boolean }`
---@return boolean accepted
function ShipVoice.play(key, opts)
    local spec = CLIP_SPEC[key]
    if not spec then return false end

    local force = opts and opts.force == true
    local skipCue = opts and opts.skipCue == true
    local prio = (opts and opts.priority) or spec.prio
    local cd = (opts and opts.cooldown) or spec.cd or 2.0

    if not force and lastPlayed[key] and (clock - lastPlayed[key]) < cd then
        return false
    end

    -- Deduplicate against currently playing or already queued clip
    if current and current.key == key and isCurrentPlaying() then
        return false
    end
    for _, item in ipairs(queue) do
        if item.key == key then
            return false
        end
    end

    if spec.cue and not skipCue then
        FeedbackCue.emit(spec.cue)
    end

    if effectiveVolume() <= 0.001 or not getAudioManager() then
        lastPlayed[key] = clock
        return false
    end

    -- Nothing playing and gap elapsed -> play immediately
    if not current and gapTimer <= 0 then
        return startClip(key, prio)
    end

    -- Immediate preemption rules:
    --   - Priority 4 (critical) preempts anything strictly lower priority
    --   - Priority 3 (urgent) preempts Priority 1 (ambient)
    if current and isCurrentPlaying() then
        local shouldPreempt = (prio >= 4 and current.prio < prio)
            or (prio >= 3 and current.prio <= 1)
        if shouldPreempt then
            stopCurrent(PREEMPT_FADE_MS)
            gapTimer = 0
            return startClip(key, prio)
        end
    elseif current then
        -- Previous clip finished on its own
        current = nil
        if gapTimer <= 0 then
            return startClip(key, prio)
        end
    end

    -- Insert into priority queue (highest priority first, FIFO within tier)
    local entry = { key = key, prio = prio, queuedAt = clock }
    local inserted = false
    for i, item in ipairs(queue) do
        if prio > item.prio then
            table.insert(queue, i, entry)
            inserted = true
            break
        end
    end
    if not inserted then
        queue[#queue + 1] = entry
    end
    while #queue > MAX_QUEUE do
        table.remove(queue)
    end
    return true
end

--- Advance the voice queue clock, clear finished clips, and start the next
--- queued clip after a brief natural pause. Call once per frame.
---@param dt number
function ShipVoice.update(dt)
    dt = dt or 0
    if dt > 0 then
        clock = clock + dt
    end

    if current then
        if not isCurrentPlaying() then
            current = nil
            gapTimer = INTER_CLIP_GAP
        else
            return
        end
    end

    if gapTimer > 0 then
        gapTimer = gapTimer - dt
        if gapTimer > 0 then return end
        gapTimer = 0
    end

    while #queue > 0 do
        local nextItem = table.remove(queue, 1)
        -- Drop stale lower-priority lines that waited too long behind urgent speech
        local stale = nextItem.prio < 3 and (clock - nextItem.queuedAt) > STALE_AFTER_S
        if not stale then
            if startClip(nextItem.key, nextItem.prio) then
                return
            end
        end
    end
end

--- Apply the current Master/Voice/Mute settings to any active voice clip.
function ShipVoice.refreshVolume()
    if not current or not current.instance then return end
    local vol = effectiveVolume()
    if vol <= 0.001 then
        stopCurrent(40)
        queue = {}
    else
        pcall(current.instance.setVolume, current.instance, vol, 50)
    end
end

--- Stop active speech and clear the queue (e.g. leaving a game or loading a save).
---@param resetCooldowns boolean|nil also clear per-clip cooldown timers
function ShipVoice.reset(resetCooldowns)
    stopCurrent(60)
    queue = {}
    gapTimer = 0
    if resetCooldowns then
        lastPlayed = {}
    end
end

--- Returns seconds since `key` was last played, or math.huge if never played.
---@param key string
---@return number
function ShipVoice.timeSince(key)
    local t = lastPlayed[key]
    return t and (clock - t) or math.huge
end

return ShipVoice
