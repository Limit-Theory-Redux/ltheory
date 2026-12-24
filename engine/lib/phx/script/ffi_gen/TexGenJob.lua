-- AUTO GENERATED. DO NOT MODIFY!
-- TexGenJob -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct TexGenJob {} TexGenJob;
    ]]

    return 1, 'TexGenJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local TexGenJob

    do -- C Definitions
        ffi.cdef [[
            void     TexGenJob_Free       (TexGenJob*);
            bool     TexGenJob_Step       (TexGenJob*, Renderer* r, double seconds);
            bool     TexGenJob_DrawRows   (TexGenJob*, Renderer* r, int rows);
            double   TexGenJob_RowSeconds (TexGenJob const*);
            double   TexGenJob_Progress   (TexGenJob const*);
            TexCube* TexGenJob_Cube       (TexGenJob const*);
        ]]
    end

    do -- Global Symbol Table
        TexGenJob = {}

        if onDef_TexGenJob then onDef_TexGenJob(TexGenJob, mt) end
        TexGenJob = setmetatable(TexGenJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('TexGenJob')
        local mt = {
            __index = {
                step       = libphx.TexGenJob_Step,
                drawRows   = libphx.TexGenJob_DrawRows,
                rowSeconds = libphx.TexGenJob_RowSeconds,
                progress   = libphx.TexGenJob_Progress,
                cube       = function(self)
                    local _instance = libphx.TexGenJob_Cube(self)
                    return (Core.ManagedObject(_instance, libphx.TexCube_Free))
                end,
            },
        }

        if onDef_TexGenJob_t then onDef_TexGenJob_t(t, mt) end
        TexGenJob_t = ffi.metatype(t, mt)
    end

    return TexGenJob
end

return Loader
