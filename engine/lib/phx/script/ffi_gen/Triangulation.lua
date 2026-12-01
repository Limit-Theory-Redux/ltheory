-- AUTO GENERATED. DO NOT MODIFY!
-- Triangulation ---------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Triangulation {} Triangulation;
    ]]

    return 1, 'Triangulation'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Triangulation

    do -- C Definitions
        ffi.cdef [[
            void           Triangulation_Free       (Triangulation*);
            Triangulation* Triangulation_Create2    (double const* xs, uint64 xs_size, double const* ys, uint64 ys_size);
            Triangulation* Triangulation_Create3    (double const* xs, uint64 xs_size, double const* ys, uint64 ys_size, double const* zs, uint64 zs_size);
            uint32         Triangulation_EdgeCount  (Triangulation const*);
            uint32         Triangulation_EdgeA      (Triangulation const*, uint32 i);
            uint32         Triangulation_EdgeB      (Triangulation const*, uint32 i);
            bool           Triangulation_IsBoundary (Triangulation const*, uint32 i);
            uint32         Triangulation_PointCount (Triangulation const*);
            bool           Triangulation_IsHull     (Triangulation const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        Triangulation = {
            Create2    = function(xs, xs_size, ys, ys_size)
                local _instance = libphx.Triangulation_Create2(xs, xs_size, ys, ys_size)
                return Core.ManagedObject(_instance, libphx.Triangulation_Free)
            end,
            Create3    = function(xs, xs_size, ys, ys_size, zs, zs_size)
                local _instance = libphx.Triangulation_Create3(xs, xs_size, ys, ys_size, zs, zs_size)
                return Core.ManagedObject(_instance, libphx.Triangulation_Free)
            end,
        }

        if onDef_Triangulation then onDef_Triangulation(Triangulation, mt) end
        Triangulation = setmetatable(Triangulation, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Triangulation')
        local mt = {
            __index = {
                edgeCount  = libphx.Triangulation_EdgeCount,
                edgeA      = libphx.Triangulation_EdgeA,
                edgeB      = libphx.Triangulation_EdgeB,
                isBoundary = libphx.Triangulation_IsBoundary,
                pointCount = libphx.Triangulation_PointCount,
                isHull     = libphx.Triangulation_IsHull,
            },
        }

        if onDef_Triangulation_t then onDef_Triangulation_t(t, mt) end
        Triangulation_t = ffi.metatype(t, mt)
    end

    return Triangulation
end

return Loader
