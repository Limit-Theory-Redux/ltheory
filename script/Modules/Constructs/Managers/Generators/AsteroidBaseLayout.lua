-- Where everything of an asteroid base goes in the cut dug for it (`AsteroidCuts`): the frame its works are built in,
-- its plan (`CutPlan`), how far the rock behind its walls lies, and the pads its large ships lie over. Rays against
-- the rock tell how high the ground stands round the cut, so what the works back on is known, and none stands high
-- over a rim that falls away.
-- Design: doc/script/asteroid-bases.md

local Geometry = require("Modules.Constructs.Managers.Generators.AsteroidBaseGeometry")
local CutPlan = require("Shared.Generation.Hulls.Bases.CutPlan")
local CutWorks = require("Shared.Generation.Hulls.Bases.CutWorks")

local frameOf, cast, mul = Geometry.frameOf, Geometry.cast, Geometry.mul
local max, min, floor = math.max, math.min, math.floor

-- The way in, in the tunnel's radius: its collar stands clear of the tunnel's broken edge. How far the apron round it
-- reaches, past its collar.
local WAY, COLLAR, APRON = 1.22, 1.3, 0.6
-- How many places round the cut the ground is measured at, how far out from its wall's foot, and from how high.
local ROUND, OUT, OVER = 48, 1.2, 12
-- What a pad keeps clear round its ship (a share of its radius) and from the walls, and how broad it is.
local ROOM, OFF, PAD = 1.12, 1.35, 0.6
-- How far over its pad, or over the floor, a ship lies: its radius with a margin, and a little more.
local HOVER, LIFT = 1.1, 0.5
-- How far a works may stand over the rim behind it (a share of the cut's depth), and the least it stands.
local PROUD, LEAST = 0.25, 1.2

---@class AsteroidBaseLayout
---@field frame table The works' frame (`AsteroidBaseGeometry.frameOf`): kit units about the cut's floor
---@field plan CutPlan
---@field spec CutSpec
---@field gate table {x, r, z}: the way in's middle along the cut, its radius and its height
---@field berths table[] {at, pad}: where a large ship lies and what is under it, in the rock's units
---@overload fun(cut, radius, rays, s, rng, rules, ships, draw): AsteroidBaseLayout

---Lays out a base in its cave's `cut` (`AsteroidProcMesh.caveFrame`), its tunnel `radius` broad. `rays` is the rock's
---trimesh, `s` a kit unit in the rock's; `rules` its type's `works`, `ships` {bays (how many large ones), ship (the
---radius of one, rock units)}, `draw(rng, rule, label)` reads a rule.
local AsteroidBaseLayout = Class("AsteroidBaseLayout", function(self, cut, radius, rays, s, rng, rules, ships, draw)
    local f = frameOf(cut.floor, cut.e1, cut.e2, cut.axis, s)
    self.frame, self.s, self.cut = f, s, cut
    local way = radius * WAY / s
    local size = { long = cut.long / s, wide = cut.wide / s, round = cut.round / s, deep = cut.down / s }
    self.gate = { x = cut.gate / s, r = way, z = CutWorks.PAVING }
    local taken = { x = self.gate.x, r = way * COLLAR + APRON }

    -- The pads: at the cut's far end from the way in, at its near one, and beside the first.
    local bays, ship = {}, ships.ship / s
    local room = ship * ROOM
    local far = taken.x < 0 and 1 or -1
    local edge = size.long - room - OFF
    for _, x in ipairs({ far * edge, -far * edge, far * (edge - room * 2.1) }) do
        local fits = #bays < ships.bays and room + OFF < size.wide
            and math.abs(x - taken.x) > taken.r * 0.75 + room and (x - taken.x) * x > 0
        for _, bay in ipairs(bays) do fits = fits and math.abs(x - bay.x) > room * 2 end
        if fits then bays[#bays + 1] = { x = x, y = 0, r = room, pad = ship * PAD } end
    end
    local plan = CutPlan(rng, setmetatable({ evaluate = draw }, { __index = rules }), size, taken, bays)
    self.plan = plan
    plan:settle(function(lot)
        -- The floor is under its middle, seen from a unit up, and the wall behind its back.
        local mid = (lot.s0 + lot.s1) / 2
        local _, _, nx, ny = plan:at(mid)
        local half = lot.deep / 2
        return cast(rays, f.point(plan:point(mid, half, 1)), mul(cut.axis, -1), 3 * s) ~= nil
            and cast(rays, f.point(plan:point(mid, half, 0.6)), f.dir({ -nx, -ny, 0 }), (half + 3) * s) ~= nil
    end)
    self:survey(cut, rays)
    for _, lot in ipairs(plan.lots) do
        local low = min(self:groundAt(lot.s0), self:groundAt((lot.s0 + lot.s1) / 2), self:groundAt(lot.s1))
        lot.high = max(LEAST, min(lot.high, low + PROUD * size.deep))
    end

    self.spec = {
        plan = plan, hole = way * COLLAR + 0.35,
        backs = function(z, at) return self:backs(z, at) end,
        ground = function(at) return self:groundAt(at) end,
        lining = min(size.deep, cut.benchHigh / s) * draw(rng, rules.lining, "lining"),
        bare = draw(rng, rules.bare, "bare"), crossings = draw(rng, rules.crossings, "crossings"),
    }
    self.berths = {}
    for i, bay in ipairs(bays) do self.berths[i] = self:over(bay.x, ship, CutWorks.PAD) end
end)

---The largest kit unit (rock units) that leaves `beside` of it free between the way in, its tunnel `radius` broad, and
---the walls of `cut`.
function AsteroidBaseLayout.kitFor(cut, radius, beside)
    return (cut.wide - radius * WAY * COLLAR) / (APRON + beside)
end

---Where a ship of the radius `ship` (kit units) lies over the cut's middle line at `x`, and what is under it.
function AsteroidBaseLayout:over(x, ship, on)
    local point = self.frame.point
    return { at = point({ x, 0, on + LIFT + ship * HOVER }), pad = point({ x, 0, on }) }
end

---How high the ground stands round the cut, measured from above.
function AsteroidBaseLayout:survey(cut, rays)
    local plan, s, ground = self.plan, self.s, {}
    local top = plan.deep + OVER
    for i = 0, ROUND - 1 do
        local p = self.frame.point(plan:point(plan.P * i / ROUND, -(cut.noise / s + OUT), top))
        local t = cast(rays, p, mul(cut.axis, -1), (top + OVER) * s)
        ground[i] = t and top - t / s or -OVER
    end
    self.ground = ground
end

---The least the ground stands at round the place `at` along the walls.
function AsteroidBaseLayout:groundAt(at)
    local u = (at / self.plan.P) % 1 * ROUND
    local i = floor(u)
    return min(self.ground[i % ROUND], self.ground[(i + 1) % ROUND])
end

---How far behind the walls' foot at `at` the rock lies for certain at the height `z`: past the broken wall and the
---steps under it. Over a low rim no further than its edge.
function AsteroidBaseLayout:backs(z, at)
    local cut, s, deep = self.cut, self.s, self.plan.deep
    local noise = cut.noise / s
    if at and self:groundAt(at) < z then return noise + 0.4 end
    z = max(0, min(z, deep))
    local bench = min(cut.benches, floor(z * s / (cut.benchHigh * 0.85)))
    return noise + 0.12 * z + 0.45 + bench * cut.benchWide / s
end

---The works by lot, in the rock's units (`AsteroidBase.modules`).
---@return table[]
function AsteroidBaseLayout:lots()
    local list, f, s, plan = {}, self.frame, self.s, self.plan
    for i, lot in ipairs(plan.lots) do
        local mid = (lot.s0 + lot.s1) / 2
        local _, _, nx, ny = plan:at(mid)
        local hx, hy, high = (lot.s1 - lot.s0) / 2 * s, lot.deep / 2 * s, lot.high * s
        list[i] = { kind = lot.zone, base = f.point(plan:point(mid, lot.deep / 2, 0)), up = f.dir({ 0, 0, 1 }),
            e1 = f.dir({ -ny, nx, 0 }), e2 = f.dir({ nx, ny, 0 }), hx = hx, hy = hy, height = high,
            centre = f.point(plan:point(mid, lot.deep / 2, lot.high / 2)),
            radius = math.sqrt(hx * hx + hy * hy + high * high / 4) }
    end
    return list
end

---Up to `count` places over the floor for ships of the radius `clear` (rock units), along the cut's middle, clear of
---the pads: for a cut with no cave to lie in.
---@return table[] {at, pad}
function AsteroidBaseLayout:yard(clear, count)
    local ship, list = clear / self.s, {}
    local reach = self.plan.L - ship * ROOM - OFF
    local step = ship * 2 * ROOM * 1.15
    local x = -reach
    while x <= reach and #list < count do
        local free = true
        for _, bay in ipairs(self.plan.bays) do
            local apart = bay.r + ship * ROOM * 1.15
            if math.abs(x - bay.x) < apart then free, x = false, bay.x + apart + 1e-3 end
        end
        if free then
            -- Over the way in's collar, over what stands on it.
            local on = math.abs(x - self.gate.x) < self.plan.gate.r + ship and CutWorks.PAVING + self.gate.r * 0.55
                or CutWorks.PAVING
            list[#list + 1] = self:over(x, ship, on)
            x = x + step
        end
    end
    return list
end

return AsteroidBaseLayout
