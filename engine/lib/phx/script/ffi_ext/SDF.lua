local libphx = require('libphx').lib

-- Now takes the current Renderer as an explicit argument (see
-- doc/engine/render-thread.md); inject the global `Renderer` set by
-- SetEngine so call sites don't change.
---@param t SDF
---@param _mt FfiMetatable<SDF>
function onDef_SDF(t, _mt)
    ---@param tex Tex3D
    ---@return SDF
    t.FromTex3D = function(tex)
        local _instance = libphx.SDF_FromTex3D(Renderer, tex)
        return assert(Core.ManagedObject(_instance, libphx.SDF_Free))
    end
end
