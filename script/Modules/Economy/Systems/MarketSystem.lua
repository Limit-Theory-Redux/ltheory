local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local Influence = require("Modules.NPC.Influence")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local Loaded = require("Shared.Helpers.Loaded")

--- The market: every station has an order book, and what a thing is worth
--- there is what someone will pay for it.
---
--- Nothing has a price of its own. A station posts buy orders for what its
--- production lines need and sell orders for what it is sitting on, priced
--- from the item's base value and how badly it needs it
--- (`StationTradeSystem:basePrice`, which is now only the station's opinion,
--- not the price). Everyone else -- the player, the NPC haulers -- trades
--- against those orders or posts their own, and a trade happens at the price
--- of the order that was already there. Undercut the best ask by a credit and
--- you get the next buyer.
---
--- The player can trade two ways:
---  * at the market: take the best orders now, for whatever they are asking;
---  * with a limit order: name a price and wait. Credits are escrowed for a
---    buy order and the goods taken for a sell order, both refunded if it is
---    cancelled or lapses. Placing one costs a broker's fee
---    (`Config.game.market.brokerFee`), and a sale pays tax
---    (`salesTax`) -- the two reasons not to place orders carelessly.
---
--- Orders are per station: to trade a market you dock at it. The books of
--- nearby systems can be *read* from what was last seen of them
--- (`MarketIntel`), which is where the price differences worth flying for
--- show up.
---@class (exact) MarketSystem
---@field player MarketPlayerAccess|nil
---@field now number|nil
---@field OrderState { New: string, Open: string, Parked: string, Filled: string, Cancelled: string, Expired: string }
---@field escrowHolds fun(order: MarketOrder): boolean, string|nil
---@field transition fun(order: MarketOrder, to: string): boolean
---@field factionOf fun(key: string): string|nil
---@field playerRates fun(key: string): { tax: number, fee: number, tariff: number, embargo: boolean, faction: string|nil, doctrineTariff: number|nil, warSurcharge: number|nil }
---@field parked table<string, MarketOrder[]>
---@field offscreenTrade table<string, { ore: number, visits: number }>
---@field wholesaleState WholesaleState
local MarketSystem = {}

---@class (exact) MarketPlayerAccess
---@field hangar fun(key: string): StockComponent
---@field cargo fun(): StockComponent

---@class (exact) MarketQuote
---@field bid integer|nil
---@field ask integer|nil
---@field last number|nil
---@field lastAt number|nil
---@field bidUnits integer
---@field askUnits integer
---@field volume integer
---@field item? ItemDefinition

---@class (exact) MarketSubmitResult
---@field filled integer
---@field credits integer
---@field fee integer
---@field average? number
---@field resting? MarketOrder
---@field reason? string
---@field scrapped? integer
---@field scrapCredits? integer
---@field unsold? integer
---@field glutted? boolean

--- Who the goods and credits move through for the player's side of a trade.
--- Set by the game state (`Meridian`): `hangar(key)` is the player's
--- store at that station and `cargo()` their ship's hold.
---@type MarketPlayerAccess|nil
MarketSystem.player = nil

--- Tell the market where the player's goods live.
---@param accessors MarketPlayerAccess
function MarketSystem:setPlayerAccess(accessors)
    self.player = accessors
end

------------------------------------------------------------------------------
-- An order's life
--
--   (new) --rest--> open --fill (part)--> open
--     |               |---fill (all)----> filled      (final)
--     |               |---cancel--------> cancelled   (final)
--     |               |---lapse---------> expired     (final)
--     |               '---park----------> parked --unpark--> open
--     |                                    parked --fill (all), lapse--> filled, expired
--     |                                      (an outpost's market trades on unseen: `tradeParked`)
--     '--fill (all) --> filled; a market order's remainder --> cancelled
--
-- Every change of state goes through `transition`, which refuses any other
-- move (and logs it), and for the player's orders checks the escrow: while
-- an order is open or parked, a sell holds exactly its remaining units and a
-- buy exactly its remaining units at its price in credits. So the player's
-- goods and credits are never lost or made: they are in the hangar, the
-- wallet, held by an order, or traded.
------------------------------------------------------------------------------

---@enum OrderState
MarketSystem.OrderState = {
    New = "new",
    Open = "open",
    Parked = "parked",
    Filled = "filled",
    Cancelled = "cancelled",
    Expired = "expired",
}
local S = MarketSystem.OrderState

local TRANSITIONS = {
    [S.New] = { [S.Open] = true, [S.Filled] = true, [S.Cancelled] = true },
    [S.Open] = { [S.Filled] = true, [S.Cancelled] = true, [S.Expired] = true, [S.Parked] = true },
    [S.Parked] = { [S.Open] = true, [S.Filled] = true, [S.Expired] = true },
}

--- Whether a player's order holds what it should for what is left of it.
---@param order MarketOrder
---@return boolean ok, string|nil problem
function MarketSystem.escrowHolds(order)
    if order.owner ~= "player" then return true end
    local state = order.state
    if state ~= S.Open and state ~= S.Parked then
        if (order.escrowUnits or 0) ~= 0 or (order.escrowCredits or 0) ~= 0 then
            return false, string.format("a %s order still holds %d units, %d credits",
                tostring(state), order.escrowUnits or 0, order.escrowCredits or 0)
        end
        return true
    end
    if order.side == "sell" and (order.escrowUnits or 0) ~= order.units then
        return false, string.format("a sell order of %d units holds %d", order.units, order.escrowUnits or 0)
    end
    if order.side == "buy" and (order.escrowCredits or 0) ~= order.price * order.units then
        return false, string.format("a buy order of %d at %d holds %d credits",
            order.units, order.price, order.escrowCredits or 0)
    end
    return true
end

--- Move an order to another state, if that is a move it can make.
---@param order MarketOrder
---@param to string an OrderState
---@return boolean moved
function MarketSystem.transition(order, to)
    -- An order from a save made before orders had states: it was open
    local from = order.state or (order.expiresAt and S.Open or S.New)
    if not (TRANSITIONS[from] and TRANSITIONS[from][to]) then
        Log.Error("Market: an order of item %s cannot go from %s to %s",
            tostring(order.itemId), tostring(from), tostring(to))
        return false
    end
    order.state = to
    local ok, problem = MarketSystem.escrowHolds(order)
    if not ok then Log.Error("Market: %s (item %s)", problem, tostring(order.itemId)) end
    return true
end

--- Give a player's order's goods and credits back, as it ends.
---@param key string|nil
---@param order MarketOrder
local function release(key, order)
    if order.side == "buy" and (order.escrowCredits or 0) > 0 then
        PlayerWallet:add(order.escrowCredits, "Order closed: credits back")
    elseif order.side == "sell" and (order.escrowUnits or 0) > 0 then
        -- Back in full: they came out of this hangar (room or not)
        local hangar = key and MarketSystem:playerStore(key)
        if hangar then
            hangar:restore(order.itemId, order.escrowUnits)
        elseif MarketSystem.player and MarketSystem.player.cargo then
            MarketSystem.player.cargo():restore(order.itemId, order.escrowUnits)
        end
    end
    order.escrowCredits, order.escrowUnits = 0, 0
end

---@param station Entity
---@return OrderBookComponent
function MarketSystem:book(station)
    local book = station:get(Economy.OrderBook)
    if not book then book = station:add(Economy.OrderBook()) end
    ---@cast book -nil
    return book
end

--- What the player's goods are held in at a station: the hangar, so an order
--- is backed by goods that are actually there.
---@param key string
---@return StockComponent|nil
function MarketSystem:playerStore(key)
    if not self.player or not self.player.hangar then return nil end
    return self.player.hangar(key)
end

------------------------------------------------------------------------------
-- Quotes
------------------------------------------------------------------------------

--- What an item stands at here: the best bid, the best ask, the last trade
--- and how much is wanted and offered.
---@param station Entity
---@param itemId integer
---@return MarketQuote
function MarketSystem:quote(station, itemId)
    local book = self:book(station)
    local last, lastAt = book:last(itemId)
    local bidUnits, askUnits = book:depth(itemId)
    return {
        bid = book:bid(itemId),
        ask = book:ask(itemId),
        last = last,
        lastAt = lastAt,
        bidUnits = bidUnits,
        askUnits = askUnits,
        volume = book:getVolume(itemId),
    }
end

--- Everything with an order or a trade at this station, best first by item id.
---@param station Entity
---@return MarketQuote[] rows
function MarketSystem:listing(station)
    local book = self:book(station)
    ---@type MarketQuote[]
    local rows = {}
    for _, itemId in ipairs(book:items()) do
        local def = Items:getDefinition(itemId)
        if def then
            local quote = self:quote(station, itemId)
            quote.item = def
            rows[#rows + 1] = quote
        end
    end
    return rows
end

------------------------------------------------------------------------------
-- The player's rates
------------------------------------------------------------------------------

--- Who runs a station's market: the polity holding its system (a station
--- key is "system:index").
---@param key string
---@return string|nil
function MarketSystem.factionOf(key)
    local digits = key:match("^(%d+):")
    local owner = digits and require("Modules.NPC.Polities"):ownerOf(math.floor(tonumber(digits) or 0))
    return owner and owner.id or nil
end

--- What the player pays at a station's market: sales tax and broker fee
--- (none at their own outpost, nor where they hold the majority stake),
--- times the tariff its polity charges for the share the player has taken
--- from it lately, bounded owning-polity doctrine traits, and temporary
--- blockade or post-capture surcharges; and whether it trades with the
--- player at all.
---@param key string
---@return {tax: number, fee: number, tariff: number, embargo: boolean, faction: string|nil, doctrineTariff: number|nil, warSurcharge: number|nil}
function MarketSystem.playerRates(key)
    local cfg = Config.game.market
    local free = PlayerStations.isOwnedKey(key)
    -- A majority's perks hold while the system's owner is not hostile
    local holder = MarketSystem.factionOf(key)
    free = free or (require("Modules.Economy.Managers.StationEquity"):isMajority(key)
        and not (holder and require("Modules.NPC.Reputation"):isHostile(holder)))
    if free then return { tax = 0, fee = 0, tariff = 1, embargo = false } end
    local faction = holder
    local ic = Config.game.influence
    local tariff, embargo = 1, false
    local doctrineTariff, warSurcharge = 1.0, 0.0
    if faction then
        local Polities = require("Modules.NPC.Polities")
        local takenTariff = 1 + ic.tariff.perTaken * (Polities.taken[faction] or 0)
        local owner = Polities.byId[faction]
        if owner and Polities.modifiersOf then
            local mod = Polities:modifiersOf(owner)
            doctrineTariff = 1.0 + (1.0 - mod.guildProtection) * 0.45 + (mod.patrolMult - 1.0) * 0.20
            if doctrineTariff < 0.85 then doctrineTariff = 0.85 end
            if doctrineTariff > 1.25 then doctrineTariff = 1.25 end
        end
        local digits = key:match("^(%d+):")
        local systemId = digits and math.floor(tonumber(digits) or 0) or nil
        if systemId then
            if Polities.recentRaid and Polities:recentRaid(systemId) then
                warSurcharge = 0.15
            elseif Polities.recentCapture and Polities:recentCapture(systemId) then
                warSurcharge = 0.12
            end
            local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
            if MarketEvents and MarketEvents.affecting then
                local now = MarketEvents.now or 0
                for _, e in ipairs(MarketEvents:affecting(systemId, nil)) do
                    if (e.kind == "war_raid" or e.kind == "war_capture" or e.kind == "raids")
                        and MarketEvents.weight(e, now) > 0.15 then
                        warSurcharge = math.max(warSurcharge, 0.10)
                        break
                    end
                end
            end
            if warSurcharge > 0.25 then warSurcharge = 0.25 end
        end
        tariff = math.min(ic.tariff.max, takenTariff * doctrineTariff + warSurcharge)
        embargo = require("Modules.NPC.Reputation"):get(faction) < ic.embargoBelow
    end
    local discount = ProfessionTracks:discountMultiplier("industrialist")
    return {
        tax = cfg.salesTax * tariff * discount,
        fee = cfg.brokerFee * tariff * discount,
        tariff = tariff,
        embargo = embargo,
        faction = faction,
        doctrineTariff = doctrineTariff,
        warSurcharge = warSurcharge,
    }
end

------------------------------------------------------------------------------
-- Settlement
------------------------------------------------------------------------------

--- Hand `units` of an item to the buyer and the credits to the seller, for
--- one fill at `price`. Returns what the player paid or was paid, after tax.
---@param station Entity
---@param key string the station key, for the player's store
---@param buy MarketOrder
---@param sell MarketOrder
---@param units integer
---@param price integer
---@return integer playerCredits what the player's wallet moved by (negative: paid)
local function settle(station, key, buy, sell, units, price)
    local cfg = Config.game.market
    local stock = station:get(Economy.Stock)
    local hangar = MarketSystem:playerStore(key)
    local gross = price * units
    local walletChange = 0
    -- At the player's own outpost the owner pays no tax, and the tax anyone
    -- else pays is the owner's
    local owned = PlayerStations.isOwnedKey(key)
    -- The player's part in it is influence here: more for bringing the
    -- station something it is short of
    if buy.owner == "player" or sell.owner == "player" then
        local wanted = false
        if sell.owner == "player" and stock and StationTradeSystem:trades(station, sell.itemId) then
            wanted = stock:count(sell.itemId)
                < StationTradeSystem:targetStock(station, sell.itemId) * Config.game.freight.importBelow
        end
        Influence.trade(gross, wanted)
    end

    -- The seller hands over the goods
    if sell.owner == "station" then
        if stock then stock:remove(sell.itemId, units) end
    elseif sell.owner == "npc" then
        -- From the NPC's own hold; it pays the tax out of the proceeds
        local tax = math.floor(gross * cfg.salesTax)
        if owned and tax > 0 then
            PlayerWallet:add(tax, "Outpost tax")
            PlayerStations:recordIncome(key, "taxes", tax)
            walletChange = walletChange + tax
        end
    else
        -- A player's sell order holds its goods already (escrowUnits)
        sell.escrowUnits = math.max(0, (sell.escrowUnits or units) - units)
        local tax = math.floor(gross * MarketSystem.playerRates(key).tax)
        PlayerWallet:add(gross - tax, "Market sale")
        walletChange = walletChange + (gross - tax)
        if owned then PlayerStations:recordIncome(key, "sales", gross) end
    end

    -- The buyer takes them (NPC buyers take goods into their own hold, nothing to do here)
    if buy.owner == "station" then
        if stock then stock:add(buy.itemId, units) end
        StationTradeSystem:invalidate(station)
    elseif buy.owner ~= "npc" then
        if owned then PlayerStations:recordIncome(key, "purchases", gross) end
        if hangar then
            -- A fill is never more than the hangar has room for (`submit`)
            local added = hangar:add(buy.itemId, units)
            if added < units then
                Log.Error("Market: a fill of %d did not fit storage (%d did)", units, added)
                hangar:restore(buy.itemId, units - added)
            end
        end
        -- Paid out of the credits the order escrowed
        buy.escrowCredits = math.max(0, (buy.escrowCredits or gross) - gross)
    end
    return walletChange
end

------------------------------------------------------------------------------
-- Orders
------------------------------------------------------------------------------

--- How many units a station could still honour of its own order: it sells
--- only what it has, and buys only up to what it wants to hold.
---@param station Entity
---@param order MarketOrder
---@return integer
local function stationCapacity(station, order)
    local stock = station:get(Economy.Stock)
    if not stock then return 0 end
    if order.side == "sell" then
        return stock:count(order.itemId)
    end
    local ceiling = math.floor(StationTradeSystem:targetStock(station, order.itemId)
        * StationTradeSystem.buyCeiling(order.itemId))
    return math.max(0, ceiling - stock:count(order.itemId))
end

--- Match an incoming order against the book, and rest what is left of it (a
--- market order rests nothing).
---
--- `price` of nil means "at the market": take whatever the other side is
--- asking, best first.
---@param station Entity
---@param key string
---@param side string "buy" or "sell"
---@param itemId integer
---@param units integer
---@param price integer|nil the worst price acceptable, nil for the market
---@param owner string "player" or "station"
---@param rest boolean|nil rest the remainder in the book (a limit order)
---@return MarketSubmitResult result
function MarketSystem:submit(station, key, side, itemId, units, price, owner, rest)
    local cfg = Config.game.market
    local book = self:book(station)
    local result = { filled = 0, credits = 0, fee = 0 }
    units = math.floor(units or 0)
    if units <= 0 then
        result.reason = "nothing to trade"
        return result
    end
    local def = Items:getDefinition(itemId)
    if not def then
        result.reason = "no such item"
        return result
    end
    if owner == "player" and MarketSystem.playerRates(key).embargo then
        result.reason = "embargo: this market will not trade with you"
        return result
    end

    ---@type MarketOrder
    local incoming = {
        side = side, itemId = itemId, price = price, units = units, owner = owner,
        placedAt = self.now or 0, state = S.New,
    }
    local otherSide = side == "buy" and "sell" or "buy"
    local hangar = self:playerStore(key)

    -- The player's own goods and credits have to be there before anything
    -- trades: a sell takes the goods out of the hangar, a buy holds credits.
    if owner == "player" then
        if side == "sell" then
            if not hangar then
                result.reason = "no storage here"
                return result
            end
            local held = hangar:count(itemId)
            if held < units then units = held end
            if units <= 0 then
                result.reason = "none of that in storage"
                return result
            end
            incoming.units = units
            incoming.escrowUnits = hangar:remove(itemId, units)
        end
    end

    -- Cross the book: trade against what is already there, at its price --
    -- never against an order of the same owner (a player whose own bid tops
    -- the book would otherwise sell into it, paying tax and fees to move
    -- their own goods and credits round in a circle)
    -- A player can only buy what their hangar has room for: this purchase,
    -- or a buy order of theirs that this sale fills
    local function roomFor()
        if not hangar then return math.huge end
        return hangar:getRoomFor(itemId)
    end
    while incoming.units > 0 do
        local resting = nil
        for _, candidate in ipairs(book:orders(otherSide, itemId)) do
            -- A player's resting bid with no room in their hangar waits
            local blocked = candidate.owner == "player" and candidate.side == "buy" and roomFor() <= 0
            if candidate.owner ~= owner and not blocked then
                resting = candidate
                break
            end
        end
        if not resting then break end
        local crosses = price == nil
            or (side == "buy" and resting.price <= price)
            or (side == "sell" and resting.price >= price)
        if not crosses then break end

        ---@type integer
        local available = resting.units
        if resting.owner == "station" then
            -- A station sells only what it has and buys only up to what it
            -- wants to hold; an order it can no longer honour comes off
            local cap = math.floor(stationCapacity(station, resting))
            if cap < available then available = cap end
            if available <= 0 then
                book:remove(resting)
                goto continue
            end
        end
        ---@type integer
        local fill = incoming.units < available and incoming.units or available
        -- Into the player's hangar: no more than it holds
        if (side == "buy" and owner == "player") or (resting.owner == "player" and resting.side == "buy") then
            local room = math.floor(roomFor())
            if room < fill then fill = room end
            if fill <= 0 then
                if owner == "player" then result.reason = "no room in storage" end
                break
            end
        end

        -- The player pays for each fill as it happens, at the resting price,
        -- which is never worse than the limit they named
        if side == "buy" and owner == "player" then
            local affordable = math.floor(PlayerWallet:get() / resting.price)
            if affordable < fill then fill = affordable end
            if fill <= 0 then
                result.reason = "Not enough credits"
                break
            end
            PlayerWallet:remove(resting.price * fill, "Market purchase: " .. def.displayName)
            incoming.escrowCredits = (incoming.escrowCredits or 0) + resting.price * fill
        end

        local buyOrder = side == "buy" and incoming or resting
        local sellOrder = side == "buy" and resting or incoming
        settle(station, key, buyOrder, sellOrder, fill, resting.price)
        book:recordTrade(itemId, resting.price, fill, self.now or 0)

        result.filled = result.filled + fill
        result.credits = result.credits + resting.price * fill
        incoming.units = incoming.units - fill
        ---@type integer
        local restLeft = resting.units - fill
        resting.units = restLeft
        if resting.units <= 0 then
            book:remove(resting)
            MarketSystem.transition(resting, S.Filled)
        elseif resting.owner == "player" then
            local ok, problem = MarketSystem.escrowHolds(resting)
            if not ok then Log.Error("Market: %s (item %s)", problem, tostring(itemId)) end
        end
        ::continue::
    end

    -- What is left of a limit order waits in the book, backed by credits (a
    -- buy) or by the goods already taken (a sell), and costs a broker's fee
    if rest and incoming.units > 0 and price then
        if owner == "player" then
            local value = price * incoming.units
            -- No broker at the player's own outpost; a tariff where they are resented
            local fee = math.ceil(value * MarketSystem.playerRates(key).fee)
            local needed = side == "buy" and value + fee or fee
            if not PlayerWallet:remove(needed, side == "buy"
                    and "Market order and broker fee" or "Broker fee") then
                -- Cannot back the rest of it: give back what it was holding
                incoming.escrowCredits = 0 -- what it paid for its fills is spent
                release(key, incoming)
                MarketSystem.transition(incoming, incoming.units > 0 and S.Cancelled or S.Filled)
                result.reason = result.filled > 0
                    and "filled what it could; not enough credits for the rest"
                    or "Not enough credits"
                return result
            end
            if side == "buy" then incoming.escrowCredits = value end
            result.fee = fee
        end
        incoming.escrowCredits = incoming.escrowCredits or 0
        incoming.expiresAt = (self.now or 0) + cfg.orderLifetime
        book:insert(incoming)
        MarketSystem.transition(incoming, S.Open)
        result.resting = incoming
    else
        -- Done: all of it traded, or (a market order) nobody left to trade
        -- with, whose remainder goes back
        if side == "buy" then incoming.escrowCredits = 0 end -- spent on its fills
        if owner == "player" then release(key, incoming) end
        MarketSystem.transition(incoming, incoming.units > 0 and S.Cancelled or S.Filled)
    end

    if result.filled > 0 then
        result.average = result.credits / result.filled
    end
    return result
end

--- Buy at the market: take the best asks until `units` are bought or nothing
--- is cheap enough.
---@param station Entity
---@param key string
---@param itemId integer
---@param units integer
---@return MarketSubmitResult result
function MarketSystem:buyAtMarket(station, key, itemId, units)
    return self:submit(station, key, "buy", itemId, units, nil, "player", false)
end

--- Sell at the market: hit the best bids. Whatever nobody bids for the
--- station will take as scrap (`Config.game.market.scrapFactor` of what it
--- reckons the thing is worth), so a hold of something unwanted is never
--- simply stuck -- but a scrap sale is not a market price and does not go in
--- the book's history.
---@param station Entity
---@param key string
---@param itemId integer
---@param units integer
---@return MarketSubmitResult result with `scrapped` and `scrapCredits` when some went for scrap
function MarketSystem:sellAtMarket(station, key, itemId, units)
    local result = self:submit(station, key, "sell", itemId, units, nil, "player", false)
    local hangar = self:playerStore(key)
    if not hangar then return result end
    local left = math.min(units - result.filled, hangar:count(itemId))
    if left <= 0 then return result end
    -- Nobody buys scrap at the player's own outpost: the owner would be
    -- paying themselves out of nothing
    if PlayerStations.isOwnedKey(key) then return result end

    local cfg = Config.game.market
    local def = Items:getDefinition(itemId)
    local isTradedCommodity = StationTradeSystem:trades(station, itemId)
        and (not def or def.group ~= "Waste")
    local liveBase = StationTradeSystem:basePrice(station, itemId)
    local scrapFloor = math.max(1, math.floor(liveBase * cfg.scrapFactor))
    if cfg.scrapMaxPrice and cfg.scrapMaxPrice < scrapFloor then
        scrapFloor = cfg.scrapMaxPrice
    end

    local takeCount = left
    local unsold = 0
    ---@type integer
    local price = scrapFloor
    local isGlutted = false

    if isTradedCommodity and cfg.bulkLiquidationFactor then
        local stock = station:get(Economy.Stock)
        local held = stock and stock:count(itemId) or 0
        local target = StationTradeSystem:targetStock(station, itemId)
        local ceiling = math.max(1, math.floor(target * StationTradeSystem.buyCeiling(itemId)))
        local overflowMult = cfg.overflowCeilingMult or 2.5
        local overflowCap = math.max(ceiling + 1, math.floor(ceiling * overflowMult))
        local room = math.max(0, overflowCap - held)
        takeCount = math.min(left, room)
        unsold = left - takeCount
        if takeCount <= 0 then
            result.unsold = unsold
            result.reason = "Station overflow storage is full"
            return result
        end

        local bulkMax = math.max(scrapFloor, math.floor(liveBase * cfg.bulkLiquidationFactor))
        if cfg.bulkLiquidationMaxPrice and cfg.bulkLiquidationMaxPrice < bulkMax then
            bulkMax = cfg.bulkLiquidationMaxPrice
        end
        local span = math.max(1, overflowCap - ceiling)
        local midStock = held + takeCount * 0.5
        local glutProgress = math.max(0, math.min(1, (midStock - ceiling) / span))
        local decay = (1 - glutProgress) * (1 - glutProgress)
        price = math.max(scrapFloor, math.floor(scrapFloor + (bulkMax - scrapFloor) * decay))
        isGlutted = glutProgress > 0.1 or price <= scrapFloor
    end

    local taken = hangar:remove(itemId, takeCount)
    if taken <= 0 then
        if unsold > 0 then
            result.unsold = unsold
            result.reason = "Station overflow storage is full"
        end
        return result
    end
    StationTradeSystem:deliver(station, itemId, taken)
    local gross = price * taken
    local tax = math.floor(gross * MarketSystem.playerRates(key).tax)
    PlayerWallet:add(gross - tax, "Sold as scrap")
    result.scrapped = taken
    result.scrapCredits = gross - tax
    result.glutted = isGlutted
    if unsold > 0 then
        result.unsold = unsold
        result.reason = "Station overflow storage is full"
    end
    result.credits = result.credits + gross
    if result.filled + taken > 0 then
        result.average = result.credits / (result.filled + taken)
    end
    return result
end

--- Place a limit order at a price of the player's choosing.
---@param station Entity
---@param key string
---@param side string
---@param itemId integer
---@param units integer
---@param price integer
---@return MarketSubmitResult result
function MarketSystem:placeOrder(station, key, side, itemId, units, price)
    return self:submit(station, key, side, itemId, units, math.max(1, math.floor(price)),
        "player", true)
end

--- Cancel an order and give back what it was holding.
---@param station Entity
---@param key string
---@param order MarketOrder
---@param lapsed boolean|nil it ran out of time (expired), not cancelled
---@return boolean cancelled
function MarketSystem:cancel(station, key, order, lapsed)
    local book = self:book(station)
    if not book:remove(order) then return false end
    if order.owner == "player" then release(key, order) end
    MarketSystem.transition(order, lapsed and S.Expired or S.Cancelled)
    return true
end

------------------------------------------------------------------------------
-- NPCs at the player's outposts
------------------------------------------------------------------------------

--- The best price the player bids for an item here, or nil.
---@param station Entity
---@param itemId integer
---@return integer|nil
function MarketSystem:bestPlayerBid(station, itemId)
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book then return nil end
    for _, order in ipairs(book:orders("buy", itemId)) do
        if order.owner == "player" then return order.price end
    end
    return nil
end

--- How many units of an item the player bids for here at `minPrice` or more.
---@param station Entity
---@param itemId integer
---@param minPrice integer
---@return integer
function MarketSystem:playerDemand(station, itemId, minPrice)
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book then return 0 end
    local units = 0
    for _, order in ipairs(book:orders("buy", itemId)) do
        if order.owner == "player" and order.price >= minPrice then units = units + order.units end
    end
    return units
end

--- The lowest price a miner sells an item for at an outpost.
---@param itemId integer
---@return integer
function MarketSystem:minerFloor(itemId)
    local def = Items:getDefinition(itemId)
    local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
    return math.max(1, math.floor(base * Config.game.outposts.minerMinPrice))
end

--- A miner sells its hold into the owner's bids, at their prices, down to
--- `minerFloor`. Returns how many units it sold (the rest stays in its hold).
---@param station Entity
---@param key string
---@param itemId integer
---@param units integer
---@return integer sold
function MarketSystem:npcSell(station, key, itemId, units)
    local result = self:submit(station, key, "sell", itemId, units, self:minerFloor(itemId), "npc", false)
    return result.filled or 0
end

--- Total units and highest bid price of the player's buy orders for `itemId`
--- at `station` paying at least `minPrice`.
---@param station Entity
---@param itemId integer
---@param minPrice number
---@return integer units
---@return integer|nil bestPrice
function MarketSystem:playerBestBid(station, itemId, minPrice)
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book then return 0, nil end
    local units, best = 0, nil
    for _, order in ipairs(book:orders("buy", itemId)) do
        if order.owner == "player" and order.units > 0 and order.price >= minPrice then
            units = units + order.units
            if not best or order.price > best then best = order.price end
        end
    end
    return units, best
end

--- Player sell listings currently resting on `station`'s order book.
---@param station Entity
---@return { itemId: integer, units: integer, price: integer, name: string }[]
function MarketSystem:playerListings(station)
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book then return {} end
    ---@type { itemId: integer, units: integer, price: integer, name: string }[]
    local out = {}
    for _, order in ipairs(book:allOrders("sell")) do
        if order.owner == "player" and order.units > 0 and order.price > 0 then
            local def = Items:getDefinition(order.itemId)
            out[#out + 1] = {
                itemId = order.itemId,
                units = order.units,
                price = order.price,
                name = def and def.displayName or "cargo",
            }
        end
    end
    return out
end

--- A hauler buys a specific item from the player's sell listings at `station`,
--- up to `maxPrice` per unit. Returns units bought and credits paid.
---@param station Entity
---@param key string
---@param itemId integer
---@param units integer
---@param maxPrice integer
---@return integer bought
---@return integer spent
function MarketSystem:npcBuyItem(station, key, itemId, units, maxPrice)
    if not (station and station:isValid() and key and units > 0 and maxPrice > 0) then
        return 0, 0
    end
    local result = self:submit(station, key, "buy", itemId, units, maxPrice, "npc", false)
    return result.filled or 0, result.credits or 0
end

--- A trader buys from the owner's listings: the cheapest first, at up to
--- `traderMaxMarkup` of each item's base price, spending up to `budget`.
---@param station Entity
---@param key string
---@param budget number|nil default Config.game.outposts.traderBudget
---@return integer spent
---@return integer units
function MarketSystem:npcBuy(station, key, budget)
    local cfg = Config.game.outposts
    local left = budget or cfg.traderBudget
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book then return 0, 0 end
    ---@type MarketOrder[]
    local listings = {}
    for _, order in ipairs(book:allOrders("sell")) do
        if order.owner == "player" then listings[#listings + 1] = order end
    end
    table.sort(listings, function(a, b) return a.price < b.price end)
    local spent, bought = 0, 0
    for _, order in ipairs(listings) do
        local def = Items:getDefinition(order.itemId)
        local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
        local ceiling = math.floor(base * cfg.traderMaxMarkup)
        if order.price <= ceiling and order.units > 0 and left >= order.price then
            local units = math.min(order.units, math.floor(left / order.price))
            local result = self:submit(station, key, "buy", order.itemId, units, ceiling, "npc", false)
            spent = spent + (result.credits or 0)
            bought = bought + (result.filled or 0)
            left = left - (result.credits or 0)
        end
        if left <= 0 then break end
    end
    return spent, bought
end

------------------------------------------------------------------------------
-- The player's orders while their station is not simulated
------------------------------------------------------------------------------

--- The player's resting orders at stations that are not in the scene (the
--- system the player left), by station key, with their escrow intact.
---
--- A station's book is a component of the station entity, and the stations
--- are destroyed with their system on a jump and built again from its seed
--- on the way back. Without this, every order the player left in a system --
--- and the credits or goods it held in escrow -- went with it. They wait
--- here instead, and go back in the book when the station does. At a
--- generated station they wait untouched; at the player's own outposts they
--- keep trading (`tradeParked`), and anywhere they lapse on time. A saved
--- game keeps them from here too.
---@type table<string, MarketOrder[]>
MarketSystem.parked = {}

--- The miners' ore and traders' calls run up at each outpost not in the
--- scene, toward the next fill (not saved: under a unit or a visit each)
---@type table<string, { ore: number, visits: number }>
MarketSystem.offscreenTrade = {}

---@class (exact) WholesaleQuote
---@field price integer
---@field maxUnits integer
---@field budget number
---@field eta number

---@class (exact) WholesaleExportOpts
---@field localBid? number
---@field immediate? boolean
---@field galaxySystems? integer

---@class (exact) WholesaleState
---@field globalBudget number
---@field bySystem table<integer, number>
---@field galaxySystems integer
---@field initialized boolean

---@type WholesaleState
MarketSystem.wholesaleState = {
    globalBudget = 0,
    bySystem = {},
    galaxySystems = 1,
    initialized = false,
}

local WHOLESALE_BURST_HOURS = 0.25

---@param galaxySystems integer|nil
---@return number sysCap, number globalCap, { priceFactor?: number, maxLocalBidShare?: number, settlementSeconds?: number, perSystemCreditsPerHour?: number, globalCreditsPerHour?: number, galaxyDepthScale?: number }|nil cfg
local function wholesaleCaps(galaxySystems)
    local outpostsCfg = Config.game.outposts
    local w = outpostsCfg and outpostsCfg.wholesale
    if not w then return 0, 0, nil end
    local depth = math.max(1, galaxySystems or 1)
    local mult = 1 + math.min(6, depth - 1) * (w.galaxyDepthScale or 0.35)
    return (w.perSystemCreditsPerHour or 100000) * mult,
        (w.globalCreditsPerHour or 600000) * mult,
        w
end

---@param galaxySystems integer|nil
local function ensureWholesaleInit(galaxySystems)
    local st = MarketSystem.wholesaleState
    if galaxySystems and galaxySystems > 0 then
        st.galaxySystems = galaxySystems
    end
    if not st.initialized then
        local _, globalCap = wholesaleCaps(st.galaxySystems)
        st.globalBudget = globalCap * WHOLESALE_BURST_HOURS
        st.bySystem = {}
        st.initialized = true
    end
end

--- Reset regional wholesale export rate-limit buckets.
---@param galaxySystems integer|nil
function MarketSystem:resetWholesale(galaxySystems)
    self.wholesaleState.initialized = false
    self.wholesaleState.bySystem = {}
    self.wholesaleState.galaxySystems = math.max(1, galaxySystems or 1)
    ensureWholesaleInit(self.wholesaleState.galaxySystems)
end

--- Advance regional wholesale export demand buckets by `dt` seconds.
---@param dt number
---@param galaxySystems integer|nil
function MarketSystem:tickWholesale(dt, galaxySystems)
    ensureWholesaleInit(galaxySystems)
    if not dt or dt <= 0 then return end
    local st = self.wholesaleState
    local sysCap, globalCap = wholesaleCaps(st.galaxySystems)
    if sysCap <= 0 or globalCap <= 0 then return end
    local hours = dt / 3600
    st.globalBudget = math.min(globalCap * WHOLESALE_BURST_HOURS, st.globalBudget + globalCap * hours)
    for sysId, cur in pairs(st.bySystem) do
        st.bySystem[sysId] = math.min(sysCap * WHOLESALE_BURST_HOURS, cur + sysCap * hours)
    end
end

--- Whether a hangar key is eligible for lawful public wholesale networks
--- (concealed hideouts with `isHideout = true` are excluded).
---@param key string|nil
---@return boolean
function MarketSystem:isPublicWholesaleEligible(key)
    if not key then return false end
    if PlayerStations.isOwnedKey(key) then
        local outpost = PlayerStations:byKey(key)
        local kindCfg = outpost and PlayerStations.kindOf(outpost.kind)
        if kindCfg and kindCfg.isHideout == true then
            return false
        end
    end
    return true
end

--- Quote regional wholesale export terms for `itemId` from `key` in `systemId`.
--- Price stays below equilibrium and strictly below any local shortage bid so
--- manual hauling to high-demand systems remains more profitable per unit.
---@param key string
---@param itemId integer
---@param systemId integer|nil
---@param localBid number|nil
---@param galaxySystems integer|nil
---@return WholesaleQuote|nil
function MarketSystem:wholesaleQuote(key, itemId, systemId, localBid, galaxySystems)
    if not self:isPublicWholesaleEligible(key) then return nil end
    local def = Items:getDefinition(itemId)
    if not def or def.group == "Waste" then return nil end
    ensureWholesaleInit(galaxySystems)
    local st = self.wholesaleState
    local sysCap, _, w = wholesaleCaps(st.galaxySystems)
    if not w or sysCap <= 0 then return nil end
    local base = def.startEquilibriumPrice or Config.game.trade.defaultPrice
    local unitPrice = math.max(1, math.floor(base * (w.priceFactor or 0.88)))
    if localBid and localBid > base then
        local bidCap = math.max(1, math.floor(localBid * (w.maxLocalBidShare or 0.92)))
        if unitPrice > bidCap then unitPrice = bidCap end
    end
    local sysId = systemId or 1
    local sysBudget = st.bySystem[sysId]
    if sysBudget == nil then
        sysBudget = sysCap * WHOLESALE_BURST_HOURS
        st.bySystem[sysId] = sysBudget
    end
    local budget = math.min(sysBudget, st.globalBudget)
    local maxUnits = math.max(0, math.floor(budget / unitPrice))
    return {
        price = unitPrice,
        maxUnits = maxUnits,
        budget = budget,
        eta = w.settlementSeconds or 120,
    }
end

--- Export surplus finished goods from an outpost or rented factory hangar into
--- the regional wholesale channel, subject to per-system and global demand caps.
---@param key string
---@param itemId integer
---@param units integer
---@param systemId integer|nil
---@param opts WholesaleExportOpts|nil
---@return integer exportedUnits, integer netCredits, boolean queued
function MarketSystem:wholesaleExport(key, itemId, units, systemId, opts)
    if not units or units <= 0 then return 0, 0, false end
    if not self:isPublicWholesaleEligible(key) then return 0, 0, false end
    local hangar = self:playerStore(key)
    if not hangar then return 0, 0, false end
    local sysId = systemId
    if not sysId and PlayerStations.isOwnedKey(key) then
        local outpost = PlayerStations:byKey(key)
        sysId = outpost and outpost.systemId or 1
    end
    sysId = sysId or 1
    local quote = self:wholesaleQuote(key, itemId, sysId, opts and opts.localBid, opts and opts.galaxySystems)
    if not quote or quote.maxUnits <= 0 then return 0, 0, false end
    local want = math.min(units, hangar:count(itemId), quote.maxUnits)
    if want <= 0 then return 0, 0, false end
    local taken = hangar:remove(itemId, want)
    if taken <= 0 then return 0, 0, false end

    local gross = taken * quote.price
    local taxRate = MarketSystem.playerRates(key).tax
    local net = gross - math.floor(gross * taxRate)
    local st = self.wholesaleState
    st.bySystem[sysId] = math.max(0, (st.bySystem[sysId] or 0) - gross)
    st.globalBudget = math.max(0, st.globalBudget - gross)

    if opts and opts.immediate then
        PlayerWallet:add(net, "Wholesale export")
        if PlayerStations.isOwnedKey(key) then
            PlayerStations:recordExport(key, net)
        end
        return taken, net, false
    end

    local Logistics = require("Modules.Economy.Managers.Logistics")
    Logistics:queueWholesaleShipment(key, itemId, taken, net, quote.eta, sysId)
    return taken, net, true
end

--- A new game: nothing waiting anywhere.
function MarketSystem:resetParked()
    self.parked = {}
    self.offscreenTrade = {}
    self:resetWholesale(1)
end

--- Take the player's orders out of a station that is leaving the scene.
---@param station Entity
---@param key string the station key (the hangar's)
---@return integer parked how many
function MarketSystem:park(station, key)
    local book = station and station:isValid() and station:get(Economy.OrderBook)
    if not book or not key then return 0 end
    local orders = book:removeOwner("player")
    if #orders == 0 then return 0 end
    local list = self.parked[key] or {}
    for _, order in ipairs(orders) do
        -- In a book with no state of its own (a save from before orders had
        -- states): it was open
        order.state = order.state or S.Open
        MarketSystem.transition(order, S.Parked)
        list[#list + 1] = order
    end
    self.parked[key] = list
    return #orders
end

--- The market of an outpost of the player's in a system that is not
--- simulated: its waiting orders trade on with the system's NPCs, as they
--- would at the dock. Miners sell their belts' ores into the owner's bids
--- (at the bid, down to `minerFloor`; the owner keeps the tax), traders buy
--- from the listings (up to `traderMaxMarkup` of the base price). And any
--- parked order anywhere lapses on time.
---@param now number the game clock
---@param dt number game seconds since the last call
---@param oresOf fun(key: string): integer[] the belt ores of a station's system
function MarketSystem:tradeParked(now, dt, oresOf)
    local cfg = Config.game.outposts
    local off = cfg.offscreen
    self:tickWholesale(dt)
    self.offscreenTrade = self.offscreenTrade or {}
    for key, list in pairs(self.parked) do
        local owned = PlayerStations.isOwnedKey(key)
        local outpost = owned and PlayerStations:byKey(key) or nil
        local wholesaleOk = owned and self:isPublicWholesaleEligible(key)
        local acc = self.offscreenTrade[key] or { ore = 0, visits = 0 }
        self.offscreenTrade[key] = acc
        ---@type table<integer, boolean>
        local ores = {}
        local budget = 0
        if owned then
            for _, id in ipairs(oresOf(key)) do ores[id] = true end
            acc.ore = acc.ore + off.minerUnitsPerHour * dt / 3600
            acc.visits = acc.visits + off.traderVisitsPerHour * dt / 3600
            local visits = math.floor(acc.visits)
            acc.visits = acc.visits - visits
            budget = visits * cfg.traderBudget
        end
        local oreUnits = math.floor(acc.ore)
        local hangar = self:playerStore(key)
        local index = 1
        while index <= #list do
            local order = list[index]
            local done = false
            if order.expiresAt and now >= order.expiresAt then
                release(key, order)
                MarketSystem.transition(order, S.Expired)
                done = true
            elseif owned and order.side == "buy" and ores[order.itemId] and hangar
                and order.price >= self:minerFloor(order.itemId) then
                local units = math.min(order.units, oreUnits, hangar:getRoomFor(order.itemId))
                if units > 0 then
                    local gross = units * order.price
                    hangar:add(order.itemId, units)
                    order.units = order.units - units
                    order.escrowCredits = math.max(0, (order.escrowCredits or gross) - gross)
                    PlayerStations:recordIncome(key, "purchases", gross)
                    local tax = math.floor(gross * Config.game.market.salesTax)
                    if tax > 0 then
                        PlayerWallet:add(tax, "Outpost tax")
                        PlayerStations:recordIncome(key, "taxes", tax)
                    end
                    acc.ore = acc.ore - units
                    oreUnits = oreUnits - units
                end
            elseif owned and order.side == "sell" and budget >= order.price then
                local def = Items:getDefinition(order.itemId)
                local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
                if order.price <= math.floor(base * cfg.traderMaxMarkup) then
                    local units = math.min(order.units, math.floor(budget / order.price))
                    local gross = units * order.price
                    order.units = order.units - units
                    order.escrowUnits = math.max(0, (order.escrowUnits or units) - units)
                    PlayerWallet:add(gross, "Market sale")
                    PlayerStations:recordIncome(key, "sales", gross)
                    budget = budget - gross
                end
            elseif wholesaleOk and order.side == "sell" then
                local sysId = outpost and outpost.systemId or 1
                local wq = self:wholesaleQuote(key, order.itemId, sysId)
                if wq and wq.maxUnits > 0 and order.price <= wq.price then
                    local units = math.min(order.units, wq.maxUnits)
                    if units > 0 then
                        local gross = units * order.price
                        order.units = order.units - units
                        order.escrowUnits = math.max(0, (order.escrowUnits or units) - units)
                        local st = self.wholesaleState
                        st.bySystem[sysId] = math.max(0, (st.bySystem[sysId] or 0) - gross)
                        st.globalBudget = math.max(0, st.globalBudget - gross)
                        PlayerWallet:add(gross, "Wholesale export")
                        PlayerStations:recordExport(key, gross)
                    end
                end
            end
            if not done and order.units <= 0 then
                MarketSystem.transition(order, S.Filled)
                done = true
            end
            if done then table.remove(list, index) else index = index + 1 end
        end
        if #list == 0 then self.parked[key] = nil end
        -- (a miner does not wait with ore nobody bid for)
        acc.ore = math.min(acc.ore, off.minerUnitsPerHour)
    end
end

--- Put the player's waiting orders back in a station that has come back.
--- They take fresh ids in the new book (ids are per book); everything else,
--- the escrow and the expiry included, is as it was left.
---@param station Entity
---@param key string
---@return integer restored how many
function MarketSystem:unpark(station, key)
    local list = key and self.parked[key]
    if not list then return 0 end
    self.parked[key] = nil
    local book = self:book(station)
    for _, order in ipairs(list) do
        order.id = nil
        -- A save from before orders had states: it was waiting
        order.state = order.state or S.Parked
        book:insert(order)
        MarketSystem.transition(order, S.Open)
    end
    return #list
end

--- The player's orders here.
---@param station Entity
---@return MarketOrder[]
function MarketSystem:playerOrders(station)
    local book = self:book(station)
    ---@type MarketOrder[]
    local mine = {}
    for _, side in ipairs({ "buy", "sell" }) do
        for _, order in ipairs(book:allOrders(side)) do
            if order.owner == "player" then mine[#mine + 1] = order end
        end
    end
    table.sort(mine, function(a, b)
        if a.itemId ~= b.itemId then return a.itemId < b.itemId end
        return a.side < b.side
    end)
    return mine
end

------------------------------------------------------------------------------
-- What the station itself posts
------------------------------------------------------------------------------

--- `units` split into up to `depth` steps (the first ones the bigger).
---@param units integer
---@param depth integer
---@return integer[]
local function steps(units, depth)
    local n = math.max(1, math.min(depth, units))
    ---@type integer[]
    local out = {}
    for i = 1, n do
        out[i] = math.floor(units / n) + ((i <= units % n) and 1 or 0)
    end
    return out
end

--- True if `itemId` is a high-value exotic commodity subject to
--- diminishing-returns station buy bids above target stock.
---@param itemId integer
---@return boolean
local function isExoticItem(itemId)
    local byItem = Config.game.freight and Config.game.freight.galaxyDepthByItem
    if not byItem then return false end
    local def = Items:getDefinition(itemId)
    local key = def and (def.displayName or def.name) or nil
    return key ~= nil and byItem[key] ~= nil
end

--- Diminishing-returns multiplier for exotic station buy bids when stock
--- exceeds `target`, decaying smoothly toward `exoticBidFloorMult` at `ceiling`.
---@param at number
---@param target number
---@param ceiling number
---@param floorMult number
---@param power number
---@return number
local function exoticBidDecay(at, target, ceiling, floorMult, power)
    if at <= target or ceiling <= target then return 1.0 end
    local fill = math.max(0.0, math.min(1.0, (at - target) / (ceiling - target)))
    return floorMult + (1.0 - floorMult) * ((1.0 - fill) ^ power)
end

--- Re-post a station's own orders: a bid for everything it deals in until it
--- holds all it wants of it, and an offer of whatever it has beyond the
--- reserve it keeps back. Both sit either side of its own valuation
--- (`StationTradeSystem:basePrice`, the base value scaled by how short it
--- is), so a station short of ore bids over the odds for it and one drowning
--- in iron offers it cheap and bids next to nothing. The price anyone trades
--- at is then whatever these and everyone else's orders come to.
---@param station Entity
---@param now number the game clock
function MarketSystem:refreshStation(station, now)
    local cfg = Config.game.market
    local book = self:book(station)
    local stock = station:get(Economy.Stock)
    if not stock then return end
    book:removeOwner("station")

    local reserve = cfg.reserveShare
    local exoticFloor = cfg.exoticBidFloorMult or 0.10
    local exoticPower = cfg.exoticBidDecayPower or 2.0
    for _, row in ipairs(StationTradeSystem:listing(station)) do
        local itemId = row.item.id
        local target = StationTradeSystem:targetStock(station, itemId)
        local held = stock:count(itemId)
        local base = StationTradeSystem:basePrice(station, itemId)
        local ceiling = math.floor(target * StationTradeSystem.buyCeiling(itemId))
        local exotic = isExoticItem(itemId)

        -- It bids for anything it deals in until it is sitting on all it
        -- wants. The price is its own valuation less a margin, and that
        -- valuation falls as the shelves fill, so a station awash with ore
        -- still bids -- just insultingly.
        -- Both sides in `depth` steps, each priced at what the station
        -- would value it at once the steps before it had filled: a big sale
        -- to it fetches less a unit as it goes, a big buy costs more, as its
        -- valuation would move. One price for the whole lot let a hauler
        -- buy a station's offer at the price before the buying and sell it
        -- on at the price before the selling, both ways round.
        if held < ceiling then
            local wanted = math.max(1, math.floor((ceiling - held) * cfg.orderShare))
            local at = held
            for _, units in ipairs(steps(wanted, cfg.depth)) do
                local value = at == held and base or StationTradeSystem:basePrice(station, itemId, at)
                if exotic and at > target then
                    value = value * exoticBidDecay(at, target, ceiling, exoticFloor, exoticPower)
                end
                book:insert({
                    side = "buy", itemId = itemId, price = math.max(1, math.floor(value * (1 - cfg.stationMargin))),
                    units = units, owner = "station", placedAt = now,
                })
                at = at + units
            end
        end

        -- And offers whatever it holds beyond the reserve it keeps back, at
        -- its valuation plus the margin.
        local keeping = math.floor(target * reserve)
        if held > keeping then
            local offered = math.max(1, math.floor((held - keeping) * cfg.orderShare))
            local at = held
            for _, units in ipairs(steps(offered, cfg.depth)) do
                local value = at == held and base or StationTradeSystem:basePrice(station, itemId, at)
                book:insert({
                    side = "sell", itemId = itemId, price = math.max(1, math.ceil(value * (1 + cfg.stationMargin))),
                    units = units, owner = "station", placedAt = now,
                })
                at = at - units
            end
        end
    end
    station.marketRefreshedAt = now
end

--- Keep the books honest: the station's orders are re-posted every so often
--- as its stock moves, and orders that have lapsed are taken out and what
--- they held given back.
---@param stations Entity[]
---@param keys table<Entity, string> each station's key, for the player's store
---@param dt number real seconds
---@param now number the game clock
function MarketSystem:update(stations, keys, dt, now)
    self.now = now
    self:tickWholesale(dt)
    local cfg = Config.game.market
    for _, station in ipairs(stations) do
        if station:isValid() then
            local book = self:book(station)
            local key = keys and keys[station] or nil

            -- Lapsed orders
            local expired = book:collectExpired(now)
            if expired then
                for _, order in ipairs(expired) do
                    self:cancel(station, key, order, true)
                end
            end

            -- An outpost's market is the owner's orders: it posts none
            if not PlayerStations.isOwnedKey(key) and (not station.marketRefreshedAt
                or now - station.marketRefreshedAt >= cfg.refreshInterval) then
                self:refreshStation(station, now)
            end
        end
    end
end

return MarketSystem
