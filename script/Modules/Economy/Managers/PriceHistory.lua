--- Every station's price for each good it deals in, sampled every
--- `Config.game.priceHistory.interval` seconds, the last `samples` kept: what
--- the market tab's chart draws.
---
--- A series is the mid price (between the best bid and the best ask, or
--- whichever there is) of one good at one station, by station key. The
--- live system's stations are read from their order books, the others from
--- their ledgers (GalaxyEconomy), so a series runs on across jumps. A sample
--- missing (nothing quoted then) is `false`.
---@class (exact) PriceSeries
---@field buf (number|false)[]
---@field cap integer
---@field head integer
---@field count integer
---@field version integer
---@field at number|nil
---@field view (number|false)[]|nil
---@field viewVersion integer

---@class (exact) PriceHistory
---@field series table<string, table<integer, PriceSeries>>
---@field timer number
---@field sweepActive boolean
---@field sweepSystemId integer|nil
---@field queueKeys string[]
---@field queueStations table<integer, Entity>
---@field queueCount integer
---@field queueCursor integer
---@field sweepSeen table<string, boolean>
---@field _itemSeen table<integer, boolean>
local PriceHistory = {
    series = {},        -- station key -> item id -> ring buffer PriceSeries
    timer = 0,
    sweepActive = false,
    sweepSystemId = nil,
    queueKeys = {},
    queueStations = {},
    queueCount = 0,
    queueCursor = 1,
    sweepSeen = {},
    _itemSeen = {},
}

local STATIONS_PER_TICK = 2

local function cfg() return Config.game.priceHistory end

---@param cap integer
---@return PriceSeries
local function newSeries(cap)
    return {
        buf = {},
        cap = cap,
        head = 1,
        count = 0,
        version = 0,
        at = nil,
        view = nil,
        viewVersion = 0,
    }
end

---@param s PriceSeries
---@param newCap integer
local function resizeSeries(s, newCap)
    ---@type (number|false)[]
    local buf = {}
    local count = s.count
    local keep = count > newCap and newCap or count
    local oldest = count == s.cap and s.head or 1
    local skip = count - keep
    local idx = oldest + skip
    if idx > s.cap then idx = ((idx - 1) % s.cap) + 1 end
    for i = 1, keep do
        buf[i] = s.buf[idx]
        idx = idx + 1
        if idx > s.cap then idx = 1 end
    end
    s.buf = buf
    s.cap = newCap
    s.count = keep
    s.head = (keep % newCap) + 1
    s.version = s.version + 1
end

function PriceHistory:reset()
    self.series = {}
    self.timer = 0
    self.sweepActive = false
    self.sweepSystemId = nil
    self.queueKeys = {}
    self.queueStations = {}
    self.queueCount = 0
    self.queueCursor = 1
    self.sweepSeen = {}
    self._itemSeen = {}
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
    local keep = math.max(1, cfg().samples)
    local s = byItem[itemId]
    if not s then
        s = newSeries(keep)
        byItem[itemId] = s
    elseif s.cap ~= keep then
        resizeSeries(s, keep)
    end
    local val = price and math.floor(price * 10 + 0.5) / 10 or false
    s.buf[s.head] = val
    s.head = (s.head % s.cap) + 1
    if s.count < s.cap then
        s.count = s.count + 1
    end
    s.at = now
    s.version = s.version + 1
end

--- One series, oldest first, and the time of its last sample.
---@return (number|false)[]|nil samples, number|nil at
---@param key string the station
---@param itemId integer
function PriceHistory:get(key, itemId)
    local byItem = self.series[key]
    local s = byItem and byItem[itemId]
    if not s or s.count == 0 then return nil end
    local view = s.view
    if view and s.viewVersion == s.version then
        return view, s.at
    end
    if not view then
        view = {}
        s.view = view
    end
    local count = s.count
    local cap = s.cap
    local idx = count == cap and s.head or 1
    for i = 1, count do
        view[i] = s.buf[idx]
        idx = idx + 1
        if idx > cap then idx = 1 end
    end
    for i = count + 1, #view do
        view[i] = nil
    end
    s.viewVersion = s.version
    return view, s.at
end

---@param station Entity
---@param key string
---@param now number
function PriceHistory:sampleLiveStation(station, key, now)
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local seen = self._itemSeen
    for itemId in pairs(seen) do seen[itemId] = nil end
    for _, row in ipairs(StationTradeSystem:listing(station)) do
        local q = MarketSystem:quote(station, row.item.id)
        seen[row.item.id] = true
        self:sample(key, row.item.id, mid(q.bid, q.ask, q.last), now)
    end
    -- Goods only the player's orders or past trades are about
    for _, q in ipairs(MarketSystem:listing(station)) do
        if not seen[q.item.id] then
            self:sample(key, q.item.id, mid(q.bid, q.ask, q.last), now)
        end
    end
end

---@param ledger GalaxyLedger
---@param key string
---@param now number
function PriceHistory:sampleLedger(ledger, key, now)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    for itemId in pairs(ledger.target or {}) do
        local bid, ask = GalaxyEconomy:quote(ledger, itemId)
        self:sample(key, itemId, mid(bid, ask), now)
    end
end

---@param game Meridian
function PriceHistory:beginSweep(game)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local qKeys = self.queueKeys
    local qStations = self.queueStations
    local seen = self.sweepSeen
    for k in pairs(seen) do seen[k] = nil end
    local count = 0

    -- The live system's books
    local stations, keys = game:marketStations()
    for _, station in ipairs(stations) do
        local key = keys[station]
        if key then
            count = count + 1
            qKeys[count] = key
            qStations[count] = station
        end
    end
    -- The rest, from their ledgers
    for key, ledger in pairs(GalaxyEconomy.stations) do
        if ledger.systemId ~= game.currentSystemId then
            count = count + 1
            qKeys[count] = key
            qStations[count] = nil
        end
    end
    for i = count + 1, self.queueCount do
        qKeys[i] = nil
        qStations[i] = nil
    end

    self.queueCount = count
    self.queueCursor = 1
    self.sweepSystemId = game.currentSystemId
    self.sweepActive = true
end

---@param game Meridian
function PriceHistory:finishSweep(game)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local seen = self.sweepSeen
    -- If the player jumped systems mid-sweep, keep the new system's live stations
    if game.currentSystemId ~= self.sweepSystemId then
        local _, keys = game:marketStations()
        for _, key in pairs(keys) do
            seen[key] = true
        end
    end
    -- Stations gone (a provisional one replaced): their series go
    for key in pairs(self.series) do
        if not seen[key] and not GalaxyEconomy.stations[key] then
            self.series[key] = nil
        end
    end
    for k in pairs(seen) do seen[k] = nil end
    local qKeys = self.queueKeys
    local qStations = self.queueStations
    for i = 1, self.queueCount do
        qKeys[i] = nil
        qStations[i] = nil
    end
    self.queueCount = 0
    self.queueCursor = 1
    self.sweepSystemId = nil
    self.sweepActive = false
end

---@param game Meridian
---@param now number
function PriceHistory:stepSweep(game, now)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local qKeys = self.queueKeys
    local qStations = self.queueStations
    local seen = self.sweepSeen
    local processed = 0
    while self.queueCursor <= self.queueCount and processed < STATIONS_PER_TICK do
        local idx = self.queueCursor
        self.queueCursor = idx + 1
        processed = processed + 1

        local key = qKeys[idx]
        local station = qStations[idx]
        qStations[idx] = nil

        if station then
            if game.currentSystemId == self.sweepSystemId and station:isValid() then
                self:sampleLiveStation(station, key, now)
                seen[key] = true
            else
                local ledger = GalaxyEconomy.stations[key]
                if ledger and ledger.systemId ~= game.currentSystemId then
                    self:sampleLedger(ledger, key, now)
                    seen[key] = true
                elseif ledger then
                    seen[key] = true
                end
            end
        else
            local ledger = GalaxyEconomy.stations[key]
            if ledger then
                if ledger.systemId ~= game.currentSystemId then
                    self:sampleLedger(ledger, key, now)
                end
                seen[key] = true
            end
        end
    end

    if self.queueCursor > self.queueCount then
        self:finishSweep(game)
    end
end

--- Each step: every `interval`, enqueue every station and sample a small
--- budget per frame until the sweep finishes.
---@param game Meridian
---@param dt number
---@param now number the game clock
function PriceHistory:update(game, dt, now)
    if not self.sweepActive then
        self.timer = self.timer - dt
        if self.timer > 0 then return end
        self.timer = cfg().interval
        self:beginSweep(game)
    else
        self.timer = math.max(0, self.timer - dt)
    end
    self:stepSweep(game, now)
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
            local count = s.count
            local cap = s.cap
            local idx = count == cap and s.head or 1
            for i = 1, count do
                local v = s.buf[idx]
                values[i] = v or -1
                idx = idx + 1
                if idx > cap then idx = 1 end
            end
            items[#items + 1] = { id = itemId, at = s.at, values = values }
        end
        out[key] = items
    end
    return { series = out }
end

---@param state { series: table<string, { id: integer, at: number|nil, values: number[] }[]> }
function PriceHistory:restore(state)
    self:reset()
    local keep = math.max(1, cfg().samples)
    for key, items in pairs(state.series) do
        ---@type table<integer, PriceSeries>
        local byItem = {}
        for _, it in ipairs(items) do
            local vals = it.values
            local n = #vals
            local start = n > keep and (n - keep + 1) or 1
            local count = n > keep and keep or n
            ---@type (number|false)[]
            local buf = {}
            for i = 1, count do
                local num = tonumber(vals[start + i - 1])
                buf[i] = (num and num >= 0) and num or false
            end
            ---@type PriceSeries
            local s = {
                buf = buf,
                cap = keep,
                head = (count % keep) + 1,
                count = count,
                version = 1,
                at = tonumber(it.at),
                view = nil,
                viewVersion = 0,
            }
            local id = tonumber(it.id)
            if id then byItem[math.floor(id)] = s end
        end
        self.series[key] = byItem
    end
end

return PriceHistory
