-- AUTO GENERATED. DO NOT MODIFY!
-- DensityTermKind -------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef uint8 DensityTermKind;
    ]]

    return 2, 'DensityTermKind'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local DensityTermKind

    do -- C Definitions
        ffi.cdef [[
            cstr            DensityTermKind_ToString(DensityTermKind);
        ]]
    end

    do -- Global Symbol Table
        DensityTermKind = {
            Disc     = 0,
            Core     = 1,
            Arms     = 2,
            Bar      = 3,
            Ring     = 4,
            Clusters = 5,
            Radial   = 6,
            Density  = 7,
            Constant = 8,

            ToString = libphx.DensityTermKind_ToString,
        }

        if onDef_DensityTermKind then onDef_DensityTermKind(DensityTermKind, mt) end
        DensityTermKind = setmetatable(DensityTermKind, mt)
    end

    return DensityTermKind
end

return Loader
