--[[----------------------------------------------------------------------------
  test-feedback-cue: headless regression test for FeedbackCue unified
  audio/camera dispatcher, catalog integrity against Rust ALL_SFX_NAMES and
  SpeedFeelConfig.impulses, unknown-event safety, shared deduplication,
  independent audio/shake settings guards, and zero per-call allocations.

  Usage:
      luajit tools/tests/test-feedback-cue.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-feedback%-cue%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Shared headless engine shims
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot })

---@type string[]
local warnMessages = {}
HeadlessEnv.setGlobal("Log", {
    Warn = function(fmt, ...)
        warnMessages[#warnMessages + 1] = string.format(fmt, ...)
    end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
})

-- Minimal Enums required by Sfx.lua module-level tables
HeadlessEnv.setGlobal("Enums", {
    Weapon = {
        MountSizeClass = { S = 1, M = 2, L = 3, C = 4 },
        LauncherFamily = { Missile = 1 },
        CombatRole = { Missile = 1 },
        Effect = { Beam = 1 },
        Projectile = { LaserBolt = 1, Flak = 2, RailSlug = 3, Plasma = 4 },
    },
})

-- Controllable clock for Engine:getTime()
local simClock = 100.0
HeadlessEnv.setGlobal("Engine", {
    getTime = function() return simClock end,
})

-- Load real SpeedFeelConfig.lua
HeadlessEnv.setGlobal("Config", {
    render = {},
    audio = {
        general = { soundEnabled = true, masterVolume = 1, musicVolume = 1, effectsVolume = 1, voiceVolume = 1 },
    },
})
dofile(repoRoot .. "/script/Config/Render/SpeedFeelConfig.lua")

-- Real CameraShake + lightweight CameraManager stub
local CameraShake = require("Modules.Cameras.Managers.CameraShake")
local mockEye = { x = 0, y = 0, z = 0 }
---@type CameraShake
local mockShake = CameraShake()
local mockActiveCamera = "main"

HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return {
        getShake = function() return mockShake end,
        getEye = function() return mockEye end,
        getRight = function() return { x = 1, y = 0, z = 0 } end,
        getActiveCameraName = function() return mockActiveCamera end,
    }
end)

-- Mock audio sink on Meridian
---@type { kind: string, vol: number|nil, pitch: number|nil, dist: number|nil, pan: number|nil }[]
local playedSfx = {}
local mockMeridian = {
    docked = nil --[[@as table<string, unknown>|nil]],
    audio = {
        playSfx = function(_, kind, vol)
            playedSfx[#playedSfx + 1] = { kind = kind, vol = vol, pitch = 1.0, dist = 0.0, pan = 0.0 }
        end,
        playSfxSpatial = function(_, kind, vol, pitch, dist, pan)
            playedSfx[#playedSfx + 1] = { kind = kind, vol = vol, pitch = pitch, dist = dist, pan = pan }
        end,
    },
}
HeadlessEnv.setGlobal("Meridian", mockMeridian)

local mockGameState = {
    paused = false,
    audio = {
        soundEnabled = true,
        masterVolume = 1.0,
        effectsVolume = 1.0,
    },
    render = {
        speedShake = true,
        shakeIntensity = 1.0,
    },
}
HeadlessEnv.setGlobal("GameState", mockGameState)

local Sfx = require("Shared.Audio.Sfx")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")
local FeedbackCue = require("Shared.Audio.FeedbackCue")

local passed = 0
local failed = 0

---@param name string
---@param cond boolean
---@param detail? string
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s%s\n", name, detail and (" (" .. detail .. ")") or ""))
    end
end

---@param t? number
local function resetState(t)
    simClock = t or (simClock + 10.0)
    playedSfx = {}
    warnMessages = {}
    mockShake:reset()
    CameraImpulse.reset(true)
    FeedbackCue.reset()
    mockMeridian.docked = nil
    mockGameState.paused = false
    mockGameState.audio.soundEnabled = true
    mockGameState.audio.masterVolume = 1.0
    mockGameState.audio.effectsVolume = 1.0
    mockGameState.render.speedShake = true
    mockGameState.render.shakeIntensity = 1.0
end

--------------------------------------------------------------------------------
-- 1. Catalog integrity against Rust ALL_SFX_NAMES and SpeedFeelConfig.impulses
--------------------------------------------------------------------------------
local sfxRsPath = repoRoot .. "/engine/lib/phx/src/audio/sfx.rs"
local f = assert(io.open(sfxRsPath, "r"), "unable to open " .. sfxRsPath)
local sfxRs = f:read("*a")
f:close()

---@type table<string, boolean>
local rustVoices = {}
---@type string|nil
local allBlock = sfxRs:match("pub const ALL_SFX_NAMES:%s*&%[&str%]%s*=%s*&%[(.-)%];")
check("parsed ALL_SFX_NAMES from sfx.rs", allBlock ~= nil)
if allBlock then
    for name in allBlock:gmatch('"([%w_]+)"') do
        rustVoices[name] = true
    end
end

local eventCount = 0
for eventName, spec in pairs(FeedbackCue.EVENTS) do
    eventCount = eventCount + 1
    local cueDef = spec.sfx and Sfx.CUES[spec.sfx] or nil
    check("FeedbackCue.EVENTS." .. eventName .. " maps to Sfx.CUES", cueDef ~= nil)
    if cueDef then
        check(
            "Sfx.CUES." .. spec.sfx .. " uses valid Rust SFX voice",
            rustVoices[cueDef.sfx] == true,
            "voice=" .. tostring(cueDef.sfx)
        )
    end
    if spec.impulse then
        ---@type table<string, { cap: number }>
        local impulses = Config.render.speedFeel.impulses --[[@as table<string, { cap: number }>]]
        local prof = impulses[spec.impulse --[[@as string]]]
        check("FeedbackCue.EVENTS." .. eventName .. " maps to valid impulse profile", prof ~= nil)
    end
end
local cueCount = 0
for cueName in pairs(Sfx.CUES) do
    cueCount = cueCount + 1
    check(
        "Sfx.CUES." .. cueName .. " is registered in FeedbackCue.EVENTS",
        FeedbackCue.EVENTS[cueName] ~= nil
    )
end
check("FeedbackCue.EVENTS defines all Sfx.CUES events", eventCount == cueCount and eventCount == 62,
    "events=" .. eventCount .. ", cues=" .. cueCount)
check("SpeedFeelConfig defines shieldBreak impulse profile", Config.render.speedFeel.impulses.shieldBreak ~= nil)
check("SpeedFeelConfig defines abilityKick impulse profile", Config.render.speedFeel.impulses.abilityKick ~= nil)
check("SpeedFeelConfig defines abilityPulse impulse profile", Config.render.speedFeel.impulses.abilityPulse ~= nil)
check("SpeedFeelConfig defines abilityLight impulse profile", Config.render.speedFeel.impulses.abilityLight ~= nil)
check("SpeedFeelConfig defines hazardPulse impulse profile", Config.render.speedFeel.impulses.hazardPulse ~= nil)

-- Distinct semantic transitions map to distinct Rust SfxKind synthesis variants
check("dock_engage and undock use distinct Rust voices", Sfx.CUES.dock_engage.sfx ~= Sfx.CUES.undock.sfx)
check("cloak_engage and anomaly_enter use distinct Rust voices", Sfx.CUES.cloak_engage.sfx ~= Sfx.CUES.anomaly_enter.sfx)
check("warp_disengage and cloak_disengage use distinct Rust voices", Sfx.CUES.warp_disengage.sfx ~= Sfx.CUES.cloak_disengage.sfx)
check("shield_break uses shield_break instead of shield_fizz", Sfx.CUES.shield_break.sfx == "shield_break")
check("jump_transit and jump_arrive use distinct Rust voices", Sfx.CUES.jump_transit.sfx ~= Sfx.CUES.jump_arrive.sfx)

--------------------------------------------------------------------------------
-- 2. Dual-channel events dispatch both Sfx.cue and CameraImpulse.emit
--------------------------------------------------------------------------------
resetState(200.0)
local ok, trauma = FeedbackCue.emit("shield_break")
check("shield_break returns emitted=true", ok == true)
check("shield_break plays shield_break", #playedSfx == 1 and playedSfx[1].kind == "shield_break")
check("shield_break adds bounded camera trauma", trauma > 0 and trauma <= Config.render.speedFeel.impulses.shieldBreak.cap)
check("shield_break updates CameraShake.trauma", math.abs(mockShake.trauma - trauma) < 1e-6)

resetState(210.0)
ok, trauma = FeedbackCue.emit("hull_critical")
check("hull_critical returns emitted=true", ok == true)
check("hull_critical plays hull_hit", #playedSfx == 1 and playedSfx[1].kind == "hull_hit")
check("hull_critical adds bounded camera trauma", trauma > 0 and trauma <= Config.render.speedFeel.impulses.hullHit.cap)

resetState(220.0)
local okLow, traumaLow = FeedbackCue.emit("anomaly_rough_transit", 10)
check("anomaly_rough_transit(10) emits audio and trauma", okLow == true and #playedSfx == 1 and playedSfx[1].kind == "hull_hit" and traumaLow > 0)

resetState(230.0)
local okHigh, traumaHigh = FeedbackCue.emit("anomaly_rough_transit", 60)
check("anomaly_rough_transit(60) scales trauma above light hit", okHigh == true and traumaHigh > traumaLow)

resetState(240.0)
local okDefault, traumaDefault = FeedbackCue.emit("anomaly_rough_transit")
check("anomaly_rough_transit(nil) uses defaultStrength", okDefault == true and traumaDefault > traumaLow)

resetState(250.0)
local okJumpDepart, trJumpDepart = FeedbackCue.emit("jump_transit")
check("jump_transit emits audio and jumpDepart camera trauma",
    okJumpDepart == true and #playedSfx == 1 and playedSfx[1].kind == "jump_transit"
    and trJumpDepart > 0 and trJumpDepart <= Config.render.speedFeel.impulses.jumpDepart.cap)

resetState(260.0)
local okJumpArrive, trJumpArrive = FeedbackCue.emit("jump_arrive")
check("jump_arrive emits audio and jumpArrive camera trauma",
    okJumpArrive == true and #playedSfx == 1 and playedSfx[1].kind == "jump_arrive"
    and trJumpArrive > 0 and trJumpArrive <= Config.render.speedFeel.impulses.jumpArrive.cap)

-- Distinct parametric pitch multipliers across shared harvest & ability voices
local harvestCues = { "harvest_engage", "salvage_engage", "scoop_engage", "collector_engage" }
---@type table<number, boolean>
local harvestPitches = {}
for _, cueKey in ipairs(harvestCues) do
    resetState()
    FeedbackCue.emit(cueKey)
    local p = playedSfx[1] and playedSfx[1].pitch or 1.0
    harvestPitches[p] = true
end
local distinctHarvest = 0
for _ in pairs(harvestPitches) do distinctHarvest = distinctHarvest + 1 end
check("four harvest tools use four distinct pitch multipliers", distinctHarvest == 4, "distinct=" .. distinctHarvest)

local pulseAbilities = {
    "ability_repair_pulse",
    "ability_chaff",
    "ability_grav_tether",
    "ability_grav_field",
    "ability_repair_drone",
    "ability_interdict_pulse",
}
---@type table<number, boolean>
local pulsePitches = {}
for _, cueKey in ipairs(pulseAbilities) do
    resetState()
    FeedbackCue.emit(cueKey)
    local p = playedSfx[1] and playedSfx[1].pitch or 1.0
    pulsePitches[p] = true
end
local distinctPulse = 0
for _ in pairs(pulsePitches) do distinctPulse = distinctPulse + 1 end
check("six ability_pulse abilities use six distinct pitch multipliers", distinctPulse == 6, "distinct=" .. distinctPulse)

--------------------------------------------------------------------------------
-- 3. Audio-only events dispatch audio without camera trauma
--------------------------------------------------------------------------------
local audioOnlyExpectations = {
    warp_charge           = "warp_charge",
    warp_engage           = "warp_engage",
    warp_disengage        = "well_exit",
    dock_engage           = "dock_engage",
    undock                = "undock_release",
    jump_spool            = "jump_spool",
    jump_drive_spool      = "jump_spool",
    cloak_engage          = "cloak_engage",
    cloak_disengage       = "cloak_disengage",
    sensor_pulse          = "sonar_ping",
    anomaly_enter         = "well_enter",
    salvage_cache_unlock  = "discovery_chime",
    bounty_voucher        = "rank_fanfare",
    salvage_lead_complete = "discovery_chime",
    contract_complete     = "rank_fanfare",
    escort_failed         = "ui_error",
    escort_complete       = "rank_fanfare",
    escort_wave_cleared   = "discovery_chime",
    escort_ambush         = "salvo_warning",
    alert_warning         = "salvo_warning",
    alert_denied          = "ui_error",
    alert_chime           = "alert_chime",
}

for eventName, expectedVoice in pairs(audioOnlyExpectations) do
    resetState()
    local emitted, tr = FeedbackCue.emit(eventName)
    check(eventName .. " emits audio only", emitted == true and tr == 0 and mockShake.trauma == 0)
    check(
        eventName .. " plays expected voice " .. expectedVoice,
        #playedSfx == 1 and playedSfx[1].kind == expectedVoice,
        "got=" .. tostring(playedSfx[1] and playedSfx[1].kind)
    )
end

--------------------------------------------------------------------------------
-- 4. Unknown events log a warning and return safely without raising errors
--------------------------------------------------------------------------------
resetState(500.0)
local pcallOk, emittedUnknown, traumaUnknown = pcall(FeedbackCue.emit, "definitely_unknown_cue")
check("unknown event does not throw", pcallOk == true)
check("unknown event returns false, 0", emittedUnknown == false and traumaUnknown == 0)
check("unknown event logs warning", #warnMessages == 1 and warnMessages[1]:find("definitely_unknown_cue", 1, true) ~= nil)
check("unknown event plays no audio and adds no trauma", #playedSfx == 0 and mockShake.trauma == 0)

local pcallNilOk, emittedNil, traumaNil = pcall(FeedbackCue.emit, nil)
check("nil event does not throw", pcallNilOk == true and emittedNil == false and traumaNil == 0)
check("nil event logs warning", #warnMessages == 2)

--------------------------------------------------------------------------------
-- 5. Shared per-event deduplication (paired ContractBoard:finish + station hand-in)
--------------------------------------------------------------------------------
resetState(600.0)
local firstOk = FeedbackCue.emit("contract_complete")
local secondOk = FeedbackCue.emit("contract_complete")
check("first contract_complete emits", firstOk == true)
check("paired second contract_complete is deduplicated", secondOk == false)
check("only one contract_complete sound played", #playedSfx == 1 and playedSfx[1].kind == "rank_fanfare")

simClock = simClock + 0.30
local tooSoonOk = FeedbackCue.emit("contract_complete")
check("contract_complete still deduplicated inside minGap", tooSoonOk == false and #playedSfx == 1)

simClock = simClock + 0.40
local afterGapOk = FeedbackCue.emit("contract_complete")
check("contract_complete re-emits after minGap", afterGapOk == true and #playedSfx == 2)

-- Dual-channel deduplication suppresses both audio and camera channels together
resetState(700.0)
local sb1, tr1 = FeedbackCue.emit("shield_break")
local sb2, tr2 = FeedbackCue.emit("shield_break")
check("shield_break deduplicates both channels inside minGap", sb1 == true and tr1 > 0 and sb2 == false and tr2 == 0 and #playedSfx == 1)

--------------------------------------------------------------------------------
-- 6. Independent audio and camera shake settings guards
--------------------------------------------------------------------------------
resetState(800.0)
mockGameState.audio.soundEnabled = false
local mutedOk, mutedTrauma = FeedbackCue.emit("shield_break")
check("soundEnabled=false mutes audio", mutedOk == true and #playedSfx == 0)
check("soundEnabled=false still allows camera shake", mutedTrauma > 0 and mockShake.trauma > 0)

resetState(810.0)
mockGameState.render.speedShake = false
local noShakeOk, noShakeTrauma = FeedbackCue.emit("shield_break")
check("speedShake=false suppresses camera trauma", noShakeOk == true and noShakeTrauma == 0 and mockShake.trauma == 0)
check("speedShake=false preserves audio cue", #playedSfx == 1 and playedSfx[1].kind == "shield_break")

resetState(820.0)
mockMeridian.docked = { label = "Station" }
local dockedOk, dockedTrauma = FeedbackCue.emit("shield_break")
check("docked suppresses camera trauma while preserving audio", dockedOk == true and dockedTrauma == 0 and #playedSfx == 1)

--------------------------------------------------------------------------------
-- 7. Zero per-call table allocations on hot path
--------------------------------------------------------------------------------
resetState(900.0)
-- Use a non-allocating mock audio sink and disable JIT trace compilation
-- during the measurement window so collectgarbage("count") measures pure Lua
-- heap allocations (tables, strings, closures) without JIT buffer noise.
mockMeridian.audio.playSfx = function() end
mockMeridian.audio.playSfxSpatial = function() end
if jit and jit.off then jit.off() end
FeedbackCue.emit("shield_break")
simClock = simClock + 1.0
collectgarbage("collect")
collectgarbage("stop")
local memBefore = collectgarbage("count")
for _ = 1, 2000 do
    simClock = simClock + 1.0
    mockShake.trauma = 0
    FeedbackCue.emit("shield_break")
end
local memAfter = collectgarbage("count")
collectgarbage("restart")
if jit and jit.on then jit.on() end
check(
    "FeedbackCue.emit allocates zero tables across 2000 hot calls",
    memAfter - memBefore < 0.01,
    string.format("deltaKB=%.4f", memAfter - memBefore)
)

--------------------------------------------------------------------------------
-- Summary
--------------------------------------------------------------------------------
if failed > 0 then
    io.stderr:write(string.format("test-feedback-cue: %d FAILED, %d passed.\n", failed, passed))
    os.exit(1)
end
print(string.format("test-feedback-cue: ALL %d CHECKS PASSED.", passed))
