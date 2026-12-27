-- Checks which hits on a target show (`ImpactLightBudget`): three lights at most, each dimmer than the last; a hit no
-- heavier than those lit, or little heavier, shows none; a much heavier one puts out the lightest and never one as
-- heavy; and the same for what hits throw off, where the one that goes fades out from where it was. Logs each failed
-- check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Constructs/ImpactLightBudgetTest
local Application = require("States.Application")
local ImpactLightBudget = require("Shared.Helpers.ImpactLightBudget")
local LightEffectComponent = require("Modules.Rendering.Components.LightEffectComponent")

---@class ImpactLightBudgetTest: Application
local ImpactLightBudgetTest = Subclass("ImpactLightBudgetTest", Application)

local SHIP, OTHER = 1, 2
local LASER, CANNON, TORPEDO = 5, 40, 400

function ImpactLightBudgetTest:check(ok, message)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("ImpactLightBudgetTest: failed: %s", message)
    end
end

---A hit's light of `weight` on `target` at `now`, lasting a second.
local function light(target, weight, now)
    local share, place = ImpactLightBudget.claim(target, 1, now, weight)
    if not share then return nil end
    local effect = LightEffectComponent(1, 1)
    effect.lightS = 1
    if place then place.effect = effect end
    return effect, share
end

---What a hit of `weight` throws off, the same way, for four seconds, a second of them gone.
local function burst(target, weight, now)
    local flies, place = ImpactLightBudget.claimBurst(target, 4, now, weight)
    if not flies then return nil end
    local effect = LightEffectComponent(4, 1)
    effect.remaining = 3
    if place then place.effect = effect end
    return effect
end

function ImpactLightBudgetTest:lights()
    ImpactLightBudget.reset()
    local cannon, first = light(SHIP, CANNON, 0)
    local laser, second = light(SHIP, LASER, 0)
    local other, third = light(SHIP, LASER * 1.2, 0)
    self:check(first == 1 and second < first and third < second, "each light is dimmer than the last")
    self:check(not light(SHIP, LASER, 0), "a fourth as heavy as the lightest shows none")
    self:check(not light(SHIP, LASER * 1.3, 0), "nor one a little heavier")
    self:check(laser.lightS == 1 and other.lightS == 1, "and none goes out for it")
    self:check(light(OTHER, LASER, 0) ~= nil, "another ship has lights of its own")

    local torpedo, share = light(SHIP, TORPEDO, 0)
    self:check(torpedo and share == third, "a torpedo's shows, one of three")
    self:check(laser.lightS == 0, "in the place of the lightest")
    self:check(cannon.lightS == 1 and other.lightS == 1, "the heavier ones stay lit")
    local last = light(SHIP, TORPEDO, 0)
    self:check(last and other.lightS == 0, "a second torpedo takes the next lightest's")
    self:check(light(SHIP, TORPEDO, 0) and cannon.lightS == 0, "a third the cannon's")
    self:check(not light(SHIP, TORPEDO, 0) and torpedo.lightS == 1 and last.lightS == 1, "a fourth none of theirs")
    self:check(not light(SHIP, nil, 0), "a hit of no known damage is the lightest")
    self:check(light(SHIP, LASER, 1.5) ~= nil, "once they are out, a laser's shows again")
end

function ImpactLightBudgetTest:bursts()
    ImpactLightBudget.reset()
    local laser = burst(SHIP, LASER, 0)
    for _ = 1, 3 do burst(SHIP, CANNON, 0) end
    self:check(not burst(SHIP, LASER, 0) and laser.remaining == 3, "a fifth burst as light has no place")
    self:check(burst(SHIP, TORPEDO, 0) ~= nil, "a torpedo's has")
    self:check(laser.remaining > 0 and laser.remaining < 0.5, "the lightest is soon gone")
    self:check(math.abs(laser.duration - laser.remaining - 1) < 1e-6 and laser:getWholeDuration() == 4,
        "and goes on from where it was")
    local left = laser:getLeft()
    laser.remaining = laser.remaining * 0.5
    self:check(left == 1 and math.abs(laser:getLeft() - 0.5) < 1e-6, "fading out")
end

function ImpactLightBudgetTest:onInit()
    self.passed, self.failed = 0, 0
    self:lights()
    self:bursts()
    ImpactLightBudget.reset()
    Log.Info("ImpactLightBudgetTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ImpactLightBudgetTest
