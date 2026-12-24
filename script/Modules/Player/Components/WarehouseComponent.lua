local Component = require("Core.ECS.Component")

---The player's warehouse at a station (`PlayerWarehouse`), on an entity of its own that the player
---owns, with an `InventoryComponent` for the goods: which station it is at, what storing costs there
---and what is owed. A jump destroys the station and keeps the warehouse, so it names its station by
---entity only while the player is in the station's system, and by the atlas's key while they are not.
---Data only.
---@class WarehouseComponent: Component
---@field station integer|nil The station's entity id; nil while the player is in another system
---@field system integer|nil The galaxy system it is in, while the player is in another
---@field key string|nil The station's key in that system's atlas (`Atlas:keyOf`)
---@field stationName string
---@field faction string|nil The name of the station's faction: whose other station takes the goods when it is gone
---@field rate number Credits a unit and hour
---@field owed number Credits, with the part of a credit not yet due
---@field accruedTo number The economy's time `owed` is worked out to
---@field billAt number The economy's time the player next pays what is owed
---@overload fun(self: WarehouseComponent, station?: integer, name?: string): WarehouseComponent subclass internal
---@overload fun(station?: integer, name?: string): WarehouseComponent subclass external
local WarehouseComponent = Subclass("WarehouseComponent", Component, function(self, station, stationName)
    self:setComponentName("Warehouse")
    self.station = station
    self.system, self.key = nil, nil
    self.stationName = stationName or ""
    self.faction = nil
    self.rate, self.owed, self.accruedTo, self.billAt = 0, 0, 0, 0
end)

return WarehouseComponent
