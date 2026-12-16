-- Shared state, helpers, and trading actions for all docked StationTabs submodules.

local Items = require("Shared.Registries.Items")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local MarketEvents = require("Modules.Economy.Managers.MarketEvents")
local MarketIntel = require("Modules.Economy.Managers.MarketIntel")
local PriceHistory = require("Modules.Economy.Managers.PriceHistory")
local StolenGoods = require("Modules.Economy.Managers.StolenGoods")
local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local Hulls = require("Shared.Registries.Hulls")
local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
local Sfx = require("Shared.Audio.Sfx")
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")

local C, _ = StationFrame.C, StationFrame.F
local px = StationFrame.px

local Shared = {
    Items = Items,
    PlayerWallet = PlayerWallet,
    PlayerCargo = PlayerCargo,
    MarketSystem = MarketSystem,
    StationTradeSystem = StationTradeSystem,
    PlayerStations = PlayerStations,
    PlayerFactories = PlayerFactories,
    PlayerForces = PlayerForces,
    PlayerBlueprints = PlayerBlueprints,
    ProductionDefinition = ProductionDefinition,
    BountyBoard = BountyBoard,
    ContractBoard = ContractBoard,
    MarketEvents = MarketEvents,
    MarketIntel = MarketIntel,
    PriceHistory = PriceHistory,
    StolenGoods = StolenGoods,
    ShipFittingSystem = ShipFittingSystem,
    PlayerFleet = PlayerFleet,
    Hulls = Hulls,
    StationFrame = StationFrame,
    Sfx = Sfx,
    UIJuice = UIJuice,
}

-- What each tab has picked, kept while the screen is open
Shared.state = {
    storage = {
        where = nil, itemId = nil, qty = nil, filter = "all",
        sort = { key = "name", asc = true },
        holdSort = { key = "name", asc = true },
    },
    market = { itemId = nil, side = "buy", qty = 1, price = nil, filter = "all", view = "book", search = "" },
    fitting = { slot = nil, filter = "slot" },
    bounty = { index = 1 },
    contracts = { index = 1 },
    industry = { mode = "manufacture", filter = "all", recipeId = nil, runs = 1 },
    crew = { scope = "here" },
}

function Shared.game() return Meridian end

function Shared.stationKey()
    local dock = Shared.game().docked
    return dock and dock.key or nil
end

function Shared.notify(text, ok, sfxName)
    Sfx.play(sfxName or (ok == false and "ui_error" or "ui_confirm"), 0.75)
    Shared.game():notify(text, ok == false and { 1.0, 0.4, 0.3 } or { 0.6, 0.9, 1.0 })
    if ok == false then StationFrame.failed(text) end
end

--- How many of `units` a market here will take (nil reason: all). Hot
--- goods and contraband go through a hideout's fence, never a market.
function Shared.lawfulLimit(itemId, units)
    local dock = Shared.game().docked
    local fenceHere = dock and dock.hideout
    if StolenGoods.isContraband(itemId) then
        return 0, fenceHere and "contraband: sell it to the fence" or "contraband: no lawful market touches it"
    end
    if StolenGoods.isIllicit(itemId) and not fenceHere then
        return 0, "smugglers' gear: no lawful market touches it"
    end
    local key = Shared.stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    -- Only the clean units: the hot ones stay hot whatever else is held
    local ok = math.min(units, StolenGoods.sellable(hangar, itemId, Shared.game().simTime or 0))
    if ok < units then
        return ok, fenceHere and "stolen goods are hot: sell them to the fence" or "stolen goods are hot: only a pirate fence buys them"
    end
    return units, nil
end

local fields = {}
---@param id string
---@param value integer
---@param onTyped fun(n: integer)
---@return table UIComponent
function Shared.numberField(id, value, onTyped)
    local f = fields[id]
    if f and f.value ~= value then f = nil end
    if not f then
        f = {
            value = value,
            view = UIComponent.TextView {
                text = tostring(value),
                editable = true,
                multiline = false,
                style = {
                    font = { size = px(16), family = "FiraMono" },
                    brush = C.TEXT,
                    selectionBrush = C.SELECT,
                    cursorBrush = C.TEXT,
                },
                width = px(StationFrame.STEP_VALUE_W - 24),
                backgroundColor = C.TILE,
                align = { AlignHorizontal.Right, AlignVertical.Center },
                callback = function() end,
            },
        }
        fields[id] = f
    end
    local ok, typed = pcall(function() return require("ffi").string(f.view.state.textData():text()) end)
    local n = ok and tonumber((typed or ""):match("^%s*(%d+)%s*$"))
    if n and n >= 1 and n ~= f.value then
        n = math.min(n, 1000000000)
        f.value = n
        onTyped(n)
    end
    return f.view
end

local textFields = {}
---@param id string
---@param value string
---@param width number
---@param onTyped fun(s: string)
---@return table UIComponent
function Shared.textField(id, value, width, onTyped)
    local str = value or ""
    local f = textFields[id]
    if f and f.value ~= str then f = nil end
    if not f then
        f = {
            value = str,
            view = UIComponent.TextView {
                text = str,
                editable = true,
                multiline = false,
                style = {
                    font = { size = px(13), family = "Roboto" },
                    brush = C.TEXT,
                    selectionBrush = C.SELECT,
                    cursorBrush = C.TEXT,
                },
                width = px(width),
                backgroundColor = C.NONE,
                align = { AlignHorizontal.Left, AlignVertical.Center },
                callback = function() end,
            },
        }
        textFields[id] = f
    end
    local ok, typed = pcall(function() return require("ffi").string(f.view.state.textData():text()) end)
    if ok and typed and typed ~= f.value then
        f.value = typed
        onTyped(typed)
    end
    return f.view
end

function Shared.buyNow(station, itemId, units)
    local key = Shared.stationKey()
    if not key then return end
    local def = Items:getDefinition(itemId)
    local result = MarketSystem:buyAtMarket(station, key, itemId, units)
    if result.filled > 0 then
        local game = Shared.game()
        require("Modules.Progression.Academy"):noteBought(itemId, game and game.currentSystemId)
        UIJuice.gain("buy", { key = "bought:" .. itemId, amount = result.filled,
            label = def and def.displayName or "?", note = "PURCHASED" })
        Shared.notify(string.format("Bought %d %s for %s (%s each).", result.filled, def and def.displayName or "?",
            PlayerWallet.format(result.credits), PlayerWallet.format(result.average or 0)), true, "trade_buy")
    elseif result.reason == "Not enough credits" then
        Shared.notify("Not enough credits.", false)
    else
        Shared.notify("Nothing on offer: " .. (result.reason or "no sellers"), false)
    end
end

function Shared.sellNow(station, itemId, units)
    local key = Shared.stationKey()
    if not key then return end
    local def = Items:getDefinition(itemId)
    local why
    units, why = Shared.lawfulLimit(itemId, units)
    if units <= 0 then
        Shared.notify("Cannot sell it here: " .. why, false)
        return
    end
    if why then Shared.notify(string.format("Selling only %d: %s.", units, why), false) end
    local result = MarketSystem:sellAtMarket(station, key, itemId, units)
    local sold = result.filled + (result.scrapped or 0)
    if sold > 0 then
        local game = Shared.game()
        require("Modules.Progression.Academy"):sold(itemId, game and game.currentSystemId)
        UIJuice.gain("sell", { key = "sold:" .. itemId, amount = result.credits or 0, unit = "cr",
            label = def and def.displayName or "?", note = "SOLD" })
        require("Modules.Progression.ProfessionTracks"):addXp("industrialist", math.max(1, math.floor((result.credits or 0) / 500)), Shared.game())
        local note = (result.scrapped or 0) > 0
            and string.format(" (%d of it as scrap: nobody was bidding)", result.scrapped) or ""
        Shared.notify(string.format("Sold %d %s for %s (%s each)%s.", sold, def and def.displayName or "?",
            PlayerWallet.format(result.credits), PlayerWallet.format(result.average or 0), note), true, "trade_sell")
    else
        Shared.notify("Could not sell: " .. (result.reason or "nothing to sell"), false)
    end
end

function Shared.placeOrder(station, side, itemId, units, price)
    local key = Shared.stationKey()
    if not key then return end
    if side == "sell" then
        local why
        units, why = Shared.lawfulLimit(itemId, units)
        if units <= 0 then
            Shared.notify("Cannot sell it here: " .. why, false)
            return
        end
    end
    local result = MarketSystem:placeOrder(station, key, side, itemId, units, price)
    local tradeSfx = side == "sell" and "trade_sell" or "trade_buy"
    if result.filled > 0 then
        local def = Items:getDefinition(itemId)
        if side == "sell" then
            UIJuice.gain("sell", { key = "sold:" .. itemId, amount = result.credits or 0, unit = "cr",
                label = def and def.displayName or "?", note = "SOLD" })
        else
            UIJuice.gain("buy", { key = "bought:" .. itemId, amount = result.filled,
                label = def and def.displayName or "?", note = "PURCHASED" })
        end
    end
    if result.filled > 0 and result.resting then
        Shared.notify(string.format("%d filled at once, %d standing at %s", result.filled, result.resting.units,
            PlayerWallet.format(price)), true, tradeSfx)
    elseif result.filled > 0 then
        Shared.notify(string.format("Filled %d at an average of %s", result.filled,
            PlayerWallet.format(result.average or 0)), true, tradeSfx)
    elseif result.resting then
        Shared.notify(string.format("%s order standing: %d at %s", side == "buy" and "Buy" or "Sell",
            result.resting.units, PlayerWallet.format(price)))
    elseif result.reason == "Not enough credits" then
        Shared.notify("Not enough credits.", false)
    else
        Shared.notify("Order refused: " .. (result.reason or "no"), false)
    end
end

--- Move goods between two stores; says what happened
function Shared.move(item, from, to, units, what)
    if units < 1 then return end
    -- Stolen goods go first and stay hot where they go
    local put = from:moveTo(to, item.id, units, Shared.game().simTime or 0)
    if put > 0 then
        Shared.notify(string.format("Moved %d %s %s", put, item.displayName, what))
    else
        Shared.notify("No room for that.", false)
    end
end

--- Move everything in one store to another (the hold into the hangar); says
--- what happened
function Shared.moveAll(from, to, what)
    local now = Shared.game().simTime or 0
    local moved, left = 0, 0
    for _, row in ipairs(from:list()) do
        local put = from:moveTo(to, row.item.id, row.units, now)
        moved = moved + put
        left = left + row.units - put
    end
    if moved == 0 then
        Shared.notify(left > 0 and "No room for that." or "Nothing to move.", false)
    elseif left > 0 then
        Shared.notify(string.format("Moved %d units %s; %d had no room", moved, what, left), false)
    else
        Shared.notify(string.format("Moved %d units %s", moved, what))
    end
end

--- What filling `units` at the market would cost (buying) or bring
--- (selling): walks the book's best orders. Returns credits, units filled.
function Shared.marketFill(station, side, itemId, units)
    local book = MarketSystem:book(station)
    local orders = book:orders(side == "buy" and "sell" or "buy", itemId)
    local sorted = {}
    for _, o in ipairs(orders) do sorted[#sorted + 1] = o end
    table.sort(sorted, function(a, b)
        if side == "buy" then return a.price < b.price end
        return a.price > b.price
    end)
    local credits, filled = 0, 0
    for _, o in ipairs(sorted) do
        if filled >= units then break end
        if o.owner ~= "player" then
            local take = math.min(units - filled, o.units)
            credits = credits + take * o.price
            filled = filled + take
        end
    end
    return credits, filled
end

--- Who an order is from, in a word
function Shared.ownerName(order)
    if order.owner == "player" then return "you" end
    if order.owner == "station" then return "this station" end
    if order.owner == "npc" then return "trader" end
    return tostring(order.owner or "-")
end

--- A card on a station's ship list (the Hangar tab, Fitting's Hangar card).
---@class StationShipCard
---@field name string
---@field sub string|nil under the name: the ship's class
---@field line string
---@field label string|nil the button's label; nil for the ship being flown
---@field act fun()|nil
---@field current boolean|nil the ship being flown

--- The player's ships at a station as cards: the one being flown (when
--- `withActive`), the others parked here (BOARD) and the spare hulls in its
--- berths (FIT OUT, which makes a new empty ship of one).
---@param key string|nil the station key (nil: none)
---@param withActive boolean|nil
---@return StationShipCard[]
function Shared.shipCards(key, withActive)
    local cards = {}
    if not key then return cards end
    local flying = withActive and PlayerFleet:active() or nil
    if flying then
        cards[#cards + 1] = {
            name = flying.name,
            sub = PlayerFleet.classLine(flying),
            line = PlayerFleet.describe(flying),
            current = true,
        }
    end
    for _, other in ipairs(PlayerFleet:parkedAt(key)) do
        cards[#cards + 1] = {
            name = other.name,
            sub = PlayerFleet.classLine(other),
            line = PlayerFleet.describe(other),
            label = "BOARD",
            act = function() Meridian:flyShip(other) end,
        }
    end
    for _, row in ipairs(PlayerFactories:hangar(key):list()) do
        local hull = Hulls:forItem(row.item.id)
        if hull then
            cards[#cards + 1] = {
                name = string.format("%s hull  x%d", hull.displayName, row.units),
                sub = string.format("Class %s", hull.class or "?"),
                line = "New, empty: fit it out to fly it",
                label = "FIT OUT",
                act = function() Meridian:commissionHull(hull) end,
            }
        end
    end
    return cards
end

--- A ship card's height (design px).
Shared.SHIP_CARD_H = 80

--- The height (design px) of `rows` rows of ship cards.
---@param rows integer
---@return integer
function Shared.shipCardsHeight(rows)
    return rows * Shared.SHIP_CARD_H + math.max(0, rows - 1) * 12
end

--- Draw ship cards `perRow` to a row in `width` (design px), at most
--- `maxRows` rows (default all). Returns how many were drawn.
---@param cards StationShipCard[]
---@param width number
---@param perRow integer
---@param maxRows integer|nil
---@return integer drawn
function Shared.drawShipCards(cards, width, perRow, maxRows)
    local F = StationFrame.F
    local txt, clip, button = StationFrame.txt, StationFrame.clip, StationFrame.button
    local cardW = math.floor((width - (perRow - 1) * 12) / perRow)
    -- The text has the card less its padding and button
    local textW = math.max(80, cardW - 32 - 110)
    local nameChars = math.floor(textW / 9)
    local lineChars = math.floor(textW / 6)
    local last = #cards
    if maxRows then last = math.min(last, maxRows * perRow) end
    Gui:beginVerticalContainer()
    Gui:setSpacing(px(12))
    for i = 1, last, perRow do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(px(12))
        for j = i, math.min(i + perRow - 1, last) do
            local card = cards[j]
            Gui:beginStackContainer()
            Gui:setFixedSize(px(cardW), px(Shared.SHIP_CARD_H))
            Gui:setBackgroundColor(card.current and C.SELECT or C.TILE)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(card.current and C.ACCENT or C.RULE)
            Gui:setPadding(px(16), 0)
            Gui:beginVerticalContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            txt(clip(card.name, nameChars), F.HEAD_SEMI, 16, C.TEXT)
            if card.sub then txt(card.sub, F.BODY, 12, C.SUB) end
            txt(clip(card.line, lineChars), F.MONO, 11, C.DIM)
            Gui:endContainer()
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if card.label then
                if button(card.label, { kind = "outline", height = 40, size = 14 }) and card.act then card.act() end
            else
                txt("FLYING", F.BODY_SEMI, 12, C.ACCENT)
            end
            Gui:endContainer()
            Gui:endContainer()
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    return last
end

return Shared
