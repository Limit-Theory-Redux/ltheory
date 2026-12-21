local ffi = require('ffi')
local libphx = require('libphx').lib

---@param t BSP
---@param _mt FfiMetatable<BSP>
function onDef_BSP(t, _mt)
    t.Create = function(...)
        ---@type integer
        local e = libphx.Mesh_Validate(...)
        if e ~= 0 then
            Log.Warn('BSP Incoming Mesh Error:')
            libphx.Error_Print(e)
        end
        return Core.ManagedObject(libphx.BSP_Create(...), libphx.BSP_Free)
    end
end

-- These now take the current Renderer as an explicit argument (see
-- doc/engine/render-thread.md); inject the global `Renderer` set by
-- SetEngine so call sites don't change.
---@param _t BSP
---@param mt FfiMetatable<BSP>
function onDef_BSP_t(_t, mt)
    mt.__index.drawNode = function(self, nodeRef, color)
        ffi.gc(nodeRef --[[@as ffi.cdata*]], nil)
        libphx.BSP_DrawNode(self, Renderer, nodeRef, color)
    end

    mt.__index.drawNodeSplit = function(self, nodeRef)
        ffi.gc(nodeRef --[[@as ffi.cdata*]], nil)
        libphx.BSP_DrawNodeSplit(self, Renderer, nodeRef)
    end

    mt.__index.drawLineSegment = function(self, lineSegment, eye)
        libphx.BSP_DrawLineSegment(self, Renderer, lineSegment, eye)
    end

    mt.__index.drawSphere = function(self, sphere)
        libphx.BSP_DrawSphere(self, Renderer, sphere)
    end
end
