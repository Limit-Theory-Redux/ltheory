-- The Cartographic Agency screen of the docked station screens (doc/script/discovery.md): the exploration
-- data the player can sell here (surveyed and mapped things, a first discovery for more), with a
-- button that sells it all; the charts the agency sells (the system's bodies and stations located or
-- surveyed, the outlines of the systems round the ones the player knows, star charts of the unvisited
-- systems linked to this one); and the player's first
-- discoveries. Data: `Cartographics`, read again every `REFRESH_FRAMES` draws. With discovery off
-- there is nothing to find, and it says so.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Cartographics = require("Modules.Discovery.Managers.Cartographics")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

local C = Style.Color
local F = Style.Font

local CartographicsScreen = {}

local REFRESH_FRAMES = 30
local DATA_COLUMNS = { { "Data", nil }, { "Kind", 120 }, { "Level", 110 }, { "Pays", 110, AlignHorizontal.Right } }
local MAX_ROWS = 14

local cache = { rows = {}, firsts = {}, charts = {}, left = 0 }

local CHARTS = {
    { kind = "chart", title = "System chart", text = "Where every body and station of this system is." },
    { kind = "survey", title = "System survey", text = "Every body and station of this system, surveyed." },
    { kind = "outlines", title = "Neighbouring systems", text = "Where the systems linked to those you know lie." },
    { kind = "starcharts", title = "Star charts", text = "The bodies and stations of the unvisited systems linked to this one." },
}

local function refresh()
    cache.rows, cache.firsts = Cartographics.sellable(), Cartographics.firsts()
    cache.charts = {}
    for _, c in ipairs(CHARTS) do cache.charts[c.kind] = #Cartographics.chartOf(c.kind) end
    cache.left = REFRESH_FRAMES
end

local function drawSell(ctx)
    local total = 0
    for _, row in ipairs(cache.rows) do total = total + row.price end
    Style.beginPanel(nil, nil)
    Style.panelHead("Sell survey data", string.format("%d entries", #cache.rows), function()
        Style.money(total, 15, total > 0 and C.UpInk or C.Ink3)
    end)
    if #cache.rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("Nothing to sell: scan the system (H in flight), pinpoint what it hears and fly close to survey it.",
            14, C.Ink2, F.Regular, 640)
        Gui:endContainer()
    else
        Style.columnHeads(DATA_COLUMNS)
        for i, row in ipairs(cache.rows) do
            if i > MAX_ROWS then
                Gui:beginHorizontalContainer()
                Gui:setPadding(16, 8)
                Style.text(string.format("+ %d more", #cache.rows - MAX_ROWS), 12, C.Ink3, F.Italic)
                Gui:endContainer()
                break
            end
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(34)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(row.name .. (row.first and "  ·  first discovery" or ""), nil, 13, row.first and C.Gold or C.Ink, F.Medium)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Style.cell((row.what:gsub("^%l", string.upper)), 120, 13, C.Ink2, F.Regular)
            Style.cell(DiscoveryDefs.levelName(row.level), 110, 13, C.Ink2, F.Regular)
            Style.cell(Style.thousands(row.price), 110, 13, C.UpInk, F.Number, AlignHorizontal.Right)
            Gui:endContainer()
            Style.rule()
        end
    end
    Style.fill()
    Gui:beginHorizontalContainer()
    Gui:setPadding(16, 12)
    Style.fill()
    if Style.button("SELL ALL", 140, 32, total > 0 and Style.Button.Primary or Style.Button.Off, 13) and total > 0 then
        local paid, count = Cartographics.sellAll(ctx.station)
        ctx.notify(string.format("The agency bought %d survey records for %s cr", count, Style.thousands(paid)))
        cache.left = 0
    end
    Gui:endContainer()
    Style.endPanel()
end

local function drawBuy(ctx)
    Style.beginPanel(560, nil)
    Style.panelHead("Buy charts", "bought data never sells")
    local credits = PlayerManager:credits()
    for _, c in ipairs(CHARTS) do
        local price, teaches = Cartographics.chartPrice(c.kind), cache.charts[c.kind] or 0
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(64)
        Gui:setPadding(16, 0)
        Gui:setSpacing(12)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:beginVerticalContainer()
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Style.text(c.title, 14, C.Ink, F.Semibold)
        Style.text(teaches > 0 and string.format("%s  ·  %d new", c.text, teaches) or "You know all it shows.", 12, C.Ink3, F.Regular)
        Gui:endContainer()
        local can = teaches > 0 and credits >= price
        if Style.button(Style.thousands(price) .. " cr", 110, 30, can and Style.Button.Primary or Style.Button.Off, 12) and can then
            local ok, learned = Cartographics.buy(c.kind)
            if ok then ctx.notify(string.format("%s bought: %d new on your map", c.title, learned)) end
            cache.left = 0
        end
        Gui:endContainer()
        Style.rule()
    end
    Style.panelHead("First discoveries", string.format("%d", #cache.firsts))
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 10)
    Gui:setSpacing(6)
    if #cache.firsts == 0 then
        Style.wrapped("None yet: be the first to survey a signal, or to map a body up close.", 12, C.Ink3, F.Regular, 500)
    end
    for i, f in ipairs(cache.firsts) do
        if i > 8 then break end
        Style.text(string.format("%s  ·  %s", f.name, f.what), 13, C.Gold, F.Medium)
    end
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

---Draws the Cartographic Agency screen into the content area.
---@param ctx DockedContext
function CartographicsScreen.draw(ctx)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("CARTOGRAPHIC AGENCY", 22, C.Ink, F.Semibold)
    if not Knowledge:enabled() then
        Style.wrapped("Everything is charted in this game: discovery is off (New Game, Known Space).", 14, C.Ink2, F.Regular, 800)
        Gui:endContainer()
        return
    end
    cache.left = cache.left - 1
    if cache.left <= 0 then refresh() end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawSell(ctx)
    drawBuy(ctx)
    Gui:endContainer()
    Gui:endContainer()
end

return CartographicsScreen
