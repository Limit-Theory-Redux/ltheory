local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local MiningSystem = require("Modules.Economy.Systems.MiningSystem")
local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local Factions = require("Modules.Factions.Components")
local People = require("Modules.People.Components")

-- Design: doc/script/economy-sim.md

---Watches an economy over time: every `intervalS` simulated seconds it takes what the economy is
---(each station's credits, uptime, stock and prices; the agents by state and kind; what they earned and spent;
---the factions' treasuries; every credit there is) and keeps the series the charts draw, the last
---`keep` samples of each. With a CSV path it writes every sample as rows of `time,kind,name,key,value`,
---and a summary at `finish`.
---@class EconomySampler
---@overload fun(self: EconomySampler, options: table|nil): EconomySampler class internal
---@overload fun(options: table|nil): EconomySampler class external
local EconomySampler = Class("EconomySampler", function(self, options)
    options = options or {}
    self.intervalS = options.intervalS or 60
    self.keep = options.keep or 240
    self.nextAt = 0
    self.samples = 0
    ---@type table<string, number[]> Series name -> values, oldest first
    self.series = {}
    ---@type number[] The times of the kept samples
    self.times = {}
    self.first = nil
    self.last = nil
    ---@type table<string, table<string, number>> Label -> category -> credits, over the whole run
    self.flows = {}
    ---@type table<string, number> A station's stock at start prices when it was first sampled, by name
    self.firstStockValue = {}
    ---@type table<string, number> ... and when it was last sampled
    self.lastStockValue = {}
    ---@type table<integer, number> What each agent had got for ore it mined when last sampled, by ship id: the
    ---ships lost since count too
    self.oreSalesBy = {}
    -- What came before the first sample isn't the run's.
    AccountManager:takeLedger()
    if options.csvPath then
        self.file = io.open(options.csvPath, "w")
        if self.file then
            self.file:write("time,kind,name,key,value\n")
        else
            Log.Warn("EconomySampler: can't write %s", options.csvPath)
        end
    end
end)

local stateNames = nil

---@param state integer
---@return string
local function stateName(state)
    if not stateNames then
        stateNames = {}
        for name, value in pairs(Enums.EconomyAgentState) do stateNames[value] = name end
    end
    return stateNames[state] or tostring(state)
end

---@param name string
---@param value number
function EconomySampler:push(name, value)
    local list = self.series[name]
    if not list then
        list = {}
        -- A series that starts late is padded, so all line up with `times`.
        for _ = 1, #self.times - 1 do list[#list + 1] = value end
        self.series[name] = list
    end
    list[#list + 1] = value
    if #list > self.keep then table.remove(list, 1) end
end

---@param now number
---@param kind string
---@param name string
---@param key string
---@param value number
function EconomySampler:row(now, kind, name, key, value)
    if self.file then self.file:write(string.format("%.0f,%s,%s,%s,%.3f\n", now, kind, name, key, value)) end
end

---Takes a sample when one is due.
---@param now number Simulated seconds
function EconomySampler:update(now)
    if now < self.nextAt then return end
    self.nextAt = now + self.intervalS
    self:sample(now)
end

---The mining part of a sample: the ore taken from rocks, what the ships that mined it got for it from the
---stations (a Mine contract's fee is not in it), how many of them did so far, and how many mine now.
---@param now number Simulated seconds
---@param totals table The sample
function EconomySampler:sampleMining(now, totals)
    totals.mined, totals.oreSales, totals.miners = {}, 0, 0
    for itemId, units in pairs(MiningSystem.mined) do
        local name = Items:getDefinition(itemId).name
        totals.mined[name] = units
        self:row(now, "mined", "economy", name, units)
    end
    for _, credits in pairs(self.oreSalesBy) do
        totals.oreSales, totals.miners = totals.oreSales + credits, totals.miners + 1
    end
    self:row(now, "total", "economy", "oreSales", totals.oreSales)
    self.miningShips = (self.miningShips or 0) + (totals.states.Mining or 0)
end

---The summary's mining lines: the units of each ore taken an hour, and what the ships that mined got for
---it.
---@param first table The first sample
---@param last table The last sample
---@param hours number Simulated hours between them
---@return string[]
function EconomySampler:miningLines(first, last, hours)
    hours = math.max(hours, 1e-6)
    local mined = {}
    for name, units in pairs(last.mined) do
        mined[#mined + 1] = string.format("%s %.0f", name, (units - (first.mined[name] or 0)) / hours)
    end
    table.sort(mined)
    local sales = (last.oreSales - first.oreSales) / hours
    return {
        string.format("mined an hour: %s", #mined > 0 and table.concat(mined, ", ") or "nothing"),
        string.format("ore sales, without contract fees: %.0f an hour by %d ships (%.0f an hour each); %.1f mining at a time",
            sales, last.miners, sales / math.max(1, last.miners), self.miningShips / math.max(1, self.samples)),
    }
end

---Takes a sample now.
---@param now number Simulated seconds
---@return table sample The totals (also kept as `last`)
function EconomySampler:sample(now)
    self.samples = self.samples + 1
    self.times[#self.times + 1] = now
    if #self.times > self.keep then table.remove(self.times, 1) end

    local totals = { time = now, stationCredits = 0, agentCredits = 0, treasuries = 0, earned = 0, spent = 0, trips = 0,
        agents = 0, stock = {}, priceSum = {}, priceCount = {}, states = {}, kinds = {},
        productionTime = { running = 0, stocked = 0, starved = 0, blocked = 0 } }

    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        if Registry:hasEntity(entity) then
            local credits = AccountManager:balanceOf(entity) + MarketplaceSystem:creditsHeldBy(entity, entity)
            totals.stationCredits = totals.stationCredits + credits
            self:row(now, "station", station.name, "credits", credits)
            -- A producer's uptime: the share of its lines' time they ran so far.
            local production = entity:get(Economy.Production)
            if production and #production:getLines() > 0 then
                local time, uptime = production:getUptime()
                self:row(now, "station", station.name, "uptime", uptime)
                for state, seconds in pairs(time) do
                    totals.productionTime[state] = totals.productionTime[state] + seconds
                end
                -- Each line's time so far and, while it is starved, the inputs it lacks.
                self.lines = self.lines or {}
                local held = entity:get(Economy.Inventory)
                for _, line in ipairs(production:getLines()) do
                    local key = station.name .. " " .. line.recipe.name
                    local seen = self.lines[key] or { short = {} }
                    seen.time = line.time
                    seen.optional = line.recipe.optional or nil
                    self.lines[key] = seen
                    if not line.running then
                        for _, stack in ipairs(line.recipe.inputs) do
                            if held and InventoryManager:count(held, stack.item.id) < stack.count then
                                seen.short[stack.item.name] = (seen.short[stack.item.name] or 0) + 1
                            end
                        end
                    end
                end
            end
            local inventory = entity:get(Economy.Inventory)
            local marketplace = entity:get(Economy.Marketplace)
            local items = {}
            for itemId in pairs(inventory and inventory:getInventory() or {}) do items[itemId] = true end
            for itemId in pairs(marketplace and marketplace:getMarketPrices() or {}) do items[itemId] = true end
            for itemId in pairs(items) do
                local name = Items:getDefinition(itemId).name
                local stock = (inventory and InventoryManager:count(inventory, itemId) or 0)
                    + MarketplaceSystem:goodsHeldBy(entity, entity, itemId)
                totals.stock[name] = (totals.stock[name] or 0) + stock
                self:row(now, "stock", station.name, name, stock)
                local price = marketplace and marketplace:getMarketPrice(itemId)
                if price and price > 0 then
                    totals.priceSum[name] = (totals.priceSum[name] or 0) + price
                    totals.priceCount[name] = (totals.priceCount[name] or 0) + 1
                    self:row(now, "price", station.name, name, price)
                end
            end
        end
    end

    local seenAccounts = {}
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        local agent = Registry:hasEntity(ship.entity) and PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
        if agent then
            totals.agents = totals.agents + 1
            local state = stateName(agent:getState())
            totals.states[state] = (totals.states[state] or 0) + 1
            totals.kinds[ship.kind] = (totals.kinds[ship.kind] or 0) + 1
            local trips, earned, spent = agent:getStats()
            totals.trips, totals.earned, totals.spent = totals.trips + trips, totals.earned + earned, totals.spent + spent
            if agent.earnedBy.mining then self.oreSalesBy[ship.entity.id] = agent.earnedBy.mining end
            local account = AccountManager:accountOf(ship.entity)
            if account and not seenAccounts[account] then
                seenAccounts[account] = true
                totals.agentCredits = totals.agentCredits + account:getAccountBalance()
            end
        end
    end
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if Registry:hasEntity(faction.entity) then
            local treasury = AccountManager:balanceOf(faction.leader)
            totals.treasuries = totals.treasuries + treasury
            self:row(now, "faction", faction.entity:get(Factions.Faction):getName(), "treasury", treasury)
        end
    end
    local allCredits = 0
    for _, account in Registry:view(Economy.PlayerBankAccount) do allCredits = allCredits + account:getAccountBalance() end
    totals.allCredits = allCredits

    -- What each station holds, at start prices: a station that buys more than it sells may be filling
    -- its stores rather than losing money.
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local inventory = Registry:hasEntity(station.entity) and station.entity:get(Economy.Inventory)
        if inventory then
            local value = 0
            for itemId in pairs(inventory:getInventory()) do
                value = value + InventoryManager:count(inventory, itemId) * MarketplaceSystem:getStartPrice(itemId)
            end
            self.firstStockValue[station.name] = self.firstStockValue[station.name] or value
            self.lastStockValue[station.name] = value
        end
    end

    -- Where credits came from and went since the last sample, by owner and category.
    local labels = {}
    for _, station in ipairs(SpawnerSystem:getStations()) do labels[station.entity.id] = station.name end
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        if Registry:hasEntity(faction.entity) then labels[faction.leader.id] = faction.entity:get(Factions.Faction):getName() end
    end
    local period = {}
    for entityId, categories in pairs(AccountManager:takeLedger()) do
        local label = labels[entityId]
        if not label then
            local entity = Registry:getEntityById(entityId)
            local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
            label = entity and entity ~= player and entity:get(People.Person) and "crews" or "other"
        end
        period[label] = period[label] or {}
        self.flows[label] = self.flows[label] or {}
        for category, amount in pairs(categories) do
            period[label][category] = (period[label][category] or 0) + amount
            self.flows[label][category] = (self.flows[label][category] or 0) + amount
        end
    end
    for label, categories in pairs(period) do
        for category, amount in pairs(categories) do self:row(now, "ledger", label, category, amount) end
    end

    self:sampleMining(now, totals)
    for state, count in pairs(totals.states) do self:row(now, "agents", "state", state, count) end
    for kind, count in pairs(totals.kinds) do self:row(now, "agents", "kind", kind, count) end
    -- The work no ship has taken, in credits (`JobBoardSystem:unfilledValue`): what makes a faction buy ships.
    local EconomySystems = require("Modules.Economy.Systems")
    local agentSystem, board = EconomySystems.EconomyAgent, EconomySystems.JobBoard
    local claimed = function(key) return agentSystem:claimed(key) end
    totals.unfilledTrade = board:unfilledValue("trade", claimed)
    totals.unfilledMining = board:unfilledValue("mining", claimed)
    self:row(now, "total", "economy", "unfilledTrade", totals.unfilledTrade)
    self:row(now, "total", "economy", "unfilledMining", totals.unfilledMining)
    self.unfilledSum = (self.unfilledSum or 0) + totals.unfilledTrade
    local haulers = totals.kinds.Hauler or 0
    self.haulersMin = math.min(self.haulersMin or haulers, haulers)
    self.haulersMax = math.max(self.haulersMax or haulers, haulers)
    self:row(now, "total", "economy", "agents", totals.agents)
    self:row(now, "total", "economy", "trips", totals.trips)
    self:row(now, "total", "economy", "earned", totals.earned)
    self:row(now, "total", "economy", "spent", totals.spent)
    self:row(now, "total", "economy", "stationCredits", totals.stationCredits)
    self:row(now, "total", "economy", "allCredits", allCredits)

    -- The series the charts draw.
    for name, sum in pairs(totals.priceSum) do self:push("price:" .. name, sum / totals.priceCount[name]) end
    for name, stock in pairs(totals.stock) do self:push("stock:" .. name, stock) end
    for state, count in pairs(totals.states) do self:push("state:" .. state, count) end
    self:push("credits:stations", totals.stationCredits)
    self:push("credits:all", allCredits)
    self:push("trips", totals.trips)
    if self.file and self.samples % 10 == 0 then self.file:flush() end

    self.first = self.first or totals
    self.last = totals
    return totals
end

---What changed from the first sample to the last, as lines of text.
---@return string[]
function EconomySampler:summary()
    local first, last = self.first, self.last
    if not first or not last then return { "no samples" } end
    local hours = (last.time - first.time) / 3600
    local lines = {
        string.format("%.2f simulated hours, %d samples, %d agents", hours, self.samples, last.agents),
        string.format("trips %d, earned %.0f, spent %.0f", last.trips, last.earned, last.spent),
        string.format("station credits %.0f -> %.0f, all credits %.0f -> %.0f",
            first.stationCredits, last.stationCredits, first.allCredits, last.allCredits),
    }
    -- The fleet: ships by kind, the work left unfilled, and what the factions' buying came to.
    local kinds = {}
    for kind in pairs(last.kinds or {}) do kinds[#kinds + 1] = kind end
    for kind in pairs(first.kinds or {}) do if not last.kinds[kind] then kinds[#kinds + 1] = kind end end
    table.sort(kinds)
    local fleet = {}
    for i, kind in ipairs(kinds) do
        fleet[i] = string.format("%s %d -> %d", kind, (first.kinds or {})[kind] or 0, (last.kinds or {})[kind] or 0)
    end
    lines[#lines + 1] = string.format("fleet: %s; haulers %d to %d", table.concat(fleet, ", "), self.haulersMin or 0,
        self.haulersMax or 0)
    lines[#lines + 1] = string.format("unfilled trade: mean %.0f, last %.0f; unfilled mining last %.0f",
        (self.unfilledSum or 0) / math.max(1, self.samples), last.unfilledTrade or 0, last.unfilledMining or 0)
    for _, line in ipairs(self:miningLines(first, last, hours)) do lines[#lines + 1] = line end
    local stats = SpawnerSystem.fleetStats or {}
    local wanted = {}
    for kind, counts in pairs(stats.byKind or {}) do
        wanted[#wanted + 1] = string.format("%s %d/%d", kind, counts.bought, counts.wanted)
    end
    table.sort(wanted)
    lines[#lines + 1] = string.format("fleet buying: %d wanted, %d bought (%d from outside), "
        .. "%d rounds with all wanted kinds at cap, %d without credits; bought/wanted by kind: %s",
        stats.wanted or 0, stats.bought or 0, stats.imported or 0, stats.capped or 0, stats.noMoney or 0,
        table.concat(wanted, ", "))
    local t = last.productionTime or {}
    local all = (t.running or 0) + (t.stocked or 0) + (t.starved or 0) + (t.blocked or 0)
    if all > 0 then
        lines[#lines + 1] = string.format(
            "production time: running %.0f%%, starved %.0f%%, stocked %.0f%%, blocked %.0f%%",
            100 * t.running / all, 100 * t.starved / all, 100 * t.stocked / all, 100 * t.blocked / all)
    end
    -- The chain's lines starved longest, with the inputs they lacked and in how many samples. Sidelines
    -- (`optional` recipes: they run on what is brought) are listed apart, after the markets.
    local starved = {}
    for key, seen in pairs(self.lines or {}) do
        local all = seen.time.running + seen.time.stocked + seen.time.starved + seen.time.blocked
        if all > 0 and seen.time.starved > 0 and not seen.optional then
            local short = {}
            for name, count in pairs(seen.short) do short[#short + 1] = string.format("%s %d", name, count) end
            table.sort(short)
            starved[#starved + 1] = { key = key, seconds = seen.time.starved, share = seen.time.starved / all,
                short = table.concat(short, ", ") }
        end
    end
    table.sort(starved, function(a, b) return a.seconds > b.seconds end)
    for i = 1, math.min(10, #starved) do
        local line = starved[i]
        lines[#lines + 1] = string.format("starved line: %s %.0f%% (short: %s)", line.key, 100 * line.share,
            line.short)
    end
    -- Each item's best ask and best bid on the stations' markets now: a hauler has a route only where
    -- the ask is under the bid.
    local quotes = {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local market = Registry:hasEntity(station.entity) and station.entity:get(Economy.Marketplace)
        if market then
            local ids = {}
            for _, set in ipairs({ market:getAsks(), market:getBids() }) do
                for _, order in ipairs(set) do
                    if Registry:hasEntity(order) then ids[order:get(Economy.Item):getItem()] = true end
                end
            end
            for itemId in pairs(ids) do
                local quote = MarketplaceSystem:quote(station.entity, itemId)
                local name = Items:getDefinition(itemId).name
                local q = quotes[name] or {}
                quotes[name] = q
                if quote.bestAsk and (not q.ask or quote.bestAsk < q.ask) then
                    q.ask, q.askAt, q.supply = quote.bestAsk, station.name, quote.askQuantity
                end
                if quote.bestBid and (not q.bid or quote.bestBid > q.bid) then
                    q.bid, q.bidAt, q.demand = quote.bestBid, station.name, quote.demand
                end
            end
        end
    end
    local quoted = {}
    for name in pairs(quotes) do quoted[#quoted + 1] = name end
    table.sort(quoted)
    for _, name in ipairs(quoted) do
        local q = quotes[name]
        lines[#lines + 1] = string.format("market %s: ask %s, bid %s%s", name,
            q.ask and string.format("%d x%d at %s", q.ask, q.supply, q.askAt) or "none",
            q.bid and string.format("%d x%d at %s", q.bid, q.demand, q.bidAt) or "none",
            (q.ask and q.bid and q.ask < q.bid) and "" or " (no route)")
    end
    -- Sidelines waiting for their inputs, and those of the inputs nothing in the system offers: no
    -- station asks for them and no field yields them.
    local yielded = {}
    for _, _, item in Registry:iterEntities(Economy.Yield, Economy.Item) do
        yielded[Items:getDefinition(item:getItem()).name] = true
    end
    local waiting = {}
    for key, seen in pairs(self.lines or {}) do
        local all = seen.time.running + seen.time.stocked + seen.time.starved + seen.time.blocked
        if all > 0 and seen.time.starved > 0 and seen.optional then
            local short, unsourced = {}, {}
            for name, count in pairs(seen.short) do
                short[#short + 1] = string.format("%s %d", name, count)
                if not (quotes[name] and quotes[name].ask) and not yielded[name] then
                    unsourced[#unsourced + 1] = name
                end
            end
            table.sort(short)
            table.sort(unsourced)
            waiting[#waiting + 1] = { key = key, share = seen.time.starved / all, short = table.concat(short, ", "),
                unsourced = table.concat(unsourced, ", ") }
        end
    end
    table.sort(waiting, function(a, b) return a.key < b.key end)
    for _, line in ipairs(waiting) do
        lines[#lines + 1] = string.format("sideline waiting: %s %.0f%% (short: %s)%s", line.key, 100 * line.share,
            line.short, line.unsourced ~= "" and string.format("; no source in the system: %s", line.unsourced) or "")
    end
    local names = {}
    for name in pairs(last.priceSum) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local before = first.priceSum[name] and first.priceSum[name] / first.priceCount[name]
        local after = last.priceSum[name] / last.priceCount[name]
        lines[#lines + 1] = string.format("%s: price %s -> %.1f, stock %d -> %d", name,
            before and string.format("%.1f", before) or "-", after, first.stock[name] or 0, last.stock[name] or 0)
    end
    -- Where the credits came from and went, by owner.
    local labels = {}
    for label in pairs(self.flows) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local parts, net = {}, 0
        local categories = {}
        for category in pairs(self.flows[label]) do categories[#categories + 1] = category end
        table.sort(categories)
        for _, category in ipairs(categories) do
            local amount = self.flows[label][category]
            net = net + amount
            parts[#parts + 1] = string.format("%s %+.0f", category, amount)
        end
        local first, last = self.firstStockValue[label], self.lastStockValue[label]
        local stock = first and string.format(", stock %+.0f, net with stock %+.0f", last - first, net + last - first) or ""
        lines[#lines + 1] = string.format("ledger %s: %s (net %+.0f%s)", label, table.concat(parts, ", "), net, stock)
    end
    -- The projects (`ProjectSystem`), open and recently ended.
    for _, line in ipairs(require("Modules.Projects.Systems.ProjectSystem"):describe()) do lines[#lines + 1] = line end
    -- Each producer's uptime and what idled it, the least running first.
    local producers = {}
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local production = Registry:hasEntity(station.entity) and station.entity:get(Economy.Production)
        local text = ProductionSystem:uptimeText(production)
        if text then producers[#producers + 1] = { name = station.name, text = text, uptime = select(2, production:getUptime()) } end
    end
    table.sort(producers, function(a, b) return a.uptime < b.uptime end)
    for _, p in ipairs(producers) do lines[#lines + 1] = string.format("uptime %s: %s", p.name, p.text) end
    -- The danger hotspots left (`ThreatSystem`), the most dangerous first.
    local spots = {}
    for _, spot in ipairs(require("Modules.Factions.Systems.ThreatSystem"):getHotspots()) do spots[#spots + 1] = spot end
    table.sort(spots, function(a, b) return a.danger > b.danger end)
    local unitsPerKm = ScaleConfig:toGameUnits(1e3, "starSystem")
    for i = 1, math.min(5, #spots) do
        local spot, attackers = spots[i], 0
        for _ in pairs(spot.attackers) do attackers = attackers + 1 end
        lines[#lines + 1] = string.format("hotspot %d of %d: danger %.1f, %d incidents, %d attackers seen, at (%.0f, %.0f, %.0f) km",
            i, #spots, spot.danger, spot.incidents, attackers, spot.x / unitsPerKm, spot.y / unitsPerKm, spot.z / unitsPerKm)
    end
    return lines
end

---Writes the summary to the log and the CSV, and closes the CSV.
function EconomySampler:finish()
    for _, line in ipairs(self:summary()) do
        Log.Info("EconomySampler: %s", line)
        if self.file then self.file:write("# " .. line .. "\n") end
    end
    if self.file then
        self.file:close()
        self.file = nil
    end
end

return EconomySampler
