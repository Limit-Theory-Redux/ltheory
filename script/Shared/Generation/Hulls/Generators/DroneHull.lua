-- A drone: a small crewless craft with no cockpit. A compact faceted body lofted nose to tail (its
-- section a polygon of `sides`, a `bulge` swelling its middle), a pair of stub `fins` or blades at its
-- tail, one drive nozzle, and a pair of small gun sockets on its shoulders (`hardpoints`). A style shapes it by its params (`HullStyleDefs` kinds' `Drone`).
-- Design: doc/script/ship-generators.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullShapes = require("Shared.Generation.Hulls.HullShapes")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")

---@class DroneHull
---@overload fun(self: DroneHull): DroneHull class internal
---@overload fun(): DroneHull class external
local DroneHull = Class("DroneHull", function(self)
    self.id = "drone"
end)

---A value from a param: a number as it is, a {min, max} range rolled by `rng`, else `default`.
local function roll(rng, value, default)
    if type(value) == "table" then return value[1] + (value[2] - value[1]) * rng:getUniform() end
    return value or default
end

---@param seed integer
---@param params table {sides, length, radius, bulge, aspect, phase, fins {span, chord, sweep, thickness,
---       at, dihedral}, nozzle, hardpoints, smoothAngle, albedo}; a {min, max} range rolls per seed
---@return table {mesh, sockets, exhausts, generator}
function DroneHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local sides = params.sides or 6
    local length = roll(rng, params.length, 3)
    local radius = roll(rng, params.radius, 0.6)
    local bulge = roll(rng, params.bulge, 0.3)
    local aspect = params.aspect or 1
    -- Its section is mirrored left to right (its gun sockets come in mirrored pairs): an odd number
    -- of sides puts a corner on top.
    local phase = params.phase or (sides % 2 == 1 and math.pi / 2 or 0)
    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.mountForm

    -- The body: a blunt nose, a swollen middle and a tail drawn in round the nozzle.
    local rings = {}
    local count = 9
    for i = 0, count - 1 do
        local t = i / (count - 1)
        local nose = math.min(1, t * 3.5) ^ 0.55
        local tail = 1 - 0.45 * math.max(0, (t - 0.7) / 0.3)
        local swell = 1 + bulge * math.sin(math.pi * t)
        local r = math.max(0.05, radius * nose * tail * swell / (1 + bulge))
        rings[#rings + 1] = { z = t * length, points = HullShapes:circle(sides, r, aspect, phase) }
    end
    builder:tagged(builder.Tag.Body, function() builder:loft(rings) end)

    -- Fins (or blades): a mirrored pair out of the tail third.
    local fins = params.fins
    if fins then
        local span = roll(rng, fins.span, radius * 1.2)
        local chord = roll(rng, fins.chord, length * 0.25)
        local sweep = roll(rng, fins.sweep, chord * 0.6)
        local thickness = fins.thickness or radius * 0.08
        local z = length * (fins.at or 0.68)
        for _, sign in ipairs({ -1, 1 }) do
            builder:tagged(builder.Tag.Wing, function()
                builder:panel({ sign * radius * 0.6, 0, z, 0, thickness, chord / 2 },
                    { sign * (radius * 0.6 + span), (fins.dihedral or 0) * span, z + sweep, 0, thickness * 0.5, chord / 5 })
            end)
        end
    end

    -- Its drive: one nozzle at the tail, the flame going +z.
    builder:exhaust(0, 0, length + radius * 0.05, radius * (params.nozzle or 0.42))

    -- Its guns: a pair of sockets on its shoulders, a little fore of the middle.
    local shoulder = rings[math.max(2, math.floor(count * 0.45))]
    for _, descriptor in ipairs(params.hardpoints or {}) do
        local x, y = HullCommon:deckPoint(shoulder.points, radius * (descriptor.xFactor or 0.45))
        HullCommon:socketPair(builder, descriptor, x, y, shoulder.z, nil, radius * 0.18, builder.Tag.Body)
    end

    local mesh, sockets = builder:finish(nil, true, params.smoothAngle)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(),
        generator = HullCommon:record(self.id, seed, { albedo = params.albedo }, sockets) }
end

return DroneHull()
