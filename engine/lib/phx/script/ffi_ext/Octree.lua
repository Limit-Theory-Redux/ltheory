local libphx = require('libphx').lib

-- Now takes the current Renderer as an explicit argument (see
-- doc/engine/render-thread.md); inject the global `Renderer` set by
-- SetEngine so call sites don't change.
---@param _t Octree
---@param mt FfiMetatable<Octree>
function onDef_Octree_t(_t, mt)
    mt.__index.draw = function(self)
        libphx.Octree_Draw(self, Renderer)
    end
end
