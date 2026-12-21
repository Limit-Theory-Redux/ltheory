-- AUTO GENERATED. DO NOT MODIFY!
-- MeshBakeJob -----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct MeshBakeJob {} MeshBakeJob;
    ]]

    return 1, 'MeshBakeJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local MeshBakeJob

    do -- C Definitions
        ffi.cdef [[
            void  MeshBakeJob_Free     (MeshBakeJob*);
            bool  MeshBakeJob_Step     (MeshBakeJob*, Renderer* r, double budget);
            void  MeshBakeJob_Finish   (MeshBakeJob*, Renderer* r);
            float MeshBakeJob_Progress (MeshBakeJob const*);
        ]]
    end

    do -- Global Symbol Table
        MeshBakeJob = {}

        if onDef_MeshBakeJob then onDef_MeshBakeJob(MeshBakeJob, mt) end
        MeshBakeJob = setmetatable(MeshBakeJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('MeshBakeJob')
        local mt = {
            __index = {
                step     = libphx.MeshBakeJob_Step,
                finish   = libphx.MeshBakeJob_Finish,
                progress = libphx.MeshBakeJob_Progress,
            },
        }

        if onDef_MeshBakeJob_t then onDef_MeshBakeJob_t(t, mt) end
        MeshBakeJob_t = ffi.metatype(t, mt)
    end

    return MeshBakeJob
end

return Loader
