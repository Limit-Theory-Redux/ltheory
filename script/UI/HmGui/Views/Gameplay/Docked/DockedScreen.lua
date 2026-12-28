-- The docked station screens: what fills the screen while the player's ship is docked. A rail on the
-- left names the station and its owner, shows the player's credits, lists the screens (ship,
-- occupation, market) and has the Undock button; a strip along the top carries the market's alerts
-- and prices, and short messages (a trade done); the chosen screen fills the rest.
--
-- With the station view on (`GameState.ui.stationView`) a visit opens on it (`StationMenu`), and the
-- screens open from there and close back to it (`open`, `close`); without it they are open all visit.
--
-- Of the screens, those not built yet are listed, dimmed, for the layout's sake and say so when
-- picked.

local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local TextField = require("UI.HmGui.Views.Gameplay.Docked.TextField")
local Commodities = require("UI.HmGui.Views.Gameplay.Docked.Commodities")
local Projects = require("UI.HmGui.Views.Gameplay.Docked.Projects")
local CargoHold = require("UI.HmGui.Views.Gameplay.Docked.CargoHold")
local Fleets = require("UI.HmGui.Views.Gameplay.Docked.Fleets")
local Contracts = require("UI.HmGui.Views.Gameplay.Docked.Contracts")
local Shipyard = require("UI.HmGui.Views.Gameplay.Docked.Shipyard")
local Finances = require("UI.HmGui.Views.Gameplay.Docked.Finances")
local FactionsScreen = require("UI.HmGui.Views.Gameplay.Docked.Factions")
local ShipOverview = require("UI.HmGui.Views.Gameplay.Docked.ShipOverview")
local Loadout = require("UI.HmGui.Views.Gameplay.Docked.Loadout")
local UndockWarning = require("UI.HmGui.Views.Gameplay.Docked.UndockWarning")
local LoadoutShips = require("UI.HmGui.Views.Gameplay.Docked.LoadoutShips")
local GlobalMarket = require("UI.HmGui.Views.Gameplay.Docked.GlobalMarket")
local DataIntel = require("UI.HmGui.Views.Gameplay.Docked.DataIntel")
local CartographicsScreen = require("UI.HmGui.Views.Gameplay.Docked.CartographicAgency")
local EntityName = require("Shared.Helpers.EntityName")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")
local LegendLore = require("Modules.Discovery.Managers.LegendLore")
local NewsSystem = require("Modules.News.Systems.NewsSystem")

local C = Style.Color
local F = Style.Font

local DockedScreen = {}

-- The layout's design size; the screen is scaled to fit the window (`scale`).
local DESIGN_W, DESIGN_H = 1920, 1080
-- How much more room than it has a screen's content must find before the frame grows back after
-- shrinking to fit it: text measures a little differently at each scale, and without the margin the
-- scale could flip between two values frame after frame.
local GROW_MARGIN = 1.02
local RAIL_W = 236
-- The rail's border, outside its width (`Style.borderSize`).
local RAIL_BORDER = 1
local TOP_H = 44
-- The padding round the content area, where the screens draw.
local CONTENT_PAD = 20

-- How long a message shows (not counting while the mouse is on it); the news feed keeps the latest
-- messages to read back.
local MESSAGE_S = 9.0
local MESSAGE_FADE_S = 0.6
local NEWS_KEPT = 50
local NEWS_W = 460

---@param station Entity
---@return boolean
local function hasMarket(station) return station:get(Economy.Marketplace) ~= nil end
---@param station Entity
---@return boolean
local function sellsShips(station) return #PlayerShipyard:offers(station) > 0 end
local function always() return true end
---@param station Entity
---@return boolean
local function isOwn(station) return PlayerStations.isOwn(station) end

-- The rail's screens by section; `draw` marks a built one, `quick` one the station's menu offers directly
-- where it says so of the station.
local SECTIONS = {
    { title = "Ship", items = {
        { name = "Cargo hold", draw = CargoHold.draw }, { name = "Loadout", draw = Loadout.draw, quick = always },
        { name = "Ship overview", draw = ShipOverview.draw }, { name = "Scanner database" },
    } },
    -- Contracts are the jobs the player does, so they sit with the occupation; Finances is money
    -- moving, so it sits with the market (BFett's tester).
    { title = "Occupation", items = {
        { name = "Fleets", draw = Fleets.draw }, { name = "Projects", draw = Projects.draw },
        { name = "Contracts", draw = Contracts.draw, quick = always },
        { name = "Factions", draw = FactionsScreen.draw },
    } },
    { title = "Market", items = {
        { name = "Commodities", draw = Commodities.draw, quick = hasMarket },
        { name = "Global market", draw = GlobalMarket.draw }, { name = "Finances", draw = Finances.draw, quick = isOwn },
        { name = "Data & intel", draw = DataIntel.draw },
        { name = "Cartographic Agency", draw = CartographicsScreen.draw },
        { name = "Shipyard", draw = Shipyard.draw, quick = sellsShips },
    } },
}

local screen = "Commodities"
-- Whether the screens were opened over the station view this visit.
local opened = false

-- The current visit: the station, the credits on arrival, and the market as last read.
local visit = { stationId = nil, creditsAtDock = 0 }
---@type DockedContext
local ctx = {
    station = nil, stationName = "", rows = {}, width = DESIGN_W - RAIL_W - 2 * RAIL_BORDER - 2 * CONTENT_PAD,
    notify = function(text) DockedScreen.notify(text) end,
    refresh = function() Cache.clear() end,
}
local ownerName = ""
---@type { text: string, left: number, hover: boolean }|nil The message showing, with its seconds left
local message = nil
---@type { text: string, at: number }[] The latest messages, the newest first, with when they came (clock seconds)
local news = {}
local unread = 0
local newsOpen = false
local clock, lastTime

---@param entity Entity|nil
---@return string
local function nameOf(entity)
    return EntityName.of(entity, "")
end

---Shows one of the built screens (a rail entry's name, such as "Commodities"), over the station view too.
---@param name string
---@return boolean shown False for a screen that isn't built
function DockedScreen.show(name)
    for _, section in ipairs(SECTIONS) do
        for _, item in ipairs(section.items) do
            if item.name == name and item.draw then
                screen, opened = name, true
                LoadoutShips.setOpen(false)
                return true
            end
        end
    end
    return false
end

---Opens a screen as the player does (nil: the one used last).
---@param name string|nil
function DockedScreen.open(name)
    local wasOpen = DockedScreen.isOpen()
    if DockedScreen.show(name or screen) then
        ScreenEvents:report(wasOpen and "tab" or "menuOpen")
        require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "screen:" .. screen })
    end
end

---Closes the screens, back to the station view. False without one, or with the screens closed.
---@return boolean closed
function DockedScreen.close()
    if not opened or not DockedScreen.isOpen() or not GameState.ui.stationView then return false end
    opened, newsOpen = false, false
    if message then message.hover = false end
    TextField.reset()
    ScreenEvents:report("menuClose")
    return true
end

---Whether the screens show: docked, and opened over the station view or without one.
---@return boolean
function DockedScreen.isOpen()
    return visit.stationId ~= nil and (opened or not GameState.ui.stationView)
end

---The station docked at, its name and its owner's; nil when not docked.
---@return Entity|nil station, string name, string owner
function DockedScreen.place()
    local station = visit.stationId and ctx.station
    if not station or not Registry:hasEntity(station) then return nil, "", "" end
    return station, ctx.stationName, ownerName
end

---The names of the screens the station's menu offers directly, in the rail's order.
---@param station Entity
---@return string[]
function DockedScreen.quick(station)
    local names = {}
    for _, section in ipairs(SECTIONS) do
        for _, item in ipairs(section.items) do
            if item.quick and item.quick(station) then names[#names + 1] = item.name end
        end
    end
    return names
end

---Adds a line to the news feed alone.
---@param text string
function DockedScreen.tell(text)
    table.insert(news, 1, { text = text, at = clock and clock:getElapsed() or 0 })
    if #news > NEWS_KEPT then news[#news] = nil end
    if not newsOpen then unread = unread + 1 end
end

---The messages in the news feed, the latest first, each with how many seconds ago it came.
---@return { text: string, ago: number }[]
function DockedScreen.messages()
    local now, out = clock and clock:getElapsed() or 0, {}
    for i, item in ipairs(news) do out[i] = { text = item.text, ago = now - item.at } end
    return out
end

---Shows a short message for a few seconds, in the top strip or by the station's menu, and keeps it in the feed.
---@param text string
function DockedScreen.notify(text)
    message = { text = text, left = MESSAGE_S, hover = false }
    DockedScreen.tell(text)
end

---The message showing, and how much of it (0..1, it fades out), its time moved on by `dt` seconds.
---@param dt number
---@return string|nil text, number alpha
function DockedScreen.message(dt)
    if message and not message.hover then
        message.left = message.left - dt
        if message.left <= 0 then message = nil end
    end
    if not message then return nil, 0 end
    return message.text, math.min(1, message.left / MESSAGE_FADE_S)
end

---Follows the docking: a new visit starts when the ship docks at a station (its trades list starts
---empty, the credits change counts from there). Call every frame with the station the ship is docked
---at, or nil.
---@param station Entity|nil
function DockedScreen.update(station)
    local id = station and station.id or nil
    if id == visit.stationId then return end
    visit.stationId, opened = id, false
    if not station then return end
    visit.creditsAtDock = PlayerManager:credits()
    Cache.clear()
    TextField.reset()
    message = nil
    ctx.station, ctx.stationName = station, nameOf(station)
    local faction = FactionManager:factionOf(station)
    local data = faction and faction:get(Factions.Faction)
    ownerName = data and data:getName() or "Independent"
    Commodities.resetVisit()
    -- What happened in the galaxy, the most important on top.
    local articles = NewsSystem:hearAt(station)
    for i = #articles, 1, -1 do DockedScreen.tell(articles[i].paper .. ": " .. articles[i].paras[1]) end
    LoadoutShips.show(nil)
    -- The docks tell a story of the place's past the player has not heard.
    local story = LegendLore.heardAt(station)
    if story then DockedScreen.notify(story) end
    -- The realm hails a player who owes it a fine.
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    for _, due in ipairs(LawSystem:duesAt(station)) do
        if due.factor == 1 then
            DockedScreen.notify(string.format("%s hails you: you owe it %s cr. Settle on the Factions screen, or it "
                .. "becomes a bounty.", due.name, Style.thousands(due.credits)))
        end
    end
end

-- The scale the frame was drawn at last frame, and the `wanted` scale it was found for.
local shownScale, shownWanted = nil, nil
-- The room the frame's content asked for last frame, in design pixels.
local asked = { w = 0, h = 0 }
-- How far past the window a screen may measure and still count as fitting, in design pixels: at a
-- fractional scale HmGui rounds text up to whole screen pixels, so a screen that fits can measure a
-- pixel or two over; the frame then shrinks by too little to show.
local FIT_SLACK = 2

---Design pixels to screen pixels as the layout asks for them: the 1920 x 1080 layout fits the
---window; the UI Scale setting can shrink it (more room) but not enlarge it, since the screens fill
---that area.
---@return number
local function wantedScale()
    local fit = math.min(Window:width() / DESIGN_W, Window:height() / DESIGN_H)
    return fit * math.min(1, GameState.ui.hudScale)
end

---Design pixels to screen pixels as the frame is drawn: the `wanted` scale, unless the screen's
---content needs more room than that, as HmGui measured it last frame (`needed`, in screen pixels at
---the last frame's scale): then it shrinks until it fits, so nothing runs off the window. A new
---`wanted` scale (the window or the UI Scale changed) starts over from it. Otherwise the frame grows
---back only past `GROW_MARGIN`, so it can stay up to that much under `wanted`.
---@param wanted number
---@param needed Vec2f the frame's minimum size last frame
---@return number
local function scale(wanted, needed)
    if wanted ~= shownWanted then
        shownScale, shownWanted = nil, wanted
    end
    local w, h = Window:width(), Window:height()
    local target = wanted
    if shownScale and needed.x > 0 and needed.y > 0 then
        target = math.min(wanted, w * shownScale / needed.x, h * shownScale / needed.y)
    end
    if not shownScale or target < shownScale or target > shownScale * GROW_MARGIN then
        shownScale = target
    end
    return shownScale
end

---Whether the screen drawn last frame fit the window at the scale the layout asks for, so the frame
---didn't shrink for it; and the room it asked for, in design pixels. A screen fits the content
---area's width (`DockedContext.width`) and the window's height, and a list longer than that scrolls
---(`Style.beginList`).
---@return boolean fits, number width, number height
function DockedScreen.fits()
    local wanted = wantedScale()
    local fits = asked.w <= Window:width() / wanted + FIT_SLACK and asked.h <= Window:height() / wanted + FIT_SLACK
    return fits, asked.w, asked.h
end

------------------------------------------------------------------------------
-- The rail

local function drawRail()
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(RAIL_W)
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setBackgroundColor(C.Rail)
    Gui:setBorderWidth(RAIL_BORDER)
    Gui:setBorderColor(C.Line3)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

    -- Where the ship is docked, and the player's credits.
    Gui:beginVerticalContainer()
    Gui:setPadding(22, 26)
    Gui:setSpacing(4)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Style.text("DOCKED AT", 25, C.Ink, F.Regular)
    Style.gap(0, 6)
    Style.text(ctx.stationName:upper(), 16, C.Ink, F.Semibold)
    Style.text(ownerName, 13, C.Ink2, F.Italic)
    Style.gap(0, 12)
    Gui:beginVerticalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setSpacing(2)
    local credits = PlayerManager:credits()
    Style.money(credits, 17, C.Ink)
    local delta = credits - visit.creditsAtDock
    if math.abs(delta) >= 1 then
        Style.text(Style.signed(delta), 12, delta > 0 and C.UpInk or C.DownInk, F.Number)
    end
    -- What the projects' pools set aside of it.
    local aside = require("Modules.Player.Managers.PlayerOperations"):setAside()
    if aside >= 1 then
        Style.text(string.format("%s in pools", Style.thousands(math.floor(aside))), 11, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    Gui:endContainer()
    Style.rect(nil, 1, C.Line2)
    Gui:setMargin(18, 0)

    -- The screens.
    for _, section in ipairs(SECTIONS) do
        Gui:beginStackContainer()
        Gui:setPadding(26, 0)
        Gui:setFixedHeight(56)
        Style.text(section.title:upper(), 19, C.Ink, F.Medium)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
        Gui:endContainer()
        Style.gap(0, 8)
        for _, item in ipairs(section.items) do
            local active = item.name == screen
            Gui:beginStackContainer()
            Gui:setFixedHeight(32)
            local hover = Style.hover()
            Gui:setBackgroundColor(active and C.HoloDim or (hover and C.Raise or C.Clear))
            if active then
                Style.rect(3, nil, C.Holo)
                Gui:setHorizontalAlignment(AlignHorizontal.Left)
            end
            local color = active and C.Cyan or (item.draw and C.Ink2 or Color(C.Ink3.r, C.Ink3.g, C.Ink3.b, 0.75))
            Style.text(item.name:upper(), 12, color, F.Medium)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginLeft(40)
            Gui:endContainer()
            if hover and Style.clicked() then
                if item.draw then
                    DockedScreen.open(item.name)
                else
                    ScreenEvents:report("deny")
                    DockedScreen.notify(string.format("%s: not built yet", item.name))
                end
            end
        end
    end

    Style.fill()
    Style.rect(nil, 1, C.Line2)
    Gui:setMargin(18, 0)
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 22)
    Gui:setSpacing(10)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if GameState.ui.stationView and Style.button("BACK", nil, 34, Style.Button.Plain, 13) then DockedScreen.close() end
    UndockWarning.draw()
    if Style.button("UNDOCK", nil, 46, Style.Button.Primary, 15) then PlayerDockingSystem:undock() end
    Gui:endContainer()
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The top strip

-- How many of the market's items the strip shows.
local TICKER_ITEMS = 8

---The market's prices: each item's last trade and its change over the latest trades. They take what
---the rest of the strip leaves and ask for no width (see `Style.rect`), so a long message never widens
---the frame: the prices past the edge are cut instead.
local function drawTicker()
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(26)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    for i = 1, math.min(TICKER_ITEMS, #ctx.rows) do
        local row = ctx.rows[i]
        local history = row.history
        local n = #history
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(row.name:upper(), 11, C.Ink, F.Semibold)
        local price = n > 0 and history[n].price or row.ask or row.bid
        Style.text(price and Style.thousands(price) or "–", 12, C.Ink2, F.Number)
        if n >= 2 then
            local first = history[math.max(1, n - 29)].price
            local ratio = first > 0 and (history[n].price - first) / first or 0
            local up = ratio >= 0
            Style.icon(up and Style.Icon.CaretUp or Style.Icon.CaretDown, 9, up and C.UpInk or C.DownInk)
            Style.text(Style.percent(ratio), 11, up and C.UpInk or C.DownInk, F.Number)
        end
        Gui:endContainer()
    end
    Gui:endContainer()
end

local function drawTopStrip()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(TOP_H)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setPadding(16, 0)
    Gui:setSpacing(26)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)

    -- The first item the market runs short of, as an alert.
    for _, row in ipairs(ctx.rows) do
        local c = row.conditions
        if c and c.lowSupply then
            local alert = string.format("%s: %s supply is short", ctx.stationName, row.name)
            Style.chip(alert, C.Warn, C.WarnDim, Style.Icon.Warning, 13)
            break
        end
    end
    drawTicker()
    -- The latest message, fading out at the end of its time (it waits while the mouse is on it, and
    -- the cross closes it); it covers nothing there.
    if message then
        local alpha = math.min(1, message.left / MESSAGE_FADE_S)
        Gui:beginHorizontalContainer()
        message.hover = Style.hover()
        Gui:setPadding(12, 5)
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:setBackgroundColor(Color(C.PanelHi.r, C.PanelHi.g, C.PanelHi.b, 0.95 * alpha))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(Color(C.Holo.r, C.Holo.g, C.Holo.b, 0.6 * alpha))
        Style.icon(Style.Icon.Check, 11, Color(C.Cyan.r, C.Cyan.g, C.Cyan.b, alpha))
        Style.text(message.text, 13, Color(C.Ink.r, C.Ink.g, C.Ink.b, alpha), F.Medium)
        if Style.button("×", 22, 20, Style.Button.Plain, 13) then message = nil end
        Gui:endContainer()
    end
    -- The news feed: every message of this session, to read back.
    local look = newsOpen and Style.Button.Selected or Style.Button.Plain
    if Style.button(unread > 0 and string.format("NEWS  %d", unread) or "NEWS", 74, 26, look, 12) then
        newsOpen = not newsOpen
        unread = 0
    end
    -- The key hint, when no message needs the room.
    if not message then Style.text("J  UNDOCK", 11, C.Ink3, F.Medium) end
    Gui:endContainer()
    Style.rule()
end

---How long ago a news item came, in words.
---@param seconds number
---@return string
local function ago(seconds)
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return string.format("%d min ago", math.floor(seconds / 60)) end
    return string.format("%d h ago", math.floor(seconds / 3600))
end

---The news feed, open over the top right of the screen: the latest messages, the newest first.
local function drawNews()
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(NEWS_W)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:beginHorizontalContainer()
    Gui:setPadding(14, 10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("NEWS FEED", 13, C.Ink, F.Medium)
    Style.fill()
    if #news > 0 and Style.button("Clear", 56, 24, Style.Button.Plain, 12) then news = {} end
    if Style.button("×", 26, 24, Style.Button.Plain, 13) then newsOpen = false end
    Gui:endContainer()
    Style.rule()
    if #news == 0 then
        Gui:beginStackContainer()
        Gui:setPadding(14, 14)
        Style.placeholder("Nothing yet: orders, contracts and projects report here.", nil, 12)
        Gui:endContainer()
    end
    local now = clock and clock:getElapsed() or 0
    for i = 1, math.min(#news, 14) do
        local item = news[i]
        Gui:beginHorizontalContainer()
        Gui:setPadding(14, 7)
        Gui:setSpacing(12)
        Style.cell(ago(now - item.at), 78, 11, C.Ink3, F.Number)
        Style.wrapped(item.text, 13, C.Ink, F.Regular, NEWS_W - 130)
        Gui:endContainer()
        Style.rule(C.Line3)
    end
    Gui:endContainer()
end

------------------------------------------------------------------------------

---Draws the docked screens over the whole window. Call while docked (after `update`).
function DockedScreen.draw()
    clock = clock or TimeStamp.Now()
    local now = clock:getElapsed()
    local dt = lastTime and math.min(0.1, now - lastTime) or 0
    lastTime = now
    Cache.tick(dt)
    DockedScreen.message(dt)

    local station = ctx.station
    if not station or not Registry:hasEntity(station) then return end
    ctx.rows = Cache.get("market.rows:" .. station.id, PlayerTrade.rows, PlayerTrade, station)

    Gui:beginStackContainer()
    local wanted = wantedScale()
    local minSize = Gui:containerMinSize()
    if shownScale then asked.w, asked.h = minSize.x / shownScale, minSize.y / shownScale end
    Gui:setScale(scale(wanted, minSize)) -- before the children, so everything in it is in design pixels
    -- At the wanted scale: a column sized from it must not grow as the frame shrinks to fit, or the
    -- frame would chase it.
    ctx.width = Window:width() / wanted - RAIL_W - 2 * Style.borderSize(RAIL_BORDER, wanted) - 2 * CONTENT_PAD
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(Color(C.Void.r, C.Void.g, C.Void.b, 0.94))

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    drawRail()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    drawTopStrip()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(CONTENT_PAD, CONTENT_PAD)
    for _, section in ipairs(SECTIONS) do
        for _, item in ipairs(section.items) do
            if item.name == screen and item.draw then item.draw(ctx) end
        end
    end
    if newsOpen then drawNews() end
    TextField.endFrame()
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    Gui:endContainer()
end

return DockedScreen
