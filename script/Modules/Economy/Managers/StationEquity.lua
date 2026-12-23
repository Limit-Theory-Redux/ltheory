local Polities = require("Modules.NPC.Polities")
local Items = require("Shared.Registries.Items")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Copy = require("Shared.Copy")

--- Station equity (Config.game.equity): the player's stake in NPC stations,
--- out of 100 shares each, bought from the station's owner and sold back.
---
---   price      the station's worth (what it keeps of each good it trades
---              and what is on its shelves, at base prices) over 100, with
---              a premium the more the player holds
---   dividends  the player's part of `yieldPerHour` of the worth, paid every
---              `dividendEvery` seconds
---   influence  each round, `equityPer10` per 10 shares to the player's
---              share in the system, and `majority` more for a majority
---   majority   more than half: no market fees there (MarketSystem
---              .playerRates), it counts as an outpost for the faction's
---              tariffs, and the station flies the player's colours
---   invest     pay the labour of an expansion (Demand's projects): new
---              shares are minted for what was paid, and the station grows
---              once its materials come in
---
--- A polity does not sell the majority of a station in its capital, and
--- buying past `takenFrom` shares counts as share taken from it (the
--- tariff and embargo rule, Config.game.influence.tariff).
--- What a game saves of a stake: the stake and its station's key.
---@class (exact) EquityStakeSave: EquityStake
---@field key string

---@alias StationEquitySave { stakes: EquityStakeSave[], timer: number }

---@class (exact) StationEquity
---@field stakes table<string, EquityStake>
---@field timer number
---@field round integer
local StationEquity = {
    ---@type table<string, EquityStake> by station key
    stakes = {},
    timer = 0,
    round = -1,
}

---@class (exact) EquityStake
---@field shares number out of 100
---@field systemId integer
---@field label string
---@field value number the station's worth when last seen
---@field paid number credits put in (buying and investing)
---@field earned number dividends paid

local function cfg()
    return Config.game.equity
end

function StationEquity:reset()
    self.stakes = {}
    self.timer = 0
    self.round = -1
end

------------------------------------------------------------------------------
-- What a station is worth

---@param id integer
---@return number
local function priceOf(id)
    local def = Items:getDefinition(id)
    return def and def.startEquilibriumPrice or Config.game.trade.defaultPrice or 10
end

---@param key string
---@return integer|nil
local function systemOf(key)
    local digits = key:match("^(%d+):")
    return digits and math.floor(tonumber(digits) or 0) or nil
end

--- The live station with a key, in the system being played.
---@param game Meridian
---@param key string
---@return StationDock|nil
local function liveDock(game, key)
    for _, dock in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if dock.key == key and dock.entity and dock.entity:isValid() then return dock end
    end
    return nil
end

--- A station's worth: its standing trade targets at base prices plus its
--- shelf stock (each item capped at its target stock and valued at live
--- scarcity-adjusted prices), times `valueMult`. The live station's, else
--- its ledger's, else what it was last seen worth.
---@param game Meridian
---@param key string
---@return number|nil
function StationEquity:value(game, key)
    ---@type number|nil
    local total = nil
    local dock = liveDock(game, key)
    if dock then
        local Economy = require("Modules.Economy.Components")
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local stock = dock.entity:get(Economy.Stock)
        ---@type number
        local stockVal = 0
        for _, row in ipairs(stock and stock:list() or {}) do
            local target = StationTradeSystem:targetStock(dock.entity, row.item.id) or 0
            local valuedUnits = math.min(row.units, math.max(0, target))
            if valuedUnits > 0 then
                stockVal = stockVal + valuedUnits * StationTradeSystem:basePrice(dock.entity, row.item.id)
            end
        end
        ---@type number
        local targetVal = 0
        for _, row in ipairs(StationTradeSystem:listing(dock.entity)) do
            local target = StationTradeSystem:targetStock(dock.entity, row.item.id) or 0
            targetVal = targetVal + target * priceOf(row.item.id)
        end
        total = stockVal + targetVal
    else
        local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
        local ledger = GalaxyEconomy.stations[key]
        if ledger then
            ---@type number
            local stockVal = 0
            for id, units in pairs(ledger.stock) do
                local target = GalaxyEconomy.keepOf(ledger, id) or 0
                local valuedUnits = math.min(units, math.max(0, target))
                if valuedUnits > 0 then
                    stockVal = stockVal + valuedUnits * GalaxyEconomy.ledgerPrice(ledger, id)
                end
            end
            ---@type number
            local targetVal = 0
            if ledger.target then
                for id, units in pairs(ledger.target) do
                    targetVal = targetVal + units * priceOf(id)
                end
            end
            total = stockVal + targetVal
        end
    end
    local stake = self.stakes[key]
    if total then
        total = total * cfg().valueMult
        if stake then stake.value = total end
        return total
    end
    return stake and stake.value or nil
end

---@param key string
---@return number
function StationEquity:sharesIn(key)
    local s = self.stakes[key]
    return s and s.shares or 0
end

--- The price of the next share (the premium rises with what is held).
---@param game Meridian
---@param key string
---@return number|nil
function StationEquity:price(game, key)
    local v = self:value(game, key)
    if not v then return nil end
    return v / 100 * (1 + cfg().premium * self:sharesIn(key))
end

--- What `n` more shares cost, each at its own premium.
---@param game Meridian
---@param key string
---@param n integer
---@return number|nil
function StationEquity:cost(game, key, n)
    local v = self:value(game, key)
    if not v then return nil end
    local held, total = self:sharesIn(key), 0
    for i = 0, n - 1 do total = total + v / 100 * (1 + cfg().premium * (held + i)) end
    return math.ceil(total)
end

--- What selling `n` shares brings (the base price, less `sellCut`).
---@param game Meridian
---@param key string
---@param n number
---@return number
function StationEquity:proceeds(game, key, n)
    local v = self:value(game, key) or 0
    return math.floor(v / 100 * n * (1 - cfg().sellCut))
end

------------------------------------------------------------------------------
-- Buying and selling

--- How many shares the player may still buy at a station, or why none.
---@param game Meridian
---@param key string
---@return number, string|nil
function StationEquity:canBuy(game, key)
    local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
    if PlayerStations.isOwnedKey(key) then return 0, "it is your own outpost" end
    local systemId = systemOf(key)
    local owner = systemId and Polities:ownerOf(systemId)
    if not owner then return 0, "nobody here sells shares" end
    if owner.isPlayer then return 0, "your faction holds this system" end
    if owner.kind == require("Modules.NPC.Factions").Pirate then return 0, "the clans sell no shares" end
    if not self:value(game, key) then return 0, "its books are not known" end
    local cap = owner.capital == systemId and cfg().capitalMax or 100
    local left = math.floor(cap - self:sharesIn(key))
    if left <= 0 then
        return 0, owner.capital == systemId and "a capital's majority is not for sale" or "you hold it all"
    end
    return left, nil
end

--- Buy `n` shares of a station.
---@param game Meridian
---@param key string
---@param label string
---@param n integer
---@return boolean, string|nil
function StationEquity:buy(game, key, label, n)
    local left, why = self:canBuy(game, key)
    if left <= 0 then return false, why end
    n = math.min(n, left)
    local price = self:cost(game, key, n)
    if not price then return false, "its books are not known" end
    if not PlayerWallet:remove(price, string.format("%s of %s", Copy.plural(n, "share"), label)) then
        return false, "not enough credits"
    end
    local systemId = systemOf(key) or game.currentSystemId
    local s = self.stakes[key] or { shares = 0, systemId = systemId, label = label, value = 0, paid = 0, earned = 0 }
    local before = s.shares
    s.shares = s.shares + n
    s.paid = s.paid + price
    self.stakes[key] = s
    self:value(game, key)
    -- Past `takenFrom`, its owner feels the station slipping away
    local over = math.max(0, s.shares - math.max(before, cfg().takenFrom))
    local owner = systemId and Polities:ownerOf(systemId)
    if over > 0 and owner then
        Polities.taken[owner.id] = (Polities.taken[owner.id] or 0) + over / 100 * cfg().takenWeight
    end
    return true, nil
end

--- Sell `n` shares back.
---@param game Meridian
---@param key string
---@param n number
---@return number credits
function StationEquity:sell(game, key, n)
    local s = self.stakes[key]
    if not s or s.shares <= 0 then return 0 end
    n = math.min(n, s.shares)
    local got = self:proceeds(game, key, n)
    PlayerWallet:add(got, string.format("Sold %s of %s", Copy.plural(math.floor(n + 0.5), "share"), s.label))
    s.shares = s.shares - n
    if s.shares < 0.01 then self.stakes[key] = nil end
    return got
end

------------------------------------------------------------------------------
-- Investing

--- What funding an expansion at a station would cost (its plan, the
--- labour), or why it cannot be funded.
---@param game Meridian
---@param key string
---@return { plan: { name?: string, kind?: string, label?: string, room?: number, bill: { [1]: string, [2]: integer }[] }, cost: integer, shares: number }|nil, string|nil
function StationEquity:investQuote(game, key)
    local left, why = self:canBuy(game, key)
    if left <= 0 and why ~= "you hold it all" and why ~= "a capital's majority is not for sale" then return nil, why end
    local dock = liveDock(game, key)
    local ledger = require("Modules.Economy.Managers.GalaxyEconomy").stations[key]
    if dock then
        local Demand = require("Modules.Economy.Managers.Demand")
        for _, p in ipairs(Demand.projects) do
            if p.station == dock.entity then return nil, "it is building already" end
        end
    elseif ledger then
        if ledger.project then return nil, "it is building already" end
    else
        return nil, "dock there to invest"
    end
    local con = Config.game.demand.construction
    local plan = con.projects[1 + (#key % #con.projects)]
    local bill = 0
    for _, entry in ipairs(plan.bill) do
        local def = Items:getByName(entry[1])
        if def then bill = bill + entry[2] * priceOf(def.id) end
    end
    local cost = math.ceil(bill * cfg().investLabour)
    local v = self:value(game, key) or 1
    -- New shares for what was paid, out of a station worth `v` before
    local held = self:sharesIn(key)
    local after = (held * v / 100 + cost) / (v + cost) * 100
    -- Never past what its owner sells (a capital's majority)
    local systemId = systemOf(key)
    local owner = systemId and Polities:ownerOf(systemId)
    local cap = (owner and owner.capital == systemId) and cfg().capitalMax or 100
    return { plan = plan, cost = cost, shares = math.max(0, math.min(after, cap) - held) }, nil
end

--- Fund an expansion: the labour is paid now, the station wants its
--- materials (more contracts and hauling) and grows when they are in.
---@param game Meridian
---@param key string
---@param label string
---@return boolean, string|nil
function StationEquity:invest(game, key, label)
    local q, why = self:investQuote(game, key)
    if not q then return false, why end
    if not PlayerWallet:remove(q.cost, string.format("Investment: %s at %s", q.plan.name, label)) then
        return false, "not enough credits"
    end
    ---@type table<integer, integer>
    local needs = {}
    for _, entry in ipairs(q.plan.bill) do
        local def = Items:getByName(entry[1])
        if def then needs[def.id] = (needs[def.id] or 0) + entry[2] end
    end
    local dock = liveDock(game, key)
    if dock then
        require("Modules.Economy.Managers.Demand"):fund(dock.entity, q.plan.name, needs, q.plan.room)
    else
        local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
        GalaxyEconomy:fund(GalaxyEconomy.stations[key], q.plan.name, needs, q.plan.room)
    end
    local systemId = systemOf(key) or game.currentSystemId
    local s = self.stakes[key] or { shares = 0, systemId = systemId, label = label, value = 0, paid = 0, earned = 0 }
    s.shares = s.shares + q.shares
    s.paid = s.paid + q.cost
    self.stakes[key] = s
    return true, nil
end

------------------------------------------------------------------------------
-- What a stake gives

---@param key string
---@return boolean
function StationEquity:isMajority(key)
    return self:sharesIn(key) > 50
end

--- The stations of a system the player holds the majority of.
---@param systemId integer
---@return integer
function StationEquity:majoritiesIn(systemId)
    local n = 0
    for key, s in pairs(self.stakes) do
        if s.systemId == systemId and self:isMajority(key) then n = n + 1 end
    end
    return n
end

--- The stakes, largest first: { key, stake } each.
---@return {key: string, stake: EquityStake}[]
function StationEquity:list()
    ---@type {key: string, stake: EquityStake}[]
    local out = {}
    for key, s in pairs(self.stakes) do out[#out + 1] = { key = key, stake = s } end
    table.sort(out, function(a, b)
        if a.stake.shares ~= b.stake.shares then return a.stake.shares > b.stake.shares end
        return a.key < b.key
    end)
    return out
end

--- Whether a stake's system currently has a valid non-pirate owner. Pirate
--- capture or an unowned system suspends dividends and influence until
--- liberated without deleting the player's stake.
---@param stake EquityStake|nil
---@return boolean
local function stakeActive(stake)
    if not stake or not stake.systemId then return false end
    local owner = Polities:ownerOf(stake.systemId)
    if not owner then return false end
    local Factions = require("Modules.NPC.Factions")
    return owner.kind ~= Factions.Pirate
end

--- Effective hourly dividend for the player's stake at `key`, accounting for
--- the portfolio-wide `maxDividendsPerHour` cap.
---@param game Meridian
---@param key string
---@return number hourly, boolean capped
function StationEquity:hourlyDividend(game, key)
    local stake = self.stakes[key]
    local held = stake and stake.shares or 0
    if held <= 0 or not stakeActive(stake) then return 0, false end
    local c = cfg()
    local v = self:value(game, key) or (stake and stake.value) or 0
    local raw = v * c.yieldPerHour * held / 100
    if raw <= 0 then return 0, false end
    local cap = c.maxDividendsPerHour
    if not cap or cap <= 0 then return raw, false end
    local rawTotal = 0
    for k, s in pairs(self.stakes) do
        if stakeActive(s) then
            local sv = (k == key) and v or (self:value(game, k) or s.value or 0)
            rawTotal = rawTotal + sv * c.yieldPerHour * s.shares / 100
        end
    end
    if rawTotal > cap then
        return raw * (cap / rawTotal), true
    end
    return raw, false
end

---@param game Meridian
---@param dt number
function StationEquity:update(game, dt)
    if next(self.stakes) == nil then return end
    local c = cfg()
    self.timer = self.timer + dt
    if self.timer >= c.dividendEvery then
        self.timer = self.timer - c.dividendEvery
        ---@type { stake: EquityStake, raw: number }[]
        local payouts = {}
        local rawTotal = 0
        for key, s in pairs(self.stakes) do
            if stakeActive(s) then
                local v = self:value(game, key) or s.value
                local raw = v * c.yieldPerHour * c.dividendEvery / 3600 * s.shares / 100
                if raw > 0 then
                    payouts[#payouts + 1] = { stake = s, raw = raw }
                    rawTotal = rawTotal + raw
                end
            end
        end
        local scale = 1.0
        local capPerTick = (c.maxDividendsPerHour and c.maxDividendsPerHour > 0)
            and (c.maxDividendsPerHour * c.dividendEvery / 3600) or 0
        if capPerTick > 0 and rawTotal > capPerTick then
            scale = capPerTick / rawTotal
        end
        local total = 0
        for _, entry in ipairs(payouts) do
            local pay = math.floor(entry.raw * scale)
            if pay > 0 then
                entry.stake.earned = entry.stake.earned + pay
                total = total + pay
            end
        end
        if total > 0 then PlayerWallet:add(total, "Station dividends") end
    end
    -- Each round, the stakes weigh in their systems' contests
    if Polities.rounds ~= self.round then
        local first = self.round < 0
        self.round = Polities.rounds
        if not first then
            local g = Config.game.influence.gains
            for key, s in pairs(self.stakes) do
                if stakeActive(s) then
                    local amount = g.equityPer10 * s.shares / 10 + (self:isMajority(key) and g.majority or 0)
                    Polities:gain(s.systemId, amount, "equity")
                end
            end
        end
    end
end

------------------------------------------------------------------------------
-- Saving

---@return StationEquitySave
function StationEquity:snapshot()
    ---@type EquityStakeSave[]
    local stakes = {}
    for key, s in pairs(self.stakes) do
        stakes[#stakes + 1] = { key = key, shares = s.shares, systemId = s.systemId, label = s.label,
            value = s.value, paid = s.paid, earned = s.earned }
    end
    return { stakes = stakes, timer = self.timer }
end

---@param state StationEquitySave|nil
function StationEquity:restore(state)
    self:reset()
    if not state then return end
    for _, s in ipairs(state.stakes or {}) do
        self.stakes[s.key] = { shares = s.shares, systemId = s.systemId, label = s.label, value = s.value,
            paid = s.paid, earned = s.earned }
    end
    self.timer = state.timer or 0
end

return StationEquity
