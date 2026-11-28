-- An industrial fighter (the crystalline-fighter prototype, its maths and defaults): every flame
-- point a ring of its own (`FlameProfile:stations`, length 20, radius u * 8), revolved as a prism
-- (`prismSides` 3, 4, 6, 8; 0 for 16 sides), the radius in chamfer steps, the mid-body clamped to a
-- cylinder, the cross-section leaning by the cut angle; then the mid-body is pushed out into wings (a
-- sine across the middle third, `wingSpan`, swept back by `wingSweepDeg`) and flattened near the tips,
-- where its hardpoints are (the guns' sockets).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local FlameProfile = require("Shared.Generation.Hulls.FlameProfile")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class IndustrialHull
---@overload fun(self: IndustrialHull): IndustrialHull class internal
---@overload fun(): IndustrialHull class external
local IndustrialHull = Class("IndustrialHull", function(self)
    self.id = "industrial"
end)

---@param seed integer
---@param params table {preset, noise, pinch, count, length, prismSides, chamferSteps, cylinder,
---cylinderRadius, cutDeg, wingSpan, wingSweepDeg, hardpoints, flat}
---@return table {mesh, sockets, generator}
function IndustrialHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local preset = HullCommon:preset(rng, params)
    local length = params.length or 40
    local stations = FlameProfile:stations(FlameProfile:sample(rng, {
        preset = preset, noise = params.noise, pinch = params.pinch, count = params.count or 150,
    }), length)
    local sides = (params.prismSides and params.prismSides > 0) and params.prismSides or 16
    local cut = math.rad(params.cutDeg or 0)
    local span = params.wingSpan == nil and 2.5 or params.wingSpan
    local sweep = math.rad(params.wingSweepDeg or 0)
    local cosS, sinS = math.cos(sweep), math.sin(sweep)

    local builder = HullBuilder()
    local rings = {}
    local tips = {} -- the flattened wing-tip points, for the hardpoints
    for _, st in ipairs(stations) do
        local radius = st.r
        if params.cylinder and st.v > 0.3 and st.v < 0.65 then radius = params.cylinderRadius or 2.2 end
        radius = math.max(HullShapes:chamfer(radius, params.chamferSteps), 0.05)
        local points = {}
        for s = 0, sides - 1 do
            -- From straight up, so the prism is mirrored left to right whatever its sides.
            local a = math.pi / 2 + s / sides * math.pi * 2
            local x, y, z = math.cos(a) * radius, math.sin(a) * radius, st.z
            if cut ~= 0 then y = y * math.cos(cut) - z * math.sin(cut) end
            -- The wings: the middle third pushed out sideways, swept, flattened at the tips.
            local normZ = z / length + 0.5
            if span > 0 and normZ > 0.35 and normZ < 0.7 then
                local wing = math.sin((normZ - 0.35) / 0.35 * math.pi)
                local out = wing * span * 3
                -- A point on the centre line stays: pushing it to one side would unmirror the hull.
                if out > 0.01 and math.abs(x) > 1e-6 then
                    local side = x >= 0 and 1 or -1
                    x, z = x + out * cosS * side, z - out * sinS
                    -- Flattened toward the tip, but with a wing's thickness left (the prototype's 0.15
                    -- left paper-thin sheets).
                    if wing > 0.85 and math.abs(x) > span * 0.75 then y = y * 0.4 end
                    if x > 0 and y >= 0 then tips[#tips + 1] = { x, y, z } end
                end
            end
            points[#points + 1] = { x, y, z }
        end
        rings[#rings + 1] = { z = st.z, points = points }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)

    -- Hardpoints: on the top of the wings near their tips (the outermost upper wing point), else on
    -- the fore hull.
    local descriptors = params.hardpoints or {}
    if #descriptors > 0 then
        local tip = nil
        for _, p in ipairs(tips) do if not tip or p[1] > tip[1] then tip = p end end
        if not tip then
            local fore = stations[math.max(1, math.floor(#stations * 0.3))]
            tip = { fore.r * 0.5, fore.r * 0.9, fore.z }
        end
        for i, descriptor in ipairs(descriptors) do
            local inset = 0.85 - 0.15 * (i - 1)
            HullCommon:socketPair(builder, descriptor, tip[1] * inset, tip[2] + 0.05, tip[3], nil, 0.4)
        end
    end
    -- Parts last: they keep clear of the mounts' sockets.
    HullParts:add(builder, rings, seed, params.parts)
    local mesh, sockets = builder:finish(params.radius, params.flat)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), generator = HullCommon:record(self.id, seed, { preset = preset }, sockets) }
end

return IndustrialHull()
