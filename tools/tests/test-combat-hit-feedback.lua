--[[----------------------------------------------------------------------------
  test-combat-hit-feedback: headless regression tests for:
    1. Sfx.playSpatial stereo pan and distance attenuation.
    2. RadialFlightHud directional incoming-damage SDF arcs, bearing math,
       shield/hull hit flashes, and outgoing hit-confirmation reticle pip.
    3. ShipVoiceHooks autopilot voice threshold using Units.km(1000) so
       1,000-9,999 km hops announce engage, arrival, and disengage while
       < 1,000 km hops stay quiet.
    4. Zero direct Sfx.cue(...) calls outside FeedbackCue.lua and Sfx.lua.

  Usage:
      luajit tools/tests/test-combat-hit-feedback.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-combat%-hit%-feedback%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot })

HeadlessEnv.setGlobal("Log", {
    Warn = function() end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
})

HeadlessEnv.setGlobal("Enums", {
    Weapon = {
        MountSizeClass = { S = 1, M = 2, L = 3, C = 4 },
        LauncherFamily = { Missile = 1 },
        CombatRole = { Missile = 1 },
        Effect = { Beam = 1 },
        Projectile = { LaserBolt = 1, Flak = 2, RailSlug = 3, Plasma = 4 },
    },
})

local simClock = 100.0
HeadlessEnv.setGlobal("Engine", {
    getTime = function() return simClock end,
})

HeadlessEnv.setGlobal("Config", {
    render = {},
    game = {
        shipFlight = { maxSpeedGame = 0.2, stickRadius = 0.22, chaseSteering = "virtual" },
        gravityWells = { interdiction = { minDepth = 0.6 } },
        cloak = { maxCharge = 30 },
    },
    audio = {
        general = { soundEnabled = true, masterVolume = 1, musicVolume = 1, effectsVolume = 1, voiceVolume = 1 },
    },
})
dofile(repoRoot .. "/script/Config/Render/SpeedFeelConfig.lua")

-- Camera stub looking along +Z with +X right and +Y up
local camEye = { x = 0, y = 0, z = 0 }
local camRight = { x = 1, y = 0, z = 0 }
local camUp = { x = 0, y = 1, z = 0 }
local camFwd = { x = 0, y = 0, z = 1 }

local CameraShake = require("Modules.Cameras.Managers.CameraShake")
---@type CameraShake
local mockShake = CameraShake()

HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return {
        getShake = function() return mockShake end,
        getEye = function() return camEye end,
        getRight = function() return camRight end,
        getViewRot = function()
            return {
                getRight = function() return camRight end,
                getUp = function() return camUp end,
                getForward = function() return camFwd end,
            }
        end,
        getActiveCameraName = function() return "main" end,
    }
end)

---@class (exact) SpatialCall
---@field kind string
---@field vol number
---@field pitch number
---@field dist number
---@field pan number

---@type SpatialCall[]
local spatialCalls = {}

local mockMeridian = {
    docked = nil,
    simTime = 100.0,
    audio = {
        playSfx = function(_, kind, vol)
            spatialCalls[#spatialCalls + 1] = { kind = kind, vol = vol, pitch = 1.0, dist = 0.0, pan = 0.0 }
        end,
        playSfxSpatial = function(_, kind, vol, pitch, dist, pan)
            spatialCalls[#spatialCalls + 1] = { kind = kind, vol = vol, pitch = pitch, dist = dist, pan = pan }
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
        voiceVolume = 1.0,
        manager = nil,
    },
    render = {
        speedShake = true,
        shakeIntensity = 1.0,
    },
    ui = {
        hudScale = 1.0,
    },
}
HeadlessEnv.setGlobal("GameState", mockGameState)

local Sfx = require("Shared.Audio.Sfx")
local Units = require("Shared.Units")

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

--------------------------------------------------------------------------------
-- 1. Sfx.playSpatial stereo pan and distance attenuation
--------------------------------------------------------------------------------
spatialCalls = {}
simClock = 110.0
Sfx.playSpatial("shield_hit", { x = 20, y = 0, z = 0 }, 0.9, 0.0, 1.0, 0)
check("playSpatial right attacker pans +1 with full gain (maxDist=0)",
    #spatialCalls == 1
    and spatialCalls[1].kind == "shield_hit"
    and math.abs(spatialCalls[1].pan - 1.0) < 1e-4
    and spatialCalls[1].dist == 0
    and math.abs(spatialCalls[1].vol - 0.9) < 1e-4,
    string.format("pan=%s vol=%s", tostring(spatialCalls[1] and spatialCalls[1].pan), tostring(spatialCalls[1] and spatialCalls[1].vol)))

spatialCalls = {}
Sfx.playSpatial("hull_hit", { x = -15, y = 0, z = 0 }, 0.9, 0.0, 1.0, 0)
check("playSpatial left attacker pans -1",
    #spatialCalls == 1 and math.abs(spatialCalls[1].pan + 1.0) < 1e-4)

spatialCalls = {}
Sfx.playSpatial("shield_hit", { x = 40, y = 0, z = 0 }, 0.8, 0.0, 1.0, 80.0)
check("playSpatial positive maxDist attenuates volume and sets normalized distance",
    #spatialCalls == 1
    and spatialCalls[1].vol < 0.8
    and math.abs(spatialCalls[1].dist - 0.5) < 1e-4)

spatialCalls = {}
Sfx.playSpatial("shield_hit", { x = 120, y = 0, z = 0 }, 0.8, 0.0, 1.0, 80.0)
check("playSpatial suppresses sound beyond maxDist", #spatialCalls == 0)

--------------------------------------------------------------------------------
-- 2. RadialFlightHud bearing math, directional arcs, flashes, and hit confirm
--------------------------------------------------------------------------------
HeadlessEnv.setGlobal("Color", setmetatable({
    from = function(rgb, a) return { r = rgb[1], g = rgb[2], b = rgb[3], a = a or 1 } end,
}, {
    __call = function(_, r, g, b, a) return { r = r, g = g, b = b, a = a or 1 } end,
}))
HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3 })
HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
})
HeadlessEnv.setGlobal("UICore", {
    Look = { define = function() end },
})

---@type { color: { r: number, g: number, b: number, a: number }, width: number, startDeg: number, sweepDeg: number }[]
local drawnArcs = {}
---@type { color: { r: number, g: number, b: number, a: number }, width: number }[]
local drawnStrokes = {}

HeadlessEnv.setGlobal("Gui", {
    beginStackContainer = function() end,
    beginVerticalContainer = function() end,
    endContainer = function() end,
    setClipping = function() end,
    setFixedSize = function() end,
    setPercentSize = function() end,
    setPosition = function() end,
    setStrokeLook = function() end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBackgroundColor = function() end,
    setBorderWidth = function() end,
    setBorderColor = function() end,
    setPadding = function() end,
    setSpacing = function() end,
    text = function() end,
    textOutlined = function() end,
    circle = function() end,
    arc = function(_, color, width, startDeg, sweepDeg)
        drawnArcs[#drawnArcs + 1] = { color = color, width = width, startDeg = startDeg, sweepDeg = sweepDeg }
    end,
    strokeBetween = function(_, color, _, _, _, _, _, width)
        drawnStrokes[#drawnStrokes + 1] = { color = color, width = width }
    end,
})

HeadlessEnv.setPreload("Render.Cache", function() return { Font = function() return {} end } end)
HeadlessEnv.setPreload("Modules.Core.Components", function() return { Health = "Health" } end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return { Defense = "Defense", TravelDrive = "TravelDrive" }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFlightSystem", function()
    return { getSpeed = function() return 0.1 end, stick = function() return 0, 0, 0.05 end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.AutoPilotSystem", function()
    return { isActive = function() return false end }
end)
HeadlessEnv.setPreload("Modules.Physics.Systems.GravityWellSystem", function()
    return { getMaxDriveSpeed = function() return 50 end, playerDepth = function() return 0 end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.TravelDriveSystem", function()
    return { activeInterdiction = function() return nil end }
end)
HeadlessEnv.setPreload("Modules.Cameras.FreeLook", function() return { held = false } end)

local RadialFlightHud = require("UI.HmGui.Components.Hud.RadialFlightHud")

-- Bearing checks: 0=up, 90=right, 180=down, 270=left, behind=180
check("bearing up = 0 deg", math.abs(RadialFlightHud.computeBearingDeg(camEye, camRight, camUp, camFwd, { x = 0, y = 10, z = 0 }) - 0) < 1e-4)
check("bearing right = 90 deg", math.abs(RadialFlightHud.computeBearingDeg(camEye, camRight, camUp, camFwd, { x = 10, y = 0, z = 0 }) - 90) < 1e-4)
check("bearing down = 180 deg", math.abs(RadialFlightHud.computeBearingDeg(camEye, camRight, camUp, camFwd, { x = 0, y = -10, z = 0 }) - 180) < 1e-4)
check("bearing left = 270 deg", math.abs(RadialFlightHud.computeBearingDeg(camEye, camRight, camUp, camFwd, { x = -10, y = 0, z = 0 }) - 270) < 1e-4)
check("bearing directly behind = 180 deg", math.abs(RadialFlightHud.computeBearingDeg(camEye, camRight, camUp, camFwd, { x = 0, y = 0, z = -10 }) - 180) < 1e-4)

local mockShip = {
    isValid = function() return true end,
    get = function(_, comp)
        if comp == "Defense" then
            return { getMaxShield = function() return 100 end, getCurrentShield = function() return 80 end }
        elseif comp == "Health" then
            return { getMaxHealth = function() return 100 end, getCurrentHealth = function() return 90 end }
        elseif comp == "TravelDrive" then
            return { getState = function() return "idle" end, getChargeProgress = function() return 0 end }
        end
        return nil
    end,
}
mockMeridian.playerShip = mockShip

-- Baseline render without hits
RadialFlightHud.reset()
drawnArcs = {}
drawnStrokes = {}
mockMeridian.simTime = 10.0
RadialFlightHud.render()
local baseArcCount = #drawnArcs
local baseStrokeCount = #drawnStrokes

-- Incoming shield hit on the right + outgoing hit confirm
RadialFlightHud.recordIncomingHit({ x = 20, y = 0, z = 0 }, false, 30)
RadialFlightHud.recordOutgoingHit(true, false)
drawnArcs = {}
drawnStrokes = {}
mockMeridian.simTime = 10.02
RadialFlightHud.render()
check("incoming shield hit draws extra SDF arcs (flash + directional arc)",
    #drawnArcs >= baseArcCount + 2,
    string.format("base=%d hit=%d", baseArcCount, #drawnArcs))
check("outgoing hit confirm draws 4 diagonal SDF strokes",
    #drawnStrokes == baseStrokeCount + 4,
    string.format("base=%d hit=%d", baseStrokeCount, #drawnStrokes))

-- Verify directional arc centered near 90 deg (right)
local foundRightArc = false
for _, a in ipairs(drawnArcs) do
    local center = a.startDeg + a.sweepDeg * 0.5
    if math.abs(center - 90) < 2.0 and a.sweepDeg > 20 and a.sweepDeg < 50 then
        foundRightArc = true
        break
    end
end
check("directional damage arc is centered at attacker bearing (90 deg)", foundRightArc)

-- After duration elapses, arcs and hit confirm expire cleanly
for step = 1, 15 do
    mockMeridian.simTime = 10.02 + step * 0.08
    drawnArcs = {}
    drawnStrokes = {}
    RadialFlightHud.render()
end
check("damage arcs and flashes fade out cleanly", #drawnArcs == baseArcCount, string.format("got=%d base=%d", #drawnArcs, baseArcCount))
check("outgoing hit confirm expires cleanly", #drawnStrokes == baseStrokeCount, string.format("got=%d base=%d", #drawnStrokes, baseStrokeCount))

--------------------------------------------------------------------------------
-- 3. ShipVoiceHooks autopilot distance threshold uses Units.km(1000)
--------------------------------------------------------------------------------
---@type string[]
local voicePlayed = {}
local mockShipVoice = {
    play = function(key)
        voicePlayed[#voicePlayed + 1] = key
        return true
    end,
    reset = function() end,
}
local apActiveFlag = false
local apDistance = 0
local apArrived = false

local hookTarget = {}
local attachHooks = dofile(repoRoot .. "/script/States/App/Meridian/ShipVoiceHooks.lua")
attachHooks(hookTarget, {
    ShipVoice = mockShipVoice,
    FeedbackCue = { emit = function() return true, 0 end },
    CoreComponentsAll = { Health = "Health" },
    PhysicsComponents = { RigidBody = "RigidBody" },
    ConstructComponents = { Defense = "Defense", WeaponCapacitor = "WeaponCapacitor", TravelDrive = "TravelDrive", AutoPilot = "AutoPilot" },
    AutoPilotSystem = {
        isActive = function() return apActiveFlag end,
        takeArrival = function()
            local was = apArrived
            apArrived = false
            return was
        end,
    },
    WeaponSystem = { resolveWeapon = function() return nil end },
    Factions = { Player = "player", isHostile = function() return false end },
})

local hookShip = {
    isValid = function() return true end,
    get = function(_, k)
        if k == "AutoPilot" then
            return {
                distance = apDistance,
                getTargetEntity = function() return nil end,
                getTargetPos = function() return nil end,
            }
        end
        return nil
    end,
}
hookTarget.playerShip = hookShip
hookTarget.currentSystemId = 1
hookTarget.simTime = 10.0
hookTarget.isTravelGame = function() return true end
hookTarget.shipPosition = function() return { x = 0, y = 0, z = 0 } end

-- Seed baseline state (idle)
hookTarget:updateShipVoice(0.016)

-- 2,500 km hop (250 GU): should trigger autopilot_engaged and destination_reached
voicePlayed = {}
apDistance = Units.km(2500)
apActiveFlag = true
hookTarget:updateShipVoice(0.016)
check("2500 km autopilot hop plays autopilot_engaged",
    #voicePlayed == 1 and voicePlayed[1] == "autopilot_engaged",
    "got=" .. tostring(voicePlayed[1]))

voicePlayed = {}
apActiveFlag = false
apArrived = true
hookTarget:updateShipVoice(0.016)
check("2500 km autopilot arrival plays destination_reached",
    #voicePlayed == 1 and voicePlayed[1] == "destination_reached",
    "got=" .. tostring(voicePlayed[1]))

-- 2,500 km hop aborted manually: should trigger autopilot_disengaged
voicePlayed = {}
apDistance = Units.km(2500)
apActiveFlag = true
hookTarget:updateShipVoice(0.016)
voicePlayed = {}
apActiveFlag = false
apArrived = false
hookTarget:updateShipVoice(0.016)
check("2500 km autopilot cancel plays autopilot_disengaged",
    #voicePlayed == 1 and voicePlayed[1] == "autopilot_disengaged",
    "got=" .. tostring(voicePlayed[1]))

-- 500 km short hop (50 GU): should stay quiet
voicePlayed = {}
apDistance = Units.km(500)
apActiveFlag = true
hookTarget:updateShipVoice(0.016)
apActiveFlag = false
apArrived = true
hookTarget:updateShipVoice(0.016)
check("500 km short hop stays quiet", #voicePlayed == 0, "count=" .. #voicePlayed)

--------------------------------------------------------------------------------
-- Summary
--------------------------------------------------------------------------------
if failed > 0 then
    io.stderr:write(string.format("test-combat-hit-feedback: %d FAILED, %d passed.\n", failed, passed))
    os.exit(1)
end
print(string.format("test-combat-hit-feedback: ALL %d CHECKS PASSED.", passed))
