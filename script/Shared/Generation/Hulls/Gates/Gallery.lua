-- Rings one behind another with spars along them: a barrel to fly down.
-- (A `GateBodies` family; settings: `Config/Gen/Rulesets/Gates/GateBodies`.)

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")
local BodyParts = require("Shared.Generation.Hulls.Bodies.BodyParts")

local pi, sin, cos, abs = math.pi, math.sin, math.cos, math.abs

---@param body GateBody
---@return number out How far out it reaches
---@return number back How far behind the mouth
---@return number top How far up the control tower stands on it
---@return number|nil topZ Where along the axis (0)
return function(body)
    local d, R = body.d, body.R
    local n = d.rings
    local long = (n - 1) * d.apart
    local z0 = -long * d.forward
    local function wide(z) return 1.05 + d.widen * abs(z) end
    for i = 0, n - 1 do
        local z = z0 + i * d.apart
        local r, t = wide(z), d.thick
        -- Many rings: larger plates on each.
        body.skin:larger(math.max(1, math.sqrt(n / 1.6)), function()
            GateParts.ring(body, n > 2 and 96 or 128, GateParts.section(body, R * r, R * (r + t), R * (z - d.deep / 2),
                R * (z + d.deep / 2)))
        end)
    end
    for i = 0, d.spars - 1 do
        local a = pi / 2 + (i + 0.5) / d.spars * 2 * pi
        if GateParts.stands(body, a) then
            local from, to = z0 - d.deep * 0.9, z0 + long + d.deep * 1.3
            GateParts.beam(body, function(t)
                local z = from + (to - from) * t
                return GateParts.at(a, R * (wide(z) + d.thick * 0.85), R * z)
            end, function() return { -sin(a), cos(a), 0 } end, function(t)
                return R * d.sparWide * (0.55 + 0.45 * BodyParts.smooth(5 * math.min(t, 1 - t)))
            end, function() return R * d.thick * 0.5 end, { k = 12 })
        end
    end
    -- On the ring nearest the mouth.
    local top = z0 + math.floor(long * d.forward / d.apart + 0.5) * d.apart
    return R * (1.05 + d.thick * 1.35), R * (z0 + long + d.deep / 2), R * (wide(top) + d.thick), R * top
end
