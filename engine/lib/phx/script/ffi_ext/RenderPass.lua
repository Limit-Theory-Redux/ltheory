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
function onDef_RenderPass_t(t, mt)
    local index = mt.__index

    index.finish = function(self)
        libphx.RenderPass_Finish(self, Renderer)
    end

    index.setPipeline = function(self, pipeline)
        libphx.RenderPass_SetPipeline(self, Renderer, pipeline)
    end

    --- Makes `pipeline` for this pass's attachments on a thread of its own, drawing nothing (see
    --- `RenderPass::warm_pipeline`).
    index.warmPipeline = function(self, pipeline)
        libphx.RenderPass_WarmPipeline(self, Renderer, pipeline)
    end

    --- `warmPipeline` for a mesh pipeline (a material's): made for each vertex format of the meshes
    --- there are.
    index.warmPipelineMeshes = function(self, pipeline)
        libphx.RenderPass_WarmPipelineMeshes(self, Renderer, pipeline)
    end

    --- `pass:setInputs(view0, sampler0, view1, sampler1, ...)`: group 3
    --- textures (up to 6), bound together before the next draw.
    --- (Named arguments: LuaJIT can't compile reading them out of `...` one by one.)
    index.setInputs = function(self, view0, sampler0, view1, sampler1, view2, sampler2, view3, sampler3,
                               view4, sampler4, view5, sampler5)
        libphx.RenderPass_SetInput(self, Renderer, 0, view0, sampler0)
        if view1 == nil then return end
        libphx.RenderPass_SetInput(self, Renderer, 1, view1, sampler1)
        if view2 == nil then return end
        libphx.RenderPass_SetInput(self, Renderer, 2, view2, sampler2)
        if view3 == nil then return end
        libphx.RenderPass_SetInput(self, Renderer, 3, view3, sampler3)
        if view4 == nil then return end
        libphx.RenderPass_SetInput(self, Renderer, 4, view4, sampler4)
        if view5 == nil then return end
        libphx.RenderPass_SetInput(self, Renderer, 5, view5, sampler5)
    end

    index.setInput = function(self, slot, view, sampler)
        libphx.RenderPass_SetInput(self, Renderer, slot, view, sampler)
    end

    index.clearInput = function(self, slot)
        libphx.RenderPass_ClearInput(self, Renderer, slot)
    end

    index.setBindGroup = function(self, group, bindGroup)
        libphx.RenderPass_SetBindGroup(self, Renderer, group, bindGroup)
    end

    --- Binds a scene material's group 1 (`material.handle`, its `MaterialParams` and textures) for the
    --- draws that follow; the material must be committed outside the pass first.
    index.setMaterial = function(self, material)
        libphx.RenderPass_SetMaterial(self, Renderer, material)
    end

    index.drawMesh = function(self, mesh)
        libphx.RenderPass_DrawMesh(self, Renderer, mesh)
    end

    --- Instanced draw: `instances` is a cdata `InstanceData[?]` array (model
    --- matrix, color, scale per instance; see `instanced.glsl`). Copied into
    --- the vertex ring, so the array can be reused at once.
    index.drawMeshInstanced = function(self, mesh, instances, count)
        libphx.RenderPass_DrawMeshInstanced(self, Renderer, mesh, instances, count)
    end

    --- Texture-fetch instancing: `indices` is a cdata `uint32_t[?]` array, one
    --- index per instance into the static data texture the shader reads.
    --- Copied into the vertex ring (4 bytes per instance).
    index.drawInstancedIndices = function(self, mesh, indices, count)
        libphx.RenderPass_DrawInstancedIndices(self, Renderer, mesh, indices, count)
    end

    index.drawFullscreen = function(self)
        libphx.RenderPass_DrawFullscreen(self, Renderer)
    end

    index.setViewport = function(self, x, y, width, height)
        libphx.RenderPass_SetViewport(self, Renderer, x, y, width, height)
    end

    index.setScissor = function(self, x, y, width, height)
        libphx.RenderPass_SetScissor(self, Renderer, x, y, width, height)
    end

    index.clearScissor = function(self)
        libphx.RenderPass_ClearScissor(self, Renderer)
    end

    index.setUiTransform = function(self, transform)
        libphx.RenderPass_SetUiTransform(self, Renderer, transform)
    end

    --- `pass:alloc(T)`: a zeroed `T*` (T from `shader:blockType(name)`) that
    --- becomes the group-2 block of the next draw. Write its fields, then
    --- draw; the pointer is stale once the draw is recorded.
    local pointerTypes = setmetatable({}, { __mode = 'k' })
    index.alloc = function(self, T)
        local pointerType = pointerTypes[T]
        if not pointerType then
            pointerType = ffi.typeof('$ *', T)
            pointerTypes[T] = pointerType
        end
        return (ffi.cast(pointerType, libphx.RenderPass_Alloc(self, Renderer, ffi.sizeof(T))))
    end
end
