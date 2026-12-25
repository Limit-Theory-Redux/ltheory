-- Render Settings Moved from 'Render/RenderPipeline' --
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function km(k) return metres(k * 1000) end
Config.render.camera = {
    fov                 = 90,
    -- The Panini projection's strength (PaniniProjection): 0 the plain perspective, 1 the classic
    -- Panini; the sides of a wide view are drawn in instead of stretched
    panini              = 0.5,   -- Horizontal, degrees: 60 - 120 (the projection's vertical one follows the screen's shape)
    -- Both zNear/zFar potentially duplicated in 'Config/genConfig'
    -- The GPU clips at the scene depth's own near plane (include/scene_depth), so this only bounds frustum culling (1 m)
    zNear               = metres(1),
    zFar                = km(1e9), -- for solar system scale rendering
}