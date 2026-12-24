-- What fills the cut an asteroid base stands in (`CutPlan`), built as one works sunk into the rock: a paved floor from
-- wall to wall, the rock faces lined and buttressed, on every lot terraces that back into the rock and step down to
-- the floor, pipes and galleries from one to the next, and pads for the large ships. What stands on the terraces is
-- `Crowns`. Each form masses its terraces its own way: chamfered blocks, slanted blades, pods grown from the rock,
-- battered tiers behind pylons.
-- Design: doc/script/asteroid-bases.md

local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Base = require("Shared.Generation.Hulls.Bases.BaseParts")
local Crowns = require("Shared.Generation.Hulls.Bases.Crowns")
local Fitted, Light = HullBuilder.Fitted, HullBuilder.Light

local Z, row, plates = Parts.Z, Parts.row, Parts.plates
local cos, sin, pi, max, min, floor = math.cos, math.sin, math.pi, math.max, math.min, math.floor

---@class CutWorks
local CutWorks = {}

---What the works of a cut are built for.
---@class CutSpec
---@field plan CutPlan
---@field backs fun(z: number, s: number|nil): number How far behind the walls' foot (at `s` along it) the rock lies for
---certain at the height z
---@field ground fun(s: number): number How high the ground outside the wall is at `s`
---@field hole number How far round the way in the floor is open
---@field guns integer The fewest weapon sockets it has: gun towers stand along the walls until it has them
---@field lining number How high the walls are lined
---@field bare number How much of the walls between the lots is left bare rock, 0..1
---@field crossings integer The most galleries over the floor

-- How high the paving stands over the rock's floor, and a pad on it.
local PAVING, PAD = 0.35, 0.7
CutWorks.PAVING, CutWorks.PAD = PAVING, PAD

-- The rows of a terrace's front, by what its lot is for: `low` its foot's, `high` its other tiers'.
local FRONTS = {
    control = { low = function(body) return { row(0.5, "ribs", { pitch = 22, depth = 5 }), row(0.9, "windows"),
        row(0.4, "plate", { tone = body.main, length = 50 }) } end,
        high = function(body) return { row(0.3, "plate", { tone = body.main, length = 50 }), row(1.1, "windows",
            { lit = 0.8 }), row(0.14, "line", { tone = Fitted.Accent }) } end },
    quarters = { low = function(body) return { row(0.4, "step", { tone = body.main, length = 60, height = 5 }),
        row(1, "windows"), row(0.25, "plate", { length = 46 }) } end,
        high = function(body) return { row(0.35, "plate", { tone = body.main, length = 46 }), row(1, "windows"),
            row(0.25, "plate", { length = 46 }) } end },
    plant = { low = function(body) return { row(1.2, "doors", { pitch = 80 }), row(0.5, "plate",
        { tone = body.main, length = 60 }) } end,
        high = function(body) return { row(0.4, "plate", { tone = body.main, length = 46 }), row(1, "trench",
            { depth = 13, each = 420 }), row(0.4, "ribs", { pitch = 18, depth = 5 }) } end },
    stores = { low = function() return { row(1.3, "doors", { pitch = 66 }), row(0.35, "ribs", { pitch = 16,
        depth = 4 }) } end,
        high = function(body) return { row(1, "ribs", { pitch = 30, depth = 7 }), row(0.4, "plate",
            { tone = body.main, length = 50 }) } end },
    power = { low = function(body) return { row(0.5, "plate", { tone = body.main, length = 60 }), row(1, "trench",
        { depth = 15, each = 420 }), row(0.3, "plate", { length = 50 }) } end,
        high = function(body) return { row(1.1, "fins", { pitch = 13 }), row(0.35, "plate", { tone = body.main,
            length = 50 }) } end },
    guns = { low = function(body) return { row(1, "step", { tone = body.main, length = 60, height = 8,
        run = 160 }) } end,
        high = function(body) return { row(0.6, "step", { tone = body.main, length = 56, height = 7, run = 140 }),
            row(0.3, "windows", { across = 1, lit = 0.4 }), row(0.3, "plate", { length = 50 }) } end },
}

---A terrace's roof, from its front edge back: a parapet, then decks and channels of machinery in turn.
local function roofOf(body, deep)
    local rows = { row(0.25, "plate", { tone = body.main, length = 40 }) }
    local n = max(1, floor(deep / 1.5 + 0.5))
    for i = 1, n do
        rows[#rows + 1] = row(0.5, "trench", { depth = 7, each = 700 })
        rows[#rows + 1] = i % 2 == 1 and row(1, "step", { tone = Fitted.Hull, length = 40, height = 6, run = 150 })
            or row(1, "plate", { tone = body.main, length = 36 })
    end
    return rows
end

---A stretch of a terrace, `q` = {s0, s1, d0, d1, z0, z1}: its stretch of the wall, how far its front stands out at
---either end and how high its roof is there. Standing on `foot`, its front leaning `lean` out at its foot, its edge
---taken off by `lip`.
local function stretch(body, spec, q, foot, lean, lip, front, roof)
    local plan, skin = spec.plan, body.skin
    local s0, s1, d0, d1, z0, z1 = table.unpack(q)
    if s1 - s0 < 0.02 then return end
    local function at(t) return s0 + (s1 - s0) * t, d0 + (d1 - d0) * t, z0 + (z1 - z0) * t end
    -- It turns with the wall: as many steps as the wall bends there.
    local _, _, ax, ay = plan:at(s0 + 0.01)
    local _, _, bx, by = plan:at(s1 - 0.01)
    local bend = math.acos(max(-1, min(1, ax * bx + ay * by)))
    local k = max(1, math.ceil(bend / 0.16))
    skin:sweep(function(t)
        local s, d, z = at(t)
        return { plan:point(s, d + lean, foot), plan:point(s, d, z - lip), plan:point(s, d - lip, z),
            plan:point(s, -spec.backs(z, s), z) }
    end, 0, 1, { front, { row(1, "plate", { tone = Fitted.Hull, length = 46 }) }, roof }, { k = k, open = true,
        about = function(t)
            local s, d, z = at(t)
            return plan:point(s, d * 0.4, (foot + z) * 0.5)
        end })
    -- Its back, where it stands out of the rock.
    local open = false
    for i = 0, 4 do
        local s, _, z = at(i / 4)
        if spec.ground(s) < z - 0.15 then open = true end
    end
    if open then
        skin:sweep(function(t)
            local s, _, z = at(t)
            return { plan:point(s, -spec.backs(z, s), z), plan:point(s, -spec.backs(z, s), min(foot,
                spec.ground(s)) - 0.8) }
        end, 0, 1, { { row(0.4, "plate", { tone = body.main, length = 50 }), row(0.5, "ribs", { pitch = 24,
            depth = 6 }),
            row(1, "plate", { tone = Fitted.Hull, length = 60 }) } }, { k = k, open = true, straight = true,
            about = function(t) local s, _, z = at(t); return plan:point(s, 0, (foot + z) * 0.5) end })
    end
end

---The end of a terrace at `s`, facing `sign` along the wall: from the rock to `d` out, `foot` to `z` high.
local function flank(body, spec, s, sign, d, z, foot, lean, rows)
    local plan = spec.plan
    local b = -spec.backs(z, s)
    body.skin:sweep(function(t)
        local v = b + (d - b) * t
        return { plan:point(s, v + lean * t, foot), plan:point(s, v, z) }
    end, 0, 1, { rows }, { k = 1, open = true, straight = true,
        about = function(t) return plan:point(s - sign * 0.5, b + (d - b) * t, (foot + z) * 0.5) end })
end

---How each form masses a lot: the tiers standing on it, {s0, s1, deep, foot, top, cut0, cut1 (how far its front
---corners are cut off), top1 (how high its roof is at its end, its `top` without one), lean, lip}.
local MASS = {}

local function tiersOf(body, lot)
    local d, rng = body.d, body.rng
    local n = d.tiers
    local list, foot = {}, PAVING - 0.1
    local rest = lot.high
    for i = 1, n do
        local share = (i == n and 1) or (1 / (n - i + 1)) * rng:getUniformRange(0.85, 1.15)
        local rise = rest * min(share, 1)
        list[i] = { foot = foot, top = foot + rise }
        foot, rest = foot + rise, rest - rise
    end
    return list
end

function MASS.industrial(body, lot)
    local d, list = body.d, tiersOf(body, lot)
    for i, t in ipairs(list) do
        local back = (i - 1) * d.back
        t.s0, t.s1 = lot.s0 + back * 0.55 * d.ends, lot.s1 - back * 0.55 * (2 - d.ends)
        t.deep = lot.deep * (1 - back / #list)
        t.cut0 = min(d.chamfer * lot.deep * 0.3, (t.s1 - t.s0) * 0.3)
        t.cut1, t.lean, t.lip = t.cut0, 0.08, 0.09
    end
    return list
end

function MASS.ancient(body, lot)
    local d, list = body.d, tiersOf(body, lot)
    for i, t in ipairs(list) do
        local back = (i - 1) * d.back * 0.8
        t.s0, t.s1, t.deep = lot.s0 + back * 0.5, lot.s1 - back * 0.5, lot.deep * (1 - back / #list)
        t.cut0, t.cut1, t.lean, t.lip = 0, 0, (t.top - t.foot) * 0.16, 0.05
    end
    return list
end

-- A low bed, and over it pods grown out of the rock: one great one, half in the wall, lesser ones crowding round it,
-- their heads toward the way in.
function MASS.organic(body, lot)
    local d, rng = body.d, body.rng
    local bed = PAVING + lot.high * 0.2
    local long = lot.s1 - lot.s0
    local cut = min(lot.deep * 0.45, long * 0.3)
    local list = { { s0 = lot.s0, s1 = lot.s1, deep = lot.deep * 0.92, foot = PAVING - 0.1, top = bed, cut0 = cut,
        cut1 = cut, lean = 0.15, lip = 0.16 } }
    local pods, great = {}, min(long * 0.3, lot.high * 0.46)
    local at = 0.5 + (d.odd - 0.5) * rng:getUniformRange(0.1, 0.5)
    local mid = lot.s0 + great + (long - 2 * great) * at
    pods[1] = { s = mid, z = bed + great * 0.72, r = great, out = lot.deep * rng:getUniformRange(0.75, 0.9),
        up = rng:getUniformRange(0.15, 0.4) }
    -- Along the bed either side of it, and over it where the wall is high enough.
    for _, q in ipairs({ -1, 1 }) do
        local from = great * 0.85
        for _ = 1, 3 do
            local r = great * rng:getUniformRange(0.42, 0.68)
            local s = mid + q * (from + r * 0.8)
            if s - r * 0.7 > lot.s0 and s + r * 0.7 < lot.s1 then
                pods[#pods + 1] = { s = s, z = bed + r * rng:getUniformRange(0.5, 1.3), r = r,
                    out = lot.deep * rng:getUniformRange(0.45, 0.75), up = rng:getUniformRange(0.05, 0.5) }
            end
            from = from + r * 1.5
        end
    end
    for _ = 1, d.tiers - 1 do
        local r = great * rng:getUniformRange(0.35, 0.55)
        pods[#pods + 1] = { s = mid + great * rng:getUniformRange(-1.1, 1.1), z = min(bed + great * 1.6,
            lot.high * 0.95),
            r = r, out = lot.deep * rng:getUniformRange(0.35, 0.6), up = rng:getUniformRange(0.4, 0.8) }
    end
    list.blades, list.pods = true, pods
    return list
end

---The pods of an organic works: each a scaled bulb from inside the rock, lights round its neck, its head an eye of
---glass or a closed bud, ribs along it.
local function podsOf(body, spec, lot, pods)
    local plan, skin = spec.plan, body.skin
    for i, p in ipairs(pods) do
        local _, _, nx, ny = plan:at(p.s)
        local root = -spec.backs(p.z, p.s) - 0.3
        local c = math.sqrt(1 + p.up * p.up)
        local axis = { nx / c, ny / c, p.up / c }
        local side = { -ny, nx, 0 }
        local long, r = (p.out - root) * c, p.r
        -- It swells out of the wall and draws in to its head.
        local eye = i == 1 or i % 3 == 0
        local face = eye and { { 0.46, 1 }, { 0.4, 0.97 }, { 0.02, 0.985 } } or { { 0.3, 1.02 }, { 0.12, 1.05 },
            { 0.02, 1.055 } }
        local points = { { r * 0.7, 0 }, { r * 0.92, long * 0.3 }, { r, long * 0.58 }, { r * 0.93, long * 0.74 },
            { r * 0.8, long * 0.76 }, { r * 0.78, long * 0.82 }, { r * 0.7, long * 0.92 } }
        for _, q in ipairs(face) do points[#points + 1] = { r * q[1], long * q[2] } end
        local o = plan:point(p.s, root, p.z + root * p.up)
        skin.builder:framed({ o = o, x = side, y = HullSkin.cross(axis, side), z = axis }, function()
            -- What of it is in the rock is plain.
            skin:turn(points, { { row(1, "plain") }, { row(1, "plate", { tone = body.main }) }, plates(body, 60),
                plates(body, 40, Fitted.Hull), { row(1, "windows", { across = 1, lit = 0.8 }) },
                { row(1, "plate", { tone = body.main }) }, plates(body, 40), plates(body, 30, Fitted.Hull),
                { row(1, eye and "glass" or "plate", { across = 1 }) } }, { open = true, solid = true,
                    k = i == 1 and 30 or 20 })
            local ribs = i == 1 and 7 or 4
            -- From afar a rib is a strip.
            local section, how = Parts.HEX, { k = 7, cap = true }
            if skin.plainOnly then section, how = Parts.BOX, { k = 2, straight = true } end
            for k = 0, ribs - 1 do
                local a = k * 2 * pi / ribs + 0.3
                local cx, cy = cos(a), sin(a)
                skin:beam(function(t)
                    local q = r * (0.86 + 0.24 * sin(pi * min(1, t * 1.15) * 0.75))
                    local w = r * 0.075 * (1 - 0.6 * t)
                    return { o = { cx * q, cy * q, long * (0.05 + 0.86 * t) }, x = { -cy, cx, 0 }, y = { cx, cy, 0 },
                        w = w, h = w * 1.8 }
                end, 0, 1, section, { { row(1, "plain", { tone = Fitted.Hull }) } }, how)
            end
        end)
    end
end

-- A low bed, and out of it blades side by side, each roof slanting up to one end and its corner cut long.
function MASS.crystalline(body, lot)
    local d, rng = body.d, body.rng
    local bed = PAVING + lot.high * 0.24
    local list = { { s0 = lot.s0, s1 = lot.s1, deep = lot.deep, foot = PAVING - 0.1, top = bed, cut0 = lot.deep * 0.25,
        cut1 = lot.deep * 0.25, lean = 0.05, lip = 0.12 } }
    local n = max(1, floor((lot.s1 - lot.s0) / (1.7 + 0.6 * d.back) + 0.5))
    local wide, up = (lot.s1 - lot.s0) / n, rng:getUniform() < 0.5
    for i = 0, n - 1 do
        local high = lot.high * rng:getUniformRange(0.62, 1.05)
        local low = high * rng:getUniformRange(0.5, 0.68)
        local s0 = lot.s0 + wide * i + 0.05
        local deep = lot.deep * rng:getUniformRange(0.62, 0.86)
        local t = { s0 = s0, s1 = s0 + wide - 0.1, deep = deep, foot = bed - 0.08, top = bed + (up and low
            or high) * 0.8,
            top1 = bed + (up and high or low) * 0.8, lean = 0.06, lip = 0.07 }
        t.cut0, t.cut1 = up and wide * 0.42 or 0.08, up and 0.08 or wide * 0.42
        list[#list + 1] = t
    end
    list.blades = true
    return list
end

---A works on the lot `lot`: its tiers, what joins them and what stands on them.
local function works(body, spec, lot)
    local plan, skin = spec.plan, body.skin
    local fronts = FRONTS[lot.zone] or FRONTS.quarters
    local list = (MASS[body.form] or MASS.industrial)(body, lot)
    for i, t in ipairs(list) do
        local front = (i == 1 and fronts.low or fronts.high)(body)
        local over = list[i + 1]
        -- A roof under another tier is seen only before it.
        local roof = over and not list.blades and #list > 1 and { row(1, "plate", { tone = body.main, length = 40 }),
            row(0.6, "trench", { depth = 6 }), row(max(0.5, over.deep / max(t.deep - over.deep, 0.2)), "plain") }
            or roofOf(body, t.deep)
        local top1 = t.top1 or t.top
        local long = t.s1 - t.s0
        local function high(s) return t.top + (top1 - t.top) * (s - t.s0) / long end
        stretch(body, spec, { t.s0, t.s0 + t.cut0, t.deep - t.cut0, t.deep, t.top, high(t.s0 + t.cut0) }, t.foot,
            t.lean,
            t.lip, front, roof)
        stretch(body, spec, { t.s0 + t.cut0, t.s1 - t.cut1, t.deep, t.deep, high(t.s0 + t.cut0), high(t.s1 - t.cut1) },
            t.foot, t.lean, t.lip, front, roof)
        stretch(body, spec, { t.s1 - t.cut1, t.s1, t.deep, t.deep - t.cut1, high(t.s1 - t.cut1), top1 }, t.foot, t.lean,
            t.lip, front, roof)
        flank(body, spec, t.s0, -1, t.deep - t.cut0, t.top - t.lip * 0.5, t.foot, t.lean, front)
        flank(body, spec, t.s1, 1, t.deep - t.cut1, top1 - t.lip * 0.5, t.foot, t.lean, front)
    end
    if list.pods then podsOf(body, spec, lot, list.pods) end
    -- Buttresses up the front, from the floor over the tiers' edges.
    local first, last = list[1], list[#list]
    if not list.blades then
        local n = body.form == "ancient" and 2 or max(2, floor((first.s1 - first.s0) / body.d.bay + 0.5))
        for i = 0, n - 1 do
            local f = n > 1 and i / (n - 1) or 0.5
            local w = body.form == "ancient" and 0.34 or 0.13
            local s = first.s0 + first.cut0 + w + (first.s1 - first.cut1 - first.s0 - first.cut0 - 2 * w) * f
            local _, _, nx, ny = plan:at(s)
            local high = body.form == "ancient" and lot.high * 1.12 + PAVING or first.top + 0.1
            local wide = body.form == "ancient" and 0.55 or 0.2
            skin:beam(function(t)
                local p = plan:point(s, first.deep + first.lean * (1 - t) - wide * 0.35,
                    PAVING - 0.1 + (high - PAVING) * t)
                return { o = p, x = { -ny, nx, 0 }, y = { nx, ny, 0 }, w = w * (1 - 0.15 * t),
                    h = wide * (1 - 0.2 * t) }
            end, 0, 1, Parts.BLOCK, { plates(body, 40), { row(1, "plate", { tone = body.main, length = 44 }),
                row(body.form == "ancient" and 0.6 or 0.01, "windows", { across = 1 }), row(1, "plate",
                { tone = body.main, length = 44 }) } }, { k = body.form == "organic" and 5 or 2, cap = true,
                capTone = Fitted.Hull })
        end
    end
    -- What stands on its highest roof (on a bed of blades, before them), in a frame of its own.
    local t = list.blades and first or last
    local mid = (t.s0 + t.s1) / 2
    local _, _, nx, ny = plan:at(mid)
    local v0, v1 = 0, t.deep
    local o = plan:point(mid, (v0 + v1) / 2, t.top)
    skin.builder:framed({ o = o, x = { ny, -nx, 0 }, y = { nx, ny, 0 }, z = Z }, function()
        Crowns.build(body, lot, { long = (t.s1 - t.s0) / 2 - 0.3, wide = (v1 - v0) / 2 - 0.15, blades = list.blades,
            high = lot.high, deep = plan.deep })
    end)
    lot.top = t.top
end

---The paved floor: lanes along the cut, open round the way in.
local function paving(body, spec)
    local plan, skin, rng = spec.plan, body.skin, body.rng
    local gate, hole = plan.gate, spec.hole
    local y0 = -plan.W - spec.backs(0)
    local n = max(5, floor(2 * -y0 / 1.25 + 0.5))
    if n % 2 == 0 then n = n + 1 end
    local wide = 2 * -y0 / n
    for i = 0, n - 1 do
        local a, b = y0 + wide * i, y0 + wide * (i + 1)
        local mid = math.abs(i - (n - 1) / 2)
        -- How far the lane runs: to the outline, and a little into the rock.
        local y = min(math.abs(a), math.abs(b))
        local far = plan.L + spec.backs(0)
        local over = y - plan.b
        if over > 0 then
            local r = plan.rc + spec.backs(0)
            far = plan.a + math.sqrt(max(r * r - over * over, 0))
        end
        local kind = mid == 0 and { row(0.2, "plate", { length = 60 }), row(0.12, "line", { tone = Fitted.Window }),
            row(1, "plate", { tone = Fitted.Hull, length = 80 }), row(0.12, "line", { tone = Fitted.Window }),
            row(0.2, "plate", { length = 60 }) }
            or mid % 3 == 2 and { row(0.12, "plate", { length = 50 }), row(1, "trench", { depth = 9, each = 1100 }),
                row(0.12, "plate", { length = 50 }) }
            or mid % 3 == 1 and { row(1, "plate", { tone = Fitted.Hull, length = 64, width = 40 }) }
            or { row(1, "step", { tone = Fitted.Hull, length = 60, height = 4, run = 210 }) }
        local function lane(x0, x1)
            if x1 - x0 < 0.3 then return end
            skin:sweep(function(t)
                local x = x0 + (x1 - x0) * t
                return { { x, a, PAVING }, { x, b, PAVING } }
            end, 0, 1, { kind }, { k = 1, open = true, straight = true,
                about = function(t) return { x0 + (x1 - x0) * t, (a + b) / 2, -1 } end })
        end
        local far2 = y < hole and math.sqrt(hole * hole - y * y) or 0
        if far2 > 0 then
            lane(-far, gate.x - far2)
            lane(gate.x + far2, far)
        else
            lane(-far, far)
        end
    end
    -- An apron round the way in, over the lanes' ends, its edge lit.
    skin:turn({ { hole + 0.75, PAVING - 0.1 }, { hole + 0.7, PAVING + 0.12 }, { hole - 0.5, PAVING + 0.14 } },
        { { row(1, "ribs", { pitch = 18, depth = 3 }) }, { row(0.25, "plate", { tone = body.main, length = 40 }),
            row(0.14, "line", { tone = Fitted.Window }), row(0.7, "plate", { length = 60 }), row(0.4, "trench",
            { depth = 6 }) } }, { open = true, k = 56, c = { gate.x, 0, 0 }, from = { hole, PAVING - 1 } })
end

---The walls between the lots, lined up to `spec.lining` and buttressed, a coping along the top; a share left bare rock.
local function walls(body, spec)
    local plan, skin, rng = spec.plan, body.skin, body.rng
    local high = PAVING + spec.lining
    for _, q in ipairs(plan.walls) do
        local n = max(1, floor((q[2] - q[1]) / 5 + 0.5))
        for i = 0, n - 1 do
            local s0, s1 = q[1] + (q[2] - q[1]) * i / n - 0.15, q[1] + (q[2] - q[1]) * (i + 1) / n + 0.15
            if rng:getUniform() >= spec.bare then
                local top = high * (1 - 0.25 * body.rough * rng:getUniform())
                stretch(body, spec, { s0, s1, 0.32, 0.32, top, top }, PAVING - 0.1, 0.3, 0.06,
                    { row(0.35, "plate", { tone = body.main, length = 60 }), row(1, "ribs", { pitch = 34, depth = 9 }),
                        row(0.35, "plate", { tone = body.main, length = 60 }), row(0.12, "line",
                        { tone = Fitted.Accent }) }, { row(0.4, "plate", { tone = body.main, length = 50 }),
                        row(1, "trench", { depth = 6 }) })
                flank(body, spec, s0, -1, 0.32, top, PAVING - 0.1, 0.3, plates(body, 60))
                flank(body, spec, s1, 1, 0.32, top, PAVING - 0.1, 0.3, plates(body, 60))
                local m = max(1, floor((s1 - s0) / 1.9))
                for k = 0, m - 1 do
                    local s = s0 + (s1 - s0) * (k + 0.5) / m
                    local _, _, nx, ny = plan:at(s)
                    skin:beam(function(t)
                        return { o = plan:point(s, 0.55 * (1 - t) + 0.2, PAVING - 0.05 + (top - PAVING) * t * 1.04),
                            x = { -ny, nx, 0 }, y = { nx, ny, 0 }, w = 0.17, h = 0.42 * (1 - 0.55 * t) }
                    end, 0, 1, Parts.BLOCK, { plates(body, 40), { row(1, "plate", { tone = body.main,
                        length = 44 }) } },
                        { k = body.form == "organic" and 4 or 1, cap = true, capTone = Fitted.Hull })
                end
            end
        end
    end
end

---Pipes from one lot to the next round the walls between them.
local function mains(body, spec)
    local plan, skin, rng = spec.plan, body.skin, body.rng
    local lots = {}
    for _, lot in ipairs(plan.lots) do lots[#lots + 1] = lot end
    table.sort(lots, function(p, q) return p.s0 % plan.P < q.s0 % plan.P end)
    for i, lot in ipairs(lots) do
        local next = lots[i % #lots + 1]
        local s0, s1 = lot.s1 - 0.25, next.s0 + 0.25
        while s1 < s0 do s1 = s1 + plan.P end
        if #lots > 1 and s1 - s0 < 7 then
            local z = min(lot.high, next.high)
            local accent = rng:getInt(1, 5)
            for k = 1, rng:getInt(2, 3) do
                local r = rng:getUniformRange(0.09, 0.17)
                local h, v = PAVING + z * (0.3 + 0.2 * k), 0.75 + 0.1 * k
                skin:beam(function(t)
                    local s = s0 + (s1 - s0) * t
                    local _, _, nx, ny = plan:at(s)
                    return { o = plan:point(s, v, h), x = { nx, ny, 0 }, y = Z, w = r, h = r }
                end, 0, 1, Parts.ROUND, { { row(1, "plain", { tone = k == accent and Fitted.Accent or body.main }) } },
                    { k = max(2, math.ceil((s1 - s0) / 1.2)), straight = true })
            end
        end
    end
end

---Galleries over the floor from the works on one side to those across, clear of the ways of the ships.
local function crossings(body, spec)
    local plan, skin = spec.plan, body.skin
    local function reach(x, side)
        for _, lot in ipairs(plan.lots) do
            local a, b = plan:point(lot.s0, lot.deep, 0), plan:point(lot.s1, lot.deep, 0)
            if a[2] * side > 0 and b[2] * side > 0 and x > min(a[1], b[1]) + 0.6 and x < max(a[1], b[1]) - 0.6 then
                local t = (x - a[1]) / (b[1] - a[1])
                return a[2] + (b[2] - a[2]) * t, lot
            end
        end
    end
    local made, x = 0, -plan.L
    while x < plan.L and made < spec.crossings do
        x = x + 0.5
        local clear = math.abs(x - plan.gate.x) > plan.gate.r + 0.9
        for _, bay in ipairs(plan.bays) do clear = clear and math.abs(x - bay.x) > bay.r + 0.9 end
        local y0, low = reach(x, -1)
        local y1, high = reach(x, 1)
        if clear and y0 and y1 and y1 - y0 > 1 then
            local z = PAVING + min(low.high, high.high) * 0.55
            -- Its ends lie in the works on either side.
            y0, y1 = y0 - low.deep * 0.75, y1 + high.deep * 0.75
            skin:beam(function(t)
                return { o = { x, y0 + (y1 - y0) * t, z + (body.form == "organic" and 0.8 * sin(pi * t) or 0) },
                    x = { 1, 0, 0 }, y = Z, w = 0.42, h = 0.34 }
            end, 0, 1, Parts.SLAB, { { row(1, "windows", { across = 1 }) }, plates(body, 44), { row(1, "plate",
                { tone = body.main, length = 44 }), row(0.7, "trench", { depth = 5 }), row(1, "plate",
                { tone = body.main, length = 44 }) }, plates(body, 44) }, { k = body.form == "organic" and 14 or 4,
                    cap = true })
            made, x = made + 1, x + 5
        end
    end
end

---The pads under the bays, lit round.
local function pads(body, spec)
    local skin = body.skin
    for _, bay in ipairs(spec.plan.bays) do
        local r = bay.pad
        skin:turn({ { r + 0.25, PAVING - 0.1 }, { r, PAD }, { 0, PAD } }, { { row(1, "ribs",
            { pitch = 20, depth = 4 }) }, { row(0.12, "plate", { tone = Fitted.Accent, length = 30 }), row(0.07, "line",
            { tone = Fitted.Window }), row(0.4, "plate", { tone = body.main, length = 60 }), row(0.12, "trench",
            { depth = 6 }), row(0.5, "plate", { tone = Fitted.Hull, length = 60 }) } }, { open = true, solid = true,
            k = 48, c = { bay.x, bay.y, 0 } })
        for i = 0, 7 do
            local a = (i + 0.5) * pi / 4
            Base.lamp(body, { bay.x + cos(a) * (r + 0.05), bay.y + sin(a) * (r + 0.05), PAD + 0.07 }, Z, 0.07,
                Light.Green)
        end
    end
end

---Leaves out the guns whose deck something else of the works stands on or right over: a turret needs it bare.
local function bareGuns(body)
    local builder, kept = body.skin.builder, {}
    for _, slot in ipairs(body.slots) do
        local at, n, r = slot.at, slot.normal, slot.radius
        local bare = true
        for _, v in ipairs(builder.vertices) do
            local x, y, z = v[1] - at[1], v[2] - at[2], v[3] - at[3]
            local h = x * n[1] + y * n[2] + z * n[3]
            if h > r * 0.08 and h < r * 3 and x * x + y * y + z * z - h * h < r * r then
                bare = false
                break
            end
        end
        if bare then kept[#kept + 1] = slot end
    end
    body.slots = kept
end

---Gun towers against the bare walls, their heads near the rim, until the works has its guns.
local function towers(body, spec)
    local plan, skin, spans = spec.plan, body.skin, {}
    for _, q in ipairs(plan.walls) do spans[#spans + 1] = q end
    table.sort(spans, function(a, b)
        local x, y = a[2] - a[1], b[2] - b[1]
        return x > y or x == y and a[1] < b[1]
    end)
    for round = 1, 3 do
        for _, q in ipairs(spans) do
            if #body.slots >= spec.guns then return end
            local s = q[1] + (q[2] - q[1]) * ({ 0.5, 0.2, 0.8 })[round]
            local _, _, nx, ny = plan:at(s)
            local high = max(1.4, min(plan.deep, spec.ground(s)) + 0.5)
            local r = 0.42
            -- Its foot broad on the floor, its back in the rock all the way up.
            skin:beam(function(t)
                local back = spec.backs(PAVING + (high - PAVING) * t, s)
                local front = 1.15 - 0.35 * t
                return { o = plan:point(s, (front - back) / 2, PAVING - 0.1 + (high - PAVING - 0.2) * t),
                    x = { -ny, nx, 0 }, y = { nx, ny, 0 }, w = 0.62 - 0.12 * t, h = (front + back) / 2 }
            end, 0, 1, Parts.BLOCK, { { row(1, "plate", { tone = body.main, length = 50 }), row(0.5, "ribs",
                { pitch = 18, depth = 4 }), row(1, "plate", { tone = body.main, length = 50 }) } }, { k = 5, cap = true,
                capTone = Fitted.Hull })
            skin.builder:framed({ o = plan:point(s, 0.3, high - 0.35), x = { ny, -nx, 0 }, y = { nx, ny, 0 }, z = Z },
                function() Base.pad(body, 0, 0, 0, 0.35, r * 0.75) end)
        end
    end
end

---Builds the works of the cut `spec` into `body`, each lot by settings of its own (`draw`).
---@param body BaseBody
---@param spec CutSpec
---@param draw fun(): table<string, any>
function CutWorks.build(body, spec, draw)
    body.d = draw()
    paving(body, spec)
    walls(body, spec)
    local made = {}
    for i, lot in ipairs(spec.plan.lots) do
        -- A lot's twin is built by the same settings.
        made[i] = made[lot.twin] or draw()
        body.d = made[i]
        works(body, spec, lot)
    end
    mains(body, spec)
    crossings(body, spec)
    pads(body, spec)
    bareGuns(body)
    towers(body, spec)
    bareGuns(body)
end

return CutWorks
