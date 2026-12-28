local DrawEx = require("UI.DrawEx")
local MapScroll = require("Modules.Map.MapScroll")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")

local C, F = MapStyle.Color, MapStyle.Font

---The big place of the News page: the picture, a story or a documentary under it, what it means for the player, and
---what they can do about it. The text is laid out once and kept until it or the size changes; the picture takes
---the room the text leaves. Text that needs more scrolls.
---@class NewsReader
local NewsReader = {}

-- Design pixels.
local PAD, HEAD, META, BODY, GAP = 28, 31, 14, 15, 9
local LEAST_PICTURE, MOST_PICTURE, LOOKING_BACK_PICTURE = 230, 510, 200
local FOOT, FOR_YOU = 62, 34
-- The share of the width a story takes beside what came before it.
local BESIDE = 0.63
local SCROLL = "newsReader"

---@class NewsText What the big place shows, whatever it is about
---@field key string Another one is another text
---@field stamp string Changes with what the text says of the time and the player
---@field head string
---@field paper string
---@field meta string Where and when
---@field open string The first paragraph
---@field paras string[]|nil The others, of a story
---@field chapters { title: string, paras: string[] }[]|nil A documentary's
---@field before { head: string, when: string }[]|nil What the story told before, the first one first, up to now
---@field forYou string|nil
---@field actions { title: string, look: table, action: fun() }[]

---@class NewsLine
---@field text string
---@field size number
---@field h number Pixels
---@field color Color
---@field face string
---@field title boolean|nil It stands over a chapter: never the last line of a column
---@field ends boolean|nil The last one of its paragraph

---@class NewsLayout
---@field head string[]
---@field lines NewsLine[]
---@field before { lines: string[], when: string, h: number }[]|nil
---@field columns integer
---@field colW number
---@field picture number The picture's height
---@field room number The text's height
---@field top number The text's place under the picture

---@type NewsLayout|nil
local laid = nil
local laidFor = ""

local function addPara(lines, text, size, lh, w, color, face)
    local k = MapStyle.scale
    for _, line in ipairs(MapStyle.wrap(text, face, size, w)) do
        lines[#lines + 1] = { text = line, size = size, h = lh * k, color = color, face = face }
    end
    lines[#lines].h, lines[#lines].ends = (lh + GAP) * k, true
end

---@param text NewsText
---@param w number
---@param h number
---@return NewsLayout
local function layOut(text, w, h)
    local k = MapStyle.scale
    local iw = w - 2 * PAD * k
    local out = { head = MapStyle.wrap(text.head, F.Semibold, HEAD, iw, 2), lines = {}, columns = text.chapters and 2 or 1 }
    out.top = (20 + 40 * #out.head + 30) * k
    local lines = out.lines
    local height, before = 0, 0
    if text.chapters then
        out.colW = math.floor((iw - 40 * k) * 0.5)
        out.open = MapStyle.wrap(text.open, F.Medium, 18, iw)
        out.top = out.top + (#out.open * 27 + 16) * k
        for _, chapter in ipairs(text.chapters) do
            lines[#lines + 1] = {
                text = chapter.title:upper(), size = 12, h = 26 * k, color = C.Ink3, face = F.Semibold, title = true,
            }
            for _, para in ipairs(chapter.paras) do addPara(lines, para, 14, 21, out.colW, C.Ink2, F.Regular) end
        end
    else
        out.colW = math.floor(iw * (text.before and BESIDE or 0.8))
        addPara(lines, text.open, 18, 27, out.colW, C.Ink, F.Medium)
        for _, para in ipairs(text.paras) do
            -- What somebody says stands out.
            addPara(lines, para, BODY, 24, out.colW, para:match("^“") and C.Ink or C.Ink2, F.Regular)
        end
    end
    for _, line in ipairs(lines) do height = height + line.h end
    if text.before then
        out.before = {}
        local bw = iw * (1 - BESIDE) - 64 * k
        for _, chapter in ipairs(text.before) do
            local wrapped = MapStyle.wrap(chapter.head, F.Medium, 14, bw, 2)
            local rowH = (#wrapped * 20 + 30) * k
            out.before[#out.before + 1] = { lines = wrapped, when = chapter.when, h = rowH }
            before = before + rowH
        end
        before = before + 26 * k
    end
    local foot = (FOOT + (text.forYou and not text.chapters and FOR_YOU or 0)) * k
    -- Two columns, each a little longer than half: a line doesn't break.
    local need = text.chapters and height * 0.5 + 60 * k or math.max(height, before)
    local least = (text.chapters and LOOKING_BACK_PICTURE or LEAST_PICTURE) * k
    out.picture = math.floor(math.max(least, math.min(MOST_PICTURE * k, h - out.top - need - foot)))
    out.room = h - out.picture - out.top - foot
    -- What came before may not fit as a whole: the latest does.
    while out.before and #out.before > 1 and before > out.room do before = before - table.remove(out.before, 1).h end
    return out
end

---The layout of a text in a box, made again when either changed.
---@param text NewsText
---@param w number
---@param h number
---@return NewsLayout
function NewsReader.layout(text, w, h)
    local key = string.format("%s|%d|%d|%.3f|%s", text.key, w, h, MapStyle.scale, text.stamp)
    if key ~= laidFor or not laid then
        if not laidFor:find(text.key .. "|", 1, true) then MapScroll.reset(SCROLL) end
        laid, laidFor = layOut(text, w, h), key
    end
    return laid
end

---@param lines NewsLine[]
local function drawLines(lines, first, last, x, y, w)
    for i = first, last do
        local line = lines[i]
        MapStyle.text(line.text, line.size, x, y, w, line.size * 1.4 * MapStyle.scale, line.color, 1, line.face)
        y = y + line.h
    end
end

---The first line of the second column. When all lines fit it is the paragraph nearest to half of them that leaves both
---columns inside `room`, else the first column is filled.
---@param lines NewsLine[]
---@return integer
local function columnBreak(lines, first, last, total, room)
    local used, best, off = 0, nil, nil
    for i = first, last do
        used = used + lines[i].h
        if used > room then return best or i > first + 1 and lines[i - 1].title and i - 1 or i end
        local d = math.abs(used - total * 0.5)
        if lines[i].ends and total - used <= room and (not off or d < off) then best, off = i + 1, d end
    end
    return best or last + 1
end

---The lines in one or two columns, those that fit; the wheel moves them when some do not.
---@param l NewsLayout
local function drawText(l, x, y, w)
    local k, lines = MapStyle.scale, l.lines
    local heights, tallest, total = {}, 0, 0
    for i, line in ipairs(lines) do
        heights[i], tallest, total = line.h, math.max(tallest, line.h), total + line.h
    end
    -- What two columns hold for sure: a line that doesn't fit the first one leaves a gap.
    local room = l.columns == 1 and l.room or 2 * l.room - 2 * tallest
    local first, count = MapScroll.window(SCROLL, heights, room)
    local last = first + count - 1
    if l.columns == 1 then
        drawLines(lines, first, last, x, y, l.colW)
    else
        local split = columnBreak(lines, first, last, count == #lines and total or math.huge, l.room)
        if split > first + 1 and lines[split - 1].title then split = split - 1 end
        drawLines(lines, first, split - 1, x, y, l.colW)
        drawLines(lines, split, last, x + l.colW + 40 * k, y, l.colW)
    end
    MapScroll.bar(SCROLL, x, y, w + 14 * k, l.room, first, count, #lines)
end

---What the story told before, a dot each on a line, the latest bright.
---@param l NewsLayout
local function drawBefore(l, x, y, w)
    local k = MapStyle.scale
    MapStyle.text("THE STORY SO FAR", 12, x, y, w, 18 * k, C.Ink3, 1, F.Semibold)
    y = y + 26 * k
    for i, chapter in ipairs(l.before) do
        local now = i == #l.before
        if not now then DrawEx.SimpleRect(x + 6 * k, y + 14 * k, math.max(1, k), chapter.h - 8 * k, MapStyle.color(C.Line2)) end
        DrawEx.SimplePoint(x + 6.5 * k, y + 9 * k, 8 * k, MapStyle.color(now and C.Cyan or C.Ink3))
        MapStyle.lines(chapter.lines, 14, x + 22 * k, y, w, 20 * k, now and C.Ink or C.Ink2, 1, now and F.Medium or F.Regular)
        MapStyle.text(chapter.when, 12, x + 22 * k, y + #chapter.lines * 20 * k, w, 18 * k, C.Ink3, 1, F.Regular)
        y = y + chapter.h
    end
end

---The panel under and round the picture, with the text.
---@param overlay MapOverlay
---@param text NewsText
function NewsReader.draw(overlay, text, x, y, w, h)
    local k = MapStyle.scale
    local l = NewsReader.layout(text, w, h)
    local ty = y + l.picture
    DrawEx.SimpleRect(x, ty, w, h - l.picture, MapStyle.color(C.Panel, 0.94))
    DrawEx.SimpleRect(x, ty, w, 1, MapStyle.color(C.Line))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(C.Line))
    local ix, iw = x + PAD * k, w - 2 * PAD * k
    MapStyle.lines(l.head, HEAD, ix, ty + 18 * k, iw, 40 * k, C.Ink, 1, F.Semibold)
    local my = ty + (18 + 40 * #l.head) * k
    MapStyle.text(text.paper, META, ix, my, iw, 20 * k, C.Ink2, 1, F.Semibold)
    if text.meta ~= "" then
        local pw = MapStyle.font(F.Semibold, META):getSize2(text.paper).x
        DrawEx.SimpleRect(ix + pw + 11 * k, my + 4 * k, 1, 12 * k, MapStyle.color(C.Ink3))
        MapStyle.text(text.meta, META, ix + pw + 23 * k, my, iw, 20 * k, C.Ink3, 1, F.Regular)
    end
    if l.open then MapStyle.lines(l.open, 18, ix, my + 32 * k, iw, 27 * k, C.Ink, 1, F.Medium) end
    drawText(l, ix, ty + l.top, iw)
    if l.before then
        local bx = ix + iw * BESIDE + 36 * k
        drawBefore(l, bx, ty + l.top, x + w - bx - PAD * k)
    end
    -- What it means for the player: over the buttons, beside them under a documentary.
    local by, bh = y + h - 50 * k, 28 * k
    local bx = ix
    for _, action in ipairs(text.actions) do
        local bw = math.floor(MapStyle.font(F.Medium, 12):getSize2(action.title).x + 26 * k)
        ScreenKit.button(overlay, bx, by, bw, bh, action.title, action.look, action.action, 12)
        bx = bx + bw + 8 * k
    end
    if text.forYou then
        local fx, fy = ix, by - 36 * k
        if text.chapters then fx, fy = bx + 10 * k, by end
        MapStyle.text("FOR YOU", 12, fx, fy, 80 * k, bh, C.Ink3, 1, F.Semibold)
        fx = fx + MapStyle.font(F.Semibold, 12):getSize2("FOR YOU").x + 14 * k
        MapStyle.text(MapStyle.fit(text.forYou, F.Medium, 15, x + w - PAD * k - fx), 15, fx, fy, w, bh, C.Cyan, 1, F.Medium)
    end
end

return NewsReader
