-- AUTO GENERATED. DO NOT MODIFY!
-- Ray -------------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Ray {
            double px;
            double py;
            double pz;
            double dirx;
            double diry;
            double dirz;
            double tMin;
            double tMax;
        } Ray;
    ]]

    return 1, 'Ray'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Ray

    do -- C Definitions
        ffi.cdef [[
            void     Ray_Free     (Ray*);
            Position Ray_GetPoint (Ray const*, double t);
        ]]
    end

    do -- Global Symbol Table
        Ray = {}

        local mt = {
            __call = function(t, ...) return Ray_t(...) end,
        }

        if onDef_Ray then onDef_Ray(Ray, mt) end
        Ray = setmetatable(Ray, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Ray')
        local mt = {
            __index = {
                clone    = function(x) return Ray_t(x) end,
                getPoint = libphx.Ray_GetPoint,
            },
        }

        if onDef_Ray_t then onDef_Ray_t(t, mt) end
        Ray_t = ffi.metatype(t, mt)
    end

    return Ray
end

return Loader
