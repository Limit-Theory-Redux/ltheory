-- AUTO GENERATED. DO NOT MODIFY!
-- HullField -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct HullField {} HullField;
    ]]

    return 1, 'HullField'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local HullField

    do -- C Definitions
        ffi.cdef [[
            void       HullField_Free      (HullField*);
            HullField* HullField_Bake      (Mesh const* mesh, int cellsAcross, int maxAlong, float marginSide, float marginFront, float marginBack, float low, float span);
            int        HullField_Nx        (HullField const*);
            int        HullField_Ny        (HullField const*);
            int        HullField_Nz        (HullField const*);
            Vec3f      HullField_Lo        (HullField const*);
            Vec3f      HullField_Hi        (HullField const*);
            float      HullField_Radius    (HullField const*);
            float      HullField_Middle    (HullField const*);
            float      HullField_Length    (HullField const*);
            float      HullField_CenterX   (HullField const*);
            float      HullField_CenterY   (HullField const*);
            void       HullField_WriteSlot (HullField const*, uint8* dst, uint64 dst_size, int width, int height, int x, int y, int sx, int sy, int sz);
        ]]
    end

    do -- Global Symbol Table
        HullField = {
            Bake      = function(mesh, cellsAcross, maxAlong, marginSide, marginFront, marginBack, low, span)
                local _instance = libphx.HullField_Bake(mesh, cellsAcross, maxAlong, marginSide, marginFront, marginBack, low, span)
                return (Core.ManagedObject(_instance, libphx.HullField_Free))
            end,
        }

        if onDef_HullField then onDef_HullField(HullField, mt) end
        HullField = setmetatable(HullField, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('HullField')
        local mt = {
            __index = {
                nx        = libphx.HullField_Nx,
                ny        = libphx.HullField_Ny,
                nz        = libphx.HullField_Nz,
                lo        = libphx.HullField_Lo,
                hi        = libphx.HullField_Hi,
                radius    = libphx.HullField_Radius,
                middle    = libphx.HullField_Middle,
                length    = libphx.HullField_Length,
                centerX   = libphx.HullField_CenterX,
                centerY   = libphx.HullField_CenterY,
                writeSlot = libphx.HullField_WriteSlot,
            },
        }

        if onDef_HullField_t then onDef_HullField_t(t, mt) end
        HullField_t = ffi.metatype(t, mt)
    end

    return HullField
end

return Loader
