local Component = require("Core.ECS.Component")

---@class MemoryEntry
---@field event string A `LifeEventDefs` id
---@field subjectId integer|nil Who or what it was about
---@field at number Simulated seconds

---@alias DeedKind "saved"|"robbed"

---What someone did to a person, which they remember whatever the Morale setting.
---@class DeedMemory
---@field deed DeedKind
---@field byId integer|nil The person who did it
---@field name string What they were called
---@field at number Simulated seconds
---@field told boolean|nil Whether the person has spoken of it to them

-- Deeds kept, the latest.
local DEEDS_MOST = 6

---What a person remembers and thinks of others: the events they lived through that count
---(`LifeEventDefs.remember`), the latest `capacity` of them, and an opinion, -1 to 1, of each person,
---faction or other entity events were about.
---@class MemoryComponent: Component
---@field entries MemoryEntry[]
---@field capacity integer
---@field opinions table<integer, number>
---@field deeds DeedMemory[]|nil Oldest first
---@overload fun(self: MemoryComponent, capacity: integer|nil): MemoryComponent subclass internal
---@overload fun(capacity: integer|nil): MemoryComponent subclass external
local MemoryComponent = Subclass("MemoryComponent", Component, function(self, capacity)
    self:setComponentName("Memory")

    self.entries = {}
    self.capacity = capacity or 32
    self.opinions = {}
end)

---@param entry MemoryEntry
function MemoryComponent:remember(entry)
    self.entries[#self.entries + 1] = entry
    if #self.entries > self.capacity then table.remove(self.entries, 1) end
end

---Keeps a deed. Another of the same person takes the place of the one before.
---@param deed DeedMemory
function MemoryComponent:keepDeed(deed)
    local deeds = self.deeds or {}
    for i = #deeds, 1, -1 do
        if deeds[i].byId == deed.byId then table.remove(deeds, i) end
    end
    if #deeds >= DEEDS_MOST then table.remove(deeds, 1) end
    deeds[#deeds + 1] = deed
    self.deeds = deeds
end

---The latest deed the person hasn't spoken of yet, or nil.
---@return DeedMemory|nil
function MemoryComponent:untoldDeed()
    local deeds = self.deeds or {}
    for i = #deeds, 1, -1 do
        if not deeds[i].told then return deeds[i] end
    end
    return nil
end

---@return MemoryEntry[]
function MemoryComponent:getEntries()
    return self.entries
end

---@param subjectId integer
---@return number
function MemoryComponent:getOpinion(subjectId)
    return self.opinions[subjectId] or 0
end

---@param subjectId integer
---@param opinion number
function MemoryComponent:setOpinion(subjectId, opinion)
    self.opinions[subjectId] = math.max(-1, math.min(1, opinion))
end

return MemoryComponent
