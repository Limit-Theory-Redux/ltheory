---Goods as a list, the most units first: what a raid took or a convoy carried, for whoever tells of it.
---@class CargoList
local CargoList = {}

---@class CargoLine
---@field item integer|string An item's id, or its key in a save (`SaveTypes.itemKey`)
---@field count integer

---@param list CargoLine[]
---@return CargoLine[] list The same one, in order
local function sorted(list)
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.item < b.item
    end)
    return list
end

---@param counts table<integer|string, integer> Units by item
---@return CargoLine[]
function CargoList.of(counts)
    local list = {}
    for item, count in pairs(counts) do
        if count > 0 then list[#list + 1] = { item = item, count = count } end
    end
    return sorted(list)
end

---Adds units of an item to a list.
---@param list CargoLine[]
---@param item integer|string
---@param count integer
---@return CargoLine[] list The same one
function CargoList.add(list, item, count)
    for _, line in ipairs(list) do
        if line.item == item then
            line.count = line.count + count
            return sorted(list)
        end
    end
    list[#list + 1] = { item = item, count = count }
    return sorted(list)
end

---Whether a list has an item.
---@param list CargoLine[]|nil
---@param item integer|string
---@return boolean
function CargoList.has(list, item)
    for _, line in ipairs(list or {}) do
        if line.item == item then return true end
    end
    return false
end

return CargoList
