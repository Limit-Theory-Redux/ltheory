local Component = require("Core.ECS.Component")

---What a wreck can tell of how its ship was lost (`LossRecords`): who it flew for, what it carried,
---the job its captain was on, who hit it last and when it died. Kept on the wreck as long as the
---wreck lies there; the entities it names may be gone by the time it is read.
---@class WreckLogComponent: Component
---@field name string The ship's name
---@field kind string A key of `ShipKindDefs`
---@field faction Entity|nil The faction it flew for
---@field owner Entity|nil Who owned it
---@field cargo table<integer, integer> Item id -> units it carried when it died
---@field jobKind string|nil Its captain's job: "sale", "trade", "mining", "patrol", "raid", "park", "salvage"
---@field jobItem integer|nil The item the job carried or mined
---@field jobFrom Entity|nil Where the job bought or mined
---@field jobTo Entity|nil Where the job sold, guarded or parked
---@field killer Entity|nil The ship that hit it last
---@field killerName string|nil That ship's name, kept for when it is gone
---@field killerFaction Entity|nil The faction of that ship
---@field lostAt number When it died (`MarketplaceSystem:now()`)
---@field locked boolean|nil Whether it is locked in its black box (`WreckLogs.seal`), nil while not settled
---@field history { legend: integer, line: string, key: integer }|nil A ship of the history's: the legend it
---was lost in (`CivLegend.id`), its captain's last entry, and the entry's own number (`LegendTeller.captain`)
---@overload fun(self: WreckLogComponent, record: LossRecord): WreckLogComponent subclass internal
---@overload fun(record: LossRecord): WreckLogComponent subclass external
local WreckLogComponent = Subclass("WreckLogComponent", Component, function(self, record)
    self:setComponentName("WreckLog")
    record = record or {}
    self.name = record.name or ""
    self.kind = record.kind or ""
    self.faction = record.faction
    self.owner = record.owner
    self.cargo = record.cargo or {}
    self.jobKind = record.jobKind
    self.jobItem = record.jobItem
    self.jobFrom = record.jobFrom
    self.jobTo = record.jobTo
    self.killer = record.killer
    self.killerName = record.killerName
    self.killerFaction = record.killerFaction
    self.lostAt = record.lostAt or 0
    self.history = record.history
    self.locked = record.locked
end)

return WreckLogComponent
