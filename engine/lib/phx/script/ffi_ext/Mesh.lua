local libphx = require('libphx').lib

---@param _t Mesh
---@param mt FfiMetatable<Mesh>
function onDef_Mesh_t(_t, mt)
    mt.__index.getBound  = function(self)
        local b = Box3f()
        libphx.Mesh_GetBound(self, b)
        return b
    end
    mt.__index.getCenter = function(self)
        local v = Vec3f()
        libphx.Mesh_GetCenter(self, v)
        return v
    end

    -- These take the current Renderer as an explicit argument (see
    -- doc/engine/render-thread.md); inject the global `Renderer` set by
    -- SetEngine so call sites don't change. Meshes are drawn through a pass:
    -- `pass:drawMesh(mesh)`, `pass:drawMeshInstanced(mesh, instances, count)` and
    -- `pass:drawInstancedIndices(mesh, indices, count)`.
    ---@param self Mesh
    ---@param radius number
    mt.__index.computeAO = function(self, radius)
        libphx.Mesh_ComputeAO(self, Renderer, radius)
    end

    ---@param self Mesh
    ---@param radius number
    ---@return MeshBakeJob
    mt.__index.aoJob = function(self, radius)
        local _instance = libphx.Mesh_AOJob(self, Renderer, radius)
        return assert(Core.ManagedObject(_instance, libphx.MeshBakeJob_Free))
    end

    ---@param self Mesh
    ---@param sdf Tex3D
    ---@param radius number
    mt.__index.computeOcclusion = function(self, sdf, radius)
        libphx.Mesh_ComputeOcclusion(self, Renderer, sdf, radius)
    end

    ---@param self Mesh
    ---@param sdf Tex3D
    ---@param radius number
    ---@return MeshBakeJob
    mt.__index.occlusionJob = function(self, sdf, radius)
        local _instance = libphx.Mesh_OcclusionJob(self, Renderer, sdf, radius)
        return assert(Core.ManagedObject(_instance, libphx.MeshBakeJob_Free))
    end

    mt.__index.resourceId = function(self)
        return libphx.Mesh_ResourceId(self, Renderer)
    end

    ---@param self Mesh
    ---@param scale number
    mt.__index.drawNormals = function(self, scale)
        libphx.Mesh_DrawNormals(self, Renderer, scale)
    end
end
