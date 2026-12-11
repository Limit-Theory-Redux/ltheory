-- Death explosions at their hulls' scale, in the Destruction Showcase: a fighter, a frigate and a
-- station are worn down until they die (the showcase hits its hull on a timer), and each final
-- blast (`DestructionSystem`) is checked against its hull:
-- - A ship's fireball is its own 3.5 hull radii, and its light reaches 1.5 fireball sizes.
-- - Its size class's (`Config.weapons.deathExplosion`, the class's largest hull's) is at most a few
--   times its own, so the ship's share of it sets how bright and long its blast is, not a floor.
-- - A station's fireball is 1.6 of its radius.
--
--   LTHEORY_DEATH_SHOTS   a folder: a screenshot of each final blast, from the showcase's camera
--                         (six hull radii out)
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/DeathExplosionTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/presence.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local Salvage = require('Modules.Salvage.Components')
local ExplosionEffectComponent = require('Modules.Constructs.Components.ExplosionEffectComponent')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local SimClock = require('Shared.Helpers.SimClock')
local Game = require('States.App.LTheoryRedux')

---@class DeathExplosionTest: LimitTheoryRedux
local DeathExplosionTest = Subclass("DeathExplosionTest", Game)

local SHOTS = os.getenv('LTHEORY_DEATH_SHOTS')
local SETTLE_FRAMES = 60
-- The kinds checked, by name and their place in the showcase's kinds.
local CASES = {
    { name = "Fighter", index = 1 },
    { name = "Frigate", index = 3 },
    { name = "Station", index = 6 },
}
-- Seconds after its final blast the screenshot is taken, and the next kind is brought.
local SHOT_AFTER_S, NEXT_AFTER_S = 0.3, 2.0
-- The most seconds a kind may take to die.
local DIE_WITHIN_S = 90
-- A ship's fireball and its light, in hull radii and fireball sizes, and a station's, in its
-- radius (as `DestructionSystem` sizes them).
local BLAST_RADII, LIGHT_SIZES, STATION_BLAST = 3.5, 1.5, 1.6
-- The least share of its class's fireball a ship's may be.
local MIN_SHARE = 0.15

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'DeathExplosionTest')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
DeathExplosionTest.autostartScenario = scenario
DeathExplosionTest.autostartSeed = 1

local function near(a, b)
    return math.abs(a - b) <= 1e-6 * math.max(math.abs(b), 1e-12)
end

local function inMetres(gameUnits)
    return gameUnits / ScaleConfig:toGameUnits(1, "starSystem")
end

function DeathExplosionTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function DeathExplosionTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DeathExplosionTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DeathExplosionTest: FAILED: " .. what, ...)
    end
    return ok
end

function DeathExplosionTest:finish()
    self.finished = true
    Log.Info("DeathExplosionTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function DeathExplosionTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("DeathExplosionTest: saved %s", path)
end

---Brings the next kind into the showcase, or ends the test after the last.
function DeathExplosionTest:nextCase(now)
    self.caseIndex = (self.caseIndex or 0) + 1
    local def = CASES[self.caseIndex]
    if not def then return self:finish() end
    -- The showcase's regenerate brings the kind after its current one.
    self.scenarioData.kind = def.index - 1
    scenario.regenerate(self)
    self.case = { name = def.name, started = now }
    Log.Info("DeathExplosionTest: %s", def.name)
end

---Its fireball against its hull.
---@param case table
---@param effect ExplosionEffectComponent
function DeathExplosionTest:checkBlast(case, effect)
    local size, radius = effect.size, case.radius
    Log.Info("DeathExplosionTest: %s (%s, %.0f m) blew up: a %.0f m fireball, light %.0f m, %.2f s",
        case.name, case.sizeClass, inMetres(radius), inMetres(size), inMetres(effect.lightRadius), effect.duration)
    if case.station then
        self:check(near(size, radius * STATION_BLAST), "%s: its fireball is %.1f of its radius (%.0f m, radius %.0f m)",
            case.name, STATION_BLAST, inMetres(size), inMetres(radius))
        return
    end
    self:check(near(size, radius * BLAST_RADII), "%s: its fireball is its own %.1f hull radii (%.0f m, radius %.0f m)",
        case.name, BLAST_RADII, inMetres(size), inMetres(radius))
    self:check(near(effect.lightRadius, size * LIGHT_SIZES), "%s: its light reaches %.1f fireball sizes (%.0f m)",
        case.name, LIGHT_SIZES, inMetres(effect.lightRadius))
    local preset = Config.weapons.deathExplosion[case.sizeClass]
    local share = size / preset.size
    self:check(share >= MIN_SHARE and share <= 1 + 1e-9,
        "%s: its fireball is %.2f of its class's (%s, %.0f m), at least %.2f and at most all of it",
        case.name, share, case.sizeClass, inMetres(preset.size), MIN_SHARE)
end

function DeathExplosionTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.finished then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    local now = SimClock:now()
    local case = self.case
    if not case then return self:nextCase(now) end

    if not case.blast then
        -- Its death began: what its final blast will be known by (the fireball takes its seed).
        if not case.seed then
            local handle = self.scenarioData.handle
            local root = handle and handle.root
            local dying = root and Registry:hasEntity(root) and root:get(Salvage.Dying)
            if dying then
                case.seed, case.sizeClass, case.station = dying.seed, dying.sizeClass, dying.sites ~= nil
                case.radius = handle.rigidBody:getBoundingRadius()
            end
        end
        if case.seed then
            for _, effect in Registry:view(ExplosionEffectComponent) do
                if effect.seed == case.seed then
                    case.blast = now
                    self:checkBlast(case, effect)
                    break
                end
            end
        end
        if not case.blast and now - case.started > DIE_WITHIN_S then
            self:check(false, "%s dies within %d s", case.name, DIE_WITHIN_S)
            return self:nextCase(now)
        end
        return
    end

    if not case.shot and now - case.blast >= SHOT_AFTER_S then
        case.shot = true
        if SHOTS then self.shot = SHOTS .. "/death-" .. case.name:lower() .. ".png" end
    end
    if now - case.blast >= NEXT_AFTER_S then self:nextCase(now) end
end

return DeathExplosionTest
