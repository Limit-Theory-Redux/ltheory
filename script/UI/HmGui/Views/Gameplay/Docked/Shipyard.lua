-- The Shipyard screen of the docked station screens: the ships the station sells the player, each a
-- card with what it can do, its price and whether a hull is in stock, and a buy button. A bought ship
-- joins the player's fleet (the Fleets screen). Data: `PlayerFleet` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

local C = Style.Color
local F = Style.Font

local Shipyard = {}

-- What each kind is for, under its name.
local ROLE = {
    Hauler = "Carries goods between stations: trade routes, sales and delivery contracts.",
    Miner = "Mines rocks and salvages wrecks with its laser, and sells what it takes.",
    Fighter = "Armed: patrols, sweeps, escorts and bounties, or escorts your own ship.",
}

local CARD_W, CARD_H = 380, 400

---@param label string
---@param value string
local function fact(label, value)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(24)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label, 150, 13, C.Ink3, F.Regular)
    Style.text(value, 13, C.Ink, F.Number)
    Gui:endContainer()
end

---@param ctx DockedContext
---@param offer { kind: string, price: number, inStock: boolean }
local function card(ctx, offer)
    local kind = ShipKinds[offer.kind] or {}
    Style.beginPanel(CARD_W, CARD_H)
    Style.panelHead(kind.name or offer.kind, nil, function()
        if offer.inStock then
            Style.chip("In stock", C.UpInk, C.UpDim, Style.Icon.Check)
        else
            Style.chip("No hull in stock", C.Warn, C.WarnDim, Style.Icon.Warning)
        end
    end)
    Gui:beginVerticalContainer()
    Gui:setPadding(20, 14)
    Gui:setSpacing(6)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Style.wrapped(ROLE[offer.kind] or "", 13, C.Ink2, F.Regular, CARD_W - 40)
    Style.gap(nil, 6)
    fact("Hold", string.format("%d", kind.capacity or 0))
    fact("Mining laser", kind.miningLaser and "yes" or "no")
    fact("Armed", kind.armed and "yes" or "no")
    fact("Hull", string.format("%d", kind.hullHealth or 0))
    fact("Crew", string.format("%d", kind.crew and #kind.crew or 1))
    Style.fill()
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.money(offer.price, 20, C.Ink)
    Style.fill()
    local affordable = PlayerManager:credits() >= offer.price
    local look = (offer.inStock and affordable) and Style.Button.Primary or Style.Button.Off
    if Style.button("BUY", 120, 36, look, 14) then
        local ship = PlayerFleet:buy(ctx.station, offer.kind)
        if ship then
            ctx.notify(string.format("%s bought: it joins your fleet.", kind.name or offer.kind))
            ctx.refresh()
        else
            ctx.notify("The ship couldn't be bought.")
        end
    end
    Gui:endContainer()
    if offer.inStock and not affordable then Style.text("Not enough credits.", 12, C.DownInk, F.Regular) end
    if not offer.inStock then
        Style.wrapped("Or set a Build ship project (Projects): it supplies the yard's parts and buys the next hull.",
            11, C.Ink3, F.Regular, CARD_W - 40)
    end
    Gui:endContainer()
    Style.endPanel()
end

---Draws the Shipyard screen into the content area.
---@param ctx DockedContext
function Shipyard.draw(ctx)
    local offers = PlayerShipyard:offers(ctx.station)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("SHIPYARD", 22, C.Ink, F.Semibold)
    if #offers == 0 then
        Style.wrapped("This station builds no ships. A shipyard sells haulers, miners and fighters when it has a hull in stock.",
            14, C.Ink2, F.Regular, 700)
    else
        Style.wrapped("Ships are crewed by your employees and work for you: what they earn comes to your account. Give them orders under Fleets.",
            14, C.Ink2, F.Regular, 900)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(20)
        for _, offer in ipairs(offers) do card(ctx, offer) end
        Gui:endContainer()
    end
    Style.fill()
    Gui:endContainer()
end

return Shipyard
