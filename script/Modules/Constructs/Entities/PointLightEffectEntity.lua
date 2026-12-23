local Entity = require("Core.ECS.Entity")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")

---@class (exact) PointLightEffectConfig
---@field position? Position
---@field pointLight? { color?: ColorLike, radius?: number, intensity?: number, duration?: number, fadeOutDuration?: number }
---@field color? ColorLike
---@field radius? number
---@field intensity? number
---@field duration? number
---@field fadeOutDuration? number
---@field kind? string

---@param seed GameSeed
---@param config PointLightEffectConfig|nil
---@return Entity
return function(seed, config)
    config = config or {}
    local pointLight = config.pointLight or {}
    local rawColor = pointLight.color or config.color
    local entity = Entity.Create(
        "PointLightEffectEntity",
        Core.Seed(seed or 0),
        Physics.Transform(),
        Rendering.PointLight(
            rawColor and Color.from(rawColor) or Color(0, 0, 0, 1),
            pointLight.radius or config.radius or 0,
            pointLight.intensity or config.intensity or 1),
        Rendering.LightEffect(
            config.duration or pointLight.duration or 0,
            config.fadeOutDuration or pointLight.fadeOutDuration,
            config.kind or "transient"))

    local transform = entity:get(Physics.Transform)
    if transform then transform:setPos(config.position or Position()) end
    return entity
end
