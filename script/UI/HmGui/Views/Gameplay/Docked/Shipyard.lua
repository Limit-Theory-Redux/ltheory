-- The Shipyard screen of the docked station screens: the ships the station sells the player, side by
-- side (`ShipyardCard`), each ready to fly on the design the player's next ship of its kind is built
-- on, its price its hull's and its parts'; over them, the yard's hulls in stock (a way to a Build ship
-- project when it has none) and the player's credits. Buy asks once; the bought ship joins the
-- player's fleet, selected on the Fleets screen. Data: `PlayerShipyard` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ShipyardCard = require("UI.HmGui.Views.Gameplay.Docked.ShipyardCard")
local Fleets = require("UI.HmGui.Views.Gameplay.Docked.Fleets")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")

local C = Style.Color
local F = Style.Font

local Shipyard = {}

local SPACING = 16

-- The kind whose Buy waits for a Confirm.
local state = { asking = nil }
local clock = nil

-- What the player is told when a sale fails, by `PlayerShipyard:buy`'s reason.
local FAILED = {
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

---The line over the cards: the hulls in stock (with a way to a Build ship project when there are
---none), how a ship is priced, and the player's credits.
---@param offers ShipOffer[]
local function stockLine(offers)
    local stock = offers[1].stock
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

---Draws the Shipyard screen into the content area.
---@param ctx DockedContext
function Shipyard.draw(ctx)
    clock = clock or TimeStamp.Now()
    local offers = PlayerShipyard:offers(ctx.station)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(14)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(16)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text("SHIPYARD", 22, C.Ink, F.Semibold)
    Style.text("ships for sale, crewed and working for you", 13, C.Ink3, F.Regular)
    Gui:endContainer()
    if #offers == 0 then
        Style.wrapped("This station builds no ships. A shipyard sells haulers, miners and fighters when it has "
            .. "a hull in stock.", 14, C.Ink2, F.Regular, 700)
        Style.fill()
    else
        stockLine(offers)
        cards(ctx, offers)
    end
    Gui:endContainer()
end

---The screen's state (for the test): the kind whose Buy waits for a Confirm.
---@return { asking: string|nil }
function Shipyard.state()
    return state
end

return Shipyard
