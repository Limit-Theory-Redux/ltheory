-- The Shipyard screen of the docked station screens, in tabs. Light ships, escort ships and warships
-- (`PlayerShipyard.Shelves`): the ships the station sells the player, side by side (`ShipyardCard`), each
-- ready to fly on the design the player's next ship of its kind is built on, its price its hull's and its
-- parts', or locked with the standing it takes; over them, the yard's hulls in stock for them (a way to a
-- Build ship project when it has none) and the player's credits. Buy asks once; the bought ship joins the
-- player's fleet, selected on the Fleets screen. Sell yours, at a shipyard: the player's ships and what the
-- yard pays for each (`ShipyardSell`). Data: `PlayerShipyard`, `PlayerShipSales` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ShipyardCard = require("UI.HmGui.Views.Gameplay.Docked.ShipyardCard")
local ShipyardSell = require("UI.HmGui.Views.Gameplay.Docked.ShipyardSell")
local Fleets = require("UI.HmGui.Views.Gameplay.Docked.Fleets")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local PlayerShipSales = require("Modules.Player.Managers.PlayerShipSales")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")

local C = Style.Color
local F = Style.Font

local Shipyard = {}

local SPACING = 16

-- The tabs: the shelves, and at a shipyard the player's own ships.
local SHELVES, TABS = {}, {}
for i, shelf in ipairs(PlayerShipyard.Shelves) do
    SHELVES[i] = { shelf.id, shelf.name }
    TABS[i] = SHELVES[i]
end
TABS[#TABS + 1] = { "sell", "SELL YOURS" }

-- The tab shown (a shelf's id, or "sell"), and the kind whose Buy waits for a Confirm.
local state = { tab = "new", asking = nil }
local clock = nil

-- What the player is told when a sale fails, by `PlayerShipyard:buy`'s reason.
local FAILED = {
    trust = "The realm doesn't sell you this ship yet.",
    design = "Its design is still being drawn up.",
    stock = "The yard has no hull in stock.",
    credits = "Not enough credits.",
}

---The bars' ends over the ships offered and the player's own, and the player's own ship's figures.
---@param offers ShipOffer[]
---@return { most: table, yours: table }
local function scaleOf(offers)
    local s = PlayerShipInfo:summary()
    local yours = { hold = s and s.cargoCapacity or 0, hull = s and s.maxHealth or 0 }
    local most = { hold = math.max(1, yours.hold), hull = math.max(1, yours.hull) }
    for _, offer in ipairs(offers) do
        local kind = ShipKinds[offer.kind] or {}
        most.hold = math.max(most.hold, kind.capacity or 0)
        most.hull = math.max(most.hull, kind.hullHealth or 0)
    end
    return { most = most, yours = yours }
end

---The hulls on hand for the ships offered, each class counted once; nil when they come from afar.
---@param offers ShipOffer[]
---@return integer|nil
local function stockOf(offers)
    local stock, seen = nil, {}
    for _, offer in ipairs(offers) do
        local id = PlayerShipyard.hullItemOf(offer.kind).id
        if offer.stock and not seen[id] then seen[id], stock = true, (stock or 0) + offer.stock end
    end
    return stock
end

---The line over the cards: the hulls in stock (with a way to a Build ship project when there are
---none), how a ship is priced, and the player's credits.
---@param offers ShipOffer[]
local function stockLine(offers)
    local stock = stockOf(offers)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if not stock then
        Style.chip("SHIPS FROM AFAR", C.Ink2, nil, Style.Icon.Truck, 11)
    elseif stock > 0 then
        Style.chip(string.format("%d HULL%s IN STOCK", stock, stock == 1 and "" or "S"), C.UpInk, C.UpDim,
            Style.Icon.Check, 11)
    else
        Style.chip("NO HULL IN STOCK", C.Warn, C.WarnDim, Style.Icon.Warning, 11)
        if Style.button("SET A BUILD SHIP PROJECT", nil, 26, Style.Button.Plain, 11) then
            require("UI.HmGui.Views.Gameplay.Docked.DockedScreen").show("Projects")
        end
    end
    Style.fill()
    Style.text("A ship costs its hull here plus its modules", 12, C.Ink3, F.Regular)
    Style.gap(8)
    Style.text("You have", 12, C.Ink3, F.Regular)
    Style.money(PlayerManager:credits(), 16, C.Ink)
    Gui:endContainer()
end

---Buys the ship of `kind`: told either way; the bought ship is selected on the Fleets screen.
---@param ctx DockedContext
---@param kind string
local function buy(ctx, kind)
    local ship, why = PlayerShipyard:buy(ctx.station, kind)
    if ship then
        Fleets.state().selected = ship.id
        ctx.notify(string.format("%s bought: it joins your fleet (Fleets).", (ShipKinds[kind] or {}).name or kind))
        ctx.refresh()
    else
        ctx.notify(FAILED[why] or "The ship couldn't be bought.")
    end
end

---The cards, side by side, and what their clicks do.
---@param ctx DockedContext
---@param offers ShipOffer[]
local function cards(ctx, offers)
    local scale = scaleOf(offers)
    local width = math.floor((ctx.width - SPACING * (#offers - 1)) / #offers)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    for _, offer in ipairs(offers) do
        local action = ShipyardCard.draw(offer, scale, state.asking == offer.kind, width, clock:getElapsed())
        if action == "buy" then state.asking = offer.kind end
        if action == "cancel" then state.asking = nil end
        if action == "confirm" then
            state.asking = nil
            buy(ctx, offer.kind)
        end
    end
    Gui:endContainer()
end

---The screen's head: its title and its tabs.
---@param tab string The tab shown
---@param buys boolean Whether the station buys the player's ships
local function head(tab, buys)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(16)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("SHIPYARD", 22, C.Ink, F.Semibold)
    local picked = Style.segmented(buys and TABS or SHELVES, tab, 130)
    if picked then state.tab, state.asking = picked, nil end
    Style.text(tab == "sell" and "what the yard pays for a ship of yours docked here"
        or "ships for sale, crewed and working for you", 13, C.Ink3, F.Regular)
    Gui:endContainer()
end

---Draws the Shipyard screen into the content area.
---@param ctx DockedContext
function Shipyard.draw(ctx)
    clock = clock or TimeStamp.Now()
    local buys = PlayerShipSales.buysAt(ctx.station)
    local tab = (buys or state.tab ~= "sell") and state.tab or "new"
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(14)
    head(tab, buys)
    local offers = tab ~= "sell" and PlayerShipyard:offers(ctx.station, tab) or {}
    if tab == "sell" then
        ShipyardSell.draw(ctx, clock:getElapsed())
    elseif #offers == 0 then
        Style.wrapped("This station builds no ships. A shipyard sells haulers, miners, fighters and warships when "
            .. "it has a hull in stock.", 14, C.Ink2, F.Regular, 700)
        Style.fill()
    else
        stockLine(offers)
        cards(ctx, offers)
    end
    Gui:endContainer()
end

---The screen's state (for the test): the tab shown, and the kind whose Buy waits for a Confirm.
---@return { tab: string, asking: string|nil }
function Shipyard.state()
    return state
end

return Shipyard
