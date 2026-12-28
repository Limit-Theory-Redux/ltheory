local Component = require("Core.ECS.Component")
local NavConfig = require("Config.Navigation.NavConfig")

---@class NavAgentComponent: Component
---@field private _slot integer
---@field private _boost number The boost it was made with
---@field private _limits table<string, number> The flight limits it was made with
---@field private _revision integer The newest revision of the ship's limits it has seen
---@field private _fits boolean Whether that one is as good as the limits it was made with
---@field private _gained number The share by which one of its limits is higher at most
---@field private _sinceS number Seconds since that one came, while it doesn't fit
---@overload fun(self: self, slot: integer, flight: FlightProfileComponent, boost: number): NavAgentComponent
---@overload fun(slot: integer, flight: FlightProfileComponent, boost: number): NavAgentComponent subclass external
--- The ship's agent in the navigation world: its slot, and the flight limits (`FlightProfileComponent:getLimits`)
--- and the boost it was made with, which the world keeps for it. The component is on the ship while the ship has an
--- order to fly, and the slot may be handed to another agent after it is removed.
local NavAgentComponent = Subclass("NavAgentComponent", Component, function(self, slot, flight, boost)
    self:setComponentName("NavAgent")
    self._slot, self._boost = slot, boost
    self._limits = {}
    for name, limit in pairs(flight:getLimits()) do self._limits[name] = limit end
    self._revision, self._fits, self._gained, self._sinceS = flight:getRevision(), true, 0, 0
end)

---@return integer
function NavAgentComponent:getSlot() return self._slot end

---The boost its ship flew with when it was made, 0 to 1: it counts on the thrust of that.
---@return number
function NavAgentComponent:getBoost() return self._boost end

---The flight limits it was made with, which its ship is steered by.
---@return table<string, number>
function NavAgentComponent:getLimits() return self._limits end

---Whether the ship's limits have been others than the agent's for so long, or are so much higher, that it needs a
---new agent (`NavConfig.changedLimits`). Limits that come back to the agent's own fit again. Call it every step.
---@param flight FlightProfileComponent The ship's
---@param dt number Seconds since the last call
---@return boolean
function NavAgentComponent:isOutdated(flight, dt)
    local rule = NavConfig.changedLimits
    if self._revision ~= flight:getRevision() then
        local differ, gained = flight:compareLimits(self._limits)
        self._revision, self._fits, self._gained, self._sinceS = flight:getRevision(), not differ, gained, 0
    elseif not self._fits then
        self._sinceS = self._sinceS + dt
    end
    return not self._fits and (self._gained > rule.gained or self._sinceS >= rule.settledS)
end

return NavAgentComponent
