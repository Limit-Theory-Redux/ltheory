-- AUTO GENERATED. DO NOT MODIFY!
-- BluePoints ------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct BluePoints {} BluePoints;
    ]]

    return 1, 'BluePoints'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local BluePoints

    do -- C Definitions
        ffi.cdef [[
            void        BluePoints_Free           (BluePoints*);
            BluePoints* BluePoints_Sample         (DensityField const* field, uint32 count, double radius, double height, double candidatesPerPoint, double sigmaFactor, double densityWeight, double cutoff, uint64 seed);
            uint32      BluePoints_Count          (BluePoints const*);
            uint32      BluePoints_CandidateCount (BluePoints const*);
            double      BluePoints_X              (BluePoints const*, uint32 i);
            double      BluePoints_Y              (BluePoints const*, uint32 i);
            double      BluePoints_Z              (BluePoints const*, uint32 i);
            double      BluePoints_Density        (BluePoints const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        BluePoints = {
            Sample         = function(field, count, radius, height, candidatesPerPoint, sigmaFactor, densityWeight, cutoff, seed)
                local _instance = libphx.BluePoints_Sample(field, count, radius, height, candidatesPerPoint, sigmaFactor, densityWeight, cutoff, seed)
                return (Core.ManagedObject(_instance, libphx.BluePoints_Free))
            end,
        }

        if onDef_BluePoints then onDef_BluePoints(BluePoints, mt) end
        BluePoints = setmetatable(BluePoints, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('BluePoints')
        local mt = {
            __index = {
                count          = libphx.BluePoints_Count,
                candidateCount = libphx.BluePoints_CandidateCount,
                x              = libphx.BluePoints_X,
                y              = libphx.BluePoints_Y,
                z              = libphx.BluePoints_Z,
                density        = libphx.BluePoints_Density,
            },
        }

        if onDef_BluePoints_t then onDef_BluePoints_t(t, mt) end
        BluePoints_t = ffi.metatype(t, mt)
    end

    return BluePoints
end

return Loader
