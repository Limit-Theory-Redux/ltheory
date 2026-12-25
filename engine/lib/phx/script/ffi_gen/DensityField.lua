-- AUTO GENERATED. DO NOT MODIFY!
-- DensityField ----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct DensityField {} DensityField;
    ]]

    return 1, 'DensityField'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local DensityField

    do -- C Definitions
        ffi.cdef [[
            void          DensityField_Free      (DensityField*);
            DensityField* DensityField_Create    (uint32 dims);
            void          DensityField_AddTerm   (DensityField*, DensityTermKind kind, double weight, double a, double b, double c, double d, double e, double f);
            void          DensityField_AddCentre (DensityField*, double x, double y, double z, double w);
            void          DensityField_AddNoise  (DensityField*, double weight, double frequency, uint32 octaves, bool multiply, uint64 seed, double ox, double oy, double oz);
            double        DensityField_Sample    (DensityField const*, double x, double y, double z, double density);
            int           DensityField_Region    (DensityField const*, double x, double y, double z);
        ]]
    end

    do -- Global Symbol Table
        DensityField = {
            Create    = function(dims)
                local _instance = libphx.DensityField_Create(dims)
                return (Core.ManagedObject(_instance, libphx.DensityField_Free))
            end,
        }

        if onDef_DensityField then onDef_DensityField(DensityField, mt) end
        DensityField = setmetatable(DensityField, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('DensityField')
        local mt = {
            __index = {
                addTerm   = libphx.DensityField_AddTerm,
                addCentre = libphx.DensityField_AddCentre,
                addNoise  = libphx.DensityField_AddNoise,
                sample    = libphx.DensityField_Sample,
                region    = libphx.DensityField_Region,
            },
        }

        if onDef_DensityField_t then onDef_DensityField_t(t, mt) end
        DensityField_t = ffi.metatype(t, mt)
    end

    return DensityField
end

return Loader
