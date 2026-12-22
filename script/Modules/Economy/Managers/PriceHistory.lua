--- Every station's price for each good it deals in, sampled every
--- `Config.game.priceHistory.interval` seconds, the last `samples` kept: what
--- the market tab's chart draws.
---
--- A series is the mid price (between the best bid and the best ask, or
--- whichever there is) of one good at one station, by station key. The
--- live system's stations are read from their order books, the others from
--- their ledgers (GalaxyEconomy), so a series runs on across jumps. A sample
--- missing (nothing quoted then) is `false`.
---@class PriceSeries
---@field at number|nil
---@field [integer] number|false

---@class PriceHistory
---@field series table<string, table<integer, PriceSeries>>
---@field timer number
local PriceHistory = {
    series = {},  -- station key -> item id -> { at = last sample time, [1..n] = price|false }
    timer = 0,
}

local function cfg() return Config.game.priceHistory end

function PriceHistory:reset()
    self.series = {}
    self.timer = 0
end

---@param bid number|nil
---@param ask number|nil
---@param last number|nil
---@return number|nil
local function mid(bid, ask, last)
    if bid and ask then return (bid + ask) * 0.5 end
    return ask or bid or last
end

--- Add a sample to a series.
---@param key string
---@param itemId integer
---@param price number|nil
---@param now number
function PriceHistory:sample(key, itemId, price, now)
    local byItem = self.series[key]
    if not byItem then
        byItem = {}
        self.series[key] = byItem
    end
    local s = byItem[itemId]
    if not s then
        s = {}
        byItem[itemId] = s
    end
    s[#s + 1] = price and math.floor(price * 10 + 0.5) / 10 or false
    s.at = now
    local keep = cfg().samples
    while #s > keep do table.remove(s, 1) end
end

--- One series, oldest first, and the time of its last sample.
---@return (number|false)[]|nil samples, number|nil at
---@param key string the station
---@param itemId integer
function PriceHistory:get(key, itemId)
    local s = self.series[key] and self.series[key][itemId]
    if not s or #s == 0 then return nil end
    return s, s.at
end

--- Each step: every `interval`, a sample of every station.
---@param game Meridian
---@param dt number
---@param now number the game clock
function PriceHistory:update(game, dt, now)
    self.timer = self.timer - dt
    if self.timer > 0 then return end
    self.timer = cfg().interval
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    -- The live system's books
    local stations, keys = game:marketStations()
    for _, station in ipairs(stations) do
        local key = keys[station]
        ---@type table<integer, boolean>
        local seen = {}
        for _, row in ipairs(StationTradeSystem:listing(station)) do
            local q = MarketSystem:quote(station, row.item.id)
            seen[row.item.id] = true
            self:sample(key, row.item.id, mid(q.bid, q.ask, q.last), now)
        end
        -- Goods only the player's orders or past trades are about
        for _, q in ipairs(MarketSystem:listing(station)) do
            if not seen[q.item.id] then self:sample(key, q.item.id, mid(q.bid, q.ask, q.last), now) end
        end
    end
    -- The rest, from their ledgers
    for key, ledger in pairs(GalaxyEconomy.stations) do
        if ledger.systemId ~= game.currentSystemId then
            for itemId in pairs(ledger.target or {}) do
                local bid, ask = GalaxyEconomy:quote(ledger, itemId)
                self:sample(key, itemId, mid(bid, ask), now)
            end
        end
    end
    -- Stations gone (a provisional one replaced): their series go
    for key in pairs(self.series) do
        if not GalaxyEconomy.stations[key] then
            local live = false
            for _, k in pairs(keys) do if k == key then live = true break end end
            if not live then self.series[key] = nil end
        end
    end
end

------------------------------------------------------------------------------
-- Saving

function PriceHistory:snapshot()
    ---@type table<string, { id: integer, at: number|nil, values: number[] }[]>
    local out = {}
    for key, byItem in pairs(self.series) do
        ---@type { id: integer, at: number|nil, values: number[] }[]
        local items = {}
        for itemId, s in pairs(byItem) do
            ---@type number[]
            local values = {}
            for i = 1, #s do values[i] = s[i] or -1 end
            items[#items + 1] = { id = itemId, at = s.at, values = values }
        end
        out[key] = items
    end
    return { series = out }
end

---@param state { series: table<string, { id: integer, at: number, values: number[] }[]> }
function PriceHistory:restore(state)
    self:reset()
    for key, items in pairs(state.series) do
        ---@type table<integer, PriceSeries>
        local byItem = {}
        for _, it in ipairs(items) do
            ---@type PriceSeries
            local s = { at = tonumber(it.at) }
            for i, v in ipairs(it.values) do
                local n = tonumber(v)
                s[i] = (n and n >= 0) and n or false
            end
            local id = tonumber(it.id)
            if id then byItem[math.floor(id)] = s end
        end
        self.series[key] = byItem
    end
end

return PriceHistory
