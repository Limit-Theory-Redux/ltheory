local Registry = require("Core.ECS.Registry")

-- Design: doc/script/map.md ("Command")

---How the player keeps the Command screen's list (`MapOutliner`): narrow or wide, which of its groups and wings are
---folded, what is pinned to its top, and the column its rows are sorted by. It lasts through a save.
---
---A pin is a wing ("wing:3") or a ship or station by its entity ("asset:812").
---@class CommandList
---@field expanded boolean
---@field folded table<string, boolean> By a group's key, or a wing's ("wing:3")
---@field pins string[] In the order they were pinned
---@field sort { key: string, down: boolean }|nil Nil: in the order the ships were bought
local CommandList = Class("CommandList", function(self)
    self:clear()
end)

local ASSET = "asset:"

---@param n integer
---@return string
function CommandList.wingKey(n) return "wing:" .. n end

---@param entity Entity
---@return string
function CommandList.assetKey(entity) return ASSET .. tostring(entity.id) end

---Everything as in a new game.
function CommandList:clear()
    self.expanded = false
    self.folded = {}
    self.pins = {}
    self.sort = nil
    self.changed = true
end

---Whether something changed since it was last asked, which the list then shows at once.
---@return boolean
function CommandList:takeChange()
    local changed = self.changed
    self.changed = false
    return changed
end

---@param open boolean
function CommandList:setExpanded(open)
    self.expanded, self.changed = open, true
end

---@param key string
function CommandList:toggleFold(key)
    self.folded[key] = not self.folded[key] or nil
    self.changed = true
end

---@param key string
---@return boolean
function CommandList:isPinned(key)
    for _, pin in ipairs(self.pins) do if pin == key then return true end end
    return false
end

---@param key string
---@param on boolean
function CommandList:pin(key, on)
    for i = #self.pins, 1, -1 do if self.pins[i] == key then table.remove(self.pins, i) end end
    if on then self.pins[#self.pins + 1] = key end
    self.changed = true
end

---Puts the wings' pins and folds under other numbers: `to[n]` is where wing `n`'s go, false drops them.
---@param to table<integer, integer|false>
function CommandList:moveWings(to)
    local folded, pins, seen = {}, {}, {}
    local function moved(key)
        local n = tonumber(key:match("^wing:(%d)$"))
        if not n or to[n] == nil then return key end
        return to[n] and self.wingKey(to[n]) or nil
    end
    for key in pairs(self.folded) do
        local now = moved(key)
        if now then folded[now] = true end
    end
    for _, key in ipairs(self.pins) do
        local now = moved(key)
        if now and not seen[now] then
            seen[now] = true
            pins[#pins + 1] = now
        end
    end
    self.folded, self.pins, self.changed = folded, pins, true
end

---Sorts the rows by a column; the column they are sorted by turns round, then goes back to no order.
---@param key string
function CommandList:sortBy(key)
    local sort = self.sort
    if not sort or sort.key ~= key then
        self.sort = { key = key, down = false }
    elseif not sort.down then
        self.sort = { key = key, down = true }
    else
        self.sort = nil
    end
    self.changed = true
end

---What a save keeps of it.
---@param refOf fun(id: integer): integer|string|nil The saved reference of an entity
---@return table
function CommandList:saved(refOf)
    local folded, pins = {}, {}
    for key in pairs(self.folded) do folded[#folded + 1] = key end
    table.sort(folded)
    for _, key in ipairs(self.pins) do
        local id = tonumber(key:match("^" .. ASSET .. "(%d+)$"))
        if not id then
            pins[#pins + 1] = { key = key }
        elseif Registry:alive(id) then
            local ref = refOf(id)
            if ref then pins[#pins + 1] = { ref = ref } end
        end
    end
    return { expanded = self.expanded, folded = folded, pins = pins, sort = self.sort }
end

---Takes back what `saved` gave.
---@param data table
---@param idOf fun(ref: integer|string): integer|nil The entity a saved reference names now
function CommandList:restore(data, idOf)
    self:clear()
    self.expanded = data.expanded == true
    for _, key in ipairs(type(data.folded) == "table" and data.folded or {}) do self.folded[key] = true end
    for _, pin in ipairs(type(data.pins) == "table" and data.pins or {}) do
        local id = pin.ref and idOf(pin.ref)
        if pin.key then
            self.pins[#self.pins + 1] = pin.key
        elseif id then
            self.pins[#self.pins + 1] = ASSET .. tostring(id)
        end
    end
    local sort = data.sort
    if type(sort) == "table" and type(sort.key) == "string" then self.sort = { key = sort.key, down = sort.down == true } end
end

return CommandList()
