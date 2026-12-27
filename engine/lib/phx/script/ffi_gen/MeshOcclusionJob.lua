-- AUTO GENERATED. DO NOT MODIFY!
-- MeshOcclusionJob ------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct MeshOcclusionJob {} MeshOcclusionJob;
    ]]

    return 1, 'MeshOcclusionJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local MeshOcclusionJob

    do -- C Definitions
        ffi.cdef [[
            void MeshOcclusionJob_Free (MeshOcclusionJob*);
            bool MeshOcclusionJob_Poll (MeshOcclusionJob*, Renderer* r);
            void MeshOcclusionJob_Wait (MeshOcclusionJob*, Renderer* r);
        ]]
    end

    do -- Global Symbol Table
        MeshOcclusionJob = {}

        if onDef_MeshOcclusionJob then onDef_MeshOcclusionJob(MeshOcclusionJob, mt) end
        MeshOcclusionJob = setmetatable(MeshOcclusionJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('MeshOcclusionJob')
        local mt = {
            __index = {
                poll = libphx.MeshOcclusionJob_Poll,
                wait = libphx.MeshOcclusionJob_Wait,
            },
        }

        if onDef_MeshOcclusionJob_t then onDef_MeshOcclusionJob_t(t, mt) end
        MeshOcclusionJob_t = ffi.metatype(t, mt)
    end

    return MeshOcclusionJob
end

return Loader
