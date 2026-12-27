local Items = require("Shared.Registries.Items")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local StartPrices = require("Shared.Economy.StartPrices")
local HullClasses = require("Shared.Economy.HullClasses")
local MarketRules = require("Shared.Economy.MarketRules")

-- Design: doc/script/system-sim.md

---The economy of one star system over hours or days, in milliseconds: the stations, their lines, their stocks and
---prices, every hauler and miner as a ship with a job, and the money going round between them. It goes from one
---event to the next (a ship arrives, a line ends, a faction looks at its fleet), so an hour in which little
---happens costs little; nothing flies. A flight is a number of seconds.
---
---Stations price by the live game's rules (`MarketRules`) and run the live game's lines (`StationEconomyDefs`).
---Captains weigh trades, mining runs and sales by profit a second as `JobPlanner` does, and factions buy ships as
---`SpawnerSystem:upkeepFleets` does. Fights are not simulated: `lossPerHour` says how often a ship is lost.
---
---Plain Lua, with a random stream of its own: no entities and no systems, so it runs on a worker as well.
---@class SystemSim
local SystemSim = Class("SystemSim", function(self, spec, config)
    self:init(spec, config or {})
end)

---@class SystemSimConfig
SystemSim.Defaults = {
    -- A flight between two places a usual way apart, undocking and docking counted, in seconds; of it, `nearShare`
    -- is spent however short the way is.
    legS = 290,
    nearShare = 0.4,
    -- The same between a station and an ore field.
    fieldLegS = 230,
    -- A leg to another planet's surroundings takes this many times as long as a usual one.
    planetFactor = 1.3,
    -- As in the live game: a run's mining time, what a laser takes a second, the least a job is worth, what a
    -- captain counts for a dock, how long one without work waits (`EconomyAgentSystem`).
    miningRunS = 180,
    miningRate = 0.28,
    minProfit = 30,
    dockOverheadS = 40,
    idleS = 30,
    -- Big ships: the least mass they load, the share of the hold that counts as enough, and what a berth's drones
    -- move a second.
    bulkMinMass = ShipKinds.Hauler.capacity,
    bulkFill = 0.3,
    berthRate = 60,
    -- Ore fields: what a rock holds and grows back a second.
    rockQuantity = 400,
    rockRegrow = 0.5,
    -- Station orders (`MarketMakerComponent`).
    repostS = 6,
    stockCycles = 8,
    resupplyS = 240,
    -- How fast a market's price follows its trades (`MarketplaceSystem`).
    shiftAlpha = 0.01,
    historyAlpha = 0.1,
    -- What is paid on the way (`MarketplaceSystem`, `HarbourSystem`).
    taxPercent = 2,
    foreignTaxFactor = 2,
    dockingFee = 25,
    berthPerHour = 40,
    foreignHarbourFactor = 2,
    -- The factions' fleets (`SpawnerSystem`).
    fleetIntervalS = 60,
    -- When the first round is (after one interval without it): the first hulls of a kind take time to design.
    firstFleetAt = nil,
    shipCost = 4000,
    reservePerShip = 2000,
    surplusPerMinute = 0.02,
    tradeDemand = 500,
    miningDemand = 1500,
    maxPerKind = 8,
    bigAfterLight = 3,
    maxBigPerKind = 2,
    bigKinds = { "ContainerShip", "BulkFreighter", "Freighter" },
    fighterUpkeepPerHour = 1500,
    defenseShare = 0.03,
    unarmedPerFighter = 3,
    -- What a fighter's parts cost over its hull, and how long one stays on order.
    fighterParts = 17000,
    orderGiveUpS = 1500,
    orderEveryS = 30,
    earningsS = 1800,
    -- Ships lost an hour of flight, by kind (none without an entry).
    lossPerHour = {},
}

---@class SystemSimStation
---@field kind string A key of `StationEconomyDefs`
---@field owner integer|nil Its faction, an index of `SystemSimSpec.factions`
---@field size integer|nil How many times its template's size it is
---@field recipes table<string, string>|nil Its faction's alternate recipes (`EconomyPlanner`)
---@field x number|nil Where it is, in any unit: ways are compared with each other
---@field y number|nil
---@field z number|nil
---@field planet integer|nil Whose surroundings it is in
---@field credits number|nil Its template's without one
---@field stock table<integer, number>|nil Item id -> units; its template's without one

---@class SystemSimField
---@field item integer
---@field count integer Rocks
---@field x number|nil
---@field y number|nil
---@field z number|nil
---@field planet integer|nil

---@class SystemSimShip
---@field kind string A key of `ShipKindDefs`
---@field owner integer|nil The faction that pays for it; none for a ship its crew owns
---@field credits number|nil Of a crew's own account

---@class SystemSimSpec
---@field seed integer
---@field stations SystemSimStation[]
---@field fields SystemSimField[]
---@field factions { credits: number, fighters: integer|nil }[]
---@field ships SystemSimShip[]
---@field legs fun(from: table, to: table): number|nil Seconds from one place to another, when they are known

---@class SystemSimSummary
---@field hours number
---@field stationCredits number
---@field treasury number The factions' credits, those set aside for ships on order counted
---@field crews number What the ships their crews own hold
---@field ships table<string, integer> Unarmed ships by kind
---@field fighters integer
---@field running number The share of their time the lines ran (sidelines left out)
---@field trips integer Loads sold, ore left out
---@field mined number Units
---@field lost integer Ships

local HOUR = 3600

---The economy a system's plan (`EconomyPlanner.plan`) starts with. Planets are far apart; stations and fields lie
---round them as the plan says.
---@param layout EconomyLayout
---@param seed integer
---@param options { treasury: number|nil }|nil
---@return SystemSimSpec
function SystemSim.specOf(layout, seed, options)
    local treasury = options and options.treasury or 60000
    local spec = { seed = seed, stations = {}, fields = {}, factions = {}, ships = {} }
    local function placed(entry, place)
        local a = math.rad(place.angleDeg)
        entry.x, entry.y, entry.z = math.cos(a) * place.radii, place.heightRadii or 0, math.sin(a) * place.radii
        entry.planet = place.planet
        return entry
    end
    for i, faction in ipairs(layout.factions) do
        spec.factions[i] = { credits = treasury, fighters = faction.fighters or 0 }
        for _, station in ipairs(faction.stations) do
            spec.stations[#spec.stations + 1] =
                placed({ kind = station.kind, owner = i, size = station.size, recipes = faction.recipes }, station)
        end
        for _ = 1, faction.haulers or 0 do spec.ships[#spec.ships + 1] = { kind = "Hauler", owner = i } end
        for _ = 1, faction.miners or 0 do spec.ships[#spec.ships + 1] = { kind = "Miner", owner = i } end
        local big = {}
        for kind in pairs(faction.bigShips or {}) do big[#big + 1] = kind end
        table.sort(big)
        for _, kind in ipairs(big) do
            for _ = 1, faction.bigShips[kind] do spec.ships[#spec.ships + 1] = { kind = kind, owner = i } end
        end
    end
    for i, field in ipairs(layout.oreFields) do
        spec.fields[i] = placed({ item = field.item.id, count = field.count }, field)
    end
    for _, ship in ipairs(layout.independents or {}) do spec.ships[#spec.ships + 1] = { kind = ship.kind } end
    return spec
end

---@param spec SystemSimSpec
---@param config table Entries that differ from `SystemSim.Defaults`
function SystemSim:init(spec, config)
    self.config = setmetatable(config, { __index = SystemSim.Defaults })
    self.rng = RNG.Create(spec.seed)
    self.now = 0
    self.masses = {}
    self.stats = { trips = 0, units = {}, mined = {}, sold = 0, bought = 0, imported = 0, fromYard = 0, lost = 0,
        plans = 0, income = 0, spentOutside = 0, broke = 0 }

    ---@type table[] Accounts: the factions', then each crew-owned ship's
    self.accounts = {}
    for i, faction in ipairs(spec.factions) do
        self.accounts[i] = { credits = faction.credits, earning = 0, earnedAt = 0, faction = i,
            fighters = faction.fighters or 0, order = nil, nextOrderAt = 0 }
    end
    self.factionCount = #spec.factions

    self.stations = {}
    for i, entry in ipairs(spec.stations) do self.stations[i] = self:makeStation(entry, i) end
    self.fields = {}
    for i, entry in ipairs(spec.fields) do
        local full = entry.count * self.config.rockQuantity
        self.fields[i] = { place = entry, item = entry.item, left = full, full = full, at = 0, inbound = 0,
            regrow = entry.count * self.config.rockRegrow }
    end
    self:layLegs(spec.legs)

    -- What is made where, and what is bought where: a captain looks at these alone.
    self.sources = {}
    for i, station in ipairs(self.stations) do
        for id in pairs(station.flows.outputs) do
            if not station.flows.inputs[id] then self.sources[#self.sources + 1] = { station = i, item = id } end
        end
    end
    table.sort(self.sources, function(a, b)
        if a.station ~= b.station then return a.station < b.station end
        return a.item < b.item
    end)

    ---@type table[] A heap by `free`
    self.ships = {}
    self.shipCount = {}
    for _, ship in ipairs(spec.ships) do self:addShip(ship.kind, ship.owner, ship.credits) end
    self.nextFleetAt = self.config.firstFleetAt or self.config.fleetIntervalS
end

---@param itemId integer
---@return number
function SystemSim:massOf(itemId)
    local mass = self.masses[itemId]
    if not mass then
        mass = math.max(0.01, Items:getDefinition(itemId).mass or 1)
        self.masses[itemId] = mass
    end
    return mass
end

---@param entry SystemSimStation
---@param index integer
---@return table
function SystemSim:makeStation(entry, index)
    local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
    local def = StationEconomies[entry.kind]
    local size = math.max(1, entry.size or 1)
    local lines = {}
    for _, m in ipairs(ProductionModules.sized(ProductionModules.withAlternates(def.modules, entry.recipes), size)) do
        lines[#lines + 1] = { recipe = m.recipe, size = m.size or 1, done = nil, ran = 0 }
    end
    local stock = {}
    if entry.stock then
        for id, count in pairs(entry.stock) do stock[id] = count end
    else
        for _, stack in ipairs(def.stock) do stock[stack.item.id] = stack.count * size end
    end
    local flows = MarketRules.flows(lines)
    local station = {
        index = index, kind = entry.kind, owner = entry.owner, place = entry,
        credits = entry.credits or def.credits * size, startCredits = def.credits * size,
        lines = lines, flows = flows, stock = stock, cap = def.stockCapCycles or 16, shift = {}, history = {},
        inbound = {}, promised = {}, at = 0, booked = -math.huge, bids = {}, asks = {}, orders = {},
    }
    -- What the price rules ask of a station (`MarketStation`).
    station.market = {
        lines = lines, flows = flows, stockCycles = self.config.stockCycles, resupplyS = self.config.resupplyS,
        stock = function(id) return stock[id] or 0 end,
        reference = function(id)
            return MarketRules.reference(MarketRules.Defaults, StartPrices:of(id), station.shift[id])
        end,
        stocked = function(recipe) return SystemSim.stocked(station, recipe) end,
    }
    return station
end

---The seconds between places: `legs`' own where it gives them, else by their distance.
---@param legs fun(from: table, to: table): number|nil
function SystemSim:layLegs(legs)
    local config = self.config
    local function apart(a, b)
        return math.sqrt(((a.x or 0) - (b.x or 0)) ^ 2 + ((a.y or 0) - (b.y or 0)) ^ 2 + ((a.z or 0) - (b.z or 0)) ^ 2)
    end
    -- The usual way: the mean one between two stations of one planet.
    local sum, count = 0, 0
    for i, a in ipairs(self.stations) do
        for j = i + 1, #self.stations do
            local b = self.stations[j]
            if a.place.planet == b.place.planet then sum, count = sum + apart(a.place, b.place), count + 1 end
        end
    end
    local usual = count > 0 and sum > 0 and sum / count or 1
    local function seconds(a, b, legS)
        local known = legs and legs(a, b)
        if known then return known end
        if a == b then return legS * config.nearShare end
        if a.planet ~= b.planet then return legS * config.planetFactor end
        return legS * math.min(config.planetFactor, config.nearShare + (1 - config.nearShare) * apart(a, b) / usual)
    end
    self.legs, self.fieldLegs = {}, {}
    for i, a in ipairs(self.stations) do
        self.legs[i], self.fieldLegs[i] = {}, {}
        for j, b in ipairs(self.stations) do self.legs[i][j] = seconds(a.place, b.place, config.legS) end
        for k, field in ipairs(self.fields) do
            self.fieldLegs[i][k] = seconds(a.place, field.place, config.fieldLegS)
        end
    end
end

-- The heap of ships, by when each is next free --------------------------------------------------------

---@param ship table
function SystemSim:push(ship)
    local heap = self.ships
    local i = #heap + 1
    heap[i] = ship
    while i > 1 do
        local up = math.floor(i / 2)
        if heap[up].free <= heap[i].free then break end
        heap[up], heap[i] = heap[i], heap[up]
        i = up
    end
end

---@return table|nil
function SystemSim:pop()
    local heap = self.ships
    local top, last = heap[1], table.remove(heap)
    if #heap == 0 then return top end
    heap[1] = last
    local i, n = 1, #heap
    while true do
        local least, l = i, i * 2
        if l <= n and heap[l].free < heap[least].free then least = l end
        if l + 1 <= n and heap[l + 1].free < heap[least].free then least = l + 1 end
        if least == i then return top end
        heap[least], heap[i] = heap[i], heap[least]
        i = least
    end
end

---@param kind string A key of `ShipKindDefs`
---@param owner integer|nil
---@param credits number|nil
function SystemSim:addShip(kind, owner, credits)
    local def = ShipKinds[kind]
    if def.armed and owner then
        self.accounts[owner].fighters = self.accounts[owner].fighters + 1
        return
    end
    local account = owner and self.accounts[owner]
    if not account then
        account = { credits = credits or def.credits, earning = 0, earnedAt = self.now }
        self.accounts[#self.accounts + 1] = account
    end
    local home = 1 + self.rng:getInt(0, #self.stations - 1)
    for _ = 1, 8 do
        if not owner or self.stations[home].owner == owner then break end
        home = 1 + self.rng:getInt(0, #self.stations - 1)
    end
    self:push({ kind = kind, def = def, owner = owner, account = account, at = home, cargo = {},
        big = def.big or false, free = self.now + self.rng:getUniformRange(0, self.config.idleS) })
    self:countShip(owner, kind, 1)
end

---@param owner integer|nil
---@param kind string
---@param by integer
function SystemSim:countShip(owner, kind, by)
    local key = owner or 0
    self.shipCount[key] = self.shipCount[key] or {}
    self.shipCount[key][kind] = (self.shipCount[key][kind] or 0) + by
end

-- Stations ---------------------------------------------------------------------------------------------

---Whether a recipe's outputs all sit at the station's cap.
---@param station table
---@param recipe RecipeDefinition
---@return boolean
function SystemSim.stocked(station, recipe)
    if #recipe.outputs == 0 then return false end
    for _, stack in ipairs(recipe.outputs) do
        local id = stack.item.id
        if (station.stock[id] or 0) < station.flows.outputs[id] * station.cap then return false end
    end
    return true
end

---Starts a line's next cycle when it can, at the station's time.
---@param station table
---@param line table
local function startLine(station, line)
    if line.done or SystemSim.stocked(station, line.recipe) then return end
    local stock = station.stock
    for _, stack in ipairs(line.recipe.inputs) do
        if (stock[stack.item.id] or 0) < stack.count * line.size then return end
    end
    for _, stack in ipairs(line.recipe.inputs) do
        stock[stack.item.id] = stock[stack.item.id] - stack.count * line.size
    end
    line.done = station.at + line.recipe.duration
end

---Runs a station's lines up to now, cycle by cycle in the order they end.
---@param station table
function SystemSim:advance(station)
    local now = self.now
    while true do
        for _, line in ipairs(station.lines) do startLine(station, line) end
        local first = nil
        for _, line in ipairs(station.lines) do
            if line.done and line.done <= now and (not first or line.done < first.done) then first = line end
        end
        if not first then break end
        station.at, first.done = first.done, nil
        first.ran = first.ran + first.recipe.duration
        for _, stack in ipairs(first.recipe.outputs) do
            local id = stack.item.id
            station.stock[id] = (station.stock[id] or 0) + stack.count * first.size
        end
        local income = (first.recipe.income or 0) * first.size
        station.credits = station.credits + income
        self.stats.income = self.stats.income + income
    end
    station.at = now
end

---The station's bids now, posted again when they are `repostS` old: item id -> what it buys at which price, and
---the delivery fee it pays a unit.
---@param station table
---@return table<integer, { quantity: number, price: number, fee: number }>
function SystemSim:bidsOf(station)
    if self.now - station.booked < self.config.repostS then return station.bids end
    self:advance(station)
    station.booked = self.now
    station.asks = {}
    station.market.balance = station.credits
    local bids, fees, feeCost = MarketRules.bids(MarketRules.Defaults, station.market)
    local scale = MarketRules.feeScale(MarketRules.Defaults, station.credits, feeCost)
    local posted = {}
    for _, bid in ipairs(bids) do
        local fee = fees[bid.itemId]
        posted[bid.itemId] = { quantity = bid.quantity, price = bid.price,
            fee = fee and math.floor(fee.fee * scale) or 0 }
    end
    station.bids = posted
    return posted
end

---What a station asks for an output now.
---@param station table
---@param itemId integer
---@return integer
function SystemSim:askOf(station, itemId)
    self:bidsOf(station)
    local ask = station.asks[itemId]
    if ask then return ask end
    local best = nil
    for _, other in ipairs(self.stations) do
        local bid = other ~= station and self:bidsOf(other)[itemId]
        if bid and (not best or bid.price > best) then best = bid.price end
    end
    local target = station.flows.outputs[itemId] * self.config.stockCycles
    ask = MarketRules.outputAsk(MarketRules.Defaults, station.lines, station.market.reference, itemId,
        (station.stock[itemId] or 0) / target, best)
    station.asks[itemId] = ask
    return ask
end

---Moves a market's price toward what its trades have paid.
---@param station table
---@param itemId integer
---@param price number
function SystemSim:traded(station, itemId, price)
    local config = self.config
    local average = station.history[itemId]
    average = average and average + (price - average) * config.historyAlpha or price
    station.history[itemId] = average
    local shift = station.shift[itemId] or StartPrices:of(itemId)
    station.shift[itemId] = shift + (average - shift) * config.shiftAlpha
end

-- Money ------------------------------------------------------------------------------------------------

---What an account earns, a second, averaged as `AccountManager:earningRate` does.
---@param account table
---@return number
function SystemSim:earningRate(account)
    return account.earning * math.exp(-(self.now - account.earnedAt) / self.config.earningsS)
end

---@param account table
---@param amount number
function SystemSim:earn(account, amount)
    account.earning = self:earningRate(account) + amount / self.config.earningsS
    account.earnedAt = self.now
    account.credits = account.credits + amount
end

---What a ship owes a station for a dock and a trade there, as far as its account holds it.
---@param ship table
---@param station table
---@param value number What was traded
---@param berthedS number
function SystemSim:charge(ship, station, value, berthedS)
    local config = self.config
    local own = ship.owner ~= nil and ship.owner == station.owner
    local tax = value * config.taxPercent / 100 * (own and 1 or config.foreignTaxFactor)
    local harbour = (config.dockingFee + config.berthPerHour * berthedS / HOUR)
        * (own and 1 or config.foreignHarbourFactor)
    local paid = math.min(math.max(0, ship.account.credits), tax + harbour)
    ship.account.credits = ship.account.credits - paid
    station.credits = station.credits + paid
end

-- Captains ---------------------------------------------------------------------------------------------

---What a station still wants of an item, what is on its way counted.
---@param station table
---@param itemId integer
---@return number open, table|nil bid
function SystemSim:openBid(station, itemId)
    local bid = self:bidsOf(station)[itemId]
    if not bid then return 0, nil end
    return bid.quantity - (station.inbound[itemId] or 0), bid
end

---@param field table
---@return number
function SystemSim:oreIn(field)
    if field.at < self.now then
        field.left = math.min(field.full, field.left + (self.now - field.at) * field.regrow)
        field.at = self.now
    end
    return field.left - field.inbound
end

---The best job for a ship, by profit a second (`JobPlanner`): selling what it carries, else a trade or a mining run.
---@param ship table
---@return table|nil job
function SystemSim:choose(ship)
    local config, stations = self.config, self.stations
    local here, dock = self.legs[ship.at], config.dockOverheadS
    local best, bestScore = nil, 0
    local function handling(mass) return ship.big and mass / config.berthRate or 0 end

    for id, held in pairs(ship.cargo) do
        for j, station in ipairs(stations) do
            local open, bid = self:openBid(station, id)
            local n = math.min(held, open)
            if n > 0 then
                local score = bid.price * n / (here[j] + dock + handling(n * self:massOf(id)))
                if score > bestScore or (score == bestScore and best and id < best.item) then
                    best, bestScore = { kind = "sale", item = id, quantity = n, to = j, fee = 0 }, score
                end
            end
        end
    end
    if best then return best end

    local free = ship.def.capacity
    for id, held in pairs(ship.cargo) do free = free - held * self:massOf(id) end
    local floor = ship.big and math.min(config.bulkMinMass, config.bulkFill * ship.def.capacity) or 0

    if not ship.def.miningLaser then
        for _, source in ipairs(self.sources) do
            local id, from = source.item, stations[source.station]
            self:bidsOf(from)
            local supply = (from.stock[id] or 0) - (from.promised[id] or 0)
            if supply > 0 then
                local ask, mass = nil, self:massOf(id)
                local room = math.floor(free / mass)
                for j, station in ipairs(stations) do
                    if j ~= source.station then
                        local open, bid = self:openBid(station, id)
                        if open > 0 then
                            ask = ask or self:askOf(from, id)
                            local n = math.min(supply, open, room, math.floor(ship.account.credits / ask))
                            local profit = (bid.price + bid.fee - ask) * n
                            if n > 0 and profit >= config.minProfit and (n * mass > floor or n >= room) then
                                local time = here[source.station] + self.legs[source.station][j] + 2 * dock
                                    + 2 * handling(n * mass)
                                local score = profit / math.max(1, time)
                                if score > bestScore then
                                    best = { kind = "trade", item = id, quantity = n, from = source.station, to = j,
                                        fee = bid.fee }
                                    bestScore = score
                                end
                            end
                        end
                    end
                end
            end
        end
    else
        local rate = config.miningRate * math.max(1, ship.def.lasers or 1)
        for k, field in ipairs(self.fields) do
            local id, left = field.item, self:oreIn(field)
            local most = math.min(left, math.floor(rate * config.miningRunS), math.floor(free / self:massOf(id)))
            for j, station in ipairs(stations) do
                local open, bid = self:openBid(station, id)
                if bid then
                    local fly = self.fieldLegs[ship.at][k] + self.fieldLegs[j][k]
                    -- The station uses some of its stock up on the way.
                    local uses = station.flows.rates[id] * (fly + config.miningRunS)
                    local n = math.min(most, math.floor(open + uses))
                    local value = (bid.price + bid.fee) * n
                    if n > 0 and value >= config.minProfit then
                        local score = value / (fly + n / rate + dock)
                        if score > bestScore then
                            best = { kind = "mine", item = id, quantity = n, field = k, to = j, fee = bid.fee,
                                mineS = n / rate }
                            bestScore = score
                        end
                    end
                end
            end
        end
    end
    return best
end

---Sends a ship on a job: what it will bring counts against what the next captains may take.
---@param ship table
---@param job table
function SystemSim:start(ship, job)
    ship.job = job
    local to = self.stations[job.to]
    to.inbound[job.item] = (to.inbound[job.item] or 0) + job.quantity
    if job.kind == "trade" then
        local from = self.stations[job.from]
        from.promised[job.item] = (from.promised[job.item] or 0) + job.quantity
        job.flown = self.legs[ship.at][job.from]
        job.step = "buy"
    elseif job.kind == "mine" then
        self.fields[job.field].inbound = self.fields[job.field].inbound + job.quantity
        job.flown = self.fieldLegs[ship.at][job.field] + job.mineS + self.fieldLegs[job.to][job.field]
        job.step = "sell"
    else
        job.flown = self.legs[ship.at][job.to]
        job.step = "sell"
    end
    ship.free = self.now + job.flown
end

---Takes back what a job had promised.
---@param job table
function SystemSim:release(job)
    local to = self.stations[job.to]
    to.inbound[job.item] = math.max(0, (to.inbound[job.item] or 0) - job.quantity)
    if job.step == "buy" then
        local from = self.stations[job.from]
        from.promised[job.item] = math.max(0, (from.promised[job.item] or 0) - job.quantity)
    end
    if job.kind == "mine" then
        self.fields[job.field].inbound = math.max(0, self.fields[job.field].inbound - job.quantity)
    end
end

---A ship at its job's source: it buys what is still there and it can still pay for, and flies on.
---@param ship table
---@param job table
function SystemSim:buy(ship, job)
    local from, id = self.stations[job.from], job.item
    self:bidsOf(from)
    local ask, account = self:askOf(from, id), ship.account
    self:release(job)
    ship.at = job.from
    local n = math.min(job.quantity, from.stock[id] or 0, math.floor(math.max(0, account.credits) / ask))
    self:charge(ship, from, ask * math.max(0, n), self.config.dockOverheadS)
    n = math.min(n, math.floor(account.credits / ask))
    if n <= 0 then
        ship.job = nil
        return self:think(ship)
    end
    account.credits = account.credits - ask * n
    from.credits = from.credits + ask * n
    from.stock[id] = from.stock[id] - n
    from.asks[id] = nil
    self.stats.bought = self.stats.bought + ask * n
    self:traded(from, id, ask)
    ship.cargo[id] = (ship.cargo[id] or 0) + n
    local to = self.stations[job.to]
    job.quantity, job.step = n, "sell"
    to.inbound[id] = (to.inbound[id] or 0) + n
    job.flown = self.legs[job.from][job.to]
    if ship.big then job.flown = job.flown + 2 * n * self:massOf(id) / self.config.berthRate end
    ship.free = self.now + job.flown
end

---A ship at its job's buyer: it sells what the station still takes and can pay for, and looks for its next job.
---@param ship table
---@param job table
function SystemSim:sell(ship, job)
    local to, id = self.stations[job.to], job.item
    self:release(job)
    if job.kind == "mine" then
        local field = self.fields[job.field]
        self:oreIn(field)
        local taken = math.min(job.quantity, field.left)
        field.left = field.left - taken
        ship.cargo[id] = (ship.cargo[id] or 0) + taken
        self.stats.mined[id] = (self.stats.mined[id] or 0) + taken
    end
    ship.at, ship.job = job.to, nil
    local bid = self:bidsOf(to)[id]
    local held = ship.cargo[id] or 0
    local price = bid and bid.price + math.min(job.fee, bid.fee) or 0
    local n = bid and math.floor(math.min(held, bid.quantity, math.max(0, to.credits) / price)) or 0
    if n > 0 then
        to.credits = to.credits - price * n
        self:earn(ship.account, price * n)
        to.stock[id] = (to.stock[id] or 0) + n
        bid.quantity = bid.quantity - n
        self:traded(to, id, bid.price)
        self.stats.sold = self.stats.sold + price * n
        self.stats.units[id] = (self.stats.units[id] or 0) + n
        if job.kind ~= "mine" then self.stats.trips = self.stats.trips + 1 end
    end
    ship.cargo[id] = held > n and held - n or nil
    self:charge(ship, to, price * n, self.config.dockOverheadS)
    self:think(ship)
end

---@param ship table
function SystemSim:think(ship)
    self.stats.plans = self.stats.plans + 1
    local job = self:choose(ship)
    if job then return self:start(ship, job) end
    ship.free = self.now + self.config.idleS
end

---Whether a ship is lost on a leg of so many seconds (`lossPerHour`).
---@param ship table
---@param seconds number
---@return boolean
function SystemSim:lostOn(ship, seconds)
    local rate = self.config.lossPerHour[ship.kind]
    return rate ~= nil and rate > 0 and self.rng:getUniform() < 1 - math.exp(-rate * seconds / HOUR)
end

-- Fleets -----------------------------------------------------------------------------------------------

---What the trades and the ore no ship has taken yet are worth, the best buyer of each, and the largest load of
---them in mass (`JobBoardSystem:unfilledValue`, `largestTradeLoad`).
---@return number trade, number mining, number load
function SystemSim:unfilled()
    local trade, mining, load = 0, 0, 0
    for _, source in ipairs(self.sources) do
        local id, from = source.item, self.stations[source.station]
        self:bidsOf(from)
        local supply = (from.stock[id] or 0) - (from.promised[id] or 0)
        local value = 0
        if supply > 0 then
            local ask = self:askOf(from, id)
            for j, station in ipairs(self.stations) do
                local open, bid = self:openBid(station, id)
                if j ~= source.station and open > 0 and bid.price + bid.fee > ask then
                    local n = math.min(supply, open)
                    value = math.max(value, n * (bid.price + bid.fee - ask))
                    load = math.max(load, n * self:massOf(id))
                end
            end
        end
        trade = trade + value
    end
    local ore = {}
    for _, field in ipairs(self.fields) do ore[field.item] = math.max(ore[field.item] or 0, self:oreIn(field)) end
    for _, station in ipairs(self.stations) do
        for id, left in pairs(ore) do
            local open, bid = self:openBid(station, id)
            -- One rock's worth is one offer.
            if open > 0 then mining = mining + math.min(open, left, self.config.rockQuantity) * bid.price end
        end
    end
    return trade, mining, load
end

---The first shipyard with a hull for a kind on hand.
---@param kind string
---@return table|nil yard, integer hull
function SystemSim:yardWith(kind)
    local hull = HullClasses:itemOf(kind)
    for _, station in ipairs(self.stations) do
        if station.kind == "Shipyard" then
            self:bidsOf(station)
            if (station.stock[hull] or 0) - (station.promised[hull] or 0) >= 1 then return station, hull end
        end
    end
    return nil, hull
end

---What a faction can pay for a ship: its account less `reservePerShip` for each of its working ships
---(`SpawnerSystem:shipMoneyOf`).
---@param index integer
---@return number
function SystemSim:shipMoneyOf(index)
    local working = 0
    for _, count in pairs(self.shipCount[index] or {}) do working = working + count end
    return math.max(0, self.accounts[index].credits - working * self.config.reservePerShip)
end

---A faction's stations pay it part of what they hold above their starting money
---(`SpawnerSystem:paySurplus`).
function SystemSim:paySurplus()
    local share = self.config.surplusPerMinute * self.config.fleetIntervalS / 60
    for _, station in ipairs(self.stations) do
        local account = station.owner and self.accounts[station.owner]
        local due = account and math.floor((station.credits - station.startCredits) * share) or 0
        if due >= 1 then station.credits, account.credits = station.credits - due, account.credits + due end
    end
end

---Buys a ship of a kind for a faction: a hull on hand at the shipyard, else (a light kind) one from outside.
---@param index integer
---@param kind string
---@param light boolean
---@return boolean
function SystemSim:buyShip(index, kind, light)
    local account = self.accounts[index]
    local yard, hull = self:yardWith(kind)
    if yard then
        local price = self:askOf(yard, hull)
        if self:shipMoneyOf(index) < price then return false end
        account.credits, yard.credits = account.credits - price, yard.credits + price
        yard.stock[hull] = yard.stock[hull] - 1
        yard.asks[hull] = nil
        self.stats.fromYard = self.stats.fromYard + 1
    else
        local price = self.config.shipCost * HullClasses:weightOf(kind)
        if self:shipMoneyOf(index) < price or (self.hasYard and not light) then return false end
        account.credits = account.credits - price
        self.stats.spentOutside = self.stats.spentOutside + price
        self.stats.imported = self.stats.imported + 1
    end
    self:addShip(kind, index)
    return true
end

---A faction's fighters: one on order at a time while it has fewer than it keeps, the price set aside meanwhile
---(the Fleet project, `ProjectMethods.BuildEach`).
---@param index integer The faction
---@param wanted integer
function SystemSim:orderFighters(index, wanted)
    local config, account = self.config, self.accounts[index]
    local order = account.order
    if order then
        local yard, hull = self:yardWith("Fighter")
        local price = yard and self:askOf(yard, hull) + config.fighterParts
        if not self.hasYard then price = config.shipCost + config.fighterParts end
        if price and order.escrow + self:shipMoneyOf(index) >= price then
            account.credits = account.credits + order.escrow - price
            if yard then
                yard.credits, yard.stock[hull] = yard.credits + price, yard.stock[hull] - 1
                yard.asks[hull] = nil
            else
                self.stats.spentOutside = self.stats.spentOutside + price
            end
            account.fighters, account.order = account.fighters + 1, nil
        elseif self.now >= order.until_ then
            account.credits, account.order = account.credits + order.escrow, nil
        end
    elseif account.fighters < wanted and self.now >= account.nextOrderAt then
        account.nextOrderAt = self.now + config.orderEveryS
        local escrow = math.min(self:shipMoneyOf(index), config.shipCost + config.fighterParts)
        account.credits = account.credits - escrow
        account.order = { escrow = escrow, until_ = self.now + config.orderGiveUpS }
    end
end

---The factions' round (`SpawnerSystem:upkeepFleets`): each pays its fighters, keeps as many as its earnings pay
---for or its unarmed ships need, and buys the ship the most valuable open work calls for.
function SystemSim:upkeepFleets()
    local config = self.config
    self:paySurplus()
    local trade, mining, load = self:unfilled()
    for index = 1, self.factionCount do
        local account = self.accounts[index]
        local fleet = self.shipCount[index] or {}
        local rate = config.lossPerHour.Fighter
        for _ = 1, rate and account.fighters or 0 do
            if self.rng:getUniform() < 1 - math.exp(-rate * config.fleetIntervalS / HOUR) then
                account.fighters, self.stats.lost = account.fighters - 1, self.stats.lost + 1
            end
        end
        local upkeep = math.min(math.max(0, account.credits),
            account.fighters * config.fighterUpkeepPerHour * config.fleetIntervalS / HOUR)
        account.credits = account.credits - upkeep
        self.stats.spentOutside = self.stats.spentOutside + upkeep
        local unarmed = 0
        for _, count in pairs(fleet) do unarmed = unarmed + count end
        local paid = math.floor(self:earningRate(account) * HOUR * config.defenseShare / config.fighterUpkeepPerHour)
        local guards = math.ceil(unarmed / config.unarmedPerFighter)
        self:orderFighters(index, math.min(config.maxPerKind, math.max(paid, guards)))

        local kind, best = nil, 1
        local tradeShare, miningShare = trade / config.tradeDemand, mining / config.miningDemand
        if tradeShare >= best and (fleet.Hauler or 0) < config.maxPerKind then kind, best = "Hauler", tradeShare end
        if miningShare >= best and (fleet.Miner or 0) < config.maxPerKind then kind = "Miner" end
        local big = nil
        if kind == "Hauler" and (fleet.Hauler or 0) >= config.bigAfterLight then
            for _, name in ipairs(config.bigKinds) do
                if load >= ShipKinds[name].capacity * config.bulkFill and (fleet[name] or 0) < config.maxBigPerKind then
                    big = name
                    break
                end
            end
        end
        if kind and ((big and self:buyShip(index, big, false)) or self:buyShip(index, kind, true)) then
            if kind == "Hauler" then trade = trade - config.tradeDemand else mining = mining - config.miningDemand end
        elseif kind then
            self.stats.broke = self.stats.broke + 1
        end
    end
end

-- Running ----------------------------------------------------------------------------------------------

---Lets time pass.
---@param seconds number
---@param sample fun(sim: SystemSim)|nil Called every `sampleS` of it
---@param sampleS number|nil
---@return SystemSim
function SystemSim:run(seconds, sample, sampleS)
    self.hasYard = false
    for _, station in ipairs(self.stations) do self.hasYard = self.hasYard or station.kind == "Shipyard" end
    local till = self.now + seconds
    local nextSample = sample and self.now + (sampleS or HOUR) or math.huge
    while true do
        local first = self.ships[1]
        local at = math.min(first and first.free or math.huge, self.nextFleetAt, nextSample)
        if at > till then break end
        self.now = math.max(self.now, at)
        if at == nextSample then
            sample(self)
            nextSample = nextSample + (sampleS or HOUR)
        elseif at == self.nextFleetAt then
            self:upkeepFleets()
            self.nextFleetAt = self.nextFleetAt + self.config.fleetIntervalS
        else
            local ship = self:pop()
            local job = ship.job
            if job and self:lostOn(ship, job.flown) then
                self:release(job)
                self:countShip(ship.owner, ship.kind, -1)
                self.stats.lost = self.stats.lost + 1
            else
                if not job then
                    self:think(ship)
                elseif job.step == "buy" then
                    self:buy(ship, job)
                else
                    self:sell(ship, job)
                end
                self:push(ship)
            end
        end
    end
    self.now = till
    for _, station in ipairs(self.stations) do self:advance(station) end
    return self
end

---How well stocked its stations are with each of the history's goods (`LiveMarket.fills`).
---@return table<integer, number>
function SystemSim:fills()
    local stations = {}
    for i, station in ipairs(self.stations) do
        stations[i] = { lines = station.lines, stock = station.market.stock }
    end
    return require("Shared.Strategy.LiveMarket").fills(stations, self.config.stockCycles, self.config.resupplyS)
end

---How the system stands: what the live economy's samples say of it (`EconomySampler`).
---@return SystemSimSummary
function SystemSim:summary()
    local out = { hours = self.now / HOUR, stationCredits = 0, treasury = 0, crews = 0, ships = {}, fighters = 0,
        running = 0, trips = self.stats.trips, mined = 0, lost = self.stats.lost }
    local ran, lines = 0, 0
    for _, station in ipairs(self.stations) do
        out.stationCredits = out.stationCredits + station.credits
        for _, line in ipairs(station.lines) do
            if not line.recipe.optional then ran, lines = ran + line.ran, lines + 1 end
        end
    end
    if self.now > 0 and lines > 0 then out.running = ran / lines / self.now end
    for i, account in ipairs(self.accounts) do
        if i <= self.factionCount then
            out.treasury = out.treasury + account.credits + (account.order and account.order.escrow or 0)
            out.fighters = out.fighters + account.fighters
        else
            out.crews = out.crews + account.credits
        end
    end
    for _, kinds in pairs(self.shipCount) do
        for kind, count in pairs(kinds) do out.ships[kind] = (out.ships[kind] or 0) + count end
    end
    for _, count in pairs(self.stats.mined) do out.mined = out.mined + count end
    return out
end

return SystemSim
