local Component = require("Core.ECS.Component")

-- What an autopilot plans a ship's motion with, and how far one of them moves, as a share, before the
-- ship's limits count as others.
local LIMITS = { "linearDrag", "angularDrag", "thrustForward", "thrustReverse", "thrustRight", "thrustUp",
    "torquePitch", "torqueYaw", "torqueRoll" }
local LIMIT_STEP = 0.02

--- A ship's flight limits: the profile its flight systems read. It is its class's as long as the ship
--- flies as it was built, and one of its own when it doesn't.
---@class FlightProfileComponent: Component
---@field private _class FlightProfile
---@field private _profile FlightProfile
---@field private _own table
---@field private _limits table<string, number> The limits as they last counted as changed
---@field private _revision integer
---@overload fun(profile: FlightProfile): FlightProfileComponent
local FlightProfileComponent = Subclass("FlightProfileComponent", Component, function(self, profile)
    self:setComponentName("FlightProfile")

    self._class, self._profile, self._own = profile, profile, {}
    self._limits, self._revision = {}, 0
    for _, field in ipairs(LIMITS) do self._limits[field] = profile[field] end
end)

---@return FlightProfile
function FlightProfileComponent:getProfile() return self._profile end

---The profile of its class: of the ship as it was built.
---@return FlightProfile
function FlightProfileComponent:getClass() return self._class end

---A table for a profile of the ship's own, the same one each time.
---@return table
function FlightProfileComponent:getOwn() return self._own end

---Counts the changes of its limits that an autopilot has to know of.
---@return integer
function FlightProfileComponent:getRevision() return self._revision end

---The limits an autopilot plans with, as they last counted as changed.
---@return table<string, number>
function FlightProfileComponent:getLimits() return self._limits end

---How the limits differ from the ones an autopilot was given (`getLimits` of some time ago).
---@param given table<string, number>
---@return boolean differ Whether one of them counts as another
---@return number gained The share the one that rose most has gained, 0 when none rose
function FlightProfileComponent:compareLimits(given)
    local differ, gained = false, 0
    for _, field in ipairs(LIMITS) do
        local change = self._limits[field] / given[field] - 1
        differ, gained = differ or math.abs(change) > LIMIT_STEP, math.max(gained, change)
    end
    return differ, gained
end

---Makes the ship fly by `profile`: its class's, or its own (`getOwn`, whose numbers may have changed).
---@param profile FlightProfile
function FlightProfileComponent:setProfile(profile)
    self._profile = profile
    for _, field in ipairs(LIMITS) do
        if math.abs(profile[field] / self._limits[field] - 1) > LIMIT_STEP then
            for _, name in ipairs(LIMITS) do self._limits[name] = profile[name] end
            self._revision = self._revision + 1
            return
        end
    end
end

--- The profile of a ship that flies; a ship without one is a set-up error.
---@param shipEntity Entity
---@return FlightProfile
function FlightProfileComponent.ProfileOf(shipEntity)
    local component = shipEntity:get(FlightProfileComponent)
    if not component then error("ship has no FlightProfile: " .. tostring(shipEntity)) end
    return (component:getProfile())
end

return FlightProfileComponent
