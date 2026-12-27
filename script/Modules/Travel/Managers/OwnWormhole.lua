-- Design: doc/script/travel-and-weather.md

-- Seconds the gas gathers, the tear takes, the rim takes to fall shut, and its trace lasts.
local GATHER_S, TEAR_S, CLOSE_S, TRACE_S = 60, 3, 4, 150

---A wormhole a ship opens by itself, without a gate. It bends space ahead of its bow until that tears open, and
---holds the way open for others and at last for itself. Nothing but the ship holds it: it is rough at its rim, never
---quite still, and falls shut once it is let go of. What is left is a torn ring of gas that cools and drifts apart.
---
---  gather   gas streams off the hull to one place ahead of the bow, which goes where the ship points;
---  tear     the place stands still from here on and tears open;
---  open     ships go through (`GatePassageSystem`, which takes it as it takes a gate);
---  close    the rim draws in, with a last glow;
---  trace    what is left of it;
---  over     nothing.
---
---This holds where it is, how large and how far on; `OwnWormholeSystem` moves it on and draws it.
---@class OwnWormhole
---@field id string
---@field ship Entity|nil Who holds it
---@field frame GatePassageFrame Its middle, radius and axes: `f` out of it, the way ships come out
---@field phase "gather"|"tear"|"open"|"close"|"trace"|"over"
---@field at number Seconds in the phase
---@field gatherS number How long it gathers
---@field seed number Which one it looks like
---@field kind number What its gas is made of (0..1, include/drive_gas)
---@field bow number How far the bow of the ship that holds it is before it (its radii)
---@field hull number How far that ship's hull reaches to the side (its radii)
---@field half number|nil Half that ship's length, and
---@field side number|nil how far its hull reaches to the side (game units)
---@field to integer|nil The galaxy system it leads to; nil where ships only come out of it
---@field door Entity|nil The way of the live system it is the picture of, for one nobody made (`GateManager`)
---@field nature NaturalWormhole|nil What sets it apart when nobody made it
---@field isLeft boolean|nil Whether it is to fall shut once nobody is in it
---@field came integer How many ships have come out of it, besides the player's
---@field lingersS number How long it still stands open once it is let go of
---@field lane LaneScene|nil The tunnel that shows through it
---@field flownInto LaneScene|nil The same, once the player's ship flies on in it (`OwnWormholeSystem:handOver`)
---@field shape table|nil How it is drawn from where the eye is (`OwnWormholeSystem`)
---@overload fun(self: OwnWormhole, spec: OwnWormholeSpec): OwnWormhole class internal
---@overload fun(spec: OwnWormholeSpec): OwnWormhole class external
local OwnWormhole = Class("OwnWormhole", function(self, spec)
    self.id, self.ship, self.frame = spec.id, spec.ship, spec.frame
    self.gatherS, self.seed, self.kind = spec.gatherS or GATHER_S, spec.seed or 0, spec.kind or 0.3
    self.phase, self.at, self.bow, self.hull = "gather", 0, 0, 0
    -- How far on it was in each when it was let go of: from there it falls shut.
    self.gathered, self.torn = 0, 0
    self.time, self.lingersS, self.came = 0, 0, 0
    self.to, self.nature = spec.to, spec.nature
    if spec.isOpen then self.phase, self.gathered, self.torn = "open", 1, 1 end
end)

---@class OwnWormholeSpec
---@field id string
---@field ship Entity|nil
---@field frame GatePassageFrame
---@field gatherS number|nil
---@field seed number|nil
---@field kind number|nil
---@field to integer|nil
---@field nature NaturalWormhole|nil
---@field isOpen boolean|nil It stands open from the start

OwnWormhole.TRACE_S = TRACE_S
-- How much it breathes (the share of its radius).
local BREATH = 0.025

local function smooth(t) return Math.SmoothStep3(Math.Clamp01(t)) end

---@return boolean
function OwnWormhole:isOver() return self.phase == "over" end

---Whether ships can go through it.
---@return boolean
function OwnWormhole:standsOpen() return self.phase == "open" end

---@param phase "tear"|"open"|"close"|"trace"|"over"
function OwnWormhole:go(phase)
    self.phase, self.at = phase, 0
end

---Lets go of it: it falls shut, or its gas drifts apart where it had not opened yet.
function OwnWormhole:letGo()
    if self.phase == "gather" then return self:go("trace") end
    if self.phase ~= "tear" and self.phase ~= "open" then return end
    self:go("close")
end

---Its gas has gathered for `seconds`, whatever it was before: what gathers it lost some, or caught up.
---@param seconds number
function OwnWormhole:gatherTo(seconds)
    if self.phase == "gather" then self.at = math.max(0, seconds) end
end

---Moves it on by `dt` seconds.
---@param dt number
function OwnWormhole:advance(dt)
    local nature = self.nature
    self.at, self.time = self.at + dt, self.time + dt * (nature and nature:pace() or 1)
    if nature and self.phase == "open" and nature:spend(dt) then self.isLeft = true end
    if self.phase == "gather" then
        self.gathered = smooth(self.at / self.gatherS)
        if self.at >= self.gatherS then self:go("tear") end
    elseif self.phase == "tear" then
        self.torn = smooth(self.at / TEAR_S)
        if self.at >= TEAR_S then self:go("open") end
    elseif self.phase == "close" and self.at >= CLOSE_S then
        self:go("trace")
    elseif self.phase == "trace" and self.at >= TRACE_S then
        self:go("over")
    end
end

---How large it is now: it is never quite still.
---@return number
function OwnWormhole:radius()
    local t, breath = self.time, BREATH * (self.nature and self.nature:breath() or 1)
    return self.frame.radius * (1 + breath * self.torn * (0.65 * math.sin(0.83 * t + self.seed)
        + 0.35 * math.sin(1.97 * t + 2.1 * self.seed)))
end

---Its frame as it shows to someone at `p`. One nobody made has no back: it turns its front to everyone.
---@param p Position
---@return GatePassageFrame frame
---@return boolean isTurned
function OwnWormhole:frameFrom(p)
    local frame = self.frame
    if not self.nature then return frame, false end
    local m, f, r, u = frame.mouth, frame.f, frame.r, frame.u
    if (p.x - m.x) * f.x + (p.y - m.y) * f.y + (p.z - m.z) * f.z >= 0 then return frame, false end
    return { mouth = m, radius = frame.radius, f = Vec3f(-f.x, -f.y, -f.z), r = Vec3f(-r.x, -r.y, -r.z), u = u }, true
end

---@class OwnWormholeLook
---@field gather number How far the gas has gathered (0..1)
---@field open number How wide it stands open (0..1)
---@field loose number How far it is let go of (0..1)
---@field old number How old what is left of it is (0..1)
---@field glow number The light of its last glow (0..1)
---@field ring number How wide the ring that is left is (its radii)
---@field bend number How far round it space is bent (its radii)
---@field streams number How strong the streams to the ship are (0..1)
---@field light number How bright it is seen from far off (0..1)
---@field calm number How far its rim has come to rest (0..1)
---@field fray number How far its rim is coming apart (0..1)
---@field pale number How far its light is blue and white instead of blue, violet and rose (0..1)

---What it looks like now.
---@param look OwnWormholeLook Filled
---@return OwnWormholeLook
function OwnWormhole:look(look)
    local phase, at = self.phase, self.at
    look.gather, look.open, look.loose, look.old, look.glow, look.ring = self.gathered, self.torn, 0, 0, 0, 1
    if phase == "close" then
        local t = at / CLOSE_S
        look.open = self.torn * (1 - smooth(t))
        look.loose = smooth((t - 0.55) / 0.45)
    elseif phase == "trace" then
        look.open, look.old = 0, at / TRACE_S
        -- Gas that never opened drifts off its knot.
        look.loose = self.torn > 0 and 1 or smooth(at / 4)
    end
    if self.torn > 0 and (phase == "close" or phase == "trace") then
        -- One last glow as it falls shut, gone again within seconds.
        local s = phase == "close" and at - CLOSE_S or at
        look.glow = math.exp(-(s / (s < 0 and 0.7 or 1.6)) ^ 2)
    end
    look.ring = 0.45 + 0.95 * math.sqrt(look.old)
    look.bend = Math.Lerp(0.30 * look.gather, 1.06, look.open) * (1 - look.loose)
    local holds = 1 - smooth((phase == "close" and at or phase == "trace" and CLOSE_S or 0) / 1.2)
    look.streams = self.ship and smooth(self.gathered / 0.25) * Math.Lerp(1, 0.6, self.torn) * holds
        * smooth(self.bow / 0.8) or 0
    look.light = phase == "trace" and 0.35 * math.exp(-6 * look.old) + 0.65 * look.glow
        or math.max(0.30 * look.gather, look.open) + 0.5 * look.glow
    look.calm, look.fray, look.pale = 0, 0, 0
    if self.nature then self.nature:dress(look, self.time, self.seed, phase == "open" and at or 0) end
    return look
end

return OwnWormhole
