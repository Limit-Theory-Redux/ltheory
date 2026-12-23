--- Lua facade over the Rust procedural sound voices (`Audio:playSfx`,
--- `Audio:playWeapon`, `Audio:playExplosion`). Respects master/SFX volume and
--- mute, places combat sounds by distance and side, and rate-limits rapid
--- fire so multi-turret salvos stay punchy without piling up.
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

---@class (exact) Sfx
---@field CUES table<string, SfxCueDef>
---@field play fun(kind: string, gain?: number|nil, minGap?: number|nil, pitch?: number|nil)
---@field cue fun(eventName: string, gainScale?: number|nil)
---@field hover fun(key: string)
---@field tick fun()
---@field gapOpen fun(key: string, minGap?: number|nil): boolean
---@field playSpatial fun(kind: string, pos?: Position|Vec3f|{ x: number, y: number, z: number }|nil, gain?: number|nil, minGap?: number|nil, pitch?: number|nil, maxDist?: number|nil)
---@field playExplosion fun(pos?: Position|Vec3f|{ x: number, y: number, z: number }|nil, sizeClass?: string|nil)
---@field playWeaponFire fun(pos?: Position|{ x: number, y: number, z: number }|nil, weapon?: WeaponDefinition|nil, isPlayer?: boolean|nil)
local Sfx = {}

---@type table<string, number>
local lastPlayed = {}

---@param gain number|nil
---@return number
local function effectiveVolume(gain)
    if not GameState or not GameState.audio or not GameState.audio.soundEnabled then
        return 0
    end
    local fx = GameState.audio.effectsVolume or 1.0
    local master = GameState.audio.masterVolume or 1.0
    return math.max(0, math.min(1.5, fx * master * (gain or 1.0)))
end

--- Play a named procedural SFX (`ui_click`, `ui_confirm`, `ui_error`,
--- `shield_hit`, `shield_fizz`, `hull_hit`, `player_hit`, `sonar_ping`, ...).
---@param kind string
---@param gain number|nil default 1.0
---@param minGap number|nil minimum seconds between plays of this kind
---@param pitch number|nil optional pitch multiplier (0.5..2.0, default 1.0)
function Sfx.play(kind, gain, minGap, pitch)
    local game = Meridian
    local audio = game and game.audio
    if not audio then return end
    local vol = effectiveVolume(gain)
    if vol <= 0.001 then return end
    if not Sfx.gapOpen(kind, minGap) then return end
    if pitch and pitch ~= 1.0 and audio.playSfxSpatial then
        audio:playSfxSpatial(kind, vol, pitch, 0, 0)
    else
        audio:playSfx(kind, vol)
    end
end

---@class (exact) SfxCueDef
---@field sfx string
---@field gain number
---@field minGap number|nil
---@field pitch number|nil

--- Central semantic cue catalog mapping domain gameplay events to procedural
--- SFX definitions with gain, optional pitch tint, and per-cue rate limiting.
---@type table<string, SfxCueDef>
Sfx.CUES = {
    sensor_pulse        = { sfx = "sonar_ping",      gain = 0.80, minGap = 0.25 },
    dock_engage         = { sfx = "dock_engage",     gain = 0.68, minGap = 0.40 },
    jump_spool          = { sfx = "jump_spool",      gain = 0.55, minGap = 0.60 },
    jump_drive_spool    = { sfx = "jump_spool",      gain = 0.58, minGap = 0.60, pitch = 1.12 },
    jump_transit        = { sfx = "jump_transit",    gain = 0.62, minGap = 0.80 },
    jump_arrive         = { sfx = "jump_arrive",     gain = 0.62, minGap = 0.80 },
    harvest_engage      = { sfx = "harvest_engage",  gain = 0.55, minGap = 0.25, pitch = 1.00 },
    harvest_cycle       = { sfx = "harvest_cycle",   gain = 0.38, minGap = 0.45, pitch = 1.00 },
    salvage_engage      = { sfx = "harvest_engage",  gain = 0.55, minGap = 0.25, pitch = 0.84 },
    salvage_cycle       = { sfx = "harvest_cycle",   gain = 0.40, minGap = 0.45, pitch = 0.84 },
    scoop_engage        = { sfx = "harvest_engage",  gain = 0.50, minGap = 0.25, pitch = 1.18 },
    scoop_cycle         = { sfx = "harvest_cycle",   gain = 0.36, minGap = 0.50, pitch = 1.18 },
    collector_engage    = { sfx = "harvest_engage",  gain = 0.52, minGap = 0.25, pitch = 1.32 },
    collector_cycle     = { sfx = "harvest_cycle",   gain = 0.38, minGap = 0.50, pitch = 1.32 },
    harrow_engage       = { sfx = "harvest_engage",  gain = 0.55, minGap = 0.25, pitch = 0.66 },
    harrow_cycle        = { sfx = "harvest_cycle",   gain = 0.42, minGap = 0.50, pitch = 0.62 },
    rift_stir           = { sfx = "sonar_ping",      gain = 0.70, minGap = 0.60, pitch = 0.50 },
    rift_close          = { sfx = "discovery_chime", gain = 0.55, minGap = 0.60, pitch = 0.66 },
    rift_open           = { sfx = "jump_transit",    gain = 0.85, minGap = 0.80, pitch = 0.60 },
    discovery_salvage   = { sfx = "discovery_chime", gain = 0.48, minGap = 0.60, pitch = 0.92 },
    discovery_anomaly   = { sfx = "discovery_chime", gain = 0.52, minGap = 0.60, pitch = 1.10 },
    discovery_zone      = { sfx = "discovery_chime", gain = 0.50, minGap = 0.60, pitch = 1.00 },
    profession_rank_up    = { sfx = "rank_fanfare",    gain = 0.72, minGap = 0.80, pitch = 1.00 },
    faction_rank_up       = { sfx = "rank_fanfare",    gain = 0.75, minGap = 0.80, pitch = 1.08 },
    market_alert          = { sfx = "market_alert",    gain = 0.52, minGap = 1.50 },
    shield_break          = { sfx = "shield_break",    gain = 0.85, minGap = 0.60 },
    hull_critical         = { sfx = "hull_hit",        gain = 0.88, minGap = 0.80, pitch = 0.88 },
    warp_charge           = { sfx = "warp_charge",     gain = 0.72, minGap = 0.50 },
    warp_engage           = { sfx = "warp_engage",     gain = 0.88, minGap = 0.50 },
    warp_disengage        = { sfx = "well_exit",       gain = 0.62, minGap = 0.50 },
    undock                = { sfx = "undock_release",  gain = 0.65, minGap = 0.40 },
    cloak_engage          = { sfx = "cloak_engage",    gain = 0.58, minGap = 0.35 },
    cloak_disengage       = { sfx = "cloak_disengage", gain = 0.54, minGap = 0.35 },
    anomaly_enter         = { sfx = "well_enter",      gain = 0.70, minGap = 0.60 },
    anomaly_rough_transit = { sfx = "hull_hit",        gain = 0.85, minGap = 0.40, pitch = 0.82 },
    salvage_cache_unlock  = { sfx = "discovery_chime", gain = 0.65, minGap = 0.45, pitch = 0.94 },
    bounty_voucher        = { sfx = "rank_fanfare",    gain = 0.68, minGap = 0.80, pitch = 1.05 },
    salvage_lead_complete = { sfx = "discovery_chime", gain = 0.62, minGap = 0.60, pitch = 1.06 },
    contract_complete     = { sfx = "rank_fanfare",    gain = 0.72, minGap = 0.60, pitch = 1.00 },
    escort_failed         = { sfx = "ui_error",        gain = 0.80, minGap = 0.80 },
    escort_complete       = { sfx = "rank_fanfare",    gain = 0.72, minGap = 0.80, pitch = 1.04 },
    escort_wave_cleared   = { sfx = "discovery_chime", gain = 0.62, minGap = 0.60, pitch = 1.12 },
    escort_ambush         = { sfx = "salvo_warning",   gain = 0.78, minGap = 0.80 },

    -- Active ship abilities (AbilitySystem)
    ability_shield_boost     = { sfx = "ability_barrier",    gain = 0.72, minGap = 0.25, pitch = 1.08 },
    ability_afterburner      = { sfx = "ability_surge",      gain = 0.78, minGap = 0.25, pitch = 1.00 },
    ability_repair_pulse     = { sfx = "ability_pulse",      gain = 0.66, minGap = 0.25, pitch = 1.16 },
    ability_survey_scan      = { sfx = "sonar_ping",         gain = 0.74, minGap = 0.25 },
    ability_chaff            = { sfx = "ability_pulse",      gain = 0.68, minGap = 0.25, pitch = 1.34 },
    ability_grav_tether      = { sfx = "ability_pulse",      gain = 0.70, minGap = 0.25, pitch = 0.88 },
    ability_fire_control     = { sfx = "ability_surge",      gain = 0.64, minGap = 0.25, pitch = 1.22 },
    ability_weapon_overclock = { sfx = "ability_surge",      gain = 0.76, minGap = 0.25, pitch = 0.86 },
    ability_damage_barrier   = { sfx = "ability_barrier",    gain = 0.76, minGap = 0.25, pitch = 0.84 },
    ability_grav_field       = { sfx = "ability_pulse",      gain = 0.80, minGap = 0.25, pitch = 0.74 },
    ability_repair_drone     = { sfx = "ability_pulse",      gain = 0.62, minGap = 0.25, pitch = 1.24 },
    ability_interdict_pulse  = { sfx = "ability_pulse",      gain = 0.82, minGap = 0.25, pitch = 0.68 },
    ability_cloak_field      = { sfx = "cloak_engage",       gain = 0.64, minGap = 0.25, pitch = 0.92 },
    ability_onboard_refine   = { sfx = "industry_reprocess", gain = 0.68, minGap = 0.25, pitch = 1.00 },

    -- Non-verbal alert stingers (paired with ShipVoice alerts)
    alert_hazard_critical = { sfx = "hazard_alarm",  gain = 0.88, minGap = 0.60, pitch = 1.10 },
    alert_hazard          = { sfx = "hazard_alarm",  gain = 0.76, minGap = 0.80, pitch = 1.00 },
    alert_warning         = { sfx = "salvo_warning", gain = 0.68, minGap = 0.80 },
    alert_denied          = { sfx = "ui_error",      gain = 0.72, minGap = 0.50 },
    alert_chime           = { sfx = "alert_chime",   gain = 0.56, minGap = 0.50 },
}

--- Play a semantic gameplay cue from `Sfx.CUES`, applying optional `gainScale`
--- while preserving volume, mute, pitch tint, and per-cue `minGap` throttling.
---@param eventName string
---@param gainScale number|nil
function Sfx.cue(eventName, gainScale)
    local cue = Sfx.CUES[eventName]
    if not cue then
        if Log and Log.Warn then
            Log.Warn("Sfx.cue: unknown cue '%s'", tostring(eventName))
        end
        return
    end
    local gain = (cue.gain or 1.0) * (gainScale or 1.0)
    Sfx.play(cue.sfx, gain, cue.minGap, cue.pitch)
end

-- What the mouse was last over, by key: when it was seen there
---@type table<string, number>
local hovered = {}
local hoverPruned = 0

--- A faint tick as the mouse comes onto a control (`key` names it): call
--- every frame the control is hovered; it sounds only when the mouse has
--- just arrived.
---@param key string
function Sfx.hover(key)
    local now = Engine and Engine.getTime and Engine:getTime() or 0
    local last = hovered[key]
    hovered[key] = now
    if now - hoverPruned > 10 then
        hoverPruned = now
        for k, t in pairs(hovered) do
            if now - t > 1 then hovered[k] = nil end
        end
    end
    if not last or now - last > 0.12 then Sfx.play("ui_hover", 0.5, 0.03) end
end

--- A faint tick as a value changes under the player's hand: a slider
--- dragged, a key typed into a field, a number stepped. Rate-limited so a
--- drag is a patter, not a buzz.
function Sfx.tick()
    Sfx.play("ui_hover", 0.45, 0.035)
end

--- Whether `key` may sound again, `minGap` seconds after it last did (and
--- if so, marks it as sounding now).
---@param key string
---@param minGap number|nil
---@return boolean
function Sfx.gapOpen(key, minGap)
    if not minGap or minGap <= 0 then return true end
    local now = Engine and Engine.getTime and Engine:getTime() or 0
    local last = lastPlayed[key]
    if last and now - last < minGap then
        return false
    end
    lastPlayed[key] = now
    return true
end

--- Where a sound is heard from: its distance from the camera and how far to
--- the right (+1) or left (-1) it is. Nil without a camera.
---@param pos Position|Vec3f|{ x: number, y: number, z: number } world position with x, y, z fields
---@return number|nil dist
---@return number pan
local function hearFrom(pos)
    local eye = CameraManager and CameraManager.getEye and CameraManager:getEye()
    if not eye then return nil, 0 end
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 1e-4 then return dist, 0 end
    local right = CameraManager:getRight()
    if not right then return dist, 0 end
    local pan = (dx * right.x + dy * right.y + dz * right.z) / dist
    return dist, math.max(-1, math.min(1, pan))
end

--- Play a named procedural SFX placed in stereo space relative to the camera.
--- When `maxDist` is `0`, only stereo panning is applied (full impact punch
--- for incoming hits on the player ship); when `maxDist` is positive (default
--- `80.0` GU), distance attenuation and high-frequency darkening are applied.
---@param kind string
---@param pos Position|Vec3f|{ x: number, y: number, z: number }|nil world position with x, y, z fields
---@param gain number|nil default 1.0
---@param minGap number|nil minimum seconds between plays of this kind
---@param pitch number|nil optional pitch multiplier (0.5..2.0, default 1.0)
---@param maxDist number|nil optional max hearing distance in game units (0 = pan only, default 80.0)
function Sfx.playSpatial(kind, pos, gain, minGap, pitch, maxDist)
    local game = Meridian
    local audio = game and game.audio
    if not audio then return end
    local dist, pan = 0, 0
    if pos then
        local d, p = hearFrom(pos)
        if d then dist, pan = d, p end
    end
    local limit = maxDist ~= nil and maxDist or 80.0
    local normDist = 0
    local atten = 1.0
    if limit > 0 and dist > 0 then
        if dist > limit then return end
        local refDist = limit * 0.25
        atten = 1.0 / (1.0 + (dist / refDist) ^ 1.2)
        normDist = math.min(1.0, dist / limit)
    end
    local vol = effectiveVolume((gain or 1.0) * atten)
    if vol <= 0.001 then return end
    if not Sfx.gapOpen(kind, minGap) then return end
    if audio.playSfxSpatial then
        audio:playSfxSpatial(kind, vol, pitch or 1.0, normDist, pan)
    else
        audio:playSfx(kind, vol)
    end
end

local function newSeed()
    return math.random(1, 2147483646)
end

local EXPLOSION_SIZE = {
    small = 0.05,
    medium = 0.35,
    large = 0.65,
    capital = 1.0,
}

--- Play a ship's death explosion, placed by world position, its weight from
--- the size class (`small`, `medium`, `large`, `capital`).
---@param pos Position|Vec3f|{ x: number, y: number, z: number }|nil world position with x, y, z fields
---@param sizeClass string|nil
function Sfx.playExplosion(pos, sizeClass)
    local audio = Meridian and Meridian.audio
    if not audio then return end
    local size = EXPLOSION_SIZE[sizeClass] or 0.35
    -- Bigger blasts carry further
    local refDist = 14.0 + 14.0 * size
    local maxDist = 80.0 + 50.0 * size
    local dist, pan = 0, 0
    if pos then
        local d, p = hearFrom(pos)
        if d then dist, pan = d, p end
    end
    if dist > maxDist then return end
    local atten = 1.0 / (1.0 + (dist / refDist) ^ 1.35)
    local vol = effectiveVolume((0.95 + 0.4 * size) * atten)
    if vol < 0.04 then return end
    if not Sfx.gapOpen("explosion", 0.08) then return end
    audio:playExplosion(size, newSeed(), vol, dist / maxDist, pan)
end

--- Each sound family's shortest gap between shots, seconds.
local WEAPON_MIN_GAP = {
    cannon = 0.055,
    flak = 0.045,
    rail = 0.09,
    laser = 0.06,
    beam = 0.2,
    plasma = 0.075,
    missile = 0.12,
}

local CALIBRE = {
    [Enums.Weapon.MountSizeClass.S] = 0.15,
    [Enums.Weapon.MountSizeClass.M] = 0.4,
    [Enums.Weapon.MountSizeClass.L] = 0.7,
    [Enums.Weapon.MountSizeClass.C] = 0.95,
}

--- The sound family a weapon fires with: what its shot is, not its name.
---@param weapon WeaponDefinition
---@return string
local function weaponFamily(weapon)
    local eff = weapon.effect
    if weapon.launcherFamilyId == Enums.Weapon.LauncherFamily.Missile
        or weapon.combatRole == Enums.Weapon.CombatRole.Missile
        or (eff and eff.archetype == "missile") then
        return "missile"
    end
    if not eff then return "cannon" end
    if eff.kind == Enums.Weapon.Effect.Beam then
        return "beam"
    end
    local p = Enums.Weapon.Projectile
    if eff.id == p.LaserBolt then
        return "laser"
    elseif eff.id == p.Flak then
        return "flak"
    elseif eff.id == p.RailSlug then
        return "rail"
    elseif eff.id == p.Plasma then
        return "plasma"
    end
    return "cannon"
end

--- A steady pitch per weapon model, so each gun keeps its own voice:
--- about +-8% around 1.
---@param weapon WeaponDefinition
---@return number
local function weaponPitch(weapon)
    local key = tostring(weapon.baseWeaponId or weapon.id or 0) .. (weapon.name or "")
    local h = 0
    for i = 1, #key do
        h = (h * 31 + key:byte(i)) % 1000003
    end
    return 0.92 + 0.16 * ((h % 1000) / 999)
end

--- Play a weapon firing, placed by its muzzle position.
---@param pos Position|{ x: number, y: number, z: number }|nil world muzzle position with x, y, z fields
---@param weapon WeaponDefinition|nil
---@param isPlayer boolean|nil true when fired by the player's own ship
function Sfx.playWeaponFire(pos, weapon, isPlayer)
    local audio = Meridian and Meridian.audio
    if not audio or not weapon then return end
    local family = weaponFamily(weapon)
    local calibre = CALIBRE[weapon.mountSizeClass] or 0.4
    local maxDist = 45.0 + 25.0 * calibre
    local dist, pan = 0, 0
    if pos then
        local d, p = hearFrom(pos)
        if d then dist, pan = d, p end
    end
    local atten = 1.0
    if isPlayer then
        -- Our own guns: up close, the mounts left and right only a little
        dist = math.min(dist, 2.0)
        pan = pan * 0.3
    else
        if dist > maxDist then return end
        atten = 1.0 / (1.0 + (dist / (10.0 + 8.0 * calibre)) ^ 1.5)
    end
    local vol = effectiveVolume((isPlayer and 0.62 or 0.42) * atten)
    if vol < 0.03 then return end
    local key = (isPlayer and "p_" or "o_") .. family
    if not Sfx.gapOpen(key, WEAPON_MIN_GAP[family]) then return end
    audio:playWeapon(family, calibre, weaponPitch(weapon), newSeed(), vol, dist / maxDist, pan)
end

return Sfx
