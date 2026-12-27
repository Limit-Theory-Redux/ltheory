local DrawEx = require("UI.DrawEx")
local MapOutliner = require("Modules.Map.MapOutliner")
local MapScroll = require("Modules.Map.MapScroll")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Words = require("Shared.News.Words")

local C, F, Icon = MapStyle.Color, MapStyle.Font, Style.Icon

---The News page's list: rows of any height one under the other, those that do not fit scrolled by the wheel.
---@class NewsRows
local NewsRows = {}

---@class NewsRow
---@field h number Pixels
---@field draw fun(x: number, y: number, w: number, h: number)
---@field action fun()|nil

-- Design pixels: where a row's text begins and what is free at its right.
local LEFT, RIGHT, PAD = 50, 18, 13
local SCROLL = "newsList"

-- What each kind of event looks like in the list and on the map; `Else` for the others.
local LOOKS = {
    war = { Icon.Crosshairs, C.DownInk }, loss = { Icon.Ban, C.DownInk }, person = { Icon.User, C.Ink2 },
    short = { Icon.Cubes, C.Warn }, haul = { Icon.Truck, C.Warn }, built = { Icon.Building, C.Ink2 },
    peace = { Icon.Handshake, C.UpInk }, realm = { Icon.Flag, C.Ink2 }, you = { Icon.Star, C.UpInk },
    ill = { Icon.Warning, C.Warn },
}
local LOOK_OF = {
    warDeclared = "war", strike = "war", battle = "war", conquest = "war", seizure = "war",
    stationLost = "loss", shipLost = "loss", extinction = "loss", collapse = "loss",
    assassination = "person", fallen = "person", coup = "person", succession = "person",
    shortage = "short", shortageOver = "short", convoy = "haul", robbery = "haul", built = "built", colony = "built",
    treaty = "peace", accord = "peace", deed = "you", goodDeed = "you", plague = "ill",
}

---@param event string
---@return string icon, Color color
function NewsRows.lookOf(event)
    local look = LOOKS[LOOK_OF[event] or "realm"]
    return look[1], look[2]
end

local function ground(x, y, w, h, selected, unread)
    local k = MapStyle.scale
    if selected then DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.HoloDim)) end
    if unread then DrawEx.SimpleRect(x, y, 3 * k, h, MapStyle.color(C.Cyan)) end
    DrawEx.SimpleRect(x, y + h - 1, w, 1, MapStyle.color(C.Line3))
end

---@class NewsStoryRow
---@field event string
---@field head string
---@field paper string
---@field meta string
---@field lead string|nil
---@field forYou string|nil
---@field read boolean

---A story: its headline, whose it is, where and when, how it begins, and what it means for the player.
---@param s NewsStoryRow
---@param w number The list's width
---@param selected fun(): boolean
---@param action fun()
---@return NewsRow
function NewsRows.story(s, w, selected, action)
    local k = MapStyle.scale
    local tw = w - (LEFT + RIGHT) * k
    local head = MapStyle.wrap(s.head, F.Semibold, 17, tw, 2)
    local lead = s.lead and MapStyle.wrap(s.lead, F.Regular, 14, tw, 2) or {}
    local you = s.forYou and MapStyle.wrap(s.forYou, F.Regular, 14, tw, 2) or {}
    local pw = MapStyle.font(F.Semibold, 13):getSize2(s.paper).x
    local icon, color = NewsRows.lookOf(s.event)
    return {
        h = math.floor((2 * PAD + #head * 24 + 22 + #lead * 21 + #you * 21 + (#lead + #you > 0 and 4 or 0)) * k),
        action = action,
        draw = function(x, y, _, h)
            ground(x, y, w, h, selected(), not s.read)
            local tx, ty = x + LEFT * k, y + PAD * k
            MapOutliner.icon(icon, 15, x + 14 * k, ty, 24 * k, 24 * k, color)
            MapStyle.lines(head, 17, tx, ty, tw, 24 * k, C.Ink, 1, F.Semibold)
            ty = ty + #head * 24 * k
            MapStyle.text(s.paper, 13, tx, ty, tw, 22 * k, C.Ink2, 1, F.Semibold)
            DrawEx.SimpleRect(tx + pw + 11 * k, ty + 5 * k, 1, 12 * k, MapStyle.color(C.Ink3))
            MapStyle.text(MapStyle.fit(s.meta, F.Regular, 13, tw - pw - 23 * k), 13, tx + pw + 23 * k, ty, tw, 22 * k, C.Ink3, 1,
                F.Regular)
            ty = ty + 26 * k
            MapStyle.lines(lead, 14, tx, ty, tw, 21 * k, C.Ink2, 1, F.Regular)
            MapStyle.lines(you, 14, tx, ty + #lead * 21 * k, tw, 21 * k, C.Cyan, 1, F.Regular)
        end,
    }
end

---A documentary: its title and whom it is about.
---@return NewsRow
function NewsRows.piece(title, about, read, w, selected, action)
    local k = MapStyle.scale
    local tw = w - (LEFT + RIGHT) * k
    return {
        h = math.floor(60 * k), action = action,
        draw = function(x, y, _, h)
            ground(x, y, w, h, selected(), not read)
            MapStyle.text(MapStyle.fit(title, F.Semibold, 15, tw), 15, x + LEFT * k, y + 8 * k, tw, 22 * k, C.Ink, 1, F.Semibold)
            MapStyle.text(MapStyle.fit(about, F.Regular, 13, tw), 13, x + LEFT * k, y + 30 * k, tw, 20 * k, C.Ink3, 1, F.Regular)
        end,
    }
end

---Something of the player's story: when, what it was, and where.
---@param e { when: string, icon: string, color: Color, head: string, meta: string }
---@param w number The list's width
---@param selected fun(): boolean
---@param action fun()
---@return NewsRow
function NewsRows.deed(e, w, selected, action)
    local k = MapStyle.scale
    local tx, tw = 140 * k, w - (140 + RIGHT) * k
    -- (A long story has hundreds: a line is measured once it shows.)
    local head, meta
    return {
        h = math.floor(72 * k), action = action,
        draw = function(x, y, _, h)
            head = head or MapStyle.fit(e.head, F.Semibold, 17, tw)
            meta = meta or MapStyle.fit(e.meta, F.Regular, 13, tw)
            ground(x, y, w, h, selected())
            MapStyle.text(e.when, 13, x + 18 * k, y + PAD * k, 80 * k, 24 * k, C.Ink3, 1, F.Number)
            MapOutliner.icon(e.icon, 15, x + 104 * k, y + PAD * k, 24 * k, 24 * k, e.color)
            MapStyle.text(head, 17, x + tx, y + PAD * k, tw, 24 * k, C.Ink, 1, F.Semibold)
            MapStyle.text(meta, 13, x + tx, y + (PAD + 24) * k, tw, 20 * k, C.Ink3, 1, F.Regular)
        end,
    }
end

---A heading over the rows after it; with `open` one that folds them away.
---@param title string
---@param n integer|string|nil How many there are, or what else stands beside it
---@param icon string|nil
---@param open boolean|nil
---@param action fun()|nil
---@return NewsRow
function NewsRows.heading(title, n, icon, open, action)
    local k = MapStyle.scale
    return {
        h = math.floor(34 * k), action = action,
        draw = function(x, y, w, h)
            DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Raise, action and ScreenKit.over(x, y, w, h) and 0.9 or 0.5))
            DrawEx.SimpleRect(x, y, w, 1, MapStyle.color(C.Line))
            icon = open ~= nil and (open and Icon.CaretDown or Icon.CaretRight) or icon
            if icon then MapOutliner.icon(icon, open ~= nil and 10 or 13, x + 12 * k, y, 24 * k, h, C.Ink3) end
            MapStyle.text(title, 13, x + 44 * k, y, w, h, C.Ink2, 1, F.Semibold)
            local tw = MapStyle.font(F.Semibold, 13):getSize2(title).x
            if n then MapStyle.text(tostring(n), 14, x + 44 * k + tw + 10 * k, y, w, h, C.Ink3, 1, F.Number) end
        end,
    }
end

---A dim line.
---@return NewsRow
function NewsRows.note(text)
    local k = MapStyle.scale
    return {
        h = math.floor(46 * k),
        draw = function(x, y, w, h) MapStyle.text(text, 14, x + LEFT * k, y, w, h, C.Ink3, 1, F.Italic) end,
    }
end

---A message the game gave the player.
---@param message { text: string, ago: number }
---@param w number The list's width
---@return NewsRow
function NewsRows.message(message, w)
    local k = MapStyle.scale
    local lines = MapStyle.wrap(message.text, F.Regular, 14, w - (LEFT + RIGHT + 92) * k)
    return {
        h = math.floor((#lines * 21 + 14) * k),
        draw = function(x, y, _, h)
            ground(x, y, w, h)
            MapStyle.text(Words.ago(message.ago), 12, x + LEFT * k, y + 7 * k, 90 * k, 21 * k, C.Ink3, 1, F.Number)
            MapStyle.lines(lines, 14, x + (LEFT + 92) * k, y + 7 * k, w, 21 * k, C.Ink, 1, F.Regular)
        end,
    }
end

local function drawRow(overlay, row, x, y, w)
    if row.action and ScreenKit.over(x, y, w, row.h) then DrawEx.SimpleRect(x, y, w, row.h, MapStyle.color(C.Line3)) end
    row.draw(x, y, w, row.h)
    if row.action then ScreenKit.hotspot(overlay, x, y, w, row.h, row.action) end
end

---Draws the rows in a box, `below` at its bottom: they always show.
---@param overlay MapOverlay
---@param rows NewsRow[]
---@param below NewsRow[]
function NewsRows.draw(overlay, rows, below, x, y, w, h)
    local by = y + h
    for i = #below, 1, -1 do
        by = by - below[i].h
        drawRow(overlay, below[i], x, by, w)
    end
    h = by - y
    local heights = {}
    for i, row in ipairs(rows) do heights[i] = row.h end
    local first, count = MapScroll.window(SCROLL, heights, h)
    local ry = y
    for i = first, first + count - 1 do
        drawRow(overlay, rows[i], x, ry, w)
        ry = ry + rows[i].h
    end
    MapScroll.bar(SCROLL, x, y, w, h, first, count, #rows)
end

---Shows the list from its first row again.
function NewsRows.reset() MapScroll.reset(SCROLL) end

return NewsRows
