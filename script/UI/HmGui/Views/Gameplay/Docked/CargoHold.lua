-- The Cargo hold screen of the docked station screens: what the player's ship carries, and selling it
-- here. The hold lists each stack with what it weighs and its worth at this station's bid; the transfer
-- panel sells a chosen quantity of the picked stack into the station's bids at once
-- (`PlayerTrade:sell`), and shows what a unit weighs, what the player paid against the bid here, a
-- delivery contract's fee, the stack's worth and the best bid in the system. Orders at a limit price
-- are the Commodities screen's, which a button opens on the item.
-- Data: `PlayerManager:cargo`, the market's rows and `PlayerIntel:market` (doc/script/player.md); the
-- hold and the sale's estimate are read through the docked screens' cache (`DockedCache`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Items = require("Shared.Registries.Items")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local NameComponent = require("Modules.Core.Components.NameComponent")

local C = Style.Color
local F = Style.Font

local CargoHold = {}

-- The transfer panel's width, the gap between the panels, the panels' inner padding, a stack's row
-- height and its code tile's size.
local TRANSFER_W, GAP, PAD, ROW_H, TILE_W, TILE_H = 400, 16, 20, 54, 46, 32
-- The quantity a newly picked stack starts at (all of it when it is smaller).
local START_QUANTITY = 10
-- A stack row's ground, and its code tile's.
local ROW_GROUND = Style.rgb("28384a", 0.45)
local TILE_GROUND = Color(0, 0, 0, 0.25)

-- What the player picked, kept while the game runs.
local chosen = { itemId = nil, quantity = START_QUANTITY }

---@class CargoStack
---@field itemId integer
---@field name string
---@field group string The item's group, such as "Raw Materials"
---@field count integer
---@field unitMass number
---@field row PlayerTradeRow|nil This station's market for the item

---The stacks in the hold by name, the mass they come to and the hold's capacity.
---@param rows PlayerTradeRow[] the station's market
---@return CargoStack[] stacks, number used, number capacity
local function readHold(rows)
    local cargo, used, capacity = PlayerManager:cargo()
    local market = {}
    for _, row in ipairs(rows) do market[row.itemId] = row end
    local list = {}
    for itemId, count in pairs(cargo) do
        local definition = Items:getDefinition(itemId)
        list[#list + 1] = {
            itemId = itemId, name = PlayerTrade:itemName(itemId), count = count, row = market[itemId],
            group = definition and definition.group or "", unitMass = definition and definition.mass or 0,
        }
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list, used, capacity
end

---A short code for an item's tile: the initials of a name of several words ("Iron Ore": "IO"), or the
---first three letters of a single word ("Hydrogen": "HYD").
---@param name string
---@return string
local function itemCode(name)
    local initials = {}
    for word in name:gmatch("%a+") do initials[#initials + 1] = word:sub(1, 1) end
    if #initials > 1 then return table.concat(initials, "", 1, math.min(3, #initials)):upper() end
    return name:sub(1, 3):upper()
end

---The best bid for an item at any market in the system, or nil when none bids for it.
---@param itemId integer
---@return PlayerMarketPrice|nil
local function bestBidInSystem(itemId)
    for _, row in ipairs(Cache.get("intel.market", PlayerIntel.market, PlayerIntel)) do
        if row.itemId == itemId then return row.bestBid end
    end
    return nil
end

------------------------------------------------------------------------------
-- The hold

---How full the hold is by mass: a bar `width` pixels wide, then the mass over the capacity and the share.
---@param used number
---@param capacity number
---@param width number
local function drawFill(used, capacity, width)
    local share = capacity > 0 and used / capacity or 0
    local color = C.Holo
    if share > 1 then color = C.Down elseif share > 0.85 then color = C.Warn end
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 10)
    Gui:setBackgroundColor(C.Line3)
    Gui:rect()
    Gui:setFixedSize(width * math.min(1, share), 10)
    Gui:setBackgroundColor(color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(width)
    Style.text(string.format("%s / %s", Style.mass(used), Style.mass(capacity)), 12, C.Ink2, F.Number)
    Style.fill()
    Style.text(string.format("%d%% full", math.floor(share * 100 + 0.5)), 12, C.Ink2, F.Number)
    Gui:endContainer()
end

---An item's code in a small bordered tile.
---@param name string
local function drawTile(name)
    Gui:beginStackContainer()
    Gui:setFixedSize(TILE_W, TILE_H)
    Gui:setBackgroundColor(TILE_GROUND)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    Style.text(itemCode(name), 11, C.Ink2, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---Adds a stack's row: its code tile, its name, group and mass, a delivery contract's fee here, how
---many it holds and their worth at the bid here. Returns true when it was clicked.
---@param stack CargoStack
---@param selected boolean
---@return boolean clicked
local function drawStack(stack, selected)
    local row = stack.row
    Gui:beginStackContainer()
    Gui:setFixedHeight(ROW_H)
    local hover = Style.hover()
    Gui:setBackgroundColor(selected and C.HoloDim or ROW_GROUND)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(selected and C.Holo or (hover and C.Line2 or C.Line))

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(12, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    drawTile(stack.name)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text(stack.name, 15, C.Ink, F.Medium)
    Style.text(string.format("%s · %s", stack.group, Style.mass(stack.unitMass * stack.count)), 12, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.fill()
    if row and row.fee > 0 then Style.chip("+" .. Style.thousands(row.fee), C.Warn, C.WarnDim, Style.Icon.Truck, 11) end
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.text("×" .. Style.thousands(stack.count), 15, C.Ink, F.Number)
    if row and row.bid then
        Style.money(row.bid * stack.count, 12, C.Ink3)
    else
        Style.text("no bid here", 11, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    Gui:endContainer()

    -- The picked stack's mark along its left edge.
    if selected then
        Style.rect(3, nil, C.Cyan)
        Gui:setHorizontalAlignment(AlignHorizontal.Left)
    end
    Gui:endContainer()
    return hover and Style.pressed()
end

---The hold's panel: the ship, how full the hold is and its stacks. Returns the stack clicked, if any.
---@param list CargoStack[]
---@param used number
---@param capacity number
---@param width number the panel's width, as the content area leaves it
---@return CargoStack|nil clicked
local function drawHold(list, used, capacity, width)
    local clicked = nil
    Style.beginPanel(nil, nil)
    local ship = PlayerManager:getShip()
    Style.panelHead("Ship hold", ship and PlayerShipInfo:nameOf(ship, ship:get(NameComponent)) or "")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(6)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawFill(used, capacity, width - 2 - 2 * PAD)
    Style.gap(nil, 6)
    if #list == 0 then
        Style.placeholder("The hold is empty. Buy goods on the Commodities screen.", 600, 14)
    end
    for _, stack in ipairs(list) do
        if drawStack(stack, stack.itemId == chosen.itemId) then clicked = stack end
    end
    Style.fill()
    Gui:endContainer()
    Style.endPanel()
    return clicked
end

------------------------------------------------------------------------------
-- The transfer panel

---A label and its value on a line of the transfer panel; `value` is a text, or a function that adds it.
---@param label string
---@param value string|function
---@param color Color|nil
local function info(label, value, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(24)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label, 130, 13, C.Ink3, F.Regular)
    if type(value) == "function" then value() else Style.text(value, 13, color or C.Ink, F.Number) end
    Gui:endContainer()
end

---Sells up to `quantity` of an item from the hold into the station's bids at the best one's price, as
---Sell on the exchange does, and says how it went. Returns how many sold.
---@param ctx DockedContext
---@param itemId integer
---@param quantity integer
---@return integer sold
function CargoHold.sell(ctx, itemId, quantity)
    local before = PlayerManager:credits()
    local sold = PlayerTrade:sell(ctx.station, itemId, quantity)
    local name = PlayerTrade:itemName(itemId)
    if sold > 0 then
        ctx.notify(string.format("Sold %s %s for %s", Style.thousands(sold), name,
            Style.thousands(PlayerManager:credits() - before)))
    else
        ctx.notify(string.format("Nobody here bought the %s: the market moved.", name))
    end
    ctx.refresh()
    return sold
end

---The quantity's controls: steps, the number, Max, and a slider under them.
---@param stack CargoStack
---@param width number
local function drawQuantity(stack, width)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(32)
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Quantity", 13, C.Ink2, F.Regular)
    Style.fill()
    if Style.button("−", 28, 30, Style.Button.Plain, 14) then chosen.quantity = math.max(1, chosen.quantity - 1) end
    Style.valueBox(chosen.quantity, 72)
    if Style.button("+", 28, 30, Style.Button.Plain, 14) then
        chosen.quantity = math.min(stack.count, chosen.quantity + 1)
    end
    if Style.button("Max", 48, 30, Style.Button.Plain, 12) then chosen.quantity = stack.count end
    Gui:endContainer()
    local moved = Style.slider("cargo.quantity", chosen.quantity, 1, stack.count, width)
    if moved then chosen.quantity = moved end
end

---What selling the picked stack here comes to: its unit mass, what the player paid against the bid
---here, a delivery contract's fee, the stack's worth, the sale's total and the best bid in the system.
---@param ctx DockedContext
---@param stack CargoStack
---@param estimate PlayerTradeEstimate|nil the sale of the chosen quantity at the bid here
local function drawFigures(ctx, stack, estimate)
    local row = stack.row
    local bid = row and row.bid
    info("Mass", Style.mass(stack.unitMass) .. " per unit")
    local paid = PlayerTrade:averagePaid(stack.itemId)
    if paid then
        info("You paid", function()
            Style.text(Style.thousands(paid) .. " avg", 13, C.Ink, F.Number)
            -- Goods that cost nothing have no change to show against the bid.
            if bid and paid > 0 then
                local change = (bid - paid) / paid
                local up = change >= 0
                Style.text((up and "+" or "−") .. Style.percent(change), 13, up and C.UpInk or C.DownInk, F.Number)
            end
        end)
    end
    info("Bid here", bid and Style.thousands(bid) or "none", bid and C.Ink or C.Ink3)
    if row and row.fee > 0 then
        info("Delivery contract", string.format("+%s a unit", Style.thousands(row.fee)), C.Warn)
    end
    info("Stack value", function()
        if bid then Style.money(bid * stack.count, 13, C.Ink) else Style.text("–", 13, C.Ink3, F.Number) end
    end)
    if estimate and estimate.now > 0 then
        info("This sale", function() Style.money(estimate.total, 13, C.UpInk) end)
    end
    local best = bestBidInSystem(stack.itemId)
    info("Best bid", function()
        if not best or not best.bid then
            Style.text("none in the system", 13, C.Ink3, F.Regular)
            return
        end
        Style.text(Style.thousands(best.bid), 13, C.Ink, F.Number)
        local here = ctx.station and best.station == ctx.station
        Style.text(here and "here" or best.stationName, 12, C.Ink3, F.Regular)
    end)
end

---What the picked stack is: where it is, its name and how many.
---@param stack CargoStack
local function drawPicked(stack)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text("In cargo hold", 12, C.Ink3, F.Regular)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(stack.name, 17, C.Ink, F.Medium)
    Style.text("×" .. Style.thousands(stack.count), 15, C.Ink3, F.Number)
    Gui:endContainer()
    Gui:endContainer()
end

---Opens the item on the Commodities screen, for an order at a limit price.
---@param itemId integer
local function openOnCommodities(itemId)
    local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
    local Commodities = require("UI.HmGui.Views.Gameplay.Docked.Commodities")
    Commodities.choose(itemId)
    DockedScreen.show("Commodities")
end

---The sale's buttons, Sell on the exchange and Order on Commodities, and why less sells than chosen.
---The sale goes into the bids at the best one's price, as `PlayerTrade:sell` sells. Returns what
---selling the chosen quantity comes to, or nil when nobody bids for it here.
---@param ctx DockedContext
---@param stack CargoStack
---@param width number
---@return PlayerTradeEstimate|nil
local function drawSale(ctx, stack, width)
    local bid = stack.row and stack.row.bid
    local estimate = nil
    if bid then
        local key = "cargo.sale:" .. ctx.station.id .. ":" .. stack.itemId .. ":" .. chosen.quantity .. ":" .. bid
        estimate = Cache.get(key, PlayerTrade.estimate, PlayerTrade, ctx.station, stack.itemId, "sell",
            chosen.quantity, bid)
    end
    local sells = estimate and estimate.now or 0
    local title = "Sell on the exchange"
    if sells > 0 then title = string.format("Sell %s on the exchange", Style.thousands(sells)) end
    if Style.button(title, nil, 36, sells > 0 and Style.Button.Sell or Style.Button.Off, 13) and sells > 0 then
        CargoHold.sell(ctx, stack.itemId, sells)
    end
    if Style.button("Order on Commodities  ›", nil, 30, Style.Button.Plain, 12) then
        openOnCommodities(stack.itemId)
    end
    if not bid then
        Style.placeholder("Nobody bids for it here. Place a sell order on Commodities to wait for a buyer.", width, 12)
    elseif sells < chosen.quantity then
        Style.wrapped(string.format("The bids here take %s at this price; the rest stays in the hold.",
            Style.thousands(sells)), 12, C.Warn, F.Regular, width)
    end
    return estimate
end

---The transfer panel for the picked stack: what it is, how many to sell, the sale and its figures.
---@param ctx DockedContext
---@param stack CargoStack|nil
local function drawTransfer(ctx, stack)
    local inner = TRANSFER_W - 2 - 2 * PAD
    Style.beginPanel(TRANSFER_W, nil)
    Style.panelHead("Transfer", nil)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(12)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if stack then
        chosen.quantity = math.max(1, math.min(chosen.quantity, stack.count))
        drawPicked(stack)
        drawQuantity(stack, inner)
        local estimate = drawSale(ctx, stack, inner)
        Style.rule(C.Line)
        drawFigures(ctx, stack, estimate)
    else
        Style.placeholder("Pick a stack in the hold to sell it.", inner, 14)
    end
    Style.fill()
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------

---Draws the Cargo hold screen into the content area.
---@param ctx DockedContext
function CargoHold.draw(ctx)
    local list, used, capacity = Cache.get("cargo.hold:" .. ctx.station.id, readHold, ctx.rows)
    local stack = nil
    for _, s in ipairs(list) do if s.itemId == chosen.itemId then stack = s end end
    if not stack and list[1] then
        stack = list[1]
        chosen.itemId, chosen.quantity = stack.itemId, math.min(START_QUANTITY, stack.count)
    end

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    local clicked = drawHold(list, used, capacity, ctx.width - TRANSFER_W - GAP - 4)
    if clicked and clicked.itemId ~= chosen.itemId then
        stack = clicked
        chosen.itemId, chosen.quantity = clicked.itemId, math.min(START_QUANTITY, clicked.count)
    end
    drawTransfer(ctx, stack)
    Gui:endContainer()
end

return CargoHold
