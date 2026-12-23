--[[----------------------------------------------------------------------------
  hold-accounting: shared cargo-hold addition and liquidation helpers for
  economy-sim actors.

  Routing all cargo additions (primary and secondary drops) and sales through
  this module guarantees that `actor.harvested` accounts for every unit added
  to the hold and enforces the invariant `actor.scrapped <= actor.harvested`.
----------------------------------------------------------------------------]]

local HoldAccounting = {}

---@class EconomySimArgs
---@field hours number
---@field dt number
---@field seed integer
---@field stations integer
---@field systems integer
---@field level? integer
---@field trip number
---@field quiet boolean
---@field selftest boolean
---@field balanceRecipes? boolean
---@field markup? number
---@field [string] boolean|number|string|nil

---@class (exact) EconomySimPlugin
---@field id string
---@field flag string
---@field argField string
---@field help string
---@field multiSeedColumn? string
---@field create fun(ctx: EconomySimContext): EconomySimActor
---@field update fun(actor: EconomySimActor, dt: number, ctx: EconomySimContext)
---@field report fun(actor: EconomySimActor, ctx: EconomySimContext, out: fun(fmt: string, ...))
---@field parseMultiSeed? fun(text: string): number
---@field selftest? fun(ctx: EconomySimContext, check: fun(cond: boolean, msg: string))

---@class (exact) EconomySimActor
---@field name? string
---@field itemLabel? string
---@field hold? StockComponent
---@field harvested? integer
---@field earned? integer
---@field scrapped? integer
---@field credits? number
---@field startCredits? number
---@field spent? number
---@field paid? number
---@field trips? integer
---@field cycles? integer
---@field timer? number
---@field recipe? ProductionDefinition

---@class (exact) EconomySimContext
---@field args EconomySimArgs
---@field systems HeadlessSystemRef[]
---@field homeStations HeadlessEntity[]
---@field Items Items
---@field OreData OreData
---@field MarketSystem MarketSystem
---@field StationTradeSystem StationTradeSystem
---@field PlayerWallet PlayerWallet
---@field StockComponent StockComponent
---@field SeedStub HeadlessSeedComponent
---@field WorkforceComponent WorkforceComponent
---@field OrderBookComponent OrderBookComponent
---@field makeEntity fun(name?: string): HeadlessEntity
---@field useStore fun(store: StockComponent|nil)
---@field bestQuote fun(itemId: integer, side: string): HeadlessEntity|nil, number|nil
---@field cutSeconds fun(itemId: integer, units: integer): number
---@field withWallet fun(actor: EconomySimActor, fn: fun())

--- Add `units` of `itemId` to `actor.hold`, incrementing `actor.harvested`
--- by the actual number of units that fit.
---@param actor EconomySimActor
---@param itemId integer
---@param units integer
---@return integer added
function HoldAccounting.add(actor, itemId, units)
    if not itemId or not units or units < 1 then return 0 end
    local added = actor.hold:add(itemId, units)
    actor.harvested = (actor.harvested or 0) + added
    return added
end

--- Resolve `itemName` via `Items:getByName` and add `units` to `actor.hold`.
---@param actor EconomySimActor
---@param Items Items
---@param itemName string|nil
---@param units integer
---@return integer added, ItemDefinition|nil def
function HoldAccounting.addByName(actor, Items, itemName, units)
    if not itemName or not units or units < 1 then return 0, nil end
    local def = Items:getByName(itemName)
    if not def then return 0, nil end
    return HoldAccounting.add(actor, def.id, units), def
end

--- Sell every item in `actor.hold` across `ctx.homeStations` (best open bid
--- first, then highest basePrice fallback), handling partial fills when a
--- station's overflow storage is full. Updates `actor.earned` and
--- `actor.scrapped` and enforces `actor.scrapped <= actor.harvested`.
---@param actor EconomySimActor
---@param ctx EconomySimContext
---@return integer earnedDelta, integer scrappedDelta, integer unsoldDelta
function HoldAccounting.sellAllAtBest(actor, ctx)
    local MarketSystem = ctx.MarketSystem
    local StationTradeSystem = ctx.StationTradeSystem
    local PlayerWallet = ctx.PlayerWallet
    local homeStations = ctx.homeStations

    ctx.useStore(actor.hold)
    local rows = actor.hold:list()
    local earnedDelta, scrappedDelta, unsoldDelta = 0, 0, 0
    for _, row in ipairs(rows) do
        local itemId = row.item.id
        local remaining = actor.hold:count(itemId)
        if remaining > 0 then
            ---@type { station: HeadlessEntity, bid: number, value: number }[]
            local candidates = {}
            for _, station in ipairs(homeStations) do
                local bid = MarketSystem:quote(station, itemId).bid or 0
                local value = StationTradeSystem:basePrice(station, itemId)
                candidates[#candidates + 1] = { station = station, bid = bid, value = value }
            end
            table.sort(candidates, function(a, b)
                if a.bid ~= b.bid then return a.bid > b.bid end
                return a.value > b.value
            end)
            for _, cand in ipairs(candidates) do
                if remaining <= 0 then break end
                local station = cand.station
                local before = PlayerWallet:get()
                local result = MarketSystem:sellAtMarket(station, station.marketKey, itemId, remaining)
                local delta = PlayerWallet:get() - before
                local scrapped = result.scrapped or 0
                actor.earned = (actor.earned or 0) + delta
                actor.scrapped = (actor.scrapped or 0) + scrapped
                earnedDelta = earnedDelta + delta
                scrappedDelta = scrappedDelta + scrapped
                remaining = actor.hold:count(itemId)
            end
            unsoldDelta = unsoldDelta + remaining
        end
    end
    ctx.useStore(nil)

    local harvested = actor.harvested or 0
    if (actor.scrapped or 0) > harvested then
        error(string.format(
            "hold-accounting invariant violated for %s: scrapped (%d) > harvested (%d)",
            tostring(actor.name or "actor"), actor.scrapped or 0, harvested
        ))
    end
    return earnedDelta, scrappedDelta, unsoldDelta
end

--- Sell every item in `actor.hold` by splitting large loads across all
--- `ctx.homeStations` with standing buy orders (highest bid first, up to each
--- station's `bidUnits` depth), liquidating any leftover units at the station
--- with the highest `basePrice`. Enforces `actor.scrapped <= actor.harvested`.
---@param actor EconomySimActor
---@param ctx EconomySimContext
---@return integer earnedDelta, integer scrappedDelta, integer stops
function HoldAccounting.sellSplitAcrossStations(actor, ctx)
    local MarketSystem = ctx.MarketSystem
    local StationTradeSystem = ctx.StationTradeSystem
    local PlayerWallet = ctx.PlayerWallet
    local homeStations = ctx.homeStations

    ctx.useStore(actor.hold)
    local rows = actor.hold:list()
    local earnedDelta, scrappedDelta = 0, 0
    ---@type table<HeadlessEntity, boolean>
    local visited = {}
    local stops = 0

    ---@param station HeadlessEntity
    ---@param itemId integer
    ---@param units integer
    local function executeSale(station, itemId, units)
        if units <= 0 then return end
        local before = PlayerWallet:get()
        local result = MarketSystem:sellAtMarket(station, station.marketKey, itemId, units)
        local delta = PlayerWallet:get() - before
        local scrapped = result.scrapped or 0
        actor.earned = (actor.earned or 0) + delta
        actor.scrapped = (actor.scrapped or 0) + scrapped
        earnedDelta = earnedDelta + delta
        scrappedDelta = scrappedDelta + scrapped
        if not visited[station] then
            visited[station] = true
            stops = stops + 1
        end
    end

    for _, row in ipairs(rows) do
        local itemId = row.item.id
        local remaining = actor.hold:count(itemId)
        if remaining > 0 then
            ---@type { station: HeadlessEntity, bid: number, bidUnits: integer }[]
            local bidders = {}
            ---@type HeadlessEntity|nil, number|nil
            local bestBase, bestValue
            for _, station in ipairs(homeStations) do
                local quote = MarketSystem:quote(station, itemId)
                local bidUnits = quote.bidUnits or 0
                if quote.bid and quote.bid > 0 and bidUnits > 0 then
                    bidders[#bidders + 1] = {
                        station = station,
                        bid = quote.bid,
                        bidUnits = bidUnits,
                    }
                end
                local value = StationTradeSystem:basePrice(station, itemId)
                if not bestValue or value > bestValue then
                    bestBase, bestValue = station, value
                end
            end

            table.sort(bidders, function(a, b)
                if a.bid ~= b.bid then return a.bid > b.bid end
                return a.bidUnits > b.bidUnits
            end)

            for _, entry in ipairs(bidders) do
                if remaining <= 0 then break end
                local toSell = math.min(remaining, entry.bidUnits)
                executeSale(entry.station, itemId, toSell)
                remaining = actor.hold:count(itemId)
            end

            if remaining > 0 and bestBase then
                executeSale(bestBase, itemId, remaining)
            end
        end
    end
    ctx.useStore(nil)

    local harvested = actor.harvested or 0
    if (actor.scrapped or 0) > harvested then
        error(string.format(
            "hold-accounting invariant violated for %s: scrapped (%d) > harvested (%d)",
            tostring(actor.name or "actor"), actor.scrapped or 0, harvested
        ))
    end
    return earnedDelta, scrappedDelta, stops
end

return HoldAccounting
