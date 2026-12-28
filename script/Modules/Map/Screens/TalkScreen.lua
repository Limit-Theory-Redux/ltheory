local DrawEx = require("UI.DrawEx")
local Emblems = require("UI.Emblems")
local MapData = require("Modules.Map.MapData")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
local SeatPicture = require("Modules.Diplomacy.Managers.SeatPicture")
local Accords = require("Shared.Diplomacy.Accords")
local RealmFacts = require("Shared.Diplomacy.RealmFacts")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Voice = require("Shared.Diplomacy.Voice")
local Weigh = require("Shared.Diplomacy.Weigh")

-- Design: doc/script/diplomacy.md ("The talk")

---A talk with a realm's leader, a window in the middle of the dimmed map: what the two have agreed on, a deal to put
---together, and what the leader says to it as it stands now (`Weigh.answer`), with the reasons and the ways out. What
---is shown is what comes when it is sent (`Diplomacy.offer`).
---@class TalkScreen
local TalkScreen = {}

local C, F = MapStyle.Color, MapStyle.Font
local Look = MapStyle.Button
local Icon = require("UI.HmGui.Views.Gameplay.Docked.Style").Icon

-- Design pixels: the window at most, the picture's height, the left part's share, a card, a line, and the space between
-- things.
local WIDE, HIGH = 1500, 880
local HEAD, SHARE, CARD, LINE, SPACE, PAD = 176, 0.62, 52, 26, 8, 28
-- The window is this high at least; it grows with what is on the table. A fade's steps are this many pixels wide.
local LOW, FADE = 660, 2
-- Frames an answer is kept for while nothing here changes it.
local KEEP = 60
-- What credits and goods are given in, one click after another.
local CREDITS = { 1000, 2000, 5000, 10000, 20000, 50000, 100000, 200000, 500000, 1000000, 2000000, 5000000 }
local UNITS = { 50, 100, 200, 300, 500, 800, 1200, 2000, 3000, 5000 }

local MOODS = { war = "DownInk", truce = "Warn", cold = "Warn", friendly = "UpInk", sworn = "UpInk", liege = "UpInk",
    neutral = "Ink2" }
local ICONS = { truce = Icon.Handshake, trade = Icon.Truck }

---@class TalkState
---@field deal DiploDeal
---@field realm integer
---@field breaking integer|nil The agreement whose "Break it" was clicked once
---@field read table|nil What is shown, as last weighed
---@field age integer Frames since

---@type TalkState|nil
local talk = nil

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---@param you integer
---@param realm integer
local function empty(you, realm) return { from = you, to = realm, terms = {}, give = {}, take = {} } end

---Starts a talk with a realm's leader, with a deal on the table that makes sense: a truce with one who fights the
---player, else trade rights unless they have them.
---@param realm integer A faction of the history
function TalkScreen.open(realm)
    local model = Diplomacy.update()
    if not model or not model.factions[realm] or not model.factions[realm].alive then return end
    local you = Standing.playerId(model)
    local tie, kind = Standing.tie(model, realm, you), nil
    if tie == "war" then
        kind = "truce"
    elseif tie ~= "truce" and not Accords.find(model, realm, you, "trade") then
        kind = "trade"
    end
    talk = { realm = realm, deal = kind and Weigh.plain(you, realm, kind) or empty(you, realm), age = 0 }
end

function TalkScreen.close() talk = nil end

---The realm talked to, or nil.
---@return integer|nil
function TalkScreen.realm() return talk and talk.realm end

---Weighs the deal again before it is drawn next.
function TalkScreen.refresh() if talk then talk.read = nil end end

---What there is to show of the talk now.
---@param model CivModel
---@return table
local function read(model)
    local you = Standing.playerId(model)
    if talk.deal.from ~= you then
        -- The player founded a faction, or lost it, meanwhile.
        talk.deal.from = you
        talk.read = nil
    end
    talk.age = talk.age + 1
    if talk.read and talk.age < KEEP then return talk.read end
    local realm, deal = talk.realm, talk.deal
    local out = { you = you, tie = Standing.tie(model, realm, you), has = Accords.list(model, you, realm),
        offer = Accords.offered(model, realm), muted = Accords.of(model).mute[realm], can = {}, ways = {} }
    talk.read, talk.age = out, 0
    local on = {}
    for _, term in ipairs(deal.terms) do on[term.kind] = true end
    for _, kind in ipairs(Accords.ORDER) do
        local fits = not Accords.find(model, realm, you, kind) and (kind ~= "truce" or out.tie == "war")
        if fits and not on[kind] then out.can[#out.can + 1] = kind end
    end
    -- Whether they would make peace when a truce ends.
    out.peace = {}
    for _, accord in ipairs(out.has) do
        out.peace[accord.id] = accord.kind == "truce" and Weigh.wantsPeace(model, accord, realm)
    end
    out.good, out.cost = deal.give.good or Diplomacy.wanted(model, realm)[1], 0
    local station, item = nil, nil
    if out.good then station, item = Diplomacy.bringTo(realm, out.good) end
    if station and (deal.give.n or 0) > 0 then
        local goods, freight = Diplomacy.costOf(station, item, deal.give.n)
        out.cost = goods + freight
    end
    out.price, out.short = Diplomacy.priceOf(deal)
    out.way = Diplomacy.way(model, realm, deal)
    out.word = Accords.word(model, you)
    out.have = require("Modules.Player.Managers.PlayerManager"):credits()
    out.greeting = Voice.greeting(model, realm, you)
    local history, seat = live(), RealmFacts.seat(model, realm)
    out.jumps = seat and RealmFacts.jumps(model, history.system)[seat]
    -- Theirs in the player's system, when their leader lives there.
    out.stations = out.jumps == 0 and history.liveOf[realm] and history.liveOf[realm].stations or nil
    out.empty = #deal.terms == 0 and not deal.give.credits and not deal.give.good and not deal.take.credits
    local answer = Weigh.answer(model, deal, realm)
    out.answer = out.empty and "empty" or answer.answer
    out.mood = Standing.mood(model, realm, you)
    -- With nothing on the table: what they think of the player anyway.
    if out.empty then answer.reasons = Standing.reasons(model, realm, you) end
    out.reasons, out.never = {}, answer.never
    local hidden = not out.empty and Weigh.hidden(model, realm, answer.reasons)
    out.hidden = hidden and true or false
    for i, reason in ipairs(answer.reasons) do
        if i ~= hidden then
            out.reasons[#out.reasons + 1] = { text = Told.reason(model, reason, you), good = reason.w > 0,
                marks = Told.marks(reason) }
        end
    end
    out.says = not out.empty and Voice.answer(model, realm, answer, hidden and answer.reasons[hidden] == answer.main)
    for _, way in ipairs(answer.missing) do
        -- Goods no station of theirs here takes can't be brought.
        local good = way.give and way.give.good
        if not good or Diplomacy.bringTo(realm, good) then
            local changed = Weigh.copy(deal)
            if way.without then
                for i = #changed.terms, 1, -1 do
                    if changed.terms[i].kind == way.without then table.remove(changed.terms, i) end
                end
            else
                if way.give.credits then changed.give.credits = (changed.give.credits or 0) + way.give.credits end
                if good then changed.give.good, changed.give.n = good, (changed.give.n or 0) + way.give.n end
            end
            local price, short = Diplomacy.priceOf(changed)
            out.ways[#out.ways + 1] = { text = way.text, deal = changed, without = way.without, off = short,
                price = price }
        end
    end
    if out.answer == "almost" and #out.ways == 0 then out.answer = "no" end
    return out
end

---Changes the deal, and weighs it again.
local function change(act)
    return function()
        act(talk.deal)
        talk.read, talk.breaking = nil, nil
    end
end

---The next step of a ladder above `n`, or below it with `down`; nil for nothing left.
---@param ladder number[]
---@param n number
---@param down boolean
---@return number|nil
local function step(ladder, n, down)
    if down then
        for i = #ladder, 1, -1 do if ladder[i] < n then return ladder[i] end end
        return nil
    end
    for _, value in ipairs(ladder) do if value > n then return value end end
    return n
end

local function heading(text, x, y, w)
    MapStyle.text(text, 11, x, y, w, 18 * MapStyle.scale, C.Ink3, 1, F.Medium)
    return y + 22 * MapStyle.scale
end

---A frame with an icon, a title and a line under it. What is drawn at its right starts at the returned x.
local function card(x, y, w, icon, title, text, color)
    local k = MapStyle.scale
    DrawEx.SimpleRect(x, y, w, CARD * k, MapStyle.color(C.Raise, 0.5))
    DrawEx.SimpleBorder(1, x, y, w, CARD * k, MapStyle.color(C.Line2))
    MapStyle.text(icon, 14, x + 14 * k, y, 20 * k, CARD * k, color or C.Cyan, 1, F.Icon)
    MapStyle.text(title, 14, x + 42 * k, y + 7 * k, w, 20 * k, C.Ink, 1, F.Medium)
    MapStyle.text(text, 12, x + 42 * k, y + 27 * k, w, 18 * k, C.Ink2, 1, F.Regular)
end

---A cross at a card's right end that takes it off the table.
local function cross(overlay, x, y, w, act)
    local k = MapStyle.scale
    local s = 24 * k
    local cx, cy = x + w - s - 10 * k, y + (CARD * k - s) * 0.5
    MapStyle.close(cx, cy, s)
    ScreenKit.hotspot(overlay, cx, cy, s, s, change(act))
end

---Buttons in a row, from the right end to the left; returns the x they start at.
local function buttonsBack(overlay, x, y, h, buttons)
    local k = MapStyle.scale
    for i = #buttons, 1, -1 do
        local b = buttons[i]
        local w = MapStyle.font(F.Medium, 11):getSize2(b[1]).x + 20 * k
        x = x - w
        ScreenKit.button(overlay, x, y, w, h, b[1], b[3] or Look.Plain, b[2], 11)
        x = x - 6 * k
    end
    return x
end

---The offer they made, with an answer to it.
local function drawOffer(overlay, model, r, x, y, w)
    local k = MapStyle.scale
    local offer = r.offer
    y = heading("THEY ASK YOU", x, y, w)
    local names = {}
    for i, term in ipairs(offer.deal.terms) do names[i] = Accords.KINDS[term.kind].name end
    local first = offer.deal.terms[1].kind
    local left = Told.left((offer.till - Accords.now(model)) / Accords.span(model) * 3600)
    card(x, y, w, ICONS[first] or Icon.Handshake, table.concat(names, ", "), "Open for " .. left, C.Warn)
    local realm = talk.realm
    buttonsBack(overlay, x + w - 12 * k, y + 13 * k, 26 * k, {
        { "DON'T ASK ME AGAIN", function() Diplomacy.decline(realm, true) TalkScreen.refresh() end },
        { "NO", function() Diplomacy.decline(realm) TalkScreen.refresh() end },
        { "AGREE", function() Diplomacy.agree(realm) TalkScreen.refresh() end, Look.Primary },
    })
    return y + (CARD + SPACE) * k + 8 * k
end

---What the two have agreed on, how long it runs and how it ends.
local function drawHas(overlay, model, r, x, y, w)
    local k = MapStyle.scale
    y = heading("YOU HAVE", x, y, w)
    for _, accord in ipairs(r.has) do
        local kind = Accords.KINDS[accord.kind]
        local left = Told.left(Accords.left(model, accord) * 3600)
        local truce, on = accord.kind == "truce", accord.renew[r.you]
        local text = accord.notice and "Ends in " .. left .. ", notice is given"
            or truce and left .. " left. They would " .. (r.peace[accord.id] and "make peace then" or "fight on then")
            or on == false and "Ends in " .. left or left .. " left, then it goes on if both want it"
        card(x, y, w, ICONS[accord.kind] or Icon.Handshake, kind.name, text, C.UpInk)
        local buttons = {}
        if truce then
            buttons[#buttons + 1] = { on and "PEACE AFTER IT" or "FIGHT ON AFTER IT",
                function() Diplomacy.goOn(accord, not on) TalkScreen.refresh() end, on and Look.Selected or Look.Plain }
        elseif not accord.notice then
            buttons[#buttons + 1] = { on == false and "ENDS THEN" or "GOES ON",
                function() Diplomacy.goOn(accord, on == false) TalkScreen.refresh() end,
                on == false and Look.Plain or Look.Selected }
            buttons[#buttons + 1] = { "GIVE NOTICE", function() Diplomacy.leave(accord) TalkScreen.refresh() end }
        end
        local sure = talk.breaking == accord.id
        buttons[#buttons + 1] = { sure and "REALLY BREAK IT" or "BREAK IT", function()
            if sure then Diplomacy.leave(accord, true) end
            if talk then talk.breaking, talk.read = not sure and accord.id or nil, nil end
        end, Look.Sell }
        buttonsBack(overlay, x + w - 12 * k, y + 13 * k, 26 * k, buttons)
        y = y + (CARD + SPACE) * k
    end
    return y + 8 * k
end

---One thing given: its name and amount between a minus and a plus, or a button to put it on the table.
---@param gift { title: string, note: string, n: number, ladder: number[], most: number|nil, set: fun(n: number|nil) }
local function drawGift(overlay, gift, x, y, w, icon)
    local k = MapStyle.scale
    if gift.n <= 0 then
        ScreenKit.button(overlay, x, y, w, 30 * k, "+  " .. gift.title, Look.Plain,
            change(function() gift.set(gift.ladder[1]) end), 12)
        return y + 30 * k + SPACE * k
    end
    card(x, y, w, icon, gift.title .. "  " .. Told.number(gift.n), gift.note)
    local s, by = 26 * k, y + 13 * k
    ScreenKit.button(overlay, x + w - 2 * s - 18 * k, by, s, s, "−", Look.Plain,
        change(function() gift.set(step(gift.ladder, gift.n, true)) end), 14)
    ScreenKit.button(overlay, x + w - s - 12 * k, by, s, s, "+", Look.Plain,
        change(function() gift.set(step(gift.ladder, gift.n, false)) end), 14)
    return y + (CARD + SPACE) * k
end

---What is on the table: agreements for both, and what either gives.
local function drawDeal(overlay, r, x, y, w)
    local k = MapStyle.scale
    local deal = talk.deal
    y = heading("BOTH OF YOU", x, y, w)
    for i, term in ipairs(deal.terms) do
        local kind = Accords.KINDS[term.kind]
        local hours = term.kind == "truce" and Accords.TRUCE or Accords.RUNS
        card(x, y, w, ICONS[term.kind] or Icon.Handshake, kind.name,
            string.format("%s. For %d hours", kind.does, hours))
        cross(overlay, x, y, w, function(d) table.remove(d.terms, i) end)
        y = y + (CARD + SPACE) * k
    end
    local n = #r.can
    for i, kind in ipairs(r.can) do
        local bw = (w - (n - 1) * SPACE * k) / n
        ScreenKit.button(overlay, x + (i - 1) * (bw + SPACE * k), y, bw, 30 * k, "+  " .. Accords.KINDS[kind].name,
            Look.Plain, change(function(d) d.terms[#d.terms + 1] = { kind = kind } end), 12)
    end
    if n > 0 then
        y = y + (30 + SPACE) * k
    elseif #deal.terms == 0 then
        MapStyle.text("Nothing more to agree on now", 13, x, y, w, LINE * k, C.Ink3, 1, F.Italic)
        y = y + LINE * k
    end
    y = y + 8 * k
    local gap = 16 * k
    local half = (w - gap) * 0.5
    local gy = heading("YOU GIVE", x, y, half)
    local ty = heading("THEY GIVE", x + half + gap, y, half)
    gy = drawGift(overlay, { title = "Credits", note = "From your account", n = deal.give.credits or 0,
        ladder = CREDITS, set = function(v) deal.give.credits = v end }, x, gy, half, Icon.Plus)
    local good = r.good
    if good then
        gy = drawGift(overlay, { title = Told.cap(Told.good(good)), n = deal.give.n or 0, ladder = UNITS,
            note = string.format("Haulers bring it, %s cr in all", Told.number(r.cost)),
            set = function(v) deal.give.good, deal.give.n = v and good, v end }, x, gy, half, Icon.Cubes)
    end
    ty = drawGift(overlay, { title = "Credits", note = "From their treasury", n = deal.take.credits or 0,
        ladder = CREDITS, set = function(v) deal.take.credits = v end }, x + half + gap, ty, half, Icon.Plus)
    return math.max(gy, ty) + 8 * k
end

---Why some of the ways to a yes, or all of them, are out of the player's reach; nil when none is.
---@return string|nil
local function outOfReach(r)
    local off, least, why = 0, nil, nil
    for _, way in ipairs(r.ways) do
        if way.off then
            off, why = off + 1, way.off
            if way.price > r.have then least = math.min(least or way.price, way.price) end
        end
    end
    if not least then return why end
    local have = Told.number(math.floor(r.have))
    return off < #r.ways and "You have " .. have .. " cr. That is too little for the grey ones"
        or string.format("You need %s cr for that. You have %s cr", Told.number(least), have)
end

---What they say to it, and what would change that.
local function drawAnswer(overlay, r, x, y, w)
    local k = MapStyle.scale
    local shown = {
        yes = { "They would sign this", Icon.Check, C.UpInk },
        almost = { "Almost. They want one thing more", Icon.Plus, C.Warn },
        no = { "No", Icon.XMark, C.DownInk },
        empty = { "Nothing on the table yet", Icon.Info, C.Ink2, "Add an agreement or a gift" },
    }
    local a = shown[r.answer]
    local short = r.answer == "almost" and outOfReach(r)
    local h = (70 + (r.answer == "almost" and 44 or 0) + (short and 24 or 0)) * k
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(a[3], 0.08))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(a[3]))
    local ix, iw = x + 54 * k, w - 70 * k
    MapStyle.text(a[2], 20, x + 18 * k, y + 12 * k, 28 * k, 28 * k, a[3], 1, F.Icon)
    MapStyle.text(a[1], 18, ix, y + 10 * k, iw, 28 * k, a[3], 1, F.Semibold)
    local says = r.says and "“" .. r.says .. "”" or a[4]
    local note = r.answer == "no" and r.never and "  Nothing you give would change that." or ""
    MapStyle.text(MapStyle.fit(says .. note, F.Italic, 14, iw), 14, ix, y + 38 * k, iw, 22 * k, C.Ink2, 1, F.Italic)
    if r.answer ~= "almost" then return y + h + SPACE * k end
    -- The ways to a yes: what to put on top, or what to leave out.
    local by, bx, bh = y + 70 * k, ix, 30 * k
    local function word(text)
        local tw = MapStyle.font(F.Regular, 13):getSize2(text).x
        if bx + tw > ix + iw then return end
        MapStyle.text(text, 13, bx, by, tw + 4 * k, bh, C.Ink3, 1, F.Regular)
        bx = bx + tw + 10 * k
    end
    local first = true
    for _, way in ipairs(r.ways) do
        local before = (first and "They would sign" or "or") .. (way.without and "" or " with")
        local bw = MapStyle.font(F.Medium, 13):getSize2(way.text).x + 28 * k
        if bx + MapStyle.font(F.Regular, 13):getSize2(before).x + 10 * k + bw > ix + iw then break end
        word(before)
        ScreenKit.button(overlay, bx, by, bw, bh, way.text, way.off and Look.Off or Look.Selected, function()
            if not way.off and talk then talk.deal, talk.read = way.deal, nil end
        end, 13)
        bx, first = bx + bw + 10 * k, false
    end
    if short then
        MapStyle.text(MapStyle.fit(short, F.Regular, 13, iw), 13, ix, by + bh + 4 * k, iw, 22 * k, C.DownInk, 1,
            F.Regular)
    end
    return y + h + SPACE * k
end

---How sure they are, in three short marks.
local function marks(x, y, h, n, color)
    local k = MapStyle.scale
    for i = 1, 3 do
        DrawEx.SimpleRect(x + (i - 1) * 14 * k, y + h * 0.5 - 2 * k, 11 * k, 4 * k,
            MapStyle.color(i <= n and color or C.Raise))
    end
end

local BREAKING = string.format("Everyone hears of it, and for %d hours every leader trusts your word less. A truce"
    .. " breaks when you attack them. Trade rights may be ended an hour ahead, with no word broken.", Standing.FADES)
local WAYS = {
    docked = "You are at their seat: you talk to them in person.",
    radio = "Someone of theirs hears you: you talk over the radio.",
    none = "Nobody of theirs hears you here. A truce goes over the radio from anywhere. For anything else fly to a"
        .. " system with a station of theirs.",
}

---Why they say so, in their eyes, and what a word is worth.
local function drawWhy(overlay, r, x, y, w)
    local k = MapStyle.scale
    y = heading("WHY, IN THEIR EYES", x, y, w)
    local mw = 44 * k
    for i, reason in ipairs(r.reasons) do
        if i > 9 then break end
        local color = reason.good and C.UpInk or C.DownInk
        ScreenKit.sign(x, y, LINE * k, reason.good, color)
        local text = MapStyle.fit(reason.text, F.Regular, 13, w - mw - 30 * k)
        MapStyle.text(text, 13, x + 20 * k, y, w, LINE * k, C.Ink, 1, F.Regular)
        marks(x + w - mw, y, LINE * k, reason.marks, color)
        y = y + LINE * k
        DrawEx.SimpleRect(x, y - 1, w, 1, MapStyle.color(C.Line3))
    end
    if #r.reasons == 0 then
        MapStyle.text("They hardly know you", 13, x, y, w, LINE * k, C.Ink2, 1, F.Italic)
        y = y + LINE * k
    end
    if r.hidden then
        MapStyle.text("They keep one reason to themselves", 13, x, y, w, LINE * k, C.Warn, 1, F.Italic)
        y = y + LINE * k
    end
    y = heading("YOUR WORD", x, y + 14 * k, w)
    local word = r.word
    MapStyle.text(word.kept == 0 and word.broke == 0 and "You have given none yet"
        or string.format("Kept %d, broke %d", word.kept, word.broke), 13, x, y, w, LINE * k,
        word.broke > 0 and C.Warn or C.Ink, 1, F.Medium)
    y = heading("IF YOU BREAK IT", x, y + LINE * k + 14 * k, w)
    local lines = MapStyle.wrap(BREAKING, F.Regular, 13, w, 5)
    MapStyle.lines(lines, 13, x, y, w, 19 * k, C.Ink2, 1, F.Regular)
    y = heading("HOW IT REACHES THEM", x, y + #lines * 19 * k + 14 * k, w)
    lines = MapStyle.wrap(WAYS[r.way], F.Regular, 13, w, 4)
    MapStyle.lines(lines, 13, x, y, w, 19 * k, r.way == "none" and C.Warn or C.Ink2, 1, F.Regular)
    y = y + #lines * 19 * k + 8 * k
    if r.muted then
        MapStyle.text("You told them not to ask", 13, x, y, w, 26 * k, C.Ink3, 1, F.Italic)
        buttonsBack(overlay, x + w, y, 26 * k, { { "LET THEM ASK", function()
            Diplomacy.unmute(talk.realm)
            TalkScreen.refresh()
        end } })
    end
    return y
end

---A box that fades from the panel's colour at one side to nothing at the other.
---@param from number How much of it covers at its left side, 0..1
---@param to number At its right side
local function fade(x, y, w, h, from, to)
    x, w = math.floor(x), math.ceil(w)
    for i = 0, w - 1, FADE do
        local t = (i + FADE * 0.5) / w
        t = t * t * (3 - 2 * t)
        DrawEx.SimpleRect(x + i, y, math.min(FADE, w - i), h, MapStyle.color(C.Panel, from + (to - from) * t))
    end
end

---The leader, under a picture of where they live.
local function drawHead(overlay, model, page, r, x, y, w)
    local k = MapStyle.scale
    local h = math.floor(HEAD * k)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Panel))
    local px, pw = math.floor(x + w * 0.34), math.floor(w * 0.56)
    local picture, alpha = SeatPicture.of(model, page.id, page.seat, r.stations, pw, h)
    if picture then
        Imm.Image(picture, Samplers.LinearClamp, px, y, pw, h, 0, 0, 1, 1, Color(1, 1, 1, alpha))
        fade(px, y, w * 0.16, h, 1, 0)
        fade(x + w * 0.66, y, px + pw + 1 - (x + w * 0.66), h, 0, 1)
    end
    local red, green, blue = MapData.factionColor(page.id)
    local data = overlay.view.data
    DrawEx.SimpleRect(x + PAD * k, y + 44 * k, 5 * k, 84 * k, Color(red, green, blue, 1))
    Emblems.draw(model, data and data.graph, page.id, x + (PAD + 16) * k, y + 46 * k, 80 * k)
    local nx, nw = x + (PAD + 112) * k, w * 0.42 - (PAD + 112) * k
    MapStyle.text(MapStyle.fit(page.leader or page.name, F.Semibold, 22, nw), 22, nx, y + 40 * k, nw, 30 * k, C.Ink, 1,
        F.Semibold)
    local about = (page.leader and "Leader of the " .. page.name or page.head)
        .. (page.age and ", " .. page.age or "") .. (page.ways and page.ways ~= "" and ", " .. page.ways or "")
    MapStyle.text(MapStyle.fit(about, F.Regular, 14, nw), 14, nx, y + 71 * k, nw, 22 * k, C.Ink2, 1, F.Regular)
    MapStyle.lines(MapStyle.wrap("“" .. r.greeting .. "”", F.Italic, 15, nw, 2), 15, nx, y + 100 * k, nw, 21 * k, C.Ink,
        1, F.Italic)
    local s = 30 * k
    local cx, cy = x + w - s - 22 * k, y + (h - s) * 0.5
    MapStyle.close(cx, cy, s)
    ScreenKit.hotspot(overlay, cx, cy, s, s, TalkScreen.close)
    local chip = require("Modules.Map.Screens.RealmsPage").chip
    local mood = Told.MOOD[r.mood]
    local mx = cx - 14 * k - MapStyle.font(F.Medium, 11):getSize2(mood).x - 14 * k
    chip(mood, mx, cy + 5 * k, C[MOODS[r.mood]])
    if page.seatName then
        local where = "At " .. page.seatName .. (r.jumps == 0 and ", in this system" or r.jumps == 1 and ", 1 jump away"
            or r.jumps and ", " .. r.jumps .. " jumps away" or "")
        local ww = mx - 14 * k - (x + w * 0.66)
        MapStyle.text(MapStyle.fit(where, F.Regular, 13, ww), 13, x + w * 0.66, cy, ww, s, C.Ink2, 1, F.Regular, 1)
    end
end

---@param overlay MapOverlay
---@param model CivModel
---@param page RealmPage
function TalkScreen.draw(overlay, model, page, x, y, w, h)
    local k = MapStyle.scale
    local r = read(model)
    local ww = math.floor(math.min(w, WIDE * k))
    local wh = math.floor(math.min(h, HIGH * k, math.max(LOW * k, talk.high or 0)))
    x, y, w, h = math.floor(x + (w - ww) * 0.5), math.floor(y + (h - wh) * 0.5), ww, wh
    drawHead(overlay, model, page, r, x, y, w)
    local top = y + HEAD * k
    DrawEx.SimpleRect(x, top, w, h - HEAD * k, MapStyle.color(C.Panel, 0.96))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(C.Line))
    DrawEx.SimpleRect(x, top, w, 1, MapStyle.color(C.Line))
    local pad = PAD * k
    local lx, lw = x + pad, math.floor((w - 3 * pad) * SHARE)
    local rx = lx + lw + pad
    local ly = top + 14 * k
    if r.offer then ly = drawOffer(overlay, model, r, lx, ly, lw) end
    if #r.has > 0 then ly = drawHas(overlay, model, r, lx, ly, lw) end
    ly = drawDeal(overlay, r, lx, ly, lw)
    ly = drawAnswer(overlay, r, lx, ly, lw)
    local ry = drawWhy(overlay, r, rx, top + 14 * k, x + w - pad - rx)
    talk.high = math.max(ly, ry) - y + 74 * k
    -- What to do with it.
    local by, bh = y + h - 54 * k, 36 * k
    ScreenKit.button(overlay, lx, by, 110 * k, bh, "BACK", Look.Plain, TalkScreen.close, 13)
    ScreenKit.button(overlay, lx + 120 * k, by, 110 * k, bh, "CLEAR", Look.Plain, change(function()
        talk.deal = empty(r.you, talk.realm)
    end), 13)
    local waits = live():yearUnderWay()
    local ready = r.answer == "yes" and not r.short and r.way ~= "none"
    local title = r.answer == "yes" and (r.short and r.short:upper() or r.way == "none" and "NOBODY HEARS YOU HERE")
        or r.way == "docked" and "SIGN IT HERE" or "SEND IT OVER THE RADIO"
    local sw = math.max(240 * k, MapStyle.font(F.Medium, 13):getSize2(title).x + 40 * k)
    ScreenKit.button(overlay, x + w - pad - sw, by, sw, bh, title, ready and Look.Primary or Look.Off, function()
        if not ready or not talk then return end
        Diplomacy.offer(Weigh.copy(talk.deal))
        talk.deal, talk.read = empty(r.you, talk.realm), nil
    end, 13)
    if r.price > 0 or waits then
        MapStyle.text(waits and "They answer in a moment" or "You pay " .. Told.number(r.price) .. " cr", 13, lx, by,
            x + w - 2 * pad - sw - lx, bh, r.short and C.DownInk or C.Ink2, 1, F.Regular, 1)
    end
end

return TalkScreen
