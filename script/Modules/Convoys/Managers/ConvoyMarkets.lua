local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.ConvoyConfig")
local Items = require("Shared.Registries.Items")
local TradeGoods = require("Shared.Definitions.TradeGoodDefs")
local CivMarket = require("Shared.History.Civ.MarketProcess")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Economy = require("Modules.Economy.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")

-- Design: doc/script/convoys.md

---What a convoy can buy and sell, in either kind of market, and what of it is worth carrying. A live
---system's market is its stations' orders; any other system's is the history's (`CivMarketProcess`), a
---stock and a price of a few goods, each standing for several items (`TradeGoodDefs`). Both are told
---the same way, as a list of `ConvoyOffer`, so one plan (`plan`) serves every pair of them.
---@class ConvoyMarkets
local ConvoyMarkets = {}

---A quantity of an item to be bought (`offersHere`, `offersOf`) or sold (`wantsHere`, `wantsOf`).
---@class ConvoyOffer
---@field item integer
---@field price number Credits a unit
---@field pool { left: number } What is left of it, in credits at the items' start prices; the items of one good of the history share one
---@field station integer|nil The live station (entity id)

---What to carry: units of an item bought at `price` (at `station`, in a live system), to sell at `worth`.
---@class ConvoyLine
---@field item integer
---@field count integer
---@field price number
---@field worth number
---@field station integer|nil

---Every item a convoy trades in, in the goods' order, with the good it belongs to.
---@type { item: integer, good: integer }[]
local traded = {}
for g, good in ipairs(CivMarket.Goods) do
    for _, definition in ipairs(TradeGoods[good.name]) do
        traded[#traded + 1] = { item = definition.id, good = g }
    end
end

-- Each item's good, its place in `CivMarketProcess.Goods`.
---@type table<integer, integer>
local goodOf = {}
for _, t in ipairs(traded) do goodOf[t.item] = t.good end

---@param item integer
---@return number
local function startPrice(item)
    return MarketplaceSystem:getStartPrice(item)
end

-- The live system ------------------------------------------------------------------------------------

---The live stations a faction trades with: any that isn't hostile to it.
---@param faction Entity
---@return Entity[]
function ConvoyMarkets.stationsFor(faction)
    local list = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local station = entry.entity and Registry:alive(entry.entity.id)
        if station and not FactionManager:isHostile(faction, FactionManager:factionOf(station)) then
            list[#list + 1] = station
        end
    end
    return list
end

---What the orders of one side of the live stations' markets come to, a faction's to trade with: an offer an
---item a station, at the best price, of all the units of that side.
---@param faction Entity
---@param side "asks"|"bids"
---@return ConvoyOffer[]
local function ordersHere(faction, side)
    local list = {}
    for _, station in ipairs(ConvoyMarkets.stationsFor(faction)) do
        local market = station:get(Economy.Marketplace)
        local found = {}
        for _, order in ipairs(market and (side == "asks" and market:getAsks() or market:getBids()) or {}) do
            if Registry:hasEntity(order) then
                local item = order:get(Economy.Item):getItem()
                local units = order:get(Economy.Quantity):getQuantity()
                if goodOf[item] and units > 0 then
                    local price, best = order:get(Economy.Price):getPrice(), found[item]
                    if not best then
                        found[item] = { price = price, units = units }
                    else
                        best.units = best.units + units
                        best.price = side == "asks" and math.min(best.price, price) or math.max(best.price, price)
                    end
                end
            end
        end
        for _, t in ipairs(traded) do
            local best = found[t.item]
            if best then
                list[#list + 1] = { item = t.item, price = best.price, station = station.id,
                    pool = { left = best.units * startPrice(t.item) } }
            end
        end
    end
    return list
end

---What the live stations have for sale to a faction.
---@param faction Entity
---@return ConvoyOffer[]
function ConvoyMarkets.offersHere(faction)
    return ordersHere(faction, "asks")
end

---What the live stations bid for, to a faction.
---@param faction Entity
---@return ConvoyOffer[]
function ConvoyMarkets.wantsHere(faction)
    return ordersHere(faction, "bids")
end

-- The history's systems ------------------------------------------------------------------------------

---A good of a system in the history's market: its place in the market's arrays, base price, use, stock
---and price. Nil without a market.
---@param model CivModel
---@param system integer
---@param good integer
---@return { index: integer, base: number, used: number, stock: number, price: number }|nil
local function goodAt(model, system, good)
    local market = model.market
    if not market or system > (market.systems or 0) then return nil end
    local index = (system - 1) * #CivMarket.Goods + good
    return { index = index, base = CivMarket.Goods[good].base, used = market.used[index], stock = market.stock[index],
        price = market.price[index] }
end

---What a convoy can buy out of a system's stock before the price has risen by `drift`.
---@param model CivModel
---@param system integer
---@return ConvoyOffer[]
function ConvoyMarkets.offersOf(model, system)
    local list = {}
    local pools = {}
    for _, t in ipairs(traded) do
        local at = goodAt(model, system, t.good)
        if at then
            local pool = pools[t.good]
            if not pool then
                local units = at.stock - CivMarket.stockAt(at.base, at.used, at.price * (1 + Config.drift))
                pool = { left = math.max(0, math.min(units, at.stock)) * at.base * Config.unitLot }
                pools[t.good] = pool
            end
            list[#list + 1] = { item = t.item, pool = pool,
                price = startPrice(t.item) * at.price / at.base * (1 + Config.drift / 2) }
        end
    end
    return list
end

---What a convoy can sell into a system's stock before the price has fallen by `drift`.
---@param model CivModel
---@param system integer
---@return ConvoyOffer[]
function ConvoyMarkets.wantsOf(model, system)
    local list = {}
    local pools = {}
    for _, t in ipairs(traded) do
        local at = goodAt(model, system, t.good)
        if at then
            local pool = pools[t.good]
            if not pool then
                local units = CivMarket.stockAt(at.base, at.used, at.price * (1 - Config.drift)) - at.stock
                pool = { left = math.max(0, units) * at.base * Config.unitLot }
                pools[t.good] = pool
            end
            list[#list + 1] = { item = t.item, pool = pool,
                price = startPrice(t.item) * at.price / at.base * (1 - Config.drift / 2) }
        end
    end
    return list
end

---Moves units of an item into (`count` above 0) or out of a system's stock, at the mean of the good's
---price before and after, and gives the credits they are worth. A system pays no more than it has.
---@param model CivModel
---@param system integer
---@param item integer
---@param count integer Units to sell to it (below 0: to buy from it)
---@return integer moved Units, of the same sign
---@return number credits
function ConvoyMarkets.trade(model, system, item, count)
    local good = goodOf[item]
    local at = good and goodAt(model, system, good)
    if not at or count == 0 then return 0, 0 end
    local start = startPrice(item)
    local perUnit = at.base * Config.unitLot / start
    if count < 0 then count = -math.min(-count, math.floor(at.stock * perUnit)) end
    local after = CivMarket.priceAt(at.base, at.used, at.stock + count / perUnit)
    local each = start * (at.price + after) / 2 / at.base
    local home = model.systems[system]
    if count > 0 and each * count > (home.credits or 0) then
        count = math.floor((home.credits or 0) / each)
        after = CivMarket.priceAt(at.base, at.used, at.stock + count / perUnit)
    end
    if count == 0 then return 0, 0 end
    local credits = math.floor(each * math.abs(count))
    model.market.stock[at.index] = at.stock + count / perUnit
    model.market.price[at.index] = after
    home.credits = (home.credits or 0) + (count > 0 and -credits or credits)
    return count, credits
end

-- The plan -------------------------------------------------------------------------------------------

---What of `offers` to carry to `wants`: the lines that earn the most for their mass first, within the
---hold and the credits there are, none that earns less than `minMargin` over its price.
---@param offers ConvoyOffer[]
---@param wants ConvoyOffer[]
---@param mass number
---@param credits number
---@return ConvoyLine[] lines
---@return number value What the cargo is worth where it goes
function ConvoyMarkets.plan(offers, wants, mass, credits)
    local wanted = {}
    for _, want in ipairs(wants) do
        wanted[want.item] = wanted[want.item] or {}
        table.insert(wanted[want.item], want)
    end
    local pairings = {}
    for i, offer in ipairs(offers) do
        for j, want in ipairs(wanted[offer.item] or {}) do
            if want.price >= offer.price * (1 + Config.minMargin) then
                local each = Items:getDefinition(offer.item).mass
                pairings[#pairings + 1] = { offer = offer, want = want, mass = each, order = i * 1000 + j,
                    gain = (want.price - offer.price) / math.max(each, 1e-6) }
            end
        end
    end
    table.sort(pairings, function(a, b)
        if a.gain ~= b.gain then return a.gain > b.gain end
        return a.order < b.order
    end)
    local lines, value = {}, 0
    for _, p in ipairs(pairings) do
        local start = startPrice(p.offer.item)
        local count = math.floor(math.min(p.offer.pool.left / start, p.want.pool.left / start,
            mass / math.max(p.mass, 1e-6), credits / math.max(p.offer.price, 1e-6)))
        if count > 0 then
            p.offer.pool.left, p.want.pool.left = p.offer.pool.left - count * start, p.want.pool.left - count * start
            mass, credits = mass - count * p.mass, credits - count * p.offer.price
            value = value + count * p.want.price
            lines[#lines + 1] = { item = p.offer.item, count = count, price = p.offer.price, worth = p.want.price,
                station = p.offer.station }
        end
    end
    return lines, value
end

---The mass of a plan's lines.
---@param lines ConvoyLine[]
---@return number
function ConvoyMarkets.massOf(lines)
    local mass = 0
    for _, line in ipairs(lines) do mass = mass + line.count * Items:getDefinition(line.item).mass end
    return mass
end

---Shares a plan's lines out among ships, evenly as their holds allow: each ship gets lines from one
---station. Changes `lines` (what is left over stays in them).
---@param lines ConvoyLine[]
---@param holds number[] The mass each ship can take
---@return ConvoyLine[][] shares One a ship, empty for a ship with nothing to carry
function ConvoyMarkets.share(lines, holds)
    local left, room = ConvoyMarkets.massOf(lines), 0
    for _, hold in ipairs(holds) do room = room + hold end
    local fill = math.min(1, left / math.max(room, 1e-6))
    local shares = {}
    for s, hold in ipairs(holds) do
        local share, station, free = {}, nil, hold * fill
        for _, line in ipairs(lines) do
            if line.count > 0 and (not station or line.station == station) then
                local each = Items:getDefinition(line.item).mass
                -- A whole unit more than its even share, as far as the hold goes: rounding leaves none behind.
                local most = math.floor(math.min(math.ceil(free / math.max(each, 1e-6)), hold / math.max(each, 1e-6)))
                local count = math.min(line.count, most)
                if count > 0 then
                    share[#share + 1] = { item = line.item, count = count, price = line.price, worth = line.worth,
                        station = line.station }
                    station = line.station
                    line.count, free, hold = line.count - count, free - count * each, hold - count * each
                end
            end
            if free <= 0 then break end
        end
        shares[s] = share
    end
    return shares
end

---The live station that pays the most for what a ship carries, and what it pays; nil when none wants any
---of it. Only stations `accepts` takes are asked.
---@param faction Entity
---@param cargo { item: integer, count: integer }[]
---@param accepts fun(station: Entity): boolean
---@return Entity|nil station
---@return number pays
function ConvoyMarkets.buyerOf(faction, cargo, accepts)
    local best, most = nil, 0
    for _, station in ipairs(ConvoyMarkets.stationsFor(faction)) do
        if accepts(station) then
            local pays = 0
            for _, c in ipairs(cargo) do
                local quote = MarketplaceSystem:quote(station, c.item)
                if quote.bestBid then pays = pays + quote.bestBid * math.min(c.count, quote.demand) end
            end
            if pays > most then best, most = station, pays end
        end
    end
    return best, most
end

return ConvoyMarkets
