--[[----------------------------------------------------------------------------
  test-camera-impulse: headless regression test for CameraImpulse dispatcher,
  distance falloff, cooldowns/caps, DebrisImpact wiring, SpeedFeelSystem
  independent shakeIntensity gating, and UserSettings snapshot/restore/reset.

  Usage:
      luajit tools/tests/test-camera-impulse.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-camera%-impulse%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Minimal engine shims
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

HeadlessEnv.setGlobal("Color", {
    ---@param c number[]
    ---@param a? number
    ---@return { r: number, g: number, b: number, a: number }
    from = function(c, a) return { r = c[1] or 1, g = c[2] or 1, b = c[3] or 1, a = a or 1 } end,
})
HeadlessEnv.setGlobal("Enums", { CameraMode = { FirstPerson = 1, ThirdPerson = 2 } })
HeadlessEnv.setGlobal("PresentMode", { Vsync = 1, NoVsync = 2 })

-- Controllable clock for Engine:getTime()
---@type { t: number }
local clock = { t = 10.0 }
HeadlessEnv.setGlobal("Engine", {
    getTime = function() return clock.t end,
})

-- Minimal Config table populated by real SpeedFeelConfig.lua
local mockConfig = {
    render = {
        general = { vsync = false, superSampleRate = 1, textureQuality = 2 },
        camera = { fov = 70, zNear = 1e-4, zFar = 1e10 },
        postFx = {
            tonemap = { exposure = 1.0 },
            bloom = { enable = true },
            fxaa = { enable = true },
            film = { enable = true },
        },
        looks = { default = "meridian" },
    },
    audio = {
        general = { soundEnabled = true, masterVolume = 1, musicVolume = 1, effectsVolume = 1, voiceVolume = 1 },
    },
    ui = {
        general = {
            drawHud = true, showIndicatorNames = true, hudScale = 1,
            cursorStyle = 1, hudStyle = 1, hudPopupTime = 5, hudFade = true,
        },
    },
    game = {
        shipFlight = { maxSpeedGame = 1.0 },
        travelDrive = { maxSpeedByZone = { openSpace = 100.0 } },
    },
}
HeadlessEnv.setGlobal("Config", mockConfig)

dofile(repoRoot .. "/script/Config/Render/SpeedFeelConfig.lua")

-- Real CameraShake + lightweight CameraManager stub
local CameraShake = require("Modules.Cameras.Managers.CameraShake")
local mockEye = { x = 0, y = 0, z = 0 }
---@type CameraShake
local mockShake = CameraShake()
local mockFovOffset = 0
local mockActiveCamera = "main"
local mockRot = {
    getForward = function() return { x = 0, y = 0, z = -1 } end,
    getRight = function() return { x = 1, y = 0, z = 0 } end,
    getUp = function() return { x = 0, y = 1, z = 0 } end,
}

HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return {
        getShake = function() return mockShake end,
        getEye = function() return mockEye end,
        getActiveCameraName = function() return mockActiveCamera end,
        ---@param deg number
        setFovOffset = function(_, deg) mockFovOffset = deg end,
        getFov = function() return mockConfig.render.camera.fov + mockFovOffset end,
        getViewRot = function() return mockRot end,
    }
end)

-- Stubs for SpeedFeelSystem, UserSettings, DebrisImpact
HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
    setFullscreen = function() end,
    setSize = function() end,
    setCenteredPosition = function() end,
    setPresentMode = function() end,
})
HeadlessEnv.setGlobal("Event", { PreRender = "PreRender" })
HeadlessEnv.setGlobal("EventBus", { subscribe = function() return {} end })

HeadlessEnv.setPreload("Core.ECS.Registry", function() return { destroyEntity = function() end } end)
HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return { TravelDrive = "TravelDrive", Defense = "Defense" }
end)
HeadlessEnv.setPreload("Modules.Core.Components", function()
    return { Health = "Health" }
end)
HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return { RigidBody = "RigidBody" }
end)
local mockShipSpeed = 1.0
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFlightSystem", function()
    return { getSpeed = function() return mockShipSpeed end }
end)
local mockMotionFx = {
    aberration = 0, vignette = 0, radialBlur = 0, travelDrive = 0,
    travelFlash = 0, blurClearRadius = 0,
}
HeadlessEnv.setPreload("Modules.Rendering.Systems.RenderCoreSystem", function()
    return { motionFx = mockMotionFx }
end)
HeadlessEnv.setPreload("Modules.Rendering.Entities.SpaceDustEntity", function()
    return function()
        return { isValid = function() return false end }, { layers = {}, bubble = {} }
    end
end)
local mockBoostKey = 0
HeadlessEnv.setPreload("Input.ActionBindings.ShipActions", function()
    return { Boost = { get = function() return mockBoostKey end } }
end)
HeadlessEnv.setPreload("Modules.Constructs.Systems.AutoPilotSystem", function()
    return { isActive = function() return false end }
end)
HeadlessEnv.setPreload("Modules.Physics.Systems.GravityWellSystem", function()
    return { depth = 0 }
end)
HeadlessEnv.setPreload("Shared.Rendering.Looks", function()
    return { apply = function() end }
end)
HeadlessEnv.setPreload("Shared.Audio.MusicPlayer", function()
    return { setGlobalVolume = function() end }
end)
HeadlessEnv.setPreload("Shared.Audio.ShipVoice", function()
    return { refreshVolume = function() end }
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = function() end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Entities.ImpactEffectEntity", function()
    return function() end
end)

-- GameState defaults matching script/Types/GameState.lua
local mockGameState = {
    paused = false,
    render = {
        fullscreen = true,
        fullscreenExclusive = false,
        resX = 1920,
        resY = 1080,
        vsync = false,
        superSampleRate = 1,
        fov = 70,
        bloom = true,
        smoothing = true,
        look = "meridian",
        filmGrain = true,
        textureQuality = 2,
        speedFov = Config.render.speedFeel.settings.fov,
        speedShake = Config.render.speedFeel.settings.shake,
        speedBlur = Config.render.speedFeel.settings.radialBlur,
        speedAberration = Config.render.speedFeel.settings.aberration,
        speedVignette = Config.render.speedFeel.settings.vignette,
        speedTravelDrive = Config.render.speedFeel.settings.travelDrive,
        speedDust = false, -- keep dust stubbed off in unit test
        speedIntensity = Config.render.speedFeel.settings.intensity,
        shakeIntensity = Config.render.speedFeel.settings.shakeIntensity,
    },
    audio = { soundEnabled = true, masterVolume = 1, musicVolume = 1, effectsVolume = 1, voiceVolume = 1 },
    input = { invertPitch = false, mouseSensitivity = 0.5 },
    privacy = { sendCrashReports = true },
    ui = {
        drawHud = true, showIndicatorNames = true, hudScale = 1,
        cursorStyle = 1, hudStyle = 1, hudPopupTime = 5, hudFade = true,
    },
}
HeadlessEnv.setGlobal("GameState", mockGameState)

local mockMeridian = { playerShip = nil, docked = nil }
HeadlessEnv.setGlobal("Meridian", mockMeridian)

local Units = require("Shared.Units")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")
local SpeedFeelSystem = require("Modules.Rendering.Systems.SpeedFeelSystem")
local UserSettings = require("Shared.UserSettings")
local DebrisImpact = require("Shared.Helpers.DebrisImpact")

local passed = 0
---@param name string
---@param cond boolean
---@param detail? string|number
local function check(name, cond, detail)
    if not cond then
        io.stderr:write("FAIL: " .. name .. (detail and (" (" .. tostring(detail) .. ")") or "") .. "\n")
        os.exit(1)
    end
    passed = passed + 1
end

local function resetAll()
    clock.t = clock.t + 5.0
    mockGameState.paused = false
    mockGameState.render.speedShake = true
    mockGameState.render.speedIntensity = 1.0
    mockGameState.render.shakeIntensity = 1.0
    mockMeridian.docked = nil
    mockEye = { x = 0, y = 0, z = 0 }
    mockActiveCamera = "main"
    CameraImpulse.reset(true)
end

-- 1. Shield vs hull hit: damage-scaled and hull > shield
resetAll()
local shieldLight = CameraImpulse.emit("shieldHit", 10)
resetAll()
local shieldHeavy = CameraImpulse.emit("shieldHit", 60)
resetAll()
local hullLight = CameraImpulse.emit("hullHit", 10)
resetAll()
local hullHeavy = CameraImpulse.emit("hullHit", 60)
check("shield hit emits positive trauma", shieldLight > 0, shieldLight)
check("shield hit scales with damage", shieldHeavy > shieldLight, shieldLight .. " vs " .. shieldHeavy)
check("hull hit stronger than shield hit (light)", hullLight > shieldLight, hullLight .. " vs " .. shieldLight)
check("hull hit stronger than shield hit (heavy)", hullHeavy > shieldHeavy, hullHeavy .. " vs " .. shieldHeavy)
check("hull hit scales with damage", hullHeavy > hullLight, hullLight .. " vs " .. hullHeavy)

-- 2. Explosions: sizeClass ordering, distance falloff, cutoff = 0, out-of-range doesn't eat cooldown
resetAll()
local posNear = Position(Units.km(100), 0, 0)
local expSmall = CameraImpulse.emit("explosion", nil, posNear, "small")
resetAll()
local expMed = CameraImpulse.emit("explosion", nil, posNear, "medium")
resetAll()
local expLarge = CameraImpulse.emit("explosion", nil, posNear, "large")
resetAll()
local expCap = CameraImpulse.emit("explosion", nil, posNear, "capital")
check("explosion sizeClass monotonic small < medium < large < capital",
    expSmall > 0 and expSmall < expMed and expMed < expLarge and expLarge < expCap,
    string.format("%.4f < %.4f < %.4f < %.4f", expSmall, expMed, expLarge, expCap))

resetAll()
local posClose = Position(Units.km(50), 0, 0)
local posMid = Position(Units.km(400), 0, 0)
local posFar = Position(Units.km(1400), 0, 0)
local tClose = CameraImpulse.emit("explosion", nil, posClose, "large")
resetAll()
local tMid = CameraImpulse.emit("explosion", nil, posMid, "large")
resetAll()
local tFar = CameraImpulse.emit("explosion", nil, posFar, "large")
check("explosion attenuates with distance", tClose > tMid and tMid > 0, tClose .. " > " .. tMid)
check("explosion beyond cutoff produces zero trauma", tFar == 0 and mockShake.trauma == 0, tFar)

-- Out-of-range explosion at same timestamp must NOT block an immediate nearby explosion
local tAfterFar = CameraImpulse.emit("explosion", nil, posClose, "large")
check("out-of-range explosion does not consume cooldown", tAfterFar > 0, tAfterFar)

-- 3. DebrisImpact.strike: playerShip emits damage-scaled trauma, NPC emits 0
resetAll()
---@class (exact) TestCameraImpulseDefenseStub
---@field applyDamage fun(self: TestCameraImpulseDefenseStub, dmg: number): number, number

---@class (exact) TestCameraImpulseHealthStub
---@field isDestroyed fun(): boolean
---@field getCurrentHealth fun(): number
---@field setCurrentHealth fun(self: TestCameraImpulseHealthStub, v: number)

local function makeShip()
    local hp = 500
    return {
        ---@param cmp string
        ---@return TestCameraImpulseDefenseStub|TestCameraImpulseHealthStub|nil
        get = function(_, cmp)
            if cmp == "Defense" then
                return {
                    ---@param dmg number
                    ---@return number, number
                    applyDamage = function(_, dmg) return dmg * 0.5, dmg * 0.5 end,
                }
            elseif cmp == "Health" then
                return {
                    isDestroyed = function() return false end,
                    getCurrentHealth = function() return hp end,
                    ---@param v number
                    setCurrentHealth = function(_, v) hp = v end,
                }
            end
            return nil
        end,
    }
end
local playerShip = makeShip() --[[@as Entity]]
local npcShip = makeShip() --[[@as Entity]]
mockMeridian.playerShip = playerShip
local spark = { color = { 1, 0.8, 0.5 }, intensity = 1, radius = 0.2, duration = 0.2 }

DebrisImpact.strike(npcShip, 35, Position(0, 0, 0), spark)
check("debris impact on NPC ship produces zero trauma", mockShake.trauma == 0, mockShake.trauma)

DebrisImpact.strike(playerShip, 10, Position(0, 0, 0), spark)
local debrisLow = mockShake.trauma
resetAll()
mockMeridian.playerShip = playerShip
DebrisImpact.strike(playerShip, 40, Position(0, 0, 0), spark)
local debrisHigh = mockShake.trauma
check("debris impact on playerShip emits damage-scaled trauma",
    debrisLow > 0 and debrisHigh > debrisLow, debrisLow .. " vs " .. debrisHigh)

-- 4. Jump departure & arrival impulses + reset on pause/dock/teardown
resetAll()
local jDep = CameraImpulse.emit("jumpDepart")
check("jumpDepart emits trauma", jDep > 0 and mockShake.trauma > 0, jDep)
CameraImpulse.reset(true)
check("reset clears trauma (e.g. entering loading screen)", mockShake.trauma == 0, mockShake.trauma)
local jArr = CameraImpulse.emit("jumpArrive")
check("jumpArrive emits trauma", jArr > 0 and mockShake.trauma > 0, jArr)

-- Docked suppresses impulses
resetAll()
mockMeridian.docked = { label = "Test Station" }
check("docked suppresses impulses", CameraImpulse.emit("hullHit", 50) == 0)

-- Paused suppresses impulses
resetAll()
mockGameState.paused = true
check("paused suppresses impulses", CameraImpulse.emit("hullHit", 50) == 0)

-- 5. Independent shakeIntensity & speedShake gating (CameraImpulse + SpeedFeelSystem)
resetAll()
mockGameState.render.speedShake = false
mockGameState.render.shakeIntensity = 1.0
check("speedShake=false suppresses CameraImpulse", CameraImpulse.emit("hullHit", 50) == 0)

resetAll()
mockGameState.render.speedShake = true
mockGameState.render.shakeIntensity = 0
check("shakeIntensity=0 suppresses CameraImpulse", CameraImpulse.emit("hullHit", 50) == 0)

resetAll()
mockGameState.render.speedShake = true
mockGameState.render.shakeIntensity = nil -- older user.ini fallback
check("shakeIntensity=nil defaults to 1.0 in CameraImpulse", CameraImpulse.getIntensity() == 1.0)
check("shakeIntensity=nil defaults to 1.0 in SpeedFeelSystem", SpeedFeelSystem:getShakeIntensity() == 1.0)
check("shakeIntensity=nil still emits trauma", CameraImpulse.emit("shieldHit", 30) > 0)

-- Test SpeedFeelSystem:onPreRender with shakeIntensity=0 vs speedIntensity=1.0
resetAll()
---@class (exact) TestCameraImpulseRigidBodyHandle
---@field getVelocity fun(): { x: number, y: number, z: number }
---@field getPos fun(): { x: number, y: number, z: number }
---@field getRot fun(): { getForward: fun(): { x: number, y: number, z: number }, getRight: fun(): { x: number, y: number, z: number }, getUp: fun(): { x: number, y: number, z: number } }

---@class (exact) TestCameraImpulseRigidBodyComponent
---@field getRigidBody fun(): TestCameraImpulseRigidBodyHandle
---@field getRadius fun(): number

local mockShipEntity = {
    isValid = function() return true end,
    ---@param cmp string
    ---@return TestCameraImpulseRigidBodyComponent|nil
    get = function(_, cmp)
        if cmp == "RigidBody" then
            return {
                getRigidBody = function()
                    return {
                        getVelocity = function() return { x = 0, y = 0, z = -1.5 } end,
                        getPos = function() return { x = 0, y = 0, z = -5 } end,
                        getRot = function() return mockRot end,
                    }
                end,
                getRadius = function() return 0.02 end,
            }
        end
        return nil
    end,
}
local rawGame = { playerShip = mockShipEntity, mapMode = 0, player = nil }
local mockGame = rawGame --[[@as Meridian]]
SpeedFeelSystem:enable(mockGame)
local fakeEvent = { deltaTime = function() return 0.05 end } --[[@as EventData]]

-- Case A: shakeIntensity = 0, speedIntensity = 1.0 -> shake is 0, FOV/aberration active
mockShipSpeed = 1.5
mockBoostKey = 1.0
mockGameState.render.speedShake = true
mockGameState.render.shakeIntensity = 0
mockGameState.render.speedIntensity = 1.0
mockShake:addTrauma(0.5)
SpeedFeelSystem:onPreRender(fakeEvent)
check("SpeedFeelSystem resets shake when shakeIntensity=0",
    mockShake.trauma == 0 and mockShake.rumble == 0,
    string.format("trauma=%.3f rumble=%.3f", mockShake.trauma, mockShake.rumble))
check("SpeedFeelSystem keeps FOV/aberration active when shakeIntensity=0",
    mockFovOffset > 0 and mockMotionFx.aberration > 0,
    string.format("fov=%.3f aber=%.3f", mockFovOffset, mockMotionFx.aberration))

-- Case B: speedIntensity = 0, shakeIntensity = 1.0 -> shake is active, FOV/aberration 0
resetAll()
SpeedFeelSystem:resetState()
mockShipSpeed = 1.5
mockBoostKey = 1.0
mockGameState.render.speedShake = true
mockGameState.render.speedIntensity = 0
mockGameState.render.shakeIntensity = 1.0
SpeedFeelSystem:onPreRender(fakeEvent)
check("SpeedFeelSystem keeps rumble active when speedIntensity=0 and shakeIntensity=1",
    mockShake.rumble > 0, mockShake.rumble)

-- Case C: normal frame preserves active event-driven trauma
resetAll()
SpeedFeelSystem:resetState()
mockBoostKey = 0
mockShipSpeed = 0.5
local hitTrauma = CameraImpulse.emit("hullHit", 60)
SpeedFeelSystem:onPreRender(fakeEvent)
check("SpeedFeelSystem preserves event-driven trauma during normal frames",
    mockShake.trauma >= hitTrauma - 1e-6,
    string.format("before=%.4f after=%.4f", hitTrauma, mockShake.trauma))

-- Case D: pause resets active trauma
mockGameState.paused = true
SpeedFeelSystem:onPreRender(fakeEvent)
check("SpeedFeelSystem resets active trauma when paused",
    mockShake.trauma == 0 and mockShake.rumble == 0)

-- 6. Sustained rapid multi-weapon fire stays bounded below 1.0
resetAll()
local shieldCap = Config.render.speedFeel.impulses.shieldHit.cap
for i = 1, 50 do
    clock.t = clock.t + 0.02 -- 50 Hz rapid fire
    CameraImpulse.emit("shieldHit", 60)
    check("rapid shield fire bounded by cap",
        mockShake.trauma <= shieldCap + 1e-6 and mockShake.trauma < 1.0,
        string.format("iter=%d trauma=%.4f cap=%.4f", i, mockShake.trauma, shieldCap))
end

resetAll()
local hullCap = Config.render.speedFeel.impulses.hullHit.cap
mockGameState.render.shakeIntensity = 2.0 -- even at 200% intensity, rapid fire stays bounded
for i = 1, 50 do
    clock.t = clock.t + 0.02
    CameraImpulse.emit("hullHit", 60)
    check("rapid hull fire at 200% bounded by cap (< 1.0)",
        mockShake.trauma <= hullCap + 1e-6 and mockShake.trauma < 1.0,
        string.format("iter=%d trauma=%.4f cap=%.4f", i, mockShake.trauma, hullCap))
end

-- 7. UserSettings snapshot / differsFrom / restore / reset("graphics")
resetAll()
mockGameState.render.shakeIntensity = 1.0
local snap = UserSettings.snapshot()
check("UserSettings.snapshot captures shakeIntensity", snap.values["render.shakeIntensity"] == 1.0)
mockGameState.render.shakeIntensity = 0.35
check("UserSettings.differsFrom detects shakeIntensity change", UserSettings.differsFrom(snap) == true)
UserSettings.restore(snap)
check("UserSettings.restore restores shakeIntensity", mockGameState.render.shakeIntensity == 1.0)
mockGameState.render.shakeIntensity = 1.75
UserSettings.reset("graphics")
check("UserSettings.reset('graphics') resets shakeIntensity to 1.0", mockGameState.render.shakeIntensity == 1.0)

print(string.format("test-camera-impulse: ALL %d CHECKS PASSED.", passed))
