-- What an asteroid base has outside its cut, by its kind (`base.outside`): a station's body grown out of the rock's far
-- end, or out of both its ends, or lying over the gap between two of its humps, or a band clasped round its waist. The
-- rock's mesh says where: rays against it find its ends, its gaps and its waist, and how deep a hull's foot must lie so
-- that rock stands all round it.
-- Design: doc/script/asteroid-bases.md

local Geometry = require("Modules.Constructs.Managers.Generators.AsteroidBaseGeometry")
local BaseModules = require("Shared.Generation.Hulls.BaseModules")
local Clasp = require("Shared.Generation.Hulls.Bases.Clasp")
local StationBodies = require("Shared.Generation.Hulls.StationBodies")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rulesets = require("Config.Gen.Rulesets")

local add, sub, mul, dot, cross = Geometry.add, Geometry.sub, Geometry.mul, Geometry.dot, Geometry.cross
local len, norm, madd, across = Geometry.len, Geometry.norm, Geometry.madd, Geometry.across
local cast, clearSphere, frameOf = Geometry.cast, Geometry.clearSphere, Geometry.frameOf
local segmentDistance = Geometry.segmentDistance
local max, min, pi, cos, sin, floor = math.max, math.min, math.pi, math.cos, math.sin, math.floor

---@class AsteroidBaseHulls
local AsteroidBaseHulls = {}

-- How far out rays at the rock start.
local OUT = 3
-- The ways out of the rock its ends are looked for along, and its gaps.
local WAYS, HUMPS = 96, 40
-- The rays round a foot, and round a waist.
local ROUND, WAIST = 14, 72
-- How far what turns on a hull stays off the rock (rock units), and the least of a hull's length that is buried.
local TURNS_CLEAR, LEAST_ROOT = 0.03, 0.1
-- A docking mouth's half sizes, metres.
local MOUTH = { 45, 30, 65 }
-- How far from a berth's mouth or pad its ship lies, in its radius.
local HOVER = 1.3
-- How deep in the rock a hull is cut off, and how fine a grid its depth is asked on.
local DEEP, DEPTH_GRID = 0.05, 0.02

local GOLDEN = pi * (3 - math.sqrt(5))
local function wayOf(i, n)
    local y = 1 - 2 * (i + 0.5) / n
    local r = math.sqrt(max(0, 1 - y * y))
    return { cos(GOLDEN * i) * r, y, sin(GOLDEN * i) * r }
end

---How high over the plane through `o` across the unit `a` the rock stands there (< 0: under it); `-OUT` where there is
---none.
local function heightAt(rays, o, a)
    local t = cast(rays, madd(o, a, OUT), mul(a, -1), OUT * 2)
    return t and OUT - t or -OUT
end

---The rock's middle, its cut's axis and how far from the cut's floor a hull must keep.
local function cutOf(p)
    local cut = p.cave.cut
    if not cut then return nil end
    return { axis = cut.axis, floor = cut.floor, reach = max(cut.long, cut.wide) + 0.14 }
end

-- What the rock hides --------------------------------------------------------------------------------------

---A test of whether a point is out of sight in the rock: deep in it, in its cave or in its cut, where nothing of a hull
---may stand in the ships' ways.
---@return fun(q: number[]): boolean
local function hiderOf(p)
    local rays, cave, known = p.rays, p.cave, {}
    local cut, path, chamber = cave.cut, cave.path, cave.chamber
    local wide = (cave.radius or 0) * 1.4 + 0.02
    local function ask(q)
        if cut then
            local d = sub(q, cut.floor)
            local up = dot(d, cut.axis)
            if up > -0.03 and up < cut.down and math.abs(dot(d, cut.e1)) < cut.long
                and math.abs(dot(d, cut.e2)) < cut.wide then return true end
        end
        for i = 1, path and #path - 1 or 0 do
            if segmentDistance(q, path[i], path[i + 1]) < wide then return true end
        end
        if chamber then
            local r = chamber.radii
            if len(sub(q, chamber.centre)) < max(r[1], r[2], r[3]) * 1.15 then return true end
        end
        -- Down from outside, the rock is met an odd number of times before a point in it.
        local out, r = norm(q), len(q)
        local left, met, last = OUT - r, 0, nil
        for _ = 1, 6 do
            local t = left > 1e-4 and cast(rays, madd(q, out, left), mul(out, -1), left)
            if not t then break end
            met, last = met + 1, left - t
            left = left - t - 0.002
        end
        return met % 2 == 1 and last > DEEP
    end
    return function(q)
        local key = floor(q[1] / DEPTH_GRID) * 1048576 + floor(q[2] / DEPTH_GRID) * 1024 + floor(q[3] / DEPTH_GRID)
        if known[key] == nil then known[key] = ask(q) end
        return known[key]
    end
end

---Leaves out of `builder` the triangles whose corners are all out of sight (`gone`).
---@param builder HullBuilder
---@param gone fun(v: number[]): boolean
local function trim(builder, gone)
    local vertices, index, kept, tris = builder.vertices, {}, {}, {}
    local dark = {}
    for i, v in ipairs(vertices) do dark[i] = gone(v) end
    for _, t in ipairs(builder.tris) do
        if not (dark[t[1] + 1] and dark[t[2] + 1] and dark[t[3] + 1]) then
            local q = {}
            for k = 1, 3 do
                local i = t[k] + 1
                if not index[i] then
                    kept[#kept + 1] = vertices[i]
                    index[i] = #kept
                end
                q[k] = index[i] - 1
            end
            tris[#tris + 1] = q
        end
    end
    builder.vertices, builder.tris = kept, tris
end

-- A hull in the rock ------------------------------------------------------------------------------------

---@class BaseHull
---@field at number[] Where the ground's low side round its foot is
---@field axis number[] The way it stands out of the rock
---@field size number A body's unit (its radius), in the rock's

---Builds a station's body of a family that `use` has, `size` large: its builder, and how it lies along its length.
local bodyOf
function bodyOf(p, rng, use, size, known)
    local rules = Rulesets.Bases.Hulls
    local names, values = rules.families[p.form] or rules.families.industrial, {}
    for name, weight in pairs(names[use] or names.ends) do values[#values + 1] = { value = name, weight = weight } end
    table.sort(values, function(a, b) return a.value < b.value end)
    local family = known and known.family or p.draw(rng, { type = Enums.Gen.Rule.Weighted, values = values }, "family")
    local radiusM = size * p.mPerUnit
    -- Its detail as large as a body `detail` times its size has it.
    local far = radiusM * rules.detail
    local hull = { family = family, seed = known and known.seed or rng:get31(), size = size,
        along = rules.lengths[family] or "z",
        params = { kind = "Outpost", form = p.form, radiusM = { far, far } } }
    local function build(builder, coarse)
        local _, docks = StationBodies:build(builder, hull.seed, hull.params, 1 / radiusM, MOUTH, family, coarse)
        return docks
    end
    hull.build = build
    hull.builder = BaseModules:builder(p.form)
    hull.docks = build(hull.builder)
    -- The same body at another size: its surface's detail is in metres.
    function hull.again(other) return bodyOf(p, rng, use, other, hull) end
    return hull
end

---Measures `hull` along its length, turned end for end where it stands head first: `lo` .. `hi`, how broad it is at a
---height, and the lowest any broad thing turning on it comes and how far out.
local function measure(hull)
    local k = hull.along == "y" and 2 or 3
    local sign = Rulesets.Bases.Hulls.headFirst[hull.family] and -1 or 1
    local i, j = 1, k == 2 and 3 or 2
    local lo, hi, slices, turns = math.huge, -math.huge, {}, { low = math.huge, out = 0 }
    local wide = {}
    for _, v in ipairs(hull.builder.vertices) do
        local z, r = v[k] * sign, math.sqrt(v[i] * v[i] + v[j] * v[j])
        if v[6] then
            local w = wide[v[6]] or { low = math.huge, out = 0 }
            w.low, w.out = min(w.low, z), max(w.out, r)
            wide[v[6]] = w
        else
            lo, hi = min(lo, z), max(hi, z)
            local s = floor(z / 0.04)
            slices[s] = max(slices[s] or 0, r)
        end
    end
    -- Rings that spin round its length must stay clear of the rock; other moving things may be buried with what they
    -- stand on.
    for i, w in pairs(wide) do
        w.rings = w.out > 0.3 and math.abs(hull.builder.parts[i].axis[k]) > 0.7
        if w.rings then turns.low, turns.out = min(turns.low, w.low), max(turns.out, w.out) end
    end
    hull.k, hull.sign, hull.lo, hull.hi, hull.turns, hull.wide = k, sign, lo, hi, turns, wide
    hull.broad = function(z) return max(slices[floor(z / 0.04)] or 0, slices[floor(z / 0.04) + 1] or 0) end
end

---Puts `hull` in the rock at the site {at, axis}: `root` of its length under the low side of the ground round it, less
---where something on it turns.
local function seat(p, hull, site, root)
    local a, S = site.axis, hull.size
    local long = hull.hi - hull.lo
    root = root * long
    if hull.turns.low < math.huge then
        root = min(root, max(LEAST_ROOT * long, hull.turns.low - hull.lo - TURNS_CLEAR / S))
    end
    local u, v = across(a, site.turn)
    local function round(r)
        local low, high = math.huge, -math.huge
        for i = 0, ROUND - 1 do
            local w = i * 2 * pi / ROUND
            local h = heightAt(p.rays, add(site.at, add(mul(u, cos(w) * r), mul(v, sin(w) * r))), a)
            low, high = min(low, h), max(high, h)
        end
        return low, high
    end
    local z = hull.lo + root
    local r = min(hull.broad(z), 0.32)
    local low = round(max(r, 0.03) * S)
    low = max(low, -0.22)
    -- What turns must clear the ground it turns over.
    if hull.turns.low < math.huge then
        for _, share in ipairs({ 1, 0.6 }) do
            local _, high = round(hull.turns.out * S * share)
            low = max(low, high + TURNS_CLEAR - (hull.turns.low - z) * S)
        end
    end
    -- The body's middle, on the site's line.
    local o = madd(site.at, a, low - z * S)
    local e = mul(a, hull.sign)
    local e1, e2, e3 = u, v, a
    if hull.k == 2 then e1, e2, e3 = u, e, cross(u, e) elseif hull.sign < 0 then e1, e2, e3 = u, mul(v, -1), e end
    hull.frame, hull.at, hull.axis, hull.u, hull.v = frameOf(o, e1, e2, e3, S), madd(site.at, a, low), a, u, v
    hull.z, hull.middle = z, o
    return hull
end

---How much of `hull`'s length is buried (its family's own share, else its kind's).
local function rootOf(p, rng, hull, d)
    local own = Rulesets.Bases.Hulls.roots[hull.family]
    return own and p.draw(rng, own, "root") or d.root
end

---Adds a seated hull to the base: its body whole and its shape, its guns, its berths and what braces its foot.
local function raise(self, p, hull, d, rng, berths, bothEnds, round)
    local f, S, a = hull.frame, hull.size, hull.axis
    -- What turns in the rock is left out.
    local buried = {}
    for i, part in ipairs(hull.builder.parts) do
        local at = f.point(part.pivot)
        if dot(sub(at, hull.at), a) < 0.02 and not (hull.wide[i] and hull.wide[i].rings) then buried[i] = true end
    end
    local docks, hidden = hull.docks, hiderOf(p)
    self:both(p, f, hull.seed, function(builder, _, coarse)
        hull.build(builder, coarse and docks or nil)
        trim(builder, function(v) return v[6] and buried[v[6]] or hidden(f.point(v)) end)
    end)

    local guns = 0
    for _, socket in ipairs(hull.builder.sockets) do
        local at, n = f.point(socket.localPosition), norm(f.dir(socket.surfaceNormal))
        if guns < d.guns and clearSphere(p.rays, madd(at, n, 0.02), 0.015)
            and (round or dot(sub(at, hull.at), a) > 0.03)
            and heightAt(p.rays, { 0, 0, 0 }, norm(at)) < len(at) then
            guns = guns + 1
            p.slots[#p.slots + 1] = { at = at, normal = n, radius = (socket.footprintRadius or 0.011) * S,
                sizeClass = socket.mountSizeClass, role = socket.mountRole }
        end
    end

    -- Its docks: a ship lies before each, held from its sill.
    local clear, made = p.caveCap, 0
    for _, dock in ipairs(docks) do
        if made >= berths then break end
        local o, out = f.point(dock.o), norm(f.dir(dock.d))
        local at = madd(o, out, clear * HOVER)
        local sill = madd(o, norm(f.dir({ 0, 0, 1 })), (dock.h + 0.01) * S)
        local free = clearSphere(p.rays, at, clear * 1.3) and not cast(p.rays, at, out, OUT)
        for _, b in ipairs(p.base.berths) do free = free and len(sub(b.at, at)) > (clear + b.clear) * 1.3 end
        if free then
            made = made + 1
            p.base.berths[#p.base.berths + 1] = { at = at, out = out, path = { at, madd(at, out, 1.2) }, clear = clear,
                outer = true, anchor = sill }
        end
    end
    p.base.fallbacks.outerShort = p.base.fallbacks.outerShort + berths - made

    -- Braces from its flanks into the ground round its foot.
    local function brace(z, way)
        local claws = {}
        local turn = rng:getUniform() * 2 * pi
        local n = d.claws
        -- A body is not round: each brace starts on the flank it finds that way.
        local rises = (0.09 + 0.05 * rng:getUniform())
        for i = 0, n - 1 do
            local w = turn + i * 2 * pi / n + (rng:getUniform() - 0.5) * 0.25
            local out = add(mul(hull.u, cos(w)), mul(hull.v, sin(w)))
            local base = madd(hull.middle, a, z * S)
            local flank
            local axis = hull.k == 2 and { 1, 3, 2 } or { 1, 2, 3 }
            local best = 0
            for _, q in ipairs(hull.builder.vertices) do
                if not q[6] and math.abs(q[axis[3]] * hull.sign - z - way * rises) < 0.035 then
                    local rel = sub(f.point(q), base)
                    local side = dot(rel, out)
                    local off = len(sub(sub(rel, mul(out, side)), mul(a, dot(rel, a))))
                    if side > best and off < 0.05 * S + side * 0.3 then best, flank = side, true end
                end
            end
            local r = flank and min(best, 0.4 * S) or 0
            if r > 0 then
                local reach = r + (d.reach * (0.8 + 0.4 * rng:getUniform())) * S
                local ground = heightAt(p.rays, madd(base, out, reach), mul(a, way))
                if ground > -0.3 then
                    local ax = mul(a, way)
                    local rise = rises * S
                    claws[#claws + 1] = {
                        hip = add(madd(base, out, r * 0.8), mul(ax, rise)),
                        knee = add(madd(base, out, reach * 0.92), mul(ax, max(rise * 0.9, ground + 0.03))),
                        foot = add(madd(base, out, reach * 1.03), mul(ax, ground - 0.035)),
                        x = cross(ax, out), w = 0.036 * S * (0.85 + 0.3 * rng:getUniform()) }
                end
            end
        end
        if #claws == 0 then return end
        local toKit = 1 / p.s
        for _, c in ipairs(claws) do
            c.hip, c.knee, c.foot, c.w = mul(c.hip, toKit), mul(c.knee, toKit), mul(c.foot, toKit), c.w * toKit
        end
        local frame = frameOf({ 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, p.s)
        self:both(p, frame, rng:get31(), function(builder, own, coarse)
            Clasp.foot(BaseModules:body(builder, own, p.form, p.look, p.base.kitUnitM, coarse), claws)
        end)
    end
    if not round then brace(hull.z, 1) end
    if bothEnds then brace(hull.far, -1) end
    -- Where to look at it: its first dock, or where it leaves the rock.
    local first = made > 0 and p.base.berths[#p.base.berths - made + 1]
    p.base.hulls[#p.base.hulls + 1] = { family = hull.family, foot = not round and hull.at or nil, axis = a, size = S,
        look = round and first and { at = first.anchor, out = norm(add(first.out, a)) } or { at = madd(hull.at, a, 0.1),
            out = a } }
end

---The rock's end that lies farthest out, away from its cut, and from the end before it where `other`: {at, axis, turn}.
local function endOf(p, rng, lean, other)
    local cut, best = cutOf(p), nil
    for i = 0, WAYS - 1 do
        local d = wayOf(i, WAYS)
        local h = heightAt(p.rays, { 0, 0, 0 }, d)
        local at = mul(d, h)
        local free = h > 0.2 and (not cut or len(sub(at, cut.floor)) > cut.reach + 0.12)
        if free and other then free = dot(d, other) < -0.7 end
        if free then
            local score = h - (cut and 0.35 * max(0, dot(d, cut.axis)) or 0)
                - (other and 0.4 * (1 + dot(d, other)) or 0)
            if not best or score > best.score then best = { score = score, d = d, at = at } end
        end
    end
    if not best then return nil end
    -- The ground's own way out there, over a hull's foot.
    local u, v = across(best.d, 0)
    local e = 0.12
    local function on(q) return madd(q, best.d, heightAt(p.rays, q, best.d)) end
    local n = cross(sub(on(madd(best.at, u, e)), on(madd(best.at, u, -e))),
        sub(on(madd(best.at, v, e)), on(madd(best.at, v, -e))))
    if dot(n, best.d) < 0 then n = mul(n, -1) end
    n = len(n) > 1e-9 and norm(n) or best.d
    return { at = best.at, axis = norm(add(mul(best.d, 1 - lean), mul(n, lean))), way = best.d,
        turn = rng:getUniform() * 2 * pi }
end

local KINDS = {}

function KINDS.grown(self, p, rng, d)
    local site = endOf(p, rng, d.lean)
    if not site then return false end
    local hull = bodyOf(p, rng, "ends", d.size)
    measure(hull)
    raise(self, p, seat(p, hull, site, rootOf(p, rng, hull, d)), d, rng, d.berths)
    return true
end

---The rock's reach across the way `e` from its middle: the most and the mean.
local function reachAcross(p, e)
    local u, v = across(e, 0)
    local most, mean = 0, 0
    for i = 0, 23 do
        local w = i * pi / 12
        local h = heightAt(p.rays, { 0, 0, 0 }, add(mul(u, cos(w)), mul(v, sin(w))))
        most, mean = max(most, h), mean + h / 24
    end
    return most, mean
end

function KINDS.held(self, p, rng, d)
    local cut, best = p.cave.cut, nil
    -- The plane the rock is slimmest in, clear of its cut's way out.
    for i = 0, 47 do
        local e = wayOf(i, 96)
        local lies = cut and math.abs(dot(e, norm(cut.floor))) or 1
        if lies > 0.8 then
            local most, mean = reachAcross(p, e)
            local score = mean + 0.5 * (most - mean)
            if not best or score < best.score then best = { score = score, e = e, most = most, mean = mean } end
        end
    end
    if not best then return false end
    local u = across(best.e, rng:getUniform() * 2 * pi)
    local e = norm(madd(best.e, u, d.tilt))
    local v
    u, v = across(e, rng:getUniform() * 2 * pi)
    local family = bodyOf(p, rng, "round", 1)
    local size, o = best.most * d.size, { 0, 0, 0 }
    if family.family == "Crescent" then
        -- Its inner edge at the rock's flanks, biting in at the broadest of them.
        local inner = math.huge
        for _, q in ipairs(family.builder.vertices) do
            if not q[6] and math.abs(q[3]) < 0.03 then inner = min(inner, math.sqrt(q[1] * q[1] + q[2] * q[2])) end
        end
        -- And its back well out of the rock all round.
        size = min(max(best.mean * 0.97 / max(inner, 0.3), best.most * d.size), 1.9)
    end
    local hull = family.again(size)
    measure(hull)
    hull.frame, hull.u, hull.v, hull.axis, hull.middle = frameOf(o, u, v, e, size), u, v, e, o
    hull.z, hull.at = 0, madd(o, e, -OUT)
    raise(self, p, hull, d, rng, d.berths, nil, true)
    return true
end

function KINDS.threaded(self, p, rng, d)
    local first = endOf(p, rng, d.lean)
    local second = first and endOf(p, rng, d.lean, first.way)
    if not second then return false end
    -- One shaft: the second runs on the first's line.
    second.axis = norm(sub(second.axis, mul(first.axis, 0.8)))
    for i, site in ipairs({ first, second }) do
        local hull = bodyOf(p, rng, "through", d.size * (i == 1 and 1 or d.second))
        measure(hull)
        raise(self, p, seat(p, hull, site, rootOf(p, rng, hull, d)), d, rng, d.berths)
    end
    return true
end

---The widest gap between two of the rock's humps, clear of its cut: {a, b (on the humps), out}, nil without one as deep
---as `gap`.
local function gapOf(p, gap)
    local cut, humps, best = cutOf(p), {}, nil
    for i = 0, HUMPS - 1 do
        local d = wayOf(i, HUMPS)
        humps[i + 1] = mul(d, max(heightAt(p.rays, { 0, 0, 0 }, d), 0))
    end
    for i = 1, HUMPS - 1 do
        for j = i + 1, HUMPS do
            local a, b = humps[i], humps[j]
            local l = len(sub(b, a))
            if l > 0.75 and l < 1.6 then
                local least = math.huge
                for _, t in ipairs({ 0.3, 0.5, 0.7 }) do
                    local q = add(mul(a, 1 - t), mul(b, t))
                    local out = norm(q)
                    least = min(least, len(q) - heightAt(p.rays, { 0, 0, 0 }, out))
                    if least < gap then break end
                end
                local q = mul(add(a, b), 0.5)
                if least >= gap and (not cut or len(sub(q, cut.floor)) > cut.reach + 0.25
                    and len(sub(a, cut.floor)) > cut.reach and len(sub(b, cut.floor)) > cut.reach)
                    and (not best or least > best.least) then
                    best = { a = a, b = b, out = norm(q), least = least }
                end
            end
        end
    end
    return best
end

function KINDS.bridged(self, p, rng, d)
    local gap = gapOf(p, d.gap)
    if not gap then return false end
    local a = norm(sub(gap.b, gap.a))
    local out = norm(sub(gap.out, mul(a, dot(gap.out, a))))
    -- As long as the gap and what is buried of it at either end.
    local hull = bodyOf(p, rng, "over", 1)
    measure(hull)
    local long = len(sub(gap.b, gap.a))
    local size = min(long / (1 - 2 * d.root) / (hull.hi - hull.lo), 0.95)
    hull = hull.again(size)
    measure(hull)
    local mid = madd(mul(add(gap.a, gap.b), 0.5), out, d.out)
    local o = madd(mid, a, -(hull.lo + hull.hi) / 2 * size)
    hull.frame = hull.k == 2 and frameOf(o, cross(a, out), a, out, size) or frameOf(o, out, cross(a, out), a, size)
    hull.u, hull.v, hull.axis, hull.middle = cross(a, out), out, a, o
    hull.z = hull.lo + d.root * (hull.hi - hull.lo)
    hull.far = hull.hi - d.root * (hull.hi - hull.lo)
    hull.at = madd(o, a, hull.z * size)
    raise(self, p, hull, d, rng, d.berths, true)
    return true
end

---The rock's outline across `e` through `o` seen from outside, smoothed to the hull of itself, by angle.
local function waistOf(p, o, e, u, v, n)
    local pts = {}
    for i = 0, n - 1 do
        local w = i * 2 * pi / n
        local out = add(mul(u, cos(w)), mul(v, sin(w)))
        local h = heightAt(p.rays, o, out)
        if h < 0.12 then return nil end
        pts[i + 1] = { cos(w) * h, sin(w) * h, h = h }
    end
    -- Its convex hull (the points already lie in order round it).
    local hull = {}
    for pass = 1, 2 do
        for _, q in ipairs(pts) do
            while #hull >= 2 do
                local a, b = hull[#hull - 1], hull[#hull]
                if (b[1] - a[1]) * (q[2] - a[2]) - (b[2] - a[2]) * (q[1] - a[1]) > 1e-9 then break end
                hull[#hull] = nil
            end
            hull[#hull + 1] = q
        end
        if pass == 1 then pts, hull = hull, {} end
    end
    local r, girth, rough = {}, 0, 0
    for i = 0, n - 1 do
        local w = i * 2 * pi / n
        local cx, cy, far = cos(w), sin(w), 0
        for k = 1, #hull do
            local a, b = hull[k], hull[k % #hull + 1]
            local ex, ey = b[1] - a[1], b[2] - a[2]
            local det = cx * ey - cy * ex
            if det > 1e-9 then
                local t, m = (a[1] * ey - a[2] * ex) / det, (a[1] * cy - a[2] * cx) / det
                if m >= -1e-6 and m <= 1 + 1e-6 then far = max(far, t) end
            end
        end
        r[i] = far
        girth = girth + far / n
    end
    for i = 0, n - 1 do rough = max(rough, math.abs(r[i] - girth)) end
    return r, girth, rough
end

function KINDS.clasped(self, p, rng, d)
    local cut, s, best = cutOf(p), p.s, nil
    local half = d.half * s
    -- Clear of the cut by the band and its claws.
    for i = 0, 31 do
        local e = wayOf(i, 64)
        local u, v = across(e, 0)
        for k = -4, 4 do
            local at = k * 0.09
            local free = true
            if cut then
                local c = p.cave.cut
                local reach = math.abs(dot(e, c.e1)) * c.long + math.abs(dot(e, c.e2)) * c.wide + 0.08
                free = math.abs(dot(cut.floor, e) - at) > reach + half + d.reach * s
            end
            if free then
                local _, girth, rough = waistOf(p, mul(e, at), e, u, v, 16)
                if girth and girth > 0.4 then
                    local score = girth + rough * 1.2 + math.abs(at) * 0.3
                    if not best or score < best.score then best = { score = score, e = e, at = at, u = u, v = v } end
                end
            end
        end
    end
    if not best then return false end
    local e, u, v = best.e, best.u, best.v
    -- Where to look at it: its first pad.
    local lead
    local function band(at, d2, works, pads)
        local o = mul(e, at)
        local r, girth = waistOf(p, o, e, u, v, WAIST)
        if not r then return false end
        -- Its corners rounded off: the band bends no sharper than its works stand it.
        for _ = 1, 5 do
            local q = {}
            for i = 0, WAIST - 1 do
                q[i] = max(r[i], (r[(i - 1) % WAIST] + 2 * r[i] + r[(i + 1) % WAIST]) / 4)
            end
            for i = 0, WAIST - 1 do r[i] = q[i] * 0.6 + r[i] * 0.4 end
        end
        local lift = 0.1
        local function radius(a)
            local q = (a / (2 * pi)) % 1 * WAIST
            local i, t = floor(q), q % 1
            local a0, b0, c0, d0 = r[(i - 1) % WAIST], r[i % WAIST], r[(i + 1) % WAIST], r[(i + 2) % WAIST]
            -- A smooth curve through the samples.
            return (0.5 * (2 * b0 + (c0 - a0) * t + (2 * a0 - 5 * b0 + 4 * c0 - d0) * t * t
                + (3 * b0 - a0 - 3 * c0 + d0) * t * t * t)) / s + lift
        end
        local function at2(a)
            local q = radius(a)
            local g = (radius(a + 0.02) - radius(a - 0.02)) / 0.04
            local along = norm({ g * cos(a) - q * sin(a), g * sin(a) + q * cos(a), 0 })
            -- Out is on the along's right hand seen with e up.
            return { q * cos(a), q * sin(a), 0 }, { along[2], -along[1], 0 }, along
        end
        local frame = frameOf(o, u, v, e, s)
        local spec = { at = at2, side = { 0, 0, 1 }, half = d2.half, high = d2.high, works = {}, pads = {}, claws = {},
            deep = 3 }
        spec.ground = function(a, z)
            local q, out = at2(a)
            local from = frame.point({ q[1], q[2], z })
            return -heightAt(p.rays, from, frame.dir(out)) / s
        end
        local start, around = rng:getUniform() * 2 * pi, girth / s
        -- Pads first, evenly; works between them.
        local taken = {}
        local function room(a, w)
            for _, t in ipairs(taken) do
                local off = math.abs((a - t.a + pi) % (2 * pi) - pi)
                if off < (w + t.w) / around then return false end
            end
            return true
        end
        for i = 0, pads - 1 do
            local a = start + i * 2 * pi / max(pads, 1)
            spec.pads[#spec.pads + 1] = { a = a % (2 * pi), r = d2.half * 0.82 }
            taken[#taken + 1] = { a = a, w = d2.half }
        end
        local zones = { "control", "plant", "power", "stores", "quarters", "guns", "stores" }
        for i = 0, works * 3 do
            if #spec.works >= works then break end
            local a = start + pi / max(pads, 1) + i * 2.399963
            local w = 1.7 + 1.3 * rng:getUniform()
            if room(a, w + 0.5) then
                spec.works[#spec.works + 1] = { a = a % (2 * pi), half = w, zone = zones[#spec.works % #zones + 1] }
                taken[#taken + 1] = { a = a, w = w + 0.5 }
            end
        end
        for i = 0, d2.claws - 1 do
            local a = start + (i + 0.5 + 0.3 * (rng:getUniform() - 0.5)) * 2 * pi / d2.claws
            for _, side in ipairs({ -1, 1 }) do
                local reach = d2.reach * (0.75 + 0.5 * rng:getUniform())
                -- Where the rock falls away under it a claw is shorter, or there is none.
                for _ = 1, 3 do
                    local deep = spec.ground(a, side * (d2.half + reach))
                    if deep < reach * 1.1 then
                        spec.claws[#spec.claws + 1] = { a = a % (2 * pi), side = side, reach = reach, broad = 0.5 + 0.16
                            * d2.half * rng:getUniform() }
                        break
                    end
                    reach = reach * 0.65
                end
            end
        end
        local slots
        local rules, form, unitM = Rulesets.Bases.Modules, p.form, p.base.kitUnitM
        self:both(p, frame, rng:get31(), function(builder, own, coarse)
            local body = BaseModules:body(builder, own, form, p.look, unitM, coarse)
            body.move = RuleEvaluator.evaluateAll(body.rng, rules.movers)
            Clasp.band(body, spec, function()
                return RuleEvaluator.evaluateAll(body.rng, rules.works, rules.worksOf[form])
            end)
            slots = slots or body.slots
        end)
        for _, slot in ipairs(slots) do
            p.slots[#p.slots + 1] = { at = frame.point(slot.at), normal = norm(frame.dir(slot.normal)),
                radius = slot.radius * s }
        end
        for _, q in ipairs(spec.pads) do
            local foot, out = at2(q.a)
            local top = Clasp.padHeight(spec)
            local anchor = frame.point(madd(foot, out, top - 0.1))
            local way = norm(frame.dir(out))
            local at3 = madd(anchor, way, p.caveCap * HOVER + 0.4 * s)
            p.base.berths[#p.base.berths + 1] = { at = at3, out = way, path = { at3, madd(at3, way, 1.2) },
                clear = p.caveCap, outer = true, anchor = anchor }
            lead = lead or { at = anchor, out = norm(madd(way, e, 0.6)) }
        end
        return true
    end
    if not band(best.at, d, d.works, d.berths) then return false end
    p.base.hulls[1] = { family = "Clasp", axis = e, size = 1, look = lead or { at = mul(e, best.at), out = u } }
    if d.bands > 1 then
        -- A narrower one beside it, away from the cut.
        local sideOf = cut and dot(cut.floor, e) > best.at and -1 or 1
        band(best.at + sideOf * (half * 2 + d.reach * s * 1.5), { half = d.half * 0.45, high = d.high * 0.62,
            claws = max(5, d.claws - 3), reach = d.reach * 0.6 }, 0, 0)
    end
    return true
end

---Builds what the base has outside its cut by its kind, into the placer's builders: its hulls (`base.hulls`), their
---berths and guns. A kind the rock has no place for gives way to one it has (`fallbacks.outside`).
---@param self AsteroidBaseGenerator
---@param p table The base being placed (`AsteroidBaseGenerator:fit`)
---@param rng RNG
function AsteroidBaseHulls.build(self, p, rng)
    local base, rules = p.base, Rulesets.Bases.Hulls
    base.hulls = {}
    if not KINDS[base.outside] then return end
    for _, kind in ipairs({ base.outside, "grown" }) do
        local d = RuleEvaluator.evaluateAll(rng, rules[kind])
        d.guns = d.guns or 4
        if KINDS[kind](self, p, rng, d) then
            if kind ~= base.outside then base.fallbacks.outside, base.outside = base.outside, kind end
            return
        end
    end
    base.fallbacks.outside, base.outside = base.outside, "pit"
end

return AsteroidBaseHulls
