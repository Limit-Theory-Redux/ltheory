local ffi = require('ffi')
local libphx = require('libphx').lib

-- Hand-written export (the FFI generator cannot return raw pointers): the
-- group-2 block of the next draw, in uniform ring staging.
ffi.cdef [[
    uint8* RenderPass_Alloc(RenderPass const*, Renderer* r, uint32 size);
]]

-- A `RenderPass` records pass commands on the current Renderer (see
-- doc/engine/render-api-v2.md); inject the global `Renderer` set by
-- SetEngine so call sites don't pass it.
---@param _t RenderPass
---@param mt FfiMetatable<RenderPass>
function onDef_RenderPass_t(_t, mt)
    local index = mt.__index

    index.finish = function(self)
        libphx.RenderPass_Finish(self, Renderer)
    end

    ---@param self RenderPass
    ---@param pipeline integer
    index.setPipeline = function(self, pipeline)
        libphx.RenderPass_SetPipeline(self, Renderer, pipeline)
    end

    --- `pass:setInputs(view0, sampler0, view1, sampler1, ...)`: group 3
    --- textures (up to 4), bound together before the next draw.
    index.setInputs = function(self, ...)
        local n = select('#', ...)
        for i = 1, n, 2 do
            local view, sampler = select(i, ...)
            if type(view) ~= "number" and type(sampler) == "number" then
                libphx.RenderPass_SetInput(self, Renderer, (i - 1) / 2, view, sampler)
            end
        end
    end

    ---@param self RenderPass
    ---@param slot integer
    ---@param view TexView
    ---@param sampler integer
    index.setInput = function(self, slot, view, sampler)
        libphx.RenderPass_SetInput(self, Renderer, slot, view, sampler)
    end

    ---@param self RenderPass
    ---@param slot integer
    index.clearInput = function(self, slot)
        libphx.RenderPass_ClearInput(self, Renderer, slot)
    end

    ---@param self RenderPass
    ---@param group integer
    ---@param bindGroup BindGroup
    index.setBindGroup = function(self, group, bindGroup)
        libphx.RenderPass_SetBindGroup(self, Renderer, group, bindGroup)
    end

    ---@param self RenderPass
    ---@param mesh Mesh
    index.drawMesh = function(self, mesh)
        libphx.RenderPass_DrawMesh(self, Renderer, mesh)
    end

    --- Instanced draw: `instances` is a cdata `InstanceData[?]` array (model
    --- matrix, color, scale per instance). Copied into
    --- the vertex ring, so the array can be reused at once.
    ---@param self RenderPass
    ---@param mesh Mesh
    ---@param instances ffi.cdata*
    ---@param count integer
    index.drawMeshInstanced = function(self, mesh, instances, count)
        libphx.RenderPass_DrawMeshInstanced(self, Renderer, mesh, instances, count)
    end

    --- Texture-fetch instancing: `indices` is a cdata `uint32_t[?]` array, one
    --- index per instance into the static data texture the shader reads.
    --- Copied into the vertex ring (4 bytes per instance).
    ---@param self RenderPass
    ---@param mesh Mesh
    ---@param indices ffi.cdata*
    ---@param count integer
    index.drawInstancedIndices = function(self, mesh, indices, count)
        libphx.RenderPass_DrawInstancedIndices(self, Renderer, mesh, indices, count)
    end

    index.drawFullscreen = function(self)
        libphx.RenderPass_DrawFullscreen(self, Renderer)
    end

    ---@param self RenderPass
    ---@param x number
    ---@param y number
    ---@param width number
    ---@param height number
    index.setViewport = function(self, x, y, width, height)
        libphx.RenderPass_SetViewport(self, Renderer, x, y, width, height)
    end

    ---@param self RenderPass
    ---@param x number
    ---@param y number
    ---@param width number
    ---@param height number
    index.setScissor = function(self, x, y, width, height)
        libphx.RenderPass_SetScissor(self, Renderer, x, y, width, height)
    end

    index.clearScissor = function(self)
        libphx.RenderPass_ClearScissor(self, Renderer)
    end

    ---@param self RenderPass
    ---@param transform Matrix
    index.setUiTransform = function(self, transform)
        libphx.RenderPass_SetUiTransform(self, Renderer, transform)
    end

    --- `pass:alloc(T)`: a zeroed `T*` (T from `shader:blockType(name)`) that
    --- becomes the group-2 block of the next draw. Write its fields, then
    --- draw; the pointer is stale once the draw is recorded.
    ---@type table<ffi.ctype*, ffi.ctype*>
    local pointerTypes = setmetatable({}, { __mode = 'k' })
    ---@generic T
    ---@param self RenderPass
    ---@param T ShaderBlockType<T>
    ---@return T
    index.alloc = function(self, T)
        local pointerType = pointerTypes[T]
        if not pointerType then
            pointerType = ffi.typeof('$ *', T)
            pointerTypes[T] = pointerType
        end
        return ffi.cast(pointerType, libphx.RenderPass_Alloc(self, Renderer, assert(ffi.sizeof(T))))
    end
end
