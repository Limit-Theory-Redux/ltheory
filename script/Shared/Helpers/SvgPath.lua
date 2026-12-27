--- Reads the filled paths of an SVG file as closed outlines of straight lines and circular arcs, for
--- code that draws a vector picture itself (`UI/VectorLogo`). It reads what such a picture is made of:
--- `<path>` elements with an id, their `d` (every path command but the smooth ones, S and T) and
--- `stroke-width`, under one `<g transform="translate(x,y)">`. Circular arcs stay arcs, in pieces of a
--- quarter turn at most; a Bezier curve becomes an arc where one fits it, else lines, neither further than
--- `tolerance` from the curve. Anything else in the file is an error or left out: it is no general SVG
--- reader.

local SvgPath = {}

---@class SvgEdge a line, or an arc of a quarter turn at most, of an outline
---@field x0 number
---@field y0 number
---@field x1 number
---@field y1 number
---@field cx number|nil an arc's centre
---@field cy number|nil
---@field r number|nil an arc's radius; nil for a line

---@class SvgOutline
---@field edges SvgEdge[] closed: each edge starts where the one before ends
---@field x0 number the bounds
---@field y0 number
---@field x1 number
---@field y1 number

---@class SvgShape
---@field id string
---@field stroke number the stroke's width
---@field strokeUnder boolean whether the stroke lies under the fill (`paint-order="stroke"`)
---@field outlines SvgOutline[]

---@class SvgDrawing
---@field width number the view box
---@field height number
---@field shapes SvgShape[] in the file's order

local sqrt, abs, pi = math.sqrt, math.abs, math.pi

-- How many numbers each command takes.
local ARGS = { m = 2, l = 2, h = 1, v = 1, c = 6, q = 4, a = 7, z = 0 }

---The commands of a path's `d`: { letter, numbers }.
local function commands(d)
    local list, pos = {}, 1
    while true do
        local from, to, letter = d:find("^[%s,]*(%a)", pos)
        if not from then break end
        pos = to + 1
        local command = { letter }
        while true do
            local _, stop, number = d:find("^[%s,]*([-+]?%d*%.?%d+)", pos)
            if not stop then break end
            local _, power, exponent = d:find("^([eE][-+]?%d+)", stop + 1)
            command[#command + 1] = tonumber(number .. (exponent or ""))
            pos = (power or stop) + 1
        end
        list[#list + 1] = command
    end
    assert(not d:find("%S", pos), "SvgPath: can't read the path at '" .. d:sub(pos, pos + 20) .. "'")
    return list
end

---The arc of an A command as centre and angles (SVG 1.1, F.6.5; circles only).
local function arcOf(x0, y0, r, large, sweep, x1, y1)
    local hx, hy = (x0 - x1) / 2, (y0 - y1) / 2
    local half = sqrt(hx * hx + hy * hy)
    r = math.max(r, half)
    local k = sqrt(math.max(0, r * r - half * half)) / math.max(half, 1e-12)
    if (large ~= 0) == (sweep ~= 0) then k = -k end
    local cx, cy = k * hy + (x0 + x1) / 2, -k * hx + (y0 + y1) / 2
    local from = math.atan2(y0 - cy, x0 - cx)
    local turn = math.atan2(y1 - cy, x1 - cx) - from
    if sweep ~= 0 and turn < 0 then turn = turn + 2 * pi end
    if sweep == 0 and turn > 0 then turn = turn - 2 * pi end
    return cx, cy, r, from, turn
end

---The centre and radius of the circle through three points; nil when they lie on a line.
local function circleThrough(ax, ay, bx, by, cx, cy)
    local ux, uy, vx, vy = bx - ax, by - ay, cx - ax, cy - ay
    local cross = 2 * (ux * vy - uy * vx)
    local u, v = ux * ux + uy * uy, vx * vx + vy * vy
    if abs(cross) < 1e-9 * (u + v) then return nil end
    local ox, oy = (vy * u - uy * v) / cross, (ux * v - vx * u) / cross
    return ax + ox, ay + oy, sqrt(ox * ox + oy * oy)
end

---The outlines of a path's `d`, moved by (`dx`, `dy`).
---@return SvgOutline[]
local function outlinesOf(d, dx, dy, tolerance)
    local outlines, edges = {}, nil
    local x, y, startX, startY = 0, 0, 0, 0

    local function add(x1, y1, cx, cy, r)
        if not r and x1 == x and y1 == y then return end
        edges[#edges + 1] = { x0 = x + dx, y0 = y + dy, x1 = x1 + dx, y1 = y1 + dy,
            cx = r and cx + dx, cy = r and cy + dy, r = r }
        x, y = x1, y1
    end

    -- A curve by its point at t, from t0 to t1: a line or an arc through its ends and middle where the
    -- curve stays by it, else its two halves.
    local curve
    function curve(at, t0, t1, depth)
        local x0, y0 = at(t0)
        local x1, y1 = at(t1)
        local mx, my = at((t0 + t1) / 2)
        local chord = sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
        if chord == 0 and depth > 0 then return end
        local cx, cy, r = circleThrough(x0, y0, mx, my, x1, y1)
        local flat = cx and chord * chord / (8 * r) or 0
        if flat < tolerance / 2 then cx = nil end
        local fits = true
        for i = 1, 7 do
            local px, py = at(t0 + (t1 - t0) * i / 8)
            local off
            if cx then
                off = abs(sqrt((px - cx) ^ 2 + (py - cy) ^ 2) - r)
            else
                off = abs((x1 - x0) * (py - y0) - (y1 - y0) * (px - x0)) / math.max(chord, 1e-12)
            end
            if off > tolerance then fits = false end
        end
        -- (an arc is a quarter turn at most, or a little over: a quarter circle's own curve)
        if depth < 8 and not (fits and (not cx or chord < 1.45 * r)) then
            curve(at, t0, (t0 + t1) / 2, depth + 1)
            curve(at, (t0 + t1) / 2, t1, depth + 1)
        elseif cx then
            add(x1, y1, cx, cy, r)
        else
            add(x1, y1)
        end
    end

    local run = {
        l = function(ox, oy, a) add(ox + a[1], oy + a[2]) end,
        h = function(ox, _, a) add(ox + a[1], y) end,
        v = function(_, oy, a) add(x, oy + a[1]) end,
        q = function(ox, oy, a)
            local x0, y0, bx, by, x1, y1 = x, y, ox + a[1], oy + a[2], ox + a[3], oy + a[4]
            curve(function(t)
                local u = 1 - t
                return u * u * x0 + 2 * u * t * bx + t * t * x1, u * u * y0 + 2 * u * t * by + t * t * y1
            end, 0, 1, 0)
        end,
        c = function(ox, oy, a)
            local x0, y0 = x, y
            local ax, ay, bx, by, x1, y1 = ox + a[1], oy + a[2], ox + a[3], oy + a[4], ox + a[5], oy + a[6]
            curve(function(t)
                local u = 1 - t
                local p, q, r, s = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
                return p * x0 + q * ax + r * bx + s * x1, p * y0 + q * ay + r * by + s * y1
            end, 0, 1, 0)
        end,
        a = function(ox, oy, a)
            assert(abs(a[1] - a[2]) < 1e-3 * a[1], "SvgPath: only circular arcs")
            local x1, y1 = ox + a[6], oy + a[7]
            local cx, cy, r, from, turn = arcOf(x, y, a[1], a[4], a[5], x1, y1)
            local n = math.max(1, math.ceil(abs(turn) / (pi / 2) - 1e-6))
            for i = 1, n - 1 do
                local angle = from + turn * i / n
                add(cx + r * math.cos(angle), cy + r * math.sin(angle), cx, cy, r)
            end
            add(x1, y1, cx, cy, r)
        end,
    }

    local function close()
        if edges and #edges > 0 then
            add(startX, startY)
            outlines[#outlines + 1] = { edges = edges }
        end
        edges = nil
    end

    for _, command in ipairs(commands(d)) do
        local letter = command[1]
        local kind = letter:lower()
        local relative = letter == kind
        local count = assert(ARGS[kind], "SvgPath: no command " .. letter)
        if kind == "z" then
            close()
            x, y = startX, startY
        else
            assert(#command > 1 and (#command - 1) % count == 0, "SvgPath: wrong number of values for " .. letter)
            for i = 2, #command, count do
                local a = {}
                for k = 1, count do a[k] = command[i + k - 1] end
                local ox, oy = relative and x or 0, relative and y or 0
                if kind == "m" and i == 2 then
                    close()
                    x, y = ox + a[1], oy + a[2]
                    startX, startY = x, y
                else
                    edges = edges or {}
                    -- More points after a move are lines.
                    run[kind == "m" and "l" or kind](ox, oy, a)
                end
            end
        end
    end
    close()

    for _, o in ipairs(outlines) do
        o.x0, o.y0, o.x1, o.y1 = math.huge, math.huge, -math.huge, -math.huge
        local function cover(px, py)
            o.x0, o.y0, o.x1, o.y1 = math.min(o.x0, px), math.min(o.y0, py), math.max(o.x1, px), math.max(o.y1, py)
        end
        for _, e in ipairs(o.edges) do
            cover(e.x1, e.y1)
            if e.r then
                -- Where the arc bulges past its ends.
                local mx, my = (e.x0 + e.x1) / 2 - e.cx, (e.y0 + e.y1) / 2 - e.cy
                local m = sqrt(mx * mx + my * my)
                local least = m * m / e.r
                for _, axis in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                    if axis[1] * mx + axis[2] * my >= least then
                        cover(e.cx + axis[1] * e.r, e.cy + axis[2] * e.r)
                    end
                end
            end
        end
    end
    return outlines
end

---@param path string the file
---@param tolerance number how far a line may lie from the curve it stands for, in the drawing's units
---@return SvgDrawing
function SvgPath.read(path, tolerance)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    local _, _, width, height = text:find('viewBox="%S+ %S+ (%S+) (%S+)"')
    assert(width, "SvgPath: " .. path .. " has no viewBox")
    local _, _, dx, dy = text:find('transform="translate%(([^,]+),([^)]+)%)"')
    local drawing = { width = tonumber(width), height = tonumber(height), shapes = {} }
    for element in text:gmatch("<path(.-)/>") do
        drawing.shapes[#drawing.shapes + 1] = {
            id = element:match('id="([^"]+)"'),
            stroke = tonumber(element:match('stroke%-width="([^"]+)"') or 0),
            strokeUnder = element:find('paint%-order="stroke') ~= nil,
            outlines = outlinesOf(element:match('%sd="([^"]+)"'), tonumber(dx) or 0, tonumber(dy) or 0, tolerance),
        }
    end
    return drawing
end

return SvgPath
