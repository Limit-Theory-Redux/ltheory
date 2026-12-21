-- AUTO GENERATED. DO NOT MODIFY!
-- Plane -----------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Plane {
            float nx;
            float ny;
            float nz;
            float d;
        } Plane;
    ]]

    return 1, 'Plane'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Plane

    do -- C Definitions
        ffi.cdef [[
            void  Plane_Free     (Plane*);
            Error Plane_Validate (Plane const*);
        ]]
    end

    do -- Global Symbol Table
        Plane = {}

        local mt = {
            __call = function(t, ...) return Plane_t(...) end,
        }

        if onDef_Plane then onDef_Plane(Plane, mt) end
        Plane = setmetatable(Plane, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Plane')
        local mt = {
            __index = {
                clone    = function(x) return Plane_t(x) end,
                validate = libphx.Plane_Validate,
            },
        }

        if onDef_Plane_t then onDef_Plane_t(t, mt) end
        Plane_t = ffi.metatype(t, mt)
    end

    return Plane
end

return Loader
