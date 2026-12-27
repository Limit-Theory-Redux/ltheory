-- The intel broker's part of the Data & intel screen: each piece of intel the player holds, the latest
-- first, how the station's faction sees it, and what can be done with it: follow its lead, have a black
-- box decrypted, sell it. Where there is no broker the pieces show without prices. Data: `IntelStore`,
-- `IntelBroker` and `IntelText`, through the docked screens' cache (`DockedCache`; doc/script/intel.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
local IntelStore = require("Modules.Intel.Managers.IntelStore")
local IntelBroker = require("Modules.Intel.Managers.IntelBroker")
local IntelText = require("Modules.Intel.Managers.IntelText")

local C = Style.Color
local F = Style.Font

local IntelBrokerPanel = {}

-- Room for a title and up to three lines of detail.
local ROW_H = 80
local PAD, SPACING = 16, 10
local BUTTON_H = 32
local ACTION_W, SELL_W, WHY_W = 116, 108, 136

---@class IntelRow
---@field piece IntelPiece
---@field title string
---@field detail string
---@field age string|nil
---@field offer IntelOffer|nil
---@field follow boolean The piece can be followed
---@field followed boolean Its lead is the tracked mission

---@param station Entity
---@return IntelRow[]
local function rowsAt(station)
    local rows = {}
    for i = #IntelStore.pieces, 1, -1 do
        local piece = IntelStore.pieces[i]
        local lead = IntelBroker.leadOf(piece)
        rows[#rows + 1] = { piece = piece, title = IntelText.title(piece), detail = IntelText.detail(piece),
            age = not piece.story and IntelText.age(piece.at) or nil,
            offer = IntelBroker.offerFor(piece, station), follow = IntelBroker.canFollow(piece),
            followed = lead ~= nil and lead == MissionSystem:tracked() }
    end
    return rows
end

---What can be done with the piece besides selling it: decrypting it, or following it.
---@param ctx DockedContext
---@param row IntelRow
local function drawAction(ctx, row)
    local piece = row.piece
    if piece.locked and row.offer then
        local able = PlayerManager:credits() >= piece.fee
        local title = "Decrypt " .. Style.thousands(piece.fee)
        if Style.button(title, ACTION_W, BUTTON_H, able and Style.Button.Plain or Style.Button.Off)
            and IntelBroker.decrypt(piece, ctx.station) then
            ctx.notify(string.format("The black box of %s is open", piece.name))
        end
    elseif row.followed then
        Style.button("Tracked", ACTION_W, BUTTON_H, Style.Button.Selected)
    elseif row.follow then
        if Style.button("Track", ACTION_W, BUTTON_H) then
            ctx.notify(IntelBroker.follow(piece) and "Its lead is your tracked mission" or "It leads nowhere now")
        end
    else
        Style.gap(ACTION_W, 1)
    end
end

---@param ctx DockedContext
---@param row IntelRow
local function drawSell(ctx, row)
    local offer = row.offer
    if not offer or offer.price <= 0 then return Style.gap(SELL_W, 1) end
    local look = offer.canPay and Style.Button.Sell or Style.Button.Off
    if Style.button("Sell " .. Style.thousands(offer.price), SELL_W, BUTTON_H, look) then
        local paid = IntelBroker.sell(row.piece, ctx.station)
        if paid > 0 then ctx.notify(string.format("Sold for %s cr", Style.thousands(paid))) end
    end
end

---How the faction sees the piece, over how long ago it happened.
---@param row IntelRow
local function drawWhy(row)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WHY_W)
    Gui:setSpacing(4)
    if row.offer then
        local why = row.offer.canPay and row.offer.why or "They cannot pay"
        Style.cell(why, WHY_W, 12, C.Ink2, F.Regular, AlignHorizontal.Right)
    end
    if row.age then Style.cell(row.age, WHY_W, 12, C.Ink3, F.Regular, AlignHorizontal.Right) end
    Gui:endContainer()
end

---@param ctx DockedContext
---@param row IntelRow
---@param width number The panel's
local function drawRow(ctx, row, width)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(SPACING)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginVerticalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(4)
    Style.cutText(row.title, 14, C.Ink, F.Medium)
    Style.wrapped(row.detail, 12, C.Ink2, F.Regular, width - 2 * PAD - 3 * SPACING - WHY_W - ACTION_W - SELL_W)
    Gui:endContainer()
    drawWhy(row)
    drawAction(ctx, row)
    drawSell(ctx, row)
    Gui:endContainer()
    Style.rule()
end

---Draws the panel in the room its parent leaves.
---@param ctx DockedContext
---@param width number
function IntelBrokerPanel.draw(ctx, width)
    local rows = Cache.get("intel.pieces", rowsAt, ctx.station)
    local _, buyer = IntelBroker.at(ctx.station)
    Style.beginPanel(width, nil)
    Style.panelHead("Intel broker", buyer and "for " .. buyer or "none at this station")
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("You hold no intel. Black boxes and logs of wrecks, and the fleets, battles and enemy "
            .. "stations you see, are worth something to those they concern.", 14, C.Ink2, F.Regular, width - 80)
        Gui:endContainer()
        Style.fill()
    else
        local first, last = Style.beginList("intel", #rows, ROW_H + 1)
        for i = first, last do drawRow(ctx, rows[i], width) end
        Style.endList("intel")
    end
    Style.endPanel()
end

return IntelBrokerPanel
