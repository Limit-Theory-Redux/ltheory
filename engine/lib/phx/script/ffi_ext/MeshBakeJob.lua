local libphx = require('libphx').lib

---@param _t MeshBakeJob
---@param mt FfiMetatable<MeshBakeJob>
function onDef_MeshBakeJob_t(_t, mt)
    ---@param self MeshBakeJob
    ---@param budget? number
    ---@return boolean
    mt.__index.step = function(self, budget)
        return libphx.MeshBakeJob_Step(self, Renderer, budget or 0.004)
    end

    mt.__index.finish = function(self)
        libphx.MeshBakeJob_Finish(self, Renderer)
    end
end
