local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local MapBattles = require("Modules.Map.MapBattles")
local MapOutliner = require("Modules.Map.MapOutliner")
local OutlinerRows = require("Modules.Map.OutlinerRows")
local GameMenu = require("Modules.Map.GameMenu")
local BattleReports = require("Modules.Player.Managers.BattleReports")
local CommandList = require("Modules.Player.Managers.CommandList")
local FleetOdds = require("Modules.Player.Managers.FleetOdds")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local SimClock = require("Shared.Helpers.SimClock")

-- How strong the sides of a fight are, on the Command screen (doc/script/battles.md, "On the maps"): a plate under each
-- battle's mark, a window with all the player knows of it when the plate is clicked, and beside a target pointed at how
-- the picked ships compare with it. All of it comes from `BattleReports` and `FleetOdds`: nothing the player can't
-- know.

local MapBattleWindow = {}

local C, F = MapStyle.Color, MapStyle.Font
local Look = MapStyle.Button

local WIDTH = 700
-- The most rows of ship kinds, and of the player's own ships, a side shows.
local KINDS, OWN = 7, 6
-- How often what the ships are like is read while the window is open, seconds.
local READ_S = 0.5

local function over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

local function push(overlay, x, y, w, h, action)
    local b = { x = x, y = y, w = w, h = h, action = action }
    overlay.ui.buttons[#overlay.ui.buttons + 1] = b
    return b
end

---How a standing reads in colour: good for the player's side, bad, or open.
local function toneOf(standing) return standing > 0 and C.UpInk or standing < 0 and C.DownInk or C.Warn end

---The colours of the two sides; two of the same stance are told apart.
local function colorsOf(facing)
    local a, b = MapBattles.STANCE[facing.left.stance], MapBattles.STANCE[facing.right.stance]
    return a, a == b and C.Ink3 or b
end

---A bar in two parts, `share` of it the first's.
local function split(x, y, w, h, share, a, b)
    local gap = math.max(1, math.floor(1.5 * MapStyle.scale))
    DrawEx.SimpleRect(x, y, math.max(0, w * share - gap), h, MapStyle.color(a))
    DrawEx.SimpleRect(x + w * share + gap, y, math.max(0, w * (1 - share) - gap), h, MapStyle.color(b))
end

---Who is ahead, in words.
---@param facing table
---@return string
local function standingText(facing)
    local s = facing.standing
    if s == 0 then return "Even" end
    local name = (s > 0 and facing.left or facing.right).name
    return string.format("%s %s%s", name, name:match("^You") and "are " or "",
        math.abs(s) == 2 and "far ahead" or "ahead")
end

---The plate under a battle's mark at `x`, `y`: both sides with their strengths. A click opens the window.
---@param overlay MapOverlay
---@param entry table
function MapBattleWindow.plate(overlay, entry, x, y)
    local view, k = overlay.view, MapStyle.scale
    local report = MapBattles.reportOf(entry)
    local facing = report and MapBattles.facing(report)
    if not facing then return end
    local w, h = math.floor(214 * k), math.floor(44 * k)
    x, y = math.floor(x - w * 0.5), math.floor(y + 4 * k)
    local alpha = MapBattles.strengthOf(entry)
    local picked = view.selected and view.selected.entry and view.selected.entry.battle == report.id
    local hot = view:overControls(Input:mouse():position().x, Input:mouse():position().y) == nil and over(x, y, w, h)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Void, 0.9))
    DrawEx.SimpleBorder(1, x, y, w, h,
        MapStyle.color(picked and GameMenu.accent() or C.DownInk, (picked or hot) and 1 or 0.5 * alpha))
    local a, b = colorsOf(facing)
    local pad, half = 9 * k, w * 0.5 - 12 * k
    MapStyle.text(MapStyle.fit(facing.left.name, F.Medium, 12, half), 12, x + pad, y + 4 * k, half, 17 * k, a, alpha,
        F.Medium)
    MapStyle.text(MapStyle.fit(facing.right.name, F.Medium, 12, half), 12, x + w - pad - half, y + 4 * k, half, 17 * k,
        b, alpha, F.Medium, 1)
    -- A guess is told by its middle here; the window has both ends of it.
    local function short(side)
        local about = side.low ~= side.high and "~" or ""
        return about .. MapBattles.number((side.low + side.high) * 0.5)
    end
    local left, right = short(facing.left), short(facing.right)
    local font = MapStyle.font(F.Number, 14)
    local lw, rw = font:getSize2(left).x, font:getSize2(right).x
    MapStyle.text(left, 14, x + pad, y + 21 * k, w, 18 * k, C.Ink, alpha, F.Number)
    MapStyle.text(right, 14, x, y + 21 * k, w - pad, 18 * k, C.Ink, alpha, F.Number, 1)
    split(x + pad + lw + 7 * k, y + 28 * k, w - 2 * pad - lw - rw - 14 * k, 5 * k, facing.balance, a, b)
    push(overlay, x, y, w, h, function() MapBattleWindow.open(view, report) end)
end

---How the picked ships compare with the target pointed at, beside its mark at `x`, `y`.
---@param overlay MapOverlay
---@param entry table
function MapBattleWindow.compare(overlay, entry, x, y)
    local view, k = overlay.view, MapStyle.scale
    local ships = view:sendable(entry)
    if #ships == 0 then return end
    local odds, theirs, foe
    if entry.kind == "battle" then
        local report = MapBattles.reportOf(entry)
        odds = report and FleetOdds:joining(ships, report)
        local facing = report and MapBattles.facing(report)
        foe = facing and (facing.left.stance == "hostile" and facing.left or facing.right)
        theirs = foe and foe.name
    elseif entry.stance == "hostile" and (entry.kind == "ship" or entry.kind == "station") then
        odds = FleetOdds:against(ships, entry.entity)
        theirs = odds and (odds.others > 0 and string.format("It and %d near it", odds.others) or "It alone")
    end
    if not odds then return end
    local w, h = math.floor(240 * k), math.floor((odds.known and 72 or 46) * k)
    x = math.min(x + 12 * k, view.camera.w - w - 4 * k)
    -- Below a battle's own plate.
    y = math.min(y + (entry.kind == "battle" and 54 or 8) * k, view.camera.h - h - 4 * k)
    local accent = GameMenu.accent()
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Void, 0.93))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(accent))
    local pad = 10 * k
    local function line(dy, label, value, c)
        MapStyle.text(label, 12, x + pad, y + dy * k, w, 17 * k, c, 1, F.Regular)
        MapStyle.text(value, 14, x, y + dy * k, w - pad, 17 * k, C.Ink, 1, F.Number, 1)
    end
    line(6, (entry.kind == "battle" and "With " or "") .. OutlinerRows.counted(#ships, "picked ship"),
        MapBattles.number(odds.own), accent)
    if not odds.known then
        MapStyle.text("Nobody made it out yet", 12, x + pad, y + 24 * k, w, 17 * k, C.Ink3, 1, F.Regular)
        return
    end
    line(23, theirs, MapBattles.strengthText(odds), C.DownInk)
    split(x + pad, y + 43 * k, w - 2 * pad, 5 * k, odds.balance, accent, C.DownInk)
    local word = FleetOdds.WORDS[odds.standing]
    MapStyle.text((word:gsub("^%l", string.upper)), 12, x + pad, y + 51 * k, w, 17 * k, toneOf(odds.standing), 1,
        F.Medium)
    if not odds.exact then
        MapStyle.text("a guess", 12, x, y + 51 * k, w - pad, 17 * k, C.Ink3, 1, F.Regular, 1)
    end
end

---Opens the window on a battle, which is picked too.
---@param view MapView
---@param report BattleReport
function MapBattleWindow.open(view, report)
    view:selectEntity({ id = MapBattles.idOf(report) })
    view.battle = { id = report.id, report = report }
end

---How many ships of a kind there are, in words that can't be read as a ship's name ("6 fighters").
---@param kind BattleKind
---@return string
local function kindText(kind)
    if kind.own then return kind.name end
    return OutlinerRows.counted(kind.count, (kind.name:gsub("(%l)(%u)", "%1 %2"):lower()))
end

---What the two sides are compared by, a row each: a label, and both sides' values.
---@param facing table
---@param a BattleSideDetail|nil The left side's
---@param b BattleSideDetail|nil
---@return table[]
local function facts(facing, a, b)
    local rows = {}
    ---@param field string
    local function share(label, field, c)
        if a and b and (a[field] or b[field]) then
            rows[#rows + 1] = { label = label, a = a[field], b = b[field], color = c }
        end
    end
    share("Shields", "shield", C.Holo)
    share("Hulls", "hull")
    if a and b and a.rate and b.rate then
        rows[#rows + 1] = { label = "Damage a second", ta = MapBattles.number(a.rate), tb = MapBattles.number(b.rate) }
    end
    local function ships(side)
        if not side.ships then return "?" end
        return side.ships .. ((side.lost or 0) > 0 and string.format(", %d lost", side.lost) or "")
    end
    if facing.left.ships or facing.right.ships then
        rows[#rows + 1] = { label = "Ships", ta = ships(facing.left), tb = ships(facing.right) }
        local function coming(side)
            return (side.arriving or 0) >= 1 and "+" .. MapBattles.number(side.arriving) or "none"
        end
        rows[#rows + 1] = { label = "On their way", ta = coming(facing.left), tb = coming(facing.right) }
    end
    return rows
end

---How the player knows of the battle.
---@param shown table
---@return string
local function knownText(shown)
    local report = shown.report
    if shown.over then return "it is over" end
    if report.source == "seen" then return "you see it" end
    if report.source == "sensed" then return "a guess from your sensors" end
    return "heard from " .. (report.by or "others")
end

---The window, over the rest of the screen.
---@param overlay MapOverlay
---@param sw number The screen's size
---@param sh number
function MapBattleWindow.draw(overlay, sw, sh)
    local view, k = overlay.view, MapStyle.scale
    local shown = view.battle
    if not shown then return end
    -- A battle that ends, or that nobody tells of any more, stays as it was last known until the window is closed.
    local now = BattleReports.reports[shown.id]
    if now then shown.report, shown.over = now, nil else shown.over = true end
    local report = shown.report
    local facing = MapBattles.facing(report)
    if not facing then
        view.battle = nil
        return
    end
    local time = Engine:getTime()
    if not shown.over and (not shown.readAt or time - shown.readAt > READ_S) then
        local details = BattleReports:detail(report)
        if details then
            shown.details, shown.readAt = details, time
        elseif report.source == "reported" then
            shown.details = nil
        end
    end
    local details = shown.details
    local a = details and details[facing.first]
    local b = details and details[3 - facing.first]
    local rows = facts(facing, a, b)
    local function kindsOf(detail) return detail and #detail.kinds + math.min(1, detail.unknown) or 0 end
    local kindRows = math.min(KINDS, math.max(kindsOf(a), kindsOf(b)))
    local own = a and a.own or {}
    if b and #b.own > #own then own = b.own end
    local ownRows = math.min(OWN, #own)

    local w = math.floor(WIDTH * k)
    local rowH, pad = math.floor(21 * k), 14 * k
    local thirds = #report.sides > 2 and rowH or 0
    local none = not details and rowH or 0
    local hgt = 34 * k + 74 * k + 74 * k + #rows * rowH + (kindRows > 0 and 24 * k + kindRows * rowH or 0)
        + (ownRows > 0 and 24 * k + ownRows * rowH or 0) + thirds + none + 58 * k
    local x, y = math.floor((sw - w) * 0.5), math.floor(math.max(96 * k, (sh - hgt) * 0.36))
    MapStyle.panel(x, y, w, hgt, 0.98)
    push(overlay, x, y, w, hgt, function() end)
    local place = report.place and "Battle near " .. report.place or "Battle"
    MapStyle.head(x, y, w, MapStyle.fit(place:upper(), F.Semibold, 15, w * 0.55), nil, C.Ink)
    local cross = math.floor(20 * k)
    MapStyle.close(x + w - cross - 8 * k, y + 7 * k, cross)
    push(overlay, x + w - cross - 8 * k, y + 7 * k, cross, cross, function() view.battle = nil end)
    local lasted = OutlinerRows.clock((shown.over and report.at or SimClock:now()) - report.since)
    MapStyle.text(string.format("%s, %s", lasted, knownText(shown)), 12, x, y, w - cross - 18 * k, 34 * k, C.Ink3, 1, F.Regular, 1)

    -- The two sides, and how it stands between them.
    local ca, cb = colorsOf(facing)
    local ly = y + 40 * k
    local third = w * 0.36
    MapStyle.text(MapStyle.fit(facing.left.name, F.Semibold, 15, third), 15, x + pad, ly, third, 20 * k, ca, 1,
        F.Semibold)
    MapStyle.text(MapStyle.fit(facing.right.name, F.Semibold, 15, third), 15, x + w - pad - third, ly, third, 20 * k,
        cb, 1, F.Semibold, 1)
    MapStyle.text(MapBattles.strengthText(facing.left), 26, x + pad, ly + 21 * k, w, 30 * k, C.Ink, 1, F.Number)
    MapStyle.text(MapBattles.strengthText(facing.right), 26, x, ly + 21 * k, w - pad, 30 * k, C.Ink, 1, F.Number, 1)
    local mine = facing.left.stance == "own" or facing.left.stance == "friendly"
    MapStyle.text(standingText(facing), 14, x, ly + 8 * k, w, 20 * k, mine and toneOf(facing.standing) or C.Ink, 1,
        F.Semibold, 0.5)
    if math.abs(facing.change) >= 0.02 and not shown.over then
        local gained = string.format("%s gained %d %% in the last minute",
            (facing.change > 0 and facing.left or facing.right).name, math.floor(math.abs(facing.change) * 100 + 0.5))
        MapStyle.text(gained, 12, x, ly + 28 * k, w, 18 * k, C.Ink3, 1, F.Regular, 0.5)
    end
    ly = ly + 56 * k
    split(x + pad, ly, w - 2 * pad, 8 * k, facing.balance, ca, cb)

    -- How it went.
    ly = ly + 16 * k
    local cw, ch = w - 2 * pad, 46 * k
    DrawEx.SimpleRect(x + pad, ly, cw, ch, MapStyle.color(C.Line3))
    DrawEx.SimpleRect(x + pad, ly + ch * 0.5, cw, 1, MapStyle.color(C.Line))
    local track = report.track
    local from, to = track[1].at, track[#track].at
    local px, py
    for _, point in ipairs(track) do
        local share = facing.first == 1 and point.balance or 1 - point.balance
        local qx = x + pad + (to > from and (point.at - from) / (to - from) or 1) * cw
        local qy = ly + (1 - share) * ch
        if px then DrawEx.SimpleLine(px, py, qx, qy, MapStyle.color(ca), math.max(1, 1.5 * k)) end
        px, py = qx, qy
    end
    MapStyle.text("since you know of it", 10, x + pad, ly + ch, cw, 14 * k, C.Ink3, 1, F.Regular)
    MapStyle.text("now", 10, x + pad, ly + ch, cw, 14 * k, C.Ink3, 1, F.Regular, 1)
    ly = ly + ch + 18 * k

    -- Both sides against each other, the label between them.
    local mid = 130 * k
    local side = (cw - mid) * 0.5
    local function text(s, left, c)
        MapStyle.text(s, 13, left and x + pad or x + w - pad - side, ly, side, rowH, c or C.Ink, 1, F.Number,
            left and 0 or 1)
    end
    for _, row in ipairs(rows) do
        MapStyle.text(row.label, 12, x, ly, w, rowH, C.Ink2, 1, F.Regular, 0.5)
        if row.ta then
            text(row.ta, true)
            text(row.tb, false)
        else
            local num = 46 * k
            for _, left in ipairs({ true, false }) do
                local share = left and row.a or not left and row.b or nil
                text(share and string.format("%d %%", math.floor(share * 100 + 0.5)) or "none", left)
                if share then
                    -- Both fill towards their own edge of the window.
                    local c = row.color or AssetsRenderSystem.hullColor(share)
                    local bw, bh = side - num - 6 * k, math.max(2, 4 * k)
                    local bx = left and x + pad + num or x + w - pad - side + 6 * k
                    local by = ly + (rowH - bh) * 0.5
                    DrawEx.SimpleRect(bx, by, bw, bh, MapStyle.color(C.Line))
                    DrawEx.SimpleRect(left and bx or bx + bw * (1 - share), by, bw * share, bh, MapStyle.color(c))
                end
            end
        end
        ly = ly + rowH
    end
    if not details then
        MapStyle.text("Which ships fight there is not known: nobody of yours sees it.", 12, x, ly, w, rowH, C.Ink3, 1,
            F.Italic, 0.5)
        ly = ly + rowH
    end

    -- What kinds of ship, the strongest first.
    if kindRows > 0 then
        MapStyle.text("BY KIND", 10, x, ly + 5 * k, w, 16 * k, C.Ink3, 1, F.Semibold, 0.5)
        ly = ly + 24 * k
        for i = 1, kindRows do
            for _, left in ipairs({ true, false }) do
                local detail = left and a or b
                local half = cw * 0.5 - 12 * k
                local hx = left and x + pad or x + w - pad - half
                local kind = detail.kinds[i]
                if kind then
                    local label = kindText(kind)
                    local lw = MapStyle.font(F.Medium, 13):getSize2(label).x
                    MapStyle.text(label, 13, hx, ly, half, rowH, kind.count > 0 and C.Ink or C.Ink3, 1, F.Medium,
                        left and 0 or 1)
                    if kind.lost > 0 then
                        local off = lw + 8 * k
                        MapStyle.text(kind.lost .. " lost", 12, left and hx + off or hx, ly, half - off, rowH, C.DownInk,
                            1, F.Regular, left and 0 or 1)
                    end
                    if kind.full > 0 and report.source == "seen" then
                        local bw = 70 * k
                        MapOutliner.bar(left and hx + half - bw or hx, ly, bw, rowH, kind.hull / kind.full,
                            AssetsRenderSystem.hullColor(kind.hull / kind.full))
                    end
                elseif i == #detail.kinds + 1 and detail.unknown > 0 then
                    MapStyle.text(string.format("%d not made out", detail.unknown), 12, hx, ly, half, rowH, C.Ink3, 1,
                        F.Italic, left and 0 or 1)
                end
            end
            ly = ly + rowH
        end
    end

    -- The player's own ships in it: a click picks one.
    if ownRows > 0 then
        local head = #own > ownRows and string.format("YOURS IN IT, %d MORE", #own - ownRows) or "YOURS IN IT"
        MapStyle.text(head, 10, x + pad, ly + 5 * k, w, 16 * k, C.Ink3, 1, F.Semibold)
        ly = ly + 24 * k
        local byKey = MapOutliner.model(overlay).byKey
        for i = 1, ownRows do
            local row = byKey[CommandList.assetKey(own[i])]
            if not row then
                -- The one they fly is none of the list's.
                MapStyle.text("Your ship", 13, x + pad, ly, w, rowH, C.Ink, 1, F.Medium)
            else
                if over(x + 1, ly, w - 2, rowH) then
                    DrawEx.SimpleRect(x + 1, ly, w - 2, rowH, MapStyle.color(C.Raise, 0.7))
                end
                MapStyle.text(row.name, 13, x + pad, ly, w, rowH, C.Ink, 1, F.Medium)
                MapStyle.text(row.note or "", 12, x, ly, w - pad - 84 * k, rowH, row.sign and row.sign.color or C.Ink3,
                    1, F.Regular, 1)
                MapOutliner.bar(x + w - pad - 70 * k, ly, 70 * k, rowH, row.hull,
                    AssetsRenderSystem.hullColor(row.hull))
                push(overlay, x, ly, w, rowH, function() view:pickRow(row, Input:isKeyboardShiftDown()) end)
            end
            ly = ly + rowH
        end
    end
    if thirds > 0 then
        local others = {}
        for i = 3, #report.sides do
            local side3 = report.sides[i]
            others[#others + 1] = string.format("%s, %s", side3.name, MapBattles.strengthText(side3))
        end
        MapStyle.text("Against both: " .. table.concat(others, "; "), 12, x, ly, w, rowH, C.Ink2, 1, F.Regular, 0.5)
        ly = ly + rowH
    end

    -- What the player can do.
    ly = y + hgt - 46 * k
    DrawEx.SimpleRect(x + 1, ly, w - 2, 1, MapStyle.color(C.Line3))
    local bx, by, bh = x + pad, ly + 11 * k, math.floor(24 * k)
    local function button(title, look, action)
        local bw = MapStyle.font(F.Medium, 11):getSize2(title).x + 22 * k
        MapStyle.button(bx, by, bw, bh, title, look, over(bx, by, bw, bh), 11)
        push(overlay, bx, by, bw, bh, action)
        bx = bx + bw + 6 * k
    end
    local mark = view:entryOf({ id = MapBattles.idOf(report) })
    if mark then button("SHOW ON MAP", Look.Plain, function() view:flyTo({ entry = mark }) end) end
    local fleet = {}
    for _, ship in ipairs(own) do if PlayerFleet:commands(ship) then fleet[#fleet + 1] = ship end end
    if #fleet > 0 then
        button(#fleet == 1 and "PICK YOUR SHIP" or string.format("PICK YOUR %d SHIPS", #fleet), Look.Plain, function()
            PlayerFleet:select(fleet)
        end)
    end
    if mark and not shown.over then
        local title, send = MapBattles.sendAction(mark)
        if send then
            button(title:upper(), GameMenu.selectedLook(), send)
            local odds = FleetOdds:joining(MapBattles.shipsToSend(), report)
            if odds then
                local with = string.format("with them %s against %s: %s", MapBattles.number(odds.own),
                    MapBattles.number((odds.low + odds.high) * 0.5), FleetOdds.WORDS[odds.standing])
                MapStyle.text(with, 12, x, by, w - pad, bh, toneOf(odds.standing), 1, F.Regular, 1)
            end
        end
    end
end

return MapBattleWindow
