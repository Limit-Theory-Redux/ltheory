-- One heavy ring round the mouth, housings clamped over it.
-- (A `GateBodies` family; settings: `Config/Gen/Rulesets/Gates/GateBodies`.)

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")

local pi = math.pi

---@param body GateBody
---@return number out How far out it reaches
---@return number back How far behind the mouth
---@return number top How far up the control tower stands on it
---@return number|nil topZ Where along the axis (0)
return function(body)
    local d, R = body.d, body.R
    local r0, r1, z = R * 1.05, R * (1.05 + d.thick), R * d.deep / 2
    GateParts.ring(body, 128, GateParts.section(body, r0, r1, -z, z))
    local out, back = r1, z
    if d.outer > 0 then
        -- The second ring, thinner, stood off behind the first.
        local o0 = r1 + R * d.outer * 0.35
        local zo = z + R * d.outer * 0.7
        out, back = o0 + R * 0.075, zo + R * 0.05
        GateParts.ring(body, 128, GateParts.section(body, o0, out, zo - R * 0.05, back))
        for i = 0, 2 * d.clamps - 1 do
            local a = (i + 0.5) / d.clamps * pi
            if GateParts.stands(body, a) then
                body.skin:bar(GateParts.at(a, r1 - R * 0.03, z * 0.6), GateParts.at(a, o0 + R * 0.03, zo), R * 0.012)
            end
        end
    end
    for i = 0, d.clamps - 1 do
        local a = pi / 2 + (i + 0.5) / d.clamps * 2 * pi
        GateParts.clamp(body, a, R * 1.035, r1 + R * d.thick * 0.35, -z * d.clampDeep, z * d.clampDeep,
            R * d.clampWide)
        if d.fins then GateParts.vanes(body, a, r1 + R * d.thick * 0.3, R * 0.34, -z * 0.4, 2) end
    end
    return out, back, r1
end
