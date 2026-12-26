local Component = require("Core.ECS.Component")

---What the player's scans have read of a ship or a wreck (`ScanReads`). On the thing itself, so it stays
---known for as long as the thing is there, whichever ship the player flies.
---@class ScanRecordComponent: Component
---@field level integer The best tier a scan has read: 3 who it is, 4 its cargo and log too
---@field cargo table<integer, integer>|nil Item id -> units in it when a full scan last read it
---@field at number When it was last read (`MarketplaceSystem:now()`)
---@overload fun(self: ScanRecordComponent): ScanRecordComponent subclass internal
---@overload fun(): ScanRecordComponent subclass external
local ScanRecordComponent = Subclass("ScanRecordComponent", Component, function(self)
    self:setComponentName("ScanRecord")
    self.level, self.cargo, self.at = 0, nil, 0
end)

---@return integer
function ScanRecordComponent:getLevel()
    return self.level
end

---@return table<integer, integer>|nil
function ScanRecordComponent:getCargo()
    return self.cargo
end

---@return number
function ScanRecordComponent:getAt()
    return self.at
end

---Notes a scan's read; what an earlier one read further stays.
---@param level integer
---@param cargo table<integer, integer>|nil A full scan's
---@param at number
function ScanRecordComponent:set(level, cargo, at)
    self.level = math.max(self.level, level)
    self.cargo = cargo or self.cargo
    self.at = at
end

return ScanRecordComponent
