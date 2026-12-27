local Needs = require("Shared.History.Needs")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/history.md ("The market")

---The civilization model's market (`CivModel`): a few coarse goods per system, each with a stock and a
---price, made by its stations and people and used by them, and carried along the links from where a
---good is cheap to where it is dear. It is the galaxy's economy where no live economy runs: a system's
---prosperity (how much of what its people and stations need it had) feeds its output
---(`CivEconomyProcess`), and the trade earns its systems credits.
---
---It is continuous (`CivModel:register`): the history steps it a year at a time, the live game a tick
---at a time. Its state is flat numeric arrays in `model.market` (a system's goods at
---`(id - 1) * goods + g`), so a step costs a few operations per system, good and link, and makes no
---tables: thousands of systems step in milliseconds.
---@class CivMarketProcess
local CivMarketProcess = Class("CivMarketProcess", function(self)
    self.name = "market"
    self.continuous = true
end)

-- The goods, in order: a name, its base price (credits a unit) and what a unit stands for.
CivMarketProcess.Goods = {
    { name = "ore",    base = 20,  label = "Ore" },
    { name = "metals", base = 60,  label = "Metals" },
    { name = "fuel",   base = 40,  label = "Fuel" },
    { name = "food",   base = 30,  label = "Food" },
    { name = "goods",  base = 120, label = "Goods" },
    { name = "arms",   base = 250, label = "Arms" },
}
local ORE, METALS, FUEL, FOOD, GOODS, ARMS = 1, 2, 3, 4, 5, 6
local G = #CivMarketProcess.Goods

-- Units a year: a station's output by good, and what a station, a million people and a ship use.
local MAKE = { ore = 200, metals = 100, fuel = 230, goods = 10, arms = 7 }
-- Food: what a million people grow, on a world as habitable as can be.
local FOOD_PER_POP = 230
local USE_POP = { food = 120, goods = 30 }
local USE_STATION = { metals = 40, fuel = 60 }
local USE_SHIP = { fuel = 6, arms = 2 }
-- Ore a unit of metals takes.
local ORE_PER_METAL = 2.5
-- The stock a system keeps, in years of its use: below it a good grows dear, above it cheap.
local BUFFER_YEARS = 0.25
-- The share of a stock lost a year (spoiled, worn, sold beyond the model): a stock settles at its
-- surplus over this, so a good sells at its base price where a system makes 1 + STOCK_LOSS *
-- BUFFER_YEARS times what it uses, and the galaxy's outputs are tuned to about that.
local STOCK_LOSS = 1
-- A price's range against its base, and how hard it answers a short or full stock.
local PRICE_MIN, PRICE_MAX, ELASTICITY = 0.25, 5, 0.6
-- The share of the gap in price a link closes in a year, and what carrying a unit costs (a share of
-- its base price).
local TRADE_RATE, CARRY_COST = 4, 0.08
-- Credits a unit traded earns the systems at its ends, as a share of its value.
local TRADE_MARGIN = 0.05
-- How fast a system's trade figure (`flow`) follows the trade through it: the share a year it moves.
local FLOW_RATE = 2

---A good's price at a stock: its base where the stock is `BUFFER_YEARS` of its use, dearer below it and
---cheaper above, within its range.
---@param base number The good's base price
---@param used number Units used a year
---@param stock number
---@return number
local function priceAt(base, used, stock)
    local target = math.max(used * BUFFER_YEARS, 1)
    local p = base * (target / math.max(stock, target * 0.05)) ^ ELASTICITY
    return math.min(base * PRICE_MAX, math.max(base * PRICE_MIN, p))
end
CivMarketProcess.priceAt = priceAt

---The stock at which a good's price is `price` (the other way round, without the price's range).
---@param base number
---@param used number
---@param price number
---@return number
function CivMarketProcess.stockAt(base, used, price)
    return math.max(used * BUFFER_YEARS, 1) * (base / price) ^ (1 / ELASTICITY)
end

---@param model CivModel
function CivMarketProcess:ensure(model)
    local m = model.market
    local n = #model.systems
    -- A market made before it kept a figure (one from an older save, or an older history) is filled in
    -- below like a new one, keeping what it has.
    if m and m.systems == n and m.flow and m.traded then return m end
    m = m or {}
    m.goods, m.systems = G, n
    m.stock, m.price, m.made, m.used = m.stock or {}, m.price or {}, m.made or {}, m.used or {}
    m.prosperity = m.prosperity or {}
    -- The value traded through each system a year, of late (`CivOrderProcess`'s lure), and this step's.
    m.flow, m.traded = m.flow or {}, m.traded or {}
    for i = 1, n * G do
        local g = (i - 1) % G + 1
        m.stock[i] = m.stock[i] or 0
        m.price[i] = m.price[i] or CivMarketProcess.Goods[g].base
        m.made[i], m.used[i] = m.made[i] or 0, m.used[i] or 0
    end
    for i = 1, n do
        m.prosperity[i] = m.prosperity[i] or 1
        m.flow[i], m.traded[i] = m.flow[i] or 0, 0
    end
    model.market = m
    return m
end

---A system's richness in a resource kind (0 without it).
---@param system CivSystem
---@param kind string
---@return number
local function richness(system, kind)
    local r = system.resources
    return r and r[kind] or 0
end

---A system's mean richness over every kind, in name order (a sum in `pairs` order would round
---differently from run to run); kept, as a system's resources don't change.
---@param system CivSystem
---@return number
function CivMarketProcess:meanRichness(system)
    self.mean = self.mean or {}
    local v = self.mean[system.id]
    if v then return v end
    local r = system.resources
    if not r then
        v = 0.5
    else
        local kinds = {}
        for k in pairs(r) do kinds[#kinds + 1] = k end
        table.sort(kinds)
        local sum = 0
        for _, k in ipairs(kinds) do sum = sum + r[k] end
        v = #kinds > 0 and sum / #kinds or 0.5
    end
    self.mean[system.id] = v
    return v
end

---Makes and uses each system's goods for `years`, sets its prices and prosperity, then trades along
---the links. `pause` (when given) runs every few hundred systems, for a caller that spreads the step
---over frames.
---@param model CivModel
---@param years number
---@param pause fun()|nil
function CivMarketProcess:step(model, years, pause)
    if years <= 0 then return end
    local m = self:ensure(model)
    local stock, price, made, used, prosperity = m.stock, m.price, m.made, m.used, m.prosperity
    local goods = CivMarketProcess.Goods
    local systems = model.systems
    local fleetAt = self:fleets(model)
    local keep = math.exp(-STOCK_LOSS * years)
    for id = 1, #systems do
        local s = systems[id]
        local base = (id - 1) * G
        local stations, pop = s.stations or 0, s.pop or 0
        local ships = fleetAt[id] or 0
        local metalRich, oreRich = richness(s, "Metals"), self:meanRichness(s)
        local volatiles = richness(s, "Volatiles")
        -- Made, a year.
        local mk = made
        mk[base + ORE] = stations * MAKE.ore * (0.3 + oreRich)
        mk[base + FUEL] = stations * MAKE.fuel * (0.4 + volatiles)
        mk[base + FOOD] = pop * FOOD_PER_POP * (s.habitability or 0.5)
        -- A colony's industry makes the goods its own people use.
        mk[base + GOODS] = stations * MAKE.goods + model:colonyPeople(s) * USE_POP.goods
        mk[base + ARMS] = stations * MAKE.arms * (s.contested and 2 or 1)
        -- Metals from ore on hand (its own or bought): as much as the smelters and the ore allow.
        local smelt = math.min(stations * MAKE.metals * (0.5 + metalRich), (stock[base + ORE] / years + mk[base + ORE]) / ORE_PER_METAL)
        mk[base + METALS] = math.max(0, smelt)
        -- Used, a year.
        local us = used
        us[base + ORE] = mk[base + METALS] * ORE_PER_METAL
        us[base + METALS] = stations * USE_STATION.metals
        us[base + FUEL] = stations * USE_STATION.fuel + ships * USE_SHIP.fuel
        us[base + FOOD] = pop * USE_POP.food
        us[base + GOODS] = pop * USE_POP.goods
        us[base + ARMS] = ships * USE_SHIP.arms * (s.contested and 3 or 1)
        -- Stock, price, and how much of what it needed it had.
        local need, had = 0, 0
        for g = 1, G do
            local i = base + g
            local want = us[i] * years
            local supply = stock[i] + mk[i] * years
            local served = math.min(supply, want)
            stock[i] = (supply - served) * keep
            if want > 0 then need, had = need + want * goods[g].base, had + served * goods[g].base end
            price[i] = priceAt(goods[g].base, us[i], stock[i])
        end
        prosperity[id] = need > 0 and had / need or 1
        if pause and id % 512 == 0 then pause() end
    end
    self:trade(model, m, years, pause)
    Needs.survey(model, goods)
end

---Sets what a good costs in a system, by the stock that gives it that price: what is known of the system from
---outside the model (the live game's own market, `Mind`).
---@param model CivModel
---@param id integer The system's
---@param g integer The good's place in `Goods`
---@param price number
function CivMarketProcess:setPrice(model, id, g, price)
    local m = self:ensure(model)
    local i = (id - 1) * G + g
    local base = CivMarketProcess.Goods[g].base
    price = math.min(base * PRICE_MAX, math.max(base * PRICE_MIN, price))
    m.price[i] = price
    m.stock[i] = math.max(m.used[i] * BUFFER_YEARS, 1) * (base / price) ^ (1 / ELASTICITY)
end

---What a stock so many times as full does to a price.
---@param fuller number
---@return number factor
function CivMarketProcess.answer(fuller)
    return fuller ^ -ELASTICITY
end

---Ships counted by system: each faction's holdings' fleets.
---@param model CivModel
---@return table<integer, number>
function CivMarketProcess:fleets(model)
    local at = self.fleetAt or {}
    self.fleetAt = at
    for id = 1, #model.systems do
        local n = 0
        for _, h in ipairs(model.systems[id].holdings) do n = n + (h.fleet or 0) end
        at[id] = n
    end
    return at
end

---Carries goods along each link, once a link, from the cheaper end to the dearer, while the gap pays
---for the carrying (dearer through lawless systems, `CivOrderProcess.lawlessness`); each unit earns
---both ends a margin. Each system's `flow` follows the value traded through it. No trade passes between the
---systems of two factions at war. What passed between the systems of two factions, and through each one's, in this
---step is kept in `between` (by pair) and `through` (`Needs.tie`).
---@param model CivModel
---@param m table The market
---@param years number
---@param pause fun()|nil
function CivMarketProcess:trade(model, m, years, pause)
    local stock, price = m.stock, m.price
    local goods = CivMarketProcess.Goods
    local systems = model.systems
    local rate = math.min(1, TRADE_RATE * years)
    local traded, flow = m.traded, m.flow
    local lawlessCarry = model.rates.lawlessCarry or 0
    for i = 1, #systems do traded[i] = 0 end
    local between, through, wars = {}, {}, model.activeWars
    self.between, self.through = between, through
    for a = 1, #systems do
        local sa = systems[a]
        local oa = sa.owner
        local la = (sa.piracy or 0) * (1 - (sa.order or 1))
        for _, b in ipairs(Ways.from(sa)) do
            local ob = systems[b].owner
            local pair = oa and ob and oa ~= ob and model.pairKey(oa, ob) or nil
            if b > a and not (pair and wars[pair]) then
                local sb = systems[b]
                local passed = 0
                local ba, bb = (a - 1) * G, (b - 1) * G
                local risk = CARRY_COST * (1 + lawlessCarry * 0.5 * (la + (sb.piracy or 0) * (1 - (sb.order or 1))))
                for g = 1, G do
                    local pa, pb = price[ba + g], price[bb + g]
                    local carry = goods[g].base * risk
                    local from, to, gap
                    if pb - pa > carry then
                        from, to, gap = ba + g, bb + g, pb - pa - carry
                    elseif pa - pb > carry then
                        from, to, gap = bb + g, ba + g, pa - pb - carry
                    end
                    if from then
                        -- A share of the dear end's gap, no more than the cheap end holds over its buffer.
                        local q = stock[from] * rate * math.min(1, gap / goods[g].base) * 0.5
                        if q > 0 then
                            stock[from], stock[to] = stock[from] - q, stock[to] + q
                            local value = q * goods[g].base
                            local earned = value * TRADE_MARGIN
                            sa.credits, sb.credits = sa.credits + earned, sb.credits + earned
                            traded[a], traded[b] = traded[a] + value, traded[b] + value
                            passed = passed + value
                        end
                    end
                end
                if passed > 0 then
                    if pair then between[pair] = (between[pair] or 0) + passed end
                    if oa then through[oa] = (through[oa] or 0) + passed end
                    if ob and ob ~= oa then through[ob] = (through[ob] or 0) + passed end
                end
            end
        end
        if pause and a % 512 == 0 then pause() end
    end
    local follow = 1 - math.exp(-FLOW_RATE * years)
    for i = 1, #systems do flow[i] = flow[i] + (traded[i] / years - flow[i]) * follow end
end

---A system's goods: { name, label, stock, price, base, made, used } each, for a reader (the map).
---@param model CivModel
---@param id integer
---@return table[]|nil
function CivMarketProcess.of(model, id)
    local m = model.market
    if not m or id > (m.systems or 0) then return nil end
    local list = {}
    local base = (id - 1) * G
    for g, good in ipairs(CivMarketProcess.Goods) do
        list[g] = { name = good.name, label = good.label, base = good.base, stock = m.stock[base + g],
            price = m.price[base + g], made = m.made[base + g], used = m.used[base + g] }
    end
    return list
end

return CivMarketProcess
