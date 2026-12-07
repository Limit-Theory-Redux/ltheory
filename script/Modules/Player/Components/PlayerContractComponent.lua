local Component = require("Core.ECS.Component")

---A security contract the player has taken (`PlayerContracts:accept`), on the player's ship: a
---patrol at a station, a sweep at a danger hotspot or an escort of a ship, the project that posted
---it, what it pays and for how long the player must be on post. Data only: `PlayerContractSystem`
---counts the time on post and pays it.
---@class PlayerContractComponent: Component
---@field kind string "patrol", "sweep" or "escort"
---@field projectId integer The project whose contract it is
---@field ownerId integer The project's owner, who pays if the project has ended first
---@field key string The slot it holds on the job board (`patrol:<station>`, `sweep:<spot or ward>`)
---@field stationId integer|nil A patrol's station
---@field spotId integer|nil A sweep's hotspot
---@field wardId integer|nil An escort's ship
---@field payout number
---@field duration number Seconds on post a patrol or sweep asks
---@field onPost number Seconds on post so far
---@field expiresAt number When it lapses unserved (simulated seconds)
---@overload fun(self: PlayerContractComponent, spec: table): PlayerContractComponent subclass internal
---@overload fun(spec: table): PlayerContractComponent subclass external
local PlayerContractComponent = Subclass("PlayerContractComponent", Component, function(self, spec)
    self:setComponentName("PlayerContract")
    self.kind = spec.kind
    self.projectId = spec.projectId
    self.ownerId = spec.ownerId
    self.key = spec.key
    self.stationId = spec.stationId
    self.spotId = spec.spotId
    self.wardId = spec.wardId
    self.payout = spec.payout or 0
    self.duration = spec.duration or 0
    self.onPost = 0
    self.expiresAt = spec.expiresAt
end)

return PlayerContractComponent
