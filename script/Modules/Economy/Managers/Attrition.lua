local Items = require("Shared.Registries.Items")

--- What the fighting costs the economy (Config.game.attrition).
---
--- A ship shot down in the system the player is in opens a rebuild order at
--- one of its faction's stations there -- a lawful ship at the lawful
--- stations, a pirate at the system's hideout (Config.game.hideouts), if it
--- has one -- for the parts its role takes to build
--- again (`attrition.losses`, by role), counted out item by item. While the
--- order is open:
---
---  * the station wants those parts on top of what it usually keeps
---    (StationTradeSystem:targetStock asks `wanted`), so it trades them,
---    bids for them over the odds and its own lines make more of them;
---  * the parts are taken out of its stock as they arrive -- from its lines,
---    from the player's sales and procure contracts, from anyone -- so the
---    shelves stay short and the price stays up until the order is filled;
---  * the role's replacement does not arrive (NpcSystem:replenishOne asks
---    `open`) until the ship is built: a system the player keeps supplied
---    gets its patrols back sooner.
---
--- The parts nobody brings are shipped in from outside after `maxWait`, so a
--- system that cannot make a pulse turret is slow to recover, not lost. A
--- hideout's parts come with the pirate merchants and the plunder the
--- pirates bring home (Manifests): hunt them and the pirates are slow to
--- come back.
---
--- The gate haulers bring no part an order is waiting for, and take none
--- of what it wants out (Freight). The ledger is
--- the live system's only: it goes with the system when the player leaves.
--- A station's order for the parts of a ship it lost.
---@class (exact) AttritionOrder
---@field id integer
---@field role string the role of the ship lost
---@field label string|nil the lost ship's name
---@field station Entity where it is built
---@field needs table<integer, integer> itemId -> units still to come
---@field items ItemDefinition[] the parts, in the bill's order
---@field age number seconds open
---@field buildLeft number|nil seconds of building left, once it has every part
---@field value number what its parts are worth
---@field shippedIn boolean|nil closed without being built here

---@class (exact) AttritionStats
---@field opened integer
---@field built integer
---@field shippedIn integer
---@field partsValue number
---@field buildSeconds number
---@field funded? number
---@field bought? number

---@class (exact) Attrition
---@field orders AttritionOrder[]
---@field nextId integer
---@field lastMerchantAt table<StationEntity, number>
---@field wantedAt table<StationEntity, table<integer, integer>>
---@field funds table<StationEntity, number>
---@field stats AttritionStats|nil
---@field bill fun(role: string): { item: ItemDefinition, count: integer }[]|nil
---@field rebuilds fun(role: string): boolean
---@field describe fun(order: AttritionOrder): string
local Attrition = {
    ---@type AttritionOrder[] the open orders, oldest first
    orders = {},
    nextId = 1,
    ---@type table<StationEntity, table<integer, integer>> station -> itemId -> units still wanted
    wantedAt = {},
    ---@type table<StationEntity, number> station -> credits put by for parts (a hideout's fenced plunder)
    funds = {},
    ---@type table<Entity, number> station -> simTime of last pirate merchant part delivery
    lastMerchantAt = {},
    ---@type AttritionStats|nil
    stats = nil,
}

local function cfg() return Config.game.attrition end

--- A new game, or a new system.
function Attrition:reset()
    self.orders = {}
    self.nextId = 1
    self.wantedAt = {}
    self.funds = {}
    self.lastMerchantAt = {}
    self.stats = { opened = 0, built = 0, shippedIn = 0, partsValue = 0, buildSeconds = 0 }
end
Attrition:reset()

--- What rebuilding a ship of a role takes: `{ item, count }` each, or nil
--- for a role that is not rebuilt here (pirates come from outside).
---@param role string
---@return { item: ItemDefinition, count: integer }[]|nil
function Attrition.bill(role)
    local c = cfg()
    local losses = c and c.losses and c.losses[role]
    if not losses then return nil end
    ---@type { item: ItemDefinition, count: integer }[]
    local out = {}
    for _, entry in ipairs(losses) do
        local def = Items:getByName(entry[1])
        if def then
            out[#out + 1] = { item = def, count = entry[2] }
        else
            Log.Warn("Attrition: no item '%s' (Config.game.attrition.losses.%s)", tostring(entry[1]), role)
        end
    end
    return #out > 0 and out or nil
end

--- Whether a destroyed ship of a role opens an order at all.
---@param role string
---@return boolean
function Attrition.rebuilds(role)
    local c = cfg()
    return c ~= nil and c.enabled ~= false and c.losses ~= nil and c.losses[role] ~= nil
end

--- What one unit of an item is worth, for the stats and the contracts.
---@param def ItemDefinition
---@return number
local function valueOf(def)
    return def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

---@param self Attrition
---@param station Entity
---@param itemId integer
---@param units integer more wanted
local function addWanted(self, station, itemId, units)
    local at = self.wantedAt[station]
    if not at then
        at = {}
        self.wantedAt[station] = at
    end
    local left = (at[itemId] or 0) + units
    at[itemId] = left > 0 and left or nil
end

---@param self Attrition
---@param station Entity
---@param itemId integer
---@param units integer fewer wanted (no fewer than none)
local function removeWanted(self, station, itemId, units)
    local at = self.wantedAt[station]
    if not at then return end
    local left = (at[itemId] or 0) - units
    at[itemId] = left > 0 and left or nil
end

--- A ship of `role` was shot down: open its rebuild order at the station
--- with the fewest open orders (the first such, so it is repeatable).
---@param role string
---@param stations Entity[] the system's NPC stations
---@param label string|nil the lost ship's name, for the news
---@return AttritionOrder|nil order
function Attrition:lose(role, stations, label)
    if not Attrition.rebuilds(role) then return nil end
    local bill = Attrition.bill(role)
    if not bill then return nil end
    ---@type Entity|nil
    local best
    ---@type integer|nil
    local fewest
    for _, station in ipairs(stations or {}) do
        if station:isValid() then
            local n = 0
            for _, order in ipairs(self.orders) do
                if order.station == station then n = n + 1 end
            end
            if not fewest or n < fewest then best, fewest = station, n end
        end
    end
    if not best then return nil end
    -- Too many open at once: the rest are written off (shipped in at once),
    -- so a massacre cannot lock a system's every ship out for good
    if #self.orders >= cfg().maxOpen then
        self.stats.shippedIn = self.stats.shippedIn + 1
        return nil
    end

    ---@type AttritionOrder
    local order = {
        id = self.nextId, role = role, label = label, station = best,
        needs = {}, items = {}, age = 0, buildLeft = nil, value = 0,
    }
    self.nextId = self.nextId + 1
    for _, entry in ipairs(bill) do
        if not order.needs[entry.item.id] then order.items[#order.items + 1] = entry.item end
        order.needs[entry.item.id] = (order.needs[entry.item.id] or 0) + entry.count
        order.value = order.value + valueOf(entry.item) * entry.count
        addWanted(self, best, entry.item.id, entry.count)
    end
    self.orders[#self.orders + 1] = order
    self.stats.opened = self.stats.opened + 1
    -- It deals in the parts now: its book is made again with them
    require("Modules.Economy.Systems.StationTradeSystem"):invalidate(best)
    return order
end

--- Credits put by at a station to buy the parts its orders want: a
--- hideout's fence sells the plunder its pirates bring home (Jobs/Pillage)
--- and buys arms with it. Spent as orders come in (`update`); what is not
--- spent waits for the next.
---@param station StationEntity
---@param credits number
function Attrition:fund(station, credits)
    if not station or credits <= 0 then return end
    self.funds[station] = (self.funds[station] or 0) + credits
    self.stats.funded = (self.stats.funded or 0) + credits
end

--- What a station has put by.
---@param station StationEntity
---@return number
function Attrition:fundsAt(station)
    return self.funds[station] or 0
end

--- Deduct up to `credits` from a station's plunder funds (e.g. to finance a
--- larger pirate merchant part run). Returns the amount actually spent.
---@param station StationEntity
---@param credits number
---@return number
function Attrition:spend(station, credits)
    if not station or not credits or credits <= 0 then return 0 end
    local have = self.funds[station] or 0
    if have <= 0 then return 0 end
    local spent = math.min(have, credits)
    self.funds[station] = have - spent
    self.stats.bought = (self.stats.bought or 0) + spent
    return spent
end

--- Whether a hideout's merchant resupply cooldown has elapsed at `now` (simTime).
--- When fenced plunder funds are available, the hideout can finance an earlier
--- run on the shorter `merchantPlunderCooldown`.
---@param station StationEntity|nil
---@param now number
---@return boolean
function Attrition:canResupply(station, now)
    if not station then return false end
    local last = self.lastMerchantAt[station]
    if last == nil then return true end
    local h = Config.game.hideouts
    local cooldown = h and h.merchantCooldown or 0
    if (self.funds[station] or 0) > 0 and h and h.merchantPlunderCooldown then
        cooldown = math.min(cooldown, h.merchantPlunderCooldown)
    end
    return (now - last) >= cooldown
end

--- Record that a pirate merchant delivered parts to `station` at `now` (simTime).
---@param station StationEntity|nil
---@param now number
function Attrition:recordResupply(station, now)
    if not station then return end
    self.lastMerchantAt[station] = now or 0
end

--- Spend a station's funds on the parts its orders still want, by
--- equilibrium value, oldest order first; they go into its stock, where the
--- orders take them. Holds back up to one merchant's plunder subsidy while
--- orders are still fresh so fenced plunder can finance larger smuggling runs,
--- releasing the reserve once an order waits past half of `maxWait`.
---@param self Attrition
---@param station StationEntity
---@param stock StockComponent
local function spendFunds(self, station, stock)
    local funds = self.funds[station]
    if not funds or funds <= 0 then return end
    ---@type number
    local left = funds
    local c = cfg()
    local h = Config.game.hideouts
    local reserve = 0
    if h and h.merchantPlunderScale and h.merchantPlunderScale > 0 and h.merchantPlunderCap then
        reserve = h.merchantPlunderCap / h.merchantPlunderScale
    end
    local urgent = false
    for _, order in ipairs(self.orders) do
        if order.station == station and order.age >= c.maxWait * 0.9 then
            urgent = true
            break
        end
    end
    ---@type number
    local spendable = left - (urgent and 0 or reserve)
    if spendable <= 0 then return end
    for _, order in ipairs(self.orders) do
        if order.station == station then
            for _, def in ipairs(order.items) do
                local short = math.max(0, (order.needs[def.id] or 0) - stock:count(def.id))
                local price = valueOf(def)
                local units = math.min(short, math.floor(spendable / math.max(1, price)))
                if units > 0 then
                    stock:add(def.id, units)
                    spendable = spendable - units * price
                    left = left - units * price
                    self.stats.bought = (self.stats.bought or 0) + units * price
                end
            end
        end
    end
    self.funds[station] = left
end

--- Units of an item a station still wants for its open orders.
---@param station StationEntity
---@param itemId integer
---@return integer
function Attrition:wanted(station, itemId)
    local at = self.wantedAt[station]
    return at and at[itemId] or 0
end

--- Everything a station still wants: itemId -> units (do not change it).
---@param station StationEntity
---@return table<integer, integer>
function Attrition:wantedItems(station)
    return self.wantedAt[station] or {}
end

--- Open orders for a role: ships of it that cannot come back yet.
---@param role string
---@return integer
function Attrition:open(role)
    local n = 0
    for _, order in ipairs(self.orders) do
        if order.role == role then n = n + 1 end
    end
    return n
end

--- The open orders at a station (the docked screen, the contract board).
---@param station StationEntity
---@return AttritionOrder[]
function Attrition:ordersAt(station)
    ---@type AttritionOrder[]
    local out = {}
    for _, order in ipairs(self.orders) do
        if order.station == station then out[#out + 1] = order end
    end
    return out
end

--- Whether an order has every part.
---@param order AttritionOrder
---@return boolean
local function complete(order)
    return next(order.needs) == nil
end

--- Close an order: its station stops wanting what was left of it.
---@param self Attrition
---@param index integer
---@param shippedIn boolean|nil
---@return AttritionOrder
local function close(self, index, shippedIn)
    local order = table.remove(self.orders, index) --[[@as AttritionOrder]]
    for itemId, units in pairs(order.needs) do
        removeWanted(self, order.station, itemId, units)
    end
    order.needs = {}
    if shippedIn then
        self.stats.shippedIn = self.stats.shippedIn + 1
    else
        self.stats.built = self.stats.built + 1
    end
    self.stats.buildSeconds = self.stats.buildSeconds + order.age
    order.shippedIn = shippedIn
    if order.station:isValid() then
        require("Modules.Economy.Systems.StationTradeSystem"):invalidate(order.station)
    end
    return order
end

--- Each step: the open orders take what parts their stations hold, and the
--- ones with every part are built after `buildSeconds`. Returns the orders
--- finished this step (`shippedIn` true for those that waited too long).
---@param dt number real seconds
---@return AttritionOrder[] finished
function Attrition:update(dt)
    ---@type AttritionOrder[]
    local finished = {}
    if dt <= 0 or #self.orders == 0 then return finished end
    local Economy = require("Modules.Economy.Components")
    local c = cfg()
    local i = 1
    while i <= #self.orders do
        local order = self.orders[i]
        order.age = order.age + dt
        local station = order.station
        if not station:isValid() then
            -- The station went with its system: nothing to build at
            finished[#finished + 1] = close(self, i, true)
        else
            local stock = station:get(Economy.Stock)
            if stock then
                spendFunds(self, station, stock)
                for itemId, left in pairs(order.needs) do
                    local taken = stock:remove(itemId, left)
                    if taken > 0 then
                        local def = Items:getDefinition(itemId)
                        self.stats.partsValue = self.stats.partsValue + (def and valueOf(def) or 0) * taken
                        removeWanted(self, station, itemId, taken)
                        left = left - taken
                        order.needs[itemId] = left > 0 and left or nil
                    end
                end
            end
            if complete(order) then
                order.buildLeft = (order.buildLeft or c.buildSeconds) - dt
            end
            if complete(order) and order.buildLeft <= 0 then
                finished[#finished + 1] = close(self, i, false)
            elseif order.age >= c.maxWait then
                finished[#finished + 1] = close(self, i, true)
            else
                i = i + 1
            end
        end
    end
    return finished
end

--- A word on an order's parts: "2 Gravewrought Plating, 40 Steel".
---@param order AttritionOrder
---@return string
function Attrition.describe(order)
    ---@type string[]
    local parts = {}
    for _, def in ipairs(order.items) do
        local left = order.needs[def.id]
        if left then parts[#parts + 1] = string.format("%d %s", left, def.displayName) end
    end
    return table.concat(parts, ", ")
end

return Attrition
