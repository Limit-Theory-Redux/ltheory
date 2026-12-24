-- The entrances of asteroid bases (doc/script/asteroid-bases.md), as `StationKit` pieces: the bulkheads cut into a
-- cave's throat (`blastDoor`, `hangarSlot`, `headframe`). Requiring this file adds them to the kit.
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local StationKit = require("Shared.Generation.Hulls.StationKit")
local beam = HullForms.beam

---The box of the vertices the builder has past `first` and the sphere about it.
---@param builder HullBuilder
---@param first integer How many vertices it had before
---@return table|nil footprint {min = {x, y, z}, max = {x, y, z}, center = {x, y, z}, radius}
local function footprintSince(builder, first)
    local vs = builder.vertices
    if #vs <= first then return nil end
    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for i = first + 1, #vs do
        local v = vs[i]
        minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
        minY, maxY = math.min(minY, v[2]), math.max(maxY, v[2])
        minZ, maxZ = math.min(minZ, v[3]), math.max(maxZ, v[3])
    end
    local dx, dy, dz = maxX - minX, maxY - minY, maxZ - minZ
    return { min = { minX, minY, minZ }, max = { maxX, maxY, maxZ },
        center = { (minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2 },
        radius = math.sqrt(dx * dx + dy * dy + dz * dz) / 2 }
end

local function vsub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function vmadd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end
local function vlen(a) return math.sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
local function vnorm(a)
    local l = vlen(a)
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end

---A slot's outline in the plane of z = 0: a rectangle of half sizes `A` across and `B` up, turned `turn`
---round z, its corners cut by `cuts` (four, its quadrants' in turn): its points anticlockwise, and how
---far from the middle it is along any angle.
local function slotOf(A, B, turn, cuts)
    local c, s = math.cos(turn), math.sin(turn)
    local function rot(x, y) return { x * c - y * s, x * s + y * c, 0 } end
    local pts = {
        rot(A, B - cuts[1]), rot(A - cuts[1], B), rot(-(A - cuts[2]), B), rot(-A, B - cuts[2]),
        rot(-A, -(B - cuts[3])), rot(-(A - cuts[3]), -B), rot(A - cuts[4], -B), rot(A, -(B - cuts[4])),
    }
    local function at(a)
        local ca, sa = math.cos(a - turn), math.sin(a - turn)
        local q = ca >= 0 and (sa >= 0 and 1 or 4) or (sa >= 0 and 2 or 3)
        local ac, as = math.abs(ca), math.abs(sa)
        local t = (A + B - cuts[q]) / (ac + as)
        if ac > 1e-6 then t = math.min(t, A / ac) end
        if as > 1e-6 then t = math.min(t, B / as) end
        return t
    end
    return { points = pts, at = at, A = A, B = B, turn = turn, rot = rot }
end

---How far the throat's walls are along the angle `a` (`walls`: by the frame's rays, evenly round from
---angle 0, false where a ray met nothing), between the rays about it; nil when neither met them.
local function wallAt(walls, a)
    local n = #walls
    if n == 0 then return nil end
    local step = math.pi * 2 / n
    local f = (a % (math.pi * 2)) / step
    local i0 = math.floor(f) % n + 1
    local i1 = i0 % n + 1
    local t = f - math.floor(f)
    local w0, w1 = walls[i0], walls[i1]
    if w0 and w1 then return w0 + (w1 - w0) * t end
    return w0 or w1 or nil
end

---How far the throat's walls are along the angle `a` at a plate's front (`zf`), else at its back (`zb`):
---`m.wallAt`'s rays when it has them, else between the frame's rays (`m.walls`, at z = 0); nil when none
---is met.
local function wallOf(m, a, zf, zb)
    if m.wallAt then return m.wallAt(a, zf) or m.wallAt(a, zb) end
    return wallAt(m.walls or {}, a)
end

---An entrance's spec as seen from where it is cut into the rock, `m.sink` radii (`m.r`) back in the
---throat from its frame's middle, or from the mouth (`m.mouthZ`) where the frame stands out past it: its
---walls looked for that far back. Returns it and how far back that is (0 when not sunk).
local function cutIn(m)
    if (m.sink or 0) <= 0 then return m, 0 end
    local sink = m.r * m.sink + math.max(0, -(m.mouthZ or 0))
    local c = {}
    for k, v in pairs(m) do c[k] = v end
    local at = m.wallAt
    if at then c.wallAt = function(a, z) return at(a, z - sink) end end
    return c, sink
end

---A slot's outline drawn out toward the throat's rim: each corner and two points between it and the
---next pulled out a share `m.rim` of the way to just inside the walls (never in nearer the middle than
---the slot itself), unevenly as `m.rough` has it, so the outline follows the cave's rim, not a
---rectangle. The slot itself where it has no rim to follow.
local function rimmed(slot, m, rng)
    local rim, rough = m.rim or 0, m.rough or 0
    if rim <= 0 then return slot end
    local two = math.pi * 2
    local corners = {}
    for i, p in ipairs(slot.points) do corners[i] = math.atan2(p[2], p[1]) end
    local samples = {}
    for i = 1, #corners do
        local a0, a1 = corners[i], corners[i % #corners + 1]
        local d = (a1 - a0) % two
        for k = 0, 2 do samples[#samples + 1] = a0 + d * k / 3 end
    end
    local n, base = #samples, samples[1]
    local us, rs, pts = {}, {}, {}
    for i, a in ipairs(samples) do
        local own = slot.at(a)
        local rr = own
        local w = wallOf(m, a, 0, -m.th * 2)
        if w then
            local want = w - m.tr * 1.4
            if want > own then rr = own + (want - own) * rim end
        end
        rr = rr * (1 + rough * rng:getUniformRange(0, 0.06))
        us[i], rs[i] = (a - base) % two, rr
        pts[i] = { math.cos(a) * rr, math.sin(a) * rr, 0 }
    end
    local function at(a)
        local u = (a - base) % two
        for i = 1, n do
            local j = i % n + 1
            local u0, u1 = us[i], j == 1 and two or us[j]
            if u >= u0 and u <= u1 then
                local t = (u - u0) / math.max(u1 - u0, 1e-9)
                return rs[i] + (rs[j] - rs[i]) * t
            end
        end
        return rs[1]
    end
    return { points = pts, at = at, A = slot.A, B = slot.B, turn = slot.turn, rot = slot.rot }
end

---Moves the vertices built since `first` `sink` back along z (into the throat).
local function sinkSince(builder, first, sink)
    if sink <= 0 then return end
    local vs = builder.vertices
    for i = first + 1, #vs do vs[i][3] = vs[i][3] - sink end
end

---A grimed hull tag for one of a cut-in entrance's faces: `m.grime`, a little more or less face by face.
local function grimeTag(m, rng)
    return HullBuilder.grimed((m.grime or 0) * rng:getUniformRange(0.7, 1.15))
end

---The bulkhead an entrance is cut in (`blastDoor`, `hangarSlot`, `headframe`): a jamb of beams round the
---slot, and plates from it out to the throat's walls at their front faces (`m.wallAt`, else the frame's
---rays) and a little into them, so its face is flush with the rock (where no wall is near, no further out
---than about the way through's radius: struts reach the walls past that); a share
---`rough` of them are missing (girders show where they were), askew, patched in the accent or patched
---over with a smaller plate. `cut` (a den's, a hideout's): its jamb uneven, heavier on one side and
---broken in a place or two, no plate where no wall is met, its faces grimed (`m.grime`). Returns the jamb's half width and half depth.
local function bulkhead(self, ctx, m, slot, cut)
    local builder, rng = ctx.builder, ctx.rng
    local rough = m.rough or 0
    local jw, jd = m.tr * 0.9, m.th * 1.1
    local pts = slot.points
    if cut then
        -- Cut into the rock: one side of the jamb heavier than the rest, its beams uneven, a gap or two
        -- where a length of it is gone, its faces grimed.
        local heavy = rng:getUniformRange(0, math.pi * 2)
        local gaps, lastGap = 0, true
        for i = 1, #pts do
            local p, q = pts[i], pts[i % #pts + 1]
            local d = vnorm(vsub(q, p))
            local n = { d[2], -d[1], 0 }
            local lean = math.max(0, math.cos(math.atan2(p[2] + q[2], p[1] + q[1]) - heavy))
            local k = 1 + rough * (1.6 * lean * lean + rng:getUniformRange(-0.15, 0.25))
            local gap = not lastGap and gaps < 2 and rng:getUniform() < rough * 0.2
            lastGap = gap
            if gap then
                gaps = gaps + 1
            else
                local w = jw * k
                builder:tagged(grimeTag(m, rng), function()
                    beam(builder, vmadd(vmadd(p, n, w), d, -w), vmadd(vmadd(q, n, w), d, w), w, jd * k)
                end)
            end
        end
    else
        builder:tagged(builder.Tag.Hull, function()
            for i = 1, #pts do
                local p, q = pts[i], pts[i % #pts + 1]
                local d = vnorm(vsub(q, p))
                local n = { d[2], -d[1], 0 }
                beam(builder, vmadd(vmadd(p, n, jw), d, -jw), vmadd(vmadd(q, n, jw), d, jw), jw, jd)
            end
        end)
    end
    -- The plates: sectors of drawn widths round the slot.
    local count = rng:getInt(12, 17)
    local widths, total = {}, 0
    for i = 1, count do
        widths[i] = rng:getUniformRange(0.6, 1.4)
        total = total + widths[i]
    end
    local a = rng:getUniformRange(0, math.pi * 2)
    local embed = m.tr * 2
    for i = 1, count do
        local a0, a1 = a, a + widths[i] / total * math.pi * 2
        a = a1
        local seam = m.tr * 0.12 / (slot.B + jw * 2)
        local b0, b1 = a0 + seam, a1 - seam
        local i0, i1 = slot.at(b0) + jw * 1.8, slot.at(b1) + jw * 1.8
        local missing = rng:getUniform() < rough * 0.35
        local zf = m.th * (rng:getUniformRange(0.15, 0.55) + rough * rng:getUniformRange(0, 0.6))
        local zb = -m.th * rng:getUniformRange(1.8, 2.8)
        local w0, w1 = wallOf(m, b0, zf, zb), wallOf(m, b1, zf, zb)
        -- Each plate's outer end: a drawn reach, ragged from end to end and plate to plate, cut short
        -- where the rock is nearer (into which it runs), never out past a fraction of the mouth.
        local most = m.r * rng:getUniformRange(0.7, 1.1)
        local o0 = math.min(i0 + m.tr * rng:getUniformRange(1.5, 3.5 + rough * 1.5), i0 + most)
        local o1 = math.min(i1 + m.tr * rng:getUniformRange(1.5, 3.5 + rough * 1.5), i1 + most)
        if w0 then o0 = math.min(o0, w0 + embed) end
        if w1 then o1 = math.min(o1, w1 + embed) end
        -- Cut into the rock, a plate stands only where it has rock to stand in: none out over an open
        -- side of the mouth.
        if cut and not w0 and not w1 then o0, o1 = i0, i1 end
        local skew = rough * m.th * 0.45
        local tilt = { rng:getUniformRange(-skew, skew), rng:getUniformRange(-skew, skew) }
        local patch = rng:getUniform() < rough * 0.25
        local over = rng:getUniform() < rough * 0.45
        local from, to = rng:getUniformRange(0.1, 0.5), rng:getUniformRange(0.55, 0.95)
        if o0 > i0 + m.tr * 0.5 and o1 > i1 + m.tr * 0.5 then
            local function p(ang, rr, z) return { math.cos(ang) * rr, math.sin(ang) * rr, z } end
            if missing then
                -- Girders where the plate was: a rib down its middle and a brace across.
                local mid = (b0 + b1) * 0.5
                local im, om = (i0 + i1) * 0.5, (o0 + o1) * 0.5
                self:bar(builder, p(mid, im, zb * 0.5), p(mid, om, zb * 0.5), m.tr * 0.35)
                self:bar(builder, p(b0, im, zb * 0.5), p(b1, om, zb * 0.5), m.tr * 0.25)
            else
                local hull = cut and grimeTag(m, rng) or builder.Tag.Hull
                builder:tagged(patch and builder.Tag.Inlay or hull, function()
                    self:block(builder, {
                        p(b0, i0, zf + tilt[1]), p(b1, i1, zf + tilt[2]), p(b1, o1, zf - tilt[1]), p(b0, o0, zf - tilt[2]),
                        p(b0, i0, zb), p(b1, i1, zb), p(b1, o1, zb), p(b0, o0, zb),
                    })
                end)
                if over then
                    -- A smaller plate laid over it, across part of its length, off its edges.
                    local c0, c1 = b0 + (b1 - b0) * 0.12, b1 - (b1 - b0) * from * 0.3
                    local r0 = { i0 + (o0 - i0) * from, i1 + (o1 - i1) * from }
                    local r1 = { i0 + (o0 - i0) * to, i1 + (o1 - i1) * to }
                    local z0 = zf + math.abs(tilt[1]) + math.abs(tilt[2])
                    local z1 = z0 + m.th * 0.25
                    builder:tagged(patch and hull or builder.Tag.Inlay, function()
                        self:block(builder, { p(c0, r0[1], z1), p(c1, r0[2], z1), p(c1, r1[2], z1), p(c0, r1[1], z1),
                            p(c0, r0[1], z0 - m.th * 0.3), p(c1, r0[2], z0 - m.th * 0.3), p(c1, r1[2], z0 - m.th * 0.3),
                            p(c0, r1[1], z0 - m.th * 0.3) })
                    end)
                end
            end
        end
    end
    return jw, jd
end

---The lamps of an entrance: `m.lamps` of them in `m.lamp`'s pattern, at drawn places round the jamb (no
---two near), none evenly round it.
local function entranceLamps(self, ctx, m, slot, jw, jd)
    local builder, rng = ctx.builder, ctx.rng
    local taken = {}
    local h = m.tr * 0.22
    builder:tagged(builder.Tag.Light + (m.lamp or HullBuilder.Light.Steady), function()
        for _ = 1, m.lamps or 0 do
            local a
            for _ = 1, 8 do
                local try = rng:getUniformRange(0, math.pi * 2)
                local near = false
                for _, b in ipairs(taken) do
                    if math.abs(math.atan2(math.sin(try - b), math.cos(try - b))) < 0.6 then near = true end
                end
                if not near then a = try; break end
            end
            if a then
                taken[#taken + 1] = a
                local rr = slot.at(a) + jw * rng:getUniformRange(1, 3)
                self:cube(builder, math.cos(a) * rr, math.sin(a) * rr, jd + h, h)
            end
        end
    end)
end

---An entrance's struts out to the throat's walls (`m.struts`: each {angle, reach, z}) and its arms out
---to the berths outside it (`m.arms`: each {angle, reach, out}), each from the jamb round the slot (at z =
---`z0`, 0 by default), a lamp at each arm's end.
local function entranceArms(self, ctx, m, slot, jw, z0)
    local builder = ctx.builder
    z0 = z0 or 0
    for _, s in ipairs(m.struts or {}) do
        local c, sn = math.cos(s[1]), math.sin(s[1])
        local r0 = slot.at(s[1]) + jw
        if s[2] > r0 then
            self:strut(ctx, { c * r0, sn * r0, z0 }, { c * s[2], sn * s[2], s[3] or 0 }, math.min(m.tr, m.th) * 0.45)
        end
    end
    local light = math.min(m.tr, m.th) * 0.6
    for _, a in ipairs(m.arms or {}) do
        local c, sn = math.cos(a[1]), math.sin(a[1])
        local tip = { c * a[2], sn * a[2], a[3] }
        local r0 = slot.at(a[1]) + jw
        self:strut(ctx, { c * r0, sn * r0, z0 }, tip, math.min(m.tr, m.th) * 0.4)
        builder:tagged(builder.Tag.Light + (m.lamp or HullBuilder.Light.Steady), function()
            self:cube(builder, tip[1], tip[2], tip[3], light)
        end)
    end
end

---The shared inputs of an entrance (`blastDoor`, `hangarSlot`, `headframe`), built about a cave's throat
---along z (out of the cave toward +z), the frame's middle at z = 0:
---@class EntranceSpec
---@field r number The radius the way through needs (nothing of it nearer the axis than `r - tr / 2`)
---@field tr number The frame's section across
---@field th number The frame's section along z
---@field walls (number|false)[] How far the throat's walls are along the frame's rays, evenly round from
---angle 0 (false where one met nothing); empty for a frame on no walls
---@field wallAt fun(a: number, z: number): number|nil How far the walls are along the angle `a` at `z`
---(nil where none is near); the bulkhead's plates reach them. Optional: `walls` when nil
---@field struts table[] {angle, reach, z}: struts out to the walls
---@field arms table[] {angle, reach, out}: arms out to the berths outside it
---@field mouthZ number How far out along z the cave's mouth is
---@field lamp number Its lamps' pattern (`HullBuilder.Light`)
---@field lamps integer How many lamps round its slot
---@field rough number 0..1: how patched and broken it is
---@field grime number|nil 0..1: how grimed a cut-in entrance's faces are (`HullBuilder.grimed`)
---@field sink number|nil How far back in the throat a cut-in entrance sits, in `r`s (0 by default), from
---the frame's middle or from the mouth where the frame stands out past it
---@field rim number|nil 0..1: how far a cut-in entrance's slot outline follows the throat's rim

---A pirate den's blast door, cut into the rock: set back in the throat (`m.sink`), a narrow slot whose
---outline follows the throat's rim (`m.rim`) in an uneven, grimed bulkhead, two thick door leaves run
---in from pockets in it over the slot's sides (one shut further than the other), a heavy lintel broken
---in two (one half run back into the rock, the other sagging), a few dim lamps.
---@param m EntranceSpec
---@return table|nil footprint
function StationKit:blastDoor(ctx, m)
    local builder, rng = ctx.builder, ctx.rng
    local first = #builder.vertices
    local cut, sink = cutIn(m)
    local B = (m.r - m.tr * 0.5) * 1.04
    local A = m.r * rng:getUniformRange(1.25, 1.5)
    local cuts = {}
    for q = 1, 4 do cuts[q] = B * rng:getUniformRange(0.12, 0.5) end
    local slot = rimmed(slotOf(A, B, rng:getUniformRange(0, math.pi), cuts), cut, rng)
    local jw, jd = bulkhead(self, ctx, cut, slot, true)
    local rot, turn = slot.rot, slot.turn
    local function at(x, y, z)
        local p = rot(x, y)
        p[3] = z
        return p
    end
    -- The leaves: each run in the slot's plane from its pocket in the bulkhead (where most of it stays)
    -- over the slot's side, its leading edge clear of the tunnel; one shut nearly to it, one further open.
    local open = rng:getUniform() < 0.5 and -1 or 1
    local shut = m.r * 1.03
    for _, side in ipairs({ -1, 1 }) do
        local share = side == open and rng:getUniformRange(0.35, 0.85) or rng:getUniformRange(0, 0.2)
        local xi = side * (shut + (A - shut) * share)
        local pocket = math.max(A, slot.at(turn + (side < 0 and math.pi or 0))) + jw * 2
        local xo = side * (pocket + A * rng:getUniformRange(0.3, 0.45))
        local h = B * rng:getUniformRange(1.0, 1.1)
        local z1 = -jd * 0.15
        local z0 = z1 - m.th * rng:getUniformRange(0.7, 1.0)
        builder:tagged(grimeTag(cut, rng), function()
            self:block(builder, { at(xi, -h, z1), at(xo, -h, z1), at(xo, h, z1), at(xi, h, z1),
                at(xi, -h, z0), at(xo, -h, z0), at(xo, h, z0), at(xi, h, z0) })
            -- A heavy leading edge and ribs across the leaf's face.
            local e = m.th * 0.3
            beam(builder, at(xi + side * e, -h, z1), at(xi + side * e, h, z1), e, e)
            for k = -1, 1 do
                local y = k * h * 0.55
                beam(builder, at(xi, y, z1), at(xo, y, z1), m.th * 0.12, m.th * 0.12)
            end
        end)
    end
    -- The lintel, heavier than the jamb, broken in two: one half run on back into the rock past the
    -- slot, the other sagging at its broken end.
    local rough = m.rough or 0
    local y = slot.at(turn + math.pi * 0.5) + jw * 3
    local x0, x1 = -A - jw * 3, A + jw * 3
    local at0 = A * rng:getUniformRange(-0.45, 0.45)
    local gap = A * (0.06 + 0.12 * rough)
    local deep = rng:getUniform() < 0.5 and -1 or 1
    local drop = rough * jw * rng:getUniformRange(0.5, 2.0)
    for _, side in ipairs({ -1, 1 }) do
        local a, b = x0, at0 - gap * 0.5
        if side > 0 then a, b = at0 + gap * 0.5, x1 end
        local ya, yb, z = y, y, jd * 0.5
        if side == deep then
            z = -jd * 0.6
            if side < 0 then a = a - A * 0.3 else b = b + A * 0.3 end
        elseif side < 0 then
            yb = y - drop
        else
            ya = y - drop
        end
        builder:tagged(grimeTag(cut, rng), function()
            beam(builder, at(a, ya, z), at(b, yb, z), jw * 1.6, jd * 1.4)
        end)
    end
    entranceLamps(self, ctx, cut, slot, jw, jd)
    sinkSince(builder, first, sink)
    entranceArms(self, ctx, m, slot, jw, -sink)
    return footprintSince(builder, first)
end

---A smugglers' hangar door, cut into the rock: set back in the throat (`m.sink`), a wide, low slot whose
---outline follows the throat's rim (`m.rim`) in an uneven, grimed bulkhead of mismatched plates
---(patched, some missing), its door hauled up over it in sections hanging unevenly (one gone, as
---`m.rough` has it), containers stacked at its foot, a few dim lamps.
---@param m EntranceSpec
---@return table|nil footprint
function StationKit:hangarSlot(ctx, m)
    local builder, rng = ctx.builder, ctx.rng
    local first = #builder.vertices
    local cut, sink = cutIn(m)
    local B = (m.r - m.tr * 0.5) * 1.04
    local A = m.r * rng:getUniformRange(1.5, 1.9)
    local cuts = {}
    for q = 1, 4 do cuts[q] = B * rng:getUniformRange(0.05, 0.3) end
    local slot = rimmed(slotOf(A, B, rng:getUniformRange(0, math.pi), cuts), cut, rng)
    local jw, jd = bulkhead(self, ctx, cut, slot, true)
    local rot, turn = slot.rot, slot.turn
    local function at(x, y, z)
        local p = rot(x, y)
        p[3] = z
        return p
    end
    local rough = m.rough or 0
    -- The door, hauled up over the slot in sections side by side, each hanging a little lower or higher
    -- and askew; one section gone where it is rough enough.
    local y0 = slot.at(turn + math.pi * 0.5) + jw * 2.4
    local y1 = y0 + B * rng:getUniformRange(0.6, 0.9)
    local w = A * 0.92
    local z0 = jd * 0.8
    local z1 = z0 + m.th * 0.6
    local sections = rng:getInt(3, 4)
    local gone = rng:getUniform() < rough * 0.6 and rng:getInt(1, sections) or 0
    local ribs = rng:getInt(3, 5)
    for k = 1, sections do
        local xa = -w + 2 * w * (k - 1) / sections + m.tr * 0.1
        local xb = -w + 2 * w * k / sections - m.tr * 0.1
        local drop = rough * B * rng:getUniformRange(-0.15, 0.2)
        local sag = rough * B * rng:getUniformRange(-0.08, 0.08)
        local ya, yb = y0 + drop + sag, y0 + drop - sag
        if k ~= gone then
            builder:tagged(grimeTag(cut, rng), function()
                self:block(builder, { at(xa, ya, z1), at(xb, yb, z1), at(xb, y1, z1), at(xa, y1, z1),
                    at(xa, ya, z0), at(xb, yb, z0), at(xb, y1, z0), at(xa, y1, z0) })
                for r = 1, ribs do
                    local f = r / (ribs + 1)
                    beam(builder, at(xa, ya + (y1 - ya) * f, z1), at(xb, yb + (y1 - yb) * f, z1), m.th * 0.1, m.th * 0.1)
                end
            end)
        end
    end
    -- Containers stacked at the slot's foot, against the bulkhead: rows down from it, layers out from it.
    local cl = A * rng:getUniformRange(0.3, 0.42)
    local ch = cl * 0.36
    local yTop = -slot.at(turn - math.pi * 0.5) - jw * 2.4
    local x = -A * rng:getUniformRange(0.4, 1.0)
    local xEnd = A * rng:getUniformRange(0.4, 1.0)
    while x + cl * 2 <= xEnd do
        local layers = rng:getInt(1, 3)
        for k = 1, layers do
            local rows = rng:getInt(1, 2)
            for j = 1, rows do
                local cx = x + cl + rng:getUniformRange(-0.15, 0.15) * cl
                local c = at(cx, yTop - ch * (2 * j - 1), jd + ch * (2 * k - 1))
                local u, v = rot(1, 0), rot(0, 1)
                builder:tagged(rng:getUniform() < 0.45 and builder.Tag.Inlay or grimeTag(cut, rng), function()
                    self:orientedBox(builder, c, u, v, { 0, 0, 1 }, cl * 0.96, ch * 0.94, ch * 0.94)
                end)
            end
        end
        x = x + cl * 2 + rng:getUniformRange(0, 0.6) * cl
    end
    entranceLamps(self, ctx, cut, slot, jw, jd)
    sinkSince(builder, first, sink)
    entranceArms(self, ctx, m, slot, jw, -sink)
    return footprintSince(builder, first)
end

---A mine's headframe: a clean bulkhead with a wide slot, hazard stripes along its sill and lintel, and a
---lattice gantry rising from the bulkhead out of the mouth beside the slot, braced back to the rock, work
---lights on its tops, a conveyor gallery from it down into the rock.
---@param m EntranceSpec
---@return table|nil footprint
function StationKit:headframe(ctx, m)
    local builder, rng = ctx.builder, ctx.rng
    local first = #builder.vertices
    local B = (m.r - m.tr * 0.5) * 1.04
    local A = m.r * rng:getUniformRange(1.45, 1.8)
    local cut = B * rng:getUniformRange(0.18, 0.32)
    local slot = slotOf(A, B, rng:getUniformRange(0, math.pi), { cut, cut, cut, cut })
    local jw, jd = bulkhead(self, ctx, m, slot)
    local rot = slot.rot
    local function at(x, y, z)
        local p = rot(x, y)
        p[3] = z
        return p
    end
    local across, up = rot(1, 0), rot(0, 1)
    -- Stripes on the jamb's face along the sill and the lintel.
    local n = rng:getInt(9, 13)
    for _, side in ipairs({ -1, 1 }) do
        local y = side * (B + jw)
        self:stripes(builder, at(-(A - cut), y, jd), at(A - cut, y, jd), up, { 0, 0, 1 }, jw * 1.6, jd * 0.15, n)
    end
    -- The gantry: two lattice legs on the lintel's side, out past the mouth, a beam across their tops.
    local pw = m.tr * 0.75
    local yLeg = B + jw * 2 + pw * 1.5
    local xLeg = A * rng:getUniformRange(0.55, 0.75)
    local zTop = math.max(m.mouthZ or 0, 0) + m.r * rng:getUniformRange(1.3, 2.0)
    local tops = {}
    for _, side in ipairs({ -1, 1 }) do
        local foot, top = at(side * xLeg, yLeg, -m.th), at(side * xLeg, yLeg, zTop)
        self:lattice(ctx, foot, top, pw, pw * 0.16)
        -- A brace back to the bulkhead, further up the face.
        self:lattice(ctx, at(side * xLeg, yLeg + zTop * 0.75, -m.th), vmadd(top, { 0, 0, 1 }, -pw), pw * 0.6, pw * 0.12)
        tops[#tops + 1] = top
    end
    self:lattice(ctx, tops[1], tops[2], pw * 0.8, pw * 0.14)
    self:stripes(builder, vmadd(vmadd(tops[1], up, -pw * 0.8), across, pw), vmadd(vmadd(tops[2], up, -pw * 0.8), across, -pw),
        { 0, 0, 1 }, vmadd({ 0, 0, 0 }, up, -1), pw * 1.2, pw * 0.25, n + 4)
    -- Work lights on the tops, facing down the gantry into the mouth.
    builder:tagged(builder.Tag.Hull, function()
        for _, top in ipairs(tops) do
            self:orientedBox(builder, vmadd(top, { 0, 0, 1 }, pw * 1.6), across, up, { 0, 0, 1 }, pw * 1.4, pw * 0.6, pw * 0.6)
        end
    end)
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Work, function()
        for _, top in ipairs(tops) do
            for k = -1, 1 do
                local c = vmadd(vmadd(vmadd(top, { 0, 0, 1 }, pw * 1.6), across, k * pw * 0.9), up, -pw * 0.65)
                self:cube(builder, c[1], c[2], c[3], pw * 0.3)
            end
        end
    end)
    -- The conveyor: a gallery from the beam across down into the rock beyond the lintel.
    local cx = rng:getUniformRange(-0.4, 0.4) * xLeg
    builder:tagged(builder.Tag.Hull, function()
        beam(builder, at(cx, yLeg + pw, zTop - pw), at(cx * 1.5, yLeg + zTop * 1.4, -m.th * 2), pw * 0.7, pw * 0.5)
    end)
    entranceLamps(self, ctx, m, slot, jw, jd)
    entranceArms(self, ctx, m, slot, jw)
    return footprintSince(builder, first)
end

return StationKit
