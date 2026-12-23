local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")

--- Logistics staff at the player's own stations (doc/logistics-automation.md).
---
--- Phase 1: Foremen. Once the Logistics Office is researched
--- (SovereignResearch), Foremen are hired at an outpost for a signing fee
--- and a wage. Each runs some of the outpost's free lines on its own: the
--- lines the player runs by hand are never touched.
---
--- What they make is learned from use. Every input a line takes at a station
--- counts as use of that item there, so the station keeps a rolling rate of
--- use per game hour for each item, and a target stock of a few hours of it.
--- About once a minute the Foremen look at what is under target, and give
--- their lines to it, earliest stage first. A recipe whose inputs are short
--- pulls the shortfall back into demand for those inputs, so the chain fills
--- from the bottom. Final assembly (hulls, modules, weapons: Hullworks recipes
--- and anything that makes Equipment) is never automated.
---
--- Phase 2: orders. A kit order asks the Foremen to have everything ready
--- for N of a ship, module or weapon this station builds: the inputs of its
--- recipe, times N, are kept on top of the learned stock, and pulled through
--- the chain like any shortfall. When they are all in storage the order is
--- ready and the player presses Build (a line of their own: final assembly
--- stays theirs). A standing order keeps at least N of a good in stock,
--- used or not.
---
--- Phase 3: the Quartermaster, one to a network. What nobody of the
--- player's can make here (raw materials, goods no line here makes, another
--- ship or module a kit needs, or anything when no Foreman is hired) and has
--- stayed short for a grace period, it buys from the NPC stations of its own
--- system and has delivered to storage. A buy up to the player's threshold
--- goes ahead; a dearer one waits in an approval list, with a STALLED alert.
--- Live stations sell off their order books (`Logistics.liveMarket`, set by
--- the game); a system not in the scene sells off its stations' shelves as
--- the background economy keeps them.
---
--- Before Pooled Storage each station plans for itself. After it, the
--- stations that share the pool plan as one: their use and what their lines
--- have in hand are counted together.
---
--- Everything here runs every frame for every outpost, wherever the player
--- is (PlayerFactories:runOutposts).
---@class (exact) Logistics
---@field stations table<string, LogisticsStation>
---@field nextOrder integer
---@field nextApproval integer
---@field liveMarket LogisticsMarket|nil
---@field liveSystemId integer|nil
---@field galaxy Galaxy|nil
---@field brokerageState LogisticsBrokerageState
---@field canUsePublicNetwork fun(key: string|nil): boolean
---@field unlocked fun(): boolean
---@field tradeNetwork fun(): boolean
---@field maxForemen fun(key: string): integer
---@field automatable fun(recipe: ProductionDefinition): boolean
---@field rank fun(record: LogisticsStation, staff: LogisticsStaff): integer
---@field rankOf fun(record: LogisticsStation, staff: LogisticsStaff): string, number|nil
---@field wageOf fun(record: LogisticsStation): number
---@field crewsAt fun(key: string): PlayerUnit[]
---@field isFinal fun(item: ItemDefinition): boolean
---@field kitRecipe fun(key: string, itemId: integer): ProductionDefinition|nil
---@field orderable fun(key: string): ItemDefinition[], ItemDefinition[]
---@field warshipsAt fun(key: string): PlayerUnit[]
---@field exposedAt fun(key: string): PlayerUnit[]
local Logistics = {
    ---@type table<string, LogisticsStation>
    stations = {},
    nextOrder = 1,
    nextApproval = 1,
    --- The market of the system in the scene, set by the game: offers for an
    --- item (`quote`) and buying them (`buy`, which takes the goods off the
    --- stations' books and returns what was bought and what it cost).
    ---@type LogisticsMarket|nil
    liveMarket = nil,
    --- The system in the scene, and the galaxy's map (for the couriers'
    --- reach), set by the game
    ---@type integer|nil
    liveSystemId = nil,
    ---@type Galaxy|nil
    galaxy = nil,
}

---@class (exact) LogisticsMarket
---@field quote fun(systemId: integer, itemId: integer): LogisticsOffer[]|nil nil: that system is not in the scene
---@field buyAt fun(dock: StationDock, itemId: integer, units: integer, maxPrice: integer): integer, integer
---@field sell fun(systemId: integer, itemId: integer, units: integer, minPrice: integer): integer, integer
---@field bid fun(systemId: integer, itemId: integer): integer|nil the best bid there; nil: none, or not in the scene

---@class (exact) LogisticsOffer
---@field ask integer
---@field units integer
---@field ledger GalaxyLedger|nil a station of a system not in the scene
---@field dock StationDock|nil a station in the scene
---@field jumps integer|nil how far off
---@field landed integer|nil the ask with the courier's fee
---@field brokerage boolean|nil true when sourced via regional input brokerage
---@field eta number|nil courier travel time in seconds when brokerage = true

---@class (exact) LogisticsInboundParcel
---@field itemId integer
---@field units integer
---@field eta number
---@field brokerage boolean|nil

---@class (exact) LogisticsBrokerageQuote
---@field price integer
---@field maxUnits integer
---@field eta number
---@field budget number

---@class (exact) LogisticsBrokerageState
---@field globalBudget number
---@field bySystem table<integer, number>
---@field galaxySystems integer
---@field initialized boolean

---@class (exact) LogisticsMarginOpts
---@field systemId? integer
---@field galaxySystems? integer
---@field inputUnitOverrides? table<integer, number>
---@field inputQuote? fun(itemId: integer): number|nil
---@field outputBid? fun(itemId: integer): number|nil

---@class (exact) LogisticsApproval
---@field id integer
---@field itemId integer
---@field units integer
---@field cost integer what it came to when asked

---@class (exact) LogisticsStation
---@field foremen integer
---@field use table<integer, number> units an hour, by item id
---@field taken table<integer, number> units taken since the last plan
---@field clock number game seconds since the last plan
---@field owed number wages run up and not yet paid
---@field unpaid boolean the last wage went unpaid: the Foremen are idle
---@field stalls LogisticsStall[] what is under target and why (not saved)
---@field pulled table<integer, number> shortfalls pulled from inputs at the last plan (not saved)
---@field orders LogisticsOrder[]
---@field quartermaster boolean
---@field threshold integer the dearest buy the Quartermaster makes without asking
---@field approvals LogisticsApproval[]
---@field shortFor table<integer, number> seconds each item has been short and nobody's to make
---@field denied table<integer, number> seconds before an item refused is asked about again
---@field wants table<integer, number> what nobody here can make, and how many short (not saved)
---@field bought { itemId: integer, units: integer, cost: integer, sold?: boolean }[] the last buys and sales (not saved)
---@field inbound LogisticsInboundParcel[] couriers on the way
---@field outbound LogisticsShipment[] surplus sold to other systems, on its way (Trade Network / wholesale)
---@field sellSurplus boolean the Quartermaster sells the surplus
---@field inputBrokerage boolean opt-in regional input brokerage when local asks are empty
---@field crewChief boolean
---@field directed table<integer, integer> crews the Crew chief has sent after each item
---@field security boolean a Security chief
---@field posture "crews"|"split"|"station" how many of the station's warships escort its crews
---@field losses LogisticsLoss[] the Security chief's report, newest first
---@field repelled integer ambushes the escorts beat off
---@field xp table<LogisticsStaff, number> game hours each staff has worked here
---@field role "Refinery"|"Factory"|"Hullworks"|nil the station's role: its lines of that class run faster

---@alias LogisticsStaff "foremen"|"quartermaster"|"crewChief"|"security"

--- What a game saves of a station's staff (item ids as string keys).
---@class (exact) LogisticsStationSave
---@field foremen integer
---@field use table<string, number>
---@field taken table<string, number>
---@field clock number
---@field owed number
---@field unpaid boolean
---@field orders LogisticsOrder[]
---@field quartermaster boolean
---@field threshold integer
---@field approvals LogisticsApproval[]
---@field shortFor table<string, number>
---@field denied table<string, number>
---@field inbound LogisticsInboundParcel[]
---@field outbound LogisticsShipment[]
---@field sellSurplus boolean
---@field inputBrokerage boolean|nil
---@field crewChief boolean
---@field security boolean
---@field posture "crews"|"split"|"station"
---@field losses LogisticsLoss[]
---@field repelled integer
---@field xp table<LogisticsStaff, number>
---@field role "Refinery"|"Factory"|"Hullworks"|nil

---@class (exact) LogisticsSave
---@field stations table<string, LogisticsStationSave> by station key
---@field nextOrder integer
---@field nextApproval integer

---@class (exact) LogisticsLoss
---@field name string
---@field kind string the unit's kind
---@field where string
---@field at number game time
---@field repelled boolean|nil an ambush beaten off, not a loss

---@class (exact) LogisticsShipment
---@field itemId integer
---@field units integer
---@field credits integer paid on delivery, after the sales tax
---@field eta number seconds
---@field ledgerKey string|nil the buying station's (GalaxyEconomy.stations), nil for regional wholesale
---@field wholesale boolean|nil true for regional wholesale export shipments
---@field systemId integer|nil origin system id for regional wholesale exports

---@class (exact) LogisticsOrder
---@field id integer
---@field kind "kit"|"stock"
---@field itemId integer
---@field count integer kits wanted, or the stock kept

---@class (exact) LogisticsStall
---@field itemId integer
---@field text string

local function cfg() return Config.game.logistics end

---@return PlayerFactories
local function factories() return require("Modules.Economy.Managers.PlayerFactories") end

---@return SovereignResearch
local function research() return require("Modules.NPC.SovereignResearch") end

---@type LogisticsBrokerageState
Logistics.brokerageState = {
    globalBudget = 0,
    bySystem = {},
    galaxySystems = 1,
    initialized = false,
}

local BROKERAGE_BURST_HOURS = 0.25

---@param galaxySystems integer|nil
---@return number sysCap, number globalCap, { transitSpread?: number, transitSeconds?: number, perSystemCreditsPerHour?: number, globalCreditsPerHour?: number, galaxyDepthScale?: number }|nil cfg
local function brokerageCaps(galaxySystems)
    local b = cfg() and cfg().brokerage
    if not b then return 0, 0, nil end
    local depth = math.max(1, galaxySystems or 1)
    local mult = 1 + math.min(6, depth - 1) * (b.galaxyDepthScale or 0.35)
    return (b.perSystemCreditsPerHour or 120000) * mult,
        (b.globalCreditsPerHour or 600000) * mult,
        b
end

---@param galaxySystems integer|nil
local function ensureBrokerageInit(galaxySystems)
    local st = Logistics.brokerageState
    if galaxySystems and galaxySystems > 0 then
        st.galaxySystems = galaxySystems
    end
    if not st.initialized then
        local _, globalCap = brokerageCaps(st.galaxySystems)
        st.globalBudget = globalCap * BROKERAGE_BURST_HOURS
        st.bySystem = {}
        st.initialized = true
    end
end

--- Reset regional input brokerage rate-limit buckets.
---@param galaxySystems integer|nil
function Logistics:resetBrokerage(galaxySystems)
    self.brokerageState.initialized = false
    self.brokerageState.bySystem = {}
    self.brokerageState.galaxySystems = math.max(1, galaxySystems or 1)
    ensureBrokerageInit(self.brokerageState.galaxySystems)
end

--- Advance regional input brokerage demand buckets by `dt` seconds.
---@param dt number
---@param galaxySystems integer|nil
function Logistics:tickBrokerage(dt, galaxySystems)
    ensureBrokerageInit(galaxySystems)
    if not dt or dt <= 0 then return end
    local st = self.brokerageState
    local sysCap, globalCap = brokerageCaps(st.galaxySystems)
    if sysCap <= 0 or globalCap <= 0 then return end
    local hours = dt / 3600
    st.globalBudget = math.min(globalCap * BROKERAGE_BURST_HOURS, st.globalBudget + globalCap * hours)
    for sysId, cur in pairs(st.bySystem) do
        st.bySystem[sysId] = math.min(sysCap * BROKERAGE_BURST_HOURS, cur + sysCap * hours)
    end
end

--- Whether a station or rented factory key may use lawful public wholesale and
--- regional input brokerage networks (concealed hideouts are excluded).
---@param key string|nil
---@return boolean
function Logistics.canUsePublicNetwork(key)
    if not key then return false end
    if PlayerStations.isOwnedKey(key) then
        local outpost = PlayerStations:byKey(key)
        local kindCfg = outpost and PlayerStations.kindOf(outpost.kind)
        if kindCfg and kindCfg.isHideout == true then
            return false
        end
    end
    return true
end

--- Opt an outpost or rented factory hangar into automated regional input
--- brokerage for scarce inputs when local station asks are empty.
---@param key string
---@param enabled boolean
---@return boolean ok, string|nil reason
function Logistics:setInputBrokerage(key, enabled)
    if enabled and not Logistics.canUsePublicNetwork(key) then
        return false, "concealed hideouts cannot access lawful regional brokerage"
    end
    local record = self:at(key)
    record.inputBrokerage = enabled == true
    return true
end

--- Quote regional input brokerage for `itemId` in `systemId` (landed unit
--- price with transit spread, courier ETA, and remaining rate-limited units).
---@param key string
---@param itemId integer
---@param systemId integer|nil
---@param galaxySystems integer|nil
---@return LogisticsBrokerageQuote|nil
function Logistics:brokerageQuote(key, itemId, systemId, galaxySystems)
    if not Logistics.canUsePublicNetwork(key) then return nil end
    local def = Items:getDefinition(itemId)
    if not def or def.group == "Waste" then return nil end
    ensureBrokerageInit(galaxySystems)
    local st = self.brokerageState
    local sysCap, _, b = brokerageCaps(st.galaxySystems)
    if not b or sysCap <= 0 then return nil end
    local base = def.startEquilibriumPrice or Config.game.trade.defaultPrice
    local unitPrice = math.max(1, math.ceil(base * (1 + (b.transitSpread or 0.10))))
    local sysId = systemId or 1
    local sysBudget = st.bySystem[sysId]
    if sysBudget == nil then
        sysBudget = sysCap * BROKERAGE_BURST_HOURS
        st.bySystem[sysId] = sysBudget
    end
    local budget = math.min(sysBudget, st.globalBudget)
    local maxUnits = math.max(0, math.floor(budget / unitPrice))
    return {
        price = unitPrice,
        maxUnits = maxUnits,
        eta = b.transitSeconds or 150,
        budget = budget,
    }
end

--- Count units of `itemId` already in transit to `key` via inbound couriers.
---@param key string
---@param itemId integer
---@return integer
function Logistics:inboundUnits(key, itemId)
    local record = self.stations[key]
    if not record then return 0 end
    local total = 0
    for _, parcel in ipairs(record.inbound) do
        if parcel.itemId == itemId then
            total = total + parcel.units
        end
    end
    return total
end

--- Order scarce inputs via regional input brokerage for an outpost or rented
--- factory line. Debits wallet including transit spread and queues an inbound
--- courier parcel with travel delay.
---@param key string
---@param itemId integer
---@param units integer
---@param systemId integer|nil
---@param galaxySystems integer|nil
---@param events { text: string, good?: boolean, alert?: string, kind?: string }[]|nil
---@return integer orderedUnits, integer cost
function Logistics:orderBrokerageInput(key, itemId, units, systemId, galaxySystems, events)
    if not units or units <= 0 then return 0, 0 end
    if not Logistics.canUsePublicNetwork(key) then return 0, 0 end
    local record = self:at(key)
    if not record.inputBrokerage then return 0, 0 end
    local sysId = systemId
    if not sysId and PlayerStations.isOwnedKey(key) then
        local outpost = PlayerStations:byKey(key)
        sysId = outpost and outpost.systemId or 1
    end
    sysId = sysId or 1
    local quote = self:brokerageQuote(key, itemId, sysId, galaxySystems)
    if not quote or quote.maxUnits <= 0 then return 0, 0 end
    local affordable = math.floor(PlayerWallet.balance / math.max(1, quote.price))
    local take = math.min(units, quote.maxUnits, affordable)
    if take <= 0 then return 0, 0 end
    local cost = take * quote.price
    local item = Items:getDefinition(itemId)
    local name = item and item.displayName or "goods"
    if not PlayerWallet:remove(cost, "Regional input brokerage: " .. name) then
        return 0, 0
    end
    local st = self.brokerageState
    st.bySystem[sysId] = math.max(0, (st.bySystem[sysId] or 0) - cost)
    st.globalBudget = math.max(0, st.globalBudget - cost)
    record.inbound[#record.inbound + 1] = {
        itemId = itemId,
        units = take,
        eta = quote.eta,
        brokerage = true,
    }
    if events then
        events[#events + 1] = {
            text = string.format("Regional brokerage dispatched %d %s for %s.", take, name, PlayerWallet.format(cost)),
        }
    end
    return take, cost
end

--- Queue a regional wholesale export shipment for delayed courier settlement.
---@param key string
---@param itemId integer
---@param units integer
---@param netCredits integer
---@param eta number
---@param systemId integer|nil
function Logistics:queueWholesaleShipment(key, itemId, units, netCredits, eta, systemId)
    if units <= 0 or netCredits <= 0 then return end
    local record = self:at(key)
    record.outbound[#record.outbound + 1] = {
        itemId = itemId,
        units = units,
        credits = netCredits,
        eta = math.max(0, eta or 0),
        ledgerKey = nil,
        wholesale = true,
        systemId = systemId,
    }
end

--- A new game: no staff.
function Logistics:reset()
    self.stations = {}
    self.nextOrder = 1
    self.nextApproval = 1
    self:resetBrokerage(1)
end

--- Whether the Logistics Office is researched.
---@return boolean
function Logistics.unlocked()
    return research():has("logistics")
end

--- Whether Quartermasters may sell surplus to systems within courier reach
--- (the Trade Network research).
---@return boolean
function Logistics.tradeNetwork()
    return research():has("trade_network")
end

--- A station's staff and what it has learned, made on demand.
---@param key string
---@return LogisticsStation
function Logistics:at(key)
    local record = self.stations[key]
    if not record then
        record = { foremen = 0, use = {}, taken = {}, clock = 0, owed = 0, unpaid = false, stalls = {}, pulled = {},
            orders = {}, quartermaster = false, threshold = cfg().quartermaster.threshold, approvals = {},
            shortFor = {}, denied = {}, wants = {}, bought = {}, inbound = {}, outbound = {}, sellSurplus = false,
            inputBrokerage = false, crewChief = false, directed = {}, security = false, posture = "split", losses = {},
            repelled = 0, xp = { foremen = 0, quartermaster = 0, crewChief = 0, security = 0 }, role = nil }
        self.stations[key] = record
    end
    return record
end

--- How many Foremen a station has room for: enough to run all its lines.
---@param key string
---@return integer
function Logistics.maxForemen(key)
    return math.ceil(PlayerStations:lines(key) / cfg().foreman.lines)
end

--- How many lines a station's Foremen may run.
---@param key string
---@return integer
function Logistics:foremanLines(key)
    local record = self.stations[key]
    if not record then return 0 end
    return math.min(PlayerStations:lines(key), record.foremen * cfg().foreman.lines)
end

--- Whether a recipe is the Foremen's to run: anything with inputs but
--- final assembly.
---@param recipe ProductionDefinition
---@return boolean
function Logistics.automatable(recipe)
    if #recipe.inputs == 0 or #recipe.outputs == 0 then return false end
    if recipe.class == ProductionDefinition.Class.Hullworks then return false end
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group == "Module" or entry.item.group == "Weapon" then return false end
    end
    return true
end

--- Hire a Foreman here.
---@param key string
---@return boolean hired, string|nil reason
function Logistics:hire(key)
    if not PlayerStations.isOwnedKey(key) then return false, "Foremen work at your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    local record = self:at(key)
    if record.foremen >= Logistics.maxForemen(key) then return false, "every line here has a Foreman" end
    local fee = cfg().foreman.hire
    if not PlayerWallet:remove(fee, "Foreman hired") then return false, "not enough credits" end
    factories():at(key)
    record.foremen = record.foremen + 1
    record.clock = cfg().planEvery -- (plans at once)
    return true
end

--- Let a Foreman go. Lines beyond what the rest can run are given back.
---@param key string
---@return boolean
function Logistics:dismiss(key)
    local record = self.stations[key]
    if not record or record.foremen <= 0 then return false end
    record.foremen = record.foremen - 1
    if record.foremen == 0 then record.xp.foremen = 0 end
    self:trim(key)
    return true
end

--- Give back the Foremen's lines beyond what they may run, idle ones first.
---@param key string
---@param limit integer|nil (default: what the Foremen here may run)
function Logistics:trim(key, limit)
    limit = limit or self:foremanLines(key)
    local leases = factories():leases(key)
    local count = 0
    for _, lease in ipairs(leases) do
        if lease.auto then count = count + 1 end
    end
    for pass = 1, 2 do
        local index = #leases
        while count > limit and index >= 1 do
            local lease = leases[index]
            if lease.auto and (pass == 2 or not lease.running) then
                table.remove(leases, index)
                count = count - 1
            end
            index = index - 1
        end
    end
end

------------------------------------------------------------------------------
-- Learned use

--- A line here took a run's inputs: that is use.
---@param key string
---@param recipe ProductionDefinition
function Logistics:used(key, recipe)
    local record = self:at(key)
    for _, entry in ipairs(recipe.inputs) do
        local id = entry.item.id
        record.taken[id] = (record.taken[id] or 0) + entry.count
    end
end

--- Fold what was taken into the rolling rates.
---@param record LogisticsStation
---@param elapsed number game seconds
local function fold(record, elapsed)
    if elapsed <= 0 then return end
    local b = cfg().buffer
    local keep = math.exp(-elapsed / (b.window * 3600))
    ---@type table<integer, boolean>
    local seen = {}
    for id in pairs(record.use) do seen[id] = true end
    for id in pairs(record.taken) do seen[id] = true end
    for id in pairs(seen) do
        local rate = record.use[id] or 0
        local burst = (record.taken[id] or 0) / b.window
        rate = rate * keep + burst
        record.use[id] = rate >= b.minRate * 0.1 and rate or nil
    end
    record.taken = {}
end

--- The stations that plan together with this one: those sharing its store.
---@param key string
---@return string[]
function Logistics:network(key)
    local pool = factories().pool
    if not pool or factories():hangar(key) ~= pool then return { key } end
    ---@type string[]
    local keys = {}
    for other, record in pairs(factories().stations) do
        if record.hangar == pool and PlayerStations.isOwnedKey(other) then keys[#keys + 1] = other end
    end
    table.sort(keys)
    return keys
end

--- Units an hour of an item used across a station's network.
---@param key string
---@param itemId integer
---@param network string[]|nil
---@return number
function Logistics:useOf(key, itemId, network)
    local rate = 0
    for _, other in ipairs(network or self:network(key)) do
        local record = self.stations[other]
        rate = rate + (record and record.use[itemId] or 0)
    end
    return rate
end

--- What the orders of a network ask to be kept, by item id: the standing
--- orders' stock, and the kit orders' inputs (on top).
---@param key string
---@param network string[]|nil
---@return table<integer, integer> floors, table<integer, integer> reserved
function Logistics:ordered(key, network)
    ---@type table<integer, integer>
    local floors = {}
    ---@type table<integer, integer>
    local reserved = {}
    for _, other in ipairs(network or self:network(key)) do
        local record = self.stations[other]
        for _, order in ipairs(record and record.orders or {}) do
            if order.kind == "stock" then
                floors[order.itemId] = math.max(floors[order.itemId] or 0, order.count)
            else
                local recipe = Logistics.kitRecipe(other, order.itemId)
                for _, entry in ipairs(recipe and recipe.inputs or {}) do
                    local id = entry.item.id
                    reserved[id] = (reserved[id] or 0) + entry.count * order.count
                end
            end
        end
    end
    return floors, reserved
end

--- The stock the Foremen keep of an item (0: none): a few hours of its
--- recent use, at least a standing order's, plus what kit orders need of it.
---@param key string
---@param itemId integer
---@param floors table<integer, integer>|nil (`ordered`, when already worked out)
---@param reserved table<integer, integer>|nil
---@param network string[]|nil
---@return integer target, number rate
function Logistics:target(key, itemId, floors, reserved, network)
    local keys = network or self:network(key)
    if not floors or not reserved then floors, reserved = self:ordered(key, keys) end
    local b = cfg().buffer
    local rate = self:useOf(key, itemId, keys)
    local learned = rate >= b.minRate and math.max(b.floor, math.ceil(rate * b.hours)) or 0
    return math.max(learned, floors[itemId] or 0) + (reserved[itemId] or 0), rate
end

---@param a LogisticsBufferRow
---@param b LogisticsBufferRow
---@return boolean
local function byBufferFill(a, b)
    local fa, fb = a.have / a.target, b.have / b.target
    if fa ~= fb then return fa < fb end
    return a.item.id < b.item.id
end

--- Every item with a target across the network: `{ item, target, have, rate }`,
--- the furthest under target first.
---@param key string
---@param network string[]|nil
---@return LogisticsBufferRow[]
function Logistics:buffers(key, network)
    local keys = network or self:network(key)
    ---@type table<integer, boolean>
    local ids = {}
    for _, other in ipairs(keys) do
        local record = self.stations[other]
        for id in pairs(record and record.use or {}) do ids[id] = true end
    end
    local floors, reserved = self:ordered(key, keys)
    for id in pairs(floors) do ids[id] = true end
    for id in pairs(reserved) do ids[id] = true end
    local hangar = factories():hangar(key)
    ---@type LogisticsBufferRow[]
    local rows = {}
    for id in pairs(ids) do
        local target, rate = self:target(key, id, floors, reserved, keys)
        local item = Items:getDefinition(id)
        if target > 0 and item then
            rows[#rows + 1] = { item = item, target = target, have = hangar:count(id), rate = rate }
        end
    end
    table.sort(rows, byBufferFill)
    return rows
end

------------------------------------------------------------------------------
-- Planning

--- How many units of `itemId` one run of a recipe makes.
---@param recipe ProductionDefinition
---@param itemId integer
---@return integer
local function makes(recipe, itemId)
    local n = 0
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.id == itemId then n = n + entry.count end
    end
    return n
end

--- Whether any recipe at all makes an item.
---@param itemId integer
---@return boolean
local function madeAnywhere(itemId)
    for _, recipe in ipairs(Productions:getAll()) do
        if #recipe.inputs > 0 and makes(recipe, itemId) > 0 then return true end
    end
    return false
end

local STAGE = {
    [ProductionDefinition.Class.Refinery] = 1,
    [ProductionDefinition.Class.Powerplant] = 1,
    [ProductionDefinition.Class.Factory] = 2,
    [ProductionDefinition.Class.Misc] = 2,
}

--- What the lines of a network have in hand of an item: the runs under way
--- or queued on every line, the player's own included.
---@param keys string[]
---@return table<integer, number>
local function inFlight(keys)
    ---@type table<integer, number>
    local out = {}
    for _, key in ipairs(keys) do
        local record = Logistics.stations[key]
        for _, parcel in ipairs(record and record.inbound or {}) do
            out[parcel.itemId] = (out[parcel.itemId] or 0) + parcel.units
        end
        for _, lease in ipairs(factories():leases(key)) do
            local recipe = Productions:getDefinition(lease.id)
            if recipe then
                local runs = lease.runs or 1
                for _, entry in ipairs(recipe.outputs) do
                    out[entry.item.id] = (out[entry.item.id] or 0) + entry.count * runs
                end
            end
        end
    end
    return out
end

--- Why an item is not being made, followed back through its inputs:
--- "waits on Polymer Composite ← Hydrogen ← none in storage".
---@param why table<integer, { kind: string, on?: integer }>
---@param itemId integer
---@return string
local function reason(why, itemId)
    ---@type string[]
    local parts = {}
    ---@type { kind: string, on?: integer }|nil
    local w = why[itemId]
    local guard = 0
    while w and guard < 8 do
        guard = guard + 1
        if w.kind == "input" then
            local onId = w.on
            local item = onId and Items:getDefinition(onId) or nil
            parts[#parts + 1] = (#parts == 0 and "waits on " or "") .. (item and item.displayName or "?")
            w = onId and why[onId] or nil
        else
            parts[#parts + 1] = w.kind == "line" and "no free line"
                or w.kind == "noline" and "no line here makes it"
                or w.kind == "final" and "yours to build"
                or w.kind == "nostaff" and "no Foreman here"
                or w.kind == "margin" and "paused: input cost exceeds output revenue"
                or "none in storage"
            w = nil
        end
    end
    if #parts == 0 then return "under target" end
    return table.concat(parts, " ← ")
end

--- The Foremen's plan at one station: give back the lines that are idle,
--- then give the free ones to what is furthest under target.
---@param key string
function Logistics:plan(key)
    local record = self:at(key)
    record.stalls = {}
    record.pulled = {}
    record.wants = {}
    local staffed = record.foremen > 0 or record.crewChief or self:quartermasterOf(key) ~= nil
    if not staffed or record.unpaid or not Logistics.unlocked() then
        self:trim(key, 0)
        if record.unpaid and staffed then
            record.stalls[1] = { itemId = 0, text = "Your staff are unpaid: they stopped work until wages are met." }
        end
        return
    end
    if record.foremen <= 0 then self:trim(key, 0) end
    local F = factories()
    local c = cfg()
    local leases = F:leases(key)
    -- Lines not running are given back and planned afresh
    local busy = 0
    local index = #leases
    while index >= 1 do
        local lease = leases[index]
        if lease.auto then
            if lease.running then busy = busy + 1 else table.remove(leases, index) end
        end
        index = index - 1
    end
    local slots = math.max(0, math.min(self:foremanLines(key) - busy, F:freeLines(key)))

    local keys = self:network(key)
    local hangar = F:hangar(key)
    local flight = inFlight(keys)
    -- What each item can be made with here
    ---@type table<integer, ProductionDefinition[]>
    local recipesFor = {}
    for _, recipe in ipairs(PlayerStations:recipes(key)) do
        if Logistics.automatable(recipe) then
            for _, entry in ipairs(recipe.outputs) do
                local id = entry.item.id
                recipesFor[id] = recipesFor[id] or {}
                table.insert(recipesFor[id], recipe)
            end
        end
    end
    -- What is in storage, as the plan spends it
    ---@type table<integer, number>
    local avail = setmetatable({}, { __index = function(t, id)
        local n = hangar:count(id)
        rawset(t, id, n)
        return n
    end })

    -- Demand: everything under target, and what other stations of the
    -- network pulled from their inputs
    ---@type { id: integer, short: number, depth: integer, urgency: number }[]
    local demand = {}
    ---@type table<integer, number>
    local pulledHere = {}
    for _, other in ipairs(keys) do
        local o = self.stations[other]
        if other ~= key and o then
            for id, n in pairs(o.pulled) do pulledHere[id] = (pulledHere[id] or 0) + n end
        end
    end
    ---@type table<integer, boolean>
    local seen = {}
    for _, other in ipairs(keys) do
        local o = self.stations[other]
        for id in pairs(o and o.use or {}) do seen[id] = true end
    end
    local floors, reserved = self:ordered(key, keys)
    for id in pairs(floors) do seen[id] = true end
    for id in pairs(reserved) do seen[id] = true end
    for id in pairs(pulledHere) do seen[id] = true end
    for id in pairs(seen) do
        local target = self:target(key, id, floors, reserved, keys) + (pulledHere[id] or 0)
        local short = target - avail[id] - (flight[id] or 0)
        if short > 0 then
            demand[#demand + 1] = { id = id, short = short, depth = 0, urgency = short / math.max(1, target) }
        end
    end
    table.sort(demand, function(a, b)
        if a.urgency ~= b.urgency then return a.urgency > b.urgency end
        return a.id < b.id
    end)

    ---@type table<integer, { kind: string, on?: integer }>
    local why = {}
    ---@type { recipe: ProductionDefinition, id: integer, wanted: integer, depth: integer, urgency: number, stage: integer }[]
    local candidates = {}
    ---@type table<integer, boolean>
    local queued = {}
    local head = 1
    while head <= #demand do
        local d = demand[head]
        head = head + 1
        ---@type ProductionDefinition[]|nil
        local options = recipesFor[d.id]
        -- (without Foremen nothing is made here: the Quartermaster buys it all)
        if record.foremen <= 0 then options = nil end
        if not options then
            record.wants[d.id] = math.max(record.wants[d.id] or 0, d.short)
            local item = Items:getDefinition(d.id)
            why[d.id] = why[d.id] or { kind = record.foremen <= 0 and "nostaff"
                or (item and Logistics.isFinal(item)) and "final"
                or madeAnywhere(d.id) and "noline" or "raw" }
        elseif not queued[d.id] then
            queued[d.id] = true
            -- Prefer profitable recipes with the most runs in storage
            ---@type ProductionDefinition|nil
            local best = nil
            local bestRuns = -1
            for _, recipe in ipairs(options) do
                if self:evaluateRecipe(key, recipe) then
                    local runs = math.huge
                    for _, entry in ipairs(recipe.inputs) do
                        local possible = math.floor(avail[entry.item.id] / entry.count)
                        if possible < runs then runs = possible end
                    end
                    if runs > bestRuns then best, bestRuns = recipe, runs end
                end
            end
            if not best then
                why[d.id] = { kind = "margin" }
            else
                local wanted = math.min(c.maxRuns, math.ceil(d.short / math.max(1, makes(best, d.id))))
                if bestRuns >= 1 then
                    candidates[#candidates + 1] = {
                        recipe = best, id = d.id, wanted = wanted, depth = d.depth, urgency = d.urgency,
                        stage = STAGE[best.class] or 2,
                    }
                    why[d.id] = { kind = "line" }
                else
                    for _, entry in ipairs(best.inputs) do
                        local short = entry.count * wanted - avail[entry.item.id] - (flight[entry.item.id] or 0)
                        if short > 0 then
                            why[d.id] = why[d.id] or { kind = "input", on = entry.item.id }
                            record.pulled[entry.item.id] = (record.pulled[entry.item.id] or 0) + short
                            if d.depth < c.depth then
                                demand[#demand + 1] = { id = entry.item.id, short = short, depth = d.depth + 1,
                                    urgency = d.urgency }
                            end
                        end
                    end
                    why[d.id] = why[d.id] or { kind = "line" }
                end
            end
        end
    end

    -- Earliest stage first, then the deepest in a chain, then the most short
    table.sort(candidates, function(a, b)
        if a.stage ~= b.stage then return a.stage < b.stage end
        if a.depth ~= b.depth then return a.depth > b.depth end
        if a.urgency ~= b.urgency then return a.urgency > b.urgency end
        return a.recipe.id < b.recipe.id
    end)
    for _, cand in ipairs(candidates) do
        if slots <= 0 then break end
        local runs = cand.wanted
        for _, entry in ipairs(cand.recipe.inputs) do
            local possible = math.floor(avail[entry.item.id] / entry.count)
            if possible < runs then runs = possible end
        end
        if runs >= 1 and F:lease(key, cand.recipe.id, runs) then
            leases[#leases].auto = true
            for _, entry in ipairs(cand.recipe.inputs) do
                avail[entry.item.id] = avail[entry.item.id] - entry.count * runs
            end
            slots = slots - 1
            why[cand.id] = nil
        end
    end

    -- What is still short at the top, and why
    for _, d in ipairs(demand) do
        if d.depth == 0 and why[d.id] then
            record.stalls[#record.stalls + 1] = { itemId = d.id, text = reason(why, d.id) }
        end
    end
end

--- Time passing at one of the player's stations: wages, the rates of use,
--- and a plan every `planEvery` seconds. Called where its lines run.
---@param key string
---@param dt number game seconds
---@param events { text: string, good?: boolean, alert?: string, kind?: string }[] what the player is told, as PlayerFactories:update's
function Logistics:tick(key, dt, events)
    local record = self.stations[key]
    if not record or dt <= 0 then return end
    self:tickBrokerage(dt)
    if not PlayerStations:byKey(key) then
        if record.inputBrokerage or #record.inbound > 0 or #record.outbound > 0 then
            self:deliver(key, dt, events)
            return
        end
        self.stations[key] = nil
        return
    end
    -- Wages
    local wage = Logistics.wageOf(record)
    if wage > 0 then
        record.owed = record.owed + wage * dt / 3600
        local due = math.floor(record.owed)
        if due > 0 then
            if PlayerWallet:remove(due, "Logistics staff wages") then
                record.owed = record.owed - due
                if record.unpaid then
                    record.unpaid = false
                    record.clock = cfg().planEvery
                    events[#events + 1] = { text = "Your logistics staff are paid and back at work.", good = true }
                end
            elseif not record.unpaid then
                record.unpaid = true
                events[#events + 1] = { text = "Your logistics staff went unpaid: they stopped work until wages are met.",
                    alert = "STALLED" }
            end
        end
    end
    for id, left in pairs(record.denied) do
        left = left - dt
        record.denied[id] = left > 0 and left or nil
    end
    self:deliver(key, dt, events)
    record.clock = record.clock + dt
    if record.clock >= cfg().planEvery then
        local elapsed = record.clock
        fold(record, elapsed)
        record.clock = 0
        self:plan(key)
        if record.quartermaster and not record.unpaid then self:supply(key, elapsed, events) end
        self:directCrews(key)
        self:directSecurity(key)
        self:gain(key, elapsed)
    end
end

------------------------------------------------------------------------------
-- Skills and station roles

--- A staff's rank here (0 to the last of `skill.ranks`), by the hours worked.
---@param record LogisticsStation
---@param staff LogisticsStaff
---@return integer
function Logistics.rank(record, staff)
    local hours, rank = record.xp[staff], 0
    for index, at in ipairs(cfg().skill.ranks) do
        if hours >= at then rank = index - 1 end
    end
    return rank
end

--- A rank's name, and the hours to the next (nil at the top).
---@param record LogisticsStation
---@param staff LogisticsStaff
---@return string name, number|nil toNext
function Logistics.rankOf(record, staff)
    local s = cfg().skill
    local rank = Logistics.rank(record, staff)
    local next = s.ranks[rank + 2]
    return s.names[rank + 1], next and (next - record.xp[staff]) or nil
end

--- Experience for the staff who did their work over a plan's time: Foremen
--- running lines, a paid Quartermaster, a Crew chief with crews sent out, a
--- Security chief with escorts out.
---@param key string
---@param elapsed number game seconds
function Logistics:gain(key, elapsed)
    local record = self.stations[key]
    if not record or record.unpaid or not Logistics.unlocked() then return end
    local hours = elapsed / 3600
    local running = false
    for _, lease in ipairs(factories():leases(key)) do
        if lease.auto and lease.running then running = true end
    end
    if record.foremen > 0 and running then record.xp.foremen = record.xp.foremen + hours end
    if record.quartermaster then record.xp.quartermaster = record.xp.quartermaster + hours end
    if record.crewChief and next(record.directed) then record.xp.crewChief = record.xp.crewChief + hours end
    if record.security then
        for _, ship in ipairs(Logistics.warshipsAt(key)) do
            if ship.ward then
                record.xp.security = record.xp.security + hours
                break
            end
        end
    end
end

--- The courier's fee a jump for a station's buys and sales: less with a
--- seasoned Quartermaster.
---@param key string
---@return number
function Logistics:perJump(key)
    local home = self:quartermasterOf(key) or key
    local record = self.stations[home]
    local rank = record and Logistics.rank(record, "quartermaster") or 0
    return cfg().courier.perJump * (1 - rank * cfg().skill.courierDiscount)
end

--- How much faster a line runs at a station: its role's bonus for lines of
--- that class, and the Foremen's for theirs.
---@param key string
---@param recipe ProductionDefinition the line's recipe
---@param auto boolean|nil a Foreman's line
---@return number
function Logistics:speedFor(key, recipe, auto)
    local record = self.stations[key]
    if not record or not Logistics.unlocked() then return 1 end
    local mult = 1
    if record.role and recipe.class == record.role then mult = mult * (1 + cfg().roles.bonus) end
    if auto then mult = mult * (1 + Logistics.rank(record, "foremen") * cfg().skill.foremanSpeed) end
    return mult
end

--- The extra a crew brings in a cycle when its home's Crew chief sent it
--- (a share: 0 if not).
---@param unit PlayerUnit
---@return number
function Logistics:crewBonus(unit)
    local record = unit.homeKey and self.stations[unit.homeKey]
    if not (record and record.crewChief and unit.focus and not record.unpaid) then return 0 end
    return Logistics.rank(record, "crewChief") * cfg().skill.crewYield
end

--- Give a station a role (or none). The first is free; changing one costs
--- `roles.change`.
---@param key string
---@param role "Refinery"|"Factory"|"Hullworks"|nil
---@return boolean set, string|nil reason
function Logistics:setRole(key, role)
    if not PlayerStations.isOwnedKey(key) then return false, "roles are for your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    local record = self:at(key)
    if record.role == role then return true end
    if record.role and not PlayerWallet:remove(cfg().roles.change, "Station role changed") then
        return false, "not enough credits"
    end
    record.role = role
    return true
end

--- What a station's staff are paid an hour.
---@param record LogisticsStation
---@return number
function Logistics.wageOf(record)
    local c = cfg()
    return record.foremen * c.foreman.wagePerHour + (record.quartermaster and c.quartermaster.wagePerHour or 0)
        + (record.crewChief and c.crewChief.wagePerHour or 0) + (record.security and c.security.wagePerHour or 0)
end

------------------------------------------------------------------------------
-- The Quartermaster

--- The station whose Quartermaster serves this one's network, if any.
---@param key string
---@param network string[]|nil
---@return string|nil
function Logistics:quartermasterOf(key, network)
    for _, other in ipairs(network or self:network(key)) do
        local record = self.stations[other]
        if record and record.quartermaster then return other end
    end
    return nil
end

--- Hire a Quartermaster here, for this station's network.
---@param key string
---@return boolean hired, string|nil reason
function Logistics:hireQuartermaster(key)
    if not PlayerStations.isOwnedKey(key) then return false, "a Quartermaster works at your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    if self:quartermasterOf(key) then return false, "this network has a Quartermaster" end
    if not PlayerWallet:remove(cfg().quartermaster.hire, "Quartermaster hired") then
        return false, "not enough credits"
    end
    factories():at(key)
    local record = self:at(key)
    record.quartermaster = true
    record.clock = cfg().planEvery
    return true
end

--- Let the Quartermaster go (whatever waits for approval goes with them).
---@param key string
---@return boolean
function Logistics:dismissQuartermaster(key)
    local record = self.stations[key]
    if not record or not record.quartermaster then return false end
    record.quartermaster = false
    record.xp.quartermaster = 0
    record.approvals = {}
    return true
end

--- Set the dearest buy the Quartermaster makes without asking.
---@param key string
---@param credits integer
function Logistics:setThreshold(key, credits)
    local q = cfg().quartermaster
    self:at(key).threshold = math.max(0, math.min(q.maxThreshold, credits))
end

--- The systems within the Quartermaster's reach of one, by jumps: itself
--- at 0, then its neighbours out to `courier.maxJumps`.
---@param systemId integer
---@return { id: integer, jumps: integer }[]
function Logistics:reach(systemId)
    local most = cfg().courier.maxJumps
    ---@type table<integer, integer[]>
    local links = {}
    for _, link in pairs(self.galaxy and self.galaxy.links or {}) do
        links[link.a] = links[link.a] or {}
        links[link.b] = links[link.b] or {}
        if Gatefire.linkState(link) ~= "dark" then
            table.insert(links[link.a], link.b)
            table.insert(links[link.b], link.a)
        end
    end
    local out, seen = { { id = systemId, jumps = 0 } }, { [systemId] = true }
    local head = 1
    while head <= #out do
        local at = out[head]
        head = head + 1
        if at.jumps < most then
            for _, next in ipairs(links[at.id] or {}) do
                if not seen[next] then
                    seen[next] = true
                    out[#out + 1] = { id = next, jumps = at.jumps + 1 }
                end
            end
        end
    end
    return out
end

--- The offers for an item within reach of a system, the cheapest landed
--- first: each station's ask, plus the courier's fee for every jump between.
---@param systemId integer
---@param itemId integer
---@param perJump number the courier's fee a jump, a share of the price (`perJump`)
---@return LogisticsOffer[]
function Logistics:offers(systemId, itemId, perJump)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    ---@type LogisticsOffer[]
    local out = {}
    for _, sys in ipairs(self:reach(systemId)) do
        ---@param offer LogisticsOffer
        local function add(offer)
            offer.jumps = sys.jumps
            offer.landed = offer.ask + math.ceil(offer.ask * perJump * sys.jumps)
            out[#out + 1] = offer
        end
        local live = self.liveMarket and self.liveMarket.quote(sys.id, itemId)
        if live then
            for _, offer in ipairs(live) do add(offer) end
        else
            for ledgerKey, ledger in pairs(GalaxyEconomy.stations) do
                if ledger.systemId == sys.id and not ledger.isHideout
                    and not MarketSystem.playerRates(ledgerKey).embargo then
                    local _, ask = GalaxyEconomy:quote(ledger, itemId)
                    local units = math.floor(ledger.stock[itemId] or 0)
                    if ask and units > 0 then add({ ask = math.ceil(ask), units = units, ledger = ledger }) end
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.landed ~= b.landed then return a.landed < b.landed end
        return (a.jumps or 0) < (b.jumps or 0)
    end)
    return out
end

--- What `units` of an item would cost landed, walking offers and optional
--- regional brokerage in cheapest-landed order: local offers priced at or below
--- `bq.price` first, then brokerage units up to `bq.maxUnits`, then dearer
--- local offers.
---@param offers LogisticsOffer[]
---@param units integer
---@param bq LogisticsBrokerageQuote|nil
---@return integer units, integer cost
local function price(offers, units, bq)
    local got, cost = 0, 0
    local hasBrokerage = bq ~= nil and bq.maxUnits > 0
    local brokerageUsed = false
    for _, offer in ipairs(offers) do
        if got >= units then break end
        local landed = offer.landed or offer.ask
        if hasBrokerage and not brokerageUsed and bq and landed > bq.price then
            local extra = math.min(units - got, bq.maxUnits)
            got, cost = got + extra, cost + extra * bq.price
            brokerageUsed = true
            if got >= units then break end
        end
        local take = math.min(units - got, offer.units)
        got, cost = got + take, cost + take * landed
    end
    if got < units and hasBrokerage and not brokerageUsed and bq then
        local extra = math.min(units - got, bq.maxUnits)
        got, cost = got + extra, cost + extra * bq.price
    end
    return got, cost
end

--- Buy up to `units` of an item within reach, the cheapest landed first,
--- and pay. What is bought in the station's own system is in storage at
--- once; from further off a courier brings it (`inbound`), a while a jump.
---@param key string the station the goods go to
---@param itemId integer
---@param units integer
---@return integer bought, integer cost
function Logistics:buy(key, itemId, units)
    local outpost = PlayerStations:byKey(key)
    if not outpost then return 0, 0 end
    local record = self:at(key)
    local courier = cfg().courier
    local hangar = factories():hangar(key)
    local name = (Items:getDefinition(itemId) or { displayName = "goods" }).displayName
    local canBroker = record.inputBrokerage and Logistics.canUsePublicNetwork(key)
    local bq = canBroker and self:brokerageQuote(key, itemId, outpost.systemId) or nil
    local brokerageOrdered = false
    local bought, cost = 0, 0
    for _, offer in ipairs(self:offers(outpost.systemId, itemId, self:perJump(key))) do
        if bought >= units then break end
        local landed = offer.landed or offer.ask
        if bq and bq.maxUnits > 0 and not brokerageOrdered and landed > bq.price then
            local bGot, bCost = self:orderBrokerageInput(key, itemId, units - bought, outpost.systemId, nil, nil)
            bought, cost = bought + bGot, cost + bCost
            brokerageOrdered = true
            if bought >= units then break end
        end
        local take = math.min(units - bought, offer.units, math.floor(PlayerWallet.balance / math.max(1, landed)))
        if (offer.jumps or 0) == 0 then take = math.min(take, hangar:getRoomFor(itemId)) end
        local got, spent = 0, 0
        if take > 0 and offer.dock and self.liveMarket then
            got, spent = self.liveMarket.buyAt(offer.dock, itemId, take, offer.ask)
        elseif take > 0 and offer.ledger then
            offer.ledger.stock[itemId] = (offer.ledger.stock[itemId] or 0) - take
            got, spent = take, take * offer.ask
        end
        if got > 0 then
            local fee = got * (landed - offer.ask)
            PlayerWallet:remove(spent + fee, "Quartermaster: " .. name)
            if (offer.jumps or 0) == 0 then
                hangar:add(itemId, got)
            else
                record.inbound[#record.inbound + 1] = { itemId = itemId, units = got,
                    eta = offer.jumps * courier.secondsPerJump }
            end
            bought, cost = bought + got, cost + spent + fee
        end
    end
    if bought < units and canBroker and not brokerageOrdered then
        local bGot, bCost = self:orderBrokerageInput(key, itemId, units - bought, outpost.systemId, nil, nil)
        bought, cost = bought + bGot, cost + bCost
    end
    return bought, cost
end

--- The couriers on their way to a station move on; what has arrived goes
--- into storage (what does not fit waits aboard).
---@param key string
---@param dt number
---@param events { text: string, good?: boolean, alert?: string, kind?: string }[]
function Logistics:deliver(key, dt, events)
    local record = self.stations[key]
    if not record then return end
    local index = 1
    while index <= #record.outbound do
        local parcel = record.outbound[index]
        parcel.eta = parcel.eta - dt
        if parcel.eta <= 0 then
            -- Landed: the buyer stocks it and pays
            local lk = parcel.ledgerKey
            if lk then
                local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
                local ledger = GalaxyEconomy.stations[lk]
                if ledger then ledger.stock[parcel.itemId] = (ledger.stock[parcel.itemId] or 0) + parcel.units end
            end
            local item = Items:getDefinition(parcel.itemId)
            local label = parcel.wholesale and "Wholesale export: " or "Quartermaster sold "
            PlayerWallet:add(parcel.credits, label .. (item and item.displayName or "goods"))
            if parcel.wholesale and PlayerStations.isOwnedKey(key) then
                PlayerStations:recordExport(key, parcel.credits)
            end
            table.insert(record.bought, 1, { itemId = parcel.itemId, units = parcel.units, cost = parcel.credits,
                sold = true })
            while #record.bought > 8 do table.remove(record.bought) end
            events[#events + 1] = { text = string.format("A courier delivered %d %s to a buyer: %s.", parcel.units,
                item and item.displayName or "goods", PlayerWallet.format(parcel.credits)) }
            table.remove(record.outbound, index)
        else
            index = index + 1
        end
    end
    if #record.inbound == 0 then return end
    local hangar = factories():hangar(key)
    index = 1
    while index <= #record.inbound do
        local parcel = record.inbound[index]
        parcel.eta = parcel.eta - dt
        if parcel.eta <= 0 then
            local added = hangar:add(parcel.itemId, parcel.units)
            parcel.units = parcel.units - added
            if added > 0 then
                local item = Items:getDefinition(parcel.itemId)
                events[#events + 1] = { text = string.format("A courier delivered %d %s.", added,
                    item and item.displayName or "goods") }
            end
        end
        if parcel.units <= 0 then table.remove(record.inbound, index) else index = index + 1 end
    end
end

--- Note a buy in the Quartermaster's book.
---@param record LogisticsStation
---@param itemId integer
---@param units integer
---@param cost integer
---@param sold boolean|nil a sale, not a buy
local function note(record, itemId, units, cost, sold)
    table.insert(record.bought, 1, { itemId = itemId, units = units, cost = cost, sold = sold })
    while #record.bought > 8 do table.remove(record.bought) end
end

--- Whether a crew of the network has been sent after an item (the
--- Quartermaster gives them longer before buying it).
---@param key string
---@param itemId integer
---@return boolean
function Logistics:crewsOn(key, itemId)
    for _, other in ipairs(self:network(key)) do
        local record = self.stations[other]
        if record and (record.directed[itemId] or 0) > 0 then return true end
    end
    return false
end

--- Estimate landed cost for `count` units of `itemId` at `key`, using live
--- local offers, courier jump fees, regional input brokerage (if enabled), and
--- equilibrium price fallback for any unquoted remainder.
---@param key string
---@param itemId integer
---@param count number
---@param opts LogisticsMarginOpts|nil
---@return number
function Logistics:expectedInputCost(key, itemId, count, opts)
    if count <= 0 then return 0 end
    local overrides = opts and opts.inputUnitOverrides
    if overrides and overrides[itemId] ~= nil then
        return overrides[itemId] * count
    end
    local def = Items:getDefinition(itemId)
    local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
    local record = self.stations[key]
    local outpost = PlayerStations:byKey(key)
    local sysId = (opts and opts.systemId) or (outpost and outpost.systemId) or 1
    local galaxySystems = opts and opts.galaxySystems or nil
    local need = math.max(1, math.ceil(count))
    local bq = (record and record.inputBrokerage and Logistics.canUsePublicNetwork(key))
        and self:brokerageQuote(key, itemId, sysId, galaxySystems) or nil
    local inputQuote = opts and opts.inputQuote
    if inputQuote then
        local liveAsk = inputQuote(itemId)
        local hasLocal = liveAsk ~= nil and liveAsk > 0
        local hasBrokerage = bq ~= nil and bq.maxUnits > 0
        if hasLocal and hasBrokerage and liveAsk and bq then
            if liveAsk <= bq.price then
                return liveAsk * count
            end
            local bTake = math.min(need, bq.maxUnits)
            local totalCost = bTake * bq.price + (need - bTake) * liveAsk
            return totalCost * (count / need)
        elseif hasLocal and liveAsk then
            return liveAsk * count
        elseif hasBrokerage and bq then
            local bTake = math.min(need, bq.maxUnits)
            local totalCost = bTake * bq.price + (need - bTake) * base
            return totalCost * (count / need)
        end
        return base * count
    end
    local got, quotedCost = price(self:offers(sysId, itemId, self:perJump(key)), need, bq)
    ---@type number
    local totalCost = quotedCost
    if got < need then
        totalCost = totalCost + (need - got) * base
    end
    return totalCost * (count / need)
end

--- Estimate net unit revenue for `itemId` sold from `key`, matching
--- `Logistics:sellSurplus` outlets (live local bid, reachable GalaxyEconomy
--- bids net of courier jump fees, and `MarketSystem:wholesaleQuote`) after
--- sales tax.
---@param key string
---@param itemId integer
---@param opts LogisticsMarginOpts|nil
---@return number
function Logistics:expectedOutputNet(key, itemId, opts)
    local def = Items:getDefinition(itemId)
    local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
    local tax = Config.game.market.salesTax
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local outpost = PlayerStations:byKey(key)
    local sysId = (opts and opts.systemId) or (outpost and outpost.systemId) or 1
    local galaxySystems = opts and opts.galaxySystems or nil
    ---@type number|nil
    local bestGross = nil
    ---@type number|nil
    local localBid = nil
    local outputBid = opts and opts.outputBid
    if outputBid then
        localBid = outputBid(itemId)
        if localBid and localBid > 0 then
            bestGross = localBid
        end
    else
        local live = self.liveMarket
        local liveHere = live ~= nil and sysId == self.liveSystemId
        local perJump = self:perJump(key)
        local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
        local systems = { { id = sysId, jumps = 0 } }
        if Logistics.tradeNetwork() then
            for _, sys in ipairs(self:reach(sysId)) do
                if sys.jumps > 0 and sys.id ~= self.liveSystemId then systems[#systems + 1] = sys end
            end
        end
        for _, sys in ipairs(systems) do
            if sys.jumps == 0 and liveHere and live then
                local b = live.bid(sys.id, itemId)
                if b and b > 0 then
                    localBid = b
                    if not bestGross or b > bestGross then bestGross = b end
                end
            else
                for ledgerKey, ledger in pairs(GalaxyEconomy.stations) do
                    if ledger.systemId == sys.id and not ledger.isHideout
                        and not MarketSystem.playerRates(ledgerKey).embargo then
                        local bid = GalaxyEconomy:quote(ledger, itemId)
                        local wanted = math.floor((ledger.target[itemId] or 0) * 1.5 - (ledger.stock[itemId] or 0))
                        if bid and wanted > 0 then
                            local netBid = math.floor(bid) - math.ceil(bid * perJump * sys.jumps)
                            if netBid > 0 and (not bestGross or netBid > bestGross) then
                                bestGross = netBid
                            end
                        end
                    end
                end
            end
        end
    end
    if Logistics.canUsePublicNetwork(key) then
        local wq = MarketSystem:wholesaleQuote(key, itemId, sysId, localBid, galaxySystems)
        if wq and wq.maxUnits > 0 and (not bestGross or wq.price > bestGross) then
            bestGross = wq.price
        end
    end
    local gross = bestGross or base
    return gross * (1 - tax)
end

--- Evaluate live recipe profitability at `key` (modeled on NPC
--- `ProductionSystem` `evaluateRecipe`), comparing landed input cost against
--- net output revenue after sales tax.
---@param key string
---@param recipe ProductionDefinition
---@param opts LogisticsMarginOpts|nil
---@return boolean profitable, number profitRatio, number margin, number inCost, number outVal
function Logistics:evaluateRecipe(key, recipe, opts)
    local inCost = 0
    for _, entry in ipairs(recipe.inputs) do
        inCost = inCost + self:expectedInputCost(key, entry.item.id, entry.count, opts)
    end
    local outVal = 0
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group ~= "Waste" then
            outVal = outVal + self:expectedOutputNet(key, entry.item.id, opts) * entry.count
        end
    end
    local margin = outVal - inCost
    local profitRatio = (inCost > 0) and (outVal / inCost) or math.huge
    local minRatio = cfg().minProfitRatio or 1.0
    local profitable = (inCost <= 0) or (profitRatio >= minRatio)
    return profitable, profitRatio, margin, inCost, outVal
end

--- Check whether procuring `itemId` at `unitCost` remains profitable for at
--- least one automatable recipe in `key`'s network that consumes it. Items not
--- consumed by any automatable recipe (e.g., standalone kit or standing-order
--- items) are allowed through.
---@param key string
---@param itemId integer
---@param unitCost number
---@param opts LogisticsMarginOpts|nil
---@return boolean
function Logistics:isProcurementProfitable(key, itemId, unitCost, opts)
    local hasConsumer = false
    ---@type LogisticsMarginOpts
    local evalOpts = {
        systemId = opts and opts.systemId or nil,
        galaxySystems = opts and opts.galaxySystems or nil,
        inputUnitOverrides = { [itemId] = unitCost },
        inputQuote = opts and opts.inputQuote or nil,
        outputBid = opts and opts.outputBid or nil,
    }
    for _, other in ipairs(self:network(key)) do
        for _, recipe in ipairs(PlayerStations:recipes(other)) do
            if Logistics.automatable(recipe) then
                local usesItem = false
                for _, entry in ipairs(recipe.inputs) do
                    if entry.item.id == itemId then
                        usesItem = true
                        break
                    end
                end
                if usesItem then
                    hasConsumer = true
                    if self:evaluateRecipe(other, recipe, evalOpts) then
                        return true
                    end
                end
            end
        end
    end
    return not hasConsumer
end

--- The Quartermaster's round, after a plan: what the network still wants
--- and nobody can make, bought once it has been short long enough (longer
--- when crews were sent after it); the dear buys asked about; then the
--- surplus sold, if the player said so.
---@param key string the Quartermaster's station
---@param elapsed number game seconds since the last round
---@param events { text: string, good?: boolean, alert?: string, kind?: string }[]
function Logistics:supply(key, elapsed, events)
    local record = self:at(key)
    local q = cfg().quartermaster
    local outpost = PlayerStations:byKey(key)
    if not outpost then return end
    -- What the network wants, the most short of each, less what couriers bring
    ---@type table<integer, integer>
    local wants = {}
    for _, other in ipairs(self:network(key)) do
        local o = self.stations[other]
        for id, n in pairs(o and o.wants or {}) do wants[id] = math.max(wants[id] or 0, math.ceil(n)) end
    end
    for _, parcel in ipairs(record.inbound) do
        if wants[parcel.itemId] then wants[parcel.itemId] = wants[parcel.itemId] - parcel.units end
    end
    for id, n in pairs(wants) do
        if n <= 0 then wants[id] = nil end
    end
    for id in pairs(record.shortFor) do
        if not wants[id] then record.shortFor[id] = nil end
    end
    -- Asks no longer wanted go
    local index = #record.approvals
    while index >= 1 do
        if not wants[record.approvals[index].itemId] then table.remove(record.approvals, index) end
        index = index - 1
    end
    ---@type integer[]
    local ids = {}
    for id in pairs(wants) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        record.shortFor[id] = (record.shortFor[id] or 0) + elapsed
        local grace = self:crewsOn(key, id) and q.grace * q.crewGrace or q.grace
        if record.shortFor[id] >= grace and not record.denied[id] then
            local offers = self:offers(outpost.systemId, id, self:perJump(key))
            local bq = (record.inputBrokerage and Logistics.canUsePublicNetwork(key))
                and self:brokerageQuote(key, id, outpost.systemId) or nil
            local units, cost = price(offers, wants[id], bq)
            local item = Items:getDefinition(id)
            local name = item and item.displayName or "goods"
            local pending = nil
            for _, a in ipairs(record.approvals) do
                if a.itemId == id then pending = a end
            end
            if units <= 0 then
                record.stalls[#record.stalls + 1] = { itemId = id, text = "none for sale within reach" }
            elseif cost <= record.threshold then
                local unitCost = cost / math.max(1, units)
                if not self:isProcurementProfitable(key, id, unitCost, { systemId = outpost.systemId }) then
                    record.stalls[#record.stalls + 1] = { itemId = id,
                        text = "paused: input price exceeds output margin" }
                else
                    local bought, paid = self:buy(key, id, units)
                    if bought > 0 then
                        record.shortFor[id] = nil
                        note(record, id, bought, paid)
                        events[#events + 1] = { text = string.format("Quartermaster bought %d %s for %s.", bought, name,
                            PlayerWallet.format(paid)) }
                    end
                end
            elseif pending then
                pending.units, pending.cost = units, cost
            else
                record.approvals[#record.approvals + 1] = { id = self.nextApproval, itemId = id, units = units,
                    cost = cost }
                self.nextApproval = self.nextApproval + 1
                events[#events + 1] = { alert = "STALLED", text = string.format(
                    "%s: the Quartermaster asks to buy %d %s for %s (the Logistics tab).", outpost.name, units, name,
                    PlayerWallet.format(cost)) }
            end
        end
    end
    if record.sellSurplus then self:sellSurplus(key, events) end
end

--- What a station holds over what it keeps of an item: everything over
--- `keepFactor` times its target, or over `keepMin` of what has none. Ships,
--- modules and weapons are never surplus.
---@param key string
---@return { item: ItemDefinition, units: integer }[]
function Logistics:surplus(key)
    local s = cfg().surplus
    local keys = self:network(key)
    local floors, reserved = self:ordered(key, keys)
    ---@type { item: ItemDefinition, units: integer }[]
    local out = {}
    for _, row in ipairs(factories():hangar(key):list()) do
        if not Logistics.isFinal(row.item) and row.item.group ~= "Waste" then
            local target = self:target(key, row.item.id, floors, reserved, keys)
            local keep = math.max(math.ceil(target * s.keepFactor), s.keepMin)
            if row.units > keep then out[#out + 1] = { item = row.item, units = row.units - keep } end
        end
    end
    return out
end

--- Sell the surplus to the stations of this system that bid for it, down to
--- `surplus.minPriceShare` of each item's base price (the system's sales tax
--- paid on it).
---@param key string
---@param events { text: string, good?: boolean, alert?: string, kind?: string }[]
function Logistics:sellSurplus(key, events)
    local outpost = PlayerStations:byKey(key)
    if not outpost then return end
    local record = self:at(key)
    local s = cfg().surplus
    local courier = cfg().courier
    local tax = Config.game.market.salesTax
    local hangar = factories():hangar(key)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local live = self.liveMarket
    local liveHere = live ~= nil and outpost.systemId == self.liveSystemId
    local perJump = self:perJump(key)
    -- The systems sold to: this one, and with the Trade Network those
    -- within courier reach (not the one in the scene, whose docks trade live)
    local systems = { { id = outpost.systemId, jumps = 0 } }
    if Logistics.tradeNetwork() then
        for _, sys in ipairs(self:reach(outpost.systemId)) do
            if sys.jumps > 0 and sys.id ~= self.liveSystemId then systems[#systems + 1] = sys end
        end
    end
    for _, row in ipairs(self:surplus(key)) do
        local id = row.item.id
        local floor = math.max(1, math.floor((row.item.startEquilibriumPrice or 10) * s.minPriceShare))
        -- Every buyer, by what a unit fetches here: the bid, less the
        -- courier's fee for every jump between
        ---@type { net: number, jumps: integer, live?: boolean, ledger?: GalaxyLedger, ledgerKey?: string, wanted?: integer }[]
        local outlets = {}
        for _, sys in ipairs(systems) do
            if sys.jumps == 0 and liveHere and live then
                outlets[#outlets + 1] = { net = live.bid(sys.id, id) or floor, jumps = 0, live = true }
            else
                for ledgerKey, ledger in pairs(GalaxyEconomy.stations) do
                    if ledger.systemId == sys.id and not ledger.isHideout
                        and not MarketSystem.playerRates(ledgerKey).embargo then
                        local bid = GalaxyEconomy:quote(ledger, id)
                        local wanted = math.floor((ledger.target[id] or 0) * 1.5 - (ledger.stock[id] or 0))
                        for _, parcel in ipairs(record.outbound) do
                            if parcel.ledgerKey == ledgerKey and parcel.itemId == id then wanted = wanted - parcel.units end
                        end
                        if bid and wanted > 0 then
                            local net = math.floor(bid) - math.ceil(bid * perJump * sys.jumps)
                            if net >= floor then
                                outlets[#outlets + 1] = { net = net, jumps = sys.jumps, ledger = ledger,
                                    ledgerKey = ledgerKey, wanted = wanted }
                            end
                        end
                    end
                end
            end
        end
        table.sort(outlets, function(a, b)
            if a.net ~= b.net then return a.net > b.net end
            return a.jumps < b.jumps
        end)
        local sold, gross, shipped = 0, 0, 0
        for _, outlet in ipairs(outlets) do
            local left = row.units - sold - shipped
            if left <= 0 then break end
            if outlet.live and live then
                local n, g = live.sell(outpost.systemId, id, left, floor)
                sold, gross = sold + n, gross + g
            else
                ---@type integer
                local n = math.min(left, outlet.wanted or 0)
                if outlet.jumps == 0 and outlet.ledger then
                    outlet.ledger.stock[id] = (outlet.ledger.stock[id] or 0) + n
                    sold, gross = sold + n, gross + n * outlet.net
                elseif outlet.ledgerKey then
                    local credits = math.floor(n * outlet.net)
                    record.outbound[#record.outbound + 1] = { itemId = id, units = n,
                        credits = credits - math.floor(credits * tax),
                        eta = outlet.jumps * courier.secondsPerJump, ledgerKey = outlet.ledgerKey }
                    shipped = shipped + n
                end
            end
        end
        if sold + shipped > 0 then hangar:remove(id, sold + shipped) end
        -- Clear any remaining surplus into the regional wholesale export channel
        local remaining = row.units - sold - shipped
        if remaining > 0 and Logistics.canUsePublicNetwork(key) then
            local localBid = liveHere and live and live.bid(outpost.systemId, id) or nil
            local wUnits = MarketSystem:wholesaleExport(key, id, remaining, outpost.systemId, { localBid = localBid })
            if wUnits > 0 then
                shipped = shipped + wUnits
            end
        end
        if sold > 0 then
            local net = math.floor(gross) - math.floor(gross * tax)
            PlayerWallet:add(net, "Quartermaster sold " .. row.item.displayName)
            note(record, id, sold, net, true)
            events[#events + 1] = { text = string.format("Quartermaster sold %d surplus %s for %s.", sold,
                row.item.displayName, PlayerWallet.format(net)) }
        end
        if shipped > 0 then
            events[#events + 1] = { text = string.format("Quartermaster shipped %d surplus %s to buyers nearby.",
                shipped, row.item.displayName) }
        end
    end
end

--- Approve an ask: the buy goes ahead now, at today's prices.
---@param key string
---@param id integer
---@return boolean bought, string|nil reason
function Logistics:approve(key, id)
    local record = self.stations[key]
    local outpost = PlayerStations:byKey(key)
    for index, a in ipairs(record and record.approvals or {}) do
        if a.id == id and outpost then
            local bq = (record and record.inputBrokerage and Logistics.canUsePublicNetwork(key))
                and self:brokerageQuote(key, a.itemId, outpost.systemId) or nil
            local units, cost = price(self:offers(outpost.systemId, a.itemId, self:perJump(key)), a.units, bq)
            if units <= 0 then return false, "none for sale within reach now" end
            if not PlayerWallet:has(cost) then return false, "not enough credits" end
            local bought, paid = self:buy(key, a.itemId, units)
            if bought <= 0 then return false, "no room in storage" end
            table.remove(record.approvals, index)
            record.shortFor[a.itemId] = nil
            note(record, a.itemId, bought, paid)
            return true
        end
    end
    return false, "no such ask"
end

------------------------------------------------------------------------------
-- The Crew chief

--- Hire a Crew chief here, for the crews homed at this station.
---@param key string
---@return boolean hired, string|nil reason
function Logistics:hireCrewChief(key)
    if not PlayerStations.isOwnedKey(key) then return false, "a Crew Chief works at your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    local record = self:at(key)
    if record.crewChief then return false, "this station has a Crew Chief" end
    if not PlayerWallet:remove(cfg().crewChief.hire, "Crew Chief hired") then return false, "not enough credits" end
    factories():at(key)
    record.crewChief = true
    record.clock = cfg().planEvery
    return true
end

--- Let the Crew chief go: the crews go back to the orders they had.
---@param key string
---@return boolean
function Logistics:dismissCrewChief(key)
    local record = self.stations[key]
    if not record or not record.crewChief then return false end
    record.crewChief = false
    record.xp.crewChief = 0
    self:directCrews(key)
    return true
end

--- The miners and harvesters homed at a station, by id.
---@param key string
---@return PlayerUnit[]
function Logistics.crewsAt(key)
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    ---@type PlayerUnit[]
    local out = {}
    for _, unit in pairs(PlayerForces.units) do
        if unit.homeKey == key and (unit.kind == PlayerForces.Kind.Miner or unit.kind == PlayerForces.Kind.Harvester) then
            out[#out + 1] = unit
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- What a crew can bring in where it works: a miner its system's belt
--- ores, a harvester the gas and salvage of its system's danger.
---@param unit PlayerUnit
---@return table<integer, boolean>
local function within(unit)
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    ---@type table<integer, boolean>
    local out = {}
    if unit.kind == PlayerForces.Kind.Miner then
        local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
        local sys = GalaxyEconomy.systems[unit.systemId]
        for _, id in ipairs(sys and sys.oreIds or {}) do out[id] = true end
    else
        -- Whatever the systems a harvester can go to have
        local kc = PlayerForces.configOf(PlayerForces.Kind.Harvester)
        PlayerForces.galaxy = PlayerForces.galaxy or Logistics.galaxy
        for _, sys in ipairs(PlayerForces.around(unit.systemId, (kc and kc.maxJumps) or 2)) do
            for _, id in ipairs((PlayerForces.harvestableIn(sys.id))) do out[id] = true end
        end
    end
    return out
end

--- The Crew chief's round, after a plan: each crew homed here is sent after
--- one of the raw materials the network is short of that it can bring in,
--- the shortest first and the crews shared out among them, to deposit it
--- here. A crew with nothing wanted goes back to its own orders.
---@param key string
function Logistics:directCrews(key)
    local record = self.stations[key]
    if not record then return end
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    record.directed = {}
    local active = record.crewChief and not record.unpaid and Logistics.unlocked()
    ---@type table<integer, number>
    local wants = {}
    if active then
        for _, other in ipairs(self:network(key)) do
            local o = self.stations[other]
            for id, n in pairs(o and o.wants or {}) do wants[id] = math.max(wants[id] or 0, n) end
            for _, parcel in ipairs(o and o.inbound or {}) do
                if wants[parcel.itemId] then wants[parcel.itemId] = wants[parcel.itemId] - parcel.units end
            end
        end
    end
    ---@type table<string, integer>
    local shared = {}
    for _, unit in ipairs(Logistics.crewsAt(key)) do
        ---@type integer[]
        local list = {}
        for id in pairs(within(unit)) do
            if (wants[id] or 0) > 0 then list[#list + 1] = id end
        end
        table.sort(list, function(a, b)
            if wants[a] ~= wants[b] then return wants[a] > wants[b] end
            return a < b
        end)
        if #list > 0 then
            -- Shared out: the next crew of a kind takes the next item
            local n = (shared[unit.kind] or 0) + 1
            shared[unit.kind] = n
            local id = list[((n - 1) % #list) + 1]
            unit.focus = id
            record.directed[id] = (record.directed[id] or 0) + 1
            if unit.order ~= PlayerForces.Order.Deposit then
                unit.chiefOrder = unit.chiefOrder or unit.order
                unit.order = PlayerForces.Order.Deposit
            end
        else
            unit.focus = nil
            if unit.chiefOrder then
                unit.order = unit.chiefOrder
                unit.chiefOrder = nil
            end
        end
        PlayerForces.route(unit)
    end
end

--- Refuse an ask: not asked again for a while.
---@param key string
---@param id integer
function Logistics:deny(key, id)
    local record = self.stations[key]
    for index, a in ipairs(record and record.approvals or {}) do
        if a.id == id then
            table.remove(record.approvals, index)
            record.denied[a.itemId] = cfg().quartermaster.denyFor
            record.shortFor[a.itemId] = nil
            return
        end
    end
end

------------------------------------------------------------------------------
-- Orders

--- Whether an item is final assembly: a ship, module or weapon.
---@param item ItemDefinition
---@return boolean
function Logistics.isFinal(item)
    if item.group == "Module" or item.group == "Weapon" then return true end
    for _, recipe in ipairs(Productions:getAll()) do
        if recipe.class == ProductionDefinition.Class.Hullworks and makes(recipe, item.id) > 0 then return true end
    end
    return false
end

--- The recipe a station builds a final item with, if its lines can.
---@param key string
---@param itemId integer
---@return ProductionDefinition|nil
function Logistics.kitRecipe(key, itemId)
    for _, recipe in ipairs(PlayerStations:recipes(key)) do
        if not Logistics.automatable(recipe) and makes(recipe, itemId) > 0 then return recipe end
    end
    return nil
end

---@param a ItemDefinition
---@param b ItemDefinition
---@return boolean
local function byDisplayName(a, b)
    return a.displayName < b.displayName
end

--- What can be ordered here: the final items its lines build (kits), and
--- the goods its Foremen can make (standing orders), each by name.
---@param key string
---@return ItemDefinition[] kits, ItemDefinition[] goods
function Logistics.orderable(key)
    ---@type ItemDefinition[]
    local kits = {}
    ---@type ItemDefinition[]
    local goods = {}
    ---@type table<integer, boolean>
    local seen = {}
    for _, recipe in ipairs(PlayerStations:recipes(key)) do
        local auto = Logistics.automatable(recipe)
        for _, entry in ipairs(recipe.outputs) do
            local item = entry.item
            if not seen[item.id] and item.group ~= "Waste" then
                seen[item.id] = true
                if auto then goods[#goods + 1] = item
                elseif entry == recipe.outputs[1] then kits[#kits + 1] = item end
            end
        end
    end
    table.sort(kits, byDisplayName)
    table.sort(goods, byDisplayName)
    return kits, goods
end

--- Place an order here: a kit of `count` of a final item, or a standing
--- order keeping `count` of a good (one per good: a new one replaces it).
---@param key string
---@param kind "kit"|"stock"
---@param itemId integer
---@param count integer
---@return boolean placed, string|nil reason
function Logistics:order(key, kind, itemId, count)
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    if not PlayerStations.isOwnedKey(key) then return false, "orders are for your own stations" end
    if count < 1 then return false, "order at least one" end
    if kind == "kit" and not Logistics.kitRecipe(key, itemId) then
        return false, "this station's lines do not build that"
    end
    local record = self:at(key)
    if kind == "stock" then
        for _, order in ipairs(record.orders) do
            if order.kind == "stock" and order.itemId == itemId then
                order.count = count
                record.clock = cfg().planEvery
                return true
            end
        end
    end
    record.orders[#record.orders + 1] = { id = self.nextOrder, kind = kind, itemId = itemId, count = count }
    self.nextOrder = self.nextOrder + 1
    record.clock = cfg().planEvery -- (planned at once)
    return true
end

--- Take an order back.
---@param key string
---@param id integer
---@return boolean
function Logistics:cancel(key, id)
    local record = self.stations[key]
    for index, order in ipairs(record and record.orders or {}) do
        if order.id == id then
            table.remove(record.orders, index)
            return true
        end
    end
    return false
end

--- Why the Foremen are not making an item here, if they said at their last
--- plan.
---@param key string
---@param itemId integer
---@return string|nil
function Logistics:why(key, itemId)
    local record = self.stations[key]
    for _, stall in ipairs(record and record.stalls or {}) do
        if stall.itemId == itemId then return stall.text end
    end
    return nil
end

--- How a kit order stands: whether all of it is in storage (the kits
--- before it in the list served first), and if not, the first input short
--- and how many.
---@param key string
---@param order LogisticsOrder
---@param network string[]|nil
---@return boolean ready, ItemDefinition|nil short, integer|nil missing
function Logistics:kitStatus(key, order, network)
    local recipe = Logistics.kitRecipe(key, order.itemId)
    if not recipe then return false, nil, nil end
    local hangar = factories():hangar(key)
    ---@type table<integer, integer>
    local used = {}
    for _, other in ipairs(network or self:network(key)) do
        local record = self.stations[other]
        for _, o in ipairs(record and record.orders or {}) do
            if o == order then break end
            local r = o.kind == "kit" and Logistics.kitRecipe(other, o.itemId)
            for _, entry in ipairs(r and r.inputs or {}) do
                used[entry.item.id] = (used[entry.item.id] or 0) + entry.count * o.count
            end
        end
    end
    for _, entry in ipairs(recipe.inputs) do
        local need = entry.count * order.count
        local have = math.max(0, hangar:count(entry.item.id) - (used[entry.item.id] or 0))
        if have < need then return false, entry.item, need - have end
    end
    return true, nil, nil
end

--- Build a ready kit: its runs go on a line of the player's own here (final
--- assembly is theirs), and the order is done.
---@param key string
---@param id integer
---@return boolean built, string|nil reason
function Logistics:build(key, id)
    local record = self.stations[key]
    for index, order in ipairs(record and record.orders or {}) do
        if order.id == id then
            local recipe = Logistics.kitRecipe(key, order.itemId)
            if not recipe then return false, "this station's lines do not build that" end
            if not self:kitStatus(key, order) then return false, "the kit is not ready" end
            local ok, why = factories():lease(key, recipe.id, order.count)
            if not ok then return false, why end
            table.remove(record.orders, index)
            return true
        end
    end
    return false, "no such order"
end

------------------------------------------------------------------------------
-- Saving


------------------------------------------------------------------------------
-- The Security chief

--- Hire a Security chief here, for the warships and crews homed at this
--- station.
---@param key string
---@return boolean hired, string|nil reason
function Logistics:hireSecurity(key)
    if not PlayerStations.isOwnedKey(key) then return false, "a Security Chief works at your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    local record = self:at(key)
    if record.security then return false, "this station has a Security Chief" end
    if not PlayerWallet:remove(cfg().security.hire, "Security Chief hired") then return false, "not enough credits" end
    factories():at(key)
    record.security = true
    self:directSecurity(key)
    return true
end

--- Let the Security chief go: the warships go back to their own orders.
---@param key string
---@return boolean
function Logistics:dismissSecurity(key)
    local record = self.stations[key]
    if not record or not record.security then return false end
    record.security = false
    record.xp.security = 0
    self:directSecurity(key)
    return true
end

--- How many of the station's warships escort its crews.
---@param key string
---@param posture "crews"|"split"|"station"
function Logistics:setPosture(key, posture)
    self:at(key).posture = posture
    self:directSecurity(key)
end

--- The warships homed at a station that a Security chief can send (not
--- those flying with the player), by id.
---@param key string
---@return PlayerUnit[]
function Logistics.warshipsAt(key)
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    ---@type PlayerUnit[]
    local out = {}
    for _, unit in pairs(PlayerForces.units) do
        if unit.homeKey == key and PlayerForces.isCombat(unit.kind) and unit.order ~= PlayerForces.Order.Escort then
            out[#out + 1] = unit
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- The crews homed at a station that can be ambushed at work: miners,
--- harvesters and traders (not station hands), the most dangerous first.
---@param key string
---@return PlayerUnit[]
function Logistics.exposedAt(key)
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    ---@type PlayerUnit[]
    local out = {}
    ---@type table<integer, integer>
    local danger = {}
    for _, unit in pairs(PlayerForces.units) do
        if unit.homeKey == key and not PlayerForces.isCombat(unit.kind) and unit.kind ~= PlayerForces.Kind.Worker then
            local h = PlayerForces.dangerOf(unit)
            if (PlayerForces.ambushChance(h)) > 0 then
                out[#out + 1] = unit
                danger[unit.id] = h
            end
        end
    end
    table.sort(out, function(a, b)
        if danger[a.id] ~= danger[b.id] then return danger[a.id] > danger[b.id] end
        return a.id < b.id
    end)
    return out
end

--- The Security chief's round: the posture's share of the station's
--- warships each escort a crew (`ward`), the most dangerous work first;
--- the rest keep their own orders (guarding, patrolling). Without one, or
--- unpaid, no warship is sent with a crew.
---@param key string
function Logistics:directSecurity(key)
    local record = self.stations[key]
    if not record then return end
    local ships = Logistics.warshipsAt(key)
    local crews = Logistics.exposedAt(key)
    local active = record.security and not record.unpaid and Logistics.unlocked()
    local share = ({ crews = 1, split = 0.5, station = 0 })[record.posture] or 0.5
    local sent = active and #crews > 0 and math.ceil(#ships * share) or 0
    for index, ship in ipairs(ships) do
        ship.ward = index <= sent and crews[((index - 1) % #crews) + 1].id or nil
    end
end

--- How well a crew is escorted off-screen: the chance an ambush on it is
--- beaten off, and one of its escorts.
---@param unit PlayerUnit
---@return number cover, PlayerUnit|nil escort
function Logistics:coverOf(unit)
    local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
    local record = self.stations[unit.homeKey]
    if not (record and record.security and not record.unpaid) then return 0, nil end
    local n, escort = 0, nil
    for _, ship in pairs(PlayerForces.units) do
        if ship.ward == unit.id then
            n = n + 1
            escort = escort or ship
        end
    end
    local each = math.min(0.95, cfg().security.escortCover + Logistics.rank(record, "security") * cfg().skill.escortCover)
    return 1 - (1 - each) ^ n, escort
end

--- Put a loss (or an ambush beaten off) in the Security chief's report at
--- the unit's home, if it has one.
---@param unit PlayerUnit
---@param where string
---@param now number
---@param repelled boolean|nil
function Logistics:reportLoss(unit, where, now, repelled)
    local record = unit.homeKey and self.stations[unit.homeKey]
    if not (record and record.security) then return end
    if repelled then record.repelled = record.repelled + 1 end
    table.insert(record.losses, 1, { name = unit.name, kind = unit.kind, where = where, at = now, repelled = repelled })
    while #record.losses > 10 do table.remove(record.losses) end
end

---@return LogisticsSave
function Logistics:snapshot()
    ---@type table<string, LogisticsStationSave>
    local out = {}
    for key, record in pairs(self.stations) do
        ---@type table<string, number>
        local use = {}
        for id, rate in pairs(record.use) do use[tostring(id)] = rate end
        ---@type table<string, number>
        local taken = {}
        for id, n in pairs(record.taken) do taken[tostring(id)] = n end
        ---@type LogisticsOrder[]
        local orders = {}
        for _, order in ipairs(record.orders) do
            orders[#orders + 1] = { id = order.id, kind = order.kind, itemId = order.itemId, count = order.count }
        end
        ---@type table<string, number>
        local shortFor = {}
        ---@type table<string, number>
        local denied = {}
        for id, s in pairs(record.shortFor) do shortFor[tostring(id)] = s end
        for id, s in pairs(record.denied) do denied[tostring(id)] = s end
        ---@type LogisticsInboundParcel[]
        local inbound = {}
        for _, parcel in ipairs(record.inbound) do
            inbound[#inbound + 1] = { itemId = parcel.itemId, units = parcel.units, eta = parcel.eta,
                brokerage = parcel.brokerage }
        end
        ---@type LogisticsLoss[]
        local losses = {}
        for _, l in ipairs(record.losses) do
            losses[#losses + 1] = { name = l.name, kind = l.kind, where = l.where, at = l.at, repelled = l.repelled }
        end
        ---@type LogisticsShipment[]
        local outbound = {}
        for _, p in ipairs(record.outbound) do
            outbound[#outbound + 1] = { itemId = p.itemId, units = p.units, credits = p.credits, eta = p.eta,
                ledgerKey = p.ledgerKey, wholesale = p.wholesale, systemId = p.systemId }
        end
        ---@type LogisticsApproval[]
        local approvals = {}
        for _, a in ipairs(record.approvals) do
            approvals[#approvals + 1] = { id = a.id, itemId = a.itemId, units = a.units, cost = a.cost }
        end
        out[key] = { ---@type LogisticsStationSave
            foremen = record.foremen, use = use, taken = taken, clock = record.clock,
            owed = record.owed, unpaid = record.unpaid, orders = orders, quartermaster = record.quartermaster,
            threshold = record.threshold, approvals = approvals, shortFor = shortFor, denied = denied,
            inbound = inbound, outbound = outbound, sellSurplus = record.sellSurplus,
            inputBrokerage = record.inputBrokerage, crewChief = record.crewChief,
            security = record.security, posture = record.posture, losses = losses, repelled = record.repelled,
            xp = { foremen = record.xp.foremen, quartermaster = record.xp.quartermaster,
                crewChief = record.xp.crewChief, security = record.xp.security }, role = record.role }
    end
    return { stations = out, nextOrder = self.nextOrder, nextApproval = self.nextApproval }
end

---@param saved LogisticsSave|nil
function Logistics:restore(saved)
    self.stations = {}
    self.nextOrder = saved and saved.nextOrder or 1
    self.nextApproval = saved and saved.nextApproval or 1
    for key, s in pairs(saved and saved.stations or {}) do
        local keepRented = s.inputBrokerage == true
            or #(s.inbound or {}) > 0
            or #(s.outbound or {}) > 0
        if PlayerStations:byKey(key) or keepRented then
            local record = self:at(key)
            record.foremen = s.foremen or 0
            for id, rate in pairs(s.use or {}) do
                local num = tonumber(id)
                if num then record.use[math.floor(num)] = rate end
            end
            for id, n in pairs(s.taken or {}) do
                local num = tonumber(id)
                if num then record.taken[math.floor(num)] = n end
            end
            record.clock = s.clock or 0
            record.owed = s.owed or 0
            record.unpaid = s.unpaid == true
            for _, order in ipairs(s.orders or {}) do record.orders[#record.orders + 1] = order end
            record.quartermaster = s.quartermaster == true
            record.threshold = s.threshold or record.threshold
            for _, a in ipairs(s.approvals or {}) do record.approvals[#record.approvals + 1] = a end
            for id, v in pairs(s.shortFor or {}) do
                local num = tonumber(id)
                if num then record.shortFor[math.floor(num)] = v end
            end
            for id, v in pairs(s.denied or {}) do
                local num = tonumber(id)
                if num then record.denied[math.floor(num)] = v end
            end
            for _, parcel in ipairs(s.inbound or {}) do record.inbound[#record.inbound + 1] = parcel end
            for _, parcel in ipairs(s.outbound or {}) do record.outbound[#record.outbound + 1] = parcel end
            record.sellSurplus = s.sellSurplus == true
            record.inputBrokerage = s.inputBrokerage == true
            record.crewChief = s.crewChief == true
            record.security = s.security == true
            record.posture = s.posture
            for _, l in ipairs(s.losses or {}) do record.losses[#record.losses + 1] = l end
            record.repelled = s.repelled
            record.xp = s.xp
            record.role = s.role
        end
    end
end

return Logistics
