-- Hits on the player's own ship, seen from the chase camera (#771): starts the Galaxy scenario, holds the
-- player's ship still in open space and lands a steady hail of hits on it (`ProjectileSystem:
-- spawnImpactEffect`, as a shot's hit does), first on its shield, then on its hull. The picture is read back
-- every few frames: its mean brightness (Rec. 709 luma, 0 to 1) and how much of it is blown out.
--
-- - Under fire the picture's mean brightness, and its brightest frame's, stay within a set factor of the
--   picture without it, and little of it is blown out: hits next to the camera do not blind.
-- - The hits still show: some of the picture is clearly brighter under fire than the same pixels were
--   without it (the ship and the camera hold still).
-- - A hit on another ship at a fighting distance bursts as bright as ever (`ImpactGlare`).
-- - Slow, steady fire on the shield (a hit every 0.8 s, so older hits stay in its list past their glow) lights
--   no more of the picture than the hail does: an old hit is never drawn as the shield breaking.
-- - Rocks striking the ship (`DebrisImpact.strike`, as a rubble pocket's do, #992) are held to the same
--   limits as a weapon's hits; the ship's shield and hull are topped up after each, so it lives.
--
--   LTHEORY_GLARE_SHOTS   a folder: a screenshot of each phase, and of its most blown-out frame
local ffi = require('ffi')
local Scenarios = require('Config.Scenarios')
local PhysicsComponents = require('Modules.Physics.Components')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local WeaponSystem = require('Modules.Constructs.Systems.WeaponSystem')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local ShieldSystem = require('Modules.Constructs.Systems.ShieldSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local ImpactGlare = require('Shared.Helpers.ImpactGlare')
local WeatherSystem = require('Modules.Weather.Systems.WeatherSystem')
local DebrisImpact = require('Shared.Helpers.DebrisImpact')
local Constructs = require('Modules.Constructs.Components')
local CoreComponents = require('Modules.Core.Components')
local Game = require('States.App.LTheoryRedux')

---@class ImpactGlareTest: LimitTheoryRedux
local ImpactGlareTest = Subclass("ImpactGlareTest", Game)

local SHOTS = os.getenv('LTHEORY_GLARE_SHOTS')
local SETTLE_FRAMES = 120
local SETTLE_S = 2.0
local PHASE_S = 3.0
-- Hits a second: a few fighters' guns on the ship.
local HITS_PER_S = 20
-- And of the slow fire, and how long it lasts: long enough for its list of hits to fill.
local SLOW_HITS_PER_S, SLOW_S = 1.25, 6.0
-- The picture is read every this many frames, every this many pixels across and down.
local SAMPLE_EVERY, PIXEL_STEP = 3, 4
-- A pixel this bright (luma) is blown out.
local BLOWN = 0.95
-- Under fire, the most the picture's mean brightness may grow by (a factor of the calm picture's, plus a
-- floor for a nearly black one) and its brightest frame's; and the most of it that may be blown out in
-- any frame (about the ship's own share of it: the ship lit white by a hit, not the screen). Before #771
-- a hail of hits on the ship grew the mean by half and blew out a fifth of the picture.
local MEAN_FACTOR, PEAK_FACTOR, FLOOR = 1.2, 1.35, 0.01
local BLOWN_MAX = 0.05
-- A pixel this much brighter (luma) than it was without the fire shows a hit; and the least share of
-- the picture that must, in some frame of the fire.
local BRIGHTER, SHOWS = 0.1, 0.001

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'ImpactGlareTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
scenario.economyDensity = 0.3
ImpactGlareTest.autostartScenario = scenario
ImpactGlareTest.autostartSeed = 7

function ImpactGlareTest:onInit()
    Game.onInit(self)
    -- No storm: its lightning would light the calm picture and the fire's alike, at chance moments.
    WeatherSystem.enabled = false
    -- The picture is read back after each frame (`captureTick`), at the capture size.
    self.captureMode = true
end

function ImpactGlareTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ImpactGlareTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ImpactGlareTest: FAILED: " .. what, ...)
    end
    return ok
end

function ImpactGlareTest:finish()
    Log.Info("ImpactGlareTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function body(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

local pixels, pixelCount
-- The calm picture's luma at each sampled pixel, the last calm frame's.
local calmLuma = {}

---The picture's mean luma, its share of blown-out pixels and its share of pixels `BRIGHTER` than in the
---calm picture, read back from the frame just drawn; `keep` keeps its luma as the calm picture's.
local function measure(keep)
    Renderer:sync()
    Window:beginDraw()
    local tex = Tex2D.ScreenCapture()
    Window:endDraw()
    local size = tex:getSize()
    local bytes = tex:getDataBytes(PixelFormat.RGBA, DataFormat.U8)
    local n = bytes:getSize()
    if n ~= pixelCount then
        pixels, pixelCount = ffi.new("uint8_t[?]", n), n
    end
    bytes:rewind()
    bytes:read(pixels, n)
    local w, h = size.x, size.y
    local sum, blown, brighter, count = 0, 0, 0, 0
    for y = 0, h - 1, PIXEL_STEP do
        local row = y * w * 4
        for x = 0, w - 1, PIXEL_STEP do
            local i = row + x * 4
            local luma = (0.2126 * pixels[i] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i + 2]) / 255
            count = count + 1
            sum = sum + luma
            if luma >= BLOWN then blown = blown + 1 end
            if keep then
                calmLuma[count] = luma
            elseif calmLuma[count] and luma - calmLuma[count] >= BRIGHTER then
                brighter = brighter + 1
            end
        end
    end
    count = math.max(count, 1)
    return sum / count, blown / count, brighter / count
end

function ImpactGlareTest:captureTick()
    local phase = self.phase
    if not phase or not phase.measuring then return end
    self.sampleFrame = (self.sampleFrame or 0) + 1
    if self.sampleFrame % SAMPLE_EVERY ~= 0 then return end
    if Window:width() < 2 or Window:height() < 2 then return end
    local mean, blown, brighter = measure(phase.shield == nil)
    phase.shows = math.max(phase.shows or 0, brighter)
    phase.sum, phase.count = (phase.sum or 0) + mean, (phase.count or 0) + 1
    if SHOTS and blown > (phase.blown or 0) and blown > 0.005 then
        self:captureSave(SHOTS .. "/glare-" .. phase.name .. "-worst.png")
    end
    phase.peak = math.max(phase.peak or 0, mean)
    phase.blown = math.max(phase.blown or 0, blown)
    if self.shot then
        self:captureSave(self.shot)
        self.shot = nil
    end
end

---A random direction, even over the sphere.
local function direction(rng)
    local z = rng:getUniform() * 2 - 1
    local a = rng:getUniform() * math.pi * 2
    local s = math.sqrt(1 - z * z)
    return Vec3f(s * math.cos(a), s * math.sin(a), z)
end

---One hit on the player's ship: on its shield bubble (`shield`) or on its hull, from a random side.
function ImpactGlareTest:hit(shield)
    local ship = self.playerShip
    local battery = PlayerArmament.battery
    local dir = direction(self.rng)
    local reach, centre = ShieldSystem:bubbleReach(ship, dir)
    if not reach then return end
    -- The hull lies inside its bubble (`ShieldSystem`: 1.6 of its box across, 1.2 along).
    if not shield then reach = reach / 1.5 end
    local at = Position(centre.x + dir.x * reach, centre.y + dir.y * reach, centre.z + dir.z * reach)
    if self.phase.rock then
        -- A rubble pocket's rock at its most damaging, then the ship as it was.
        local defense, health = ship:get(Constructs.Defense), ship:get(CoreComponents.Health)
        local shieldWas, healthWas = defense and defense:getCurrentShield(), health and health:getCurrentHealth()
        local impact = Config.render.asteroidDebris.rubble.impact
        DebrisImpact.strike(ship, impact.maxDamage, at, impact.spark)
        if defense then defense:setCurrentShield(shieldWas) end
        if health then health:setCurrentHealth(healthWas) end
        return
    end
    ProjectileSystem:spawnImpactEffect(battery, self.weapon.effect.visual, at, shield, ship.id, self.weapon.damage)
end

local PHASES = {
    { name = "calm" },
    { name = "shield", shield = true },
    { name = "slow", shield = true, rate = SLOW_HITS_PER_S, lasts = SLOW_S },
    { name = "hull", shield = false },
    { name = "rock", shield = false, rock = true },
}

function ImpactGlareTest:report(phase)
    local calm = PHASES[1]
    local mean = (phase.sum or 0) / math.max(phase.count or 0, 1)
    Log.Info("ImpactGlareTest: %s: mean %.4f, brightest frame %.4f, blown out %.4f at most (%d frames)",
        phase.name, mean, phase.peak or 0, phase.blown or 0, phase.count or 0)
    if phase == calm then
        self:check((phase.count or 0) > 0, "the picture is read back (%d frames)", phase.count or 0)
        -- A ship's gun's hit on another ship 1 km off: its burst (a shield hit's, about 11 m across).
        local km = ScaleConfig:toGameUnits(1000, "starSystem")
        local dim = ImpactGlare.burstDim(ScaleConfig:toGameUnits(11, "starSystem"), km)
        self:check(dim == 1, "a hit on another ship 1 km off bursts at full brightness (%.3f)", dim)
        return
    end
    local base = (calm.sum or 0) / math.max(calm.count or 0, 1)
    self:check(mean <= base * MEAN_FACTOR + FLOOR,
        "%s: under fire the picture is no more than %.1f times as bright (%.4f, calm %.4f)", phase.name, MEAN_FACTOR,
        mean, base)
    self:check((phase.peak or 0) <= base * PEAK_FACTOR + FLOOR,
        "%s: its brightest frame is no more than %.1f times as bright (%.4f, calm %.4f)", phase.name, PEAK_FACTOR,
        phase.peak or 0, base)
    self:check((phase.blown or 0) <= BLOWN_MAX, "%s: at most %.0f%% of the picture is blown out (%.2f%%)", phase.name,
        BLOWN_MAX * 100, (phase.blown or 0) * 100)
    self:check((phase.shows or 0) >= SHOWS, "%s: the hits show (%.2f%% of the picture brighter at most)", phase.name,
        (phase.shows or 0) * 100)
    if phase.rate then
        self:check((phase.kept or 0) > 2.4 and phase.oldest <= 1,
            "%s: a hit kept %.1f s counts as faded, not as the shield breaking (age %.2f)", phase.name, phase.kept or 0,
            phase.oldest or 0)
        self:check((phase.shows or 0) <= (PHASES[2].shows or 0) + SHOWS,
            "%s: single hits light no more of the picture (%.2f%%) than the hail (%.2f%%)", phase.name,
            (phase.shows or 0) * 100, (PHASES[2].shows or 0) * 100)
    end
end

function ImpactGlareTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local now = Engine:getTime()
    local rb = body(self.playerShip)
    if not self.placed then
        self.placed = true
        local battery = PlayerArmament.battery
        self:check(battery and #battery.turrets > 0, "the player's ship is armed")
        if not battery or #battery.turrets == 0 then return self:finish() end
        self.weapon = WeaponSystem:resolveWeapon(battery.turrets[1].component)
        self.rng = RNG.Create(771)
        -- Open space, above the system's plane, rocks and rings.
        local p = rb:getPos()
        rb:setPos(Position(p.x, p.y + ScaleConfig:toGameUnits(200000, "starSystem"), p.z))
        self.heldRot = rb:getRot()
        self.phaseIndex, self.phaseAt = 1, now
        self.phase = PHASES[1]
    end
    -- The ship holds still; the camera settles behind it before each phase measures.
    rb:setRot(self.heldRot)
    rb:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    local phase = self.phase
    local age = now - self.phaseAt
    phase.measuring = age >= SETTLE_S
    if phase.measuring and phase.shield ~= nil then
        self.owed = (self.owed or 0) + data:deltaTime() * (phase.rate or HITS_PER_S)
        while self.owed >= 1 do
            self.owed = self.owed - 1
            self:hit(phase.shield)
        end
    end
    if SHOTS and phase.measuring and not phase.snapped and age >= SETTLE_S + PHASE_S * 0.5 then
        phase.snapped = true
        self.shot = SHOTS .. "/glare-" .. phase.name .. ".png"
    end
    if phase.rate and phase.measuring then
        for _, hit in ipairs(ShieldSystem.hits[self.playerShip.id] or {}) do
            phase.oldest = math.max(phase.oldest or 0, ShieldSystem.ageOf(hit.at, now))
            phase.kept = math.max(phase.kept or 0, now - hit.at)
        end
    end
    if age >= SETTLE_S + (phase.lasts or PHASE_S) then
        phase.measuring = false
        self:report(phase)
        self.phaseIndex = self.phaseIndex + 1
        self.phase = PHASES[self.phaseIndex]
        self.phaseAt = now
        self.owed = 0
        if not self.phase then return self:finish() end
    end
end

return ImpactGlareTest
