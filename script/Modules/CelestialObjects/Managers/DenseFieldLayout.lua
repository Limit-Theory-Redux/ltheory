local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/dense-places.md

---Where the rocks of a dense field are: a flat cloud of them round its middle, a few big ones (its hills)
---among many small, some crowded into knots and some strung in veins from knot to knot, with the ways and
---places that must stay free left free. Data only, the same for the same spec.
---@class DenseFieldLayout
local DenseFieldLayout = {}

---A way swept free of rocks: from the middle out along (x, y, z), a unit vector.
---@class DenseFieldLane
---@field x number
---@field y number
---@field z number
---@field radiusM number

---Lengths in metres; places relative to the field's middle, in game units.
---@class DenseFieldSpec
---@field seed integer
---@field centre number[] { x, y, z } in the world, game units
---@field count integer Rocks, the hills among them; fewer when what must stay free leaves no room
---@field minM number
---@field maxM number
---@field power number How much oftener small rocks are than large ones (1: evenly)
---@field radiusM number How far it reaches from its middle
---@field thickM number How far it reaches up and down
---@field hills integer|nil
---@field hillM number[]|nil Their least and largest radius
---@field knots integer|nil
---@field knotM number|nil A knot's radius
---@field knotShare number|nil The share of its rocks that crowd in its knots
---@field veins integer|nil
---@field veinShare number|nil The share of its rocks strung along its veins
---@field clear number[][]|nil Spheres free of rocks: { x, y, z, radius } each
---@field lane DenseFieldLane|nil The way swept free, from its middle out
---@field driveOff boolean|nil Whether travel drives don't run in it
---@field trail { x: number, y: number, z: number, km: number }|nil The dust along its orbit: its direction and length
---@field name string|nil
---@field profile string|nil What its rocks look like (`Config.gen.asteroidProfiles`)
---@field reach number|nil How far off it is drawn, in game units

---@class DenseFieldKnot
---@field x number
---@field y number
---@field z number
---@field radius number
---@field seed integer

-- How often a rock that fell where none may be is placed again before it is left out.
local TRIES = 6
-- The least space between two rocks' surfaces, as a share of the smaller one's radius.
local GAP = 0.3
-- The grid rocks are checked against each other in: the largest rock that is not a hill spans less.
local CELL = ScaleConfig:toGameUnits(600, "starSystem")
-- What a knot keeps from the lane's edge and a clear sphere's, as a share of its radius: its rim is thin.
local KNOT_CLEAR = 0.55
-- How far a vein's rocks stray from its line, as a share of a knot's radius.
local VEIN_WIDTH = 0.22

---@param metres number
---@return number game units
local function gu(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---The squared distance from (x, y, z) to the lane's axis, or nil for a point behind the middle.
---@param lane table
local function offLaneSq(lane, x, y, z)
    local t = x * lane.x + y * lane.y + z * lane.z
    if t < 0 then return nil end
    return math.max(0, x * x + y * y + z * z - t * t)
end

---Whether a ball at (x, y, z) keeps out of the spec's clear spheres and its lane.
---@param spec DenseFieldSpec
---@param x number
---@param y number
---@param z number
---@param r number
---@return boolean
function DenseFieldLayout.isFree(spec, x, y, z, r)
    for _, c in ipairs(spec.clear or {}) do
        local dx, dy, dz = x - c[1], y - c[2], z - c[3]
        local reach = c[4] + r
        if dx * dx + dy * dy + dz * dz < reach * reach then return false end
    end
    local lane = spec.lane
    if lane then
        local off, reach = offLaneSq(lane, x, y, z), gu(lane.radiusM) + r
        if off and off < reach * reach then return false end
        if not off and x * x + y * y + z * z < reach * reach then return false end
    end
    return true
end

---A direction, evenly over the sphere.
local function direction(rng)
    local z, a = rng:getUniformRange(-1, 1), rng:getUniformRange(0, 2 * math.pi)
    local s = math.sqrt(math.max(0, 1 - z * z))
    return s * math.cos(a), z, s * math.sin(a)
end

---Its knots, clear of the lane, the free spheres and each other.
---@param rng RNG
---@param spec DenseFieldSpec
---@return DenseFieldKnot[]
local function knotsOf(rng, spec)
    local knots, r = {}, gu(spec.knotM or 0)
    local R, H = gu(spec.radiusM), gu(spec.thickM)
    for _ = 1, spec.knots or 0 do
        for _ = 1, 40 do
            local a, out = rng:getUniformRange(0, 2 * math.pi), rng:getUniformRange(0.25, 0.8) * R
            local x, y, z = math.cos(a) * out, rng:getUniformRange(-0.4, 0.4) * H, math.sin(a) * out
            local free = DenseFieldLayout.isFree(spec, x, y, z, r * KNOT_CLEAR)
            for _, k in ipairs(knots) do
                local dx, dy, dz = x - k.x, y - k.y, z - k.z
                if dx * dx + dy * dy + dz * dz < (1.6 * r) ^ 2 then free = false end
            end
            if free then
                knots[#knots + 1] = { x = x, y = y, z = z, radius = r, seed = rng:get31() }
                break
            end
        end
    end
    return knots
end

---Its rocks and knots.
---@param spec DenseFieldSpec
---@return table[] rocks { px, py, pz, rotSeed, scale } each, from the field's middle, the hills first
---@return DenseFieldKnot[] knots
function DenseFieldLayout.build(spec)
    local rng = RNG.Create(spec.seed)
    local R, H = gu(spec.radiusM), gu(spec.thickM)
    local rocks, big, cells = {}, {}, {}

    local function cellKey(i, j, k) return (i + 512) * 1048576 + (j + 512) * 1024 + k + 512 end
    ---Puts a rock at a place it has to itself; false where it hasn't.
    local function put(x, y, z, r, hill)
        if not DenseFieldLayout.isFree(spec, x, y, z, r) then return false end
        for _, q in ipairs(big) do
            local dx, dy, dz = x - q.px, y - q.py, z - q.pz
            local least = r + q.scale + GAP * r
            if dx * dx + dy * dy + dz * dz < least * least then return false end
        end
        local ci, cj, ck = math.floor(x / CELL), math.floor(y / CELL), math.floor(z / CELL)
        if not hill then
            for i = ci - 1, ci + 1 do
                for j = cj - 1, cj + 1 do
                    for k = ck - 1, ck + 1 do
                        for _, q in ipairs(cells[cellKey(i, j, k)] or {}) do
                            local dx, dy, dz = x - q.px, y - q.py, z - q.pz
                            local least = r + q.scale + GAP * math.min(r, q.scale)
                            if dx * dx + dy * dy + dz * dz < least * least then return false end
                        end
                    end
                end
            end
        end
        local rock = { px = x, py = y, pz = z, rotSeed = rng:get31(), scale = r }
        rocks[#rocks + 1] = rock
        if hill then
            big[#big + 1] = rock
        else
            local key = cellKey(ci, cj, ck)
            local list = cells[key]
            if not list then
                list = {}
                cells[key] = list
            end
            list[#list + 1] = rock
        end
        return true
    end

    local knots = knotsOf(rng, spec)
    local hillM = spec.hillM or { spec.maxM, spec.maxM }
    for _ = 1, spec.hills or 0 do
        for _ = 1, TRIES * 4 do
            local x, y, z = direction(rng)
            local out = rng:getUniform() ^ 0.45
            local r = gu(rng:getUniformRange(hillM[1], hillM[2]))
            if put(x * out * R, y * out * H, z * out * R, r, true) then break end
        end
    end

    -- The veins' lines: from a knot to the next one round, bowed.
    local veins = {}
    for i = 1, #knots > 1 and spec.veins or 0 do
        local a, b = knots[(i - 1) % #knots + 1], knots[(i + math.floor((i - 1) / #knots)) % #knots + 1]
        local x, y, z = direction(rng)
        local bow = rng:getUniformRange(0.1, 0.3) * R
        veins[i] = { a = a, b = b, x = (a.x + b.x) / 2 + x * bow, y = (a.y + b.y) / 2 + y * bow * H / R,
            z = (a.z + b.z) / 2 + z * bow }
    end

    local knotShare = #knots > 0 and spec.knotShare or 0
    local veinShare = #veins > 0 and spec.veinShare or 0
    local minR, span = gu(spec.minM), gu(spec.maxM) - gu(spec.minM)
    for n = #rocks + 1, spec.count do
        local kind = rng:getUniform()
        for _ = 1, TRIES do
            local r = minR + span * rng:getUniform() ^ spec.power
            local x, y, z
            if kind < knotShare then
                local knot = knots[n % #knots + 1]
                x, y, z = direction(rng)
                -- Thick in the middle, thin at the rim.
                local out = rng:getUniform() ^ 0.6 * knot.radius
                x, y, z = knot.x + x * out, knot.y + y * out, knot.z + z * out
            elseif kind < knotShare + veinShare then
                local vein, t = veins[n % #veins + 1], rng:getUniform()
                local a, m, b = (1 - t) * (1 - t), 2 * t * (1 - t), t * t
                local stray = VEIN_WIDTH * gu(spec.knotM)
                x = a * vein.a.x + m * vein.x + b * vein.b.x + rng:getGaussian() * stray
                y = a * vein.a.y + m * vein.y + b * vein.b.y + rng:getGaussian() * stray
                z = a * vein.a.z + m * vein.z + b * vein.b.z + rng:getGaussian() * stray
            else
                x, y, z = direction(rng)
                local out = rng:getUniform() ^ 0.5
                x, y, z = x * out * R, y * out * H, z * out * R
            end
            if put(x, y, z, r, false) then break end
        end
        if n % 256 == 0 then FrameScheduler:checkpoint() end
    end
    return rocks, knots
end

---The spheres in which travel drives don't run, for a field whose spec has them off: one round its middle
---and a ring of them, together about its flat shape, so that a ship above or below it is out of it sooner than
---one flying across. Nothing for a field with them on.
---@param spec DenseFieldSpec
---@return number[][] spheres { x, y, z, radius } each, relative to the field's middle
function DenseFieldLayout.driveOff(spec)
    if not spec.driveOff then return {} end
    local R, H = gu(spec.radiusM), gu(spec.thickM)
    -- A ring of spheres as thick as the field and half as much again, out to its edge.
    local r = 1.4 * H
    local out = math.max(0, R - r)
    local spheres = { { 0, 0, 0, r } }
    local n = math.max(3, math.ceil(2 * math.pi * out / (1.5 * r)))
    for i = 1, n do
        local a = i * 2 * math.pi / n
        spheres[#spheres + 1] = { math.cos(a) * out, 0, math.sin(a) * out, r }
    end
    return spheres
end

return DenseFieldLayout
