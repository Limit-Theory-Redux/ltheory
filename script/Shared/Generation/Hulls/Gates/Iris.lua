-- Crescents sweeping round the mouth, each closing in on the next, held by a thin ring.
-- (A `GateBodies` family; settings: `Config/Gen/Rulesets/Gates/GateBodies`.)

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local pi, sin, cos, max, min = math.pi, math.sin, math.cos, math.max, math.min

---@param body GateBody
---@return number out How far out it reaches
---@return number back How far behind the mouth
---@return number top How far up the control tower stands on it
---@return number|nil topZ Where along the axis (0)
return function(body)
    local d, R = body.d, body.R
    local r1, z = R * (1.05 + d.thick), R * d.deep / 2
    GateParts.ring(body, 128, GateParts.section(body, R * 1.05, r1, -z, z))
    local step = 2 * pi / d.arcs
    local span = step * d.span
    -- Thickest a third of the way along, drawn to a point at both ends; its tail lies in against the ring.
    local function size(t) return max(0.06, sin(pi * max(0, min(1, t)) ^ 0.7)) ^ 0.8 end
    ---How far out its middle runs.
    local function away(t) return 1.05 + d.thick * 0.7 + d.wide * size(t) * 0.75 + d.open * max(0, 1 - t) ^ 1.6 end
    for i = 0, d.arcs - 1 do
        local a0 = pi / 2 + i * step + 0.2
        local function path(t)
            return GateParts.at(a0 + span * t, R * away(t), R * d.lean * (0.5 - t))
        end
        for _, s in ipairs(GateParts.spans(body, a0, a0 + span)) do
            GateParts.beam(body, path, function(t)
                local a = a0 + span * t
                return { cos(a), sin(a), 0 }
            end, function(t) return R * d.wide * size(t) end, function(t) return R * d.high * size(t) end,
                { k = 40, section = BodyParts.BLADE, t0 = max((s[1] - a0) / span, 0.004), t1 = (s[2] - a0) / span })
        end
        for j = 1, 5 do
            local t = j / 6
            local a = a0 + span * t
            if GateParts.stands(body, a) then
                body.skin:bar(GateParts.at(a, r1 - R * 0.03, 0), path(t), R * 0.012)
            end
        end
    end
    -- The tower stands on the crescent that passes the top.
    local t = (step - 0.2) / span
    return R * (1.12 + d.wide), z, R * (away(t) + d.wide * size(t) * 0.8), R * d.lean * (0.5 - t)
end
