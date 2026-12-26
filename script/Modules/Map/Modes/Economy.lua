local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")

-- Where the wealth is and where it moves: systems by their stations, people and credits, from dark to
-- gold to white, with a haze of wealth; trade lanes as flowing light, as wide and fast as the trade a
-- gravity model gives them (`MapData:deriveEconomy`), cut where the two ends are at war. In the
-- player's system, every working ship's job (its commander's `EconomyAgentComponent`): the leg it
-- flies now as flowing light from the ship to where it goes, the leg after it faint, by the job's
-- kind; patrols ring the station they guard; a station's panel tells what it sells cheapest and pays
-- most for.

-- The jobs drawn, by kind: colour and name.
local JOBS = {
    trade = { 0.98, 0.698, 0.098, "Trading" },
    sale = { 1.0, 0.86, 0.52, "Selling" },
    mining = { 0.95, 0.5, 0.25, "Mining" },
    search = { 0.95, 0.68, 0.5, "Prospecting" },
    salvage = { 0.6, 0.78, 0.9, "Salvaging" },
    patrol = { 0.45, 0.72, 1.0, "Patrolling" },
}
-- The stages that fly to the job's source; the others fly to its destination.
local TO_SOURCE = { buy = true, mine = true, salvage = true }

-- The system's working ships, made once a scan: each ship entry's job and style, and the entry of
-- each entity (a leg ends at its target's entry, to follow it as it moves).
local work = { view = nil, stamp = nil, jobs = {}, entryOf = {} }

local function workOf(view)
    if work.view == view and work.stamp == view.scanStamp then return work end
    local jobs, entryOf = {}, {}
    for _, e in ipairs(view.entries or {}) do
        if e.entity then entryOf[e.entity] = e end
        if e.kind == "ship" and SystemMarks.alive(e.entity) then
            local job = SystemMarks.jobOf(e.entity)
            local style = job and JOBS[job.kind]
            if style then jobs[e] = { job = job, style = style } end
        end
    end
    work.view, work.stamp, work.jobs, work.entryOf = view, view.scanStamp, jobs, entryOf
    return work
end

---The ship's job and its kind's style, when it is one drawn (as of the last scan).
local function jobStyle(view, entry)
    local w = workOf(view).jobs[entry]
    if not w then return nil end
    return w.job, w.style
end

---Where a job's end is: its entry in the system when it has one, else its place now.
local function endOf(view, id)
    local entity = SystemMarks.entityOf(id)
    if not entity then return nil end
    return workOf(view).entryOf[entity] or SystemMarks.where(entity)
end

-- What a station's market offers best (made once a scan, for the selected station only).
local offers = { stamp = nil, entity = nil, lines = nil }

---The item its market sells farthest under the market's price, and the one it pays most over it.
local function offersOf(view, entry)
    if offers.stamp == view.scanStamp and offers.entity == entry.entity then return offers.lines end
    local Economy = require("Modules.Economy.Components")
    local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
    local market = entry.entity:get(Economy.Marketplace)
    local lines = {}
    if market then
        local sells, buys
        for itemId, price in pairs(market:getMarketPrices() or {}) do
            if price and price > 0 then
                local q = MarketplaceSystem:quote(entry.entity, itemId)
                if q.bestAsk and (q.askQuantity or 0) > 0 then
                    local r = q.bestAsk / price
                    if not sells or r < sells.r or (r == sells.r and itemId < sells.id) then sells = { r = r, id = itemId, price = q.bestAsk } end
                end
                if q.bestBid and (q.bidQuantity or 0) > 0 then
                    local r = q.bestBid / price
                    if not buys or r > buys.r or (r == buys.r and itemId < buys.id) then buys = { r = r, id = itemId, price = q.bestBid } end
                end
            end
        end
        local function line(label, o, c)
            return { label, string.format("%s · %d cr", SystemMarks.itemName(o.id), math.floor(o.price + 0.5)), color = c }
        end
        if sells then lines[#lines + 1] = line("Sells cheapest", sells, { 0.31, 0.839, 0.722 }) end
        if buys then lines[#lines + 1] = line("Pays most for", buys, SystemMarks.rgb(JOBS.trade)) end
    end
    offers.stamp, offers.entity, offers.lines = view.scanStamp, entry.entity, lines
    return lines
end

local HEAT = {
    { 0.0, 0.16, 0.26, 0.34 },
    { 0.35, 0.2, 0.55, 0.62 },
    { 0.7, 0.98, 0.72, 0.3 },
    { 1.0, 1.0, 0.86, 0.52 },
}
local LANE = { 0.98, 0.698, 0.098 }
-- The docked screens' Warn and Down.
local CUT = { 0.878, 0.282, 0.31 }

return MapMode {
    name = "Economy",
    hint = "Wealth by system; trade lanes, flowing where the goods go",
    system = function(data, id, out)
        local w = data.wealth[id] or 0
        out.r, out.g, out.b = MapMode.ramp(HEAT, w)
        out.a = 0.4 + 0.6 * w
        out.size = 0.7 + 0.7 * w
        out.haze = w * w * 0.8
    end,
    link = function(data, index, out)
        local t = data.trade[index] or 0
        if data.front[index] then
            out.r, out.g, out.b, out.a = CUT[1], CUT[2], CUT[3], 0.45
            out.dash, out.width = 6, 1.2
            return
        end
        if t < 0.03 then
            out.r, out.g, out.b, out.a = 0.3, 0.38, 0.5, 0.18
            return
        end
        out.r, out.g, out.b = LANE[1], LANE[2], LANE[3]
        out.a = 0.3 + 0.65 * t
        out.width = 1.0 + 3.5 * t
        out.dash = 24
        out.flow = (14 + 36 * t) * (data.tradeSign[index] or 1)
    end,
    body = function(data, entry, out)
        if entry.kind == "station" then
            out.r, out.g, out.b, out.a = LANE[1], LANE[2], LANE[3], 1.1
        elseif entry.kind == "ship" then
            out.r, out.g, out.b, out.a = 0.55, 0.85, 1.0, 0.8
        else
            out.a = out.a * 0.45
        end
    end,
    bodyMatches = function(data, entry, key, view)
        if entry.kind == "station" then return true end
        local job = view and jobStyle(view, entry)
        return job ~= nil and job.kind == key
    end,
    lanes = function(view, add)
        for _, e in ipairs(view.entries or {}) do
            local job, style = jobStyle(view, e)
            if job and job.kind ~= "patrol" then
                local toSource = TO_SOURCE[job.stage] == true
                local target = endOf(view, toSource and job.source or job.destination)
                if target then
                    add({ from = e, to = target, color = { style[1], style[2], style[3], 0.8 }, width = 1.6, dash = 18, flow = 32, key = job.kind })
                    -- And on from the source to where the goods are sold.
                    local after = toSource and endOf(view, job.destination)
                    if after then
                        add({ from = target, to = after, color = { style[1], style[2], style[3], 0.28 }, width = 1.1, dash = 10, flow = 14, key = job.kind })
                    end
                end
            end
        end
    end,
    zones = function(view, add)
        local guard, ringed = SystemMarks.guardRange(), {}
        for _, e in ipairs(view.entries or {}) do
            local job, style = jobStyle(view, e)
            -- One ring a guarded station, however many patrol it.
            if job and job.kind == "patrol" and job.destination and not ringed[job.destination] then
                ringed[job.destination] = true
                local at = endOf(view, job.destination)
                if at then
                    add({ at = at, radius = guard * 0.8, minPx = 8, color = { style[1], style[2], style[3], 0.5 }, width = 1.2, dash = 12, flow = 16, key = "patrol" })
                end
            end
        end
    end,
    systemLegend = function(view)
        local counts = SystemMarks.count(view, function(e)
            local job = jobStyle(view, e)
            return job and job.kind or nil
        end)
        local list = {}
        for _, kind in ipairs({ "trade", "sale", "mining", "search", "salvage", "patrol" }) do
            local style = JOBS[kind]
            if counts[kind] then list[#list + 1] = { style[1], style[2], style[3], style[4], key = kind, count = counts[kind] } end
        end
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind == "station" and SystemMarks.alive(entry.entity) then return offersOf(view, entry) end
        local job, style = jobStyle(view, entry)
        if not job then return nil end
        local lines = { { "Job", style[4], color = SystemMarks.rgb(style) } }
        if job.itemId then
            lines[#lines + 1] = { "Goods", string.format("%s × %d", SystemMarks.itemName(job.itemId), job.quantity or 0) }
        end
        if job.buyPrice and job.sellPrice then
            lines[#lines + 1] = { "Margin", string.format("%d → %d cr", job.buyPrice, job.sellPrice) }
        end
        return lines
    end,
    legend = function(data)
        local poorR, poorG, poorB = MapMode.ramp(HEAT, 0.05)
        local midR, midG, midB = MapMode.ramp(HEAT, 0.5)
        local richR, richG, richB = MapMode.ramp(HEAT, 0.95)
        return {
            { poorR, poorG, poorB, "Poor", key = "poor" }, { midR, midG, midB, "Middling", key = "mid" },
            { richR, richG, richB, "Rich", key = "rich" },
            { LANE[1], LANE[2], LANE[3], "Trade lane" }, { CUT[1], CUT[2], CUT[3], "Cut by war", key = "cut" },
        }
    end,
    matches = function(data, id, key)
        local w = data.wealth[id] or 0
        if key == "poor" then return w < 0.33 end
        if key == "mid" then return w >= 0.33 and w < 0.66 end
        if key == "rich" then return w >= 0.66 end
        if key == "cut" then return data.atWar[id] == true end
        return false
    end,
    info = function(data, id)
        local c = data:civ(id)
        if not c then return {} end
        return {
            { "Wealth", string.format("%d %%", math.floor((data.wealth[id] or 0) * 100 + 0.5)) },
            { "Stations", string.format("%.1f", c.stations or 0) },
            { "People", string.format("%.1f M", c.pop or 0) },
            { "Credits", string.format("%.0f", c.credits or 0) },
        }
    end,
}
