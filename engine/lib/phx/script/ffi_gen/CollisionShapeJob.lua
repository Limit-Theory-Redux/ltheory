-- AUTO GENERATED. DO NOT MODIFY!
-- CollisionShapeJob -----------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct CollisionShapeJob {} CollisionShapeJob;
    ]]

    return 1, 'CollisionShapeJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local CollisionShapeJob

    do -- C Definitions
        ffi.cdef [[
            void CollisionShapeJob_Free (CollisionShapeJob*);
            bool CollisionShapeJob_Poll (CollisionShapeJob*);
        ]]
    end

    do -- Global Symbol Table
        CollisionShapeJob = {}

        if onDef_CollisionShapeJob then onDef_CollisionShapeJob(CollisionShapeJob, mt) end
        CollisionShapeJob = setmetatable(CollisionShapeJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('CollisionShapeJob')
        local mt = {
            __index = {
                poll = libphx.CollisionShapeJob_Poll,
            },
        }

        if onDef_CollisionShapeJob_t then onDef_CollisionShapeJob_t(t, mt) end
        CollisionShapeJob_t = ffi.metatype(t, mt)
    end

    return CollisionShapeJob
end

return Loader
