---The channel of a discharge as a mesh of ribbons (vertex/storm_bolt), grown from a seed the way sparks
---in thin gas are seen to grow: it wanders toward where it goes, branches off at 43 +- 12 degrees every
---few steps, each branch thinner, shorter and dimmer than what it left, and is jagged at every size, each
---stretch between two points broken again at its middle (four times over).
---
---A corner's position is its channel's middle, its normal the way the channel runs there, as long as the
---channel is wide; its uv.x the side (-1 or 1) times 1 + how far from the root it lies (0..1: the channel
---grows outward), uv.y how bright it is there.
---@class BoltShape
local BoltShape = {}
BoltShape.__index = BoltShape

local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- How far a stretch's middle is thrown aside, as a share of its length, and how often it is broken.
local THROW, BREAKS = 0.42, 4
local BRANCH_CHANCE = 0.55
-- The share of the way left that a channel going to a point takes in one step.
local REACH_SHARE = 0.42
-- The angle a branch leaves at, and how much that varies (radians).
local BRANCH_ANGLE, BRANCH_SPREAD = math.rad(43), math.rad(12)

---@param seed integer
---@return BoltShape
function BoltShape.new(seed)
    -- A branch: its points (x, y, z, x, y, z ...), and at each its width, light and way from the root
    return setmetatable({ rng = RNG.Create(seed), branches = {}, far = 0 }, BoltShape)
end

---@return number -0.5..0.5
function BoltShape:_off() return self.rng:getUniform() - 0.5 end

---A unit vector across (dx, dy, dz), any way round it.
function BoltShape:_across(dx, dy, dz)
    local ax, ay, az = self:_off(), self:_off(), self:_off()
    local x, y, z = dy * az - dz * ay, dz * ax - dx * az, dx * ay - dy * ax
    local l = math.sqrt(x * x + y * y + z * z) + 1e-9
    return x / l, y / l, z / l
end

---Starts a branch at a point.
---@return table branch
function BoltShape:_begin(x, y, z, width, light, way)
    local b = { points = { x, y, z }, width = { width }, light = { light }, way = { way } }
    self.branches[#self.branches + 1] = b
    return b
end

---Takes a branch on to a point, broken up on the way there (`breaks` times over, BREAKS by default).
function BoltShape:_to(b, x, y, z, width, light, breaks)
    local n = #b.width
    local p = b.points
    local x0, y0, z0 = p[n * 3 - 2], p[n * 3 - 1], p[n * 3]
    local w0, l0, way0 = b.width[n], b.light[n], b.way[n]
    local length = math.sqrt((x - x0) ^ 2 + (y - y0) ^ 2 + (z - z0) ^ 2)
    local way = way0 + length
    self.far = math.max(self.far, way)
    local count = 2 ^ (breaks or BREAKS)
    local px, py, pz = { [0] = x0, [count] = x }, { [0] = y0, [count] = y }, { [0] = z0, [count] = z }
    local step = count
    while step > 1 do
        local half = step / 2
        for i = 0, count - 1, step do
            local dx, dy, dz = px[i + step] - px[i], py[i + step] - py[i], pz[i + step] - pz[i]
            local l = math.sqrt(dx * dx + dy * dy + dz * dz)
            local ox, oy, oz = self:_off(), self:_off(), self:_off()
            local along = (ox * dx + oy * dy + oz * dz) / math.max(l * l, 1e-18)
            local at = 0.5 + 0.2 * self:_off()
            px[i + half] = px[i] + dx * at + (ox - dx * along) * l * THROW
            py[i + half] = py[i] + dy * at + (oy - dy * along) * l * THROW
            pz[i + half] = pz[i] + dz * at + (oz - dz * along) * l * THROW
        end
        step = half
    end
    for i = 1, count do
        local t, k = i / count, n + i
        p[k * 3 - 2], p[k * 3 - 1], p[k * 3] = px[i], py[i], pz[i]
        b.width[k], b.light[k], b.way[k] = w0 + (width - w0) * t, l0 + (light - l0) * t, way0 + length * t
    end
    FrameScheduler:checkpoint()
end

---Grows a channel from a point, with its branches.
---@param x number where from
---@param y number
---@param z number
---@param dx number which way it sets out (unit length)
---@param dy number
---@param dz number
---@param spec { width: number, step: number, steps: integer, light: number, follow: number, way: number|nil }
---`follow`: how strongly it keeps to `along`; `way`: how far from the root it starts
---@param along (fun(x: number, y: number, z: number): number, number, number)|nil the way the gas is drawn
---out at a point, either way round
---@return number[] nodes the points it went through, x y z after each other
function BoltShape:grow(x, y, z, dx, dy, dz, spec, along)
    local rng = self.rng
    local b = self:_begin(x, y, z, spec.width, spec.light, spec.way or 0)
    local nodes, steps = { x, y, z }, spec.steps
    for k = 1, steps do
        local tx, ty, tz = 0, 0, 0
        if along then
            tx, ty, tz = along(x, y, z)
            local same = tx * dx + ty * dy + tz * dz < 0 and -spec.follow or spec.follow
            tx, ty, tz = tx * same, ty * same, tz * same
        end
        dx, dy, dz = dx + tx + 0.75 * self:_off(), dy + ty + 0.75 * self:_off(), dz + tz + 0.75 * self:_off()
        local l = math.sqrt(dx * dx + dy * dy + dz * dz)
        dx, dy, dz = dx / l, dy / l, dz / l
        local go = spec.step * (0.6 + 0.8 * rng:getUniform())
        x, y, z = x + dx * go, y + dy * go, z + dz * go
        local width, light = spec.width * (1 - 0.8 * k / steps), spec.light * (1 - 0.6 * (k - 1) / steps)
        self:_to(b, x, y, z, width, light)
        nodes[#nodes + 1], nodes[#nodes + 2], nodes[#nodes + 3] = x, y, z
        if steps - k >= 1 and rng:getUniform() < BRANCH_CHANCE then
            self:branch(x, y, z, dx, dy, dz, { width = width * 0.62, step = spec.step * 0.72,
                steps = math.max(2, math.floor((steps - k + 1) * 2 / 3)), light = light * 0.6,
                follow = spec.follow * 0.4, way = b.way[#b.way] }, along)
        end
    end
    return nodes
end

---Grows a branch off a channel that runs along (dx, dy, dz) at a point (`grow`'s arguments).
function BoltShape:branch(x, y, z, dx, dy, dz, spec, along)
    local a = BRANCH_ANGLE + 2 * BRANCH_SPREAD * self:_off()
    local sx, sy, sz = self:_across(dx, dy, dz)
    local c, s = math.cos(a), math.sin(a)
    self:grow(x, y, z, dx * c + sx * s, dy * c + sy * s, dz * c + sz * s, spec, along)
end

---How often a stretch of `length` is broken so its pieces are a few times as long as the channel is
---wide: shorter ones would fold its ribbon over itself.
local function breaksOf(length, width)
    return Math.Clamp(math.floor(math.log(length / (3 * width)) / math.log(2)), 1, 6)
end

---A channel that finds its way from one point to another, with short branches off it. Every step takes it
---the same share of what is left of the way: it is as jagged seen from beside its end as from far off.
---@param x number from
---@param y number
---@param z number
---@param tx number to
---@param ty number
---@param tz number
---@param width number
---@param steps integer
function BoltShape:reach(x, y, z, tx, ty, tz, width, steps)
    local b = self:_begin(x, y, z, width, 1, 0)
    for k = 1, steps do
        local dx, dy, dz = tx - x, ty - y, tz - z
        local left = math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-9
        if k == steps then
            x, y, z = tx, ty, tz
        else
            dx, dy, dz = dx / left + 0.9 * self:_off(), dy / left + 0.9 * self:_off(), dz / left + 0.9 * self:_off()
            local l = math.sqrt(dx * dx + dy * dy + dz * dz)
            dx, dy, dz = dx / l, dy / l, dz / l
            left = left * REACH_SHARE
            x, y, z = x + dx * left, y + dy * left, z + dz * left
        end
        self:_to(b, x, y, z, width, 1, breaksOf(left, width))
        if k < steps - 1 and self.rng:getUniform() < 0.75 then
            self:branch(x, y, z, dx, dy, dz, { width = width * 0.5, step = left * 0.35, steps = 4, light = 0.45,
                follow = 0, way = b.way[#b.way] })
        end
    end
end

---A channel through given points, dimming to its end: one that creeps over a surface.
---@param points number[] x y z after each other
---@param width number
---@param light number
function BoltShape:creep(points, width, light)
    local n = #points / 3
    local b = self:_begin(points[1], points[2], points[3], width, light, self.far)
    local far = self.far
    for k = 2, n do
        local left = 1 - (k - 1) / n
        self:_to(b, points[k * 3 - 2], points[k * 3 - 1], points[k * 3], width * left, light * (0.2 + 0.8 * left))
    end
    -- It starts as the channel arrives: how far it creeps doesn't delay the rest
    self.far = far
end

---The channels as a mesh.
---@return Mesh
function BoltShape:mesh()
    local mesh = Mesh.Create()
    local base, far = 0, math.max(self.far, 1e-9)
    for _, b in ipairs(self.branches) do
        local p, n = b.points, #b.width
        for i = 1, n do
            local h, t = math.max(i - 1, 1), math.min(i + 1, n)
            local dx, dy, dz = p[t * 3 - 2] - p[h * 3 - 2], p[t * 3 - 1] - p[h * 3 - 1], p[t * 3] - p[h * 3]
            local k = b.width[i] / (math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-12)
            local way = 1 + math.min(b.way[i] / far, 1)
            local x, y, z = p[i * 3 - 2], p[i * 3 - 1], p[i * 3]
            mesh:addVertex(x, y, z, dx * k, dy * k, dz * k, -way, b.light[i])
            mesh:addVertex(x, y, z, dx * k, dy * k, dz * k, way, b.light[i])
            if i > 1 then
                local c = base + (i - 2) * 2
                mesh:addQuad(c, c + 2, c + 3, c + 1)
            end
        end
        base = base + 2 * n
        FrameScheduler:checkpoint()
    end
    return mesh
end

return BoltShape
