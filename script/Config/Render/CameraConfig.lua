-- Render Settings Moved from 'Render/RenderPipeline' --
Config.render.camera = {
    fov                 = 70,   -- Float: 50 - 100
    -- Both zNear/zFar potentially duplicated in 'Config/genConfig'
    -- Log depth means the GPU never clips at zNear, so this only bounds frustum culling (1 m)
    zNear               = 1e-4,
    -- Matches `farPlane` in res/shader/include/common.glsl: past it the log
    -- depth clips. 1e10 (1e11 km) clears the outermost planet zones (1e9),
    -- so a star seen from the edge of its system is not cut away.
    zFar                = 1e10,
}