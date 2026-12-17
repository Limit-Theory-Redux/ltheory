local Component = require("Core.ECS.Component")

---The fleet groups one of the player's ships is in (`PlayerFleet:assignGroup`): a bit for each of the
---groups 0 to 9, as the classic Ctrl+digit keys set them. A ship may be in several groups. It is saved
---with the ship, so a ship keeps its groups through a save, and through the records of a system the
---player has left (`FarAssets`). Data only.
---@class FleetGroupComponent: Component
---@field mask integer Bit n set: the ship is in group n (0 to 9)
---@overload fun(self: FleetGroupComponent, mask: integer|nil): FleetGroupComponent subclass internal
---@overload fun(mask: integer|nil): FleetGroupComponent subclass external
local FleetGroupComponent = Subclass("FleetGroupComponent", Component, function(self, mask)
    self:setComponentName("FleetGroup")
    self.mask = mask or 0
end)

---Whether the ship is in group `n`.
---@param n integer 0 to 9
---@return boolean
function FleetGroupComponent:has(n)
    return bit.band(self.mask, bit.lshift(1, n)) ~= 0
end

---Puts the ship in group `n`, or takes it out with `on` false.
---@param n integer 0 to 9
---@param on boolean
function FleetGroupComponent:set(n, on)
    if on then
        self.mask = bit.bor(self.mask, bit.lshift(1, n))
    else
        self.mask = bit.band(self.mask, bit.bnot(bit.lshift(1, n)))
    end
end

---The groups the ship is in, in order (1 to 9, then 0, as the keys run).
---@return integer[]
function FleetGroupComponent:groups()
    local list = {}
    for i = 1, 10 do
        local n = i % 10
        if self:has(n) then list[#list + 1] = n end
    end
    return list
end

return FleetGroupComponent
