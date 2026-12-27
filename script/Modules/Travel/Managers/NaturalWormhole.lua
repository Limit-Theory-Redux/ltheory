-- Design: doc/script/travel-and-weather.md

-- How long an unstable one lives (seconds), and the seconds its gas gathers before it tears open.
local LIFE_S, GATHER_S = 45 * 60, 8
-- How much trouble a new unstable one is in already.
local LEAST_TROUBLE = 0.15
-- The seconds its rim takes to settle once it is open.
local SETTLE_S = 60
-- How fast the gas of a stable one churns, and how much faster than a ship's that of one about to close does.
local CALM_PACE, HASTE = 0.4, 0.7

---What sets a wormhole nobody made apart from one a ship opens (`OwnWormhole.nature`). It is the same opening, with
---the same gas and the same tunnel, and no ship ties its gas to a hull. Nothing pushes it open from one side, so it
---has no back: the way in shows from both. Its light is blue and white.
---
---A stable one has come to rest: it hardly breathes, and its rim is narrower, softer and more even. It stays for good.
---An unstable one tears open out of nothing, settles, and falls shut when its time is up. How long it still has shows:
---the less, the more its rim comes apart, the further its gas breaks out, in ever stronger surges, and the more it
---breathes.
---@class NaturalWormhole
---@field isStable boolean
---@field left number The seconds an unstable one still stays open
---@overload fun(self: NaturalWormhole, isStable: boolean, left: number|nil): NaturalWormhole class internal
---@overload fun(isStable: boolean, left: number|nil): NaturalWormhole class external
local NaturalWormhole = Class("NaturalWormhole", function(self, isStable, left)
    self.isStable, self.left = isStable, left or LIFE_S
end)

NaturalWormhole.LIFE_S, NaturalWormhole.GATHER_S = LIFE_S, GATHER_S

---How much trouble it is in (0 none .. 1 about to close). It grows by the share of its time that is gone, not by
---the seconds: about as much from ten minutes to three as from three to one.
---@return number
function NaturalWormhole:trouble()
    if self.isStable then return 0 end
    local gone = 1 - math.log(1 + math.max(self.left, 0) / 60) / math.log(1 + LIFE_S / 60)
    return LEAST_TROUBLE + (1 - LEAST_TROUBLE) * Math.Clamp01(gone)
end

---How fast its gas churns, a ship's 1.
---@return number
function NaturalWormhole:pace()
    return self.isStable and CALM_PACE or 1 + HASTE * self:trouble()
end

---How much it breathes, a ship's 1.
---@return number
function NaturalWormhole:breath()
    return self.isStable and 0.3 or 1 + 2 * self:trouble()
end

---Counts an open one's time down.
---@param dt number
---@return boolean isUp Whether it is over
function NaturalWormhole:spend(dt)
    if self.isStable then return false end
    self.left = math.max(0, self.left - dt)
    return self.left <= 0
end

---What it changes in how its wormhole looks.
---@param look OwnWormholeLook
---@param time number The seconds its gas has churned
---@param seed number
---@param openS number How long it has been open (seconds)
function NaturalWormhole:dress(look, time, seed, openS)
    local trouble = self:trouble()
    -- An unstable one's rim is torn as it opens, settles within a minute, and tears again.
    local settled = math.min(1, openS / SETTLE_S)
    look.calm, look.fray = self.isStable and 1 or 0.75 * (1 - trouble) * settled,
        math.min(1, 1.15 * trouble ^ 1.5)
    look.pale = 1
    -- Slow swells, seconds long and seconds apart: it never flickers.
    local swell = math.max(0, math.sin(0.70 * time + seed) * math.sin(0.23 * time + 2.3 * seed))
    look.glow = math.max(look.glow, 0.5 * trouble * trouble * look.open * Math.SmoothStep3(Math.Clamp01(1.4 * swell)))
end

return NaturalWormhole
