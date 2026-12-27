local ScreenProjection = require("Shared.Helpers.ScreenProjection")

-- Design: doc/script/missions.md

---Judges a picture: whether a subject is in the frame, large enough, not hidden behind something, lit,
---and how good the shot is. Sizes and places are measured on the screen the picture is taken from
---(`ScreenProjection`, so through the Panini projection when it is on). Pure sums: what blocks a line of
---sight and how lit a thing is are asked of the shot, which `PhotoScene` makes from the world.
---
---A score is fill x clear x light, each 0 to 1; `fill` counts as 1 from the subject's `goodFill` of the
---picture up.
---@class PhotoJudge
local PhotoJudge = {}

---@class PhotoShot
---@field proj ScreenProjector The camera's projector over the window
---@field eye { x: number, y: number, z: number }
---@field forward { x: number, y: number, z: number } Unit
---@field crop { x: number, y: number, w: number, h: number } The part of the window the picture keeps, pixels
---@field blocked fun(x: number, y: number, z: number, body: any): boolean Whether something stands between
--- the eye and a point; `body` is the subject's own, which does not hide it
---@field lit fun(subject: PhotoSubject): number The share of the subject seen lit, 0 to 1

---@class PhotoSphere
---@field x number
---@field y number
---@field z number
---@field radius number
---@field body any|nil Its rigid body

---@class PhotoSubject
---@field shape "sphere"|"ships"
---@field sphere PhotoSphere|nil
---@field ships PhotoSphere[]|nil
---@field minFill number The least share of the picture it takes up
---@field goodFill number The share from which more adds nothing to the score
---@field selfLit boolean|nil It gives its own light
---@field minShips integer|nil Ships the picture must show ("ships")
---@field minShipSize number|nil A ship counts from this width, as a share of the picture's height
---@field outside boolean|nil It is no picture of it from inside it (a storm)

---@class PhotoVerdict
---@field ok boolean
---@field reason string|nil Why it failed, as the player reads it
---@field fill number The share of the picture the subject takes up
---@field clear number The share of the lines of sight to it that are open
---@field light number The share of it seen lit (1 for what gives its own light)
---@field score number 0 to 1, 0 for a failed shot
---@field shown integer|nil Ships the picture shows ("ships")
---@field framed integer|nil Ships in the frame, shown or not ("ships")
---@field ring { x: number, y: number, r: number }|nil Where the subject is on the screen (pixels), while
--- any of it is in the frame
---@field problem string|nil What failed, by name: "frame", "cut", "inside", "size", "clear", "light", for ships
--- "fewShips", "tinyShips", "hiddenShips" too
---@field checks PhotoCheck[]|nil Every check, in the order they decide, also those after the one that failed
---@field subject PhotoSubject|nil What was judged
---@field sunward { x: number, y: number, z: number }|nil The unit direction from the subject to the star it
--- is lit by
---@field eclipsed boolean|nil Another world stands between it and that star

---One thing a picture has to have.
---@class PhotoCheck
---@field id "outside"|"frame"|"size"|"clear"|"light"|"ships"|"wide"|"shown"
---@field ok boolean|nil nil while it is not told: the subject is not in the frame, or cut off by it
---@field value number|nil What the picture has: a share, or a count of ships
---@field need number|nil The least it has to have

-- Points round a subject's outline.
local RIM = 24
-- The share of the lines of sight that must be open, and of the lit side that must be seen.
PhotoJudge.minClear = 0.6
PhotoJudge.minLight = 0.25
-- A subject is in the frame with this share of its outline inside it, or covering this share of it.
local MIN_INSIDE, COVERS = 0.5, 0.3
-- Rays go to the middle of a subject and to four points this far out toward its outline.
local RAY_SPREAD = 0.7

local sin, cos, sqrt, asin = math.sin, math.cos, math.sqrt, math.asin

---The direction from the eye to a sphere's middle, two directions across it, its distance, and half the
---angle it spans (from inside it: nearly the whole half sphere ahead).
local function axes(shot, s)
    local e = shot.eye
    local nx, ny, nz = s.x - e.x, s.y - e.y, s.z - e.z
    local d = sqrt(nx * nx + ny * ny + nz * nz)
    if d <= 0 then return nil end
    nx, ny, nz = nx / d, ny / d, nz / d
    -- Across: any axis not along the line of sight does.
    local ax, ay, az = 0, 1, 0
    if ny > 0.9 or ny < -0.9 then ax, ay = 1, 0 end
    local ux, uy, uz = ay * nz - az * ny, az * nx - ax * nz, ax * ny - ay * nx
    local len = sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / len, uy / len, uz / len
    local vx, vy, vz = ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
    local half = asin(math.min(s.radius / d, 0.985))
    return nx, ny, nz, ux, uy, uz, vx, vy, vz, d, half
end

-- Outlines are made and clipped in these, made once.
local dirX, dirY, dirZ, ahead = {}, {}, {}, {}
local polyX, polyY, clipX, clipY = {}, {}, {}, {}

-- How far ahead of the eye a direction must point to land on the screen's plane.
local LEAST_AHEAD = 0.05

---The screen's polygon (into `polyX`, `polyY`) of the `RIM` directions in `dirX..`, cut to what lies
---ahead of the eye: what is behind it is not on the screen at all. Returns its corners' count.
local function project(shot)
    local p, e = shot.proj, shot.eye
    local ox, oy, oz = e.x - p.origin.x, e.y - p.origin.y, e.z - p.origin.z
    local n = 0
    local function add(dx, dy, dz)
        local px, py = ScreenProjection.relativeToScreen(p, ox + dx, oy + dy, oz + dz)
        if px then
            n = n + 1
            polyX[n], polyY[n] = px, py
        end
    end
    for i = 1, RIM do
        local j = i % RIM + 1
        local a, b = ahead[i] - LEAST_AHEAD, ahead[j] - LEAST_AHEAD
        if a >= 0 then add(dirX[i], dirY[i], dirZ[i]) end
        if (a > 0 and b < 0) or (a < 0 and b > 0) then
            local t = a / (a - b)
            add(dirX[i] + (dirX[j] - dirX[i]) * t, dirY[i] + (dirY[j] - dirY[i]) * t, dirZ[i] + (dirZ[j] - dirZ[i]) * t)
        end
    end
    return n
end

local function area(xs, ys, n)
    local sum = 0
    for i = 1, n do
        local j = i % n + 1
        sum = sum + xs[i] * ys[j] - xs[j] * ys[i]
    end
    return math.abs(sum) * 0.5
end

---One side of the frame: keeps what of the polygon lies where `sign * value <= sign * edge`.
local function clipEdge(xs, ys, n, outX, outY, vertical, edge, sign)
    local m = 0
    for i = 1, n do
        local j = i % n + 1
        local ax, ay, bx, by = xs[i], ys[i], xs[j], ys[j]
        local a = sign * ((vertical and ax or ay) - edge)
        local b = sign * ((vertical and bx or by) - edge)
        if a <= 0 then
            m = m + 1
            outX[m], outY[m] = ax, ay
        end
        if (a < 0 and b > 0) or (a > 0 and b < 0) then
            local t = a / (a - b)
            m = m + 1
            outX[m], outY[m] = ax + (bx - ax) * t, ay + (by - ay) * t
        end
    end
    return m
end

---A sphere on the screen: the area of its outline inside the frame and in all, pixels squared, its
---width (the outline's larger extent) and the outline's middle.
---@param shot PhotoShot
---@param s PhotoSphere
---@return number inside, number full, number width, number x, number y
function PhotoJudge.outline(shot, s)
    local nx, ny, nz, ux, uy, uz, vx, vy, vz, _, half = axes(shot, s)
    if not nx then return 0, 0, 0, 0, 0 end
    local c, sn = cos(half), sin(half)
    local f = shot.forward
    for i = 1, RIM do
        local a = (i - 1) / RIM * 2 * math.pi
        local ca, sa = cos(a) * sn, sin(a) * sn
        local dx, dy, dz = nx * c + ux * ca + vx * sa, ny * c + uy * ca + vy * sa, nz * c + uz * ca + vz * sa
        dirX[i], dirY[i], dirZ[i] = dx, dy, dz
        ahead[i] = dx * f.x + dy * f.y + dz * f.z
    end
    local n = project(shot)
    if n < 3 then return 0, 0, 0, 0, 0 end
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for i = 1, n do
        minX, maxX = math.min(minX, polyX[i]), math.max(maxX, polyX[i])
        minY, maxY = math.min(minY, polyY[i]), math.max(maxY, polyY[i])
    end
    local full = area(polyX, polyY, n)
    local r = shot.crop
    local m = clipEdge(polyX, polyY, n, clipX, clipY, true, r.x, -1)
    m = clipEdge(clipX, clipY, m, polyX, polyY, true, r.x + r.w, 1)
    m = clipEdge(polyX, polyY, m, clipX, clipY, false, r.y, -1)
    m = clipEdge(clipX, clipY, m, polyX, polyY, false, r.y + r.h, 1)
    return m >= 3 and area(polyX, polyY, m) or 0, full, math.max(maxX - minX, maxY - minY),
        (minX + maxX) * 0.5, (minY + maxY) * 0.5
end

---The share of the lines of sight to a sphere that nothing blocks: to its middle and four points round it.
---@param shot PhotoShot
---@param s PhotoSphere
---@return number
function PhotoJudge.clearShare(shot, s)
    local nx, ny, nz, ux, uy, uz, vx, vy, vz, d, half = axes(shot, s)
    if not nx then return 0 end
    local e = shot.eye
    local radius = math.min(s.radius, d * 0.985)
    local beta = half * RAY_SPREAD
    local open = 0
    for i = 0, 4 do
        local c, sn, a = 1, 0, (i - 1) * math.pi * 0.5
        if i > 0 then c, sn = cos(beta), sin(beta) end
        local dx = nx * c + (ux * cos(a) + vx * sin(a)) * sn
        local dy = ny * c + (uy * cos(a) + vy * sin(a)) * sn
        local dz = nz * c + (uz * cos(a) + vz * sin(a)) * sn
        -- Up to the subject's own surface, so the sight stops short of it.
        local along = d * c
        local under = radius * radius - d * d * (1 - c * c)
        local t = (along - sqrt(math.max(0, under))) * 0.999
        if not shot.blocked(e.x + dx * t, e.y + dy * t, e.z + dz * t, s.body) then open = open + 1 end
    end
    return open / 5
end

local function percent(f)
    local p = f * 100
    if p > 0 and p < 0.1 then return "under 0.1%" end
    return p >= 10 and string.format("%.0f%%", p) or string.format("%.1f%%", p)
end

local TOO_SMALL = "too small: %s of the picture, %s needed"

local function fail(verdict, problem, reason)
    verdict.ok, verdict.problem, verdict.reason, verdict.score = false, problem, reason, 0
    return verdict
end

local function check(verdict, id, ok, value, need)
    verdict.checks[#verdict.checks + 1] = { id = id, ok = ok, value = value, need = need }
end

local function pass(verdict, subject)
    verdict.ok = true
    verdict.score = math.min(1, verdict.fill / subject.goodFill) * verdict.clear * verdict.light
    return verdict
end

---@param shot PhotoShot
---@param subject PhotoSubject
---@return PhotoVerdict
local function judgeSphere(shot, subject)
    local verdict = { ok = false, fill = 0, clear = 0, light = 0, score = 0, checks = {}, subject = subject }
    local s = subject.sphere
    local e = shot.eye
    if subject.outside then
        local dx, dy, dz = s.x - e.x, s.y - e.y, s.z - e.z
        if dx * dx + dy * dy + dz * dz <= s.radius * s.radius then
            check(verdict, "outside", false)
            return fail(verdict, "inside", "you are inside it: stand off to take it in")
        end
        check(verdict, "outside", true)
    end
    local inside, full, width, x, y = PhotoJudge.outline(shot, s)
    local picture = shot.crop.w * shot.crop.h
    local seen = inside > 0
    local whole = seen and (inside >= MIN_INSIDE * full or inside >= COVERS * picture)
    local fill = math.min(1, inside / picture)
    local clear = seen and PhotoJudge.clearShare(shot, s) or 0
    local light = 1
    if not subject.selfLit then light, verdict.sunward, verdict.eclipsed = shot.lit(subject) end
    local large, open = fill >= subject.minFill, clear >= PhotoJudge.minClear - 1e-9
    local lit = light >= PhotoJudge.minLight
    check(verdict, "frame", whole)
    -- First the subject has to be in the frame: until then nothing is told of the rest.
    local sized, sighted, sunlit
    if whole then sized, sighted, sunlit = large, open, lit end
    check(verdict, "size", sized, fill, subject.minFill)
    check(verdict, "clear", sighted, clear, PhotoJudge.minClear)
    if not subject.selfLit then check(verdict, "light", sunlit, light, PhotoJudge.minLight) end

    if not seen then return fail(verdict, "frame", "not in the frame") end
    verdict.ring = { x = x, y = y, r = width * 0.5 }
    if not whole then return fail(verdict, "cut", "cut off by the frame's edge") end
    verdict.fill = fill
    if not large then
        return fail(verdict, "size", string.format(TOO_SMALL, percent(fill), percent(subject.minFill)))
    end
    verdict.clear = clear
    if not open then return fail(verdict, "clear", string.format("hidden: only %s in sight", percent(clear))) end
    verdict.light = light
    if not lit then
        local needed = percent(PhotoJudge.minLight)
        return fail(verdict, "light", string.format("in shadow: %s lit, %s needed", percent(light), needed))
    end
    return pass(verdict, subject)
end

---Whether a ship's middle is in the frame, and where on the screen.
---@return boolean inFrame, number|nil px, number|nil py
local function middleInFrame(shot, s)
    local e, f, o, crop = shot.eye, shot.forward, shot.proj.origin, shot.crop
    if (s.x - e.x) * f.x + (s.y - e.y) * f.y + (s.z - e.z) * f.z <= 0 then return false end
    local px, py = ScreenProjection.relativeToScreen(shot.proj, s.x - o.x, s.y - o.y, s.z - o.z)
    if not px then return false end
    return px >= crop.x and px <= crop.x + crop.w and py >= crop.y and py <= crop.y + crop.h, px, py
end

---The ring round the ships in the frame: half the diagonal of the box their middles span.
local function groupRing(shot, ships)
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, s in ipairs(ships) do
        local inFrame, px, py = middleInFrame(shot, s)
        if inFrame then
            minX, maxX = math.min(minX, px), math.max(maxX, px)
            minY, maxY = math.min(minY, py), math.max(maxY, py)
        end
    end
    if minX > maxX then return nil end
    local r = sqrt((maxX - minX) ^ 2 + (maxY - minY) ^ 2) * 0.5
    return { x = (minX + maxX) * 0.5, y = (minY + maxY) * 0.5, r = r }
end

---Where a judged subject is on the screen, seen as `shot` sees it: a verdict's `ring`, without judging again.
---@param shot PhotoShot Its projector, eye, forward and crop do
---@param subject PhotoSubject
---@return { x: number, y: number, r: number }|nil ring nil while none of it is in the frame
function PhotoJudge.ringOf(shot, subject)
    if subject.shape == "ships" then return groupRing(shot, subject.ships) end
    local inside, _, width, x, y = PhotoJudge.outline(shot, subject.sphere)
    return inside > 0 and { x = x, y = y, r = width * 0.5 } or nil
end

---A group of ships: those in the frame, wide enough and in sight are counted, and their outlines together
---are its share of the picture.
---@param shot PhotoShot
---@param subject PhotoSubject
---@return PhotoVerdict
local function judgeShips(shot, subject)
    local verdict = { ok = false, fill = 0, clear = 0, light = 1, score = 0, shown = 0, checks = {}, subject = subject }
    local crop, e = shot.crop, shot.eye
    local least = subject.minShipSize * crop.h
    local inFrame, wide, total = 0, 0, 0
    for _, s in ipairs(subject.ships) do
        if middleInFrame(shot, s) then
            inFrame = inFrame + 1
            local dx, dy, dz = s.x - e.x, s.y - e.y, s.z - e.z
            local inside, _, width = PhotoJudge.outline(shot, s)
            if width >= least then
                wide = wide + 1
                -- One line to its middle: a ship is small, and there are many of them.
                local d = sqrt(dx * dx + dy * dy + dz * dz)
                local t = math.max(0, 1 - s.radius / d) * 0.999
                if not shot.blocked(e.x + dx * t, e.y + dy * t, e.z + dz * t, s.body) then
                    verdict.shown = verdict.shown + 1
                    total = total + inside
                end
            end
        end
    end
    verdict.ring = groupRing(shot, subject.ships)
    verdict.fill = math.min(1, total / (crop.w * crop.h))
    verdict.framed = inFrame
    local need, large = subject.minShips, verdict.fill >= subject.minFill
    check(verdict, "ships", inFrame >= need, inFrame, need)
    check(verdict, "wide", wide >= need, wide, need)
    check(verdict, "shown", verdict.shown >= need, verdict.shown, need)
    check(verdict, "size", large, verdict.fill, subject.minFill)
    if inFrame < need then
        return fail(verdict, "fewShips",
            string.format("too few ships of the battle in the frame: %d of %d", inFrame, need))
    end
    if wide < need then
        return fail(verdict, "tinyShips", string.format("too small: %d of %d ships are more than dots", wide, need))
    end
    verdict.clear = verdict.shown / wide
    if verdict.shown < need then
        return fail(verdict, "hiddenShips", string.format("hidden: only %d of %d ships in sight", verdict.shown, need))
    end
    if not large then
        return fail(verdict, "size", string.format(TOO_SMALL, percent(verdict.fill), percent(subject.minFill)))
    end
    return pass(verdict, subject)
end

---@param shot PhotoShot
---@param subject PhotoSubject
---@return PhotoVerdict
function PhotoJudge.judge(shot, subject)
    if subject.shape == "ships" then return judgeShips(shot, subject) end
    return judgeSphere(shot, subject)
end

---The part of a `w` by `h` window a picture keeps under a letterbox of aspect `aspect` (0: all of it).
---@param w number
---@param h number
---@param aspect number
---@return { x: number, y: number, w: number, h: number }
function PhotoJudge.cropOf(w, h, aspect)
    if aspect and aspect > 0 then
        if aspect > w / h then
            local ch = w / aspect
            return { x = 0, y = (h - ch) * 0.5, w = w, h = ch }
        end
        local cw = h * aspect
        return { x = (w - cw) * 0.5, y = 0, w = cw, h = h }
    end
    return { x = 0, y = 0, w = w, h = h }
end

return PhotoJudge
