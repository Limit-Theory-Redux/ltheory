-- Blades out of a ring: they reach forward round the way in, and back behind the mouth.
-- (A `GateBodies` family; settings: `Config/Gen/Rulesets/Gates/GateBodies`.)

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local pi, sin, cos, smooth = math.pi, math.sin, math.cos, BodyParts.smooth

---@param body GateBody
---@return number out How far out it reaches
---@return number back How far behind the mouth
---@return number top How far up the control tower stands on it
---@return number|nil topZ Where along the axis (0)
return function(body)
    local d, R = body.d, body.R
    local r1, z = R * (1.05 + d.thick), R * d.deep / 2
    GateParts.ring(body, 128, GateParts.section(body, R * 1.05, r1, -z, z))
    for i = 0, d.blades - 1 do
        local a = pi / 2 + (i + 0.5) / d.blades * 2 * pi
        if GateParts.stands(body, a) then
            local reach = d.reach * (d.blades % 2 == 0 and i % 2 == 1 and d.other or 1)
            local whole = d.back + reach
            -- From behind the ring, over it and out ahead of it.
            local function path(t)
                local ahead = whole * t - d.back
                local q = ahead > 0 and ahead / reach or -ahead / d.back
                local r = 1.13 + d.thick * 0.6 + (ahead > 0 and d.flare * sin(q * pi * 0.62) or d.flare * 0.5 * q * q)
                return GateParts.at(a + d.twist * ahead * 0.5, R * r, -R * ahead)
            end
            local root = d.back / whole
            local function size(t)
                return t < root and 0.35 + 0.65 * smooth(t / root) or 1 - 0.88 * smooth((t - root) / (1 - root)) ^ 1.2
            end
            -- Many blades: larger plates on each.
            body.skin:larger(math.max(1, math.sqrt(d.blades / 3)), function() GateParts.beam(body, path, function(t)
                local b = a + d.twist * (whole * t - d.back) * 0.5
                return { -sin(b), cos(b), 0 }
            end, function(t) return R * d.wide * size(t) end, function(t) return R * d.wide * 0.55 * size(t) end,
                { k = 26, section = BodyParts.BLADE }) end)
        end
    end
    return r1 + R * d.wide * 0.6, R * d.back * 0.6, r1
end
