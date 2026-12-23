local Component = require("Core.ECS.Component")
local Items = require("Shared.Registries.Items")
local Loaded = require("Shared.Helpers.Loaded")

--- What a station or a ship is holding: units per item id, with an optional
--- capacity in mass (a ship's hold; a station's store is unlimited).
---
--- Some of the units of an item may be hot (stolen: StolenGoods): lots of
--- `{ units, coolsAt }` kept with the store they are in, never more than
--- the store holds. Taking goods out takes the clean ones first; a move to
--- another store (`moveTo`) carries the hot ones with it, first. A lot past
--- its time is clean again.
---
--- This is the plain store the trade and production systems move goods
--- through. `InventoryComponent` is the other one, which holds an `Entity`
--- per item for the order-book marketplace; a hold of 4,000 units of ore
--- cannot be 4,000 entities, so bulk goods live here.
---@class (exact) StockComponent: Component
---@field units table<integer, integer>
---@field capacity number|nil
---@field tradeBook { traded: table<integer, boolean>, target: table<integer, number> }|nil
---@field platingCredit number|nil
---@field berths boolean|nil
---@field hot table<integer, { units: integer, coolsAt: number }[]>|nil
---@field version integer
---@field isHull fun(def: ItemDefinition|nil): boolean
local StockComponent = Subclass("StockComponent", Component, function(self, capacity)
    self:setComponentName("EconomyStock")
    self.units = {}
    self.capacity = capacity -- nil: no limit
    self.version = 0
end)

---@class (exact) StockComponent
---@overload fun(self: StockComponent, capacity: number|nil): StockComponent subclass internal
---@overload fun(capacity: number|nil): StockComponent subclass external

---@param capacity number|nil mass the hold takes, nil for no limit
function StockComponent:setCapacity(capacity)
    self.capacity = capacity
end

---@return number|nil
function StockComponent:getCapacity()
    return self.capacity
end

--- Whether an item is a ship's hull (Shared/Definitions/HullDefs.lua).
---@param def ItemDefinition|nil
---@return boolean
local function isHull(def)
    if not def then return false end
    local Hulls = Loaded.get("Shared.Registries.Hulls")
    if Hulls and Hulls.forItem and Hulls:forItem(def.id) then return true end
    -- The registry is not loaded everywhere (the headless tools): the hulls
    -- are the "... Hull" constructs
    return (def.group == "Ship Hull" or def.group == "Constructs") and (def.displayName or ""):find(" Hull$") ~= nil
end
StockComponent.isHull = isHull

--- Give the store berths (a station hangar): hulls are kept in them, beside
--- the hangar rather than in it, so they take none of its mass and any
--- number fit. A hull is far heavier than a hangar holds (a Small hull is
--- 32,000 t to a hangar's 25,000), and a hull has to be in the hangar to be
--- bought, built or made into a ship. A ship's hold has no berths.
---@param on boolean
function StockComponent:setBerths(on)
    self.berths = on and true or nil
end

--- Whether an item would be kept in a berth here rather than the hold.
---@param itemId integer
---@return boolean
function StockComponent:isBerthed(itemId)
    return self.berths == true and isHull(Items:getDefinition(itemId))
end

--- The total volume (m^3) of everything held (hulls in berths not counted).
---@return number
function StockComponent:getUsedVolume()
    local vol = 0
    for id, units in pairs(self.units) do
        local def = Items:getDefinition(id)
        if not (self.berths and isHull(def)) then
            local v = def and (def.volume ~= nil and def.volume or def.mass) or 0
            vol = vol + v * units
        end
    end
    return vol
end

--- The volume (m^3) that still fits, or math.huge without a capacity.
---@return number
function StockComponent:getFreeVolume()
    if not self.capacity then return math.huge end
    return math.max(0, self.capacity - self:getUsedVolume())
end

--- The mass (tonnes) of everything held (hulls in berths not counted).
---@return number
function StockComponent:getUsedMass()
    local mass = 0
    for id, units in pairs(self.units) do
        local def = Items:getDefinition(id)
        if not (self.berths and isHull(def)) then
            mass = mass + (def and def.mass or 0) * units
        end
    end
    return mass
end

--- Backwards-compatible alias for `getFreeVolume()`.
---@return number
function StockComponent:getFreeMass()
    return self:getFreeVolume()
end

--- How many units of an item would still fit by volume (m^3).
---@param itemId integer
---@return number
function StockComponent:getRoomFor(itemId)
    if not self.capacity then return math.huge end
    if self:isBerthed(itemId) then return math.huge end
    local def = Items:getDefinition(itemId)
    local vol = def and (def.volume ~= nil and def.volume or def.mass) or 0
    if vol <= 0 then return math.huge end
    return math.floor(self:getFreeVolume() / vol)
end

--- Put units in, as many as fit.
---@param itemId integer
---@param units integer
---@return integer added
function StockComponent:add(itemId, units)
    units = math.floor(units or 0)
    if units <= 0 then return 0 end
    local room = self:getRoomFor(itemId)
    if room < units then units = math.floor(room) end
    if units <= 0 then return 0 end
    self.units[itemId] = (self.units[itemId] or 0) + units
    self.version = self.version + 1
    return units
end

--- Put units back that were taken out of this store (a market order's goods,
--- cancelled or lapsed): all of them, room or not. They were here before the
--- order held them, so the store is only as full as it was.
---@param itemId integer
---@param units integer
---@return integer added
function StockComponent:restore(itemId, units)
    units = math.floor(units or 0)
    if units <= 0 then return 0 end
    self.units[itemId] = (self.units[itemId] or 0) + units
    self.version = self.version + 1
    return units
end

--- Take units out, as many as there are.
---@param itemId integer
---@param units integer
---@return integer removed
function StockComponent:remove(itemId, units)
    units = math.floor(units or 0)
    if units <= 0 then return 0 end
    local held = self.units[itemId] or 0
    if units > held then units = held end
    if units <= 0 then return 0 end
    held = held - units
    self.units[itemId] = held > 0 and held or nil
    self.version = self.version + 1
    -- Clean units went first: the hot ones go only once nothing else is left
    self:clampHot(itemId)
    return units
end

------------------------------------------------------------------------------
-- Hot (stolen) units

--- Mark `units` of what is held of an item as hot until `coolsAt`.
---@param itemId integer
---@param units integer
---@param coolsAt number the game clock
function StockComponent:addHot(itemId, units, coolsAt)
    units = math.floor(units or 0)
    if units <= 0 then return end
    self.hot = self.hot or {}
    local lots = self.hot[itemId] or {}
    self.hot[itemId] = lots
    lots[#lots + 1] = { units = units, coolsAt = coolsAt }
    table.sort(lots, function(a, b) return a.coolsAt < b.coolsAt end)
    self:clampHot(itemId)
end

--- Drop lots that have cooled (with `now`) and keep the hot units within
--- what is held, dropping those nearest to cooling first.
---@param itemId integer
---@param now number|nil
function StockComponent:clampHot(itemId, now)
    local lots = self.hot and self.hot[itemId] --[[@as { units: integer, coolsAt: number }[]|nil]]
    if not lots then return end
    if now then
        for i = #lots, 1, -1 do
            if lots[i].coolsAt <= now then table.remove(lots, i) end
        end
    end
    local total = 0
    for _, lot in ipairs(lots) do total = total + lot.units end
    ---@type integer
    local excess = total - (self.units[itemId] or 0)
    local i = 1
    while excess > 0 and lots[i] do
        ---@type integer
        local k = math.min(excess, lots[i].units)
        lots[i].units = lots[i].units - k
        excess = excess - k
        if lots[i].units <= 0 then table.remove(lots, i) else i = i + 1 end
    end
    if #lots == 0 and self.hot then self.hot[itemId] = nil end
end

--- How many units of an item here are hot now.
---@param itemId integer
---@param now number|nil the game clock (nil: lots are not aged)
---@return integer
function StockComponent:hotCount(itemId, now)
    if not (self.hot and self.hot[itemId]) then return 0 end
    self:clampHot(itemId, now)
    local n = 0
    for _, lot in ipairs(self.hot[itemId] or {}) do n = n + lot.units end
    return n
end

--- When the last hot unit of an item here cools, or nil.
---@param itemId integer
---@param now number|nil
---@return number|nil
function StockComponent:hotUntil(itemId, now)
    if self:hotCount(itemId, now) <= 0 then return nil end
    local lots = self.hot[itemId]
    return lots[#lots].coolsAt
end

--- Take out hot units first (confiscation, the fence): how many went, and
--- how many of them were hot.
---@return integer removed, integer hotRemoved
---@param itemId integer
---@param units integer
---@param now number the game clock
function StockComponent:removeHotFirst(itemId, units, now)
    local hot = self:hotCount(itemId, now)
    local lots = self.hot and self.hot[itemId] --[[@as { units: integer, coolsAt: number }[]|nil]]
    local hotTaken = math.min(units, hot)
    -- The hot lots shrink first (furthest from cooling first) ...
    ---@type integer
    local left = hotTaken
    if lots then
        for i = #lots, 1, -1 do
            if left <= 0 then break end
            ---@type integer
            local k = math.min(left, lots[i].units)
            lots[i].units = lots[i].units - k
            left = left - k
            if lots[i].units <= 0 then table.remove(lots, i) end
        end
        if #lots == 0 and self.hot then self.hot[itemId] = nil end
    end
    -- ... then the units themselves go
    local removed = self:remove(itemId, units)
    return removed, math.min(hotTaken, removed)
end

--- Move units of an item to another store, hot ones first and still hot
--- there (to the same time). As many as fit.
---@param to StockComponent
---@return integer moved
---@param itemId integer
---@param units integer
---@param now number the game clock
function StockComponent:moveTo(to, itemId, units, now)
    units = math.min(math.floor(units or 0), self:count(itemId))
    if units <= 0 then return 0 end
    units = math.min(units, to:getRoomFor(itemId))
    if units <= 0 then return 0 end
    -- The lots that go, furthest from cooling first
    self:hotCount(itemId, now)
    ---@type { units: integer, coolsAt: number }[]
    local going = {}
    ---@type integer
    local left = units
    local lots = (self.hot and self.hot[itemId] or {}) --[[@as { units: integer, coolsAt: number }[] ]]
    for i = #lots, 1, -1 do
        if left <= 0 then break end
        ---@type integer
        local k = math.min(left, lots[i].units)
        going[#going + 1] = { units = k, coolsAt = lots[i].coolsAt }
        lots[i].units = lots[i].units - k
        left = left - k
        if lots[i].units <= 0 then table.remove(lots, i) end
    end
    if self.hot and lots and #lots == 0 then self.hot[itemId] = nil end
    self:remove(itemId, units)
    to:add(itemId, units)
    for _, lot in ipairs(going) do to:addHot(itemId, lot.units, lot.coolsAt) end
    return units
end

---@param itemId integer
---@return integer
function StockComponent:count(itemId)
    return self.units[itemId] or 0
end

---@param itemId integer
---@param units integer
function StockComponent:set(itemId, units)
    units = math.floor(units or 0)
    local nextUnits = units > 0 and units or nil
    if self.units[itemId] ~= nextUnits then
        self.units[itemId] = nextUnits
        self.version = self.version + 1
    end
    self:clampHot(itemId)
end

---@param a { item: ItemDefinition, units: integer }
---@param b { item: ItemDefinition, units: integer }
---@return boolean
local function compareByItemId(a, b)
    return a.item.id < b.item.id
end

--- Every item held, as a list of `{ item = ItemDefinition, units = integer }`,
--- in a stable order (by item id) so a list on screen does not jump about.
---@return { item: ItemDefinition, units: integer }[]
function StockComponent:list()
    ---@type { item: ItemDefinition, units: integer }[]
    local rows = {}
    for id, units in pairs(self.units) do
        local def = Items:getDefinition(id)
        if def then rows[#rows + 1] = { item = def, units = units } end
    end
    table.sort(rows, compareByItemId)
    return rows
end

---@return boolean
function StockComponent:isEmpty()
    return next(self.units) == nil
end

--- Total units held, whatever they are.
---@return integer
function StockComponent:getTotalUnits()
    local total = 0
    for _, units in pairs(self.units) do total = total + units end
    return total
end

function StockComponent:clear()
    if next(self.units) ~= nil then
        self.units = {}
        self.version = self.version + 1
    end
    self.hot = nil
end

return StockComponent
