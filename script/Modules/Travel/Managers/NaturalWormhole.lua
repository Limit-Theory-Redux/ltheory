-- Design: doc/script/travel-and-weather.md

-- Seconds an unstable one takes to open and to close, and what is left of its gas takes to go.
local OPEN_S, CLOSE_S, TRACE_S = 7, 5, 60
-- How long an unstable one lives.
local LIFE_S = 45 * 60
-- Its bending width and its throat's length (radii; "Visualizing Interstellar's Wormhole").
local WIDTH, LENGTH = 0.2, 0.1
-- How much trouble a new unstable one is in already.
local LEAST_TROUBLE = 0.12

---A wormhole nobody made. Nothing holds it, so nothing gives it an edge: it is a ball, and from every side one looks
---through its throat into the sky of the system it leads to.
---
---A stable one stays as it is for good. An unstable one opens out of a point the stars crowd round, and closes to one
---when its time is up. How long it still has shows: the less, the more its edge sways, waves run through the
---picture in it and its throat throws out gas, in ever stronger surges.
---
---This holds where it is, how large and how far on; `NaturalWormholeSystem` moves it on and draws it.
---@class NaturalWormhole
---@field id string
---@field mouth Position Its middle
---@field radius number (game units)
---@field axis Vec3f What its gas turns round
---@field across Vec3f
---@field isStable boolean
---@field left number The seconds an unstable one still stays open
---@field phase "opens"|"stands"|"closes"|"trace"|"over"
---@field at number Seconds in the phase
---@field time number Seconds since it was made
---@field seed number Which one it looks like
---@field kind number What its gas is made of (0..1, include/drive_gas)
---@field sky EmptyComponent The sky of the system it leads to (`Skybox.CreateDistant`)
---@field shape table|nil How it is drawn from where the eye is (`NaturalWormholeSystem`)
---@overload fun(self: NaturalWormhole, spec: NaturalWormholeSpec): NaturalWormhole class internal
---@overload fun(spec: NaturalWormholeSpec): NaturalWormhole class external
local NaturalWormhole = Class("NaturalWormhole", function(self, spec)
    self.id, self.mouth, self.radius, self.sky = spec.id, spec.mouth, spec.radius, spec.sky
    self.isStable, self.seed, self.kind = spec.isStable, spec.seed, spec.kind
    self.axis = spec.axis
    local side = math.abs(spec.axis.y) < 0.9 and Vec3f(0, 1, 0) or Vec3f(1, 0, 0)
    self.across = side:cross(spec.axis):normalize()
    self.left = spec.left or LIFE_S
    self.phase, self.at, self.time = spec.opens and "opens" or "stands", 0, 0
end)

---@class NaturalWormholeSpec
---@field id string
---@field mouth Position
---@field radius number
---@field axis Vec3f
---@field isStable boolean
---@field seed number
---@field kind number
---@field sky EmptyComponent
---@field left number|nil
---@field opens boolean|nil Whether it is still to open

NaturalWormhole.OPEN_S, NaturalWormhole.CLOSE_S, NaturalWormhole.TRACE_S = OPEN_S, CLOSE_S, TRACE_S

local function smooth(t) return Math.SmoothStep3(Math.Clamp01(t)) end

---@param phase "opens"|"stands"|"closes"|"trace"|"over"
function NaturalWormhole:go(phase) self.phase, self.at = phase, 0 end

---Moves it on by `dt` seconds.
---@param dt number
function NaturalWormhole:advance(dt)
    self.at, self.time = self.at + dt, self.time + dt
    if self.phase == "opens" and self.at >= OPEN_S then
        self:go("stands")
    elseif self.phase == "stands" and not self.isStable then
        self.left = self.left - dt
        if self.left <= 0 then self:go("closes") end
    elseif self.phase == "closes" and self.at >= CLOSE_S then
        self:go("trace")
    elseif self.phase == "trace" and self.at >= TRACE_S then
        self:go("over")
    end
end

---How much trouble it is in (0 none .. 1 about to close). It grows by the share of its time that is gone, not by
---the seconds: as much from ten minutes to three as from three to one.
---@return number
function NaturalWormhole:trouble()
    if self.isStable then return 0 end
    local gone = 1 - math.log(1 + math.max(self.left, 0) / 60) / math.log(1 + LIFE_S / 60)
    return LEAST_TROUBLE + (1 - LEAST_TROUBLE) * Math.Clamp01(gone)
end

---@class NaturalWormholeLook
---@field size number How large the ball is (its full radius)
---@field width number Its bending width (the ball's radii)
---@field length number Its throat's length (the ball's radii)
---@field trouble number 0..1
---@field gas number How much gas is round it
---@field wobble number How far its edge sways (the ball's radii)
---@field surge number The light of a surge (0..1)

---What it looks like now.
---@param look NaturalWormholeLook Filled
---@return NaturalWormholeLook
function NaturalWormhole:look(look)
    local t, at, trouble = self.time, self.at, self:trouble()
    look.length = LENGTH
    -- It breathes: a stable one hardly.
    local sway = 0.65 * math.sin(0.41 * t + self.seed) + 0.35 * math.sin(0.93 * t + 2.1 * self.seed)
    look.size = 1 + (0.004 + 0.07 * trouble) * sway
    look.width = WIDTH * (1 + 0.5 * trouble * math.sin(0.57 * t + 1.7 * self.seed))
    look.trouble, look.gas = trouble, 0.9 + 0.6 * trouble
    look.wobble = 0.17 * trouble
    -- Slow swells, seconds long and seconds apart: it never flickers.
    local swell = math.max(0, math.sin(0.70 * t + self.seed) * math.sin(0.23 * t + 2.3 * self.seed))
    look.surge = trouble * trouble * smooth(swell * 1.4)
    if self.phase == "opens" then
        local k = at / OPEN_S
        look.size = look.size * (0.03 + 0.97 * smooth((k - 0.25) / 0.75))
        look.width = look.width + 0.5 * (1 - smooth(k))
        look.trouble = math.max(trouble, 0.9 * (1 - smooth((k - 0.4) / 0.6)))
        look.wobble = 0.17 * look.trouble
        look.gas = look.gas * smooth(k * 1.6)
        look.surge = math.max(look.surge, smooth(k / 0.45) * (1 - smooth((k - 0.45) / 0.55)))
    elseif self.phase == "closes" then
        local k = at / CLOSE_S
        look.size = look.size * (1 - smooth(k))
        look.width = look.width + 0.5 * smooth(k)
        look.surge = math.max(look.surge, 0.9 * smooth((k - 0.55) / 0.35))
    elseif self.phase == "trace" then
        local k = at / TRACE_S
        look.size, look.wobble = 0, 0
        look.surge = 0.9 * (1 - smooth(at / 4))
        look.gas = look.gas * (1 - smooth(k))
    end
    return look
end

return NaturalWormhole
