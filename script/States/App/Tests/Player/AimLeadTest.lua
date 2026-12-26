-- Checks that the lead the player aims at is steady and right (`PlayerAim:trackOf`), with a target that turns at a
-- steady rate while the frames take unevenly long:
-- - it moves smoothly from frame to frame, off the target;
-- - it lies where a shot would meet the target;
-- - flying straight, the target has no acceleration, whatever the frames do;
-- - another target starts a new track.
--
--   ./bin/ltr Tests/Player/AimLeadTest

local Application = require('States.Application')
local PlayerAim = require('Modules.Player.Managers.PlayerAim')
local WeaponTrackingSystem = require('Modules.Constructs.Systems.WeaponTrackingSystem')

---@class AimLeadTest: Application
local AimLeadTest = Subclass("AimLeadTest", Application)

local SPEED, TURN = 250, 0.35
local SHOT_SPEED, DISTANCE = 1500, 3000
local FRAMES, SETTLE = 600, 120

---A body that flies at SPEED and turns at `turn` radians a second, in the xz plane.
local function flier(turn)
    local body = { t = 0 }
    function body:velocity(t) return Vec3f(SPEED * math.cos(turn * t), 0, SPEED * math.sin(turn * t)) end
    function body:at(t)
        if turn == 0 then return Position(SPEED * t, 0, DISTANCE) end
        local r = SPEED / turn
        return Position(r * math.sin(turn * t), 0, DISTANCE + r * (1 - math.cos(turn * t)))
    end
    function body:getPos() return self:at(self.t) end
    function body:getVelocity() return self:velocity(self.t) end
    function body:getVelocityA() return Vec3f(0, 0, 0) end
    function body:getRot() return Quat.Identity() end
    return body
end

local function gap(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) end

function AimLeadTest:check(ok, what, ...)
    self[ok and "passed" or "failed"] = (self[ok and "passed" or "failed"] or 0) + 1
    if not ok then Log.Warn("AimLeadTest: FAILED: " .. what, ...) end
end

---Flies `body` through uneven frames: the lead's largest jump off the target between two frames, its largest miss
---(how far from the target the shot passes at the meeting time), and the track.
local function fly(id, body)
    local rng, moved, last, jump, miss, track = RNG.Create(7), 0, nil, 0, 0, nil
    for i = 1, FRAMES do
        track = PlayerAim:trackOf({ id = id }, body, moved)
        local lead = WeaponTrackingSystem:solveIntercept(Position(0, 0, 0), Vec3f(0, 0, 0), track, Vec3f(0, 0, 0), 1,
            SHOT_SPEED, track.config, 0, nil)
        local p = body:getPos()
        local off = Vec3f(lead.position.x - p.x, lead.position.y - p.y, lead.position.z - p.z)
        if i > SETTLE then
            jump = math.max(jump, gap(off, last))
            miss = math.max(miss, gap(lead.position, body:at(body.t + lead.time)))
        end
        last = off
        moved = (1 / 60) * rng:getUniformRange(0.75, 1.25)
        body.t = body.t + moved
    end
    return jump, miss, track
end

function AimLeadTest:onInit()
    PlayerAim:clear()
    local jump, miss = fly(1, flier(TURN))
    -- The lead turns with the target, about 3.5 a frame; more is a tremble.
    self:check(jump < 6, "the lead is steady: it jumps %.1f at most between two frames", jump)
    -- The acceleration is an average, a moment old: seconds later that is some tens of metres.
    self:check(miss < 60, "and right: a shot at it passes the turning target %.1f off at most", miss)
    local first = PlayerAim.track
    local straightJump, straightMiss, track = fly(2, flier(0))
    self:check(track ~= first, "another target has a track of its own")
    self:check(track.acceleration:length() < 1e-3, "flying straight it has no acceleration: %g",
        track.acceleration:length())
    self:check(straightJump < 1 and straightMiss < 1, "and the lead is still: %.2f, %.2f", straightJump, straightMiss)
    PlayerAim:clear()
    Log.Info("AimLeadTest: %d checks passed, %d failed (turning: %.2f a frame, %.1f off)", self.passed or 0,
        self.failed or 0, jump, miss)
    if self.failed then error("AimLeadTest failed") end
    self:quit()
end

return AimLeadTest
