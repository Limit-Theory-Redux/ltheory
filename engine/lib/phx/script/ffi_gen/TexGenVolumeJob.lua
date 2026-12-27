-- AUTO GENERATED. DO NOT MODIFY!
-- TexGenVolumeJob -------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct TexGenVolumeJob {} TexGenVolumeJob;
    ]]

    return 1, 'TexGenVolumeJob'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local TexGenVolumeJob

    do -- C Definitions
        ffi.cdef [[
            void   TexGenVolumeJob_Free       (TexGenVolumeJob*);
            bool   TexGenVolumeJob_DrawSlices (TexGenVolumeJob*, Renderer* r, int slices);
            Tex3D* TexGenVolumeJob_Volume     (TexGenVolumeJob const*);
        ]]
    end

    do -- Global Symbol Table
        TexGenVolumeJob = {}

        if onDef_TexGenVolumeJob then onDef_TexGenVolumeJob(TexGenVolumeJob, mt) end
        TexGenVolumeJob = setmetatable(TexGenVolumeJob, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('TexGenVolumeJob')
        local mt = {
            __index = {
                drawSlices = libphx.TexGenVolumeJob_DrawSlices,
                volume     = function(self)
                    local _instance = libphx.TexGenVolumeJob_Volume(self)
                    return (Core.ManagedObject(_instance, libphx.Tex3D_Free))
                end,
            },
        }

        if onDef_TexGenVolumeJob_t then onDef_TexGenVolumeJob_t(t, mt) end
        TexGenVolumeJob_t = ffi.metatype(t, mt)
    end

    return TexGenVolumeJob
end

return Loader
