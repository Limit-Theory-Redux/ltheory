---@class (exact) DrawEx
---@field Arrow fun(p: Vec2f, n: Vec2f, color: Color)
---@field Circle fun(x: number, y: number, r: number, color: Color)
---@field Cross fun(x: number, y: number, r: number, color: Color)
---@field GetAlpha fun(): number
---@field Grid fun(x: number, y: number, sx: number, sy: number, c: Color)
---@field Hex fun(x: number, y: number, r: number, c: Color)
---@field Icon fun(icon: Tex2D|TexView, x: number, y: number, sx: number, sy: number, color: Color)
---@field IconSmooth fun(icon: Tex2D|TexView, x: number, y: number, sx: number, sy: number, color: Color)
---@field Line fun(x1: number, y1: number, x2: number, y2: number, color: Color, fade?: boolean)
---@field Meter fun(x: number, y: number, sx: number, sy: number, color: Color, spacing: number, total: integer, level: integer, overcharge?: boolean, overchargeColor?: Color, direction?: integer)
---@field MeterV fun(x: number, y: number, sx: number, sy: number, color: Color, spacing: number, total: integer, level: integer)
---@field Panel fun(x: number, y: number, sx: number, sy: number, color?: Color, innerAlpha?: number)
---@field PanelGlow fun(x: number, y: number, sx: number, sy: number, color: Color)
---@field Point fun(x: number, y: number, r: number, color: Color)
---@field PointGlow fun(x: number, y: number, r: number, color: Color)
---@field PushAlpha fun(a: number)
---@field PopAlpha fun()
---@field SimpleRect fun(x: number, y: number, sx: number, sy: number, color: Color)
---@field SimpleBorder fun(s: number, x: number, y: number, sx: number, sy: number, color: Color)
---@field SimpleLine fun(x1: number, y1: number, x2: number, y2: number, color: Color, width?: number)
---@field SimpleTri fun(x1: number, y1: number, x2: number, y2: number, x3: number, y3: number, color: Color)
---@field SimplePoint fun(x: number, y: number, size: number, color: Color)
---@field Rect fun(x: number, y: number, sx: number, sy: number, color: Color)
---@field RectOutline fun(x: number, y: number, sx: number, sy: number, color: Color)
---@field Ring fun(x: number, y: number, r: number, c: Color, glow?: boolean)
---@field RingDim fun(x: number, y: number, r: number, c: Color)
---@field Tri fun(x1: number, y1: number, x2: number, y2: number, x3: number, y3: number, color: Color)
---@field TriV fun(p1: Vec2f, p2: Vec2f, p3: Vec2f, color: Color)
---@field Wedge fun(x: number, y: number, r1: number, r2: number, to: number, tw: number, c: Color, a?: number)
---@field TextAdditive fun(font: string, text: string, size: number, x: number, y: number, sx: number, sy: number, cr: number, cg: number, cb: number, ca: number, alignX?: number, alignY?: number)
---@field TextAlpha fun(font: string, text: string, size: number, x: number, y: number, sx: number, sy: number, cr: number, cg: number, cb: number, ca: number, alignX?: number, alignY?: number)
---@field WrapText fun(font: string, text: string, size: number, maxW: number, maxLines?: integer): string[]
---@field TextWrapped fun(font: string, text: string, size: number, x: number, y: number, sx: number, sy: number, cr: number, cg: number, cb: number, ca: number, alignX?: number, alignY?: number, maxLines?: integer, lineSpacing?: number): integer
local DrawEx = {}

---@param pad number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@return number, number, number, number
local function padOffCenter(pad, x, y, sx, sy)
    return x - pad, y - pad, sx + 2 * pad, sy + 2 * pad
end

---@param pad number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@return number, number, number, number
local function padAndCenter(pad, x, y, sx, sy)
    return x - 0.5 * sx - pad, y - 0.5 * sy - pad, sx + 2 * pad, sy + 2 * pad
end

-- TODO : Push the paddings down as far as possible without clipping halos
local padBox = 32
local padLine = 64
local padPanel = 64
local padCircle = 64 -- the halo beyond the disc's radius
local padPoint = 32
local padRing = 256  -- 128 clips rings when zooming; 1024 doesn't clip at 3840x2160, but murders the frame rate
local padTri = 32
local padWedge = 32
local alphaStack = List()

-- The batcher copies the color at the call, so one scratch color serves every
-- primitive (no allocation per call).
local tmp = Color(0, 0, 0, 0)

--- `color` with its alpha scaled by the pushed alpha (and replaced by `a`, if given).
---@param color Color
---@param a? number
---@return Color
local function tint(color, a)
    tmp.r, tmp.g, tmp.b = color.r, color.g, color.b
    tmp.a = (a or color.a) * (alphaStack:last() or 1)
    return tmp
end

---@param p Vec2f
---@param n Vec2f
---@param color Color
function DrawEx.Arrow(p, n, color)
    local t = Vec2f(-n.y / 2, n.x / 2) -- divide by 2 to make directional arrow more clearly pointed
    DrawEx.TriV(p + n, p - n + t, p - n - t, color)
end

---@param x number
---@param y number
---@param r number
---@param color Color
function DrawEx.Circle(x, y, r, color)
    -- The quad spans the whole disc (2r) plus the halo pad, so no radius clips.
    local px, py, sx, sy = padAndCenter(padCircle, x, y, 2 * r, 2 * r)
    Imm.Shape(Shape.Circle, px, py, sx, sy, tint(color), r)
end

---@param x number
---@param y number
---@param r number
---@param color Color
function DrawEx.Cross(x, y, r, color)
    DrawEx.Line(x - r, y - r, x + r, y + r, color, false)
    DrawEx.Line(x - r, y + r, x + r, y - r, color, false)
end

function DrawEx.GetAlpha()
    return alphaStack:last() or 1
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param c Color
function DrawEx.Grid(x, y, sx, sy, c)
    x, y, sx, sy = padOffCenter(padPanel, x, y, sx, sy)
    Imm.Shape(Shape.Grid, x, y, sx, sy, tint(c))
end

---@param x number
---@param y number
---@param r number
---@param c Color
function DrawEx.Hex(x, y, r, c)
    local px, py, sx, sy = padAndCenter(padRing, x, y, r, r)
    Imm.Shape(Shape.Hex, px, py, sx, sy, tint(c), r)
end

---@param icon Tex2D|TexView
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.Icon(icon, x, y, sx, sy, color)
    x, y, sx, sy = padAndCenter(0, x, y, sx, sy)
    Imm.Icon(icon, Samplers.Point, x, y, sx, sy, tint(color))
end

--- An icon drawn smooth: sampled through its mip chain, for a texture drawn
--- smaller than its size
---@param icon Tex2D|TexView
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.IconSmooth(icon, x, y, sx, sy, color)
    Imm.Icon(icon, Samplers.LinearMipClamp, x - 0.5 * sx, y - 0.5 * sy, sx, sy, tint(color))
end

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param color Color
---@param fade? boolean
function DrawEx.Line(x1, y1, x2, y2, color, fade)
    Imm.LineGlow(x1, y1, x2, y2, tint(color), fade and true or false, padLine)
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
---@param spacing number
---@param total integer
---@param level integer
---@param overcharge? boolean
---@param overchargeColor? Color
---@param direction? integer
function DrawEx.Meter(x, y, sx, sy, color, spacing, total, level, overcharge, overchargeColor, direction)
    -- NOTE: There must be a more elegant way to do this, but brain will not brain today
    local filled = level
    if direction == -1 then
        filled = total - level
        for i = 1, total do
            if i <= filled then
                DrawEx.PanelGlow(x, y, sx, sy, color)
            else
                if overcharge and i == 1 then
                    DrawEx.Rect(x, y, sx, sy, overchargeColor or color)
                else
                    DrawEx.Rect(x, y, sx, sy, color)
                end
            end
            x = x + sx + spacing
        end
    else
        for i = 1, total do
            if i <= filled then
                if overcharge and i == total then
                    DrawEx.Rect(x, y, sx, sy, overchargeColor or color)
                else
                    DrawEx.Rect(x, y, sx, sy, color)
                end
            else
                DrawEx.PanelGlow(x, y, sx, sy, color)
            end
            x = x + sx + spacing
        end
    end
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
---@param spacing number
---@param total integer
---@param level integer
function DrawEx.MeterV(x, y, sx, sy, color, spacing, total, level)
    for i = 1, total do
        if i <= level then
            DrawEx.Rect(x, y, sx, sy, color)
        else
            DrawEx.PanelGlow(x, y, sx, sy, color)
        end
        y = y - (sy + spacing)
    end
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color? Color
---@param innerAlpha? number
function DrawEx.Panel(x, y, sx, sy, color, innerAlpha)
    color = color or Color(0.2, 0.2, 0.2, 1.0)
    innerAlpha = innerAlpha or 1
    local alpha = alphaStack:last() or 1
    x, y, sx, sy = padOffCenter(padPanel, x, y, sx, sy)
    -- bevel: the panel shader's own default (the old uniform was never set here)
    Imm.Shape(Shape.Panel, x, y, sx, sy, tint(color), innerAlpha * alpha, 0)
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.PanelGlow(x, y, sx, sy, color)
    x, y, sx, sy = padOffCenter(padPanel, x, y, sx, sy)
    Imm.Shape(Shape.PanelGlow, x, y, sx, sy, tint(color))
end

---@param x number
---@param y number
---@param r number
---@param color Color
function DrawEx.Point(x, y, r, color)
    local px, py, sx, sy = padAndCenter(padPoint, x, y, r, r)
    Imm.Shape(Shape.Point, px, py, sx, sy, tint(color))
end

---@param x number
---@param y number
---@param r number
---@param color Color
function DrawEx.PointGlow(x, y, r, color)
    local px, py, sx, sy = padAndCenter(padPoint, x, y, r, r)
    Imm.Shape(Shape.PointGlow, px, py, sx, sy, tint(color))
end

---@param a number
function DrawEx.PushAlpha(a)
    alphaStack:append(a * (alphaStack:last() or 1))
end

function DrawEx.PopAlpha()
    alphaStack:pop()
end

--- A solid, alpha-blended rectangle (no glow, unlike `DrawEx.Rect`).
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.SimpleRect(x, y, sx, sy, color)
    Imm.Rect(x, y, sx, sy, tint(color))
end

---@param s number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.SimpleBorder(s, x, y, sx, sy, color)
    Imm.Border(s, x, y, sx, sy, tint(color))
end

--- A solid line `width` pixels wide.
---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param color Color
---@param width? number
function DrawEx.SimpleLine(x1, y1, x2, y2, color, width)
    Imm.Line(x1, y1, x2, y2, tint(color), width or 1)
end

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param x3 number
---@param y3 number
---@param color Color
function DrawEx.SimpleTri(x1, y1, x2, y2, x3, y3, color)
    Imm.Tri(x1, y1, x2, y2, x3, y3, tint(color))
end

---@param x number
---@param y number
---@param size number
---@param color Color
function DrawEx.SimplePoint(x, y, size, color)
    Imm.Point(x, y, size, tint(color))
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.Rect(x, y, sx, sy, color)
    x, y, sx, sy = padOffCenter(padBox, x, y, sx, sy)
    Imm.Shape(Shape.Box, x, y, sx, sy, tint(color))
end

---@param x number
---@param y number
---@param sx number
---@param sy number
---@param color Color
function DrawEx.RectOutline(x, y, sx, sy, color)
    local p = 1.5
    local lx, rx = x, x + sx
    local ty, by = y, y + sy
    DrawEx.Line(lx + p, ty, rx - p, ty, color, false)
    DrawEx.Line(rx, ty + p, rx, by - p, color, false)
    DrawEx.Line(rx - p, by, lx + p, by, color, false)
    DrawEx.Line(lx, by - p, lx, ty + p, color, false)
end

---@param x number
---@param y number
---@param r number
---@param c Color
---@param glow? boolean
function DrawEx.Ring(x, y, r, c, glow)
    local px, py, sx, sy = padAndCenter(padRing, x, y, r, r)
    Imm.Shape(glow and Shape.RingGlow or Shape.Ring, px, py, sx, sy, tint(c), r)
end

---@param x number
---@param y number
---@param r number
---@param c Color
function DrawEx.RingDim(x, y, r, c)
    local px, py, sx, sy = padAndCenter(padRing, x, y, r, r)
    Imm.Shape(Shape.RingDim, px, py, sx, sy, tint(c), r)
end

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@param x3 number
---@param y3 number
---@param color Color
function DrawEx.Tri(x1, y1, x2, y2, x3, y3, color)
    Imm.TriGlow(x1, y1, x2, y2, x3, y3, tint(color), padTri)
end

---@param p1 Vec2f
---@param p2 Vec2f
---@param p3 Vec2f
---@param color Color
function DrawEx.TriV(p1, p2, p3, color)
    DrawEx.Tri(p1.x, p1.y, p2.x, p2.y, p3.x, p3.y, color)
end

---@param x number
---@param y number
---@param r1 number
---@param r2 number
---@param to number
---@param tw number
---@param c Color
---@param a? number
function DrawEx.Wedge(x, y, r1, r2, to, tw, c, a)
    local px, py, sx, sy = padAndCenter(padWedge, x, y, 2.0 * r2, 2.0 * r2)
    Imm.Shape(Shape.Wedge, px, py, sx, sy, tint(c, a), r1, r2, to, tw)
end

---@param font string
---@param text string
---@param size number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param cr number
---@param cg number
---@param cb number
---@param ca number
---@param alignX? number
---@param alignY? number
local function drawText(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY)
    local ax = alignX or 0.0
    local ay = alignY or 1.0
    local cachedFont = Cache.Font(font, size)
    local bound = cachedFont:getSize(text)
    tmp.r, tmp.g, tmp.b, tmp.a = cr, cg, cb, ca * (alphaStack:last() or 1)
    local tx = x + ax * (sx - bound.z) - bound.x
    local ty = y + ay * (sy - bound.w) + bound.w
    cachedFont:draw(text, tx, ty, tmp)
end

--- `Font:draw` always blended with alpha, whatever state surrounded it, so the
--- text of the "additive" HUD was never additive; this keeps its pixels.
---@param font string
---@param text string
---@param size number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param cr number
---@param cg number
---@param cb number
---@param ca number
---@param alignX? number
---@param alignY? number
function DrawEx.TextAdditive(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY)
    drawText(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY)
end

---@param font string
---@param text string
---@param size number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param cr number
---@param cg number
---@param cb number
---@param ca number
---@param alignX? number
---@param alignY? number
function DrawEx.TextAlpha(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY)
    drawText(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY)
end

---@param cachedFont Font
---@param text string
---@param maxW number
---@return string
local function fitText(cachedFont, text, maxW)
    if text == "" or maxW <= 0 then return "" end
    if cachedFont:getSize(text).z <= maxW then return text end
    -- Collect UTF-8 codepoint end byte indices so truncation never splits a multi-byte char
    ---@type integer[]
    local ends = {}
    local i, len = 1, #text
    while i <= len do
        local b = text:byte(i) or 0
        local step = b >= 240 and 4 or (b >= 224 and 3 or (b >= 192 and 2 or 1))
        i = math.min(len + 1, i + step)
        ends[#ends + 1] = i - 1
    end
    local best = 0
    local lo, hi = 1, #ends
    while lo <= hi do
        local mid = math.floor((lo + hi) * 0.5)
        local candidate = text:sub(1, ends[mid]) .. "…"
        if cachedFont:getSize(candidate).z <= maxW then
            best = mid
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    if best > 0 then
        return (text:sub(1, ends[best]):gsub("%s+$", "")) .. "…"
    elseif cachedFont:getSize("…").z <= maxW then
        return "…"
    else
        return ""
    end
end

---@param cachedFont Font
---@param text string
---@param maxW number
---@param maxLines? integer
---@return string[]
local function wrapLines(cachedFont, text, maxW, maxLines)
    if text == "" or maxW <= 0 or (maxLines and maxLines <= 0) then
        return {}
    end
    ---@type string[]
    local lines = {}
    local cur = ""
    for word in text:gmatch("%S+") do
        local candidate = cur == "" and word or (cur .. " " .. word)
        if cachedFont:getSize(candidate).z <= maxW then
            cur = candidate
        else
            if cur ~= "" then
                lines[#lines + 1] = cur
            end
            cur = fitText(cachedFont, word, maxW)
        end
    end
    if cur ~= "" then
        lines[#lines + 1] = cur
    end
    if maxLines and #lines > maxLines then
        ---@type string[]
        local kept = {}
        for i = 1, maxLines do
            kept[i] = lines[i]
        end
        local last = kept[maxLines]:gsub("…$", "")
        kept[maxLines] = fitText(cachedFont, last .. " " .. lines[maxLines + 1], maxW)
        lines = kept
    end
    return lines
end

--- Break `text` on word boundaries to fit `maxW` pixels using `Cache.Font(font, size):getSize`.
--- When `maxLines` is given and the text overflows, the final line is truncated with an ellipsis.
---@param font string
---@param text string
---@param size number
---@param maxW number
---@param maxLines? integer
---@return string[]
function DrawEx.WrapText(font, text, size, maxW, maxLines)
    if not text or text == "" then return {} end
    local cachedFont = Cache.Font(font, size)
    return wrapLines(cachedFont, text, maxW, maxLines)
end

--- Draw `text` word-wrapped inside `(x, y, sx, sy)` with optional `maxLines` ellipsis truncation.
---@param font string
---@param text string
---@param size number
---@param x number
---@param y number
---@param sx number
---@param sy number
---@param cr number
---@param cg number
---@param cb number
---@param ca number
---@param alignX? number
---@param alignY? number
---@param maxLines? integer
---@param lineSpacing? number
---@return integer
function DrawEx.TextWrapped(font, text, size, x, y, sx, sy, cr, cg, cb, ca, alignX, alignY, maxLines, lineSpacing)
    if not text or text == "" then return 0 end
    local ax = alignX or 0.0
    local ay = alignY or 1.0
    local cachedFont = Cache.Font(font, size)
    local lines = wrapLines(cachedFont, text, sx, maxLines)
    local count = #lines
    if count == 0 then return 0 end

    tmp.r, tmp.g, tmp.b, tmp.a = cr, cg, cb, ca * (alphaStack:last() or 1)
    if count == 1 then
        local bound = cachedFont:getSize(lines[1])
        local tx = x + ax * (sx - bound.z) - bound.x
        local ty = y + ay * (sy - bound.w) + bound.w
        cachedFont:draw(lines[1], tx, ty, tmp)
        return 1
    end

    local capH = cachedFont:getSize("Hg").w
    if capH <= 0 then
        capH = cachedFont:getSize(lines[1]).w
    end
    local lineStep = lineSpacing or cachedFont:getLineHeight()
    if lineStep <= 0 then
        lineStep = math.max(capH, math.ceil(size * 1.25))
    end
    local totalH = (count - 1) * lineStep + capH
    local startY = y + ay * (sy - totalH)
    for i = 1, count do
        local line = lines[i]
        local bound = cachedFont:getSize(line)
        local tx = x + ax * (sx - bound.z) - bound.x
        local ty = startY + (i - 1) * lineStep + capH
        cachedFont:draw(line, tx, ty, tmp)
    end
    return count
end

return DrawEx
