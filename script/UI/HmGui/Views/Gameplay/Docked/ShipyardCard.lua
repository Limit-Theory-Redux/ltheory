-- A ship the Shipyard offers, as a card (`Shipyard`): its design's hull as the hologram, from above
-- and as the HUD shows it (`LoadoutStage.design`); its hull size icon, name, hull and profile; what it
-- can do (the standing orders it has the equipment for, lit); its hold, hull and crew as bars against
-- the other ships offered, with a tick for the player's own; its hull and parts with their prices (a
-- list that scrolls when the card has no room for it all); and the price with a bar of hull against
-- parts, Buy, and why it can't be bought when it can't.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutStage = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStage")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local ShipTierDefs = require("Shared.Definitions.ShipTierDefs")
local HullClasses = require("Shared.Economy.HullClasses")
local PlayerShipyard = require("Modules.Player.Managers.PlayerShipyard")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

local C = Style.Color
local F = Style.Font

local ShipyardCard = {}

local PAD = 20
local STAGE_H = 270
local LABEL_W = 70
local VALUE_W = 56
-- A row of the hull and parts, with the space between rows.
local ROW_H = 30
local PRICE_BAR_W = 180
local ICON_LOCK = "\u{f023}"

-- What each kind is for, at the card's foot.
local ROLE = {
    Hauler = "Carries goods between stations: trade runs, sales and delivery contracts.",
    Miner = "Mines rocks and salvages wrecks with its laser, and sells what it takes.",
    Fighter = "Armed: patrols, sweeps, escorts and bounties, or escorts your own ship.",
    ExpeditionShip = "Opens a way into a system without gates, slowly, and carries what an outpost there needs.",
    Bomber = "Heavy missiles against large ships.",
    Corvette = "A fast hunter and escort: it catches what a frigate can't and outlasts fighters.",
    Frigate = "A warship for long fights: far more hull than any light ship, but slower.",
    Destroyer = "Guards large ships: point defence all round against fighters, bombers and missiles.",
    Cruiser = "Leads a group where there is no battleship, with drones of its own.",
    Battleship = "The largest warship for sale: slow and heavily armed, it leads a battle group.",
}

-- Each kind's hologram lenses (`LoadoutStage.lenses`), made at its first card.
local lenses = {}

---@param color Color
---@param alpha number
---@return Color
local function tint(color, alpha)
    return Color(color.r, color.g, color.b, alpha)
end

---The stage: the design's hull, or a note while it is being made.
local function stage(offer, width, clock)
    lenses[offer.kind] = lenses[offer.kind] or LoadoutStage.lenses()
    local mesh = offer.design and offer.design.mesh
    Gui:beginStackContainer()
    Gui:setFixedSize(width, STAGE_H)
    LoadoutStage.design(mesh, lenses[offer.kind], width, STAGE_H, clock)
    if not mesh then
        Style.text("Drawing up its design", 13, C.Ink3, F.Regular)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end
    Gui:endContainer()
end

---The title: hull size icon, name, and its hull, profile and design.
local function title(offer, kind)
    local design = offer.design
    Gui:beginHorizontalContainer()
    Gui:setSpacing(14)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local tier = HullClasses:tierOf(kind.name)
    FleetsLook.hullIcon(tier, 34, C.Ink)
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    Style.text(kind.name, 22, C.Ink, F.Semibold)
    local note = string.format("%s, %.0f m \u{00b7} %s profile", ShipTierDefs.label(tier),
        HullClasses:lengthOf(kind.name), kind.flightProfile or "Solo")
    if design then note = note .. string.format(" \u{00b7} design %d of %d", design.index, design.of) end
    Style.text(note, 12, C.Ink3, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
end

---What it can do: a chip a standing order (bar Any), lit when it has what the order needs.
local function work(kind)
    local has = { mines = kind.miningLaser == true, armed = kind.armed == true }
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    for _, order in ipairs(FleetsLook.ORDERS) do
        if order.id ~= "any" then
            if FleetsLook.can(has, order) then
                Style.chip(order.label:upper(), order.color, tint(order.color, 0.1), order.icon, 11)
            else
                Style.chip(order.label:upper(), C.Ink3, nil, order.icon, 11)
            end
        end
    end
    Gui:endContainer()
end

---A bar of `value` against `most`, `width` wide, with a tick at the player's own ship's.
local function bar(value, yours, most, width, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, 12)
    Gui:setClipping(false)
    Style.rect(width, 5, C.Line3)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Style.rect(math.max(2, width * math.min(1, value / most)), 5, color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Style.rect(2, 12, C.Ink)
    Gui:setPosition(math.floor(width * math.min(1, yours / most)) - 1, 0)
    Gui:endContainer()
end

---A row of the comparison: its label, its bar (or the crew as figures) and its value.
local function fact(label, width, draw, value)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(22)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label, LABEL_W, 12, C.Ink2, F.Regular)
    draw(width - LABEL_W - VALUE_W)
    Style.fill()
    Style.text(value, 13, C.Ink, F.Number)
    Gui:endContainer()
end

---Its hold, hull and crew against the other ships offered (`scale.most`), the player's own marked.
local function facts(kind, scale, width)
    local most, yours = scale.most, scale.yours
    local crew = #(kind.crew or { "Captain" })
    fact("Hold", width, function(w) bar(kind.capacity or 0, yours.hold, most.hold, w, C.Holo) end,
        Style.thousands(kind.capacity or 0))
    fact("Hull", width, function(w) bar(kind.hullHealth or 0, yours.hull, most.hull, w, C.UpInk) end,
        Style.thousands(kind.hullHealth or 0))
    fact("Crew", width, function()
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        for _ = 1, crew do Style.icon("\u{f007}", 12, C.Ink2) end
        Gui:endContainer()
    end, tostring(crew))
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.rect(2, 10, C.Ink)
    Style.text("your ship", 11, C.Ink3, F.Regular)
    Gui:endContainer()
end

---A part's icon in its group's colour.
local function partIcon(part, kind)
    if part.type == "hull" then return FleetsLook.hullIcon(HullClasses:tierOf(kind.name), 14, C.Ink2) end
    local group, icon = LoadoutLook.ofType(part.type)
    if part.type == "weapon" then group, icon = "weapon", LoadoutLook.Icon.weapon end
    Style.icon(icon, 13, LoadoutLook.GroupColor[group])
end

---A row of the hull and parts: icon, name and revision, and price.
local function partRow(part, kind)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setFixedSize(18, 18)
    partIcon(part, kind)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    Style.text(part.name, 14, C.Ink, F.Medium)
    local note = part.revision and string.format("v%.1f", part.revision)
    if note then Style.text(note, 10, C.Ink3, F.Regular) end
    Style.fill()
    Style.money(part.price, 12, C.Ink2)
    Gui:endContainer()
end

---Its hull and parts with their prices, in a list that takes what the card leaves (it scrolls when
---that is too little); a note while its design is being made.
local function parts(offer, kind)
    Gui:beginHorizontalContainer()
    Style.text("HULL AND MODULES", 10, C.Ink3, F.Semibold)
    Style.fill()
    Style.text("PRICES", 10, C.Ink3, F.Semibold)
    Gui:endContainer()
    if not offer.parts then
        partRow(offer.hull, kind)
        Style.text("Its modules come with its design.", 12, C.Ink3, F.Italic)
        return
    end
    local rows = { offer.hull }
    for _, part in ipairs(offer.parts) do rows[#rows + 1] = part end
    local list = "shipyard:" .. offer.kind
    local first, last = Style.beginList(list, #rows, ROW_H)
    for i = first, last do partRow(rows[i], kind) end
    Style.endList(list)
end

-- Why it can't be bought, by `PlayerShipyard.blocker`.
local WHY = {
    design = "Its design is being drawn up.",
    stock = "No hull in stock: the yard builds the next one from its parts.",
}

---The line under the price: why it can't be bought, or what it is for.
local function why(offer, blocked, kind)
    if blocked == "trust" then return offer.needs, C.Warn end
    if blocked == "credits" then
        local short = offer.price - PlayerManager:credits()
        return string.format("Not enough credits: %s short.", Style.thousands(short)), C.DownInk
    end
    return WHY[blocked] or ROLE[offer.kind] or kind.name, C.Ink3
end

---The price: the total, and a bar of the hull's share against the parts'.
local function price(offer)
    if not offer.price then return Style.text("\u{2026}", 26, C.Ink3, F.Number) end
    Style.money(offer.price, 26, C.Ink)
    local hull = math.floor(PRICE_BAR_W * offer.hull.price / math.max(1, offer.price))
    Gui:beginHorizontalContainer()
    Gui:setSpacing(3)
    Style.rect(hull, 4, C.Ink3)
    Style.rect(PRICE_BAR_W - hull, 4, C.Holo)
    Gui:endContainer()
end

---The foot: the price, Buy (dim when it can't be bought, a lock beside it when the realm doesn't sell it to the
---player) and why not; or, once Buy is clicked, the question with Confirm and Cancel. Returns "buy", "confirm"
---or "cancel" for a click.
local function foot(offer, kind, asking, width)
    local blocked = PlayerShipyard.blocker(offer)
    local action = nil
    Style.rule(C.Line)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(8)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if asking and not blocked then
        Style.wrapped(string.format("Buy a %s for %s? It joins your fleet here, crewed, on Any orders.", kind.name,
            Style.thousands(offer.price)), 13, C.Ink, F.Regular, width - 2 * PAD)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(10)
        if Style.button("CONFIRM", 120, 32, Style.Button.Primary, 12) then action = "confirm" end
        if Style.button("CANCEL", 100, 32, Style.Button.Plain, 12) then action = "cancel" end
        Gui:endContainer()
    else
        Gui:beginHorizontalContainer()
        Gui:setSpacing(14)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        price(offer)
        Style.fill()
        if blocked == "trust" then Style.icon(ICON_LOCK, 14, C.Warn) end
        if Style.button("BUY", 96, 34, blocked and Style.Button.Off or Style.Button.Primary, 13) then
            action = "buy"
        end
        Gui:endContainer()
        local text, color = why(offer, blocked, kind)
        Style.wrapped(text, 12, color, F.Regular, width - 2 * PAD)
    end
    Gui:endContainer()
    return action
end

---Draws an offer's card `width` wide, as tall as the row leaves. `scale` holds the bars' ends
---(`most`) and the player's own ship's figures (`yours`); `asking` whether its Buy waits for a
---Confirm. Returns "buy", "confirm" or "cancel" for a click on its foot.
---@param offer ShipOffer
---@param scale { most: table, yours: table }
---@param asking boolean
---@param width number
---@param clock number Seconds, for the hologram's grain
---@return string|nil action
function ShipyardCard.draw(offer, scale, asking, width, clock)
    local kind = ShipKinds[offer.kind] or {}
    Style.beginPanel(width, nil)
    stage(offer, width - 2, clock)
    Gui:beginVerticalContainer()
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setPadding(PAD, 14)
    Gui:setSpacing(10)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    title(offer, kind)
    work(kind)
    facts(kind, scale, width - 2 * PAD)
    Style.gap(nil, 4)
    parts(offer, kind)
    Gui:endContainer()
    local action = foot(offer, kind, asking, width)
    Style.endPanel()
    return action
end

return ShipyardCard
