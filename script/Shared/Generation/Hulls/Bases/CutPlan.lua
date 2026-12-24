-- How the cut an asteroid base stands in is laid out, before anything of it is built: the way in at its floor, the
-- bays large ships lie in, and along its walls the lots its works stand on, each given to a zone of the base by what
-- that zone needs (the control over the way in, the plant on the largest lots, quarters far from it). A works backs
-- on the rock wall, faces the way in and is as deep as the ways of the ships leave it, so nothing of a base stands
-- by itself. Lengths are kit units about the middle of the cut's floor: x along it, y across, z out of the rock.
-- Design: doc/script/asteroid-bases.md

local cos, sin, pi, max, min, abs = math.cos, math.sin, math.pi, math.max, math.min, math.abs

---@class CutPlan
---@field L number Half its length
---@field W number Half its width
---@field rc number Its corners' radius
---@field deep number How far its floor lies under the ground
---@field P number The way round its walls' foot
---@field gate table {x, r}: the way in's middle along it, and its radius with its collar
---@field bays table[] {x, y, r}: where a large ship lies and how far round it stays clear
---@field lots CutLot[]
---@field walls number[][] {s0, s1}: the stretches of wall no lot stands before
---@overload fun(rng: RNG, rules: table, cut: table, gate: table, bays: table[]): CutPlan
local CutPlan = Class("CutPlan", function(self, rng, rules, cut, gate, bays)
    self.L, self.W, self.rc, self.deep = cut.long, cut.wide, min(cut.round, cut.long, cut.wide), cut.deep
    self.a, self.b = self.L - self.rc, self.W - self.rc
    self.P = 4 * self.a + 4 * self.b + 2 * pi * self.rc
    self.gate, self.bays, self.lots, self.walls = gate, bays, {}, {}
    self:divide(rng, rules)
    self:zone(rng, rules)
end)

---@class CutLot
---@field s0 number Its stretch of the wall's foot
---@field s1 number
---@field deep number How far it reaches from the wall
---@field near number How far its middle is from the way in
---@field mirrored CutLot|nil Its twin across the cut
---@field zone string What it is for (`cut.zones`)
---@field high number How high it stands

-- The least a lot reaches from the wall and runs along it.
local LEAST_DEEP, LEAST_LONG = 0.8, 2.0
-- A cut's corners tighter than this are left to the walls: a works does not bend round them. Those up to `ROUND` are
-- still tight for one.
local TIGHT, ROUND = 2.2, 4.0
-- How far a works on a bend reaches at the most, of the bend's radius, and the least it does: the rock rounds a tight
-- corner off, and a shallower one would stand in it.
local BEND, LEAST_BENT = 0.72, 1.4
-- How much further from its wall a lot may reach where the rock stands in its way.
local DEEPER = 1.4
-- How finely the room before the walls is measured.
local STEP = 0.35

---The foot of the wall `s` along it, anticlockwise from the middle of its far end (x = L), and the way in from it:
---x, y, nx, ny.
function CutPlan:at(s)
    s = s % self.P
    local a, b, rc = self.a, self.b, self.rc
    local quarter = rc * pi / 2
    if s < b then return self.L, s, -1, 0 end
    s = s - b
    if s < quarter then
        local t = s / rc
        return a + rc * cos(t), b + rc * sin(t), -cos(t), -sin(t)
    end
    s = s - quarter
    if s < 2 * a then return a - s, self.W, 0, -1 end
    s = s - 2 * a
    if s < quarter then
        local t = pi / 2 + s / rc
        return -a + rc * cos(t), b + rc * sin(t), -cos(t), -sin(t)
    end
    s = s - quarter
    if s < 2 * b then return -self.L, b - s, 1, 0 end
    s = s - 2 * b
    if s < quarter then
        local t = pi + s / rc
        return -a + rc * cos(t), -b + rc * sin(t), -cos(t), -sin(t)
    end
    s = s - quarter
    if s < 2 * a then return -a + s, -self.W, 0, 1 end
    s = s - 2 * a
    if s < quarter then
        local t = 1.5 * pi + s / rc
        return a + rc * cos(t), -b + rc * sin(t), -cos(t), -sin(t)
    end
    return self.L, -b + s - quarter, -1, 0
end

---The point `v` in from the wall at `s` along it, `z` up.
function CutPlan:point(s, v, z)
    local x, y, nx, ny = self:at(s)
    return { x + nx * v, y + ny * v, z }
end

---How far (x, y) lies outside the outline (inside: below 0).
function CutPlan:outside(x, y)
    local qx, qy = abs(x) - self.a, abs(y) - self.b
    return math.sqrt(max(qx, 0) ^ 2 + max(qy, 0) ^ 2) + min(max(qx, qy), 0) - self.rc
end

---Whether (x, y) is over a lot, or within `apart` of one.
local function taken(self, x, y, apart)
    for _, lot in ipairs(self.lots) do
        local n = max(2, math.ceil((lot.s1 - lot.s0) / 1.0))
        for i = 0, n do
            local px, py, nx, ny = self:at(lot.s0 + (lot.s1 - lot.s0) * i / n)
            -- Its strip here, from the wall to its front.
            local dx, dy = x - px, y - py
            local v = max(0, min(lot.deep, dx * nx + dy * ny))
            local ex, ey = dx - nx * v, dy - ny * v
            local half = i > 0 and i < n and (lot.s1 - lot.s0) / n * 0.5 or 0
            local along = max(0, abs(ex * ny - ey * nx) - half)
            local off = ex * nx + ey * ny
            if along * along + off * off < apart * apart then return true end
        end
    end
    return false
end

---How far in from the wall at `s` is free: of the way in, the bays, the lots there are and the middle of a round cut.
function CutPlan:room(s, most)
    local x, y, nx, ny = self:at(s)
    local gate, v = self.gate, 0
    -- On a bend, a works keeps clear of its middle.
    local bent = abs(nx) > 1e-6 and abs(ny) > 1e-6
    if bent then most = min(most, self.rc * (self.rc < ROUND and BEND or 0.55)) end
    while v < most do
        local px, py = x + nx * (v + STEP), y + ny * (v + STEP)
        if (px - gate.x) ^ 2 + py ^ 2 < gate.r ^ 2 then break end
        for _, bay in ipairs(self.bays) do
            if (px - bay.x) ^ 2 + (py - bay.y) ^ 2 < bay.r ^ 2 then return v end
        end
        if taken(self, px, py, 0.7) then break end
        v = v + STEP
    end
    return v
end

---Whether the wall at `s` is a tight bend.
local function tight(self, s)
    local _, _, nx, ny = self:at(s)
    return self.rc < ROUND and abs(nx) > 1e-6 and abs(ny) > 1e-6
end

---The least a lot at `s` reaches from the wall.
local function least(self, s) return tight(self, s) and LEAST_BENT or LEAST_DEEP end

---Lays lots along the wall from `from` to `to`.
local function along(self, rng, rules, from, to, evaluate)
    local s = from
    while to - s > LEAST_LONG do
        local long, deep = evaluate(rng, rules.lotLong), evaluate(rng, rules.lotDeep)
        if to - s - long < LEAST_LONG + 0.5 then long = to - s end
        -- As long as there is room before it, as deep as the least of it.
        local got, room, need = 0, max(deep, least(self, s)), least(self, s)
        deep = room
        while got < long do
            local on = s + min(got + STEP, long)
            local r = self:room(on, deep)
            if min(room, r) < max(need, least(self, on)) then break end
            need = max(need, least(self, on))
            -- A step in its front begins another lot.
            if got > LEAST_LONG and r < room * 0.62 then break end
            room, got = min(room, r), got + STEP
        end
        got = min(got, long)
        if got >= LEAST_LONG and room >= need and self:room(s, deep) >= need then
            self.lots[#self.lots + 1] = { s0 = s, s1 = s + got, deep = min(room, self:room(s, deep)) }
            s = s + got + evaluate(rng, rules.lotGap)
        else
            s = s + STEP
        end
    end
end

---Divides the walls into lots: a cut's short ends first, then its long sides; both sides alike where it is built even.
function CutPlan:divide(rng, rules)
    local evaluate = rules.evaluate
    local b, quarter, a = self.b, self.rc * pi / 2, self.a
    local even = evaluate(rng, rules.even)
    local half = self.P / 2
    if self.rc >= TIGHT then
        local turn = evaluate(rng, rules.lotGap) / 2
        if even then along(self, rng, rules, turn, half - turn, evaluate)
        else along(self, rng, rules, turn, self.P - turn, evaluate) end
    else
        local edge = 0.35
        local ends = { { half - b + edge, even and half - 0.3 or half + b - edge }, { even and 0.3 or -b + edge,
            b - edge } }
        local sides = { { b + quarter + edge, b + quarter + 2 * a - edge } }
        if not even then
            local s0 = 3 * b + 3 * quarter + 2 * a
            sides[2] = { s0 + edge, s0 + 2 * a - edge }
        end
        for _, list in ipairs({ ends, sides }) do
            for _, q in ipairs(list) do
                if q[2] - q[1] > LEAST_LONG then along(self, rng, rules, q[1], q[2], evaluate) end
            end
        end
    end
    if even then
        for i = 1, #self.lots do
            local lot = self.lots[i]
            self.lots[#self.lots + 1] = { s0 = self.P - lot.s1, s1 = self.P - lot.s0, deep = lot.deep, twin = i }
        end
    end
    self.even = even
    self:measure()
end

---Where each lot's middle is, how near the way in and how large, and the walls between them.
function CutPlan:measure()
    self.walls = {}
    for _, lot in ipairs(self.lots) do
        local p = self:point((lot.s0 + lot.s1) / 2, lot.deep / 2, 0)
        lot.x, lot.y = p[1], p[2]
        lot.near = math.sqrt((p[1] - self.gate.x) ^ 2 + p[2] ^ 2)
        lot.area = (lot.s1 - lot.s0) * lot.deep
    end
    -- The walls between them.
    local spans = {}
    for _, lot in ipairs(self.lots) do spans[#spans + 1] = { lot.s0 % self.P, lot.s0 % self.P + lot.s1 - lot.s0 } end
    table.sort(spans, function(p, q) return p[1] < q[1] end)
    if #spans == 0 then self.walls[1] = { 0, self.P } end
    for i, q in ipairs(spans) do
        local next = spans[i + 1] and spans[i + 1][1] or spans[1][1] + self.P
        if next - q[2] > 0.05 then self.walls[#self.walls + 1] = { q[2], next } end
    end
end

---Fits the lots on tight bends to the rock as it is: one that does not stand in it (`stands(lot)`) reaches further from
---its wall while there is room before it, and is left out where that does not help, unless it is the only one. Along a
---straight wall the rock is as it was dug.
---@param stands fun(lot: CutLot): boolean
function CutPlan:settle(stands)
    local all, kept, index = self.lots, {}, {}
    for i, lot in ipairs(all) do
        local deep, ok = lot.deep, not tight(self, (lot.s0 + lot.s1) / 2) or stands(lot)
        if not ok then
            self.lots = {}
            for k, other in ipairs(all) do if k ~= i then self.lots[#self.lots + 1] = other end end
            local room = deep + DEEPER
            for s = lot.s0, lot.s1 + STEP, STEP do room = min(room, self:room(min(s, lot.s1), deep + DEEPER)) end
            while not ok and lot.deep + STEP <= room do
                lot.deep = lot.deep + STEP
                ok = stands(lot)
            end
            if not ok then lot.deep = deep end
        end
        if ok then
            kept[#kept + 1], index[i] = lot, #kept + 1
            lot.twin = lot.twin and index[lot.twin]
        end
    end
    if #kept == 0 then kept[1], all[1].twin = all[1], nil end
    self.lots = kept
    self:measure()
end

---Gives each lot to a zone, in the zones' order: each takes, of the lots left, the one that suits it best by how large
---it is (`area`) and how near the way in (`near`), and those left over go to the zones that repeat. Twins are for the
---same thing.
function CutPlan:zone(rng, rules)
    local evaluate, free, largest, farthest = rules.evaluate, {}, 1e-6, 1e-6
    for _, lot in ipairs(self.lots) do
        if not lot.twin then free[#free + 1] = lot end
        largest, farthest = max(largest, lot.area), max(farthest, lot.near)
    end
    local function give(zone)
        local best, score
        for i, lot in ipairs(free) do
            local s = (zone.area or 0) * lot.area / largest - (zone.near or 0) * lot.near / farthest
                + 0.15 * rng:getUniform()
            if not score or s > score then best, score = i, s end
        end
        local lot = table.remove(free, best)
        lot.zone, lot.rules = zone.name, zone
        lot.high = self.deep * evaluate(rng, zone.high)
    end
    for _, zone in ipairs(rules.zones) do
        for _ = 1, evaluate(rng, zone.count) do if #free > 0 then give(zone) end end
    end
    local again = {}
    for _, zone in ipairs(rules.zones) do if zone.again then again[#again + 1] = zone end end
    while #free > 0 do give(again[rng:getInt(1, #again)]) end
    for _, lot in ipairs(self.lots) do
        local twin = self.lots[lot.twin]
        if twin then lot.zone, lot.rules, lot.high = twin.zone, twin.rules, twin.high end
    end
end

return CutPlan
