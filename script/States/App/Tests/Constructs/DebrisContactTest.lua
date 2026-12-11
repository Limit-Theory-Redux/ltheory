-- A wreck's pieces against the player's ship (`DebrisContactSystem`), in the Destruction Showcase: a
-- frigate is killed and breaks up, and the player's ship is flown through its debris field twice, along
-- a line through its middle, at a steady velocity (set each frame, as a flight would hold it):
-- - at cruise speed: pieces hit it, the nearest are put into physics and pushed off their paths, and
--   a piece let go drifts on from where it was pushed to, with no jump;
-- - at travel speed: pieces still hit it (none passes through in a step).
-- At both: each hit's damage is within its cap, the bodies never more than `bodies`, the ship alive.
-- Then, far from the field, the system's cost is only its distance checks.
--
--   LTHEORY_DEBRIS_SHOTS   a folder: a screenshot half way through the cruise pass
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/DebrisContactTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/asteroid-debris.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local Physics = require('Modules.Physics.Components')
local Salvage = require('Modules.Salvage.Components')
local DebrisFieldSystem = require('Modules.Salvage.Systems.DebrisFieldSystem')
local DebrisContactSystem = require('Modules.Salvage.Systems.DebrisContactSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local SimClock = require('Shared.Helpers.SimClock')
local Game = require('States.App.LTheoryRedux')

---@class DebrisContactTest: LimitTheoryRedux
local DebrisContactTest = Subclass("DebrisContactTest", Game)

local SHOTS = os.getenv('LTHEORY_DEBRIS_SHOTS')
local SETTLE_FRAMES = 60
-- The frigate's place in the showcase's kinds.
local FRIGATE = 3
-- The passes: speed (m/s) and how far before and past the field's middle they start and end (m).
local PASSES = {
    { name = "cruise", speed = 100, from = 900 },
    { name = "travel", speed = 3000, from = 9000 },
}
-- The most frames to wait for the field, and for a pass.
local FIELD_WITHIN, PASS_WITHIN = 60 * 60, 60 * 60
-- Frames measured far from the field, and how far (m).
local FAR_FRAMES, FAR_M = 240, 60000
-- A piece let go may be this far (m) from where its body was, and must be this far off its old path
-- to count as pushed.
local JUMP_M, PUSHED_M = 0.01, 1

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'DebrisContactTest')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
DebrisContactTest.autostartScenario = scenario
DebrisContactTest.autostartSeed = 1

local metre = ScaleConfig:toGameUnits(1, "starSystem")

local function distance(ax, ay, az, bx, by, bz)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end

function DebrisContactTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    -- Each piece let go: how far its body was off its old path (pushed), and how far its new path
    -- starts from its body (a jump).
    self.lettings, self.pushed, self.worstJump = 0, 0, 0
    local settle = DebrisFieldSystem.settle
    DebrisFieldSystem.settle = function(system, data, i, keep)
        local chunk = data.chunks[i]
        if not (keep and chunk and data.motions[i].loose) then return settle(system, data, i, keep) end
        local body = chunk:get(Physics.RigidBody):getRigidBody():getPos()
        local ox, oy, oz = system:pieceMotion(data, i)
        settle(system, data, i, keep)
        local nx, ny, nz = system:pieceMotion(data, i)
        self.lettings = self.lettings + 1
        if distance(ox, oy, oz, body.x, body.y, body.z) / metre > PUSHED_M then self.pushed = self.pushed + 1 end
        self.worstJump = math.max(self.worstJump, distance(nx, ny, nz, body.x, body.y, body.z) / metre)
    end
end

function DebrisContactTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("DebrisContactTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("DebrisContactTest: FAILED: " .. what, ...)
    end
    return ok
end

function DebrisContactTest:finish()
    self.finished = true
    Log.Info("DebrisContactTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function DebrisContactTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("DebrisContactTest: saved %s", path)
end

---The field the frigate broke into, once its pieces are built.
---@return DebrisFieldComponent|nil
local function fieldData()
    for _, field in ipairs(DebrisFieldSystem.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data and #data.chunks > 1 then return data end
    end
    return nil
end

---The player's ship whole again: hull and shield full.
function DebrisContactTest:mend()
    local ship = self.playerShip
    local health = ship:get(CoreComponents.Health)
    health:setCurrentHealth(health:getMaxHealth())
    local defense = ship:get(Constructs.Defense)
    if defense then defense:setCurrentShield(defense:getMaxShield()) end
end

---Starts pass `index`: the ship put `from` before the field's middle on the line it came from.
function DebrisContactTest:startPass(index)
    local pass = PASSES[index]
    local mx, my, mz = DebrisFieldSystem.middleOf(self.field)
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    local p = body:getPos()
    if not self.dir then
        local d = math.max(distance(mx, my, mz, p.x, p.y, p.z), 1e-12)
        self.dir = { (mx - p.x) / d, (my - p.y) / d, (mz - p.z) / d }
    end
    local dir, from = self.dir, pass.from * metre
    body:setPos(Position(mx - dir[1] * from, my - dir[2] * from, mz - dir[3] * from))
    self:mend()
    local hits, damage, shards = DebrisContactSystem:stats()
    self.pass = { index = index, name = pass.name, speed = pass.speed * metre, frames = 0, length = 2 * from,
        hits = hits, damage = damage, shards = shards, bodies = 0 }
    DebrisContactSystem:measure(true)
    Log.Info("DebrisContactTest: the %s pass, %.0f m/s through the field", pass.name, pass.speed)
end

---The closest any piece came to the ship this pass, beyond the two touching (metres: below 0, they
---overlapped), and the ship's speed as measured: for a pass with no hits.
function DebrisContactTest:closest(pass, body)
    local field, cfg = self.field, Config.game.wreckDebris
    local p = body:getPos()
    if not pass.startAt then pass.startAt, pass.startPos = SimClock:now(), Position(p.x, p.y, p.z) end
    local elapsed = SimClock:now() - pass.startAt
    if elapsed > 0 then
        local s0 = pass.startPos
        pass.measured = distance(p.x, p.y, p.z, s0.x, s0.y, s0.z) / metre / elapsed
    end
    local shipR = self.playerShip:get(Physics.RigidBody):getRadius() * cfg.impact.shipShare
    for i = 1, #field.chunks do
        local r = field.motions[i].radius
        if r then
            local x, y, z = DebrisFieldSystem:pieceMotion(field, i)
            local gap = (distance(x, y, z, p.x, p.y, p.z) - r - shipR) / metre
            if not pass.closest or gap < pass.closest then pass.closest, pass.closestPiece = gap, i end
        end
    end
end

---Holds the ship's velocity along the line, and ends the pass past the field.
function DebrisContactTest:flyPass()
    local pass = self.pass
    pass.frames = pass.frames + 1
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    -- Until the ship is past the keel, it is aimed at where the keel will be as it gets there: the wreck
    -- drifts, and a line aimed at the start would pass beside it.
    local p0 = body:getPos()
    local kx, ky, kz, kvx, kvy, kvz = DebrisFieldSystem:pieceMotion(self.field, 1)
    local dx, dy, dz = kx - p0.x, ky - p0.y, kz - p0.z
    if dx * self.dir[1] + dy * self.dir[2] + dz * self.dir[3] > 0 then
        local t = math.sqrt(dx * dx + dy * dy + dz * dz) / pass.speed
        dx, dy, dz = dx + kvx * t, dy + kvy * t, dz + kvz * t
        local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-12)
        self.dir = { dx / d, dy / d, dz / d }
    end
    local dir = self.dir
    body:setVelocity(Vec3f(dir[1] * pass.speed, dir[2] * pass.speed, dir[3] * pass.speed), Vec3f(0, 0, 0))
    pass.bodies = math.max(pass.bodies, DebrisContactSystem.count)
    self:closest(pass, body)
    local mx, my, mz = DebrisFieldSystem.middleOf(self.field)
    local p = body:getPos()
    local along = (p.x - mx) * dir[1] + (p.y - my) * dir[2] + (p.z - mz) * dir[3]
    -- The shot as the cruise pass reaches the field's middle.
    if SHOTS and pass.index == 1 and not pass.shotTaken and along >= -50 * metre then
        pass.shotTaken = true
        self.shot = SHOTS .. "/debris-contact.png"
    end
    if along * 2 >= pass.length or pass.frames > PASS_WITHIN then self:endPass() end
end

function DebrisContactTest:endPass()
    local pass, cfg = self.pass, Config.game.wreckDebris
    local hits, damage, shards, _, most, cpuMs = DebrisContactSystem:stats()
    DebrisContactSystem:measure(false)
    hits, damage, shards = hits - pass.hits, damage - pass.damage, shards - pass.shards
    Log.Info("DebrisContactTest: %s pass: %d hits (%d by shrapnel), %.2f damage, at most %d bodies, %.3f ms a frame",
        pass.name, hits, shards, damage, pass.bodies, cpuMs / math.max(pass.frames, 1))
    Log.Info("DebrisContactTest: %s pass: %d frames, on average %.0f m/s, closest piece %s %.1f m beyond touching",
        pass.name, pass.frames, pass.measured or 0, tostring(pass.closestPiece), pass.closest or -1)
    Log.Info("DebrisContactTest: %s pass: the system saw the ship at %.0f m/s", pass.name,
        DebrisContactSystem.seenSpeed or -1)
    self:check(hits > 0, "%s: pieces hit the ship (%d)", pass.name, hits)
    self:check(damage <= hits * cfg.impact.maxDamage + 1e-9, "%s: each hit's damage is within %.0f (%.2f in %d)",
        pass.name, cfg.impact.maxDamage, damage, hits)
    self:check(most <= cfg.bodies, "%s: at most %d bodies at once (%d)", pass.name, cfg.bodies, most)
    local health = self.playerShip:get(CoreComponents.Health)
    self:check(not health:isDestroyed(), "%s: the ship came through (%.0f of %.0f hull)", pass.name,
        health:getCurrentHealth(), health:getMaxHealth())
    if pass.index == 1 then
        self:check(pass.bodies > 0, "cruise: pieces near its path were put into physics (%d)", pass.bodies)
    end
    self.pass = nil
    self.passIndex = (self.passIndex or 0) + 1
    -- The ship stops; the pieces it pushed drift on.
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---After the passes: the pieces let go, then the cost far from the field.
function DebrisContactTest:checkLettings()
    self:check(self.lettings > 0, "pieces were let go as the ship left them (%d)", self.lettings)
    self:check(self.pushed > 0, "pieces were pushed off their paths (%d of %d let go)", self.pushed, self.lettings)
    self:check(self.worstJump <= JUMP_M, "a piece let go drifts on from where it was (at most %.4f m off)",
        self.worstJump)
    local mx, my, mz = DebrisFieldSystem.middleOf(self.field)
    local body = self.playerShip:get(Physics.RigidBody):getRigidBody()
    local away, dir = FAR_M * metre, self.dir
    body:setPos(Position(mx - dir[1] * away, my - dir[2] * away, mz - dir[3] * away))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    DebrisContactSystem:stats()
    DebrisContactSystem:measure(true)
    self.far = 0
end

function DebrisContactTest:checkFar()
    local _, _, _, bodies, _, cpuMs = DebrisContactSystem:stats()
    DebrisContactSystem:measure(false)
    Log.Info("DebrisContactTest: %.0f km from the field: %.4f ms a frame", FAR_M / 1000, cpuMs / FAR_FRAMES)
    self:check(bodies == 0, "far from the field, no piece is in physics (%d)", bodies)
    self:finish()
end

function DebrisContactTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.finished then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < SETTLE_FRAMES then return end
    if not self.started then
        -- A frigate, made to break up, at its last hit's worth of hull.
        self.started = self.frames
        self.scenarioData.kind = FRIGATE - 1
        self.scenarioData.breaks = true
        scenario.regenerate(self)
        local health = self.scenarioData.handle.root:get(CoreComponents.Health)
        health:setCurrentHealth(1)
        return
    end
    if not self.field then
        self.field = self.scenarioData.wreck and fieldData()
        if self.field then
            Log.Info("DebrisContactTest: the frigate broke into %d pieces", #self.field.chunks)
            self.passIndex = 1
            self:startPass(1)
        elseif self.frames - self.started > FIELD_WITHIN then
            self:check(false, "the frigate broke up into a field")
            self:finish()
        end
        return
    end
    if self.pass then return self:flyPass() end
    if self.passIndex <= #PASSES then return self:startPass(self.passIndex) end
    if not self.far then return self:checkLettings() end
    self.far = self.far + 1
    if self.far >= FAR_FRAMES then self:checkFar() end
end

return DebrisContactTest
