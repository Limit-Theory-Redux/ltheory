local Component = require("Core.ECS.Component")

---The drive of a ship large enough to open a wormhole by itself (`ShipKindDefs`' `wormholeDrive`): where to it is
---opening one, and how far it has charged for that. `WormholeDriveSystem` runs it.
---@class WormholeDriveComponent: Component
---@field to integer|nil The galaxy system it charges for; nil while it rests
---@field charge number Seconds it has charged, less what hits knocked out
---@field shape string|nil The shape the ship's wing flew in before it was called to the opening (`FormationDefs`)
---@field wormhole OwnWormhole|nil The one it is opening, or holds open
---@field openS number Seconds since it stands open
---@field fleet WormholeFleetShip[]|nil Who goes through before the ship itself, once it stands open
---@field isGoing boolean|nil Whether the ship itself is on its way in
---@field isSlow boolean|nil An expedition ship's: it charges as long as the way is hard (`ExpeditionSystem.chargeFor`)
---@field chargeS number|nil How long this charge takes in all, for one that differs from ship to ship
---@field isDamaged boolean|nil A slow one that a hard crossing damaged: it charges longer until the ship docks
---@field takesPlayer boolean|nil Whether the player goes along with the ship
---@overload fun(self: WormholeDriveComponent, isSlow: boolean|nil): WormholeDriveComponent subclass internal
---@overload fun(isSlow: boolean|nil): WormholeDriveComponent subclass external
local WormholeDriveComponent = Subclass("WormholeDriveComponent", Component, function(self, isSlow)
    self:setComponentName("WormholeDrive")
    self.charge, self.openS, self.isSlow = 0, 0, isSlow or nil
end)

---@class WormholeFleetShip
---@field ship Entity
---@field at number How long after the wormhole opened it goes in (seconds)
---@field isGone boolean|nil Whether it is through, or on its way
---@field went boolean|nil The same, but not for one that is lost before it went

---Whether its ship can still break off: it charges, and the wormhole has not begun to tear open.
---@return boolean
function WormholeDriveComponent:isCharging()
    return self.to ~= nil and (not self.wormhole or self.wormhole.phase == "gather")
end

---Lets go of everything it was doing.
function WormholeDriveComponent:rest()
    self.to, self.charge, self.wormhole, self.fleet, self.isGoing, self.openS = nil, 0, nil, nil, nil, 0
    self.chargeS, self.takesPlayer = nil, nil
end

return WormholeDriveComponent
