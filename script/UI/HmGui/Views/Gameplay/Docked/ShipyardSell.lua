-- The Shipyard screen's Sell yours tab: the player's ships (not the one they fly) in a list, each with
-- what the yard pays for it and whether it is docked here or what it is doing; and the picked ship's
-- sale: its hologram (coloured by its hull), its hull's health, the price item by item (a new hull,
-- less its damage; its parts, less theirs; less its wear), what becomes of its cargo and crew, and Sell, which asks
-- once. A ship that isn't docked here can be ordered in; a line says why one can't be sold. The sales
-- are read through the docked screens' cache (`DockedCache`). Data: `PlayerShipSales`
-- (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local LoadoutStage = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStage")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local ShipTierDefs = require("Shared.Definitions.ShipTierDefs")
local Registry = require("Core.ECS.Registry")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerShipSales = require("Modules.Player.Managers.PlayerShipSales")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")

local C = Style.Color
local F = Style.Font

local ShipyardSell = {}

local LIST_W = 560
local SPACING = 18
local PAD = 20
local SHIP_ROW_H = 68
local STAGE_W, STAGE_H = 420, 270
local PRICE_ROW_H = 30
-- The goods a sale names before it counts the rest.
local GOODS_NAMED = 2

-- The ship picked, and the one whose Sell waits for a Confirm, by id.
local state = { selected = nil, asking = nil }
-- The stage draws no pins, so it has no row to select.
local NO_ROWS, NO_PICK = {}, {}

---The sale of each of the player's ships at `station`.
---@param station Entity
---@return ShipSale[]
local function salesAt(station)
    local sales = {}
    for _, row in ipairs(PlayerFleet:ships()) do
        sales[#sales + 1] = PlayerShipSales.saleOf(station, row)
    end
    return sales
end

---The sale of the ship picked: while none is picked (or it is gone), the first docked here, else the
---first.
---@param station Entity
---@param sales ShipSale[]
---@return ShipSale|nil
local function pickedOf(station, sales)
    local first = nil
    for _, sale in ipairs(sales) do
        if sale.row.ship.id == state.selected then return sale end
        if not first and PlayerShipSales.isDockedAt(station, sale.row.ship) then first = sale end
    end
    first = first or sales[1]
    state.selected = first and first.row.ship.id or nil
    return first
end

---A ship's row: hull size icon, name, whether it is docked here or what it is doing, and its price.
---@param station Entity
---@param sale ShipSale
local function shipRow(station, sale)
    local row = sale.row
    local on = row.ship.id == state.selected
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(SHIP_ROW_H - 1)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    Gui:setBackgroundColor(on and C.HoloDim or (hover and C.Raise or C.Clear))
    FleetsLook.hullIcon(row.sizeTier, 22, C.Ink)
    Gui:beginVerticalContainer()
    Gui:setSpacing(5)
    -- Room for the chip's border, which sits outside its size.
    Gui:setPadding(2, 0)
    Style.text(row.name, 15, C.Ink, F.Medium)
    if PlayerShipSales.isDockedAt(station, row.ship) then
        Style.chip("DOCKED HERE", C.UpInk, C.UpDim, Style.Icon.Check, 10)
    else
        Style.text((row.activity:gsub("^%l", string.upper)), 11, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    Style.fill()
    Style.money(sale.price, 15, C.Ink)
    Gui:endContainer()
    Style.rule()
    if hover and Style.pressed() then state.selected, state.asking = row.ship.id, nil end
end

---The list of the player's ships.
---@param station Entity
---@param sales ShipSale[]
local function shipList(station, sales)
    Style.beginPanel(LIST_W, nil)
    Style.panelHead("Your ships", string.format("%d %s", #sales, #sales == 1 and "ship" or "ships"))
    local first, last = Style.beginList("shipyard:sell", #sales, SHIP_ROW_H)
    for i = first, last do shipRow(station, sales[i]) end
    Style.endList("shipyard:sell")
    Style.endPanel()
end

---The picked ship's head: its hologram, name, kind and hull, and its hull's health.
---@param sale ShipSale
---@param width number
---@param clock number
local function head(sale, width, clock)
    local row, kind = sale.row, ShipKinds[sale.row.kind]
    local share = row.maxHealth and row.maxHealth > 0 and row.health / row.maxHealth or 1
    local textW = width - STAGE_W - 2 * PAD
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    LoadoutStage.plan(row.ship, share, NO_ROWS, NO_PICK, STAGE_W, STAGE_H, clock)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(8)
    Style.text(row.name, 24, C.Ink, F.Semibold)
    Style.text(string.format("%s, %s", kind and kind.name or row.kind, ShipTierDefs.label(row.sizeTier)), 13,
        C.Ink3, F.Regular)
    Style.gap(nil, 6)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("Hull", 13, C.Ink2, F.Regular)
    FleetsLook.bar(share, math.max(80, math.min(280, textW - 100)), 6, FleetsLook.hullColor(share))
    Style.text(string.format("%d%%", math.floor(share * 100 + 0.5)), 13, C.Ink, F.Number)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
    Style.rule(C.Line)
end

---The lines a sale's price is made of, a kind of part on one line however many it has.
---@param sale ShipSale
---@return { text: string, amount: integer }[] lines An amount under 0 is taken off
local function linesOf(sale)
    local lines, byPart = { { text = sale.hull.name .. ", new", amount = sale.hull.price } }, {}
    if sale.damage > 0 then lines[2] = { text = "Hull damage", amount = -sale.damage } end
    for _, part in ipairs(sale.parts) do
        local key = part.type .. ":" .. part.name .. ":" .. part.price
        local line = byPart[key]
        if not line then
            line = { name = part.name, count = 0, amount = 0 }
            byPart[key] = line
            lines[#lines + 1] = line
        end
        line.count, line.amount = line.count + 1, line.amount + part.price
        line.text = line.count > 1 and string.format("%d \u{00d7} %s", line.count, line.name) or line.name
    end
    if sale.moduleDamage > 0 then lines[#lines + 1] = { text = "Module damage", amount = -sale.moduleDamage } end
    lines[#lines + 1] = { text = string.format("Wear, %d%%", math.floor(PlayerShipSales.WEAR * 100 + 0.5)),
        amount = -sale.wear }
    return lines
end

---The price's lines, scrolling when the panel has no room for them all.
---@param sale ShipSale
local function priceLines(sale)
    local lines = linesOf(sale)
    Style.gap(nil, 8)
    local first, last = Style.beginList("shipyard:sale", #lines, PRICE_ROW_H)
    for i = first, last do
        local line = lines[i]
        local off = line.amount < 0
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(PRICE_ROW_H)
        Gui:setPadding(PAD, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(line.text, 14, off and C.DownInk or C.Ink, F.Medium)
        Style.fill()
        Style.money(line.amount, 13, off and C.DownInk or C.Ink2)
        Gui:endContainer()
    end
    Style.endList("shipyard:sale")
end

---What a ship carries, in words: "40 Steel, 12 Iron and 1 more"; nil when it is empty.
---@param ship Entity
---@return string|nil
local function cargoText(ship)
    local names = {}
    for itemId, quantity in pairs(PlayerShipSales.cargoOf(ship)) do
        names[#names + 1] = string.format("%d %s", quantity, PlayerTrade:itemName(itemId))
    end
    if #names == 0 then return nil end
    table.sort(names)
    local text = table.concat(names, ", ", 1, math.min(#names, GOODS_NAMED))
    if #names > GOODS_NAMED then text = string.format("%s and %d more", text, #names - GOODS_NAMED) end
    return text
end

---What becomes of its cargo and its crew.
---@param sale ShipSale
---@param width number
local function outcome(sale, width)
    local cargo, crew = cargoText(sale.row.ship), #PeopleManager:membersOf(sale.row.ship)
    Style.rule()
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 12)
    Gui:setSpacing(6)
    if cargo then
        Style.wrapped(string.format("Cargo: %s, into your hold", cargo), 12, C.Ink2, F.Regular, width - 2 * PAD)
    end
    Style.text(string.format("Crew: %d, kept for the next ship you buy", crew), 12, C.Ink2, F.Regular)
    Gui:endContainer()
end

---Sells the ship, and tells the player either way.
---@param ctx DockedContext
---@param sale ShipSale
local function sell(ctx, sale)
    local price, told = PlayerShipSales:sell(ctx.station, sale.row.ship)
    state.asking = nil
    if price then
        local text = string.format("%s sold for %s.", sale.row.name, Style.thousands(price))
        if told then text = string.format("%s It gave up its %s.", text, told) end
        ctx.notify(text)
        ctx.refresh()
    else
        ctx.notify("The ship couldn't be sold.")
    end
end

---The line under the price: why the ship can't be sold now, or what a new one costs.
---@param ctx DockedContext
---@param sale ShipSale
---@param blocked string|nil `PlayerShipSales.blocker`'s
---@return string text, Color color
local function noteOf(ctx, sale, blocked)
    if blocked == "away" then return "Only a ship docked here can be sold.", C.Ink3 end
    if blocked == "size" then return "No port here takes a ship this large.", C.Warn end
    if blocked == "hold" then return "Your hold has no room for its cargo.", C.Warn end
    if blocked == "funds" then
        return string.format("The yard has only %s.", Style.thousands(AccountManager:balanceOf(ctx.station))), C.Warn
    end
    return string.format("New, it costs %s here.", Style.thousands(sale.hull.price + sale.modules)), C.Ink3
end

---The foot's button: Sell, dim when something stops it; for a ship away, the order to dock here, or
---that it is on its way.
---@param ctx DockedContext
---@param sale ShipSale
---@param blocked string|nil
local function footButton(ctx, sale, blocked)
    local ship = sale.row.ship
    if blocked ~= "away" then
        if Style.button("SELL", 120, 34, blocked and Style.Button.Off or Style.Button.Primary, 13) then
            state.asking = ship.id
        end
    elseif PlayerShipSales.isCalledTo(ctx.station, ship) then
        Style.button("ON ITS WAY HERE", 190, 34, Style.Button.Off, 12)
    elseif Style.button("ORDER IT TO DOCK HERE", 220, 34, Style.Button.Selected, 12) then
        -- The fleet tells the player of an order taken, or why it wasn't.
        if not PlayerFleet:command({ ship }, "dock", ctx.station).ack then
            ctx.notify(string.format("%s can't take the order.", sale.row.name))
        end
    end
end

---The foot: the price and Sell, or once Sell is clicked the question with Confirm and Cancel.
---@param ctx DockedContext
---@param sale ShipSale
---@param width number
local function foot(ctx, sale, width)
    local blocked = PlayerShipSales.blocker(ctx.station, sale)
    Style.rule(C.Line)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(8)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if state.asking == sale.row.ship.id and not blocked then
        Style.wrapped(string.format("Sell %s for %s? It leaves your fleet for good.", sale.row.name,
            Style.thousands(sale.price)), 13, C.Ink, F.Regular, width - 2 * PAD)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(10)
        if Style.button("CONFIRM", 120, 32, Style.Button.Primary, 12) then sell(ctx, sale) end
        if Style.button("CANCEL", 100, 32, Style.Button.Plain, 12) then state.asking = nil end
        Gui:endContainer()
    else
        Gui:beginHorizontalContainer()
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.money(sale.price, 26, C.Ink)
        Style.fill()
        footButton(ctx, sale, blocked)
        Gui:endContainer()
        local text, color = noteOf(ctx, sale, blocked)
        Style.wrapped(text, 12, color, F.Regular, width - 2 * PAD)
    end
    Gui:endContainer()
end

---The line over the panels: what the yard can pay, and the player's credits.
---@param ctx DockedContext
local function fundsLine(ctx)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.fill()
    Style.text("The yard has", 12, C.Ink3, F.Regular)
    Style.money(AccountManager:balanceOf(ctx.station), 16, C.Ink2)
    Style.gap(12)
    Style.text("You have", 12, C.Ink3, F.Regular)
    Style.money(PlayerManager:credits(), 16, C.Ink)
    Gui:endContainer()
end

---Draws the tab under the Shipyard screen's head.
---@param ctx DockedContext
---@param clock number Seconds, for the hologram's grain
function ShipyardSell.draw(ctx, clock)
    local station = ctx.station
    local sales = Cache.get("shipyard.sales:" .. station.id, salesAt, station)
    -- A sale read before a click may name a ship sold since.
    local sale = pickedOf(station, sales)
    PlayerShipSales.pick(sale and sale.row.ship)
    fundsLine(ctx)
    if not sale or not Registry:hasEntity(sale.row.ship) then
        Style.wrapped("You have no ships to sell: the one you fly isn't for sale. Ships you buy here can be sold "
            .. "back to the yard.", 14, C.Ink2, F.Regular, 700)
        Style.fill()
        return
    end
    -- What the list leaves, less both panels' borders.
    local width = ctx.width - LIST_W - SPACING - 4 * Style.borderSize(1)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    shipList(station, sales)
    Style.beginPanel(nil, nil)
    head(sale, width, clock)
    priceLines(sale)
    outcome(sale, width)
    foot(ctx, sale, width)
    Style.endPanel()
    Gui:endContainer()
end

---The tab's state (for the test): the ship picked, and the one whose Sell waits for a Confirm.
---@return { selected: integer|nil, asking: integer|nil }
function ShipyardSell.state()
    return state
end

return ShipyardSell
