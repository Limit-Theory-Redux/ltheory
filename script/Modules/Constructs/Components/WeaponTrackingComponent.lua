local Component = require("Core.ECS.Component")

---@param self WeaponTrackingComponent
---@param config? { moduleRef?: ProceduralContentRef, moduleStats?: table<string, number> }
local function initWeaponTrackingComponent(self, config)
    self:setComponentName("WeaponTracking")

    config = config or {}
    self.moduleRef = config.moduleRef
    self.moduleStats = config.moduleStats or {}
    self.track = nil
    self.targetKey = nil
    self.sampleTime = 0
    self.confidence = 0
end

---@class (exact) WeaponTrackingComponent: Component
---@field moduleRef ProceduralContentRef|nil
---@field moduleStats table<string, number>
---@field track ContactTrack|nil
---@field targetKey string|nil
---@field sampleTime number
---@field confidence number
---@overload fun(config?: { moduleRef?: ProceduralContentRef, moduleStats?: table<string, number> }): WeaponTrackingComponent
local WeaponTrackingComponent = Subclass("WeaponTrackingComponent", Component, initWeaponTrackingComponent)

function WeaponTrackingComponent:getModuleRef()
    return self.moduleRef
end

---@param moduleRef ProceduralContentRef|nil
function WeaponTrackingComponent:setModuleRef(moduleRef)
    self.moduleRef = moduleRef
end

function WeaponTrackingComponent:getTrack()
    return self.track
end

---@param targetKey string|nil
function WeaponTrackingComponent:reset(targetKey)
    self.track = nil
    self.targetKey = targetKey
    self.sampleTime = 0
    self.confidence = 0
end

return WeaponTrackingComponent
