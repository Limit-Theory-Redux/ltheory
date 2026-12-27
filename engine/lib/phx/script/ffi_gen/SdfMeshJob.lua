-- AUTO GENERATED. DO NOT MODIFY!
-- SdfMeshJob ------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct SdfMeshJob {} SdfMeshJob;
    ]]

    return 1, 'SdfMeshJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local SdfMeshJob

    do -- C Definitions
        ffi.cdef [[
            void  SdfMeshJob_Free     (SdfMeshJob*);
            bool  SdfMeshJob_Poll     (SdfMeshJob*);
            void  SdfMeshJob_Wait     (SdfMeshJob*, Renderer* r);
            Mesh* SdfMeshJob_TakeMesh (SdfMeshJob*);
        ]]
    end

    do -- Global Symbol Table
        SdfMeshJob = {}

        if onDef_SdfMeshJob then onDef_SdfMeshJob(SdfMeshJob, mt) end
        SdfMeshJob = setmetatable(SdfMeshJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('SdfMeshJob')
        local mt = {
            __index = {
                poll     = libphx.SdfMeshJob_Poll,
                wait     = libphx.SdfMeshJob_Wait,
                takeMesh = function(self)
                    local _instance = libphx.SdfMeshJob_TakeMesh(self)
                    return (Core.ManagedObject(_instance, libphx.Mesh_Free))
                end,
            },
        }

        if onDef_SdfMeshJob_t then onDef_SdfMeshJob_t(t, mt) end
        SdfMeshJob_t = ffi.metatype(t, mt)
    end

    return SdfMeshJob
end

return Loader
