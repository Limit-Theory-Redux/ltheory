local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local MapScroll = require("Modules.Map.MapScroll")
local OutlinerRows = require("Modules.Map.OutlinerRows")
local GameMenu = require("Modules.Map.GameMenu")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local CommandList = require("Modules.Player.Managers.CommandList")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

-- The Command screen's list (doc/script/map.md, "Command"), at its right: everything the player commands, in groups
-- that fold (`OutlinerRows`), narrow or, with its button, wide with a column a fact. Its rows are clicked, dragged and
-- right clicked: each goes into the overlay's buttons with its row (`row`), and the map's input does the rest
-- (`MapWings`). Drawn immediately in the docked screens' style.

local MapOutliner = {}

local C, F = MapStyle.Color, MapStyle.Font

local WIDTH, WIDE = 320, 810
local ROW_H, HEAD_H, CHIPS_H, COLUMNS_H = 23, 34, 32, 22
local SCROLL_ID = "outliner"

-- The wide list's columns: what they sort by, their names, and where they start and end (design pixels from the
-- list's left); numbers stand at the right of theirs.
local COLUMNS = {
    { key = "name", name = "NAME", x = 34, to = 236 },
    { key = "note", name = "DOING", x = 240, to = 422 },
    { key = "orders", name = "ORDERS", x = 426, to = 550 },
    { key = "hull", name = "HULL", x = 556, to = 606 },
    { key = "hold", name = "HOLD", x = 610, to = 656, right = true },
    { key = "distance", name = "AWAY", x = 660, to = 730, right = true },
    { key = "rate", name = "PER MIN", x = 734, to = 784, right = true },
}

---The list's width in pixels.
---@return number
function MapOutliner.width()
    return math.floor((CommandList.expanded and WIDE or WIDTH) * MapStyle.scale)
end

---The rows now (`OutlinerRows.build`), made again when what they are made of changed.
---@param overlay MapOverlay
---@return OutlinerModel
function MapOutliner.model(overlay)
    local list = overlay.list
    local view = overlay.view
    local typing = view.typing
    local find = typing and typing.kind == "find" and typing.text or nil
    local dragging = view.drag and view.drag.ships or nil
    local assets = PlayerAssets:list()
    if not list.model or list.assets ~= assets or CommandList:takeChange() or list.find ~= find
        or list.dragging ~= dragging then
        local r, mp = MapScroll.rect(SCROLL_ID), Input:mouse():position()
        local still = r ~= nil and mp.x >= r[1] and mp.x <= r[1] + r[3] and mp.y >= r[2] and mp.y <= r[2] + r[4]
        list.assets, list.find, list.dragging = assets, find, dragging
        list.model = OutlinerRows.build({ filter = list.filter, find = find, dragging = dragging,
            wing = view.drag and view.drag.wing, still = still,
            wide = CommandList.expanded })
    end
    return list.model
end

---Shows only the rows that need the player, only the idle ships, or all (nil).
---@param overlay MapOverlay
---@param filter string|nil "needs" or "idle"
function MapOutliner.setFilter(overlay, filter)
    overlay.list.filter = filter
    CommandList.changed = true
    MapScroll.reset(SCROLL_ID)
end

local function over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

local function push(overlay, x, y, w, h, action)
    local b = { x = x, y = y, w = w, h = h, action = action }
    overlay.ui.buttons[#overlay.ui.buttons + 1] = b
    return b
end

---@param overlay MapOverlay
local function button(overlay, x, y, w, h, title, look, action, size)
    MapStyle.button(x, y, w, h, title, look, over(x, y, w, h), size or 11)
    return push(overlay, x, y, w, h, action)
end

---An icon centred in a box.
local function icon(glyph, size, x, y, w, h, c, alpha)
    MapStyle.text(glyph, size, x, y, w, h, c, alpha, F.Icon, 0.5)
end
MapOutliner.icon = icon

---A bar `w` wide in the middle of a row `h` high, filled to `share` (0 to 1).
local function bar(x, y, w, h, share, c)
    local k = MapStyle.scale
    local bh = math.max(2, math.floor(3 * k))
    DrawEx.SimpleRect(x, y + (h - bh) * 0.5, w, bh, MapStyle.color(C.Line))
    DrawEx.SimpleRect(x, y + (h - bh) * 0.5, w * share, bh, MapStyle.color(c))
end
MapOutliner.bar = bar

---A wing's number in its box.
function MapOutliner.number(n, x, y, h, c)
    local k = MapStyle.scale
    local s = math.floor(16 * k)
    local by = y + math.floor((h - s) * 0.5)
    DrawEx.SimpleBorder(1, x, by, s, s, MapStyle.color(C.Ink3))
    MapStyle.text(tostring(n), 11, x, by, s, s, c or C.Ink, 1, F.Number, 0.5)
end

---Whether a row stands for what is picked now.
---@param view MapView
---@param row OutlinerRow
---@return boolean
local function pickedNow(view, row)
    local pick = view:listPick()
    if pick then
        if pick.key == row.key then return true end
        return pick.kind == "wing" and row.kind == "ship" and row.parent == pick.wing and PlayerFleet:isPicked(row.entity)
    end
    if row.kind == "ship" and PlayerFleet:commands(row.entity) and #PlayerFleet.selection.ids > 0 then
        return PlayerFleet:isPicked(row.entity)
    end
    -- A wing whose ships are all picked, with others or one by one.
    if row.kind == "wing" and #row.ships > 0 then
        for _, ship in ipairs(row.ships) do if not PlayerFleet:isPicked(ship) then return false end end
        return true
    end
    local s = view.selected and view.selected.entry
    return s ~= nil and row.entity ~= nil and row.kind ~= "wing" and s.entity ~= nil and s.entity.id == row.entity.id
end

---The field a name is typed into.
local function field(view, x, y, w, h, text)
    local k = MapStyle.scale
    local accent = GameMenu.accent()
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Void))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(accent))
    if view.typing.fresh and #text > 0 then
        local tw = MapStyle.font(F.Medium, 12):getSize2(text).x
        DrawEx.SimpleRect(x + 5 * k, y + 2 * k, math.min(tw + 4 * k, w - 8 * k), h - 4 * k, MapStyle.color(accent, 0.3))
    end
    local caret = math.floor(view.time * 2) % 2 == 0 and "|" or ""
    MapStyle.text(text .. caret, 12, x + 7 * k, y, w - 10 * k, h, C.Ink, 1, F.Medium)
end

---@param rate number
---@return Color
local function rateColor(rate) return rate < 0 and C.DownInk or C.UpInk end

---@param overlay MapOverlay
---@param row OutlinerRow
local function drawGroup(overlay, row, x, y, w, h)
    local k = MapStyle.scale
    local hot = over(x, y, w, h)
    DrawEx.SimpleRect(x + 1, y, w - 2, h - 1, MapStyle.color(hot and C.Raise or C.PanelHi))
    icon(row.folded and Style.Icon.CaretRight or Style.Icon.CaretDown, 10, x + 6 * k, y, 16 * k, h, C.Ink3)
    local title = row.name:upper()
    MapStyle.text(title, 11, x + 26 * k, y, w, h, C.Ink2, 1, F.Semibold)
    local tw = MapStyle.font(F.Semibold, 11):getSize2(title).x
    MapStyle.text(tostring(row.count), 11, x + 34 * k + tw, y, w, h, C.Ink3, 1, F.Number)
    local right = x + w - 12 * k
    if row.sign then
        icon(row.sign.icon, 11, right - 14 * k, y, 14 * k, h, row.sign.color)
        right = right - 22 * k
        if row.folded then
            MapStyle.text(row.sign.word, 12, x, y, right - x, h, row.sign.color, 1, F.Regular, 1)
        end
    elseif row.rate and not CommandList.expanded then
        MapStyle.text(OutlinerRows.perMinute(row.rate), 11, x, y, right - x, h, rateColor(row.rate), 1, F.Number, 1)
    end
end

---What a row says in the wide list's columns.
---@param row OutlinerRow
local function drawColumns(row, x, y, h, nameX, tone)
    local k = MapStyle.scale
    for _, col in ipairs(COLUMNS) do
        local cx, cw = x + col.x * k, (col.to - col.x) * k
        if col.key == "name" then
            local text = OutlinerRows.fit(row.name, F.Medium, 13, x + col.to * k - nameX - (row.count and 22 or 0) * k)
            MapStyle.text(text, 13, nameX, y, cw, h, C.Ink, 1, F.Medium)
            if row.count then
                local tw = MapStyle.font(F.Medium, 13):getSize2(text).x
                MapStyle.text(tostring(row.count), 12, nameX + tw + 6 * k, y, cw, h, C.Ink3, 1, F.Number)
            end
        elseif col.key == "hull" then
            if row.hull then bar(cx, y, cw, h, row.hull, AssetsRenderSystem.hullColor(row.hull)) end
        else
            local text, c, face = nil, C.Ink2, F.Regular
            if col.key == "note" then
                text, c = row.note, tone or C.Ink2
            elseif col.key == "orders" then
                text, c = row.orders, C.Ink3
            elseif col.key == "hold" then
                text = row.hold and string.format("%d %%", math.floor(row.hold * 100 + 0.5))
            elseif col.key == "distance" then
                row.away = row.away or row.distance and AssetsRenderSystem.distanceText(row.distance)
                text = row.away
            elseif col.key == "rate" and row.rate then
                text, c = string.format("%+.0f", row.rate * 60), rateColor(row.rate)
            end
            if text then
                if col.right then
                    MapStyle.text(text, 12, cx, y, cw, h, c, 1, F.Number, 1)
                else
                    MapStyle.text(OutlinerRows.fit(text, face, 12, cw), 12, cx, y, cw, h, c, 1, face)
                end
            end
        end
    end
end

---A row of the list.
---@param overlay MapOverlay
---@param row OutlinerRow
local function drawRow(overlay, row, x, y, w, h)
    local view, k = overlay.view, MapStyle.scale
    local accent = GameMenu.accent()
    if row.kind == "nowing" then
        DrawEx.SimpleBorder(1, x + 4 * k, y + 1, w - 8 * k, h - 2, MapStyle.color(accent, 0.6))
        MapStyle.text(row.name, 12, x + 34 * k, y, w, h, accent, 1, F.Regular)
        return
    end
    local bad = row.sign and row.sign.rank >= 3
    local tone = row.sign and row.sign.color
    if pickedNow(view, row) then
        DrawEx.SimpleRect(x + 1, y, w - 2, h, MapStyle.color(accent, 0.18))
        DrawEx.SimpleRect(x, y, math.max(2, 2 * k), h, MapStyle.color(accent))
    elseif over(x, y, w, h) and not view.drag then
        DrawEx.SimpleRect(x + 1, y, w - 2, h, MapStyle.color(C.Raise, 0.7))
    elseif bad then
        DrawEx.SimpleRect(x + 1, y, w - 2, h, MapStyle.color(C.DownDim, 0.7))
        DrawEx.SimpleRect(x, y, math.max(2, 2 * k), h, MapStyle.color(C.Down))
    end
    -- What leads the row: a wing's caret and number, else what kind of thing it is.
    local nameX = x + 34 * k + row.depth * 20 * k
    if row.kind == "wing" then
        icon(row.folded and Style.Icon.CaretRight or Style.Icon.CaretDown, 10, x + 6 * k, y, 16 * k, h, C.Ink3)
        MapOutliner.number(row.wing, x + 28 * k, y, h, accent)
        nameX = x + 52 * k
    elseif row.depth == 0 and row.icon then
        icon(row.icon, 11, x + 9 * k, y, 18 * k, h, row.kind == "battle" and C.DownInk or C.Ink3)
    end
    local typing = view.typing
    if typing and typing.kind == "wing" and row.kind == "wing" and typing.n == row.wing then
        field(view, nameX - 4 * k, y + 2 * k, x + math.min(w, WIDTH * k) - 56 * k - nameX, h - 4 * k, typing.text)
        MapStyle.text("Enter", 11, x, y, math.min(w, WIDTH * k) - 12 * k, h, C.Ink3, 1, F.Regular, 1)
        return
    end
    if row.sign then icon(row.sign.icon, 11, x + w - 24 * k, y, 14 * k, h, tone) end
    if CommandList.expanded then
        drawColumns(row, x, y, h, nameX, tone)
        return
    end
    -- The narrow list: the name, then at the right what it does and, when it is hurt, its hull.
    local right = x + w - 30 * k
    if row.hull and row.hull < 0.999 and row.kind ~= "station" then
        bar(right - 30 * k, y, 30 * k, h, row.hull, AssetsRenderSystem.hullColor(row.hull))
        right = right - 36 * k
    end
    local room = right - nameX
    local extra = row.count and 18 * k or 0
    -- The name gives way to what it does up to a third of the row, and has all that leaves.
    local note, noteW = nil, 0
    if row.note then
        local full = MapStyle.font(F.Medium, 13):getSize2(row.name).x
        note = OutlinerRows.fit(row.short or row.note, F.Regular, 12,
            math.floor(math.max(room * 0.36, room - full - extra - 10 * k)))
        noteW = MapStyle.font(F.Regular, 12):getSize2(note).x + 10 * k
    end
    local name = OutlinerRows.fit(row.name, F.Medium, 13, math.ceil(room - extra - noteW))
    local nw = MapStyle.font(F.Medium, 13):getSize2(name).x
    MapStyle.text(name, 13, nameX, y, room, h, C.Ink, 1, F.Medium)
    if row.count then MapStyle.text(tostring(row.count), 12, nameX + nw + 6 * k, y, room, h, C.Ink3, 1, F.Number) end
    if note then
        MapStyle.text(note, 12, nameX, y, room, h, tone or C.Ink3, 1, F.Regular, 1)
    end
end

---The list drawn with its right edge at `right`, or with `measure` only its height returned.
---@param overlay MapOverlay
---@param right number
---@param y number
---@param measure boolean|nil
---@param room number The height it has: its rows scroll past it
---@return number
function MapOutliner.draw(overlay, right, y, measure, room)
    local view, k = overlay.view, MapStyle.scale
    local model = MapOutliner.model(overlay)
    local list = overlay.list
    local rows = model.rows
    local w = MapOutliner.width()
    local x = right - w
    local wide = CommandList.expanded
    local rowH = math.floor(ROW_H * k)
    local heights = list.heights or {}
    list.heights = heights
    for i = 1, #rows do heights[i] = rowH end
    for i = #rows + 1, #heights do heights[i] = nil end
    local chrome = (HEAD_H + CHIPS_H + (wide and COLUMNS_H or 0) + 10) * k
    local first, count, rowsH = MapScroll.window(SCROLL_ID, heights, math.max(rowH * 3, room - chrome))
    local empty = #rows == 0 and rowH or 0
    local hgt = chrome + rowsH + empty
    if measure then return hgt end

    MapStyle.panel(x, y, w, hgt, 0.95)
    -- Under every row: a click there does nothing, a right click makes a wing.
    push(overlay, x, y, w, hgt, function() end).list = true
    local accent, selected = GameMenu.accent(), GameMenu.selectedLook()
    MapStyle.head(x, y, w, "Command")
    local bw, bh = math.floor(78 * k), math.floor(20 * k)
    local bx = x + w - bw - 12 * k
    button(overlay, bx, y + (HEAD_H * k - bh) * 0.5, bw, bh, wide and "COLLAPSE" or "EXPAND", selected,
        function() CommandList:setExpanded(not wide) end)
    list.note = list.noteOf == model and list.note or string.format("%s, %s", OutlinerRows.counted(model.ships, "ship"),
        OutlinerRows.counted(model.stations, "station"))
    list.noteOf = model
    MapStyle.text(list.note, 12, x, y, bx - x - 8 * k, HEAD_H * k, C.Ink3, 1, F.Regular, 1)

    -- What to show: everything, what needs the player, the idle; and the search.
    local cy, ch = y + (HEAD_H + 6) * k, math.floor(21 * k)
    local cx = x + 12 * k
    local filter = list.filter
    local function chip(title, cw, key, tone)
        local look = filter == key and selected or MapStyle.Button.Plain
        button(overlay, cx, cy, cw * k, ch, title, look, function()
            MapOutliner.setFilter(overlay, filter ~= key and key or nil)
        end)
        if tone and filter ~= key then DrawEx.SimpleBorder(1, cx, cy, cw * k, ch, MapStyle.color(tone)) end
        cx = cx + (cw + 5) * k
    end
    chip("ALL", 38, nil)
    chip("NEEDS YOU " .. model.needs, 92, "needs", model.needs > 0 and C.DownInk or nil)
    chip("IDLE " .. model.idle, 56, "idle", model.idle > 0 and C.Warn or nil)
    local typing = view.typing
    local fx = cx + 3 * k
    local fw = math.min(x + w - 12 * k - fx, 200 * k)
    if typing and typing.kind == "find" then
        field(view, fx, cy, fw, ch, typing.text)
        push(overlay, fx, cy, fw, ch, function() end)
    else
        button(overlay, fx, cy, fw, ch, "FIND", MapStyle.Button.Plain, function() view:beginTyping({ kind = "find", text = "" }) end)
    end

    local ly = y + (HEAD_H + CHIPS_H) * k
    if wide then
        for _, col in ipairs(COLUMNS) do
            local colX, colW = x + col.x * k, (col.to - col.x) * k
            local sort = CommandList.sort
            local by = sort and sort.key == col.key
            local c = by and accent or over(colX, ly, colW, COLUMNS_H * k) and C.Ink or C.Ink3
            MapStyle.text(col.name, 10, colX, ly, colW, COLUMNS_H * k, c, 1, F.Semibold, col.right and 1 or 0)
            if by then
                local tw = MapStyle.font(F.Semibold, 10):getSize2(col.name).x
                icon(sort.down and Style.Icon.CaretDown or Style.Icon.CaretUp, 9,
                    col.right and colX + colW - tw - 14 * k or colX + tw + 3 * k, ly, 11 * k, COLUMNS_H * k, accent)
            end
            push(overlay, colX, ly, colW, COLUMNS_H * k, function() CommandList:sortBy(col.key) end)
        end
        ly = ly + COLUMNS_H * k
    end
    if #rows == 0 then
        local what = typing and typing.kind == "find" and "Nothing has that name"
            or filter == "needs" and "Nothing needs you" or "No ship is idle"
        MapStyle.text(what, 12, x + 26 * k, ly, w, rowH, C.Ink3, 1, F.Italic)
    end
    local drag = view.drag
    for i = first, first + count - 1 do
        local row = rows[i]
        if row.kind == "group" then
            drawGroup(overlay, row, x, ly, w, rowH)
        else
            drawRow(overlay, row, x, ly, w, rowH)
        end
        local b = push(overlay, x, ly, w, rowH, function() end)
        b.list, b.row = true, row
        if row.kind == "wing" then
            push(overlay, x, ly, 25 * k, rowH, function() CommandList:toggleFold(row.key) end)
        end
        -- Where a drag would drop, lit, with what it would do.
        local drop = drag and over(x, ly, w, rowH - 1) and view:dropOn(drag, row)
        if drop then
            DrawEx.SimpleRect(x + 1, ly, w - 2, rowH, MapStyle.color(accent, 0.16))
            DrawEx.SimpleBorder(math.max(1, math.floor(1.5 * k)), x + 2, ly, w - 4, rowH, MapStyle.color(accent))
        end
        ly = ly + rowH
    end
    MapScroll.bar(SCROLL_ID, x, ly - rowsH, w, rowsH, first, count, #rows)
    return hgt
end

---What is being dragged, at the pointer, and what dropping it would do.
---@param overlay MapOverlay
function MapOutliner.drawDrag(overlay)
    local view, k = overlay.view, MapStyle.scale
    local drag = view.drag
    if not drag then return end
    local mp = Input:mouse():position()
    local accent = GameMenu.accent()
    local drop = view:dropAt(drag, mp.x, mp.y)
    local text = drop and drop.text or "Drop on a wing, a ship or a target"
    local size = MapStyle.font(F.Regular, 12)
    local w = math.max(MapStyle.font(F.Medium, 13):getSize2(drag.name).x + 34 * k, size:getSize2(text).x + 20 * k)
    local h = 42 * k
    local x = math.min(mp.x + 14 * k, view.camera.w - w - 4 * k)
    local y = math.min(mp.y + 10 * k, view.camera.h - h - 4 * k)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Void, 0.92))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(accent, drop and 1 or 0.5))
    icon("\u{f0fb}", 11, x + 6 * k, y + 2 * k, 16 * k, 20 * k, accent)
    MapStyle.text(drag.name, 13, x + 26 * k, y + 2 * k, w, 20 * k, C.Ink, 1, F.Medium)
    MapStyle.text(text, 12, x + 10 * k, y + 21 * k, w, 18 * k, drop and accent or C.Ink3, 1, F.Regular)
end

return MapOutliner
