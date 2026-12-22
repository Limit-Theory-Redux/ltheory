-- The Cargo hold screen of the docked station screens: what the player's ship carries, what they keep
-- in their warehouse at the station, moving goods between the two and selling them here. The hold and
-- the warehouse each list their stacks with what they weigh and their worth at this station's bid; the
-- warehouse's foot says what storing costs and what is owed. The transfer panel between them moves a
-- chosen quantity of the picked stack to the other side (`PlayerWarehouse`) or sells it into the
-- station's bids at once (`PlayerTrade:sell`), and shows what a unit weighs, what the player paid
-- against the bid here, a delivery contract's fee, the stack's worth and the best bid in the system.
-- A stack dragged onto the other side's panel moves there whole, or as much of it as fits.
-- Orders at a limit price are the Commodities screen's, which a button opens on the item.
-- Data: `PlayerManager:cargo`, `PlayerWarehouse:info`, the market's rows and `PlayerIntel:market`
-- (doc/script/player.md); the stores and the sale's estimate are read through the docked screens'
-- cache (`DockedCache`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local NameComponent = require("Modules.Core.Components.NameComponent")

local C = Style.Color
local F = Style.Font

local CargoHold = {}

-- The transfer panel's width, the gap between the panels, the panels' inner padding, a stack's row
-- height and the gap under it, and its code tile's size.
local TRANSFER_W, GAP, PAD, ROW_H, ROW_GAP, TILE_W, TILE_H = 400, 16, 20, 54, 6, 46, 32
-- The quantity a newly picked stack starts at (all of it when it is smaller).
local START_QUANTITY = 10
-- How far the mouse moves with a stack pressed, in screen pixels, before it is dragged.
local DRAG_START = 6
-- A stack row's ground, and its code tile's.
local ROW_GROUND = Style.rgb("28384a", 0.45)
local TILE_GROUND = Color(0, 0, 0, 0.25)

-- What the player picked, kept while the game runs.
local chosen = {
    store = "hold", ---@type PlayerStore
    itemId = nil, quantity = START_QUANTITY,
}

---@class CargoDrag
---@field from PlayerStore
---@field stack CargoStack
---@field x number Where it was pressed, in screen pixels
---@field y number
---@field moving boolean Whether the mouse has gone far enough for it to be a drag, not a click

-- The stack held with the left button, from the press on its row until the button comes up.
local drag = nil ---@type CargoDrag|nil

---@class CargoStack
---@field itemId integer
---@field name string
---@field group string The item's group, such as "Raw Materials"
---@field count integer
---@field unitMass number
---@field row PlayerTradeRow|nil This station's market for the item

---A place the player has goods at here: the ship's hold or their warehouse.
---@class CargoStore
---@field id PlayerStore
---@field title string
---@field note string
---@field empty string What its panel says while it holds nothing
---@field name string What it is called in a sentence
---@field stacks CargoStack[] By name
---@field used number Mass
---@field capacity number Mass
---@field free number Mass there is room for, beside what comes back from open orders
---@field fee PlayerWarehouseInfo|nil What storing costs; nil for the hold

---Goods as stacks, by name.
---@param goods table<integer, integer> Item id -> units
---@param rows PlayerTradeRow[] the station's market
---@return CargoStack[]
local function readStacks(goods, rows)
    local market = {}
    for _, row in ipairs(rows) do market[row.itemId] = row end
    local list = {}
    for itemId, count in pairs(goods) do
        local definition = Items:getDefinition(itemId)
        list[#list + 1] = {
            itemId = itemId, name = PlayerTrade:itemName(itemId), count = count, row = market[itemId],
            group = definition and definition.group or "", unitMass = definition and definition.mass or 0,
        }
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

---The ship's hold and the player's warehouse at the station.
---@param ctx DockedContext
---@return CargoStore hold, CargoStore warehouse
local function readStores(ctx)
    local cargo, used, capacity = PlayerManager:cargo()
    local ship = PlayerManager:getShip()
    local hold = {
        id = "hold", title = "Ship hold", name = "cargo hold",
        note = ship and PlayerShipInfo:nameOf(ship, ship:get(NameComponent)) or "",
        empty = "The hold is empty. Buy goods on the Commodities screen.",
        stacks = readStacks(cargo, ctx.rows), used = used, capacity = capacity,
        free = ship and InventoryManager:getFreeMass(ship:get(Economy.Inventory)) or 0,
    }
    local info = PlayerWarehouse:info(ctx.station)
    local warehouse = {
        id = "warehouse", title = "Station warehouse", name = "warehouse", note = ctx.stationName,
        empty = "You keep nothing here. Drag goods over from the hold, or move them with the panel between.",
        stacks = readStacks(info.goods, ctx.rows), used = info.used, capacity = info.capacity,
        free = info.free, fee = info,
    }
    return hold, warehouse
end

---How many more units of `unitMass` a store has room for.
---@param store CargoStore
---@param unitMass number
---@return integer|number
local function roomIn(store, unitMass)
    if unitMass <= 0 then return math.huge end
    return math.floor(store.free / unitMass)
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
-- The hold and the warehouse

---How full a store is by mass: a bar `width` pixels wide, then the mass over the capacity and the share.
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

---A fee in credits, with a decimal while it is small: "2.4", "120".
---@param credits number
---@return string
local function feeText(credits)
    if credits > 0 and credits < 10 then return string.format("%.1f", credits) end
    return Style.thousands(credits)
end

---A line of the warehouse's foot.
---@param label string
---@param value string
---@param color Color|nil
local function feeLine(label, value, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(22)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(label, 13, C.Ink3, F.Regular)
    Style.fill()
    Style.text(value, 13, color or C.Ink, F.Number)
    Gui:endContainer()
end

---What storing costs here, a unit and for all that is stored, and what is owed.
---@param fee PlayerWarehouseInfo
local function drawFee(fee)
    Style.rule(C.Line)
    if fee.rate <= 0 then
        feeLine("Storage", "free here")
    else
        feeLine("Storage", string.format("%g a unit and hour", fee.rate))
        feeLine("Now", string.format("%s an hour", feeText(fee.perHour)))
    end
    if fee.owed > 0 then
        local late = fee.owed > PlayerManager:credits()
        feeLine("Owed", Style.thousands(fee.owed), late and C.Down or C.Ink2)
    end
end

---Whether the mouse is inside the container just begun, as last frame laid it out.
---@return boolean
local function mouseInside()
    local mouse, pos, size = Input:mouse():position(), Gui:containerPos(), Gui:containerSize()
    return mouse.x >= pos.x and mouse.x < pos.x + size.x and mouse.y >= pos.y and mouse.y < pos.y + size.y
end

---A store's panel: its name, how full it is, its stacks and, for the warehouse, what storing costs.
---Its border lights up while a stack from the other side is held over it. Returns the stack pressed, if
---any, and whether a stack let go now would land here.
---@param store CargoStore
---@param width number
---@return CargoStack|nil clicked, boolean takes
local function drawStore(store, width)
    local clicked = nil
    local inner = width - 2 - 2 * PAD
    Style.beginPanel(width, nil)
    local takes = drag ~= nil and drag.moving and drag.from ~= store.id and mouseInside()
    if takes then Gui:setBorderColor(C.Cyan) end
    Style.panelHead(store.title, store.note)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD, 16)
    Gui:setSpacing(6)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    drawFill(store.used, store.capacity, inner)
    Style.gap(nil, 6)
    if #store.stacks == 0 then
        Style.placeholder(store.empty, inner, 14)
        Style.fill()
    else
        local id = "cargo." .. store.id
        local first, last = Style.beginList(id, #store.stacks, ROW_H + ROW_GAP)
        for i = first, last do
            local stack = store.stacks[i]
            if drawStack(stack, store.id == chosen.store and stack.itemId == chosen.itemId) then clicked = stack end
            Style.gap(nil, ROW_GAP)
        end
        Style.endList(id)
    end
    if store.fee then drawFee(store.fee) end
    Gui:endContainer()
    Style.endPanel()
    return clicked, takes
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

---Moves up to `quantity` units of an item to the other store, as the Move button and a drag do, and
---says how it went. A picked stack that moved whole stays picked, on its new side. Returns how many moved.
---@param ctx DockedContext
---@param itemId integer
---@param quantity integer
---@param from PlayerStore where the goods are
---@return integer moved
function CargoHold.move(ctx, itemId, quantity, from)
    local to = from == "warehouse" and "cargo hold" or "warehouse"
    local moved, settled, left
    if from == "warehouse" then
        moved, settled = PlayerWarehouse:take(ctx.station, itemId, quantity)
        left = PlayerWarehouse:info(ctx.station).goods[itemId]
    else
        moved, settled = PlayerWarehouse:store(ctx.station, itemId, quantity), true
        left = PlayerManager:cargo()[itemId]
    end
    if moved > 0 and not left and chosen.store == from and chosen.itemId == itemId then
        chosen.store = from == "warehouse" and "hold" or "warehouse"
    end
    local name = PlayerTrade:itemName(itemId)
    if not settled then
        ctx.notify("You can't pay what you owe for storage: the goods stay in the warehouse.")
    elseif moved > 0 and moved < quantity then
        ctx.notify(string.format("Moved %s of %s %s to the %s: that's all that fits", Style.thousands(moved),
            Style.thousands(quantity), name, to))
    elseif moved > 0 then
        ctx.notify(string.format("Moved %s %s to the %s", Style.thousands(moved), name, to))
    else
        ctx.notify(string.format("The %s has no room for the %s.", to, name))
    end
    ctx.refresh()
    return moved
end

---Sells up to `quantity` of an item into the station's bids at the best one's price, as Sell on the
---exchange does, and says how it went. Returns how many sold.
---@param ctx DockedContext
---@param itemId integer
---@param quantity integer
---@param from PlayerStore|nil where the goods are; nil: the hold
---@return integer sold
function CargoHold.sell(ctx, itemId, quantity, from)
    local before = PlayerManager:credits()
    local sold = PlayerTrade:sell(ctx.station, itemId, quantity, from)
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
---@param store CargoStore the store it is in
local function drawPicked(stack, store)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    Style.text("In " .. store.name, 12, C.Ink3, F.Regular)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(stack.name, 17, C.Ink, F.Medium)
    Style.text("×" .. Style.thousands(stack.count), 15, C.Ink3, F.Number)
    Gui:endContainer()
    Gui:endContainer()
end

---Opens the item on the Commodities screen, for an order at a limit price that sells it out of its store.
---@param itemId integer
---@param from PlayerStore
local function openOnCommodities(itemId, from)
    local DockedScreen = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
    local Commodities = require("UI.HmGui.Views.Gameplay.Docked.Commodities")
    Commodities.choose(itemId, from)
    DockedScreen.show("Commodities")
end

---The button that moves the chosen quantity to the other store, and why less of it can go there.
---@param ctx DockedContext
---@param stack CargoStack
---@param store CargoStore the store it is in
---@param other CargoStore
---@param width number
local function drawMove(ctx, stack, store, other, width)
    local owes = store.fee and store.fee.owed > PlayerManager:credits()
    local room = roomIn(other, stack.unitMass)
    local moves = owes and 0 or math.min(chosen.quantity, room)
    local title = store.id == "hold" and "Move to warehouse  ›" or "‹  Move to cargo hold"
    if Style.button(title, nil, 36, moves > 0 and Style.Button.Primary or Style.Button.Off, 13) and moves > 0 then
        CargoHold.move(ctx, stack.itemId, moves, store.id)
    end
    if owes then
        Style.wrapped("You can't pay what you owe for storage. The goods stay here until you do; you can still sell "
            .. "them.", 12, C.Warn, F.Regular, width)
    elseif room < chosen.quantity then
        Style.wrapped(string.format("The %s has room for %s units.", other.name, Style.thousands(room)), 12, C.Warn,
            F.Regular, width)
    end
end

---The sale's buttons, Sell on the exchange and Order on Commodities, and why less sells than chosen.
---The sale goes into the bids at the best one's price, as `PlayerTrade:sell` sells. Returns what
---selling the chosen quantity comes to, or nil when nobody bids for it here.
---@param ctx DockedContext
---@param stack CargoStack
---@param store CargoStore the store it is in
---@param width number
---@return PlayerTradeEstimate|nil
local function drawSale(ctx, stack, store, width)
    local bid = stack.row and stack.row.bid
    local estimate = nil
    if bid then
        local key = table.concat({ "cargo.sale", ctx.station.id, store.id, stack.itemId, chosen.quantity, bid }, ":")
        estimate = Cache.get(key, PlayerTrade.estimate, PlayerTrade, ctx.station, stack.itemId, "sell",
            chosen.quantity, bid, store.id)
    end
    local sells = estimate and estimate.now or 0
    local title = "Sell on the exchange"
    if sells > 0 then title = string.format("Sell %s on the exchange", Style.thousands(sells)) end
    if Style.button(title, nil, 36, sells > 0 and Style.Button.Sell or Style.Button.Off, 13) and sells > 0 then
        CargoHold.sell(ctx, stack.itemId, sells, store.id)
    end
    if Style.button("Order on Commodities  ›", nil, 30, Style.Button.Plain, 12) then
        openOnCommodities(stack.itemId, store.id)
    end
    if not bid then
        Style.placeholder("Nobody bids for it here. Place a sell order on Commodities to wait for a buyer.", width, 12)
    elseif sells < chosen.quantity then
        Style.wrapped(string.format("The bids here take %s at this price; the rest stays in the %s.",
            Style.thousands(sells), store.name), 12, C.Warn, F.Regular, width)
    end
    return estimate
end

---The transfer panel for the picked stack: what it is, how many to move or sell, the two and the sale's
---figures.
---@param ctx DockedContext
---@param stack CargoStack|nil
---@param store CargoStore the store it is in
---@param other CargoStore
local function drawTransfer(ctx, stack, store, other)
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
        drawPicked(stack, store)
        drawQuantity(stack, inner)
        drawMove(ctx, stack, store, other, inner)
        local estimate = drawSale(ctx, stack, store, inner)
        Style.rule(C.Line)
        drawFigures(ctx, stack, estimate)
    else
        Style.placeholder("Pick a stack to move or sell it.", inner, 14)
    end
    Style.fill()
    Gui:endContainer()
    Style.endPanel()
end

------------------------------------------------------------------------------

---Picks a stack: the quantity starts over.
---@param store CargoStore
---@param stack CargoStack
local function pick(store, stack)
    chosen.store, chosen.itemId, chosen.quantity = store.id, stack.itemId, math.min(START_QUANTITY, stack.count)
end

---The picked stack; while there is none (it was sold whole), the first in the hold, else the first in
---the warehouse.
---@param hold CargoStore
---@param warehouse CargoStore
---@return CargoStack|nil
local function pickedStack(hold, warehouse)
    for _, stack in ipairs((chosen.store == "hold" and hold or warehouse).stacks) do
        if stack.itemId == chosen.itemId then return stack end
    end
    local store = hold.stacks[1] and hold or warehouse
    if store.stacks[1] then pick(store, store.stacks[1]) end
    return store.stacks[1]
end

---Picks the stack pressed and holds it, to drag.
---@param store CargoStore
---@param stack CargoStack
local function press(store, stack)
    pick(store, stack)
    local at = Input:mouse():position()
    drag = { from = store.id, stack = stack, x = at.x, y = at.y, moving = false }
end

---Follows the stack held: it is dragged once the mouse has moved. A button that came up while another
---screen showed lets go of it.
local function followDrag()
    if not drag then return end
    local mouse = Input:mouse()
    if not mouse:isDown(MouseControl.Left) and not mouse:isReleased(MouseControl.Left) then
        drag = nil
        return
    end
    local at = mouse:position()
    if math.abs(at.x - drag.x) + math.abs(at.y - drag.y) >= DRAG_START then drag.moving = true end
end

---The dragged stack beside the mouse. Call in the screen's outermost container.
local function drawDragged()
    if not drag or not drag.moving then return end
    local at, pos, scale = Input:mouse():position(), Gui:containerPos(), Gui:containerScale()
    Gui:beginHorizontalContainer()
    Gui:setPosition((at.x - pos.x) / scale + 14, (at.y - pos.y) / scale + 10)
    Gui:setPadding(10, 6)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Holo)
    Style.text(drag.stack.name, 14, C.Ink, F.Medium)
    Style.text("×" .. Style.thousands(drag.stack.count), 13, C.Ink2, F.Number)
    Gui:endContainer()
end

---Lets go of the stack held when the button comes up: over the other side's panel, it moves there.
---@param ctx DockedContext
---@param lands boolean whether the mouse is over that panel
local function drop(ctx, lands)
    if not drag or not Input:mouse():isReleased(MouseControl.Left) then return end
    local dropped = drag
    drag = nil
    if lands then CargoHold.move(ctx, dropped.stack.itemId, dropped.stack.count, dropped.from) end
end

---Draws the Cargo hold screen into the content area.
---@param ctx DockedContext
function CargoHold.draw(ctx)
    followDrag()
    local hold, warehouse = Cache.get("cargo.stores:" .. ctx.station.id, readStores, ctx)
    local stack = pickedStack(hold, warehouse)
    local store, other = hold, warehouse
    if chosen.store == "warehouse" then store, other = warehouse, hold end

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(GAP)
    -- The two stores share what the transfer panel leaves.
    local width = math.floor((ctx.width - TRANSFER_W - 2 * GAP) / 2)
    local inHold, holdTakes = drawStore(hold, width)
    drawTransfer(ctx, stack, store, other)
    local inWarehouse, warehouseTakes = drawStore(warehouse, width)
    drawDragged()
    Gui:endContainer()
    -- A click or a drop changes the choice from the next frame on.
    if inHold then press(hold, inHold) elseif inWarehouse then press(warehouse, inWarehouse) end
    drop(ctx, holdTakes or warehouseTakes)
end

return CargoHold
