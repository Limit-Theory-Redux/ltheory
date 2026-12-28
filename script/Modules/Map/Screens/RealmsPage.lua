local DrawEx = require("UI.DrawEx")
local MapData = require("Modules.Map.MapData")
local MapScroll = require("Modules.Map.MapScroll")
local MapStyle = require("Modules.Map.MapStyle")
local NewsPicture = require("Modules.Map.Screens.News.NewsPicture")
local SeatPicture = require("Modules.Diplomacy.Managers.SeatPicture")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local RealmFacts = require("Shared.Diplomacy.RealmFacts")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Accords = require("Shared.Diplomacy.Accords")
local Weigh = require("Shared.Diplomacy.Weigh")
local Emblems = require("UI.Emblems")

-- Design: doc/script/diplomacy.md ("The page Realms")

---The page Realms of the game menu's Universe screen (`UniverseScreen`): every realm in a list, the nearest first, and
---the one picked in full, under the map turned to where its leader lives: who leads it, how it stands toward the
---player and why, what it lacks and fears, what happened between them, and whom it is with. It is read from the
---history once a minute, and at once when something here changes it (`refresh`).
---@class RealmsPage
local RealmsPage = {}

local C, F = MapStyle.Color, MapStyle.Font
local Icon = require("UI.HmGui.Views.Gameplay.Docked.Style").Icon

-- The list's share of the width, and the design pixels between the two panels.
local SHARE, BETWEEN = 0.425, 18
local CHIPS, LINE, PICTURE = 46, 62, 230
-- The dark band over the picture's lower part that the realm's name is on.
local BAND = 74
-- An emblem's size in the list and at the head of a realm's page, in design pixels.
local MARK, HEAD = 44, 62

local FILTERS = {
    { "all", "All", function() return true end },
    { "near", "Neighbours", function(line) return line.near end },
    { "agreed", "Agreements", function(line) return line.agreement ~= nil end },
    { "war", "At war", function(line) return line.war end },
}

local state = { filter = "all", picked = nil, lines = {}, page = nil, at = nil }

local MOODS = { war = "DownInk", truce = "Warn", cold = "Warn", friendly = "UpInk", sworn = "UpInk", liege = "UpInk",
    neutral = "Ink2" }

-- An answer's icon and its colour.
local MARKS = { yes = { Icon.Check, C.UpInk }, almost = { Icon.Plus, C.Warn }, no = { Icon.XMark, C.DownInk } }
RealmsPage.MARKS = MARKS

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function talkScreen() return require("Modules.Map.Screens.TalkScreen") end

---Reads the realms again before they are drawn next.
function RealmsPage.refresh()
    state.at = nil
    talkScreen().refresh()
end

function RealmsPage.enter()
    RealmsPage.refresh()
    MapScroll.reset("realms")
end

function RealmsPage.leave()
    talkScreen().close()
    NewsPicture.leave()
end

---What waits for the player's answer here.
---@return integer
function RealmsPage.unread()
    local history = live()
    local model = history.system and history:model()
    return model and model.accords and #model.accords.offers or 0
end

---Shows a realm.
---@param id integer A faction of the history
function RealmsPage.pick(id)
    state.picked, state.page = id, nil
    RealmsPage.refresh()
end

---The realm shown.
---@return integer|nil
function RealmsPage.picked() return state.picked end

---Opens the game menu on this page with a realm shown, from wherever the player is, and with `talk` the talk with its
---leader.
---@param id integer A faction of the history
---@param talk boolean|nil
function RealmsPage.open(id, talk)
    local game = live().game
    local function show()
        if game and game.mapMode ~= 2 then game:setMapMode(2) end
        require("Modules.Map.GameMenu").show("codex")
        require("Modules.Map.Screens.UniverseScreen").show("realms")
        RealmsPage.pick(id)
        if talk then talkScreen().open(id) end
    end
    -- Another screen being drawn is done first.
    if game and game.mapMode ~= 2 then game.menuAsked = show else show() end
end

---Ends the talk, if there is one.
---@return boolean ended
function RealmsPage.closeTalk()
    local open = talkScreen().realm() ~= nil
    talkScreen().close()
    return open
end

---What can be done with the realm shown: buttons under its page, left to right.
---@type fun(overlay: MapOverlay, page: RealmPage): { title: string, look: table, action: fun() }[]
function RealmsPage.actions(overlay, page)
    local out = { { title = "TALK TO THEM", look = MapStyle.Button.Selected,
        action = function() talkScreen().open(page.id) end } }
    if page.seat then
        out[2] = { title = "SHOW ON MAP", look = MapStyle.Button.Plain, action = function()
            local view = overlay.view
            NewsPicture.keep()
            require("Modules.Map.GameMenu").show("map")
            view:select({ system = page.seat })
            view:flyTo({ system = page.seat })
        end }
    end
    return out
end

---What the realm would agree to: rows of { mark, title, note }, or nil for none to show.
---@param model CivModel
---@param id integer
---@return { mark: string, title: string, note: string }[]|nil
function RealmsPage.answers(model, id)
    local you = Standing.playerId(model)
    local tie = Standing.tie(model, id, you)
    local kind = tie == "war" and "truce" or tie ~= "truce" and not Accords.find(model, id, you, "trade") and "trade"
    if not kind then return nil end
    local answer = Weigh.answer(model, Weigh.plain(you, id, kind), id)
    local missing = answer.missing[#answer.missing]
    local note = answer.answer == "yes" and "yes" or answer.answer == "almost" and "with " .. missing.text
        or Told.reason(model, answer.main, you)
    return { { mark = answer.answer, title = Accords.KINDS[kind].name, note = note } }
end

---@param model CivModel
---@param here integer|nil
---@param played number
local function read(model, here, played)
    local at = string.format("%s|%d|%s|%d", tostring(model), math.floor(played / 60), tostring(here), #model.events)
    if state.at == at then return end
    state.at = at
    state.lines = RealmFacts.list(model, here)
    local still = false
    for _, line in ipairs(state.lines) do still = still or line.id == state.picked end
    if not still then state.picked = state.lines[1] and state.lines[1].id end
    state.page = state.picked and RealmFacts.of(model, state.picked, played)
    state.page = state.page or nil
    state.answers = state.picked and RealmsPage.answers(model, state.picked)
end

local function split(w)
    local left = math.floor(w * SHARE)
    return left, w - left - math.floor(BETWEEN * MapStyle.scale)
end

local function colorOf(id)
    local r, g, b = MapData.factionColor(id)
    return Color(r, g, b, 1)
end

---A realm's emblem as a square of `size` pixels, once it is made.
local function emblem(overlay, id, x, y, size)
    local data = overlay.view.data
    Emblems.draw(live():model(), data and data.graph, id, x, y, size)
end

---A word in a frame of its colour; returns its width.
local function chip(text, x, y, color)
    local k = MapStyle.scale
    local w = MapStyle.font(F.Medium, 11):getSize2(text).x + 14 * k
    DrawEx.SimpleBorder(1, x, y, w, 20 * k, MapStyle.color(color))
    MapStyle.text(text, 11, x, y, w, 20 * k, color, 1, F.Medium, 0.5)
    return w
end
RealmsPage.chip = chip

---Gets the page ready for this frame; returns where the map stays bright.
---@param overlay MapOverlay
---@return number|nil x, number|nil y, number|nil w, number|nil h
function RealmsPage.window(overlay, x, y, w, h)
    local history = live()
    local model = history.system and history:model()
    if not model then return x, y, 0, 0 end
    read(model, history.system, history.game and history.game.playTime or 0)
    local left, right = split(w)
    local rx, ph = x + left + (w - left - right), math.floor(PICTURE * MapStyle.scale)
    local page = state.page
    -- A talk's window has the whole map dimmed behind it.
    if page and talkScreen().realm() == page.id then return nil end
    local seat = page and page.seat or history.system
    NewsPicture.aim(overlay.view, { system = seat, name = "", color = C.Cyan }, rx, y, right,
        ph - BAND * MapStyle.scale)
    if page then
        -- Theirs in the player's system, when their leader lives there.
        local here = seat == history.system and history.liveOf[page.id]
        SeatPicture.prepare(model, page.id, page.seat, here and here.stations or nil)
    end
    return rx, y, right, ph
end

local function drawList(overlay, x, y, w, h)
    local k = MapStyle.scale
    MapStyle.panel(x, y, w, h, 0.94)
    local cx, shown = x + 16 * k, {}
    for _, filter in ipairs(FILTERS) do
        local n = 0
        for _, line in ipairs(state.lines) do if filter[3](line) then n = n + 1 end end
        local title = filter[1] == "all" and filter[2] or string.format("%s %d", filter[2], n)
        local bw = MapStyle.font(F.Medium, 13):getSize2(title).x + 20 * k
        local on = state.filter == filter[1]
        ScreenKit.button(overlay, cx, y + 10 * k, bw, 26 * k, title,
            on and MapStyle.Button.Selected or MapStyle.Button.Plain, function()
                state.filter = filter[1]
                MapScroll.reset("realms")
            end, 13)
        cx = cx + bw + 6 * k
        if on then
            for _, line in ipairs(state.lines) do if filter[3](line) then shown[#shown + 1] = line end end
        end
    end
    local ly, lh = y + CHIPS * k, LINE * k
    if #shown == 0 then ScreenKit.empty(x + 16 * k, ly, w - 32 * k, "None") return end
    local heights = {}
    for i = 1, #shown do heights[i] = lh end
    local first, count = MapScroll.window("realms", heights, h - CHIPS * k - 2)
    for i = first, first + count - 1 do
        local line, top = shown[i], ly + (i - first) * lh
        local on = line.id == state.picked
        if on or ScreenKit.over(x, top, w, lh) then
            DrawEx.SimpleRect(x + 1, top, w - 2, lh, MapStyle.color(on and C.HoloDim or C.Line3))
        end
        if on then DrawEx.SimpleRect(x, top, 3 * k, lh, MapStyle.color(C.Cyan)) end
        DrawEx.SimpleRect(x + 18 * k, top + 15 * k, 5 * k, lh - 30 * k, colorOf(line.id))
        emblem(overlay, line.id, x + 30 * k, top + 0.5 * (lh - MARK * k), MARK * k)
        local nx = x + (38 + MARK) * k
        local nw = x + w * 0.5 - nx
        MapStyle.text(MapStyle.fit(line.name, F.Semibold, 15, nw), 15, nx, top + 10 * k, nw, 22 * k, C.Ink, 1,
            F.Semibold)
        MapStyle.text(MapStyle.fit(line.about, F.Regular, 12, nw), 12, nx, top + 32 * k, nw, 18 * k, C.Ink3, 1,
            F.Regular)
        chip(Told.MOOD[line.mood], x + w * 0.52, top + 21 * k, C[MOODS[line.mood]])
        local tx = x + w * 0.73
        MapStyle.text(MapStyle.fit(line.agreement or "no agreement", F.Regular, 12, x + w - tx - 12 * k), 12, tx, top,
            x + w - tx - 12 * k, lh, line.agreement and C.Ink or C.Ink3, 1, F.Regular)
        DrawEx.SimpleRect(x + 1, top + lh - 1, w - 2, 1, MapStyle.color(C.Line3))
        ScreenKit.hotspot(overlay, x, top, w, lh, function() RealmsPage.pick(line.id) end)
    end
    MapScroll.bar("realms", x, ly, w, h - CHIPS * k - 2, first, count, #shown)
end

local function heading(text, x, y, w)
    MapStyle.text(text, 11, x, y, w, 20 * MapStyle.scale, C.Ink3, 1, F.Medium)
    return y + 26 * MapStyle.scale
end

-- A row's height in the realm's page, in design pixels.
local ROW = 24

---The realm's own facts, in two columns under the picture.
local function drawPage(overlay, page, x, y, w, h)
    local k = MapStyle.scale
    local pad, gap = 24 * k, 40 * k
    local cw = (w - 2 * pad - gap) * 0.5
    local lx, rx, rh = x + pad, x + pad + cw + gap, ROW * k
    -- Left: toward the player, what they would agree to, next to the player.
    local ly = heading("TOWARD YOU", lx, y + 14 * k, cw)
    local word = Told.MOOD[page.mood]
    local mw = MapStyle.font(F.Medium, 11):getSize2(word).x + 14 * k
    chip(word, lx + cw - mw, y + 14 * k, C[MOODS[page.mood]])
    if #page.reasons == 0 then
        MapStyle.text("They hardly know you", 13, lx, ly, cw, rh, C.Ink2, 1, F.Italic)
        ly = ly + rh
    end
    for i = 1, math.min(5, #page.reasons) do
        local reason = page.reasons[i]
        local color = reason.good and C.UpInk or C.DownInk
        local text = MapStyle.fit(reason.text, F.Regular, 13, cw - 24 * k)
        ScreenKit.sign(lx + 2 * k, ly, rh, reason.good, color)
        MapStyle.text(text, 13, lx + 24 * k, ly, cw - 24 * k, rh, C.Ink, 1, F.Regular)
        ly = ly + rh
    end
    if state.answers then
        ly = heading("WOULD THEY SAY YES?", lx, ly + 14 * k, cw)
        for _, answer in ipairs(state.answers) do
            local mark = MARKS[answer.mark]
            MapStyle.text(mark[1], 11, lx, ly, 16 * k, rh, mark[2], 1, F.Icon)
            MapStyle.text(answer.title, 13, lx + 24 * k, ly, cw * 0.45, rh, C.Ink, 1, F.Medium)
            local nx = lx + cw * 0.42
            MapStyle.text(MapStyle.fit(answer.note or "", F.Regular, 12, lx + cw - nx), 12, nx, ly, lx + cw - nx, rh,
                C.Ink3, 1, F.Regular, 1)
            ly = ly + rh
        end
    end
    ly = heading("NEXT TO YOU, THEY ARE", lx, ly + 14 * k, cw)
    for _, row in ipairs(page.nextTo) do
        MapStyle.row(lx, ly, cw, rh, row.label, row.words, row.way > 0 and C.Warn or C.Ink)
        ly = ly + rh
    end
    -- Right: their situation, what happened, whom they are with.
    local names = live():model()
    local ry = heading("THEIR SITUATION", rx, y + 14 * k, cw)
    MapStyle.row(rx, ry, cw, rh, "Short of", page.short, page.short ~= "nothing" and C.Warn or C.Ink)
    local feared = page.afraid and Told.bare(names.factions[page.afraid].name) or "no one"
    MapStyle.row(rx, ry + rh, cw, rh, "Afraid of", feared, page.afraid and C.Warn or C.Ink)
    MapStyle.row(rx, ry + 2 * rh, cw, rh, "Has plenty of", page.plenty)
    MapStyle.row(rx, ry + 3 * rh, cw, rh, "Their word", page.word, page.broke and C.Warn or C.Ink)
    ry = heading("THE STORY BETWEEN YOU", rx, ry + 4 * rh + 14 * k, cw)
    if #page.story == 0 then
        MapStyle.text("Nothing yet", 13, rx, ry, cw, rh, C.Ink3, 1, F.Italic)
        ry = ry + rh
    end
    for _, event in ipairs(page.story) do
        local ww = MapStyle.font(F.Regular, 12):getSize2(event.when).x + 10 * k
        MapStyle.text("•", 14, rx, ry, 14 * k, rh, event.ours and C.Cyan or C.Ink3, 1, F.Semibold)
        local lines = MapStyle.wrap(event.text, F.Regular, 13, cw - ww - 18 * k, 2)
        MapStyle.lines(lines, 13, rx + 16 * k, ry, cw - ww - 16 * k, 19 * k, C.Ink, 1, F.Regular)
        MapStyle.text(event.when, 12, rx, ry, cw, 19 * k, C.Ink3, 1, F.Regular, 1)
        ry = ry + #lines * 19 * k + 5 * k
    end
    ry = heading("WITH WHOM", rx, ry + 14 * k, cw)
    local bottom = y + h - 70 * k
    local company = page.company
    for _, group in ipairs({ { "With", company.with }, { "Against", company.against }, { "Sworn", company.sworn } }) do
        if ry + rh > bottom then break end
        MapStyle.text(group[1], 13, rx, ry, cw * 0.2, rh, C.Ink2, 1, F.Regular)
        local tx = rx + cw * 0.18
        if #group[2] == 0 then
            MapStyle.text("no one", 13, tx, ry, cw, rh, C.Ink3, 1, F.Regular)
            ry = ry + rh
        end
        for i, other in ipairs(group[2]) do
            if i > 3 or ry + rh > bottom then
                MapStyle.text(string.format("and %d more", #group[2] - i + 1), 12, tx, ry, cw, rh, C.Ink3, 1, F.Regular)
                ry = ry + rh
                break
            end
            local yours = other.id == Standing.playerId(names)
            local name = yours and "You" or Told.bare((Standing.party(names, other.id) or { name = "?" }).name)
            DrawEx.SimpleRect(tx, ry + 5 * k, 4 * k, rh - 10 * k, yours and C.Cyan or colorOf(other.id))
            emblem(overlay, other.id, tx + 8 * k, ry + k, rh - 2 * k)
            local nx = tx + rh + 12 * k
            MapStyle.text(name, 13, nx, ry, cw, rh, C.Ink, 1, F.Medium)
            local nw = MapStyle.font(F.Medium, 13):getSize2(name).x
            local note = MapStyle.fit(other.note, F.Regular, 12, rx + cw - nx - nw - 12 * k)
            MapStyle.text(note, 12, nx + nw + 10 * k, ry, cw, rh, C.Ink3, 1, F.Regular)
            ry = ry + rh
        end
    end
    -- What can be done.
    local bx, by = lx, y + h - 54 * k
    for _, action in ipairs(RealmsPage.actions(overlay, page)) do
        local bw = math.max(130 * k, MapStyle.font(F.Medium, 13):getSize2(action.title).x + 40 * k)
        ScreenKit.button(overlay, bx, by, bw, 36 * k, action.title, action.look, action.action, 13)
        bx = bx + bw + 10 * k
    end
end

---@param overlay MapOverlay
function RealmsPage.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local left, right = split(w)
    local history = live()
    local model = history.system and history:model()
    if not model then
        local ix, iy, iw = ScreenKit.panel(x, y, w, h, "Realms", "no history")
        ScreenKit.empty(ix, iy, iw, "This game has no history, so there are no realms to know.")
        return
    end
    if state.page and talkScreen().realm() == state.page.id then
        talkScreen().draw(overlay, model, state.page, x, y, w, h)
        return
    end
    drawList(overlay, x, y, left, h)
    local rx, ph = x + w - right, math.floor(PICTURE * k)
    local page = state.page
    if not page then return end
    DrawEx.SimpleBorder(1, rx, y, right, h, MapStyle.color(C.Line))
    if page.seat then
        NewsPicture.draw(overlay.view, { system = page.seat, name = page.seatName or "", color = C.Cyan }, rx, y, right,
            ph - BAND * k)
    end
    DrawEx.SimpleRect(rx, y + ph - BAND * k, right, BAND * k, MapStyle.color(C.Void, 0.72))
    DrawEx.SimpleRect(rx + 24 * k, y + ph - 62 * k, 5 * k, 50 * k, colorOf(page.id))
    emblem(overlay, page.id, rx + 38 * k, y + ph - 68 * k, HEAD * k)
    local nx = rx + (50 + HEAD) * k
    MapStyle.text(page.name, 24, nx, y + ph - 66 * k, right, 32 * k, C.Ink, 1, F.Semibold)
    local about = page.head .. (page.leader and " · led by " .. page.leader or "")
        .. (page.ways and page.ways ~= "" and ", " .. page.ways or "")
        .. (page.seatName and ", at " .. page.seatName or "")
    local aw = rx + right - 24 * k - nx
    MapStyle.text(MapStyle.fit(about, F.Regular, 13, aw), 13, nx, y + ph - 32 * k, aw, 22 * k, C.Ink2, 1, F.Regular)
    DrawEx.SimpleRect(rx, y + ph, right, h - ph, MapStyle.color(C.Panel, 0.94))
    drawPage(overlay, page, rx, y + ph, right, h - ph)
end

return RealmsPage
