-- The order form of the commodity exchange (`Commodities`): buy or sell, out of the hold or the
-- player's warehouse here, how many, at what limit price and for how long, what the order comes to
-- now, and the button that places it (`PlayerTrade:estimate`, `PlayerTrade:place`).

local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C = Style.Color
local F = Style.Font

local CommoditiesOrder = {}

-- The form's width, and its inner padding.
CommoditiesOrder.WIDTH = 420
local PAD = 20

---What the player chose on the exchange, kept by `Commodities`.
---@class CommoditiesChoice
---@field group string|nil
---@field itemId integer|nil
---@field side "buy"|"sell"
---@field from PlayerStore Where a sale's goods are
---@field quantity integer
---@field limit integer|nil Nil: the market's best price
---@field ttl number|false How long what doesn't fill at once waits in the book; false: until it fills

---A label and its value on a line of the order form.
---@param name string
---@param value string|function the value's text, or a function that adds it
---@param color Color|nil
local function formLine(name, value, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(25)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(name, 13, C.Ink2, F.Regular)
    Style.fill()
    if type(value) == "function" then value() else Style.text(value, 13, color or C.Ink, F.Number) end
    Gui:endContainer()
end

local CAP_TEXT = {
    credits = "You can't pay for more at this limit.",
    room = "Your hold has no room for more.",
    held = "You don't carry more of it.",
}

---A row of the order form: a label on the left, `add` adds the controls on the right.
---@param name string
---@param add function
local function formControls(name, add)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(34)
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(name, 13, C.Ink2, F.Regular)
    Style.fill()
    add()
    Gui:endContainer()
end

---The Buy and Sell tabs; the other side starts from its own best price.
---@param chosen CommoditiesChoice
local function drawSides(chosen)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(0)
    -- Each tab is half the form's inside (less its border and padding), less the tab's own border.
    local tabW = (CommoditiesOrder.WIDTH - 2 - 2 * PAD) / 2 - 2
    for _, side in ipairs({ "buy", "sell" }) do
        if Style.button(side:upper(), tabW, 36, chosen.side == side and Style.Button.Selected or Style.Button.Plain, 14)
            and chosen.side ~= side then
            chosen.side, chosen.limit = side, nil
        end
    end
    Gui:endContainer()
end

---Where a sale's goods come from: the chosen store, or the hold while the warehouse has none.
---@param row PlayerTradeRow
---@param chosen CommoditiesChoice
---@return PlayerStore
local function sourceOf(row, chosen)
    return row.stored > 0 and chosen.from or "hold"
end

---What the player has to trade with: the hold's room for a purchase; for a sale what the hold and the
---player's warehouse here have of the item, one of them picked to sell from, and a delivery contract's
---fee. The warehouse can be picked only while it has some, else the sale is out of the hold.
---@param row PlayerTradeRow
---@param chosen CommoditiesChoice
local function drawStock(row, chosen)
    if chosen.side == "buy" then
        formLine("Room in your hold", string.format("%s units", Style.thousands(PlayerTrade:roomFor(row.itemId))))
        return
    end
    formControls("Take from", function()
        local options = {
            { "hold", string.format("Hold · %s", Style.thousands(row.held)) },
            { "warehouse", string.format("Warehouse · %s", Style.thousands(row.stored)), row.stored == 0 },
        }
        local picked = Style.segmented(options, sourceOf(row, chosen), nil, 30)
        if picked then chosen.from = picked end
    end)
    if row.fee > 0 then formLine("Delivery contract", string.format("+%s a unit", Style.thousands(row.fee)), C.Warn) end
end

---@param ctx DockedContext
---@param row PlayerTradeRow
---@param chosen CommoditiesChoice
---@param limit integer
local function drawQuantity(ctx, row, chosen, limit)
    formControls("Quantity", function()
        local function step(title, delta)
            if Style.button(title, 36, 30, Style.Button.Plain, 12) then
                chosen.quantity = math.max(1, chosen.quantity + delta)
            end
        end
        step("−10", -10)
        step("−1", -1)
        Style.valueBox(chosen.quantity, 62)
        step("+1", 1)
        step("+10", 10)
        if Style.button("Max", 44, 30, Style.Button.Plain, 12) then
            local from = sourceOf(row, chosen)
            local most = PlayerTrade:estimate(ctx.station, row.itemId, chosen.side, math.huge, limit, from)
            chosen.quantity = math.max(1, most.quantity)
        end
    end)
end

---@param row PlayerTradeRow
---@param chosen CommoditiesChoice
---@param limit integer
local function drawLimit(row, chosen, limit)
    formControls("Limit price", function()
        -- Steps of about 1% of the price, at least a credit.
        local stepSize = math.max(1, math.floor(limit * 0.01 + 0.5))
        if Style.button("−", 28, 30, Style.Button.Plain, 14) then chosen.limit = math.max(1, limit - stepSize) end
        Style.valueBox(limit, 62)
        if Style.button("+", 28, 30, Style.Button.Plain, 14) then chosen.limit = limit + stepSize end
        Style.gap(4, 0)
        local mid = row.bid and row.ask and math.floor((row.bid + row.ask) / 2) or nil
        for _, preset in ipairs({ { "Bid", row.bid }, { "Mid", mid }, { "Ask", row.ask } }) do
            local price = preset[2]
            local look = Style.Button.Off
            if price then look = price == limit and Style.Button.Selected or Style.Button.Plain end
            if Style.button(preset[1], 38, 30, look, 12) and price then chosen.limit = price end
        end
    end)
end

---How long what doesn't fill at once waits in the book.
---@param chosen CommoditiesChoice
local function drawLifetime(chosen)
    formControls("Cancel after", function()
        local options = {}
        for _, option in ipairs(PlayerTrade.orderTtls) do options[#options + 1] = { option[1], option[2] } end
        local picked = Style.segmented(options, chosen.ttl, nil, 30)
        if picked ~= nil then chosen.ttl = picked end
    end)
end

---How the order fills now, in words.
---@param e PlayerTradeEstimate
---@return string
local function fillsText(e)
    if e.quantity == 0 then return "nothing" end
    if e.rest == 0 then
        return string.format("all %s at avg %s", Style.thousands(e.now), Style.thousands(e.nowValue / e.now))
    end
    return string.format("%s now  ·  %s rest in book", Style.thousands(e.now), Style.thousands(e.rest))
end

---What the player's standing with the market's realm adds to its tax, or takes off it; nothing when neither.
---@param e PlayerTradeEstimate
local function standingLine(e)
    if e.standingPercent == 0 then return end
    local up = e.standingPercent > 0
    formLine(string.format("Standing %s %s%.1f %% (%s)", up and "markup" or "discount", up and "+" or "-",
        math.abs(e.standingPercent), e.standing or ""), function()
        Style.money(e.standingTax, 13, up and C.Warn or C.Ink2)
    end)
end

---What lawless space adds to the station's price for the item; nothing under half a percent. It is in the
---price already, so it has no amount of its own.
---@param e PlayerTradeEstimate
local function riskLine(e)
    if e.riskPercent < 0.5 then return end
    formLine("Risk premium", string.format("+%.0f %%", e.riskPercent), C.Warn)
end

---What the order comes to: what fills now, its total, tax, standing and fees, the account after it, and a
---note on what keeps it down or waits.
---@param e PlayerTradeEstimate
---@param chosen CommoditiesChoice
---@param from PlayerStore
local function drawOutcome(e, chosen, from)
    local short = e.quantity < chosen.quantity
    formLine("Fills now", fillsText(e), short and C.Warn or C.Ink)
    formLine("Est. total", function() Style.money(e.value, 13, C.Ink) end)
    riskLine(e)
    formLine(string.format("Market tax %s%%", tostring(e.taxPercent)), function() Style.money(e.tax, 13, C.Ink2) end)
    standingLine(e)
    if e.fee > 0 then formLine("Contract fees", function() Style.money(e.fee, 13, C.Warn) end) end
    formLine("Account after", function()
        local after = PlayerManager:credits() + e.total
        Style.money(after, 13, after < PlayerManager:credits() and C.DownInk or C.UpInk)
    end)
    local note = "This order fills right away."
    if short then
        note = CAP_TEXT[e.cap] or "Less than you asked for can trade."
        if e.cap == "held" and from == "warehouse" then note = "Your warehouse has no more of it." end
    elseif e.rest > 0 then
        note = "Part of this order waits in the book until a trader meets your limit."
    end
    Gui:beginStackContainer()
    Gui:setFixedHeight(20)
    Style.text(note, 12, short and C.Warn or C.Ink3, F.Regular)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---Tells how a placed order went.
---@param ctx DockedContext
---@param record PlayerOrder
---@param paid number what the player's credits changed by
local function tell(ctx, record, paid)
    local verb = record.side == "buy" and "Bought" or "Sold"
    if record.filled == record.quantity then
        ctx.notify(string.format("%s %s %s for %s", verb, Style.thousands(record.filled), record.name,
            Style.thousands(math.abs(paid))))
    elseif record.filled > 0 then
        ctx.notify(string.format("%s %s %s now; %s wait in the book at %s", verb, Style.thousands(record.filled),
            record.name, Style.thousands(record.quantity - record.filled), Style.thousands(record.limit)))
    else
        ctx.notify(string.format("Order placed: %s %s wait in the book at %s", Style.thousands(record.quantity),
            record.name, Style.thousands(record.limit)))
    end
end

---The button that places the order for what the estimate says can trade.
---@param ctx DockedContext
---@param row PlayerTradeRow
---@param chosen CommoditiesChoice
---@param limit integer
---@param quantity integer
---@param onPlaced fun(record: PlayerOrder)
local function drawPlace(ctx, row, chosen, limit, quantity, onPlaced)
    local can = quantity > 0
    local title = string.format("%s %s", chosen.side:upper(), can and Style.thousands(quantity) or "")
    if not Style.button(title, nil, 40, can and Style.Button.Primary or Style.Button.Off, 15) or not can then return end
    local before = PlayerManager:credits()
    local record = PlayerTrade:place(ctx.station, row.itemId, chosen.side, quantity, limit, chosen.ttl,
        sourceOf(row, chosen))
    if not record then
        ctx.notify("The order couldn't be placed: the market moved.")
        return
    end
    onPlaced(record)
    tell(ctx, record, PlayerManager:credits() - before)
    ctx.refresh()
end

---Draws the order form for the chosen item.
---@param ctx DockedContext
---@param row PlayerTradeRow
---@param chosen CommoditiesChoice changed by the form's controls
---@param onPlaced fun(record: PlayerOrder) called with an order just placed
function CommoditiesOrder.draw(ctx, row, chosen, onPlaced)
    Style.beginPanel(CommoditiesOrder.WIDTH, nil)
    Style.panelHead("Create order", nil)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(7)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)

    drawSides(chosen)
    local limit = chosen.limit or PlayerTrade:startingLimit(ctx.station, row.itemId, chosen.side)
    drawStock(row, chosen)
    drawQuantity(ctx, row, chosen, limit)
    drawLimit(row, chosen, limit)
    drawLifetime(chosen)
    Style.rule()
    local from = sourceOf(row, chosen)
    local e = PlayerTrade:estimate(ctx.station, row.itemId, chosen.side, chosen.quantity, limit, from)
    drawOutcome(e, chosen, from)
    Style.fill()
    drawPlace(ctx, row, chosen, limit, e.quantity, onPlaced)
    Gui:endContainer()
    Style.endPanel()
end

return CommoditiesOrder
