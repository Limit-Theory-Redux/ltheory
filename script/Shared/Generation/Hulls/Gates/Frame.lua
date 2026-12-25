-- A frame of straight beams round the mouth, a tower at each corner, buttresses behind.
-- (A `GateBodies` family; settings: `Config/Gen/Rulesets/Gates/GateBodies`.)

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")

local pi, sin, cos, max, min = math.pi, math.sin, math.cos, math.max, math.min

---@param body GateBody
---@return number out How far out it reaches
---@return number back How far behind the mouth
---@return number top How far up the control tower stands on it
---@return number|nil topZ Where along the axis (0)
return function(body)
    local d, R = body.d, body.R
    local n = d.sides
    local turn = pi / 2 + (d.turned and 0 or pi / n)
    -- The ring the frame holds, and the frame's sides, clear of it.
    GateParts.ring(body, 128, GateParts.section(body, R * 1.05, R * 1.12, -R * 0.06, R * 0.06))
    local half, z = R * d.thick / 2, R * d.deep / 2
    ---A frame whose sides lie `r` out, its middle at `zf`.
    local function frame(r, w, h, zf)
        for k = 0, n - 1 do
            local a0, a1 = turn + k * 2 * pi / n, turn + (k + 1) * 2 * pi / n
            local p, q = GateParts.at(a0, r / cos(pi / n), zf), GateParts.at(a1, r / cos(pi / n), zf)
            local m = (a0 + a1) / 2
            for _, s in ipairs(GateParts.spans(body, a0, a1)) do
                GateParts.beam(body, function(t) return HullSkin.lerp(p, q, t) end,
                    function() return { cos(m), sin(m), 0 } end, function() return w end, function() return h end,
                    { k = 4, t0 = max(0, (s[1] - a0) / (a1 - a0)), t1 = min(1, (s[2] - a0) / (a1 - a0)) })
            end
        end
    end
    local r = R * 1.14 + half
    frame(r, half, z, 0)
    local back, out = z, r + half
    if d.second > 0 then
        local w = half * 0.6
        back = z + R * d.second + w
        -- The one behind has larger plates: it is seen past the first.
        body.skin:larger(1.5, function() frame(r + half * 0.9 + R * d.second * 0.4, w, w, z + R * d.second) end)
        out = r + half * 0.9 + R * d.second * 0.4 + w
    end
    for k = 0, n - 1 do
        local a = turn + k * 2 * pi / n
        if GateParts.stands(body, a) then
            local c = r / cos(pi / n)
            local w = half * d.corner
            body.skin:larger(1.25, function()
                GateParts.clamp(body, a, c - w * 1.1, c + w * 1.1, -z - R * d.towers * 0.5, z + R * d.towers, w)
            end)
            if d.buttress then
                GateParts.beam(body, function(t)
                    return GateParts.at(a, c + w * 0.6 + R * 0.35 * t * t, z + R * (d.towers * 0.5 + 0.55 * t))
                end, function() return { -sin(a), cos(a), 0 } end, function(t) return w * 0.62 * (1 - 0.6 * t) end,
                    function(t) return w * 0.5 * (1 - 0.6 * t) end, { k = 8 })
            end
        end
        -- The ring hangs from the middle of each side.
        local m = a + pi / n
        for _, o in ipairs({ -0.12, 0.12 }) do
            if GateParts.stands(body, m + o) then
                body.skin:bar(GateParts.at(m + o, R * 1.1, 0), GateParts.at(m + o, R * 1.16, 0), R * 0.02, R * 0.03)
            end
        end
    end
    return out, back, d.turned and r / cos(pi / n) + half * d.corner * 0.95 or r + half
end
