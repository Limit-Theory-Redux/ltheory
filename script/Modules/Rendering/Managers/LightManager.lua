---Holds the point-light list shared between simulation and rendering.
---PointLightSystem publishes the collected lights each update; RenderCoreSystem
---and the weapon testbed read them back through getPointLights().
---@class LightManager
---@overload fun(): LightManager
local LightManager = Class("LightManager", function(self)
    self.pointLights = {}
    ---@type table<string, table[]> lights a system rebuilds as a list each update, by its name
    self.sourceLights = {}
    self.diagnosticsEnabled = false
end)

--- Replace the lights `source` gives (no entities: a list it rebuilds each
--- update, like the ships' engines and lamps). Each light is
--- `{ pos = Position, color = Vec3f, radius, intensity, dir = Vec3f|nil, cone = number|nil }`:
--- with `dir`, a spotlight shining that way, `cone` the cosine of its half
--- angle. PointLightSystem adds them to the frame's lights.
---@param source string
---@param lights table[]
function LightManager:setSourceLights(source, lights)
    self.sourceLights[source] = lights
end

---@return table<string, table[]>
function LightManager:getSourceLights()
    return self.sourceLights
end

---@param lights table[]
function LightManager:setPointLights(lights)
    self.pointLights = lights or {}
end

---@return table[]
function LightManager:getPointLights()
    return self.pointLights
end

function LightManager:clearPointLights()
    self.pointLights = {}
    self.sourceLights = {}
end

---@param enabled boolean
function LightManager:setDiagnosticsEnabled(enabled)
    self.diagnosticsEnabled = enabled == true
end

---@return boolean
function LightManager:isDiagnosticsEnabled()
    return self.diagnosticsEnabled == true
end

return LightManager()
