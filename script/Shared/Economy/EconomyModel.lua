local Items = require("Shared.Registries.Items")
local StartPrices = require("Shared.Economy.StartPrices")

-- Design: doc/script/economy-model.md

---@class EconomyModelLine
---@field recipe RecipeDefinition
---@field progress number Seconds into the cycle under way
---@field running boolean

---@class EconomyModelStation
---@field name string
---@field kind string
---@field owner string The key of its owner (`EconomyModelOwner`)
---@field credits number
---@field stock table<integer, number>
---@field lines EconomyModelLine[]
---@field ref table<integer, number> Item id -> its reference price here (the trades' shifting average)
---@field time { running: number, stocked: number, starved: number }

---@class EconomyModelOwner
---@field name string
---@field credits number
---@field haulers number
---@field miners number
---@field fighters number
---@field marauders boolean
---@field buys boolean Whether it buys ships for the work left undone (a faction with stations)

---A coarse, data-only model of a star system's economy, for runs of centuries: the same stations,
---recipes, stocks, credits and fleets as the game's (`fromGame`), stepped in whole simulated seconds
---to days (`step`) instead of flown. Production runs its recipes' cycles in bulk; prices follow the
---market makers' rules (a bid over the reference while an input is short, an ask under it while an
---output gluts, never under the inputs' cost); haulers are a flow of trips (`tripS` each) along the
---routes that pay best, miners a flow of runs (`mineRunS`) from the ore fields; marauders take
---`raidShare` of cargo for each of their ships against the fighters; ships wear out after
---`shipLifeS`, and a faction buys a ship of a kind from a shipyard's hulls when that kind's work goes
---undone (a fighter for every three unarmed ships; marauders a raider while prey outnumbers them);
---colonies' income is the money that comes in. `report` sums it up.
---@class EconomyModel
local EconomyModel = Class("EconomyModel", function(self, seed)
    -- Its chance (trip times, raids, when factions look at their fleets): seeded, so a run repeats.
    self.rng = RNG.Create(seed or 1)
    -- How much a pass's trips, runs and raids vary, a share either way.
    self.jitter = 0.2
    -- A hauler's trip and a miner's run (mining, flight and docking), simulated seconds, calibrated
    -- against the flown economy; what a hauler carries by mass, and a miner's load a run, in units.
    self.tripS = 120
    self.mineRunS = 300
    -- Geography: a trip's time is the average trip's (`tripS`) scaled by its legs. Its docking takes
    -- `dockS` at each end and the flight `meanLegS` for the stations' average distance apart, more or
    -- less in proportion; a mining run's flight to its station likewise.
    self.dockS = 40
    self.meanLegS = 80
    self.haulerMass = 600
    self.mineLoad = 50
    -- The market makers' stock targets and price factors (as `MarketMakerSystem`).
    self.stockCycles = 8
    self.resupplyS = 240
    self.outputCapCycles = 16
    self.bidEmpty, self.bidFull = 1.5, 0.8
    self.askEmpty, self.askGlut = 1.3, 0.75
    self.minRef, self.maxRef = 0.25, 4
    self.bidBudgetShare = 0.8
    -- An output's ask is at least this multiple of its inputs' cost (0: no floor), as the game's.
    self.costFloor = 1
    -- What a trader pays a station: a tax on each trade there (percent of its value) and a fee a dock.
    self.taxPercent = 2
    self.dockingFee = 25
    -- Freight: an input below this share of its target pays a fee a unit delivered on top of its
    -- bid, a share of the bid that grows as the stock empties (as `MarketMakerSystem`'s).
    self.freightBelow = 0.25
    self.freightFeeShare = 0.08
    -- A trade clears between the trader's price and the station's: half the traders' slack (as
    -- `EconomyAgentSystem.priceSlack`) off a bid, on an ask.
    self.clearShare = 0.05
    -- A step longer than this is run as passes of it: short (two minutes), so a station's lines run
    -- on what comes in as the game's do; a thousand years take about an hour.
    self.passS = 120
    -- How fast a market's reference drifts back to the item's start price (as the game's pull).
    self.revertS = 4 * 3600
    -- A faction looks at its fleets this often, and buys a ship at most each time (as the game's).
    self.fleetIntervalS = 30
    self.untilFleet = 0
    -- How fast a market's reference follows its trades (a share of the gap per unit traded, at most 1).
    self.refPull = 0.002
    -- The cargo marauders take per trip, a share for each of their ships over the defenders' fighters.
    self.raidShare = 0.04
    -- What a ship's hull is bought for when no shipyard sells one; ships' life; fighters' upkeep.
    self.shipCost = 15000
    self.shipLifeS = 20 * 365 * 86400
    self.fighterUpkeepPerS = 1500 / 3600
    -- A faction buys a ship when it holds this many times its price; at most this many of a kind.
    self.buyReserve = 1
    -- Fighters lost in fights, a share of each side's an hour while both sides have some (the flown
    -- economy loses about one fighter in ten an hour).
    self.fighterLossPerS = 0.1 / 3600
    -- What a working ship pays the stations' harbours an hour, berth rent and docking beyond its
    -- trips' (calibrated: the flown economy's factions pay about 5k an hour for 15 ships).
    self.harbourPerShipS = 300 / 3600
    self.maxFleetPerKind = 8
    ---@type EconomyModelStation[]
    self.stations = {}
    ---@type table<string, EconomyModelOwner>
    self.owners = {}
    ---@type table<integer, { amount: number, max: number, regrow: number }>
    self.fields = {}
    ---@type EconomyModelOwner[]
    self.ownerList = {}
    ---@type { itemId: integer, field: table }[]
    self.fieldList = {}
    self.time = 0
    self.stats = { trips = 0, runs = 0, traded = 0, income = 0, loot = 0, bought = 0, retired = 0 }
    -- The paying work of each kind left undone for want of ships at the last pass (what all the routes
    -- or runs not served would have paid, as the job board's `unfilledValue`), and what a faction
    -- needs left undone to buy a ship for it (as the spawner's `fleetDemand`).
    self.unfilled = { haulers = 0, miners = 0 }
    self.fleetDemand = 1500
end)

---@param itemId integer
---@return number
local function massOf(itemId)
    local definition = Items:getDefinition(itemId)
    return definition and definition.mass or 1
end

---Adds a station.
---@param spec { name: string, kind: string, owner: string, credits: number, stock: table<integer, number>, recipes: RecipeDefinition[], capCycles: number|nil, position: { x: number, y: number, z: number }|nil }
function EconomyModel:addStation(spec)
    local lines = {}
    for i, recipe in ipairs(spec.recipes) do lines[i] = { recipe = recipe, progress = 0, running = false } end
    local stock = {}
    for itemId, n in pairs(spec.stock or {}) do stock[itemId] = n end
    self.stations[#self.stations + 1] = { name = spec.name, kind = spec.kind, owner = spec.owner, credits = spec.credits,
        stock = stock, lines = lines, ref = {}, refIds = {}, time = { running = 0, stocked = 0, starved = 0 },
        capCycles = spec.capCycles or self.outputCapCycles, position = spec.position }
end

---Adds an owner of ships (a faction's leader, the marauders, the independents).
---@param key string
---@param spec { name: string, credits: number, haulers: number|nil, miners: number|nil, fighters: number|nil, marauders: boolean|nil, buys: boolean|nil }
function EconomyModel:addOwner(key, spec)
    self.owners[key] = { name = spec.name, credits = spec.credits, haulers = spec.haulers or 0, miners = spec.miners or 0,
        fighters = spec.fighters or 0, marauders = spec.marauders or false, buys = spec.buys or false }
    -- The owners in a list too, for the step's loops (LuaJIT compiles `ipairs`, not `pairs`).
    self.ownerList[#self.ownerList + 1] = self.owners[key]
end

---Adds ore to the fields: what they hold, at most, and grow back a second.
---@param itemId integer
---@param amount number
---@param regrow number
---@param position { x: number, y: number, z: number }|nil Where the ore is (the fields' centre, by amount)
function EconomyModel:addOre(itemId, amount, regrow, position)
    local field = self.fields[itemId]
    if not field then
        field = { amount = 0, max = 0, regrow = 0 }
        self.fields[itemId] = field
        self.fieldList[#self.fieldList + 1] = { itemId = itemId, field = field }
    end
    if position then
        local w = field.max > 0 and field.max / (field.max + amount) or 0
        local at = field.position or position
        field.position = { x = at.x * w + position.x * (1 - w), y = at.y * w + position.y * (1 - w), z = at.z * w + position.z * (1 - w) }
    end
    field.amount, field.max, field.regrow = field.amount + amount, field.max + amount, field.regrow + regrow
end

---What a station's lines use and make of each item a cycle, and a second.
---@param station EconomyModelStation
---@return table<integer, number> inputs, table<integer, number> outputs, table<integer, number> inputRates
local function flows(station)
    if station.flows then return station.flows[1], station.flows[2], station.flows[3] end
    local inputs, outputs, rates = {}, {}, {}
    for _, line in ipairs(station.lines) do
        for _, s in ipairs(line.recipe.inputs) do
            inputs[s.item.id] = (inputs[s.item.id] or 0) + s.count
            rates[s.item.id] = (rates[s.item.id] or 0) + s.count / line.recipe.duration
        end
        for _, s in ipairs(line.recipe.outputs) do outputs[s.item.id] = (outputs[s.item.id] or 0) + s.count end
    end
    station.flows = { inputs, outputs, rates }
    -- The ids in lists too, sorted, for the step's loops.
    station.inputIds, station.outputIds = {}, {}
    for itemId in pairs(inputs) do station.inputIds[#station.inputIds + 1] = itemId end
    for itemId in pairs(outputs) do station.outputIds[#station.outputIds + 1] = itemId end
    table.sort(station.inputIds)
    table.sort(station.outputIds)
    return inputs, outputs, rates
end

---@param station EconomyModelStation
---@param itemId integer
---@return number
function EconomyModel:refOf(station, itemId)
    local start = StartPrices:of(itemId)
    local ref = station.ref[itemId] or start
    return math.max(start * self.minRef, math.min(start * self.maxRef, ref))
end

---The station's stock target of an input; nil for an item it doesn't use.
---@param station EconomyModelStation
---@param itemId integer
---@return number|nil
function EconomyModel:targetOf(station, itemId)
    local cached = station.targets and station.targets[itemId]
    if cached ~= nil then return cached or nil end
    local inputs, _, rates = flows(station)
    local target = inputs[itemId] and math.max(inputs[itemId] * self.stockCycles, rates[itemId] * self.resupplyS) or false
    station.targets = station.targets or {}
    station.targets[itemId] = target
    return target or nil
end

---The most of an output the station makes before its lines idle: its cap's cycles' worth (as the
---game's `ProductionComponent` stock cap).
---@param station EconomyModelStation
---@param itemId integer
---@return number
function EconomyModel:capOf(station, itemId)
    local _, outputs = flows(station)
    return outputs[itemId] * station.capCycles
end

---What the station bids for an input now (nil: it wants none), and how many.
---@param station EconomyModelStation
---@param itemId integer
---@return number|nil price, number quantity
function EconomyModel:bid(station, itemId)
    local target = self:targetOf(station, itemId)
    local stock = station.stock[itemId] or 0
    if not target or stock >= target then return nil, 0 end
    local fill = stock / target
    local price = math.max(1, self:refOf(station, itemId) * (self.bidEmpty + (self.bidFull - self.bidEmpty) * fill))
    return price, target - stock
end

---What the station asks for an output it holds (nil: it sells none), never under its inputs' cost.
---@param station EconomyModelStation
---@param itemId integer
---@return number|nil price, number quantity
function EconomyModel:ask(station, itemId)
    local inputs, outputs = flows(station)
    local stock = station.stock[itemId] or 0
    if not outputs[itemId] or inputs[itemId] or stock < 1 then return nil, 0 end
    local fill = stock / (self:capOf(station, itemId) * self.stockCycles / station.capCycles)
    local t = math.min(1, fill / 2)
    local price = self:refOf(station, itemId) * (self.askEmpty + (self.askGlut - self.askEmpty) * t)
    -- The inputs' cost of a unit, by its cheapest line (the lines that make it, found once).
    station.makers = station.makers or {}
    local makers = station.makers[itemId]
    if not makers then
        makers = {}
        for _, line in ipairs(station.lines) do
            local made, units = 0, 0
            for _, s in ipairs(line.recipe.outputs) do
                units = units + s.count
                if s.item.id == itemId then made = made + s.count end
            end
            if made > 0 and #line.recipe.inputs > 0 then makers[#makers + 1] = { inputs = line.recipe.inputs, units = units } end
        end
        station.makers[itemId] = makers
    end
    local cost = nil
    for _, maker in ipairs(makers) do
        local sum = 0
        for _, s in ipairs(maker.inputs) do sum = sum + self:refOf(station, s.item.id) * s.count end
        cost = math.min(cost or math.huge, sum / maker.units)
    end
    return math.max(price, (cost or 0) * self.costFloor), stock
end

---Moves a market's reference toward a trade's price.
---@param station EconomyModelStation
---@param itemId integer
---@param price number
---@param quantity number
function EconomyModel:pull(station, itemId, price, quantity)
    local ref = self:refOf(station, itemId)
    if not station.ref[itemId] then station.refIds[#station.refIds + 1] = itemId end
    station.ref[itemId] = ref + (price - ref) * math.min(1, quantity * self.refPull)
end

---Runs the station's lines for `dt`: whole cycles as far as time, inputs and its output cap allow.
---@param station EconomyModelStation
---@param dt number
function EconomyModel:produce(station, dt)
    local _, outputs = flows(station)
    for _, line in ipairs(station.lines) do
        local recipe = line.recipe
        -- Idle while every output it makes is stocked up (nobody is buying).
        local stocked = #recipe.outputs > 0
        for _, s in ipairs(recipe.outputs) do
            if (station.stock[s.item.id] or 0) < self:capOf(station, s.item.id) then stocked = false end
        end
        if stocked and not line.running then
            station.time.stocked = station.time.stocked + dt
        else
            -- The time it has: what the cycle under way has done and `dt`. It finishes as many cycles
            -- as that time, its inputs (the cycle under way has taken its own) and its room allow.
            local banked = (line.running and line.progress or 0) + dt
            local byTime = math.floor(banked / recipe.duration)
            local byInputs = math.huge
            for _, s in ipairs(recipe.inputs) do byInputs = math.min(byInputs, math.floor((station.stock[s.item.id] or 0) / s.count)) end
            local held = line.running and 1 or 0
            local n = math.min(byTime, byInputs + held)
            for _, s in ipairs(recipe.outputs) do
                local room = self:capOf(station, s.item.id) * 1.5 - (station.stock[s.item.id] or 0)
                n = math.min(n, math.max(0, math.floor(room / s.count)))
            end
            local fresh = math.max(0, n - held)
            for _, s in ipairs(recipe.inputs) do station.stock[s.item.id] = (station.stock[s.item.id] or 0) - s.count * fresh end
            for _, s in ipairs(recipe.outputs) do station.stock[s.item.id] = (station.stock[s.item.id] or 0) + s.count * n end
            if recipe.income and n > 0 then
                station.credits = station.credits + recipe.income * n
                self.stats.income = self.stats.income + recipe.income * n
            end
            local ran = math.min(dt, n * recipe.duration)
            -- What is left of the time goes into the next cycle when its inputs are there.
            local rest = banked - n * recipe.duration
            local canStart = n == byTime
            if canStart and n >= held then
                for _, s in ipairs(recipe.inputs) do
                    if (station.stock[s.item.id] or 0) < s.count then canStart = false end
                end
            end
            if canStart and rest > 0 then
                if not (line.running and n == 0) then
                    for _, s in ipairs(recipe.inputs) do station.stock[s.item.id] = (station.stock[s.item.id] or 0) - s.count end
                end
                line.running, line.progress = true, rest
                ran = dt
            else
                line.running, line.progress = false, 0
            end
            station.time.running = station.time.running + ran
            station.time.starved = station.time.starved + (dt - ran)
        end
    end
end

---Every owner that runs ships of a kind, with its share of them.
---@param field string "haulers" or "miners"
---@return { owner: EconomyModelOwner, share: number }[], number total
function EconomyModel:fleetOf(field)
    local list, total = {}, 0
    for _, owner in ipairs(self.ownerList) do
        if not owner.marauders and owner[field] > 0 then total = total + owner[field] end
    end
    for _, owner in ipairs(self.ownerList) do
        if not owner.marauders and owner[field] > 0 then list[#list + 1] = { owner = owner, share = owner[field] / total } end
    end
    return list, total
end

---The share of cargo marauders take on a trip.
---@return number
function EconomyModel:raidLoss()
    local raiders, fighters = 0, 0
    for _, owner in ipairs(self.ownerList) do
        if owner.marauders then raiders = raiders + owner.fighters else fighters = fighters + owner.fighters end
    end
    return math.min(0.5, self.raidShare * raiders / (1 + fighters))
end

---Pays the owners their shares of a trade's margin; the marauders' cut is fenced for half its value.
---@param list { owner: EconomyModelOwner, share: number }[]
---@param amount number
local function payOwners(list, amount)
    for _, entry in ipairs(list) do entry.owner.credits = entry.owner.credits + amount * entry.share end
end

---@param loot number Value taken
function EconomyModel:fence(loot)
    for _, owner in ipairs(self.ownerList) do
        if owner.marauders then
            owner.credits = owner.credits + loot * 0.5
            self.stats.loot = self.stats.loot + loot * 0.5
            return
        end
    end
end

---@param a { x: number, y: number, z: number }|nil
---@param b { x: number, y: number, z: number }|nil
---@return number|nil
local function distance(a, b)
    if not a or not b then return nil end
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---The stations' average distance apart (once).
---@return number
function EconomyModel:meanDistance()
    if self.meanDist then return self.meanDist end
    local sum, n = 0, 0
    for i, a in ipairs(self.stations) do
        for j = i + 1, #self.stations do
            local d = distance(a.position, self.stations[j].position)
            if d then sum, n = sum + d, n + 1 end
        end
    end
    self.meanDist = n > 0 and sum / n or 1
    return self.meanDist
end

---A trip from one station to another in average trips (`tripS`): its docking and its legs, the
---flight in proportion to the distance (the average trip's legs are `meanLegS` each). 1 without
---positions.
---@param from EconomyModelStation
---@param to EconomyModelStation
---@return number
function EconomyModel:tripsFor(from, to)
    self.tripCache = self.tripCache or {}
    local row = self.tripCache[from]
    if not row then
        row = {}
        self.tripCache[from] = row
    end
    if row[to] then return row[to] end
    local d = distance(from.position, to.position)
    local factor = 1
    if d then
        local legS = self.meanLegS * d / self:meanDistance()
        factor = math.max(0.25, (2 * self.dockS + 2 * legS) / (2 * self.dockS + 2 * self.meanLegS))
    end
    row[to] = factor
    return factor
end

---A mining run from a field to a station in average runs (`mineRunS`): its mining and docking, and
---its flight there and back in proportion to the distance. 1 without positions.
---@param field table
---@param to EconomyModelStation
---@return number
function EconomyModel:runsFor(field, to)
    self.tripCache = self.tripCache or {}
    local row = self.tripCache[field]
    if not row then
        row = {}
        self.tripCache[field] = row
    end
    if row[to] then return row[to] end
    local d = distance(field.position, to.position)
    local factor = 1
    if d then
        local legS = self.meanLegS * d / self:meanDistance()
        local fixed = math.max(0, self.mineRunS - 2 * self.meanLegS)
        factor = math.max(0.25, (fixed + 2 * legS) / self.mineRunS)
    end
    row[to] = factor
    return factor
end

---The asks and bids on every market now: what can be bought where, and what is wanted where.
---@return table[] asks, table<integer, table[]> bids Item id -> its bids
function EconomyModel:book()
    local asks, bids = {}, {}
    for _, station in ipairs(self.stations) do
        flows(station)
        for _, itemId in ipairs(station.outputIds) do
            local price, q = self:ask(station, itemId)
            if price then asks[#asks + 1] = { station = station, itemId = itemId, price = price, q = q } end
        end
        for _, itemId in ipairs(station.inputIds) do
            local price, q = self:bid(station, itemId)
            if price then
                local fill = (station.stock[itemId] or 0) / self:targetOf(station, itemId)
                local fee = fill < self.freightBelow and price * self.freightFeeShare * (1 - fill / self.freightBelow) or 0
                q = math.min(q, station.credits * self.bidBudgetShare / (price + fee))
                if q >= 1 then
                    bids[itemId] = bids[itemId] or {}
                    table.insert(bids[itemId], { station = station, itemId = itemId, price = price, fee = fee, q = q })
                end
            end
        end
    end
    return asks, bids
end

---The haulers' trips for `dt`: the best paying routes first, whole loads, as many as the trips allow.
---@param dt number
---@param asks table[]
---@param bids table<integer, table[]>
function EconomyModel:haul(dt, asks, bids)
    local fleet, haulers = self:fleetOf("haulers")
    self.tripCarry = (self.tripCarry or 0) + haulers * dt / self.tripS * (1 + self.jitter * (2 * self.rng:getUniform() - 1))
    local loss = self:raidLoss()
    for _ = 1, 64 do
        local best = nil
        for _, a in ipairs(asks) do
            if a.q >= 1 then
                for _, b in ipairs(bids[a.itemId] or {}) do
                    if b.station ~= a.station and b.q >= 1 and b.price + b.fee > a.price then
                        local load = math.max(1, math.floor(self.haulerMass / massOf(a.itemId)))
                        local per = self:tripsFor(a.station, b.station)
                        local q = math.min(a.q, b.q, load * math.max(1, math.floor(self.tripCarry / per)))
                        local value = (b.price + b.fee - a.price) * q
                        -- What it pays for the time it takes, as the captains weigh it.
                        local rate = value / (math.ceil(q / load) * per)
                        if not best or rate > best.rate then
                            best = { a = a, b = b, q = math.floor(q), load = load, value = value, rate = rate, per = per }
                        end
                    end
                end
            end
        end
        if not best or best.q < 1 then break end
        if self.tripCarry < 1 then break end
        local a, b, q = best.a, best.b, best.q
        local buyAt, sellAt = a.price * (1 + self.clearShare), b.price * (1 - self.clearShare) + b.fee
        local trips = math.ceil(q / best.load)
        local time = trips * best.per
        local delivered = q * (1 - loss * (1 + self.jitter * (2 * self.rng:getUniform() - 1)))
        local from, to, itemId = a.station, b.station, a.itemId
        from.stock[itemId] = (from.stock[itemId] or 0) - q
        to.stock[itemId] = (to.stock[itemId] or 0) + delivered
        -- The trader's taxes and docking fees go to the two stations.
        local fromTax = buyAt * q * self.taxPercent / 100 + self.dockingFee * trips
        local toTax = sellAt * delivered * self.taxPercent / 100 + self.dockingFee * trips
        from.credits = from.credits + buyAt * q + fromTax
        to.credits = to.credits - sellAt * delivered + toTax
        payOwners(fleet, sellAt * delivered - buyAt * q - fromTax - toTax)
        self:fence(buyAt * (q - delivered))
        self:pull(from, itemId, buyAt, q)
        self:pull(to, itemId, sellAt - b.fee, delivered)
        a.q, b.q = a.q - q, b.q - q
        self.tripCarry = self.tripCarry - time
        self.stats.trips, self.stats.traded = self.stats.trips + trips, self.stats.traded + sellAt * delivered
    end
    -- What the routes left would have paid: each source's best, as the job board counts it.
    local unfilled = 0
    for _, a in ipairs(asks) do
        local best = 0
        for _, b in ipairs(bids[a.itemId] or {}) do
            if b.station ~= a.station and b.price + b.fee > a.price then
                best = math.max(best, (b.price + b.fee - a.price) * math.min(a.q, b.q))
            end
        end
        unfilled = unfilled + best
    end
    self.unfilled.haulers = unfilled
    -- Trips with nothing worth carrying are lost, not saved up.
    self.tripCarry = math.min(self.tripCarry, math.max(haulers, 1))
end

---The miners' runs for `dt`: ore from the fields to the station that bids best for it.
---@param dt number
---@param bids table<integer, table[]>
function EconomyModel:mine(dt, bids)
    local fleet, miners = self:fleetOf("miners")
    for _, entry in ipairs(self.fieldList) do
        local field = entry.field
        field.amount = math.min(field.max, field.amount + field.regrow * dt)
    end
    self.runCarry = (self.runCarry or 0) + miners * dt / self.mineRunS * (1 + self.jitter * (2 * self.rng:getUniform() - 1))
    for _ = 1, 32 do
        local best = nil
        for _, entry in ipairs(self.fieldList) do
            local itemId, field = entry.itemId, entry.field
            for _, b in ipairs(bids[itemId] or {}) do
                local per = self:runsFor(field, b.station)
                local q = math.min(field.amount, b.q, self.mineLoad * math.max(1, math.floor(self.runCarry / per)))
                local rate = b.price * q / (math.ceil(q / self.mineLoad) * per)
                if q >= 1 and (not best or rate > best.rate) then
                    best = { b = b, itemId = itemId, q = math.floor(q), field = field, rate = rate, per = per }
                end
            end
        end
        if not best then break end
        if self.runCarry < 1 then break end
        local b, q = best.b, best.q
        best.field.amount = best.field.amount - q
        b.station.stock[best.itemId] = (b.station.stock[best.itemId] or 0) + q
        local runs = math.ceil(q / self.mineLoad)
        local runTime = runs * best.per
        local price = b.price * (1 - self.clearShare) + b.fee
        local tax = price * q * self.taxPercent / 100 + self.dockingFee * runs
        b.station.credits = b.station.credits - price * q + tax
        payOwners(fleet, price * q - tax)
        self:pull(b.station, best.itemId, price - b.fee, q)
        b.q = b.q - q
        self.runCarry = self.runCarry - runTime
        self.stats.runs = self.stats.runs + runs
    end
    local unfilled = 0
    for _, entry in ipairs(self.fieldList) do
        local best = 0
        for _, b in ipairs(bids[entry.itemId] or {}) do best = math.max(best, b.price * math.min(entry.field.amount, b.q)) end
        unfilled = unfilled + best
    end
    self.unfilled.miners = unfilled
    self.runCarry = math.min(self.runCarry, math.max(miners, 1))
end

---The ships' wear, the fighters' upkeep and the factions' purchases for `dt`.
---@param dt number
function EconomyModel:fleets(dt)
    local hullId = Items.Constructs["ShipHull,Solo"].id
    self.untilFleet = self.untilFleet - dt
    local buying = self.untilFleet <= 0
    if buying then self.untilFleet = self.fleetIntervalS * (1 + self.jitter * (2 * self.rng:getUniform() - 1)) end
    -- Fighters lost in fights, while marauders and defenders both have some.
    local raiders, defenders = 0, 0
    for _, owner in ipairs(self.ownerList) do
        if owner.marauders then raiders = raiders + owner.fighters else defenders = defenders + owner.fighters end
    end
    local fighting = raiders > 0 and defenders > 0
    for _, owner in ipairs(self.ownerList) do
        if fighting then
            local lost = math.min(owner.fighters, owner.fighters * self.fighterLossPerS * dt)
            owner.fighters = owner.fighters - lost
            self.stats.retired = self.stats.retired + lost
        end
        -- Ships wear out over their life (as a share of the fleet: the model's fleets are averages).
        for _, field in ipairs({ "haulers", "miners", "fighters" }) do
            local retired = owner[field] * dt / self.shipLifeS
            owner[field] = owner[field] - retired
            self.stats.retired = self.stats.retired + retired
        end
        if not owner.marauders then
            local upkeep = math.min(owner.credits, owner.fighters * self.fighterUpkeepPerS * dt)
            owner.credits = owner.credits - upkeep
            -- Berth rent for its haulers and miners' waits in port, to the stations alike.
            local rent = math.min(owner.credits, (owner.haulers + owner.miners + owner.fighters) * self.harbourPerShipS * dt)
            owner.credits = owner.credits - rent
            for _, station in ipairs(self.stations) do station.credits = station.credits + rent / #self.stations end
        end
        -- A ship when the treasury holds `buyReserve` of its price: a hull from a shipyard that holds one.
        local yard, price = nil, self.shipCost
        if buying and not owner.marauders then
            for _, station in ipairs(self.stations) do
                local ask = (station.stock[hullId] or 0) >= 1 and self:ask(station, hullId)
                if ask and (not yard or ask < price) then yard, price = station, ask end
            end
        end
        if owner.marauders then yard, price = nil, self.shipCost * 0.25 end
        if buying and owner.credits >= self.buyReserve * price then
            local kind = nil
            if owner.marauders then
                local prey = 0
                for _, other in ipairs(self.ownerList) do
                    if not other.marauders then prey = prey + other.haulers + other.miners end
                end
                if prey >= 2 * (owner.fighters + 1) then kind = "fighters" end
            elseif not owner.buys then
                kind = nil
            elseif owner.fighters + 1 <= math.ceil((owner.haulers + owner.miners) / 3) then
                kind = "fighters"
            elseif self.unfilled.haulers >= self.fleetDemand and self.unfilled.haulers >= self.unfilled.miners then
                kind = "haulers"
            elseif self.unfilled.miners >= self.fleetDemand then
                kind = "miners"
            end
            if kind and owner[kind] >= self.maxFleetPerKind then kind = nil end
            if kind and (yard or owner.marauders) then
                owner.credits = owner.credits - price
                if yard then
                    yard.stock[hullId] = yard.stock[hullId] - 1
                    yard.credits = yard.credits + price
                end
                owner[kind] = owner[kind] + 1
                self.stats.bought = self.stats.bought + 1
            end
        end
    end
end

---Steps the model `dt` simulated seconds, in passes of at most `passS`.
---@param dt number
function EconomyModel:step(dt)
    local passes = math.max(1, math.ceil(dt / self.passS))
    local pass = dt / passes
    local revert = math.min(1, pass / self.revertS)
    for _ = 1, passes do
        for _, station in ipairs(self.stations) do
            self:produce(station, pass)
            -- The references drift back toward the start prices.
            for _, itemId in ipairs(station.refIds) do
                local ref = station.ref[itemId]
                station.ref[itemId] = ref + (StartPrices:of(itemId) - ref) * revert
            end
        end
        local asks, bids = self:book()
        self:mine(pass, bids)
        self:haul(pass, asks, bids)
        self:fleets(pass)
        self.time = self.time + pass
    end
end

---Each station's market now, a line a station: its credits, and per item its stock, the bid
---(an input it is short of) or the ask (an output it holds).
---@return string[]
function EconomyModel:markets()
    local lines = {}
    for _, station in ipairs(self.stations) do
        local inputs, outputs = flows(station)
        local parts = {}
        for itemId in pairs(inputs) do
            local bid = self:bid(station, itemId)
            parts[#parts + 1] = string.format("in %s %.0f/%.0f bid %s", Items:getDefinition(itemId).name, station.stock[itemId] or 0,
                self:targetOf(station, itemId), bid and string.format("%.0f", bid) or "-")
        end
        for itemId in pairs(outputs) do
            local ask = self:ask(station, itemId)
            parts[#parts + 1] = string.format("out %s %.0f ask %s", Items:getDefinition(itemId).name, station.stock[itemId] or 0,
                ask and string.format("%.0f", ask) or "-")
        end
        table.sort(parts)
        local t = station.time
        local all = t.running + t.stocked + t.starved
        local uptime = all > 0 and string.format(", up %.0f%% (stocked %.0f%%, starved %.0f%%)", 100 * t.running / all,
            100 * t.stocked / all, 100 * t.starved / all) or ""
        lines[#lines + 1] = string.format("%s %.0f cr%s: %s", station.name, station.credits, uptime, table.concat(parts, "; "))
    end
    local owners = {}
    for _, owner in ipairs(self.ownerList) do
        owners[#owners + 1] = string.format("%s %.0f cr, %.1f haulers, %.1f miners, %.1f fighters", owner.name, owner.credits,
            owner.haulers, owner.miners, owner.fighters)
    end
    table.sort(owners)
    for _, line in ipairs(owners) do lines[#lines + 1] = line end
    return lines
end

---The model's state in a line: its time, trips and runs, credits, fleets, prices and how the
---stations fare (their uptime, and the ones broke or starved).
---@return string line, table numbers time, trips, runs, traded, income, loot, stationCredits, owners,
---ships, prices, uptime (percent), broke, starved
function EconomyModel:report()
    local stationCredits, broke, uptime, starved = 0, 0, 0, {}
    local producers = 0
    for _, station in ipairs(self.stations) do
        stationCredits = stationCredits + station.credits
        if station.credits < 100 then broke = broke + 1 end
        local t = station.time
        local all = t.running + t.stocked + t.starved
        if #station.lines > 0 and all > 0 then
            producers = producers + 1
            uptime = uptime + t.running / all
            if t.starved / all > 0.9 then starved[#starved + 1] = station.name end
        end
        station.time = { running = 0, stocked = 0, starved = 0 }
    end
    local owners, ships = 0, 0
    for _, owner in ipairs(self.ownerList) do
        owners = owners + owner.credits
        ships = ships + owner.haulers + owner.miners + owner.fighters
    end
    local priceSum, priceCount = 0, 0
    for _, station in ipairs(self.stations) do
        for itemId in pairs(station.ref) do
            priceSum, priceCount = priceSum + self:refOf(station, itemId) / StartPrices:of(itemId), priceCount + 1
        end
    end
    local s = self.stats
    local line = string.format(
        "year %.1f: trips %d, runs %d, traded %.0f, income %.0f, loot %.0f | credits stations %.0f, owners %.0f | ships %.1f (bought %d, retired %.1f) | prices x%.2f | uptime %.0f%%, broke %d%s",
        self.time / (365 * 86400), s.trips, s.runs, s.traded, s.income, s.loot, stationCredits, owners, ships, s.bought,
        s.retired, priceCount > 0 and priceSum / priceCount or 1, producers > 0 and 100 * uptime / producers or 0, broke,
        #starved > 0 and (", starved: " .. table.concat(starved, ", ")) or "")
    local numbers = { time = self.time, trips = s.trips, runs = s.runs, traded = s.traded, income = s.income, loot = s.loot,
        stationCredits = stationCredits, owners = owners, ships = ships, prices = priceCount > 0 and priceSum / priceCount or 1,
        uptime = producers > 0 and 100 * uptime / producers or 0, broke = broke, starved = #starved }
    self.stats = { trips = 0, runs = 0, traded = 0, income = 0, loot = 0, bought = 0, retired = 0 }
    return line, numbers
end

return EconomyModel
