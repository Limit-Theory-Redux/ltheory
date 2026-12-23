local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")

--- Player recipe build list / shopping list.
---
--- Queues target recipes with desired run counts and computes total required
--- materials — including recursive sub-recipe dependencies for multi-step
--- ship and module builds — compared live against the docked station's hangar
--- and the player's ship cargo hold.
---@class (exact) ShoppingListEntry
---@field recipeId integer
---@field qty integer

---@class (exact) ShoppingListNeed
---@field item ItemDefinition
---@field needed integer
---@field have integer
---@field missing integer
---@field direct integer
---@field isIntermediate boolean

---@class (exact) ShoppingListSummary
---@field items table<integer, ShoppingListNeed>
---@field list ShoppingListNeed[]
---@field relevantRecipes table<integer, boolean>
---@field totalMissingTypes integer

---@class (exact) ShoppingList
---@field entries ShoppingListEntry[]
---@field version integer
local ShoppingList = {
    ---@type ShoppingListEntry[]
    entries = {},
    version = 0,
}

local reqCache = {
    valid = false,
    ---@type string|nil
    stationKey = nil,
    listVersion = -1,
    ---@type StockComponent|nil
    hangar = nil,
    hangarVersion = -1,
    ---@type StockComponent|nil
    hold = nil,
    holdVersion = -1,
    ---@type ShoppingListSummary|nil
    summary = nil,
}

function ShoppingList:reset()
    self.entries = {}
    self.version = self.version + 1
    reqCache.valid = false
    reqCache.summary = nil
end

---@return { entries: ShoppingListEntry[] }
function ShoppingList:snapshot()
    ---@type { recipeId: integer, qty: integer }[]
    local out = {}
    for _, e in ipairs(self.entries) do
        out[#out + 1] = { recipeId = e.recipeId, qty = e.qty }
    end
    return { entries = out }
end

---@param data { entries?: { recipeId?: integer|string, qty?: integer|string }[] }|nil
function ShoppingList:restore(data)
    self.entries = {}
    self.version = self.version + 1
    if type(data) ~= "table" or type(data.entries) ~= "table" then return end
    for _, e in ipairs(data.entries) do
        local rawId = tonumber(e.recipeId)
        local rid = rawId and math.floor(rawId) or nil
        local qty = math.max(1, math.floor(tonumber(e.qty) or 1))
        if rid then
            self.entries[#self.entries + 1] = { recipeId = rid, qty = qty }
        end
    end
end

---@return integer
function ShoppingList:count()
    return #self.entries
end

---@return boolean
function ShoppingList:isEmpty()
    return #self.entries == 0
end

---@param recipeId integer
---@param qty integer|nil
function ShoppingList:addRecipe(recipeId, qty)
    local add = math.max(1, math.floor(qty or 1))
    for _, e in ipairs(self.entries) do
        if e.recipeId == recipeId then
            e.qty = math.min(999, e.qty + add)
            self.version = self.version + 1
            return
        end
    end
    self.entries[#self.entries + 1] = { recipeId = recipeId, qty = math.min(999, add) }
    self.version = self.version + 1
end

---@param recipeId integer
---@param qty integer
function ShoppingList:setQty(recipeId, qty)
    local n = math.floor(qty or 0)
    for i, e in ipairs(self.entries) do
        if e.recipeId == recipeId then
            if n <= 0 then
                table.remove(self.entries, i)
            else
                e.qty = math.min(999, n)
            end
            self.version = self.version + 1
            return
        end
    end
end

---@param recipeId integer
function ShoppingList:removeRecipe(recipeId)
    self:setQty(recipeId, 0)
end

function ShoppingList:clear()
    self.entries = {}
    self.version = self.version + 1
end

---@param recipeId integer
---@return integer
function ShoppingList:qtyFor(recipeId)
    for _, e in ipairs(self.entries) do
        if e.recipeId == recipeId then return e.qty end
    end
    return 0
end

--- Map output itemId -> primary recipe that produces it (cached lazily).
---@type table<integer, ProductionDefinition>|nil
local producerByItem = nil

---@param itemId integer
---@return ProductionDefinition|nil
local function producerFor(itemId)
    if not producerByItem then
        producerByItem = {}
        for _, r in ipairs(Productions:getAll()) do
            local out = r.outputs and r.outputs[1]
            if out and out.item and not Items.isWaste(out.item) and not producerByItem[out.item.id] then
                producerByItem[out.item.id] = r
            end
        end
    end
    return producerByItem[itemId]
end

---@param hangar StockComponent|nil
---@param hold StockComponent|nil
---@param itemId integer
---@return integer
local function stockOf(hangar, hold, itemId)
    return (hangar and hangar:count(itemId) or 0) + (hold and hold:count(itemId) or 0)
end

--- Compute full direct + recursive material requirements for all queued recipes.
---@param stationKey string|nil
---@return ShoppingListSummary
function ShoppingList:requirements(stationKey)
    local hangar = stationKey and PlayerFactories:hangar(stationKey) or nil
    local hold = PlayerCargo:get()
    local hangarVersion = hangar and (hangar.version or 0) or -1
    local holdVersion = hold and (hold.version or 0) or -1
    if reqCache.valid
        and reqCache.stationKey == stationKey
        and reqCache.listVersion == self.version
        and reqCache.hangar == hangar
        and reqCache.hangarVersion == hangarVersion
        and reqCache.hold == hold
        and reqCache.holdVersion == holdVersion
        and reqCache.summary
    then
        return reqCache.summary
    end

    local items = {} ---@type table<integer, ShoppingListNeed>
    local relevantRecipes = {} ---@type table<integer, boolean>

    if #self.entries == 0 then
        local emptySummary = {
            items = items,
            list = {},
            relevantRecipes = relevantRecipes,
            totalMissingTypes = 0,
        }
        reqCache.valid = true
        reqCache.stationKey = stationKey
        reqCache.listVersion = self.version
        reqCache.hangar = hangar
        reqCache.hangarVersion = hangarVersion
        reqCache.hold = hold
        reqCache.holdVersion = holdVersion
        reqCache.summary = emptySummary
        return emptySummary
    end

    -- Track how much of each item's on-hand stock has already been reserved
    -- by higher steps so recursive expansion only demands sub-materials for
    -- the *shortfall* of intermediate components.
    local reserved = {} ---@type table<integer, integer>

    ---@param item ItemDefinition
    ---@param amount integer
    ---@param isDirect boolean
    ---@param depth integer
    ---@param visited table<integer, boolean>
    local function addNeed(item, amount, isDirect, depth, visited)
        if not item or amount <= 0 then return end
        local id = item.id
        local prod = producerFor(id)
        local row = items[id]
        if not row then
            local have = stockOf(hangar, hold, id)
            row = {
                item = item,
                needed = 0,
                have = have,
                missing = 0,
                direct = 0,
                isIntermediate = prod ~= nil,
            }
            items[id] = row
        end
        row.needed = row.needed + amount
        if isDirect then row.direct = row.direct + amount end
        row.missing = math.max(0, row.needed - row.have)

        -- Only expand sub-recipes for the uncovered shortfall of an intermediate
        if prod and depth < 6 and not visited[prod.id] then
            local free = math.max(0, row.have - (reserved[id] or 0))
            local usedFromStock = math.min(free, amount)
            reserved[id] = (reserved[id] or 0) + usedFromStock
            local shortfall = amount - usedFromStock
            if shortfall > 0 then
                relevantRecipes[prod.id] = true
                local outCount = (prod.outputs and prod.outputs[1] and prod.outputs[1].count) or 1
                local subRuns = math.ceil(shortfall / math.max(1, outCount))
                visited[prod.id] = true
                for _, inp in ipairs(prod.inputs or {}) do
                    addNeed(inp.item, inp.count * subRuns, false, depth + 1, visited)
                end
                visited[prod.id] = nil
            end
        end
    end

    for _, entry in ipairs(self.entries) do
        local r = Productions:getDefinition(entry.recipeId)
        if r then
            relevantRecipes[r.id] = true
            local visited = { [r.id] = true }
            for _, inp in ipairs(r.inputs or {}) do
                addNeed(inp.item, inp.count * entry.qty, true, 1, visited)
            end
        end
    end

    local list = {} ---@type ShoppingListNeed[]
    local totalMissingTypes = 0
    for _, row in pairs(items) do
        list[#list + 1] = row
        if row.missing > 0 then totalMissingTypes = totalMissingTypes + 1 end
    end
    table.sort(list, function(a, b)
        if (a.missing > 0) ~= (b.missing > 0) then return a.missing > 0 end
        if a.isIntermediate ~= b.isIntermediate then return a.isIntermediate end
        return (a.item.displayName or "") < (b.item.displayName or "")
    end)

    local summary = {
        items = items,
        list = list,
        relevantRecipes = relevantRecipes,
        totalMissingTypes = totalMissingTypes,
    }
    reqCache.valid = true
    reqCache.stationKey = stationKey
    reqCache.listVersion = self.version
    reqCache.hangar = hangar
    reqCache.hangarVersion = hangarVersion
    reqCache.hold = hold
    reqCache.holdVersion = holdVersion
    reqCache.summary = summary
    return summary
end

--- Look up the build-list requirement for a single item (for tooltips and row highlights).
---@param itemId integer|nil
---@param stationKey string|nil
---@return ShoppingListNeed|nil
function ShoppingList:itemNeed(itemId, stationKey)
    if not itemId or #self.entries == 0 then return nil end
    local req = self:requirements(stationKey)
    return req.items[itemId]
end

return ShoppingList
